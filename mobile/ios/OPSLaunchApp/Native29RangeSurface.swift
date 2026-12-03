// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit
import RealityKit
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

/// The production Range surface for the sealed Native29 handoff.  It owns the
/// baked model's residency clock and RealityKit handoff while RangeView keeps
/// ownership of the existing header, HUD, controls, and orientation policy.
struct Native29RangeSurface: View {
    @ObservedObject var environment: AppEnvironment
    let target: RangeTarget
    let cameraID: String
    let quality: RangeQualityProfile
    /// RangeView's accepted-shot coordinator owns replay lifecycle and keeps
    /// the shot's original world aim. The baked renderer consumes this same
    /// playback rather than rebuilding or retargeting it.
    let playback: TrajectoryPlayback?
    let elapsedSeconds: Double
    let playbackToken: String?
    let playbackIntent: Native29PlaybackIntent
    let presentationMode: Native29RangePresentationMode
    let onAvailabilityChange: (Bool, String) -> Void
    let onContextChange: (Native29RangeSourceContext?) -> Void

    @StateObject private var sceneModel: RangeMobileSceneModel
    @Environment(\.displayScale) private var displayScale

    init(environment: AppEnvironment,
         target: RangeTarget,
         cameraID: String,
         quality: RangeQualityProfile,
         playback: TrajectoryPlayback? = nil,
         elapsedSeconds: Double = 0,
         playbackToken: String? = nil,
         playbackIntent: Native29PlaybackIntent = Native29PlaybackIntent(command: .reset, serial: 0),
         presentationMode: Native29RangePresentationMode = .production,
         onAvailabilityChange: @escaping (Bool, String) -> Void = { _, _ in },
         onContextChange: @escaping (Native29RangeSourceContext?) -> Void = { _ in }) {
        self.environment = environment
        self.target = target
        self.cameraID = cameraID
        self.quality = quality
        self.playback = playback
        self.elapsedSeconds = elapsedSeconds
        self.playbackToken = playbackToken
        self.playbackIntent = playbackIntent
        self.presentationMode = presentationMode
        self.onAvailabilityChange = onAvailabilityChange
        self.onContextChange = onContextChange
        _sceneModel = StateObject(wrappedValue: RangeMobileSceneModel(acceptedShot: environment.latestAcceptedShot,
                                                                        presentationMode: presentationMode))
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Group {
                    if #available(iOS 18.0, *) {
                    // Keep one representable mounted from preparation through
                    // reveal. The procedural viewport remains in front until
                    // the exact root receives UIKit acknowledgement, so ACK
                    // never causes SwiftUI to destroy one ARView and create a
                    // second one with a detached root.
                    ZStack {
                        fallbackContent
                            .opacity(sceneModel.isRenderReady ? 0 : 1)
                            .allowsHitTesting(!sceneModel.isRenderReady)
                            .accessibilityHidden(sceneModel.isRenderReady)
                        if sceneModel.native29PreparationReady || sceneModel.isRenderReady {
                            bakedContent
                                .opacity(sceneModel.isRenderReady ? 1 : 0.001)
                                .allowsHitTesting(sceneModel.isRenderReady)
                                .accessibilityHidden(!sceneModel.isRenderReady)
                        }
                    }
                    } else {
                        // Deployment 17 keeps the established procedural Range
                        // viewport. Native29 is unavailable on this OS, but a
                        // black error panel must never replace the usable scene.
                        fallbackContent
                    }
                }
#if DEBUG && targetEnvironment(simulator)
                if sceneModel.native29CameraAckWitnessEnabled {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("native29-validation-committed-camera")
                        .accessibilityLabel("Native29 committed camera")
                        .accessibilityValue(Text(sceneModel.native29CameraAckWitnessValue))
                        .allowsHitTesting(false)
                }
#endif
            }
            .onAppear {
                sceneModel.setViewport(size: geometry.size, scale: displayScale)
                syncTarget()
                sceneModel.setCamera(cameraID)
                sceneModel.setQuality(quality.id)
                sceneModel.setExternalPlayback(playback, elapsedSeconds: 0, token: playbackToken)
                sceneModel.setNativePlaybackCommand(playbackIntent.command)
                onContextChange(sceneModel.isRenderReady ? sceneModel.pairedContext : nil)
                reportAvailability()
            }
            .onChange(of: geometry.size) { _, value in
                sceneModel.setViewport(size: value, scale: displayScale)
            }
            .onChange(of: target.id) { _, _ in
                syncTarget()
                sceneModel.setExternalPlayback(playback, elapsedSeconds: elapsedSeconds, token: playbackToken)
            }
            .onChange(of: cameraID) { _, value in sceneModel.setCamera(value) }
            .onChange(of: quality.id) { _, value in sceneModel.setQuality(value) }
            .onChange(of: playback) { _, value in
                sceneModel.setExternalPlayback(value, elapsedSeconds: 0, token: playbackToken)
            }
            .onChange(of: playbackToken) { _, token in
                sceneModel.setExternalPlayback(playback, elapsedSeconds: 0, token: token)
            }
            .onChange(of: playbackIntent) { _, intent in
                sceneModel.setNativePlaybackCommand(intent.command)
            }
            .onChange(of: environment.latestAcceptedShot) { _, value in sceneModel.setAcceptedShot(value) }
            .onChange(of: sceneModel.isRenderReady) { _, value in
                onContextChange(value ? sceneModel.pairedContext : nil)
                reportAvailability()
            }
            // Observe only the authenticated, lightweight context identity.
            // The decoded manifest/physics pair remains owned by the model and
            // is handed to the host through the callback without asking
            // SwiftUI to compare its large value payload.
            .onChange(of: sceneModel.pairedContextIdentity) { _, _ in
                onContextChange(sceneModel.isRenderReady ? sceneModel.pairedContext : nil)
            }
            .onChange(of: sceneModel.assetStatus) { _, _ in reportAvailability() }
            .onChange(of: sceneModel.startupState) { _, _ in reportAvailability() }
            .onChange(of: sceneModel.qualityID) { _, _ in reportAvailability() }
            .onReceive(Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()) { now in
                sceneModel.tick(now: now)
            }
            .onDisappear {
                sceneModel.cancelForDismissal()
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var legacyContent: some View {
        RangeRealityView(frame: playback?.frames.last(where: { $0.timeSeconds <= elapsedSeconds }) ?? playback?.frames.first,
                          landingPosition: playback?.events.first(where: { $0.kind == .landing })?.positionMeters,
                          elapsedSeconds: elapsedSeconds,
                          target: target,
                          cameraID: cameraID,
                          quality: quality,
                          playbackToken: playbackToken,
                          tracerFrames: playback?.frames ?? [],
                          launchClub: environment.latestAcceptedShot?.analysisClubSnapshot
                            ?? environment.latestAcceptedShot.flatMap { shot in
                                ClubCatalog.allPresets.first(where: { $0.id == shot.clubID })
                            }
                            ?? environment.selectedClub)
    }

    @ViewBuilder
    private var fallbackContent: some View {
        if presentationMode == .diagnosticValidation {
            VStack(spacing: 10) {
                if sceneModel.startupState.isActive {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: sceneModel.startupState.isTerminal ? "exclamationmark.triangle" : "circle.dashed")
                        .font(.title2)
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                }
                Text("BLENDER VALIDATION · 33 approvals pending · \(sceneModel.qualityID.capitalized)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text(sceneModel.startupState.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                if sceneModel.startupState.isTerminal {
                    Text("Close validation and retry after choosing a compatible profile or corrected source package.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        } else {
            legacyContent
        }
    }

    private func reportAvailability() {
        let admitted = sceneModel.isRenderReady
        let status: String
        if presentationMode == .diagnosticValidation {
            let profile = sceneModel.qualityID.capitalized
            status = admitted
                ? "BLENDER VALIDATION · 33 approvals pending · \(profile) · terrain active"
                : "BLENDER VALIDATION · 33 approvals pending · \(profile) · \(sceneModel.startupState.statusMessage)"
        } else if #unavailable(iOS 26.0) {
            status = "Native29 visuals require iOS 26 compact runtime; paired legacy Range scene active"
        } else {
            status = admitted
                ? "Native29 terrain active"
                : "Native29 terrain unavailable; paired legacy Range scene active · \(sceneModel.assetStatus)"
        }
        onAvailabilityChange(admitted, status)
    }

    @ViewBuilder
    private var bakedContent: some View {
        if let root = sceneModel.bakedSceneRoot, let manifest = sceneModel.bakedManifest {
            let streamIDs = Set(sceneModel.instanceBatches.compactMap(\.compactStreamID))
            let compactBudget = streamIDs.compactMap { streamID in
                manifest.resources.first(where: { $0.id == streamID })?.turfSpatial?.maxResidentBytes
            }.min() ?? 0
            let sparseBudget = sceneModel.instanceBatches
                .filter { $0.isDynamicTurf && $0.compactStreamID == nil && $0.batchKey.hasPrefix("sparse:") }
                .reduce(Int64(0)) { $0 + max(0, $1.estimatedGPUBytes) }
#if DEBUG && targetEnvironment(simulator)
            let renderedCommitCallback: (RangeRenderHandoffToken, UInt64, Entity, (() -> [String: Any])?) -> Void = { token, attempt, root, actualGPUObservationProvider in
                sceneModel.acknowledgeRenderedCommit(token: token,
                                                      attempt: attempt,
                                                      root: root,
                                                      actualGPUObservationProvider: actualGPUObservationProvider)
            }
#else
            let renderedCommitCallback: (RangeRenderHandoffToken, UInt64, Entity) -> Void = { token, attempt, root in
                sceneModel.acknowledgeRenderedCommit(token: token,
                                                      attempt: attempt,
                                                      root: root)
            }
#endif
            RangeBakedRealityView(payload: Native29RangeRenderPayload(
                                      root: root,
                                      manifest: manifest,
                                      environment: sceneModel.bakedEnvironment,
                                      cameraSky: sceneModel.bakedCameraSky,
                                      lighting: sceneModel.bakedLighting,
                                      fieldConsumerReady: sceneModel.forestShadowFieldConsumerReady,
                                      instanceBatches: sceneModel.instanceBatches,
                                      templates: sceneModel.loadedTemplates,
                                      gpuBudgetBytes: compactBudget + sparseBudget,
                                      ordinaryDrawClassifierSelection: sceneModel.native29FloorOrdinaryDrawClassifierSelection),
                                  rootGeneration: sceneModel.bakedSceneGeneration,
                                  cameraSample: sceneModel.renderCameraSample,
                                  frame: sceneModel.frame(),
                                  tracerFrames: playback?.frames ?? [],
                                  traceToken: playbackToken,
                                  presentedNativeTime: sceneModel.elapsedSeconds,
                                  launchAnchorOPS: sceneModel.sceneManifest.launchAnchor.sourceLaunchSeatMeters ?? sceneModel.sceneManifest.launchAnchor.groundPositionMeters,
                                  ballRadiusMeters: sceneModel.sceneManifest.launchAnchor.ballRadiusMeters,
                                  cameraID: sceneModel.renderCameraID,
                                  target: sceneModel.renderTarget,
                                  renderAttemptSerial: sceneModel.renderAttemptSerial,
                                  onViewportChange: { sceneModel.setViewport(size: $0, scale: $1) },
                                  pendingRenderedCommit: sceneModel.pendingRenderedCommit,
                                  onUIKitPreflight: { root, generation, attempt, commit in
                                      sceneModel.preflightUIKitHandoff(root: root,
                                                                        rootGeneration: generation,
                                                                        attempt: attempt,
                                                                        offeredCommit: commit)
                                  },
                                  onUIKitHandoff: { token, attempt, root in
                                      sceneModel.recordUIKitHandoff(token: token, attempt: attempt, root: root)
                                  },
                                  onRenderedCommit: renderedCommitCallback,
                                  onGPUAdmissionFailure: { message, generation, attempt, failedRoot in
                                      sceneModel.acknowledgeGPUAdmissionFailure(message,
                                                                                  generation: generation,
                                                                                  attempt: attempt,
                                                                                  failedRoot: failedRoot)
                                  }
            )
#if DEBUG && targetEnvironment(simulator)
            // Attach the qualification witness to the committed Native29
            // RealityKit surface, rather than to the loading/status copy.
            // This is simulator-debug-only and does not change product UI or
            // the renderer's readiness/commit path.
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("native29-validation-viewport")
            .accessibilityValue(Text(sceneModel.isRenderReady ? "ready" : "not-ready"))
#endif
        } else if sceneModel.bakedManifest != nil {
            VStack(spacing: 8) {
                ProgressView()
                Text("Preparing Native29 scene…").font(.caption)
                Text(sceneModel.residencyStatus).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            visualUnavailable(sceneModel.assetStatus)
        }
    }

    private func syncTarget() {
        do {
            let mapped = try RangeTargetResolution.resolve(prior: target, in: sceneModel.sceneManifest.targets)
                ?? sceneModel.sceneManifest.targets.first
            if let mapped { sceneModel.setTarget(mapped) }
        } catch {
            // Keep the current selection if the incoming intent is ambiguous.
            // Context publication reports ambiguity through its failure path.
            return
        }
    }

    private func visualUnavailable(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.title)
                .accessibilityHidden(true)
            Text("Native29 visuals unavailable")
                .font(.headline)
            Text(message)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}
