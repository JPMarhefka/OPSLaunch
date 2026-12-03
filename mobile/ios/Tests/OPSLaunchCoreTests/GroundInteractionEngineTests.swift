import Foundation
import XCTest
@testable import OPSLaunchCore

final class GroundInteractionEngineTests: XCTestCase {
    private func landing() -> TrajectoryPoint { TrajectoryPoint(timeSeconds: 5, positionMeters: Vector3D(x: 200, y: 0, z: 0), velocityMetersPerSecond: Vector3D(x: 28, y: 0, z: -18), spinRPM: 0, phase: .flight) }
    func testEmpiricalFairwayTargetMatchesIncomingAngle() throws {
        let engine = GroundInteractionEngine()
        for (horizontal, vertical) in [(28.0, -18.0), (30.0, -20.0), (24.0, -12.0)] {
            let point = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(horizontal, 0, vertical), spinRPM: 5000, phase: .flight)
            let result = try engine.simulate(landingPoint: point, surface: .fairway)
            let angle = atan2(abs(vertical), horizontal) * 180 / .pi
            let expectedMeters = max(0, 79.1 - 1.6 * angle) / 1.09361
            XCTAssertEqual(result.rolloutMeters, expectedMeters, accuracy: 1e-9)
            XCTAssertEqual(result.downrangeRolloutMeters, expectedMeters, accuracy: 1e-9)
        }
    }
    func testSurfaceBudgetsAndStops() throws {
        let e = GroundInteractionEngine()
        let point = landing()
        let fairway = try e.simulate(landingPoint: point, surface: .fairway)
        let angle = atan2(18.0, 28.0) * 180 / .pi
        let fairwayYards = max(0, 79.1 - 1.6 * angle)
        let green = try e.simulate(landingPoint: point, surface: .green)
        let clampedAngle = min(52, max(36, angle))
        let clampedSpin = min(9600, max(2800, point.spinRPM))
        let greenYards = max(0, 246 - 3.54 * clampedAngle - 0.0065 * clampedSpin) * 0.3048 * 1.09361
        let rough = try e.simulate(landingPoint: point, surface: .rough)
        let sand = try e.simulate(landingPoint: point, surface: .sand)
        XCTAssertEqual(fairway.rolloutMeters * 1.09361, fairwayYards, accuracy: 1e-9)
        XCTAssertEqual(green.rolloutMeters * 1.09361, greenYards, accuracy: 1e-9)
        XCTAssertEqual(rough.rolloutMeters * 1.09361, max(0, fairwayYards - 8.5), accuracy: 1e-9)
        XCTAssertEqual(sand.rolloutMeters * 1.09361, min(3, 0.15 * fairwayYards), accuracy: 1e-9)
        XCTAssertLessThan(rough.rolloutMeters, fairway.rolloutMeters)
        XCTAssertLessThan(sand.rolloutMeters, rough.rolloutMeters)
        XCTAssertTrue([fairway, green, rough, sand].allSatisfy { $0.points.last?.phase == .stopped })
    }
    func testImpulseUpdatesFiniteSpinAndRejectsNonfiniteAxis() throws {
        let spinningLanding = TrajectoryPoint(timeSeconds: 5, positionMeters: Vector3D(x: 200, y: 0, z: 0), velocityMetersPerSecond: Vector3D(x: 28, y: 0, z: -18), spinRPM: 5000, phase: .flight)
        let result = try GroundInteractionEngine().simulate(landingPoint: spinningLanding, surface: .fairway, spinAxisDegrees: 17)
        XCTAssertTrue(result.points.allSatisfy { $0.spinRPM.isFinite && $0.spinRPM >= 0 })
        XCTAssertTrue(result.points.allSatisfy {
            guard let omega = $0.angularVelocityRadiansPerSecond else { return false }
            return abs($0.spinRPM - omega.magnitude * 60 / (2 * .pi)) < 1e-9
        })
        XCTAssertTrue(result.points.dropFirst().contains { abs($0.spinRPM - spinningLanding.spinRPM) > 0.001 })
        let badAxis = Double.nan
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: landing(), surface: .fairway, spinAxisDegrees: badAxis)) { error in
            XCTAssertEqual(error as? TrajectoryCalculationError, .invalidSpinAxis)
        }
    }
    func testGreenFormulaClampsAngleAndSpinToDocumentedDomain() throws {
        let point = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(20, 0, -10), spinRPM: 1000, phase: .flight)
        let result = try GroundInteractionEngine().simulate(landingPoint: point, surface: .green)
        let expectedYards = (246 - 3.54 * 36 - 0.0065 * 2800) * 0.3048 * 1.09361
        XCTAssertEqual(result.rolloutMeters * 1.09361, expectedYards, accuracy: 1e-9)
    }
    func testSandUsesAtMostOneBounceContact() throws {
        let result = try GroundInteractionEngine().simulate(landingPoint: landing(), surface: .sand)
        let contacts = result.points.filter { $0.phase == .bounce && abs($0.positionMeters.z) <= 1e-9 }
        XCTAssertLessThanOrEqual(contacts.count, 1)
    }
    func testRollTransitionsToPureRollingAndStoppedSpinIsZero() throws {
        let spinningLanding = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(28, 0, -18), spinRPM: 5000, phase: .flight)
        let result = try GroundInteractionEngine().simulate(landingPoint: spinningLanding, surface: .fairway, spinAxisDegrees: 17)
        let roll = try XCTUnwrap(result.points.first { $0.phase == .roll })
        let expectedSpin = roll.velocityMetersPerSecond.horizontalMagnitude / 0.02135 * 60 / (2 * .pi)
        XCTAssertEqual(roll.spinRPM, expectedSpin, accuracy: 1e-9)
        XCTAssertTrue(result.points.filter { $0.phase == .roll }.allSatisfy { $0.spinRPM.isFinite && $0.spinRPM >= 0 })
        XCTAssertEqual(try XCTUnwrap(result.points.last).spinRPM, 0, accuracy: 1e-12)
    }
    func testRollingResistanceChangesRollTimingButNotEmpiricalEndpoint() throws {
        let low = GroundSurfaceProfile(kind: .fairway, normalRestitution: 0.28, impactFriction: 0.18, rollingResistance: 0.04, minimumBounceSpeedMetersPerSecond: 0.50)
        let high = GroundSurfaceProfile(kind: .fairway, normalRestitution: 0.28, impactFriction: 0.18, rollingResistance: 0.08, minimumBounceSpeedMetersPerSecond: 0.50)
        let lowResult = try GroundInteractionEngine().simulate(landingPoint: landing(), surface: low)
        let highResult = try GroundInteractionEngine().simulate(landingPoint: landing(), surface: high)
        XCTAssertEqual(lowResult.rolloutMeters, highResult.rolloutMeters, accuracy: 1e-9)
        let lowRoll = try XCTUnwrap(lowResult.points.first { $0.phase == .roll })
        let highRoll = try XCTUnwrap(highResult.points.first { $0.phase == .roll })
        XCTAssertLessThan(highResult.points.last!.timeSeconds - highRoll.timeSeconds, lowResult.points.last!.timeSeconds - lowRoll.timeSeconds)
    }
    func testOppositeSpinAxisSignsAreSymmetricWithoutInventedLateralForce() throws {
        let point = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(28, 0, -18), spinRPM: 5000, phase: .flight)
        let positive = try GroundInteractionEngine().simulate(landingPoint: point, surface: .fairway, spinAxisDegrees: 25)
        let negative = try GroundInteractionEngine().simulate(landingPoint: point, surface: .fairway, spinAxisDegrees: -25)
        XCTAssertEqual(positive.points.count, negative.points.count)
        XCTAssertTrue(positive.points.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite && $0.spinRPM.isFinite })
        XCTAssertTrue(negative.points.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite && $0.spinRPM.isFinite })
        XCTAssertEqual(positive.rolloutMeters, negative.rolloutMeters, accuracy: 1e-9)
        XCTAssertEqual(positive.downrangeRolloutMeters, negative.downrangeRolloutMeters, accuracy: 1e-9)
    }
    func testGroundValidation() {
        var p = landing(); p = TrajectoryPoint(timeSeconds: 0, positionMeters: Vector3D(x: 0, y: 0, z: 0.1), velocityMetersPerSecond: p.velocityMetersPerSecond, spinRPM: 0, phase: .flight)
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: p, surface: .fairway))
    }
    func testRolloutIsHorizontalDistanceForLateralAndMixedTravel() throws {
        let e = GroundInteractionEngine(); let p = TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(0, 0, 0), velocityMetersPerSecond: Vector3D(0, 10, 0), spinRPM: 1234, phase: .flight)
        let lateral = try e.simulate(landingPoint: p, surface: .sand); XCTAssertGreaterThan(lateral.rolloutMeters, 0)
        let mixed = try e.simulate(landingPoint: TrajectoryPoint(timeSeconds: 1, positionMeters: .zero, velocityMetersPerSecond: Vector3D(10, 10, -1), spinRPM: 1234, phase: .flight), surface: .sand)
        XCTAssertEqual(mixed.rolloutMeters, hypot(mixed.points.last!.positionMeters.x, mixed.points.last!.positionMeters.y), accuracy: 0.01)
        XCTAssertTrue(mixed.points.allSatisfy { $0.spinRPM.isFinite && $0.spinRPM >= 0 })
        XCTAssertEqual(mixed.rolloutMeters, hypot(mixed.points.last!.positionMeters.x, mixed.points.last!.positionMeters.y), accuracy: 0.01)
    }
    func testExplicitTwentySecondCapTerminatesWithMeasuredEndpoint() throws {
        XCTAssertEqual(try GroundInteractionEngine(maximumGroundTimeSeconds: 20).simulate(landingPoint: landing(), surface: .green).points.last?.phase, .stopped)
    }
    func testGroundSamplingBoundsDisplayPointCount() throws {
        let result = try GroundInteractionEngine(sampleIntervalSeconds: 0.05).simulate(landingPoint: landing(), surface: .green)
        XCTAssertLessThan(result.points.count, 2500)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertThrowsError(try GroundInteractionEngine(sampleIntervalSeconds: 0.0001).simulate(landingPoint: landing(), surface: .green)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidSampleInterval) }
    }
    func testPhasesAndTimestampsAreOrderedAndGroundHeightsAreValid() throws {
        let landing = self.landing(); let result = try GroundInteractionEngine().simulate(landingPoint: landing, surface: .fairway)
        XCTAssertTrue(result.points.allSatisfy { $0.timeSeconds > landing.timeSeconds && $0.positionMeters.isFinite })
        XCTAssertTrue(zip(result.points, result.points.dropFirst()).allSatisfy { $0.timeSeconds < $1.timeSeconds })
        XCTAssertTrue(result.points.filter { $0.phase == .bounce }.allSatisfy { $0.positionMeters.z >= 0 })
        XCTAssertTrue(result.points.filter { $0.phase == .roll || $0.phase == .stopped }.allSatisfy { $0.positionMeters.z == 0 })
        XCTAssertEqual(result.points.last?.phase, .stopped)
    }
    func testRejectsNonfiniteLandingMetadata() {
        let badTime = TrajectoryPoint(timeSeconds: .nan, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 10, phase: .flight)
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: badTime, surface: .fairway)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidLandingPoint) }
        let badSpin = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: -1, phase: .flight)
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: badSpin, surface: .fairway)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidLandingPoint) }
    }
    func testNearElasticCustomBounceTerminatesOrHitsTypedLimitWithoutHanging() throws {
        let custom = GroundSurfaceProfile(kind: .fairway, normalRestitution: 0.999, impactFriction: 0.1, rollingResistance: 0.1, minimumBounceSpeedMetersPerSecond: 0.00001)
        do {
            let result = try GroundInteractionEngine(maximumPointCount: 100).simulate(landingPoint: TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 500, phase: .flight), surface: custom)
            XCTAssertEqual(result.points.last?.phase, .stopped)
        } catch let error as TrajectoryCalculationError {
            XCTAssertTrue(error == .trajectoryPointLimitExceeded || error == .groundDidNotTerminate)
        }
        catch {
            XCTFail("unexpected ground error: \(error)")
        }
    }
    func testMaximumPointCountIsCallerLowerableButHardCapped() {
        XCTAssertThrowsError(try GroundInteractionEngine(maximumPointCount: 5001).simulate(landingPoint: landing(), surface: .fairway)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .trajectoryPointLimitExceeded) }
        XCTAssertThrowsError(try GroundInteractionEngine(maximumPointCount: 0).simulate(landingPoint: landing(), surface: .fairway)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .trajectoryPointLimitExceeded) }
    }
    func testUnadvancableFiniteLandingTimestampRejectsWithoutEmittingDuplicates() {
        let point = TrajectoryPoint(timeSeconds: .greatestFiniteMagnitude, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 500, phase: .flight)
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: point, surface: .fairway)) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidLandingPoint) }
    }

    func testTerrainRollFollowsHeightMeshAndSlopeDirection() throws {
        let slope = 0.01
        let uphillFloor = try TerrainTriangleMesh(vertices: [Vector3D(-1000, -1000, -10), Vector3D(1000, -1000, 10), Vector3D(-1000, 1000, -10), Vector3D(1000, 1000, 10)], indices: [0, 1, 2, 1, 3, 2])
        let downhillFloor = try TerrainTriangleMesh(vertices: [Vector3D(-1000, -1000, 10), Vector3D(1000, -1000, -10), Vector3D(-1000, 1000, 10), Vector3D(1000, 1000, -10)], indices: [0, 1, 2, 1, 3, 2])
        let sidehillFloor = try TerrainTriangleMesh(vertices: [Vector3D(-1000, -1000, -10), Vector3D(1000, -1000, -10), Vector3D(-1000, 1000, 10), Vector3D(1000, 1000, 10)], indices: [0, 1, 2, 1, 3, 2])
        let uphill = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: uphillFloor)
        let downhill = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: downhillFloor)
        let sidehill = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: sidehillFloor)
        let landing = TrajectoryPoint(timeSeconds: 1, positionMeters: .zero, velocityMetersPerSecond: Vector3D(16, 0, -8), spinRPM: 2400, phase: .flight)
        let engine = GroundInteractionEngine(sampleIntervalSeconds: 0.02)
        let flatFloor = try TerrainTriangleMesh(vertices: [Vector3D(-1000, -1000, 0), Vector3D(1000, -1000, 0), Vector3D(-1000, 1000, 0), Vector3D(1000, 1000, 0)], indices: [0, 1, 2, 1, 3, 2])
        let flat = try engine.simulate(landingPoint: landing, terrain: TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: flatFloor))
        let upResult = try engine.simulate(landingPoint: landing, terrain: uphill)
        let downResult = try engine.simulate(landingPoint: landing, terrain: downhill)
        let sideResult = try engine.simulate(landingPoint: landing, terrain: sidehill)
        XCTAssertLessThan(slope, (5.0 / 7.0) * GroundSurfaceProfile.fairway.rollingResistance)
        XCTAssertLessThan(upResult.rolloutMeters, flat.rolloutMeters)
        XCTAssertGreaterThan(downResult.rolloutMeters, flat.rolloutMeters)
        XCTAssertGreaterThan(abs(sideResult.points.last!.positionMeters.y), 1e-3)
        for result in [flat, upResult, downResult, sideResult] {
            XCTAssertTrue(result.points.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite && $0.timeSeconds.isFinite })
            XCTAssertTrue(zip(result.points, result.points.dropFirst()).allSatisfy { $0.timeSeconds < $1.timeSeconds })
        }
        XCTAssertTrue(upResult.points.filter { $0.phase == .roll || $0.phase == .stopped }.allSatisfy { abs($0.positionMeters.z - uphillFloor.height(at: TerrainPoint2D($0.positionMeters.x, $0.positionMeters.y))!) < 1e-7 })
    }

    func testChallengeRoughSlopeDoesNotGainUnboundedDownhillRollEnergy() throws {
        // Challenge terrain defaults to rough outside authored fairway/green
        // regions. A representative steep downhill triangle must remove the
        // finite post-contact roll budget without turning gravity into a new
        // source of unbounded rollout energy.
        let slope = 0.30
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-200, -100, slope * 200), Vector3D(200, -100, -slope * 200),
            Vector3D(-200, 100, slope * 200), Vector3D(200, 100, -slope * 200)
        ], indices: [0, 1, 2, 1, 3, 2])
        let terrain = TerrainContract(surfaceMap: try .uniform(.rough),
                                      floorMesh: floor,
                                      rollPolicy: .challengeGradeAware)
        let tangentSpeed = 18.0
        let landing = TrajectoryPoint(
            timeSeconds: 1,
            positionMeters: .zero,
            velocityMetersPerSecond: Vector3D(tangentSpeed, 0, -slope * tangentSpeed),
            spinRPM: 3_000,
            phase: .flight)
        let result = try GroundInteractionEngine(sampleIntervalSeconds: 0.02)
            .simulate(landingPoint: landing, terrain: terrain)
        let firstRoll = try XCTUnwrap(result.points.first { $0.phase == .roll })
        let maximumRollSpeed = result.points
            .filter { $0.phase == .roll }
            .map(\.velocityMetersPerSecond.magnitude)
            .max() ?? 0

        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertLessThanOrEqual(maximumRollSpeed, firstRoll.velocityMetersPerSecond.magnitude + 1e-6)
        XCTAssertLessThan(result.durationSeconds, 25)
        XCTAssertTrue(result.points.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite })
    }

    func testChallengeGradeAwareLeavesSubThresholdGradeOnStandardPath() throws {
        let slope = 0.05
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-200, -100, slope * 200), Vector3D(200, -100, -slope * 200),
            Vector3D(-200, 100, slope * 200), Vector3D(200, 100, -slope * 200)
        ], indices: [0, 1, 2, 1, 3, 2])
        let surfaceMap = try TerrainSurfaceMap.uniform(.rough)
        let standard = TerrainContract(surfaceMap: surfaceMap, floorMesh: floor)
        let challenge = TerrainContract(surfaceMap: surfaceMap,
                                        floorMesh: floor,
                                        rollPolicy: .challengeGradeAware)
        let landing = TrajectoryPoint(
            timeSeconds: 1,
            positionMeters: .zero,
            velocityMetersPerSecond: Vector3D(18, 0, -slope * 18),
            spinRPM: 3_000,
            phase: .flight)
        let engine = GroundInteractionEngine(sampleIntervalSeconds: 0.02)

        XCTAssertEqual(try engine.simulate(landingPoint: landing, terrain: standard),
                       try engine.simulate(landingPoint: landing, terrain: challenge))
    }

    func testTerrainRollPolicyRoundTripsAndKeepsStandardEncodingCompatible() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-10, -10, 0), Vector3D(10, -10, 0),
            Vector3D(-10, 10, 0), Vector3D(10, 10, 0)
        ], indices: [0, 1, 2, 1, 3, 2])
        let surfaceMap = try TerrainSurfaceMap.uniform(.rough)
        let standard = TerrainContract(surfaceMap: surfaceMap, floorMesh: floor)
        let challenge = TerrainContract(surfaceMap: surfaceMap, floorMesh: floor, rollPolicy: .challengeGradeAware)
        let encoder = JSONEncoder()
        let standardData = try encoder.encode(standard)
        let challengeData = try encoder.encode(challenge)
        XCTAssertFalse(String(decoding: standardData, as: UTF8.self).contains("challengeGradeAware"))
        XCTAssertTrue(String(decoding: challengeData, as: UTF8.self).contains("challengeGradeAware"))
        XCTAssertEqual(try JSONDecoder().decode(TerrainContract.self, from: challengeData), challenge)
        XCTAssertEqual(try JSONDecoder().decode(TerrainContract.self, from: standardData), standard)
    }

    func testFlatTerrainRollMatchesLegacyEmpiricalDistance() throws {
        let floor = try TerrainTriangleMesh(vertices: [Vector3D(-100, -100, 0), Vector3D(100, -100, 0), Vector3D(-100, 100, 0), Vector3D(100, 100, 0)], indices: [0, 1, 2, 1, 3, 2])
        let terrain = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: floor)
        let landing = TrajectoryPoint(timeSeconds: 1, positionMeters: .zero, velocityMetersPerSecond: Vector3D(16, 0, -8), spinRPM: 2400, phase: .flight)
        let legacy = try GroundInteractionEngine(sampleIntervalSeconds: 0.02).simulate(landingPoint: landing, surface: .fairway)
        let heightAware = try GroundInteractionEngine(sampleIntervalSeconds: 0.02).simulate(landingPoint: landing, terrain: terrain)
        XCTAssertEqual(heightAware.rolloutMeters, legacy.rolloutMeters, accuracy: 0.35)
    }

    func testHeightAwareRecontactUsesRoughFrictionWithoutAddingRollEnergy() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-100, -100, 0), Vector3D(100, -100, 0),
            Vector3D(-100, 100, 0), Vector3D(100, 100, 0)
        ], indices: [0, 1, 2, 1, 3, 2])
        let fairway = try TerrainSurfaceMap.uniform(.fairway)
        let roughRegion = try TerrainSurfaceRegion(
            id: "challenge-rough-strip",
            priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(2, -100), maximum: TerrainPoint2D(100, 100)),
            profile: .rough)
        let mixed = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [roughRegion])
        let landing = TrajectoryPoint(timeSeconds: 1,
                                      positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(28, 0, -4),
                                      spinRPM: 2_500,
                                      phase: .flight)
        let engine = GroundInteractionEngine(timeStepSeconds: 0.005, sampleIntervalSeconds: 0.02)
        let uniform = try engine.simulate(landingPoint: landing,
                                          terrain: TerrainContract(surfaceMap: fairway, floorMesh: floor))
        let strip = try engine.simulate(landingPoint: landing,
                                        terrain: TerrainContract(surfaceMap: mixed, floorMesh: floor))
        let uniformContact = try XCTUnwrap(uniform.points.first { $0.interaction == .bounceContact })
        let stripContact = try XCTUnwrap(strip.points.first { $0.interaction == .bounceContact })
        XCTAssertEqual(stripContact.timeSeconds, uniformContact.timeSeconds, accuracy: 1e-7)
        XCTAssertEqual(stripContact.positionMeters.x, uniformContact.positionMeters.x, accuracy: 1e-7)
        let uniformRoll = try XCTUnwrap(uniform.points.first { $0.phase == .roll })
        let stripRoll = try XCTUnwrap(strip.points.first { $0.phase == .roll })
        XCTAssertLessThanOrEqual(stripRoll.velocityMetersPerSecond.magnitude,
                                 uniformRoll.velocityMetersPerSecond.magnitude + 1e-7)
        XCTAssertLessThan(strip.rolloutMeters, uniform.rolloutMeters)
        XCTAssertTrue(strip.points.allSatisfy { $0.positionMeters.isFinite && $0.timeSeconds.isFinite })
        XCTAssertTrue(zip(strip.points, strip.points.dropFirst()).allSatisfy { $0.timeSeconds < $1.timeSeconds })
        XCTAssertEqual(strip.points.last?.phase, .stopped)
    }

    func testTerrainContactUsesWorldAngularVelocityWhenAimRotatesSpinAxis() throws {
        let floor = try TerrainTriangleMesh(vertices: [Vector3D(-100, -100, 0), Vector3D(100, -100, 0), Vector3D(-100, 100, 0), Vector3D(100, 100, 0)], indices: [0, 1, 2, 1, 3, 2])
        let terrain = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: floor)
        let aim = try RangeAimSolution(teeOriginMeters: .zero, flagPositionMeters: TerrainPoint2D(0, 100))
        let worldOmega = aim.worldAngularVelocity(for: Vector3D(0, -12, 0))
        let point = TrajectoryPoint(timeSeconds: 1, positionMeters: .zero, velocityMetersPerSecond: Vector3D(16, 0, -8), spinRPM: worldOmega.magnitude * 60 / (2 * .pi), phase: .flight, angularVelocityRadiansPerSecond: worldOmega)
        let result = try GroundInteractionEngine(sampleIntervalSeconds: 0.02).simulate(landingPoint: point, terrain: terrain, spinAxisDegrees: 0)
        let legacyPoint = TrajectoryPoint(timeSeconds: 1, positionMeters: .zero, velocityMetersPerSecond: point.velocityMetersPerSecond, spinRPM: point.spinRPM, phase: .flight)
        let legacyResult = try GroundInteractionEngine(sampleIntervalSeconds: 0.02).simulate(landingPoint: legacyPoint, terrain: terrain, spinAxisDegrees: 0)
        let bounce = try XCTUnwrap(result.points.first { $0.phase == .bounce })
        let legacyBounce = try XCTUnwrap(legacyResult.points.first { $0.phase == .bounce })
        XCTAssertGreaterThan(abs((bounce.angularVelocityRadiansPerSecond?.x ?? 0) - (legacyBounce.angularVelocityRadiansPerSecond?.x ?? 0)), 1e-6)
    }

    func testTerrainContractDoesNotSnapAHighBounceAtTheNominalHalfSecond() throws {
        // The downrange floor falls away under the first bounce. The physical
        // arc remains above that floor past the old 0.45 s cap; a correct
        // contact search must keep integrating until the first real crossing.
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-1000, -1000, 0), Vector3D(1000, -1000, -10),
            Vector3D(-1000, 1000, 0), Vector3D(1000, 1000, -10)
        ], indices: [0, 1, 2, 1, 3, 2])
        let terrain = TerrainContract(surfaceMap: try .uniform(.fairway), floorMesh: floor)
        let landing = TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(0, 0, -5),
                                      velocityMetersPerSecond: Vector3D(16, 0, -10),
                                      spinRPM: 2_400, phase: .flight)
        let result = try GroundInteractionEngine(timeStepSeconds: 0.005,
                                                 sampleIntervalSeconds: 0.05)
            .simulate(landingPoint: landing, terrain: terrain)
        let firstBounce = try XCTUnwrap(result.points.first(where: {
            guard $0.phase == .bounce,
                  let height = floor.height(at: TerrainPoint2D($0.positionMeters.x, $0.positionMeters.y)) else { return false }
            return abs($0.positionMeters.z - height) < 1e-7
        }))
        let floorHeight = try XCTUnwrap(floor.height(at: TerrainPoint2D(firstBounce.positionMeters.x,
                                                                         firstBounce.positionMeters.y)))
        XCTAssertEqual(firstBounce.positionMeters.z, floorHeight, accuracy: 1e-7)
        XCTAssertGreaterThan(firstBounce.timeSeconds, landing.timeSeconds + 0.46)
        XCTAssertTrue(result.points.allSatisfy {
            guard $0.phase == .bounce else { return true }
            guard let height = floor.height(at: TerrainPoint2D($0.positionMeters.x, $0.positionMeters.y)) else { return false }
            return $0.positionMeters.z >= height - 1e-7
        })
    }
    func testElasticOrZeroResistanceCustomSurfacesReject() {
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: landing(), surface: GroundSurfaceProfile(kind: .fairway, normalRestitution: 1, impactFriction: 0.1, rollingResistance: 0.1, minimumBounceSpeedMetersPerSecond: 0.1))) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidSurface) }
        XCTAssertThrowsError(try GroundInteractionEngine().simulate(landingPoint: landing(), surface: GroundSurfaceProfile(kind: .fairway, normalRestitution: 0.5, impactFriction: 0.1, rollingResistance: 0, minimumBounceSpeedMetersPerSecond: 0.1))) { XCTAssertEqual($0 as? TrajectoryCalculationError, .invalidSurface) }
    }
}
