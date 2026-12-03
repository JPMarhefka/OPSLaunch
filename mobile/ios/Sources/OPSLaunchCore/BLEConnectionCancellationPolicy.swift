// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Coordinates the terminal callback from a failed CoreBluetooth connection
/// with an explicit user retry. CoreBluetooth may deliver didDisconnect for a
/// cancelled attempt after the UI has asked to retry; starting the new session
/// before consuming that callback lets the old callback tear down the new
/// generation. The policy is keyed by peripheral identity and keeps no timer.
public struct BLEConnectionCancellationPolicy: Equatable, Sendable {
    public enum RetryAction: Equatable, Sendable {
        case startNow
        case waitingForTerminalCallback
        case ignored
    }

    public enum TerminalAction: Equatable, Sendable {
        case noRetry
        case startRetry
        case ignored
    }

    private var peripheralID: UUID?
    private var awaitingTerminalCallback = false
    private var retryRequested = false

    public init() {}

    public var isAwaitingTerminalCallback: Bool {
        awaitingTerminalCallback
    }

    public var hasPendingRetry: Bool {
        retryRequested
    }

    /// Arms cancellation tracking after a failed attempt. A peripheral that
    /// is already disconnected cannot produce a useful terminal callback, so
    /// retry may begin immediately in that case.
    public mutating func begin(peripheralID: UUID,
                               awaitingTerminalCallback: Bool) {
        self.peripheralID = peripheralID
        self.awaitingTerminalCallback = awaitingTerminalCallback
        retryRequested = false
    }

    /// Records explicit retry intent. Repeated taps while waiting remain one
    /// pending intent and do not create additional connection attempts.
    public mutating func requestRetry(peripheralID: UUID) -> RetryAction {
        guard self.peripheralID == peripheralID else { return .ignored }
        guard awaitingTerminalCallback else { return .startNow }
        retryRequested = true
        return .waitingForTerminalCallback
    }

    /// Consumes exactly one old-generation didFail/didDisconnect callback.
    /// A second callback cannot affect the retried generation.
    public mutating func consumeTerminalCallback(peripheralID: UUID) -> TerminalAction {
        guard self.peripheralID == peripheralID, awaitingTerminalCallback else {
            return .ignored
        }
        awaitingTerminalCallback = false
        self.peripheralID = nil
        defer { retryRequested = false }
        return retryRequested ? .startRetry : .noRetry
    }

    public mutating func clear() {
        peripheralID = nil
        awaitingTerminalCallback = false
        retryRequested = false
    }
}
