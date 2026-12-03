// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import OPSLaunchRangeRenderSupport

/// Keeps Range View an explicit landscape session. The app does not rotate
/// automatically merely because the phone moved; entering and leaving the
/// shell are the two orientation boundaries.
enum RangeOrientationCoordinator {
    // Orientation requests can overlap while UIKit is dismissing a modal.
    // A newer request invalidates every delayed callback from the previous
    // one, so a late landscape result cannot overwrite portrait restoration.
    private static var requestGeneration: UInt64 = 0

    /// Set the policy before UIKit asks the presented controller for its mask.
    /// The geometry request itself remains deferred until the presentation has
    /// completed.
    static func prepareLandscape() {
        OPSLaunchAppDelegate.supportedOrientations = .landscape
    }

    static func requestLandscape(completion: @escaping (String?) -> Void = { _ in }) {
        prepareLandscape()
        request(.landscape, completion: completion)
    }
    static func restorePortrait(completion: @escaping (String?) -> Void = { _ in }) {
        OPSLaunchAppDelegate.supportedOrientations = .portrait
        request(.portrait, completion: completion)
    }

    private static func request(_ orientation: UIInterfaceOrientationMask,
                                completion: @escaping (String?) -> Void) {
        requestGeneration &+= 1
        let generation = requestGeneration
        // Wait for the presented controller hierarchy to settle before asking
        // UIKit for new scene geometry. The bounded poll below observes the
        // scene, because requestGeometryUpdate's completion reports request
        // errors and is not a successful-transition signal.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            guard generation == requestGeneration else { return }
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else {
                completion("Range view could not request landscape in the current scene.")
                return
            }
            invalidate(controllers: scene.windows.compactMap(\.rootViewController))
            var requestError: Error?
            var completed = false
            var settledSamples = 0
            var transitionCompletionRegistered = false
            let deadline = Date().addingTimeInterval(1.5)
            func finish(_ message: String?) {
                guard generation == requestGeneration, !completed else { return }
                completed = true
                completion(message)
            }
            func poll() {
                guard generation == requestGeneration, !completed else { return }
                let matchesInterface = orientation == .landscape
                    ? scene.interfaceOrientation.isLandscape
                    : scene.interfaceOrientation.isPortrait
                let bounds = scene.coordinateSpace.bounds
                let matchesGeometry = orientation == .landscape
                    ? bounds.width > bounds.height
                    : bounds.height >= bounds.width
                let settled = matchesInterface && matchesGeometry
                if settled {
                    // UIKit can expose the new interface orientation at the
                    // beginning of an animation. Require two observations on
                    // separate run-loop turns so completion represents a
                    // settled scene geometry rather than an animation start.
                    settledSamples += 1
                } else {
                    settledSamples = 0
                }
                let activeTransition = activeTransitionCoordinator(in: scene.windows.compactMap(\.rootViewController))
                let beforeDeadline = Date() < deadline
                if RangeOrientationSettlement.isComplete(
                    settledSamples: settledSamples,
                    hasActiveTransition: activeTransition != nil,
                    beforeDeadline: beforeDeadline
                ) {
                    finish(nil)
                } else if !beforeDeadline {
                    let detail = requestError?.localizedDescription ?? "the scene did not settle before the orientation timeout"
                    finish("Range view stayed in the current orientation: \(detail)")
                } else if settledSamples >= RangeOrientationSettlement.requiredSamples,
                          let activeTransition,
                          !transitionCompletionRegistered {
                    // A scene may expose destination geometry before the
                    // presentation/dismissal animation is actually finished.
                    // Resume from UIKit's transition completion, then let the
                    // normal generation/deadline checks evaluate the scene.
                    transitionCompletionRegistered = true
                    let registered = activeTransition.animate(
                        alongsideTransition: nil as ((UIViewControllerTransitionCoordinatorContext) -> Void)?
                    ) { _ in
                        DispatchQueue.main.async {
                            guard generation == requestGeneration, !completed else { return }
                            transitionCompletionRegistered = false
                            poll()
                        }
                    }
                    if !registered {
                        transitionCompletionRegistered = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
                    } else {
                        // Keep the bounded deadline alive in case UIKit does
                        // not deliver a transition callback (for example if
                        // the transition is interrupted).
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
                    }
                } else if Date() >= deadline {
                    let detail = requestError?.localizedDescription ?? "the scene did not settle before the orientation timeout"
                    finish("Range view stayed in the current orientation: \(detail)")
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
                DispatchQueue.main.async {
                    guard generation == requestGeneration, !completed else { return }
                    requestError = error
                    // This closure is UIKit's error handler and is invoked
                    // only when the request cannot be accepted. A successful
                    // request is observed through the bounded scene poll.
                    finish("Range view could not change orientation: \(error.localizedDescription)")
                }
            }
            poll()
        }
    }

    private static func invalidate(controllers: [UIViewController]) {
        for controller in controllers {
            controller.setNeedsUpdateOfSupportedInterfaceOrientations()
            if let presented = controller.presentedViewController {
                invalidate(controllers: [presented])
            }
        }
    }

    private static func activeTransitionCoordinator(in controllers: [UIViewController]) -> UIViewControllerTransitionCoordinator? {
        for controller in controllers {
            if let coordinator = controller.transitionCoordinator {
                return coordinator
            }
            if let presented = controller.presentedViewController,
               let coordinator = activeTransitionCoordinator(in: [presented]) {
                return coordinator
            }
            if let coordinator = activeTransitionCoordinator(in: controller.children) {
                return coordinator
            }
        }
        return nil
    }
}
