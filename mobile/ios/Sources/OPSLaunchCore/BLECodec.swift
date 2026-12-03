// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum BLECodecError: Error, Equatable {
    case argument
    case capacity
    case length
    case version
    case type
    case duplicate
    case width
    case nonFinite
    case utf8
    case requiredTag
    case order
    case fragment
    case timeout
    case overlap
    case range
}

public enum BLEWireType: UInt8, Equatable {
    case u8 = 1, u16, u32, u64
    case i8, i16, i32, i64
    case bool, f32, f64, utf8, bytes, nested

    fileprivate var fixedWidth: Int? {
        switch self {
        case .u8, .i8, .bool: return 1
        case .u16, .i16: return 2
        case .u32, .i32, .f32: return 4
        case .u64, .i64, .f64: return 8
        case .utf8, .bytes, .nested: return nil
        }
    }
}

public struct BLEField: Equatable {
    public let tag: UInt8
    public let wireType: BLEWireType
    public let value: Data

    public init(tag: UInt8, wireType: BLEWireType, value: Data) {
        self.tag = tag
        self.wireType = wireType
        self.value = value
    }
}

public struct BLEMessage: Equatable {
    public let major: UInt8
    public let minor: UInt8
    public let type: UInt8
    public let flags: UInt8
    public let sequence: UInt32
    public let fields: [BLEField]

    public init(major: UInt8 = 1, minor: UInt8 = 0, type: UInt8,
                flags: UInt8 = 0, sequence: UInt32, fields: [BLEField]) {
        self.major = major
        self.minor = minor
        self.type = type
        self.flags = flags
        self.sequence = sequence
        self.fields = fields
    }

    public func field(tag: UInt8) -> BLEField? {
        fields.first { $0.tag == tag }
    }
}

public enum BLECodec {
    public static let maxMessage = 768
    public static let headerSize = 12
    public static let maxPayload = maxMessage - headerSize

    public static func encode(_ message: BLEMessage) throws -> Data {
        guard message.major == 1 else { throw BLECodecError.version }
        guard message.fields.count <= 64 else { throw BLECodecError.capacity }
        let sorted = try canonicalFields(message.fields)
        var payload = Data()
        for field in sorted {
            payload.append(field.tag)
            payload.append(field.wireType.rawValue)
            appendLE(UInt16(field.value.count), to: &payload)
            payload.append(field.value)
        }
        guard payload.count <= maxPayload else { throw BLECodecError.capacity }
        var output = Data(capacity: headerSize + payload.count)
        output.append(contentsOf: [0x4f, 0x50, message.major, message.minor,
                                   message.type, message.flags])
        appendLE(message.sequence, to: &output)
        appendLE(UInt16(payload.count), to: &output)
        output.append(payload)
        return output
    }

    /// Encodes a message only after applying the protocol's type-specific
    /// schema. Generic encoding remains available for canonical byte tests;
    /// transport submission uses this parity-preserving boundary.
    public static func encodeValidated(_ message: BLEMessage) throws -> Data {
        try validateSchema(message)
        return try encode(message)
    }

    public static func decode(_ data: Data) throws -> BLEMessage {
        guard data.count >= headerSize, data.count <= maxMessage else { throw BLECodecError.length }
        guard data[0] == 0x4f, data[1] == 0x50 else { throw BLECodecError.type }
        guard data[2] == 1 else { throw BLECodecError.version }
        let payloadLength = Int(readLE16(data, 10))
        guard payloadLength <= maxPayload, headerSize + payloadLength == data.count else {
            throw BLECodecError.length
        }
        var offset = headerSize
        var previousTag: UInt8?
        var previousMetricID: UInt16?
        var fields: [BLEField] = []
        while offset < data.count {
            guard data.count - offset >= 4 else { throw BLECodecError.length }
            let tag = data[offset]
            guard let wireType = BLEWireType(rawValue: data[offset + 1]) else {
                throw BLECodecError.type
            }
            let length = Int(readLE16(data, offset + 2))
            offset += 4
            guard length <= data.count - offset else { throw BLECodecError.length }
            let value = data.subdata(in: offset..<(offset + length))
            /* Optional launch evidence keeps its extension semantics, while
               DeviceInfo naming metadata remains subject to the generic
               OP/1.0 wire-width, UTF-8, and finite-value invariants. */
            if tag != 0x21 && tag != 0x22 {
                try validate(field: BLEField(tag: tag, wireType: wireType, value: value))
            }
            guard tag & 0x80 == 0 else { throw BLECodecError.requiredTag }
            if let previousTag, tag < previousTag { throw BLECodecError.order }
            if let previousTag, tag == previousTag, tag != 0x20 && tag != 0x21 { throw BLECodecError.duplicate }
            if tag == 0x20 {
                guard value.count >= 2 else { throw BLECodecError.width }
                let metricID = readLE16(value, 0)
                if let previousTag, tag == previousTag,
                   let previousMetricID, metricID <= previousMetricID {
                    throw BLECodecError.order
                }
                previousMetricID = metricID
            }
            previousTag = tag
            fields.append(BLEField(tag: tag, wireType: wireType, value: value))
            offset += length
        }
        return BLEMessage(major: data[2], minor: data[3], type: data[4],
                          flags: data[5], sequence: readLE32(data, 6), fields: fields)
    }

    private static func canonicalFields(_ fields: [BLEField]) throws -> [BLEField] {
        for field in fields { try validate(field: field) }
        for field in fields where field.tag == 0x20 {
            guard field.value.count >= 2 else { throw BLECodecError.width }
        }
        var output = fields
        output.sort {
            if $0.tag != $1.tag { return $0.tag < $1.tag }
            if $0.tag == 0x20 {
                return readLE16($0.value, 0) < readLE16($1.value, 0)
            }
            return false
        }
        for index in output.indices.dropFirst() {
            let previous = output[index - 1]
            let current = output[index]
            if previous.tag == current.tag, current.tag != 0x20 && current.tag != 0x21 {
                throw BLECodecError.duplicate
            }
            if previous.tag == current.tag, current.tag == 0x20,
               readLE16(previous.value, 0) >= readLE16(current.value, 0) {
                throw BLECodecError.order
            }
        }
        return output
    }

    public static func validateSchema(_ message: BLEMessage) throws {
        func required(_ tags: [(UInt8, BLEWireType, Int, Int)]) throws {
            for (tag, type, minimum, maximum) in tags {
                guard let field = message.field(tag: tag) else { throw BLECodecError.requiredTag }
                guard field.wireType == type,
                      field.value.count >= minimum, field.value.count <= maximum else {
                    throw BLECodecError.width
                }
            }
        }
        switch message.type {
        case 1:
            try required([(1, .utf8, 1, 64), (2, .utf8, 1, 96),
                           (3, .utf8, 1, 16), (4, .u32, 4, 4), (5, .bytes, 1, 32)])
            if let xmcFirmware = message.field(tag: 6) {
                guard xmcFirmware.wireType == .utf8,
                      !xmcFirmware.value.isEmpty,
                      xmcFirmware.value.count <= 32 else { throw BLECodecError.width }
            }
        case 2:
            try required([(1, .u8, 1, 1), (2, .u32, 4, 4),
                           (3, .u32, 4, 4), (4, .u64, 8, 8)])
        case 3:
            return
        case 4:
            try required([(1, .u16, 2, 2), (2, .u16, 2, 2),
                           (3, .u8, 1, 1), (4, .u32, 4, 4)])
            guard let threshold = message.field(tag: 1),
                  let magnitude = message.field(tag: 2),
                  readLE16(threshold.value, 0) >= ConfigEditor.minimumThresholdTenthsMPH,
                  readLE16(threshold.value, 0) <= ConfigEditor.maximumThresholdTenthsMPH,
                  readLE16(magnitude.value, 0) >= ConfigEditor.minimumMagnitude,
                  readLE16(magnitude.value, 0) <= ConfigEditor.maximumMagnitude,
                  message.field(tag: 3)!.value[0] <= 7 else { throw BLECodecError.range }
        case 5:
            try required([(1, .u8, 1, 1), (2, .u32, 4, 4), (3, .u32, 4, 4),
                           (4, .u16, 2, 2), (5, .u16, 2, 2), (6, .u8, 1, 1)])
        case 6:
            try required([(1, .u8, 1, 1)])
            guard let opcode = message.field(tag: 1)?.value.first else { throw BLECodecError.requiredTag }
            if opcode == 9 {
                try required([(2, .utf8, 1, DeviceNameContract.maximumUTF8Bytes)])
                guard let name = message.field(tag: 2),
                      let decoded = String(data: name.value, encoding: .utf8),
                      DeviceNameContract.validate(decoded) == .valid else {
                    throw BLECodecError.range
                }
            } else {
                guard message.field(tag: 2) == nil else { throw BLECodecError.range }
                guard opcode <= 8 else { throw BLECodecError.range }
            }
        case 7:
            try required([(1, .u8, 1, 1), (2, .u8, 1, 1)])
        case 8:
            try required([(1, .u64, 8, 8), (2, .u32, 4, 4)])
            let metrics = message.fields.filter { $0.tag == 0x20 }
            guard metrics.count == 5 else { throw BLECodecError.requiredTag }
            for (index, field) in metrics.enumerated() {
                guard field.wireType == .bytes, field.value.count >= 8,
                      readLE16(field.value, 0) == UInt16(index + 1) else {
                    throw BLECodecError.width
                }
                let flags = field.value[2]
                guard flags & 0xfc == 0, flags & 2 == 0 || flags & 1 != 0 else {
                    throw BLECodecError.range
                }
                let expected = 8 + (flags & 1 != 0 ? 8 : 0) + (flags & 2 != 0 ? 4 : 0)
                guard field.value.count == expected,
                      field.value[3] <= 4, field.value[4] <= 4,
                      field.value[5] <= 3, field.value[6] <= 6,
                      field.value[7] <= (index == 4 ? 22 : 14) else { throw BLECodecError.range }
                if flags & 1 != 0 {
                    let bits = UInt64(readLE32(field.value, 8)) |
                        UInt64(readLE32(field.value, 12)) << 32
                    guard Double(bitPattern: bits).isFinite else { throw BLECodecError.nonFinite }
                }
                if flags & 2 != 0 {
                    let confidence = Float(bitPattern: readLE32(field.value, 16))
                    guard confidence.isFinite else { throw BLECodecError.nonFinite }
                    guard (0...1).contains(confidence) else { throw BLECodecError.range }
                }
            }
            /* Timing is an optional diagnostic extension.  A future version,
               unknown mask, stale sequence, or malformed payload must not
               discard otherwise-valid shot metrics; decodeShot() leaves the
               extension absent unless the versioned decoder accepts it. */
        case 9:
            try required([(1, .bytes, 1, maxPayload)])
        case 10:
            try required([(1, .utf8, 1, 32), (2, .utf8, 8, 63),
                           (3, .utf8, 13, 256), (4, .bytes, 32, 32),
                           (5, .utf8, 1, 32)])
        case 11:
            try required([(1, .u8, 1, 1)])
        case 12:
            try required([(1, .u8, 1, 1), (2, .u8, 1, 1)])
        case 13:
            try required([(1, .u8, 1, 1)])
            guard let op = message.field(tag: 1)?.value.first, op <= 3 else { throw BLECodecError.range }
            let expected: [UInt8] = op == 0 ? [1] : op == 1 ? [1, 4] : op == 2 ? [1, 2, 3] : [1, 2]
            guard message.fields.map(\.tag).sorted() == expected else { throw BLECodecError.requiredTag }
            if op == 1 {
                try required([(4, .bool, 1, 1)])
                guard message.field(tag: 4)!.value[0] <= 1 else { throw BLECodecError.range }
            } else if op == 2 || op == 3 {
                try required([(2, .u64, 8, 8)])
                guard message.field(tag: 2)!.value.contains(where: { $0 != 0 }) else { throw BLECodecError.range }
                if op == 2 { try required([(3, .u32, 4, 4)]) }
            }
        case 14:
            try required([(1, .u8, 1, 1), (2, .u8, 1, 1), (3, .bool, 1, 1),
                          (4, .u64, 8, 8), (5, .u32, 4, 4), (6, .u64, 8, 8),
                          (7, .u32, 4, 4), (8, .u32, 4, 4), (9, .u32, 4, 4),
                          (10, .bytes, 0, 512), (11, .u8, 1, 1), (12, .u16, 2, 2)])
            guard message.fields.map(\.tag).sorted() == Array(1...12),
                  message.field(tag: 1)!.value[0] <= 3, message.field(tag: 2)!.value[0] <= 7,
                  message.field(tag: 3)!.value[0] <= 1, message.field(tag: 11)!.value[0] <= 5,
                  readLE16(message.field(tag: 12)!.value, 0) == 1 else { throw BLECodecError.range }
            let total = Int(readLE32(message.field(tag: 7)!.value, 0))
            let offset = Int(readLE32(message.field(tag: 9)!.value, 0))
            guard total <= RawCaptureCodec.maxBytes, offset <= total,
                  message.field(tag: 10)!.value.count <= total - offset else { throw BLECodecError.range }
        default:
            throw BLECodecError.type
        }
    }

    private static func validate(field: BLEField) throws {
        guard field.tag & 0x80 == 0 else { throw BLECodecError.requiredTag }
        if let width = field.wireType.fixedWidth, field.value.count != width {
            throw BLECodecError.width
        }
        switch field.wireType {
        case .f32:
            let bits = readLE32(field.value, 0)
            guard Float(bitPattern: bits).isFinite else { throw BLECodecError.nonFinite }
        case .f64:
            let bits = UInt64(readLE32(field.value, 0)) |
                UInt64(readLE32(field.value, 4)) << 32
            guard Double(bitPattern: bits).isFinite else { throw BLECodecError.nonFinite }
        case .utf8:
            guard String(data: field.value, encoding: .utf8) != nil else {
                throw BLECodecError.utf8
            }
        default:
            break
        }
    }

    public static func readLE16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    public static func readLE32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(readLE16(data, offset)) | UInt32(readLE16(data, offset + 2)) << 16
    }

    public static func appendLE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xff)); data.append(UInt8(value >> 8))
    }

    public static func appendLE(_ value: UInt32, to data: inout Data) {
        appendLE(UInt16(value & 0xffff), to: &data)
        appendLE(UInt16(value >> 16), to: &data)
    }
}
