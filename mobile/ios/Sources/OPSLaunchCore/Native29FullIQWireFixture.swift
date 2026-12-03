// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import Foundation

/// A simulator-only, opt-in shot frame used by the Native29 validation route.
///
/// This is deliberately a wire fixture rather than a pre-populated ShotCard:
/// the app must accept it through BLECodec, the shot-result decoder, and the
/// normal accepted-shot callback before any analysis or rendering observes it.
/// The file is excluded from release builds by the DEBUG fence.
public enum Native29FullIQWireFixture {
    public static let scenarioID = "native29-full-iq-wire-v1"

    public enum FixtureError: Error, Equatable {
        case evidenceDecodeFailed
    }

    /// Builds one valid type-8 result using explicit values so tests can pin
    /// the packet while the app's simulator action supplies a fresh sequence
    /// and completion timestamp for each invocation.
    public static func encodedShot(sequence: UInt32,
                                   timestampUS: UInt64) throws -> Data {
        let selectedSpeed: Float = 141.5665
        let radial: [Float] = [141.5665, 142.3326, 142.8695,
                               143.2600, 143.5526, 143.7774]

        var evidence = Data([1, 6, 1, 0])
        appendLE(UInt32(2_000), to: &evidence)
        appendLE(UInt16(0), to: &evidence)
        evidence.append(0) // selected peak
        evidence.append(1) // I/Q impact source
        evidence.append(8) // impact transition reason
        evidence.append(contentsOf: [0, 0, 0])
        appendLE(selectedSpeed.bitPattern, to: &evidence)
        for (index, speed) in radial.enumerated() {
            appendLE(UInt32(4_000 + index * 4_000), to: &evidence)
            appendLE(speed.bitPattern, to: &evidence)
            appendLE(Float(1).bitPattern, to: &evidence)
            appendLE(UInt16(index), to: &evidence)
            evidence.append(0) // peak index
            evidence.append(0) // reserved
        }

        let message = BLEMessage(type: 8, sequence: sequence, fields: [
            field(tag: 1, wireType: .u64, value: u64(timestampUS)),
            field(tag: 2, wireType: .u32, value: u32(1)),
            metric(id: 1, unit: 1, source: 2, kind: 0, reason: 1,
                   value: 141.5665, confidence: 0.99), // ball speed
            metric(id: 2, unit: 1, source: 2, kind: 0, reason: 2,
                   value: 95.0, confidence: 0.95), // club speed
            metric(id: 3, unit: 3, source: 2, kind: 1, reason: 14,
                   value: 1.4901737, confidence: 0.95), // smash ratio
            metric(id: 4, unit: 2, source: 2, kind: 0, reason: 8,
                   value: 2_000, confidence: 0.95), // impact offset
            metric(id: 5, unit: 4, source: 2, kind: 1, reason: 8,
                   value: 3_200, confidence: 0.95), // I/Q spin
            BLEField(tag: 0x21, wireType: .bytes, value: evidence)
        ])

        let encoded = try BLECodec.encodeValidated(message)
        let decoded = try BLECodec.decode(encoded)
        guard case .success(let parsed?) = ShotResultEvidenceDecoder.decode(decoded.field(tag: 0x21)),
              parsed.points.count == 6,
              parsed.selectedSpeedMPH == selectedSpeed else {
            throw FixtureError.evidenceDecodeFailed
        }
        return encoded
    }

    private static func metric(id: UInt16, unit: UInt8, source: UInt8,
                               kind: UInt8, reason: UInt8, value: Double,
                               confidence: Float) -> BLEField {
        var bytes = Data()
        BLECodec.appendLE(id, to: &bytes)
        bytes.append(contentsOf: [3, unit, source, kind, 0, reason])
        appendLE(value.bitPattern, to: &bytes)
        appendLE(confidence.bitPattern, to: &bytes)
        return BLEField(tag: 0x20, wireType: .bytes, value: bytes)
    }

    private static func field(tag: UInt8, wireType: BLEWireType,
                              value: Data) -> BLEField {
        BLEField(tag: tag, wireType: wireType, value: value)
    }

    private static func appendLE(_ value: UInt32, to data: inout Data) {
        BLECodec.appendLE(value, to: &data)
    }

    private static func appendLE(_ value: UInt16, to data: inout Data) {
        BLECodec.appendLE(value, to: &data)
    }

    private static func appendLE(_ value: UInt64, to data: inout Data) {
        BLECodec.appendLE(UInt32(value & 0xffff_ffff), to: &data)
        BLECodec.appendLE(UInt32(value >> 32), to: &data)
    }

    private static func u32(_ value: UInt32) -> Data {
        var data = Data(); appendLE(value, to: &data); return data
    }

    private static func u64(_ value: UInt64) -> Data {
        var data = Data(); appendLE(value, to: &data); return data
    }
}
#endif
