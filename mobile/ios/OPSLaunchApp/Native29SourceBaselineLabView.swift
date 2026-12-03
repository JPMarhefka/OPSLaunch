// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import Combine
import CryptoKit
import Darwin
import Metal
import RealityKit
import simd
import SwiftUI
import UIKit
import OPSLaunchRangeRenderSupport

/// DEBUG-only, one-owner source baseline. This view deliberately does not
/// construct RangeResidencyPlanner decisions or reuse the normal Range root.
struct Native29SourceBaselineLabView: View {
    private let autoCapture: Bool
    @StateObject private var model: Native29SourceBaselineLabModel

    init(autoCapture: Bool = false) {
        self.autoCapture = autoCapture
        _model = StateObject(wrappedValue: Native29SourceBaselineLabModel(autoCapture: autoCapture))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                controls
                Native29SourceBaselineARView(model: model)
                    .frame(width: model.witnessMode == .fitted96 ? 96.0 / max(UIScreen.main.scale, 1) : nil,
                           height: model.witnessMode == .fitted96 ? 96.0 / max(UIScreen.main.scale, 1) : 320)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                evidence
            }
            .padding()
        }
        .scrollContentBackground(.hidden)
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("GN234 Source Baseline")
        .onDisappear { model.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Single canonical GN234 source tree")
                .font(.title3.weight(.semibold))
            Text("DEBUG diagnostic only · production admission remains blocked · one owner at a time")
                .font(.caption)
                .foregroundStyle(.secondary)
            if autoCapture {
                Text("Automatic capture is armed for the first ready renderer snapshot.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            switch model.state {
            case .loading:
                Label("Verifying source context and loading exact maps…", systemImage: "hourglass")
            case .ready:
                Label("Source baseline ready; capture is an output witness only.", systemImage: "checkmark.seal")
            case .capturing:
                Label("Saving renderer snapshot and evidence…", systemImage: "camera")
            case .captured(let path):
                Label("Snapshot saved: \(path.lastPathComponent)", systemImage: "checkmark.circle")
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            case .cancelled:
                Label("Baseline load cancelled.", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let contract = model.contract {
                Picker("Owner", selection: Binding(get: { model.ownerID }, set: model.selectOwner)) {
                    ForEach(contract.owners, id: \.id) { owner in
                        Text(owner.id.split(separator: ":").last.map(String.init) ?? owner.id)
                            .tag(owner.id)
                    }
                }
            }
            Picker("Camera witness", selection: Binding(get: { model.cameraID }, set: model.selectCamera)) {
                Text("Tee framing").tag("tee")
                Text("Overhead framing").tag("overhead")
            }
            Picker("Witness mode", selection: Binding(get: { model.witnessMode }, set: model.selectWitnessMode)) {
                Text("Fitted native 96×96").tag(Native29SourceBaselineWitnessMode.fitted96)
                Text("Scene framing").tag(Native29SourceBaselineWitnessMode.sceneFraming)
            }
            Picker("Random input", selection: Binding(get: { model.randomMode }, set: model.selectRandomMode)) {
                Text("Authored owner value").tag(Native29SourceBaselineRandomMode.authored)
                Text("Diagnostic endpoint 0").tag(Native29SourceBaselineRandomMode.endpoint0)
                Text("Diagnostic endpoint 1").tag(Native29SourceBaselineRandomMode.endpoint1)
            }
            Picker("Source profile", selection: Binding(get: { model.profileID }, set: model.selectProfile)) {
                Text("Performance source alias").tag("performance")
                Text("Balanced source alias").tag("balanced")
                Text("Quality source alias").tag("quality")
            }
            HStack {
                Button("Reload baseline") { model.reload() }
                    .buttonStyle(.bordered)
                Button("Capture PNG") { model.capture() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canCapture)
            }
            if model.capturedArtifacts.count == 2 {
                ShareLink(items: model.capturedArtifacts,
                          subject: Text("GN234 source baseline evidence"),
                          message: Text("PNG and JSON snapshot evidence")) {
                    Label("Share PNG + evidence JSON", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private var evidence: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Evidence limits").font(.headline)
            Text("The scene witness records the actual viewport and snapshot completion. UV1/tangent buffer visibility is reported only when public RealityKit inspection exposes it; producer metadata is never substituted for Apple readback.")
            Text("No full forest, reduced P/B candidate, moving trajectory, fixed-fan cards, or production/candidate admission is performed by this lab.")
            if let detail = model.evidenceStatus {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private enum Native29SourceBaselineRandomMode: String, CaseIterable, Hashable {
    case authored
    case endpoint0
    case endpoint1
}

private enum Native29SourceBaselineWitnessMode: String, CaseIterable, Hashable {
    case fitted96
    case sceneFraming
}

@MainActor
private final class Native29SourceBaselineLabModel: ObservableObject {
    enum State: Equatable {
        case loading
        case ready
        case capturing
        case captured(URL)
        case failed(String)
        case cancelled
    }

    let contract: Native29SourceBaselineContract?
    private let autoCapture: Bool
    @Published private(set) var state: State = .loading
    @Published private(set) var ownerID: String
    @Published private(set) var cameraID = "tee"
    @Published private(set) var witnessMode = Native29SourceBaselineWitnessMode.fitted96
    @Published private(set) var profileID = "quality"
    @Published private(set) var randomMode = Native29SourceBaselineRandomMode.authored
    @Published private(set) var evidenceStatus: String?
    @Published private(set) var capturedArtifacts: [URL] = []
    private var loadTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var session = Native29SourceBaselineSession()
    private var loader: RangeBundleAssetLoader?
    private var loadedResourceIDs = Set<String>()
    private var sourceEntity: Entity?
    private var sourceManifest: RangeBakedAssetManifest?
    private var sourceModelResourceID: String?
    private var entity: Entity?
    private var environment: EnvironmentResource?
    private var cameraPose: Native29SourceBaselineContract.FittedCamera?
    private var sun: Native29SourceBaselineContract.Sun?
    private var ownerTransformColumnMajor: [Double] = []
    private var matchedLeafSlots = 0
    private var modelEntityCount = 0
    /// Observations from imported RealityKit buffers; source metadata is
    /// emitted separately and never substituted for this readback.
    private var importedMeshInspection: [String: Any] = [:]
    private var texturePilotEvidence: [String: Any] = [:]
    private var diagnosticContractByteCount = 0
    private var diagnosticContractSHA256 = ""
    private weak var attachedView: ARView?
    private var installedGeneration: UInt64?
    private var deadlineTask: Task<Void, Never>?
    private var sceneUpdateSubscription: Cancellable?
    private weak var installedAnchor: AnchorEntity?
    private var readySceneUpdates = 0
    private var automaticCaptureArmed = false
    private var diagnosticRunID = UUID().uuidString.lowercased()
    private var progressEvents: [[String: Any]] = []

    init(autoCapture: Bool = false) {
        self.autoCapture = autoCapture
        contract = try? Native29SourceBaselineContract.loadBundled()
        ownerID = contract?.owners.first?.id ?? ""
        guard contract != nil else {
            state = .failed("Baseline contract unavailable or malformed.")
            recordProgress("contractFailed")
            return
        }
        reload()
    }

    var canCapture: Bool {
        guard case .ready = state else { return false }
        return viewIsReady && readySceneUpdates >= 2
    }

    /// These are observable CPU-side prerequisites, not a GPU/display ACK.
    private var viewIsReady: Bool {
        guard let view = attachedView,
              view.window?.windowScene?.activationState == .foregroundActive,
              installedGeneration == generation,
              let installedAnchor,
              view.scene.anchors.contains(where: { $0 === installedAnchor }),
              entity?.parent === installedAnchor else { return false }
        let pixels = [Int((view.bounds.width * view.contentScaleFactor).rounded()),
                      Int((view.bounds.height * view.contentScaleFactor).rounded())]
        return witnessMode == .fitted96 ? pixels == [96, 96] : pixels.allSatisfy { $0 > 0 }
    }

    func selectOwner(_ value: String) { guard ownerID != value else { return }; ownerID = value; refreshPresentation() }
    func selectCamera(_ value: String) { guard cameraID != value else { return }; cameraID = value; refreshPresentation() }
    func selectWitnessMode(_ value: Native29SourceBaselineWitnessMode) { guard witnessMode != value else { return }; witnessMode = value; refreshPresentation() }
    func selectProfile(_ value: String) { guard profileID != value else { return }; profileID = value; refreshPresentation() }
    func selectRandomMode(_ value: Native29SourceBaselineRandomMode) { guard randomMode != value else { return }; randomMode = value; refreshPresentation() }

    func reload() {
        guard let contract else {
            state = .failed("Baseline contract unavailable or malformed.")
            recordProgress("contractFailed")
            return
        }
        loadTask?.cancel()
        resetCaptureObservation()
        releaseResources()
        generation &+= 1
        let localGeneration = generation
        texturePilotEvidence = [:]
        beginDiagnosticRun()
        session.begin(ownerID: ownerID, cameraID: cameraID)
        state = .loading
        evidenceStatus = nil
        capturedArtifacts = []
        sourceEntity = nil
        sourceManifest = nil
        sourceModelResourceID = nil
        entity = nil
        environment = nil
        cameraPose = nil
        ownerTransformColumnMajor = []
        matchedLeafSlots = 0
        modelEntityCount = 0
        importedMeshInspection = [:]
        diagnosticContractByteCount = 0
        diagnosticContractSHA256 = ""
        recordProgress("contextLoading")
        scheduleDeadline(seconds: 180, expectedState: .loading, message: "Source load exceeded 180 seconds.")
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                guard #available(iOS 26.0, *) else {
                    throw Native29SourceBaselineLabError.unsupportedOS
                }
                let packageRoot: URL
                do {
                    packageRoot = try resolveNative29DiagnosticAssetLocation().packageRoot
                } catch {
                    throw Native29SourceBaselineLabError.missingAssets
                }
                let contextResult = await Native29DiagnosticContext.loadOffMain(rootPath: packageRoot.path)
                let context = try contextResult.get()
                try Task.checkCancellation()
                self.recordProgress("contextVerified")
                let failures = contract.validate(manifest: context.source.visualManifest)
                guard failures.isEmpty else { throw Native29SourceBaselineLabError.contractFailures(failures) }
                if let failure = contract.validateDiagnosticContract(byteCount: context.diagnosticContractByteCount,
                                                                     sha256: context.diagnosticContractSHA256) {
                    throw Native29SourceBaselineLabError.contractFailures([failure])
                }
                let manifest = context.source.visualManifest
                guard let prototype = manifest.prototypes.first(where: { $0.id == contract.prototypeID }),
                      let instance = manifest.cells.lazy.flatMap(\.instances).first(where: { $0.id == self.ownerID }),
                      let bounds = Self.transformedBounds(prototype: prototype, instance: instance),
                      let owner = contract.owners.first(where: { $0.id == self.ownerID }) else {
                    throw Native29SourceBaselineLabError.ownerUnavailable
                }
                let camera: Native29SourceBaselineContract.FittedCamera
                switch witnessMode {
                case .fitted96:
                    camera = try contract.fittedCamera(for: ownerID,
                                                       cameraID: cameraID,
                                                       boundsRK: bounds,
                                                       viewportPixels: SIMD2(96, 96),
                                                       paddingFraction: 0.10)
                case .sceneFraming:
                    camera = try contract.sourceCamera(for: ownerID, cameraID: cameraID)
                }
                let localLoader = RangeBundleAssetLoader(root: packageRoot, manifest: manifest)
                localLoader.setNative29DiagnosticPermit(context.permit)
                localLoader.onSourceBaselineTexturePilotEvidence = { [weak self] evidence in
                    guard let self, self.generation == localGeneration else { return }
                    self.texturePilotEvidence = evidence
                    self.recordProgress("texturePilotObservation")
                }
                var committed = false
                var retainedResourceIDs = Set<String>()
                defer {
                    if !committed {
                        for resourceID in retainedResourceIDs {
                            localLoader.release(resourceID: resourceID)
                        }
                    }
                }
                self.recordProgress("sourceModelAndMapsLoading")
                let loaded = try await localLoader.loadSourceBaseline(contract: contract, profileID: profileID)
                try Task.checkCancellation()
                self.recordProgress("sourceModelAndMapsLoaded")
                retainedResourceIDs = localLoader.loadedResourceIDs
                let requestedRandom: Double
                switch randomMode {
                case .authored: requestedRandom = owner.sourceRandom
                case .endpoint0: requestedRandom = try contract.diagnosticUniform(input: 0)
                case .endpoint1: requestedRandom = try contract.diagnosticUniform(input: 1)
                }
                guard let modelResourceID = contract.resolvedLOD(in: manifest, profileID: profileID)?.resourceID else {
                    throw Native29SourceBaselineLabError.ownerUnavailable
                }
                let bound = try localLoader.sourceBaselineEntity(loaded.entity,
                                                                  contract: contract,
                                                                  resourceID: modelResourceID,
                                                                  sourceRandom: requestedRandom,
                                                                  transformColumnMajor: instance.transformColumnMajor)
                guard !Task.isCancelled, self.generation == localGeneration else { return }
                self.loader = localLoader
                self.loadedResourceIDs = localLoader.loadedResourceIDs
                self.sourceEntity = loaded.entity
                self.sourceManifest = manifest
                self.sourceModelResourceID = modelResourceID
                self.entity = bound.entity
                self.environment = loaded.environment
                self.cameraPose = camera
                self.sun = contract.sun
                self.ownerTransformColumnMajor = instance.transformColumnMajor
                self.matchedLeafSlots = bound.matchedLeafSlots
                self.modelEntityCount = bound.modelEntityCount
                self.importedMeshInspection = Self.inspectImportedMesh(bound.entity)
                self.diagnosticContractByteCount = context.diagnosticContractByteCount
                self.diagnosticContractSHA256 = context.diagnosticContractSHA256
                self.session.finish(generation: self.session.generation)
                self.state = .ready
                self.scheduleDeadline(seconds: 30, expectedState: .ready, message: "Renderer attachment, layout, or scene updates unavailable after 30 seconds.")
                self.recordProgress("sourceReady")
                let witnessLabel = self.witnessMode == .fitted96 ? "fitted 96×96" : "scene framing"
                self.evidenceStatus = "owner=\(ownerID) · \(witnessLabel) · profile=\(profileID) · random=\(requestedRandom) · \(bound.matchedLeafSlots) leaf slots rebound"
                committed = true
                self.installIfAttached()
            } catch is CancellationError {
                guard self.generation == localGeneration else { return }
                if case .failed = self.state { return }
                self.state = .cancelled
                self.deadlineTask?.cancel()
                self.recordProgress("cancelled")
            } catch {
                guard self.generation == localGeneration else { return }
                self.session.fail(generation: self.session.generation, message: String(describing: error))
                self.state = .failed(Self.userMessage(error))
                self.deadlineTask?.cancel()
                self.recordProgress("failed")
            }
        }
    }

    /// Rebuilds only the selected owner/camera/random/profile presentation
    /// against the retained, validated context and leases. This prevents a
    /// normal picker change from repeating the 918-row closure scan and map
    /// decode that established the baseline.
    private func refreshPresentation() {
        guard let contract,
              let loader,
              let sourceManifest,
              let sourceEntity else { return }
        loadTask?.cancel()
        resetCaptureObservation()
        generation &+= 1
        let localGeneration = generation
        let previousResourceID = sourceModelResourceID
        beginDiagnosticRun()
        state = .loading
        recordProgress("presentationLoading")
        scheduleDeadline(seconds: 180, expectedState: .loading, message: "Source presentation load exceeded 180 seconds.")
        capturedArtifacts = []
        let nextOwnerID = ownerID
        let nextCameraID = cameraID
        let nextProfileID = profileID
        let nextWitnessMode = witnessMode
        let nextRandomMode = randomMode
        session.begin(ownerID: nextOwnerID, cameraID: nextCameraID)
        loadTask = Task { [weak self] in
            guard let self else { return }
            var newlyAcquiredResourceID: String?
            var committed = false
            defer {
                if !committed, let newlyAcquiredResourceID {
                    loader.release(resourceID: newlyAcquiredResourceID)
                }
            }
            do {
                try Task.checkCancellation()
                guard #available(iOS 26.0, *) else {
                    throw Native29SourceBaselineLabError.unsupportedOS
                }
                var selectedEntity = sourceEntity
                let selectedResourceID = try self.selectedResourceID(contract: contract,
                                                                            manifest: sourceManifest,
                                                                            profileID: nextProfileID)
                if selectedResourceID != previousResourceID {
                    let wasAlreadyLoaded = loader.loadedResourceIDs.contains(selectedResourceID)
                    selectedEntity = try await loader.loadSourceBaselineModel(resourceID: selectedResourceID)
                    if !wasAlreadyLoaded {
                        newlyAcquiredResourceID = selectedResourceID
                    }
                }
                guard let prototype = sourceManifest.prototypes.first(where: { $0.id == contract.prototypeID }),
                      let instance = sourceManifest.cells.lazy.flatMap(\.instances).first(where: { $0.id == nextOwnerID }),
                      let bounds = Self.transformedBounds(prototype: prototype, instance: instance),
                      let owner = contract.owners.first(where: { $0.id == nextOwnerID }) else {
                    throw Native29SourceBaselineLabError.ownerUnavailable
                }
                let pose: Native29SourceBaselineContract.FittedCamera
                switch nextWitnessMode {
                case .fitted96:
                    pose = try contract.fittedCamera(for: nextOwnerID, cameraID: nextCameraID, boundsRK: bounds, viewportPixels: SIMD2(96, 96), paddingFraction: 0.10)
                case .sceneFraming:
                    pose = try contract.sourceCamera(for: nextOwnerID, cameraID: nextCameraID)
                }
                let requestedRandom: Double
                switch nextRandomMode {
                case .authored: requestedRandom = owner.sourceRandom
                case .endpoint0: requestedRandom = try contract.diagnosticUniform(input: 0)
                case .endpoint1: requestedRandom = try contract.diagnosticUniform(input: 1)
                }
                let bound = try loader.sourceBaselineEntity(selectedEntity,
                                                             contract: contract,
                                                             resourceID: selectedResourceID,
                                                             sourceRandom: requestedRandom,
                                                             transformColumnMajor: instance.transformColumnMajor)
                guard !Task.isCancelled, self.generation == localGeneration else { return }
                self.sourceEntity = selectedEntity
                self.sourceModelResourceID = selectedResourceID
                self.loadedResourceIDs = loader.loadedResourceIDs
                self.entity = bound.entity
                self.cameraPose = pose
                self.ownerTransformColumnMajor = instance.transformColumnMajor
                self.matchedLeafSlots = bound.matchedLeafSlots
                self.modelEntityCount = bound.modelEntityCount
                self.importedMeshInspection = Self.inspectImportedMesh(bound.entity)
                self.session.finish(generation: self.session.generation)
                self.state = .ready
                self.scheduleDeadline(seconds: 30, expectedState: .ready, message: "Renderer attachment, layout, or scene updates unavailable after 30 seconds.")
                self.recordProgress("sourceReady")
                let witnessLabel = nextWitnessMode == .fitted96 ? "fitted 96×96" : "scene framing"
                self.evidenceStatus = "owner=\(nextOwnerID) · \(witnessLabel) · profile=\(nextProfileID) · random=\(requestedRandom) · \(bound.matchedLeafSlots) leaf slots rebound"
                self.installIfAttached()
                if let previousResourceID, previousResourceID != selectedResourceID {
                    loader.release(resourceID: previousResourceID)
                    self.loadedResourceIDs = loader.loadedResourceIDs
                }
                committed = true
            } catch is CancellationError {
                guard self.generation == localGeneration else { return }
                if case .failed = self.state { return }
                self.state = .cancelled
                self.deadlineTask?.cancel()
                self.recordProgress("cancelled")
            } catch {
                guard self.generation == localGeneration else { return }
                self.session.fail(generation: self.session.generation, message: String(describing: error))
                self.state = .failed(Self.userMessage(error))
                self.deadlineTask?.cancel()
                self.recordProgress("failed")
            }
        }
    }

    private func selectedResourceID(contract: Native29SourceBaselineContract,
                                    manifest: RangeBakedAssetManifest,
                                    profileID: String) throws -> String {
        guard let lod = contract.resolvedLOD(in: manifest, profileID: profileID) else {
            throw Native29SourceBaselineLabError.ownerUnavailable
        }
        return lod.resourceID
    }

    func cancel() {
        generation &+= 1
        loadTask?.cancel()
        loadTask = nil
        resetCaptureObservation()
        releaseResources()
        session.cancel()
        state = .cancelled
        recordProgress("cancelled")
        capturedArtifacts = []
        sourceEntity = nil
        sourceManifest = nil
        sourceModelResourceID = nil
        entity = nil
        environment = nil
        importedMeshInspection = [:]
        diagnosticContractByteCount = 0
        diagnosticContractSHA256 = ""
        installedGeneration = nil
        texturePilotEvidence = [:]
    }

    func attach(view: ARView) {
        if attachedView !== view {
            attachedView?.scene.anchors.removeAll()
            sceneUpdateSubscription?.cancel()
            installedGeneration = nil
            installedAnchor = nil
            readySceneUpdates = 0
            attachedView = view
            recordProgress("viewAttached")
        }
        installIfAttached()
    }

    func capture() {
        guard canCapture, let view = attachedView, let cameraPose, let contract else { return }
        deadlineTask?.cancel()
        automaticCaptureArmed = true
        let captureGeneration = generation
        let captureOwnerID = ownerID
        let captureCameraID = cameraID
        let captureWitnessMode = witnessMode
        let captureProfileID = profileID
        let captureRandomMode = randomMode
        state = .capturing
        recordProgress("snapshotRequested")
        scheduleDeadline(seconds: 30, expectedState: .capturing, message: "RealityKit snapshot callback exceeded 30 seconds.")
        view.snapshot(saveToHDR: false) { [weak self] image in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == captureGeneration,
                      self.ownerID == captureOwnerID,
                      self.cameraID == captureCameraID,
                      self.witnessMode == captureWitnessMode,
                      self.profileID == captureProfileID,
                      self.randomMode == captureRandomMode,
                      self.state == .capturing,
                      self.attachedView === view,
                      self.viewIsReady else { return }
                self.deadlineTask?.cancel()
                self.recordProgress("snapshotCallback")
                guard let image, let cgImage = image.cgImage, let data = image.pngData() else {
                    self.state = .failed("RealityKit snapshot returned no PNG bytes")
                    self.recordProgress("failed")
                    return
                }
                var captureDirectory: URL?
                do {
                    let actualPixels = [cgImage.width, cgImage.height]
                    if captureWitnessMode == .fitted96 && actualPixels != [96, 96] {
                        throw Native29SourceBaselineLabError.nativeViewportMismatch(expected: [96, 96], actual: actualPixels)
                    }
                    let root = try Self.evidenceRoot()
                    let captureID = self.diagnosticRunID
                    let directory = root.appendingPathComponent(captureID, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    captureDirectory = directory
                    let pngURL = directory.appendingPathComponent("snapshot.png")
                    let jsonURL = directory.appendingPathComponent("evidence.json")
                    let pngPartial = directory.appendingPathComponent("snapshot.png.partial")
                    let jsonPartial = directory.appendingPathComponent("evidence.json.partial")
                    try data.write(to: pngPartial, options: [.atomic])
                    guard !FileManager.default.fileExists(atPath: pngURL.path) else {
                        throw Native29SourceBaselineLabError.evidenceCollision
                    }
                    try FileManager.default.moveItem(at: pngPartial, to: pngURL)
                    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    let formatter = ISO8601DateFormatter()
                    formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate,
                                               .withColonSeparatorInTime, .withFractionalSeconds,
                                               .withTimeZone]
                    let capturedAt = formatter.string(from: Date())
                    let requestedRandom: Double
                    let randomEvidence: [String: Any]
                    switch captureRandomMode {
                    case .authored:
                        guard let owner = contract.owners.first(where: { $0.id == captureOwnerID }) else {
                            throw Native29SourceBaselineLabError.ownerUnavailable
                        }
                        let variant = try RangeTreeLeafMaterialVariant(sourceRandom: owner.sourceRandom)
                        requestedRandom = owner.sourceRandom
                        randomEvidence = ["mode": "authored", "ownerSourceRandom": owner.sourceRandom,
                                          "requestedInput": owner.sourceRandom, "bucket": variant.bucket,
                                          "midpoint": variant.sourceRandom, "token": variant.token]
                    case .endpoint0, .endpoint1:
                        let input = captureRandomMode == .endpoint0 ? 0 : 1
                        let requested = try contract.diagnosticUniform(input: input)
                        let variant = try RangeTreeLeafMaterialVariant(sourceRandom: requested)
                        requestedRandom = requested
                        randomEvidence = ["mode": captureRandomMode.rawValue, "diagnosticInput": input,
                                          "requestedInput": requested, "bucket": variant.bucket,
                                          "midpoint": variant.sourceRandom, "token": variant.token]
                    }
                    let viewportPixels = [Int(view.bounds.width * view.contentScaleFactor),
                                          Int(view.bounds.height * view.contentScaleFactor)]
                    let sourceBounds = self.currentSourceBounds ?? []
                    let transformedBounds = self.currentTransformedBounds ?? []
                    let cameraPayload: [String: Any] = [
                        "position": [cameraPose.position.x, cameraPose.position.y, cameraPose.position.z],
                        "lookAt": [cameraPose.lookAt.x, cameraPose.lookAt.y, cameraPose.lookAt.z],
                        "up": [cameraPose.up.x, cameraPose.up.y, cameraPose.up.z],
                        "verticalFOVDegrees": cameraPose.verticalFOVDegrees,
                        "nearMeters": cameraPose.nearMeters, "farMeters": cameraPose.farMeters,
                        "paddingFraction": cameraPose.paddingFraction,
                        "allEightCornersFit": cameraPose.allEightCornersFit,
                        "sourceCameraID": captureCameraID,
                        "sourceReferenceViewportPixels": [2622, 1206],
                        "sourceBounds": sourceBounds, "transformedBounds": transformedBounds,
                        "fitRule": captureWitnessMode == .fitted96
                            ? "source direction/roll/FOV; transformed bounds; 10% perspective padding; all eight corners"
                            : "hash-bound R4 source framing pose"
                    ]
                    let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
                    let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
                    let payload: [String: Any] = [
                        "schema": "Native29.SourceBaselineSnapshot.v75",
                        "scope": "DEBUG single-owner source baseline; no production admission",
                        "captureID": captureID, "capturedAt": capturedAt,
                        "generation": captureGeneration, "ownerID": captureOwnerID,
                        "cameraID": captureCameraID, "witnessMode": captureWitnessMode.rawValue,
                        "profileID": captureProfileID, "randomMode": captureRandomMode.rawValue,
                        "requestedRandom": requestedRandom,
                        "randomEvidence": randomEvidence,
                        "ownerTransformColumnMajor": self.ownerTransformColumnMajor,
                        "rootTransformApplied": true, "matchedLeafSlots": self.matchedLeafSlots,
                        "modelEntityCount": self.modelEntityCount,
                        "loadedResourceIDs": self.loadedResourceIDs.sorted(),
                        "loadedResourceCount": self.loadedResourceIDs.count,
                        "loadedResourceEvidence": self.loadedResourceEvidence(contract: contract),
                        "textureRepresentationEvidence": self.texturePilotEvidence,
                        "nativeViewportTargetPixels": captureWitnessMode == .fitted96 ? [96, 96] : NSNull(),
                        "viewportPixels": viewportPixels, "snapshotPixels": actualPixels,
                        "displayScale": view.contentScaleFactor, "pngSHA256": digest, "pngBytes": data.count,
                        "colorEncoding": "PNG bytes from UIImage; source color/extended-linear display conversion is not independently read back",
                        "importedMeshInspection": self.importedMeshInspection,
                        "sourceMeshMetadata": ["triangleCount": contract.sourceProof.triangleCount,
                                               "vertexCount": contract.sourceProof.vertexCount,
                                               "loopCount": contract.sourceProof.loopCount,
                                               "uvNames": contract.sourceUVNames],
                        "diagnosticContract": ["bytes": self.diagnosticContractByteCount,
                                               "sha256": self.diagnosticContractSHA256],
                        "v75Pins": ["inputSHA256": Native29SourceBaselineContract.expectedInputSHA256,
                                    "manifestSHA256": Native29SourceBaselineContract.expectedManifestSHA256,
                                    "physicsSHA256": Native29SourceBaselineContract.expectedPhysicsSHA256,
                                    "diagnosticContractSHA256": Native29SourceBaselineContract.expectedDiagnosticContractSHA256,
                                    "canonicalUSDZSHA256": Native29SourceBaselineContract.expectedCanonicalUSDZSHA256],
                        "materialEvidence": self.materialEvidence(contract: contract),
                        "environmentEvidence": self.environmentEvidence(contract: contract),
                        "snapshotAcknowledgment": "RealityKit snapshot completion callback; display/GPU presentation ACK not claimed",
                        "readySceneUpdateCount": self.readySceneUpdates,
                        "readinessObservation": "foreground window, native viewport, current root generation, two SceneEvents.Update callbacks; not GPU/display ACK",
                        "sourceManifestSHA256": Native29SourceBaselineContract.expectedManifestSHA256,
                        "physicsSHA256": Native29SourceBaselineContract.expectedPhysicsSHA256,
                        "canonicalUSDZSHA256": Native29SourceBaselineContract.expectedCanonicalUSDZSHA256,
                        "deviceOS": UIDevice.current.systemVersion,
                        "gpu": MTLCreateSystemDefaultDevice()?.name ?? "unavailable",
                        "app": ["version": appVersion, "build": appBuild, "deviceModel": UIDevice.current.model,
                                "hardwareIdentifier": Self.hardwareIdentifier(),
                                "os": UIDevice.current.systemVersion],
                        "cameraPose": cameraPayload,
                        "renderOptions": ["cameraMode": "nonAR", "automaticallyConfigureSession": false,
                                          "environmentIntensityExponent": contract.environment.intensityExponent,
                                          "environmentExposure": contract.environment.exposure,
                                          "environmentRotationEulerRadians": [contract.environment.rotationEulerRadians.x,
                                                                                contract.environment.rotationEulerRadians.y,
                                                                                contract.environment.rotationEulerRadians.z],
                                          "sunIdentity": self.sun?.identity ?? "unavailable",
                                          "sunDirectionRealityKit": self.sun.map { [$0.directionRealityKit.x, $0.directionRealityKit.y, $0.directionRealityKit.z] } ?? [],
                                          "sunRuntimeIntensity": self.sun?.runtimeDirectionalIntensity as Any],
                        "unknowns": ["RealityKit secondary UV is unobservable unless a distinct public semantic is present",
                                     "snapshot completion is not a display/GPU presentation ACK",
                                     "Apple appearance parity and full-scene admission remain unverified"]
                    ]
                    let preDigest = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
                    var finalPayload = payload
                    finalPayload["jsonContentSHA256"] = SHA256.hash(data: preDigest).map { String(format: "%02x", $0) }.joined()
                    finalPayload["jsonDigestScope"] = "canonical sorted JSON payload before jsonContentSHA256/jsonDigestScope fields"
                    let jsonData = try JSONSerialization.data(withJSONObject: finalPayload, options: [.prettyPrinted, .sortedKeys])
                    try jsonData.write(to: jsonPartial, options: [.atomic])
                    guard !FileManager.default.fileExists(atPath: jsonURL.path) else {
                        throw Native29SourceBaselineLabError.evidenceCollision
                    }
                    try FileManager.default.moveItem(at: jsonPartial, to: jsonURL)
                    guard FileManager.default.fileExists(atPath: pngURL.path),
                          FileManager.default.fileExists(atPath: jsonURL.path) else {
                        throw Native29SourceBaselineLabError.evidenceUnavailable
                    }
                    self.capturedArtifacts = [pngURL, jsonURL]
                    self.state = .captured(pngURL)
                    self.recordProgress("captured")
                    self.evidenceStatus = "PNG \(actualPixels[0])×\(actualPixels[1]) · SHA-256 \(digest) · evidence JSON \(jsonURL.lastPathComponent)"
                } catch {
                    if let captureDirectory {
                        for name in ["snapshot.png.partial", "evidence.json.partial", "snapshot.png", "evidence.json"] {
                            try? FileManager.default.removeItem(at: captureDirectory.appendingPathComponent(name))
                        }
                    }
                    self.state = .failed("Snapshot evidence write failed: \(error.localizedDescription)")
                    self.recordProgress("failed")
                }
            }
        }
    }

    private func installIfAttached() {
        guard let view = attachedView, case .ready = state, let entity, let environment, let cameraPose, let sunContract = sun else { return }
        guard installedGeneration != generation else { return }
        view.scene.anchors.removeAll()
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(entity)
        view.scene.addAnchor(anchor)
        view.environment.lighting.resource = environment
        guard let contract else { return }
        view.environment.lighting.intensityExponent = Float(contract.environment.intensityExponent + contract.environment.exposure)
        let sun = DirectionalLight()
        sun.name = "native29.source-baseline.sun"
        sun.light.color = .white
        sun.light.intensity = Float(sunContract.runtimeDirectionalIntensity)
        let direction = SIMD3<Float>(Float(sunContract.directionRealityKit.x), Float(sunContract.directionRealityKit.y), Float(sunContract.directionRealityKit.z))
        sun.look(at: .zero, from: -direction, upVector: SIMD3<Float>(0, 1, 0), relativeTo: nil)
        sun.shadow = DirectionalLightComponent.Shadow()
        anchor.addChild(sun)
        let camera = PerspectiveCamera()
        camera.name = "native29.source-baseline.camera"
        camera.position = SIMD3<Float>(Float(cameraPose.position.x), Float(cameraPose.position.y), Float(cameraPose.position.z))
        camera.look(at: SIMD3<Float>(Float(cameraPose.lookAt.x), Float(cameraPose.lookAt.y), Float(cameraPose.lookAt.z)),
                    from: camera.position,
                    upVector: SIMD3<Float>(Float(cameraPose.up.x), Float(cameraPose.up.y), Float(cameraPose.up.z)),
                    relativeTo: nil)
        camera.camera.near = Float(cameraPose.nearMeters)
        camera.camera.far = Float(cameraPose.farMeters)
        camera.camera.fieldOfViewInDegrees = Float(cameraPose.verticalFOVDegrees)
        if #available(iOS 18.0, *) { camera.camera.fieldOfViewOrientation = .vertical }
        anchor.addChild(camera)
        installedGeneration = generation
        installedAnchor = anchor
        readySceneUpdates = 0
        recordProgress("rootInstalled")
        let installed = generation
        sceneUpdateSubscription?.cancel()
        sceneUpdateSubscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self, weak view, weak anchor] _ in
            Task { @MainActor [weak self, weak view, weak anchor] in
                guard let self, let view, let anchor,
                      self.attachedView === view, self.installedAnchor === anchor,
                      self.generation == installed, self.state == .ready else { return }
                guard self.viewIsReady else { self.readySceneUpdates = 0; return }
                guard self.readySceneUpdates < 2 else { return }
                self.readySceneUpdates += 1
                if self.readySceneUpdates == 2 {
                    self.deadlineTask?.cancel()
                    self.sceneUpdateSubscription?.cancel()
                    self.objectWillChange.send()
                    self.recordProgress("snapshotPrerequisitesObserved")
                    self.scheduleAutomaticCaptureIfNeeded()
                }
            }
        }
        scheduleDeadline(seconds: 30, expectedState: .ready, message: "Renderer attachment, layout, or scene updates unavailable after 30 seconds.")
    }

    private func scheduleAutomaticCaptureIfNeeded() {
        guard autoCapture, !automaticCaptureArmed, canCapture else { return }
        capture()
    }

    private func resetCaptureObservation() {
        deadlineTask?.cancel()
        deadlineTask = nil
        sceneUpdateSubscription?.cancel()
        sceneUpdateSubscription = nil
        attachedView?.scene.anchors.removeAll()
        installedGeneration = nil
        installedAnchor = nil
        readySceneUpdates = 0
        automaticCaptureArmed = false
    }

    private func scheduleDeadline(seconds: UInt64, expectedState: State, message: String) {
        deadlineTask?.cancel()
        let pendingGeneration = generation
        deadlineTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            catch { return }
            guard let self, self.generation == pendingGeneration, self.state == expectedState else { return }
            self.loadTask?.cancel()
            self.sceneUpdateSubscription?.cancel()
            self.session.fail(generation: self.session.generation, message: message)
            self.state = .failed(message)
            self.recordProgress("timedOut")
        }
    }

    private func beginDiagnosticRun() {
        diagnosticRunID = UUID().uuidString.lowercased()
        progressEvents = []
        // Picker-only refreshes reuse the loaded representation. Retain its
        // identity/readback evidence; full reload and cancel clear it.
    }

    /// Persistent progress survives an interrupted process. It reports only
    /// observed stages and never stands in for PNG or renderer evidence.
    private func recordProgress(_ stage: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        progressEvents.append(["stage": stage, "at": timestamp])
        let failure: Any
        if case .failed(let message) = state { failure = message } else { failure = NSNull() }
        let view = attachedView
        let payload: [String: Any] = [
            "schema": "Native29.SourceBaselineProgress.v1", "runID": diagnosticRunID,
            "stage": stage, "generation": generation, "events": progressEvents,
            "autoCapture": autoCapture, "ownerID": ownerID, "cameraID": cameraID,
            "profileID": profileID, "witnessMode": witnessMode.rawValue,
            "failure": failure, "readySceneUpdateCount": readySceneUpdates,
            "viewAttachedToWindow": view?.window != nil,
            "viewportPoints": [Double(view?.bounds.width ?? 0), Double(view?.bounds.height ?? 0)],
            "contentScaleFactor": Double(view?.contentScaleFactor ?? 0),
            "installedGeneration": installedGeneration.map { $0 as Any } ?? NSNull(),
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "unknown",
            "appBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "unknown",
            "snapshotOrGPUSuccessClaimed": false,
            "textureRepresentationEvidence": texturePilotEvidence
        ]
        print("Native29SourceBaseline stage=\(stage) generation=\(generation) failure=\(failure)")
        do {
            let directory = try Self.evidenceRoot().appendingPathComponent(diagnosticRunID, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bytes = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            try bytes.write(to: directory.appendingPathComponent("status.json"), options: [.atomic])
        } catch {
            print("Native29SourceBaseline status write failed: \(error.localizedDescription)")
        }
    }

    private func releaseResources() {
        for resourceID in loadedResourceIDs { loader?.release(resourceID: resourceID) }
        loadedResourceIDs.removeAll()
        loader = nil
    }

    private var currentSourceBounds: [Double]? {
        guard let manifest = sourceManifest,
              let prototypeID = contract?.prototypeID,
              let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }) else { return nil }
        return [prototype.boundsMinimum.x, prototype.boundsMinimum.y, prototype.boundsMinimum.z,
                prototype.boundsMaximum.x, prototype.boundsMaximum.y, prototype.boundsMaximum.z]
    }

    private var currentTransformedBounds: [Double]? {
        guard let manifest = sourceManifest,
              let prototypeID = contract?.prototypeID,
              let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }),
              let instance = manifest.cells.lazy.flatMap(\.instances).first(where: { $0.id == self.ownerID }) else { return nil }
        return Self.transformedBounds(prototype: prototype, instance: instance)
    }

    private func materialEvidence(contract: Native29SourceBaselineContract) -> [[String: Any]] {
        contract.materials.map { material in
            ["id": material.id, "mode": material.mode, "opacityMode": material.opacityMode,
             "doubleSided": material.doubleSided, "mapResourceIDs": material.mapResourceIDs,
             "scalarParameters": material.scalarParameters, "slotBindings": material.slotBindings,
             "coordinates": material.coordinates.mapValues {
                ["uvName": $0.uvName, "uvIndex": $0.uvIndex, "tangentUVIndex": $0.tangentUVIndex,
                 "scale": $0.scale, "offset": $0.offset, "rotationRadians": $0.rotationRadians]
             }, "shaderRecipeID": material.shaderRecipeID ?? NSNull(),
             "shaderContractID": material.shaderContractID ?? NSNull(), "shaderProvenance": material.shaderProvenance]
        }
    }

    private func environmentEvidence(contract: Native29SourceBaselineContract) -> [String: Any] {
        let environment = contract.environment
        let runtimeResource = sourceManifest?.resources.first(where: { $0.id == environment.resourceID })
        return ["resourceID": environment.resourceID,
                "sourceProvenancePath": environment.path,
                "runtimePath": runtimeResource?.path ?? NSNull(),
                "runtimeSHA256": runtimeResource?.sha256 ?? NSNull(),
                "bytes": environment.bytes, "sha256": environment.sha256,
                "colorSpace": environment.colorSpace, "format": environment.format,
                "sourceStrength": environment.sourceStrength, "intensityExponent": environment.intensityExponent,
                "exposure": environment.exposure,
                "rotationEulerRadians": [environment.rotationEulerRadians.x,
                                          environment.rotationEulerRadians.y,
                                          environment.rotationEulerRadians.z]]
    }

    /// Joins the typed source contract to the manifest rows actually retained
    /// by this baseline load.  IDs alone are insufficient evidence: every
    /// selected map and model records its path, byte/hash identity and the
    /// manifest's decoded accounting without re-reading the large payloads.
    private func loadedResourceEvidence(contract: Native29SourceBaselineContract) -> [String: Any] {
        guard let manifest = sourceManifest else {
            return ["status": "source manifest unavailable"]
        }
        let textureIDs = Set(contract.materials.flatMap { $0.mapResourceIDs.values })
        let textures = contract.textures
            .filter { textureIDs.contains($0.id) }
            .map { texture in
                let manifestRow = manifest.resources.first(where: { $0.id == texture.id })
                return ["id": texture.id, "sourceProvenancePath": texture.path, "bytes": texture.bytes,
                        "sha256": texture.sha256, "semantic": texture.semantic,
                        "colorSpace": texture.colorSpace, "width": texture.width,
                        "height": texture.height,
                        "loaded": loadedResourceIDs.contains(texture.id),
                        "kind": manifestRow.map { String(describing: $0.kind) } ?? NSNull(),
                        "runtimePath": manifestRow?.path ?? NSNull(),
                        "runtimeSHA256": manifestRow?.sha256 ?? NSNull(),
                        "estimatedDecodedBytes": manifestRow.map { $0.estimatedDecodedBytes } ?? NSNull(),
                        "manifestTriangleCount": manifestRow.map { $0.triangleCount } ?? NSNull(),
                        "manifestSubmissionCount": manifestRow.map { $0.submissionCount } ?? NSNull()] as [String: Any]
            }
        let model = sourceModelResourceID.flatMap { id in
            manifest.resources.first(where: { $0.id == id }).map { resource in
                ["id": resource.id, "runtimePath": resource.path, "runtimeSHA256": resource.sha256,
                 "kind": String(describing: resource.kind),
                 "estimatedDecodedBytes": resource.estimatedDecodedBytes,
                 "triangleCount": resource.triangleCount,
                 "submissionCount": resource.submissionCount,
                 "loaded": loadedResourceIDs.contains(resource.id)] as [String: Any]
            }
        } ?? [:]
        return ["textureMaps": textures, "selectedModel": model,
                "environment": environmentEvidence(contract: contract)]
    }

    private static func hardwareIdentifier() -> String {
        var info = utsname()
        guard uname(&info) == 0 else { return "unavailable" }
        return Mirror(reflecting: info.machine).children.reduce(into: "") { result, child in
            guard let value = child.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
        }
    }

    private static func transformedBounds(prototype: RangeBakedPrototype, instance: RangeBakedInstance) -> [Double]? {
        guard instance.transformColumnMajor.count == 16,
              instance.transformColumnMajor.allSatisfy(\.isFinite) else { return nil }
        let matrix = simd_double4x4(columns: (
            SIMD4(instance.transformColumnMajor[0], instance.transformColumnMajor[1], instance.transformColumnMajor[2], instance.transformColumnMajor[3]),
            SIMD4(instance.transformColumnMajor[4], instance.transformColumnMajor[5], instance.transformColumnMajor[6], instance.transformColumnMajor[7]),
            SIMD4(instance.transformColumnMajor[8], instance.transformColumnMajor[9], instance.transformColumnMajor[10], instance.transformColumnMajor[11]),
            SIMD4(instance.transformColumnMajor[12], instance.transformColumnMajor[13], instance.transformColumnMajor[14], instance.transformColumnMajor[15])))
        let low = prototype.boundsMinimum
        let high = prototype.boundsMaximum
        var minimum = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maximum = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        for x in [low.x, high.x] { for y in [low.y, high.y] { for z in [low.z, high.z] {
            let point = matrix * SIMD4<Double>(x, y, z, 1)
            guard point.w.isFinite, abs(point.w) > 1e-12 else { return nil }
            let value = SIMD3<Double>(point.x / point.w, point.y / point.w, point.z / point.w)
            minimum = simd_min(minimum, value); maximum = simd_max(maximum, value)
        }}}
        return [minimum.x, minimum.y, minimum.z, maximum.x, maximum.y, maximum.z]
    }

    private static func inspectImportedMesh(_ root: Entity) -> [String: Any] {
        var entities: [ModelEntity] = []
        func visit(_ entity: Entity) {
            if let model = entity as? ModelEntity { entities.append(model) }
            for child in entity.children { visit(child) }
        }
        visit(root)
        var modelRows: [[String: Any]] = []
        for (entityIndex, modelEntity) in entities.enumerated() {
            guard let model = modelEntity.model else { continue }
            var meshRows: [[String: Any]] = []
            for meshModel in model.mesh.contents.models {
                var partRows: [[String: Any]] = []
                for part in meshModel.parts {
                    var bufferRows: [[String: Any]] = []
                    func row(_ name: String, semantic: String, count: Int, rate: String, finite: Int, elementType: String) {
                        bufferRows.append(["name": name, "semantic": semantic, "count": count, "rate": rate,
                                           "finiteCount": finite,
                                           "finiteRate": count == 0 ? NSNull() : Double(finite) / Double(count),
                                           "elementType": elementType])
                    }
                    let positions = part.positions
                    row("positions", semantic: MeshBuffers.positions.id.description, count: positions.count,
                        rate: String(describing: positions.rate),
                        finite: positions.elements.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }.count,
                        elementType: "simd3Float")
                    if let normals = part.normals {
                        row("normals", semantic: MeshBuffers.normals.id.description, count: normals.count,
                            rate: String(describing: normals.rate),
                            finite: normals.elements.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }.count,
                            elementType: "simd3Float")
                    }
                    if let tangents = part.tangents {
                        row("tangents", semantic: MeshBuffers.tangents.id.description, count: tangents.count,
                            rate: String(describing: tangents.rate),
                            finite: tangents.elements.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }.count,
                            elementType: "simd3Float")
                    }
                    if let coordinates = part.textureCoordinates {
                        row("textureCoordinates", semantic: MeshBuffers.textureCoordinates.id.description, count: coordinates.count,
                            rate: String(describing: coordinates.rate),
                            finite: coordinates.elements.filter { $0.x.isFinite && $0.y.isFinite }.count,
                            elementType: "simd2Float")
                    }
                    let customUVNames = part.buffers.keys
                        .filter { id in
                            id != MeshBuffers.positions.id && id != MeshBuffers.normals.id &&
                            id != MeshBuffers.tangents.id && id != MeshBuffers.textureCoordinates.id &&
                            (id.name.localizedCaseInsensitiveContains("uv") || id.name.localizedCaseInsensitiveContains("tex"))
                        }
                        .map(\.name).sorted()
                    partRows.append(["id": part.id, "materialIndex": part.materialIndex,
                                     "buffers": bufferRows,
                                     "customUVSemanticNames": customUVNames,
                                     "secondaryUVObservation": customUVNames.isEmpty ? "unobservable" : customUVNames])
                }
                meshRows.append(["id": meshModel.id, "parts": partRows])
            }
            modelRows.append(["entityIndex": entityIndex, "entityName": modelEntity.name, "models": meshRows])
        }
        return ["modelEntityCount": entities.count, "models": modelRows,
                "observationSource": "RealityKit MeshResource.contents.models.parts and public typed buffers",
                "secondaryUVUnknownWhenNoDistinctPublicSemantic": true]
    }

    private static func evidenceRoot() throws -> URL {
        guard let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw Native29SourceBaselineLabError.evidenceUnavailable
        }
        let root = base.appendingPathComponent("Native29SourceBaseline", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func userMessage(_ error: Error) -> String {
        if let error = error as? Native29SourceBaselineLabError { return error.localizedDescription }
        return "Source baseline unavailable: \(error.localizedDescription)"
    }

    deinit {
        loadTask?.cancel()
        deadlineTask?.cancel()
        sceneUpdateSubscription?.cancel()
    }
}

private enum Native29SourceBaselineLabError: LocalizedError {
    case unsupportedOS
    case missingAssets
    case contractFailures([Native29SourceBaselineContract.ValidationFailure])
    case ownerUnavailable
    case nativeViewportMismatch(expected: [Int], actual: [Int])
    case evidenceUnavailable
    case evidenceCollision

    var errorDescription: String? {
        switch self {
        case .unsupportedOS: return "GN234 source baseline requires iOS 26 or newer."
        case .missingAssets: return "Native29 diagnostic package is not bundled in this build."
        case .contractFailures(let failures): return "Pinned source context rejected baseline: \(failures)."
        case .ownerUnavailable: return "Selected source owner or sealed prototype bounds are unavailable."
        case .nativeViewportMismatch(let expected, let actual): return "Fitted witness requires \(expected[0])×\(expected[1]) physical pixels; renderer returned \(actual[0])×\(actual[1])."
        case .evidenceUnavailable: return "The app's document directory is unavailable for baseline evidence."
        case .evidenceCollision: return "The source-baseline evidence path already exists; no capture was overwritten."
        }
    }
}

private struct Native29SourceBaselineARView: UIViewRepresentable {
    @ObservedObject var model: Native29SourceBaselineLabModel

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        view.cameraMode = .nonAR
        view.automaticallyConfigureSession = false
        context.coordinator.view = view
        model.attach(view: view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        model.attach(view: view)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { weak var view: ARView? }
}

/// DEBUG-only Water2 attribute association witness.  This deliberately lives
/// beside the existing baseline lab so it inherits the same non-AR view,
/// generation, cancellation and document-output conventions without adding a
/// second renderer or production admission path.
struct Native29WaterUVProbeLabView: View {
    private let autoCapture: Bool
    @StateObject private var model: Native29WaterUVProbeLabModel

    init(autoCapture: Bool = false) {
        self.autoCapture = autoCapture
        _model = StateObject(wrappedValue: Native29WaterUVProbeLabModel(autoCapture: autoCapture))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Water2 UV association probe").font(.title3.weight(.semibold))
            Text("DEBUG only · UV1.x versus normalized UV0.x · four captures · no source or geometry export")
                .font(.caption).foregroundStyle(.secondary)
            switch model.state {
            case .loading: Label("Verifying pinned Water2 carriers and importing…", systemImage: "hourglass")
            case .ready: Label("Probe ready; actual imported attributes remain in memory only.", systemImage: "checkmark.seal")
            case .capturing: Label("Capturing the next owner/mode snapshot…", systemImage: "camera")
            case .finished: Label("Probe completed; inspect scalar evidence and four PNGs.", systemImage: "checkmark.circle")
            case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            case .cancelled: Label("Water2 probe cancelled.", systemImage: "pause.circle").foregroundStyle(.secondary)
            }
            Native29WaterUVProbeARView(model: model)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let status = model.status { Text(status).font(.caption).foregroundStyle(.secondary) }
            Button(autoCapture ? "Automatic capture armed" : "Capture four Water2 views") { model.capture() }
                .buttonStyle(.borderedProminent).disabled(!model.canCapture)
        }
        .padding()
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("Water2 UV Probe")
        .onDisappear { model.cancel() }
    }
}

private enum Native29WaterUVProbeConstants {
    static let maximumTriangleVisits = 25_000_000
    static let maximumReferenceTriangleVisits = 8_000_000
}

@MainActor
private final class Native29WaterUVProbeLabModel: ObservableObject {
    enum State: Equatable { case loading, ready, capturing, finished, failed(String), cancelled }
    struct Input: Sendable {
        let ownerID: String
        let prototypeID: String
        let modelID: String
        let path: String
        let bytes: Int
        let sha256: String
        let uv1MultisetSHA256: String
    }
    private static let inputs = [
        Input(ownerID: "obj-coastaloceansurface-0612", prototypeID: "prototype-0f6ad4dd0c9d7140", modelID: "model-prototype-0f6ad4dd0c9d7140",
              path: "models/usdz/non_gn/prototype-0f6ad4dd0c9d7140-water-depth.usdz", bytes: 4_636_289,
              sha256: "4caebeb40a8aaf51d7e460d1957227077c8adcf8a6cb75c5eb938d19a17ab657",
              uv1MultisetSHA256: "744196230ab9f062c87dc77966b2371d70aebc3b2150af1e148142807d7137a0"),
        Input(ownerID: "obj-coastalsouthoceansurface-2137", prototypeID: "prototype-ee48fecd894d2edb", modelID: "model-prototype-ee48fecd894d2edb",
              path: "models/usdz/non_gn/prototype-ee48fecd894d2edb-water-depth.usdz", bytes: 4_636_523,
              sha256: "cc0033f0ff8ba0f641f4b83740c3d782413800af7ab856bbca706572e2dd3dd4",
              uv1MultisetSHA256: "05744638de44edf522beabbc0529dc4839d02a193b70346081893f13605d5e6c")
    ]
    private static let gridColumns = 16
    private static let gridRows = 12
    private static let maximumTriangleVisits = Native29WaterUVProbeConstants.maximumTriangleVisits
    private static let referenceGridColumns = 8
    private static let referenceGridRows = 6
    private static let maximumSnapshotLongEdge = 2_048
    private static let maximumPNGBytes = 4 * 1024 * 1024
    private static let maximumAggregatePNGBytes = 16 * 1024 * 1024
    private static let maximumResultJSONBytes = 256 * 1024
    private static let probeDeadlineSeconds: TimeInterval = 180

    private struct ImportedPart: @unchecked Sendable {
        let positions: [SIMD3<Float>]
        let indices: [Int]
        let uv0: [SIMD2<Float>]
        let uv1: [SIMD2<Float>]
        let transform: simd_float4x4
        let transformSHA256: String
    }
    private struct OwnerGeometry: @unchecked Sendable {
        let parts: [ImportedPart]
        let triangleCount: Int
        let vertexCount: Int
        let uv0Minimum: Float
        let uv0Maximum: Float
        let uv1Minimum: Float
        let uv1Maximum: Float
        let uv1FiniteCount: Int
        let uv1MultisetSHA256: String
        let boundsMinimum: SIMD3<Float>
        let boundsMaximum: SIMD3<Float>
        let json: [String: Any]
    }
    private struct ImportedOwner: @unchecked Sendable {
        let input: Input
        let entity: Entity
        let geometry: OwnerGeometry
    }
    private struct CandidateRay: Sendable {
        let point: CGPoint
        let ray: Native29WaterUVProbeRay
    }
    /// Compact detached-worker representation.  Keeping one six-array
    /// `Native29WaterUVProbeTriangle` per imported face would allocate hundreds
    /// of thousands of small arrays before the bounded ray scan even began.
    /// The worker retains the actual transformed values as scalar fields and
    /// materializes the public array form only for selected witnesses.
    private struct WorkerTriangle: @unchecked Sendable {
        let p0: SIMD3<Float>
        let p1: SIMD3<Float>
        let p2: SIMD3<Float>
        let uv00: SIMD2<Float>
        let uv01: SIMD2<Float>
        let uv02: SIMD2<Float>
        let uv10: SIMD2<Float>
        let uv11: SIMD2<Float>
        let uv12: SIMD2<Float>

        var probeTriangle: Native29WaterUVProbeTriangle {
            Native29WaterUVProbeTriangle(positions: [p0, p1, p2],
                                         uv0: [uv00, uv01, uv02],
                                         uv1: [uv10, uv11, uv12])
        }
    }
    private struct WorkerHit: @unchecked Sendable {
        let hit: Native29WaterUVProbeHit
        let triangle: WorkerTriangle
    }
    private struct Witness: @unchecked Sendable {
        let point: CGPoint
        let hit: Native29WaterUVProbeHit
        let triangle: Native29WaterUVProbeTriangle
        let uv1Category: Int
        let uv0Category: Int
    }
    private struct Selection: @unchecked Sendable {
        let triangles: [WorkerTriangle]
        let witnesses: [Witness]
        let candidateRays: Int
        let triangleVisits: Int
        let uv1Categories: [Int]
        let uv0Categories: [Int]
        let distinguishingPairs: Int
    }
    private struct ReferencePatch: Sendable {
        let category: Int
        let center: SIMD3<Float>
        let screenPoint: CGPoint
    }
    private struct ReferenceRayGroup: Sendable {
        let patch: ReferencePatch
        let rays: [Native29WaterUVProbeRay]
    }
    private struct WitnessRayGroup: Sendable {
        let expectedCategory: Int
        let rays: [Native29WaterUVProbeRay]
    }
    private struct PixelFrame {
        let bytes: [UInt8]
        let width: Int
        let height: Int
        let scale: CGFloat
        let orientation: Int
        let pointSize: CGSize

        func sample(point: CGPoint, viewport: CGRect) throws -> [SIMD4<Float>] {
            let sample = try sampleAndPoints(point: point, viewport: viewport)
            return sample.pixels
        }

        func samplePoints(point: CGPoint, viewport: CGRect) throws -> [CGPoint] {
            let sample = try sampleAndPoints(point: point, viewport: viewport)
            return sample.points
        }

        private func sampleAndPoints(point: CGPoint, viewport: CGRect) throws -> (pixels: [SIMD4<Float>], points: [CGPoint]) {
            guard viewport.width > 0, viewport.height > 0, viewport.contains(point),
                  pointSize.width > 0, pointSize.height > 0, scale.isFinite, scale > 0,
                  abs(CGFloat(width) - (pointSize.width * scale).rounded()) <= 1,
                  abs(CGFloat(height) - (pointSize.height * scale).rounded()) <= 1 else {
                throw Native29WaterUVProbeError.controlInvalid("sample-out-of-frame")
            }
            let u = (point.x - viewport.minX) / viewport.width
            let v = (point.y - viewport.minY) / viewport.height
            // ARView.project returns points in the view's point coordinate
            // space. Convert to the canonicalized UIImage's point space first,
            // then apply UIImage.scale; orientation was made `.up` by decode.
            let imagePoint = CGPoint(x: u * pointSize.width, y: v * pointSize.height)
            let cx = min(width - 1, max(0, Int((imagePoint.x * scale).rounded())))
            let cy = min(height - 1, max(0, Int((imagePoint.y * scale).rounded())))
            var pixels: [SIMD4<Float>] = []
            var points: [CGPoint] = []
            for y in max(0, cy - 1)...min(height - 1, cy + 1) {
                for x in max(0, cx - 1)...min(width - 1, cx + 1) {
                    let offset = (y * width + x) * 4
                    guard offset + 3 < bytes.count else { throw Native29WaterUVProbeError.snapshotUnavailable }
                    let value = SIMD4<Float>(Float(bytes[offset]) / 255,
                                              Float(bytes[offset + 1]) / 255,
                                              Float(bytes[offset + 2]) / 255,
                                              Float(bytes[offset + 3]) / 255)
                    guard value.w >= 0.5 else { throw Native29WaterUVProbeError.controlInvalid("transparent-sample") }
                    pixels.append(value)
                    // Convert each actual sampled pixel center back to a view
                    // point so CPU visibility/category checks cover every
                    // measured pixel rather than only the projected witness.
                    let sampledImagePoint = CGPoint(x: (CGFloat(x) + 0.5) / scale,
                                                    y: (CGFloat(y) + 0.5) / scale)
                    points.append(CGPoint(x: viewport.minX + sampledImagePoint.x / pointSize.width * viewport.width,
                                          y: viewport.minY + sampledImagePoint.y / pointSize.height * viewport.height))
                }
            }
            guard !pixels.isEmpty else { throw Native29WaterUVProbeError.controlInvalid("empty-sample") }
            for channel in 0..<4 {
                let values = pixels.map { $0[channel] }
                guard values.max()! - values.min()! <= Native29WaterUVProbeMath.pixelChannelTolerance else {
                    throw Native29WaterUVProbeError.controlInvalid("unstable-sample")
                }
            }
            return (pixels, points)
        }
    }

    private let autoCapture: Bool
    private let probeDeadline: Date
    @Published private(set) var state: State = .loading
    @Published private(set) var status: String?
    private weak var attachedView: ARView?
    private var owners: [String: ImportedOwner] = [:]
    private var context: Native29DiagnosticContext?
    private var generation: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var anchor: AnchorEntity?
    private var camera: PerspectiveCamera?
    private var sceneModel: Entity?
    private var currentOwnerID: String?
    private var sceneSubscription: Cancellable?
    private var readyUpdates = 0
    private var evidence: [[String: Any]] = []
    private var expected: [String: Any] = [:]
    private var evidenceDirectory: URL?
    private var aggregatePNGBytes = 0

    init(autoCapture: Bool) {
        self.autoCapture = autoCapture
        self.probeDeadline = Date().addingTimeInterval(Native29WaterUVProbeLabModel.probeDeadlineSeconds)
        load()
    }

    var canCapture: Bool { state == .ready && attachedView != nil && readyUpdates >= 2 && owners.count == Self.inputs.count }

    func attach(view: ARView) {
        attachedView = view
        installSceneIfReady()
    }

    func cancel() {
        generation &+= 1
        loadTask?.cancel(); loadTask = nil
        captureTask?.cancel(); captureTask = nil
        sceneSubscription?.cancel(); sceneSubscription = nil
        attachedView?.scene.anchors.removeAll()
        anchor = nil; camera = nil; sceneModel = nil; currentOwnerID = nil
        owners.removeAll(); context = nil
        if state != .finished { state = .cancelled }
        writeEvidence()
    }

    func capture() {
        guard canCapture, captureTask == nil else { return }
        guard Date() < probeDeadline else { fail(Native29WaterUVProbeError.deadline); return }
        state = .capturing
        let localGeneration = generation
        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                for input in Self.inputs {
                    try self.checkLive(localGeneration)
                    guard let owner = self.owners[input.ownerID] else { throw Native29WaterUVProbeError.ownerMissing(input.ownerID) }
                    try self.installOwner(owner, generation: localGeneration)
                    try await self.waitForSceneReady(localGeneration)
                    let selection = try await self.selectWitnesses(owner: owner, generation: localGeneration)
                    guard selection.uv1Categories.count >= 2, selection.distinguishingPairs >= 2 else {
                        throw Native29WaterUVProbeError.cpuWitnessUnavailable(input.ownerID)
                    }
                    for mode in [Native29WaterUVProbeMode.uv1X, .normalizedUV0X] {
                        try await self.capture(owner: owner, selection: selection, mode: mode, generation: localGeneration)
                    }
                }
                try self.checkLive(localGeneration)
                self.state = .finished
                self.status = "Four same-frame owner/mode captures completed; inspect categorized comparisons before treating the probe as verified."
                self.writeEvidence()
                self.releaseResources()
            } catch is CancellationError {
                guard self.generation == localGeneration else { return }
                self.state = .cancelled; self.writeEvidence()
            } catch {
                guard self.generation == localGeneration else { return }
                self.fail(error)
            }
            self.captureTask = nil
        }
    }

    private func load() {
        generation &+= 1
        let localGeneration = generation
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try self.checkLive(localGeneration)
                guard #available(iOS 26.0, *) else { throw Native29WaterUVProbeError.unsupportedOS }
                let root: URL
                do {
                    root = try resolveNative29DiagnosticAssetLocation().packageRoot
                } catch {
                    throw Native29WaterUVProbeError.missingPackage
                }
                let context = try await Self.loadDiagnosticContext(rootPath: root.path, deadline: self.probeDeadline)
                try self.checkLive(localGeneration)
                self.context = context
                var loaded: [String: ImportedOwner] = [:]
                var rows: [[String: Any]] = []
                for input in Self.inputs {
                    try self.checkLive(localGeneration)
                    let resources = context.source.visualManifest.resources.filter { $0.id == input.modelID }
                    guard resources.count == 1, let resource = resources.first,
                          resource.kind == .model, resource.path == input.path,
                          resource.sha256.caseInsensitiveCompare(input.sha256) == .orderedSame else {
                        throw Native29WaterUVProbeError.inputManifestMismatch(input.ownerID)
                    }
                    let url = root.appendingPathComponent(resource.path)
                    let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                    guard data.count == input.bytes, Self.sha256(data).caseInsensitiveCompare(input.sha256) == .orderedSame else {
                        throw Native29WaterUVProbeError.inputBytesMismatch(input.ownerID)
                    }
                    let instances = context.source.visualManifest.cells.flatMap(\.instances).filter { $0.id == input.ownerID }
                    guard instances.count == 1, let instance = instances.first,
                          instance.prototypeID == input.prototypeID,
                          context.source.visualManifest.prototypes.filter({ $0.id == input.prototypeID }).count == 1,
                          let prototype = context.source.visualManifest.prototypes.first(where: { $0.id == input.prototypeID }),
                          let lodID = instance.lodID,
                          prototype.lods.filter({ $0.id == lodID }).count == 1,
                          let lod = prototype.lods.first(where: { $0.id == lodID }), lod.resourceID == input.modelID else {
                        throw Native29WaterUVProbeError.ownerModelAssociationMismatch(input.ownerID)
                    }
                    let entity = try await Self.loadEntity(contentsOf: url, deadline: self.probeDeadline)
                    try self.checkLive(localGeneration)
                    let geometry = try Self.inspect(entity: entity, input: input)
                    try self.checkLive(localGeneration)
                    guard geometry.parts.count == 1, geometry.triangleCount == 115_420,
                          geometry.vertexCount == 58_200, geometry.uv1FiniteCount == geometry.vertexCount,
                          geometry.uv1Minimum >= 0, geometry.uv1Maximum <= 1 else {
                        throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID)
                    }
                    guard geometry.uv1MultisetSHA256 == input.uv1MultisetSHA256 else {
                        throw Native29WaterUVProbeError.importedMultisetMismatch(input.ownerID)
                    }
                    rows.append(geometry.json)
                    loaded[input.ownerID] = ImportedOwner(input: input, entity: entity, geometry: geometry)
                }
                guard self.generation == localGeneration else { return }
                self.owners = loaded
                self.expected = ["schema": "Native29.Water2UVProbeExpected.v2", "inputs": rows,
                                  "inputPins": Self.inputs.map { ["ownerID": $0.ownerID, "prototypeID": $0.prototypeID, "modelResourceID": $0.modelID,
                                                                    "path": $0.path, "bytes": $0.bytes, "sha256": $0.sha256,
                                                                    "uv1MultisetSHA256": $0.uv1MultisetSHA256] },
                                  "candidateGrid": ["columns": Self.gridColumns, "rows": Self.gridRows,
                                                     "maximumTriangleVisits": Self.maximumTriangleVisits],
                                  "categoryRepresentatives": Native29WaterUVProbeMath.categoryRepresentatives,
                                  "source": ["visualManifestSHA256": context.source.visualManifestSHA256,
                                              "physicsSHA256": context.source.physicsSHA256,
                                              "diagnosticContractSHA256": context.diagnosticContractSHA256,
                                              "diagnosticContractBytes": context.diagnosticContractByteCount],
                                  "boundaryMargin": Native29WaterUVProbeMath.witnessBoundaryMargin,
                                  "pixelChannelTolerance": Native29WaterUVProbeMath.pixelChannelTolerance,
                                  "runnerUpGapRequirement": Native29WaterUVProbeMath.runnerUpGapRequirement,
                                  "deadline": ["seconds": Self.probeDeadlineSeconds,
                                                "semantics": "cooperative-caller-budget; outer-owned execution controller supplies hard process ceiling; in-flight SDK/context work may unwind after timeout"]]
                self.state = .ready
                self.status = "Both exact owner→prototype→LOD→resource carriers imported once; UV1 values remain in memory only."
                self.installSceneIfReady()
            } catch is CancellationError {
            } catch {
                guard self.generation == localGeneration else { return }
                self.fail(error)
            }
            self.loadTask = nil
        }
    }

    private func installSceneIfReady() {
        guard state == .ready, attachedView != nil, owners.count == Self.inputs.count,
              anchor == nil, #available(iOS 26.0, *) else { return }
        let root = AnchorEntity(world: .zero)
        let camera = PerspectiveCamera()
        camera.camera.near = 0.05; camera.camera.far = 100_000; camera.camera.fieldOfViewInDegrees = 36
        if #available(iOS 18.0, *) { camera.camera.fieldOfViewOrientation = .vertical }
        root.addChild(camera)
        guard let view = attachedView else { return }
        view.cameraMode = .nonAR; view.automaticallyConfigureSession = false
        view.scene.anchors.removeAll(); view.scene.addAnchor(root)
        anchor = root; self.camera = camera; readyUpdates = 0
        let installedGeneration = generation
        sceneSubscription?.cancel()
        sceneSubscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self, weak view] _ in
            Task { @MainActor [weak self, weak view] in
                guard let self, let view, self.generation == installedGeneration, self.attachedView === view else { return }
                if self.readyUpdates < 2 { self.readyUpdates += 1 }
                if self.readyUpdates == 2 && self.autoCapture { self.capture() }
            }
        }
    }

    private func installOwner(_ owner: ImportedOwner, generation: UInt64) throws {
        try checkLive(generation)
        guard let root = anchor, let camera, let view = attachedView,
              view.bounds.width > 0, view.bounds.height > 0 else { throw Native29WaterUVProbeError.sceneUnavailable }
        for child in Array(root.children) { child.removeFromParent() }
        let minValue = owner.geometry.boundsMinimum, maxValue = owner.geometry.boundsMaximum
        let center = (minValue + maxValue) * 0.5
        let extent = max(maxValue.x - minValue.x, max(maxValue.y - minValue.y, maxValue.z - minValue.z))
        guard center.x.isFinite, center.y.isFinite, center.z.isFinite, extent.isFinite, extent > 0 else {
            throw Native29WaterUVProbeError.sceneUnavailable
        }
        let corners = [
            SIMD3<Float>(minValue.x, minValue.y, minValue.z), SIMD3<Float>(minValue.x, minValue.y, maxValue.z),
            SIMD3<Float>(minValue.x, maxValue.y, minValue.z), SIMD3<Float>(minValue.x, maxValue.y, maxValue.z),
            SIMD3<Float>(maxValue.x, minValue.y, minValue.z), SIMD3<Float>(maxValue.x, minValue.y, maxValue.z),
            SIMD3<Float>(maxValue.x, maxValue.y, minValue.z), SIMD3<Float>(maxValue.x, maxValue.y, maxValue.z)
        ]
        let radius = corners.map { simd_length($0 - center) }.max() ?? 0
        let aspect = max(view.bounds.width / max(view.bounds.height, 1), 0.01)
        let verticalFOV = Float(36.0 * .pi / 180.0)
        let horizontalFOV = 2 * atan(tan(verticalFOV * 0.5) * Float(aspect))
        let fitFOV = max(min(verticalFOV, horizontalFOV), 0.01)
        let distance = max(radius / tan(fitFOV * 0.5) * 1.20, 1)
        let viewDirection = simd_normalize(SIMD3<Float>(0, 0.85, 1))
        let position = center + viewDirection * distance
        camera.position = position
        camera.look(at: center, from: position, upVector: SIMD3<Float>(0, 0, -1), relativeTo: nil)
        camera.camera.far = max(1_000, distance * 12)
        root.addChild(camera)
        let imported = owner.entity.clone(recursive: true)
        root.addChild(imported)
        sceneModel = imported; currentOwnerID = owner.input.ownerID; readyUpdates = 0
    }

    private func waitForSceneReady(_ generation: UInt64) async throws {
        for _ in 0..<180 {
            try checkLive(generation)
            if readyUpdates >= 2 { return }
            try await Task.sleep(nanoseconds: 16_000_000)
        }
        throw Native29WaterUVProbeError.sceneUnavailable
    }

    private func candidateRays(view: ARView) throws -> [CandidateRay] {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { throw Native29WaterUVProbeError.sceneUnavailable }
        var rays: [CandidateRay] = []
        rays.reserveCapacity(Self.gridColumns * Self.gridRows)
        for row in 0..<Self.gridRows {
            for column in 0..<Self.gridColumns {
                let point = CGPoint(x: bounds.minX + (CGFloat(column) + 0.5) * bounds.width / CGFloat(Self.gridColumns),
                                    y: bounds.minY + (CGFloat(row) + 0.5) * bounds.height / CGFloat(Self.gridRows))
                guard let ray = view.ray(through: point) else { continue }
                let direction = simd_normalize(ray.direction)
                guard direction.x.isFinite, direction.y.isFinite, direction.z.isFinite,
                      simd_length_squared(direction) > Native29WaterUVProbeMath.triangleEpsilon else { continue }
                rays.append(CandidateRay(point: point, ray: Native29WaterUVProbeRay(origin: ray.origin, direction: direction)))
            }
        }
        guard !rays.isEmpty else { throw Native29WaterUVProbeError.cpuWitnessUnavailable("no-camera-rays") }
        return rays
    }

    private func selectWitnesses(owner: ImportedOwner, generation: UInt64) async throws -> Selection {
        try checkLive(generation)
        guard let view = attachedView else { throw Native29WaterUVProbeError.sceneUnavailable }
        let rays = try candidateRays(view: view)
        let deadline = probeDeadline
        let worker = Task.detached(priority: .userInitiated) {
            try Self.findWitnesses(geometry: owner.geometry, rays: rays, deadline: deadline)
        }
        defer { worker.cancel() }
        let selection = try await worker.value
        try checkLive(generation)
        return selection
    }

    nonisolated private static func findWitnesses(geometry: OwnerGeometry, rays: [CandidateRay], deadline: Date) throws -> Selection {
        var triangles: [WorkerTriangle] = []
        triangles.reserveCapacity(geometry.triangleCount)
        for part in geometry.parts {
            var offset = 0
            while offset < part.indices.count {
                guard offset + 2 < part.indices.count else { throw Native29WaterUVProbeError.importedShapeMismatch("index-tail") }
                let i0 = part.indices[offset], i1 = part.indices[offset + 1], i2 = part.indices[offset + 2]
                guard part.positions.indices.contains(i0), part.positions.indices.contains(i1), part.positions.indices.contains(i2),
                      part.uv0.indices.contains(i0), part.uv0.indices.contains(i1), part.uv0.indices.contains(i2),
                      part.uv1.indices.contains(i0), part.uv1.indices.contains(i1), part.uv1.indices.contains(i2) else {
                    throw Native29WaterUVProbeError.importedShapeMismatch("index-range")
                }
                func world(_ point: SIMD3<Float>) throws -> SIMD3<Float> {
                    let value = part.transform * SIMD4<Float>(point, 1)
                    guard value.x.isFinite, value.y.isFinite, value.z.isFinite, value.w.isFinite, abs(value.w - 1) <= 0.0001 else {
                        throw Native29WaterUVProbeError.importedShapeMismatch("non-affine-transform")
                    }
                    return SIMD3<Float>(value.x, value.y, value.z)
                }
                triangles.append(WorkerTriangle(
                    p0: try world(part.positions[i0]), p1: try world(part.positions[i1]), p2: try world(part.positions[i2]),
                    uv00: part.uv0[i0], uv01: part.uv0[i1], uv02: part.uv0[i2],
                    uv10: part.uv1[i0], uv11: part.uv1[i1], uv12: part.uv1[i2]))
                offset += 3
                if triangles.count.isMultiple(of: 4096), Task.isCancelled || Date() >= deadline {
                    throw Native29WaterUVProbeError.deadline
                }
            }
        }
        guard triangles.count == geometry.triangleCount else { throw Native29WaterUVProbeError.importedShapeMismatch("triangle-count") }
        var representativeByCategory: [Int: Witness] = [:]
        var discriminatingByPair: [Int: Witness] = [:]
        var visits = 0
        for candidate in rays {
            if Task.isCancelled || Date() >= deadline { throw Native29WaterUVProbeError.deadline }
            do {
                let workerHit = try boundedNearestHit(ray: candidate.ray, triangles: triangles, deadline: deadline,
                                                      visits: &visits, requireInterior: true)
                let hit = workerHit.hit
                let triangle = workerHit.triangle.probeTriangle
                let uv1Category = try Native29WaterUVProbeMath.expectedCategory(mode: .uv1X, hit: hit, triangle: triangle,
                                                                                  uv0Minimum: geometry.uv0Minimum, uv0Maximum: geometry.uv0Maximum)
                let uv0Category = try Native29WaterUVProbeMath.expectedCategory(mode: .normalizedUV0X, hit: hit, triangle: triangle,
                                                                                  uv0Minimum: geometry.uv0Minimum, uv0Maximum: geometry.uv0Maximum)
                let witness = Witness(point: candidate.point, hit: hit, triangle: triangle,
                                      uv1Category: uv1Category, uv0Category: uv0Category)
                representativeByCategory[uv1Category] = representativeByCategory[uv1Category] ?? witness
                if uv1Category != uv0Category {
                    let pair = uv1Category * Native29WaterUVProbeMath.categoryCount + uv0Category
                    // A pair witness is retained independently of the first
                    // category sample. Otherwise a later discriminating hit
                    // could satisfy the counters while every retained sample
                    // still compared equal between UV1 and UV0.
                    discriminatingByPair[pair] = discriminatingByPair[pair] ?? witness
                }
            } catch Native29WaterUVProbeMathError.noVisibleHit {
            } catch Native29WaterUVProbeMathError.invalidRay {
            } catch Native29WaterUVProbeMathError.invalidCategoryValue {
                // Boundary/interpolation candidates are valid geometry but
                // unstable witnesses; continue searching the finite grid.
            }
            guard visits <= Native29WaterUVProbeConstants.maximumTriangleVisits else { throw Native29WaterUVProbeError.deadline }
        }
        // Retain all distinct discriminating pairs plus category fallbacks,
        // then derive the acceptance counters from those actual retained
        // witnesses rather than from discarded candidates.
        var retained: [Witness] = []
        var retainedKeys = Set<String>()
        for pair in discriminatingByPair.keys.sorted() {
            if let witness = discriminatingByPair[pair], retainedKeys.insert("pair-\(pair)").inserted {
                retained.append(witness)
            }
        }
        for category in representativeByCategory.keys.sorted() {
            if let witness = representativeByCategory[category], retainedKeys.insert("category-\(category)").inserted {
                retained.append(witness)
            }
        }
        let retainedCategories = Set(retained.map(\.uv1Category))
        let retainedPairs = Set(retained.compactMap { witness -> Int? in
            guard witness.uv1Category != witness.uv0Category else { return nil }
            return witness.uv1Category * Native29WaterUVProbeMath.categoryCount + witness.uv0Category
        })
        guard retainedCategories.count >= 2, retainedPairs.count >= 2, retained.count >= 2 else {
            throw Native29WaterUVProbeError.cpuWitnessUnavailable("insufficient-discriminating-witnesses")
        }
        return Selection(triangles: triangles, witnesses: retained, candidateRays: rays.count, triangleVisits: visits,
                         uv1Categories: retainedCategories.sorted(), uv0Categories: Set(retained.map(\.uv0Category)).sorted(), distinguishingPairs: retainedPairs.count)
    }

    nonisolated private static func boundedNearestHit(ray: Native29WaterUVProbeRay,
                                         triangles: [WorkerTriangle],
                                         deadline: Date,
                                         visits: inout Int,
                                         requireInterior: Bool,
                                         maximumVisits: Int = Native29WaterUVProbeConstants.maximumTriangleVisits) throws -> WorkerHit {
        guard [ray.origin.x, ray.origin.y, ray.origin.z, ray.direction.x, ray.direction.y, ray.direction.z].allSatisfy(\.isFinite),
              simd_length_squared(ray.direction) > Native29WaterUVProbeMath.triangleEpsilon else {
            throw Native29WaterUVProbeMathError.invalidRay
        }
        var nearest: WorkerHit?
        for (index, triangle) in triangles.enumerated() {
            visits += 1
            guard visits <= maximumVisits else { throw Native29WaterUVProbeError.deadline }
            if visits.isMultiple(of: 4096), Task.isCancelled || Date() >= deadline {
                throw Native29WaterUVProbeError.deadline
            }
            do {
                // Keep edge hits in the nearest-surface search. Filtering
                // them before choosing the nearest hit would allow a farther
                // triangle to incorrectly pass a foreground occluder.
                guard let hit = try workerIntersect(ray: ray, triangle: triangle,
                                                    triangleIndex: index, interiorMargin: 0) else { continue }
                if nearest == nil || hit.distance < nearest!.hit.distance {
                    nearest = WorkerHit(hit: hit, triangle: triangle)
                }
            } catch Native29WaterUVProbeMathError.degenerateTriangle {
                continue
            }
        }
        guard let nearest else { throw Native29WaterUVProbeMathError.noVisibleHit }
        if requireInterior {
            let barycentric = nearest.hit.barycentric
            let margin = Native29WaterUVProbeMath.barycentricInteriorMargin
            guard barycentric.x >= margin, barycentric.y >= margin, barycentric.z >= margin,
                  barycentric.x <= 1 - margin, barycentric.y <= 1 - margin,
                  barycentric.z <= 1 - margin else {
                throw Native29WaterUVProbeMathError.noVisibleHit
            }
        }
        return nearest
    }

    nonisolated private static func workerIntersect(ray: Native29WaterUVProbeRay,
                                                    triangle: WorkerTriangle,
                                                    triangleIndex: Int,
                                                    interiorMargin: Float) throws -> Native29WaterUVProbeHit? {
        let edge1 = triangle.p1 - triangle.p0
        let edge2 = triangle.p2 - triangle.p0
        // Match Native29WaterUVProbeMath.intersect exactly: p/q vectors and
        // determinant use canonical Möller–Trumbore ordering.
        let pVector = simd_cross(ray.direction, edge2)
        let determinant = simd_dot(edge1, pVector)
        guard determinant.isFinite else { throw Native29WaterUVProbeMathError.nonFiniteInput }
        guard abs(determinant) > Native29WaterUVProbeMath.triangleEpsilon else {
            throw Native29WaterUVProbeMathError.degenerateTriangle
        }
        let inverse = 1 / determinant
        let offset = ray.origin - triangle.p0
        let u = simd_dot(offset, pVector) * inverse
        let qVector = simd_cross(offset, edge1)
        let v = simd_dot(ray.direction, qVector) * inverse
        let w = 1 - u - v
        guard interiorMargin >= 0, interiorMargin < 1.0 / 3.0 else {
            throw Native29WaterUVProbeMathError.invalidBarycentric
        }
        guard u >= interiorMargin, v >= interiorMargin, w >= interiorMargin,
              u <= 1 - interiorMargin, v <= 1 - interiorMargin, w <= 1 - interiorMargin else { return nil }
        let distance = simd_dot(edge2, qVector) * inverse
        guard distance.isFinite, distance > Native29WaterUVProbeMath.rayEpsilon else { return nil }
        return Native29WaterUVProbeHit(triangleIndex: triangleIndex, distance: distance,
                                       barycentric: SIMD3(w, u, v))
    }

    private func capture(owner: ImportedOwner, selection: Selection, mode: Native29WaterUVProbeMode, generation: UInt64) async throws {
        try checkLive(generation)
        guard #available(iOS 26.0, *) else { throw Native29WaterUVProbeError.unsupportedOS }
        guard let view = attachedView, let root = anchor, let model = sceneModel, let camera,
              currentOwnerID == owner.input.ownerID else {
            throw Native29WaterUVProbeError.sceneUnavailable
        }
        let material = try await RangeGrassMaterialRuntime.makeWaterUVProbeMaterial(mode: mode,
                                                                                      uv0Minimum: owner.geometry.uv0Minimum,
                                                                                      uv0Maximum: owner.geometry.uv0Maximum)
        try checkLive(generation)
        readyUpdates = 0
        try Self.replaceMaterials(in: model, material: material)
        try await waitForSceneReady(generation)
        for child in Array(root.children) where child !== model && child !== camera {
            child.removeFromParent()
        }
        readyUpdates = 0
        let patches = try await installReferencePatches(owner: owner, selection: selection, root: root, view: view,
                                                        mode: mode, generation: generation)
        try await waitForSceneReady(generation)
        let image = try await snapshot(view: view, generation: generation)
        let frame = try Self.decode(image: image)
        let references = try patches.map { patch in
            return Native29WaterUVProbeReference(category: patch.category,
                                                  pixels: try frame.sample(point: patch.screenPoint, viewport: view.bounds),
                                                  inFrame: true, unoccluded: true)
        }
        do {
            try Native29WaterUVProbeMath.validateReferences(references)
        } catch {
            throw Native29WaterUVProbeError.controlInvalid("reference-controls")
        }
        let deadline = probeDeadline
        let referenceGroups = try patches.map { patch -> ReferenceRayGroup in
            ReferenceRayGroup(patch: patch, rays: try rays(for: frame.samplePoints(point: patch.screenPoint, viewport: view.bounds), view: view))
        }
        let referenceWorker = Task.detached(priority: .userInitiated) {
            try Self.validateReferenceVisibility(groups: referenceGroups, triangles: selection.triangles, deadline: deadline)
        }
        defer { referenceWorker.cancel() }
        try await referenceWorker.value
        let witnessGroups = try selection.witnesses.map { witness -> WitnessRayGroup in
            WitnessRayGroup(expectedCategory: mode == .uv1X ? witness.uv1Category : witness.uv0Category,
                            rays: try rays(for: frame.samplePoints(point: witness.point, viewport: view.bounds), view: view,
                                           witnessRays: true))
        }
        let witnessWorker = Task.detached(priority: .userInitiated) {
            try Self.validateWitnessNeighborhoods(groups: witnessGroups, triangles: selection.triangles,
                                                  mode: mode, uv0Minimum: owner.geometry.uv0Minimum,
                                                  uv0Maximum: owner.geometry.uv0Maximum, deadline: deadline)
        }
        defer { witnessWorker.cancel() }
        try await witnessWorker.value
        var comparisons: [[String: Any]] = []
        var failure: Native29WaterUVProbeError?
        for (index, witness) in selection.witnesses.enumerated() {
            do {
                let measured = try frame.sample(point: witness.point, viewport: view.bounds)
                let expectedCategory = mode == .uv1X ? witness.uv1Category : witness.uv0Category
                let comparison = try Native29WaterUVProbeMath.compare(measured: measured, references: references,
                                                                        expectedCategory: expectedCategory)
                comparisons.append(["witnessIndex": index, "expectedCategory": expectedCategory,
                                    "observedCategory": comparison.observedCategory as Any,
                                    "status": comparison.status.rawValue, "bestDistance": comparison.bestDistance,
                                    "runnerUpGap": comparison.runnerUpGap, "uv1Category": witness.uv1Category,
                                    "uv0Category": witness.uv0Category])
                if comparison.status != .pass, failure == nil {
                    failure = .shaderBindingMismatch(owner.input.ownerID, mode.rawValue, index)
                }
            } catch let error as Native29WaterUVProbeError {
                comparisons.append(["witnessIndex": index, "status": "controlInvalid", "error": error.description])
                if failure == nil { failure = error }
            } catch {
                comparisons.append(["witnessIndex": index, "status": "controlInvalid", "error": String(describing: error)])
                if failure == nil { failure = .controlInvalid("comparison") }
            }
        }
        try checkLive(generation)
        let output = try writeSnapshot(image: image, owner: owner.input, mode: mode)
        evidence.append(["ownerID": owner.input.ownerID, "modelResourceID": owner.input.modelID, "mode": mode.rawValue,
                         "png": output.name, "pngBytes": output.bytes, "pngSHA256": output.sha256,
                         "candidateRays": selection.candidateRays, "triangleVisits": selection.triangleVisits,
                         "uv1Categories": selection.uv1Categories, "uv0Categories": selection.uv0Categories,
                         "distinguishingPairs": selection.distinguishingPairs, "comparisons": comparisons,
                         "pixelWidth": frame.width, "pixelHeight": frame.height, "pixelScale": frame.scale,
                         "imageOrientation": frame.orientation, "pointWidth": frame.pointSize.width,
                         "pointHeight": frame.pointSize.height,
                         "status": failure == nil ? "pass" : (comparisons.contains { ($0["status"] as? String) == "controlInvalid" } ? "controlInvalid" : "shaderBindingMismatch")])
        if let failure { throw failure }
    }

    private func installReferencePatches(owner: ImportedOwner, selection: Selection, root: AnchorEntity, view: ARView,
                                         mode: Native29WaterUVProbeMode, generation: UInt64) async throws -> [ReferencePatch] {
        guard #available(iOS 26.0, *) else { throw Native29WaterUVProbeError.unsupportedOS }
        guard let camera else { throw Native29WaterUVProbeError.sceneUnavailable }
        let matrix = camera.transformMatrix(relativeTo: nil)
        let position = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        let forward = simd_normalize(-SIMD3<Float>(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z))
        guard forward.x.isFinite, forward.y.isFinite, forward.z.isFinite,
              simd_length_squared(forward) > Native29WaterUVProbeMath.triangleEpsilon else {
            throw Native29WaterUVProbeError.controlInvalid("reference-camera-forward")
        }
        let corners = [
            SIMD3<Float>(owner.geometry.boundsMinimum.x, owner.geometry.boundsMinimum.y, owner.geometry.boundsMinimum.z),
            SIMD3<Float>(owner.geometry.boundsMinimum.x, owner.geometry.boundsMinimum.y, owner.geometry.boundsMaximum.z),
            SIMD3<Float>(owner.geometry.boundsMinimum.x, owner.geometry.boundsMaximum.y, owner.geometry.boundsMinimum.z),
            SIMD3<Float>(owner.geometry.boundsMinimum.x, owner.geometry.boundsMaximum.y, owner.geometry.boundsMaximum.z),
            SIMD3<Float>(owner.geometry.boundsMaximum.x, owner.geometry.boundsMinimum.y, owner.geometry.boundsMinimum.z),
            SIMD3<Float>(owner.geometry.boundsMaximum.x, owner.geometry.boundsMinimum.y, owner.geometry.boundsMaximum.z),
            SIMD3<Float>(owner.geometry.boundsMaximum.x, owner.geometry.boundsMaximum.y, owner.geometry.boundsMinimum.z),
            SIMD3<Float>(owner.geometry.boundsMaximum.x, owner.geometry.boundsMaximum.y, owner.geometry.boundsMaximum.z)
        ]
        let modelDepth = corners.map { simd_dot($0 - position, forward) }.min() ?? 0
        let near = Float(camera.camera.near)
        guard modelDepth.isFinite, modelDepth > near * 4 else {
            throw Native29WaterUVProbeError.controlInvalid("reference-model-depth")
        }
        // Reference depth and square size are derived from the actual camera
        // and viewport. No model extent or hand-picked screen ROI is used.
        let controlDepth = max(near * 4, modelDepth * 0.45)
        guard controlDepth < modelDepth - near else {
            throw Native29WaterUVProbeError.controlInvalid("reference-depth-no-gap")
        }
        let desiredPoints = min(48, max(20, min(view.bounds.width, view.bounds.height) * 0.08))
        let candidates = try referenceCandidates(view: view, witnesses: selection.witnesses,
                                                  patchHalfPoints: desiredPoints * 0.5)
        let deadline = probeDeadline
        let worker = Task.detached(priority: .userInitiated) {
            try Self.selectReferenceCandidates(candidates: candidates, triangles: selection.triangles,
                                                minimumSeparationPoints: desiredPoints * 1.5, deadline: deadline)
        }
        defer { worker.cancel() }
        let selected = try await worker.value
        let verticalFOV = max(Float(camera.camera.fieldOfViewInDegrees) * .pi / 180, 0.01)
        let size = controlDepth * 2 * tan(verticalFOV * 0.5) * Float(desiredPoints / max(view.bounds.height, 1))
        guard size.isFinite, size > 0, controlDepth - size * 0.5 > near else {
            throw Native29WaterUVProbeError.controlInvalid("reference-size")
        }
        var patches: [ReferencePatch] = []
        for (category, candidate) in zip(0..<Native29WaterUVProbeMath.categoryCount, selected) {
            try checkLive(generation)
            let direction = simd_normalize(candidate.ray.direction)
            let center = candidate.ray.origin + direction * controlDepth
            guard let projected = view.project(center),
                  view.bounds.insetBy(dx: desiredPoints * 0.5, dy: desiredPoints * 0.5).contains(projected) else {
                throw Native29WaterUVProbeError.controlInvalid("reference-out-of-frame")
            }
            let projectedDeltaX = projected.x - candidate.point.x
            let projectedDeltaY = projected.y - candidate.point.y
            guard sqrt(projectedDeltaX * projectedDeltaX + projectedDeltaY * projectedDeltaY) <= desiredPoints else {
                throw Native29WaterUVProbeError.controlInvalid("reference-projection-drift")
            }
            guard simd_dot(center - candidate.ray.origin, direction) > Native29WaterUVProbeMath.rayEpsilon else {
                throw Native29WaterUVProbeError.controlInvalid("reference-behind-camera")
            }
            patches.append(ReferencePatch(category: category, center: center, screenPoint: projected))
            let reference = try await RangeGrassMaterialRuntime.makeWaterUVProbeMaterial(
                mode: mode, referenceValue: try Native29WaterUVProbeMath.referenceValue(for: category))
            try checkLive(generation)
            let patch = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(repeating: size)), materials: [reference])
            patch.name = "native29.water-uv-reference-\(category)"; patch.position = center; root.addChild(patch)
        }
        try checkLive(generation)
        return patches
    }

    private func referenceCandidates(view: ARView, witnesses: [Witness], patchHalfPoints: CGFloat) throws -> [CandidateRay] {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { throw Native29WaterUVProbeError.sceneUnavailable }
        let sampleRadius = max(2, 3 / max(view.contentScaleFactor, 1))
        let exclusion = patchHalfPoints + sampleRadius + 2
        var candidates: [CandidateRay] = []
        candidates.reserveCapacity(Self.referenceGridColumns * Self.referenceGridRows)
        for row in 0..<Self.referenceGridRows {
            for column in 0..<Self.referenceGridColumns {
                let point = CGPoint(x: bounds.minX + (CGFloat(column) + 0.5) * bounds.width / CGFloat(Self.referenceGridColumns),
                                    y: bounds.minY + (CGFloat(row) + 0.5) * bounds.height / CGFloat(Self.referenceGridRows))
                guard bounds.insetBy(dx: exclusion, dy: exclusion).contains(point),
                      witnesses.allSatisfy({ witness in
                          let dx = point.x - witness.point.x, dy = point.y - witness.point.y
                          return sqrt(dx * dx + dy * dy) > exclusion
                      }),
                      let ray = view.ray(through: point) else { continue }
                let direction = simd_normalize(ray.direction)
                guard direction.x.isFinite, direction.y.isFinite, direction.z.isFinite,
                      simd_length_squared(direction) > Native29WaterUVProbeMath.triangleEpsilon else { continue }
                candidates.append(CandidateRay(point: point,
                                               ray: Native29WaterUVProbeRay(origin: ray.origin, direction: direction)))
            }
        }
        guard candidates.count >= Native29WaterUVProbeMath.categoryCount else {
            throw Native29WaterUVProbeError.controlInvalid("reference-candidate-grid")
        }
        return candidates
    }

    nonisolated private static func selectReferenceCandidates(candidates: [CandidateRay], triangles: [WorkerTriangle],
                                                               minimumSeparationPoints: CGFloat, deadline: Date) throws -> [CandidateRay] {
        var selected: [CandidateRay] = []
        var visits = 0
        for candidate in candidates {
            guard !Task.isCancelled, Date() < deadline else { throw Native29WaterUVProbeError.deadline }
            guard selected.allSatisfy({ existing in
                let dx = candidate.point.x - existing.point.x, dy = candidate.point.y - existing.point.y
                return sqrt(dx * dx + dy * dy) >= minimumSeparationPoints
            }) else { continue }
            do {
                _ = try boundedNearestHit(ray: candidate.ray, triangles: triangles, deadline: deadline,
                                          visits: &visits, requireInterior: false,
                                          maximumVisits: Native29WaterUVProbeConstants.maximumReferenceTriangleVisits)
            } catch Native29WaterUVProbeMathError.noVisibleHit {
                selected.append(candidate)
                if selected.count == Native29WaterUVProbeMath.categoryCount { return selected }
            } catch Native29WaterUVProbeMathError.invalidRay {
            }
            guard visits <= Native29WaterUVProbeConstants.maximumReferenceTriangleVisits else { throw Native29WaterUVProbeError.deadline }
        }
        throw Native29WaterUVProbeError.controlInvalid("no-four-empty-control-rays")
    }

    nonisolated private static func validateReferenceVisibility(groups: [ReferenceRayGroup], triangles: [WorkerTriangle],
                                                                  deadline: Date) throws {
        var visits = 0
        for group in groups {
            for ray in group.rays {
                guard !Task.isCancelled, Date() < deadline else { throw Native29WaterUVProbeError.deadline }
                let patchDistance = simd_dot(group.patch.center - ray.origin, ray.direction)
                do {
                    let hit = try boundedNearestHit(ray: ray, triangles: triangles, deadline: deadline,
                                                    visits: &visits, requireInterior: false)
                    guard hit.hit.distance >= patchDistance - Native29WaterUVProbeMath.rayEpsilon else {
                        throw Native29WaterUVProbeError.controlInvalid("reference-occluded")
                    }
                } catch Native29WaterUVProbeMathError.noVisibleHit {
                }
            }
        }
    }

    nonisolated private static func validateWitnessNeighborhoods(groups: [WitnessRayGroup], triangles: [WorkerTriangle],
                                                                  mode: Native29WaterUVProbeMode, uv0Minimum: Float,
                                                                  uv0Maximum: Float, deadline: Date) throws {
        var visits = 0
        for group in groups {
            for ray in group.rays {
                guard !Task.isCancelled, Date() < deadline else { throw Native29WaterUVProbeError.deadline }
                let hit: WorkerHit
                do {
                    hit = try boundedNearestHit(ray: ray, triangles: triangles, deadline: deadline,
                                                visits: &visits, requireInterior: true)
                } catch Native29WaterUVProbeMathError.noVisibleHit {
                    throw Native29WaterUVProbeError.cpuWitnessUnavailable("snapshot-pixel-no-interior-hit")
                }
                let category: Int
                do {
                    category = try Native29WaterUVProbeMath.expectedCategory(mode: mode, hit: hit.hit,
                                                                                triangle: hit.triangle.probeTriangle,
                                                                                uv0Minimum: uv0Minimum, uv0Maximum: uv0Maximum)
                } catch Native29WaterUVProbeMathError.invalidCategoryValue {
                    throw Native29WaterUVProbeError.cpuWitnessUnavailable("snapshot-pixel-category-boundary")
                }
                guard category == group.expectedCategory else {
                    throw Native29WaterUVProbeError.cpuWitnessUnavailable("snapshot-pixel-category-changed")
                }
            }
        }
    }

    private func rays(for points: [CGPoint], view: ARView, witnessRays: Bool = false) throws -> [Native29WaterUVProbeRay] {
        try points.map { point in
            guard view.bounds.contains(point), let ray = view.ray(through: point) else {
                throw witnessRays ? Native29WaterUVProbeError.cpuWitnessUnavailable("pixel-ray-unavailable") : Native29WaterUVProbeError.controlInvalid("pixel-ray-unavailable")
            }
            let direction = simd_normalize(ray.direction)
            guard direction.x.isFinite, direction.y.isFinite, direction.z.isFinite,
                  simd_length_squared(direction) > Native29WaterUVProbeMath.triangleEpsilon else {
                throw witnessRays ? Native29WaterUVProbeError.cpuWitnessUnavailable("pixel-ray-invalid") : Native29WaterUVProbeError.controlInvalid("pixel-ray-invalid")
            }
            return Native29WaterUVProbeRay(origin: ray.origin, direction: direction)
        }
    }

    private func snapshot(view: ARView, generation: UInt64) async throws -> UIImage {
        try checkLive(generation)
        let state = Native29WaterSnapshotState()
        let remaining = probeDeadline.timeIntervalSinceNow
        guard remaining > 0 else { throw Native29WaterUVProbeError.deadline }
        let timer = Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(min(remaining, 180) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            state.resolve(.failure(Native29WaterUVProbeError.deadline))
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                state.installContinuation(continuation)
                view.snapshot(saveToHDR: false) { [weak self] image in
                    Task { @MainActor [weak self] in
                        guard let self else { state.resolve(.failure(Native29WaterUVProbeError.staleGeneration)); return }
                        guard self.generation == generation else { state.resolve(.failure(Native29WaterUVProbeError.staleGeneration)); return }
                        guard let image else { state.resolve(.failure(Native29WaterUVProbeError.snapshotUnavailable)); return }
                        state.resolve(.success(image))
                    }
                }
            }
        }, onCancel: { state.cancel() })
    }

    private static func decode(image: UIImage) throws -> PixelFrame {
        guard let raw = image.cgImage else { throw Native29WaterUVProbeError.snapshotUnavailable }
        guard raw.width > 0, raw.height > 0,
              image.scale.isFinite, image.scale > 0,
              max(raw.width, raw.height) <= maximumSnapshotLongEdge,
              raw.width * raw.height * 4 <= 16 * 1024 * 1024 else { throw Native29WaterUVProbeError.snapshotOversize }
        UIGraphicsBeginImageContextWithOptions(image.size, false, image.scale)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        let canonical = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        guard let cg = canonical?.cgImage else { throw Native29WaterUVProbeError.snapshotUnavailable }
        guard max(cg.width, cg.height) <= maximumSnapshotLongEdge,
              cg.width * cg.height * 4 <= 16 * 1024 * 1024 else { throw Native29WaterUVProbeError.snapshotOversize }
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let drewImage = bytes.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(data: baseAddress, width: cg.width, height: cg.height,
                                           bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.translateBy(x: 0, y: CGFloat(cg.height)); context.scaleBy(x: 1, y: -1)
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        guard drewImage else { throw Native29WaterUVProbeError.snapshotUnavailable }
        return PixelFrame(bytes: bytes, width: cg.width, height: cg.height, scale: image.scale,
                          orientation: image.imageOrientation.rawValue, pointSize: image.size)
    }

    private struct SnapshotData { let name: String; let bytes: Int; let sha256: String }
    private func writeSnapshot(image: UIImage, owner: Input, mode: Native29WaterUVProbeMode) throws -> SnapshotData {
        guard let data = image.pngData() else { throw Native29WaterUVProbeError.snapshotUnavailable }
        guard data.count <= Self.maximumPNGBytes,
              aggregatePNGBytes + data.count <= Self.maximumAggregatePNGBytes else { throw Native29WaterUVProbeError.outputOversize }
        let directory = try outputDirectory()
        let name = "\(owner.ownerID)-\(mode.rawValue).png"
        let url = directory.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Native29WaterUVProbeError.outputCollision }
        try data.write(to: url, options: [.atomic]); aggregatePNGBytes += data.count
        return SnapshotData(name: name, bytes: data.count, sha256: Self.sha256(data))
    }

    private func writeEvidence() {
        do {
            let directory = try outputDirectory()
            var payload = expected
            payload["schema"] = "Native29.Water2UVProbeResult.v2"
            payload["state"] = String(describing: state)
            payload["captures"] = evidence
            payload["captureCount"] = evidence.count
            payload["deviceOS"] = ProcessInfo.processInfo.operatingSystemVersionString
            payload["appVersion"] = "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "unknown") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "unknown"))"
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            guard data.count <= Self.maximumResultJSONBytes else { throw Native29WaterUVProbeError.outputOversize }
            try data.write(to: directory.appendingPathComponent("result.json"), options: [.atomic])
        } catch { status = "Evidence write failed: \(error.localizedDescription)" }
    }

    private func checkLive(_ generation: UInt64) throws {
        try Task.checkCancellation()
        guard self.generation == generation else { throw Native29WaterUVProbeError.staleGeneration }
        guard Date() < probeDeadline else { throw Native29WaterUVProbeError.deadline }
    }

    private func fail(_ error: Error) {
        state = .failed(String(describing: error)); status = "No further snapshots will be attempted after this typed outcome."
        captureTask = nil; loadTask = nil; releaseResources(); writeEvidence()
    }

    private func releaseResources() {
        sceneSubscription?.cancel(); sceneSubscription = nil
        attachedView?.scene.anchors.removeAll()
        anchor = nil; camera = nil; sceneModel = nil; currentOwnerID = nil
        owners.removeAll(); context = nil
    }

    private static func visit(_ entity: Entity, _ body: (Entity) -> Void) {
        body(entity)
        for child in entity.children { visit(child, body) }
    }

    private static func replaceMaterials(in root: Entity, material: CustomMaterial) throws {
        var seen = 0
        visit(root) { entity in
            if var model = entity.components[ModelComponent.self] {
                guard !model.materials.isEmpty else { return }
                model.materials = Array(repeating: material, count: model.materials.count)
                entity.components.set(model); seen += 1
            }
        }
        guard seen > 0 else { throw Native29WaterUVProbeError.noModelComponent }
    }

    private static func inspect(entity: Entity, input: Input) throws -> OwnerGeometry {
        var importedParts: [ImportedPart] = []
        var failure: Error?
        visit(entity) { current in
            guard failure == nil, let component = current.components[ModelComponent.self] else { return }
            let worldTransform = current.transformMatrix(relativeTo: nil)
            let instances = Array(component.mesh.contents.instances)
            do {
                let meshModels = Array(component.mesh.contents.models)
                let modelIDs = Set(meshModels.map(\.id))
                guard instances.allSatisfy({ modelIDs.contains($0.model) }) else {
                    throw Native29WaterUVProbeError.unsupportedMeshInstanceAssociation(input.ownerID)
                }
                for meshModel in meshModels {
                    let transforms: [simd_float4x4]
                    if instances.isEmpty { transforms = [worldTransform] }
                    else {
                        let matches = instances.filter { $0.model == meshModel.id }
                        guard !matches.isEmpty else { throw Native29WaterUVProbeError.unsupportedMeshInstanceAssociation(input.ownerID) }
                        transforms = matches.map { worldTransform * $0.transform }
                    }
                    for transform in transforms {
                        for part in meshModel.parts {
                            guard part.materialIndex == 0 else { throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID) }
                            let positions = Array(part.positions.elements)
                            guard let indexBuffer = part.buffers[MeshBuffers.triangleIndices.id],
                                  let uv0Buffer = part.textureCoordinates,
                                  uv0Buffer.rate == .vertex else {
                                throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID)
                            }
                            let uv0 = Array(uv0Buffer.elements)
                            let unrecognizedAliases = part.buffers.keys.filter { key in
                                let name = key.name.lowercased()
                                return (name.contains("uv1") || name.contains("primvars:uv1")) && key.name != "UV1" && key.name != "primvars:UV1"
                            }
                            guard unrecognizedAliases.isEmpty else { throw Native29WaterUVProbeError.uv1AliasConflict(input.ownerID) }
                            var aliases: [String: [SIMD2<Float>]] = [:]
                            for alias in ["UV1", "primvars:UV1"] {
                                let matches = part.buffers.filter { entry in
                                    entry.key.name == alias && entry.value.elementType == .simd2Float && entry.value.rate == .vertex
                                }
                                guard matches.count == 1,
                                      let values = matches.first?.value.get(SIMD2<Float>.self)?.elements else {
                                    throw Native29WaterUVProbeError.missingExactUV1Alias(input.ownerID, alias)
                                }
                                aliases[alias] = Array(values)
                            }
                            guard let uv1 = aliases["UV1"], let primvarsUV1 = aliases["primvars:UV1"] else {
                                throw Native29WaterUVProbeError.uv1AliasConflict(input.ownerID)
                            }
                            let aliasBytesAgree = uv1.count == primvarsUV1.count && zip(uv1, primvarsUV1).allSatisfy {
                                $0.0.x.bitPattern == $0.1.x.bitPattern && $0.0.y.bitPattern == $0.1.y.bitPattern
                            }
                            guard aliasBytesAgree,
                                  positions.count == uv0.count, uv0.count == uv1.count, !positions.isEmpty else {
                                throw Native29WaterUVProbeError.uv1AliasConflict(input.ownerID)
                            }
                            let indices: [Int]
                            if let values = indexBuffer.get(UInt32.self)?.elements { indices = values.map(Int.init) }
                            else if let values = indexBuffer.get(UInt16.self)?.elements { indices = values.map(Int.init) }
                            else { throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID) }
                            guard indices.count % 3 == 0, indices.allSatisfy({ positions.indices.contains($0) }),
                                  positions.allSatisfy({ [$0.x, $0.y, $0.z].allSatisfy(\.isFinite) }),
                                  uv0.allSatisfy({ [$0.x, $0.y].allSatisfy(\.isFinite) }),
                                  uv1.allSatisfy({ [$0.x, $0.y].allSatisfy(\.isFinite) && $0.x >= 0 && $0.x <= 1 && $0.y == 0 }) else {
                                throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID)
                            }
                            importedParts.append(ImportedPart(positions: positions, indices: indices, uv0: uv0, uv1: uv1,
                                                              transform: transform, transformSHA256: matrixSHA256(transform)))
                        }
                    }
                }
            } catch { failure = error }
        }
        if let failure { throw failure }
        guard !importedParts.isEmpty else { throw Native29WaterUVProbeError.noModelComponent }
        var pairs: [(UInt32, UInt32)] = []
        var uv1Finite = 0, triangleCount = 0, vertexCount = 0
        var uv1Min = Float.greatestFiniteMagnitude, uv1Max = -Float.greatestFiniteMagnitude
        var uv0Min = Float.greatestFiniteMagnitude, uv0Max = -Float.greatestFiniteMagnitude
        var boundsMin = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var boundsMax = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        for part in importedParts {
            triangleCount += part.indices.count / 3; vertexCount += part.positions.count
            for value in part.uv1 { uv1Finite += 1; uv1Min = min(uv1Min, value.x); uv1Max = max(uv1Max, value.x); pairs.append((value.x.bitPattern, value.y.bitPattern)) }
            for value in part.uv0 { uv0Min = min(uv0Min, value.x); uv0Max = max(uv0Max, value.x) }
            for position in part.positions {
                let value = part.transform * SIMD4<Float>(position, 1)
                guard value.x.isFinite, value.y.isFinite, value.z.isFinite, value.w.isFinite, abs(value.w - 1) <= 0.0001 else {
                    throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID)
                }
                boundsMin = simd_min(boundsMin, SIMD3<Float>(value.x, value.y, value.z)); boundsMax = simd_max(boundsMax, SIMD3<Float>(value.x, value.y, value.z))
            }
        }
        guard uv0Max > uv0Min, uv1Finite == vertexCount else { throw Native29WaterUVProbeError.importedShapeMismatch(input.ownerID) }
        let sorted = pairs.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
        var bytes = Data(capacity: sorted.count * 8)
        for pair in sorted {
            var x = pair.0.littleEndian, y = pair.1.littleEndian
            withUnsafeBytes(of: &x) { bytes.append(contentsOf: $0) }; withUnsafeBytes(of: &y) { bytes.append(contentsOf: $0) }
        }
        let hash = sha256(bytes)
        return OwnerGeometry(parts: importedParts, triangleCount: triangleCount, vertexCount: vertexCount,
                             uv0Minimum: uv0Min, uv0Maximum: uv0Max, uv1Minimum: uv1Min, uv1Maximum: uv1Max,
                             uv1FiniteCount: uv1Finite, uv1MultisetSHA256: hash, boundsMinimum: boundsMin, boundsMaximum: boundsMax,
                             json: ["ownerID": input.ownerID, "prototypeID": input.prototypeID, "modelResourceID": input.modelID, "partCount": importedParts.count,
                                    "materialIndex": 0, "triangleCount": triangleCount, "vertexCount": vertexCount,
                                    "uv0Count": importedParts.reduce(0) { $0 + $1.uv0.count },
                                    "uv1Count": importedParts.reduce(0) { $0 + $1.uv1.count },
                                    "uv0RangeX": [uv0Min, uv0Max], "uv1RangeX": [uv1Min, uv1Max], "uv1Finite": uv1Finite,
                                    "uv1Aliases": ["UV1", "primvars:UV1"], "uv1AliasAgreement": true,
                                    "uv1ValueMultisetSHA256": hash, "meshInstanceTransformSHA256": importedParts.map(\.transformSHA256)])
    }

    private static func matrixSHA256(_ matrix: simd_float4x4) -> String {
        var data = Data(capacity: 64)
        for column in 0..<4 { for row in 0..<4 { var value = matrix[column][row].bitPattern.littleEndian; withUnsafeBytes(of: &value) { data.append(contentsOf: $0) } } }
        return sha256(data)
    }

    private static func loadEntity(contentsOf url: URL, deadline: Date) async throws -> Entity {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { throw Native29WaterUVProbeError.deadline }
        let state = Native29WaterLoadState()
        let timer = Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(min(remaining, 180) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            state.resolve(.failure(Native29WaterUVProbeError.deadline))
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                state.installContinuation(continuation)
                let request = Entity.loadAsync(contentsOf: url)
                let cancellable = request.sink(receiveCompletion: { completion in
                    if case .failure(let error) = completion { state.resolve(.failure(error)) }
                }, receiveValue: { entity in state.resolve(.success(entity)) })
                state.installCancellable(cancellable)
            }
        }, onCancel: { state.cancel() })
    }

    private static func loadDiagnosticContext(rootPath: String, deadline: Date) async throws -> Native29DiagnosticContext {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { throw Native29WaterUVProbeError.deadline }
        let state = Native29ContextLoadState()
        // The timer bounds this caller and invalidates the generation. The
        // SDK/context loader is cooperative: its synchronous inner load may
        // finish after cancellation, so the stale result is deliberately
        // discarded by Native29ContextLoadState rather than treated as a
        // hard process kill. The outer owned-app execution controller remains
        // responsible for a hard wall-clock ceiling around the whole probe.
        let loader = Task.detached {
            let result = await Native29DiagnosticContext.loadOffMain(rootPath: rootPath)
            state.resolve(result)
        }
        let timer = Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(min(remaining, 180) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            state.resolve(.failure(Native29WaterUVProbeError.deadline))
        }
        defer { loader.cancel(); timer.cancel() }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                state.installContinuation(continuation)
            }
        }, onCancel: { state.cancel() })
    }

    private func outputDirectory() throws -> URL {
        if let evidenceDirectory { return evidenceDirectory }
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Native29WaterUVProbe", isDirectory: true)
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        evidenceDirectory = root
        return root
    }

    private static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

private enum Native29WaterUVProbeError: Error, CustomStringConvertible, Sendable {
    case unsupportedOS, missingPackage, inputManifestMismatch(String), inputBytesMismatch(String), ownerMissing(String)
    case ownerModelAssociationMismatch(String), importedShapeMismatch(String), importedMultisetMismatch(String), missingExactUV1Alias(String, String), uv1AliasConflict(String)
    case unsupportedMeshInstanceAssociation(String), sceneUnavailable, snapshotUnavailable, snapshotOversize, outputOversize, outputCollision, noModelComponent
    case cpuWitnessUnavailable(String), controlInvalid(String), shaderBindingMismatch(String, String, Int), staleGeneration, deadline
    var description: String {
        switch self {
        case .unsupportedOS: return "Water2 UV probe requires iOS 26."
        case .missingPackage: return "Native29Diagnostic package is not bundled."
        case .inputManifestMismatch(let id): return "Pinned Water2 manifest mismatch: \(id)."
        case .inputBytesMismatch(let id): return "Pinned Water2 bytes/SHA mismatch: \(id)."
        case .ownerMissing(let id): return "Pinned Water2 owner missing: \(id)."
        case .ownerModelAssociationMismatch(let id): return "Pinned Water2 owner→prototype→LOD→resource association mismatch: \(id)."
        case .importedShapeMismatch(let id): return "Imported Water2 shape mismatch: \(id)."
        case .importedMultisetMismatch(let id): return "Imported Water2 UV1 multiset hash mismatch: \(id)."
        case .missingExactUV1Alias(let id, let alias): return "Imported exact UV1 alias unavailable or invalid (\(alias)): \(id)."
        case .uv1AliasConflict(let id): return "Imported UV1 and primvars:UV1 aliases disagree: \(id)."
        case .unsupportedMeshInstanceAssociation(let id): return "Imported mesh-instance association is unsupported: \(id)."
        case .sceneUnavailable: return "Water2 probe scene unavailable."
        case .snapshotUnavailable: return "Water2 probe snapshot returned no image."
        case .snapshotOversize: return "Water2 probe refused an oversized viewport snapshot."
        case .outputOversize: return "Water2 probe output exceeded its fixed byte budget."
        case .outputCollision: return "Water2 probe output collision; no overwrite."
        case .noModelComponent: return "Water2 entity has no ModelComponent."
        case .cpuWitnessUnavailable(let reason): return "Water2 CPU visible witness selection incomplete: \(reason)."
        case .controlInvalid(let reason): return "Water2 contemporaneous reference control invalid: \(reason)."
        case .shaderBindingMismatch(let owner, let mode, let index): return "Water2 \(owner) \(mode) witness \(index) mismatched same-frame references."
        case .staleGeneration: return "Water2 probe callback belonged to a stale generation."
        case .deadline: return "Water2 probe reached its 180-second cooperative deadline; in-flight SDK work may still unwind before cleanup."
        }
    }
}

private final class Native29WaterLoadState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Entity, Error>?
    private var cancellable: AnyCancellable?
    private var finished = false
    private var terminalResult: Result<Entity, Error>?
    func installContinuation(_ continuation: CheckedContinuation<Entity, Error>) {
        lock.lock(); defer { lock.unlock() }
        if let terminalResult { continuation.resume(with: terminalResult) }
        else if finished { continuation.resume(throwing: CancellationError()) }
        else { self.continuation = continuation }
    }
    func installCancellable(_ cancellable: AnyCancellable) {
        lock.lock(); defer { lock.unlock() }
        if finished { cancellable.cancel() } else { self.cancellable = cancellable }
    }
    func resolve(_ result: Result<Entity, Error>) {
        lock.lock(); guard !finished else { lock.unlock(); return }
        finished = true; terminalResult = result; let continuation = self.continuation; self.continuation = nil
        let cancellable = self.cancellable; self.cancellable = nil; lock.unlock()
        cancellable?.cancel(); continuation?.resume(with: result)
    }
    func cancel() { resolve(.failure(CancellationError())) }
}

private final class Native29ContextLoadState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Native29DiagnosticContext, Error>?
    private var finished = false
    private var terminalResult: Result<Native29DiagnosticContext, Error>?

    func installContinuation(_ continuation: CheckedContinuation<Native29DiagnosticContext, Error>) {
        lock.lock(); defer { lock.unlock() }
        if let terminalResult { continuation.resume(with: terminalResult) }
        else if finished { continuation.resume(throwing: CancellationError()) }
        else { self.continuation = continuation }
    }

    func resolve(_ result: Result<Native29DiagnosticContext, Error>) {
        lock.lock(); guard !finished else { lock.unlock(); return }
        finished = true; terminalResult = result; let continuation = self.continuation; self.continuation = nil; lock.unlock()
        continuation?.resume(with: result)
    }

    func cancel() { resolve(.failure(CancellationError())) }
}

private final class Native29WaterSnapshotState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage, Error>?
    private var finished = false
    private var terminalResult: Result<UIImage, Error>?

    func installContinuation(_ continuation: CheckedContinuation<UIImage, Error>) {
        lock.lock(); defer { lock.unlock() }
        if let terminalResult { continuation.resume(with: terminalResult) }
        else if finished { continuation.resume(throwing: CancellationError()) }
        else { self.continuation = continuation }
    }

    func resolve(_ result: Result<UIImage, Error>) {
        lock.lock(); guard !finished else { lock.unlock(); return }
        finished = true; terminalResult = result; let continuation = self.continuation; self.continuation = nil; lock.unlock()
        continuation?.resume(with: result)
    }

    func cancel() { resolve(.failure(CancellationError())) }
}
private struct Native29WaterUVProbeARView: UIViewRepresentable {
    @ObservedObject var model: Native29WaterUVProbeLabModel
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        view.cameraMode = .nonAR; view.automaticallyConfigureSession = false
        model.attach(view: view); return view
    }
    func updateUIView(_ view: ARView, context: Context) { model.attach(view: view) }
}
#endif
