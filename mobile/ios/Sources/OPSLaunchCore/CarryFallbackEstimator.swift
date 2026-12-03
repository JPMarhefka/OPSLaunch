// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A scalar estimate based on an assumed angle, not accepted angle evidence.
public struct CarryFallbackEstimate: Codable, Equatable, Sendable {
    public let carryYards: Double
    public let assumedVerticalLaunchDegrees: Double
    public let confidence: Double
    public let modelVersion: String
    public let source: String
    public let referenceRevision: String
    public let triggerReason: String
    public let calculatedAt: Date
    public let spinRPMUsed: Double
    public let spinSource: String
    public let assumptions: [TrajectoryAssumption]
    public let environment: EnvironmentProfile
}

public enum CarryFallbackEstimator {
    private static let modelVersion = "ops-openflight-club-speed-fallback-v1"
    private static let revision = "45b5474d5c2cdede03fc582b71facdb7d4970a71"
    private typealias Prior = (baseline: Double, speed: Double, coefficient: Double)

    /// The speed/club angle prior is adapted from OpenFlight (AGPL-3.0),
    /// server.py:522–578 and clubs/physics.py:85–110 at `revision` above:
    /// https://github.com/open-flight/openflight/tree/45b5474d5c2cdede03fc582b71facdb7d4970a71
    /// Club speed and low-confidence spin adjustments are deliberately omitted.
    public static func estimate(ballSpeedMPH: Double, club: ClubProfile,
        environment: EnvironmentProfile = .standard, geometryRevision: Int = 1,
        spinRPM: Double? = nil, spinConfidence: Double? = nil,
        triggerReason: String = "angle_evidence_unavailable",
        calculatedAt: Date = Date()) -> CarryFallbackEstimate? {
        guard ballSpeedMPH.isFinite, (15...210).contains(ballSpeedMPH),
              geometryRevision > 0, calculatedAt.timeIntervalSince1970.isFinite,
              !triggerReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              triggerReason.utf8.count <= 256,
              environment.airDensityKilogramsPerCubicMeter.isFinite,
              environment.airDensityKilogramsPerCubicMeter > 0,
              environment.gravityMetersPerSecondSquared.isFinite,
              environment.gravityMetersPerSecondSquared > 0,
              environment.windVelocityMetersPerSecond.isFinite,
              let prior = prior(for: club) else { return nil }

        let rawAngle = prior.baseline - (ballSpeedMPH - prior.speed) * prior.coefficient
        let angle = rawAngle <= 5 ? 5 : roundedToTenth(rawAngle)
        let estimate = VerticalLaunchEstimate(degrees: angle, confidence: 0.2,
            source: .clubPrior, modelVersion: modelVersion, geometryRevision: geometryRevision)
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: ballSpeedMPH,
            verticalLaunchDegrees: angle, spinRPM: spinRPM, spinConfidence: spinConfidence,
            verticalLaunchEstimate: estimate, club: club)
        guard let trajectory = try? TrajectoryEngine().calculate(launch: launch, environment: environment, calculatedAt: calculatedAt),
              trajectory.carryYards.isFinite, let initialSpin = trajectory.points.first?.spinRPM, initialSpin.isFinite else { return nil }
        let qualified = spinRPM.map { $0.isFinite && $0 > 0 } == true &&
            spinConfidence.map(SensorSpinContract.qualifiesConfidence) == true
        var assumptions = trajectory.assumptions
        assumptions.append(TrajectoryAssumption(rawValue: "clubSpeedLaunchPrior"))
        if qualified { assumptions.append(.sensorDerivedSpin) }
        return CarryFallbackEstimate(carryYards: trajectory.carryYards,
            assumedVerticalLaunchDegrees: angle, confidence: 0.2, modelVersion: modelVersion,
            source: "club_speed_prior", referenceRevision: revision, triggerReason: triggerReason,
            calculatedAt: calculatedAt, spinRPMUsed: initialSpin,
            spinSource: qualified ? "sensor_derived" : "club_prior", assumptions: assumptions,
            environment: environment)
    }

    /// Frozen OpenFlight club/speed prior shared by the opt-in I/Q flight
    /// path.  This exposes only the immutable angle input; it does not expose
    /// a fallback estimate or recover a rejected ball speed.
    public static func launchPrior(ballSpeedMPH: Double, club: ClubProfile) -> (degrees: Double, modelVersion: String)? {
        guard ballSpeedMPH.isFinite, (15...210).contains(ballSpeedMPH),
              let prior = prior(for: club) else { return nil }
        let raw = prior.baseline - (ballSpeedMPH - prior.speed) * prior.coefficient
        let angle = raw <= 5 ? 5 : roundedToTenth(raw)
        return (angle, modelVersion)
    }

    // Recover the error in the scaled product with fused multiply-add. This
    // keeps a binary64 value just below a decimal tie from becoming an exact
    // tie when multiplied by ten, and uses ties-to-even for exact ties.
    private static func roundedToTenth(_ value: Double) -> Double {
        let scaled = value * 10
        let lower = floor(scaled)
        let fraction = scaled - lower
        let error = (-scaled).addingProduct(value, 10)
        let roundUp = fraction > 0.5 || (fraction == 0.5 &&
            (error > 0 || (error == 0 && lower.truncatingRemainder(dividingBy: 2) != 0)))
        return (lower + (roundUp ? 1 : 0)) / 10
    }

    private static func prior(for club: ClubProfile) -> Prior? {
        switch club.category {
        case .wood:
            if let number = club.number {
                switch number {
                case 3: return (12.5, 135, 0.18)
                case 5: return (14, 128, 0.20)
                case 7: return (15.5, 122, 0.20)
                default: return nil
                }
            }
            let driverID = ClubCatalog.defaults[0].id
            let name = club.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard club.id == driverID || name == "driver" || (club.loftDegrees.map { $0.isFinite && $0 > 0 && $0 < 13 } == true) else { return nil }
            return (11, 143, 0.15)
        case .hybrid:
            switch club.number {
            case 3: return (13.5, 123, 0.22)
            case 5: return (15, 118, 0.22)
            case 7: return (16.5, 112, 0.25)
            case 9: return (18, 106, 0.25)
            default: return nil
            }
        case .iron:
            switch club.number {
            case 2: return (13, 120, 0.25)
            case 3: return (14.5, 118, 0.25)
            case 4: return (16, 114, 0.28)
            case 5: return (17.5, 110, 0.28)
            case 6: return (19, 105, 0.30)
            case 7: return (20.5, 100, 0.30)
            case 8: return (23, 94, 0.30)
            case 9: return (25.5, 88, 0.30)
            default: return nil
            }
        case .wedge:
            guard club.number == nil else { return nil }
            let name = club.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let defaults = ClubCatalog.defaults
            if club.id == defaults[9].id || ["pitching wedge", "pw"].contains(name) || club.loftDegrees == 46 { return (28, 82, 0.30) }
            if club.id == defaults[10].id || ["gap wedge", "gw"].contains(name) || club.loftDegrees == 50 { return (30, 76, 0.30) }
            if club.id == defaults[11].id || ["sand wedge", "sw"].contains(name) || club.loftDegrees == 56 { return (32, 73, 0.30) }
            if club.id == defaults[12].id || ["lob wedge", "lw"].contains(name) || club.loftDegrees == 60 { return (35, 70, 0.30) }
            // ClubCatalog admits exact-loft wedges from 42° through 60°.
            // Keep that selection policy explicit here: the OpenFlight prior
            // is anchored at 46° and clamps below it, while intermediate
            // selectable lofts are interpolated rather than fabricated as a
            // new named-club constant.
            guard let loft = club.loftDegrees, loft.isFinite, (42...60).contains(loft) else { return nil }
            let clamped = min(60, max(46, loft))
            let lower: Prior
            let upper: Prior
            switch clamped {
            case ..<50:
                lower = (28, 82, 0.30); upper = (30, 76, 0.30)
                return interpolate(lower, upper, fraction: (clamped - 46) / 4)
            case ..<56:
                lower = (30, 76, 0.30); upper = (32, 73, 0.30)
                return interpolate(lower, upper, fraction: (clamped - 50) / 6)
            default:
                lower = (32, 73, 0.30); upper = (35, 70, 0.30)
                return interpolate(lower, upper, fraction: (clamped - 56) / 4)
            }
        case .putter, .custom:
            return nil
        }
    }

    private static func interpolate(_ lower: Prior, _ upper: Prior, fraction: Double) -> Prior {
        let t = min(1, max(0, fraction))
        return (lower.baseline + (upper.baseline - lower.baseline) * t,
                lower.speed + (upper.speed - lower.speed) * t,
                lower.coefficient + (upper.coefficient - lower.coefficient) * t)
    }
}
