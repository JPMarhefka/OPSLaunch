import XCTest
@testable import OPSLaunchCore

final class FringeSurfaceTests: XCTestCase {
    func testFringeProfileUsesApprovedProvisionalCoefficients() throws {
        let profile = GroundSurfaceProfile.fringe
        XCTAssertEqual(profile.kind, .fringe)
        XCTAssertEqual(profile.normalRestitution, 0.30, accuracy: 1e-12)
        XCTAssertEqual(profile.impactFriction, 0.15, accuracy: 1e-12)
        XCTAssertEqual(profile.rollingResistance, 0.0635, accuracy: 1e-12)
        XCTAssertEqual(profile.minimumBounceSpeedMetersPerSecond, 0.475, accuracy: 1e-12)
        XCTAssertEqual(try JSONDecoder().decode(GroundSurfaceProfile.self, from: JSONEncoder().encode(profile)), profile)
    }

    func testFringeLandingTerminatesAndReportsProvisionalModel() throws {
        let launch = ClubProfile(displayName: "PW", category: .wedge, loftDegrees: 46)
        let conditions = TrajectoryLaunchConditions(ballSpeedMPH: 80, verticalLaunchDegrees: 30, spinRPM: 7000, spinAxisDegrees: 0, club: launch)
        let trajectory = try TrajectoryEngine().calculate(launch: conditions, environment: .standard, landingSurface: .fringe)
        XCTAssertEqual(trajectory.assumptions.last, .provisionalSurfaceModel)
        XCTAssertEqual(trajectory.points.last?.phase, .stopped)
        XCTAssertTrue(trajectory.points.allSatisfy { $0.positionMeters.isFinite && $0.timeSeconds.isFinite })
    }

    func testHistoricalSurfacePayloadStillDecodes() throws {
        let decoder = JSONDecoder()
        for kind in [GroundSurfaceKind.rough, .fairway, .green, .sand] {
            let json = Data("{\"kind\":\"\(kind.rawValue)\",\"normalRestitution\":0.28,\"impactFriction\":0.18,\"rollingResistance\":0.055,\"minimumBounceSpeedMetersPerSecond\":0.5}".utf8)
            XCTAssertEqual(try decoder.decode(GroundSurfaceProfile.self, from: json).kind, kind)
        }
    }
}
