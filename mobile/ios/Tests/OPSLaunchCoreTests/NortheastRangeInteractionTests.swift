import XCTest
@testable import OPSLaunchCore

final class NortheastRangeInteractionTests: XCTestCase {
    private let hole = NortheastRangeHole(id: "cup.blue", targetID: "blue",
                                          centerMeters: Vector3D(10, 0, 0))

    func testCupSweepRequiresBallCenterFitAndSlowEntry() {
        let slow = NortheastRangeInteractionResolver.cupCapture(
            from: Vector3D(8, 0.02, 0.02), to: Vector3D(12, 0.02, 0.02),
            velocity: Vector3D(0.9, -0.01, 0), holes: [hole])
        XCTAssertNotNil(slow)
        XCTAssertEqual(slow?.fraction ?? -1, 0.5, accuracy: 0.02)

        let edge = NortheastRangeInteractionResolver.cupCapture(
            from: Vector3D(8, 0.04, 0.02), to: Vector3D(12, 0.04, 0.02),
            velocity: Vector3D(0.9, -0.01, 0), holes: [hole])
        XCTAssertNil(edge)

        let fast = NortheastRangeInteractionResolver.cupCapture(
            from: Vector3D(8, 0.01, 0.02), to: Vector3D(12, 0.01, 0.02),
            velocity: Vector3D(1.4, -0.01, 0), holes: [hole])
        XCTAssertNil(fast)
    }

    func testFlightHitReportsPoleAndClothWithDistinctNormals() {
        let pole = NortheastRangeInteractionResolver.firstFlightHit(
            from: Vector3D(9.5, 0, 0.8), to: Vector3D(10.5, 0, 0.8), holes: [hole])
        XCTAssertEqual(pole?.kind, .poleContact)
        XCTAssertLessThan(pole?.fraction ?? 1, 0.55)
        XCTAssertLessThan(pole?.normal.x ?? 1, -0.99)

        let cloth = NortheastRangeInteractionResolver.firstFlightHit(
            from: Vector3D(9.5, 0.24, 1.98), to: Vector3D(10.5, 0.24, 1.98), holes: [hole])
        XCTAssertEqual(cloth?.kind, .clothContact)
        XCTAssertGreaterThan(cloth?.fraction ?? 0, 0)
        XCTAssertNotEqual(pole?.normal, cloth?.normal)
    }

    func testIntegratedPoleContactChangesAirborneCarryAndPublishesEvent() throws {
        let floor = try TerrainTriangleMesh(
            vertices: [Vector3D(-100, -20, 0), Vector3D(100, -20, 0),
                       Vector3D(-100, 20, 0), Vector3D(100, 20, 0)],
            indices: [0, 1, 2, 1, 3, 2])
        let aim = try RangeAimSolution(teeOriginMeters: .zero,
                                       flagPositionMeters: TerrainPoint2D(8, 0))
        let baseline = try TrajectoryIntegrator().integrate(
            ballSpeedMPH: 80, verticalLaunchDegrees: 10, spinRPM: 7000,
            terrain: floor, aim: aim)
        let impacted = try TrajectoryIntegrator().integrate(
            ballSpeedMPH: 80, verticalLaunchDegrees: 10, spinRPM: 7000,
            terrain: floor, aim: aim, flightHoles: [hole])
        let contact = try XCTUnwrap(impacted.points.first(where: {
            $0.interaction == .poleContact
        }))
        XCTAssertEqual(contact.phase, .flight)
        XCTAssertLessThan(impacted.carryMeters, baseline.carryMeters - 0.1)
        XCTAssertNotEqual(impacted.landingVelocityMetersPerSecond,
                          baseline.landingVelocityMetersPerSecond)
    }

    func testRollingBallSweepsPoleInsteadOfTunnelingBetweenSamples() throws {
        let floor = try TerrainTriangleMesh(
            vertices: [Vector3D(-100, -20, 0), Vector3D(100, -20, 0),
                       Vector3D(-100, 20, 0), Vector3D(100, 20, 0)],
            indices: [0, 1, 2, 1, 3, 2])
        let terrain = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: floor)
        let rollHole = NortheastRangeHole(id: "cup.roll", targetID: "roll",
                                          centerMeters: Vector3D(5, 0, 0))
        let landing = TrajectoryPoint(timeSeconds: 0,
                                      positionMeters: Vector3D(0, 0, 0),
                                      velocityMetersPerSecond: Vector3D(12, 0, -0.1),
                                      spinRPM: 0, phase: .flight)
        let result = try GroundInteractionEngine(timeStepSeconds: 0.005,
                                                 sampleIntervalSeconds: 0.05)
            .simulate(landingPoint: landing, terrain: terrain, holes: [rollHole])
        let contact = try XCTUnwrap(result.points.first(where: {
            $0.interaction == .poleContact
        }))
        XCTAssertEqual(contact.phase, .roll)
        XCTAssertEqual(contact.positionMeters.y, 0, accuracy: 1e-9)
        XCTAssertLessThan(contact.positionMeters.x, rollHole.centerMeters.x)
        XCTAssertLessThan(result.points.last!.positionMeters.x, contact.positionMeters.x)
    }

    func testBounceArcReflectsFromPoleAndContinuesToFloorContact() throws {
        let floor = try TerrainTriangleMesh(
            vertices: [Vector3D(-100, -20, 0), Vector3D(100, -20, 0),
                       Vector3D(-100, 20, 0), Vector3D(100, 20, 0)],
            indices: [0, 1, 2, 1, 3, 2])
        let terrain = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: floor)
        let bounceHole = NortheastRangeHole(id: "cup.bounce", targetID: "bounce",
                                            centerMeters: Vector3D(0.4, 0, 0))
        let landing = TrajectoryPoint(timeSeconds: 0,
                                      positionMeters: Vector3D(0, 0, 0),
                                      velocityMetersPerSecond: Vector3D(16, 0, -8),
                                      spinRPM: 2_400, phase: .flight)
        let result = try GroundInteractionEngine(timeStepSeconds: 0.005,
                                                 sampleIntervalSeconds: 0.05)
            .simulate(landingPoint: landing, terrain: terrain, holes: [bounceHole])
        let prop = try XCTUnwrap(result.points.first(where: {
            $0.interaction == .poleContact
        }))
        XCTAssertEqual(prop.phase, .bounce)
        XCTAssertGreaterThan(prop.positionMeters.z, 0.02)
        let floorContact = try XCTUnwrap(result.points.first(where: {
            $0.interaction == .bounceContact
        }))
        XCTAssertGreaterThan(floorContact.timeSeconds, prop.timeSeconds)
        XCTAssertEqual(floorContact.positionMeters.z, 0, accuracy: 1e-7)
    }
}

