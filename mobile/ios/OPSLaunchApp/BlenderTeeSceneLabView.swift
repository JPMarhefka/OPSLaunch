// SPDX-License-Identifier: AGPL-3.0-or-later

#if DEBUG
import CoreImage
import CryptoKit
import ImageIO
import MetalKit
import SwiftUI
import UIKit
import OPSLaunchRangeRenderSupport

@MainActor
final class BlenderTeeSceneLabModel: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @Published var state: LoadState = .loading
    @Published var mode: BlenderTeeDiagnosticMode = .referencePNG
    @Published var referenceImage: CGImage?
    @Published var colorImage: CGImage?
    @Published var depthImage: CGImage?
    @Published var colorFloatData: Data?
    @Published var depthFloatData: Data?
    @Published var textureDimensions = CGSize(width: 2622, height: 1206)
    @Published var probeResources: BlenderTeePreparedProbeResources?
    @Published var colorStatus = "Scene-linear EXR: checking ImageIO support…"
    @Published var depthStatus = "Camera-Z EXR: checking ImageIO support…"
    @Published var probeStatus = "Waiting for Metal drawable acknowledgement…"
    let contract = BlenderTeeDiagnosticContract.diagnosticDefault
    private var loadingTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0

    init() { reload() }

    func reload() {
        loadingTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        state = .loading
        probeResources = nil
        loadingTask = Task { [weak self] in
            do {
                let loaded = try await BlenderTeeSceneAssetLoader.load()
                guard !Task.isCancelled, let self, self.loadGeneration == generation else { return }
                self.referenceImage = loaded.referenceImage
                self.colorImage = loaded.colorImage
                self.depthImage = loaded.depthImage
                self.colorFloatData = loaded.colorFloatData
                self.depthFloatData = loaded.depthFloatData
                self.textureDimensions = loaded.textureDimensions
                self.colorStatus = loaded.colorImage == nil
                    ? "Scene-linear EXR: ImageIO decode unavailable on this OS; bytes and hash verified off main actor."
                    : "Scene-linear EXR: decoded with ImageIO/Core Image; no AgX transform applied."
                self.depthStatus = loaded.depthReadbackDescription
                self.state = .ready
                if let colorFloatData = loaded.colorFloatData,
                   let depthFloatData = loaded.depthFloatData {
                    let preparation = await BlenderTeeProbeResourceBuilder.prepare(
                        colorFloatData: colorFloatData, depthFloatData: depthFloatData,
                        dimensions: loaded.textureDimensions)
                    guard !Task.isCancelled, self.loadGeneration == generation else { return }
                    self.probeResources = preparation.resources
                    if let error = preparation.error {
                        self.probeStatus = "Metal probe preparation failed; no drawable was submitted. \(error)"
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.loadGeneration == generation else { return }
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        loadingTask?.cancel()
        loadingTask = nil
        loadGeneration &+= 1
    }

    deinit { loadingTask?.cancel() }
}

private struct BlenderTeeLoadedAssets: @unchecked Sendable {
    let referenceImage: CGImage?
    let colorImage: CGImage?
    let depthImage: CGImage?
    let colorFloatData: Data?
    let depthFloatData: Data?
    let textureDimensions: CGSize
    let depthReadbackDescription: String
}

private enum BlenderTeeSceneAssetLoader {
    enum Error: LocalizedError {
        case missingResource(String)
        case malformedDescriptor
        case contractMismatch
        case hashMismatch(String)

        var errorDescription: String? {
            switch self {
            case .missingResource(let name): return "Missing staged Tee resource: \(name)."
            case .malformedDescriptor: return "The staged Tee provenance descriptor is invalid."
            case .contractMismatch: return "The staged Tee descriptor does not match the sealed diagnostic contract."
            case .hashMismatch(let name): return "The staged Tee resource hash did not match \(name)."
            }
        }
    }

    static func load() async throws -> BlenderTeeLoadedAssets {
        guard let descriptorURL = Bundle.main.url(forResource: "BlenderTeeContract", withExtension: "json", subdirectory: "RangeAssets"),
              let referenceURL = Bundle.main.url(forResource: "BlenderTeeReference", withExtension: "png", subdirectory: "RangeAssets"),
              let colorURL = Bundle.main.url(forResource: "BlenderTeeColor", withExtension: "exr", subdirectory: "RangeAssets"),
              let depthURL = Bundle.main.url(forResource: "BlenderTeeDepth", withExtension: "exr", subdirectory: "RangeAssets") else {
            throw Error.missingResource("RangeAssets")
        }

        return try await Task.detached(priority: .utility) {
            let descriptorData = try Data(contentsOf: descriptorURL, options: [.mappedIfSafe])
            let descriptor = try JSONDecoder().decode(BlenderTeeDiagnosticContract.self, from: descriptorData)
            guard descriptor == BlenderTeeDiagnosticContract.diagnosticDefault else { throw Error.contractMismatch }
            _ = try descriptor.requiredPair()
            let referenceData = try Data(contentsOf: referenceURL, options: [.mappedIfSafe])
            let colorData = try Data(contentsOf: colorURL, options: [.mappedIfSafe])
            let depthData = try Data(contentsOf: depthURL, options: [.mappedIfSafe])
            let resources = descriptor.requiredResources
            try verify(referenceData, resource: resources.first { $0.semantic == .referencePNG })
            try verify(colorData, resource: resources.first { $0.semantic == .sceneLinearColor })
            try verify(depthData, resource: resources.first { $0.semantic == .cameraZ })
            let referenceImage = decode(referenceData)
            let colorImage = decode(colorData)
            let depthImage = decode(depthData)
            let colorFloats = colorImage.flatMap { floatBytes(from: $0, channels: 4) }
            let depthFloats = depthImage.flatMap { floatBytes(from: $0, channels: 1) }
            let dimensions = CGSize(width: depthImage?.width ?? 2622, height: depthImage?.height ?? 1206)
            let depthReadbackDescription: String
            if let depthImage, let depthFloats,
               let ball = floatSample(depthFloats, image: depthImage, x: 1311, y: 1092),
               let bag = floatSample(depthFloats, image: depthImage, x: 877, y: 965),
               let sky = floatSample(depthFloats, image: depthImage, x: 0, y: 0) {
                depthReadbackDescription = String(format: "Camera-Z EXR: native 32-bit scalar readback; ball pixel (1311,1092)=%.6f, bag pixel (877,965)=%.6f, sky sentinel=%.1f; no color management.", ball, bag, sky)
            } else {
                depthReadbackDescription = "Camera-Z EXR: native scalar readback unavailable on this OS; depth proof is fail-closed."
            }
            return BlenderTeeLoadedAssets(referenceImage: referenceImage, colorImage: colorImage, depthImage: depthImage,
                                          colorFloatData: colorFloats, depthFloatData: depthFloats,
                                          textureDimensions: dimensions, depthReadbackDescription: depthReadbackDescription)
        }.value
    }

    private static func verify(_ data: Data, resource: BlenderTeeResource?) throws {
        guard let resource else { throw Error.malformedDescriptor }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == resource.sha256, data.count == resource.byteCount else {
            throw Error.hashMismatch(resource.path)
        }
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func floatBytes(from image: CGImage, channels: Int) -> Data? {
        guard channels > 0, image.bitsPerComponent == 32,
              image.bitsPerPixel == channels * 32,
              image.bitmapInfo.rawValue == (channels == 4 ? 8451 : 8448),
              let providerData = image.dataProvider?.data else { return nil }
        let rowBytes = image.width * channels * MemoryLayout<Float>.size
        guard image.bytesPerRow >= rowBytes,
              CFDataGetLength(providerData) >= image.bytesPerRow * image.height,
              let source = CFDataGetBytePtr(providerData) else { return nil }
        var packed = Data(count: rowBytes * image.height)
        packed.withUnsafeMutableBytes { destination in
            guard let destination = destination.baseAddress else { return }
            for row in 0..<image.height {
                memcpy(destination.advanced(by: row * rowBytes),
                       source.advanced(by: row * image.bytesPerRow), rowBytes)
            }
        }
        return packed
    }

    private static func floatSample(_ data: Data, image: CGImage, x: Int, y: Int) -> Float? {
        guard x >= 0, x < image.width, y >= 0, y < image.height,
              image.bitsPerComponent == 32, image.bitsPerPixel == 32 else { return nil }
        let offset = y * image.width * MemoryLayout<Float>.size + x * MemoryLayout<Float>.size
        guard offset + 4 <= data.count else { return nil }
        return data.withUnsafeBytes { raw in raw.load(fromByteOffset: offset, as: Float.self) }
    }
}

struct BlenderTeeSceneLabView: View {
    @StateObject private var model = BlenderTeeSceneLabModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Picker("Diagnostic mode", selection: $model.mode) {
                    Text("Reference PNG").tag(BlenderTeeDiagnosticMode.referencePNG)
                    Text("Scene-linear EXR").tag(BlenderTeeDiagnosticMode.sceneLinearEXR)
                    Text("Camera-Z EXR").tag(BlenderTeeDiagnosticMode.cameraZDepthEXR)
                    Text("Occlusion probe").tag(BlenderTeeDiagnosticMode.occlusionProbe)
                }
                .pickerStyle(.segmented)

                GroupBox {
                    content
                        .frame(maxWidth: .infinity, minHeight: 260)
                } label: {
                    Text(modeTitle).font(.headline)
                }

                diagnosticNotes
            }
            .padding()
        }
        .scrollContentBackground(.hidden)
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("Blender Scene Lab")
        .onDisappear { model.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Experimental fixed Tee handoff").font(.title3.weight(.semibold))
            Text("Diagnostic presentation only · exact aspect (model.contract.camera.projection.viewport.width) × (model.contract.camera.projection.viewport.height)")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            switch model.state {
            case .loading: Label("Preparing hashes and decode off the main actor…", systemImage: "hourglass")
            case .ready: Label("Sealed v47 provenance verified · runtime admission false", systemImage: "checkmark.seal")
            case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.mode {
        case .referencePNG:
            if let image = model.referenceImage {
                Image(decorative: image, scale: 1, orientation: .up)
                    .resizable().aspectRatio(contentMode: .fit)
                    .accessibilityLabel("Calibrated Blender Tee reference")
            } else {
                Text("Reference PNG unavailable.").foregroundStyle(.secondary)
            }
        case .sceneLinearEXR:
            diagnosticImage(model.colorImage, unavailable: model.colorStatus, label: "Scene-linear color EXR")
        case .cameraZDepthEXR:
            diagnosticImage(model.depthImage, unavailable: model.depthStatus, label: "Camera-Z depth EXR")
        case .occlusionProbe:
            if case .ready = model.state,
               let resources = model.probeResources {
                BlenderTeeProbeRepresentable(contract: model.contract, resources: resources) { presented in
                    model.probeStatus = presented ? "Metal drawable presented; probe generation acknowledged." : "Metal command failed; retained prior presentation."
                }
                .frame(minHeight: 260)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "waveform.path.ecg").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Occlusion probe unavailable until both verified float resources load.").font(.headline)
                    Text(model.depthStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func diagnosticImage(_ image: CGImage?, unavailable: String, label: String) -> some View {
        if let image {
            VStack(alignment: .leading, spacing: 8) {
                Image(decorative: image, scale: 1, orientation: .up).resizable().aspectRatio(contentMode: .fit)
                Text(unavailable).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "waveform.path.ecg").font(.largeTitle).foregroundStyle(.secondary)
                Text(label).font(.headline)
                Text(unavailable).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var modeTitle: String {
        switch model.mode {
        case .referencePNG: return "Display reference"
        case .sceneLinearEXR: return "Scene-linear experiment"
        case .cameraZDepthEXR: return "Scalar camera-Z experiment"
        case .occlusionProbe: return "Per-pixel sphere front-surface probe"
        }
    }

    private var diagnosticNotes: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Pending admission requirements").font(.subheadline.weight(.semibold))
            Text("• AgX parity pending; the scene-linear EXR is never color-managed as proof.")
            Text("• Contact shadows/reflections pending; the sphere probe only compares front camera-Z with static depth.")
            Text("• Follow, Landing, Hole, Overhead, physical viewport changes, and v48 are rejected by the exact key.")
            if model.mode == .occlusionProbe { Text(model.probeStatus).font(.caption).foregroundStyle(.secondary) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private enum BlenderTeeProbePreparationError: LocalizedError {
    case noDevice
    case noCommandQueue
    case invalidTexture
    case missingShaderResource
    case shaderCompile(String)
    case missingShaderFunction
    case pipeline(String)

    var errorDescription: String? {
        switch self {
        case .noDevice: return "Metal device unavailable."
        case .noCommandQueue: return "Metal command queue unavailable."
        case .invalidTexture: return "Verified float resources could not be uploaded as RGBA32Float/R32Float."
        case .missingShaderResource: return "BlenderTeeProbe.metal is missing from the diagnostic bundle."
        case .shaderCompile(let detail): return "BlenderTeeProbe.metal compile failed: \(detail)"
        case .missingShaderFunction: return "BlenderTeeProbe.metal did not provide the required probe functions."
        case .pipeline(let detail): return "Blender Tee probe pipeline failed: \(detail)"
        }
    }
}

final class BlenderTeePreparedProbeResources: @unchecked Sendable {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let colorTexture: MTLTexture
    let depthTexture: MTLTexture

    init(colorFloatData: Data, depthFloatData: Data, dimensions: CGSize) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw BlenderTeeProbePreparationError.noDevice }
        guard let commandQueue = device.makeCommandQueue() else { throw BlenderTeeProbePreparationError.noCommandQueue }
        guard let colorTexture = Self.makeTexture(device: device, data: colorFloatData,
                                                  dimensions: dimensions, pixelFormat: .rgba32Float,
                                                  channels: 4),
              let depthTexture = Self.makeTexture(device: device, data: depthFloatData,
                                                  dimensions: dimensions, pixelFormat: .r32Float,
                                                  channels: 1) else { throw BlenderTeeProbePreparationError.invalidTexture }
        let library = try Self.makeLibrary(device: device)
        guard let vertex = library.makeFunction(name: "blenderTeeProbeVertex"),
              let fragment = library.makeFunction(name: "blenderTeeProbeFragment") else {
            throw BlenderTeeProbePreparationError.missingShaderFunction
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline: MTLRenderPipelineState
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw BlenderTeeProbePreparationError.pipeline(String(describing: error))
        }
        self.device = device
        self.commandQueue = commandQueue
        self.pipeline = pipeline
        self.colorTexture = colorTexture
        self.depthTexture = depthTexture
    }

    private static func makeTexture(device: MTLDevice, data: Data, dimensions: CGSize,
                                    pixelFormat: MTLPixelFormat, channels: Int) -> MTLTexture? {
        let width = Int(dimensions.width), height = Int(dimensions.height)
        guard width > 0, height > 0,
              data.count >= width * height * channels * MemoryLayout<Float>.size else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width,
                                                                   height: height, mipmapped: false)
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        data.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: width * channels * MemoryLayout<Float>.size)
        }
        return texture
    }

    private static func makeLibrary(device: MTLDevice) throws -> MTLLibrary {
        if let library = device.makeDefaultLibrary(),
           library.makeFunction(name: "blenderTeeProbeVertex") != nil,
           library.makeFunction(name: "blenderTeeProbeFragment") != nil { return library }
        guard let sourceURL = Bundle.main.url(forResource: "BlenderTeeProbe", withExtension: "metal"),
              let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            throw BlenderTeeProbePreparationError.missingShaderResource
        }
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: source, options: nil)
        } catch {
            throw BlenderTeeProbePreparationError.shaderCompile(String(describing: error))
        }
        guard library.makeFunction(name: "blenderTeeProbeVertex") != nil,
              library.makeFunction(name: "blenderTeeProbeFragment") != nil else {
            throw BlenderTeeProbePreparationError.missingShaderFunction
        }
        return library
    }
}

private struct BlenderTeeProbePreparationResult: @unchecked Sendable {
    let resources: BlenderTeePreparedProbeResources?
    let error: String?
}

private enum BlenderTeeProbeResourceBuilder {
    static func prepare(colorFloatData: Data, depthFloatData: Data, dimensions: CGSize) async -> BlenderTeeProbePreparationResult {
        await Task.detached(priority: .utility) {
            do {
                return BlenderTeeProbePreparationResult(
                    resources: try BlenderTeePreparedProbeResources(colorFloatData: colorFloatData,
                                                                     depthFloatData: depthFloatData,
                                                                     dimensions: dimensions), error: nil)
            } catch {
                return BlenderTeeProbePreparationResult(resources: nil, error: error.localizedDescription)
            }
        }.value
    }
}

private struct BlenderTeeProbeRepresentable: UIViewRepresentable {
    let contract: BlenderTeeDiagnosticContract
    let resources: BlenderTeePreparedProbeResources
    let onPresented: (Bool) -> Void

    func makeUIView(context: Context) -> BlenderTeeProbeView {
        let view = BlenderTeeProbeView(contract: contract, resources: resources)
        view.onPresented = onPresented
        return view
    }

    func updateUIView(_ view: BlenderTeeProbeView, context: Context) {
        view.onPresented = onPresented
    }
}

private final class BlenderTeeProbeView: MTKView, MTKViewDelegate {
    private struct Uniforms {
        var viewport: SIMD2<Float>
        var sourceViewport: SIMD2<Float>
        var frameHalf: SIMD2<Float>
        var sphereCenterCamera: SIMD3<Float>
        var sphereRadius: Float
        var sentinel: Float
    }

    private let contract: BlenderTeeDiagnosticContract
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let colorTexture: MTLTexture
    private let depthTexture: MTLTexture
    private var presentationState = BlenderTeePresentationState()
    private var submittedToken: BlenderTeePresentationToken?
    private var nextPresentationGeneration: UInt64 = 1
    private var presentationReported = false
    private var presentationRetryBudget = BlenderTeePresentationRetryBudget(maximumRetries: 2)
    private var presentationWatchdog: DispatchWorkItem?
    private let presentationWatchdogDelay: TimeInterval = 2
    private var foregroundObserver: NSObjectProtocol?
    var onPresented: ((Bool) -> Void)?

    init(contract: BlenderTeeDiagnosticContract, resources: BlenderTeePreparedProbeResources) {
        self.contract = contract
        self.commandQueue = resources.commandQueue
        self.pipeline = resources.pipeline
        self.colorTexture = resources.colorTexture
        self.depthTexture = resources.depthTexture
        super.init(frame: .zero, device: resources.device)
        delegate = self
        framebufferOnly = true
        isPaused = false
        enableSetNeedsDisplay = false
        colorPixelFormat = .bgra8Unorm
        preferredFramesPerSecond = 30
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.recoverPendingPresentation()
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        presentationWatchdog?.cancel()
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    func draw(in view: MTKView) {
#if targetEnvironment(simulator)
        // iPhoneSimulator's Metal SDK does not expose MTLDrawable's
        // presented-handler API. This diagnostic lab requires that callback;
        // fail closed instead of treating command completion as presentation.
        guard !presentationReported else { return }
        presentationReported = true
        onPresented?(false)
        return
#endif
        guard submittedToken == nil else { return }
        // Once the retained resource has been acknowledged, a drawable can
        // still be redrawn after resize/background transitions. Reuse the
        // committed token for those redraws instead of manufacturing a new
        // generation or suppressing the view forever.
        guard !presentationReported || presentationState.committed != nil else { return }
        // A drawable/render pass may be temporarily unavailable during the
        // first frame or a foreground/resize transition. Leave the retained
        // token untouched so MTKView can retry on its next draw callback.
        guard let drawable = currentDrawable, let renderPass = currentRenderPassDescriptor else {
            return
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            presentationReported = true
            onPresented?(false)
            return
        }
        let requiresAcknowledgement: Bool
        let token: BlenderTeePresentationToken
        if presentationReported, let committed = presentationState.committed {
            token = committed
            requiresAcknowledgement = false
        } else {
            let commandGeneration = nextPresentationGeneration
            nextPresentationGeneration &+= 1
            let prepared = BlenderTeePresentationToken(
                generation: commandGeneration,
                key: contract.admissionKey,
                resourceIDs: Set(contract.requiredResources.map { "\($0.path):\($0.sha256)" }),
                presentationViewport: BlenderTeeViewport(
                    width: max(1, Int(drawableSize.width.rounded(.down))),
                    height: max(1, Int(drawableSize.height.rounded(.down))),
                    pixelAspectX: 1, pixelAspectY: 1),
                presentationMode: .occlusionProbe
            )
            guard presentationState.prepare(prepared) else { return }
            token = prepared
            requiresAcknowledgement = true
            submittedToken = token
        }
        let camera = contract.camera.projection.cameraLocal(of: BlenderTeeVector3(x: -8.6, y: 0, z: 0.0737855285)) ?? .zero
        var uniforms = Uniforms(
            viewport: SIMD2(Float(drawableSize.width), Float(drawableSize.height)),
            sourceViewport: SIMD2(Float(contract.camera.projection.viewport.width), Float(contract.camera.projection.viewport.height)),
            frameHalf: SIMD2(Float(contract.camera.projection.horizontalHalfFrame), Float(contract.camera.projection.verticalHalfFrame)),
            sphereCenterCamera: SIMD3(Float(camera.x), Float(camera.y), Float(camera.z)),
            sphereRadius: 0.02135,
            sentinel: 1_000_000_000
        )
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) else {
            if requiresAcknowledgement {
                _ = presentationState.reject(token)
                submittedToken = nil
                presentationReported = true
                onPresented?(false)
            }
            return
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(colorTexture, index: 0)
        encoder.setFragmentTexture(depthTexture, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        guard requiresAcknowledgement else {
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }
        commandBuffer.addCompletedHandler { [weak self] buffer in
            let succeeded = buffer.status == .completed
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.submittedToken == token else { return }
                if succeeded {
                    _ = self.presentationState.markGPUCompleted(token)
                    self.finishIfPresented(token)
                } else {
                    self.cancelPresentationWatchdog()
                    _ = self.presentationState.reject(token)
                    self.submittedToken = nil
                    self.presentationReported = true
                    self.onPresented?(false)
                }
            }
        }
#if !targetEnvironment(simulator)
        drawable.addPresentedHandler { [weak self] drawable in
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.submittedToken == token else { return }
                guard drawable.presentedTime > 0 else {
                    self.retryOrFailUnacknowledgedPresentation(token)
                    return
                }
                _ = self.presentationState.markDrawablePresented(token)
                self.finishIfPresented(token)
            }
        }
#endif
        commandBuffer.present(drawable)
        commandBuffer.commit()
        schedulePresentationWatchdog(for: token)
    }

    @MainActor
    private func finishIfPresented(_ token: BlenderTeePresentationToken) {
        guard submittedToken == token,
              !presentationReported,
              presentationState.gpuCompleted == token,
              presentationState.drawablePresented == token,
              presentationState.acknowledgePresented(token) else { return }
        cancelPresentationWatchdog()
        submittedToken = nil
        presentationReported = true
        presentationRetryBudget.reset()
        onPresented?(true)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        recoverPendingPresentation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A backgrounded or detached CAMetalLayer can leave a submitted
        // drawable without a presented callback. Cancel that attempt when the
        // view re-enters a window and retry with the next monotonic generation.
        recoverPendingPresentation()
    }

    private func recoverPendingPresentation() {
        guard let submittedToken else {
            cancelPresentationWatchdog()
            return
        }
        cancelPresentationWatchdog()
        _ = presentationState.cancel(submittedToken)
        self.submittedToken = nil
        presentationReported = false
        presentationRetryBudget.reset()
        setNeedsDisplay()
    }

    @MainActor
    private func schedulePresentationWatchdog(for token: BlenderTeePresentationToken) {
        cancelPresentationWatchdog()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.submittedToken == token,
                  self.presentationState.isCurrent(token) else { return }
            self.retryOrFailUnacknowledgedPresentation(token)
        }
        presentationWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + presentationWatchdogDelay, execute: watchdog)
    }

    @MainActor
    private func cancelPresentationWatchdog() {
        presentationWatchdog?.cancel()
        presentationWatchdog = nil
    }

    @MainActor
    private func retryOrFailUnacknowledgedPresentation(_ token: BlenderTeePresentationToken) {
        guard submittedToken == token,
              presentationState.isCurrent(token) else { return }
        cancelPresentationWatchdog()
        _ = presentationState.timeout(token)
        submittedToken = nil
        presentationReported = false
        if presentationRetryBudget.consumeRetry() {
            setNeedsDisplay()
        } else {
            presentationReported = true
            onPresented?(false)
        }
    }

}
#endif
