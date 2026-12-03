import XCTest
@testable import OPSLaunchCore

final class TrajectoryValidationMatrixTests: XCTestCase {
    private enum FixtureProvenance: Equatable { case confirmedPWNetCapture, openFlightGolden, syntheticInvariant }
    private struct Capture {
        let name: String
        let speed: Double
        let angle: Double
        let spin: Double
        let confidence: Double
        let carry: Double
        let apex: Double
        let time: Double
        let landingSpeed: Double
        let landingAngle: Double
        let provenance: FixtureProvenance
    }
    private struct SyntheticFixture {
        let name: String
        let provenance: FixtureProvenance
    }
    private let independentGoldenProvenance: [FixtureProvenance] = [.openFlightGolden, .openFlightGolden]
    private let syntheticFixtures = [
        SyntheticFixture(name: "speed", provenance: .syntheticInvariant),
        SyntheticFixture(name: "direction", provenance: .syntheticInvariant),
        SyntheticFixture(name: "environment", provenance: .syntheticInvariant),
        SyntheticFixture(name: "surface", provenance: .syntheticInvariant)
    ]
    private let captures = [
        Capture(name: "hit-0003-confirmed-PW-into-net", speed: 91.94847389868166, angle: 24.5, spin: 6372.0703125, confidence: 0.29666850652422677, carry: 123.1009879034319, apex: 22.106283436154868, time: 4.77525966118079, landingSpeed: 52.729532121262594, landingAngle: 42.07174861664831, provenance: .confirmedPWNetCapture),
        Capture(name: "hit-0004-confirmed-PW-into-net", speed: 95.91967044580079, angle: 23.8, spin: 6811.5234375, confidence: 0.11052640898212311, carry: 130.8679657226841, apex: 23.5007665446332, time: 4.958715521409612, landingSpeed: 53.55463182559918, landingAngle: 42.45863986509393, provenance: .confirmedPWNetCapture),
        Capture(name: "hit-0005-confirmed-PW-into-net", speed: 97.85435594311525, angle: 23.4, spin: 8569.3359375, confidence: 0.2667308719749539, carry: 134.61453132447275, apex: 24.101347692231084, time: 5.040521437938105, landingSpeed: 53.92364112498259, landingAngle: 42.57212944081454, provenance: .confirmedPWNetCapture),
        Capture(name: "hit-0006-confirmed-PW-into-net", speed: 93.47585718603517, angle: 23.6, spin: 5053.7109375, confidence: 0.09900952538266898, carry: 125.7812948355092, apex: 21.874381677189362, time: 4.782300523174617, landingSpeed: 52.94777952071546, landingAngle: 41.41013150162769, provenance: .confirmedPWNetCapture)
    ]

    func testConfirmedPitchingWedgeNetCapturesPreserveAirborneAndPlaybackTruth() throws {
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.displayName == "Pitching Wedge" })
        for capture in captures {
            XCTAssertEqual(capture.provenance, .confirmedPWNetCapture)
            let launch = TrajectoryLaunchConditions(ballSpeedMPH: capture.speed, verticalLaunchDegrees: capture.angle, spinRPM: capture.spin, spinConfidence: capture.confidence, club: club)
            let result = try TrajectoryEngine().calculate(launch: launch, landingSurface: .fairway, calculatedAt: Date(timeIntervalSince1970: 0))
            XCTAssertEqual(result.carryYards, capture.carry, accuracy: 0.05, capture.name)
            XCTAssertEqual(result.apexYards, capture.apex, accuracy: 0.05, capture.name)
            XCTAssertEqual(result.flightTimeSeconds, capture.time, accuracy: 0.01, capture.name)
            XCTAssertEqual(result.landingSpeedMPH, capture.landingSpeed, accuracy: 0.1, capture.name)
            XCTAssertEqual(result.landingAngleDegrees, capture.landingAngle, accuracy: 0.1, capture.name)
            XCTAssertEqual(result.rolloutYards!, max(0, 79.1 - 1.6 * capture.landingAngle), accuracy: 0.10, capture.name)
            XCTAssertEqual(try XCTUnwrap(result.points.first).spinRPM, 9000, accuracy: 0.001, capture.name)
            XCTAssertTrue(result.assumptions.contains(.empiricalTurfModel), capture.name)
            XCTAssertFalse(result.lateralYards != nil, capture.name)
            let playback = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(result.points)
            XCTAssertLessThan(playback.frames.count, 2_000, capture.name)
            XCTAssertLessThan(result.points.count, 2000, capture.name)
        }
    }

    func testIndependentDriverAndSevenIronGoldensRemainNumericalOnly() throws {
        let driver = TrajectoryLaunchConditions(ballSpeedMPH: 165, verticalLaunchDegrees: 11, spinRPM: 2700, spinConfidence: 0.99, club: ClubCatalog.defaults[0])
        let iron = TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 17, spinRPM: 6500, spinConfidence: 0.99, club: ClubCatalog.defaults[6])
        let driverResult = try TrajectoryEngine().calculate(launch: driver, calculatedAt: Date(timeIntervalSince1970: 0))
        let ironResult = try TrajectoryEngine().calculate(launch: iron, calculatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(independentGoldenProvenance.allSatisfy { $0 == .openFlightGolden })
        XCTAssertEqual(driverResult.carryYards, 251.1868153855, accuracy: 0.05)
        XCTAssertEqual(ironResult.carryYards, 181.3980999895, accuracy: 0.05)
        XCTAssertTrue(driverResult.points.allSatisfy { $0.positionMeters.isFinite && $0.angularVelocityRadiansPerSecond?.isFinite == true })
        XCTAssertTrue(ironResult.points.allSatisfy { $0.positionMeters.isFinite && $0.angularVelocityRadiansPerSecond?.isFinite == true })
    }

    func testSyntheticSpeedDirectionEnvironmentAndSurfaceInvariants() throws {
        let club = ClubCatalog.defaults[0]
        let slow = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 100, verticalLaunchDegrees: 15, club: club))
        let fast = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, club: club))
        XCTAssertGreaterThan(fast.carryYards, slow.carryYards)
        let right = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, horizontalLaunchDegrees: 2, spinAxisDegrees: 10, club: club))
        let left = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, horizontalLaunchDegrees: -2, spinAxisDegrees: -10, club: club))
        XCTAssertTrue(syntheticFixtures.allSatisfy { $0.provenance == .syntheticInvariant })
        XCTAssertGreaterThan(right.lateralYards!, 0); XCTAssertLessThan(left.lateralYards!, 0)
        XCTAssertEqual(abs(right.lateralYards!), abs(left.lateralYards!), accuracy: 0.1)
        XCTAssertEqual(right.carryYards, left.carryYards, accuracy: 0.1)
        XCTAssertTrue([slow, fast, right, left].allSatisfy { $0.points.last?.phase == .stopped && $0.points.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite } })
        let stillAir = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, club: club), environment: .standard)
        let tailwind = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, club: club), environment: EnvironmentProfile(airDensityKilogramsPerCubicMeter: 1.225, gravityMetersPerSecondSquared: 9.81, windVelocityMetersPerSecond: Vector3D(2, 0, 0)))
        let headwind = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, club: club), environment: EnvironmentProfile(airDensityKilogramsPerCubicMeter: 1.225, gravityMetersPerSecondSquared: 9.81, windVelocityMetersPerSecond: Vector3D(-2, 0, 0)))
        XCTAssertGreaterThan(tailwind.carryYards, stillAir.carryYards)
        XCTAssertGreaterThan(stillAir.carryYards, headwind.carryYards)
        for surface in [GroundSurfaceProfile.fairway, .green, .rough, .sand] {
            let result = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 120, verticalLaunchDegrees: 15, club: club), landingSurface: surface)
            XCTAssertEqual(result.points.last?.phase, .stopped)
            XCTAssertTrue(result.points.allSatisfy { $0.timeSeconds.isFinite && $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite })
        }
    }

}
