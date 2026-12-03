// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A prepared residency/render transaction. The root is assembled off-screen;
/// UIKit acknowledges this token only after it has attached that root and
/// applied its camera.
public struct RangeRenderHandoffToken: Equatable, Sendable {
    public let generation: UInt64
    public let resourceIDs: Set<String>
    /// Trajectory epoch that produced this root. A UIKit acknowledgement
    /// from an older shot must never commit a successor's static root or
    /// restore its clock.
    public let trajectoryEpoch: UInt64

    public init(generation: UInt64,
                resourceIDs: Set<String>,
                trajectoryEpoch: UInt64 = 0) {
        self.generation = generation
        self.resourceIDs = resourceIDs
        self.trajectoryEpoch = trajectoryEpoch
    }
}

/// Stable identity for the content of a prepared scene transaction. Camera
/// interpolation and ball motion deliberately do not belong here: they can
/// update in place while this identity remains unchanged. Components are
/// sorted so planner dictionary/set order cannot manufacture a new scene.
public struct RangeRenderContentSignature: Hashable, Sendable {
    public let components: [String]

    public init(_ components: [String]) {
        self.components = components.sorted()
    }

    /// Use when the caller already emits deterministic component order. This
    /// avoids a second sort on the residency hot path.
    public init(sortedComponents: [String]) {
        self.components = sortedComponents
    }
}

/// Whether a keyed instance batch is represented by GPU groups or by its
/// staged clone fallback. An admitted empty group list must never cause the
/// fallback clones to be removed on a later root handoff.
public enum RangeRenderBatchAdmission: String, Equatable, Sendable {
    case gpu
    case cloneFallback

    public var shouldKeepStagedClones: Bool { self == .cloneFallback }
}

/// Main-actor-friendly generation gate for asynchronous UIKit acknowledgements.
/// A superseding token invalidates an older callback without surfacing an error.
public struct RangeRenderHandoffGate: Equatable, Sendable {
    public private(set) var prepared: RangeRenderHandoffToken?
    public private(set) var preparedAttempt: UInt64?
    public private(set) var displayedGeneration: UInt64 = 0
    public private(set) var displayedAttempt: UInt64 = 0
    public private(set) var displayedTrajectoryEpoch: UInt64 = 0

    public init() {}

    @discardableResult
    public mutating func prepare(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        guard token.trajectoryEpoch >= displayedTrajectoryEpoch else { return false }
        let isNewerThanDisplayed = token.generation > displayedGeneration ||
            (token.generation == displayedGeneration && attempt > displayedAttempt)
        guard isNewerThanDisplayed else { return false }
        if let prepared {
            // A lower generation or older attempt must never replace a newer
            // pending root. An exact duplicate is already scheduled and needs
            // no second ack. Attempts only participate in ordering within the
            // same generation; a newer generation always supersedes.
            guard token.trajectoryEpoch >= prepared.trajectoryEpoch else { return false }
            let isNewerThanPrepared = token.generation > prepared.generation ||
                (token.generation == prepared.generation &&
                 attempt > (preparedAttempt ?? 0))
            guard isNewerThanPrepared else { return false }
        }
        prepared = token
        preparedAttempt = attempt
        return true
    }

    public func isCurrent(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        prepared == token && preparedAttempt == attempt &&
            (token.generation > displayedGeneration ||
             (token.generation == displayedGeneration && attempt > displayedAttempt))
    }

    @discardableResult
    public mutating func acknowledge(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        guard isCurrent(token, attempt: attempt) else { return false }
        displayedGeneration = token.generation
        displayedAttempt = attempt
        displayedTrajectoryEpoch = token.trajectoryEpoch
        prepared = nil
        preparedAttempt = nil
        return true
    }
}

/// Model-side admission state for the UIKit callback. The coordinator gate
/// protects attachment order; this second gate protects SwiftUI model state
/// when a retry reuses the same staged root but receives a newer render token.
/// In particular, an old GPU failure must not clear a newer same-content
/// pending commit.
public struct RangeRenderAdmissionState: Equatable, Sendable {
    public private(set) var displayedGeneration: UInt64 = 0
    public private(set) var displayedAttempt: UInt64 = 0
    public private(set) var displayedTrajectoryEpoch: UInt64 = 0
    public private(set) var pending: RangeRenderHandoffToken?
    public private(set) var pendingAttempt: UInt64?
    /// The most recent root/camera handoff that UIKit actually completed.
    /// This can be newer than `displayedGeneration` while its resource lease
    /// callback is still queued.
    public private(set) var presented: RangeRenderHandoffToken?
    public private(set) var presentedAttempt: UInt64?

    public init() {}

    public mutating func prepare(_ token: RangeRenderHandoffToken, attempt: UInt64) {
        // Keep model admission ordered the same way as the coordinator gate.
        // A newer attempt is not allowed to resurrect a lower-generation root
        // or a root from an older trajectory epoch after a displayed commit.
        guard token.trajectoryEpoch >= displayedTrajectoryEpoch,
              token.generation >= displayedGeneration else { return }
        if token.generation == displayedGeneration,
           token.trajectoryEpoch == displayedTrajectoryEpoch {
            guard attempt > displayedAttempt else { return }
        }
        if let pending {
            guard token.trajectoryEpoch >= pending.trajectoryEpoch,
                  token.generation >= pending.generation else { return }
            let isNewerThanPending = token.generation > pending.generation ||
                (token.generation == pending.generation &&
                 (token.trajectoryEpoch > pending.trajectoryEpoch ||
                  (token.trajectoryEpoch == pending.trajectoryEpoch &&
                   attempt > (pendingAttempt ?? 0))))
            guard isNewerThanPending else { return }
        }
        pending = token
        pendingAttempt = attempt
    }

    public func isCurrent(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        guard pending == token,
              pendingAttempt == attempt,
              token.trajectoryEpoch >= displayedTrajectoryEpoch,
              token.generation >= displayedGeneration else { return false }
        if token.generation == displayedGeneration,
           token.trajectoryEpoch == displayedTrajectoryEpoch {
            return attempt > displayedAttempt
        }
        return true
    }

    @discardableResult
    public mutating func markPresented(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        guard isCurrent(token, attempt: attempt) else { return false }
        guard presented != token || presentedAttempt != attempt else { return false }
        presented = token
        presentedAttempt = attempt
        return true
    }

    @discardableResult
    public mutating func acknowledge(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        guard isCurrent(token, attempt: attempt) else { return false }
        displayedGeneration = token.generation
        displayedAttempt = attempt
        displayedTrajectoryEpoch = token.trajectoryEpoch
        pending = nil
        pendingAttempt = nil
        return true
    }

    @discardableResult
    public mutating func reject(_ token: RangeRenderHandoffToken, attempt: UInt64) -> Bool {
        guard isCurrent(token, attempt: attempt) else { return false }
        pending = nil
        pendingAttempt = nil
        return true
    }
}
