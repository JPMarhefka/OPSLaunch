// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

enum OPSLaunchIntroPhase: Equatable {
    case initial
    case launch
    case settle
    case final
    case finished
}

@MainActor
final class OPSLaunchIntroCoordinator: ObservableObject {
    @Published private(set) var phase: OPSLaunchIntroPhase = .initial
    @Published private(set) var animationTrigger = 0
    @Published private(set) var wordmarkOpacity = 0.0
    @Published private(set) var overlayOpacity = 1.0

    /// A fixed scene value used only by previews. Runtime animation always
    /// starts at zero and is driven by the one-shot keyframe trigger.
    let previewProgress: CGFloat?

    private var hasStarted = false
    private var task: Task<Void, Never>?

    init(previewPhase: OPSLaunchIntroPhase? = nil) {
        guard let previewPhase else {
            previewProgress = nil
            return
        }

        switch previewPhase {
        case .initial:
            previewProgress = 0
        case .launch:
            previewProgress = 0.58
        case .settle, .final, .finished:
            previewProgress = 1
        }

        phase = previewPhase
        wordmarkOpacity = previewPhase == .final || previewPhase == .finished ? 1 : 0
        overlayOpacity = 1
    }

    func startIfNeeded(reduceMotion: Bool) {
        guard !hasStarted else { return }
        hasStarted = true
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            if reduceMotion {
                phase = .final
                wordmarkOpacity = 1
                try? await Task.sleep(nanoseconds: 180_000_000)
                await finish(fadeDuration: 0.18)
                return
            }

            phase = .initial
            try? await Task.sleep(nanoseconds: 120_000_000)
            phase = .launch
            // KeyframeAnimator observes this one transition. The
            // hasStarted guard keeps scene reactivation from replaying it.
            animationTrigger += 1

            // The keyframe track lasts exactly 1.02 seconds.
            try? await Task.sleep(nanoseconds: 1_020_000_000)
            phase = .settle
            try? await Task.sleep(nanoseconds: 70_000_000)

            phase = .final
            withAnimation(.easeInOut(duration: 0.24)) {
                self.wordmarkOpacity = 1
            }

            // Keep the completed vector mark and wordmark fully visible for
            // another 1.12 seconds after the wordmark fade finishes.
            try? await Task.sleep(nanoseconds: 1_360_000_000)
            await finish(fadeDuration: 0.38)
        }
    }

    private func finish(fadeDuration: Double) async {
        withAnimation(.easeOut(duration: fadeDuration)) { self.overlayOpacity = 0 }
        try? await Task.sleep(nanoseconds: UInt64(fadeDuration * 1_000_000_000))
        phase = .finished
    }

    deinit { task?.cancel() }
}

struct OPSLaunchRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var intro = OPSLaunchIntroCoordinator()
    @StateObject private var environment = AppEnvironment()

    var body: some View {
        ZStack {
            ContentView(environment: environment)
                .accessibilityHidden(intro.phase != .finished)
            if intro.phase != .finished {
                OPSLaunchIntroView(coordinator: intro)
                    .opacity(intro.overlayOpacity)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .onAppear { startIfVisible() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { startIfVisible() }
        }
        .preferredColorScheme(environment.appearance.colorScheme)
        .background(OPSAppearanceBridge(appearance: environment.appearance).frame(width: 0, height: 0))
    }

    private func startIfVisible() {
        guard scenePhase == .active else { return }
        intro.startIfNeeded(reduceMotion: reduceMotion)
    }
}

private struct OPSLaunchIntroAnimationValues {
    var progress: CGFloat
}

private enum OPSLaunchIntroGeometry {
    static let iconSide: CGFloat = 178
    static let ballDiameterRatio: CGFloat = 0.118
    static let solidTopY: CGFloat = 0.203
    static let solidBottomY: CGFloat = 0.796

    static let ballStart = CGPoint(x: 0.23, y: 0.43025)
    static let ballFinish = CGPoint(x: 0.651, y: 0.219)

    static let upperTail = CGPoint(x: 0.377, y: 0.342)
    static let lowerTail = CGPoint(x: 0.368, y: 0.372)
    static let upperTip = CGPoint(x: 0.567, y: 0.216)
    static let lowerTip = CGPoint(x: 0.555, y: 0.265)

    // Extend each boundary collinearly just beyond the L so a subtractive
    // contour crosses the silhouette cleanly at every display scale.
    static let openingOvershootX: CGFloat = 0.01
    static let carvedUpperTail = extend(upperTail, awayFrom: upperTip, byX: openingOvershootX)
    static let carvedLowerTail = extend(lowerTail, awayFrom: lowerTip, byX: openingOvershootX)
    static let carvedUpperTip = extend(upperTip, awayFrom: upperTail, byX: openingOvershootX)
    static let carvedLowerTip = extend(lowerTip, awayFrom: lowerTail, byX: openingOvershootX)

    static let openingTailX = (upperTail.x + lowerTail.x) / 2
    static let openingTipX = (upperTip.x + lowerTip.x) / 2
    static let ballRadiusRatio = ballDiameterRatio / 2
    static let iconVisibleMinY = min(solidTopY, ballFinish.y - ballRadiusRatio)
    static let iconVisibleMaxY = max(solidBottomY, ballFinish.y + ballRadiusRatio)
    static let iconViewportHeight = (iconVisibleMaxY - iconVisibleMinY) * iconSide
    static let iconViewportOffsetY = (0.5 - (iconVisibleMinY + iconVisibleMaxY) / 2) * iconSide

    private static func extend(_ point: CGPoint, awayFrom other: CGPoint, byX distance: CGFloat) -> CGPoint {
        let dx = point.x - other.x
        let dy = point.y - other.y
        let scale = distance / abs(dx)
        return CGPoint(x: point.x + dx * scale, y: point.y + dy * scale)
    }

    static func ballPosition(progress: CGFloat, in size: CGSize) -> CGPoint {
        let progress = min(max(progress, 0), 1)
        return CGPoint(
            x: size.width * (ballStart.x + (ballFinish.x - ballStart.x) * progress),
            y: size.height * (ballStart.y + (ballFinish.y - ballStart.y) * progress)
        )
    }

    static func openingProgress(forBallProgress progress: CGFloat) -> CGFloat {
        let progress = min(max(progress, 0), 1)
        let ballX = ballStart.x + (ballFinish.x - ballStart.x) * progress
        return min(max((ballX - openingTailX) / (openingTipX - openingTailX), 0), 1)
    }
}

/// Small reusable mark/ball rendering primitive shared by the launch intro and
/// the production Range loading cover. `progress` is intentionally supplied by
/// the owning lifecycle so the intro keeps its one-shot keyframe while Range
/// can map honest scene phases to a restrained pending state.
struct OPSLaunchMarkBallView: View {
    let progress: CGFloat
    let side: CGFloat
    var ballColor: Color = OPSTheme.accent
    var markColor: Color = .primary
    var showsBall: Bool = true

    var body: some View {
        ZStack {
            OPSLaunchCarvedMark(progress: OPSLaunchIntroGeometry.openingProgress(forBallProgress: progress))
                .fill(markColor)
            if showsBall {
                Circle()
                    .fill(ballColor)
                    .frame(width: max(11, side * OPSLaunchIntroGeometry.ballDiameterRatio),
                           height: max(11, side * OPSLaunchIntroGeometry.ballDiameterRatio))
                    .position(OPSLaunchIntroGeometry.ballPosition(progress: progress,
                                                                   in: CGSize(width: side, height: side)))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

private struct OPSLaunchIntroView: View {
    @ObservedObject var coordinator: OPSLaunchIntroCoordinator

    private let background = OPSTheme.background
    private let accent = OPSTheme.accent

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 8) {
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    let initialProgress = coordinator.previewProgress ?? 0

                    KeyframeAnimator(
                        initialValue: OPSLaunchIntroAnimationValues(progress: initialProgress),
                        trigger: coordinator.animationTrigger
                    ) { values in
                        let progress = coordinator.phase == .final || coordinator.phase == .finished
                            ? 1
                            : min(max(values.progress, 0), 1)
                        OPSLaunchMarkBallView(progress: progress, side: side, ballColor: accent)
                    } keyframes: { _ in
                        KeyframeTrack(\OPSLaunchIntroAnimationValues.progress) {
                            // The coordinator supplies the short anticipation
                            // before this track starts. Explicit velocities
                            // make the launch fast, then continuously settle
                            // to zero without a spring or endpoint bounce.
                            CubicKeyframe(0.60, duration: 0.26,
                                         startVelocity: 3.3, endVelocity: 1.5)
                            CubicKeyframe(0.90, duration: 0.34,
                                         startVelocity: 1.5, endVelocity: 0.55)
                            CubicKeyframe(1.0, duration: 0.42,
                                         startVelocity: 0.55, endVelocity: 0.0)
                        }
                    }
                    .frame(width: side, height: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: OPSLaunchIntroGeometry.iconSide, height: OPSLaunchIntroGeometry.iconSide)
                .offset(y: OPSLaunchIntroGeometry.iconViewportOffsetY)
                .frame(width: OPSLaunchIntroGeometry.iconSide,
                       height: OPSLaunchIntroGeometry.iconViewportHeight)
                OPSLaunchWordmarkView(width: 174, height: 22, color: .primary)
                    .opacity(coordinator.wordmarkOpacity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("OPSLaunch")
        .accessibilityHint("Starting OPSLaunch")
        .accessibilityAddTraits(.isModal)
        .allowsHitTesting(true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

private struct OPSLaunchSolidMark: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.minX
        let y = rect.minY
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: x + w * 0.417, y: y + h * 0.203))
        path.addLine(to: CGPoint(x: x + w * 0.570, y: y + h * 0.203))
        path.addLine(to: CGPoint(x: x + w * 0.430, y: y + h * 0.696))
        path.addLine(to: CGPoint(x: x + w * 0.755, y: y + h * 0.696))
        path.addLine(to: CGPoint(x: x + w * 0.730, y: y + h * 0.796))
        path.addLine(to: CGPoint(x: x + w * 0.245, y: y + h * 0.796))
        path.closeSubpath()
        return path
    }
}

private struct OPSLaunchCarvedMark: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let solid = OPSLaunchSolidMark().path(in: rect)
        let opening = OPSLaunchOpeningShape(progress: progress).path(in: rect)
        return solid.subtracting(opening, eoFill: true)
    }
}

/// The artwork's opening is a tapered quadrilateral, rather than a stroked
/// line. Its leading edge follows the ball's normalized x position so the
/// ball visibly carves the gap as it reaches the mark.
private struct OPSLaunchOpeningShape: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let progress = min(max(progress, 0), 1)
        guard progress > 0 else { return Path() }

        // Coordinates are normalized from the approved 1024px mark. The
        // upper and lower tails bound the narrow left end of the slit; the
        // collinear overshoot keeps both mouths outside the L silhouette.
        let upperTail = point(OPSLaunchIntroGeometry.carvedUpperTail, in: rect)
        let lowerTail = point(OPSLaunchIntroGeometry.carvedLowerTail, in: rect)
        let upperTip = point(OPSLaunchIntroGeometry.carvedUpperTip, in: rect)
        let lowerTip = point(OPSLaunchIntroGeometry.carvedLowerTip, in: rect)

        let leadingUpper = interpolate(upperTail, to: upperTip, progress: progress)
        let leadingLower = interpolate(lowerTail, to: lowerTip, progress: progress)
        var path = Path()
        path.move(to: upperTail)
        path.addLine(to: leadingUpper)
        path.addLine(to: leadingLower)
        path.addLine(to: lowerTail)
        path.closeSubpath()
        return path
    }

    private func interpolate(_ start: CGPoint, to end: CGPoint, progress: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (end.x - start.x) * progress,
                y: start.y + (end.y - start.y) * progress)
    }

    private func point(_ normalized: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * normalized.x,
                y: rect.minY + rect.height * normalized.y)
    }
}

#Preview("OPSLaunch intro initial") {
    OPSLaunchIntroView(coordinator: OPSLaunchIntroCoordinator(previewPhase: .initial))
        .preferredColorScheme(.dark)
}

#Preview("OPSLaunch intro mid-carve") {
    OPSLaunchIntroView(coordinator: OPSLaunchIntroCoordinator(previewPhase: .launch))
        .preferredColorScheme(.dark)
}

#Preview("OPSLaunch intro carved") {
    OPSLaunchIntroView(coordinator: OPSLaunchIntroCoordinator(previewPhase: .settle))
        .preferredColorScheme(.dark)
}

#Preview("OPSLaunch intro final") {
    OPSLaunchIntroView(coordinator: OPSLaunchIntroCoordinator(previewPhase: .final))
        .preferredColorScheme(.dark)
}

#Preview("OPSLaunch intro initial light") {
    OPSLaunchIntroView(coordinator: OPSLaunchIntroCoordinator(previewPhase: .initial))
        .preferredColorScheme(.light)
}

#Preview("OPSLaunch intro final light") {
    OPSLaunchIntroView(coordinator: OPSLaunchIntroCoordinator(previewPhase: .final))
        .preferredColorScheme(.light)
}
