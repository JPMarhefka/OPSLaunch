import XCTest
@testable import OPSLaunchCore

final class TrajectoryIntegratorTests: XCTestCase {
    func testDriverOpenFlightGolden() throws {
        let t = try TrajectoryIntegrator().integrate(ballSpeedMPH: 165, verticalLaunchDegrees: 11, spinRPM: 2700)
        XCTAssertEqual(t.carryMeters * 1.09361, 251.1868153855, accuracy: 0.05); XCTAssertEqual(t.apexMeters * 1.09361, 24.2415981846, accuracy: 0.05); XCTAssertEqual(t.flightTimeSeconds, 5.6605834676, accuracy: 0.01); XCTAssertEqual(t.landingSpeedMetersPerSecond / 0.44704, 68.6494167345, accuracy: 0.1); XCTAssertEqual(t.landingAngleDegrees, 30.6004636433, accuracy: 0.1)
    }
    func testIronAndLateralOpenFlightGoldens() throws {
        let iron = try TrajectoryIntegrator().integrate(ballSpeedMPH: 120, verticalLaunchDegrees: 17, spinRPM: 6500)
        XCTAssertEqual(iron.carryMeters * 1.09361, 181.3980999895, accuracy: 0.05); XCTAssertEqual(iron.apexMeters * 1.09361, 26.1975290743, accuracy: 0.05); XCTAssertEqual(iron.flightTimeSeconds, 5.5939260359, accuracy: 0.01); XCTAssertEqual(iron.landingSpeedMetersPerSecond / 0.44704, 58.9886252676, accuracy: 0.1); XCTAssertEqual(iron.landingAngleDegrees, 38.6562748251, accuracy: 0.1)
        let lateral = try TrajectoryIntegrator().integrate(ballSpeedMPH: 165, verticalLaunchDegrees: 11, horizontalLaunchDegrees: 2, spinRPM: 2700, spinAxisDegrees: 10)
        XCTAssertEqual(lateral.carryMeters * 1.09361, 248.5336578653, accuracy: 0.05); XCTAssertEqual(lateral.lateralMeters * 1.09361, 22.1231572111, accuracy: 0.05); XCTAssertEqual(lateral.flightTimeSeconds, 5.5965586942, accuracy: 0.01)
    }
    func testInvalidInputsAndExactGroundContact() throws {
        XCTAssertThrowsError(try TrajectoryIntegrator().integrate(ballSpeedMPH: .nan, verticalLaunchDegrees: 10, spinRPM: 1000)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidBallSpeed) }
        let t = try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 3, spinRPM: 2000)
        XCTAssertEqual(t.points.last?.positionMeters.z, 0); XCTAssertGreaterThan(t.carryMeters, 0)
    }
    func testZeroAngleZeroSpinReturnsZeroTimeGroundContact() throws {
        let t = try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 0, spinRPM: 0)
        XCTAssertEqual(t.flightTimeSeconds, 0, accuracy: 1e-12); XCTAssertEqual(t.carryMeters, 0, accuracy: 1e-12)
        XCTAssertEqual(t.landingVelocityMetersPerSecond.x, 100 * 0.44704, accuracy: 1e-9)
        XCTAssertTrue(t.points.allSatisfy { $0.timeSeconds >= 0 }); XCTAssertEqual(t.points.last?.positionMeters.z, 0)
    }
    func testRejectsUnboundedTimeStepConfigurationsAndNonfiniteSpinAxis() {
        XCTAssertThrowsError(try TrajectoryIntegrator(timeStepSeconds: 0.000001).integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 10, spinRPM: 1000)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidTimeStep) }
        XCTAssertThrowsError(try TrajectoryIntegrator(sampleIntervalSeconds: .infinity).integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 10, spinRPM: 1000)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidSampleInterval) }
        XCTAssertThrowsError(try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 10, spinRPM: 1000, spinAxisDegrees: .nan)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidSpinAxis) }
    }
    func testTrajectoryPointsAreFiniteOrderedAndSpinDecays() throws {
        let t = try TrajectoryIntegrator().integrate(ballSpeedMPH: 165, verticalLaunchDegrees: 11, spinRPM: 2700)
        XCTAssertTrue(t.points.allSatisfy { $0.timeSeconds.isFinite && $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite && $0.spinRPM.isFinite })
        XCTAssertTrue(t.points.allSatisfy {
            guard let omega = $0.angularVelocityRadiansPerSecond else { return false }
            return abs($0.spinRPM - omega.magnitude * 60 / (2 * .pi)) < 1e-9
        })
        XCTAssertTrue(zip(t.points, t.points.dropFirst()).allSatisfy { $0.timeSeconds < $1.timeSeconds })
        XCTAssertLessThan(t.points.last!.spinRPM, t.points.first!.spinRPM)
        let low = try TrajectoryIntegrator().integrate(ballSpeedMPH: 165, verticalLaunchDegrees: 8, spinRPM: 2700); let high = try TrajectoryIntegrator().integrate(ballSpeedMPH: 165, verticalLaunchDegrees: 15, spinRPM: 2700)
        XCTAssertGreaterThan(high.apexMeters, low.apexMeters)
    }

    func testTerrainAwareFlightHitsRaisedFloorBeforeFlatTimeAndReturnsWorldHeight() throws {
        let floor = try TerrainTriangleMesh(vertices: [Vector3D(-100, -100, -2), Vector3D(1000, -100, 20), Vector3D(-100, 100, -2), Vector3D(1000, 100, 20)], indices: [0, 1, 2, 1, 3, 2])
        let flat = try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 20, spinRPM: 2500)
        let raised = try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 20, spinRPM: 2500, terrain: floor)
        XCTAssertLessThan(raised.flightTimeSeconds, flat.flightTimeSeconds)
        XCTAssertGreaterThan(raised.points.last!.positionMeters.z, 2)
        XCTAssertTrue(raised.points.allSatisfy { $0.positionMeters.isFinite && $0.timeSeconds.isFinite })
    }

    func testTerrainAwareMetricsStayInTargetLineCoordinatesAfterAimRotation() throws {
        let floor = try TerrainTriangleMesh(vertices: [Vector3D(-1000, -1000, 0), Vector3D(1000, -1000, 0), Vector3D(-1000, 1000, 0), Vector3D(1000, 1000, 0)], indices: [0, 1, 2, 1, 3, 2])
        let aim = try RangeAimSolution(teeOriginMeters: .zero, flagPositionMeters: TerrainPoint2D(0, 100))
        let flat = try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 20, horizontalLaunchDegrees: 4, spinRPM: 2500, spinAxisDegrees: 5)
        let rotated = try TrajectoryIntegrator().integrate(ballSpeedMPH: 100, verticalLaunchDegrees: 20, horizontalLaunchDegrees: 4, spinRPM: 2500, spinAxisDegrees: 5, terrain: floor, aim: aim)
        XCTAssertEqual(rotated.carryMeters, flat.carryMeters, accuracy: 0.02)
        XCTAssertEqual(rotated.lateralMeters, flat.lateralMeters, accuracy: 0.02)
    }
}
