// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Layout decisions for the landscape Range presentation. This is deliberately
/// renderer- and SwiftUI-independent so accessibility/layout regressions can be
/// tested on every package platform.
public struct RangePresentationPolicy: Equatable, Sendable {
    public enum MetricsPlacement: String, Equatable, Sendable {
        case sixMetricRow
        case twoByThreeGrid
    }

    public enum HeaderDensity: String, Equatable, Sendable {
        case standard
        case compact
    }

    public let metricsPlacement: MetricsPlacement
    public let headerDensity: HeaderDensity
    /// A second, tighter vertical layout is used for short landscape windows
    /// (including the safe-area-reduced height of small phones).  It keeps the
    /// state badge in the metric caption instead of allocating a third line.
    public let isUltraShortHeight: Bool

    public init(metricsPlacement: MetricsPlacement,
                headerDensity: HeaderDensity,
                isUltraShortHeight: Bool = false) {
        self.metricsPlacement = metricsPlacement
        self.headerDensity = headerDensity
        self.isUltraShortHeight = isUltraShortHeight
    }

    public static func resolve(width: Double, isAccessibilitySize: Bool) -> Self {
        resolve(width: width, height: nil, isAccessibilitySize: isAccessibilitySize)
    }

    public static func resolve(width: Double, height: Double?, isAccessibilitySize: Bool) -> Self {
        // Six supporting values fit in one fixed row only at the approved
        // normal-text landscape width. Enlarged text uses a bounded 2x3 grid
        // so every readout remains visible without a scrolling rail.
        let compactHeight = height.map { $0.isFinite && $0 < 390 } ?? false
        let ultraShortHeight = height.map { $0.isFinite && $0 < 360 } ?? false
        let usesSixMetricRow = width.isFinite && width >= 720 && !isAccessibilitySize
        return Self(metricsPlacement: usesSixMetricRow ? .sixMetricRow : .twoByThreeGrid,
                    headerDensity: usesSixMetricRow && !compactHeight ? .standard : .compact,
                    isUltraShortHeight: ultraShortHeight)
    }
}

/// A conservative, testable vertical budget estimate for the short-height HUD.
/// These values mirror the compact constants in `RangeView`: the two-row grid
/// uses inline state badges, 6-point cell padding, and a 4-point inter-block
/// spacer. The estimate leaves room for SwiftUI text baselines and device
/// safe-area rounding; it is a guardrail, not runtime screenshot evidence.
public struct RangeVerticalLayoutBudget: Equatable, Sendable {
    public let headerHeight: Double
    public let distanceTopSpacing: Double
    public let distanceBlockHeight: Double
    public let supportingMetricsHeight: Double
    public let interBlockSpacing: Double
    public let bottomPadding: Double

    public var requiredHeight: Double {
        headerHeight + distanceTopSpacing + distanceBlockHeight + supportingMetricsHeight + interBlockSpacing + bottomPadding
    }

    public func fits(in height: Double) -> Bool {
        height.isFinite && height >= requiredHeight
    }

    public static func forPolicy(_ policy: RangePresentationPolicy) -> Self {
        guard policy.isUltraShortHeight else {
            return Self(headerHeight: policy.headerDensity == .compact ? 50 : 72,
                        distanceTopSpacing: policy.headerDensity == .compact ? 6 : 12,
                        distanceBlockHeight: policy.headerDensity == .compact ? 104 : 124,
                        supportingMetricsHeight: policy.metricsPlacement == .twoByThreeGrid ? 150 : 72,
                        interBlockSpacing: policy.headerDensity == .compact ? 4 : 10,
                        bottomPadding: policy.headerDensity == .compact ? 8 : 12)
        }

        // Header 44 + 4 top + 2 bottom. The conservative estimate reserves
        // 98 points for the hero block (including 56-point carry text and its
        // inline state), and 140 points for two supporting rows with their
        // baselines, captions, and 6-point vertical padding.
        return Self(headerHeight: 50,
                    distanceTopSpacing: 6,
                    distanceBlockHeight: 98,
                    supportingMetricsHeight: 140,
                    interBlockSpacing: 4,
                    bottomPadding: 8)
    }
}
