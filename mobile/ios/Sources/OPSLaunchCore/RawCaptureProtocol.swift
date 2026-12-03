// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RawCaptureOperation: UInt8, Codable, Sendable { case query = 0, setMode = 1, read = 2, release = 3 }
public struct RawCaptureReply: Equatable, Sendable {
    public let operation: RawCaptureOperation
    public let sequence: UInt32
    public let status: UInt8
    public let enabled: Bool
    public let token: UInt64
    public let captureSequence: UInt32
    public let completedAtUS: UInt64
    public let total: Int
    public let crc32: UInt32
    public let offset: Int
    public let chunk: Data
    public let state: UInt8
}
public enum RawCaptureProtocol {
    public static func request(operation: RawCaptureOperation, sequence: UInt32,
                               token: UInt64 = 0, offset: UInt32 = 0, enabled: Bool = false) throws -> BLEMessage {
        var fields = [BLEField(tag: 1, wireType: .u8, value: Data([operation.rawValue]))]
        if operation == .read || operation == .release {
            var value = Data(); BLECodec.appendLE(UInt32(truncatingIfNeeded: token), to: &value)
            BLECodec.appendLE(UInt32(truncatingIfNeeded: token >> 32), to: &value)
            fields.append(BLEField(tag: 2, wireType: .u64, value: value))
        }
        if operation == .read {
            var value = Data(); BLECodec.appendLE(offset, to: &value)
            fields.append(BLEField(tag: 3, wireType: .u32, value: value))
        }
        if operation == .setMode { fields.append(BLEField(tag: 4, wireType: .bool, value: Data([enabled ? 1 : 0]))) }
        let message = BLEMessage(type: 13, sequence: sequence, fields: fields)
        try BLECodec.validateSchema(message); return message
    }
    public static func reply(_ message: BLEMessage) throws -> RawCaptureReply {
        guard message.type == 14 else { throw BLECodecError.type }
        try BLECodec.validateSchema(message)
        func u64(_ data: Data) -> UInt64 { UInt64(BLECodec.readLE32(data, 0)) | UInt64(BLECodec.readLE32(data, 4)) << 32 }
        guard let operation = RawCaptureOperation(rawValue: message.field(tag: 1)!.value[0]) else { throw BLECodecError.range }
        return RawCaptureReply(operation: operation, sequence: message.sequence,
            status: message.field(tag: 2)!.value[0], enabled: message.field(tag: 3)!.value[0] == 1,
            token: u64(message.field(tag: 4)!.value), captureSequence: BLECodec.readLE32(message.field(tag: 5)!.value, 0),
            completedAtUS: u64(message.field(tag: 6)!.value), total: Int(BLECodec.readLE32(message.field(tag: 7)!.value, 0)),
            crc32: BLECodec.readLE32(message.field(tag: 8)!.value, 0), offset: Int(BLECodec.readLE32(message.field(tag: 9)!.value, 0)),
            chunk: message.field(tag: 10)!.value, state: message.field(tag: 11)!.value[0])
    }
}
