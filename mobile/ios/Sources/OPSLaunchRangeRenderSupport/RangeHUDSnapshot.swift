// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public struct RangeShotIdentity: Codable, Equatable, Hashable {
    public let deviceID: String
    public let transport: ShotTransport
    public let sequence: UInt32
    public let completedAtUS: UInt64

    public init(deviceID: String, transport: ShotTransport, sequence: UInt32, completedAtUS: UInt64) {
        self.deviceID = deviceID
        self.transport = transport
        self.sequence = sequence
        self.completedAtUS = completedAtUS
    }

    public func matches(deviceID: String, transport: ShotTransport, sequence: UInt32, completedAtUS: UInt64) -> Bool {
        self.deviceID == deviceID && self.transport == transport && self.sequence == sequence && self.completedAtUS == completedAtUS
    }
}

public enum RangeHUDMetric: String, CaseIterable, Equatable, Hashable, Sendable {
    case carry, total, ballSpeed, clubSpeed, spin, apex, smashFactor, launchAngle

    public var title: String {
        switch self {
        case .carry: return "Carry"
        case .total: return "Total"
        case .ballSpeed: return "Ball Speed"
        case .clubSpeed: return "Club Speed"
        case .spin: return "Spin"
        case .apex: return "Apex"
        case .smashFactor: return "Smash Factor"
        case .launchAngle: return "Launch Angle"
        }
    }

    public var unit: String {
        switch self {
        case .carry, .total: return "yd"
        case .ballSpeed, .clubSpeed: return "mph"
        case .spin: return "rpm"
        case .apex: return "ft"
        case .smashFactor: return "×"
        case .launchAngle: return "°"
        }
    }

    /// Compact presentation captions used by the landscape HUD. The full
    /// `title` above remains the spoken/accessibility name.
    public var shortTitle: String {
        switch self {
        case .carry: return "CARRY"
        case .total: return "TOTAL"
        case .ballSpeed: return "BALL"
        case .clubSpeed: return "CLUB"
        case .spin: return "SPIN"
        case .apex: return "APEX"
        case .smashFactor: return "SMASH"
        case .launchAngle: return "LAUNCH"
        }
    }

    public var displayUnit: String {
        switch self {
        case .carry, .total: return "YD"
        case .ballSpeed, .clubSpeed: return "MPH"
        case .spin: return "RPM"
        case .apex: return "FT"
        case .smashFactor: return "×"
        case .launchAngle: return "°"
        }
    }

    public var spokenUnit: String {
        switch self {
        case .carry, .total: return "yards"
        case .ballSpeed, .clubSpeed: return "miles per hour"
        case .spin: return "revolutions per minute"
        case .apex: return "feet"
        case .smashFactor: return "smash factor"
        case .launchAngle: return "degrees"
        }
    }
}

public enum RangeHUDReadoutState: String, Equatable, Sendable {
    case measured, estimated, absent, invalid
}

public struct RangeHUDReadout: Equatable, Sendable {
    public let metric: RangeHUDMetric
    public let title: String
    public let unit: String
    public let valueText: String
    public let state: RangeHUDReadoutState
    public let confidence: Float?

    public init(metric: RangeHUDMetric, valueText: String, state: RangeHUDReadoutState, confidence: Float?) {
        self.metric = metric
        self.title = metric.title
        self.unit = metric.unit
        self.valueText = valueText
        self.state = state
        self.confidence = confidence
    }
}

/// Immutable accepted-shot presentation data. The raw card and optional
/// stored analysis share one complete identity, so delayed model output can
/// only attach to the shot that produced it.
public struct RangeHUDSnapshot: Equatable {
    public let identity: RangeShotIdentity
    /// The immutable scene/mode context that produced this snapshot. Legacy
    /// callers may leave this nil; Native29 always carries its paired hash.
    public let contextIdentity: String?
    /// Stable revision of the complete accepted-shot input used to produce
    /// the projection. A durable publication can reuse a shot identity while
    /// carrying corrected evidence/measurements; that must invalidate the
    /// old trajectory cache rather than being treated as a duplicate.
    public let inputRevision: String?
    public let metrics: [String: MetricValue]
    public let analysis: TrajectoryAnalysis?
    public let verticalLaunchEstimate: VerticalLaunchEstimate?
    public let carryFallbackEstimate: CarryFallbackEstimate?

    public init(identity: RangeShotIdentity, metrics: [String: MetricValue], analysis: TrajectoryAnalysis?, verticalLaunchEstimate: VerticalLaunchEstimate?, contextIdentity: String? = nil, inputRevision: String? = nil, carryFallbackEstimate: CarryFallbackEstimate? = nil) {
        self.identity = identity
        self.contextIdentity = contextIdentity
        self.inputRevision = inputRevision
        self.metrics = metrics
        self.analysis = analysis
        self.verticalLaunchEstimate = verticalLaunchEstimate
        self.carryFallbackEstimate = carryFallbackEstimate
    }

    public func withContextIdentity(_ value: String?) -> Self {
        Self(identity: identity, metrics: metrics, analysis: analysis,
             verticalLaunchEstimate: verticalLaunchEstimate,
             contextIdentity: value,
             inputRevision: inputRevision, carryFallbackEstimate: carryFallbackEstimate)
    }

    public var hasUsableTrajectory: Bool {
        validatedPlayback() != nil
    }

    /// The final ground result, including terrain-aware terminal contacts.
    /// This lets the production HUD expose a water termination instead of
    /// leaving it visible only in replay frame metadata.
    public var terminalSurface: GroundSurfaceKind? {
        analysis?.surface ?? analysis?.points.last(where: { $0.surfaceKind != nil })?.surfaceKind
    }

    /// Builds the validated target-line playback used by the coordinator's
    /// cache. Callers that animate a shot should retain this result instead of
    /// rebuilding it from the analysis on every timer tick.
    public func validatedPlayback() -> TrajectoryPlayback? {
        guard let analysis, analysis.points.count >= 2 else { return nil }
        let points = analysis.points
        guard points.allSatisfy({ point in
            point.timeSeconds.isFinite && point.positionMeters.isFinite && point.velocityMetersPerSecond.isFinite && point.spinRPM.isFinite && point.spinRPM >= 0 && (point.angularVelocityRadiansPerSecond?.isFinite ?? true)
        }) else { return nil }
        guard zip(points, points.dropFirst()).allSatisfy({ $0.timeSeconds < $1.timeSeconds }) else { return nil }
        let duration = points.last!.timeSeconds - points.first!.timeSeconds
        guard duration.isFinite && duration > 0 else { return nil }
        // Keep eligibility identical to the production playback builder. This
        // catches frame-limit and interpolation failures that point-level
        // checks alone cannot see.
        return try? TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
    }

    public func readout(for metric: RangeHUDMetric) -> RangeHUDReadout {
        switch metric {
        case .carry: return derived(metric, value: analysis?.carryYards ?? carryFallbackEstimate?.carryYards, confidence: analysis.map { Float($0.confidence) } ?? carryFallbackEstimate.map { Float($0.confidence) }) { $0 }
        case .total:
            return derived(metric, value: analysis?.totalYards,
                           confidence: analysis?.totalYards == nil ? nil : analysis.map { Float($0.confidence) }) { $0 }
        case .apex: return derived(metric, value: analysis.map { $0.apexYards * 3 }, confidence: analysis.map { Float($0.confidence) }) { $0 }
        case .launchAngle:
            let estimate = verticalLaunchEstimate ?? analysis?.verticalLaunchEstimate
            return derived(metric, value: estimate?.degrees, confidence: estimate.map { Float($0.confidence) }) { $0 }
        case .ballSpeed: return raw(metric, id: 1)
        case .clubSpeed: return raw(metric, id: 2)
        case .spin: return raw(metric, id: 5)
        case .smashFactor: return raw(metric, id: 3)
        }
    }

    private func raw(_ metric: RangeHUDMetric, id: UInt16) -> RangeHUDReadout {
        guard let value = metrics["metric_\(id)"] else {
            return RangeHUDReadout(metric: metric, valueText: "—", state: .absent, confidence: nil)
        }
        guard let number = value.value else {
            return RangeHUDReadout(metric: metric, valueText: "—", state: state(for: value), confidence: value.confidence)
        }
        guard number.isFinite else {
            return RangeHUDReadout(metric: metric, valueText: "—", state: .invalid, confidence: value.confidence)
        }
        let state = state(for: value)
        guard state != .invalid, state != .absent else {
            return RangeHUDReadout(metric: metric, valueText: "—", state: state, confidence: value.confidence)
        }
        let format = metric == .smashFactor ? "%.2f" : metric == .ballSpeed || metric == .clubSpeed ? "%.1f" : "%.0f"
        return RangeHUDReadout(metric: metric, valueText: String(format: format, locale: Locale(identifier: "en_US_POSIX"), number), state: state, confidence: value.confidence)
    }

    private func derived(_ metric: RangeHUDMetric, value: Double?, confidence: Float?, format: (Double) -> Double) -> RangeHUDReadout {
        guard let value, value.isFinite else {
            return RangeHUDReadout(metric: metric, valueText: "—", state: value == nil ? .absent : .invalid, confidence: confidence)
        }
        return RangeHUDReadout(metric: metric, valueText: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), format(value)), state: .estimated, confidence: confidence)
    }

    private func state(for metric: MetricValue) -> RangeHUDReadoutState {
        if metric.validity == .invalid { return .invalid }
        guard metric.present, metric.value != nil, metric.validity != .absent else { return .absent }
        let kind = metric.kind.lowercased()
        let source = metric.source.lowercased()
        return metric.validity == .estimated || kind.contains("estimated") || kind.contains("derived") || source == "model" ? .estimated : .measured
    }
}
