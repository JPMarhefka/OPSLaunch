// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pure guard for the UIKit presentation completion boundary. A late
/// completion may request landscape only while it still belongs to the active
/// Range session, the SwiftUI intent remains presented, and neither dismissal
/// nor portrait restoration has started.
public enum RangePresentationLifecycleGate {
    /// A stale SwiftUI update must not be reconciled while UIKit is between
    /// modal dismissal and verified portrait restoration. The active root may
    /// already be nil while the binding still reads true in this interval.
    public static func shouldDeferPresentationReconciliation(
        dismissalInFlight: Bool,
        portraitRestorationInFlight: Bool,
        dismissalCompleted: Bool
    ) -> Bool {
        dismissalInFlight || portraitRestorationInFlight || dismissalCompleted
    }

    public static func canStartLandscape(activeGeneration: UInt64?,
                                         candidateGeneration: UInt64,
                                         isPresentedIntent: Bool,
                                         dismissalInFlight: Bool,
                                         portraitRestorationInFlight: Bool,
                                         isStillPresented: Bool) -> Bool {
        activeGeneration == candidateGeneration
            && isPresentedIntent
            && !dismissalInFlight
            && !portraitRestorationInFlight
            && isStillPresented
    }
}
