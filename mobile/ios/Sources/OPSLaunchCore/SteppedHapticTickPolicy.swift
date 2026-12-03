// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Decides when a user-driven stepped control has earned a selection tick.
/// Value updates remain immediate; the interval only limits tactile output
/// during a fast drag. Programmatic refreshes should use `reset`, which is
/// deliberately silent.
public struct SteppedHapticTickPolicy: Equatable, Sendable {
    public let minimumInterval: TimeInterval
    private(set) public var currentValue: Int?
    private var lastEmissionTime: TimeInterval?

    public init(minimumInterval: TimeInterval = 0.05) {
        self.minimumInterval = max(0, minimumInterval)
        currentValue = nil
        lastEmissionTime = nil
    }

    public mutating func begin(value: Int) {
        currentValue = value
        lastEmissionTime = nil
    }

    /// Records a user-originated value and returns whether one tactile tick
    /// should be emitted now. The returned value is false for no-op changes
    /// and for changes inside the cadence guard.
    public mutating func observe(value: Int, at time: TimeInterval) -> Bool {
        guard currentValue != value else { return false }
        currentValue = value
        if let lastEmissionTime,
           time - lastEmissionTime < minimumInterval {
            return false
        }
        lastEmissionTime = time
        return true
    }

    public mutating func reset(value: Int) {
        currentValue = value
        lastEmissionTime = nil
    }
}
