// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A review cue for the pairing, not a verdict on either source value. The
/// 1.5 boundary is the top of OmniPreSense AN-029's stated typical smash range;
/// geometry and measurement errors can also produce values outside it.
public enum SpeedAssociationQuality: String, Codable, Equatable {
    case unavailable, notFlagged, outsideTypicalRange

    public static func ratio(_ metrics: [String: MetricValue]) -> Double? {
        func speed(_ id: Int) -> Double? {
            guard let metric = metrics["metric_\(id)"], metric.present, metric.unit == "mph", metric.source == "ops243_sz",
                  ["measured", "derived_measurement"].contains(metric.kind.lowercased()),
                  metric.validity == .valid || metric.validity == .estimated,
                  let value = metric.value, value.isFinite, value > 0 else { return nil }
            return value
        }
        guard let ball = speed(1), let club = speed(2) else { return nil }
        return ball / club
    }
    public static func assess(_ metrics: [String: MetricValue]) -> Self {
        guard let value = ratio(metrics) else { return .unavailable }
        return value > 1.5 ? .outsideTypicalRange : .notFlagged
    }
}
