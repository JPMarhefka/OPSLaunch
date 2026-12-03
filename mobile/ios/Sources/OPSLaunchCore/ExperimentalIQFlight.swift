// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum ExperimentalIQFlight {
    public static let modelVersion = "ops-experimental-iq-flight-v1"
    /// Provenance used when a compact packet, rather than a phone raw capture,
    /// supplied the accepted ball speed. This is deliberately not a phone
    /// variant label: the ESP ran the support-3 processor and the phone only
    /// applies the existing prior-based trajectory model.
    public static let compactDeviceProvenance = "device_compact_iq-v1"

    /// Calculate phone-side flight only from an accepted I/Q variant.  The
    /// club and environment are caller-owned snapshots; no current setting is
    /// consulted here, so a later correction cannot rewrite an old shot.
    public static func calculate(analysis: ExperimentalIQAnalysis,
                                 variant: ExperimentalIQVariantID,
                                 club: ClubProfile,
                                 environment: EnvironmentProfile = .standard,
                                 landingSurface: GroundSurfaceProfile = .fairway,
                                 calculatedAt: Date = Date()) -> ExperimentalIQFlightResult? {
        guard let result = analysis.variant(variant),
              result.decision == .accepted,
              let speed = result.acceptedBallMPH,
              speed.isFinite, (15...210).contains(speed),
              environment.airDensityKilogramsPerCubicMeter.isFinite,
              environment.airDensityKilogramsPerCubicMeter > 0,
              environment.gravityMetersPerSecondSquared.isFinite,
              environment.gravityMetersPerSecondSquared > 0,
              environment.windVelocityMetersPerSecond.isFinite,
              landingSurface.isValid,
              let prior = CarryFallbackEstimator.launchPrior(ballSpeedMPH: speed, club: club) else {
            return nil
        }
        let estimate = VerticalLaunchEstimate(
            degrees: prior.degrees, confidence: 0.2, source: .clubPrior,
            modelVersion: modelVersion, geometryRevision: 1)
        let launch = TrajectoryLaunchConditions(
            ballSpeedMPH: speed, verticalLaunchDegrees: prior.degrees,
            horizontalLaunchDegrees: nil, spinRPM: nil, spinConfidence: nil,
            spinAxisDegrees: nil, verticalLaunchEstimate: estimate, club: club)
        guard let trajectory = try? TrajectoryEngine().calculate(
            launch: launch, environment: environment,
            landingSurface: landingSurface, calculatedAt: calculatedAt),
              trajectory.carryYards.isFinite,
              let total = trajectory.totalYards, total.isFinite,
              let initialSpin = trajectory.points.first?.spinRPM, initialSpin.isFinite else {
            return nil
        }
        let assumptions = [
            "accepted_iq_variant:\(variant.rawValue)",
            "club_speed_launch_prior",
            "club_prior_vertical_angle",
            "club_prior_spin",
            "horizontal_launch_unavailable_assumed_zero",
            "spin_axis_unavailable_assumed_zero",
            "ground_surface:\(landingSurface.kind.rawValue)",
            "environment_snapshot"
        ]
        return ExperimentalIQFlightResult(
            variant: variant, sourceSpeedMPH: speed,
            clubPriorAngleDegrees: prior.degrees,
            angleSource: "club_speed_launch_prior",
            spinRPM: initialSpin, spinSource: "club_prior",
            horizontalLaunchDegrees: nil, spinAxisDegrees: nil,
            environment: environment, landingSurface: landingSurface.kind,
            assumptions: assumptions, modelVersion: modelVersion,
            calculatedAt: calculatedAt, trajectory: trajectory,
            sourceProvenance: "phone_raw_experimental")
    }

    /// Calculate the normal app flight from a compact device-I/Q result. The
    /// packet contains no measured vertical angle or spin axis, so this uses
    /// the same frozen club/speed priors as the existing experimental flight
    /// path and records that omission in the result. It intentionally does
    /// not inspect the raw-capture setting: a valid compact result is ready
    /// even when raw diagnostics are disabled or still pending.
    public static func calculate(compactBallSpeedMPH speed: Double,
                                 compactClubSpeedMPH clubSpeed: Double? = nil,
                                 club: ClubProfile,
                                 profile: LaunchAnalysisProfile,
                                 landingSurface: GroundSurfaceProfile = .fairway,
                                 calculatedAt: Date = Date()) -> ExperimentalIQFlightResult? {
        guard profile.isValid,
              speed.isFinite, (15...210).contains(speed),
              environmentIsValid(profile.environment),
              landingSurface.isValid,
              let prior = CarryFallbackEstimator.launchPrior(ballSpeedMPH: speed, club: club) else {
            return nil
        }
        let estimate = VerticalLaunchEstimate(
            degrees: prior.degrees, confidence: 0.2, source: .clubPrior,
            modelVersion: modelVersion, geometryRevision: profile.geometry.geometryRevision)
        let launch = TrajectoryLaunchConditions(
            ballSpeedMPH: speed, verticalLaunchDegrees: prior.degrees,
            horizontalLaunchDegrees: nil, spinRPM: nil, spinConfidence: nil,
            spinAxisDegrees: nil, verticalLaunchEstimate: estimate, club: club)
        guard let trajectory = try? TrajectoryEngine().calculate(
            launch: launch, environment: profile.environment,
            landingSurface: landingSurface, calculatedAt: calculatedAt),
              trajectory.carryYards.isFinite,
              let total = trajectory.totalYards, total.isFinite,
              let initialSpin = trajectory.points.first?.spinRPM, initialSpin.isFinite else {
            return nil
        }
        var assumptions = [
            "device_compact_iq_v1",
            "ops_source_ops243_iq",
            "device_support3_ball_speed",
            "club_speed_metric_optional",
            "club_speed_launch_prior",
            "club_prior_vertical_angle",
            "club_prior_spin",
            "angle_evidence_unavailable",
            "horizontal_launch_unavailable_assumed_zero",
            "spin_axis_unavailable_assumed_zero",
            "user_geometry_revision:\(profile.geometry.geometryRevision)",
            "ground_surface:\(landingSurface.kind.rawValue)",
            "environment_snapshot"
        ]
        if let clubSpeed, clubSpeed.isFinite, clubSpeed > 0 {
            assumptions.append("device_compact_iq_club_speed:\(String(format: "%.3f", clubSpeed))mph")
        } else {
            assumptions.append("device_compact_iq_club_speed_unavailable")
        }
        return ExperimentalIQFlightResult(
            variant: .support3, sourceSpeedMPH: speed,
            clubPriorAngleDegrees: prior.degrees,
            angleSource: "club_speed_launch_prior",
            spinRPM: initialSpin, spinSource: "club_prior",
            horizontalLaunchDegrees: nil, spinAxisDegrees: nil,
            environment: profile.environment, landingSurface: landingSurface.kind,
            assumptions: assumptions, modelVersion: modelVersion,
            calculatedAt: calculatedAt, trajectory: trajectory,
            sourceProvenance: compactDeviceProvenance)
    }

    private static func environmentIsValid(_ environment: EnvironmentProfile) -> Bool {
        environment.airDensityKilogramsPerCubicMeter.isFinite &&
            environment.airDensityKilogramsPerCubicMeter > 0 &&
            environment.gravityMetersPerSecondSquared.isFinite &&
            environment.gravityMetersPerSecondSquared > 0 &&
            environment.windVelocityMetersPerSecond.isFinite
    }
}

