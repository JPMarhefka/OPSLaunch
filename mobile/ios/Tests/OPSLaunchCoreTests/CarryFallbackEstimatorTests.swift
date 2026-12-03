// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore

final class CarryFallbackEstimatorTests: XCTestCase {
    private func club(_ name: String, _ category: ClubCategory, _ number: Int? = nil, _ loft: Double? = nil) -> ClubProfile {
        ClubProfile(displayName: name, category: category, number: number, loftDegrees: loft)
    }

    func testPinnedBinary64RoundingAndPriorTable() throws {
        let cases: [(ClubProfile, Double, Double)] = [
            (club("Driver", .wood), 150, 9.9), (club("renamed", .iron, 7), 110, 17.5),
            (club("renamed", .wood, 3), 135, 12.5), (club("renamed", .wood, 5), 128, 14), (club("renamed", .wood, 7), 122, 15.5),
            (club("renamed", .hybrid, 3), 123, 13.5), (club("renamed", .hybrid, 5), 118, 15), (club("renamed", .hybrid, 7), 112, 16.5), (club("renamed", .hybrid, 9), 106, 18),
            (club("renamed", .iron, 2), 120, 13), (club("renamed", .iron, 3), 118, 14.5), (club("renamed", .iron, 4), 114, 16), (club("renamed", .iron, 5), 110, 17.5),
            (club("renamed", .iron, 6), 105, 19), (club("renamed", .iron, 7), 100, 20.5), (club("renamed", .iron, 8), 94, 23), (club("renamed", .iron, 9), 88, 25.5),
            (club("PW", .wedge), 82, 28), (club("Gap Wedge", .wedge), 76, 30), (club("renamed", .wedge, nil, 56), 73, 32), (club("renamed", .wedge, nil, 60), 70, 35),
            (club("renamed", .wood, nil, 10.5), 143, 11), (club("Driver", .wood), 210, 5)
        ]
        for (club, speed, expected) in cases {
            let result = try XCTUnwrap(CarryFallbackEstimator.estimate(ballSpeedMPH: speed, club: club), "\(club.displayName) \(speed)")
            XCTAssertEqual(result.assumedVerticalLaunchDegrees, expected, "\(club.displayName) \(speed)")
        }
    }

    func testRejectsInvalidAndUnsupportedInputs() {
        let iron = club("7-Iron", .iron, 7)
        for speed in [Double.nan, .infinity, -.infinity, 14.999, 210.001] {
            XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: speed, club: iron))
        }
        for unsupported in [club("Driver", .custom), club("Putter", .putter), club("unknown", .wood), club("6-Wood", .wood, 6), club("4-Hybrid", .hybrid, 4), club("1-Iron", .iron, 1), club("unknown", .wedge, nil, 61)] {
            XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 100, club: unsupported), unsupported.displayName)
        }
        let invalidEnvironment = EnvironmentProfile(airDensityKilogramsPerCubicMeter: 0, gravityMetersPerSecondSquared: 9.81)
        XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 100, club: iron, environment: invalidEnvironment))
        XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 100, club: iron, geometryRevision: 0))
        XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 100, club: iron, triggerReason: " \n"))
        XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 100, club: iron, triggerReason: String(repeating: "x", count: 257)))
        XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 100, club: iron, calculatedAt: Date(timeIntervalSince1970: .infinity)))
        XCTAssertNotNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 15, club: iron))
        XCTAssertNotNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 210, club: iron))
    }

    func testMatchesActualTrajectoryAndRecordsItsSpinAndAssumptions() throws {
        let iron = club("7-Iron", .iron, 7)
        let date = Date(timeIntervalSince1970: 1234)
        let assumed = VerticalLaunchEstimate(degrees: 17.5, confidence: 0.2, source: .clubPrior, modelVersion: "ops-openflight-club-speed-fallback-v1", geometryRevision: 4)
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 110, verticalLaunchDegrees: 17.5, spinRPM: 7200, spinConfidence: Double(Float(0.7)), verticalLaunchEstimate: assumed, club: iron)
        let trajectory = try TrajectoryEngine().calculate(launch: launch, calculatedAt: date)
        let fallback = try XCTUnwrap(CarryFallbackEstimator.estimate(ballSpeedMPH: 110, club: iron, geometryRevision: 4, spinRPM: 7200, spinConfidence: Double(Float(0.7)), triggerReason: "weak_fit", calculatedAt: date))
        XCTAssertEqual(fallback.carryYards, trajectory.carryYards, accuracy: 1e-12)
        XCTAssertEqual(fallback.spinRPMUsed, try XCTUnwrap(trajectory.points.first).spinRPM)
        XCTAssertEqual(fallback.spinSource, "sensor_derived")
        XCTAssertTrue(fallback.assumptions.contains(TrajectoryAssumption(rawValue: "clubSpeedLaunchPrior")))
        XCTAssertTrue(fallback.assumptions.contains(.sensorDerivedSpin))
        XCTAssertTrue(trajectory.assumptions.allSatisfy { fallback.assumptions.contains($0) })
        XCTAssertEqual(fallback.confidence, 0.2)
        XCTAssertEqual(fallback.triggerReason, "weak_fit")
        XCTAssertEqual(fallback.calculatedAt, date)
        XCTAssertEqual(fallback.modelVersion, "ops-openflight-club-speed-fallback-v1")
        XCTAssertEqual(fallback.source, "club_speed_prior")
        XCTAssertEqual(fallback.referenceRevision, "45b5474d5c2cdede03fc582b71facdb7d4970a71")
        XCTAssertEqual(try JSONDecoder().decode(CarryFallbackEstimate.self, from: JSONEncoder().encode(fallback)), fallback)
    }

    func testWireFloatSpinThresholdAndInvalidSpinUseEnginePrior() throws {
        let iron = club("7-Iron", .iron, 7)
        let threshold = Float(0.7)
        let accepted = try XCTUnwrap(CarryFallbackEstimator.estimate(ballSpeedMPH: 110, club: iron, spinRPM: 7200, spinConfidence: Double(threshold)))
        XCTAssertEqual(accepted.spinRPMUsed, 7200)
        XCTAssertEqual(accepted.spinSource, "sensor_derived")
        for (rpm, confidence) in [(7200.0, Double(threshold.nextDown)), (.nan, 0.9), (-1, 0.9), (7200, .nan)] {
            let fallback = try XCTUnwrap(CarryFallbackEstimator.estimate(ballSpeedMPH: 110, club: iron, spinRPM: rpm, spinConfidence: confidence))
            XCTAssertEqual(fallback.spinRPMUsed, 6500)
            XCTAssertEqual(fallback.spinSource, "club_prior")
            XCTAssertTrue(fallback.assumptions.contains(.clubTypicalSpin))
            XCTAssertFalse(fallback.assumptions.contains(.sensorDerivedSpin))
        }
    }
    func testUnknownWoodRequiresPositiveFiniteDriverLoft() {
        for loft in [-1.0, 0.0, Double.nan, Double.infinity] {
            XCTAssertNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 150, club: club("Unknown wood", .wood, nil, loft)))
        }
        XCTAssertNotNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 150, club: club("Driver", .wood, nil, nil)))
    }

    func testSelectableCustomWedgeInterpolatesAndClampsKnownPriorAnchors() throws {
        let custom54 = club("Custom wedge", .wedge, nil, 54)
        let prior54 = try XCTUnwrap(CarryFallbackEstimator.launchPrior(ballSpeedMPH: 74.5, club: custom54))
        XCTAssertEqual(prior54.degrees, 31.2, accuracy: 0.0001)
        XCTAssertNotNil(CarryFallbackEstimator.estimate(ballSpeedMPH: 81, club: custom54))

        let custom42 = club("Custom wedge", .wedge, nil, 42)
        let prior42 = try XCTUnwrap(CarryFallbackEstimator.launchPrior(ballSpeedMPH: 82, club: custom42))
        XCTAssertEqual(prior42.degrees, 28, accuracy: 0.0001)

        let known56 = club("Renamed", .wedge, nil, 56)
        let prior56 = try XCTUnwrap(CarryFallbackEstimator.launchPrior(ballSpeedMPH: 73, club: known56))
        XCTAssertEqual(prior56.degrees, 32, accuracy: 0.0001)
    }

}
