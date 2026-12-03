// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Renderer-neutral color used to compose debug tints into opaque field materials.
public struct RangeRGBColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public enum RangeFlatMaterialComposer {
    public static func blend(base: RangeRGBColor, tint: RangeRGBColor, alpha: Double) -> RangeRGBColor {
        let amount = min(1, max(0, alpha))
        return RangeRGBColor(
            red: base.red + (tint.red - base.red) * amount,
            green: base.green + (tint.green - base.green) * amount,
            blue: base.blue + (tint.blue - base.blue) * amount
        )
    }
}
