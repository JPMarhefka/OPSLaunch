// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Geometry shared by the landscape Range controls overlay. Keeping these
/// values renderer-neutral makes the small-phone layout contract testable
/// without requiring a simulator or a device.
public struct RangeControlsLayout: Equatable, Sendable {
    public static let cameraTargetMinimum = 44.0
    public static let cameraTargetSpacing = 4.0
    /// The right-hand camera selector is a three-column grid with two rows;
    /// keeping the count here makes the short-height contract testable.
    public static let cameraGridColumnCount = 3
    public static let cameraGridRowCount = 2
    public static let minimumMapColumnWidth = 120.0
    public static let minimumCameraColumnWidth = cameraTargetMinimum * Double(cameraGridColumnCount) + cameraTargetSpacing * Double(cameraGridColumnCount - 1)
    public static let maximumCameraColumnWidth = 240.0
    public static let controlsHeaderHeight = 44.0
    /// The material panel has 8pt inner padding and the rounded panel has 8pt
    /// outer padding. Both top/bottom pairs are part of the popup's height
    /// budget; the old 24pt value omitted one 8pt pair.
    public static let controlsVerticalInsets = 32.0
    public static let controlsStackGap = 8.0
    public static let compactCameraIconSize = 24.0
    public static let compactCameraTileHeight = 44.0
    public static let compactCameraLabelHeight = 18.0
    public static let compactStackGap = 4.0

    public let usableWidth: Double
    public let leftColumnWidth: Double
    public let rightColumnWidth: Double
    public let gutter: Double
    public let cameraTargetWidth: Double
    public let cameraIconSize: Double
    public let cameraCaptionFontSize: Double
    public let cameraTileHeight: Double
    public let usableHeight: Double
    public let bodyHeight: Double
    public let usesCompactHeaderQualityMenu: Bool
    public let usesCompactCameraLayout: Bool

    public var cameraGridHeight: Double {
        cameraTileHeight * Double(Self.cameraGridRowCount) + Self.cameraTargetSpacing
    }

    public var cameraSectionHeight: Double {
        cameraGridHeight + Self.compactCameraLabelHeight + Self.cameraTargetSpacing
    }

    /// Converts the measured map/camera column height back into the height
    /// input consumed by the layout model. SwiftUI measures the columns after
    /// the header and scene picker, so this keeps camera compactness decisions
    /// compatible with the existing width/height initializer.
    public static func popupHeight(forColumnsHeight columnsHeight: Double) -> Double {
        let safeColumnsHeight = columnsHeight.isFinite ? max(0, columnsHeight) : 0
        return safeColumnsHeight + controlsHeaderHeight + controlsVerticalInsets + controlsStackGap
    }

    public init(width: Double, height: Double = 800,
                horizontalPadding: Double = 28, gutter: Double = 10) {
        let safeWidth = width.isFinite ? max(0, width) : 0
        let safeHeight = height.isFinite ? max(0, height) : 0
        let safePadding = horizontalPadding.isFinite ? max(0, horizontalPadding) : 0
        let safeGutter = gutter.isFinite ? max(0, gutter) : 0
        let bodyWidth = max(0, safeWidth - safePadding)
        let columnsWidth = max(0, bodyWidth - safeGutter)
        // Camera actions need a compact, predictable column; the map gets all
        // remaining width and therefore remains the dominant surface at every
        // supported landscape size.
        let possibleRightWidth = max(0, columnsWidth - Self.minimumMapColumnWidth)
        let rightWidth = possibleRightWidth >= Self.minimumCameraColumnWidth
            ? min(Self.maximumCameraColumnWidth, possibleRightWidth)
            : 0
        let leftWidth = max(0, columnsWidth - rightWidth)
        let targetWidth = max(0, (rightWidth - Double(Self.cameraGridColumnCount - 1) * Self.cameraTargetSpacing) / Double(Self.cameraGridColumnCount))
        let preferredIconSize = min(36, max(28, targetWidth * 0.60))
        let preferredTileHeight = min(72, max(64, preferredIconSize + 30))
        let preferredCameraGridHeight = preferredTileHeight * Double(Self.cameraGridRowCount) + Self.cameraTargetSpacing
        let preferredCameraSectionHeight = preferredCameraGridHeight + Self.compactCameraLabelHeight + Self.cameraTargetSpacing
        // Choose compact camera geometry only when the shared body budget
        // cannot hold the regular two-row camera grid.
        let compact = preferredCameraSectionHeight > max(0, safeHeight - Self.controlsHeaderHeight - Self.controlsVerticalInsets - Self.controlsStackGap)
        self.usableWidth = bodyWidth
        self.leftColumnWidth = leftWidth
        self.rightColumnWidth = rightWidth
        self.gutter = safeGutter
        self.cameraTargetWidth = targetWidth
        self.cameraIconSize = compact ? Self.compactCameraIconSize : preferredIconSize
        self.cameraCaptionFontSize = compact ? 10 : min(11, max(10, targetWidth * 0.18))
        self.cameraTileHeight = compact ? Self.compactCameraTileHeight : preferredTileHeight
        self.usableHeight = safeHeight
        self.bodyHeight = max(0, safeHeight - Self.controlsHeaderHeight - Self.controlsVerticalInsets - Self.controlsStackGap)
        // Keep the profile selector in the fixed header at every height. The
        // verbose explanatory copy belongs in the menu's accessibility hint,
        // not in the bounded scene/club body.
        self.usesCompactHeaderQualityMenu = true
        self.usesCompactCameraLayout = compact
    }

    public var hasUsableColumns: Bool {
        usableWidth > 0 && leftColumnWidth >= Self.minimumMapColumnWidth && rightColumnWidth >= Self.minimumCameraColumnWidth
    }
}

/// Safe payload geometry for the small camera glyphs. The native video
/// symbols include a right-side lens, so payload badges must be centered in
/// the camera body rather than in the complete symbol bounds.
public struct RangeCameraIconLayout: Equatable, Sendable {
    public let canvasSize: Double
    public let payloadX: Double
    public let payloadY: Double
    public let payloadWidth: Double
    public let payloadHeight: Double

    public init(size: Double) {
        let safeSize = size.isFinite ? max(1, size) : 1
        self.canvasSize = safeSize + 9
        // The SF video symbol's camera body is left of the complete symbol
        // center by about 0.14 size units. Anchor the badge to that measured
        // body center, rather than centering it in the whole frame/lens box.
        // The smaller safe rect leaves breathing room on every side at the
        // 22-28 point sizes used by the compact camera row.
        let bodyCenterX = canvasSize / 2 - safeSize * 0.14
        self.payloadWidth = safeSize * 0.38
        self.payloadHeight = safeSize * 0.44
        self.payloadX = bodyCenterX - payloadWidth / 2
        self.payloadY = safeSize / 2 - payloadHeight / 2
    }

    public var canvasCenterX: Double { canvasSize / 2 }
    public var payloadCenterX: Double { payloadX + payloadWidth / 2 }
    public var payloadCenterY: Double { payloadY + payloadHeight / 2 }
    public var payloadMaxX: Double { payloadX + payloadWidth }
}
