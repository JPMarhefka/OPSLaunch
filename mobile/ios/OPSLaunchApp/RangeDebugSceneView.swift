// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import RealityKit
import Combine
import Foundation
import UIKit
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

/// Optional render-driven replay clock. A nil value preserves the legacy
/// externally sampled RangeRealityView contract.
struct RangeRealityReplayConfiguration: Equatable {
    let frames: [TrajectoryPlaybackFrame]
    let durationSeconds: Double
    let startUptime: TimeInterval
    /// Logical offset to preserve when a renderer subscription is installed
    /// after the SwiftUI action that requested it. The first SceneEvents.Update
    /// anchors wall time, so setup latency cannot skip the opening frames.
    let initialElapsedSeconds: Double
    let loops: Bool
    let revision: UInt64
    let requestedFrameRate: Int

    init(frames: [TrajectoryPlaybackFrame],
         durationSeconds: Double,
         startUptime: TimeInterval,
         initialElapsedSeconds: Double = 0,
         loops: Bool,
         revision: UInt64,
         requestedFrameRate: Int) {
        self.frames = frames
        self.durationSeconds = durationSeconds
        self.startUptime = startUptime
        self.initialElapsedSeconds = max(0, initialElapsedSeconds.isFinite ? initialElapsedSeconds : 0)
        self.loops = loops
        self.revision = revision
        self.requestedFrameRate = requestedFrameRate
    }
}

/// A lightweight native readability pin for authored flags. The USDZ remains
/// the source of truth for poles, cloth, cups, and collision; this view only
/// makes the target legible when the cloth is edge-on in Overhead/Hole.
fileprivate final class RangeFlagPinView: UIView {
    // This tiny foot is centered on the projected manifest cup. The flag and
    // yardage pill can extend away from it without moving the actual marker.
    private let anchorDot = UIView()
    private let flag = UIImageView(image: UIImage(systemName: "flag.fill"))
    private let title = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        flag.contentMode = .scaleAspectFit
        anchorDot.layer.cornerRadius = 3.5
        anchorDot.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        anchorDot.layer.borderWidth = 1
        addSubview(anchorDot)
        title.font = .systemFont(ofSize: 10, weight: .bold)
        title.textAlignment = .center
        title.textColor = .white
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.7
        addSubview(flag)
        addSubview(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(color: UIColor, title: String, showsFlag: Bool) {
        flag.tintColor = color
        flag.isHidden = !showsFlag
        anchorDot.backgroundColor = color
        anchorDot.isHidden = !showsFlag
        self.title.text = title
        // Keep the yardage readable even for white/yellow authored flags;
        // colour is carried by the actual flag glyph.
        self.title.backgroundColor = UIColor.black.withAlphaComponent(0.74)
        self.title.layer.cornerRadius = 7
        self.title.layer.masksToBounds = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        anchorDot.frame = CGRect(x: 3, y: 15, width: 7, height: 7)
        flag.frame = CGRect(x: 0, y: 3, width: 13, height: 14)
        title.frame = CGRect(x: 15, y: 0, width: max(24, bounds.width - 15), height: 19)
    }
}

/// Accepted-shot projection shared by the production Range and the DEBUG
/// Scene Lab. It consumes the immutable record and the same core integrator;
/// the production caller supplies its own identity/generation gate.
enum NortheastRangeShotProjection {
    struct Result: @unchecked Sendable {
        let snapshot: RangeHUDSnapshot
        let playback: TrajectoryPlayback?
        let club: ClubProfile?
    }

    static func build(record: ShotRecord,
                      currentClub: ClubProfile?,
                      target: RangeTarget,
                      manifest: RangeSceneManifest) -> Result {
        let club = record.analysisClubSnapshot ?? currentClub
        let profile = record.analysisProfile ?? .legacy
        let derived = LaunchMetricsPipeline.analyze(metrics: record.measurements.metrics,
                                                    evidence: record.launchEvidence,
                                                    evidenceIssue: record.launchEvidenceIssue,
                                                    club: club,
                                                    profile: profile)
        let analysis: TrajectoryAnalysis?
        if manifest.physicsMode == .flatV1 {
            // Stored flat analysis is the historical value shown by the app;
            // only derive it when a legacy record has not persisted one.
            analysis = record.trajectoryAnalysis ?? derived.trajectoryAnalysis
        } else {
            analysis = heightAwareAnalysis(record: record,
                                           club: club,
                                           profile: profile,
                                           target: target,
                                           manifest: manifest,
                                           derived: derived)
        }
        let completedAtUS = record.deviceCompletedAtUS ?? UInt64(max(0, record.capturedAt.timeIntervalSince1970 * 1_000_000))
        let identity = RangeShotIdentity(deviceID: record.deviceID,
                                         transport: record.transport,
                                         sequence: record.deviceSequence,
                                         completedAtUS: completedAtUS)
        let snapshot = RangeHUDSnapshot(identity: identity,
                                        metrics: record.measurements.metrics,
                                        analysis: analysis,
                                        verticalLaunchEstimate: record.verticalLaunchEstimate ?? derived.verticalLaunchEstimate,
                                        contextIdentity: manifest.id,
                                        inputRevision: record.id.uuidString,
                                        carryFallbackEstimate: manifest.physicsMode == .flatV1
                                            ? (record.carryFallbackEstimate ?? derived.carryFallbackEstimate)
                                            : nil)
        let playback: TrajectoryPlayback?
        if let analysis {
            playback = manifest.physicsMode == .flatV1
                ? try? RangeCapturedPlaybackBuilder.build(analysis: analysis, target: target, manifest: manifest)
                : try? TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        } else {
            playback = nil
        }
        return Result(snapshot: snapshot, playback: playback, club: club)
    }

    private static func heightAwareAnalysis(record: ShotRecord,
                                            club: ClubProfile?,
                                            profile: LaunchAnalysisProfile,
                                            target: RangeTarget,
                                            manifest: RangeSceneManifest,
                                            derived: LaunchDerivedAnalysis) -> TrajectoryAnalysis? {
        guard let terrain = manifest.terrainContract,
              let estimate = record.verticalLaunchEstimate ?? derived.verticalLaunchEstimate,
              let club,
              let ball = record.measurements.metrics["metric_1"],
              ball.present,
              ball.validity != .invalid,
              ball.validity != .absent,
              let ballSpeed = ball.value,
              ballSpeed.isFinite,
              ballSpeed > 0,
              let aim = try? RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                               flagPositionMeters: target.flagPositionMeters) else { return nil }
        let qualifiedSpin = SensorSpinContract.qualify(record.measurements.metrics["metric_5"])
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: ballSpeed,
                                                verticalLaunchDegrees: estimate.degrees,
                                                spinRPM: qualifiedSpin?.rpm,
                                                spinConfidence: qualifiedSpin?.confidence,
                                                verticalLaunchEstimate: estimate,
                                                club: club)
        return try? TrajectoryEngine().calculate(launch: launch,
                                                 environment: profile.environment,
                                                 terrain: terrain,
                                                 aim: aim,
                                                 launchPositionMeters: manifest.teeComplex.launchOriginMeters,
                                                 holes: manifest.northeastHoles,
                                                 calculatedAt: record.capturedAt)
    }
}

#if DEBUG
@MainActor
final class RangeDebugSceneModel: ObservableObject {
    private(set) var currentClub: ClubProfile?
    @Published private(set) var acceptedShot: ShotRecord?
    @Published var sceneID: NortheastRangeSceneID = .flatPractice
    @Published var target: RangeTarget = RangeSceneManifest.northeastFlatPractice.targets[0]
    @Published var cameraID = "camera.tee"
    @Published var qualityID = "balanced"
    @Published var launchClubID: UUID = ClubCatalog.defaults.first(where: { $0.displayName == "Pitching Wedge" })?.id ?? ClubCatalog.defaults[0].id
    var launchClub: ClubProfile {
        if let currentClub, currentClub.id == launchClubID { return currentClub }
        return ClubCatalog.defaults.first(where: { $0.id == launchClubID }) ?? ClubCatalog.defaults[0]
    }
    var launchClubOptions: [ClubProfile] {
        guard let currentClub,
              !ClubCatalog.defaults.contains(where: { $0.id == currentClub.id }) else {
            return ClubCatalog.defaults
        }
        return ClubCatalog.defaults + [currentClub]
    }
    @Published private(set) var sceneStatus = "\(NortheastRangeSceneID.flatPractice.displayName) · procedural fallback"
    @Published private(set) var shotStatus = "Synthetic test shot"
    @Published private(set) var hudSnapshot: RangeHUDSnapshot?
    @Published private(set) var assetMounted = false
    @Published private(set) var terrainManifest: RangeSceneManifest?
    @Published private(set) var playback: TrajectoryPlayback?
    @Published private(set) var replayConfiguration: RangeRealityReplayConfiguration?
    @Published private(set) var nativeReplayPhase: TrajectoryPhase?
    @Published private(set) var nativeReplaySurface: GroundSurfaceKind?
    @Published private(set) var showingAcceptedShot: Bool
    private var startedAt: Date?
    private var repeatTestShot = false
    private var replayRevision: UInt64 = 0
    private var preferredFullTargetID: String?
    private var visualPlaybackClub: ClubProfile?
    private var projectionTask: Task<Void, Never>?
    private var projectionGeneration: UInt64 = 0

    init(currentClub: ClubProfile?, acceptedShot: ShotRecord?) {
        self.currentClub = currentClub
        self.acceptedShot = acceptedShot
        self.showingAcceptedShot = acceptedShot != nil
        let initialClub = acceptedShot?.analysisClubSnapshot ?? currentClub ?? ClubCatalog.defaults.first(where: { $0.displayName == "Pitching Wedge" }) ?? ClubCatalog.defaults[0]
        launchClubID = initialClub.id
    }

    var manifest: RangeSceneManifest { terrainManifest ?? RangeSceneManifest.northeastFlatPractice }
    /// The club selector is allowed to change while a replay is visible, but
    /// the ball/tee presentation must stay tied to the immutable shot that
    /// launched that replay. A new Play action explicitly captures the
    /// current selection for the next test shot.
    var visualLaunchClub: ClubProfile {
        return visualPlaybackClub ?? launchClub
    }
    var portableAssetRelativePath: String? {
        let scene = terrainManifest == nil ? NortheastRangeSceneID.flatPractice : sceneID
        guard NortheastRangeSceneLoader.portableAssetURL(for: scene) != nil else { return nil }
        return NortheastRangeSceneLoader.assetContract.relativePath(for: scene)
    }
    var quality: RangeQualityProfile { manifest.qualityProfiles.first(where: { $0.id == qualityID }) ?? .balanced }
    var phaseLabel: String {
        guard startedAt != nil else { return "ready" }
        return nativeReplayPhase?.rawValue ?? frame()?.phase.rawValue ?? "flight"
    }
    var surfaceLabel: String {
        if manifest.physicsMode == .flatV1 { return GroundSurfaceKind.fairway.rawValue }
        if let nativeReplaySurface { return nativeReplaySurface.rawValue }
        if let modeled = frame()?.surfaceKind { return modeled.rawValue }
        guard let point = frame()?.positionMeters else { return "rough" }
        return manifest.terrainMap.sample(at: TerrainPoint2D(point.x, point.y)).kind.rawValue
    }
    var terminalResultLabel: String? {
        guard let stopped = playback?.events.last(where: { $0.kind == .stopped }),
              let terminal = playback?.frames.last,
              stopped.timeSeconds == terminal.timeSeconds,
              terminal.phase == .stopped,
              terminal.surfaceKind == .water else { return nil }
        return "Water · terminal"
    }
    var diagnosticsLabel: String {
        let physics = manifest.physicsMode == .flatV1 ? "flat uniform-fairway" : "height-aware terrain"
        return "Target \(target.nominalDistanceYards) yd · \(target.flagColor.rawValue)   \(cameraID.replacingOccurrences(of: "camera.", with: "")) · \(qualityID)   \(phaseLabel) · sampled \(surfaceLabel) · physics \(physics) · request \(quality.requestedFrameRate) FPS · \(shotStatus)"
    }
    var landingPosition: Vector3D? { playback?.events.first(where: { $0.kind == .landing })?.positionMeters }
    var playbackToken: String? {
        playback == nil ? nil : "northeast-preview-\(projectionGeneration)"
    }

    func rebuildPlayback() {
        projectionTask?.cancel()
        projectionTask = nil
        projectionGeneration &+= 1
        hudSnapshot = nil
        shotStatus = "Synthetic test shot"
        playback = try? RangeDemoPlaybackBuilder.build(target: target, manifest: manifest)
        visualPlaybackClub = nil
        startedAt = nil; replayConfiguration = nil
        nativeReplayPhase = nil; nativeReplaySurface = nil
    }

    func setCurrentClub(_ club: ClubProfile?) {
        currentClub = club
        guard !showingAcceptedShot else { return }
        if let club { launchClubID = club.id }
    }

    func setAcceptedShot(_ shot: ShotRecord?) {
        guard acceptedShot != shot || showingAcceptedShot != (shot != nil) else { return }
        acceptedShot = shot
        showingAcceptedShot = shot != nil
        resolveCurrentShot()
    }

    func playSynthetic() {
        showingAcceptedShot = false
        rebuildPlayback()
        visualPlaybackClub = launchClub
        startedAt = Date()
        installNativeReplayConfiguration()
    }

    func replayAccepted() {
        guard acceptedShot != nil else { return }
        let wasShowingAcceptedShot = showingAcceptedShot
        showingAcceptedShot = true
        if !wasShowingAcceptedShot || playback == nil { resolveCurrentShot(); return }
        startedAt = Date()
        installNativeReplayConfiguration()
    }

    func assetStateChanged(manifestID: String, mounted: Bool) {
        guard manifestID == manifest.id else { return }
        assetMounted = mounted
        if mounted {
            let label = sceneID == .flatPractice ? "\(sceneID.displayName) · authored USDZ mounted" : "\(sceneID.displayName) · matched geometry + USDZ mounted"
            sceneStatus = label
        } else if sceneID == .flatPractice {
            sceneStatus = "\(NortheastRangeSceneID.flatPractice.displayName) · procedural fallback (USDZ load failed)"
        } else {
            // A terrain scene is only valid as a matched JSON/USDZ pair. A
            // stale failure is ignored by the manifest ID guard above.
            selectScene(.flatPractice)
        }
    }

    private func resolveCurrentShot() {
        projectionTask?.cancel()
        projectionGeneration &+= 1
        let generation = projectionGeneration
        playback = nil
        hudSnapshot = nil
        startedAt = nil
        replayConfiguration = nil
        nativeReplayPhase = nil; nativeReplaySurface = nil
        visualPlaybackClub = nil
        guard showingAcceptedShot, let shot = acceptedShot else {
            shotStatus = "Synthetic test shot"
            playback = try? RangeDemoPlaybackBuilder.build(target: target, manifest: manifest)
            return
        }
        shotStatus = "Accepted shot · analyzing \(manifest.physicsMode == .flatV1 ? "standard" : "height-aware")"
        let manifest = self.manifest
        let target = self.target
        let currentClub = self.currentClub
        projectionTask = Task.detached(priority: .userInitiated) { [shot, manifest, target, currentClub] in
            let result = NortheastRangeShotProjection.build(record: shot,
                                                             currentClub: currentClub,
                                                             target: target,
                                                             manifest: manifest)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self,
                      self.projectionGeneration == generation,
                      self.acceptedShot?.id == shot.id,
                      self.manifest.id == manifest.id,
                      self.target.id == target.id else { return }
                self.hudSnapshot = result.snapshot
                self.playback = result.playback
                self.visualPlaybackClub = result.club ?? self.launchClub
                if result.playback != nil {
                    self.shotStatus = manifest.physicsMode == .flatV1 ? "Accepted shot · standard replay" : "Accepted shot · height-aware replay"
                    self.startedAt = Date()
                    self.installNativeReplayConfiguration()
                } else {
                    self.shotStatus = "Accepted shot · trajectory unavailable"
                }
            }
        }
    }
    func selectScene(_ scene: NortheastRangeSceneID) {
        sceneID = scene
        projectionTask?.cancel()
        projectionTask = nil
        projectionGeneration &+= 1
        playback = nil
        hudSnapshot = nil
        assetMounted = false
        startedAt = nil
        replayConfiguration = nil
        nativeReplayPhase = nil; nativeReplaySurface = nil
        if scene == .flatPractice {
            terrainManifest = nil
            target = RangeSceneManifest.northeastFlatPractice.targets[0]
            cameraID = "camera.tee"
            sceneStatus = NortheastRangeSceneLoader.portableAssetURL(for: .flatPractice) == nil
                ? "\(scene.displayName) · procedural fallback (USDZ not staged)"
                : "\(scene.displayName) · authored USDZ"
            resolveCurrentShot()
            return
        }
        sceneStatus = "\(scene.displayName) · validating geometry…"
        do {
            let loaded = try NortheastRangeSceneLoader.manifest(for: scene)
            // A terrain JSON without its paired authored USDZ is not a valid
            // Northeast presentation. Keep the debug route usable while
            // Windows assets are being staged, but never present procedural
            // terrain under a scene label that implies a matched pair.
            guard NortheastRangeSceneLoader.portableAssetURL(for: scene) != nil else {
                terrainManifest = nil
                sceneID = .flatPractice
                target = RangeSceneManifest.northeastFlatPractice.targets[0]
                cameraID = "camera.tee"
                sceneStatus = "\(scene.displayName) unavailable · USDZ not staged · returned to \(NortheastRangeSceneID.flatPractice.displayName)"
                resolveCurrentShot()
                return
            }
            terrainManifest = loaded
            target = loaded.targets.first(where: { $0.id == preferredFullTargetID }) ?? loaded.targets[0]
            cameraID = "camera.tee"
            sceneStatus = "\(scene.displayName) · matched geometry + USDZ loading…"
            resolveCurrentShot()
        } catch {
            terrainManifest = nil
            sceneStatus = "\(scene.displayName) unavailable · returned to \(NortheastRangeSceneID.flatPractice.displayName) · \(error)"
            sceneID = .flatPractice
            target = RangeSceneManifest.northeastFlatPractice.targets[0]
            resolveCurrentShot()
        }
    }
    func selectTarget(id: String) {
        guard let value = manifest.targets.first(where: { $0.id == id }) else { return }
        target = value
        if sceneID != .flatPractice { preferredFullTargetID = value.id }
        resolveCurrentShot()
    }
    func play() {
        playSynthetic()
    }
    func applyLaunchArguments() {
        let requestedCamera = CommandLine.arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-camera=") })
            .map { String($0.dropFirst("--opslaunch-northeast-camera=".count)).lowercased() }
        let supported = ["tee", "follow", "landing", "overhead"] + (sceneID != .flatPractice ? ["hole"] : [])
        if let requestedCamera, supported.contains(requestedCamera) {
            cameraID = "camera.\(requestedCamera)"
        } else if cameraID == "camera.hole" && sceneID == .flatPractice {
            cameraID = "camera.tee"
        }
        if sceneID != .flatPractice,
           let targetArgument = CommandLine.arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-target=") }),
           let yards = Int(targetArgument.dropFirst("--opslaunch-northeast-target=".count)),
           let selected = manifest.targets.first(where: { $0.nominalDistanceYards == yards }) {
            target = selected
            preferredFullTargetID = selected.id
            resolveCurrentShot()
        }
        repeatTestShot = CommandLine.arguments.contains("--opslaunch-northeast-loop")
        if repeatTestShot {
            if acceptedShot != nil { replayAccepted() } else { playSynthetic() }
        }
    }
    func frame() -> TrajectoryPlaybackFrame? {
        playback?.frames.first
    }

    private func installNativeReplayConfiguration() {
        guard let playback, startedAt != nil else {
            replayConfiguration = nil
            return
        }
        replayRevision &+= 1
        replayConfiguration = RangeRealityReplayConfiguration(
            frames: playback.frames,
            durationSeconds: playback.durationSeconds,
            startUptime: ProcessInfo.processInfo.systemUptime,
            initialElapsedSeconds: 0,
            loops: repeatTestShot,
            revision: replayRevision,
            requestedFrameRate: max(1, quality.requestedFrameRate))
    }

    func refreshNativeReplayConfiguration() {
        guard let current = replayConfiguration else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0, current.initialElapsedSeconds + now - current.startUptime)
        replayRevision &+= 1
        replayConfiguration = RangeRealityReplayConfiguration(
            frames: current.frames,
            durationSeconds: current.durationSeconds,
            startUptime: now,
            initialElapsedSeconds: elapsed,
            loops: current.loops,
            revision: replayRevision,
            requestedFrameRate: max(1, quality.requestedFrameRate))
    }

    func nativeReplayFrameDidAdvance(_ frame: TrajectoryPlaybackFrame) {
        if nativeReplayPhase != frame.phase { nativeReplayPhase = frame.phase }
        let sampledSurface: GroundSurfaceKind?
        if manifest.physicsMode == .flatV1 {
            sampledSurface = .fairway
        } else if let surfaceKind = frame.surfaceKind {
            sampledSurface = surfaceKind
        } else {
            sampledSurface = manifest.terrainMap.sample(at: TerrainPoint2D(frame.positionMeters.x,
                                                                           frame.positionMeters.y)).kind
        }
        if nativeReplaySurface != sampledSurface { nativeReplaySurface = sampledSurface }
    }
}

struct RangeDebugSceneView: View {
    @ObservedObject var environment: AppEnvironment
    @StateObject private var model: RangeDebugSceneModel
    @State private var hudTrayPresented = false

    init(environment: AppEnvironment) {
        self.environment = environment
        _model = StateObject(wrappedValue: RangeDebugSceneModel(currentClub: environment.selectedClub,
                                                                acceptedShot: environment.latestAcceptedShot))
    }

    var body: some View {
        VStack(spacing: 0) {
            viewport
            controls
        }
        .navigationTitle("Range Scene Lab")
        .onAppear {
            if model.playback == nil {
                let scene: NortheastRangeSceneID
                if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--opslaunch-northeast-scene=") }) {
                    switch String(argument.dropFirst("--opslaunch-northeast-scene=".count)).lowercased() {
                    case "target": scene = .targetRange
                    case "challenge": scene = .challengeRange
                    default: scene = .flatPractice
                    }
                } else {
                    scene = .flatPractice
                }
                model.selectScene(scene)
                model.setCurrentClub(environment.selectedClub)
                model.setAcceptedShot(environment.latestAcceptedShot)
                model.applyLaunchArguments()
            }
        }
        .onChange(of: environment.latestAcceptedShot) { _, shot in
            model.setAcceptedShot(shot)
        }
        .onChange(of: environment.selectedClubID) { _, _ in
            model.setCurrentClub(environment.selectedClub)
        }
        .onChange(of: model.qualityID) { _, _ in
            model.refreshNativeReplayConfiguration()
        }
    }

    private var viewport: some View {
        RangeRealityView(frame: model.frame(),
                         landingPosition: model.landingPosition,
                         elapsedSeconds: 0,
                         target: model.target,
                         cameraID: model.cameraID,
                         quality: model.quality,
                         playbackToken: model.playbackToken,
                         tracerFrames: model.playback?.frames ?? [],
                         manifest: model.manifest,
                         portableAssetRelativePath: model.portableAssetRelativePath,
                         launchClub: model.visualLaunchClub,
                         onPortableAssetStateChange: { manifestID, mounted in
                             DispatchQueue.main.async {
                                 model.assetStateChanged(manifestID: manifestID, mounted: mounted)
                             }
                         },
                         replayConfiguration: model.replayConfiguration,
                         onNativeReplayPoseUpdate: { [weak model] frame in
                             model?.nativeReplayFrameDidAdvance(frame)
                         })
            .frame(minHeight: 420)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.sceneStatus)
                    Text(model.diagnosticsLabel)
                    if let terminal = model.terminalResultLabel {
                        Text(terminal)
                            .foregroundStyle(.cyan)
                    }
                }
                .font(.caption2.monospaced())
                .padding(8)
                .background(.thinMaterial, in: Capsule())
                .padding()
            }
            .overlay(alignment: .topTrailing) {
                RangeShotHUD(snapshot: model.hudSnapshot, trayPresented: $hudTrayPresented)
                    .padding()
            }
    }

    private var controls: some View {
        Form {
            Section("Range Scene Lab") {
                scenePicker
                if model.sceneID != .flatPractice, model.terrainManifest != nil {
                    targetPicker
                }
                cameraPicker
                clubPicker
                qualityPicker
                actionButtons
            }
        }
        .frame(maxHeight: 280)
    }

    private var scenePicker: some View {
        Picker("Scene", selection: Binding<NortheastRangeSceneID>(get: {
            model.sceneID
        }, set: { scene in
            model.selectScene(scene)
        })) {
            Text(NortheastRangeSceneID.flatPractice.displayName).tag(NortheastRangeSceneID.flatPractice)
            Text(NortheastRangeSceneID.targetRange.displayName).tag(NortheastRangeSceneID.targetRange)
            Text(NortheastRangeSceneID.challengeRange.displayName).tag(NortheastRangeSceneID.challengeRange)
        }
    }

    private var targetPicker: some View {
        let targets = model.manifest.targets
        return Picker("Target", selection: Binding<String>(get: {
            model.target.id
        }, set: { targetID in
            model.selectTarget(id: targetID)
        })) {
            ForEach(targets, id: \.id) { target in
                let label = "\(target.nominalDistanceYards) yd · \(target.flagColor.rawValue.capitalized)"
                Text(label).tag(target.id)
            }
        }
    }

    private var cameraPicker: some View {
        Picker("Camera", selection: Binding<String>(get: {
            model.cameraID
        }, set: { cameraID in
            model.cameraID = cameraID
        })) {
            Text("Tee").tag("camera.tee")
            Text("Follow").tag("camera.follow")
            Text("Landing").tag("camera.landing")
            Text("Overhead").tag("camera.overhead")
            if model.sceneID != .flatPractice {
                Text("Hole").tag("camera.hole")
            }
        }
    }

    private var clubPicker: some View {
        Picker("Launch club", selection: Binding<UUID>(get: {
            model.launchClubID
        }, set: { clubID in
            model.launchClubID = clubID
        })) {
            ForEach(model.launchClubOptions) { club in
                Text(club.displayName).tag(club.id)
            }
        }
    }

    private var qualityPicker: some View {
        let profiles = model.manifest.qualityProfiles
        return Picker("Quality", selection: Binding<String>(get: {
            model.qualityID
        }, set: { qualityID in
            model.qualityID = qualityID
        })) {
            ForEach(profiles, id: \.id) { profile in
                Text(profile.id.capitalized).tag(profile.id)
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if model.acceptedShot != nil {
            Button("Replay Accepted Shot", action: model.replayAccepted)
                .buttonStyle(.borderedProminent)
        }
        Button("Play Synthetic Test Shot", action: model.playSynthetic)
            .buttonStyle(.bordered)
    }
}

#endif

/// Reusable procedural RealityKit range renderer. The diagnostics/lab wrapper
/// above remains debug-only, but the renderer is part of the shipping Range UI.
enum RangePortableAssetState: Equatable {
    case fallback
    case loading
    case mounted
    case failed
}

struct RangeRealityView: UIViewRepresentable {
    let frame: TrajectoryPlaybackFrame?
    let landingPosition: Vector3D?
    let elapsedSeconds: Double
    let target: RangeTarget
    let cameraID: String
    let quality: RangeQualityProfile
    let playbackToken: String?
    let tracerFrames: [TrajectoryPlaybackFrame]
    let manifest: RangeSceneManifest
    /// Monotonically increasing scene-store request generation. The same
    /// relative asset path can be requested again after A→B→A, so path alone
    /// is not a sufficient identity for an in-flight RealityKit load.
    let assetGeneration: UInt64
    let portableAssetRelativePath: String?
    /// Expensive procedural field/scenery is reserved for the explicit Flat
    /// fallback. Authored terrain still receives its camera, lights, dynamic
    /// ball/peg, and tracer shell before the USDZ finishes mounting.
    let proceduralCourseEnabled: Bool
    let launchClub: ClubProfile?
    let assetPreloadSession: RangeSceneAssetPreloadSession?
    let onPortableAssetStateChange: ((String, Bool) -> Void)?
    let onPortableAssetReadinessChange: ((String, RangePortableAssetState) -> Void)?
    let replayConfiguration: RangeRealityReplayConfiguration?
    let onNativeReplayPoseUpdate: ((TrajectoryPlaybackFrame) -> Void)?
    final class Coordinator {
        var targetID = ""
        var qualityID = ""
        var tracerToken: String?
        var tracerCameraID: String?
        var tracerThresholds: [Double] = []
        var tracerEntities: [Entity] = []
        var tracerPartialEntities: [[Entity]] = []
        var tracerPartialProgress: [[Double]] = []
        var tracerChunkStartProgress: [Double] = []
        var tracerActivePartialChunk: Int?
        var tracerTip: Entity?
        var tracerTipSegment: ModelEntity?
        var tracerRevealAnchors: [SIMD3<Float>] = []
        var tracerRevealAnchorProgress: [Double] = []
        var revealedTracerCount = 0
        var lastCameraPosition: Vector3D?
        var lastLookAt: Vector3D?
        var lastCameraID: String?
        var lastCameraManifestID: String?
        var lastCameraTargetID: String?
        var lastViewportSize: CGSize?
        var lastPresentationElapsed: Double?
        var lowestTerrainManifestID: String?
        var lowestTerrainHeight: Double = 0
        var fieldOfViewConfigured = false
        var lastCueFade: Double?
        var lastBallPosition: Vector3D?
        var lastTeePegEnabled: Bool?
        var replaySubscription: Cancellable?
        var replayConfiguration: RangeRealityReplayConfiguration?
        var replaySubscriptionKey: String?
        var replayClockRevision: UInt64?
        var replayClockStartUptime: TimeInterval?
        fileprivate var flagPins: [String: RangeFlagPinView] = [:]
        var flagPinManifestID: String?
        var flagPinCameraID: String?
        var flagPinTargetID: String?
        var flagPinViewportSize: CGSize?
        var flagPinCameraPosition: Vector3D?
        var flagPinCameraLookAt: Vector3D?
        var mountedAssetKey: String?
        var assetSubscription: AnyCancellable?
        var ballAssetSubscription: AnyCancellable?
        weak var assetRoot: Entity?
        weak var ballAssetRoot: Entity?
        var ballAssetManifestID = ""
        var validationCaptureScheduled = false
        var assetMounted = false
        var manifestID = ""
        var assetGeneration: UInt64 = 0
        var proceduralCourseEnabled = false
        var launchClubID: UUID?

        func resetTracerCache() {
            tracerThresholds.removeAll(keepingCapacity: true)
            tracerEntities.removeAll(keepingCapacity: true)
            tracerPartialEntities.removeAll(keepingCapacity: true)
            tracerPartialProgress.removeAll(keepingCapacity: true)
            tracerChunkStartProgress.removeAll(keepingCapacity: true)
            tracerActivePartialChunk = nil
            tracerTip = nil
            tracerTipSegment = nil
            tracerRevealAnchors.removeAll(keepingCapacity: true)
            tracerRevealAnchorProgress.removeAll(keepingCapacity: true)
            revealedTracerCount = 0
        }

        func cancelReplaySubscription(preserveClock: Bool = false) {
            replaySubscription?.cancel()
            replaySubscription = nil
            replayConfiguration = nil
            replaySubscriptionKey = nil
            if !preserveClock {
                replayClockRevision = nil
                replayClockStartUptime = nil
            }
        }

        func clearFlagPins() {
            flagPins.values.forEach { $0.removeFromSuperview() }
            flagPins.removeAll(keepingCapacity: true)
            flagPinManifestID = nil
            flagPinCameraID = nil
            flagPinTargetID = nil
            flagPinViewportSize = nil
            flagPinCameraPosition = nil
            flagPinCameraLookAt = nil
        }

        func replaySample(at uptime: TimeInterval) -> (frame: TrajectoryPlaybackFrame, elapsed: Double, renderElapsed: Double?)? {
            guard let configuration = replayConfiguration,
                  !configuration.frames.isEmpty else { return nil }
            if replayClockRevision != configuration.revision {
                replayClockRevision = configuration.revision
                // Anchor the logical offset at the first renderer update for
                // this revision. Re-subscribing for camera/quality changes
                // keeps the same revision and therefore the same clock.
                replayClockStartUptime = uptime - configuration.initialElapsedSeconds
            }
            let duration = max(0, configuration.durationSeconds)
            let rawElapsed = max(0, uptime - (replayClockStartUptime ?? configuration.startUptime))
            let phaseElapsed: Double
            if configuration.loops, duration > 0 {
                phaseElapsed = rawElapsed.truncatingRemainder(dividingBy: duration)
            } else {
                phaseElapsed = min(duration, rawElapsed)
            }
            let rate = max(1, configuration.requestedFrameRate)
            let sampledElapsed: Double
            if !configuration.loops && rawElapsed >= duration {
                sampledElapsed = duration
            } else {
                sampledElapsed = rate <= 30
                    ? floor(phaseElapsed * Double(rate)) / Double(rate)
                    : phaseElapsed
            }
            let frames = configuration.frames
            var low = 0
            var high = frames.count
            while low < high {
                let middle = (low + high) / 2
                if frames[middle].timeSeconds <= sampledElapsed + 1e-9 { low = middle + 1 } else { high = middle }
            }
            let index = min(frames.count - 1, max(0, low - 1))
            // Keep the bounded physics sample and callback elapsed unchanged.
            // The renderer alone may use the live, unbounded clock to hold a
            // stopped Follow view briefly after the terminal frame.
            let renderElapsed = configuration.loops ? nil : rawElapsed
            return (frames[index], sampledElapsed, renderElapsed)
        }
    }
    init(frame: TrajectoryPlaybackFrame?, landingPosition: Vector3D?, elapsedSeconds: Double,
         target: RangeTarget, cameraID: String, quality: RangeQualityProfile,
         playbackToken: String?, tracerFrames: [TrajectoryPlaybackFrame],
         manifest: RangeSceneManifest = .privateCourseDrivingRange,
         assetGeneration: UInt64 = 0,
         portableAssetRelativePath: String? = nil,
         proceduralCourseEnabled: Bool = true,
         launchClub: ClubProfile? = nil,
         assetPreloadSession: RangeSceneAssetPreloadSession? = nil,
         onPortableAssetStateChange: ((String, Bool) -> Void)? = nil,
         onPortableAssetReadinessChange: ((String, RangePortableAssetState) -> Void)? = nil,
         replayConfiguration: RangeRealityReplayConfiguration? = nil,
         onNativeReplayPoseUpdate: ((TrajectoryPlaybackFrame) -> Void)? = nil) {
        self.frame = frame
        self.landingPosition = landingPosition
        self.elapsedSeconds = elapsedSeconds
        self.target = target
        self.cameraID = cameraID
        self.quality = quality
        self.playbackToken = playbackToken
        self.tracerFrames = tracerFrames
        self.manifest = manifest
        self.assetGeneration = assetGeneration
        self.portableAssetRelativePath = portableAssetRelativePath
        self.proceduralCourseEnabled = proceduralCourseEnabled
        self.launchClub = launchClub
        self.assetPreloadSession = assetPreloadSession
        self.onPortableAssetStateChange = onPortableAssetStateChange
        self.onPortableAssetReadinessChange = onPortableAssetReadinessChange
        self.replayConfiguration = replayConfiguration
        self.onNativeReplayPoseUpdate = onNativeReplayPoseUpdate
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        view.cameraMode = .nonAR
        view.automaticallyConfigureSession = false
        // Procedural preview clear color only; weather/astronomical rendering
        // remains outside this renderer's scope.
        let skyColor = manifest.id.hasPrefix("ops.northeast.")
            ? UIColor(red: 0.49, green: 0.66, blue: 0.82, alpha: 1)
            : UIColor(red: 0.34, green: 0.60, blue: 0.84, alpha: 1)
        view.environment.background = .color(skyColor)
        populate(view.scene, manifest: manifest, target: target, quality: quality,
                 includeProceduralCourse: proceduralCourseEnabled)
        context.coordinator.manifestID = manifest.id
        context.coordinator.assetGeneration = assetGeneration
        context.coordinator.proceduralCourseEnabled = proceduralCourseEnabled
        context.coordinator.targetID = target.id; context.coordinator.qualityID = quality.id
        context.coordinator.tracerToken = playbackToken
        context.coordinator.tracerCameraID = cameraID
        context.coordinator.launchClubID = launchClub?.id
        rebuildTracer(view.scene, frames: tracerFrames, cameraID: cameraID, coordinator: context.coordinator)
        mountPortableAsset(in: view, relativePath: portableAssetRelativePath, coordinator: context.coordinator)
        mountGolfBall(in: view, coordinator: context.coordinator)
        configureReplaySubscription(in: view, coordinator: context.coordinator)
        scheduleValidationCapture(in: view, coordinator: context.coordinator)
        return view
    }
    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        coordinator.cancelReplaySubscription()
        coordinator.clearFlagPins()
        coordinator.assetSubscription?.cancel()
        coordinator.assetSubscription = nil
        coordinator.ballAssetSubscription?.cancel()
        coordinator.ballAssetSubscription = nil
    }
    func updateUIView(_ view: ARView, context: Context) {
        if context.coordinator.manifestID != manifest.id ||
            context.coordinator.assetGeneration != assetGeneration ||
            context.coordinator.proceduralCourseEnabled != proceduralCourseEnabled {
            view.scene.anchors.removeAll()
            populate(view.scene, manifest: manifest, target: target, quality: quality,
                     includeProceduralCourse: proceduralCourseEnabled)
            context.coordinator.manifestID = manifest.id
            context.coordinator.assetGeneration = assetGeneration
            context.coordinator.proceduralCourseEnabled = proceduralCourseEnabled
            context.coordinator.targetID = target.id
            context.coordinator.qualityID = quality.id
            context.coordinator.tracerToken = nil
            context.coordinator.tracerCameraID = nil
            context.coordinator.resetTracerCache()
            context.coordinator.mountedAssetKey = nil
            context.coordinator.assetSubscription?.cancel()
            context.coordinator.assetSubscription = nil
            context.coordinator.assetMounted = false
            context.coordinator.ballAssetManifestID = ""
            context.coordinator.ballAssetSubscription?.cancel()
            context.coordinator.ballAssetSubscription = nil
            context.coordinator.lastCameraPosition = nil
            context.coordinator.lastLookAt = nil
            context.coordinator.lastCameraID = nil
            context.coordinator.lastCameraManifestID = nil
            context.coordinator.lastCameraTargetID = nil
            context.coordinator.lastViewportSize = nil
            context.coordinator.lastPresentationElapsed = nil
            context.coordinator.lowestTerrainManifestID = nil
            context.coordinator.lowestTerrainHeight = 0
            context.coordinator.fieldOfViewConfigured = false
            context.coordinator.lastCueFade = nil
            context.coordinator.lastBallPosition = nil
            context.coordinator.lastTeePegEnabled = nil
            context.coordinator.fieldOfViewConfigured = false
            context.coordinator.cancelReplaySubscription()
        } else if view.scene.anchors.isEmpty {
            populate(view.scene, manifest: manifest, target: target, quality: quality,
                     includeProceduralCourse: proceduralCourseEnabled)
            context.coordinator.manifestID = manifest.id
            context.coordinator.assetGeneration = assetGeneration
            context.coordinator.proceduralCourseEnabled = proceduralCourseEnabled
            context.coordinator.tracerToken = nil
            context.coordinator.tracerCameraID = nil
            context.coordinator.resetTracerCache()
            context.coordinator.mountedAssetKey = nil
            context.coordinator.assetSubscription?.cancel()
            context.coordinator.assetSubscription = nil
            context.coordinator.assetMounted = false
            context.coordinator.ballAssetManifestID = ""
            context.coordinator.ballAssetSubscription?.cancel()
            context.coordinator.ballAssetSubscription = nil
            context.coordinator.lastCameraPosition = nil
            context.coordinator.lastLookAt = nil
            context.coordinator.lastCameraID = nil
            context.coordinator.lastCameraManifestID = nil
            context.coordinator.lastCameraTargetID = nil
            context.coordinator.lastViewportSize = nil
            context.coordinator.lastPresentationElapsed = nil
            context.coordinator.lowestTerrainManifestID = nil
            context.coordinator.lowestTerrainHeight = 0
            context.coordinator.fieldOfViewConfigured = false
            context.coordinator.lastCueFade = nil
            context.coordinator.lastBallPosition = nil
            context.coordinator.lastTeePegEnabled = nil
            context.coordinator.cancelReplaySubscription()
        }
        if context.coordinator.targetID != target.id {
            updateSelection(view.scene, manifest: manifest, target: target)
            context.coordinator.targetID = target.id
            context.coordinator.lastCueFade = nil
            context.coordinator.lastCameraPosition = nil
            context.coordinator.lastLookAt = nil
            context.coordinator.lastCameraID = nil
            context.coordinator.lastCameraManifestID = nil
            context.coordinator.lastCameraTargetID = nil
            context.coordinator.lastViewportSize = nil
            context.coordinator.lastPresentationElapsed = nil
            context.coordinator.lowestTerrainManifestID = nil
            context.coordinator.lowestTerrainHeight = 0
            context.coordinator.fieldOfViewConfigured = false
        }
        if context.coordinator.qualityID != quality.id { updateQuality(view.scene, quality: quality); context.coordinator.qualityID = quality.id }
        if context.coordinator.tracerToken != playbackToken || context.coordinator.tracerCameraID != cameraID {
            rebuildTracer(view.scene, frames: tracerFrames, cameraID: cameraID, coordinator: context.coordinator)
            context.coordinator.tracerToken = playbackToken
            context.coordinator.tracerCameraID = cameraID
        }
        if context.coordinator.launchClubID != launchClub?.id {
            rebuildTracer(view.scene, frames: tracerFrames, cameraID: cameraID, coordinator: context.coordinator)
            context.coordinator.launchClubID = launchClub?.id
            context.coordinator.tracerCameraID = cameraID
        }
        if replayConfiguration == nil {
            applyDynamicPresentation(in: view,
                                     coordinator: context.coordinator,
                                     frame: frame,
                                     elapsedSeconds: elapsedSeconds,
                                     renderElapsed: nil)
        }
        mountPortableAsset(in: view, relativePath: portableAssetRelativePath, coordinator: context.coordinator)
        mountGolfBall(in: view, coordinator: context.coordinator)
        configureReplaySubscription(in: view, coordinator: context.coordinator)
        scheduleValidationCapture(in: view, coordinator: context.coordinator)
    }

    private func applyDynamicPresentation(in view: ARView,
                                          coordinator: Coordinator,
                                          frame: TrajectoryPlaybackFrame?,
                                          elapsedSeconds: Double,
                                          renderElapsed: Double? = nil) {
        let tracerPosition = frame.map { frame in
            RangeRealityCoordinateAdapter.realityKitPosition(from: RangeLaunchPresentation.opsPosition(
                frame: frame, launchAnchor: manifest.teeComplex.launchOriginMeters, club: launchClub))
        }
        updateTracerReveal(progress: frame?.normalizedProgress ?? 0,
                           position: tracerPosition,
                           coordinator: coordinator)
        let fade = frame == nil ? 1 : max(0, min(1, 1 - elapsedSeconds / 0.6))
        if coordinator.lastCueFade.map({ abs($0 - fade) < 1e-9 }) != true {
            updateCueMaterials(view.scene, fade: fade, coordinator: coordinator)
            coordinator.lastCueFade = fade
        }
        if let ball = view.scene.findEntity(named: "range.debug.ball") {
            let ballPosition = RangeLaunchPresentation.opsPosition(frame: frame,
                                                                   launchAnchor: manifest.teeComplex.launchOriginMeters,
                                                                   club: launchClub)
            let visiblePosition = RangeRealityCoordinateAdapter.realityKitBallCenter(from: ballPosition)
            if !sameVector(coordinator.lastBallPosition, visiblePosition) {
                ball.position = realityKitSIMD(visiblePosition)
                coordinator.lastBallPosition = visiblePosition
            }
        }
        let teePegEnabled = launchClub?.usesVisibleTeePeg == true
        if coordinator.lastTeePegEnabled != teePegEnabled {
            view.scene.findEntity(named: "range.debug.teePeg")?.isEnabled = teePegEnabled
            coordinator.lastTeePegEnabled = teePegEnabled
        }
        if let camera = view.scene.findEntity(named: "range.debug.camera") as? PerspectiveCamera {
            // Follow is a trajectory camera while a shot is active, but its
            // stable no-shot and terminal presentation is the authored Tee.
            // Keep the selected Follow control intact; only the effective
            // renderer posture changes until the next live frame arrives.
            let effectiveCameraID = RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: cameraID,
                frame: frame,
                renderElapsed: renderElapsed)
            let selectedCameraID = effectiveCameraID == "camera.hole" ? target.holeCameraPresetID : effectiveCameraID
            let preset = manifest.cameraPresets.first(where: { $0.id == selectedCameraID })
            let position: Vector3D
            let lookAt: Vector3D
            let isNortheast = manifest.id.hasPrefix("ops.northeast.")
            var overheadUp = SIMD3<Float>(0, 1, 0)
            let viewportSize = view.bounds.width > 1 && view.bounds.height > 1
                ? CGSize(width: view.bounds.width, height: view.bounds.height)
                : coordinator.lastViewportSize
            let viewportChanged: Bool
            if let viewportSize {
                viewportChanged = coordinator.lastViewportSize.map {
                    abs($0.width - viewportSize.width) > 0.5 || abs($0.height - viewportSize.height) > 0.5
                } ?? true
                if view.bounds.width > 1 && view.bounds.height > 1 {
                    coordinator.lastViewportSize = viewportSize
                }
            } else {
                viewportChanged = false
            }
            let aim = try? RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                           flagPositionMeters: manifest.physicsMode == .flatV1
                                           ? TerrainPoint2D(target.flagPositionMeters.x, manifest.teeComplex.launchOriginMeters.y)
                                           : target.flagPositionMeters)
            if effectiveCameraID == "camera.follow", let aim, let frame { position = frame.positionMeters + aim.worldVector(for: Vector3D(-5, 0, 1.8)); lookAt = frame.positionMeters }
            else if effectiveCameraID == "camera.landing", let aim {
                let targetGroundHeight = manifest.terrainMesh?.sample(at: target.flagPositionMeters)?.heightMeters ?? 0
                let landing: Vector3D
                if let phase = frame?.phase,
                   phase == .bounce || phase == .roll || phase == .stopped {
                    landing = frame?.positionMeters ?? landingPosition ?? Vector3D(target.flagPositionMeters.x,
                                                                                    target.flagPositionMeters.y,
                                                                                    targetGroundHeight)
                } else {
                    landing = landingPosition ?? frame?.positionMeters ?? Vector3D(target.flagPositionMeters.x,
                                                                                    target.flagPositionMeters.y,
                                                                                    targetGroundHeight)
                }
                position = landing + aim.worldVector(for: Vector3D(12, -10, 4)); lookAt = landing + Vector3D(0, 0, 0.7)
            }
            else if effectiveCameraID == "camera.tee", let aim {
                let teePose = manifest.physicsMode == .flatV1 ? Vector3D(-8, 0, 3.4) : Vector3D(-14, 0, 6.5)
                position = aim.worldPosition(for: teePose); lookAt = aim.worldPosition(for: Vector3D(80, 0, 0))
            }
            else if effectiveCameraID == "camera.hole", isNortheast, let aim {
                let flag = target.flagPositionMeters
                let flagHeight = manifest.terrainMesh?.sample(at: flag)?.heightMeters ?? 0
                let flagGround = Vector3D(flag.x, flag.y, flagHeight)
                position = flagGround + aim.worldVector(for: Vector3D(-18, -12, 9))
                lookAt = flagGround + Vector3D(0, 0, 1)
            }
            else if effectiveCameraID == "camera.overhead", let aim {
                if isNortheast {
                    // Fit the actual playable floor, never the wider authored
                    // scenery/skybox rectangle. A zero first layout is held
                    // until RealityKit reports a usable viewport.
                    let viewport = RangeMapViewport(width: Double(viewportSize?.width ?? 1),
                                                    height: Double(viewportSize?.height ?? 1))
                    if coordinator.lowestTerrainManifestID != manifest.id {
                        coordinator.lowestTerrainManifestID = manifest.id
                        coordinator.lowestTerrainHeight = manifest.terrainMesh?.vertices.lazy.map(\.z).min() ?? 0
                    }
                    let fit = RangeOverheadFit(bounds: manifest.playableBounds,
                                               viewport: viewport,
                                               verticalFOVDegrees: preset?.fieldOfViewDegrees ?? 45,
                                               lowestTerrainHeight: coordinator.lowestTerrainHeight)
                    position = Vector3D(fit.center.x, fit.center.y, fit.eyeHeight)
                    lookAt = fit.center
                    overheadUp = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitVector(from: Vector3D(0, -1, 0)))
                } else {
                    let horizontalFOV = (preset?.fieldOfViewDegrees ?? 55) * .pi / 180
                    let verticalFOV = horizontalFOV * 0.75
                    let pathRadius = max(aim.distanceMeters * 0.5, abs(target.flagPositionMeters.y - aim.teeOriginMeters.y) + 8)
                    let eyeDistance = pathRadius / sin(min(horizontalFOV, verticalFOV) * 0.5) * 1.2
                    let midpoint = aim.worldPosition(for: Vector3D(aim.distanceMeters * 0.5, 0, 0))
                    position = aim.worldPosition(for: Vector3D(aim.distanceMeters * 0.5, -eyeDistance * 0.72, eyeDistance)); lookAt = midpoint
                }
            } else { position = preset?.positionMeters ?? Vector3D(-8, 0, 2.4); lookAt = preset?.lookAtMeters ?? Vector3D(80, 0, 0) }
            let safePosition: Vector3D
            if isNortheast,
               let terrainMesh = manifest.terrainMesh,
               let terrainHeight = terrainMesh.sample(at: TerrainPoint2D(position.x, position.y))?.heightMeters,
               terrainHeight.isFinite {
                safePosition = Vector3D(position.x, position.y, max(position.z, terrainHeight + 0.35))
            } else {
                safePosition = position
            }
            let cameraChanged = coordinator.lastCameraID != selectedCameraID
            let contextChanged = cameraChanged ||
                coordinator.lastCameraManifestID != manifest.id ||
                coordinator.lastCameraTargetID != target.id ||
                viewportChanged
            let timeRewound = coordinator.lastPresentationElapsed.map { elapsedSeconds + 1e-7 < $0 } ?? false
            let isTimeAdvancing = coordinator.lastPresentationElapsed.map { elapsedSeconds > $0 + 1e-7 } ?? false
            let followsPlayback = effectiveCameraID == "camera.follow" || effectiveCameraID == "camera.landing"
            let smoothing = preset?.smoothingSeconds ?? 0
            let blend = smoothing > 0 ? min(1, 1 / (smoothing * 60)) : 1
            // A preset/target/scene/viewport change is an absolute posture
            // change. Smoothing is reserved for advancing Follow/Landing
            // frames in an unchanged context.
            let shouldSmooth = followsPlayback && !contextChanged && isTimeAdvancing && coordinator.lastCameraPosition != nil
            let presentedPosition: Vector3D
            let presentedLookAt: Vector3D
            if shouldSmooth {
                presentedPosition = coordinator.lastCameraPosition.map { $0 + (safePosition - $0) * blend } ?? safePosition
                presentedLookAt = coordinator.lastLookAt.map { $0 + (lookAt - $0) * blend } ?? lookAt
            } else if followsPlayback && !contextChanged && !isTimeAdvancing && !timeRewound,
                      let lastPosition = coordinator.lastCameraPosition,
                      let lastLookAt = coordinator.lastLookAt {
                // An unrelated SwiftUI/UIView refresh may repeat the same
                // sampled frame. Retain the presented pose instead of
                // snapping back to the raw Follow target.
                presentedPosition = lastPosition
                presentedLookAt = lastLookAt
            } else {
                presentedPosition = safePosition
                presentedLookAt = lookAt
            }
            if !sameVector(coordinator.lastCameraPosition, presentedPosition) ||
                !sameVector(coordinator.lastLookAt, presentedLookAt) || contextChanged {
                camera.position = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: presentedPosition))
                camera.look(at: realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: presentedLookAt)), from: camera.position, upVector: overheadUp, relativeTo: nil)
            }
            coordinator.lastCameraPosition = presentedPosition
            coordinator.lastLookAt = presentedLookAt
            coordinator.lastCameraID = selectedCameraID
            coordinator.lastCameraManifestID = manifest.id
            coordinator.lastCameraTargetID = target.id
            coordinator.lastPresentationElapsed = elapsedSeconds
            if isNortheast && (!coordinator.fieldOfViewConfigured || cameraChanged || viewportChanged) {
                camera.camera.fieldOfViewInDegrees = Float(preset?.fieldOfViewDegrees ?? 45)
                if #available(iOS 18.0, *) { camera.camera.fieldOfViewOrientation = .vertical }
                coordinator.fieldOfViewConfigured = true
            }
        }
        updateFlagPins(in: view, coordinator: coordinator)
    }

    private func sameVector(_ lhs: Vector3D?, _ rhs: Vector3D) -> Bool {
        guard let lhs else { return false }
        return abs(lhs.x - rhs.x) < 1e-9 && abs(lhs.y - rhs.y) < 1e-9 && abs(lhs.z - rhs.z) < 1e-9
    }

    private func sameOptionalVector(_ lhs: Vector3D?, _ rhs: Vector3D?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (left?, right?): return sameVector(left, right)
        default: return false
        }
    }

    private func updateFlagPins(in view: ARView, coordinator: Coordinator) {
        guard manifest.id.hasPrefix("ops.northeast."),
              manifest.physicsMode == .heightAwareV2,
              cameraID == "camera.overhead" || cameraID == "camera.hole" else {
            coordinator.clearFlagPins()
            return
        }
        let targets = cameraID == "camera.overhead" ? manifest.targets : [target]
        guard !targets.isEmpty,
              let cameraPosition = coordinator.lastCameraPosition,
              let camera = view.scene.findEntity(named: "range.debug.camera") as? PerspectiveCamera else { return }
        let size = view.bounds.size
        guard size.width > 1, size.height > 1 else { return }
        if coordinator.flagPinManifestID == manifest.id,
           coordinator.flagPinCameraID == cameraID,
           coordinator.flagPinTargetID == target.id,
           coordinator.flagPinViewportSize == size,
           sameOptionalVector(coordinator.flagPinCameraPosition, coordinator.lastCameraPosition),
           sameOptionalVector(coordinator.flagPinCameraLookAt, coordinator.lastLookAt) {
            return
        }
        coordinator.flagPinManifestID = manifest.id
        coordinator.flagPinCameraID = cameraID
        coordinator.flagPinTargetID = target.id
        coordinator.flagPinViewportSize = size
        coordinator.flagPinCameraPosition = cameraPosition
        coordinator.flagPinCameraLookAt = coordinator.lastLookAt

        var activeIDs = Set<String>()
        for candidate in targets {
            let key = candidate.id
            activeIDs.insert(key)
            let floorHeight = manifest.terrainMesh?.sample(at: candidate.flagPositionMeters)?.heightMeters ?? 0
            // Project the manifest's turf point itself. The authored USDZ
            // builds its pole/cup from this same XY, so projecting an elevated
            // badge and then clamping the badge's center makes flags drift
            // left/up as the camera changes. The label can extend away from
            // this anchor, but the flag footprint stays on the real hole.
            let opsPoint = Vector3D(candidate.flagPositionMeters.x,
                                    candidate.flagPositionMeters.y,
                                    floorHeight)
            let realityPoint = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: opsPoint))
            guard let projected = projectFlagPoint(realityPoint, camera: camera, viewport: view.bounds) else {
                coordinator.flagPins[key]?.isHidden = true
                continue
            }
            // Off-screen targets are hidden rather than moved to a viewport
            // edge; moving them breaks the relationship between marker and
            // actual cup and makes map/overhead comparisons misleading.
            let visibleBounds = view.bounds.insetBy(dx: -8, dy: -18)
            guard visibleBounds.contains(projected) else {
                coordinator.flagPins[key]?.isHidden = true
                continue
            }
            let pin = coordinator.flagPins[key] ?? {
                let created = RangeFlagPinView()
                view.addSubview(created)
                coordinator.flagPins[key] = created
                return created
            }()
            pin.configure(color: flagColor(candidate.flagColor),
                          title: "\(candidate.nominalDistanceYards)",
                          showsFlag: cameraID == "camera.overhead")
            pin.bounds = CGRect(x: 0, y: 0, width: 56, height: 22)
            // RangeFlagPinView's glyph baseline is at y≈18 and its flag pole
            // sits around x≈6.5. Position its frame from that baseline so
            // the projected turf point is the pin anchor, not the badge's
            // center.
            pin.frame.origin = CGPoint(x: projected.x - 6.5, y: projected.y - 18)
            pin.isHidden = false
        }
        let staleKeys = coordinator.flagPins.keys.filter { !activeIDs.contains($0) }
        for key in staleKeys {
            coordinator.flagPins[key]?.removeFromSuperview()
            coordinator.flagPins.removeValue(forKey: key)
        }
    }

    private func projectFlagPoint(_ point: SIMD3<Float>,
                                  camera: PerspectiveCamera,
                                  viewport: CGRect) -> CGPoint? {
        let worldToCamera = simd_inverse(camera.transformMatrix(relativeTo: nil))
        let local = worldToCamera * SIMD4<Float>(point.x, point.y, point.z, 1)
        let depth = -local.z
        guard depth > 0.001 else { return nil }
        let verticalFOV = max(0.01, min(3.12, Double(camera.camera.fieldOfViewInDegrees) * .pi / 180))
        let aspect = max(0.01, Double(viewport.width / max(1, viewport.height)))
        let tanY = tan(verticalFOV * 0.5)
        let tanX = tanY * aspect
        let normalizedX = Double(local.x) / (Double(depth) * tanX)
        let normalizedY = Double(local.y) / (Double(depth) * tanY)
        guard normalizedX.isFinite, normalizedY.isFinite else { return nil }
        return CGPoint(x: viewport.midX + viewport.width * 0.5 * normalizedX,
                       y: viewport.midY - viewport.height * 0.5 * normalizedY)
    }

    private func configureReplaySubscription(in view: ARView, coordinator: Coordinator) {
        guard let replayConfiguration else {
            if coordinator.replaySubscription != nil { coordinator.cancelReplaySubscription() }
            return
        }
        let clubID = launchClub?.id.uuidString ?? "-"
        let key = "\(replayConfiguration.revision)|\(manifest.id)|\(target.id)|\(cameraID)|\(clubID)|\(quality.id)"
        guard coordinator.replaySubscriptionKey != key else { return }
        coordinator.cancelReplaySubscription(preserveClock: coordinator.replayClockRevision == replayConfiguration.revision)
        coordinator.replayConfiguration = replayConfiguration
        coordinator.replaySubscriptionKey = key
        let renderer = self
        let subscriptionKey = key
        coordinator.replaySubscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak coordinator, weak view] _ in
            guard let coordinator, let view,
                  coordinator.replaySubscriptionKey == subscriptionKey,
                  let sample = coordinator.replaySample(at: ProcessInfo.processInfo.systemUptime) else { return }
            renderer.applyDynamicPresentation(in: view,
                                              coordinator: coordinator,
                                              frame: sample.frame,
                                              elapsedSeconds: sample.elapsed,
                                              renderElapsed: sample.renderElapsed)
            renderer.onNativeReplayPoseUpdate?(sample.frame)
        }
    }


    #if DEBUG
    /// Opt-in device evidence for the Northeast DEBUG route. This writes only
    /// to the app's Documents/NortheastValidation directory.
    private func scheduleValidationCapture(in view: ARView, coordinator: Coordinator) {
        guard CommandLine.arguments.contains("--opslaunch-northeast-capture"),
              !coordinator.validationCaptureScheduled,
              coordinator.assetMounted else { return }
        coordinator.validationCaptureScheduled = true
        let sceneName: String
        if portableAssetRelativePath?.contains("ChallengeRange") == true {
            sceneName = "challengeRange"
        } else if portableAssetRelativePath?.contains("TargetRange") == true {
            sceneName = "targetRange"
        } else {
            sceneName = "flatPractice"
        }
        let cameraName = cameraID.replacingOccurrences(of: "camera.", with: "")
        let framePosition = frame?.positionMeters
        let output = (try? FileManager.default.url(for: .documentDirectory,
                                                    in: .userDomainMask,
                                                    appropriateFor: nil,
                                                    create: true))?.appendingPathComponent("NortheastValidation", isDirectory: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            guard let output else { return }
            view.snapshot(saveToHDR: false) { image in
                guard let image, let png = image.pngData() else { return }
                do {
                    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                    let stamp = String(Int(Date().timeIntervalSince1970))
                    try png.write(to: output.appendingPathComponent("\(sceneName)-\(cameraName)-\(stamp).png"), options: .atomic)
                    var metrics: [String: Any] = [
                        "scene": sceneName,
                        "camera": cameraName,
                        "targetID": target.id,
                        "targetYards": target.nominalDistanceYards,
                        "quality": quality.id,
                        "capturedAt": Date().timeIntervalSince1970
                    ]
                    if let portableAssetRelativePath {
                        metrics["asset"] = portableAssetRelativePath
                    }
                    if let framePosition {
                        metrics["frame"] = ["x": framePosition.x, "y": framePosition.y, "z": framePosition.z]
                    }
                    if let data = try? JSONSerialization.data(withJSONObject: metrics, options: [.prettyPrinted, .sortedKeys]) {
                        try data.write(to: output.appendingPathComponent("\(sceneName)-metrics.json"), options: .atomic)
                    }
                } catch {
                    // Diagnostics are best-effort and must not affect the lab.
                }
            }
        }
    }
    #else
    private func scheduleValidationCapture(in view: ARView, coordinator: Coordinator) {}
    #endif
    private func material(_ color: UIColor, alpha: CGFloat = 1) -> SimpleMaterial { SimpleMaterial(color: color.withAlphaComponent(alpha), isMetallic: false) }
    private func realityKitSIMD(_ value: Vector3D) -> SIMD3<Float> { SIMD3<Float>(Float(value.x), Float(value.y), Float(value.z)) }
    private func add(_ entity: Entity, to anchor: AnchorEntity, at ops: Vector3D = .zero) { entity.position = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: ops)); anchor.addChild(entity) }
    private func populate(_ scene: RealityKit.Scene,
                          manifest: RangeSceneManifest,
                          target: RangeTarget,
                          quality: RangeQualityProfile,
                          includeProceduralCourse: Bool) {
        let anchor = AnchorEntity(world: .zero); scene.addAnchor(anchor)
        let isNortheast = manifest.id.hasPrefix("ops.northeast.")
        let light = DirectionalLight()
        light.light.intensity = isNortheast ? 4200 : 1200
        light.orientation = simd_quatf(angle: -0.8, axis: SIMD3<Float>(1, 0, 0))
        anchor.addChild(light)
        if isNortheast {
            let fill = DirectionalLight()
            fill.light.intensity = 1150
            fill.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 1, 0)) *
                simd_quatf(angle: -0.9, axis: SIMD3<Float>(1, 0, 0))
            anchor.addChild(fill)
        }
        let field = Entity(); field.name = "range.debug.field"
        anchor.addChild(field)
        let tracer = Entity(); tracer.name = "range.debug.tracer"
        anchor.addChild(tracer)
        if includeProceduralCourse {
            rebuildField(field, manifest: manifest, target: target)
        }
        let dividerMesh = MeshResource.generateBox(size: [0.12, 0.45, 2.2])
        let stackMesh = MeshResource.generateSphere(radius: 0.18)
        let flagMesh = MeshResource.generateBox(size: [0.06, 2.4, 0.06])
        let clothMesh = MeshResource.generateBox(size: [0.8, 0.28, 0.04])
        let trunkMesh = MeshResource.generateBox(size: [0.7, 0.7, 3])
        let canopyMesh = MeshResource.generateSphere(radius: 2.8)
        let ballMesh = MeshResource.generateSphere(radius: 0.02135)
        // Box geometry keeps the developer preview available on iOS 17.
        let teePegMesh = MeshResource.generateBox(size: [0.008, Float(RangeLaunchPresentation.raisedTeeOffsetMeters), 0.008])
        let dividerMaterial = material(.brown), stackMaterial = material(.white), poleMaterial = material(.white)
        let trunkMaterial = material(.brown), canopyMaterial = material(.systemGreen), ballMaterial = material(.white)
        if includeProceduralCourse {
            for (index, stall) in (0..<manifest.teeComplex.stallCount).enumerated() {
                let y = (Double(stall) - 6) * manifest.teeComplex.stallSpacingMeters
                let divider = ModelEntity(mesh: dividerMesh, materials: [dividerMaterial])
                add(divider, to: anchor, at: Vector3D(1.5, y, 0.225)); divider.name = "range.divider.\(index)"
                let stack = ModelEntity(mesh: stackMesh, materials: [stackMaterial])
                add(stack, to: anchor, at: Vector3D(0.7, y, 0.18)); stack.name = "range.stack.\(index)"
            }
        }
        if includeProceduralCourse {
            // Northeast USDZ files own baked flag/sign art. Do not duplicate
            // authored fabrics with a second procedural set.
            for candidate in isNortheast ? [] : manifest.targets {
                let flag = ModelEntity(mesh: flagMesh, materials: [poleMaterial])
                add(flag, to: anchor, at: Vector3D(candidate.flagPositionMeters.x, candidate.flagPositionMeters.y, 1.2)); flag.name = "range.flag.\(candidate.id)"
                let cloth = ModelEntity(mesh: clothMesh, materials: [material(flagColor(candidate.flagColor))])
                add(cloth, to: anchor, at: Vector3D(candidate.flagPositionMeters.x, candidate.flagPositionMeters.y, 2.2))
            }
        }
        if includeProceduralCourse {
            var seed = manifest.deterministicSeed
            func nextRandom() -> Double { seed = seed &* 2862933555777941757 &+ 3037000493; return Double(seed >> 11) / Double(1 << 53) }
            let sideZoneEnabled = manifest.visualIntent.vegetationZones.contains("sideBelts")
            let rearZoneEnabled = manifest.visualIntent.vegetationZones.contains("rearTreeWall")
            for index in 0..<14 {
                let x = manifest.sceneryBounds.minimum.x + 25 + nextRandom() * (manifest.sceneryBounds.maximum.x - manifest.sceneryBounds.minimum.x - 50)
                let side = index % 2 == 0 ? -1.0 : 1.0
                let y = side * (105 + nextRandom() * 27)
                let locations: [(Double, Double)] = sideZoneEnabled ? [(x, y)] : []
                for (treeX, treeY) in locations {
                    let trunk = ModelEntity(mesh: trunkMesh, materials: [trunkMaterial])
                    add(trunk, to: anchor, at: Vector3D(treeX, treeY, 1.5))
                    let canopy = ModelEntity(mesh: canopyMesh, materials: [canopyMaterial])
                    add(canopy, to: anchor, at: Vector3D(treeX, treeY, 4.1))
                    trunk.name = "range.tree.trunk.\(index).\(y < 0 ? 0 : 1)"
                    canopy.name = "range.tree.canopy.\(index).\(y < 0 ? 0 : 1)"
                }
            }
            if rearZoneEnabled {
                for index in 0..<6 {
                    let x = manifest.sceneryBounds.minimum.x + nextRandom() * 34
                    let y = (nextRandom() < 0.5 ? -1.0 : 1.0) * (108 + nextRandom() * 20)
                    let trunk = ModelEntity(mesh: trunkMesh, materials: [trunkMaterial]); add(trunk, to: anchor, at: Vector3D(x, y, 1.5)); trunk.name = "range.tree.trunk.rear.\(index)"
                    let canopy = ModelEntity(mesh: canopyMesh, materials: [canopyMaterial]); add(canopy, to: anchor, at: Vector3D(x, y, 4.1)); canopy.name = "range.tree.canopy.rear.\(index)"
                }
                // A second fixed-seed belt dresses the far scenery boundary beyond
                // the playable downrange limit while staying clear of every shot.
                for index in 0..<6 {
                    let x = manifest.sceneryBounds.maximum.x - 40 + nextRandom() * 34
                    let y = manifest.sceneryBounds.minimum.y + 18 + nextRandom() * (manifest.sceneryBounds.maximum.y - manifest.sceneryBounds.minimum.y - 36)
                    let trunk = ModelEntity(mesh: trunkMesh, materials: [trunkMaterial]); add(trunk, to: anchor, at: Vector3D(x, y, 1.5)); trunk.name = "range.tree.trunk.rear.far.\(index)"
                    let canopy = ModelEntity(mesh: canopyMesh, materials: [canopyMaterial]); add(canopy, to: anchor, at: Vector3D(x, y, 4.1)); canopy.name = "range.tree.canopy.rear.far.\(index)"
                }
            }
        }
        let camera = PerspectiveCamera(); camera.name = "range.debug.camera"
        anchor.addChild(camera)
        let ball = ModelEntity(mesh: ballMesh, materials: [ballMaterial]); ball.name = "range.debug.ball"
        let launchAnchor = manifest.teeComplex.launchOriginMeters
        let ballPosition = RangeLaunchPresentation.opsPosition(frame: nil,
                                                               launchAnchor: launchAnchor,
                                                               club: launchClub)
        ball.position = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitBallCenter(from: ballPosition))
        anchor.addChild(ball)
        let teePeg = ModelEntity(mesh: teePegMesh, materials: [material(.brown)])
        teePeg.name = "range.debug.teePeg"
        add(teePeg, to: anchor, at: launchAnchor + Vector3D(0, 0, RangeLaunchPresentation.raisedTeeOffsetMeters * 0.5))
        teePeg.isEnabled = launchClub?.usesVisibleTeePeg == true
        updateSelection(scene, manifest: manifest, target: target)
        updateQuality(scene, quality: quality)
    }
    private func rebuildField(_ field: Entity, manifest: RangeSceneManifest, target: RangeTarget) {
        field.children.removeAll()
        if manifest.id == "ops.northeast.flat.v1" {
            field.children.removeAll()
            let minimum = manifest.playableBounds.minimum
            let maximum = manifest.playableBounds.maximum
            let corners = [Vector3D(minimum.x, minimum.y, 0), Vector3D(maximum.x, minimum.y, 0), Vector3D(maximum.x, maximum.y, 0), Vector3D(minimum.x, maximum.y, 0)]
            let patch = RangeFlatTerrainPatch(id: "northeast.flat.fairway", surfaceKind: .fairway,
                                              vertices: corners, indices: [0, 2, 1, 0, 3, 2],
                                              samplePoint: TerrainPoint2D(0, 0), xRange: minimum.x...maximum.x)
            if let mesh = makeTerrainMesh([patch]) {
                let entity = ModelEntity(mesh: mesh, materials: [material(surfaceColor(.fairway))])
                entity.name = "range.field.northeast-flat-fairway"
                field.addChild(entity)
            }
            return
        }
        if let terrainMesh = manifest.terrainMesh {
            field.children.removeAll()
            if let mesh = makeTerrainMesh(terrainMesh) {
                let entity = ModelEntity(mesh: mesh, materials: [material(surfaceColor(.rough))])
                entity.name = "range.field.full-terrain"
                field.addChild(entity)
            }
            return
        }
        let deck = TerrainRegionShape.rectangle(minimum: manifest.teeComplex.deckBounds.minimum, maximum: manifest.teeComplex.deckBounds.maximum)
        let aim = try? RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters, flagPositionMeters: target.flagPositionMeters)
        let corridor = aim.map { aimCorridorShape($0, width: 1.1) }
        var boundaries = [deck]
        if let corridor { boundaries.append(corridor) }
        guard let terrainMesh = try? RangeFlatTerrainMeshBuilder.build(manifest: manifest, additionalBoundaries: boundaries) else { return }
        let grouped = Dictionary(grouping: terrainMesh.patches) { patch -> String in
            let role: String
            if let green = manifest.terrainMap.regions.first(where: { $0.id == target.greenRegionID }), green.shape.contains(patch.samplePoint) { role = "selected-green" }
            else if let fringe = manifest.terrainMap.regions.first(where: { $0.id == target.fringeRegionID }), fringe.shape.contains(patch.samplePoint) { role = "selected-fringe" }
            else if let aim, distanceToAim(patch.samplePoint, aim: aim) <= 1.1 { role = "aim-corridor" }
            else if manifest.teeComplex.deckBounds.contains(patch.samplePoint) { role = "tee-deck" }
            else { role = "surface" }
            return "\(patch.surfaceKind.rawValue)|\(role)"
        }
        for (group, patches) in grouped {
            let role = group.split(separator: "|", maxSplits: 1).last.map(String.init) ?? "surface"
            guard let mesh = makeTerrainMesh(patches) else { continue }
            let base = surfaceColor(patches[0].surfaceKind)
            let tint: UIColor? = role == "aim-corridor" ? .systemYellow : role == "selected-green" ? .systemYellow : role == "selected-fringe" ? .systemMint : role == "tee-deck" ? .brown : nil
            let tintAlpha = role == "aim-corridor" ? 0.30 : role == "selected-green" ? 0.16 : role == "selected-fringe" ? 0.10 : role == "tee-deck" ? 0.12 : 0
            let entity = ModelEntity(mesh: mesh, materials: [material(composedColor(base: base, tint: tint, alpha: tintAlpha), alpha: 1)])
            entity.name = "range.field.\(role).\(patches[0].surfaceKind.rawValue)"
            field.addChild(entity)
        }
    }
    private func aimCorridorShape(_ aim: RangeAimSolution, width: Double) -> TerrainRegionShape {
        func point(_ local: Vector3D) -> TerrainPoint2D {
            let world = aim.worldPosition(for: local)
            return TerrainPoint2D(world.x, world.y)
        }
        return .polygon(vertices: [
            point(Vector3D(0, -width, 0)),
            point(Vector3D(aim.distanceMeters, -width, 0)),
            point(Vector3D(aim.distanceMeters, width, 0)),
            point(Vector3D(0, width, 0))
        ])
    }
    private func distanceToAim(_ point: TerrainPoint2D, aim: RangeAimSolution) -> Double {
        let dx = aim.flagPositionMeters.x - aim.teeOriginMeters.x, dy = aim.flagPositionMeters.y - aim.teeOriginMeters.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return .infinity }
        let t = min(1, max(0, ((point.x - aim.teeOriginMeters.x) * dx + (point.y - aim.teeOriginMeters.y) * dy) / lengthSquared))
        return hypot(point.x - (aim.teeOriginMeters.x + t * dx), point.y - (aim.teeOriginMeters.y + t * dy))
    }
    private func makeTerrainMesh(_ patches: [RangeFlatTerrainPatch]) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for patch in patches {
            let offset = UInt32(positions.count)
            positions.append(contentsOf: patch.vertices.map { p in
                let rk = RangeRealityCoordinateAdapter.realityKitPosition(from: p)
                return SIMD3<Float>(Float(rk.x), Float(rk.y), Float(rk.z))
            })
            indices.append(contentsOf: patch.indices.map { $0 + offset })
        }
        guard !positions.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
    private func updateSelection(_ scene: RealityKit.Scene, manifest: RangeSceneManifest, target: RangeTarget) {
        guard let field = scene.findEntity(named: "range.debug.field") else { return }
        rebuildField(field, manifest: manifest, target: target)
    }

    private func makeTerrainMesh(_ terrainMesh: TerrainTriangleMesh) -> MeshResource? {
        let positions = terrainMesh.vertices.map { point in
            let rk = RangeRealityCoordinateAdapter.realityKitPosition(from: point)
            return SIMD3<Float>(Float(rk.x), Float(rk.y), Float(rk.z))
        }
        guard !positions.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(terrainMesh.indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    private func mountPortableAsset(in view: ARView, relativePath: String?, coordinator: Coordinator) {
        // A missing Flat package is a valid, explicit procedural generation.
        // Key that state as well: nil must not compare equal to the
        // coordinator's initial nil key or the fallback phase would never be
        // delivered to SwiftUI.
        let assetKey = "\(assetGeneration)|\(relativePath ?? "<procedural-fallback>")"
        guard coordinator.mountedAssetKey != assetKey else { return }
        coordinator.mountedAssetKey = assetKey
        coordinator.assetSubscription?.cancel()
        coordinator.assetSubscription = nil
        coordinator.assetRoot?.removeFromParent()
        coordinator.assetRoot = nil
        coordinator.assetMounted = false
        guard let relativePath else {
            // Flat Practice is intentionally a valid procedural fallback when
            // no authored asset exists. Report this asynchronously so a
            // UIView update never publishes SwiftUI state synchronously.
            notifyAssetReadiness(manifestID: manifest.id, state: .fallback)
            return
        }
        let path = relativePath as NSString
        let directory = path.deletingLastPathComponent
        let filename = path.lastPathComponent as NSString
        let resource = filename.deletingPathExtension
        guard let url = Bundle.main.url(forResource: resource,
                                         withExtension: filename.pathExtension,
                                         subdirectory: directory.isEmpty ? nil : directory) else {
            notifyAssetReadiness(manifestID: manifest.id, state: .failed)
            return
        }
        guard let anchor = view.scene.anchors.first else {
            notifyAssetReadiness(manifestID: manifest.id, state: .failed)
            return
        }
        let expectedAssetKey = assetKey
        notifyAssetReadiness(manifestID: manifest.id, state: .loading)
        let preloadScene: NortheastRangeSceneID?
        switch manifest.id {
        case RangeSceneManifest.northeastFlatPractice.id: preloadScene = .flatPractice
        case "ops.northeast.target.v1": preloadScene = .targetRange
        case "ops.northeast.challenge.v1": preloadScene = .challengeRange
        default: preloadScene = nil
        }
        let loadPublisher: AnyPublisher<Entity, Error> = preloadScene.flatMap { scene in
            assetPreloadSession?.publisher(for: scene, url: url)
        } ?? Entity.loadAsync(contentsOf: url).eraseToAnyPublisher()
        coordinator.assetSubscription = loadPublisher
            .receive(on: RunLoop.main)
            .sink(receiveCompletion: { [weak coordinator] completion in
                guard case .failure = completion,
                      coordinator?.mountedAssetKey == expectedAssetKey else { return }
                self.notifyAssetReadiness(manifestID: self.manifest.id, state: .failed)
            }, receiveValue: { [weak coordinator, weak anchor] root in
                guard let coordinator,
                      coordinator.mountedAssetKey == expectedAssetKey,
                      let anchor,
                      let anchorEntity = anchor as? AnchorEntity else { return }
                root.name = "range.portable.visualRoot"
                // The authored USDZ is already in RealityKit metres/Y-up with
                // the OPS->RealityKit conversion baked into its vertices.
                root.position = .zero
                self.prepareImportedFlagMaterials(in: root)
                self.hideProceduralCourse(on: anchorEntity)
                anchor.addChild(root)
                coordinator.assetRoot = root
                coordinator.assetMounted = true
                self.notifyAssetReadiness(manifestID: self.manifest.id, state: .mounted)
                self.scheduleValidationCapture(in: view, coordinator: coordinator)
            })
    }

    private func notifyAssetReadiness(manifestID: String, state: RangePortableAssetState) {
        // RealityKit can call the missing-resource branch while SwiftUI is in
        // updateUIView. Defer both legacy and phase-aware callbacks to the
        // next main-actor turn; generation/manifest guards live at the caller.
        DispatchQueue.main.async {
            self.onPortableAssetReadinessChange?(manifestID, state)
            switch state {
            case .mounted:
                self.onPortableAssetStateChange?(manifestID, true)
            case .failed:
                self.onPortableAssetStateChange?(manifestID, false)
            case .fallback, .loading:
                break
            }
        }
    }

    /// RealityKit currently imports the authored flag cloth with back-face
    /// culling even when the USD declares the plane double-sided. Preserve
    /// every authored material and only relax culling on the named cloth
    /// entities, which keeps the imported pole/cup ownership unchanged.
    private func prepareImportedFlagMaterials(in root: Entity) {
        var pending = [root]
        while let entity = pending.popLast() {
            pending.append(contentsOf: entity.children)
            guard entity.name.hasPrefix("Flag_"), entity.name.hasSuffix("_Fabric"),
                  var model = entity.components[ModelComponent.self] else { continue }
            model.materials = model.materials.map { material in
                if var pbr = material as? PhysicallyBasedMaterial {
                    pbr.faceCulling = .none
                    return pbr
                }
                if #available(iOS 18.0, *), var unlit = material as? UnlitMaterial {
                    unlit.faceCulling = .none
                    return unlit
                }
                return material
            }
            entity.components.set(model)
        }
    }

    /// Procedural geometry is useful while a package is absent, but an
    /// admitted USDZ owns the complete authored bay/course visual. Disable
    /// only the fallback course entities; the dynamic ball, peg, tracer and
    /// camera remain live and continue to use the shared OPS coordinates.
    private func hideProceduralCourse(on anchor: AnchorEntity) {
        for child in anchor.children {
            let name = child.name
            if name == "range.debug.field" ||
                name.hasPrefix("range.divider.") ||
                name.hasPrefix("range.stack.") ||
                name.hasPrefix("range.tree.") {
                child.isEnabled = false
            }
        }
    }

    /// Mount one shared, zero-centred authored golf ball for the selected
    /// Northeast viewport. The procedural sphere remains in place until the
    /// async resource arrives, and a missing/invalid bundle resource simply
    /// leaves that small fallback visible.
    private func mountGolfBall(in view: ARView, coordinator: Coordinator) {
        guard manifest.id.hasPrefix("ops.northeast.") else { return }
        guard coordinator.ballAssetManifestID != manifest.id else { return }
        coordinator.ballAssetManifestID = manifest.id
        coordinator.ballAssetSubscription?.cancel()
        coordinator.ballAssetSubscription = nil
        coordinator.ballAssetRoot?.removeFromParent()
        coordinator.ballAssetRoot = nil

        let relativePath = NortheastRangeSceneLoader.assetContract.golfBallRelativePath
        let expectedManifestID = manifest.id
        let path = relativePath as NSString
        let directory = path.deletingLastPathComponent
        let filename = path.lastPathComponent as NSString
        guard let url = Bundle.main.url(forResource: filename.deletingPathExtension,
                                        withExtension: filename.pathExtension,
                                        subdirectory: directory.isEmpty ? nil : directory),
              let anchor = view.scene.anchors.first else { return }
        coordinator.ballAssetSubscription = Entity.loadAsync(contentsOf: url)
            .receive(on: RunLoop.main)
            .sink(receiveCompletion: { _ in }, receiveValue: { [weak coordinator, weak anchor] root in
                guard let coordinator, coordinator.ballAssetManifestID == expectedManifestID,
                      let anchor,
                      let fallback = anchor.findEntity(named: "range.debug.ball") else { return }
                root.name = "range.debug.ball"
                // GolfBall.usdz is zero-centred; the fallback's sphere center
                // is already the correct RK location for the current tee/shot.
                root.position = fallback.position
                fallback.removeFromParent()
                anchor.addChild(root)
                coordinator.ballAssetRoot = root
            })
    }

    /// Segment entities are created only when the accepted playback identity
    /// changes. Timer ticks only toggle visibility, so the scene and tracer
    /// geometry remain stable during animation.
    private func rebuildTracer(_ scene: RealityKit.Scene,
                               frames: [TrajectoryPlaybackFrame],
                               cameraID: String,
                               coordinator: Coordinator) {
        coordinator.resetTracerCache()
        guard let tracer = scene.findEntity(named: "range.debug.tracer") else { return }
        tracer.children.removeAll()
        let launchAnchor = manifest.teeComplex.launchOriginMeters
        let presentedFrames = frames.map { frame in
            TrajectoryPlaybackFrame(timeSeconds: frame.timeSeconds,
                                    normalizedProgress: frame.normalizedProgress,
                                    positionMeters: RangeLaunchPresentation.opsPosition(frame: frame,
                                                                                       launchAnchor: launchAnchor,
                                                                                       club: launchClub),
                                    velocityMetersPerSecond: frame.velocityMetersPerSecond,
                                    angularVelocityRadiansPerSecond: frame.angularVelocityRadiansPerSecond,
                                    phase: frame.phase,
                                    surfaceKind: frame.surfaceKind,
                                    terrainRegionID: frame.terrainRegionID,
                                    interaction: frame.interaction)
        }
        // Build a joined tube from a bounded resample.  Each chunk contains
        // connected rings (no per-sample box seams), while the moving tip
        // below keeps reveal motion continuous between chunk thresholds.
        // 144 samples keep the curve smooth through bounce/contact joins while
        // the existing 16 chunks cap entity/draw-call growth. Overhead spans
        // hundreds of metres on a phone; its bounded wider radius prevents a
        // physically small tube from collapsing below a pixel without using a
        // separate screen-space overlay or changing the 3-D path/depth.
        let segments = RangeTracerPathBuilder.build(frames: presentedFrames, maxSegments: 220)
        let orange = material(.systemOrange, alpha: 0.98)
        let chunkCount = min(16, max(1, segments.count))
        let segmentStride = max(1, Int(ceil(Double(segments.count) / Double(chunkCount))))
        if let first = segments.first {
            coordinator.tracerRevealAnchors.append(realityKitSIMD(
                RangeRealityCoordinateAdapter.realityKitPosition(from: first.start)))
            coordinator.tracerRevealAnchorProgress.append(0)
        }
        for startIndex in stride(from: 0, to: segments.count, by: segmentStride) {
            let endIndex = min(segments.count, startIndex + segmentStride)
            let chunk = Array(segments[startIndex..<endIndex])
            guard let entity = tracerTubeEntity(chunk: chunk,
                                                material: orange,
                                                cameraID: cameraID,
                                                previousPoint: startIndex > 0 ? segments[startIndex - 1].start : nil,
                                                nextPoint: endIndex < segments.count ? segments[endIndex].end : nil) else { continue }
            entity.name = "range.tracer.chunk.\(coordinator.tracerEntities.count)"
            entity.isEnabled = false
            tracer.addChild(entity)
            coordinator.tracerThresholds.append(chunk.last?.normalizedProgress ?? 1)
            coordinator.tracerEntities.append(entity)

            // Keep a bounded set of two-point meshes for the one chunk that
            // is currently being revealed. The joined chunk remains the
            // steady-state representation once its threshold is crossed, so
            // the extra entities do not grow with the complete flight path.
            var partialEntities: [Entity] = []
            var partialProgress: [Double] = []
            partialEntities.reserveCapacity(chunk.count)
            partialProgress.reserveCapacity(chunk.count)
            for (offset, segment) in chunk.enumerated() {
                let globalIndex = startIndex + offset
                guard let partial = tracerTubeEntity(chunk: [segment],
                                                     material: orange,
                                                     cameraID: cameraID,
                                                     previousPoint: globalIndex > 0 ? segments[globalIndex - 1].start : nil,
                                                     nextPoint: globalIndex + 1 < segments.count ? segments[globalIndex + 1].end : nil) else { continue }
                partial.name = "range.tracer.partial.\(coordinator.tracerEntities.count - 1).\(offset)"
                partial.isEnabled = false
                tracer.addChild(partial)
                partialEntities.append(partial)
                partialProgress.append(segment.normalizedProgress)
            }
            coordinator.tracerPartialEntities.append(partialEntities)
            coordinator.tracerPartialProgress.append(partialProgress)
            coordinator.tracerChunkStartProgress.append(startIndex > 0 ? segments[startIndex - 1].normalizedProgress : 0)
        }
        // Keep a waypoint for every authoritative bounded segment, not just
        // each visible chunk. The live connector can then start at the last
        // presented waypoint, avoiding a long straight chord across a bounce
        // or contact while still keeping RealityKit draw calls bounded.
        for segment in segments {
            coordinator.tracerRevealAnchors.append(realityKitSIMD(
                RangeRealityCoordinateAdapter.realityKitPosition(from: segment.end)))
            coordinator.tracerRevealAnchorProgress.append(segment.normalizedProgress)
        }
        // A long overhead view compresses a physically tiny tube below a
        // pixel. Keep the normal 3-D tracer narrow, but give the overhead
        // path a bounded world-space radius that remains depth-correct.
        let tipRadius: Float = cameraID == "camera.overhead" ? 0.25 : 0.022
        let tip = ModelEntity(mesh: .generateSphere(radius: tipRadius), materials: [orange])
        tip.name = "range.tracer.tip"
        tip.isEnabled = false
        tracer.addChild(tip)
        coordinator.tracerTip = tip
        // Keep the moving bridge on the same iOS 17-compatible mesh path as
        // the joined tracer chunks. A generated cylinder is only available
        // on newer RealityKit SDKs and would make the shipping target
        // unavailable on supported phones.
        let unitTip = [RangeTracerSegment(start: Vector3D(0, 0, -0.5),
                                           end: Vector3D(0, 0, 0.5),
                                           normalizedProgress: 1)]
        if let tipSegment = tracerTubeEntity(chunk: unitTip,
                                             material: orange,
                                             cameraID: cameraID) {
            tipSegment.name = "range.tracer.tip-segment"
            tipSegment.isEnabled = false
            tracer.addChild(tipSegment)
            coordinator.tracerTipSegment = tipSegment
        }
    }

    private func tracerTubeEntity(chunk: [RangeTracerSegment],
                                  material: SimpleMaterial,
                                  cameraID: String,
                                  previousPoint: Vector3D? = nil,
                                  nextPoint: Vector3D? = nil) -> ModelEntity? {
        guard let first = chunk.first, !chunk.isEmpty else { return nil }
        let points = [first.start] + chunk.map(\.end)
        guard points.count >= 2 else { return nil }
        let sideCount = 8
        let radius: Float = cameraID == "camera.overhead" ? 0.25 : 0.022
        var vertices: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        for index in points.indices {
            let point = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: points[index]))
            let previous = index == points.startIndex
                ? (previousPoint ?? points[index])
                : points[index - 1]
            let next = index == points.index(before: points.endIndex)
                ? (nextPoint ?? points[index])
                : points[index + 1]
            let tangentVector = realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: next)) -
                realityKitSIMD(RangeRealityCoordinateAdapter.realityKitPosition(from: previous))
            let tangentLength = simd_length(tangentVector)
            guard tangentLength.isFinite, tangentLength > 1e-6 else { continue }
            let tangent = tangentVector / tangentLength
            let reference = abs(simd_dot(tangent, SIMD3<Float>(0, 1, 0))) > 0.9
                ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)
            let side = simd_normalize(simd_cross(tangent, reference))
            let binormal = simd_normalize(simd_cross(tangent, side))
            for ring in 0..<sideCount {
                let angle = (2 * Float.pi * Float(ring)) / Float(sideCount)
                let radial = cos(angle) * side + sin(angle) * binormal
                vertices.append(point + radial * radius)
                normals.append(radial)
            }
        }
        guard vertices.count == points.count * sideCount else { return nil }
        var indices: [UInt32] = []
        for ring in 0..<(points.count - 1) {
            for side in 0..<sideCount {
                let nextSide = (side + 1) % sideCount
                let a = UInt32(ring * sideCount + side)
                let b = UInt32(ring * sideCount + nextSide)
                let c = UInt32((ring + 1) * sideCount + side)
                let d = UInt32((ring + 1) * sideCount + nextSide)
                // The ring basis is outward-facing; keep the triangle winding
                // consistent so back-face culling does not turn the tracer
                // into a hollow/dark seam on one side of a bend.
                indices.append(contentsOf: [a, b, c, b, d, c])
            }
        }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(vertices)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        return ModelEntity(mesh: mesh, materials: [material])
    }

    private func updateTracerReveal(progress: Double, position: Vector3D?, coordinator: Coordinator) {
        let revealProgress = progress.isFinite ? progress : 0
        let targetCount = coordinator.tracerThresholds.prefix {
            $0 <= revealProgress + 1e-9
        }.count
        let previousCount = coordinator.revealedTracerCount
        if targetCount > previousCount {
            for index in previousCount..<min(targetCount, coordinator.tracerEntities.count) {
                if !coordinator.tracerEntities[index].isEnabled {
                    coordinator.tracerEntities[index].isEnabled = true
                }
                if coordinator.tracerPartialEntities.indices.contains(index) {
                    for partial in coordinator.tracerPartialEntities[index] where partial.isEnabled {
                        partial.isEnabled = false
                    }
                }
            }
        } else if targetCount < previousCount {
            for index in targetCount..<min(previousCount, coordinator.tracerEntities.count) {
                if coordinator.tracerEntities[index].isEnabled {
                    coordinator.tracerEntities[index].isEnabled = false
                }
            }
        }
        coordinator.revealedTracerCount = targetCount
        let activeChunk = targetCount < coordinator.tracerEntities.count ? targetCount : nil
        if coordinator.tracerActivePartialChunk != activeChunk {
            if let previousActive = coordinator.tracerActivePartialChunk,
               coordinator.tracerPartialEntities.indices.contains(previousActive) {
                for partial in coordinator.tracerPartialEntities[previousActive] where partial.isEnabled {
                    partial.isEnabled = false
                }
            }
            coordinator.tracerActivePartialChunk = activeChunk
        }
        if let activeChunk,
           coordinator.tracerPartialEntities.indices.contains(activeChunk) {
            let partials = coordinator.tracerPartialEntities[activeChunk]
            let progress = coordinator.tracerPartialProgress[activeChunk]
            let hasStarted = revealProgress >= coordinator.tracerChunkStartProgress[activeChunk] - 1e-9
            for partialIndex in partials.indices {
                let shouldEnable = hasStarted && progress[partialIndex] <= revealProgress + 1e-9
                if partials[partialIndex].isEnabled != shouldEnable {
                    partials[partialIndex].isEnabled = shouldEnable
                }
            }
        }
        if let tip = coordinator.tracerTip {
            tip.isEnabled = revealProgress > 0 && revealProgress < 1 && position != nil
            if let position { tip.position = realityKitSIMD(position) }
        }
        if let tipSegment = coordinator.tracerTipSegment,
           revealProgress > 0,
           revealProgress < 1,
           let position,
           let anchorIndex = coordinator.tracerRevealAnchorProgress.indices.last(where: {
               coordinator.tracerRevealAnchorProgress[$0] <= revealProgress + 1e-9
           }) {
            let source = coordinator.tracerRevealAnchors[anchorIndex]
            let destination = realityKitSIMD(position)
            let delta = destination - source
            let length = simd_length(delta)
            if length.isFinite, length > 0.0001 {
                tipSegment.isEnabled = true
                tipSegment.position = (source + destination) * 0.5
                tipSegment.orientation = tracerOrientation(from: SIMD3<Float>(0, 1, 0),
                                                           to: delta / length)
                tipSegment.scale = SIMD3<Float>(1, length, 1)
            } else {
                tipSegment.isEnabled = false
            }
        } else {
            coordinator.tracerTipSegment?.isEnabled = false
        }
    }

    private func tracerOrientation(from source: SIMD3<Float>, to destination: SIMD3<Float>) -> simd_quatf {
        let dot = max(-1, min(1, simd_dot(source, destination)))
        let axis = simd_cross(source, destination)
        let axisLength = simd_length(axis)
        if axisLength > 0.0001 {
            return simd_quatf(angle: acos(dot), axis: axis / axisLength)
        }
        return dot < 0 ? simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0)) : simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }
    private func updateQuality(_ scene: RealityKit.Scene, quality: RangeQualityProfile) {
        let count = quality.vegetationDensity < 0.5 ? 8 : quality.id == "balanced" ? 11 : 14
        for index in 0..<14 {
            let enabled = index < count
            for side in 0..<2 {
                scene.findEntity(named: "range.tree.trunk.\(index).\(side)")?.isEnabled = enabled
                scene.findEntity(named: "range.tree.canopy.\(index).\(side)")?.isEnabled = enabled
            }
        }
        for index in 0..<6 {
            let enabled = quality.vegetationDensity >= 0.5
            scene.findEntity(named: "range.tree.trunk.rear.\(index)")?.isEnabled = enabled
            scene.findEntity(named: "range.tree.canopy.rear.\(index)")?.isEnabled = enabled
            scene.findEntity(named: "range.tree.trunk.rear.far.\(index)")?.isEnabled = enabled
            scene.findEntity(named: "range.tree.canopy.rear.far.\(index)")?.isEnabled = enabled
        }
    }
    private func updateCueMaterials(_ scene: RealityKit.Scene, fade: Double, coordinator: Coordinator) {
        guard let field = scene.findEntity(named: "range.debug.field") else { return }
        for entity in field.children.compactMap({ $0 as? ModelEntity }) where entity.name.contains("aim-corridor") || entity.name.contains("selected-green") || entity.name.contains("selected-fringe") {
            let parts = entity.name.split(separator: ".")
            guard let rawKind = parts.last, let kind = GroundSurfaceKind(rawValue: String(rawKind)) else { continue }
            let role = entity.name.contains("aim-corridor") ? "aim" : entity.name.contains("selected-green") ? "green" : "fringe"
            let tint: UIColor = role == "fringe" ? .systemMint : .systemYellow
            let base = surfaceColor(kind)
            let amount = (role == "aim" ? 0.30 : role == "green" ? 0.16 : 0.10) * fade
            entity.model?.materials = [material(composedColor(base: base, tint: tint, alpha: amount), alpha: 1)]
        }
    }
    private func composedColor(base: UIColor, tint: UIColor?, alpha: Double) -> UIColor {
        guard let tint, alpha > 0 else { return base }
        var br: CGFloat = 1, bg: CGFloat = 1, bb: CGFloat = 1, ba: CGFloat = 1
        var tr: CGFloat = 1, tg: CGFloat = 1, tb: CGFloat = 1, ta: CGFloat = 1
        guard base.getRed(&br, green: &bg, blue: &bb, alpha: &ba), tint.getRed(&tr, green: &tg, blue: &tb, alpha: &ta) else { return base }
        let a = CGFloat(min(1, max(0, alpha)))
        return UIColor(red: br + (tr - br) * a, green: bg + (tg - bg) * a, blue: bb + (tb - bb) * a, alpha: 1)
    }
    private func surfaceColor(_ kind: GroundSurfaceKind) -> UIColor {
        switch kind { case .rough: return .systemTeal; case .fairway: return .systemGreen; case .fringe: return .systemMint; case .green: return UIColor(red: 0.15, green: 0.55, blue: 0.22, alpha: 1); case .sand: return .systemYellow; case .water: return .systemBlue }
    }
    private func flagColor(_ color: RangeFlagColor) -> UIColor {
        switch color { case .red: return .systemRed; case .white: return .white; case .blue: return .systemBlue; case .yellow: return .systemYellow; case .gold: return .systemOrange }
    }
}
