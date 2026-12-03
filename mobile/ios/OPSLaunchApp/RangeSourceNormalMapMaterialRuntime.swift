// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

/// A separate normal-only construction path. The capability is prepared once
/// by an exact authenticated context; a recipe string alone cannot reach it.
@MainActor
enum RangeSourceNormalMapMaterialRuntime {
    @available(iOS 18.0, macOS 15.0, *)
    static func makeMaterial(from base: PhysicallyBasedMaterial,
        resolved: RangeResolvedSourceNormalMap, modelResourceID: String,
        textures: [String: TextureResource], leasedResourceIDs: Set<String>,
        library suppliedLibrary: MTLLibrary? = nil) throws -> CustomMaterial {
        _ = try resolved.variantIdentity(modelResourceID: modelResourceID)
        try resolved.requireLeases(leasedResourceIDs.intersection(Set(textures.keys)))
        let descriptor = resolved.normalResource
        guard let normal = textures[descriptor.id] else {
            throw RangeSourceNormalMapError.missingLease(descriptor.id)
        }
        try RangeExplicitTextureDecodeRuntime.validate(normal, for: descriptor)
        let rgb = try ["Base Color.r", "Base Color.g", "Base Color.b"].map { key -> Float in
            guard let source = resolved.material.scalarParameters[key], source.isFinite, source >= 0,
                  source <= Double(Float16.greatestFiniteMagnitude) else {
                throw RangeSourceNormalMapError.invalid("source-color-half-range:\(key)")
            }
            let value = Float(source)
            guard value.isFinite, Float16(value).isFinite else {
                throw RangeSourceNormalMapError.invalid("source-color-conversion:\(key)")
            }
            return value
        }
        var base = base
        base.normal = .init(texture: .init(normal))
        // Preserve the PBR metadata and native specular default. The new
        // shader's source RGB travels through explicit Float32 lanes because
        // the native color getter does not preserve the requested values.
        // No source IOR/F0 equivalence is asserted.
        base.faceCulling = .none
        base.blending = .opaque
        guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeSourceNormalMapError.invalid("native-default-library")
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeSourceNormalSurfaceV1", in: library)
        var material = try CustomMaterial(from: base, surfaceShader: surface)
        material.custom.value = SIMD4(Float(bitPattern: resolved.binding.strengthBits), rgb[0], rgb[1], rgb[2])
        return material
    }
}
