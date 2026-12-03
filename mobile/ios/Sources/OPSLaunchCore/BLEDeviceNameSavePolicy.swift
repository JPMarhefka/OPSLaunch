// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Bounded, peer-scoped state for the three-step sensor-name transaction.
/// The UI may render these phases, but correctness lives here so a missing
/// subscription callback, Ack, or readback cannot leave an operation pending
/// forever or be completed by a stale peer.
public struct BLEDeviceNameSaveTransaction: Equatable {
    public enum Phase: Equatable {
        case waitingSubscription
        case waitingAck
        case waitingReadback
    }

    public static let timeoutUS: UInt64 = 10_000_000
    public let name: String
    public let sequence: UInt32
    public let generation: UInt32
    public let peerID: String
    public private(set) var phase: Phase
    public private(set) var deadlineUS: UInt64

    public init(name: String, sequence: UInt32, generation: UInt32,
                peerID: String, phase: Phase, nowUS: UInt64,
                timeoutUS: UInt64 = BLEDeviceNameSaveTransaction.timeoutUS) {
        self.name = name
        self.sequence = sequence
        self.generation = generation
        self.peerID = peerID
        self.phase = phase
        self.deadlineUS = nowUS > UInt64.max - timeoutUS ? UInt64.max : nowUS + timeoutUS
    }

    public func isExpired(nowUS: UInt64) -> Bool {
        nowUS >= deadlineUS
    }

    public mutating func advance(to phase: Phase, nowUS: UInt64,
                                 timeoutUS: UInt64 = BLEDeviceNameSaveTransaction.timeoutUS) {
        self.phase = phase
        self.deadlineUS = nowUS > UInt64.max - timeoutUS ? UInt64.max : nowUS + timeoutUS
    }

    public func acceptsAck(sequence: UInt32, generation: UInt32,
                           peerID: String, opcode: UInt8) -> Bool {
        self.sequence == sequence && self.generation == generation &&
            self.peerID == peerID && opcode == 9 && phase == .waitingAck
    }

    public func acceptsReadback(name: String, generation: UInt32,
                                peerID: String) -> Bool {
        self.name == name && self.generation == generation &&
            self.peerID == peerID && phase == .waitingReadback
    }
}
