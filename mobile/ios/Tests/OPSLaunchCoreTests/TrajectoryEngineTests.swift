import XCTest
@testable import OPSLaunchCore

final class TrajectoryEngineTests: XCTestCase {
    func testCompositionHonestyAndDeterminism() throws {
        let date = Date(timeIntervalSince1970: 123); let club = ClubCatalog.defaults[0]
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, club: club)
        let a = try TrajectoryEngine().calculate(launch: launch, calculatedAt: date); let b = try TrajectoryEngine().calculate(launch: launch, calculatedAt: date)
        XCTAssertEqual(a, b); XCTAssertNil(a.lateralYards); XCTAssertTrue(a.assumptions.contains(.clubTypicalSpin)); XCTAssertGreaterThan(a.totalYards!, a.carryYards); XCTAssertEqual(a.points.last?.phase, .stopped)
    }
    func testMeasuredSpinIsRetained() throws {
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 17, spinRPM: 2500, spinConfidence: 0.85, club: ClubCatalog.defaults[6])
        let a = try TrajectoryEngine().calculate(launch: launch, calculatedAt: Date(timeIntervalSince1970: 1)); XCTAssertFalse(a.assumptions.contains(.clubTypicalSpin))
    }
    func testEmpiricalFairwayModelVersionAndAssumption() throws {
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 20, club: ClubCatalog.defaults[9])
        let result = try TrajectoryEngine().calculate(launch: launch, landingSurface: .fairway, calculatedAt: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(result.modelVersion, "ops-trajectory-v2")
        XCTAssertTrue(result.assumptions.contains(.empiricalTurfModel))
        XCTAssertFalse(result.assumptions.contains(.provisionalSurfaceModel))
    }
    func testRoughAndSandRetainProvisionalSurfaceAssumption() throws {
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 20, club: ClubCatalog.defaults[9])
        let rough = try TrajectoryEngine().calculate(launch: launch, landingSurface: .rough)
        let sand = try TrajectoryEngine().calculate(launch: launch, landingSurface: .sand)
        XCTAssertTrue(rough.assumptions.contains(.provisionalSurfaceModel))
        XCTAssertTrue(sand.assumptions.contains(.provisionalSurfaceModel))
        XCTAssertFalse(rough.assumptions.contains(.empiricalTurfModel))
        XCTAssertFalse(sand.assumptions.contains(.empiricalTurfModel))
    }
    func testOverallConfidenceIsCappedWhenVerticalConfidenceIsUnknown() throws {
        let club = ClubCatalog.defaults[0]
        let highSpin = TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, spinRPM: 2700, spinConfidence: 0.99, club: club)
        XCTAssertEqual(try TrajectoryEngine().calculate(launch: highSpin, calculatedAt: Date(timeIntervalSince1970: 1)).confidence, 0.5, accuracy: 1e-12)
        let estimate = VerticalLaunchEstimate(degrees: 11, confidence: 0.8, source: .opsRadialSpeedGeometry, modelVersion: "ops-radial-geometry-v1", geometryRevision: 1)
        let known = TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, spinRPM: 2700, spinConfidence: 0.99, verticalLaunchEstimate: estimate, club: club)
        XCTAssertEqual(try TrajectoryEngine().calculate(launch: known, calculatedAt: Date(timeIntervalSince1970: 1)).confidence, 0.75, accuracy: 1e-12)
    }
    func testInvalidOrMismatchedVerticalProvenanceRejects() {
        let club = ClubCatalog.defaults[0]
        let malformed = VerticalLaunchEstimate(degrees: 12, confidence: 0.8, source: .opsRadialSpeedGeometry, modelVersion: "", geometryRevision: 1)
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, verticalLaunchEstimate: malformed, club: club)
        XCTAssertThrowsError(try TrajectoryEngine().calculate(launch: launch)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidVerticalLaunchEstimate) }
        let mismatched = VerticalLaunchEstimate(degrees: 20, confidence: 0.8, source: .opsRadialSpeedGeometry, modelVersion: "v1", geometryRevision: 1)
        XCTAssertThrowsError(try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, verticalLaunchEstimate: mismatched, club: club))) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidVerticalLaunchEstimate) }
    }
    func testAnalysisCodableRoundTripAndOptionalAssumptions() throws {
        let provenance = VerticalLaunchEstimate(degrees: 17, confidence: 0.7, source: .opsRadialSpeedGeometry, modelVersion: "ops-radial-geometry-v1", geometryRevision: 1)
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 17, horizontalLaunchDegrees: 1, spinAxisDegrees: 4, verticalLaunchEstimate: provenance, club: ClubCatalog.defaults[6])
        let value = try TrajectoryEngine().calculate(launch: launch, landingSurface: .green, calculatedAt: Date(timeIntervalSince1970: 2))
        let decoded = try JSONDecoder().decode(TrajectoryAnalysis.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded, value); XCTAssertEqual(decoded.surface, .green); XCTAssertNotNil(decoded.lateralYards); XCTAssertEqual(decoded.verticalLaunchEstimate, provenance)
        XCTAssertFalse(decoded.assumptions.contains(.centeredHorizontalLaunch)); XCTAssertFalse(decoded.assumptions.contains(.zeroSpinAxis))
    }
    func testTotalUsesSignedDownrangeEndpointForLateralTrajectory() throws {
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, horizontalLaunchDegrees: 2, spinAxisDegrees: 10, club: ClubCatalog.defaults[0])
        let result = try TrajectoryEngine().calculate(launch: launch, calculatedAt: Date(timeIntervalSince1970: 3))
        let endpoint = result.points.last!.positionMeters
        let landing = result.points.last(where: { $0.phase == .flight })!.positionMeters
        XCTAssertEqual(result.rolloutYards!, hypot(endpoint.x - landing.x, endpoint.y - landing.y) * 1.09361, accuracy: 0.01)
        XCTAssertEqual(result.totalYards!, endpoint.x * 1.09361, accuracy: 0.01)
    }
    func testClubBaselinesAndCustomLoftAreObservableAtLaunch() throws {
        let names: [(String, ClubCategory, Int?, Double?, Double)] = [("Driver", .wood, nil, 10.5, 2700), ("3-Wood", .wood, 3, 15, 3500), ("5-Wood", .wood, 5, 19, 4200), ("7-Wood", .wood, 7, 21, 4800), ("3-Hybrid", .hybrid, 3, nil, 4400), ("5-Hybrid", .hybrid, 5, nil, 4900), ("7-Hybrid", .hybrid, 7, nil, 5300), ("9-Hybrid", .hybrid, 9, nil, 5800), ("2-Iron", .iron, 2, nil, 4000), ("3-Iron", .iron, 3, nil, 4500), ("4-Iron", .iron, 4, nil, 5000), ("5-Iron", .iron, 5, nil, 5400), ("6-Iron", .iron, 6, nil, 6000), ("7-Iron", .iron, 7, nil, 6500), ("8-Iron", .iron, 8, nil, 7500), ("9-Iron", .iron, 9, nil, 8500), ("Pitching Wedge", .wedge, nil, nil, 9000), ("Gap Wedge", .wedge, nil, nil, 9500), ("Sand Wedge", .wedge, nil, nil, 10000), ("Lob Wedge", .wedge, nil, nil, 10500)]
        for (name, category, number, loft, expected) in names {
            let club = ClubProfile(displayName: name, category: category, number: number, loftDegrees: loft)
            let a = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 12, club: club), calculatedAt: Date(timeIntervalSince1970: 1))
            XCTAssertEqual(a.points.first!.spinRPM, expected, accuracy: 0.01, "\(name)")
        }
        let custom = ClubProfile(displayName: "My Wedge", category: .wedge, loftDegrees: 50)
        let customResult = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 12, club: custom), calculatedAt: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(customResult.points.first!.spinRPM, 9500, accuracy: 200)
        let unknown = ClubProfile(displayName: "Custom Club", category: .custom)
        let unknownResult = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 12, club: unknown), calculatedAt: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(unknownResult.points.first!.spinRPM, 5000, accuracy: 0.01)
        let customWood = ClubProfile(displayName: "Custom Wood", category: .wood)
        let woodResult = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 12, club: customWood), calculatedAt: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(woodResult.points.first!.spinRPM, 5000, accuracy: 0.01)
    }
}
