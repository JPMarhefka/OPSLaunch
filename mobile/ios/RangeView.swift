// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import SwiftUI
import UIKit
import os
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

#if DEBUG
private let northeastBenchmarkLogger = Logger(subsystem: "com.omnipresense", category: "northeast-benchmark")
#endif

/// Render callbacks update this box without publishing SwiftUI state every
/// frame. The parent reads it only when the controls overlay pauses/resumes a
/// replay.
private final class RangeReplayElapsedBox {
    var seconds: Double = 0
    var notifiedHoleGeneration: Int?
}

private struct RangeRevealAnimationValues {
    var progress: CGFloat
}

private struct RangeValidationAttemptRoute: Identifiable {
    let id: UUID
}

private struct RangeValidationPresentationModifier: ViewModifier {
    @ObservedObject var environment: AppEnvironment
    @Binding var attemptRoute: RangeValidationAttemptRoute?
    @Binding var sessionsPresented: Bool
    @Binding var orientationMessage: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $attemptRoute) { route in
                ValidationAttemptPrompt(
                    environment: environment,
                    attemptID: route.id,
                    cameraPresentation: .landscape)
            }
            .sheet(isPresented: $sessionsPresented, onDismiss: {
                RangeOrientationCoordinator.requestLandscape { message in
                    if let message { orientationMessage = message }
                }
            }) {
                NavigationStack {
                    ValidationSessionsView(environment: environment)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") { sessionsPresented = false }
                            }
                        }
                }
            }
    }
}

private enum RangeSceneRevealTiming {
    // Keep the authored-scene flourish perceptible without making the first
    // interactive frame wait on a long decorative reveal.
    static let travelDuration: Double = 0.34
    static let fadeDuration: Double = 0.25
}

/// Landscape chrome is intentionally allowed to use the physical edge when
/// the reported horizontal insets are only symmetric rounded-corner margins.
/// A genuinely asymmetric inset is treated as a cutout on that side and is
/// retained for the corresponding control edge.
private struct RangeLandscapeChromeInsets {
    let headerLeading: CGFloat
    let headerTrailing: CGFloat
    let hudLeading: CGFloat
    let trayLeading: CGFloat
    let trayTrailing: CGFloat

    init(windowInsets: UIEdgeInsets, orientation: UIInterfaceOrientation) {
        let headerGutter: CGFloat = 18
        let visualGutter: CGFloat = 12
        let hasHorizontalInset = max(windowInsets.left, windowInsets.right) > 32
        let symmetricInset = abs(windowInsets.left - windowInsets.right) < 8
        let leadingObstruction: Bool
        let trailingObstruction: Bool
        if hasHorizontalInset && symmetricInset {
            // Dynamic Island devices can report a symmetric landscape inset
            // even though only one physical side carries the cutout. UIKit's
            // interface orientation tells us which side is leading in LTR.
            switch orientation {
            case .landscapeRight:
                leadingObstruction = true
                trailingObstruction = false
            case .landscapeLeft:
                leadingObstruction = false
                trailingObstruction = true
            default:
                // Unknown orientation stays conservative for content chrome.
                leadingObstruction = true
                trailingObstruction = true
            }
        } else {
            leadingObstruction = windowInsets.left > 32 && windowInsets.left > windowInsets.right + 12
            trailingObstruction = windowInsets.right > 32 && windowInsets.right > windowInsets.left + 12
        }
        headerLeading = headerGutter
        headerTrailing = headerGutter
        hudLeading = leadingObstruction ? max(visualGutter, windowInsets.left) + visualGutter : visualGutter
        trayLeading = leadingObstruction ? max(visualGutter, windowInsets.left) + visualGutter : visualGutter
        trayTrailing = trailingObstruction ? max(visualGutter, windowInsets.right) + visualGutter : visualGutter
    }
}

/// Reports the hosting window's actual safe area without using device-model
/// constants. This view is passive and only updates when UIKit lays out or
/// changes the safe area (including orientation changes).
private struct RangeWindowSafeAreaProbe: UIViewRepresentable {
    let onChange: (UIEdgeInsets, UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onChange = onChange
        uiView.reportIfNeeded()
    }

    final class ProbeView: UIView {
        var onChange: ((UIEdgeInsets, UIInterfaceOrientation) -> Void)?
        private var lastInsets: UIEdgeInsets?
        private var lastOrientation: UIInterfaceOrientation = .unknown
        private var geometryObservation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            geometryObservation?.invalidate()
            geometryObservation = nil
            guard let scene = window?.windowScene else {
                reportIfNeeded()
                return
            }
            // A symmetric Dynamic Island inset does not change when the
            // landscape sides flip. Observe the scene's effective geometry so
            // the leading/trailing policy follows that flip as well.
            geometryObservation = scene.observe(\UIWindowScene.effectiveGeometry,
                                                options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in self?.reportIfNeeded() }
            }
            reportIfNeeded()
        }

        deinit { geometryObservation?.invalidate() }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            reportIfNeeded()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportIfNeeded()
        }

        func reportIfNeeded() {
            let scene = window?.windowScene
            let insets = window?.safeAreaInsets ?? safeAreaInsets
            let orientation = scene?.effectiveGeometry.interfaceOrientation ?? scene?.interfaceOrientation ?? .unknown
            guard lastInsets != insets || lastOrientation != orientation else { return }
            lastInsets = insets
            lastOrientation = orientation
            DispatchQueue.main.async { [weak self] in
                self?.onChange?(insets, orientation)
            }
        }
    }
}

@MainActor
private final class NortheastRangeSceneStore: ObservableObject {
    @Published private(set) var sceneID: NortheastRangeSceneID
    @Published private(set) var manifest: RangeSceneManifest
    @Published private(set) var assetRelativePath: String?
    @Published private(set) var status: String
    private(set) var generation: UInt64 = 0
    private var task: Task<Void, Never>?
    private var preloadedSceneID: NortheastRangeSceneID?
    private var preloadedManifest: RangeSceneManifest?

    init(sceneID: NortheastRangeSceneID, preloadedManifest: RangeSceneManifest? = nil) {
        self.sceneID = sceneID
        self.manifest = preloadedManifest ?? .northeastFlatPractice
        // Do not advertise an asset before the first explicit load request.
        // RangeView calls load() on its first appearance; publishing Flat's
        // path here lets the renderer start a generation-0 async load which
        // the first appearance immediately invalidates.
        self.assetRelativePath = nil
        self.status = sceneID == .flatPractice ? "\(sceneID.displayName) · loading" : "Preparing \(sceneID.displayName)"
        if preloadedManifest != nil {
            self.preloadedSceneID = sceneID
            self.preloadedManifest = preloadedManifest
        }
    }

    func load(_ requested: NortheastRangeSceneID) {
        generation &+= 1
        let requestGeneration = generation
        task?.cancel()
        sceneID = requested
        assetRelativePath = nil
        manifest = .northeastFlatPractice
        if requested == preloadedSceneID,
           let preloadedManifest,
           requested == .flatPractice || NortheastRangeSceneLoader.portableAssetURL(for: requested) != nil {
            self.preloadedSceneID = nil
            self.preloadedManifest = nil
            self.manifest = preloadedManifest
            self.assetRelativePath = NortheastRangeSceneLoader.portableAssetURL(for: requested) == nil
                ? nil
                : NortheastRangeSceneLoader.assetContract.relativePath(for: requested)
            self.status = requested == .flatPractice
                ? "\(requested.displayName) · loading"
                : "\(requested.displayName) · matched geometry + USDZ loading…"
            return
        }
        status = requested == .flatPractice
            ? (NortheastRangeSceneLoader.portableAssetURL(for: .flatPractice) == nil ? "\(requested.displayName) · procedural fallback" : "\(requested.displayName) · loading")
            : "\(requested.displayName) · validating geometry…"
        guard requested != .flatPractice else {
            assetRelativePath = NortheastRangeSceneLoader.portableAssetURL(for: .flatPractice) == nil ? nil : NortheastRangeSceneLoader.assetContract.relativePath(for: .flatPractice)
            return
        }
        task = Task.detached(priority: .userInitiated) { [requested, requestGeneration] in
            let loaded = try? NortheastRangeSceneLoader.manifest(for: requested)
            let hasAsset = NortheastRangeSceneLoader.portableAssetURL(for: requested) != nil
            await MainActor.run { [weak self] in
                guard let self, self.generation == requestGeneration, self.sceneID == requested else { return }
                guard let loaded, hasAsset else {
                    self.sceneID = .flatPractice
                    self.manifest = .northeastFlatPractice
                    self.assetRelativePath = NortheastRangeSceneLoader.portableAssetURL(for: .flatPractice) == nil ? nil : NortheastRangeSceneLoader.assetContract.relativePath(for: .flatPractice)
                    self.status = "\(requested.displayName) unavailable · returned to \(NortheastRangeSceneID.flatPractice.displayName)"
                    return
                }
                self.manifest = loaded
                self.assetRelativePath = NortheastRangeSceneLoader.assetContract.relativePath(for: requested)
                self.status = "\(requested.displayName) · matched geometry + USDZ loading…"
            }
        }
    }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
    }
}

@MainActor
private final class NortheastRangeAnalysisSession: ObservableObject {
    struct Result {
        let recordID: UUID
        let identity: RangeShotIdentity
        let sceneID: NortheastRangeSceneID
        let targetID: String
        let generation: UInt64
        let autoStart: Bool
        let inputRevision: String
        let analysis: TrajectoryAnalysis?
    }

    @Published var result: Result?
    private var task: Task<Void, Never>?

    func submit(record: ShotRecord,
                identity: RangeShotIdentity,
                sceneID: NortheastRangeSceneID,
                target: RangeTarget,
                manifest: RangeSceneManifest,
                generation: UInt64,
                autoStart: Bool) {
        task?.cancel()
        result = nil
        let inputRevision = Native29RangeShotAnalysis.inputRevision(LaunchAnalysisInput(record: record))
        task = Task.detached(priority: .userInitiated) { [weak self, record, identity, sceneID, target, manifest, generation, autoStart, inputRevision] in
            let analysis = NortheastRangeShotProjection.build(record: record,
                                                               currentClub: record.analysisClubSnapshot,
                                                               target: target,
                                                               manifest: manifest).snapshot.analysis
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.result = Result(recordID: record.id,
                                      identity: identity,
                                      sceneID: sceneID,
                                      targetID: target.id,
                                      generation: generation,
                                      autoStart: autoStart,
                                      inputRevision: inputRevision,
                                      analysis: analysis)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        result = nil
    }
}

/// Builds the opt-in developer fixture away from the main actor. Northeast
/// height-aware integration is intentionally the expensive part of Test Shot;
/// keeping its lifecycle here makes repeated taps and scene/target changes
/// cancellable without changing ordinary production replay preparation.
@MainActor
private final class RangeDeveloperPlaybackLoader: ObservableObject {
    @Published private(set) var isPreparing = false
    private var task: Task<Void, Never>?
    private(set) var generation: UInt64 = 0

    func cancel() {
        task?.cancel()
        task = nil
        generation &+= 1
        isPreparing = false
    }

    func load(target: RangeTarget,
              manifest: RangeSceneManifest,
              completion: @escaping (UInt64, TrajectoryPlayback?) -> Void) {
        task?.cancel()
        generation &+= 1
        let requestGeneration = generation
        isPreparing = true
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                try? RangeDemoPlaybackBuilder.build(target: target, manifest: manifest)
            }.value
            guard !Task.isCancelled,
                  let self,
                  self.generation == requestGeneration else { return }
            self.isPreparing = false
            self.task = nil
            completion(requestGeneration, result)
        }
    }

    deinit { task?.cancel() }
}

struct RangeView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sceneID: NortheastRangeSceneID
    @State private var orientationMessage: String?
    @State private var targetID: String
    @State private var cameraID: String
    @StateObject private var sceneStore: NortheastRangeSceneStore
    @State private var playback: TrajectoryPlayback?
    @State private var replayConfiguration: RangeRealityReplayConfiguration?
    @State private var replayRevision: UInt64 = 0
    @State private var replayElapsedSeconds = 0.0
    @State private var sceneAssetMounted = false
    @State private var sceneReadinessGeneration: UInt64?
    @State private var sceneLoadState: RangePortableAssetState = .loading
    @State private var sceneStatus = "Preparing \(NortheastRangeSceneID.flatPractice.displayName)"
    @State private var scenePresentationRevealed = false
    @State private var sceneRevealAnimating = false
    @State private var sceneRevealAnimationTrigger = 0
    @State private var sceneRevealProgress: CGFloat = 0
    @State private var sceneRevealOpacity = 1.0
    @State private var snapshot: RangeHUDSnapshot?
    @State private var playbackCoordinator = RangePlaybackCoordinator()
    @State private var elapsedSeconds = 0.0
    @State private var startedAt: Date?
    @State private var controlsPresented = false
    @State private var clubMenuPresented = false
    @State private var trayPresented = false
    @State private var validationAttemptRoute: RangeValidationAttemptRoute?
    @State private var validationSessionsPresented = false
    @State private var windowSafeAreaInsets = UIEdgeInsets.zero
    @State private var windowInterfaceOrientation: UIInterfaceOrientation = .unknown
    @State private var overlayPlaybackState = RangeOverlayPlaybackState()
    @State private var analysisGeneration: UInt64 = 0
    @StateObject private var northeastAnalysisSession = NortheastRangeAnalysisSession()
    @State private var replayElapsedBox = RangeReplayElapsedBox()
    @State private var holeCelebrationVisible = false
    @State private var holeCelebrationGeneration = 0
    @State private var developerPlayback: TrajectoryPlayback?
    @State private var developerPlaybackToken: String?
    @StateObject private var developerPlaybackLoader = RangeDeveloperPlaybackLoader()
    #if DEBUG
    @State private var benchmarkStarted = false
    #endif
    private let onDismiss: (RangeDismissalDestination) -> Void
    private let onSceneChange: (Native29RangePresentationMode) -> Void
    let presentationMode: Native29RangePresentationMode
    let assetPreloadSession: RangeSceneAssetPreloadSession?
    let initialSceneOverride: NortheastRangeSceneID?

    private var sceneManifest: RangeSceneManifest { sceneStore.manifest }
    private var selectedTerrainScene: Bool { sceneID != .flatPractice }
    private var terrainSceneAdmitted: Bool {
        guard selectedTerrainScene else { return true }
        guard sceneStore.sceneID == sceneID,
              sceneManifest.physicsMode == .heightAwareV2,
              sceneAssetMounted else { return false }
        let expectedManifestID: String
        switch sceneID {
        case .flatPractice: expectedManifestID = RangeSceneManifest.northeastFlatPractice.id
        case .targetRange: expectedManifestID = "ops.northeast.target.v1"
        case .challengeRange: expectedManifestID = "ops.northeast.challenge.v1"
        }
        return sceneManifest.id == expectedManifestID
    }
    private var sceneIsReady: Bool {
        guard sceneReadinessGeneration == sceneStore.generation else { return false }
        if selectedTerrainScene { return terrainSceneAdmitted && sceneLoadState == .mounted }
        return sceneLoadState == .mounted || sceneLoadState == .fallback
    }
    private var sceneLoadingLabel: String { "Loading \(selectedSceneTitle)…" }
    private var snapshotContextIdentity: String {
        "\(sceneManifest.id)|target=\(selectedTarget.id)"
    }
    private var portableAssetRelativePath: String? {
        // A failed Flat package is an explicit, admitted procedural fallback.
        // Do not hand the same broken URL back to RealityKit after the
        // fallback shell is admitted, or the renderer will oscillate between
        // loading and fallback for one generation.
        if !selectedTerrainScene && sceneLoadState == .fallback { return nil }
        return sceneStore.assetRelativePath
    }
    // The authored Northeast package owns the course surface, bays, scenery,
    // and flags. Keep the RealityKit shell cheap while that paired asset is
    // being admitted; procedural geometry is only needed for a real Flat
    // fallback after its asset has failed or is absent.
    private var proceduralCourseEnabled: Bool {
        !selectedTerrainScene && sceneLoadState == .fallback
    }
    private var selectedSceneTitle: String { sceneID.displayName }
    private var selectedTarget: RangeTarget {
        if let exact = sceneManifest.targets.first(where: { $0.id == targetID }) { return exact }
        if let legacy = RangeSceneManifest.privateCourseDrivingRange.targets.first(where: { $0.id == targetID }),
           let migrated = sceneManifest.targets.first(where: { $0.nominalDistanceYards == legacy.nominalDistanceYards }) {
            return migrated
        }
        // Persisted Native IDs are intentionally retained before the native
        // context is admitted. Resolve a known colour by nominal yardage for
        // the temporary procedural map instead of destructively rewriting it
        // to the first (red) target.
        if let colour = RangeFlagColor(rawValue: targetID),
           let legacy = RangeSceneManifest.privateCourseDrivingRange.targets.first(where: { $0.flagColor == colour }),
           let migrated = sceneManifest.targets.first(where: { $0.nominalDistanceYards == legacy.nominalDistanceYards }) {
            return migrated
        }
        return sceneManifest.targets[0]
    }
    private var selectedQuality: RangeQualityProfile {
        RangeQualityPolicy.profile(preference: benchmarkQuality ?? environment.rangeQualityPreference,
                                   lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                   thermalState: environment.currentRangeThermalState,
                                   profiles: sceneManifest.qualityProfiles)
    }
    private var benchmarkClub: ClubProfile? {
        guard benchmarkMode else { return environment.selectedClub }
        let isDrive = benchmarkShotID == "drive"
        return environment.activeClubs.first(where: { isDrive ? $0.displayName.localizedCaseInsensitiveContains("Driver") : $0.displayName.localizedCaseInsensitiveContains("Pitching Wedge") })
            ?? ClubCatalog.defaults.first(where: { isDrive ? $0.displayName.localizedCaseInsensitiveContains("Driver") : $0.displayName.localizedCaseInsensitiveContains("Pitching Wedge") })
            ?? environment.selectedClub
    }
    private var renderPlayback: TrajectoryPlayback? {
        guard !masksShotPresentation else { return nil }
        return developerPlayback ?? playback
    }
    private var currentFrame: TrajectoryPlaybackFrame? {
        renderPlayback?.frames.last(where: { $0.timeSeconds <= elapsedSeconds }) ?? renderPlayback?.frames.first
    }
    private var landingPosition: Vector3D? { renderPlayback?.events.first(where: { $0.kind == .landing })?.positionMeters }
    private var isPlaying: Bool { startedAt != nil }
    /// A prior accepted shot is durable history, but it is not the current
    /// shot while the transport is processing or asking for recovery. Keep
    /// the coordinator's latest identity for an explicit later replay while
    /// hiding its metrics/tracer from the live Range surface.
    private var masksShotPresentation: Bool {
        masksShot(for: environment.presentation)
    }

    private var hidesShotHUDChrome: Bool {
        if case .attention = environment.presentation { return true }
        return false
    }

    private func masksShot(for presentation: RangePresentationState) -> Bool {
        switch presentation {
        case .processing, .attention: return true
        default: return false
        }
    }

    private func isReadyPresentation(_ presentation: RangePresentationState) -> Bool {
        switch presentation {
        case .ready, .simulation: return true
        default: return false
        }
    }

    private func preferredTargetID(in manifest: RangeSceneManifest, preferring preferredID: String) -> String {
        manifest.targets.first(where: { $0.id == preferredID })?.id ?? manifest.targets[0].id
    }

    private func scheduleHoleCelebrationDismissal(for attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            guard attempt == holeCelebrationGeneration else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                holeCelebrationVisible = false
            }
        }
    }
    private var benchmarkMode: Bool {
        #if DEBUG
        return CommandLine.arguments.contains("--opslaunch-northeast-benchmark") ||
            RangePickerBenchmarkConfiguration.current.enabled
        #else
        return false
        #endif
    }
    #if DEBUG
    private var legacyBenchmarkMode: Bool {
        CommandLine.arguments.contains("--opslaunch-northeast-benchmark")
    }
    #endif
    private var benchmarkQuality: RangeRenderQuality? {
        #if DEBUG
        guard benchmarkMode else { return nil }
        return .balanced
        #else
        return nil
        #endif
    }
    private var benchmarkShotID: String {
        CommandLine.arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-shot=") })
            .map { String($0.dropFirst("--opslaunch-northeast-shot=".count)).lowercased() } ?? "pitch"
    }
    private var benchmarkCaseID: String {
        "\(sceneID.rawValue)-\(cameraID)-\(benchmarkShotID)"
    }
    private var playbackToken: String? {
        if developerPlayback != nil { return developerPlaybackToken ?? "developer-preview" }
        guard let activeIdentity = playbackCoordinator.activeIdentity else {
            return developerPlayback == nil ? nil : "developer-preview"
        }
        let revision = snapshot?.inputRevision ?? "none"
        return "\(activeIdentity.deviceID):\(activeIdentity.transport.rawValue):\(activeIdentity.sequence):\(activeIdentity.completedAtUS):\(sceneID.rawValue):\(selectedTarget.id):\(revision)"
    }

    init(model: BLEViewModel,
         environment: AppEnvironment,
         onClose: @escaping () -> Void = {},
         preloadedManifest: RangeSceneManifest? = nil,
         assetPreloadSession: RangeSceneAssetPreloadSession? = nil,
         initialSceneOverride: NortheastRangeSceneID? = nil) {
        self.model = model
        self.environment = environment
        self.onDismiss = { _ in onClose() }
        self.onSceneChange = { _ in }
        self.presentationMode = .production
        self.assetPreloadSession = assetPreloadSession
        self.initialSceneOverride = initialSceneOverride
        let initialScene = initialSceneOverride ?? environment.rangeSceneID
        let initialTarget = Self.initialTargetID(environment.rangeTargetID)
        _sceneStore = StateObject(wrappedValue: NortheastRangeSceneStore(sceneID: initialScene,
                                                                          preloadedManifest: preloadedManifest))
        let validCameraIDs = Set(Self.validCameraIDs(for: initialScene))
        _sceneID = State(initialValue: initialScene)
        _sceneStatus = State(initialValue: Self.status(for: initialScene))
        _targetID = State(initialValue: initialTarget)
        _cameraID = State(initialValue: validCameraIDs.contains(environment.rangeCameraID) ? environment.rangeCameraID : "camera.tee")
    }

    init(model: BLEViewModel, environment: AppEnvironment,
         onDismiss: @escaping (RangeDismissalDestination) -> Void,
         onSceneChange: @escaping (Native29RangePresentationMode) -> Void = { _ in },
         presentationMode: Native29RangePresentationMode = .production,
         preloadedManifest: RangeSceneManifest? = nil,
         assetPreloadSession: RangeSceneAssetPreloadSession? = nil,
         initialSceneOverride: NortheastRangeSceneID? = nil) {
        self.model = model
        self.environment = environment
        self.onDismiss = onDismiss
        self.onSceneChange = onSceneChange
        self.presentationMode = presentationMode
        self.assetPreloadSession = assetPreloadSession
        self.initialSceneOverride = initialSceneOverride
        let initialScene = initialSceneOverride ?? environment.rangeSceneID
        let initialTarget = Self.initialTargetID(environment.rangeTargetID)
        _sceneStore = StateObject(wrappedValue: NortheastRangeSceneStore(sceneID: initialScene,
                                                                          preloadedManifest: preloadedManifest))
        let validCameraIDs = Set(Self.validCameraIDs(for: initialScene))
        _sceneID = State(initialValue: initialScene)
        _sceneStatus = State(initialValue: Self.status(for: initialScene))
        _targetID = State(initialValue: initialTarget)
        _cameraID = State(initialValue: validCameraIDs.contains(environment.rangeCameraID) ? environment.rangeCameraID : RangeCameraOption.tee.rawValue)
    }

    private static func initialTargetID(_ stored: String?) -> String {
        let flat = RangeSceneManifest.northeastFlatPractice
        if let stored, flat.targets.contains(where: { $0.id == stored }) { return stored }
        return flat.targets[0].id
    }

    private static func validCameraIDs(for scene: NortheastRangeSceneID) -> [String] {
        scene == .flatPractice
            ? [RangeCameraOption.tee.rawValue, RangeCameraOption.follow.rawValue, RangeCameraOption.landing.rawValue, RangeCameraOption.overhead.rawValue]
            : RangeCameraOption.allCases.map(\.rawValue)
    }

    private static func status(for scene: NortheastRangeSceneID) -> String {
        switch scene {
        case .flatPractice:
            return NortheastRangeSceneLoader.portableAssetURL(for: .flatPractice) == nil ? "\(scene.displayName) · procedural fallback" : "\(scene.displayName) · loading"
        case .targetRange, .challengeRange: return "\(scene.displayName) · validating geometry…"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            // The supporting-metrics strip is inset by 12 points on each
            // side below, so policy thresholds apply to its usable row width.
            let metricsWidth = max(0, proxy.size.width - 24)
            let policy = RangePresentationPolicy.resolve(width: Double(metricsWidth), height: Double(proxy.size.height), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let compactHeader = policy.headerDensity == .compact
            let chromeInsets = RangeLandscapeChromeInsets(windowInsets: windowSafeAreaInsets,
                                                          orientation: windowInterfaceOrientation)
            let celebrationAttempt = holeCelebrationGeneration
            let sceneGeneration = sceneStore.generation
            let previewClub = benchmarkClub
            ZStack(alignment: .top) {
                RangeRealityView(frame: currentFrame,
                                 landingPosition: masksShotPresentation ? nil : landingPosition,
                                 elapsedSeconds: elapsedSeconds,
                                 target: selectedTarget,
                                 cameraID: cameraID,
                                 quality: selectedQuality,
                                 playbackToken: playbackToken,
                                 tracerFrames: masksShotPresentation ? [] : (renderPlayback?.frames ?? []),
                                 manifest: sceneManifest,
                                 assetGeneration: sceneGeneration,
                                 portableAssetRelativePath: portableAssetRelativePath,
                                 proceduralCourseEnabled: proceduralCourseEnabled,
                                 launchClub: previewClub,
                                 assetPreloadSession: assetPreloadSession,
                                 onPortableAssetStateChange: { manifestID, mounted in
                                     guard sceneGeneration == sceneStore.generation,
                                           manifestID == sceneManifest.id else { return }
                                     sceneAssetMounted = mounted
                                     sceneStatus = mounted ? "\(selectedSceneTitle) · authored USDZ mounted" : "\(selectedSceneTitle) · authored USDZ unavailable"
                                     #if DEBUG
                                     if benchmarkMode {
                                         northeastBenchmarkLogger.notice("OPS_NORTHEAST_BENCH case=\(benchmarkCaseID, privacy: .public) phase=asset_\(mounted ? "mounted" : "failed", privacy: .public) manifest=\(manifestID, privacy: .public)")
                                     }
                                     if RangePickerBenchmarkConfiguration.current.enabled {
                                         RangePickerBenchmarkInstrumentation.log(mounted ? "asset_mounted" : "asset_failed",
                                                                                 scene: sceneID)
                                     }
                                     #endif
                                     #if DEBUG
                                     if mounted || !selectedTerrainScene { startBenchmarkPreviewIfReady() }
                                     #endif
                                     if !mounted && selectedTerrainScene { selectScene(.flatPractice, persist: !benchmarkMode) }
                                 },
                                 onPortableAssetReadinessChange: { manifestID, state in
                                     guard sceneGeneration == sceneStore.generation,
                                           manifestID == sceneManifest.id else { return }
                                     // Target/Challenge validation briefly
                                     // presents the Flat manifest while the
                                     // scene store is resolving its paired
                                     // JSON/USDZ. A nil Flat path is not a
                                     // terrain fallback and must not advance
                                     // the terrain readiness phase.
                                     if selectedTerrainScene,
                                        manifestID == RangeSceneManifest.northeastFlatPractice.id {
                                         return
                                     }
                                     sceneLoadState = state
                                     switch state {
                                     case .mounted:
                                         sceneAssetMounted = true
                                         sceneReadinessGeneration = sceneGeneration
                                     case .fallback:
                                         sceneAssetMounted = false
                                         guard !selectedTerrainScene else { return }
                                         sceneReadinessGeneration = sceneGeneration
                                         sceneStatus = "\(NortheastRangeSceneID.flatPractice.displayName) · procedural fallback"
                                     case .failed:
                                         resetSceneReveal()
                                         sceneAssetMounted = false
                                         if selectedTerrainScene {
                                             // The legacy callback below performs
                                             // the actual Flat load; this state
                                             // only keeps the cover opaque until
                                             // that new generation is admitted.
                                             sceneReadinessGeneration = nil
                                         } else {
                                             sceneLoadState = .fallback
                                             sceneReadinessGeneration = sceneGeneration
                                             sceneStatus = "\(NortheastRangeSceneID.flatPractice.displayName) · procedural fallback"
                                         }
                                     case .loading:
                                         resetSceneReveal()
                                         sceneAssetMounted = false
                                         sceneReadinessGeneration = nil
                                     }
                                 },
                                 replayConfiguration: masksShotPresentation ? nil : replayConfiguration,
                                 onNativeReplayPoseUpdate: { frame in
                                     replayElapsedBox.seconds = frame.timeSeconds
                                     guard frame.interaction == .holeCapture,
                                           celebrationAttempt == holeCelebrationGeneration,
                                           replayElapsedBox.notifiedHoleGeneration != celebrationAttempt else { return }
                                     replayElapsedBox.notifiedHoleGeneration = celebrationAttempt
                                     let callbackToken = playbackToken
                                     DispatchQueue.main.async {
                                         guard celebrationAttempt == holeCelebrationGeneration,
                                               callbackToken == playbackToken else { return }
                                         withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                             holeCelebrationVisible = true
                                         }
                                         scheduleHoleCelebrationDismissal(for: celebrationAttempt)
                                     }
                                 })
                    .ignoresSafeArea()

                if clubMenuPresented {
                    Color.clear
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { clubMenuPresented = false }
                        .zIndex(1.5)
                }

                VStack(spacing: 0) {
                    rangeHeader(compactHeader: compactHeader,
                                availableWidth: proxy.size.width,
                                availableHeight: proxy.size.height,
                                leadingInset: chromeInsets.headerLeading,
                                trailingInset: chromeInsets.headerTrailing)
                    if case .attention(let message, _) = environment.presentation {
                        rangeAttentionCallout(message: message)
                    }
                    sceneStatusView
                }
                // Keep the return affordance above the opaque cover while a
                // generation is pending. Once revealed, the controls panel
                // must sit above the ordinary header again.
                .zIndex(scenePresentationRevealed ? 2 : 7)
                .ignoresSafeArea(.container, edges: .horizontal)

                RangeShotHUD(snapshot: masksShotPresentation ? nil : snapshot,
                             trayPresented: $trayPresented,
                             topInset: (compactHeader ? 8 : 12) + 44 + (compactHeader ? 8 : 10),
                             leadingGutter: chromeInsets.hudLeading,
                             trayLeadingGutter: chromeInsets.trayLeading,
                             trayTrailingGutter: chromeInsets.trayTrailing,
                             celebrationVisible: holeCelebrationVisible)
                    .ignoresSafeArea(.container, edges: .horizontal)
                    // Processing clears the snapshot and playback data above,
                    // but keeps this HUD mounted so its dash readouts and
                    // bottom tray chevron remain useful. Attention retains
                    // the prior hidden-chrome recovery behavior.
                    .opacity(hidesShotHUDChrome ? 0 : 1)
                    .accessibilityHidden(hidesShotHUDChrome)

                if !scenePresentationRevealed {
                    // The cover owns the full viewport while the matching
                    // generation is waiting or revealing. The fixed header
                    // remains above it for the return/dismiss affordance;
                    // Controls and the shot HUD cannot click through.
                    rangeLoadingCover
                        .zIndex(6)
                }

                if let orientationMessage {
                    Text(orientationMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(OPSTheme.accent)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .opsGlassCapsule()
                        .padding(.top, 62)
                }

                if controlsPresented {
                    controlsOverlay
                        .zIndex(5)
                }
            }
            .background(Color.black)
            .background {
                RangeWindowSafeAreaProbe { insets, orientation in
                    guard windowSafeAreaInsets != insets || windowInterfaceOrientation != orientation else { return }
                    windowSafeAreaInsets = insets
                    windowInterfaceOrientation = orientation
                }
                .frame(width: 1, height: 1)
            }
            .preferredColorScheme(environment.appearance.colorScheme)
            .onAppear {
                orientationMessage = nil
                resetSceneReveal()
                sceneReadinessGeneration = nil
                sceneLoadState = .loading
                sceneStore.load(sceneID)
                sceneStatus = sceneStore.status
                #if DEBUG
                applyBenchmarkArgumentsIfNeeded()
                if benchmarkMode { UIApplication.shared.isIdleTimerDisabled = true }
                #endif
                environment.refreshRangeQuality()
                if masksShotPresentation { clearShotPresentationForPendingState() }
                else { syncSnapshot() }
                recordControlsObservation(phase: "range-view-appear", controlsPresented: controlsPresented)
            }
            .onChange(of: environment.presentation) { oldValue, value in
                let valueMasksShot = masksShot(for: value)
                let oldValueMasksShot = masksShot(for: oldValue)
                let valueIsReady = isReadyPresentation(value)
                if valueMasksShot {
                    clearShotPresentationForPendingState()
                } else if oldValueMasksShot && valueIsReady {
                    // Ingest publishes the durable record before the
                    // coordinator returns to Ready. Force one reconciliation
                    // so the accepted shot replaces the masked prior shot.
                    syncSnapshot(force: true)
                }
            }
            .onChange(of: model.latestShot) { _, _ in syncSnapshot() }
            .onChange(of: environment.shots) { _, _ in syncSnapshot() }
            .onChange(of: environment.rangeSceneID) { _, value in
                guard value != sceneID else { return }
                selectScene(value)
            }
            .onChange(of: sceneStore.manifest.id) { _, _ in
                // A readiness callback can race this observation during an
                // async USDZ mount. Once the current generation is admitted,
                // the observer must not clear the ready state again. A new
                // generation still resets normally (including A→B→A).
                guard sceneReadinessGeneration != sceneStore.generation else { return }
                resetSceneReveal()
                sceneAssetMounted = false
                sceneReadinessGeneration = nil
                sceneLoadState = .loading
                sceneStatus = sceneStore.status
                targetID = preferredTargetID(in: sceneStore.manifest, preferring: targetID)
                cameraID = Self.validCameraIDs(for: sceneID).contains(cameraID) ? cameraID : RangeCameraOption.tee.rawValue
                syncSnapshot()
            }
            .onChange(of: sceneStore.sceneID) { _, value in
                guard value != sceneID else { return }
                selectScene(value, persist: !benchmarkMode)
            }
            .onChange(of: targetID) { _, value in
                developerPlaybackLoader.cancel()
                developerPlayback = nil
                developerPlaybackToken = nil
                if !benchmarkMode { environment.setRangeTargetID(value) }
                playbackCoordinator.targetChanged()
                overlayPlaybackState.targetChanged()
                playback = nil
                replayConfiguration = nil
                developerPlayback = nil
                developerPlaybackToken = nil
                elapsedSeconds = 0
                startedAt = nil
                replayElapsedSeconds = 0
                resetHoleCelebration()
                // The target is part of the terrain projection context. A
                // target change rebuilds the world path but must not start an
                // unsolicited replay; explicit replay remains available.
                analysisGeneration &+= 1
                northeastAnalysisSession.cancel()
                syncSnapshot(autoStart: false, force: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("NSProcessInfoPowerStateDidChangeNotification"))) { _ in
                environment.refreshRangeQuality()
            }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                environment.refreshRangeQuality()
            }
            .onReceive(northeastAnalysisSession.$result) { result in
                attachNortheastAnalysis(result)
            }
            .onDisappear {
                northeastAnalysisSession.cancel()
                sceneStore.cancel()
                developerPlaybackLoader.cancel()
                developerPlayback = nil
                developerPlaybackToken = nil
                replayConfiguration = nil
                resetSceneReveal()
                #if DEBUG
                if benchmarkMode { UIApplication.shared.isIdleTimerDisabled = false }
                #endif
            }
            .task(id: "\(sceneGeneration)|\(sceneIsReady)") {
                await runSceneReveal(generation: sceneGeneration, ready: sceneIsReady)
            }
        }
        .tint(OPSTheme.accent)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("OPSLaunch.RangeOrientationError"))) { note in
            orientationMessage = note.object as? String
        }
        .modifier(RangeValidationPresentationModifier(
            environment: environment,
            attemptRoute: $validationAttemptRoute,
            sessionsPresented: $validationSessionsPresented,
            orientationMessage: $orientationMessage))
    }

    @ViewBuilder
    private var sceneStatusView: some View {
        if scenePresentationRevealed && (selectedTerrainScene ? !terrainSceneAdmitted : !sceneAssetMounted) {
            Text(sceneStatus)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .accessibilityLabel(sceneStatus)
        }
    }

    private var rangeLoadingCover: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
            VStack(spacing: 12) {
                // Keep the animator in the hierarchy for the whole waiting
                // phase. The ready transition changes its trigger only after
                // the matching RealityKit generation has mounted, so the
                // ball and its carved opening share one instantaneous
                // progress value from the first frame of travel.
                KeyframeAnimator(
                    initialValue: RangeRevealAnimationValues(progress: 0),
                    trigger: sceneRevealAnimationTrigger
                ) { values in
                    let progress = sceneRevealAnimating && !reduceMotion
                        ? min(max(values.progress, 0), 1)
                        : sceneRevealProgress
                    OPSLaunchMarkBallView(progress: progress,
                                          side: 112,
                                          ballColor: OPSTheme.accent,
                                          markColor: .white,
                                          showsBall: sceneRevealAnimating || sceneIsReady || sceneRevealProgress > 0)
                } keyframes: { _ in
                    KeyframeTrack(\RangeRevealAnimationValues.progress) {
                        CubicKeyframe(0.68,
                                      duration: RangeSceneRevealTiming.travelDuration * 0.40,
                                      startVelocity: 3.4,
                                      endVelocity: 1.15)
                        CubicKeyframe(1.0,
                                      duration: RangeSceneRevealTiming.travelDuration * 0.60,
                                      startVelocity: 1.15,
                                      endVelocity: 0)
                    }
                }
                .id(sceneStore.generation)
                Text(sceneLoadingLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .accessibilityLabel(sceneLoadingLabel)
            }
            .padding(24)
            .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .opacity(sceneRevealOpacity)
        .contentShape(Rectangle())
        .allowsHitTesting(true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(sceneLoadingLabel)
        .accessibilityValue(sceneIsReady ? "Starting Range" : "Preparing Range")
    }

    private func resetSceneReveal() {
        scenePresentationRevealed = false
        sceneRevealAnimating = false
        sceneRevealProgress = 0
        sceneRevealOpacity = 1
    }

    private func runSceneReveal(generation: UInt64, ready: Bool) async {
        guard ready,
              generation == sceneStore.generation,
              sceneReadinessGeneration == generation else { return }

        scenePresentationRevealed = false
        sceneRevealProgress = 0
        sceneRevealOpacity = 1

        #if DEBUG
        if legacyBenchmarkMode {
            sceneRevealProgress = 1
            sceneRevealOpacity = 0
            completeSceneReveal(generation: generation)
            return
        }
        #endif

        if reduceMotion {
            sceneRevealProgress = 1
            withAnimation(.easeOut(duration: RangeSceneRevealTiming.fadeDuration)) {
                sceneRevealOpacity = 0
            }
            try? await Task.sleep(nanoseconds: UInt64(RangeSceneRevealTiming.fadeDuration * 1_000_000_000))
            guard !Task.isCancelled,
                  generation == sceneStore.generation,
                  sceneReadinessGeneration == generation,
                  sceneIsReady else { return }
            completeSceneReveal(generation: generation)
            return
        }

        sceneRevealAnimating = true
        sceneRevealAnimationTrigger &+= 1
        try? await Task.sleep(nanoseconds: UInt64(RangeSceneRevealTiming.travelDuration * 1_000_000_000))
        guard !Task.isCancelled,
              generation == sceneStore.generation,
              sceneReadinessGeneration == generation,
              sceneIsReady else { return }

        sceneRevealProgress = 1
        withAnimation(.easeOut(duration: RangeSceneRevealTiming.fadeDuration)) {
            sceneRevealOpacity = 0
        }
        try? await Task.sleep(nanoseconds: UInt64(RangeSceneRevealTiming.fadeDuration * 1_000_000_000))
        guard !Task.isCancelled,
              generation == sceneStore.generation,
              sceneReadinessGeneration == generation,
              sceneIsReady else { return }
        completeSceneReveal(generation: generation)
    }

    private func completeSceneReveal(generation: UInt64) {
        guard generation == sceneStore.generation,
              sceneReadinessGeneration == generation,
              sceneIsReady else { return }
        scenePresentationRevealed = true
        sceneRevealAnimating = false
        #if DEBUG
        if RangePickerBenchmarkConfiguration.current.enabled {
            RangePickerBenchmarkInstrumentation.log("interactive", scene: sceneID)
        }
        #endif
        // Re-enter the normal automatic accept path exactly once after the
        // cover is gone. This preserves dedupe, controls-open queuing, and
        // the newest accepted shot without explicitly replaying an older one.
        syncSnapshot(force: true)
    }

    private func rangeHeader(compactHeader: Bool,
                             availableWidth: CGFloat,
                             availableHeight: CGFloat,
                             leadingInset: CGFloat,
                             trailingInset: CGFloat) -> some View {
        // Reserve the two icon-only controls, their outer padding, and the
        // HStack's fixed gaps. The capsule group is then bounded by the
        // actual landscape geometry instead of a global screen width guess.
        let fixedChromeWidth: CGFloat = 132
        let capsuleWidth = max(0, availableWidth - leadingInset - trailingInset - fixedChromeWidth)
        return HStack(spacing: 8) {
            Button {
                environment.haptics.lightImpact()
                onDismiss(.launch)
            } label: {
                Image(systemName: "iphone.gen3")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.primary, .clear)
                    .font(.system(size: compactHeader ? 20 : 23, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .opsRangeGlass(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Return to Launch")

            Spacer(minLength: 4)

            RangeAdaptiveSessionCapsules(model: model,
                                         environment: environment,
                                         presentation: environment.presentation,
                                         availableWidth: capsuleWidth,
                                         transportOverride: rangeTransportOverride,
                                         onDevice: { onDismiss(.device) },
                                         onOpenControls: { setControlsPresented(true) },
                                         onOpenClubMenu: { clubMenuPresented.toggle() },
                                         rangeClubMenuPresented: $clubMenuPresented,
                                         // Keep a safe bottom margin below
                                         // the anchored 50pt menu offset while
                                         // allowing six readable rows.
                                         rangeClubMenuMaxHeight: max(120, min(300, availableHeight - 64)),
                                         replayEnabled: !masksShotPresentation && playbackCoordinator.latestHasUsableTrajectory,
                                         onReplay: replayLatestShot,
                                         showReplay: false,
                                         rangeStatusMode: rangeHeaderStatusPolicy.action,
                                         onRangeStatusAction: { model.toggleScan() },
                                         rangeClubTitle: environment.selectedClub?.displayName ?? "Select Club")
                .frame(width: capsuleWidth)

            Spacer(minLength: 4)

            Button {
                recordControlsObservation(phase: "gear-action", controlsPresented: controlsPresented)
                environment.haptics.lightImpact()
                setControlsPresented(true)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: compactHeader ? 20 : 23, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .opsRangeGlass(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Range Controls")
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, trailingInset)
        .padding(.top, compactHeader ? 8 : 12)
        .padding(.bottom, compactHeader ? 2 : 8)
    }

    @ViewBuilder
    private func rangeAttentionCallout(message: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
            Text(model.mockMode
                 ? "Recover the simulated connection."
                 : "If reconnecting doesn’t work, restart the radar, then connect again.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button(model.mockMode ? "Recover connection" : "Reconnect") {
                if model.mockMode { model.recoverFromAttention() }
                else { model.reconnectFromAttention() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .foregroundStyle(OPSTheme.attention)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opsGlassCapsule()
        .padding(.horizontal, max(12, leadingInsetForAttention))
        .padding(.bottom, 4)
    }

    private var leadingInsetForAttention: CGFloat {
        max(windowSafeAreaInsets.left, windowSafeAreaInsets.right)
    }

    private func distanceBlock(compactHeight: Bool, ultraShortHeight: Bool) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading) {
                RangeHUDMetricView(readout: readout(.total), numberSize: 56, prominent: true, developerMode: environment.developerMode, compactHeight: compactHeight, ultraShortHeight: ultraShortHeight, inlineStateBadge: true)
                if snapshot?.analysis == nil && snapshot?.carryFallbackEstimate != nil {
                    Text("Fallback estimate").font(.caption).foregroundStyle(.secondary)
                }
            }
            RangeHUDMetricView(readout: readout(.carry), numberSize: 36, prominent: false, developerMode: environment.developerMode, compactHeight: compactHeight, ultraShortHeight: ultraShortHeight, inlineStateBadge: true)
        }
        .padding(.horizontal, 16).padding(.vertical, compactHeight ? 6 : 12)
        .background(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func supportingMetrics(policy: RangePresentationPolicy, compactHeight: Bool, ultraShortHeight: Bool) -> some View {
        let metrics: [RangeHUDMetric] = [.ballSpeed, .clubSpeed, .spin, .apex, .smashFactor, .launchAngle]
        if policy.metricsPlacement == .sixMetricRow {
            HStack(spacing: ultraShortHeight ? 4 : 7) {
                ForEach(metrics, id: \.self) { metric in
                    RangeHUDMetricView(readout: readout(metric), numberSize: 32, prominent: false, developerMode: environment.developerMode, compactUnitCaption: true, compactHeight: compactHeight, ultraShortHeight: ultraShortHeight, inlineStateBadge: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, ultraShortHeight ? 6 : 10)
            .background(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: ultraShortHeight ? 4 : 7), count: 3), spacing: ultraShortHeight ? 4 : 7) {
                ForEach(metrics, id: \.self) { metric in
                    RangeHUDMetricView(readout: readout(metric), numberSize: 32, prominent: false, developerMode: environment.developerMode, compactUnitCaption: true, compactHeight: compactHeight, ultraShortHeight: ultraShortHeight, inlineStateBadge: ultraShortHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9).padding(.vertical, ultraShortHeight ? 6 : (compactHeight ? 6 : 8))
                        .background(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private var controlsOverlay: some View {
        GeometryReader { proxy in
            let controlsWidth = Double(max(0, proxy.size.width - 16))
            ZStack {
                Color.black.opacity(0.50)
                    .ignoresSafeArea()
                    .onTapGesture { setControlsPresented(false) }

                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        Text("Range Controls")
                            .font(.title3.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                        if environment.developerMode {
                            Button {
                                playDeveloperPreview()
                            } label: {
                                Image(systemName: developerPlaybackLoader.isPreparing ? "hourglass" : "play.circle.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .frame(width: 44, height: 44)
                                    .opsGlassCapsule()
                            }
                            .buttonStyle(.plain)
                            .disabled(developerPlaybackLoader.isPreparing)
                            .opacity(developerPlaybackLoader.isPreparing ? 0.65 : 1)
                            .accessibilityLabel(developerPlaybackLoader.isPreparing ? "Preparing Test Shot" : "Test Shot")
                            .accessibilityHint(developerPlaybackLoader.isPreparing ? "Preparing the developer trajectory fixture" : "Plays the developer trajectory fixture")
                        }
                        Button {
                            replayLatestShot()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .opsRangeGlass(.capsule)
                        .disabled(masksShotPresentation || !playbackCoordinator.latestHasUsableTrajectory)
                        .opacity(!masksShotPresentation && playbackCoordinator.latestHasUsableTrajectory ? 1 : 0.45)
                        .accessibilityLabel("Replay Last Shot")
                        .accessibilityHint("Replays the latest accepted shot")
                        .accessibilityValue(!masksShotPresentation && playbackCoordinator.latestHasUsableTrajectory ? "Available" : "Unavailable")
                        Button("Done") { setControlsPresented(false) }
                            .buttonStyle(.borderedProminent)
                            .frame(minWidth: 72, minHeight: CGFloat(RangeControlsLayout.controlsHeaderHeight))
                            .frame(height: CGFloat(RangeControlsLayout.controlsHeaderHeight))
                    }
                    .frame(height: CGFloat(RangeControlsLayout.controlsHeaderHeight))

                    if environment.developerMode {
                        validationControls
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        scenePicker
                            .frame(maxWidth: .infinity, alignment: .leading)
                        GeometryReader { columnsProxy in
                            let columnsHeight = Double(max(0, columnsProxy.size.height))
                            let layout = RangeControlsLayout(width: controlsWidth,
                                                              height: RangeControlsLayout.popupHeight(forColumnsHeight: columnsHeight))
                            HStack(alignment: .top, spacing: CGFloat(layout.gutter)) {
                                RangeSceneMapView(manifest: sceneManifest,
                                             selectedTargetID: targetID,
                                             onSelectTarget: { id in
                                                 guard targetID != id else { return }
                                                 targetID = id
                                                 environment.haptics.selectionTick()
                                             })
                                    .frame(width: CGFloat(layout.leftColumnWidth), alignment: .top)
                                    .frame(maxHeight: .infinity, alignment: .top)

                                VStack(alignment: .leading,
                                       spacing: CGFloat(layout.usesCompactCameraLayout
                                                       ? RangeControlsLayout.compactStackGap
                                                       : RangeControlsLayout.controlsStackGap)) {
                                    rangeCameraGrid(layout: layout)
                                }
                                .frame(width: CGFloat(layout.rightColumnWidth), alignment: .topLeading)
                                .frame(maxHeight: .infinity, alignment: .topLeading)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(8)
            }
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .onAppear {
            recordControlsObservation(phase: "overlay-appear",
                                       controlsPresented: controlsPresented,
                                       overlayMounted: true)
        }
        .onDisappear {
            recordControlsObservation(phase: "overlay-disappear",
                                       controlsPresented: controlsPresented,
                                       overlayMounted: false)
        }
    }

    private var validationControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Developer Mode Validation", systemImage: "checkmark.seal")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(OPSTheme.accent)
                Spacer(minLength: 4)
                if let session = environment.activeValidationSession {
                    Text("\(session.settings.sourceLabel) · \(session.status.rawValue.capitalized)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Inactive")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if environment.activeValidationSession != nil {
                HStack(spacing: 8) {
                    if let attempt = environment.nextValidationPrompt {
                        if model.rawHolding {
                            Text("Wait for raw diagnostics before adding #\(attempt.ordinal).")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Button {
                                validationAttemptRoute = RangeValidationAttemptRoute(id: attempt.id)
                                setControlsPresented(false)
                            } label: {
                                Label("Add Pending #\(attempt.ordinal)", systemImage: "camera")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityHint("Opens pending reference number \(attempt.ordinal) while keeping Range available")
                        }
                    } else {
                        Text("No pending reference")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button {
                        openValidationSessions()
                    } label: {
                        Label("Manage", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint("Opens validation setup and saved session review")
                }
            } else {
                HStack(spacing: 8) {
                    Text("No validation session is active.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button {
                        openValidationSessions()
                    } label: {
                        Label("Set Up", systemImage: "plus.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint("Opens validation setup")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func openValidationSessions() {
        RangeOrientationCoordinator.restorePortrait { message in
            guard message == nil else {
                orientationMessage = message
                RangeOrientationCoordinator.requestLandscape { restoreMessage in
                    if let restoreMessage { orientationMessage = restoreMessage }
                }
                return
            }
            validationSessionsPresented = true
        }
    }

    private func rangeCameraGrid(layout: RangeControlsLayout) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("CAMERA")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .tracking(0.6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: RangeControlsLayout.cameraTargetMinimum), spacing: CGFloat(RangeControlsLayout.cameraTargetSpacing)), count: RangeControlsLayout.cameraGridColumnCount), spacing: CGFloat(RangeControlsLayout.cameraTargetSpacing)) {
                ForEach(RangeCameraOption.allCases.filter { sceneID != .flatPractice || $0 != .hole }) { option in
                    Button {
                        guard cameraID != option.rawValue else { return }
                        cameraID = option.rawValue
                        if !benchmarkMode { environment.setRangeCameraID(option.rawValue) }
                        environment.haptics.selectionTick()
                    } label: {
                        VStack(spacing: 1) {
                            RangeCameraIcon(option: option, size: CGFloat(layout.cameraIconSize),
                                            tint: option.rawValue == cameraID ? OPSTheme.accent : .primary)
                            Text(option.title)
                                .font(.system(size: CGFloat(layout.cameraCaptionFontSize), weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.80)
                                .allowsTightening(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: CGFloat(layout.cameraTileHeight))
                        .padding(.horizontal, 2)
                        .background(option.rawValue == cameraID ? OPSTheme.accent.opacity(0.15) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(option.rawValue == cameraID ? OPSTheme.accent : Color.primary.opacity(0.10), lineWidth: option.rawValue == cameraID ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(option.accessibilityTitle)
                    .accessibilityAddTraits(option.rawValue == cameraID ? .isSelected : [])
                }
            }
        }
    }

    private var scenePicker: some View {
        Picker("Scene", selection: Binding<NortheastRangeSceneID>(get: { sceneID }, set: { selectScene($0) })) {
            ForEach(NortheastRangeSceneID.allCases) { scene in
                Text(scene.displayName).tag(scene)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Range scene")
        .accessibilityValue(selectedSceneTitle)
    }

    private func selectScene(_ requested: NortheastRangeSceneID, persist: Bool = true) {
        guard requested != sceneID else { return }
        assetPreloadSession?.discard(keeping: requested)
        developerPlaybackLoader.cancel()
        developerPlayback = nil
        developerPlaybackToken = nil
        let wasControlsPresented = controlsPresented
        sceneID = requested
        clubMenuPresented = false
        resetSceneReveal()
        sceneAssetMounted = false
        sceneReadinessGeneration = nil
        sceneLoadState = .loading
        sceneStore.load(requested)
        sceneStatus = sceneStore.status
        playbackCoordinator = RangePlaybackCoordinator()
        northeastAnalysisSession.cancel()
        analysisGeneration &+= 1
        snapshot = nil
        playback = nil
        replayConfiguration = nil
        elapsedSeconds = 0
        replayElapsedSeconds = 0
        startedAt = nil
        resetHoleCelebration()
        targetID = sceneStore.manifest.targets.first?.id ?? RangeSceneManifest.northeastFlatPractice.targets[0].id
        cameraID = RangeCameraOption.tee.rawValue
        if wasControlsPresented {
            _ = playbackCoordinator.setControlsPresented(true)
        }
        if persist {
            environment.setRangeSceneID(requested)
            environment.setRangeCameraID(cameraID)
        }
        syncSnapshot()
    }

    #if DEBUG
    private func applyBenchmarkArgumentsIfNeeded() {
        guard benchmarkMode else { return }
        if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-scene=") }) {
            let value = String(argument.dropFirst("--opslaunch-northeast-scene=".count)).lowercased()
            let requested: NortheastRangeSceneID = value == "target" ? .targetRange : (value == "challenge" ? .challengeRange : .flatPractice)
            if requested != sceneID { selectScene(requested, persist: false) }
        }
        if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-camera=") }) {
            let value = String(argument.dropFirst("--opslaunch-northeast-camera=".count)).lowercased()
            let candidate = "camera.\(value)"
            if Self.validCameraIDs(for: sceneID).contains(candidate) { cameraID = candidate }
        }
        if sceneID != .flatPractice,
           let blue = sceneManifest.targets.first(where: { $0.flagColor == .blue }) {
            targetID = blue.id
        }
        northeastBenchmarkLogger.notice("OPS_NORTHEAST_BENCH case=\(benchmarkCaseID, privacy: .public) phase=presented scene=\(sceneID.rawValue, privacy: .public) camera=\(cameraID, privacy: .public) shot=\(benchmarkShotID, privacy: .public) quality=balanced")
        if RangePickerBenchmarkConfiguration.current.enabled {
            RangePickerBenchmarkInstrumentation.log("renderer_presented", scene: sceneID,
                                                    detail: "camera=\(cameraID) shot=\(benchmarkShotID)")
        }
    }
    #endif

    private func readout(_ metric: RangeHUDMetric) -> RangeHUDReadout {
        snapshot?.readout(for: metric) ?? RangeHUDReadout(metric: metric, valueText: "—", state: .absent, confidence: nil)
    }

    private func clearShotPresentationForPendingState() {
        analysisGeneration &+= 1
        northeastAnalysisSession.cancel()
        developerPlaybackLoader.cancel()
        developerPlayback = nil
        developerPlaybackToken = nil
        snapshot = nil
        playback = nil
        replayConfiguration = nil
        elapsedSeconds = 0
        replayElapsedSeconds = 0
        startedAt = nil
        resetHoleCelebration()
        // Keep `latestSnapshot` in the coordinator so an explicit replay can
        // still be requested after recovery. Its active/queued visual is
        // cleared so the previous shot cannot continue under Processing or
        // Attention.
        playbackCoordinator.targetChanged()
    }

    private func syncSnapshot(autoStart: Bool = true, force: Bool = false) {
        guard !masksShotPresentation else {
            clearShotPresentationForPendingState()
            return
        }
        // Deterministic benchmark previews are intentionally isolated from
        // accepted-shot state. In production, accepted-shot state is also
        // held outside the matching mounted-and-revealed generation so a
        // transient load callback cannot prepare or start playback behind the
        // opaque cover. The reveal completion performs the one forced pass.
        guard !benchmarkMode,
              sceneIsReady,
              scenePresentationRevealed else { return }
        guard let card = model.latestShot else {
            analysisGeneration &+= 1
            northeastAnalysisSession.cancel()
            snapshot = nil
            resetPlaybackCoordinatorPreservingControls()
            playback = nil
            developerPlayback = nil
            developerPlaybackToken = nil
            elapsedSeconds = 0
            startedAt = nil
            replayConfiguration = nil
            resetHoleCelebration()
            return
        }
        let transport = model.mockMode ? ShotTransport.simulated : .live
        let identity = RangeShotIdentity(deviceID: model.deviceIdentifier,
                                         transport: transport,
                                         sequence: card.sequence,
                                         completedAtUS: card.timestampUS)
        let record = environment.shots.first(where: { record in
            record.deviceID == model.deviceIdentifier &&
            record.transport == transport &&
            record.deviceSequence == card.sequence &&
            record.deviceCompletedAtUS == card.timestampUS
        })
        let inputRevision = record.map { Native29RangeShotAnalysis.inputRevision(LaunchAnalysisInput(record: $0)) }
        let derivedMatchesSource: Bool
        if selectedTerrainScene {
            // Height-aware replay is a target projection and intentionally
            // differs from the durable flat analysis stored on ShotRecord.
            // Once a projected result exists, the immutable source digest is
            // the correct no-op key.
            derivedMatchesSource = snapshot?.analysis != nil
        } else {
            derivedMatchesSource = snapshot?.analysis == record?.trajectoryAnalysis &&
                snapshot?.verticalLaunchEstimate == record?.verticalLaunchEstimate &&
                snapshot?.carryFallbackEstimate == record?.carryFallbackEstimate
        }
        if !force,
           snapshot?.identity == identity,
           snapshot?.contextIdentity == snapshotContextIdentity,
           snapshot?.inputRevision == inputRevision,
           snapshot?.metrics == card.metrics,
           derivedMatchesSource {
            // Durable environment publication of the same immutable accepted
            // input is a no-op. Keep active playback, clock and replay
            // identity intact instead of cancelling/restarting it.
            return
        }
        analysisGeneration &+= 1
        let generation = analysisGeneration
        northeastAnalysisSession.cancel()
        if selectedTerrainScene {
            guard let record else {
                snapshot = nil
                resetPlaybackCoordinatorPreservingControls()
                playback = nil
                replayConfiguration = nil
                elapsedSeconds = 0
                startedAt = nil
                return
            }
            let raw = RangeHUDSnapshot(identity: identity,
                                       metrics: card.metrics,
                                       analysis: nil,
                                       verticalLaunchEstimate: nil,
                                       contextIdentity: snapshotContextIdentity,
                                       inputRevision: inputRevision,
                                       carryFallbackEstimate: nil)
            snapshot = raw
            _ = playbackCoordinator.accept(raw, autoStart: false)
            playback = nil
            replayConfiguration = nil
            elapsedSeconds = 0
            startedAt = nil
            guard terrainSceneAdmitted else { return }
            northeastAnalysisSession.submit(record: record,
                                            identity: identity,
                                            sceneID: sceneID,
                                            target: selectedTarget,
                                            manifest: sceneManifest,
                                            generation: generation,
                                            autoStart: autoStart)
            return
        }
        let baseSnapshot = environment.rangeHUDSnapshot(for: card,
                                                        deviceID: model.deviceIdentifier,
                                                        transport: transport)
            .withContextIdentity(snapshotContextIdentity)
        let next = record.map { record in
            RangeHUDSnapshot(identity: baseSnapshot.identity,
                             metrics: baseSnapshot.metrics,
                             analysis: baseSnapshot.analysis,
                             verticalLaunchEstimate: baseSnapshot.verticalLaunchEstimate,
                             contextIdentity: baseSnapshot.contextIdentity,
                             inputRevision: inputRevision,
                             carryFallbackEstimate: baseSnapshot.carryFallbackEstimate)
        } ?? baseSnapshot
        snapshot = next
        // The immutable shot can be admitted while its scene artwork is
        // loading, but playback must wait for the matching ready generation.
        // Readiness callbacks force one reconciliation so this does not
        // replay a shot that was already active before a cover appeared.
        let didStart = playbackCoordinator.accept(next,
                                                  autoStart: autoStart && sceneIsReady && scenePresentationRevealed)
        if didStart { startActivePlayback() }
        if !playbackCoordinator.latestHasUsableTrajectory && playbackCoordinator.activeSnapshot == nil {
            playback = nil
            elapsedSeconds = 0
            startedAt = nil
        }
    }

    private func attachNortheastAnalysis(_ result: NortheastRangeAnalysisSession.Result?) {
        guard let result,
              let analysis = result.analysis,
              result.sceneID == sceneID,
              result.targetID == selectedTarget.id,
              result.generation == analysisGeneration,
              sceneIsReady,
              scenePresentationRevealed,
              (!selectedTerrainScene || terrainSceneAdmitted),
              let card = model.latestShot,
              let record = environment.shots.first(where: {
                  $0.deviceID == model.deviceIdentifier &&
                  $0.transport == (model.mockMode ? .simulated : .live) &&
                  $0.deviceSequence == card.sequence &&
                  $0.deviceCompletedAtUS == card.timestampUS
              }),
              record.id == result.recordID,
              Native29RangeShotAnalysis.inputRevision(LaunchAnalysisInput(record: record)) == result.inputRevision else { return }
        let transport = model.mockMode ? ShotTransport.simulated : .live
        let identity = RangeShotIdentity(deviceID: model.deviceIdentifier,
                                         transport: transport,
                                         sequence: card.sequence,
                                         completedAtUS: card.timestampUS)
        guard identity == result.identity,
              identity == playbackCoordinator.latestSnapshot?.identity else { return }
        let next = RangeHUDSnapshot(identity: identity,
                                    metrics: card.metrics,
                                    analysis: analysis,
                                    verticalLaunchEstimate: analysis.verticalLaunchEstimate,
                                    contextIdentity: snapshotContextIdentity,
                                    inputRevision: result.inputRevision,
                                    carryFallbackEstimate: nil)
        snapshot = next
        // A result may finish after the user retargeted the view. Keep its
        // frozen world path/statistics for this immutable shot, but suppress
        // auto-animation because retargeting intentionally reset the visual.
        let didStart = playbackCoordinator.accept(next,
                                                  autoStart: result.autoStart && terrainSceneAdmitted && scenePresentationRevealed)
        if didStart { startActivePlayback() }
    }

    private func resetPlaybackCoordinatorPreservingControls() {
        let wasControlsPresented = playbackCoordinator.controlsPresented
        playbackCoordinator = RangePlaybackCoordinator()
        if wasControlsPresented {
            _ = playbackCoordinator.setControlsPresented(true)
        }
    }

    private func setControlsPresented(_ presented: Bool) {
        if presented { clubMenuPresented = false }
        recordControlsObservation(phase: "controls-set-before",
                                   controlsPresented: controlsPresented)
        controlsPresented = presented
        recordControlsObservation(phase: "controls-set-after",
                                   controlsPresented: controlsPresented)
        if !presented, developerPlaybackLoader.isPreparing {
            developerPlaybackLoader.cancel()
        }
        let didStart = playbackCoordinator.setControlsPresented(presented)
        if presented {
            replayElapsedSeconds = replayElapsedBox.seconds
            elapsedSeconds = replayElapsedSeconds
            overlayPlaybackState.controlsOpened(isPlaying: startedAt != nil)
            startedAt = nil
            replayConfiguration = nil
        } else if didStart {
            _ = overlayPlaybackState.controlsClosed(startedQueuedShot: true)
            startActivePlayback()
        } else if overlayPlaybackState.controlsClosed(startedQueuedShot: false), let playback, elapsedSeconds < playback.durationSeconds {
            self.startedAt = Date().addingTimeInterval(-elapsedSeconds)
            installReplayConfiguration()
        }
    }

    private func recordControlsObservation(phase: String,
                                           controlsPresented: Bool? = nil,
                                           overlayMounted: Bool? = nil) {
        _ = (phase, controlsPresented, overlayMounted)
    }

    private func resetHoleCelebration() {
        holeCelebrationGeneration &+= 1
        holeCelebrationVisible = false
    }

    private func startActivePlayback() {
        developerPlayback = nil
        developerPlaybackToken = nil
        guard let localPlayback = playbackCoordinator.activePlayback else {
            playback = nil
            startedAt = nil
            return
        }
        if playbackCoordinator.activeSnapshot?.analysis?.modelVersion == "ops-trajectory-v2-height-aware" {
            playback = localPlayback
        } else if let built = try? RangeCapturedPlaybackBuilder.build(playback: localPlayback, target: selectedTarget, manifest: sceneManifest) {
            playback = built
        } else {
            playback = nil
            startedAt = nil
            return
        }
        elapsedSeconds = 0
        replayElapsedSeconds = 0
        startedAt = Date()
        resetHoleCelebration()
        installReplayConfiguration()
        #if DEBUG
        if benchmarkMode {
            let bounds = UIScreen.main.bounds
            let interface = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.interfaceOrientation.rawValue ?? 0)
            northeastBenchmarkLogger.notice("OPS_NORTHEAST_BENCH case=\(benchmarkCaseID, privacy: .public) phase=replay_start duration=\(renderPlayback?.durationSeconds ?? 0, privacy: .public) scene=\(sceneID.rawValue, privacy: .public) camera=\(cameraID, privacy: .public) shot=\(benchmarkShotID, privacy: .public) viewport=\(Int(bounds.width), privacy: .public)x\(Int(bounds.height), privacy: .public) interface=\(interface, privacy: .public)")
        }
        #endif
    }

    private func installReplayConfiguration() {
        guard let renderPlayback, startedAt != nil else {
            replayConfiguration = nil
            return
        }
        replayRevision &+= 1
        replayConfiguration = RangeRealityReplayConfiguration(frames: renderPlayback.frames,
                                                              durationSeconds: renderPlayback.durationSeconds,
                                                              startUptime: ProcessInfo.processInfo.systemUptime,
                                                              initialElapsedSeconds: elapsedSeconds,
                                                              loops: benchmarkMode,
                                                              revision: replayRevision,
                                                              requestedFrameRate: max(1, selectedQuality.requestedFrameRate))
    }

    private func replayLatestShot() {
        developerPlaybackLoader.cancel()
        guard !masksShotPresentation, playbackCoordinator.latestHasUsableTrajectory else { return }
        // Preserve the former overlay action's contract for VoiceOver and
        // future callers that can activate the header while controls remain
        // presented: close the panel before starting the fresh replay.
        if controlsPresented {
            setControlsPresented(false)
        }
        if playbackCoordinator.replayLastShot() {
            startActivePlayback()
        }
    }

#if DEBUG
    private func startBenchmarkPreviewIfReady() {
        guard benchmarkMode,
              !RangePickerBenchmarkConfiguration.current.loadOnly,
              !benchmarkStarted,
              terrainSceneAdmitted else { return }
        benchmarkStarted = true
        playDeveloperPreview()
    }
#endif

    private func playDeveloperPreview() {
        guard (environment.developerMode || benchmarkMode),
              terrainSceneAdmitted else { return }
        if benchmarkMode {
            guard let demo = buildDeveloperPlayback() else { return }
            startDeveloperPlayback(demo)
            return
        }
        guard scenePresentationRevealed else { return }

        let requestedScene = sceneID
        let requestedTargetID = targetID
        let requestedManifestID = sceneManifest.id
        let requestedAnalysisGeneration = analysisGeneration
        let requestedAcceptedIdentity = playbackCoordinator.latestSnapshot?.identity
        let requestedTarget = selectedTarget
        let requestedManifest = sceneManifest
        developerPlayback = nil
        developerPlaybackToken = nil
        replayConfiguration = nil
        startedAt = nil
        elapsedSeconds = 0
        replayElapsedSeconds = 0
        resetHoleCelebration()
        developerPlaybackLoader.load(target: requestedTarget, manifest: requestedManifest) { _, demo in
            guard let demo,
                  sceneID == requestedScene,
                  targetID == requestedTargetID,
                  sceneManifest.id == requestedManifestID,
                  analysisGeneration == requestedAnalysisGeneration,
                  playbackCoordinator.latestSnapshot?.identity == requestedAcceptedIdentity,
                  terrainSceneAdmitted,
                  scenePresentationRevealed else { return }
            startDeveloperPlayback(demo)
        }
    }

    private func startDeveloperPlayback(_ demo: TrajectoryPlayback) {
        setControlsPresented(false)
        developerPlayback = demo
        developerPlaybackToken = "developer-preview:\(UUID().uuidString)"
        elapsedSeconds = 0
        replayElapsedSeconds = 0
        startedAt = Date()
        resetHoleCelebration()
        installReplayConfiguration()
#if DEBUG
        let bounds = UIScreen.main.bounds
        let interface = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.interfaceOrientation.rawValue ?? 0)
        northeastBenchmarkLogger.notice("OPS_NORTHEAST_BENCH case=\(benchmarkCaseID, privacy: .public) phase=replay_start duration=\(demo.durationSeconds, privacy: .public) scene=\(sceneID.rawValue, privacy: .public) camera=\(cameraID, privacy: .public) shot=\(benchmarkShotID, privacy: .public) viewport=\(Int(bounds.width), privacy: .public)x\(Int(bounds.height), privacy: .public) interface=\(interface, privacy: .public)")
#endif
    }

    private func buildDeveloperPlayback() -> TrajectoryPlayback? {
        guard benchmarkMode else {
            return try? RangeDemoPlaybackBuilder.build(target: selectedTarget, manifest: sceneManifest)
        }
        let isDrive = benchmarkShotID == "drive"
        let club = environment.activeClubs.first(where: { isDrive ? $0.displayName.localizedCaseInsensitiveContains("Driver") : $0.displayName.localizedCaseInsensitiveContains("Pitching Wedge") })
            ?? ClubCatalog.defaults.first(where: { isDrive ? $0.displayName.localizedCaseInsensitiveContains("Driver") : $0.displayName.localizedCaseInsensitiveContains("Pitching Wedge") })
            ?? ClubCatalog.defaults[0]
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: isDrive ? 155 : 45,
                                                 verticalLaunchDegrees: isDrive ? 17 : 33,
                                                 horizontalLaunchDegrees: nil,
                                                 spinRPM: isDrive ? 2800 : 5500,
                                                 spinConfidence: 1,
                                                 spinAxisDegrees: 0,
                                                 club: club)
        do {
            let aim = try RangeAimSolution(teeOriginMeters: sceneManifest.teeComplex.launchOriginMeters,
                                           flagPositionMeters: sceneID == .flatPractice
                                               ? TerrainPoint2D(selectedTarget.flagPositionMeters.x, sceneManifest.teeComplex.launchOriginMeters.y)
                                               : selectedTarget.flagPositionMeters)
            let analysis: TrajectoryAnalysis
            if let terrain = sceneManifest.terrainContract, sceneManifest.physicsMode == .heightAwareV2 {
                analysis = try TrajectoryEngine().calculate(launch: launch,
                                                            environment: .standard,
                                                            terrain: terrain,
                                                            aim: aim,
                                                            launchPositionMeters: sceneManifest.teeComplex.launchOriginMeters,
                                                            calculatedAt: Date(timeIntervalSince1970: 0))
            } else {
                analysis = try TrajectoryEngine().calculate(launch: launch,
                                                            environment: .standard,
                                                            landingSurface: .fairway,
                                                            calculatedAt: Date(timeIntervalSince1970: 0))
            }
            return try TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        } catch {
#if DEBUG
            northeastBenchmarkLogger.error("OPS_NORTHEAST_BENCH case=\(benchmarkCaseID, privacy: .public) phase=build_failed error=\(String(describing: error), privacy: .public)")
#endif
            return nil
        }
    }


    private var rangeTransportTitle: String {
        if developerPlayback != nil { return "Test Shot" }
        if model.mockMode { return "Simulation" }
        if !model.connected, environment.presentation == .connecting { return "Connecting" }
        return model.connected ? "Connected" : "Offline"
    }

    private var rangeTransportIcon: String {
        if developerPlayback != nil { return "play.circle.fill" }
        return model.mockMode ? "play.circle.fill" : "antenna.radiowaves.left.and.right"
    }

    private var rangeTransportOverride: OPSLaunchTransportOverride? {
        guard developerPlayback != nil else { return nil }
        return OPSLaunchTransportOverride(title: rangeTransportTitle, icon: rangeTransportIcon)
    }

    private var rangeHeaderStatusPolicy: RangeHeaderStatusPolicy {
        RangeHeaderStatusPolicy.resolve(presentation: environment.presentation,
                                        connected: model.connected,
                                        mockMode: model.mockMode,
                                        scanning: model.scanning,
                                        scanPending: model.scanPending)
    }
}

/// Chooses the largest shared Launch capsule style whose measured group fits
/// the Range header's real center width. The `.range` font context uses fixed
/// UIKit point sizes, so AX preferred-font traits cannot inflate reservations
/// beyond the visible SwiftUI labels in this bounded landscape shell.
private struct RangeAdaptiveSessionCapsules: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let presentation: RangePresentationState
    let availableWidth: CGFloat
    let transportOverride: OPSLaunchTransportOverride?
    let onDevice: () -> Void
    let onOpenControls: () -> Void
    let onOpenClubMenu: () -> Void
    let rangeClubMenuPresented: Binding<Bool>
    let rangeClubMenuMaxHeight: CGFloat
    let replayEnabled: Bool
    let onReplay: () -> Void
    let showReplay: Bool
    let rangeStatusMode: RangeHeaderStatusAction
    let onRangeStatusAction: () -> Void
    let rangeClubTitle: String

    private var style: LaunchHeaderStyle {
        let candidates = [
            LaunchHeaderStyle(textStyle: .body, dense: false, fontContext: .range),
            LaunchHeaderStyle(textStyle: .footnote, dense: true, fontContext: .range),
            LaunchHeaderStyle(textStyle: .caption, dense: true, fontContext: .range),
            LaunchHeaderStyle(textStyle: .caption2, dense: true, fontContext: .range)
        ]
        return candidates.first(where: { requiredWidth(for: $0) <= availableWidth }) ?? candidates.last!
    }

    private func naturalRangeCapsuleWidth(for style: LaunchHeaderStyle) -> CGFloat {
        let transport = style.transportContentWidth + style.transportHorizontalPadding * 2
        let club = style.rangeClubWidth(for: rangeClubTitle)
        let status = style.rangeStatusContentWidth + style.statusHorizontalPadding * 2
        let measured = CGFloat(RangeHeaderWidthPolicy.sharedCapsuleWidth(transport: Double(transport),
                                                                          club: Double(club),
                                                                          status: Double(status)))
        // Keep the equalized row compact in standard landscape. Longer
        // workflow labels remain available through AX and tighten visually
        // inside this bounded capsule when needed.
        let ceiling: CGFloat = style.dense ? 120 : 128
        return min(measured, ceiling)
    }

    private func requiredWidth(for style: LaunchHeaderStyle) -> CGFloat {
        let shared = naturalRangeCapsuleWidth(for: style)
        let replay = showReplay ? 44.0 : 0.0
        return CGFloat(RangeHeaderWidthPolicy.sharedCapsuleRowWidth(transport: Double(shared),
                                                                     club: Double(shared),
                                                                     status: Double(shared),
                                                                     replay: replay,
                                                                     rowSpacing: Double(style.rowSpacing),
                                                                     includeReplay: showReplay))
    }

    private var rangeCapsuleWidth: CGFloat {
        let itemCount = showReplay ? 4.0 : 3.0
        let replay = showReplay ? 44.0 : 0.0
        let gaps = Double(style.rowSpacing) * (itemCount - 1)
        let widthBudget = max(0, Double(availableWidth) - replay - gaps)
        let cappedWidth = widthBudget / 3.0
        return min(naturalRangeCapsuleWidth(for: style), CGFloat(cappedWidth))
    }

    var body: some View {
        OPSLaunchSessionCapsules(model: model,
                                 environment: environment,
                                 presentation: presentation,
                                 style: style,
                                 middleMode: .controlsButton,
                                 onDevice: onDevice,
                                 onOpenControls: onOpenControls,
                                 onOpenClubMenu: onOpenClubMenu,
                                 rangeClubMenuPresented: rangeClubMenuPresented,
                                 transportOverride: transportOverride,
                                 replayEnabled: showReplay && replayEnabled,
                                 onReplay: showReplay ? onReplay : nil,
                                 rangeClubMenuMaxHeight: rangeClubMenuMaxHeight,
                                 collapseHiddenWorkflow: true,
                                 rangeStatusMode: rangeStatusMode,
                                 onRangeStatusAction: onRangeStatusAction,
                                 rangeClubTitle: rangeClubTitle,
                                 rangeCapsuleWidth: rangeCapsuleWidth)
            .frame(maxWidth: .infinity)
    }
}

private struct RangeSceneMapView: View {
    let manifest: RangeSceneManifest
    let selectedTargetID: String
    let onSelectTarget: (String) -> Void
    @State private var zoomScale: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @GestureState private var dragTranslation: CGSize = .zero
    @State private var magnificationStart: CGFloat = 0
    @State private var cachedMapImage: UIImage?
    @State private var cachedMapManifestID: String?

    var body: some View {
        GeometryReader { proxy in
            let projection = RangeMapProjection(bounds: manifest.playableBounds,
                                                viewport: RangeMapViewport(width: Double(proxy.size.width), height: Double(proxy.size.height)),
                                                edgePadding: 0,
                                                orientation: .worldYDown)
            let currentPan = clampedPan(CGSize(width: panOffset.width + dragTranslation.width,
                                                height: panOffset.height + dragTranslation.height),
                                        projection: projection,
                                        zoom: zoomScale)
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(red: 0.07, green: 0.12, blue: 0.09))
                if projection.isValid {
                    mapSurface(projection: projection, pan: currentPan)
                    if let tee = projection.project(TerrainPoint2D(manifest.teeComplex.launchOriginMeters.x, manifest.teeComplex.launchOriginMeters.y)) {
                        let point = transformed(tee, projection: projection, pan: currentPan)
                        Circle().fill(OPSTheme.accent).frame(width: 10, height: 10).position(x: point.x, y: point.y)
                        Text("TEE")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .position(x: point.x + 18, y: point.y)
                    }
                    ForEach(manifest.targets, id: \.id) { target in
                        if let marker = projection.project(target.flagPositionMeters) {
                            let point = transformed(marker, projection: projection, pan: currentPan)
                            ZStack {
                                Circle()
                                    .fill(target.id == selectedTargetID ? OPSTheme.accent.opacity(0.24) : Color.black.opacity(0.35))
                                    .overlay(Circle().stroke(target.id == selectedTargetID ? OPSTheme.accent : .white.opacity(0.45), lineWidth: target.id == selectedTargetID ? 2 : 1))
                                Image(systemName: "flag.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(targetFlagColor(target.flagColor))
                            }
                            .frame(width: 44, height: 44)
                            // Pointer activation belongs exclusively to the
                            // map's nearest-marker gesture below. Keep the
                            // marker visual-only before binding its exact
                            // accessibility action and positioning it.
                            .allowsHitTesting(false)
                            .accessibilityRepresentation {
                                Button {
                                    onSelectTarget(target.id)
                                } label: {
                                    Text("Target \(target.nominalDistanceYards) yards")
                                }
                                .accessibilityValue(target.id == selectedTargetID ? "Selected" : "Available")
                                .accessibilityAddTraits(target.id == selectedTargetID ? .isSelected : [])
                            }
                            // Position last so the accessibility container
                            // retains the marker's 44-point local bounds.
                            .position(x: point.x, y: point.y)
                            Text("\(target.nominalDistanceYards)")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: Capsule())
                                .position(x: point.x, y: point.y + 25)
                                .allowsHitTesting(false)
                        }
                    }
                } else {
                    VStack(spacing: 5) {
                        Image(systemName: "map")
                        Text("Map unavailable")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Range map unavailable")
                }
            }
            .overlay(alignment: .topLeading) {
                Text("TARGET MAP")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    mapButton("minus.magnifyingglass", label: "Zoom out") {
                        setZoom(zoomScale - 0.25, projection: projection)
                    }
                    mapButton("arrow.up.left.and.arrow.down.right", label: "Fit map") {
                        zoomScale = 1
                        panOffset = .zero
                    }
                    mapButton("plus.magnifyingglass", label: "Zoom in") {
                        setZoom(zoomScale + 0.25, projection: projection)
                    }
                }
                .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
            .simultaneousGesture(MagnificationGesture()
                .onChanged { value in
                    if magnificationStart == 0 { magnificationStart = zoomScale }
                    setZoom(magnificationStart * value, projection: projection)
                }
                .onEnded { _ in
                    magnificationStart = 0
                    panOffset = clampedPan(panOffset, projection: projection, zoom: zoomScale)
                })
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($dragTranslation) { value, state, _ in state = value.translation }
                .onEnded { value in
                    panOffset = clampedPan(CGSize(width: panOffset.width + value.translation.width,
                                                   height: panOffset.height + value.translation.height),
                                           projection: projection,
                                           zoom: zoomScale)
                })
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                let mapPoint = inverseTransformed(value.location, projection: projection, pan: currentPan)
                guard let target = projection.nearestTarget(at: RangeMapPoint(x: mapPoint.x, y: mapPoint.y), targets: manifest.targets) else { return }
                onSelectTarget(target.id)
            })
        }
        .accessibilityElement(children: .contain)
        .onAppear { loadMapImageIfNeeded() }
        .onChange(of: manifest.id) { _, _ in loadMapImageIfNeeded() }
    }

    @ViewBuilder
    private func mapSurface(projection: RangeMapProjection, pan: CGSize) -> some View {
        ZStack {
            if let image = mapImage {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: projection.contentSize.width,
                           height: projection.contentSize.height)
                    .position(x: projection.contentRectOrigin.x + projection.contentSize.width / 2,
                              y: projection.contentRectOrigin.y + projection.contentSize.height / 2)
            } else {
                ForEach(projection.regions(for: manifest), id: \.id) { region in
                    RangeMapPolygonShape(points: region.points)
                        .fill(rangeSurfaceColor(region.surface))
                        .overlay(RangeMapPolygonShape(points: region.points).stroke(.white.opacity(0.12), lineWidth: 0.5))
                }
                let deck = projection.polygon(for: .rectangle(minimum: manifest.teeComplex.deckBounds.minimum,
                                                                maximum: manifest.teeComplex.deckBounds.maximum))
                if deck.count >= 3 {
                    RangeMapPolygonShape(points: deck)
                        .fill(Color.brown.opacity(0.42))
                        .overlay(RangeMapPolygonShape(points: deck).stroke(Color.white.opacity(0.18), lineWidth: 1))
                }
            }
        }
        .scaleEffect(zoomScale, anchor: .center)
        .offset(pan)
    }

    private var mapImage: UIImage? {
        guard cachedMapManifestID == manifest.id else { return nil }
        return cachedMapImage
    }

    private func loadMapImageIfNeeded() {
        guard cachedMapManifestID != manifest.id else { return }
        let filename: String
        switch manifest.id {
        case "ops.northeast.target.v1": filename = "TargetRange-map"
        case "ops.northeast.challenge.v1": filename = "ChallengeRange-map"
        default: filename = "FlatPractice-map"
        }
        guard let url = Bundle.main.url(forResource: filename,
                                        withExtension: "jpg",
                                        subdirectory: NortheastRangeAssetContract.relativeDirectory) else {
            cachedMapImage = nil
            cachedMapManifestID = manifest.id
            return
        }
        cachedMapImage = UIImage(contentsOfFile: url.path)
        cachedMapManifestID = manifest.id
    }

    private func transformed(_ point: RangeMapPoint,
                             projection: RangeMapProjection,
                             pan: CGSize) -> CGPoint {
        let center = CGPoint(x: projection.viewport.width / 2,
                             y: projection.viewport.height / 2)
        return CGPoint(x: center.x + (point.x - center.x) * zoomScale + pan.width,
                       y: center.y + (point.y - center.y) * zoomScale + pan.height)
    }

    private func inverseTransformed(_ point: CGPoint,
                                    projection: RangeMapProjection,
                                    pan: CGSize) -> CGPoint {
        let center = CGPoint(x: projection.viewport.width / 2,
                             y: projection.viewport.height / 2)
        return CGPoint(x: center.x + (point.x - center.x - pan.width) / max(zoomScale, 1),
                       y: center.y + (point.y - center.y - pan.height) / max(zoomScale, 1))
    }

    private func clampedPan(_ proposed: CGSize,
                            projection: RangeMapProjection,
                            zoom: CGFloat) -> CGSize {
        let horizontalLimit = max(0, (projection.contentSize.width * Double(zoom) - projection.viewport.width) / 2)
        let verticalLimit = max(0, (projection.contentSize.height * Double(zoom) - projection.viewport.height) / 2)
        return CGSize(width: min(max(proposed.width, -horizontalLimit), horizontalLimit),
                      height: min(max(proposed.height, -verticalLimit), verticalLimit))
    }

    private func setZoom(_ proposed: CGFloat, projection: RangeMapProjection) {
        zoomScale = min(max(proposed, 1), 3)
        panOffset = clampedPan(panOffset, projection: projection, zoom: zoomScale)
    }

    private func mapButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }

    private func rangeSurfaceColor(_ surface: GroundSurfaceKind) -> Color {
        switch surface {
        case .rough: return Color(red: 0.16, green: 0.25, blue: 0.15)
        case .fairway: return Color(red: 0.20, green: 0.39, blue: 0.20)
        case .fringe: return Color(red: 0.28, green: 0.48, blue: 0.23)
        case .green: return Color(red: 0.38, green: 0.62, blue: 0.29)
        case .sand: return Color(red: 0.64, green: 0.52, blue: 0.29)
        case .water: return Color(red: 0.10, green: 0.35, blue: 0.62)
        }
    }

    private func targetFlagColor(_ color: RangeFlagColor) -> Color {
        switch color {
        case .red: return .red
        case .white: return .white
        case .blue: return .blue
        case .yellow: return .yellow
        case .gold: return .orange
        }
    }
}

private struct RangeMapPolygonShape: Shape {
    let points: [RangeMapPoint]

    func path(in rect: CGRect) -> Path {
        guard let first = points.first else { return Path() }
        var path = Path()
        path.move(to: CGPoint(x: first.x, y: first.y))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x, y: point.y))
        }
        path.closeSubpath()
        return path
    }
}

private struct RangeHUDMetricView: View {
    let readout: RangeHUDReadout
    let numberSize: CGFloat
    let prominent: Bool
    var developerMode = false
    var compactUnitCaption = false
    var compactHeight = false
    var ultraShortHeight = false
    var inlineStateBadge = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var labelPointSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var unitPointSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption2) private var statePointSize: CGFloat = 11

    private var boundedNumberSize: CGFloat {
        guard !compactHeight else { return numberSize }
        let multiplier: CGFloat = dynamicTypeSize.isAccessibilitySize ? 1.16 : 1
        return min(numberSize * multiplier, numberSize == 56 ? 64 : 38)
    }

    private var boundedLabelSize: CGFloat { compactHeight ? 12 : min(labelPointSize, 15) }
    private var boundedUnitSize: CGFloat { compactHeight ? 12 : min(unitPointSize, 15) }
    private var boundedStateSize: CGFloat { compactHeight ? 11 : min(statePointSize, 14) }
    private var stateLabel: String? {
        switch readout.state {
        // Compact device-I/Q has no measured vertical angle. Its frozen
        // club/speed prior must remain visibly Estimated in the HUD.
        case .estimated: return "Estimated"
        case .invalid: return "Invalid"
        case .measured: return developerMode ? "Measured" : nil
        case .absent: return nil
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: ultraShortHeight ? 4 : 7) {
            VStack(alignment: .leading, spacing: ultraShortHeight ? 0 : 2) {
                if compactUnitCaption {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(readout.metric.shortTitle)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .layoutPriority(0)
                        Text(readout.metric.displayUnit)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                        if ultraShortHeight && inlineStateBadge, let stateLabel {
                            compactStateBadge(stateLabel)
                        }
                    }
                    .font(.system(size: boundedLabelSize, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(readout.metric.shortTitle)
                            .font(.system(size: boundedLabelSize, weight: .semibold))
                            .tracking(0.3)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if ultraShortHeight && inlineStateBadge, let stateLabel {
                            compactStateBadge(stateLabel)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(readout.valueText)
                    .foregroundStyle(.white)
                        .font(.system(size: boundedNumberSize,
                                      weight: .bold,
                                      design: readout.metric == .carry || readout.metric == .total ? .rounded : .default))
                        .monospacedDigit()
                        .minimumScaleFactor(0.72)
                        .lineLimit(1)
                    if !compactUnitCaption {
                        Text(readout.metric.displayUnit)
                            .font(.system(size: boundedUnitSize, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.68))
                    }
                }
                if (!ultraShortHeight || !inlineStateBadge), let stateLabel {
                    Text(stateLabel)
                        .font(.system(size: boundedStateSize, weight: .semibold))
                        .foregroundStyle(readout.state == .invalid ? .red : OPSTheme.accent)
                        .lineLimit(1)
                }
            }
            RangeConfidenceBubbles(confidence: readout.confidence)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readout.title)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        var parts = ["\(readout.valueText) \(readout.metric.spokenUnit)"]
        if let stateLabel { parts.append(stateLabel) }
        if readout.state == .absent { parts.append("Unavailable") }
        parts.append(ConfidenceDots.filled(for: readout.confidence).map { "confidence \($0) of 3" } ?? "confidence unavailable")
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func compactStateBadge(_ label: String) -> some View {
        // The full state remains in the accessibility value.  The compact
        // badge keeps a visible provenance cue beside the caption without
        // allocating a third vertical line in a 320-point landscape window.
        Text(label == "Estimated" ? "Est." : label)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(readout.state == .invalid ? .red : OPSTheme.accent)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(2)
    }
}

private struct RangeConfidenceBubbles: View {
    let confidence: Float?
    var body: some View {
        let filled = ConfidenceDots.filled(for: confidence)
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .strokeBorder(filled == nil ? Color.red : (index < (filled ?? 0) ? OPSTheme.ready : Color.white.opacity(0.45)), lineWidth: 1.5)
                    .background(Circle().fill(filled != nil && index < (filled ?? 0) ? OPSTheme.ready : .clear))
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}
