// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum RangeAnalysisTab: String, Codable, Equatable, Sendable {
    case overheadDispersion
    case sideFlight
}

public struct RangeAnalysisPresentationPolicy: Equatable, Sendable {
    public enum Placement: String, Equatable, Sendable { case overlay, sideDrawer }

    public let placement: Placement
    public let replacesMetricsRail: Bool
    public let isCompact: Bool

    public init(placement: Placement, replacesMetricsRail: Bool, isCompact: Bool) {
        self.placement = placement
        self.replacesMetricsRail = replacesMetricsRail
        self.isCompact = isCompact
    }

    public static func resolve(width: Double, isAccessibilitySize: Bool) -> Self {
        guard width.isFinite, width >= 700, !isAccessibilitySize else {
            return Self(placement: .overlay, replacesMetricsRail: false, isCompact: true)
        }
        return Self(placement: .sideDrawer, replacesMetricsRail: true, isCompact: false)
    }
}

/// The two analysis tabs share one optional selection. Selecting another tab
/// replaces the existing panel; it never creates a second scene or changes
/// the active camera, target, profile, or playback state.
public struct RangeAnalysisTabSelection: Equatable, Sendable {
    public private(set) var activeTab: RangeAnalysisTab?

    public init(activeTab: RangeAnalysisTab? = nil) { self.activeTab = activeTab }

    public mutating func toggle(_ tab: RangeAnalysisTab) {
        activeTab = activeTab == tab ? nil : tab
    }
}
