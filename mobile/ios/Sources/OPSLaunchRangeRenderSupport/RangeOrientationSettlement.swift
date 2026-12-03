// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pure settlement rule used by the UIKit orientation coordinator. Geometry
/// can briefly report the destination orientation while a presentation or
/// dismissal transition is still running, so a matching sample is not enough
/// to complete the route.
public enum RangeOrientationSettlement {
    public static let requiredSamples = 2

    public static func isComplete(settledSamples: Int,
                                  hasActiveTransition: Bool,
                                  beforeDeadline: Bool) -> Bool {
        beforeDeadline && settledSamples >= requiredSamples && !hasActiveTransition
    }
}
