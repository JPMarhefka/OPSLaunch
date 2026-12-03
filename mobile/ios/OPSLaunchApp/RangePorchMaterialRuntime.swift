// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import CoreGraphics
import RealityKit
import OPSLaunchRangeRenderSupport
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The app and external Mac witness call this same narrow native constructor.
/// Image loading, exact context/slot admission and publication remain owned by
/// the loader. This uses native color-managed BaseColor/PBR, not Cycles parity.
@MainActor enum RangePorchMaterialRuntime {
    static func makeMaterial(variant: RangeResolvedPorchVariant,
                             textures: [String: TextureResource],
                             leasedResourceIDs: Set<String>) throws -> PhysicallyBasedMaterial {
        let inputs = try variant.nativeMaterialInputs(leasedResourceIDs: leasedResourceIDs,
                                                      availableTextureIDs: Set(textures.keys))
        guard let texture = textures[inputs.baseColorResourceID] else {
            throw RangePorchDiagnosticError.invalid("porch-native-texture-missing")
        }
        try Task.checkCancellation()
        // Identical color construction to the generic app factory's linearColor.
        // Platform-native color wrappers differ; no working-space equivalence is
        // inferred from this code or from the source encoded PNG words.
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let color = CGColor(colorSpace: space, components: inputs.baseColorTint.map { CGFloat($0) })!
#if canImport(UIKit)
        let tint = UIColor(cgColor: color)
#elseif canImport(AppKit)
        guard let tint = NSColor(cgColor: color) else { throw RangePorchDiagnosticError.invalid("porch-native-white-color") }
#endif
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint, texture: MaterialParameters.Texture(texture))
        material.metallic = .init(floatLiteral: inputs.metallic)
        material.roughness = .init(floatLiteral: inputs.roughness)
        material.opacityThreshold = nil
        material.blending = .opaque
        // Same untouched defaults as the admitted generic branch: face culling,
        // UV transforms/index, normal, specular, coat, AO and emission. No source
        // IOR/specular conversion or normal assignment is invented here.
        return material
    }
}
