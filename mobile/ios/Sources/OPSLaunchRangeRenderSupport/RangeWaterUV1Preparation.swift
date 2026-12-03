// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Main-actor owned lifecycle state for one authenticated Water UV1 carrier.
/// The ticket is the generation boundary: an obsolete completion can neither
/// publish nor clear a newer generation's task/cache entry.
public struct RangeWaterUV1Preparation: Sendable {
    public struct Ticket: Hashable, Sendable {
        public let identity: String
        public let resourceID: String
        public let generation: UInt64

        fileprivate init(identity: String, resourceID: String, generation: UInt64) {
            self.identity = identity
            self.resourceID = resourceID
            self.generation = generation
        }
    }

    private var nextGeneration: UInt64 = 0
    private var nextWaiter: UInt64 = 0
    private var current: [String: Ticket] = [:]
    private var ready: Set<Ticket> = []
    private var waiters: [Ticket: Set<UInt64>] = [:]

    public init() {}

    public mutating func begin(identity: String, resourceID: String) -> Ticket? {
        guard !identity.isEmpty, !resourceID.isEmpty else { return nil }
        if let existing = current[identity] {
            guard existing.resourceID == resourceID else { return nil }
            return existing
        }
        guard nextGeneration < UInt64.max else { return nil }
        nextGeneration &+= 1
        let ticket = Ticket(identity: identity, resourceID: resourceID, generation: nextGeneration)
        current[identity] = ticket
        return ticket
    }

    public func isCurrent(_ ticket: Ticket) -> Bool {
        current[ticket.identity] == ticket
    }

    public func isReady(_ ticket: Ticket) -> Bool {
        isCurrent(ticket) && ready.contains(ticket)
    }

    public func hasWaiters(_ ticket: Ticket) -> Bool {
        !(waiters[ticket] ?? []).isEmpty
    }

    /// Registers one logical load continuation against the ticket.  Duplicate
    /// loads share the ticket and preparation task, but each receives its own
    /// waiter identity so one cancellation cannot retire the other.
    public mutating func registerWaiter(for ticket: Ticket) -> UInt64? {
        guard isCurrent(ticket), nextWaiter < UInt64.max else { return nil }
        nextWaiter &+= 1
        waiters[ticket, default: []].insert(nextWaiter)
        return nextWaiter
    }

    /// Removes exactly one waiter.  The return value says that an unpublished
    /// generation became unowned and should have its shared task canceled and
    /// its ticket retired by the owner of that task.
    @discardableResult
    public mutating func releaseWaiter(for ticket: Ticket, waiter: UInt64) -> Bool {
        guard isCurrent(ticket), var active = waiters[ticket], active.remove(waiter) != nil else {
            return false
        }
        if active.isEmpty {
            waiters[ticket] = nil
            if !ready.contains(ticket) {
                current[ticket.identity] = nil
                return true
            }
        } else {
            waiters[ticket] = active
        }
        return false
    }

    public mutating func publish(_ ticket: Ticket) -> Bool {
        guard !Task.isCancelled, isCurrent(ticket), ready.contains(ticket) || hasWaiters(ticket) else {
            return false
        }
        ready.insert(ticket)
        return true
    }

    @discardableResult
    public mutating func retire(dependingOn resourceID: String) -> [Ticket] {
        let tickets = current.values
            .filter { $0.resourceID == resourceID }
            .sorted { $0.generation < $1.generation }
        for ticket in tickets {
            current[ticket.identity] = nil
            ready.remove(ticket)
            waiters[ticket] = nil
        }
        return tickets
    }
}
