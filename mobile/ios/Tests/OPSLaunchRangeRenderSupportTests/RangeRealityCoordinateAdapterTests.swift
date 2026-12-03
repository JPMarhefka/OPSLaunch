import XCTest
@testable import OPSLaunchRangeRenderSupport
import OPSLaunchCore

final class RangeRealityCoordinateAdapterTests: XCTestCase {
    func testMapsOPSCoordinatesToRealityKitContract() {
        XCTAssertEqual(RangeRealityCoordinateAdapter.realityKitPosition(from: Vector3D(0, 0, 0)), Vector3D.zero)
        XCTAssertEqual(RangeRealityCoordinateAdapter.realityKitPosition(from: Vector3D(3, 0, 0)), Vector3D(0, 0, -3))
        XCTAssertEqual(RangeRealityCoordinateAdapter.realityKitPosition(from: Vector3D(0, 4, 0)), Vector3D(4, 0, 0))
        XCTAssertEqual(RangeRealityCoordinateAdapter.realityKitPosition(from: Vector3D(0, 0, 5)), Vector3D(0, 5, 0))
    }

    func testGroundBallCenterKeepsRadiusClearance() {
        let ball = RangeRealityCoordinateAdapter.realityKitBallCenter(from: Vector3D(20, 2, 0))
        XCTAssertEqual(ball, Vector3D(2, 0.02135, -20))
        XCTAssertEqual(RangeRealityCoordinateAdapter.ballRadiusMeters, 0.02135, accuracy: 1e-12)
    }

    func testWoodLaunchUsesVisibleTeeOffsetThenBlendsToFlight() {
        let wood = ClubProfile(displayName: "Driver", category: .wood)
        let flight = TrajectoryPlaybackFrame(timeSeconds: 0,
                                             normalizedProgress: 0,
                                             positionMeters: .zero,
                                             velocityMetersPerSecond: Vector3D(50, 0, 20),
                                             phase: .flight)
        let early = RangeLaunchPresentation.opsPosition(frame: flight, launchAnchor: .zero, club: wood)
        XCTAssertEqual(early.z, RangeLaunchPresentation.raisedTeeOffsetMeters, accuracy: 1e-12)

        let later = TrajectoryPlaybackFrame(timeSeconds: RangeLaunchPresentation.launchBlendDurationSeconds,
                                            normalizedProgress: 0.2,
                                            positionMeters: Vector3D(6, 0, 2),
                                            velocityMetersPerSecond: Vector3D(48, 0, 15),
                                            phase: .flight)
        XCTAssertEqual(RangeLaunchPresentation.opsPosition(frame: later, launchAnchor: .zero, club: wood), later.positionMeters)
    }

    func testTurfClubAndLandingNeverReceiveTeeOffset() {
        let iron = ClubProfile(displayName: "7-Iron", category: .iron)
        let landing = TrajectoryPlaybackFrame(timeSeconds: 0,
                                              normalizedProgress: 1,
                                              positionMeters: Vector3D(20, 1, 0),
                                              velocityMetersPerSecond: Vector3D(0, 0, 0),
                                              phase: .stopped,
                                              surfaceKind: .fairway)
        XCTAssertEqual(RangeLaunchPresentation.opsPosition(frame: nil, launchAnchor: .zero, club: iron), .zero)
        XCTAssertEqual(RangeLaunchPresentation.opsPosition(frame: landing, launchAnchor: .zero,
                                                            club: ClubProfile(displayName: "Driver", category: .wood)),
                       landing.positionMeters)
    }
}
