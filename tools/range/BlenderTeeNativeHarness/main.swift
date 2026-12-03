// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreImage
import Foundation
import ImageIO
import Metal

struct Report: Codable {
    var file: String
    var bytes: Int
    var imageIO: Bool
    var extent: [Double]?
    var cgImage: Bool
    var cgBitsPerComponent: Int?
    var cgBitsPerPixel: Int?
    var cgBitmapInfoRaw: UInt32?
    var ciToFloatTexture: Bool
    var metalDevice: String?
    var cgReadbackSamples: [Float]
    var readbackSamples: [Float]
    var shaderSource: String? = nil
    var shaderCompiled: Bool? = nil
    var shaderExecution: ShaderExecution? = nil
    var error: String?
}

struct ShaderProbe: Codable {
    var name: String
    var x: Int
    var y: Int
    var sourceDepth: Float
    var outputRGBA: [Float]
    var expected: String
}

struct ShaderExecution: Codable {
    var source: String
    var compiled: Bool
    var rendered: Bool
    var gpuReadback: Bool
    var assertionsPassed: Bool
    var outputDimensions: [Int]
    var probes: [ShaderProbe]
    var error: String?
}

func hash(_ data: Data) -> String {
    // The harness uses the system `shasum` verification in its wrapper; this
    // probe is intentionally limited to native decode/GPU readback evidence.
    data.map { String(format: "%02x", $0) }.joined()
}

func packedFloatBytes(_ image: CGImage, channels: Int) -> Data? {
    guard channels > 0, image.bitsPerComponent == 32,
          image.bitsPerPixel == channels * 32,
          let providerData = image.dataProvider?.data,
          let source = CFDataGetBytePtr(providerData) else { return nil }
    let rowBytes = image.width * channels * MemoryLayout<Float>.size
    guard image.bytesPerRow >= rowBytes,
          CFDataGetLength(providerData) >= image.bytesPerRow * image.height else { return nil }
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

func floatSample(_ data: Data, width: Int, x: Int, y: Int) -> Float {
    let offset = (y * width + x) * MemoryLayout<Float>.size
    return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: Float.self) }
}

struct ProbeUniforms {
    var viewport: SIMD2<Float>
    var sourceViewport: SIMD2<Float>
    var frameHalf: SIMD2<Float>
    var sphereCenterCamera: SIMD3<Float>
    var sphereRadius: Float
    var sentinel: Float
}

enum ShaderHarnessError: Error, CustomStringConvertible {
    case missingInput
    case invalidImage
    case compile(String)
    case pipeline(String)
    case texture
    case command(String)

    var description: String {
        switch self {
        case .missingInput: return "missing decoded color/depth pair"
        case .invalidImage: return "color/depth dimensions or float layouts are incompatible"
        case .compile(let message): return "runtime MSL compile failed: \(message)"
        case .pipeline(let message): return "probe pipeline failed: \(message)"
        case .texture: return "Metal texture allocation or upload failed"
        case .command(let message): return "Metal command failed: \(message)"
        }
    }
}

func floatTexture(device: MTLDevice, data: Data, width: Int, height: Int,
                  channels: Int, pixelFormat: MTLPixelFormat) -> MTLTexture? {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat,
                                                                width: width, height: height,
                                                                mipmapped: false)
    descriptor.usage = [.shaderRead]
    descriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: descriptor),
          data.count >= width * height * channels * MemoryLayout<Float>.size else { return nil }
    data.withUnsafeBytes { bytes in
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: bytes.baseAddress!,
                        bytesPerRow: width * channels * MemoryLayout<Float>.size)
    }
    return texture
}

func renderProbe(device: MTLDevice, pipeline: MTLRenderPipelineState,
                 colorTexture: MTLTexture, depthTexture: MTLTexture,
                 width: Int, height: Int, uniforms: ProbeUniforms) throws -> [UInt8] {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                width: width, height: height,
                                                                mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    guard let output = device.makeTexture(descriptor: descriptor),
          let queue = device.makeCommandQueue(),
          let commandBuffer = queue.makeCommandBuffer() else { throw ShaderHarnessError.texture }
    let pass = MTLRenderPassDescriptor()
    guard let attachment = pass.colorAttachments[0] else { throw ShaderHarnessError.texture }
    attachment.texture = output
    attachment.loadAction = .clear
    attachment.storeAction = .store
    attachment.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
        throw ShaderHarnessError.command("render encoder unavailable")
    }
    var uniforms = uniforms
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ProbeUniforms>.stride, index: 0)
    encoder.setFragmentTexture(colorTexture, index: 0)
    encoder.setFragmentTexture(depthTexture, index: 1)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    guard commandBuffer.status == .completed else {
        throw ShaderHarnessError.command(commandBuffer.error.map(String.init(describing:)) ?? "not completed")
    }
    var outputBytes = [UInt8](repeating: 0, count: width * height * 4)
    output.getBytes(&outputBytes, bytesPerRow: width * 4,
                    from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    return outputBytes
}

func rgba8(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> [Float] {
    let offset = (y * width + x) * 4
    // The target is BGRA8; report probes in the shader's RGBA order.
    return [Float(bytes[offset + 2]) / 255, Float(bytes[offset + 1]) / 255,
                Float(bytes[offset]) / 255, Float(bytes[offset + 3]) / 255]
}

func closeColor(_ actual: [Float], _ expected: [Float], tolerance: Float = 0.08) -> Bool {
    zip(actual, expected).allSatisfy { abs($0 - $1) <= tolerance }
}

func runShaderExecution(sourcePath: String, device: MTLDevice?, colorImage: CGImage?, depthImage: CGImage?,
                        colorPacked: Data?, depthPacked: Data?) -> ShaderExecution {
    let dimensions = [colorImage?.width ?? 0, colorImage?.height ?? 0]
    do {
        guard let device, let colorImage, let depthImage, let colorPacked, let depthPacked else {
            throw ShaderHarnessError.missingInput
        }
        guard colorImage.width == depthImage.width, colorImage.height == depthImage.height,
              colorImage.width == 2622, colorImage.height == 1206 else {
            throw ShaderHarnessError.invalidImage
        }
        let source = try String(contentsOfFile: sourcePath, encoding: .utf8)
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: source, options: nil)
        } catch {
            throw ShaderHarnessError.compile(String(describing: error))
        }
        guard let vertex = library.makeFunction(name: "blenderTeeProbeVertex"),
              let fragment = library.makeFunction(name: "blenderTeeProbeFragment") else {
            throw ShaderHarnessError.compile("required probe functions are missing")
        }
        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertex
        pipelineDescriptor.fragmentFunction = fragment
        pipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline: MTLRenderPipelineState
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: pipelineDescriptor)
        } catch {
            throw ShaderHarnessError.pipeline(String(describing: error))
        }
        guard let colorTexture = floatTexture(device: device, data: colorPacked,
                                              width: colorImage.width, height: colorImage.height,
                                              channels: 4, pixelFormat: .rgba32Float),
              let depthTexture = floatTexture(device: device, data: depthPacked,
                                              width: depthImage.width, height: depthImage.height,
                                              channels: 1, pixelFormat: .r32Float) else {
            throw ShaderHarnessError.texture
        }

        let width = colorImage.width
        let height = colorImage.height
        let sourceViewport = SIMD2<Float>(Float(width), Float(height))
        let frameHalf = SIMD2<Float>(0.44026118, 0.2025000034)
        let sentinel: Float = 1_000_000_000
        let matrix: [Float] = [
            -1.6292068494294654e-7, 0.015838036313652992, -0.9998745918273926, -17.600000381469727,
            -1.0, -3.2613979072948496e-8, 1.6242451295056526e-7, 0,
            -3.003740189910786e-8, 0.9998745918273926, 0.015838036313652992, 1.7000000476837158,
            0, 0, 0, 1
        ]
        let worldBall = SIMD3<Float>(-8.6000003815, 0, 0.0737855285)
        let dx = worldBall.x - matrix[3]
        let dy = worldBall.y - matrix[7]
        let dz = worldBall.z - matrix[11]
        let visibleCenter = SIMD3<Float>(
            matrix[0] * dx + matrix[4] * dy + matrix[8] * dz,
            matrix[1] * dx + matrix[5] * dy + matrix[9] * dz,
            matrix[2] * dx + matrix[6] * dy + matrix[10] * dz)
        let bagPoint = SIMD2<Float>(877.0, 965.0)
        let bagReceiptUV = SIMD2<Float>(bagPoint.x / sourceViewport.x,
                                        1.0 - bagPoint.y / sourceViewport.y)
        let rawRay = SIMD3<Float>((bagReceiptUV.x - 0.5) * 2 * frameHalf.x,
                                  (bagReceiptUV.y - 0.5) * 2 * frameHalf.y, -1)
        let rayLength = sqrt(rawRay.x * rawRay.x + rawRay.y * rawRay.y + rawRay.z * rawRay.z)
        let ray = rawRay / rayLength
        let hiddenCameraZ = floatSample(depthPacked, width: width, x: Int(bagPoint.x), y: Int(bagPoint.y)) + 0.5
        let hiddenCenter = ray * (hiddenCameraZ / -ray.z)
        let sentinelPoint = SIMD2<Float>(0, 0)
        let sentinelReceiptUV = SIMD2<Float>(sentinelPoint.x / sourceViewport.x,
                                             1.0 - sentinelPoint.y / sourceViewport.y)
        let sentinelRawRay = SIMD3<Float>((sentinelReceiptUV.x - 0.5) * 2 * frameHalf.x,
                                           (sentinelReceiptUV.y - 0.5) * 2 * frameHalf.y, -1)
        let sentinelRayLength = sqrt(sentinelRawRay.x * sentinelRawRay.x + sentinelRawRay.y * sentinelRawRay.y + sentinelRawRay.z * sentinelRawRay.z)
        let sentinelRay = sentinelRawRay / sentinelRayLength
        let sentinelCenter = sentinelRay * (9.0 / -sentinelRay.z)
        let visibleUniforms = ProbeUniforms(viewport: sourceViewport, sourceViewport: sourceViewport,
                                             frameHalf: frameHalf, sphereCenterCamera: visibleCenter,
                                             sphereRadius: 0.02135, sentinel: sentinel)
        let hiddenUniforms = ProbeUniforms(viewport: sourceViewport, sourceViewport: sourceViewport,
                                           frameHalf: frameHalf, sphereCenterCamera: hiddenCenter,
                                           sphereRadius: 0.04, sentinel: sentinel)
        let sentinelUniforms = ProbeUniforms(viewport: sourceViewport, sourceViewport: sourceViewport,
                                             frameHalf: frameHalf, sphereCenterCamera: sentinelCenter,
                                             sphereRadius: 0.04, sentinel: sentinel)
        let visibleOutput = try renderProbe(device: device, pipeline: pipeline,
                                            colorTexture: colorTexture, depthTexture: depthTexture,
                                            width: width, height: height, uniforms: visibleUniforms)
        let hiddenOutput = try renderProbe(device: device, pipeline: pipeline,
                                           colorTexture: colorTexture, depthTexture: depthTexture,
                                           width: width, height: height, uniforms: hiddenUniforms)
        let sentinelOutput = try renderProbe(device: device, pipeline: pipeline,
                                             colorTexture: colorTexture, depthTexture: depthTexture,
                                             width: width, height: height, uniforms: sentinelUniforms)
        let visiblePoint = (1311, 1092)
        let hiddenPoint = (877, 965)
        let edgePoint = (2621, 1205)
        let probes: [ShaderProbe] = [
            ShaderProbe(name: "visibleBall", x: visiblePoint.0, y: visiblePoint.1,
                        sourceDepth: floatSample(depthPacked, width: width, x: visiblePoint.0, y: visiblePoint.1),
                        outputRGBA: rgba8(visibleOutput, width: width, x: visiblePoint.0, y: visiblePoint.1),
                        expected: "front sphere overlay remains visible"),
            ShaderProbe(name: "hiddenOpaqueBag", x: hiddenPoint.0, y: hiddenPoint.1,
                        sourceDepth: floatSample(depthPacked, width: width, x: hiddenPoint.0, y: hiddenPoint.1),
                        outputRGBA: rgba8(hiddenOutput, width: width, x: hiddenPoint.0, y: hiddenPoint.1),
                        expected: "finite bag depth occludes a behind-surface sphere"),
            ShaderProbe(name: "sentinelSky", x: Int(sentinelPoint.x), y: Int(sentinelPoint.y),
                        sourceDepth: floatSample(depthPacked, width: width, x: Int(sentinelPoint.x), y: Int(sentinelPoint.y)),
                        outputRGBA: rgba8(sentinelOutput, width: width, x: Int(sentinelPoint.x), y: Int(sentinelPoint.y)),
                        expected: "1e10 sentinel never occludes a sphere on its ray"),
            ShaderProbe(name: "viewportEdge", x: edgePoint.0, y: edgePoint.1,
                        sourceDepth: floatSample(depthPacked, width: width, x: edgePoint.0, y: edgePoint.1),
                        outputRGBA: rgba8(visibleOutput, width: width, x: edgePoint.0, y: edgePoint.1),
                        expected: "authored viewport edge remains in fit"),
        ]
        let visibleColor = colorPacked.withUnsafeBytes { raw -> [Float] in
            let offset = (visiblePoint.1 * width + visiblePoint.0) * 16
            return [raw.load(fromByteOffset: offset, as: Float.self),
                    raw.load(fromByteOffset: offset + 4, as: Float.self),
                    raw.load(fromByteOffset: offset + 8, as: Float.self), 1]
        }
        let hiddenColor = colorPacked.withUnsafeBytes { raw -> [Float] in
            let offset = (hiddenPoint.1 * width + hiddenPoint.0) * 16
            return [raw.load(fromByteOffset: offset, as: Float.self),
                    raw.load(fromByteOffset: offset + 4, as: Float.self),
                    raw.load(fromByteOffset: offset + 8, as: Float.self), 1]
        }
        let visibleExpected = [min(1, visibleColor[0] * 0.55 + 0.04), min(1, visibleColor[1] * 0.55 + 0.45), min(1, visibleColor[2] * 0.55 + 0.18), 1]
        let hiddenExpected = [min(1, hiddenColor[0] * 0.35 + 0.55), min(1, hiddenColor[1] * 0.35 + 0.04), min(1, hiddenColor[2] * 0.35 + 0.03), 1]
        let actual = probes.map(\.outputRGBA)
        // The shader intentionally emits a green overlay for a visible sphere
        // and a red overlay for an occluded sphere. The sentinel probe places
        // a sphere on the sky ray, so green proves that 1e10 did not occlude
        // it; the edge probe proves the authored viewport is not letterbox
        // transparent at its corner.
        let visiblePass = closeColor(actual[0], visibleExpected, tolerance: 0.012)
        let hiddenPass = closeColor(actual[1], hiddenExpected, tolerance: 0.012)
        let sentinelPass = actual[2][1] > actual[2][0] && actual[2][1] > actual[2][2]
        let edgePass = actual[3][3] > 0.99
        let assertionsPassed = visiblePass && hiddenPass && sentinelPass && edgePass
        return ShaderExecution(source: sourcePath, compiled: true, rendered: true, gpuReadback: true,
                               assertionsPassed: assertionsPassed, outputDimensions: dimensions,
                               probes: probes, error: assertionsPassed ? nil : "shader probe output did not match the expected visible/hidden/sentinel/edge semantics")
    } catch {
        return ShaderExecution(source: sourcePath, compiled: false, rendered: false, gpuReadback: false,
                               assertionsPassed: false, outputDimensions: dimensions, probes: [], error: String(describing: error))
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2 || arguments.count == 3 else {
    fputs("usage: BlenderTeeNativeHarness <color.exr> <depth.exr> [probe.metal]\n", stderr)
    exit(2)
}

let device = MTLCreateSystemDefaultDevice()
let context = device.flatMap { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
var reports: [Report] = []
var colorImage: CGImage?
var depthImage: CGImage?
var colorPacked: Data?
var depthPacked: Data?

for path in arguments.prefix(2) {
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe])
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let ci = CIImage(data: data, options: [.applyOrientationProperty: false])
        let cgImage = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        if path.lowercased().contains("color"), let cgImage {
            colorImage = cgImage
            colorPacked = packedFloatBytes(cgImage, channels: 4)
        }
        if path.lowercased().contains("depth"), let cgImage {
            depthImage = cgImage
            depthPacked = packedFloatBytes(cgImage, channels: 1)
        }
        var report = Report(file: path, bytes: data.count, imageIO: source != nil,
                            extent: ci.map { [$0.extent.origin.x, $0.extent.origin.y, $0.extent.width, $0.extent.height] },
                            cgImage: cgImage != nil,
                            cgBitsPerComponent: cgImage?.bitsPerComponent,
                            cgBitsPerPixel: cgImage?.bitsPerPixel,
                            cgBitmapInfoRaw: cgImage.map { $0.bitmapInfo.rawValue },
                            ciToFloatTexture: false, metalDevice: device?.name,
                            cgReadbackSamples: [], readbackSamples: [], error: nil)
        if let cgImage, let provider = cgImage.dataProvider, let providerData = provider.data,
           cgImage.bitsPerComponent == 32, cgImage.bitsPerPixel >= 32 {
            let bytesPerPixel = max(4, cgImage.bitsPerPixel / 8)
            let bytesPerRow = cgImage.bytesPerRow
            let points = [(0, 0), (cgImage.width / 2, cgImage.height / 2), (min(cgImage.width - 1, 1311), min(cgImage.height - 1, 1092)), (min(cgImage.width - 1, 877), min(cgImage.height - 1, 965))]
            let pointer = CFDataGetBytePtr(providerData)!
            report.cgReadbackSamples = points.map { point in
                pointer.advanced(by: point.1 * bytesPerRow + point.0 * bytesPerPixel).withMemoryRebound(to: Float.self, capacity: 1) { $0.pointee }
            }
        }
        if let ci, let device, let context {
            let width = Int(ci.extent.width)
            let height = Int(ci.extent.height)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            if let texture = device.makeTexture(descriptor: descriptor) {
                let isDepth = path.lowercased().contains("depth")
                let colorSpace = isDepth ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
                context.render(ci, to: texture, commandBuffer: nil, bounds: ci.extent, colorSpace: colorSpace)
                var samples = [Float](repeating: 0, count: 4)
                let points = [(0, 0), (width / 2, height / 2), (min(width - 1, 1311), min(height - 1, 1092)), (min(width - 1, 877), min(height - 1, 965))]
                for (index, point) in points.enumerated() {
                    texture.getBytes(&samples[index], bytesPerRow: MemoryLayout<Float>.size, from: MTLRegionMake2D(point.0, point.1, 1, 1), mipmapLevel: 0)
                }
                report.ciToFloatTexture = true
                report.readbackSamples = samples
            }
        }
        reports.append(report)
    } catch {
        reports.append(Report(file: path, bytes: 0, imageIO: false, extent: nil, cgImage: false, cgBitsPerComponent: nil, cgBitsPerPixel: nil,
                              cgBitmapInfoRaw: nil,
                              ciToFloatTexture: false, metalDevice: device?.name,
                              cgReadbackSamples: [], readbackSamples: [], error: String(describing: error)))
    }
}

if arguments.count == 3 {
    let sourcePath = arguments[2]
    let execution = runShaderExecution(sourcePath: sourcePath, device: device,
                                       colorImage: colorImage, depthImage: depthImage,
                                       colorPacked: colorPacked, depthPacked: depthPacked)
    if let depthIndex = reports.firstIndex(where: { $0.file.lowercased().contains("depth") }) {
        reports[depthIndex].shaderSource = sourcePath
        reports[depthIndex].shaderCompiled = execution.compiled
        reports[depthIndex].shaderExecution = execution
    }
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(data: try encoder.encode(reports), encoding: .utf8)!)

if arguments.count == 3,
   let shaderReport = reports.first(where: { $0.shaderExecution != nil }),
   shaderReport.shaderExecution?.assertionsPassed != true {
    exit(1)
}
