import Foundation

/// Owns the single in-flight residency request without coupling request policy
/// to the async planning task itself.  A ticket remains unique after cancel so
/// a stale task cannot finish (and clear) a later request.
public struct RangeResidencyRequestGate: Equatable, Sendable {
    public enum Trigger: Equatable, Sendable {
        case periodic
        case explicit
    }

    public struct Ticket: Equatable, Sendable {
        fileprivate let rawValue: UInt64
    }

    private struct Handoff: Equatable, Sendable {
        let generation: UInt64
        let attempt: UInt64
    }

    private var nextTicket: UInt64 = 0
    private var activeTicket: Ticket?
    private var awaitingHandoff: Handoff?

    public init() {}

    /// Returns whether a periodic refresh is already owned by an active
    /// request.  This is deliberately side-effect free: callers must perform
    /// this check before touching clocks, leases, or task state.
    public func shouldCoalesce(_ trigger: Trigger) -> Bool {
        trigger == .periodic && activeTicket != nil
    }

    /// Returns whether the request still owns the gate. This is intentionally
    /// separate from the trajectory/lease fence: a request can be retired at
    /// a lifecycle boundary without advancing either of those counters.
    public func isCurrent(_ ticket: Ticket) -> Bool {
        activeTicket == ticket
    }

    /// Returns whether a bounded preparation step may continue.  Callers use
    /// this at cancellation-sensitive loop and await boundaries so a task
    /// superseded by an explicit request stops doing expensive work before
    /// the later publication fences run.
    public func shouldContinueWork(_ ticket: Ticket,
                                   taskIsCancelled: Bool) -> Bool {
        !taskIsCancelled && activeTicket == ticket
    }

    /// Begins ownership of the next request.  Explicit callers retire an old
    /// owner with `cancel()` before calling this method.
    @discardableResult
    public mutating func begin() -> Ticket {
        precondition(nextTicket < UInt64.max, "residency request ticket exhausted")
        nextTicket += 1
        let ticket = Ticket(rawValue: nextTicket)
        activeTicket = ticket
        awaitingHandoff = nil
        return ticket
    }

    /// Finishes only the currently-owned request.  A stale completion returns
    /// false and cannot clear a replacement owner.
    @discardableResult
    public mutating func finish(_ ticket: Ticket) -> Bool {
        guard activeTicket == ticket else { return false }
        // Planning/task work can finish after its root has been staged. Keep
        // ownership until the exact UIKit render ACK or matching failure so a
        // periodic tick cannot supersede an unacknowledged presentation.
        guard awaitingHandoff == nil else { return false }
        activeTicket = nil
        return true
    }

    /// Associates the still-owned task with the exact render handoff it
    /// staged. The generation/attempt pair prevents a delayed callback from a
    /// previous root from releasing the current request.
    @discardableResult
    public mutating func markAwaitingPresentation(_ ticket: Ticket,
                                                  generation: UInt64,
                                                  attempt: UInt64) -> Bool {
        guard activeTicket == ticket, awaitingHandoff == nil else { return false }
        awaitingHandoff = Handoff(generation: generation, attempt: attempt)
        return true
    }

    /// Completes the owned handoff on either its matching full render ACK or
    /// its matching current renderer failure. Stale or superseded callbacks
    /// cannot clear a newer request.
    @discardableResult
    public mutating func completePresentation(_ ticket: Ticket,
                                             generation: UInt64,
                                             attempt: UInt64) -> Bool {
        guard activeTicket == ticket,
              awaitingHandoff == Handoff(generation: generation, attempt: attempt) else {
            return false
        }
        activeTicket = nil
        awaitingHandoff = nil
        return true
    }

    /// Retires the current owner while preserving ticket monotonicity.
    public mutating func cancel() {
        activeTicket = nil
        awaitingHandoff = nil
    }
}
