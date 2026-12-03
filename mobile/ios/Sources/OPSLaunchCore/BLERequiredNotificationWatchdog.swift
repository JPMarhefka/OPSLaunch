// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum BLERequiredNotificationCallbackPolicy {
    public enum ActiveDecision: Equatable { case retain, lost }
    /// An old request's error may arrive after a successful reconciliation.
    /// The current characteristic state determines whether the live
    /// subscription still exists; the error remains diagnostic evidence.
    public static func active(isNotifying: Bool) -> ActiveDecision { isNotifying ? .retain : .lost }
    public static func afterConfirmation(_ recovery: inout AlphaNotificationRecoveryGate) -> AlphaNotificationRecoveryGate.Action {
        recovery.nextRecoveryRetry()
    }
}

/// Reconciles only required notification subscriptions in the current
/// handshake generation. The deadline belongs to the handshake policy;
/// neither observation nor retry can extend it.
public struct BLERequiredNotificationWatchdog: Equatable, Sendable {
    public struct Actions: Equatable, Sendable {
        public let confirmed: [UInt8]
        public let retry: [UInt8]
        public static let none = Self(confirmed: [], retry: [])
    }
    public static let intervalUS: UInt64 = 5_000_000
    public static let maxRetries: UInt8 = 2
    public private(set) var generation: UInt32 = 0
    public private(set) var deadlineUS: UInt64?
    private var nextCheckUS: UInt64 = 0
    private var retries: [UInt8: UInt8] = [:]

    public init() {}
    @discardableResult public mutating func begin(generation: UInt32, nowUS: UInt64, deadlineUS: UInt64) -> Bool {
        guard generation != 0, deadlineUS > nowUS else { return false }
        self.generation = generation; self.deadlineUS = deadlineUS
        nextCheckUS = nowUS.addingReportingOverflow(Self.intervalUS).overflow ? UInt64.max : nowUS + Self.intervalUS
        retries.removeAll(); return true
    }
    public mutating func cancel() { generation = 0; deadlineUS = nil; retries.removeAll() }
    public mutating func evaluate(generation: UInt32, nowUS: UInt64, subscribed: Set<UInt8>,
                                  notifying: Set<UInt8>, blocked: Set<UInt8>) -> Actions {
        guard generation != 0, generation == self.generation, let deadlineUS,
              nowUS < deadlineUS, nowUS >= nextCheckUS else { return .none }
        nextCheckUS = nowUS.addingReportingOverflow(Self.intervalUS).overflow ? UInt64.max : nowUS + Self.intervalUS
        let missing = BLEDiscoveryHealth.requiredNotificationChannels.subtracting(subscribed).subtracting(blocked).sorted()
        var confirmed: [UInt8] = [], retry: [UInt8] = []
        for channel in missing {
            if notifying.contains(channel) { confirmed.append(channel); continue }
            if reserveRetry(channel: channel, generation: generation) != nil { retry.append(channel) }
        }
        return Actions(confirmed: confirmed, retry: retry)
    }
    public func retryOrdinal(for channel: UInt8) -> UInt8 { retries[channel, default: 0] }
    /// A single claim gates the app's activation and one-shot post-connect sync.
    public mutating func claimActivation(generation: UInt32, nowUS: UInt64, health: BLEDiscoveryHealth) -> Bool {
        guard generation != 0, generation == self.generation, let deadlineUS,
              nowUS < deadlineUS, health.isReady else { return false }
        cancel(); return true
    }
    /// Both silent-callback and protected-access retries share this budget.
    public mutating func reserveRetry(channel: UInt8, generation: UInt32) -> UInt8? {
        guard generation != 0, generation == self.generation,
              BLEDiscoveryHealth.requiredNotificationChannels.contains(channel), deadlineUS != nil else { return nil }
        let count = retries[channel, default: 0]
        guard count < Self.maxRetries else { return nil }
        retries[channel] = count + 1
        return count + 1
    }
}
