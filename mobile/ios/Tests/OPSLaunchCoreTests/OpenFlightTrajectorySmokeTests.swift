import Foundation
import XCTest
@testable import OPSLaunchCore

final class OpenFlightTrajectorySmokeTests: XCTestCase {
    private struct OpenFlightShotVector {
        let name: String
        let ballSpeedMPH: Double
        let verticalLaunchDegrees: Double
        let experimentalSpinRPM: Double
        let spinConfidence: Double
        let carryYards: Double
        let apexYards: Double
        let flightTimeSeconds: Double
        let landingSpeedMPH: Double
        let landingAngleDegrees: Double
    }

    private let shots = [
        OpenFlightShotVector(name: "hit-0003", ballSpeedMPH: 91.94847389868166, verticalLaunchDegrees: 24.5, experimentalSpinRPM: 6372.0703125, spinConfidence: 0.29666850652422677, carryYards: 123.1009879034319, apexYards: 22.106283436154868, flightTimeSeconds: 4.77525966118079, landingSpeedMPH: 52.729532121262594, landingAngleDegrees: 42.07174861664831),
        OpenFlightShotVector(name: "hit-0004", ballSpeedMPH: 95.91967044580079, verticalLaunchDegrees: 23.8, experimentalSpinRPM: 6811.5234375, spinConfidence: 0.11052640898212311, carryYards: 130.8679657226841, apexYards: 23.5007665446332, flightTimeSeconds: 4.958715521409612, landingSpeedMPH: 53.55463182559918, landingAngleDegrees: 42.45863986509393),
        OpenFlightShotVector(name: "hit-0005", ballSpeedMPH: 97.85435594311525, verticalLaunchDegrees: 23.4, experimentalSpinRPM: 8569.3359375, spinConfidence: 0.2667308719749539, carryYards: 134.61453132447275, apexYards: 24.101347692231084, flightTimeSeconds: 5.040521437938105, landingSpeedMPH: 53.92364112498259, landingAngleDegrees: 42.57212944081454),
        OpenFlightShotVector(name: "hit-0006", ballSpeedMPH: 93.47585718603517, verticalLaunchDegrees: 23.6, experimentalSpinRPM: 5053.7109375, spinConfidence: 0.09900952538266898, carryYards: 125.7812948355092, apexYards: 21.874381677189362, flightTimeSeconds: 4.782300523174617, landingSpeedMPH: 52.94777952071546, landingAngleDegrees: 41.41013150162769)
    ]

    func testKnownGoodOpenFlightShotsMatchAirborneReferenceMetrics() throws {
        guard let club = ClubCatalog.defaults.first(where: { $0.displayName == "Pitching Wedge" }) else {
            XCTFail("Pitching Wedge is missing from ClubCatalog.defaults")
            return
        }

        let engine = TrajectoryEngine()
        let calculatedAt = Date(timeIntervalSince1970: 0)
        for shot in shots {
            let launch = TrajectoryLaunchConditions(
                ballSpeedMPH: shot.ballSpeedMPH,
                verticalLaunchDegrees: shot.verticalLaunchDegrees,
                spinRPM: shot.experimentalSpinRPM,
                spinConfidence: shot.spinConfidence,
                club: club
            )
            let result = try engine.calculate(launch: launch, environment: .standard, landingSurface: .fairway, calculatedAt: calculatedAt)

            XCTAssertEqual(result.carryYards, shot.carryYards, accuracy: 0.05, "\(shot.name) carry")
            XCTAssertEqual(result.apexYards, shot.apexYards, accuracy: 0.05, "\(shot.name) apex")
            XCTAssertEqual(result.flightTimeSeconds, shot.flightTimeSeconds, accuracy: 0.01, "\(shot.name) flight time")
            XCTAssertEqual(result.landingSpeedMPH, shot.landingSpeedMPH, accuracy: 0.1, "\(shot.name) landing speed")
            XCTAssertEqual(result.landingAngleDegrees, shot.landingAngleDegrees, accuracy: 0.1, "\(shot.name) landing angle")
            XCTAssertEqual(result.points.first?.spinRPM ?? .nan, 9000, accuracy: 0.001, "\(shot.name) low-confidence spin fallback")
            XCTAssertTrue(result.assumptions.contains(.clubTypicalSpin), "\(shot.name) missing clubTypicalSpin assumption")
            XCTAssertTrue(result.assumptions.contains(.centeredHorizontalLaunch), "\(shot.name) missing centeredHorizontalLaunch assumption")
            XCTAssertTrue(result.assumptions.contains(.zeroSpinAxis), "\(shot.name) missing zeroSpinAxis assumption")
            XCTAssertTrue(result.assumptions.contains(.standardAtmosphere), "\(shot.name) missing standardAtmosphere assumption")
            XCTAssertTrue(result.assumptions.contains(.empiricalTurfModel), "\(shot.name) missing empiricalTurfModel assumption")
            XCTAssertNil(result.lateralYards, "\(shot.name) lateral output must remain honest when launch direction is absent")
        }
    }

    func testKnownGoodOpenFlightShotsProduceFiniteRenderablePaths() throws {
        guard let club = ClubCatalog.defaults.first(where: { $0.displayName == "Pitching Wedge" }) else {
            XCTFail("Pitching Wedge is missing from ClubCatalog.defaults")
            return
        }

        let phaseOrder: [TrajectoryPhase: Int] = [.flight: 0, .bounce: 1, .roll: 2, .stopped: 3]
        let engine = TrajectoryEngine()
        for shot in shots {
            let launch = TrajectoryLaunchConditions(
                ballSpeedMPH: shot.ballSpeedMPH,
                verticalLaunchDegrees: shot.verticalLaunchDegrees,
                spinRPM: shot.experimentalSpinRPM,
                spinConfidence: shot.spinConfidence,
                club: club
            )
            let result = try engine.calculate(launch: launch, environment: .standard, landingSurface: .fairway, calculatedAt: Date(timeIntervalSince1970: 0))
            let points = result.points

            XCTAssertGreaterThanOrEqual(points.count, 2, "\(shot.name) path must contain at least two points")
            guard let first = points.first, let last = points.last else { continue }
            XCTAssertEqual(first.phase, .flight, "\(shot.name) path must start in flight")
            XCTAssertEqual(last.phase, .stopped, "\(shot.name) path must end stopped")
            XCTAssertEqual(first.timeSeconds, 0, accuracy: 0, "\(shot.name) path must start at t=0")
            XCTAssertLessThanOrEqual(points.count, 5_000 + points.filter { $0.phase == .flight }.count, "\(shot.name) path exceeds the ground ceiling plus airborne samples")

            var priorTime = -Double.infinity
            var priorPhase = -1
            var priorDownrange = first.positionMeters.x
            var groundInteractionStarted = false
            for point in points {
                XCTAssertTrue(point.timeSeconds.isFinite, "\(shot.name) contains non-finite timestamp")
                XCTAssertTrue(point.positionMeters.isFinite, "\(shot.name) contains non-finite position")
                XCTAssertTrue(point.velocityMetersPerSecond.isFinite, "\(shot.name) contains non-finite velocity")
                XCTAssertTrue(point.spinRPM.isFinite, "\(shot.name) contains non-finite spin")
                if let omega = point.angularVelocityRadiansPerSecond {
                    XCTAssertEqual(point.spinRPM, omega.magnitude * 60 / (2 * .pi), accuracy: 1e-9, "\(shot.name) scalar/vector spin mismatch")
                } else {
                    XCTFail("\(shot.name) newly generated point is missing angular velocity")
                }
                XCTAssertGreaterThan(point.timeSeconds, priorTime, "\(shot.name) timestamps must be strictly increasing")
                priorTime = point.timeSeconds

                let phase = phaseOrder[point.phase]!
                XCTAssertGreaterThanOrEqual(phase, priorPhase, "\(shot.name) phases must remain ordered")
                if point.phase != .flight { groundInteractionStarted = true }
                XCTAssertFalse(groundInteractionStarted && point.phase == .flight, "\(shot.name) cannot return to flight after ground interaction")
                XCTAssertGreaterThanOrEqual(point.positionMeters.x, priorDownrange - 1e-9, "\(shot.name) normal fairway path must not backtrack downrange")
                priorDownrange = point.positionMeters.x
                priorPhase = phase
            }

            XCTAssertEqual(last.positionMeters.z, 0, accuracy: 0, "\(shot.name) final height must be exactly zero")
            XCTAssertLessThan(last.velocityMetersPerSecond.horizontalMagnitude, 0.05, "\(shot.name) final horizontal speed must be below stopping threshold")
            XCTAssertGreaterThan(result.carryYards, 0, "\(shot.name) carry must be positive")
            let expectedRollout = max(0, 79.1 - 1.6 * shot.landingAngleDegrees)
            XCTAssertEqual(result.rolloutYards ?? .nan, expectedRollout, accuracy: 0.10, "\(shot.name) fairway rollout")
            XCTAssertGreaterThan(result.totalYards ?? 0, result.carryYards, "\(shot.name) total distance must exceed carry")
        }
    }
}
