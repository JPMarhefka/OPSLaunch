import Foundation
import OPSLaunchCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A typed, opt-in representation of the non-camera branch of the authored
/// Blender World.  The source graph's camera branch remains a separate
/// camera-sky admission decision; this recipe only describes world-capture
/// illumination.
public struct RangeBakedSourceWorldIlluminationProgram: Codable, Equatable, Sendable {
    public let schemaID: String
    public let sourceBuildID: String
    public let sourceBuildSHA256: String
    public let lightPathShaderSHA256: String
    public let eeveeViewSHA256: String
    public let surfaceShaderSHA256: String
    public let worldMixNodeID: String
    public let lightPathSelector: String
    /// The authored selector value is the `IsCameraRay` output value, not a
    /// Blender `ray_type` enum. Zero selects the non-camera Background branch.
    public let isCameraRayValue: Int
    /// Blender socket numbering is retained as the authored one-based input
    /// index: Background is input 1, SkyBackground is input 2.
    public let constantSocketIndex: Int
    public let constantSocketName: String
    public let linearRGBRec709: Vector3D
    public let strength: Double
    /// The source payload remains a separately verified provenance input.  It
    /// is never decoded and multiplied as part of this authored recipe.
    public let environmentResourceID: String
    public let environmentResourceSHA256: String
    public let arithmetic: String

    public init(schemaID: String,
                sourceBuildID: String,
                sourceBuildSHA256: String,
                lightPathShaderSHA256: String,
                eeveeViewSHA256: String,
                surfaceShaderSHA256: String,
                worldMixNodeID: String,
                lightPathSelector: String,
                isCameraRayValue: Int,
                constantSocketIndex: Int,
                constantSocketName: String,
                linearRGBRec709: Vector3D,
                strength: Double,
                environmentResourceID: String,
                environmentResourceSHA256: String,
                arithmetic: String) {
        self.schemaID = schemaID
        self.sourceBuildID = sourceBuildID
        self.sourceBuildSHA256 = sourceBuildSHA256
        self.lightPathShaderSHA256 = lightPathShaderSHA256
        self.eeveeViewSHA256 = eeveeViewSHA256
        self.surfaceShaderSHA256 = surfaceShaderSHA256
        self.worldMixNodeID = worldMixNodeID
        self.lightPathSelector = lightPathSelector
        self.isCameraRayValue = isCameraRayValue
        self.constantSocketIndex = constantSocketIndex
        self.constantSocketName = constantSocketName
        self.linearRGBRec709 = linearRGBRec709
        self.strength = strength
        self.environmentResourceID = environmentResourceID
        self.environmentResourceSHA256 = environmentResourceSHA256
        self.arithmetic = arithmetic
    }

    public static let expectedSchemaID = "native29.source-world.constant-background.v1"
    public static let expectedSourceBuildID = "blender-9e2066aef7ef"
    public static let expectedSourceBuildSHA256 = "284f4041f98e113f3dc10654a7193ffaaa9bfdfec8b87fa116620a48b5f6d4cb"
    public static let expectedLightPathShaderSHA256 = "1650fa31fbf0a0b165a666060c96d18353b2354460eb878d3ffa552e24efd1dc"
    public static let expectedEEVEEViewSHA256 = "967ef321e6ee69fb4055ffb4f3a489f662038b2e4488cf6f2d3604e2168a6da7"
    public static let expectedSurfaceShaderSHA256 = "ee9f2593ac4b2a419825f23fd0eebb85a4cf4b92aa0dd8d1fce05ea11fcd5297"
    public static let expectedWorldMixNodeID = "CentralCoast_SkyMix"
    public static let expectedLightPathSelector = "IsCameraRay"
    public static let expectedConstantSocketIndex = 1
    public static let expectedConstantSocketName = "Background"
    public static let expectedEnvironmentResourceID = "source.environment"
    public static let expectedEnvironmentResourceSHA256 = "05539bc75f0a3c53403e393174b42a299e38345fdcc2a07cd6328699a511d7c0"
    public static let expectedArithmetic = "float32-linear-rgb-times-strength-once"
    public static let expectedLinearRGBRec709 = Vector3D(0.17000000178813934,
                                                         0.2800000011920929,
                                                         0.4000000059604645)
    public static let expectedStrength = 0.41999998688697815

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.schemaID == rhs.schemaID && lhs.sourceBuildID == rhs.sourceBuildID &&
        lhs.sourceBuildSHA256 == rhs.sourceBuildSHA256 &&
        lhs.lightPathShaderSHA256 == rhs.lightPathShaderSHA256 &&
        lhs.eeveeViewSHA256 == rhs.eeveeViewSHA256 &&
        lhs.surfaceShaderSHA256 == rhs.surfaceShaderSHA256 &&
        lhs.worldMixNodeID == rhs.worldMixNodeID &&
        lhs.lightPathSelector == rhs.lightPathSelector &&
        lhs.isCameraRayValue == rhs.isCameraRayValue &&
        lhs.constantSocketIndex == rhs.constantSocketIndex &&
        lhs.constantSocketName == rhs.constantSocketName &&
        lhs.linearRGBRec709.x == rhs.linearRGBRec709.x &&
        lhs.linearRGBRec709.y == rhs.linearRGBRec709.y &&
        lhs.linearRGBRec709.z == rhs.linearRGBRec709.z &&
        lhs.strength == rhs.strength &&
        lhs.environmentResourceID == rhs.environmentResourceID &&
        lhs.environmentResourceSHA256 == rhs.environmentResourceSHA256 &&
        lhs.arithmetic == rhs.arithmetic
    }

    public func validate() throws {
        guard schemaID == Self.expectedSchemaID,
              sourceBuildID == Self.expectedSourceBuildID,
              sourceBuildSHA256 == Self.expectedSourceBuildSHA256,
              lightPathShaderSHA256 == Self.expectedLightPathShaderSHA256,
              eeveeViewSHA256 == Self.expectedEEVEEViewSHA256,
              surfaceShaderSHA256 == Self.expectedSurfaceShaderSHA256,
              worldMixNodeID == Self.expectedWorldMixNodeID,
              lightPathSelector == Self.expectedLightPathSelector,
              isCameraRayValue == 0,
              constantSocketIndex == Self.expectedConstantSocketIndex,
              constantSocketName == Self.expectedConstantSocketName,
              environmentResourceID == Self.expectedEnvironmentResourceID,
              environmentResourceSHA256 == Self.expectedEnvironmentResourceSHA256,
              arithmetic == Self.expectedArithmetic,
              Self.isSHA256(sourceBuildSHA256),
              Self.isSHA256(lightPathShaderSHA256),
              Self.isSHA256(eeveeViewSHA256),
              Self.isSHA256(surfaceShaderSHA256),
              Self.isSHA256(environmentResourceSHA256),
              linearRGBRec709.isFinite,
              linearRGBRec709.x >= 0,
              linearRGBRec709.y >= 0,
              linearRGBRec709.z >= 0,
              strength.isFinite,
              strength >= 0,
              linearRGBRec709 == Self.expectedLinearRGBRec709,
              strength == Self.expectedStrength else {
            throw RangeSourceWorldIlluminationError.invalid("program")
        }
    }

    public func validate(expectedEnvironmentResourceSHA256: String) throws {
        try validate()
        guard environmentResourceSHA256.caseInsensitiveCompare(expectedEnvironmentResourceSHA256) == .orderedSame else {
            throw RangeSourceWorldIlluminationError.invalid("environment-pin")
        }
    }

    /// The sole authored arithmetic operation.  Inputs are converted to the
    /// source's Float32 arithmetic before multiplication; exposure remains a
    /// separate renderer control and is deliberately not folded in here.
    public func finalRadianceFloat32() throws -> SIMD3<Float> {
        try validate()
        let rgb = SIMD3(Float(linearRGBRec709.x), Float(linearRGBRec709.y), Float(linearRGBRec709.z))
        let factor = Float(strength)
        let result = rgb * factor
        guard result.x.isFinite, result.y.isFinite, result.z.isFinite,
              result.x >= 0, result.y >= 0, result.z >= 0 else {
            throw RangeSourceWorldIlluminationError.invalid("radiance")
        }
        return result
    }

    public func fingerprint() throws -> String {
        try validate()
        let values = [schemaID, sourceBuildID, sourceBuildSHA256,
                      lightPathShaderSHA256, eeveeViewSHA256, surfaceShaderSHA256,
                      worldMixNodeID, lightPathSelector, String(isCameraRayValue),
                      String(constantSocketIndex), constantSocketName,
                      RangeCanonicalWire.lowercaseHex16(linearRGBRec709.x.bitPattern),
                      RangeCanonicalWire.lowercaseHex16(linearRGBRec709.y.bitPattern),
                      RangeCanonicalWire.lowercaseHex16(linearRGBRec709.z.bitPattern),
                      RangeCanonicalWire.lowercaseHex16(strength.bitPattern),
                      environmentResourceID, environmentResourceSHA256, arithmetic]
        return RangeCanonicalWire.sha256Hex(Data(values.joined(separator: "|").utf8))
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }
}

public enum RangeSourceWorldIlluminationError: Error, Equatable, Sendable {
    case invalid(String)
}

#if canImport(CoreGraphics)
/// Build the same immutable 2:1 constant image for the app and the external
/// adapter. No asset is emitted and the provider retains its backing bytes for
/// the lifetime of the CGImage.
public enum RangeSourceWorldConstantImageFactory {
    public static func makeLinearRGBA32FloatImage(program: RangeBakedSourceWorldIlluminationProgram) throws -> CGImage {
        let radiance = try program.finalRadianceFloat32()
        var bytes = Data(capacity: 2 * 16)
        for _ in 0..<2 {
            let pixel: [Float] = [radiance.x, radiance.y, radiance.z, 1]
            pixel.withUnsafeBytes { bytes.append(contentsOf: $0) }
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw RangeSourceWorldIlluminationError.invalid("image-provider")
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            .union(.floatComponents)
            .union(.byteOrder32Little)
        guard let image = CGImage(width: 2, height: 1,
                                  bitsPerComponent: 32,
                                  bitsPerPixel: 128,
                                  bytesPerRow: 2 * 16,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo,
                                  provider: provider,
                                  decode: nil,
                                  shouldInterpolate: false,
                                  intent: .defaultIntent),
              image.width == 2, image.height == 1 else {
            throw RangeSourceWorldIlluminationError.invalid("image")
        }
        return image
    }
}
#endif
