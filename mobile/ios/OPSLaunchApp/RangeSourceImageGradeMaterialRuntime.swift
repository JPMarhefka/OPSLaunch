// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

// Separate ABI: seven 16-byte vectors, leaving every legacy layout unchanged.
struct RangeSourceImageGradeUniformsV1 {
    var warm: SIMD4<Float> = .zero
    var hsv: SIMD4<Float> = .zero
    var finalMix: SIMD4<Float> = .zero
    var operations: SIMD4<Float> = .zero
    var mapping: SIMD4<Float> = .zero
    var texscale: SIMD4<Float> = .zero
    var texloc: SIMD4<Float> = .zero
}

@MainActor
enum RangeSourceImageGradeMaterialRuntime {
    @available(iOS 26.0, macOS 26.0, *)
    static func makeMaterial(from base: PhysicallyBasedMaterial,
        resolved: RangeResolvedSourceImageGrade, modelResourceID: String,
        textures: [String: TextureResource], leasedResourceIDs: Set<String>,
        library suppliedLibrary: MTLLibrary? = nil) throws -> CustomMaterial {
        try resolved.requireLeases(leasedResourceIDs.intersection(Set(textures.keys)))
        // The shared resolver fixes this exact four-role order. Bind all four
        // handles here so the native fixture and app use one construction.
        guard resolved.resources.count == 4 else { throw RangeSourceImageGradeError.invalid("native-four-maps") }
        var base = base
        base.baseColor.texture = .init(textures[resolved.resources[0].id]!)
        base.roughness = .init(texture: .init(textures[resolved.resources[1].id]!))
        base.normal = .init(texture: .init(textures[resolved.resources[2].id]!))
        base.ambientOcclusion = .init(texture: .init(textures[resolved.resources[3].id]!))
        let binding = resolved.binding, g = binding.grade
        let model = try resolved.model(modelResourceID)
        func f(_ bits: UInt32) -> Float { Float(bitPattern: bits) }
        func triple(_ bits: [UInt32]) -> SIMD3<Float> { .init(f(bits[0]), f(bits[1]), f(bits[2])) }
        let warm = triple(g.warmTintBits), final = triple(g.finalTintBits)
        var uniforms = RangeSourceImageGradeUniformsV1()
        uniforms.warm = .init(f(g.warmFactorBits), warm.x, warm.y, warm.z)
        uniforms.hsv = .init(f(g.hueBits), f(g.saturationBits), f(g.valueBits), f(g.hsvFactorBits))
        uniforms.finalMix = .init(f(g.finalFactorBits), final.x, final.y, final.z)
        uniforms.operations = .init(f(binding.normalMap.strengthBits), f(g.aoFactorBits), binding.imageCoordinates.route == .generated ? 1 : 0, 791)
        uniforms.mapping = .init(triple(binding.imageCoordinates.scaleBits), 0)
        if binding.imageCoordinates.route == .generated {
            guard let center = model.texspaceCenterBits, let size = model.texspaceSizeBits else { throw RangeSourceImageGradeError.invalid("native-coordinate-binding") }
            let frame = try RangeSourceImageGradeCoordinates(center: triple(center), size: triple(size))
            uniforms.texscale = .init(frame.scale, 0); uniforms.texloc = .init(frame.location, 0)
        }
        guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeSourceImageGradeError.invalid("native-default-library")
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeSourceImageGradeSurfaceV1", in: library)
        var material = try CustomMaterial(from: base, surfaceShader: surface)
        material.withMutableUniforms(ofType: RangeSourceImageGradeUniformsV1.self, stage: .surfaceShader) { params, _ in params = uniforms }
        return material
    }
}

/// The explicit policy only; nil callers retain their legacy options branch.
@MainActor
@available(iOS 18.0, macOS 15.0, *)
enum RangeExplicitTextureDecodeRuntime {
    static func options(for resource: RangeBakedResource) throws -> TextureResource.CreateOptions {
        try RangeTextureDecodeContract.validateExplicitPolicy(resource)
        guard resource.textureDecode != nil,
              let semantic = resource.semantic.flatMap(RangeTextureDecodeContract.canonicalSemantic),
              semantic == "normal" || semantic == "raw" else {
            throw RangeSourceImageGradeError.invalid("native-explicit-policy")
        }
        return .init(semantic: semantic == "normal" ? .normal : .raw,
                     compression: .none, mipmapsMode: .allocateAndGenerateAll)
    }
    static func validate(_ texture: TextureResource, for resource: RangeBakedResource) throws {
        try RangeTextureDecodeContract.validateImportedTexture(resource,
            width: texture.width, height: texture.height, mipLevels: texture.mipmapLevelCount,
            pixelFormat: texture.pixelFormat == .rgba8Unorm ? "rgba8Unorm" : "unsupported:\(texture.pixelFormat.rawValue)")
    }
}
