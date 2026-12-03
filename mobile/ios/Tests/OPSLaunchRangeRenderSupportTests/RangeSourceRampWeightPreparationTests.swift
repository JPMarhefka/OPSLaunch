import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceRampWeightPreparationTests: XCTestCase {
    private let maps: Set<String> = ["weight0", "weight1", "weight2"]
    private let materials: Set<String> = ["slot0", "slot1", "slot2"]
    private var all: Set<String> { maps.union(["carrier"]) }
    func testAllThreeSiblingsAndCarrierAreRequiredForAtomicPublication() throws {
        for missing in all {
            var state = RangeSourceRampWeightPreparation()
            XCTAssertNil(state.begin(identity:"context/cohort",modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all.subtracting([missing])))
            let t = try XCTUnwrap(state.begin(identity:"context/cohort",modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all))
            XCTAssertEqual(state.begin(identity:t.identity,modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all),t)
            XCTAssertFalse(state.publish(t,materialIDs:materials.subtracting(["slot2"]),residentIDs:all))
            XCTAssertFalse(state.publish(t,materialIDs:materials,residentIDs:all.subtracting([missing])))
            XCTAssertFalse(state.isReady(t))
            XCTAssertTrue(state.publish(t,materialIDs:materials,residentIDs:all))
            XCTAssertTrue(state.isReady(t))
            XCTAssertEqual(state.retire(dependingOn:missing),[t])
            XCTAssertFalse(state.isReady(t))
        }
    }
    func testContextAndPBQualityPBGenerationDoNotReuseRetiredBatch() throws {
        var s = RangeSourceRampWeightPreparation()
        let old = try XCTUnwrap(s.begin(identity:"contextA/cohort",modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all))
        XCTAssertTrue(s.publish(old,materialIDs:materials,residentIDs:all))
        XCTAssertTrue(s.retire(dependingOn:"old-quality-map").isEmpty)
        XCTAssertEqual(s.retire(dependingOn:"carrier"),[old])
        let new = try XCTUnwrap(s.begin(identity:old.identity,modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all))
        XCTAssertNotEqual(old.generation,new.generation)
        XCTAssertFalse(s.publish(old,materialIDs:materials,residentIDs:all))
        let context = try XCTUnwrap(s.begin(identity:"contextB/cohort",modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all))
        XCTAssertNotEqual(context,new)
        XCTAssertFalse(s.publish(new,materialIDs:["slot0","slot1","wrong"],residentIDs:all))
        XCTAssertTrue(s.publish(new,materialIDs:materials,residentIDs:all))
        XCTAssertFalse(s.isReady(context))
    }
    @MainActor private final class Owner {
        var state = RangeSourceRampWeightPreparation()
        var resident: Set<String> = ["carrier","weight0","weight1","weight2"]
    }
    @MainActor func testRealBatchBoundaryReacquiresAfterAwaitAndRejectsRetirementMissingOrUnavailableOwner() async throws {
        for mode in ["pass","retire","missing","unavailable","cancel"] {
            var owner: Owner? = Owner()
            weak var observed = owner
            let ticket = try XCTUnwrap(owner!.state.begin(identity:"context/cohort",modelResourceID:"carrier",materialIDs:materials,mapIDs:maps,residentIDs:all))
            var providerCalls=0, programCalls=0, constructions=0
            let live: () throws -> Void = { [weak owner] in
                providerCalls += 1
                guard let owner else { throw CancellationError() }
                try owner.state.requireCurrent(ticket,residentIDs:owner.resident)
            }
            do {
                let result = try await RangeSourceRampWeightBatchBoundary.prepare(preflight:live,program:{
                    programCalls += 1
                    if mode=="retire" { owner!.state.retire(dependingOn:"weight1") }
                    if mode=="missing" { owner!.resident.remove("weight2") }
                    if mode=="unavailable" { owner=nil }
                    if mode=="cancel" { throw CancellationError() }
                    await Task.yield()
                    return 7 // CPU Program token; no native construction.
                },finish:{ token in
                    try live() // Actual factory also reacquires here.
                    constructions += 1
                    return [token,token,token]
                })
                XCTAssertEqual(mode,"pass");XCTAssertEqual(result,[7,7,7])
            } catch { XCTAssertNotEqual(mode,"pass");XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(programCalls,1)
            XCTAssertEqual(providerCalls,mode=="cancel" ? 1:2)
            XCTAssertEqual(constructions,mode=="pass" ? 1:0)
            owner=nil;XCTAssertNil(observed,"Provider must not retain owner")
        }
    }
}
