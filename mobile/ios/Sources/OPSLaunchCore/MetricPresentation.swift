// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Frozen user-facing identities for the five ShotResult metrics.
///
/// This helper deliberately has no UI or transport dependencies. The app can
/// use it to keep metric ordering, labels, and state language consistent while
/// host tests exercise the formatting rules.
public enum MetricPresentation {
    public struct Definition: Equatable, Identifiable {
        public let id: UInt16
        public let title: String
        public let unit: String

        public init(id: UInt16, title: String, unit: String) {
            self.id = id
            self.title = title
            self.unit = unit
        }
    }

    public static let definitions: [Definition] = [
        Definition(id: 1, title: "Ball Speed", unit: "mph"),
        Definition(id: 2, title: "Club Speed", unit: "mph"),
        Definition(id: 3, title: "Smash Factor", unit: "ratio"),
        Definition(id: 4, title: "Impact Time", unit: "µs"),
        Definition(id: 5, title: "Spin", unit: "rpm"),
    ]

    public static func definition(for metricID: UInt16) -> Definition? {
        definitions.first { $0.id == metricID }
    }

    public static func primaryValue(for metric: MetricValue,
                                    metricID: UInt16) -> String {
        guard isDisplayable(metric) else {
            return metric.validity == .invalid ? "Invalid" : "—"
        }
        guard let value = metric.value, value.isFinite else { return "—" }
        switch metricID {
        case 1, 2: return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
        case 3: return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        case 4, 5: return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), value)
        default: return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
    }

    public static func stateText(for metric: MetricValue) -> String {
        if metric.validity == .invalid { return "Invalid" }
        guard metric.present, metric.value != nil, metric.validity != .absent else {
            return "Not available"
        }
        let kind = metric.kind.lowercased()
        if metric.validity == .estimated || kind.contains("estimated") { return "Estimated" }
        if kind.contains("derived") { return "Derived" }
        return "Measured"
    }

    public static func detailText(for metric: MetricValue) -> String {
        var details = [metric.source, metric.kind]
        if let reason = metric.reason, !reason.isEmpty { details.append(reason) }
        if let confidence = metric.confidence, confidence.isFinite {
            details.append(String(format: "%.0f%% confidence",
                                  locale: Locale(identifier: "en_US_POSIX"), confidence * 100))
        }
        return details.joined(separator: " · ")
    }

    private static func isDisplayable(_ metric: MetricValue) -> Bool {
        metric.present && metric.value != nil && metric.validity != .absent &&
            metric.validity != .invalid
    }
}
