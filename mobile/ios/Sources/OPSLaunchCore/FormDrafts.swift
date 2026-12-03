// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// String-backed configuration fields for the device form.
///
/// The draft remembers the last confirmed applied values. A pending revision
/// does not update that snapshot, so synchronizing the form cannot erase a
/// deliberate edit merely because firmware reports unrelated pending state.
public struct ConfigFormDraft: Equatable {
    public var thresholdText: String
    public var magnitudeText: String
    public var powerReductionText: String

    private var lastConfirmedValues: ConfigEditor.Values

    public init(values: ConfigEditor.Values) {
        self.thresholdText = String(values.thresholdTenthsMPH)
        self.magnitudeText = String(values.magnitude)
        self.powerReductionText = String(values.powerReduction)
        self.lastConfirmedValues = values
    }

    /// Updates editable text only when confirmed applied values changed.
    public mutating func synchronize(to values: ConfigEditor.Values) {
        guard values != lastConfirmedValues else { return }
        thresholdText = String(values.thresholdTenthsMPH)
        magnitudeText = String(values.magnitude)
        powerReductionText = String(values.powerReduction)
        lastConfirmedValues = values
    }

    public var submittedValues: ConfigEditor.Values? {
        guard let threshold = UInt16(thresholdText),
              let magnitude = UInt16(magnitudeText),
              let powerReduction = UInt8(powerReductionText) else { return nil }
        return ConfigEditor.Values(thresholdTenthsMPH: threshold,
                                   magnitude: magnitude,
                                   powerReduction: powerReduction)
    }
}

/// Local maintenance form state. The passphrase is intentionally the only
/// sensitive field and is cleared independently of the useful non-secret
/// context retained for the next maintenance attempt.
public struct MaintenanceFormDraft: Equatable {
    public var ssid: String
    public var passphrase: String
    public var httpsURL: String
    public var expectedSHA256: String
    public var version: String

    public init(ssid: String = "", passphrase: String = "",
                httpsURL: String = "https://", expectedSHA256: String = "",
                version: String = "") {
        self.ssid = ssid
        self.passphrase = passphrase
        self.httpsURL = httpsURL
        self.expectedSHA256 = expectedSHA256
        self.version = version
    }

    public mutating func clearSensitive() {
        passphrase = ""
    }
}
