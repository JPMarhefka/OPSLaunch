// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

/// One implementation of the supplied numerical upload, shared by the app
/// and native fixtures. No encoded-image decoder or runtime mip generation.
@MainActor
@available(iOS 18.0, macOS 15.0, *)
enum RangeSuppliedTextureRuntime {
    static func load(resource: RangeBakedResource, url: URL) async throws -> TextureResource {
        let data = try RangeSuppliedTextureContract.readPayload(resource: resource, iOSMajorVersion: 18) {
            try Data(contentsOf: url, options: [.mappedIfSafe])
        }
        try Task.checkCancellation()
        return try await makeTexture(resource: resource, validatedData: data)
    }
    static func makeTexture(resource: RangeBakedResource, validatedData data: Data) async throws -> TextureResource {
        // The immutable bytes themselves are validated, including per-level
        // pins and finite HALF/alpha, even for direct diagnostic callers.
        try RangeSuppliedTextureContract.validatePayload(data, resource: resource)
        let policy = resource.suppliedTextureMips!
        let mips: [TextureResource.Contents.MipmapLevel] = policy.levels.map { level in
            let start = Int(level.offsetBytes), end = start + Int(level.byteCount)
            return .mip(data: data.subdata(in: start..<end), bytesPerRow: Int(level.bytesPerRow))
        }
        let format: TextureResource.Format = policy.interpretation == "linearDisplayP3D65"
            ? .color(.displayP3, pixelFormat: .rgba16Float) : .raw(pixelFormat: .rgba16Float)
        let result = try await TextureResource(dimensions: .dimensions(width: resource.width!, height: resource.height!),
            format: format, contents: .init(mipmapLevels: mips))
        try Task.checkCancellation()
        try validate(result, for: resource)
        return result
    }
    static func validate(_ texture: TextureResource, for resource: RangeBakedResource) throws {
        let semantic: String
        switch texture.semantic { case .color: semantic = "color"; case .hdrColor: semantic = "hdrColor"; case .raw: semantic = "raw"; default: semantic = "unsupported" }
        try RangeSuppliedTextureContract.validateImportedTexture(resource, width: texture.width, height: texture.height,
            mipLevels: texture.mipmapLevelCount, pixelFormat: texture.pixelFormat == .rgba16Float ? "rgba16Float" : "unsupported", semantic: semantic)
    }
}

/// Separate V1 ABI: custom float4 = [ColorToFloat R,G,B,NormalMap strength].
/// All lanes come from the context-minted capability, never a caller palette.
@MainActor
enum RangeSourceFourImageMaterialRuntime {
    @available(iOS 18.0, macOS 15.0, *)
    static func makeMaterial(resolved: RangeResolvedSourceFourImagePBR, modelResourceID: String,
        textures: [String: TextureResource], leasedResourceIDs: Set<String>,
        library suppliedLibrary: MTLLibrary? = nil) throws -> CustomMaterial {
        _ = try resolved.variantIdentity(modelResourceID: modelResourceID)
        try resolved.requireLeases(leasedResourceIDs.intersection(Set(textures.keys)))
        guard resolved.resources.count == 4 else { throw RangeSourceFourImageError.invalid("native-four-maps") }
        let handles = try resolved.resources.map { resource -> TextureResource in
            guard let texture = textures[resource.id] else { throw RangeSourceFourImageError.missingLease(resource.id) }
            try RangeSuppliedTextureRuntime.validate(texture, for: resource)
            return texture
        }
        // Construct fresh PBR state, with no caller tint or linked socket
        // defaults. Native default specular remains an explicit BRDF gap.
        var base = PhysicallyBasedMaterial()
        base.baseColor.texture = .init(handles[0])
        base.normal = .init(texture: .init(handles[1]))
        base.roughness = .init(scale: 1, texture: .init(handles[2]))
        base.metallic = .init(scale: 1, texture: .init(handles[3]))
        base.faceCulling = .none
        base.blending = .opaque
        guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeSourceFourImageError.invalid("native-default-library")
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeSourceFourImageSurfaceV1", in: library)
        var material = try CustomMaterial(from: base, surfaceShader: surface)
        let weights = resolved.binding.colorToFloatWeightBits
        material.custom.value = SIMD4(Float(bitPattern: weights[0]), Float(bitPattern: weights[1]),
            Float(bitPattern: weights[2]), Float(bitPattern: resolved.binding.normalStrengthBits))
        return material
    }
}
