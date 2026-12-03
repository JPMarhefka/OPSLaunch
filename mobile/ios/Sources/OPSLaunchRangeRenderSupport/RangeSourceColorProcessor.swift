import Foundation

/// The small, explicit contract shared by the app-side and matched-capture
/// Metal stages.  The generated OCIO shader consumes scene-linear Linear
/// Rec.709 RGB after the authored exposure has been applied once by its
/// caller.  It emits display-encoded sRGB RGB; alpha is passed through.
public struct RangeSourceColorProcessorConfiguration: Codable, Equatable, Sendable {
    public enum OutputMode: String, Codable, Sendable {
        case displayEncodedSRGBRGBA32Float
    }

    public let schemaID: String
    public let shaderFunctionName: String
    public let generatedShaderSHA256: String
    public let lutSHA256: String
    public let ocioConfigSHA256: String
    public let lutEdgeLength: Int
    public let sourceColorSpace: String
    public let displayColorSpace: String
    public let view: String
    public let exposureStops: Float
    public let outputMode: OutputMode
    public let inputWorkingPrimaries: String
    public let alphaPolicy: String

    public init(schemaID: String,
                shaderFunctionName: String,
                generatedShaderSHA256: String,
                lutSHA256: String,
                ocioConfigSHA256: String,
                lutEdgeLength: Int,
                sourceColorSpace: String,
                displayColorSpace: String,
                view: String,
                exposureStops: Float,
                outputMode: OutputMode,
                inputWorkingPrimaries: String,
                alphaPolicy: String) {
        self.schemaID = schemaID
        self.shaderFunctionName = shaderFunctionName
        self.generatedShaderSHA256 = generatedShaderSHA256
        self.lutSHA256 = lutSHA256
        self.ocioConfigSHA256 = ocioConfigSHA256
        self.lutEdgeLength = lutEdgeLength
        self.sourceColorSpace = sourceColorSpace
        self.displayColorSpace = displayColorSpace
        self.view = view
        self.exposureStops = exposureStops
        self.outputMode = outputMode
        self.inputWorkingPrimaries = inputWorkingPrimaries
        self.alphaPolicy = alphaPolicy
    }

    public static let r3 = Self(
        schemaID: "native29.source-color.agx-srgb-metal.v1",
        shaderFunctionName: "opsLaunchRangeSourceAgXDisplayRGBA32F",
        generatedShaderSHA256: "5d5563b883c21b6f1b5d0305d20ee787e80546db895acfb5d586bcc37fc46c4f",
        lutSHA256: "cb92475f7c9feb46b589847f26c9ce068c89f1d0a2f7a88aecd0857b42c7fe5f",
        ocioConfigSHA256: "df5714c85d5afb5e9762281503a0c48a9f65dadb22d32a3aee50c454a0821f62",
        lutEdgeLength: 57,
        sourceColorSpace: "Linear Rec.709",
        displayColorSpace: "sRGB",
        view: "AgX",
        exposureStops: 1,
        outputMode: .displayEncodedSRGBRGBA32Float,
        inputWorkingPrimaries: "linear-Rec709-assumed",
        alphaPolicy: "passthrough"
    )

    public func validate() throws {
        guard schemaID == Self.r3.schemaID,
              shaderFunctionName == Self.r3.shaderFunctionName,
              generatedShaderSHA256 == Self.r3.generatedShaderSHA256,
              lutSHA256 == Self.r3.lutSHA256,
              ocioConfigSHA256 == Self.r3.ocioConfigSHA256,
              lutEdgeLength == 57,
              sourceColorSpace == "Linear Rec.709",
              displayColorSpace == "sRGB",
              view == "AgX",
              exposureStops.isFinite, exposureStops == 1,
              outputMode == .displayEncodedSRGBRGBA32Float,
              inputWorkingPrimaries == "linear-Rec709-assumed",
              alphaPolicy == "passthrough",
              Self.isSHA256(generatedShaderSHA256),
              Self.isSHA256(lutSHA256),
              Self.isSHA256(ocioConfigSHA256) else {
            throw RangeSourceColorProcessorError.invalidConfiguration
        }
    }

    /// Apply the authored view exposure exactly once.  This is intentionally
    /// the only helper that accepts an exposure value; the generated MSL has
    /// no exposure operation and therefore cannot double-apply it.
    public func shaderInputRGBA(from sourceLinearRGBA: SIMD4<Float>) throws -> SIMD4<Float> {
        try validate()
        guard sourceLinearRGBA.x.isFinite, sourceLinearRGBA.y.isFinite,
              sourceLinearRGBA.z.isFinite, sourceLinearRGBA.w.isFinite else {
            throw RangeSourceColorProcessorError.nonFiniteInput
        }
        // R3 is an authenticated +1-stop contract. Keep the operation
        // explicit rather than allowing a caller to apply an arbitrary
        // second exposure through this helper.
        let multiplier: Float = 2
        guard exposureStops == 1, multiplier.isFinite else {
            throw RangeSourceColorProcessorError.invalidExposure
        }
        return SIMD4(sourceLinearRGBA.x * multiplier,
                     sourceLinearRGBA.y * multiplier,
                     sourceLinearRGBA.z * multiplier,
                     sourceLinearRGBA.w)
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }
}

public enum RangeSourceColorProcessorError: Error, Equatable, Sendable {
    case invalidConfiguration
    case nonFiniteInput
    case invalidExposure
    case invalidLUT(String)
    case invalidTexture(String)
    case missingKernel
}

/// Shared placement policy for the authored view exposure. Legacy captures
/// keep the historical renderer-side exposure controls; the opt-in color
/// processor receives the base controls and applies the one-stop multiplier
/// in its generated Metal stage instead.
public enum RangeSourceColorExposurePolicy {
    public static func nativeEnvironmentIntensityExponent(base: Double,
                                                          authoredExposureStops: Double,
                                                          colorProcessorEnabled: Bool) throws -> Double {
        try validate(base: base, authoredExposureStops: authoredExposureStops)
        let value = colorProcessorEnabled ? base : base + authoredExposureStops
        guard value.isFinite else { throw RangeSourceColorProcessorError.invalidExposure }
        return value
    }

    public static func nativeSunIntensity(base: Double,
                                          authoredExposureStops: Double,
                                          colorProcessorEnabled: Bool) throws -> Double {
        try validate(base: base, authoredExposureStops: authoredExposureStops)
        let value = colorProcessorEnabled ? base : base * pow(2.0, authoredExposureStops)
        guard value.isFinite, value >= 0 else { throw RangeSourceColorProcessorError.invalidExposure }
        return value
    }

    private static func validate(base: Double, authoredExposureStops: Double) throws {
        guard base.isFinite, authoredExposureStops.isFinite else {
            throw RangeSourceColorProcessorError.invalidExposure
        }
    }
}

#if canImport(Metal)
import Metal

/// Thin shared encoder for the generated OCIO MSL stage.  The renderer owns
/// the source and destination textures; this type only validates their
/// contract and encodes one bounded compute pass.
public final class RangeSourceColorProcessorPipeline: @unchecked Sendable {
    public let configuration: RangeSourceColorProcessorConfiguration
    private let pipeline: MTLComputePipelineState

    public init(device: MTLDevice,
                library: MTLLibrary,
                configuration: RangeSourceColorProcessorConfiguration = .r3) throws {
        try configuration.validate()
        guard let function = library.makeFunction(name: configuration.shaderFunctionName) else {
            throw RangeSourceColorProcessorError.missingKernel
        }
        self.configuration = configuration
        self.pipeline = try device.makeComputePipelineState(function: function)
    }

    public func encode(commandBuffer: MTLCommandBuffer,
                       input: MTLTexture,
                       output: MTLTexture,
                       lut: MTLTexture) throws {
        guard input.width == output.width, input.height == output.height,
              input.width > 0, input.height > 0,
              input.pixelFormat == .rgba16Float || input.pixelFormat == .rgba32Float,
              output.pixelFormat == .rgba32Float,
              lut.pixelFormat == .rgba32Float,
              lut.width == configuration.lutEdgeLength,
              lut.height == configuration.lutEdgeLength,
              lut.depth == configuration.lutEdgeLength else {
            throw RangeSourceColorProcessorError.invalidTexture("stage-texture-contract")
        }
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw RangeSourceColorProcessorError.invalidTexture("compute-encoder")
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        encoder.setTexture(lut, index: 2)
        let width = max(1, pipeline.threadExecutionWidth)
        let height = max(1, pipeline.maxTotalThreadsPerThreadgroup / width)
        encoder.dispatchThreads(MTLSize(width: input.width, height: input.height, depth: 1),
                                 threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
        encoder.endEncoding()
    }

    /// Expand the pinned RGB Float32 LUT to the RGBA Float32 3D texture format
    /// required by Metal while preserving the generated value ordering.
    public static func expandRGB32LUTToRGBA32(_ data: Data,
                                               edgeLength: Int = 57) throws -> Data {
        guard edgeLength > 0,
              data.count == edgeLength * edgeLength * edgeLength * 3 * MemoryLayout<Float>.size else {
            throw RangeSourceColorProcessorError.invalidLUT("rgb32-size")
        }
        var output = Data(capacity: edgeLength * edgeLength * edgeLength * 4 * MemoryLayout<Float>.size)
        data.withUnsafeBytes { raw in
            let values = raw.bindMemory(to: Float.self)
            for index in 0..<(edgeLength * edgeLength * edgeLength) {
                output.append(contentsOf: withUnsafeBytes(of: values[index * 3]) { Data($0) })
                output.append(contentsOf: withUnsafeBytes(of: values[index * 3 + 1]) { Data($0) })
                output.append(contentsOf: withUnsafeBytes(of: values[index * 3 + 2]) { Data($0) })
                var alpha: Float = 1
                output.append(contentsOf: withUnsafeBytes(of: &alpha) { Data($0) })
            }
        }
        return output
    }

    /// Create the exact RGBA32Float 3D texture consumed by the generated
    /// shader. Both the standalone unit and matched adapter use this helper so
    /// channel expansion, row pitch, image pitch and slice selection cannot
    /// diverge.
    public static func makeRGBA32FloatLUTTexture(device: MTLDevice,
                                                 packedRGB32: Data,
                                                 edgeLength: Int = 57) throws -> MTLTexture {
        let expanded = try expandRGB32LUTToRGBA32(packedRGB32, edgeLength: edgeLength)
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba32Float
        descriptor.width = edgeLength
        descriptor.height = edgeLength
        descriptor.depth = edgeLength
        descriptor.mipmapLevelCount = 1
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RangeSourceColorProcessorError.invalidTexture("lut-texture")
        }
        expanded.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake3D(0, 0, 0, edgeLength, edgeLength, edgeLength),
                            mipmapLevel: 0,
                            slice: 0,
                            withBytes: raw.baseAddress!,
                            bytesPerRow: edgeLength * 4 * MemoryLayout<Float>.size,
                            bytesPerImage: edgeLength * edgeLength * 4 * MemoryLayout<Float>.size)
        }
        return texture
    }
}
#endif
