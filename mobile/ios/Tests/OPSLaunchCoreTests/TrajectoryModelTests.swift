import Foundation
import XCTest
@testable import OPSLaunchCore

final class TrajectoryModelTests: XCTestCase {
    func testVectorMagnitudeAndPointCodableRoundTrip() throws {
        XCTAssertEqual(Vector3D(x: 3, y: 4, z: 12).magnitude, 13)
        let point = TrajectoryPoint(timeSeconds: 1.2, positionMeters: Vector3D(x: 1, y: 2, z: 3), velocityMetersPerSecond: Vector3D(x: 4, y: 5, z: 6), spinRPM: 2200, phase: .bounce)
        XCTAssertEqual(try JSONDecoder().decode(TrajectoryPoint.self, from: JSONEncoder().encode(point)), point)
    }
    func testLegacyAnalysisDecodesMissingOptionalFields() throws {
        let json = #"{"modelVersion":"old","calculatedAt":0,"carryYards":1,"apexYards":2,"flightTimeSeconds":3,"landingSpeedMPH":4,"landingAngleDegrees":5,"confidence":0.5}"#.data(using: .utf8)!
        let value = try JSONDecoder().decode(TrajectoryAnalysis.self, from: json)
        XCTAssertNil(value.lateralYards); XCTAssertNil(value.surface); XCTAssertTrue(value.points.isEmpty)

        let historicalPointJSON = #"{"timeSeconds":1,"positionMeters":{"x":1,"y":0,"z":0},"velocityMetersPerSecond":{"x":2,"y":0,"z":-1},"spinRPM":1800,"phase":"flight"}"#.data(using: .utf8)!
        let historicalPoint = try JSONDecoder().decode(TrajectoryPoint.self, from: historicalPointJSON)
        XCTAssertNil(historicalPoint.angularVelocityRadiansPerSecond)
        XCTAssertNil(historicalPoint.surfaceKind)
        XCTAssertNil(historicalPoint.terrainRegionID)
    }
}
