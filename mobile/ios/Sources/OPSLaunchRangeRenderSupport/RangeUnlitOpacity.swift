// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The opacity modes accepted from the baked material manifest for an
/// UnlitMaterial. RealityKit uses the same blending value type for unlit and
/// physically based materials, but keeping the manifest normalization here
/// prevents the app loader from silently dropping authored Alpha semantics.
public enum RangeUnlitOpacityMode: String, Codable, Equatable, Sendable {
    case opaque
    case mask
    case blend

    public init(manifestValue: String?) throws {
        let value = (manifestValue ?? "opaque")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch value {
        case "opaque": self = .opaque
        case "mask", "masked", "cutout": self = .mask
        case "blend", "transparent", "translucent": self = .blend
        default: throw RangeUnlitOpacityError.unsupportedMode(value)
        }
    }
}

public enum RangeUnlitOpacityError: Error, Equatable, Sendable {
    case invalidAlpha(Double)
    case invalidThreshold(Double)
    case unsupportedMode(String)
}

public struct RangeUnlitOpacityPlan: Equatable, Sendable {
    public let mode: RangeUnlitOpacityMode
    public let alpha: Double
    public let threshold: Double
    public let hasOpacityTexture: Bool

    public var usesTransparentBlending: Bool { mode != .opaque }

    public init(mode: RangeUnlitOpacityMode, alpha: Double, threshold: Double, hasOpacityTexture: Bool) {
        self.mode = mode
        self.alpha = alpha
        self.threshold = threshold
        self.hasOpacityTexture = hasOpacityTexture
    }
}

public enum RangeUnlitOpacityContract {
    /// Normalize and validate the manifest values before touching a
    /// RealityKit material. Alpha and threshold are deliberately rejected
    /// when non-finite or outside their authored range; clamping malformed
    /// input would change the source contract while making the asset appear
    /// valid.
    public static func plan(mode: String?, alpha: Double, threshold: Double, hasOpacityTexture: Bool) throws -> RangeUnlitOpacityPlan {
        guard alpha.isFinite, (0...1).contains(alpha) else {
            throw RangeUnlitOpacityError.invalidAlpha(alpha)
        }
        guard threshold.isFinite, (0...1).contains(threshold) else {
            throw RangeUnlitOpacityError.invalidThreshold(threshold)
        }
        return RangeUnlitOpacityPlan(
            mode: try RangeUnlitOpacityMode(manifestValue: mode),
            alpha: alpha,
            threshold: threshold,
            hasOpacityTexture: hasOpacityTexture
        )
    }
}
