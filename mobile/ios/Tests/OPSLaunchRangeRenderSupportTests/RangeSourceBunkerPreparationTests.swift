import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceBunkerPreparationTests: XCTestCase {
    private let maps: Set<String> = ["base", "normal", "rough", "height"]
    private var all: Set<String> { maps.union(["model"]) }

    func testMapFirstAndModelFirstOnlyPublishCompleteLeases() throws {
        for modelFirst in [false, true] {
            var state = RangeSourceBunkerPreparation()
            var resident: Set<String> = modelFirst ? ["model"] : maps
            XCTAssertNil(state.begin(identity: "context/material/model", modelResourceID: "model", mapIDs: maps, residentIDs: resident))
            resident.formUnion(all)
            let ticket = try XCTUnwrap(state.begin(identity: "context/material/model", modelResourceID: "model", mapIDs: maps, residentIDs: resident))
            XCTAssertEqual(ticket.dependencyIDs, all)
            XCTAssertEqual(state.begin(identity: ticket.identity, modelResourceID: "model", mapIDs: maps, residentIDs: resident), ticket)
            XCTAssertFalse(state.isReady(ticket))
            XCTAssertTrue(state.publish(ticket, residentIDs: resident))
            XCTAssertTrue(state.isReady(ticket))
        }
    }

    func testNewGenerationDuringProgramCreationRejectsOldCompletion() throws {
        var state = RangeSourceBunkerPreparation()
        let old = try XCTUnwrap(state.begin(identity: "context/material/model", modelResourceID: "model", mapIDs: maps, residentIDs: all))
        XCTAssertEqual(state.retire(dependingOn: "normal"), [old])
        let newer = try XCTUnwrap(state.begin(identity: old.identity, modelResourceID: "model", mapIDs: maps, residentIDs: all))
        XCTAssertNotEqual(old.generation, newer.generation)
        XCTAssertFalse(state.publish(old, residentIDs: all))
        XCTAssertTrue(state.isCurrent(newer))
        XCTAssertTrue(state.publish(newer, residentIDs: all))
    }

    func testCancellationAndMissingLeaseNeverPublishOrRetainReadyState() throws {
        for missing in all {
            var state = RangeSourceBunkerPreparation()
            let ticket = try XCTUnwrap(state.begin(identity: "identity", modelResourceID: "model", mapIDs: maps, residentIDs: all))
            XCTAssertFalse(state.publish(ticket, residentIDs: all.subtracting([missing])))
            XCTAssertFalse(state.isReady(ticket))
            XCTAssertEqual(state.retire(dependingOn: missing), [ticket])
            XCTAssertFalse(state.publish(ticket, residentIDs: all))
            XCTAssertTrue(state.retire(dependingOn: missing).isEmpty)
        }
    }

    func testPBQualityPBRetirementAndContextSeparation() throws {
        var state = RangeSourceBunkerPreparation()
        let pb = try XCTUnwrap(state.begin(identity: "contextA/PB/material/model", modelResourceID: "model", mapIDs: maps, residentIDs: all))
        XCTAssertTrue(state.publish(pb, residentIDs: all))
        // Q uses its own old model/maps. It does not prepare this new family.
        XCTAssertTrue(state.retire(dependingOn: "old-Q-base").isEmpty)
        XCTAssertTrue(state.isReady(pb))
        XCTAssertEqual(state.retire(dependingOn: "model"), [pb])
        XCTAssertFalse(state.isReady(pb))
        let returned = try XCTUnwrap(state.begin(identity: pb.identity, modelResourceID: "model", mapIDs: maps, residentIDs: all))
        XCTAssertNotEqual(returned, pb)
        let otherContext = try XCTUnwrap(state.begin(identity: "contextB/PB/material/model", modelResourceID: "model", mapIDs: maps, residentIDs: all))
        XCTAssertNotEqual(returned, otherContext)
        XCTAssertFalse(state.publish(pb, residentIDs: all))
        XCTAssertTrue(state.publish(returned, residentIDs: all))
        XCTAssertFalse(state.isReady(otherContext))
    }
    @MainActor private final class LiveOwner {
        var state = RangeSourceBunkerPreparation()
        var resident: Set<String> = ["model", "base", "normal", "rough", "height"]
    }
    @MainActor func testLiveProviderRejectsRetirementAcrossAwaitAndUnavailableOwner() async throws {
        var owner: LiveOwner? = LiveOwner()
        weak var observedOwner = owner
        let ticket = try XCTUnwrap(owner!.state.begin(identity: "exact-context/material/model", modelResourceID: "model", mapIDs: maps, residentIDs: all))
        // Same weak-owner/current-ticket boundary consumed by the real loader.
        // These CPU tokens stand for no native handles and do not create Program.
        let provider: () throws -> Set<String> = { [weak owner] in
            guard let owner else { throw CancellationError() }
            try owner.state.requireCurrent(ticket, residentIDs: owner.resident)
            return ticket.dependencyIDs
        }
        XCTAssertEqual(try provider(), all)
        owner!.state.retire(dependingOn: "normal")
        let newer = try XCTUnwrap(owner!.state.begin(identity: ticket.identity, modelResourceID: "model", mapIDs: maps, residentIDs: all))
        await Task.yield()
        XCTAssertThrowsError(try provider()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(owner!.state.isCurrent(newer))
        owner!.resident.remove("height")
        XCTAssertThrowsError(try owner!.state.requireCurrent(newer, residentIDs: owner!.resident))
        owner = nil
        XCTAssertNil(observedOwner, "Provider must not retain the owning loader")
        XCTAssertThrowsError(try provider()) { XCTAssertTrue($0 is CancellationError) }
    }
}
