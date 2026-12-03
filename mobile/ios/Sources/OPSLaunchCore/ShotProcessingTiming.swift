// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Versioned, optional per-capture processor timing carried beside the five
/// canonical ShotResult metrics. A missing validity bit is absence, never a
/// measured zero. Legacy packets have no timing field and decode unchanged.
public struct ShotProcessingTiming: Codable, Equatable, Sendable {
    public static let version: UInt8 = 1
    public static let wireSize = 40

    /// JSON self-description for exported diagnostics.  Missing on older
    /// records decodes as the current v1 model; the BLE wire version remains
    /// the authoritative compatibility gate for live packets.
    public let schemaVersion: UInt8
    public let captureSequence: UInt32
    public let validMask: UInt8
    public let iqCoefficientsUS: UInt32?
    public let iqFFTUS: UInt32?
    public let iqPeakscanUS: UInt32?
    public let iqTotalUS: UInt32?
    public let szTotalUS: UInt32?
    public let spinTotalUS: UInt32?
    public let overallUS: UInt32?
    public let acquisitionUS: UInt32?

    public init(captureSequence: UInt32, validMask: UInt8,
                iqCoefficientsUS: UInt32? = nil, iqFFTUS: UInt32? = nil,
                iqPeakscanUS: UInt32? = nil, iqTotalUS: UInt32? = nil,
                szTotalUS: UInt32? = nil, spinTotalUS: UInt32? = nil,
                overallUS: UInt32? = nil, acquisitionUS: UInt32? = nil,
                schemaVersion: UInt8 = Self.version) {
        self.schemaVersion = schemaVersion
        self.captureSequence = captureSequence
        self.validMask = validMask
        self.iqCoefficientsUS = iqCoefficientsUS
        self.iqFFTUS = iqFFTUS
        self.iqPeakscanUS = iqPeakscanUS
        self.iqTotalUS = iqTotalUS
        self.szTotalUS = szTotalUS
        self.spinTotalUS = spinTotalUS
        self.overallUS = overallUS
        self.acquisitionUS = acquisitionUS
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try values.decodeIfPresent(UInt8.self,
                                                         forKey: .schemaVersion) ?? Self.version
        self.captureSequence = try values.decode(UInt32.self, forKey: .captureSequence)
        self.validMask = try values.decode(UInt8.self, forKey: .validMask)
        self.iqCoefficientsUS = try values.decodeIfPresent(UInt32.self, forKey: .iqCoefficientsUS)
        self.iqFFTUS = try values.decodeIfPresent(UInt32.self, forKey: .iqFFTUS)
        self.iqPeakscanUS = try values.decodeIfPresent(UInt32.self, forKey: .iqPeakscanUS)
        self.iqTotalUS = try values.decodeIfPresent(UInt32.self, forKey: .iqTotalUS)
        self.szTotalUS = try values.decodeIfPresent(UInt32.self, forKey: .szTotalUS)
        self.spinTotalUS = try values.decodeIfPresent(UInt32.self, forKey: .spinTotalUS)
        self.overallUS = try values.decodeIfPresent(UInt32.self, forKey: .overallUS)
        self.acquisitionUS = try values.decodeIfPresent(UInt32.self, forKey: .acquisitionUS)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(captureSequence, forKey: .captureSequence)
        try values.encode(validMask, forKey: .validMask)
        try values.encodeIfPresent(iqCoefficientsUS, forKey: .iqCoefficientsUS)
        try values.encodeIfPresent(iqFFTUS, forKey: .iqFFTUS)
        try values.encodeIfPresent(iqPeakscanUS, forKey: .iqPeakscanUS)
        try values.encodeIfPresent(iqTotalUS, forKey: .iqTotalUS)
        try values.encodeIfPresent(szTotalUS, forKey: .szTotalUS)
        try values.encodeIfPresent(spinTotalUS, forKey: .spinTotalUS)
        try values.encodeIfPresent(overallUS, forKey: .overallUS)
        try values.encodeIfPresent(acquisitionUS, forKey: .acquisitionUS)
    }

    public static func decode(_ field: BLEField?, expectedSequence: UInt32) -> Self? {
        guard let field, field.wireType == .bytes,
              field.value.count == wireSize,
              field.value[0] == version,
              field.value[2] == 0, field.value[3] == 0,
              BLECodec.readLE32(field.value, 4) == expectedSequence else { return nil }
        let mask = field.value[1]
        guard mask != 0 else { return nil }
        func value(_ bit: UInt8, _ offset: Int) -> UInt32? {
            mask & bit != 0 ? BLECodec.readLE32(field.value, offset) : nil
        }
        return Self(captureSequence: expectedSequence, validMask: mask,
                    iqCoefficientsUS: value(1 << 0, 8), iqFFTUS: value(1 << 1, 12),
                    iqPeakscanUS: value(1 << 2, 16), iqTotalUS: value(1 << 3, 20),
                    szTotalUS: value(1 << 4, 24), spinTotalUS: value(1 << 5, 28),
                    overallUS: value(1 << 6, 32), acquisitionUS: value(1 << 7, 36))
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case captureSequence = "capture_sequence"
        case validMask = "valid_mask"
        case iqCoefficientsUS = "iq_coefficients_us"
        case iqFFTUS = "iq_fft_us"
        case iqPeakscanUS = "iq_peakscan_us"
        case iqTotalUS = "iq_total_us"
        case szTotalUS = "sz_total_us"
        case spinTotalUS = "spin_total_us"
        case overallUS = "overall_us"
        case acquisitionUS = "acquisition_us"
    }
}
