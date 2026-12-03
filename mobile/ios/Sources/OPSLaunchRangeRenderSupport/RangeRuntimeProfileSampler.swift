// SPDX-License-Identifier: AGPL-3.0-or-later

/// Classification shared by the DEBUG app profiler and portable XCTest
/// fixtures.  Lifecycle state is supplied by the app layer because the
/// support package intentionally has no UIKit dependency.
public enum RangeRuntimeProfilePhase: String, Codable, Equatable, Sendable {
    case warmup
    case inactive
    case resume
    case hitch
    case invalid
    case active
}

public struct RangeRuntimeProfileDecision: Equatable, Sendable {
    public let phase: RangeRuntimeProfilePhase
    public let includeInCadence: Bool
    public let isHitch: Bool
    /// Positive monotonic callback interval used by cadence aggregates. The
    /// RealityKit event delta remains a separate diagnostic field at the app
    /// layer because it can report a nominal simulation step during a delayed
    /// callback.
    public let cadenceIntervalSeconds: Double?

    public init(phase: RangeRuntimeProfilePhase,
                includeInCadence: Bool,
                isHitch: Bool,
                cadenceIntervalSeconds: Double? = nil) {
        self.phase = phase
        self.includeInCadence = includeInCadence
        self.isHitch = isHitch
        self.cadenceIntervalSeconds = cadenceIntervalSeconds
    }
}

public enum RangeRuntimeProfileSampler {
    public static let defaultGapThresholdSeconds = 0.25

    /// Classifies one observed SceneEvents.Update interval.
    ///
    /// A long foreground interval is a measured hitch and remains in cadence
    /// statistics. Only explicit lifecycle inactivity/resume intervals are
    /// excluded. Invalid/non-positive deltas remain visible in the receipt but
    /// cannot contribute a cadence statistic.
    public static func classify(deltaTime: Double,
                                callbackGap: Double,
                                warmup: Bool,
                                lifecycleInactive: Bool,
                                resumePending: Bool,
                                gapThresholdSeconds: Double = defaultGapThresholdSeconds) -> RangeRuntimeProfileDecision {
        let threshold = gapThresholdSeconds.isFinite && gapThresholdSeconds > 0
            ? gapThresholdSeconds
            : defaultGapThresholdSeconds
        if lifecycleInactive {
            return RangeRuntimeProfileDecision(phase: .inactive, includeInCadence: false, isHitch: false)
        }
        if resumePending {
            return RangeRuntimeProfileDecision(phase: .resume, includeInCadence: false, isHitch: false)
        }
        if warmup {
            return RangeRuntimeProfileDecision(phase: .warmup, includeInCadence: false, isHitch: false)
        }
        guard deltaTime.isFinite, deltaTime > 0,
              callbackGap.isFinite, callbackGap > 0 else {
            return RangeRuntimeProfileDecision(phase: .invalid, includeInCadence: false, isHitch: false)
        }
        if deltaTime > threshold || callbackGap > threshold {
            return RangeRuntimeProfileDecision(phase: .hitch,
                                               includeInCadence: true,
                                               isHitch: true,
                                               cadenceIntervalSeconds: callbackGap)
        }
        return RangeRuntimeProfileDecision(phase: .active,
                                           includeInCadence: true,
                                           isHitch: false,
                                           cadenceIntervalSeconds: callbackGap)
    }
}
