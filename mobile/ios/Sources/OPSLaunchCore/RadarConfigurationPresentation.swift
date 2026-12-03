// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The narrower, human-facing configuration contract used by the Device form.
/// Firmware validation intentionally remains defined by `ConfigEditor`.
public enum RadarConfigurationPresentation {
    public struct PowerOption: Equatable, Sendable {
        public let powerReduction: UInt8
        public let relativePowerDB: Double

        public var command: String { "P\(powerReduction)" }

        public var label: String {
            "\(command) · \(Self.formatDB(relativePowerDB)) dB"
        }

        private static func formatDB(_ value: Double) -> String {
            value == value.rounded() ? String(Int(value)) : String(value)
        }
    }

    public static let minimumTriggerSpeedMPH =
        Double(ConfigEditor.minimumThresholdTenthsMPH) / 10
    public static let maximumTriggerSpeedMPH = 150.0
    public static let minimumTriggerSensitivity =
        Double(ConfigEditor.minimumMagnitude)
    public static let maximumTriggerSensitivity = 500.0

    /// OmniPreSense AN-010-AF page 22, ordered from the leftmost slider
    /// position (least transmit power) to the rightmost (P0 reference power).
    public static let powerOptions: [PowerOption] = [
        .init(powerReduction: 7, relativePowerDB: -9.0),
        .init(powerReduction: 6, relativePowerDB: -6.0),
        .init(powerReduction: 5, relativePowerDB: -4.0),
        .init(powerReduction: 4, relativePowerDB: -2.5),
        .init(powerReduction: 3, relativePowerDB: -1.4),
        .init(powerReduction: 2, relativePowerDB: -0.8),
        .init(powerReduction: 1, relativePowerDB: -0.4),
        .init(powerReduction: 0, relativePowerDB: 0.0)
    ]

    public static let minimumPowerSliderIndex: UInt8 = 0
    public static let maximumPowerSliderIndex: UInt8 = 7
    public static let defaultPowerSliderIndex = Double(
        sliderIndex(forPowerReduction: ConfigEditor.Values.default.powerReduction))

    public static func powerOption(forSliderIndex sliderIndex: UInt8) -> PowerOption {
        precondition(sliderIndex <= maximumPowerSliderIndex,
                     "Power slider index must be in the 0...7 range")
        return powerOptions[Int(sliderIndex)]
    }

    /// Presents the documented API command and relative dB value for a
    /// quantized slider position.
    public static func powerLabel(forSliderIndex sliderIndex: Double) -> String {
        powerOption(forSliderIndex: roundedSliderIndex(sliderIndex)).label
    }

    /// Maps a firmware P command to its left-to-right slider position.
    public static func sliderIndex(forPowerReduction powerReduction: UInt8) -> UInt8 {
        guard let index = powerOptions.firstIndex(where: {
            $0.powerReduction == powerReduction
        }) else {
            preconditionFailure("Firmware power reduction must be in the P0...P7 range")
        }
        return UInt8(index)
    }

    /// Converts a left-to-right slider position back to the firmware P field.
    public static func powerReduction(forSliderIndex sliderIndex: Double) -> UInt8 {
        powerOption(forSliderIndex: roundedSliderIndex(sliderIndex)).powerReduction
    }

    /// Builds a wire-valid proposal from the values currently held by the
    /// form. Values above the human-facing slider bounds are preserved so an
    /// existing authoritative firmware readback is not rewritten implicitly.
    public static func values(triggerSpeedMPH: Double,
                              triggerSensitivity: Double,
                              powerSliderIndex: Double) -> ConfigEditor.Values {
        ConfigEditor.Values(
            thresholdTenthsMPH: UInt16((triggerSpeedMPH * 10).rounded()),
            magnitude: UInt16(triggerSensitivity.rounded()),
            powerReduction: powerReduction(forSliderIndex: powerSliderIndex))
    }

    private static func roundedSliderIndex(_ value: Double) -> UInt8 {
        let rounded = value.rounded()
        precondition(rounded >= Double(minimumPowerSliderIndex) &&
                     rounded <= Double(maximumPowerSliderIndex),
                     "Power slider index must be in the 0...7 range")
        return UInt8(rounded)
    }
}
