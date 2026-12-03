// SPDX-License-Identifier: AGPL-3.0-or-later

/// Coordinates the optional command-reply indication subscription for one
/// live BLE connection. A command stays owned by this policy from the user's
/// tap through its correlated CommandAck; no second command can be admitted
/// while that ownership is active.
public struct AlphaCommandReplySubscriptionPolicy: Equatable {
    public static let replyChannel: UInt8 = 3
    public static let subscriptionDeadlineUS: UInt64 = 10_000_000

    public enum Failure: Equatable {
        case subscriptionFailed
        case timedOut
        case connectionEnded
        case sendFailed
        case unknownOutcome
    }

    public enum Action: Equatable {
        case none
        case requestSubscription
        case send(GuardedCommand)
        case failed(GuardedCommand, Failure)
    }

    private enum Phase: Equatable {
        case idle
        case waitingForSubscription
        case readyToSend
        case waitingForAcknowledgement(sequence: UInt32)
    }

    public private(set) var pendingCommand: GuardedCommand?
    public private(set) var deadlineUS: UInt64?
    public private(set) var connectionGeneration: UInt32?
    private var phase: Phase = .idle

    /// A type-6 frame was handed to CoreBluetooth, so a later transport
    /// retirement cannot claim that the device definitely did not receive it.
    public var isAwaitingAcknowledgement: Bool {
        if case .waitingForAcknowledgement = phase { return true }
        return false
    }

    public init() {}

    /// Returns a subscription request or a send decision. A duplicate tap is
    /// deliberately ignored while any command is waiting for its subscription
    /// or its device acknowledgement.
    @discardableResult
    public mutating func request(
        _ command: GuardedCommand,
        nowUS: UInt64,
        connectionGeneration: UInt32,
        replyChannelSubscribed: Bool
    ) -> Action {
        guard pendingCommand == nil else { return .none }
        pendingCommand = command
        self.connectionGeneration = connectionGeneration
        if replyChannelSubscribed {
            phase = .readyToSend
            deadlineUS = nil
            return .send(command)
        }
        phase = .waitingForSubscription
        deadlineUS = nowUS &+ Self.subscriptionDeadlineUS
        return .requestSubscription
    }

    /// Consumes only a callback belonging to the current connection and the
    /// pending subscription. Stale or duplicate callbacks cannot release a
    /// second command.
    @discardableResult
    public mutating func observeSubscription(
        nowUS: UInt64,
        connectionGeneration: UInt32,
        isNotifying: Bool,
        hasError: Bool
    ) -> Action {
        guard phase == .waitingForSubscription,
              self.connectionGeneration == connectionGeneration,
              let command = pendingCommand else { return .none }
        if let deadlineUS, nowUS >= deadlineUS {
            return fail(command, reason: .timedOut)
        }
        guard !hasError, isNotifying else {
            return fail(command, reason: .subscriptionFailed)
        }
        phase = .readyToSend
        deadlineUS = nil
        return .send(command)
    }

    /// Converts the one subscription release into an in-flight command. The
    /// caller reserves the protocol sequence immediately before this method;
    /// the sequence is retained until the matching CommandAck arrives.
    public mutating func markSent(
        _ command: GuardedCommand,
        sequence: UInt32,
        connectionGeneration: UInt32
    ) -> Bool {
        guard pendingCommand == command,
              phase == .readyToSend,
              self.connectionGeneration == connectionGeneration else { return false }
        phase = .waitingForAcknowledgement(sequence: sequence)
        deadlineUS = nil
        return true
    }

    /// Returns true only for the exact protocol sequence owned by this
    /// command. The caller remains responsible for presenting the numeric
    /// result from the ACK.
    @discardableResult
    public mutating func observeAcknowledgement(sequence: UInt32) -> Bool {
        guard case .waitingForAcknowledgement(let expected) = phase,
              expected == sequence else { return false }
        clear()
        return true
    }

    @discardableResult
    public mutating func expire(nowUS: UInt64, connectionGeneration: UInt32) -> Action {
        guard phase == .waitingForSubscription,
              self.connectionGeneration == connectionGeneration,
              let command = pendingCommand,
              let deadlineUS,
              nowUS >= deadlineUS else { return .none }
        return fail(command, reason: .timedOut)
    }

    /// Clears a waiting subscription or in-flight command during teardown.
    /// The caller uses the returned action to show a concrete cancellation
    /// result; no protocol frame is sent by this transition.
    @discardableResult
    public mutating func cancel(reason: Failure = .connectionEnded) -> Action {
        guard let command = pendingCommand else { return .none }
        return fail(command, reason: reason)
    }

    private mutating func fail(_ command: GuardedCommand, reason: Failure) -> Action {
        clear()
        return .failed(command, reason)
    }

    private mutating func clear() {
        pendingCommand = nil
        deadlineUS = nil
        connectionGeneration = nil
        phase = .idle
    }
}
