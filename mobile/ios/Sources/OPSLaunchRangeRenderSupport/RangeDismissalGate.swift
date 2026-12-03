// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Pure state for the Range presenter boundary. A destination is latched by
/// the first dismissal request and is released once after the modal is gone
/// and portrait restoration has been observed.
public struct RangeDismissalGate: Equatable, Sendable {
    public private(set) var requestedDestination: RangeDismissalDestination?
    public private(set) var completed = false

    public init() {}

    @discardableResult
    public mutating func request(_ destination: RangeDismissalDestination) -> Bool {
        guard requestedDestination == nil, !completed else { return false }
        requestedDestination = destination
        return true
    }

    /// Latch the normal Launch destination for a dismissal initiated by an
    /// external binding update while a real Range session is active. An
    /// already-latched destination remains unchanged.
    @discardableResult
    public mutating func requestLaunchIfNeeded() -> Bool {
        guard !completed else { return false }
        guard requestedDestination == nil else { return true }
        return request(.launch)
    }

    /// Returns a destination exactly once. Restoration failures resolve to
    /// Launch so the caller can report the error without switching tabs.
    public mutating func complete(portraitRestored: Bool) -> RangeDismissalDestination? {
        guard !completed else { return nil }
        guard let requestedDestination else { return nil }
        completed = true
        guard portraitRestored else { return .launch }
        return requestedDestination
    }

    public mutating func reset() {
        requestedDestination = nil
        completed = false
    }
}
public enum RangeDismissalDestination: String, Equatable, Sendable {
    case launch
    case device
}
