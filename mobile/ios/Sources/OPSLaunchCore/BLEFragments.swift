// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum FragmentResult: Equatable {
    case incomplete
    case complete(Data)
}

/// Structured evidence that an expired partial transfer was replaced by a
/// valid START frame.  The fact is intentionally separate from FragmentResult
/// so successful recovery remains an ordinary incomplete/complete feed and
/// does not surface as a current protocol error.
public struct BLEFragmentExpiryTransition: Equatable {
    public let timestampUS: UInt64
    public let expiredTransferID: UInt16
    public let expiredTotalLength: UInt16
    public let expiredReceivedLength: Int
    public let newTransferID: UInt16
    public let reason: String

    public init(timestampUS: UInt64, expiredTransferID: UInt16,
                expiredTotalLength: UInt16, expiredReceivedLength: Int,
                newTransferID: UInt16, reason: String) {
        self.timestampUS = timestampUS
        self.expiredTransferID = expiredTransferID
        self.expiredTotalLength = expiredTotalLength
        self.expiredReceivedLength = max(0, expiredReceivedLength)
        self.newTransferID = newTransferID
        self.reason = reason
    }
}

public struct BLEFragmentReassembler {
    public static let headerSize = 8
    public static let maxStorage = 768
    public static let timeoutUS: UInt64 = 5_000_000

    private var active = false
    private var transferID: UInt16 = 0
    private var totalLength = 0
    private var receivedLength = 0
    private var lastActivityUS: UInt64 = 0
    private var storage = Data(repeating: 0, count: maxStorage)
    private var received = [Bool](repeating: false, count: maxStorage)
    public private(set) var lastExpiryTransition: BLEFragmentExpiryTransition?

    public init() {
        lastExpiryTransition = nil
    }

    public static func encode(flags: UInt8, transferID: UInt16, totalLength: UInt16,
                              offset: UInt16, data: Data) throws -> Data {
        guard flags & ~UInt8(3) == 0, totalLength > 0,
              Int(totalLength) <= maxStorage, Int(offset) <= Int(totalLength),
              data.count <= Int(totalLength) - Int(offset),
              (flags & 1 == 0 || offset == 0),
              (flags & 2 == 0 || Int(offset) + data.count == Int(totalLength)) else {
            throw BLECodecError.fragment
        }
        var output = Data([0xa5, flags])
        BLECodec.appendLE(transferID, to: &output)
        BLECodec.appendLE(totalLength, to: &output)
        BLECodec.appendLE(offset, to: &output)
        output.append(data)
        return output
    }

    public mutating func feed(_ frame: Data, nowUS: UInt64) throws -> FragmentResult {
        lastExpiryTransition = nil
        guard frame.count >= Self.headerSize else { throw BLECodecError.fragment }
        let flags = frame[1]
        let id = BLECodec.readLE16(frame, 2)
        let total = Int(BLECodec.readLE16(frame, 4))
        let offset = Int(BLECodec.readLE16(frame, 6))
        let payload = frame.subdata(in: Self.headerSize..<frame.count)
        let clockRegressed = active && nowUS < lastActivityUS
        let expired = active && nowUS >= lastActivityUS &&
            nowUS - lastActivityUS > Self.timeoutUS
        guard frame[0] == 0xa5, flags & ~UInt8(3) == 0, total > 0,
              total <= Self.maxStorage, offset <= total,
              payload.count <= total - offset,
              (flags & 1 == 0 || offset == 0),
              (flags & 2 == 0 || offset + payload.count == total) else {
            if expired { reset() }
            throw BLECodecError.fragment
        }
        if expired || clockRegressed {
            let expiredTransferID = transferID
            let expiredTotalLength = UInt16(totalLength)
            let expiredReceivedLength = receivedLength
            reset()
            if flags & 1 == 0 { throw BLECodecError.timeout }
            lastExpiryTransition = BLEFragmentExpiryTransition(
                timestampUS: nowUS, expiredTransferID: expiredTransferID,
                expiredTotalLength: expiredTotalLength,
                expiredReceivedLength: expiredReceivedLength,
                newTransferID: id,
                reason: clockRegressed ? "clock_regression_transfer_replaced" :
                    "expired_transfer_replaced")
        }
        if flags & 1 != 0 {
            if !active {
                reset()
                active = true; transferID = id; totalLength = total
            } else if id != transferID || total != totalLength {
                throw BLECodecError.fragment
            }
        } else if !active || id != transferID || total != totalLength {
            throw BLECodecError.fragment
        }
        for index in payload.indices {
            let target = offset + index
            if received[target] && storage[target] != payload[index] {
                throw BLECodecError.overlap
            }
        }
        for index in payload.indices {
            let target = offset + index
            if !received[target] {
                storage[target] = payload[index]
                received[target] = true
                receivedLength += 1
            }
        }
        lastActivityUS = nowUS
        guard flags & 2 != 0 else { return .incomplete }
        guard receivedLength == totalLength else { throw BLECodecError.fragment }
        let result = storage.prefix(totalLength)
        reset()
        return .complete(Data(result))
    }

    public mutating func reset() {
        active = false; transferID = 0; totalLength = 0; receivedLength = 0
        lastActivityUS = 0
        storage = Data(repeating: 0, count: Self.maxStorage)
        received = [Bool](repeating: false, count: Self.maxStorage)
    }
}
