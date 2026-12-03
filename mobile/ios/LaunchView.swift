// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit
import Combine
import RealityKit
import os
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

struct LaunchView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let showDevice: () -> Void
    @State private var rangeViewOpen = false
    @State private var rangePresentationMode: Native29RangePresentationMode = .production
    #if DEBUG
    @State private var demoRangeStarted = false
    #endif

    init(model: BLEViewModel, environment: AppEnvironment, showDevice: @escaping () -> Void = {}) {
        self.model = model; self.environment = environment; self.showDevice = showDevice
    }

    private var presentation: RangePresentationState { environment.presentation }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                    Section { currentContent } header: { LaunchHeaderView(model: model, environment: environment, presentation: presentation, showDevice: showDevice) }
                }.padding(.horizontal).padding(.bottom, 24)
            }
            .background(OPSTheme.background)
            .navigationTitle("Launch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    OPSLaunchWordmarkView(width: 160, height: 22)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    productionRangeButton
                }
            }
            .background {
                RangePresentationHost(isPresented: $rangeViewOpen,
                                      model: model,
                                      environment: environment,
                                      showDevice: showDevice,
                                      mode: rangePresentationMode)
                    .frame(width: 0, height: 0)
            }
            #if DEBUG
            .onAppear {
                guard (CommandLine.arguments.contains("--opslaunch-demo-range") ||
                        CommandLine.arguments.contains("--opslaunch-demo-range-picker") ||
                        CommandLine.arguments.contains("--opslaunch-northeast-benchmark") ||
                        CommandLine.arguments.contains("--opslaunch-northeast-picker-benchmark")),
                      !demoRangeStarted else { return }
                demoRangeStarted = true
                // Let the navigation stack settle before presenting the range shell.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { rangeViewOpen = true }
            }
            #endif
        }
    }

    private var productionRangeButton: some View {
        Button { openRange() } label: {
            rangeToolbarIcon
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Open full-screen Range View")
    }

    private var rangeToolbarIcon: some View {
        Image(systemName: "iphone.gen3.landscape")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.primary, .clear)
    }

    private func openRange() {
        guard !rangeViewOpen else { return }
        rangePresentationMode = .production
        rangeViewOpen = true
        environment.haptics.lightImpact()
    }

    @ViewBuilder private var currentContent: some View {
        if model.rawHolding {
            SectionCard("Saving raw diagnostics", systemImage: "hourglass") {
                Text("Wait before the next shot while diagnostics transfer.")
                ProgressView(value: model.rawProgress)
            }
        }
        if !environment.unsavedShots.isEmpty {
            SectionCard("Shot not saved yet", systemImage: "externaldrive.badge.exclamationmark") {
                Text("The accepted measurements remain unchanged and will keep their club assignment when saved.")
                    .font(.subheadline)
                Button("Retry save") { environment.retryUnsavedShots() }.buttonStyle(.borderedProminent)
            }
        }
        if case .attention(let message, _) = presentation {
            SectionCard("Attention", systemImage: "exclamationmark.triangle.fill") {
                Text(message).font(.headline)
                Text(model.mockMode
                     ? "Recover the simulated connection."
                     : "If reconnecting doesn’t work, restart the radar, then connect again.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if model.mockMode {
                    Button("Recover connection") { model.recoverFromAttention() }.buttonStyle(.borderedProminent)
                } else {
                    HStack(spacing: 10) {
                        if model.canIssue(.getLatestShot) {
                            Button("Resync latest shot") { model.recoverFromAttention() }
                                .buttonStyle(.borderedProminent)
                        }
                        Button("Reconnect") { model.reconnectFromAttention() }
                            .buttonStyle(.bordered)
                    }
                }
            }
        } else if model.isConfirmingNotifications {
            SectionCard("Connecting", systemImage: "antenna.radiowaves.left.and.right") {
                ProgressView()
                Text(model.notificationConfirmationDetail).font(.subheadline)
            }
        } else if !model.connected && !model.mockMode {
            SectionCard("Ready when you are", systemImage: "antenna.radiowaves.left.and.right") {
                VStack(spacing: 12) {
                    if model.scanning {
                        ProgressView()
                            .controlSize(.regular)
                            .accessibilityLabel("Searching for OPSLaunch")
                        Text("Searching…")
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                        Button("Stop Search") { model.toggleScan() }
                            .buttonStyle(.bordered)
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("Connect OPSLaunch to begin")
                            .font(.title3.weight(.semibold))
                        Button("Scan for OPSLaunch") { model.toggleScan() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
        }

        if !(presentation == .disconnected && model.latestShot == nil) {
            // A pending capture owns the result surface. Never let the last
            // accepted card leak through while Processing or speed preview is
            // in flight, even if the firmware reports READY early. Attention
            // is also a result boundary: the prior shot remains durable in
            // Shots, but must not look like the current recovery result.
            let isAttention = if case .attention = presentation { true } else { false }
            let pendingResult = environment.hasPendingShotResult ||
                presentation == .processing || model.speedPreview != nil
            let hidesCurrentResult = pendingResult || isAttention
            let visibleShot = hidesCurrentResult ? nil : model.latestShot
            let visibleTransport = model.mockMode ? ShotTransport.simulated : .live
            CurrentShotMetricsView(shot: hidesCurrentResult ? nil : model.latestShot,
                                   speedPreview: isAttention ? nil : model.speedPreview,
                                   derivedMetrics: visibleShot.map {
                                       environment.derivedMetrics(
                                           for: $0, deviceID: model.deviceIdentifier,
                                           transport: visibleTransport)
                                   } ?? [:],
                                   pendingStatus: visibleShot.map {
                                       environment.isAwaitingAnalysis(for: $0,
                                                                      deviceID: model.deviceIdentifier,
                                                                      transport: visibleTransport)
                                   } == true ? "Flight analysis pending" : nil,
                                   developerMode: environment.developerMode,
                                   isProcessing: pendingResult && !isAttention,
                                   emptyTitle: emptyShotTitle, emptyDescription: emptyShotDescription)
        }
        if environment.developerMode {
            DisclosureGroup("Developer range controls") {
                HStack {
                    Button("Force Arm") { model.issue(.arm) }
                        .disabled(!model.canIssue(.arm))
                    Button("Re-arm") { model.issue(.rearm) }
                        .disabled(!model.canIssue(.rearm))
                    Button("Resync latest shot") { model.issue(.getLatestShot) }
                        .disabled(!model.canIssue(.getLatestShot))
                }.buttonStyle(.bordered)
                if let commandReplyStatus = model.commandReplyStatus {
                    Text(commandReplyStatus)
                        .font(.caption)
                        .foregroundStyle(commandReplyStatus.contains("failed") ||
                                         commandReplyStatus.contains("unavailable") ||
                                         commandReplyStatus.contains("cancelled")
                                         ? .red : .secondary)
                }
                OPSLaunchToggle(title: "Simulation",
                                isOn: Binding(get: { model.mockMode }, set: { model.setMockMode($0) }),
                                haptics: environment.haptics)
                if model.mockMode {
                    Picker("Scenario", selection: Binding(get: { model.simulationScenario }, set: { model.selectSimulationScenario($0) })) {
                        ForEach(SimulationScenario.allCases) { scenario in Text(scenario.title).tag(scenario) }
                    }
                    Text("Replay uses the validated inbound event path; no simulated live shot is shown outside this transport.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Replay selected event") { model.replayNextEvent() }.buttonStyle(.bordered)
                    Text(model.status)
                        .font(.caption)
                        .foregroundStyle(model.status.contains("error") ||
                                         model.status.contains("first") ? .red : .secondary)
                }
            }.padding(.top, 4)
        }
    }

    private var emptyShotTitle: String {
        switch presentation { case .disconnected: return "Connect OPSLaunch to begin"; case .connecting: return "Preparing OPSLaunch…"; case .processing: return "Waiting for your first result"; case .attention: return "Shot needs attention"; case .ready: return "Ready for your next shot"; case .simulation: return "Simulation ready" }
    }
    private var emptyShotDescription: String {
        switch presentation { case .disconnected: return "Connect your launch monitor to start a range session."; case .connecting: return "Waiting for the radar to confirm it is ready."; case .processing: return "Your accepted metrics will appear here when this shot is complete."; case .attention: return "Follow the recovery guidance above."; case .ready: return "Your accepted metrics will appear here after capture."; case .simulation: return "Choose a deterministic scenario in Developer Mode." }
    }
}

/// Presents Range from a hosting controller that participates in the app's
/// orientation policy. SwiftUI's default modal host can advertise portrait on
/// some iOS releases even after the scene mask changes, which leaves the
/// content rotated inside a portrait window. This presenter keeps the
/// production flow SwiftUI while giving UIKit an honest supported mask.
struct RangePresentationHost: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let model: BLEViewModel
    let environment: AppEnvironment
    let showDevice: () -> Void
    let mode: Native29RangePresentationMode

    init(isPresented: Binding<Bool>, model: BLEViewModel, environment: AppEnvironment,
         showDevice: @escaping () -> Void, mode: Native29RangePresentationMode = .production) {
        _isPresented = isPresented
        self.model = model
        self.environment = environment
        self.showDevice = showDevice
        self.mode = mode
    }

    func makeUIViewController(context: Context) -> RangePresenterViewController {
        RangePresenterViewController()
    }

    func updateUIViewController(_ controller: RangePresenterViewController, context: Context) {
        let presentationBinding = _isPresented
        controller.update(isPresented: isPresented, model: model, environment: environment, showDevice: showDevice, mode: mode) {
            presentationBinding.wrappedValue = false
        }
    }
}

/// Geometry validation is CPU-only and cheap compared with mounting the
/// authored USDZ. Keep the result warm while the chooser is visible so the
/// selected card can enter the normal scene store without doing a second
/// decode on the main actor. The cache never retains RealityKit entities or
/// textures.
private actor RangeScenePreloadCache {
    static let shared = RangeScenePreloadCache()
    private var manifests: [NortheastRangeSceneID: RangeSceneManifest] = [:]

    func preload(_ scene: NortheastRangeSceneID) -> RangeSceneManifest? {
        if let cached = manifests[scene] { return cached }
        let manifest = try? NortheastRangeSceneLoader.manifest(for: scene)
        if let manifest { manifests[scene] = manifest }
        // Touch the resource lookup while the chooser is open. This avoids
        // discovering a missing paired USDZ only after a full scene mount.
        _ = NortheastRangeSceneLoader.portableAssetURL(for: scene)
        return manifest
    }
}

/// Picker-only benchmark switches. The parser is deliberately bounded so a
/// malformed launch argument cannot create an unbounded sleep or select an
/// unrelated scene. The legacy direct benchmark remains supported separately.
#if DEBUG
struct RangePickerBenchmarkConfiguration: Equatable {
    let enabled: Bool
    let scene: NortheastRangeSceneID
    let waitSeconds: Double
    let preloadEnabled: Bool
    let loadOnly: Bool

    static let current: RangePickerBenchmarkConfiguration = {
        let arguments = CommandLine.arguments
        let enabled = arguments.contains("--opslaunch-northeast-picker-benchmark")
        let sceneValue = arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-scene=") })
            .map { String($0.dropFirst("--opslaunch-northeast-scene=".count)).lowercased() }
        let scene: NortheastRangeSceneID
        switch sceneValue {
        case "target": scene = .targetRange
        case "challenge": scene = .challengeRange
        default: scene = .flatPractice
        }
        let waitValue = arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-picker-wait=") })
            .flatMap { Double($0.dropFirst("--opslaunch-northeast-picker-wait=".count)) }
        let waitSeconds = min(60, max(0, waitValue ?? 5))
        let preloadValue = arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-picker-preload=") })
            .map { String($0.dropFirst("--opslaunch-northeast-picker-preload=".count)).lowercased() }
        let preloadEnabled = preloadValue != "off"
        let loadOnly = enabled && arguments.contains("--opslaunch-northeast-picker-load-only")
        return RangePickerBenchmarkConfiguration(enabled: enabled,
                                                 scene: scene,
                                                 waitSeconds: waitSeconds,
                                                 preloadEnabled: preloadEnabled,
                                                 loadOnly: loadOnly)
    }()
}

@MainActor
enum RangePickerBenchmarkInstrumentation {
    private static let logger = Logger(subsystem: "com.omnipresense",
                                       category: "northeast-picker-benchmark")
    private static var pickerVisibleUptime: TimeInterval?
    private static var pickerSelectionUptime: TimeInterval?

    static func beginPickerIfNeeded() {
        guard RangePickerBenchmarkConfiguration.current.enabled else { return }
        pickerVisibleUptime = ProcessInfo.processInfo.systemUptime
        pickerSelectionUptime = nil
        log("picker_visible")
    }

    static func log(_ phase: String, scene: NortheastRangeSceneID? = nil, detail: String? = nil) {
        guard RangePickerBenchmarkConfiguration.current.enabled else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let relative = pickerVisibleUptime.map { max(0, uptime - $0) } ?? 0
        var message = "OPS_NORTHEAST_PICKER phase=\(phase) uptime=\(uptime) relative=\(relative)"
        if phase == "selection" { pickerSelectionUptime = uptime }
        if let pickerSelectionUptime {
            // Keep this signed: on a one-slot device the selected authored
            // import is intentionally started before the tap, while a scene
            // outside the normal two-scene speculative set starts after it.
            let selectionRelative = uptime - pickerSelectionUptime
            message += " relative_to_selection=\(selectionRelative)"
        }
        if let scene { message += " scene=\(scene.rawValue)" }
        if let detail { message += " \(detail)" }
        logger.notice("\(message, privacy: .public)")
    }

    static func remainingWaitSeconds(_ targetSeconds: Double) -> Double {
        guard let pickerVisibleUptime else { return max(0, targetSeconds) }
        return max(0, targetSeconds - (ProcessInfo.processInfo.systemUptime - pickerVisibleUptime))
    }
}
#else
@MainActor
enum RangePickerBenchmarkInstrumentation {
    static func beginPickerIfNeeded() {}
    static func log(_ phase: String, scene: NortheastRangeSceneID? = nil, detail: String? = nil) {}
    static func remainingWaitSeconds(_ targetSeconds: Double) -> Double { max(0, targetSeconds) }
}
#endif

/// Owns speculative RealityKit imports for one full-screen picker session.
/// The session is intentionally not global: dismissing Range releases all
/// entities and cancelling the session prevents work from continuing after a
/// background transition or memory warning.
@MainActor
final class RangeSceneAssetPreloadSession: ObservableObject {
    enum ImportReadiness: Equatable {
        case ready
        case unavailable
        case cancelled
    }

    private final class Entry {
        let scene: NortheastRangeSceneID
        let url: URL
        let subject = PassthroughSubject<Entity, Error>()
        var subscription: AnyCancellable?
        var entity: Entity?
        var completed = false
        var cancelled = false

        init(scene: NortheastRangeSceneID, url: URL) {
            self.scene = scene
            self.url = url
        }
    }

    private var entries: [NortheastRangeSceneID: Entry] = [:]
    private let preloadEnabled: Bool
    private var notificationTokens: [NSObjectProtocol] = []
    private var started = false
    private var cancellationGeneration: UInt64 = 0

    init(preloadEnabled: Bool) {
        self.preloadEnabled = preloadEnabled
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                     object: nil,
                                                     queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.cancelAll(reason: "memory_warning") }
        })
        notificationTokens.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                     object: nil,
                                                     queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.cancelAll(reason: "background") }
        })
    }

    deinit {
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
        entries.values.forEach { $0.subscription?.cancel() }
    }

    private var canWarmTwoScenes: Bool {
        let eightGiB = 8 * 1024 * 1024 * 1024
        let thermalAllowsSpeculation = ProcessInfo.processInfo.thermalState.rawValue <= ProcessInfo.ThermalState.fair.rawValue
        return ProcessInfo.processInfo.physicalMemory >= UInt64(eightGiB) &&
            !ProcessInfo.processInfo.isLowPowerModeEnabled && thermalAllowsSpeculation
    }

    /// A third authored import is reserved for devices with a larger memory
    /// budget. Keep the existing thermal and Low Power gates shared with the
    /// two-scene policy so constrained devices remain at one scene and the
    /// ordinary >=8 GiB cohort remains at two.
    private var canWarmThreeScenes: Bool {
        let tenGiB = 10 * 1024 * 1024 * 1024
        return canWarmTwoScenes && ProcessInfo.processInfo.physicalMemory >= UInt64(tenGiB)
    }

    func start(previousScene: NortheastRangeSceneID) {
        guard !started else { return }
        started = true
        guard preloadEnabled else {
            RangePickerBenchmarkInstrumentation.log("preload_disabled")
            return
        }
        #if DEBUG
        let benchmarkRequestedScene = RangePickerBenchmarkConfiguration.current.enabled
            ? RangePickerBenchmarkConfiguration.current.scene
            : nil
        #else
        let benchmarkRequestedScene: NortheastRangeSceneID? = nil
        #endif
        let preferred: NortheastRangeSceneID = (!canWarmTwoScenes && benchmarkRequestedScene != nil)
            ? benchmarkRequestedScene!
            : (previousScene == .targetRange ? .targetRange : .flatPractice)
        var scenes = [preferred]
        if canWarmTwoScenes {
            let other: NortheastRangeSceneID = preferred == .flatPractice ? .targetRange : .flatPractice
            scenes.append(other)
            if canWarmThreeScenes { scenes.append(.challengeRange) }
        }
        for scene in scenes { prepare(scene) }
        RangePickerBenchmarkInstrumentation.log("preload_policy",
                                                detail: "cap=\(scenes.count) physical_memory=\(ProcessInfo.processInfo.physicalMemory) low_power=\(ProcessInfo.processInfo.isLowPowerModeEnabled)")
    }

    private func prepare(_ scene: NortheastRangeSceneID) {
        guard entries[scene] == nil else { return }
        guard let url = NortheastRangeSceneLoader.portableAssetURL(for: scene) else {
            RangePickerBenchmarkInstrumentation.log("preload_miss", scene: scene, detail: "reason=missing_url")
            return
        }
        let entry = Entry(scene: scene, url: url)
        entries[scene] = entry
        RangePickerBenchmarkInstrumentation.log("preload_start", scene: scene)
        entry.subscription = Entity.loadAsync(contentsOf: url)
            .receive(on: RunLoop.main)
            .sink(receiveCompletion: { [weak self, weak entry] completion in
                guard let self, let entry else { return }
                if case .failure = completion {
                    entry.subject.send(completion: completion)
                    if self.entries[scene] === entry { self.entries.removeValue(forKey: scene) }
                    RangePickerBenchmarkInstrumentation.log("preload_failed", scene: scene)
                }
            }, receiveValue: { [weak self, weak entry] entity in
                guard let self, let entry else { return }
                guard self.entries[scene] == nil || self.entries[scene] === entry else { return }
                entry.entity = entity
                entry.completed = true
                entry.subject.send(entity)
                entry.subject.send(completion: .finished)
                entry.subscription = nil
                RangePickerBenchmarkInstrumentation.log("preload_ready", scene: scene)
            })
    }

    /// Starts only the selected authored import when speculation did not
    /// include it (for example on a one-item memory budget or Challenge).
    /// Preload-off remains a direct renderer/cold-load diagnostic route.
    func prepareIfNeeded(_ scene: NortheastRangeSceneID) {
        guard preloadEnabled else { return }
        prepare(scene)
    }

    func cancellationToken() -> UInt64 { cancellationGeneration }

    func wasCancelled(since token: UInt64) -> Bool {
        cancellationGeneration != token
    }

    /// Waits for an entry without consuming it. The renderer later calls
    /// `publisher(for:url:)` and receives the same ready entity exactly once.
    /// A completion caused by a background/memory cancellation is kept
    /// distinct from a genuine load failure so the picker can remain usable.
    func waitForReadiness(for scene: NortheastRangeSceneID, url: URL) async -> ImportReadiness {
        guard let entry = entries[scene], entry.url == url else {
            RangePickerBenchmarkInstrumentation.log("preload_miss", scene: scene, detail: "reason=identity")
            return .unavailable
        }
        if entry.completed {
            return entry.entity == nil ? .unavailable : .ready
        }
        guard !Task.isCancelled else { return .cancelled }

        final class Waiter {
            var continuation: CheckedContinuation<ImportReadiness, Never>?
            var subscription: AnyCancellable?
            var pendingResult: ImportReadiness?
            var resolved = false

            /// Installs the continuation unless cancellation already won the
            /// setup race. In that case, resume it immediately and tell the
            /// caller not to attach a Combine observer.
            func install(_ continuation: CheckedContinuation<ImportReadiness, Never>) -> Bool {
                if let pendingResult {
                    self.pendingResult = nil
                    resolved = true
                    continuation.resume(returning: pendingResult)
                    return false
                }
                guard !resolved else { return false }
                self.continuation = continuation
                return true
            }

            func resolve(_ result: ImportReadiness) {
                guard !resolved else { return }
                resolved = true
                subscription?.cancel()
                subscription = nil
                guard let continuation else {
                    pendingResult = result
                    return
                }
                self.continuation = nil
                continuation.resume(returning: result)
            }
        }

        let waiter = Waiter()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (continuation: CheckedContinuation<ImportReadiness, Never>) in
                guard waiter.install(continuation) else { return }
                waiter.subscription = entry.subject.sink(
                    receiveCompletion: { [weak waiter, weak entry] _ in
                        waiter?.resolve(entry?.cancelled == true ? .cancelled : .unavailable)
                    },
                    receiveValue: { [weak waiter] _ in
                        waiter?.resolve(.ready)
                    })
                if Task.isCancelled { waiter.resolve(.cancelled) }
            }
        }, onCancel: {
            Task { @MainActor [weak waiter] in waiter?.resolve(.cancelled) }
        })
    }

    /// Returns the exact in-flight/finished request for the selected URL and
    /// marks it consumed. A nil return means the normal cold renderer path
    /// should load the URL itself (failed, mismatched, or not preloaded).
    func publisher(for scene: NortheastRangeSceneID, url: URL) -> AnyPublisher<Entity, Error>? {
        guard let entry = entries[scene], entry.url == url else {
            RangePickerBenchmarkInstrumentation.log("preload_miss", scene: scene, detail: "reason=identity")
            return nil
        }
        entries.removeValue(forKey: scene)
        RangePickerBenchmarkInstrumentation.log("preload_consumed", scene: scene,
                                                detail: entry.completed ? "state=ready" : "state=in_flight")
        let publisher: AnyPublisher<Entity, Error>
        if let entity = entry.entity {
            publisher = Just(entity).setFailureType(to: Error.self).eraseToAnyPublisher()
        } else {
            publisher = entry.subject.eraseToAnyPublisher()
        }
        return publisher.handleEvents(receiveCompletion: { [entry] _ in
            entry.subscription = nil
        }, receiveCancel: { [entry] in
            entry.subscription?.cancel()
            entry.subscription = nil
        }).eraseToAnyPublisher()
    }

    func cancelAll(reason: String) {
        cancellationGeneration &+= 1
        for entry in entries.values {
            entry.cancelled = true
            entry.subject.send(completion: .failure(CancellationError()))
            entry.subscription?.cancel()
        }
        entries.removeAll()
        RangePickerBenchmarkInstrumentation.log("preload_cancelled", detail: "reason=\(reason)")
    }

    func discard(keeping scene: NortheastRangeSceneID) {
        let discarded = Array(entries.filter { $0.key != scene })
        for (_, entry) in discarded {
            entry.cancelled = true
            entry.subject.send(completion: .failure(CancellationError()))
            entry.subscription?.cancel()
            if entries[entry.scene] === entry { entries.removeValue(forKey: entry.scene) }
        }
        if !discarded.isEmpty {
            RangePickerBenchmarkInstrumentation.log("preload_discarded", scene: scene,
                                                    detail: "count=\(discarded.count)")
        }
    }
}
struct RangeSceneSessionRootView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let showDevice: () -> Void
    let presentationMode: Native29RangePresentationMode
    let sceneSessionGeneration: UInt64
    let onDismiss: (RangeDismissalDestination, UInt64) -> Void
    let onSceneChange: (Native29RangePresentationMode, UInt64) -> Void

    @State private var selectedScene: NortheastRangeSceneID?
    @State private var preloadedManifest: RangeSceneManifest?
    @State private var pendingScene: NortheastRangeSceneID?
    @StateObject private var assetPreloadSession: RangeSceneAssetPreloadSession

    init(model: BLEViewModel,
         environment: AppEnvironment,
         showDevice: @escaping () -> Void,
         presentationMode: Native29RangePresentationMode,
         sceneSessionGeneration: UInt64,
         onDismiss: @escaping (RangeDismissalDestination, UInt64) -> Void,
         onSceneChange: @escaping (Native29RangePresentationMode, UInt64) -> Void) {
        self.model = model
        self.environment = environment
        self.showDevice = showDevice
        self.presentationMode = presentationMode
        self.sceneSessionGeneration = sceneSessionGeneration
        self.onDismiss = onDismiss
        self.onSceneChange = onSceneChange
        #if DEBUG
        _assetPreloadSession = StateObject(wrappedValue: RangeSceneAssetPreloadSession(
            preloadEnabled: !RangePickerBenchmarkConfiguration.current.enabled || RangePickerBenchmarkConfiguration.current.preloadEnabled))
        #else
        _assetPreloadSession = StateObject(wrappedValue: RangeSceneAssetPreloadSession(preloadEnabled: true))
        #endif
    }

    private var usesChooser: Bool {
        guard presentationMode == .production else { return false }
        #if DEBUG
        // Benchmark/dev routes intentionally enter the renderer directly so
        // their timing and fixture lifecycle remain comparable to prior runs.
        return !(CommandLine.arguments.contains("--opslaunch-demo-range") ||
                 CommandLine.arguments.contains("--opslaunch-northeast-benchmark"))
        #else
        return true
        #endif
    }

    var body: some View {
        ZStack {
            Group {
                if usesChooser && selectedScene == nil {
                    RangeSceneChooserView(previousScene: environment.rangeSceneID,
                                          pendingScene: pendingScene,
                                          onSelect: selectScene,
                                          onDismiss: dismissChooser)
                } else {
                    RangeView(model: model,
                              environment: environment,
                              onDismiss: { destination in
                                  onDismiss(destination, sceneSessionGeneration)
                              },
                              onSceneChange: { mode in
                                  onSceneChange(mode, sceneSessionGeneration)
                              },
                              presentationMode: presentationMode,
                              preloadedManifest: preloadedManifest,
                              assetPreloadSession: assetPreloadSession,
                              initialSceneOverride: selectedScene)
                        .id(sceneSessionGeneration)
                }
            }
        }
        .task {
            guard usesChooser, selectedScene == nil else { return }
            #if DEBUG
            if RangePickerBenchmarkConfiguration.current.enabled {
                RangePickerBenchmarkInstrumentation.beginPickerIfNeeded()
            }
            #endif
            assetPreloadSession.start(previousScene: environment.rangeSceneID)
            for scene in NortheastRangeSceneID.allCases {
                guard !Task.isCancelled else { return }
                _ = await RangeScenePreloadCache.shared.preload(scene)
            }
            #if DEBUG
            guard RangePickerBenchmarkConfiguration.current.enabled else { return }
            let remainingWait = RangePickerBenchmarkInstrumentation.remainingWaitSeconds(
                RangePickerBenchmarkConfiguration.current.waitSeconds)
            try? await Task.sleep(nanoseconds: UInt64(remainingWait * 1_000_000_000))
            guard !Task.isCancelled, selectedScene == nil else { return }
            selectScene(RangePickerBenchmarkConfiguration.current.scene)
            #endif
        }
        .task(id: pendingScene) {
            guard let pendingScene else { return }
            await admitPendingScene(pendingScene)
        }
        .onDisappear {
            assetPreloadSession.cancelAll(reason: "picker_dismissed")
        }
    }

    private func selectScene(_ scene: NortheastRangeSceneID) {
        guard selectedScene == nil, pendingScene == nil else { return }
        pendingScene = scene
        assetPreloadSession.discard(keeping: scene)
        // Keep the phase marker at the actual tap. Persistence and renderer
        // admission happen only after the authored import is ready (or has
        // definitively failed and the renderer's existing recovery is needed).
        #if DEBUG
        RangePickerBenchmarkInstrumentation.log("selection", scene: scene)
        #endif
    }

    private func admitPendingScene(_ scene: NortheastRangeSceneID) async {
        guard selectedScene == nil, pendingScene == scene else { return }
        let cancellationToken = assetPreloadSession.cancellationToken()
        let manifest = await RangeScenePreloadCache.shared.preload(scene)
        guard !Task.isCancelled, selectedScene == nil, pendingScene == scene else { return }
        guard !assetPreloadSession.wasCancelled(since: cancellationToken) else {
            if !Task.isCancelled { pendingScene = nil }
            return
        }

        assetPreloadSession.prepareIfNeeded(scene)
        let readiness: RangeSceneAssetPreloadSession.ImportReadiness
        if let url = NortheastRangeSceneLoader.portableAssetURL(for: scene) {
            readiness = await assetPreloadSession.waitForReadiness(for: scene, url: url)
        } else {
            readiness = .unavailable
        }
        guard !Task.isCancelled, selectedScene == nil, pendingScene == scene else { return }
        if readiness == .cancelled || assetPreloadSession.wasCancelled(since: cancellationToken) {
            // A background/memory cancellation leaves the chooser in place so
            // the user can choose again. A disappearing view is already being
            // torn down, so avoid publishing state into that cancelled task.
            if !Task.isCancelled { pendingScene = nil }
            return
        }

        preloadedManifest = manifest
        #if DEBUG
        if !RangePickerBenchmarkConfiguration.current.enabled {
            environment.setRangeSceneID(scene)
        }
        #else
        environment.setRangeSceneID(scene)
        #endif
        selectedScene = scene
        pendingScene = nil
    }

    private func dismissChooser() {
        // Stop a pending admission before UIKit begins dismissal. This keeps
        // a late-ready import from presenting Range after Return is tapped.
        pendingScene = nil
        assetPreloadSession.cancelAll(reason: "picker_dismissed")
        onDismiss(.launch, sceneSessionGeneration)
    }
}

private struct RangeSceneChooserView: View {
    let previousScene: NortheastRangeSceneID
    let pendingScene: NortheastRangeSceneID?
    let onSelect: (NortheastRangeSceneID) -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let scenes = NortheastRangeSceneID.allCases

    var body: some View {
        GeometryReader { proxy in
            let sideInset: CGFloat = 14
            let trailingInset: CGFloat = 14
            let contentWidth = max(0, proxy.size.width - sideInset - trailingInset)
            let columnGap: CGFloat = 12
            let cardWidth = max(0, (contentWidth - columnGap * 2) / 3)
            let compactLayout = cardWidth < 145 || proxy.size.height < 300 || dynamicTypeSize.isAccessibilitySize
            let previewHeight = min(132, max(104, cardWidth * 0.54))
            ZStack {
                LinearGradient(colors: [Color(red: 0.04, green: 0.08, blue: 0.10),
                                        Color(red: 0.10, green: 0.17, blue: 0.18)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        Button {
                            onDismiss()
                        } label: {
                            Image(systemName: "iphone.gen3")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.primary, .clear)
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .opsRangeGlass(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Return to Launch")
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Choose a range")
                                .font(.system(size: 23, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 12)
                        if pendingScene != nil {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel("Preparing selected range")
                        }
                    }
                    if compactLayout {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: columnGap) {
                                ForEach(scenes, id: \.self) { scene in
                                    RangeSceneChooserCard(scene: scene,
                                                          isPrevious: scene == previousScene,
                                                          isPending: scene == pendingScene,
                                                          previewHeight: 132,
                                                          action: { onSelect(scene) })
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .disabled(pendingScene != nil)
                        }
                    } else {
                        HStack(spacing: columnGap) {
                            ForEach(scenes, id: \.self) { scene in
                                RangeSceneChooserCard(scene: scene,
                                                      isPrevious: scene == previousScene,
                                                      isPending: scene == pendingScene,
                                                      previewHeight: previewHeight,
                                                      action: { onSelect(scene) })
                                    .frame(width: cardWidth)
                            }
                        }
                        .frame(width: contentWidth, alignment: .center)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .disabled(pendingScene != nil)
                    }
                }
                .padding(.horizontal, sideInset)
                .padding(.vertical, max(12, proxy.safeAreaInsets.top))
            }
        }
        .accessibilityElement(children: .contain)
        .environment(\.colorScheme, .dark)
    }
}

private struct RangeSceneChooserCard: View {
    let scene: NortheastRangeSceneID
    let isPrevious: Bool
    let isPending: Bool
    let previewHeight: CGFloat
    let action: () -> Void
    @ScaledMetric(relativeTo: .title3) private var titleSize: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var title: String {
        scene.displayName
    }

    private var previewName: String {
        switch scene {
        case .flatPractice: return "FlatPractice-preview"
        case .targetRange: return "TargetRange-preview"
        case .challengeRange: return "ChallengeRange-preview"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: previewHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if isPrevious {
                            Text("Last used")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(OPSTheme.accent.opacity(0.88), in: Capsule())
                                .padding(8)
                        }
                    }
                HStack(alignment: .center, spacing: 8) {
                    Text(title)
                        .font(.system(size: titleSize, weight: .bold, design: .rounded))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.72)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: isPending ? "hourglass" : "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(OPSTheme.accent)
                        .frame(width: 24, height: max(24, titleSize), alignment: .center)
                }
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .opacity(isPending ? 0.72 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isPending)
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityLabel(title)
        .accessibilityValue(isPrevious ? "Last used" : "Available")
    }

    @ViewBuilder private var preview: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: previewHeight)
            .overlay {
                GeometryReader { inner in
                    Group {
                        if let url = Bundle.main.url(forResource: previewName,
                                                     withExtension: "jpg",
                                                     subdirectory: NortheastRangeAssetContract.relativeDirectory),
                           let image = UIImage(contentsOfFile: url.path) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .brightness(0.08)
                                .contrast(1.04)
                        } else {
                            LinearGradient(colors: [OPSTheme.accent.opacity(0.55), Color.black.opacity(0.45)],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing)
                                .overlay(Image(systemName: "mountain.2.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.75)))
                        }
                    }
                    .frame(width: inner.size.width, height: inner.size.height)
                    .clipped()
                }
            }
    }
}

private final class RangeHostingController: UIHostingController<RangeSceneSessionRootView> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        OPSLaunchAppDelegate.supportedOrientations
    }

    override var shouldAutorotate: Bool { true }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        .landscapeLeft
    }
}

final class RangePresenterViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private var isPresented = false
    private var model: BLEViewModel?
    private var environment: AppEnvironment?
    private var onDismiss: (() -> Void)?
    private var showDevice: (() -> Void)?
    private var mode: Native29RangePresentationMode = .production
    private var activePresentationMode: Native29RangePresentationMode?
    private weak var activeRange: RangeHostingController?
    private var activeAppearance: OPSLaunchAppearance?
    private var dismissalInFlight = false
    private var dismissalNotified = false
    private var dismissalGate = RangeDismissalGate()
    private var dismissalOrientationFailed = false
    private var portraitRestorationInFlight = false
    private var nextRangeGeneration: UInt64 = 0
    private var activeRangeGeneration: UInt64?
    private var nextSceneSessionGeneration: UInt64 = 0
    private var activeSceneSessionGeneration: UInt64?
    private var sceneSessionGuard = Native29RangeSceneSessionGuard()
    private var bindingResetPending = false
    private var developerModeSubscription: AnyCancellable?
    private weak var subscribedEnvironment: AppEnvironment?

    deinit {
        developerModeSubscription?.cancel()
    }

    func update(isPresented: Bool, model: BLEViewModel, environment: AppEnvironment,
                showDevice: @escaping () -> Void,
                mode: Native29RangePresentationMode = .production,
                onDismiss: @escaping () -> Void) {
        if !isPresented {
            // Once SwiftUI has observed the dismissal, a later `true` update
            // can represent a genuinely new presentation. Clear the stale
            // destination latch only after that false binding has arrived.
            bindingResetPending = false
            if activeRange == nil, !dismissalInFlight, !portraitRestorationInFlight {
                dismissalGate.reset()
            }
        }
        let acceptsPresentationBinding = !(isPresented && bindingResetPending)
        if acceptsPresentationBinding {
            self.isPresented = isPresented
        }
        self.model = model
        self.environment = environment
        if subscribedEnvironment !== environment {
            developerModeSubscription?.cancel()
            let observedEnvironment = environment
            subscribedEnvironment = observedEnvironment
            developerModeSubscription = observedEnvironment.$developerMode
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak observedEnvironment] _ in
                    guard let self,
                          let observedEnvironment,
                          self.subscribedEnvironment === observedEnvironment else { return }
                    DispatchQueue.main.async { [weak self, weak observedEnvironment] in
                        guard let self,
                              let observedEnvironment,
                              self.subscribedEnvironment === observedEnvironment else { return }
                        self.synchronizePresentation()
                    }
                }
        }
        self.showDevice = showDevice
        // A mode is captured for the lifetime of one full-screen Range
        // presentation. Appearance reconstruction and late SwiftUI updates
        // must not silently turn an explicit Blender route into production.
        if activeRange == nil {
            self.mode = mode
        }
        self.onDismiss = onDismiss
        DispatchQueue.main.async { [weak self] in self?.synchronizePresentation() }
    }

    private func synchronizePresentation() {
        guard let model, let environment else { return }
        // UIKit dismissal has priority over a stale parent update. During
        // modal completion and portrait restoration the active root may
        // already be nil while the SwiftUI binding remains true; defer the
        // policy pass until the one-shot dismissal callback has completed.
        guard !RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: dismissalInFlight,
            portraitRestorationInFlight: portraitRestorationInFlight,
            dismissalCompleted: dismissalGate.completed) else {
            return
        }
        if !isPresented {
            dismissActiveRange()
            return
        }
        if let activeRange, activeAppearance != environment.appearance {
            guard let generation = activeRangeGeneration else { return }
            activeRange.overrideUserInterfaceStyle = environment.appearance.uiUserInterfaceStyle
            guard let sceneGeneration = activeSceneSessionGeneration else { return }
            activeRange.rootView = makeRangeRootView(model: model,
                                                     environment: environment,
                                                     presentationMode: activePresentationMode ?? mode,
                                                     modalGeneration: generation,
                                                     sceneGeneration: sceneGeneration)
            activeAppearance = environment.appearance
        }
        guard let presentingViewController = view.window?.rootViewController else { return }
        let presented = presentingViewController.presentedViewController
        if activeRange == nil, presented == nil {
            RangeOrientationCoordinator.prepareLandscape()
            nextRangeGeneration &+= 1
            let generation = nextRangeGeneration
            activeRangeGeneration = generation
            activePresentationMode = mode
            nextSceneSessionGeneration &+= 1
            let sceneGeneration = nextSceneSessionGeneration
            activeSceneSessionGeneration = sceneGeneration
            sceneSessionGuard.begin(modalGeneration: generation,
                                    sceneGeneration: sceneGeneration,
                                    mode: mode)
            let range = RangeHostingController(rootView: makeRangeRootView(
                model: model,
                environment: environment,
                presentationMode: mode,
                modalGeneration: generation,
                sceneGeneration: sceneGeneration))
            range.overrideUserInterfaceStyle = environment.appearance.uiUserInterfaceStyle
            range.modalPresentationStyle = .fullScreen
            range.presentationController?.delegate = self
            activeRange = range
            activeAppearance = environment.appearance
            dismissalInFlight = false
            dismissalNotified = false
            dismissalGate.reset()
            dismissalOrientationFailed = false
            portraitRestorationInFlight = false
            // This reconciliation is dispatched from the representable update,
            // so publish the lifecycle edge here rather than from
            // updateUIViewController itself. Publishing from that callback
            // feeds SwiftUI's current update back into the representable.
            environment.setRangePresentationActive(true)
            presentingViewController.present(range, animated: true) {
                guard RangePresentationLifecycleGate.canStartLandscape(
                    activeGeneration: self.activeRangeGeneration,
                    candidateGeneration: generation,
                    isPresentedIntent: self.isPresented,
                    dismissalInFlight: self.dismissalInFlight,
                    portraitRestorationInFlight: self.portraitRestorationInFlight,
                    isStillPresented: range.presentingViewController != nil
                ) else { return }
                RangeOrientationCoordinator.requestLandscape { [weak self] message in
                    guard let self, self.activeRangeGeneration == generation,
                          !self.dismissalInFlight, !self.portraitRestorationInFlight else { return }
                    guard let message else { return }
                    NotificationCenter.default.post(name: .opsRangeOrientationError, object: message)
                }
            }
        }
    }

    private func makeRangeRootView(model: BLEViewModel,
                                   environment: AppEnvironment,
                                   presentationMode: Native29RangePresentationMode,
                                   modalGeneration: UInt64,
                                   sceneGeneration: UInt64) -> RangeSceneSessionRootView {
        RangeSceneSessionRootView(
            model: model,
            environment: environment,
            showDevice: showDevice ?? {},
            presentationMode: presentationMode,
            sceneSessionGeneration: sceneGeneration,
            onDismiss: { [weak self] destination, callbackSceneGeneration in
                self?.dismissRequested(destination: destination,
                                       generation: modalGeneration,
                                       sceneGeneration: callbackSceneGeneration)
            },
            onSceneChange: { [weak self] requestedMode, callbackSceneGeneration in
                self?.requestSceneChange(requestedMode,
                                         modalGeneration: modalGeneration,
                                         sceneGeneration: callbackSceneGeneration)
            })
    }

    private func dismissRequested(destination: RangeDismissalDestination,
                                  generation: UInt64,
                                  sceneGeneration: UInt64) {
        guard activeRangeGeneration == generation,
              !dismissalInFlight,
              !portraitRestorationInFlight,
              sceneSessionGuard.accepts(modalGeneration: generation,
                                        sceneGeneration: sceneGeneration) else { return }
        guard dismissalGate.request(destination) else { return }
        isPresented = false
        dismissActiveRange()
    }

    private func requestSceneChange(_ requestedMode: Native29RangePresentationMode,
                                    modalGeneration: UInt64,
                                    sceneGeneration: UInt64) {
        guard let activeRange,
              let model,
              let environment,
              activeRangeGeneration == modalGeneration,
              activeSceneSessionGeneration == sceneGeneration,
              !dismissalInFlight,
              !portraitRestorationInFlight,
              activeRange.presentingViewController != nil,
              sceneSessionGuard.accepts(modalGeneration: modalGeneration,
                                        sceneGeneration: sceneGeneration),
              requestedMode != activePresentationMode else { return }
        guard sceneSessionGuard.request(mode: requestedMode,
                                        modalGeneration: modalGeneration,
                                        sceneGeneration: sceneGeneration),
              let newSceneGeneration = sceneSessionGuard.sceneGeneration else { return }
        activeSceneSessionGeneration = newSceneGeneration
        activePresentationMode = requestedMode
        activeRange.rootView = makeRangeRootView(model: model,
                                                 environment: environment,
                                                 presentationMode: requestedMode,
                                                 modalGeneration: modalGeneration,
                                                 sceneGeneration: newSceneGeneration)
    }

    private func dismissActiveRange() {
        guard !dismissalInFlight else { return }
        guard let range = activeRange, let generation = activeRangeGeneration else {
            if !portraitRestorationInFlight { finishDismissalIfNeeded() }
            return
        }
        guard dismissalGate.requestLaunchIfNeeded() else { return }
        dismissalInFlight = true
        range.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            guard self.activeRangeGeneration == generation else { return }
            self.activeRange = nil
            self.activePresentationMode = nil
            self.activeSceneSessionGeneration = nil
            self.sceneSessionGuard.invalidate()
            self.activeAppearance = nil
            self.dismissalInFlight = false
            self.portraitRestorationInFlight = true
            RangeOrientationCoordinator.restorePortrait { [weak self] message in
                guard let self else { return }
                guard self.activeRangeGeneration == generation else { return }
                self.portraitRestorationInFlight = false
                self.dismissalOrientationFailed = message != nil
                if let message {
                    NotificationCenter.default.post(name: .opsRangeOrientationError, object: message)
                }
                self.finishDismissalIfNeeded(generation: generation)
            }
        }
    }

    private func finishDismissalIfNeeded(generation: UInt64? = nil) {
        if let generation, activeRangeGeneration != generation { return }
        guard !portraitRestorationInFlight else { return }
        guard let destination = dismissalGate.complete(portraitRestored: !dismissalOrientationFailed) else { return }
        environment?.setRangePresentationActive(false)
        activeRangeGeneration = nil
        activeSceneSessionGeneration = nil
        sceneSessionGuard.invalidate()
        bindingResetPending = true
        notifyDismissed()
        guard destination == .device, !dismissalOrientationFailed else { return }
        // The presenter is gone and the orientation coordinator has verified
        // the portrait scene before this callback is allowed to change tabs.
        showDevice?()
    }

    private func notifyDismissed() {
        guard !dismissalNotified else { return }
        dismissalNotified = true
        onDismiss?()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let generation = activeRangeGeneration else { return }
        isPresented = false
        activeRange = nil
        activePresentationMode = nil
        activeSceneSessionGeneration = nil
        sceneSessionGuard.invalidate()
        activeAppearance = nil
        dismissalInFlight = false
        _ = dismissalGate.request(.launch)
        portraitRestorationInFlight = true
        RangeOrientationCoordinator.restorePortrait { [weak self] message in
            guard let self else { return }
            guard self.activeRangeGeneration == generation else { return }
            self.portraitRestorationInFlight = false
            self.dismissalOrientationFailed = message != nil
            if let message {
                NotificationCenter.default.post(name: .opsRangeOrientationError, object: message)
            }
            self.finishDismissalIfNeeded(generation: generation)
        }
    }
}

struct LaunchHeaderView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let presentation: RangePresentationState
    let showDevice: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(style: LaunchHeaderStyle(textStyle: .body, dense: false))
            headerRow(style: LaunchHeaderStyle(textStyle: .footnote, dense: true))
            headerRow(style: LaunchHeaderStyle(textStyle: .caption, dense: true))
            headerRow(style: LaunchHeaderStyle(textStyle: .caption2, dense: true))
            headerRow(style: LaunchHeaderStyle(textStyle: .caption2, dense: true), portraitStacked: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(OPSTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(OPSTheme.divider, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func headerRow(style: LaunchHeaderStyle, portraitStacked: Bool = false) -> some View {
        OPSLaunchSessionCapsules(model: model,
                                 environment: environment,
                                 presentation: presentation,
                                 style: style,
                                 middleMode: .nativeClubMenu,
                                 onDevice: showDevice,
                                 onOpenControls: {},
                                 collapseHiddenWorkflow: true,
                                 portraitStacked: portraitStacked)
    }
}

/// Shared connection, club, and workflow capsules used by the portrait Launch
/// header and the landscape Range header. Range supplies a controls-entry
/// middle action while Launch keeps its native Club menu.
struct OPSLaunchTransportOverride: Equatable {
    let title: String
    let icon: String
}

private extension View {
    @ViewBuilder
    func opsLaunchCapsule(rangeOnly: Bool) -> some View {
        if rangeOnly {
            opsRangeGlass(.capsule)
        } else {
            opsGlassCapsule()
        }
    }

    @ViewBuilder
    func opsRangeStatusCapsule(rangeOnly: Bool, tint: Color) -> some View {
        if rangeOnly {
            opsRangeGlass(.capsule, tint: tint)
        } else {
            background(tint.opacity(0.12), in: Capsule())
        }
    }
}

struct OPSLaunchSessionCapsules: View {
    enum MiddleMode { case nativeClubMenu, controlsButton }

    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let presentation: RangePresentationState
    let style: LaunchHeaderStyle
    let middleMode: MiddleMode
    let onDevice: () -> Void
    let onOpenControls: () -> Void
    var onOpenClubMenu: (() -> Void)? = nil
    var rangeClubMenuPresented: Binding<Bool>? = nil
    var transportOverride: OPSLaunchTransportOverride? = nil
    var replayEnabled: Bool = false
    var onReplay: (() -> Void)? = nil
    var rangeClubMenuMaxHeight: CGFloat = 270
    var collapseHiddenWorkflow = false
    var rangeStatusMode: RangeHeaderStatusAction? = nil
    var onRangeStatusAction: (() -> Void)? = nil
    var rangeClubTitle: String? = nil
    var rangeCapsuleWidth: CGFloat? = nil
    var portraitStacked = false

    private var isRangeHeader: Bool { rangeStatusMode != nil }
    private var middleClubWidth: CGFloat {
        guard let rangeClubTitle else { return style.clubOuterWidth }
        return LaunchHeaderMetrics.rangeClubOuterWidth(style: style, selectedTitle: rangeClubTitle)
    }
    private var resolvedRangeCapsuleWidth: CGFloat? {
        guard isRangeHeader else { return nil }
        return rangeCapsuleWidth ?? max(
            style.transportContentWidth + style.transportHorizontalPadding * 2,
            max(middleClubWidth, style.rangeStatusContentWidth + style.statusHorizontalPadding * 2))
    }

    private func rangeContentWidth(horizontalPadding: CGFloat, fallback: CGFloat) -> CGFloat {
        guard let resolvedRangeCapsuleWidth else { return fallback }
        return max(0, resolvedRangeCapsuleWidth - horizontalPadding * 2)
    }

    var body: some View {
        Group {
            if portraitStacked {
                portraitStackedBody
            } else {
                regularBody
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var regularBody: some View {
        HStack(spacing: style.rowSpacing) {
            Button {
                environment.haptics.lightImpact()
                onDevice()
            } label: {
                HStack(spacing: style.transportIconSpacing) {
                    Image(systemName: transportIcon)
                        .font(.system(size: style.transportIconSize, weight: .semibold))
                        .frame(width: style.transportIconSize, height: style.transportIconSize)
                        .accessibilityHidden(true)
                    Text(transportTitle)
                        .font(style.transportFont)
                        .lineLimit(1)
                        .minimumScaleFactor(isRangeHeader ? 0.72 : 1)
                        .fixedSize(horizontal: !isRangeHeader, vertical: false)
                }
                .frame(width: isRangeHeader
                       ? rangeContentWidth(horizontalPadding: style.transportHorizontalPadding,
                                           fallback: style.transportContentWidth)
                       : style.transportContentWidth,
                       height: isRangeHeader ? 44 : nil,
                       alignment: .center)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, style.transportHorizontalPadding)
            .padding(.vertical, isRangeHeader ? 0 : 8)
            .frame(width: resolvedRangeCapsuleWidth,
                   height: isRangeHeader ? 44 : nil,
                   alignment: .center)
            .opsLaunchCapsule(rangeOnly: isRangeHeader)
            .accessibilityLabel("Open Device")
            .accessibilityValue(transportTitle)

            middleCapsuleSlot

            if let rangeStatusMode {
                rangeStatusSlot(mode: rangeStatusMode)
            } else if !collapseHiddenWorkflow || showWorkflowStatus {
                workflowStatusSlot()
            }

            if let onReplay {
                Button {
                    environment.haptics.lightImpact()
                    onReplay()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: style.dense ? 16 : 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(!replayEnabled)
                .opacity(replayEnabled ? 1 : 0.45)
                .opsLaunchCapsule(rangeOnly: isRangeHeader)
                .accessibilityLabel("Replay Last Shot")
                .accessibilityHint("Replays the latest accepted shot")
                .accessibilityValue(replayEnabled ? "Available" : "Unavailable")
            }
        }
    }

    private var portraitStackedBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: style.rowSpacing) {
                portraitTransportCapsule
                if !collapseHiddenWorkflow || showWorkflowStatus {
                    portraitWorkflowStatus
                }
            }
            middleCapsule
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var portraitTransportCapsule: some View {
        Button {
            environment.haptics.lightImpact()
            onDevice()
        } label: {
            HStack(spacing: style.transportIconSpacing) {
                Image(systemName: transportIcon)
                    .font(.system(size: style.transportIconSize, weight: .semibold))
                    .frame(width: style.transportIconSize, height: style.transportIconSize)
                    .accessibilityHidden(true)
                Text(transportTitle)
                    .font(style.transportFont)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, style.transportHorizontalPadding)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .opsLaunchCapsule(rangeOnly: false)
        .accessibilityLabel("Open Device")
        .accessibilityValue(transportTitle)
    }

    private var portraitWorkflowStatus: some View {
        workflowStatusSlot(flexible: true)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var middleCapsuleSlot: some View {
        if isRangeHeader {
            middleCapsule
                .frame(width: resolvedRangeCapsuleWidth, height: 44, alignment: .center)
                // Overlay keeps the dropdown anchored without making its
                // 228–270 point content part of the header's measured size.
                .overlay(alignment: .top) {
                    if let menuBinding = rangeClubMenuPresented,
                       menuBinding.wrappedValue,
                       onOpenClubMenu != nil {
                        RangeClubDropdown(clubs: environment.activeClubs,
                                          selectedClub: environment.selectedClub,
                                          canSelect: environment.canSelectClub,
                                          maxHeight: rangeClubMenuMaxHeight,
                                          onSelect: { id in
                                              guard environment.selectClub(id) else { return }
                                              environment.haptics.selectionTick()
                                              menuBinding.wrappedValue = false
                                          })
                            .frame(width: min(300, max(228, resolvedRangeCapsuleWidth ?? 240)))
                            .offset(y: 50)
                            .zIndex(4)
                    }
                }
        } else {
            middleCapsule
                .frame(minWidth: middleClubWidth,
                       idealWidth: middleClubWidth,
                       maxWidth: rangeClubTitle == nil ? .infinity : middleClubWidth,
                       alignment: .center)
        }
    }

    @ViewBuilder private var middleCapsule: some View {
        switch middleMode {
        case .nativeClubMenu:
            ClubSelectorView(clubs: environment.activeClubs,
                             selectedClub: environment.selectedClub,
                             canSelect: environment.canSelectClub,
                             onSelect: environment.selectClub,
                             haptics: environment.haptics,
                             style: style,
                             flexibleTitle: portraitStacked)
                .equatable()
        case .controlsButton:
            Button {
                environment.haptics.lightImpact()
                if let onOpenClubMenu { onOpenClubMenu() } else { onOpenControls() }
            } label: {
                HStack(spacing: style.clubIconSpacing) {
                    ClubIconView(category: environment.selectedClub?.category, size: style.clubIconSize)
                    Text(environment.selectedClub?.displayName ?? "Select Club")
                        .font(style.clubFont)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(isRangeHeader ? 0.72 : 1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: style.chevronSize, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, style.clubHorizontalPadding)
                .padding(.vertical, isRangeHeader ? 0 : 8)
                .frame(width: resolvedRangeCapsuleWidth,
                       height: isRangeHeader ? 44 : nil,
                       alignment: .center)
                .opsLaunchCapsule(rangeOnly: isRangeHeader)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(onOpenClubMenu == nil ? "Open Range Controls" : "Open Club Picker")
            .accessibilityValue(environment.selectedClub?.displayName ?? "Select Club")
        }
    }

    @ViewBuilder
    private func rangeStatusSlot(mode: RangeHeaderStatusAction) -> some View {
        switch mode {
        case .workflow:
            workflowStatusSlot(persistent: true)
        case .search, .stopSearch, .cancelSearch, .connectingDisabled:
            Button {
                guard mode != .connectingDisabled else { return }
                environment.haptics.lightImpact()
                onRangeStatusAction?()
            } label: {
                HStack(spacing: style.statusIconSpacing) {
                    Image(systemName: rangeStatusIcon(for: mode))
                        .font(.system(size: style.statusIconSize, weight: .semibold))
                        .frame(width: style.statusIconSize, height: style.statusIconSize)
                        .accessibilityHidden(true)
                    Text(rangeStatusTitle(for: mode))
                        .font(style.statusFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                .frame(width: rangeContentWidth(horizontalPadding: style.statusHorizontalPadding,
                                                fallback: style.rangeStatusContentWidth),
                       height: 44,
                       alignment: .center)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(mode == .connectingDisabled)
            .padding(.horizontal, style.statusHorizontalPadding)
            .frame(width: resolvedRangeCapsuleWidth, height: 44, alignment: .center)
            .opsRangeStatusCapsule(rangeOnly: true, tint: .secondary)
            .contentShape(Capsule())
            .accessibilityLabel(rangeStatusAccessibilityLabel(for: mode))
            .accessibilityHint(rangeStatusAccessibilityHint(for: mode))
            .accessibilityValue(model.status)
        }
    }

    private func workflowStatusSlot(persistent: Bool = false, flexible: Bool = false) -> some View {
        let rangePersistent = persistent && isRangeHeader
        return Group {
            if model.rawHolding && rangePersistent {
                VStack(spacing: 1) {
                    workflowStatusLabel(rangePersistent: rangePersistent, flexible: flexible)
                    ProgressView(value: min(max(model.rawProgress, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(workflowColor)
                        .frame(maxWidth: 72)
                        .offset(y: 2)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } else {
                workflowStatusLabel(rangePersistent: rangePersistent, flexible: flexible)
            }
        }
        .frame(width: rangePersistent
               ? rangeContentWidth(horizontalPadding: style.statusHorizontalPadding,
                                   fallback: style.rangeStatusContentWidth)
               : flexible ? nil : (persistent ? style.rangeStatusContentWidth : style.statusContentWidth),
               height: rangePersistent ? 44 : nil)
        .foregroundStyle(workflowColor)
        .lineLimit(1)
        .padding(.horizontal, style.statusHorizontalPadding)
        .padding(.vertical, rangePersistent ? 0 : 8)
        .frame(width: rangePersistent ? resolvedRangeCapsuleWidth : nil,
               height: rangePersistent ? 44 : nil,
               alignment: .center)
        .frame(maxWidth: flexible ? .infinity : nil)
        .opsRangeStatusCapsule(rangeOnly: persistent, tint: workflowColor)
        .opacity(persistent || showWorkflowStatus ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(!(persistent || showWorkflowStatus))
        .accessibilityLabel("Workflow state")
        .accessibilityValue(model.rawHolding ? rawSavingAccessibilityValue : presentation.title)
    }

    private func workflowStatusLabel(rangePersistent: Bool, flexible: Bool) -> some View {
        Group {
            if model.rawHolding {
                ViewThatFits(in: .horizontal) {
                    workflowStatusRow(title: "Saving SZ/IQ", rangePersistent: rangePersistent,
                                      flexible: flexible, fixedTitle: true)
                    workflowStatusRow(title: "Saving", rangePersistent: rangePersistent,
                                      flexible: flexible, fixedTitle: true)
                }
            } else {
                workflowStatusRow(title: presentation.title, rangePersistent: rangePersistent,
                                  flexible: flexible, fixedTitle: false)
            }
        }
    }

    @ViewBuilder
    private func workflowStatusRow(title: String,
                                   rangePersistent: Bool,
                                   flexible: Bool,
                                   fixedTitle: Bool) -> some View {
        HStack(spacing: style.statusIconSpacing) {
            Image(systemName: model.rawHolding ? "hourglass" : workflowIcon)
                .font(.system(size: style.statusIconSize, weight: .semibold))
                .frame(width: style.statusIconSize, height: style.statusIconSize)
                .accessibilityHidden(true)
            if fixedTitle {
                Text(title)
                    .font(style.statusFont)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(title)
                    .font(style.statusFont)
                    .lineLimit(1)
                    .minimumScaleFactor(flexible || rangePersistent ? 0.72 : 1)
            }
        }
    }

    private var rawSavingAccessibilityValue: String {
        let percent = Int((min(max(model.rawProgress, 0), 1) * 100).rounded())
        return "Saving SZ/IQ, \(percent) percent"
    }

    private func rangeStatusTitle(for mode: RangeHeaderStatusAction) -> String {
        switch mode {
        case .search: return "Search"
        case .stopSearch: return "Searching"
        case .cancelSearch: return "Waiting"
        case .connectingDisabled: return "Connecting"
        case .workflow: return model.rawHolding ? "Saving SZ/IQ" : presentation.title
        }
    }

    private func rangeStatusIcon(for mode: RangeHeaderStatusAction) -> String {
        switch mode {
        case .search: return "magnifyingglass"
        case .stopSearch: return "stop.circle.fill"
        case .cancelSearch: return "xmark.circle"
        case .connectingDisabled: return "antenna.radiowaves.left.and.right"
        case .workflow: return model.rawHolding ? "hourglass" : workflowIcon
        }
    }

    private func rangeStatusAccessibilityLabel(for mode: RangeHeaderStatusAction) -> String {
        switch mode {
        case .search: return "Search for Device"
        case .stopSearch: return "Stop Search"
        case .cancelSearch: return "Cancel Search"
        case .connectingDisabled: return "Connecting"
        case .workflow: return "Workflow state"
        }
    }

    private func rangeStatusAccessibilityHint(for mode: RangeHeaderStatusAction) -> String {
        switch mode {
        case .search: return "Starts a Bluetooth device search and keeps Range open"
        case .stopSearch: return "Stops the Bluetooth device search"
        case .cancelSearch: return "Cancels the pending Bluetooth search"
        case .connectingDisabled: return "Search is unavailable while connecting"
        case .workflow: return ""
        }
    }

    private var transportTitle: String {
        if let transportOverride { return transportOverride.title }
        if model.mockMode { return "Simulation" }
        if !model.connected, presentation == .connecting { return "Connecting" }
        return model.connected ? "Connected" : "Offline"
    }

    private var transportIcon: String {
        if let transportOverride { return transportOverride.icon }
        if model.mockMode { return "play.circle.fill" }
        if !model.connected, presentation == .connecting { return "antenna.radiowaves.left.and.right" }
        return model.connected ? "checkmark.circle.fill" : "circle"
    }

    private var showWorkflowStatus: Bool { presentation != .disconnected && presentation != .connecting }

    private var workflowIcon: String {
        switch presentation {
        case .ready: return "checkmark.circle.fill"
        case .processing: return "progress.indicator"
        case .attention: return "exclamationmark.circle.fill"
        case .connecting, .disconnected: return "antenna.radiowaves.left.and.right"
        case .simulation: return "play.circle.fill"
        }
    }

    private var workflowColor: Color {
        switch presentation {
        case .ready: return .green
        case .processing: return .blue
        case .attention: return .red
        case .connecting, .disconnected: return .secondary
        case .simulation: return OPSTheme.accent
        }
    }
}

/// Inline Range-only club picker. The menu is rendered by the middle capsule
/// so its top edge remains anchored to the header even as the adaptive capsule
/// widths change; full names wrap instead of truncating custom clubs.
struct RangeClubDropdown: View {
    let clubs: [ClubProfile]
    let selectedClub: ClubProfile?
    let canSelect: Bool
    let maxHeight: CGFloat
    let onSelect: (UUID) -> Void

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(clubs) { club in
                    Button {
                        guard canSelect else { return }
                        onSelect(club.id)
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            ClubIconView(category: club.category, size: 18)
                            Text(club.displayName)
                                .font(.system(size: 13, weight: .semibold))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(OPSTheme.accent)
                                .opacity(selectedClub?.id == club.id ? 1 : 0)
                                .frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(selectedClub?.id == club.id ? OPSTheme.accent.opacity(0.16) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSelect)
                    .accessibilityLabel(club.displayName)
                    .accessibilityValue(selectedClub?.id == club.id ? "Selected" : (canSelect ? "Available" : "Locked while capturing"))
                    .accessibilityAddTraits(selectedClub?.id == club.id ? .isSelected : [])
                }
            }
            .padding(8)
        }
        // This view is hosted in a non-measuring overlay whose proposal is
        // the 44pt header capsule. An explicit height keeps the ScrollView
        // from collapsing to a single clipped row.
        .frame(height: min(300, max(120, maxHeight)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.34), radius: 14, y: 7)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Club picker")
    }
}

/// Measured title reservations keep the fixed transport/status bubbles from
/// truncating while leaving the flexible middle bubble to absorb custom names.
/// ViewThatFits keeps the largest readable text style that fits the card;
/// caption2 is reserved for the narrowest supported phone width.
enum LaunchHeaderTextStyle: Hashable, CaseIterable {
    case body, footnote, caption, caption2

    var font: Font { font(context: .launch) }

    func font(context: LaunchHeaderFontContext) -> Font {
        switch self {
        case .body: return context == .launch ? .body : .system(size: basePointSize)
        case .footnote: return context == .launch ? .footnote : .system(size: basePointSize)
        case .caption: return context == .launch ? .caption : .system(size: basePointSize)
        case .caption2: return context == .launch ? .caption2 : .system(size: basePointSize)
        }
    }

    var statusFont: Font { statusFont(context: .launch) }

    func statusFont(context: LaunchHeaderFontContext) -> Font {
        switch self {
        case .body: return context == .launch ? .caption.weight(.semibold) : .system(size: statusBasePointSize, weight: .semibold)
        default: return font(context: context).weight(.semibold)
        }
    }

    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .body: return .body
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        }
    }

    var basePointSize: CGFloat {
        switch self {
        case .body: return 17
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        }
    }

    var statusUIFontTextStyle: UIFont.TextStyle {
        self == .body ? .caption1 : uiTextStyle
    }

    var statusBasePointSize: CGFloat {
        self == .body ? 12 : basePointSize
    }
}

/// Launch retains the system preferred font and full Dynamic Type behavior.
/// Range uses the explicit branch so UIKit reservations and SwiftUI labels
/// share the same compact point sizes even when the process has AX traits.
enum LaunchHeaderFontContext: Hashable {
    case launch
    case range
}

struct LaunchHeaderStyle: Equatable {
    let textStyle: LaunchHeaderTextStyle
    let dense: Bool
    let fontContext: LaunchHeaderFontContext

    init(textStyle: LaunchHeaderTextStyle, dense: Bool, fontContext: LaunchHeaderFontContext = .launch) {
        self.textStyle = textStyle
        self.dense = dense
        self.fontContext = fontContext
    }

    var transportFont: Font { textStyle.font(context: fontContext) }
    var clubFont: Font { textStyle.font(context: fontContext) }
    var statusFont: Font { textStyle.statusFont(context: fontContext) }
    var compact: Bool { textStyle != .body }
    var transportIconSize: CGFloat { dense ? 14 : 20 }
    var statusIconSize: CGFloat { dense ? 14 : 16 }
    var clubIconSize: CGFloat { dense ? 14 : 19 }
    var chevronSize: CGFloat { dense ? 9 : 12 }
    var transportIconSpacing: CGFloat { dense ? 3 : 6 }
    var statusIconSpacing: CGFloat { dense ? 3 : 5 }
    var clubIconSpacing: CGFloat { dense ? 3 : 6 }
    var rowSpacing: CGFloat { dense ? 4 : 8 }
    var transportHorizontalPadding: CGFloat { dense ? 8 : 11 }
    var clubHorizontalPadding: CGFloat { dense ? 3 : 11 }
    var statusHorizontalPadding: CGFloat { dense ? 3 : 9 }
    var transportContentWidth: CGFloat { LaunchHeaderMetrics.transportContentWidth(style: self) }
    var statusContentWidth: CGFloat { LaunchHeaderMetrics.statusContentWidth(style: self) }
    var rangeStatusContentWidth: CGFloat { LaunchHeaderMetrics.rangeStatusContentWidth(style: self) }
    func rangeClubWidth(for selectedTitle: String) -> CGFloat {
        LaunchHeaderMetrics.rangeClubOuterWidth(style: self, selectedTitle: selectedTitle)
    }
    var clubOuterWidth: CGFloat { LaunchHeaderMetrics.clubOuterWidth(style: self) }
    var requiredWidth: CGFloat {
        transportContentWidth + transportHorizontalPadding * 2
            + clubOuterWidth
            + statusContentWidth + statusHorizontalPadding * 2
            + rowSpacing * 2
    }
}

private enum LaunchHeaderMetrics {
    private struct TextWidths {
        let transport: CGFloat
        let status: CGFloat
        let rangeStatus: CGFloat
        let catalogClub: CGFloat
    }

    private struct WidthCacheKey: Hashable {
        let fontContext: LaunchHeaderFontContext
        let pointSizes: [CGFloat]
        let fontTraits: [UInt32]
        let isBoldTextEnabled: Bool
    }

    static let catalogNames: Set<String> = Set(ClubCatalog.allPresets.map(\.displayName) + ["Select Club"])

    // CoreText shaping is substantially more expensive than the surrounding
    // SwiftUI arithmetic. ViewThatFits evaluates several candidate rows and
    // can revisit them during the first frame, so cache each style/context
    // measurement rather than running NSString.size on every layout pass.
    // UIKit's preferred fonts can change while the app is running when the
    // user changes Dynamic Type or Bold Text. Key the memoized table by the
    // effective point sizes and traits so reservations do not remain stale
    // after such a change.
    private static var widthCache: [WidthCacheKey: [LaunchHeaderTextStyle: TextWidths]] = [:]

    private static func widths(for style: LaunchHeaderStyle) -> TextWidths {
        let key = cacheKey(for: style.fontContext)
        if let cached = widthCache[key], let widths = cached[style.textStyle] {
            return widths
        }
        let measured = makeWidths(style: style)
        widthCache[key, default: [:]][style.textStyle] = measured
        return measured
    }

    private static func pointSizes(for fontContext: LaunchHeaderFontContext) -> [CGFloat] {
        switch fontContext {
        case .launch:
            return [
                UIFont.preferredFont(forTextStyle: .body).pointSize,
                UIFont.preferredFont(forTextStyle: .footnote).pointSize,
                UIFont.preferredFont(forTextStyle: .caption1).pointSize,
                UIFont.preferredFont(forTextStyle: .caption2).pointSize,
            ]
        case .range:
            return LaunchHeaderTextStyle.allCases.map(\.basePointSize)
        }
    }

    private static func cacheKey(for fontContext: LaunchHeaderFontContext) -> WidthCacheKey {
        switch fontContext {
        case .launch:
            let preferredFonts = [
                UIFont.preferredFont(forTextStyle: .body),
                UIFont.preferredFont(forTextStyle: .footnote),
                UIFont.preferredFont(forTextStyle: .caption1),
                UIFont.preferredFont(forTextStyle: .caption2),
            ]
            return WidthCacheKey(fontContext: fontContext,
                                 pointSizes: preferredFonts.map(\.pointSize),
                                 fontTraits: preferredFonts.map { $0.fontDescriptor.symbolicTraits.rawValue },
                                 isBoldTextEnabled: UIAccessibility.isBoldTextEnabled)
        case .range:
            return WidthCacheKey(fontContext: fontContext,
                                 pointSizes: pointSizes(for: fontContext),
                                 fontTraits: [],
                                 isBoldTextEnabled: false)
        }
    }

    private static func makeWidths(style: LaunchHeaderStyle) -> TextWidths {
        let text = textFont(style: style)
        let statusFontValue = statusFont(style: style)
        let transportTitles = ["Connected", "Connecting", "Simulation", "Offline"]
        let statusTitles = ["Ready", "Processing", "Attention", "Simulation", "Offline", "Connecting",
                            "Saving SZ/IQ", "Saving"]
        let rangeStatusTitles = ["Search", "Searching", "Waiting", "Stop Search", "Cancel Search", "Connecting",
                                 "Ready", "Processing", "Attention", "Simulation", "Saving SZ/IQ", "Saving"]
        let catalogClub = catalogNames.map { width($0, font: text) }.max() ?? 0
        let transport = transportTitles.map { width($0, font: text) }.max() ?? 0
        let statusWidth = statusTitles.map { width($0, font: statusFontValue) }.max() ?? 0
        let rangeStatus = rangeStatusTitles.map { width($0, font: statusFontValue) }.max() ?? 0
        return TextWidths(transport: transport, status: statusWidth,
                          rangeStatus: rangeStatus, catalogClub: catalogClub)
    }

    static func transportContentWidth(style: LaunchHeaderStyle) -> CGFloat {
        let widths = widths(for: style)
        return ceil(widths.transport + style.transportIconSize + style.transportIconSpacing)
    }

    static func statusContentWidth(style: LaunchHeaderStyle) -> CGFloat {
        let widths = widths(for: style)
        return ceil(widths.status + style.statusIconSize + style.statusIconSpacing)
    }

    static func rangeStatusContentWidth(style: LaunchHeaderStyle) -> CGFloat {
        let widths = widths(for: style)
        return ceil(widths.rangeStatus + style.statusIconSize + style.statusIconSpacing)
    }

    static func clubOuterWidth(style: LaunchHeaderStyle) -> CGFloat {
        let widths = widths(for: style)
        let spacing = style.clubIconSpacing * 2
        let padding = style.clubHorizontalPadding * 2
        return ceil(widths.catalogClub + style.clubIconSize + style.chevronSize + spacing + padding)
    }

    static func rangeClubOuterWidth(style: LaunchHeaderStyle, selectedTitle: String) -> CGFloat {
        let base = textFont(style: style)
        let text = width(selectedTitle, font: base)
        let spacing = style.clubIconSpacing * 2
        let padding = style.clubHorizontalPadding * 2
        let measured = ceil(text + style.clubIconSize + style.chevronSize + spacing + padding)
        let minimum: CGFloat = style.dense ? 96 : 112
        let maximum: CGFloat = style.dense ? 176 : 196
        return min(max(measured, minimum), maximum)
    }

    private static func width(_ text: String, font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private static func textFont(style: LaunchHeaderStyle) -> UIFont {
        switch style.fontContext {
        case .launch:
            return UIFont.preferredFont(forTextStyle: style.textStyle.uiTextStyle)
        case .range:
            return UIFont.systemFont(ofSize: style.textStyle.basePointSize)
        }
    }

    private static func statusFont(style: LaunchHeaderStyle) -> UIFont {
        switch style.fontContext {
        case .launch:
            let base = UIFont.systemFont(ofSize: style.textStyle.statusBasePointSize, weight: .semibold)
            return UIFontMetrics(forTextStyle: style.textStyle.statusUIFontTextStyle).scaledFont(for: base)
        case .range:
            return UIFont.systemFont(ofSize: style.textStyle.statusBasePointSize, weight: .semibold)
        }
    }
}

/// Keeps the native Menu's identity independent from transport, diagnostics,
/// and other high-frequency environment publications. The action is ignored
/// for equality because it is a stable environment method reference; the
/// value inputs fully describe the visible menu and its enabled state.
private struct ClubSelectorView: View, Equatable {
    let clubs: [ClubProfile]
    let selectedClub: ClubProfile?
    let canSelect: Bool
    let onSelect: (UUID?) -> Bool
    let haptics: OPSLaunchHaptics
    let style: LaunchHeaderStyle
    let flexibleTitle: Bool

    private var selectedTitle: String { selectedClub?.displayName ?? "Select Club" }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.clubs == rhs.clubs && lhs.selectedClub == rhs.selectedClub && lhs.canSelect == rhs.canSelect && lhs.style == rhs.style && lhs.flexibleTitle == rhs.flexibleTitle
    }

    var body: some View {
        Menu {
            ForEach(clubs) { club in
                Button(club.displayName) {
                    guard canSelect, selectedClub?.id != club.id else { return }
                    guard onSelect(club.id) else { return }
                    haptics.selectionTick()
                }
            }
        } label: {
            HStack(spacing: style.clubIconSpacing) {
                ClubIconView(category: selectedClub?.category, size: style.clubIconSize)
                Text(selectedTitle)
                    .font(style.clubFont)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(flexibleTitle ? 0.72 : 1)
                    .fixedSize(horizontal: !flexibleTitle && LaunchHeaderMetrics.catalogNames.contains(selectedTitle), vertical: false)
                Image(systemName: "chevron.down")
                    .font(.system(size: style.chevronSize, weight: .semibold))
                    .frame(width: style.chevronSize, height: style.chevronSize)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, style.clubHorizontalPadding)
            .padding(.vertical, 8)
            .opsGlassCapsule()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSelect)
        .accessibilityLabel("Selected club")
        .accessibilityValue(selectedTitle)
    }
}


private extension Notification.Name {
    static let opsRangeOrientationError = Notification.Name("OPSLaunch.RangeOrientationError")
}
