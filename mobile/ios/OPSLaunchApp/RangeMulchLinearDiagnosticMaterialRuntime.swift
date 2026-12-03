// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

/// Inactive, context-capability-only diagnostic. No source/BRDF admission.
/// ABI: custom float4 = [explicit prior RGB-to-Y weights, source strength].
@MainActor
enum RangeMulchLinearDiagnosticMaterialRuntime {
    @available(iOS 18.0, macOS 15.0, *)
    static func makeMaterial(resolved: RangeResolvedMulchLinearDiagnostic, modelResourceID: String,
        textures: [String: TextureResource], leasedResourceIDs: Set<String>,
        library suppliedLibrary: MTLLibrary? = nil) throws -> CustomMaterial {
        _ = try resolved.variantIdentity(modelResourceID: modelResourceID)
        try resolved.requireLeases(leasedResourceIDs.intersection(Set(textures.keys)))
        guard resolved.resources.count == 3 else { throw RangeMulchLinearDiagnosticError.invalid("native-three-maps") }
        let handles = try resolved.resources.map { resource -> TextureResource in
            guard let texture = textures[resource.id] else { throw RangeMulchLinearDiagnosticError.missingLease(resource.id) }
            try RangeSuppliedTextureRuntime.validate(texture, for: resource)
            return texture
        }
        var base = PhysicallyBasedMaterial()
        base.baseColor.texture = .init(handles[0])
        base.normal = .init(texture: .init(handles[1]))
        base.roughness = .init(scale: 1, texture: .init(handles[2]))
        base.metallic = .init(scale: 0)
        base.faceCulling = .none
        base.blending = .opaque
        // Native default specular is deliberately retained, never .18 or IOR1.5.
        guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeMulchLinearDiagnosticError.invalid("native-default-library")
        }
        let shader = CustomMaterial.SurfaceShader(named: "opsLaunchRangeMulchLinearDiagnosticSurfaceV1", in: library)
        var material = try CustomMaterial(from: base, surfaceShader: shader)
        let b = resolved.binding
        material.custom.value = SIMD4(Float(bitPattern: b.colorToFloatWeightBits[0]),
            Float(bitPattern: b.colorToFloatWeightBits[1]), Float(bitPattern: b.colorToFloatWeightBits[2]),
            Float(bitPattern: b.normalStrengthBits))
        return material
    }
}
