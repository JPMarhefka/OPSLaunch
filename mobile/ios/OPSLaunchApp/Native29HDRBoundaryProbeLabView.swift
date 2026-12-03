// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import Combine
import CryptoKit
import Foundation
import Metal
import RealityKit
import SwiftUI
import UIKit
import OPSLaunchRangeRenderSupport

/// A generated-only ARView lab for the public post-process callback boundary.
/// It is deliberately not part of the ordinary Range route and never loads a
/// Native29 package, camera sky, Source asset, or product scene.
struct Native29HDRBoundaryProbeLabView: View {
    private let disableHDR: Bool
    private let autoCapture: Bool
    @StateObject private var model: Native29HDRBoundaryProbeLabModel

    init(disableHDR: Bool, autoCapture: Bool = false) {
        self.disableHDR = disableHDR
        self.autoCapture = autoCapture
        _model = StateObject(wrappedValue: Native29HDRBoundaryProbeLabModel(
            disableHDR: disableHDR, autoCapture: autoCapture))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ARView HDR boundary lab")
                .font(.title3.weight(.semibold))
            Text("DEBUG only · generated emissive patches · no Source or Range assets")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(disableHDR ? "Mode: ARView.disableHDR" : "Mode: baseline ARView HDR options")
                .font(.caption)
                .foregroundStyle(.secondary)
            Native29HDRBoundaryProbeARView(model: model)
                .aspectRatio(2.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            status
            HStack {
                Button("Start one probe") { model.start() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canStart)
                if autoCapture {
                    Text("Automatic start armed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text("The callback samples at most three fixed 4×4 interior ROIs. Raw bytes are bounded and are not a full-frame screenshot or appearance result.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("HDR Boundary")
        .onAppear { model.armIfRequested() }
        .onDisappear { model.cancel() }
    }

    @ViewBuilder
    private var status: some View {
        switch model.state {
        case .preparing:
            Label("Preparing generated fixture…", systemImage: "hourglass")
        case .ready:
            Label("Ready; press Start to install one callback route.", systemImage: "checkmark.seal")
        case .running:
            Label("Sampling the actual ARView callback boundary…", systemImage: "waveform.path.ecg")
        case .finished(let message):
            Label(message, systemImage: "checkmark.circle")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        case .unsupported(let message):
            Label(message, systemImage: "xmark.circle")
                .foregroundStyle(.secondary)
        case .cancelled:
            Label("Probe cancelled; no renderer retry is attempted.", systemImage: "pause.circle")
                .foregroundStyle(.secondary)
        }
    }
}

private struct Native29HDRBoundaryProbeARView: UIViewRepresentable {
    @ObservedObject var model: Native29HDRBoundaryProbeLabModel

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero,
                          cameraMode: .nonAR,
                          automaticallyConfigureSession: false)
        model.attach(view: view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        model.attach(view: view)
    }
}

@MainActor
private final class Native29HDRBoundaryProbeLabModel: ObservableObject {
    enum State: Equatable {
        case preparing
        case ready
        case running
        case finished(String)
        case failed(String)
        case unsupported(String)
        case cancelled
    }

    let disableHDR: Bool
    private let autoCapture: Bool
    @Published private(set) var state: State = .preparing
    private weak var attachedView: ARView?
    private var session: Native29HDRBoundaryProbeSession?
    private var didAttach = false
    private var didStart = false

    init(disableHDR: Bool, autoCapture: Bool) {
        self.disableHDR = disableHDR
        self.autoCapture = autoCapture
    }

    var canStart: Bool {
        !didStart && attachedView != nil && state == .ready
    }

    func attach(view: ARView) {
        if didAttach {
            guard attachedView === view else {
                if didStart {
                    session?.cancel(reason: "replacement-view")
                    if #available(iOS 26.0, *), let originalView = attachedView {
                        session?.teardown(on: originalView)
                    }
                }
                state = .failed("HDR boundary probe view replacement is unsupported; probe retired.")
                return
            }
            return
        }
        attachedView = view
        didAttach = true
        if #available(iOS 26.0, *) {
            state = .ready
            if autoCapture { start() }
        } else {
            state = .unsupported("HDR boundary lab requires iOS 26 public RealityKit APIs.")
        }
    }

    func armIfRequested() {
        if autoCapture, state == .ready { start() }
    }

    func start() {
        guard !didStart, let view = attachedView, #available(iOS 26.0, *) else { return }
        didStart = true
        state = .running
        do {
            let output = try Native29HDRBoundaryProbeSession.makeOutputDirectory()
            let session = try Native29HDRBoundaryProbeSession(
                outputURL: output, disableHDR: disableHDR,
                onTerminal: { [weak self] terminal in
                    Task { @MainActor [weak self] in self?.finish(terminal) }
                })
            self.session = session
            session.armDeadline()
            try session.prepare(on: view)
        } catch {
            session?.recordInstallFailure(error)
            session?.cancel(reason: "callback-install-failed")
            if #available(iOS 26.0, *) {
                teardownView()
            }
            state = .failed(error.localizedDescription)
        }
    }

    func cancel() {
        guard didStart else { return }
        if case .failed = state { return }
        session?.cancel(reason: "view-disappeared")
        if #available(iOS 26.0, *) {
            teardownView()
        }
        state = .cancelled
    }

    private func finish(_ terminal: String) {
        if #available(iOS 26.0, *) {
            teardownView()
        }
        if terminal.hasPrefix("PASS") {
            state = .finished(terminal)
        } else {
            state = .failed(terminal)
        }
    }

    @available(iOS 26.0, *)
    private func teardownView() {
        guard let view = attachedView else { return }
        session?.teardown(on: view)
    }
}

private enum Native29HDRBoundaryProbeSessionError: LocalizedError {
    case outputCollision
    case outputCreation(String)
    case noMetalDevice
    case missingDefaultLibrary
    case missingShader
    case mesh(String)
    case unsupported(String)
    case callback(String)

    var errorDescription: String? {
        switch self {
        case .outputCollision: return "HDR probe output directory collision."
        case .outputCreation(let detail): return "HDR probe output preparation failed: \(detail)"
        case .noMetalDevice: return "Metal device unavailable for the generated fixture."
        case .missingDefaultLibrary: return "Default Metal library unavailable for the generated fixture."
        case .missingShader: return "Generated HDR probe shader is missing from the app library."
        case .mesh(let detail): return "Generated HDR probe mesh failed: \(detail)"
        case .unsupported(let detail): return "HDR probe unsupported: \(detail)"
        case .callback(let detail): return "HDR probe callback failed: \(detail)"
        }
    }
}

private struct Native29HDRBoundarySourceDescriptor {
    let label: String
    let colorEncoding: String

    static func make(_ format: MTLPixelFormat) -> Self? {
        guard let descriptor = Native29HDRBoundaryProbeCapturePolicy.sourceFormat(
            rawValue: UInt64(format.rawValue)) else { return nil }
        return .init(label: descriptor.label, colorEncoding: descriptor.colorEncoding)
    }
}

private struct Native29HDRBoundaryCaptureDescriptor {
    static let bytesPerPixel = Native29HDRBoundaryProbeCapturePolicy.captureBytesPerPixel
    static let kind = "rgba32Float"
    static let label = "rgba32Float"
    static let representation = Native29HDRBoundaryProbeCapturePolicy.captureRepresentation.rawValue
    static let colorEncoding = "typed float4 lanes from Metal texture read; source transfer semantics retained separately"
}

private struct Native29HDRBoundaryScalarStats: Codable {
    let mean: Double?
    let minimum: Double?
    let maximum: Double?
    let totalCount: Int
    let finiteCount: Int
    let nonFiniteCount: Int
    let atOrAboveUnitCount: Int
    let formatSaturatedCount: Int?
}

private struct Native29HDRBoundaryPatchRecord: Codable {
    let patch: String
    let authoredRGB: [Float]
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let red: Native29HDRBoundaryScalarStats
    let green: Native29HDRBoundaryScalarStats
    let blue: Native29HDRBoundaryScalarStats
    let alpha: Native29HDRBoundaryScalarStats
}

private struct Native29HDRBoundaryTextureRecord: Codable {
    let formatRawValue: UInt64
    let formatLabel: String
    let colorEncoding: String
    let captureRepresentation: String
    let captureFormatRawValue: UInt64
    let captureFormatLabel: String
    let captureColorEncoding: String
    let targetFormatRawValue: UInt64
    let targetFormatLabel: String
    let width: Int
    let height: Int
    let sampleCount: Int
    let textureType: String
    let usage: String
    let storageMode: String
    let framebufferOnly: Bool
    let bytesPerRow: Int
    let byteCount: Int
    let sha256: String
    let rois: [Native29HDRBoundaryPatchRecord]
}

private struct Native29HDRBoundaryCallbackRecord: Codable {
    let callbackIndex: Int
    let callbackEventOrdinal: Int
    let projectionMatrix: [Float]
    let cameraWorldTransform: [Float]
    let projectionConvention: String
    let source: Native29HDRBoundaryTextureRecord
}

private struct Native29HDRBoundaryResult: Codable {
    let schema: String
    let status: String
    let mode: String
    let callbackEvents: Int
    let acceptedReadbackPairs: Int
    let ignoredCallbacks: Int
    let failures: [String]
    let records: [Native29HDRBoundaryCallbackRecord]
    let appVersion: String
    let osVersion: String
    let deviceName: String?
    let deviceRegistryID: UInt64?
}

private final class Native29HDRBoundaryProbeSession: @unchecked Sendable {
    private struct Reservation {
        let ticket: Native29HDRBoundaryProbeTicket
        let eventOrdinal: Int
    }

    private struct CallbackMetadata {
        let source: MTLTexture
        let sourceDescriptor: Native29HDRBoundarySourceDescriptor
        let targetFormat: MTLPixelFormat
        let layout: Native29HDRBoundaryProbeReadbackLayout
        let buffer: MTLBuffer
        let rois: [Native29HDRBoundaryProbeROI]
        let projection: [Float]
        let cameraWorld: [Float]
        let ticket: Native29HDRBoundaryProbeTicket
        let eventOrdinal: Int
    }

    private let outputURL: URL
    private let disableHDR: Bool
    private let lock = NSLock()
    /// Serializes cancellation/retirement against decode and final file
    /// publication. The state lock is never held across Data decoding or I/O.
    private let completionBoundaryLock = NSLock()
    private let onTerminal: (String) -> Void
    private var callbackEvents = 0
    private var acceptedReadbacks = 0
    private var pendingReadbacks = 0
    private var ticketLedger = Native29HDRBoundaryProbeTicketLedger()
    private var ignoredCallbacks = 0
    private var stopRequested = false
    private var finalized = false
    private var failures: [String] = []
    private var records: [Native29HDRBoundaryCallbackRecord] = []
    private var retainedBuffers: [Int: MTLBuffer] = [:]
    private var writtenBytes = 0
    private var cameraWorldTransform = simd_float4x4(1)
    private var deviceName: String?
    private var deviceRegistryID: UInt64?
    private var pipelineCache: [UInt64: MTLRenderPipelineState] = [:]
    private var capturePipeline: MTLComputePipelineState?
    private var deadlineWorkItem: DispatchWorkItem?
    private var sceneUpdateSubscription: Cancellable?
    private weak var attachedView: ARView?
    private var readinessGate = Native29HDRBoundaryProbeReadinessGate()
    private var readinessGeneration: UInt64?
    private var prepareWithDeviceInstalled = false
    private var postProcessInstalled = false

    init(outputURL: URL, disableHDR: Bool,
         onTerminal: @escaping (String) -> Void) throws {
        self.outputURL = outputURL
        self.disableHDR = disableHDR
        self.onTerminal = onTerminal
        try writeStage("prepared")
    }

    static func makeOutputDirectory() throws -> URL {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw Native29HDRBoundaryProbeSessionError.outputCreation("documents-unavailable")
        }
        let parent = documents.appendingPathComponent("Native29HDRBoundaryProbe", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let output = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: output.path) else {
                throw Native29HDRBoundaryProbeSessionError.outputCollision
            }
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            return output
        } catch let error as Native29HDRBoundaryProbeSessionError {
            throw error
        } catch {
            throw Native29HDRBoundaryProbeSessionError.outputCreation(error.localizedDescription)
        }
    }

    @MainActor
    @available(iOS 26.0, *)
    func prepare(on view: ARView) throws {
        attachedView = view
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw Native29HDRBoundaryProbeSessionError.noMetalDevice
        }
        guard let library = device.makeDefaultLibrary(),
              library.makeFunction(name: "native29HDRBoundarySurface") != nil else {
            throw Native29HDRBoundaryProbeSessionError.missingDefaultLibrary
        }

        let anchor = AnchorEntity(world: .zero)
        let camera = PerspectiveCamera()
        camera.position = SIMD3<Float>(0, 0, 5)
        camera.camera = PerspectiveCameraComponent(
            near: 0.1, far: 100, fieldOfViewInDegrees: 45, fieldOfViewOrientation: .vertical)
        anchor.addChild(camera)
        let mesh = try makeQuad(side: Native29HDRBoundaryProbePolicy.patchSide)
        for patch in Native29HDRBoundaryProbePatch.allCases {
            let material = try makeMaterial(patch: patch, library: library)
            let entity = ModelEntity(mesh: mesh, materials: [material])
            entity.position = SIMD3<Float>(patch.centerX, 0, 0)
            anchor.addChild(entity)
        }
        view.scene.addAnchor(anchor)
        cameraWorldTransform = camera.transform.matrix
        view.renderOptions = disableHDR ? .disableHDR : []
        let initialDevice = device
        view.renderCallbacks.prepareWithDevice = { [weak self] callbackDevice in
            self?.recordDevice(callbackDevice)
        }
        prepareWithDeviceInstalled = true
        recordDevice(initialDevice)

        guard let generation = lock.withLock({ () -> UInt64? in
            guard let generation = readinessGate.beginWaiting() else { return nil }
            readinessGeneration = generation
            return generation
        }) else {
            throw Native29HDRBoundaryProbeSessionError.callback("readiness-gate-unavailable")
        }
        try writeStage("waiting-for-scene-update", metadata: [
            "signal": "waiting-for-scene-update"
        ])
        let subscription = view.scene.subscribe(to: SceneEvents.Update.self) {
            [weak self, weak view] _ in
            Task { @MainActor [weak self, weak view] in
                guard let self, let view else { return }
                self.handleSceneUpdate(on: view)
            }
        }
        lock.withLock { sceneUpdateSubscription = subscription }
    }

    @MainActor
    @available(iOS 26.0, *)
    private func handleSceneUpdate(on view: ARView) {
        guard attachedView === view else { return }
        let width = Double(view.bounds.width)
        let height = Double(view.bounds.height)
        let windowAttached = view.window != nil
        let eligible = Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: windowAttached, viewportWidth: width, viewportHeight: height)
        guard let generation = lock.withLock({ readinessGeneration }),
              lock.withLock({ readinessGate.reserveInstallation(
                generation: generation, eligible: eligible) }) else { return }

        let subscription = lock.withLock {
            let subscription = sceneUpdateSubscription
            sceneUpdateSubscription = nil
            return subscription
        }
        subscription?.cancel()
        let metadata: [String: Any] = [
            "signal": "scene-update-observed",
            "windowAttached": windowAttached,
            "viewportWidth": width,
            "viewportHeight": height
        ]
        do {
            try writeStage("ready-before-postprocess", metadata: metadata)
            view.renderCallbacks.postProcess = { [weak self] context in
                self?.process(context)
            }
            lock.withLock { postProcessInstalled = true }
            try writeStage("callback-installed", metadata: metadata)
        } catch {
            recordInstallFailure(error)
            cancel(reason: "callback-install-failed")
            teardown(on: view)
        }
    }

    func recordInstallFailure(_ error: Error) {
        let detail = String(error.localizedDescription.prefix(1024))
        try? writeStage("failure", failure: detail)
    }

    private func writeStage(_ stage: String, failure: String? = nil,
                            metadata: [String: Any] = [:]) throws {
        var stageValue: [String: Any] = [
            "schema": "Native29.ARViewHDRBoundary.stage.v1",
            "stage": stage,
            "mode": disableHDR ? "disableHDR" : "baseline",
            "maximumCallbackEvents": Native29HDRBoundaryProbePolicy.callbackLimit,
            "maximumReadbackPairs": Native29HDRBoundaryProbePolicy.readbackPairLimit,
            "aggregateFileLimit": Native29HDRBoundaryProbePolicy.aggregateFileLimit,
            "sourceInputs": "generated-only; no Native29 package or Source assets",
        ]
        if let failure { stageValue["failure"] = failure }
        for (key, metadataValue) in metadata { stageValue[key] = metadataValue }
        try Self.writeJSON(stageValue, to: outputURL.appendingPathComponent("STAGE.json"))
    }

    func armDeadline() {
        let work = DispatchWorkItem { [weak self] in
            self?.cancel(reason: "deadline-15-seconds")
        }
        lock.withLock { deadlineWorkItem = work }
        DispatchQueue.main.asyncAfter(deadline: .now() + Native29HDRBoundaryProbePolicy.deadlineSeconds,
                                       execute: work)
    }

    func cancel(reason: String) {
        let detail = String(reason.prefix(1024))
        let result = completionBoundaryLock.withLock { () -> (Cancellable?, Bool, Bool) in
            lock.withLock {
                readinessGate.cancel()
                readinessGeneration = nil
                let subscription = sceneUpdateSubscription
                sceneUpdateSubscription = nil
                guard !finalized else { return (subscription, false, false) }
                guard !ticketLedger.retired else {
                    return (subscription, pendingReadbacks == 0, false)
                }
                stopRequested = true
                ticketLedger.retire()
                pendingReadbacks = ticketLedger.pendingCount
                failures.append(detail)
                return (subscription, pendingReadbacks == 0, true)
            }
        }
        let subscription = result.0
        subscription?.cancel()
        if result.2 { try? writeStage("failure", failure: detail) }
        if result.1 { finalizeIfReady() }
    }

    @MainActor
    @available(iOS 26.0, *)
    func teardown(on view: ARView) {
        guard attachedView === view else { return }
        let ownership = lock.withLock {
            readinessGate.cancel()
            readinessGeneration = nil
            let subscription = sceneUpdateSubscription
            sceneUpdateSubscription = nil
            let postProcess = postProcessInstalled
            let prepareWithDevice = prepareWithDeviceInstalled
            postProcessInstalled = false
            prepareWithDeviceInstalled = false
            return (subscription, postProcess, prepareWithDevice)
        }
        ownership.0?.cancel()
        if ownership.1 { view.renderCallbacks.postProcess = nil }
        if ownership.2 { view.renderCallbacks.prepareWithDevice = nil }
        view.scene.anchors.removeAll()
    }

    private func recordDevice(_ device: MTLDevice) {
        lock.withLock {
            deviceName = device.name
            deviceRegistryID = device.registryID
        }
    }

    @available(iOS 26.0, *)
    private func process(_ context: ARView.PostProcessContext) {
        let reservation: Reservation? = lock.withLock {
            callbackEvents += 1
            let ordinal = callbackEvents
            guard !stopRequested,
                  Native29HDRBoundaryProbePolicy.accepts(callbackEvent: ordinal,
                                                         acceptedReadbacks: acceptedReadbacks) else {
                ignoredCallbacks += 1
                return nil
            }
            guard let ticket = ticketLedger.reserve() else {
                ignoredCallbacks += 1
                return nil
            }
            acceptedReadbacks = ticketLedger.reservedCount
            pendingReadbacks = ticketLedger.pendingCount
            if acceptedReadbacks == Native29HDRBoundaryProbePolicy.readbackPairLimit {
                stopRequested = true
                ticketLedger.stopReservations()
            }
            return Reservation(ticket: ticket, eventOrdinal: ordinal)
        }

        do {
            try encodePassThrough(context)
        } catch {
            fail(reservation: reservation, reason: "pass-through:\(error.localizedDescription)")
            return
        }
        guard let reservation else {
            finalizeIfReady()
            return
        }

        do {
            let source = context.sourceColorTexture
            let target = context.targetColorTexture
            let descriptor = try validateTextures(source: source, target: target)
            let cameraWorld = lock.withLock { cameraWorldTransform }
            let viewProjection = try Native29HDRBoundaryProbeLayout.viewProjection(
                callbackProjection: context.projection, cameraWorldTransform: cameraWorld)
            let rois = try Native29HDRBoundaryProbeLayout.deriveROIs(
                viewProjection: viewProjection, width: source.width, height: source.height)
            let layout = try Native29HDRBoundaryProbeReadbackLayout(
                bytesPerPixel: Native29HDRBoundaryCaptureDescriptor.bytesPerPixel)
            guard let buffer = context.device.makeBuffer(length: layout.totalBytes, options: .storageModeShared) else {
                throw Native29HDRBoundaryProbeSessionError.callback("shared-readback-buffer-allocation")
            }
            memset(buffer.contents(), 0, layout.totalBytes)
            try encodeTypedCapture(source: source, buffer: buffer, layout: layout,
                                   rois: rois, commandBuffer: context.commandBuffer,
                                   device: context.device)
            let metadata = CallbackMetadata(
                source: source, sourceDescriptor: descriptor, targetFormat: target.pixelFormat,
                layout: layout, buffer: buffer,
                rois: rois, projection: Self.matrixValues(context.projection),
                cameraWorld: Self.matrixValues(cameraWorld), ticket: reservation.ticket,
                eventOrdinal: reservation.eventOrdinal)
            lock.withLock { retainedBuffers[reservation.ticket.index] = buffer }
            context.commandBuffer.addCompletedHandler { [weak self, metadata] commandBuffer in
                self?.complete(metadata, commandStatus: commandBuffer.status,
                               commandError: commandBuffer.error)
            }
        } catch {
            fail(reservation: reservation, reason: "capture:\(error.localizedDescription)")
        }
    }

    private func validateTextures(source: MTLTexture,
                                  target: MTLTexture) throws -> Native29HDRBoundarySourceDescriptor {
        guard source.width > 0, source.height > 0,
              source.width == target.width, source.height == target.height else {
            throw Native29HDRBoundaryProbeSessionError.unsupported("source-target-dimensions")
        }
        guard source.textureType == .type2D, target.textureType == .type2D,
              source.depth == 1, target.depth == 1,
              source.arrayLength == 1, target.arrayLength == 1,
              source.sampleCount == 1, target.sampleCount == 1 else {
            throw Native29HDRBoundaryProbeSessionError.unsupported("texture-shape-or-sampling")
        }
        guard !source.isFramebufferOnly, !target.isFramebufferOnly else {
            throw Native29HDRBoundaryProbeSessionError.unsupported("framebuffer-only-texture")
        }
        guard let descriptor = Native29HDRBoundarySourceDescriptor.make(source.pixelFormat) else {
            throw Native29HDRBoundaryProbeSessionError.unsupported(
                "pixel-format-raw-\(source.pixelFormat.rawValue)")
        }
        return descriptor
    }

    @available(iOS 26.0, *)
    private func encodeTypedCapture(source: MTLTexture,
                                    buffer: MTLBuffer,
                                    layout: Native29HDRBoundaryProbeReadbackLayout,
                                    rois: [Native29HDRBoundaryProbeROI],
                                    commandBuffer: MTLCommandBuffer,
                                    device: MTLDevice) throws {
        guard source.usage.rawValue == 0 || source.usage.contains(.shaderRead) else {
            throw Native29HDRBoundaryProbeSessionError.unsupported("source-shader-read-usage")
        }
        guard rois.count == Native29HDRBoundaryProbePatch.allCases.count,
              rois.allSatisfy({ $0.x >= 0 && $0.y >= 0 &&
                  $0.x + $0.width <= source.width && $0.y + $0.height <= source.height }) else {
            throw Native29HDRBoundaryProbeSessionError.callback("typed-capture-roi-bounds")
        }
        guard let pipeline = try makeCapturePipeline(device: device),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw Native29HDRBoundaryProbeSessionError.callback("make-typed-capture-encoder")
        }
        var parameters = [UInt32](repeating: 0, count: 4 + rois.count * 4)
        parameters[0] = UInt32(layout.rowBytes / Native29HDRBoundaryCaptureDescriptor.bytesPerPixel)
        parameters[1] = UInt32(rois.count)
        parameters[2] = UInt32(Native29HDRBoundaryProbePolicy.ROIWidth)
        parameters[3] = UInt32(Native29HDRBoundaryProbePolicy.ROIHeight)
        for (index, roi) in rois.enumerated() {
            let base = 4 + index * 4
            parameters[base] = UInt32(roi.x)
            parameters[base + 1] = UInt32(roi.y)
            parameters[base + 2] = UInt32(roi.width)
            parameters[base + 3] = UInt32(roi.height)
        }
        encoder.setBytes(parameters, length: parameters.count * MemoryLayout<UInt32>.stride, index: 0)
        encoder.setTexture(source, index: 0)
        encoder.setBuffer(buffer, offset: 0, index: 1)
        encoder.setComputePipelineState(pipeline)
        let threads = MTLSize(width: rois.count * Native29HDRBoundaryProbePolicy.ROIWidth,
                              height: Native29HDRBoundaryProbePolicy.ROIHeight, depth: 1)
        let width = max(1, min(pipeline.threadExecutionWidth, threads.width))
        let threadgroup = MTLSize(width: width, height: 1, depth: 1)
        encoder.dispatchThreads(threads, threadsPerThreadgroup: threadgroup)
        encoder.endEncoding()
    }

    private func makeCapturePipeline(device: MTLDevice) throws -> MTLComputePipelineState? {
        if let capturePipeline = lock.withLock({ capturePipeline }) { return capturePipeline }
        guard let library = device.makeDefaultLibrary(),
              let function = library.makeFunction(name: "native29HDRBoundaryCaptureROIs") else {
            throw Native29HDRBoundaryProbeSessionError.missingShader
        }
        do {
            let pipeline = try device.makeComputePipelineState(function: function)
            lock.withLock { capturePipeline = pipeline }
            return pipeline
        } catch {
            throw Native29HDRBoundaryProbeSessionError.callback("typed-capture-pipeline:\(error)")
        }
    }

    @available(iOS 26.0, *)
    private func encodePassThrough(_ context: ARView.PostProcessContext) throws {
        let source = context.sourceColorTexture
        let target = context.targetColorTexture
        guard source.width == target.width, source.height == target.height,
              source.textureType == .type2D, target.textureType == .type2D,
              source.sampleCount == 1, target.sampleCount == 1,
              !source.isFramebufferOnly, !target.isFramebufferOnly else {
            throw Native29HDRBoundaryProbeSessionError.unsupported("pass-through-texture-shape")
        }
        if source.pixelFormat == target.pixelFormat {
            guard let blit = context.commandBuffer.makeBlitCommandEncoder() else {
                throw Native29HDRBoundaryProbeSessionError.callback("pass-through-blit-encoder")
            }
            blit.copy(from: source, sourceSlice: 0, sourceLevel: 0,
                      sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: source.width, height: source.height, depth: 1),
                      to: target, destinationSlice: 0, destinationLevel: 0,
                      destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.endEncoding()
            return
        }
        guard (source.usage.rawValue == 0 || source.usage.contains(.shaderRead)),
              target.usage.contains(.renderTarget) else {
            throw Native29HDRBoundaryProbeSessionError.unsupported("format-copy-usage")
        }
        let pipeline = try makeCopyPipeline(device: context.device,
                                            targetFormat: target.pixelFormat)
        let pass = MTLRenderPassDescriptor()
        guard let attachment = pass.colorAttachments[0] else {
            throw Native29HDRBoundaryProbeSessionError.callback("target-color-attachment")
        }
        attachment.texture = target
        attachment.loadAction = .dontCare
        attachment.storeAction = .store
        guard let encoder = context.commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw Native29HDRBoundaryProbeSessionError.callback("format-copy-render-encoder")
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func makeCopyPipeline(device: MTLDevice,
                                  targetFormat: MTLPixelFormat) throws -> MTLRenderPipelineState {
        let key = UInt64(targetFormat.rawValue)
        if let cached = lock.withLock({ pipelineCache[key] }) { return cached }
        guard let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "native29HDRBoundaryCopyVertex"),
              let fragment = library.makeFunction(name: "native29HDRBoundaryCopyFragment") else {
            throw Native29HDRBoundaryProbeSessionError.missingShader
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = targetFormat
        let pipeline: MTLRenderPipelineState
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw Native29HDRBoundaryProbeSessionError.callback("format-copy-pipeline:\(error)")
        }
        lock.withLock { pipelineCache[key] = pipeline }
        return pipeline
    }

    private func complete(_ metadata: CallbackMetadata,
                          commandStatus: MTLCommandBufferStatus,
                          commandError: Error?) {
        completionBoundaryLock.lock()
        var shouldFinalize = false
        defer {
            completionBoundaryLock.unlock()
            if shouldFinalize { finalizeIfReady() }
        }

        let current = lock.withLock {
            ticketLedger.canPublish(metadata.ticket)
        }
        guard current else {
            lock.withLock {
                _ = ticketLedger.complete(metadata.ticket, publish: false)
                pendingReadbacks = ticketLedger.pendingCount
                retainedBuffers.removeValue(forKey: metadata.ticket.index)
            }
            shouldFinalize = lock.withLock { stopRequested && pendingReadbacks == 0 && !finalized }
            return
        }

        guard commandStatus == .completed, commandError == nil else {
            lock.withLock {
                let errorDescription = commandError.map { String(describing: $0) } ?? "none"
                failures.append("completion-gpu:status=\(String(describing: commandStatus));error=\(errorDescription)")
                stopRequested = true
                ticketLedger.stopReservations()
                _ = ticketLedger.complete(metadata.ticket, publish: false)
                pendingReadbacks = ticketLedger.pendingCount
                retainedBuffers.removeValue(forKey: metadata.ticket.index)
            }
            shouldFinalize = lock.withLock { stopRequested && pendingReadbacks == 0 && !finalized }
            return
        }

        do {
            let data = Data(bytes: metadata.buffer.contents(), count: metadata.layout.totalBytes)
            let rois = try decode(data: data, layout: metadata.layout, rois: metadata.rois)
            let path = outputURL.appendingPathComponent(
                String(format: "callback-%03d-typed-rgba32float-roi.raw", metadata.ticket.index))
            try persist(data, to: path)
            let record = Native29HDRBoundaryCallbackRecord(
                callbackIndex: metadata.ticket.index,
                callbackEventOrdinal: metadata.eventOrdinal,
                projectionMatrix: metadata.projection,
                cameraWorldTransform: metadata.cameraWorld,
                projectionConvention: Native29HDRBoundaryProbePolicy.rasterConvention,
                source: Native29HDRBoundaryTextureRecord(
                    formatRawValue: UInt64(metadata.source.pixelFormat.rawValue),
                    formatLabel: metadata.sourceDescriptor.label,
                    colorEncoding: metadata.sourceDescriptor.colorEncoding,
                    captureRepresentation: Native29HDRBoundaryCaptureDescriptor.representation,
                    captureFormatRawValue: UInt64(MTLPixelFormat.rgba32Float.rawValue),
                    captureFormatLabel: Native29HDRBoundaryCaptureDescriptor.label,
                    captureColorEncoding: Native29HDRBoundaryCaptureDescriptor.colorEncoding,
                    targetFormatRawValue: UInt64(metadata.targetFormat.rawValue),
                    targetFormatLabel: String(describing: metadata.targetFormat),
                    width: metadata.source.width,
                    height: metadata.source.height,
                    sampleCount: metadata.source.sampleCount,
                    textureType: String(describing: metadata.source.textureType),
                    usage: String(describing: metadata.source.usage),
                    storageMode: String(describing: metadata.source.storageMode),
                    framebufferOnly: metadata.source.isFramebufferOnly,
                    bytesPerRow: metadata.layout.rowBytes,
                    byteCount: data.count,
                    sha256: Self.sha256(data),
                        rois: rois))
            lock.withLock {
                let outcome = ticketLedger.complete(metadata.ticket, publish: true)
                pendingReadbacks = ticketLedger.pendingCount
                if outcome == .published {
                    records.append(record)
                }
                retainedBuffers.removeValue(forKey: metadata.ticket.index)
            }
        } catch {
            lock.withLock {
                failures.append("completion:\(error.localizedDescription)")
                stopRequested = true
                ticketLedger.stopReservations()
                _ = ticketLedger.complete(metadata.ticket, publish: false)
                pendingReadbacks = ticketLedger.pendingCount
                retainedBuffers.removeValue(forKey: metadata.ticket.index)
            }
        }
        shouldFinalize = lock.withLock { stopRequested && pendingReadbacks == 0 && !finalized }
    }

    private func decode(data: Data,
                        layout: Native29HDRBoundaryProbeReadbackLayout,
                        rois: [Native29HDRBoundaryProbeROI]) throws -> [Native29HDRBoundaryPatchRecord] {
        guard data.count >= layout.totalBytes else {
            throw Native29HDRBoundaryProbeSessionError.callback("readback-byte-count")
        }
        return try rois.enumerated().map { index, roi in
            var red = ScalarAccumulator()
            var green = ScalarAccumulator()
            var blue = ScalarAccumulator()
            var alpha = ScalarAccumulator()
            for y in 0..<roi.height {
                for x in 0..<roi.width {
                    let offset = layout.offsets[index] + y * layout.rowBytes +
                        x * Native29HDRBoundaryCaptureDescriptor.bytesPerPixel
                    let values = try Native29HDRBoundaryProbeCaptureDecoder.decodeRGBA32Float(
                        data, offset: offset)
                    red.add(values.x); green.add(values.y); blue.add(values.z); alpha.add(values.w)
                }
            }
            return Native29HDRBoundaryPatchRecord(
                patch: String(describing: roi.patch),
                authoredRGB: [roi.patch.emissiveRGB.x,
                              roi.patch.emissiveRGB.y,
                              roi.patch.emissiveRGB.z],
                x: roi.x, y: roi.y, width: roi.width, height: roi.height,
                red: red.result(), green: green.result(), blue: blue.result(), alpha: alpha.result())
        }
    }

    private struct ScalarAccumulator {
        var sum = 0.0
        var minimum = Double.infinity
        var maximum = -Double.infinity
        var totalCount = 0
        var finiteCount = 0
        var nonFiniteCount = 0
        var atOrAboveUnitCount = 0

        mutating func add(_ value: Float) {
            totalCount += 1
            guard value.isFinite else { nonFiniteCount += 1; return }
            finiteCount += 1
            let d = Double(value)
            sum += d; minimum = min(minimum, d); maximum = max(maximum, d)
            if value >= 1 { atOrAboveUnitCount += 1 }
        }

        func result() -> Native29HDRBoundaryScalarStats {
            Native29HDRBoundaryScalarStats(
                mean: finiteCount == 0 ? nil : sum / Double(finiteCount),
                minimum: finiteCount == 0 ? nil : minimum,
                maximum: finiteCount == 0 ? nil : maximum,
                totalCount: totalCount, finiteCount: finiteCount,
                nonFiniteCount: nonFiniteCount,
                atOrAboveUnitCount: atOrAboveUnitCount,
                formatSaturatedCount: nil)
        }
    }

    private func fail(reservation: Reservation?, reason: String) {
        let shouldFinalize = completionBoundaryLock.withLock { () -> Bool in
            lock.withLock { () -> Bool in
                failures.append(reason)
                stopRequested = true
                ticketLedger.stopReservations()
                if let reservation {
                    _ = ticketLedger.complete(reservation.ticket, publish: false)
                    retainedBuffers.removeValue(forKey: reservation.ticket.index)
                }
                pendingReadbacks = ticketLedger.pendingCount
                return pendingReadbacks == 0
            }
        }
        if shouldFinalize { finalizeIfReady() }
    }

    private func finalizeIfReady() {
        completionBoundaryLock.lock()
        defer { completionBoundaryLock.unlock() }
        let state: (callbackEvents: Int, acceptedReadbacks: Int, ignoredCallbacks: Int,
                    failures: [String], records: [Native29HDRBoundaryCallbackRecord],
                    deviceName: String?, deviceRegistryID: UInt64?)? = lock.withLock {
            guard !finalized, stopRequested, pendingReadbacks == 0 else { return nil }
            finalized = true
            deadlineWorkItem?.cancel()
            return (callbackEvents, acceptedReadbacks, ignoredCallbacks, failures, records,
                    deviceName, deviceRegistryID)
        }
        guard let state else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let snapshot = Native29HDRBoundaryResult(
            schema: "Native29.ARViewHDRBoundary.result.v2",
            status: state.failures.isEmpty ? "PASS_CALLBACK_BOUNDARY_ONLY" : "STOPPED_WITH_FAILURE",
            mode: disableHDR ? "disableHDR" : "baseline",
            callbackEvents: state.callbackEvents,
            acceptedReadbackPairs: state.acceptedReadbacks,
            ignoredCallbacks: state.ignoredCallbacks,
            failures: state.failures,
            records: state.records,
            appVersion: "\(version) (\(build))",
            osVersion: UIDevice.current.systemVersion,
            deviceName: state.deviceName,
            deviceRegistryID: state.deviceRegistryID)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try persist(data, to: outputURL.appendingPathComponent("RESULT.json"))
        } catch {
            onTerminal("STOPPED_WITH_FAILURE result-write:\(error.localizedDescription)")
            return
        }
        let terminal = snapshot.status == "PASS_CALLBACK_BOUNDARY_ONLY"
            ? "PASS_CALLBACK_BOUNDARY_ONLY · \(outputURL.lastPathComponent)"
            : "STOPPED_WITH_FAILURE · \(outputURL.lastPathComponent)"
        DispatchQueue.main.async { [onTerminal] in onTerminal(terminal) }
    }

    private func persist(_ data: Data, to url: URL) throws {
        let allowed = Native29HDRBoundaryProbePolicy.aggregateFileLimit
        let shouldWrite = lock.withLock {
            guard writtenBytes + data.count <= allowed else { return false }
            writtenBytes += data.count
            return true
        }
        guard shouldWrite else {
            throw Native29HDRBoundaryProbeSessionError.outputCreation("aggregate-file-cap")
        }
        try data.write(to: url, options: .atomic)
    }

    private static func writeJSON(_ value: [String: Any], to url: URL) throws {
        guard JSONSerialization.isValidJSONObject(value) else {
            throw Native29HDRBoundaryProbeSessionError.outputCreation("invalid-stage-json")
        }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func matrixValues(_ matrix: simd_float4x4) -> [Float] {
        [matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z, matrix.columns.0.w,
         matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z, matrix.columns.1.w,
         matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z, matrix.columns.2.w,
         matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z, matrix.columns.3.w]
    }

    @MainActor
    private func makeQuad(side: Float) throws -> MeshResource {
        let half = side * 0.5
        var descriptor = MeshDescriptor(name: "native29-hdr-boundary-quad")
        descriptor.positions = MeshBuffer([
            SIMD3<Float>(-half, -half, 0), SIMD3<Float>(half, -half, 0),
            SIMD3<Float>(half, half, 0), SIMD3<Float>(-half, half, 0)])
        descriptor.normals = MeshBuffer([SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 1), count: 4))
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3])
        descriptor.materials = .allFaces(0)
        do { return try MeshResource.generate(from: [descriptor]) }
        catch { throw Native29HDRBoundaryProbeSessionError.mesh(error.localizedDescription) }
    }

    @MainActor
    @available(iOS 26.0, *)
    private func makeMaterial(patch: Native29HDRBoundaryProbePatch,
                              library: MTLLibrary) throws -> CustomMaterial {
        let base = UnlitMaterial(color: .white, applyPostProcessToneMap: true)
        let shader = CustomMaterial.SurfaceShader(named: "native29HDRBoundarySurface", in: library)
        do {
            var material = try CustomMaterial(from: base, surfaceShader: shader)
            let color = patch.emissiveRGB
            material.custom.value = SIMD4<Float>(color.x, color.y, color.z, 1)
            material.faceCulling = .none
            material.blending = .opaque
            return material
        } catch {
            throw Native29HDRBoundaryProbeSessionError.mesh("material:\(error.localizedDescription)")
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock(); defer { unlock() }
        return try body()
    }
}

#endif
