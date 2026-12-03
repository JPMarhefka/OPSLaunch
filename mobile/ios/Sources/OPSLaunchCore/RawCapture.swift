// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RawCaptureLifecycle {
    /// Unexpected terminal stops are retained as one evidence event even when
    /// the firmware stopped before the app learned a capture identity. A
    /// caller may pass `alreadyRecorded` to keep retries/idempotent cleanup
    /// from creating duplicate records.
    public static func shouldRecordIncompleteEvidence(persistIncomplete: Bool,
                                                       alreadyRecorded: Bool) -> Bool {
        persistIncomplete && !alreadyRecorded
    }

    public static func modeUnconfirmedAfterTeardown(wasUnconfirmed: Bool, awaitingTerminalDisconnect: Bool) -> Bool {
        wasUnconfirmed && awaitingTerminalDisconnect
    }
    public static func terminalCallbackConfirmsDisconnect(expected: UUID?, actual: UUID, consumed: Bool) -> Bool {
        consumed && expected == actual
    }
    public static func shouldReportConnectionEnd(enabled: Bool, desired: Bool, pending: Bool,
                                                  transfer: Bool, holding: Bool, unconfirmed: Bool,
                                                  waitingForSubscription: Bool) -> Bool {
        enabled || desired || pending || transfer || holding || unconfirmed || waitingForSubscription
    }
}

/// Reconcile the latest user intent after an asynchronous mode reply.
public enum RawCaptureModeReconciliation {
    public static func requestedChange(desired: Bool, actual: Bool) -> Bool? {
        desired == actual ? nil : desired
    }
    public static func matchesShot(captureSequence: UInt32, captureTimeUS: UInt64,
                                   shotSequence: UInt32, shotTimeUS: UInt64) -> Bool {
        captureSequence == shotSequence && captureTimeUS == shotTimeUS
    }
    public static func failureLeavesModeUnconfirmed(previouslyUnconfirmed: Bool, lastKnownEnabled: Bool,
                                                     modeRequestMayHaveReachedDevice: Bool) -> Bool {
        previouslyUnconfirmed || lastKnownEnabled || modeRequestMayHaveReachedDevice
    }
}

public enum RawCaptureTimeoutAction: Equatable { case disable, retry, stop, disableUnconfirmed }
public enum RawCaptureTimeoutPolicy {
    public static func action(cancellationRequested: Bool, pendingDisable: Bool, retries: Int, writeIdle: Bool) -> RawCaptureTimeoutAction {
        if cancellationRequested && !pendingDisable { return .disable }
        if retries < 2 && writeIdle { return .retry }
        return pendingDisable ? .disableUnconfirmed : .stop
    }
}

public enum RawCaptureStaleRecoveryAction: Equatable { case retry, rearm, stop }

/// `OPS_RAW_STALE` means the firmware no longer has the requested hold/token.
/// A query can safely be reconciled a small number of times while the user
/// remains opted in; after that the app must stop locally and surface the
/// mode as unconfirmed instead of polling forever or accepting stale bytes.
public enum RawCaptureStaleRecoveryPolicy {
    public static let maxAttempts = 2

    public static func action(attempts: Int, desired: Bool, enabled: Bool,
                              cancelled: Bool) -> RawCaptureStaleRecoveryAction {
        guard desired, !cancelled, attempts < maxAttempts else { return .stop }
        return enabled ? .retry : .rearm
    }
}

public enum RawCaptureRequestBookkeeping {
    public static func retire(_ sequence: UInt32, purposes: inout [UInt32: String]) {
        if purposes[sequence] == "raw capture request" { purposes.removeValue(forKey: sequence) }
    }
}

public enum RawCaptureError: Error, Equatable {
    case malformed, unsupportedVersion, invalidLength, invalidCounts, invalidFlags, crcMismatch, identityMismatch, incomplete
}

public struct RawCaptureMetadata: Codable, Equatable, Sendable {
    public let sequence: UInt32
    public let completedAtUS: UInt64
    public let byteCount: Int
    public let crc32: UInt32
    public let iCount: Int
    public let qCount: Int
    public let szCount: Int
    public let flags: UInt16
}

public enum RawCaptureCodec {
    public static let maxBytes = 31_872
    public static let chunkBytes = 512
    public static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0) }
        }
        return crc ^ UInt32.max
    }
    public static func decode(_ data: Data, expectedCRC: UInt32) throws -> RawCaptureMetadata {
        guard (128...maxBytes).contains(data.count) else { throw RawCaptureError.invalidLength }
        let b = [UInt8](data)
        func u16(_ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i+1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i+2)) << 16 }
        func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) | UInt64(u32(i+4)) << 32 }
        guard Array(b[0..<4]) == Array("OPRC".utf8) else { throw RawCaptureError.malformed }
        guard u16(4) == 1, u16(6) == 128 else { throw RawCaptureError.unsupportedVersion }
        guard Int(u32(8)) == data.count else { throw RawCaptureError.invalidLength }
        let i = Int(u16(32)), q = Int(u16(34)), sz = Int(u16(36))
        guard i <= 4096, q <= 4096, sz <= 320,
              128 + 2*i + 2*q + 48*sz == data.count else { throw RawCaptureError.invalidCounts }
        let flags = u16(38)
        guard flags & 0xf000 == 0, b[125] == 1, b[126] == 0, b[127] == 0,
              (flags & 0x80 == 0 || flags & 0x40 != 0) else { throw RawCaptureError.invalidFlags }
        for (mask, range) in [(UInt16(1),40..<48), (2,48..<56), (4,64..<72), (256,80..<83), (512,83..<86), (1024,104..<116)] {
            if flags & mask == 0 && range.contains(where: { b[$0] != 0 }) { throw RawCaptureError.invalidFlags }
        }
        if flags & 256 == 0 && (u16(86) != 0 || u64(88) != 0) { throw RawCaptureError.invalidFlags }
        if flags & 512 == 0 && u64(96) != 0 { throw RawCaptureError.invalidFlags }
        let start = 128 + 2*i + 2*q
        for index in 0..<sz {
            let p = start + index*48
            let speedCount = Int(b[p+4]), magnitudeCount = Int(b[p+5])
            guard speedCount <= 5, magnitudeCount <= 5 else { throw RawCaptureError.invalidCounts }
            for slot in speedCount..<5 where u32(p+8+4*slot) != 0 { throw RawCaptureError.invalidFlags }
            for slot in magnitudeCount..<5 where u32(p+28+4*slot) != 0 { throw RawCaptureError.invalidFlags }
        }
        if flags & 256 != 0 {
            let record = Int(u16(80)), peak = Int(b[82])
            guard record < sz, peak < Int(b[start + record*48 + 4]) else { throw RawCaptureError.invalidCounts }
        }
        if flags & 512 != 0 {
            let record = Int(u16(84)), peak = Int(b[83])
            guard record < sz, peak < Int(b[start + record*48 + 4]) else { throw RawCaptureError.invalidCounts }
        }
        guard crc32(data) == expectedCRC else { throw RawCaptureError.crcMismatch }
        return RawCaptureMetadata(sequence: u32(12), completedAtUS: u64(16), byteCount: data.count,
                                  crc32: expectedCRC, iCount: i, qCount: q, szCount: sz, flags: flags)
    }
}

/// One immutable identity per transfer. Exact duplicate of the immediately
/// preceding chunk is tolerated; any other order or identity is rejected.
public struct RawCaptureTransferCoordinator {
    public let deviceID: String
    public let connectionEpoch: UInt32
    public private(set) var token: UInt64 = 0
    public private(set) var sequence: UInt32 = 0
    public private(set) var completedAtUS: UInt64 = 0
    public private(set) var total = 0
    public private(set) var expectedCRC: UInt32 = 0
    public private(set) var bytes = Data()
    private var previousOffset: Int?
    public init(deviceID: String, connectionEpoch: UInt32) {
        self.deviceID = deviceID; self.connectionEpoch = connectionEpoch
    }
    public mutating func begin(token: UInt64, sequence: UInt32, completedAtUS: UInt64, total: Int, crc: UInt32) -> Bool {
        guard self.token == 0, token != 0, (128...RawCaptureCodec.maxBytes).contains(total) else { return false }
        self.token = token; self.sequence = sequence; self.completedAtUS = completedAtUS
        self.total = total; self.expectedCRC = crc; bytes = Data(); bytes.reserveCapacity(total); return true
    }
    public mutating func accept(token: UInt64, sequence: UInt32, completedAtUS: UInt64, offset: Int, bytes chunk: Data) -> Bool {
        guard self.token == token, self.sequence == sequence, self.completedAtUS == completedAtUS,
              offset >= 0, offset < total else { return false }
        let expectedCount = min(RawCaptureCodec.chunkBytes, total - offset)
        guard chunk.count == expectedCount else { return false }
        if let previousOffset, offset == previousOffset {
            return offset + chunk.count <= bytes.count && bytes.subdata(in: offset..<(offset + chunk.count)) == chunk
        }
        guard offset == bytes.count else { return false }
        previousOffset = offset; bytes.append(chunk); return true
    }
    public func finish() throws -> Data {
        guard token != 0, bytes.count == total else { throw RawCaptureError.incomplete }
        let metadata = try RawCaptureCodec.decode(bytes, expectedCRC: expectedCRC)
        guard metadata.sequence == sequence, metadata.completedAtUS == completedAtUS else { throw RawCaptureError.identityMismatch }
        return bytes
    }
}
