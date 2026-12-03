// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Transport-neutral policy for the bounded live BLE connection handshake.
/// CoreBluetooth callbacks are delivered to the app actor, while this value
/// owns the generation and deadline rules so stale callbacks cannot revive a
/// failed session or extend a stuck phase.
public struct BLEConnectionHandshakePolicy: Equatable, Sendable {
    public static let phaseBudgetUS: UInt64 = 30_000_000

    public enum Phase: String, Equatable, Sendable {
        case idle, connecting, discovering, subscribing, ready, failed
    }

    public enum Failure: String, Equatable, Sendable {
        case connectionFailed
        case missingService
        case discoveryFailed
        case incompleteCharacteristics
        case requiredNotificationFailed
        case deadlineExpired

        /// Stable user-facing wording for the terminal reason. Keep the raw
        /// value for diagnostics and fixtures; this text is deliberately
        /// specific so a missing service, discovery error, and timeout are
        /// distinguishable after transport teardown.
        public var displayName: String {
            switch self {
            case .connectionFailed: return "connection failed"
            case .missingService: return "service missing"
            case .discoveryFailed: return "service discovery failed"
            case .incompleteCharacteristics: return "characteristics incomplete"
            case .requiredNotificationFailed: return "required notification failed"
            case .deadlineExpired: return "handshake timed out"
            }
        }
    }

    public private(set) var generation: UInt32 = 0
    public private(set) var phase: Phase = .idle
    public private(set) var deadlineUS: UInt64?
    public private(set) var failure: Failure?

    public init() {}

    @discardableResult
    public mutating func begin(generation: UInt32, nowUS: UInt64) -> Bool {
        guard generation != 0 else { return false }
        self.generation = generation
        phase = .connecting
        failure = nil
        deadlineUS = Self.deadline(nowUS)
        return true
    }

    /// Advances only the current generation. Duplicate callbacks for the
    /// current phase are deliberately ignored and do not move the deadline.
    @discardableResult
    public mutating func advance(generation: UInt32, to next: Phase,
                                 nowUS: UInt64) -> Bool {
        guard generation == self.generation, failure == nil else { return false }
        guard isForward(from: phase, to: next) else { return false }
        phase = next
        deadlineUS = next == .ready ? nil : Self.deadline(nowUS)
        return true
    }

    @discardableResult
    public mutating func fail(generation: UInt32, reason: Failure) -> Bool {
        guard generation == self.generation, phase != .idle,
              phase != .ready, failure == nil else { return false }
        phase = .failed
        failure = reason
        deadlineUS = nil
        return true
    }

    /// Expires only the active generation and only while a handshake phase is
    /// pending. Ready sensor startup has no handshake deadline.
    @discardableResult
    public mutating func expire(nowUS: UInt64, generation: UInt32) -> Failure? {
        guard generation == self.generation, failure == nil,
              phase != .idle, phase != .ready,
              let deadlineUS, nowUS >= deadlineUS else { return nil }
        phase = .failed
        failure = .deadlineExpired
        self.deadlineUS = nil
        return .deadlineExpired
    }

    public mutating func teardown() {
        generation = 0
        phase = .idle
        deadlineUS = nil
        failure = nil
    }

    public var retryAvailable: Bool { phase == .failed && failure != nil }

    private static func deadline(_ nowUS: UInt64) -> UInt64 {
        UInt64.max - nowUS < phaseBudgetUS ? UInt64.max : nowUS + phaseBudgetUS
    }

    private func isForward(from current: Phase, to next: Phase) -> Bool {
        switch (current, next) {
        case (.connecting, .discovering),
             (.discovering, .subscribing),
             (.subscribing, .ready):
            return true
        default:
            return false
        }
    }
}
