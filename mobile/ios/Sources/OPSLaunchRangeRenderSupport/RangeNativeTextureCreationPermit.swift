// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A single cancellable ownership permit for authenticated Native29 texture
/// creation. Waiters are queued in actor order; cancellation removes only the
/// exact waiter. A lease carries both the permit identity and a monotonically
/// increasing token, so a stale completion cannot release a successor.
public actor RangeNativeTextureCreationPermit {
    public struct Lease: Equatable, Sendable {
        fileprivate let permitID: UInt64
        fileprivate let token: UInt64
    }

    private struct Waiter {
        let id: UInt64
        let continuation: CheckedContinuation<Lease, Error>
    }

    private let permitID: UInt64
    private var nextToken: UInt64 = 0
    private var nextWaiterID: UInt64 = 0
    private var owner: Lease?
    private var waiters: [Waiter] = []

    public init() {
        permitID = UInt64.random(in: 1...UInt64.max)
    }

    public func acquire() async throws -> Lease {
        try Task.checkCancellation()
        if owner == nil {
            let lease = issueLease()
            owner = lease
            return lease
        }

        nextWaiterID &+= 1
        let waiterID = nextWaiterID
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: waiterID, continuation: continuation))
                }
            }
        }, onCancel: {
            Task { await self.cancel(waiterID: waiterID) }
        })
    }

    public func release(_ lease: Lease) {
        // Stale or cross-permit releases are intentionally no-ops.
        guard owner == lease, lease.permitID == permitID else { return }
        owner = nil
        grantNextIfAvailable()
    }

    public func withPermit<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        let lease = try await acquire()
        defer { release(lease) }
        // Cancellation can arrive after acquire() resumes but before the
        // operation starts. Do not begin a new native creation in that gap;
        // the defer still holds ownership until any already-running body
        // unwinds and releases this exact lease.
        try Task.checkCancellation()
        return try await operation()
    }

    private func issueLease() -> Lease {
        nextToken &+= 1
        return Lease(permitID: permitID, token: nextToken)
    }

    private func cancel(waiterID: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == waiterID }) else {
            // Actor isolation makes enqueue and this lookup atomic. If the
            // continuation has not been enqueued yet, acquire() will observe
            // Task.isCancelled before appending it; there is no tombstone to
            // retain or accidentally apply to a later waiter ID.
            return
        }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func grantNextIfAvailable() {
        while !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            let lease = issueLease()
            owner = lease
            waiter.continuation.resume(returning: lease)
            return
        }
    }
}
