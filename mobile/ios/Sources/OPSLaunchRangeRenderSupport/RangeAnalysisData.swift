// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public struct RangeAnalysisSample: Codable, Equatable, Sendable {
    public let timeSeconds: Double
    public let downrangeMeters: Double
    public let lateralMeters: Double
    public let heightMeters: Double
    public let phase: TrajectoryPhase

    public init(timeSeconds: Double, downrangeMeters: Double, lateralMeters: Double, heightMeters: Double, phase: TrajectoryPhase) {
        self.timeSeconds = timeSeconds
        self.downrangeMeters = downrangeMeters
        self.lateralMeters = lateralMeters
        self.heightMeters = heightMeters
        self.phase = phase
    }
}

public enum RangeAnalysisDataError: Error, Equatable, Sendable {
    case emptyPlayback
    case nonFiniteInput
}

/// Renderer-neutral chart/map data. Positions are projected into the selected
/// target's local target-line axes while retaining world-space landing anchors
/// for the map and gameplay handoff.
public struct RangeAnalysisData: Codable, Equatable, Sendable {
    public let samples: [RangeAnalysisSample]
    public let firstLandingCarryMeters: Double?
    public let apexHeightMetersRelativeToLaunch: Double?
    public let launchAngleDegrees: Double?
    public let firstLandingPositionMeters: Vector3D?
    public let finalPositionMeters: Vector3D
    /// False when the launch record did not carry a horizontal launch/spin
    /// axis. Consumers must keep lateral dispersion unavailable rather than
    /// presenting centered synthetic points as measured dispersion.
    public let lateralDataAvailable: Bool

    public init(samples: [RangeAnalysisSample], firstLandingCarryMeters: Double?, apexHeightMetersRelativeToLaunch: Double?, launchAngleDegrees: Double?, firstLandingPositionMeters: Vector3D?, finalPositionMeters: Vector3D, lateralDataAvailable: Bool = true) {
        self.samples = samples
        self.firstLandingCarryMeters = firstLandingCarryMeters
        self.apexHeightMetersRelativeToLaunch = apexHeightMetersRelativeToLaunch
        self.launchAngleDegrees = launchAngleDegrees
        self.firstLandingPositionMeters = firstLandingPositionMeters
        self.finalPositionMeters = finalPositionMeters
        self.lateralDataAvailable = lateralDataAvailable
    }

    private enum CodingKeys: String, CodingKey {
        case samples, firstLandingCarryMeters, apexHeightMetersRelativeToLaunch
        case launchAngleDegrees, firstLandingPositionMeters, finalPositionMeters
        case lateralDataAvailable
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(samples: try c.decode([RangeAnalysisSample].self, forKey: .samples),
                  firstLandingCarryMeters: try c.decodeIfPresent(Double.self, forKey: .firstLandingCarryMeters),
                  apexHeightMetersRelativeToLaunch: try c.decodeIfPresent(Double.self, forKey: .apexHeightMetersRelativeToLaunch),
                  launchAngleDegrees: try c.decodeIfPresent(Double.self, forKey: .launchAngleDegrees),
                  firstLandingPositionMeters: try c.decodeIfPresent(Vector3D.self, forKey: .firstLandingPositionMeters),
                  finalPositionMeters: try c.decode(Vector3D.self, forKey: .finalPositionMeters),
                  lateralDataAvailable: try c.decodeIfPresent(Bool.self, forKey: .lateralDataAvailable) ?? true)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(samples, forKey: .samples)
        try c.encodeIfPresent(firstLandingCarryMeters, forKey: .firstLandingCarryMeters)
        try c.encodeIfPresent(apexHeightMetersRelativeToLaunch, forKey: .apexHeightMetersRelativeToLaunch)
        try c.encodeIfPresent(launchAngleDegrees, forKey: .launchAngleDegrees)
        try c.encodeIfPresent(firstLandingPositionMeters, forKey: .firstLandingPositionMeters)
        try c.encode(finalPositionMeters, forKey: .finalPositionMeters)
        try c.encode(lateralDataAvailable, forKey: .lateralDataAvailable)
    }

    public static func build(playback: TrajectoryPlayback, aim: RangeAimSolution, lateralDataAvailable: Bool = true) throws -> Self {
        guard !playback.frames.isEmpty else { throw RangeAnalysisDataError.emptyPlayback }
        guard aim.teeOriginMeters.isFinite, aim.yawRadians.isFinite else { throw RangeAnalysisDataError.nonFiniteInput }
        guard playback.frames.allSatisfy({ $0.timeSeconds.isFinite && $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite }) else {
            throw RangeAnalysisDataError.nonFiniteInput
        }

        let cosine = cos(aim.yawRadians), sine = sin(aim.yawRadians)
        func project(_ point: Vector3D) -> (downrange: Double, lateral: Double, height: Double) {
            let dx = point.x - aim.teeOriginMeters.x
            let dy = point.y - aim.teeOriginMeters.y
            return (dx * cosine + dy * sine, -dx * sine + dy * cosine, point.z - aim.teeOriginMeters.z)
        }
        let samples = playback.frames.map { frame in
            let local = project(frame.positionMeters)
            return RangeAnalysisSample(timeSeconds: frame.timeSeconds, downrangeMeters: local.downrange, lateralMeters: local.lateral, heightMeters: local.height, phase: frame.phase)
        }
        let launchFrame = playback.frames.first!
        let landingTime = playback.events.first(where: { $0.kind == .landing })?.timeSeconds
        // A later bounce can be tagged flight by a physics engine that emits
        // an airborne hop.  The chart's apex/carry are the first-flight
        // metrics, so stop the flight window at the first landing event.
        let flight = playback.frames.filter { frame in
            guard frame.phase == .flight else { return false }
            guard let landingTime else { return true }
            return frame.timeSeconds <= landingTime + 1e-9
        }
        let firstFlight = flight.first ?? launchFrame
        let launchHorizontalSpeed = firstFlight.velocityMetersPerSecond.horizontalMagnitude
        let launchAngle = launchHorizontalSpeed > 1e-12 ? atan2(firstFlight.velocityMetersPerSecond.z, launchHorizontalSpeed) * 180 / .pi : nil
        let apex = flight.max { lhs, rhs in lhs.positionMeters.z < rhs.positionMeters.z }
        let landingEvent = playback.events.first { $0.kind == .landing }
        let firstLanding = landingEvent?.positionMeters
        let carry = firstLanding.map { project($0).downrange }
        return Self(samples: samples, firstLandingCarryMeters: carry, apexHeightMetersRelativeToLaunch: apex.map { $0.positionMeters.z - launchFrame.positionMeters.z }, launchAngleDegrees: launchAngle, firstLandingPositionMeters: firstLanding, finalPositionMeters: playback.frames.last!.positionMeters, lateralDataAvailable: lateralDataAvailable)
    }
}
