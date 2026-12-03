// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Metal
import RealityKit
import UIKit
import OPSLaunchRangeRenderSupport
import OPSLaunchCore

/// Swift-side mirror of RangeGrassMaterialShared.h. The first field is a
/// resource handle populated through CustomMaterial.ResourceStorage; the
/// remaining fields are plain 16-byte-aligned values shared with Metal.
struct RangeGrassSurfaceUniforms {
    var fieldTexture: UInt64 = 0
    var domainMinimum: SIMD4<Float> = .zero
    var domainMaximum: SIMD4<Float> = .zero
    var dimensions: SIMD4<Float> = .zero
    var baseDaylight: SIMD4<Float> = .zero
    var sourceRootNormal: SIMD4<Float> = .zero
    var weights: SIMD4<Float> = .zero
    var appearance: SIMD4<Float> = SIMD4<Float>(0, 1, 0, 0)
    var rampCounts: SIMD4<Float> = .zero
    var mapFlags: SIMD4<Float> = .zero
    var broad0: SIMD4<Float> = .zero
    var broad1: SIMD4<Float> = .zero
    var broad2: SIMD4<Float> = .zero
    var broad3: SIMD4<Float> = .zero
    var broad4: SIMD4<Float> = .zero
    var broad5: SIMD4<Float> = .zero
    var broad6: SIMD4<Float> = .zero
    var broad7: SIMD4<Float> = .zero
    var root0: SIMD4<Float> = .zero
    var root1: SIMD4<Float> = .zero
    var root2: SIMD4<Float> = .zero
    var root3: SIMD4<Float> = .zero
    var root4: SIMD4<Float> = .zero
    var root5: SIMD4<Float> = .zero
    var root6: SIMD4<Float> = .zero
    var root7: SIMD4<Float> = .zero
}

/// Separate CustomMaterial ABI for continuous floor fields. The blade shader
/// above intentionally remains UV1 Height/Tone based; this contract samples
/// tiled floor maps and broad source fields from model-space coordinates.
struct RangeFloorSurfaceUniforms {
    var microColorTexture: UInt64 = 0
    var microAOTexture: UInt64 = 0
    var heightTexture: UInt64 = 0
    var worldPaletteTexture: UInt64 = 0
    var mowingToneTexture: UInt64 = 0
    var forestShadowFieldTexture: UInt64 = 0
    var forestShadowMaskTexture: UInt64 = 0
    var sourceBounds: SIMD4<Float> = .zero // minX, minY, maxX, maxY in source XY
    var microMapping: SIMD4<Float> = .zero // scaleX, scaleY, cos(rotation), sin(rotation)
    var scanRange: SIMD4<Float> = .zero // fromMin, fromMax, toMin, toMax
    var roughnessRange: SIMD4<Float> = .zero // fromMin, fromMax, toMin, toMax
    var heightParameters: SIMD4<Float> = .zero // fromMin, fromMax, toMin, toMax
    var heightTextureInfo: SIMD4<Float> = .zero // texelX, texelY, bumpDistanceMeters, hasHeight
    var blendWeights: SIMD4<Float> = .zero // mowing, AO, fineScanScale, bumpFilterWidth
    var materialFlags: SIMD4<Float> = .zero // height, metallic, roughness, opacity
    var materialValues: SIMD4<Float> = .zero // normalStrength, emission, AO, reserved
    var forestShadowBounds: SIMD4<Float> = .zero // minX, minY, maxX, maxY in Native XY
    var forestShadowInfo: SIMD4<Float> = .zero // enabled, packed-top-down, reserved
}

/// ABI for the non-Tee floor families.  Unlike the legacy Grass_Tee field
/// this carries no baked macro texture or mutable resource table: standard
/// RealityKit texture slots provide the source image maps while the authored
/// 3-D field closure is evaluated from Native world XYZ.  The same value
/// layout is consumed by opsLaunchRangeFloorLive3D in RangeGrassMaterial.metal.
struct RangeLiveFloorSurfaceUniforms {
    var forestShadowFieldTexture: UInt64 = 0
    var forestShadowMaskTexture: UInt64 = 0
    var sourceBounds: SIMD4<Float> = .zero // minX,minY,maxX,maxY
    var sourceZAndKind: SIMD4<Float> = .zero // minZ,maxZ, familyKind(0 turf/1 bunker/2 pocketBeach/3 tee), flags
    var mapping: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0) // scaleX,scaleY,cos,sin
    var worldMapping: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0) // source world mapping for Wave
    var worldPalette: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1)
    var noise: SIMD4<Float> = SIMD4<Float>(0.045, 2, 0.55, 2)
    var wave: SIMD4<Float> = SIMD4<Float>(0.02618, 0, 1, 1)
    var scanRange: SIMD4<Float> = SIMD4<Float>(0.11, 0.30, 0.46, 1.34)
    var roughnessRange: SIMD4<Float> = SIMD4<Float>(0, 1, 0.6, 0.77)
    var heightRange: SIMD4<Float> = SIMD4<Float>(0.1, 0.45, 0, 1)
    var bump: SIMD4<Float> = SIMD4<Float>(0.55, 0.005, 0.1, 0)
    var weights: SIMD4<Float> = SIMD4<Float>(0.14, 0.42, 4, 1) // mowing, AO, fine scale, normal map flag
    var flags: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0) // scan/rough/height clamp, opacity map
    var broad0: SIMD4<Float> = SIMD4<Float>(0.2, 0.89, 0.92, 0.86)
    var broad1: SIMD4<Float> = SIMD4<Float>(0.8, 1.08, 1.06, 1.09)
    var mowing0: SIMD4<Float> = SIMD4<Float>(0.2, 0.74, 0.8, 0.72)
    var mowing1: SIMD4<Float> = SIMD4<Float>(0.8, 1.24, 1.18, 1.2)
    var bunkerColor0: SIMD4<Float> = SIMD4<Float>(0, 0.54, 0.36, 0.18)
    var bunkerColor1: SIMD4<Float> = SIMD4<Float>(1, 0.83, 0.64, 0.38)
    var bunkerGrain0: SIMD4<Float> = SIMD4<Float>(0, 0.62, 0.46, 0.27)
    var bunkerGrain1: SIMD4<Float> = SIMD4<Float>(1, 1, 0.86, 0.64)
    var bunkerMix: SIMD4<Float> = SIMD4<Float>(0.3, 0.1, 0.28, 0.38) // grain,rake,surface,height
    var forestShadowBounds: SIMD4<Float> = .zero // minX, minY, maxX, maxY in Native XY
    var forestShadowInfo: SIMD4<Float> = .zero // enabled, packed-top-down, reserved
    // Grass_Tee's dedicated source closure. These lanes remain zero for the
    // Fairway/Rough/Green/Fringe/Bunker constructor and are selected only
    // after RangeGrassTeeLiveAuthority has admitted the exact owner/model.
    var teeJoinRange: SIMD4<Float> = SIMD4<Float>(8, 12, 0, 1) // fromMin, fromMax, toMin, toMax
    var teeJoinSemantics: SIMD4<Float> = SIMD4<Float>(-1, 0, 4, 0) // interpolation, clamp, steps, reserved
    var teeColor0: SIMD4<Float> = .zero
    var teeColor1: SIMD4<Float> = .zero
}

enum RangeGrassMaterialRuntimeError: Error, Equatable {
    case unavailableBelowIOS18
    case missingMetalDevice
    case missingDefaultLibrary
    case unsupportedUniformResources
    case missingFieldAtlas
    case atlasDimensionsUnsupported
    case invalidBinding
    case shaderConstructionFailed
    case unsupportedFloorUniformResources
    case missingFloorFieldTexture
}

@MainActor
enum RangeGrassMaterialRuntime {
    /// The iOS 18 CustomMaterial custom-texture path carries the broad source
    /// macro field in a self-describing RGBA32F atlas. The runtime declares
    /// this resource as one-level raw storage and the Metal consumer performs
    /// manual bilinear reads, so it does not depend on RGBA32Float hardware
    /// filtering or allocate a trailer-contaminated mip chain. Standard
    /// material slots remain live for tiled micro color/AO/roughness detail.
    /// The standard normal slot carries the source displacement map as a
    /// transport channel; the surface shader reconstructs the active
    /// FineRelief Bump from that height signal.
    static let compatibilityTrailerRows = 24
    /// Metal does not expose a portable maxTextureDimension2D property on
    /// MTLDevice. Native iOS GPUs used by the target support this validated
    /// upper bound; the field dimensions are still checked before upload.
    static let maximumTextureDimension2D = 16_384

    @available(iOS 18.0, *)
    static var requiresCompatibilityPath: Bool {
        if #available(iOS 26.0, *) {
            return !CustomMaterial.supportsMutableUniformsResources
        }
        return true
    }

    /// Generates a lossless RGBA32F upload from the validated P29NF field.
    /// This is intentionally separate from TextureResource.loadAsync: the
    /// source resource remains the canonical hash-checked `.p29nf`, while the
    /// atlas is an in-memory residency representation derived from it.
    @available(iOS 18.0, *)
    static func layout(for field: RangeGrassScalarField) throws -> RangeGrassAtlasLayout {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RangeGrassMaterialRuntimeError.missingMetalDevice
        }
        return try layout(for: field, device: device)
    }

    @available(iOS 18.0, *)
    static func layout(for field: RangeGrassScalarField, device: MTLDevice) throws -> RangeGrassAtlasLayout {
        for layout in [RangeGrassAtlasLayout.horizontalSlices, .verticalSlices] {
            if field.textureWidth(layout: layout) <= maximumTextureDimension2D,
               field.textureHeight(layout: layout) <= maximumTextureDimension2D {
                return layout
            }
        }
        throw RangeGrassMaterialRuntimeError.atlasDimensionsUnsupported
    }

    @available(iOS 18.0, *)
    static func makeAtlas(for field: RangeGrassScalarField, name: String) async throws -> TextureResource {
        guard !name.isEmpty else { throw RangeGrassMaterialRuntimeError.invalidBinding }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RangeGrassMaterialRuntimeError.missingMetalDevice
        }
        let layout = try layout(for: field, device: device)
        let width = field.textureWidth(layout: layout)
        let height = field.textureHeight(layout: layout)
        let bytes = field.rgba32FloatAtlasData(layout: layout)
        let mip = TextureResource.Contents.MipmapLevel.mip(data: bytes, bytesPerRow: field.atlasBytesPerRow(layout: layout))
        let contents = TextureResource.Contents(mipmapLevels: [mip])
        return try await TextureResource(
            dimensions: .dimensions(width: width, height: height),
            format: .raw(pixelFormat: .rgba32Float),
            contents: contents
        )
    }

    @available(iOS 18.0, *)
    static func makeCompatibilityAtlas(
        for field: RangeGrassScalarField,
        binding: RangeBakedGrassMaterialBinding,
        name: String,
        layout: RangeGrassAtlasLayout,
        mapFlags: SIMD4<Float> = .zero,
        textureLookupAllowed: Bool = true
    ) async throws -> TextureResource {
        guard !name.isEmpty,
              RangeBakedGrassMaterialBinding.isValidRamp(binding.broadTone),
              RangeBakedGrassMaterialBinding.isValidRamp(binding.rootToCut) else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw RangeGrassMaterialRuntimeError.missingMetalDevice
        }
        let width = field.textureWidth(layout: layout)
        let fieldHeight = field.textureHeight(layout: layout)
        guard width <= maximumTextureDimension2D,
              fieldHeight + compatibilityTrailerRows <= maximumTextureDimension2D else {
            throw RangeGrassMaterialRuntimeError.atlasDimensionsUnsupported
        }
        let height = fieldHeight + compatibilityTrailerRows
        var bytes = Data(capacity: width * height * MemoryLayout<Float>.size * 4)
        func appendFloat(_ value: Float) {
            var bits = value.bitPattern
            bytes.append(UInt8(bits & 0xff)); bits >>= 8
            bytes.append(UInt8(bits & 0xff)); bits >>= 8
            bytes.append(UInt8(bits & 0xff)); bits >>= 8
            bytes.append(UInt8(bits & 0xff))
        }
        func appendPixel(_ pixel: SIMD4<Float>) {
            appendFloat(pixel.x); appendFloat(pixel.y); appendFloat(pixel.z); appendFloat(pixel.w)
        }
        func appendRow(_ pixels: [SIMD4<Float>]) {
            precondition(pixels.count <= width)
            pixels.forEach(appendPixel)
            for _ in pixels.count..<width { appendPixel(.zero) }
        }
        for row in 0..<fieldHeight {
            for column in 0..<width {
                let x: Int
                let y: Int
                let z: Int
                if layout == .horizontalSlices {
                    z = column / field.dimensions.0
                    x = column % field.dimensions.0
                    y = row
                } else {
                    z = row / field.dimensions.1
                    y = row % field.dimensions.1
                    x = column
                }
                let value = field.values[(z * field.dimensions.1 + y) * field.dimensions.0 + x]
                appendPixel(SIMD4<Float>(value, 0, 0, 0))
            }
        }
        let root = binding.sourceRootNormalRK
        appendRow([SIMD4<Float>(Float(field.minimumRK.x), Float(field.minimumRK.y), Float(field.minimumRK.z), 0)])
        appendRow([SIMD4<Float>(Float(field.maximumRK.x), Float(field.maximumRK.y), Float(field.maximumRK.z), 0)])
        appendRow([SIMD4<Float>(Float(field.dimensions.0), Float(field.dimensions.1), Float(field.dimensions.2), 0)])
        appendRow([SIMD4<Float>(
            Float(binding.baseColorLinear.x * binding.daylightReflectanceLinear.x),
            Float(binding.baseColorLinear.y * binding.daylightReflectanceLinear.y),
            Float(binding.baseColorLinear.z * binding.daylightReflectanceLinear.z), 1)])
        appendRow([SIMD4<Float>(Float(binding.leafNormalWeight), Float(binding.rootNormalWeight), Float(binding.roughness), Float(binding.specularIORLevel))])
        let flagBits = (mapFlags.x > 0.5 ? 1 : 0) | (mapFlags.y > 0.5 ? 2 : 0) | (mapFlags.z > 0.5 ? 4 : 0) | (mapFlags.w > 0.5 ? 8 : 0) | (textureLookupAllowed ? 0 : 16)
        appendRow([SIMD4<Float>(Float(binding.translucentMix), layout == .horizontalSlices ? 0 : 1, 1, Float(flagBits))])
        appendRow([SIMD4<Float>(Float(root.x), Float(root.y), Float(root.z), 0)])
        appendRow([SIMD4<Float>(Float(binding.broadTone.count), Float(binding.rootToCut.count), 0, 0)])
        func appendRampRows(_ stops: [RangeBakedGrassRampStop]) {
            for stop in stops {
                appendRow([SIMD4<Float>(Float(stop.position), Float(stop.colorLinear.r), Float(stop.colorLinear.g), Float(stop.colorLinear.b))])
            }
            for _ in stops.count..<8 { appendRow([]) }
        }
        appendRampRows(binding.broadTone)
        appendRampRows(binding.rootToCut)
        let mip = TextureResource.Contents.MipmapLevel.mip(data: bytes, bytesPerRow: width * MemoryLayout<Float>.size * 4)
        let contents = TextureResource.Contents(mipmapLevels: [mip])
        return try await TextureResource(
            dimensions: .dimensions(width: width, height: height),
            format: .raw(pixelFormat: .rgba32Float),
            contents: contents
        )
    }

    /// Replaces the PBR material with a stitchable surface shader while
    /// retaining imported base/normal/metallic/opacity resources. The shader
    /// receives the complete field and source shaping parameters through the
    /// immutable custom uniform resource table; no constant-color fallback is
    /// created for a grass binding.
    @available(iOS 18.0, *)
    static func makeMaterial(
        from base: PhysicallyBasedMaterial,
        binding: RangeBakedGrassMaterialBinding,
        field: RangeGrassScalarField,
        atlas: TextureResource,
        layout: RangeGrassAtlasLayout,
        compatibilityAtlas: TextureResource? = nil,
        hasNormalTexture: Bool = false,
        hasMetallicTexture: Bool = false,
        hasRoughnessTexture: Bool = false,
        hasEmissiveTexture: Bool = false,
        textureLookupAllowed: Bool = true
    ) throws -> CustomMaterial {
        guard binding.sourceNormalSpace == "source-world-space",
              binding.sourceAttributeEncoding == "uv1-height-tone-float2-v1",
              binding.sourceRootNormal.magnitude > 0,
              binding.translucentMix.isFinite, (0...1).contains(binding.translucentMix),
              binding.baseColorLinear.isFinite,
              binding.daylightReflectanceLinear.isFinite,
              RangeBakedGrassMaterialBinding.isValidRamp(binding.broadTone),
              RangeBakedGrassMaterialBinding.isValidRamp(binding.rootToCut),
              field.atlasWidth > 0, field.atlasHeight > 0 else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.missingDefaultLibrary
        }
        let supportsResources: Bool
        if #available(iOS 26.0, *) {
            supportsResources = CustomMaterial.supportsMutableUniformsResources
        } else {
            supportsResources = false
        }
        if !supportsResources {
            guard let compatibilityAtlas else { throw RangeGrassMaterialRuntimeError.unsupportedUniformResources }
            return try makeCompatibilityMaterial(from: base, atlas: compatibilityAtlas, library: library)
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeGrassSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }

        let rootNormal = binding.sourceRootNormalRK
        var uniforms = RangeGrassSurfaceUniforms()
        uniforms.domainMinimum = SIMD4<Float>(Float(field.minimumRK.x), Float(field.minimumRK.y), Float(field.minimumRK.z), 0)
        uniforms.domainMaximum = SIMD4<Float>(Float(field.maximumRK.x), Float(field.maximumRK.y), Float(field.maximumRK.z), 0)
        uniforms.dimensions = SIMD4<Float>(
            Float(field.dimensions.0),
            Float(field.dimensions.1),
            Float(field.dimensions.2),
            Float(field.textureWidth(layout: layout))
        )
        uniforms.baseDaylight = SIMD4<Float>(
            Float(binding.baseColorLinear.x * binding.daylightReflectanceLinear.x),
            Float(binding.baseColorLinear.y * binding.daylightReflectanceLinear.y),
            Float(binding.baseColorLinear.z * binding.daylightReflectanceLinear.z), 1
        )
        uniforms.sourceRootNormal = SIMD4<Float>(Float(rootNormal.x), Float(rootNormal.y), Float(rootNormal.z), 0)
        uniforms.weights = SIMD4<Float>(Float(binding.leafNormalWeight), Float(binding.rootNormalWeight), Float(binding.roughness), Float(binding.specularIORLevel))
        uniforms.mapFlags = SIMD4<Float>(
            hasNormalTexture ? 1 : 0,
            hasMetallicTexture ? 1 : 0,
            hasRoughnessTexture ? 1 : 0,
            hasEmissiveTexture ? 1 : 0
        )
        // Height/Tone are carried by the producer as UV1.x/UV1.y under the
        // explicit contract above. There is no world-Y or neutral-tone
        // fallback. appearance.x preserves authored translucentMix for the
        // normal-rim-transmission-v1 shader approximation.
        uniforms.appearance = SIMD4<Float>(
            Float(binding.translucentMix),
            layout == .horizontalSlices ? 0 : 1,
            1,
            textureLookupAllowed ? 1 : 0
        )
        let broad = try encodedStops(binding.broadTone)
        let root = try encodedStops(binding.rootToCut)
        uniforms.rampCounts = SIMD4<Float>(Float(broad.count), Float(root.count), 0, 0)
        uniforms.broad0 = broad.values[0]; uniforms.broad1 = broad.values[1]; uniforms.broad2 = broad.values[2]; uniforms.broad3 = broad.values[3]
        uniforms.broad4 = broad.values[4]; uniforms.broad5 = broad.values[5]; uniforms.broad6 = broad.values[6]; uniforms.broad7 = broad.values[7]
        uniforms.root0 = root.values[0]; uniforms.root1 = root.values[1]; uniforms.root2 = root.values[2]; uniforms.root3 = root.values[3]
        uniforms.root4 = root.values[4]; uniforms.root5 = root.values[5]; uniforms.root6 = root.values[6]; uniforms.root7 = root.values[7]
        material.withMutableUniforms(ofType: RangeGrassSurfaceUniforms.self, stage: .surfaceShader) { params, resources in
            params = uniforms
            resources[textureResource: \RangeGrassSurfaceUniforms.fieldTexture] = atlas
        }
        return material
    }

    @available(iOS 18.0, *)
    private static func makeCompatibilityMaterial(
        from base: PhysicallyBasedMaterial,
        atlas: TextureResource,
        library: MTLLibrary
    ) throws -> CustomMaterial {
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeGrassSurfaceCompat", in: library)
        var material = try CustomMaterial(from: base, surfaceShader: surface)
        material.custom.texture = .init(CustomMaterial.Texture(atlas))
        return material
    }

    private static func encodedStops(_ stops: [RangeBakedGrassRampStop]) throws -> (values: [SIMD4<Float>], count: Int) {
        guard RangeBakedGrassMaterialBinding.isValidRamp(stops) else { throw RangeGrassMaterialRuntimeError.invalidBinding }
        let sorted = stops
        let result = sorted.map { stop in
            SIMD4<Float>(Float(stop.position), Float(stop.colorLinear.r), Float(stop.colorLinear.g), Float(stop.colorLinear.b))
        }
        guard result.count == sorted.count else { throw RangeGrassMaterialRuntimeError.invalidBinding }
        return (result + Array(repeating: result.last!, count: 8 - result.count), result.count)
    }
}

@MainActor
@available(iOS 18.0, *)
enum RangeFloorMaterialRuntime {
    /// Extracts the immutable numeric ABI shared by the typed floor block,
    /// the diagnostic witnesses, and the production constants shader. Texture
    /// handles are intentionally excluded; the same 28 group order is used
    /// for every constants-backed material variant.
    private static func numericGroups(
        from uniforms: RangeLiveFloorSurfaceUniforms
    ) -> [SIMD4<Float>] {
        [
            uniforms.sourceBounds,
            uniforms.sourceZAndKind,
            uniforms.mapping,
            uniforms.worldMapping,
            uniforms.worldPalette,
            uniforms.noise,
            uniforms.wave,
            uniforms.scanRange,
            uniforms.roughnessRange,
            uniforms.heightRange,
            uniforms.bump,
            uniforms.weights,
            uniforms.flags,
            uniforms.broad0,
            uniforms.broad1,
            uniforms.mowing0,
            uniforms.mowing1,
            uniforms.bunkerColor0,
            uniforms.bunkerColor1,
            uniforms.bunkerGrain0,
            uniforms.bunkerGrain1,
            uniforms.bunkerMix,
            uniforms.forestShadowBounds,
            uniforms.forestShadowInfo,
            uniforms.teeJoinRange,
            uniforms.teeJoinSemantics,
            uniforms.teeColor0,
            uniforms.teeColor1
        ]
    }

    private static func numericPayload(
        from uniforms: RangeLiveFloorSurfaceUniforms
    ) throws -> Native29FloorPrelightConstantsPayload {
        try Native29FloorPrelightConstantsPayload(groups: numericGroups(from: uniforms))
    }

    private static func constantsSurface(
        named name: String,
        library: MTLLibrary,
        payload: Native29FloorPrelightConstantsPayload
    ) -> CustomMaterial.SurfaceShader {
        let functionConstants = MTLFunctionConstantValues()
        for index in 0..<Native29FloorPrelightConstantsPayload.groupCount {
            var value = payload.groups[index]
            functionConstants.setConstantValue(&value, type: .float4, index: index)
        }
        return CustomMaterial.SurfaceShader(
            named: name,
            in: library,
            constantValues: functionConstants)
    }

    /// The forest receiver overlay is an optional mutable-resource consumer.
    /// This capability is intentionally separate from the compatibility atlas
    /// so field admission cannot be inferred from a staged texture alone.
    @available(iOS 18.0, *)
    static var supportsForestShadowField: Bool {
        if #available(iOS 26.0, *) {
            return CustomMaterial.supportsMutableUniformsResources
        }
        return false
    }

    @available(iOS 18.0, *)
    static func makeMaterial(
        from base: PhysicallyBasedMaterial,
        binding: RangeBakedFloorMaterialBinding,
        microColor: TextureResource,
        microAO: TextureResource,
        heightTexture: TextureResource,
        worldPalette: TextureResource?,
        mowingTone: TextureResource?,
        hasHeightTexture: Bool = false,
        hasMetallicTexture: Bool = false,
        hasRoughnessTexture: Bool = false,
        hasOpacityTexture: Bool = false,
        normalStrength: Float = 1,
        hasEmission: Bool = false,
        hasAmbientOcclusion: Bool = false,
        compatibilityTexture: TextureResource? = nil,
        forestShadowField: TextureResource? = nil,
        forestShadowMask: TextureResource? = nil,
        forestShadowPacked: TextureResource? = nil,
        forestShadowActivation: Bool = false,
        forestShadowProfileOverride: Bool = false,
        forestShadowBoundsOverride: [Double]? = nil
    ) throws -> CustomMaterial {
        guard binding.isValid else { throw RangeGrassMaterialRuntimeError.invalidBinding }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.missingDefaultLibrary
        }
        let supportsResources: Bool
        if #available(iOS 26.0, *) {
            supportsResources = CustomMaterial.supportsMutableUniformsResources
        } else {
            supportsResources = false
        }
        let forestShadowRequested = forestShadowProfileOverride || binding.forestShadowFieldResourceID != nil ||
            binding.forestShadowMaskResourceID != nil ||
            binding.forestShadowPackedResourceID != nil
        let forestShadowReady = forestShadowActivation && forestShadowRequested &&
            (binding.isValidForestShadowBinding ||
             (forestShadowProfileOverride && (forestShadowBoundsOverride?.count == 4))) &&
            supportsResources &&
            (forestShadowPacked != nil || (forestShadowField != nil && forestShadowMask != nil))
        // The folded macro atlas plus live tiled micro maps remains the
        // bounded fallback on devices without mutable resources. When the
        // typed forest overlay is present, use the mutable path only after
        // both field textures are available; otherwise retain compatibility
        // and leave twin-sun admission false.
        if let compatibilityTexture, !forestShadowReady {
            let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeFloorSurfaceCompat", in: library)
            do {
                var material = try CustomMaterial(from: base, surfaceShader: surface)
                material.custom.texture = .init(CustomMaterial.Texture(compatibilityTexture))
                return material
            } catch {
                throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
            }
        }
        // A staged field resource can be resident before the committed
        // Apple6/twin-sun transaction is ready. Build the live macro consumer
        // with the forest overlay disabled in that state; throwing here would
        // make a valid source fallback impossible and would leave the field
        // lease/material decision split across two paths.
        if forestShadowActivation && forestShadowRequested && !forestShadowReady {
            throw RangeGrassMaterialRuntimeError.missingFloorFieldTexture
        }
        guard supportsResources, let worldPalette, let mowingTone else {
            throw RangeGrassMaterialRuntimeError.unsupportedFloorUniformResources
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeFloorSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        let rotation = Float(binding.microRotationRadians)
        var uniforms = RangeFloorSurfaceUniforms()
        uniforms.sourceBounds = SIMD4<Float>(
            Float(binding.macroMinimumSourceXY.x), Float(binding.macroMinimumSourceXY.y),
            Float(binding.macroMaximumSourceXY.x), Float(binding.macroMaximumSourceXY.y))
        uniforms.microMapping = SIMD4<Float>(
            Float(binding.microMappingScale.x), Float(binding.microMappingScale.y),
            cos(rotation), sin(rotation))
        uniforms.scanRange = SIMD4<Float>(
            Float(binding.scanFromMinimum), Float(binding.scanFromMaximum),
            Float(binding.scanToMinimum), Float(binding.scanToMaximum))
        uniforms.roughnessRange = SIMD4<Float>(
            Float(binding.roughnessFromMinimum), Float(binding.roughnessFromMaximum),
            Float(binding.roughnessToMinimum), Float(binding.roughnessToMaximum))
        uniforms.heightParameters = SIMD4<Float>(
            Float(binding.heightFromMinimum), Float(binding.heightFromMaximum),
            Float(binding.heightToMinimum), Float(binding.heightToMaximum))
        // The staged displacement is 1024 square for this Grass_Tee receipt.
        // Keep texel size explicit in the ABI so a future receipt can provide
        // another resolution without changing shader math.
        uniforms.heightTextureInfo = SIMD4<Float>(
            1.0 / 1024.0, 1.0 / 1024.0, Float(binding.bumpDistanceMeters),
            hasHeightTexture ? 1 : 0)
        uniforms.blendWeights = SIMD4<Float>(
            Float(binding.mowingStrength), Float(binding.ambientOcclusionStrength),
            Float(binding.fineScanScale), Float(binding.bumpFilterWidth ?? 0.1))
        uniforms.materialFlags = SIMD4<Float>(hasHeightTexture ? 1 : 0,
                                               hasMetallicTexture ? 1 : 0,
                                               hasRoughnessTexture ? 1 : 0,
                                               hasOpacityTexture ? 1 : 0)
        let rangeFlags: Float = (binding.scanInputClamp ? 1 : 0) +
            (binding.roughnessInputClamp ? 2 : 0) +
            (binding.heightInputClamp ? 4 : 0)
        uniforms.materialValues = SIMD4<Float>(normalStrength,
                                                hasEmission ? 1 : 0,
                                                hasAmbientOcclusion ? 1 : 0,
                                                rangeFlags)
        if forestShadowReady,
           let bounds = forestShadowBoundsOverride ?? binding.forestShadowBoundsNativeXY,
           bounds.count == 4 {
            uniforms.forestShadowBounds = SIMD4<Float>(
                Float(bounds[0]), Float(bounds[1]), Float(bounds[2]), Float(bounds[3]))
            uniforms.forestShadowInfo = SIMD4<Float>(1, forestShadowPacked != nil ? 1 : 0, 0, 0)
        }
        material.withMutableUniforms(ofType: RangeFloorSurfaceUniforms.self, stage: .surfaceShader) { params, resources in
            params = uniforms
            resources[textureResource: \RangeFloorSurfaceUniforms.microColorTexture] = microColor
            resources[textureResource: \RangeFloorSurfaceUniforms.microAOTexture] = microAO
            resources[textureResource: \RangeFloorSurfaceUniforms.heightTexture] = heightTexture
            resources[textureResource: \RangeFloorSurfaceUniforms.worldPaletteTexture] = worldPalette
            resources[textureResource: \RangeFloorSurfaceUniforms.mowingToneTexture] = mowingTone
            if forestShadowReady {
                if let forestShadowPacked {
                    resources[textureResource: \RangeFloorSurfaceUniforms.forestShadowFieldTexture] = forestShadowPacked
                } else if let forestShadowField, let forestShadowMask {
                    resources[textureResource: \RangeFloorSurfaceUniforms.forestShadowFieldTexture] = forestShadowField
                    resources[textureResource: \RangeFloorSurfaceUniforms.forestShadowMaskTexture] = forestShadowMask
                }
            }
        }
        return material
    }

    /// Builds the shared live source consumer for Fairway/Rough/Green/Fringe
    /// and Bunker.  The map images stay in standard material slots, which
    /// keeps the path available on phones without CustomMaterial resource
    /// tables.  All shaping values are read from the typed manifest binding;
    /// missing source parameters fail closed instead of producing a flat
    /// fallback.
    @available(iOS 18.0, *)
    static func makeLive3DMaterial(
        from base: PhysicallyBasedMaterial,
        binding: RangeBakedLiveFloorMaterialBinding,
        baseColor: TextureResource,
        height: TextureResource,
        roughness: TextureResource,
        ambientOcclusion: TextureResource,
        hasOpacityTexture: Bool = false,
        normal: TextureResource? = nil,
        generatedBoundsNative: [Double]? = nil,
        forestShadowField: TextureResource? = nil,
        forestShadowMask: TextureResource? = nil,
        forestShadowPacked: TextureResource? = nil,
        forestShadowActivation: Bool = false,
        forestShadowProfileOverride: Bool = false,
        forestShadowBoundsOverride: [Double]? = nil,
        surfaceShaderName: String = "opsLaunchRangeFloorLive3D"
    ) throws -> CustomMaterial {
        let prepared: RangeLiveFloorMaterialPreparation
        do {
            prepared = try RangeLiveFloorMaterialPreparation(
                binding: binding, generatedBoundsNative: generatedBoundsNative,
                hasOpacityTexture: hasOpacityTexture)
        } catch {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let familyKind = prepared.sourceZAndKind.z
        let forestShadowRequested = Native29FloorNumericTransportPolicy.forestShadowRequested(
            profileOverride: forestShadowProfileOverride,
            fieldResourceID: binding.forestShadowFieldResourceID,
            maskResourceID: binding.forestShadowMaskResourceID,
            packedResourceID: binding.forestShadowPackedResourceID)
        let normalShaderIdentity = Native29FloorNumericTransportPolicy.shaderIdentity(
            forestShadowProfileOverride: forestShadowProfileOverride,
            forestShadowFieldResourceID: binding.forestShadowFieldResourceID,
            forestShadowMaskResourceID: binding.forestShadowMaskResourceID,
            forestShadowPackedResourceID: binding.forestShadowPackedResourceID)
        // The caller may explicitly select an authenticated diagnostic or
        // unknown shader. Only the normal production identity is promoted to
        // the immutable constants transport; requested forest keeps the old
        // typed/resource behavior, even while not ready.
        let chosenSurfaceShaderName = surfaceShaderName == Native29FloorNumericTransportPolicy.typedShaderIdentity
            ? normalShaderIdentity
            : surfaceShaderName
        let forestShadowReady = forestShadowActivation && forestShadowRequested &&
            (forestShadowBoundsOverride ?? binding.forestShadowBoundsNativeXY)?.count == 4 &&
            supportsForestShadowField &&
            (forestShadowPacked != nil || (forestShadowField != nil && forestShadowMask != nil))
        var uniforms = RangeLiveFloorSurfaceUniforms()
        uniforms.sourceBounds = prepared.sourceBounds
        uniforms.sourceZAndKind = prepared.sourceZAndKind
        uniforms.mapping = prepared.mapping
        uniforms.noise = prepared.noise
        uniforms.wave = prepared.wave
        uniforms.roughnessRange = prepared.roughnessRange
        uniforms.heightRange = prepared.heightRange
        uniforms.bump = prepared.bump
        uniforms.flags = prepared.flags
        switch prepared.family {
        case .turf(let turf):
            uniforms.worldMapping = turf.worldMapping
            uniforms.worldPalette = turf.worldPalette
            uniforms.weights = turf.weights
            uniforms.scanRange = turf.scanRange
            uniforms.broad0 = turf.broad0; uniforms.broad1 = turf.broad1
            uniforms.mowing0 = turf.mowing0; uniforms.mowing1 = turf.mowing1
        case .sand(let sand):
            uniforms.bunkerColor0 = sand.color0; uniforms.bunkerColor1 = sand.color1
            uniforms.bunkerGrain0 = sand.grain0; uniforms.bunkerGrain1 = sand.grain1
            uniforms.bunkerMix = sand.mix
        }
        if forestShadowReady,
           let bounds = forestShadowBoundsOverride ?? binding.forestShadowBoundsNativeXY,
           bounds.count == 4 {
            uniforms.forestShadowBounds = SIMD4<Float>(
                Float(bounds[0]), Float(bounds[1]), Float(bounds[2]), Float(bounds[3]))
            uniforms.forestShadowInfo = SIMD4<Float>(1, forestShadowPacked != nil ? 1 : 0, 0, 0)
        }
        let constantsTransportRequested =
            chosenSurfaceShaderName == Native29FloorNumericTransportPolicy.constantsShaderIdentity ||
            chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.prelightConstantsShaderIdentity ||
            chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.litConstantsShaderIdentity ||
            chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.litConstantsNeutralNormalShaderIdentity
        let diagnosticConstantsWitnessRequested =
            chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.prelightConstantsShaderIdentity ||
            chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.litConstantsShaderIdentity ||
            chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.litConstantsNeutralNormalShaderIdentity
        var constantsPayload: Native29FloorPrelightConstantsPayload?
        if constantsTransportRequested {
            guard !forestShadowRequested,
                  !forestShadowReady,
                  uniforms.forestShadowBounds == .zero,
                  uniforms.forestShadowInfo == .zero else {
                throw RangeGrassMaterialRuntimeError.invalidBinding
            }
            if diagnosticConstantsWitnessRequested {
                guard case .turf = prepared.family else {
                    throw RangeGrassMaterialRuntimeError.invalidBinding
                }
            }
            do { constantsPayload = try numericPayload(from: uniforms) }
            catch { throw RangeGrassMaterialRuntimeError.invalidBinding }
        }
        let surface: CustomMaterial.SurfaceShader
        if let payload = constantsPayload {
            surface = constantsSurface(named: chosenSurfaceShaderName, library: library, payload: payload)
        } else {
            surface = CustomMaterial.SurfaceShader(named: chosenSurfaceShaderName, in: library)
        }
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        // Turf transports the active FineRelief height through the normal slot.
        // Bunker consumes NormalGL there and uses the otherwise-unused
        // emissive texture slot for the source Displacement scalar. The
        // surface shader writes emissive zero after the height derivative is
        // evaluated, so this does not add a lighting-independent glow.
        material.baseColor = .init(tint: .white, texture: .init(baseColor))
        material.normal = .init(texture: .init(familyKind > 0 ? (normal ?? height) : height))
        if familyKind > 0 {
            material.emissiveColor = .init(color: .white, texture: .init(height))
        }
        material.roughness = .init(texture: .init(roughness))
        material.ambientOcclusion = .init(texture: .init(ambientOcclusion))
#if DEBUG && targetEnvironment(simulator)
        if chosenSurfaceShaderName == Native29FloorPrelightWitnessPolicy.worldPaletteLegacyShaderIdentity {
            guard !forestShadowRequested,
                  case .turf(let turf) = prepared.family else {
                throw RangeGrassMaterialRuntimeError.invalidBinding
            }
            // The legacy-palette witness deliberately uses the documented
            // generic CustomMaterial value lane. Do not register the typed
            // RangeLiveFloorSurfaceUniforms block for this branch.
            material.custom.value = SIMD4<Float>(
                turf.worldPalette.x, turf.worldPalette.y, turf.worldPalette.z, turf.worldPalette.w)
            return material
        }
        if diagnosticConstantsWitnessRequested, let constantsPayload {
            // Function constants are immutable shader-variant data. The
            // bounded generic lane carries only the CPU-computed integrity
            // token for the Metal-side transport check; it is not a readback
            // of opaque MTLFunctionConstantValues.
            material.custom.value = constantsPayload.token
            return material
        }
#endif
        if constantsPayload != nil {
            // The production constants shader intentionally does not consume
            // the diagnostic token lane. It is an immutable material variant
            // and returns before typed mutable-uniform registration.
            return material
        }
        material.withMutableUniforms(ofType: RangeLiveFloorSurfaceUniforms.self, stage: .surfaceShader) { params, resources in
            params = uniforms
            if forestShadowReady {
                if let forestShadowPacked {
                    resources[textureResource: \RangeLiveFloorSurfaceUniforms.forestShadowFieldTexture] = forestShadowPacked
                } else if let forestShadowField, let forestShadowMask {
                    resources[textureResource: \RangeLiveFloorSurfaceUniforms.forestShadowFieldTexture] = forestShadowField
                    resources[textureResource: \RangeLiveFloorSurfaceUniforms.forestShadowMaskTexture] = forestShadowMask
                }
            }
        }
        return material
    }

    /// Dedicated source-correct Grass_Tee constructor. It intentionally uses
    /// the established live-floor shader ABI but does not manufacture a
    /// RangeBakedLiveFloorMaterialBinding or consume the inactive NormalGL
    /// image. The caller must perform the complete source/frame/resource
    /// admission first; an absent MapRange enum remains a hard failure.
    @available(iOS 18.0, *)
    @MainActor
    static func makeGrassTeeLive3DMaterial(
        from base: PhysicallyBasedMaterial,
        baseColor: TextureResource,
        height: TextureResource,
        roughness: TextureResource,
        ambientOcclusion: TextureResource,
        teeJoinSemantics: RangeGrassTeeJoinSemantics,
        hasOpacityTexture: Bool = false
    ) throws -> CustomMaterial {
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let semantics = teeJoinSemantics.interpolation.metalCode,
              teeJoinSemantics.steps.isFinite,
              teeJoinSemantics.interpolation != .stepped || teeJoinSemantics.steps > 0 else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let program = RangeGrassTeeLiveAuthority.sourceProgram
        let rotation = program.objectMappingRotationRadians
        let c = cos(rotation)
        let s = sin(rotation)
        var uniforms = RangeLiveFloorSurfaceUniforms()
        uniforms.sourceZAndKind = SIMD4<Float>(0, 0, 3, 0)
        uniforms.mapping = SIMD4<Float>(program.objectMappingScale.x,
                                        program.objectMappingScale.y, c, s)
        uniforms.worldMapping = SIMD4<Float>(1, 1, c, s)
        uniforms.noise = SIMD4<Float>(program.broadNoiseScale,
                                      program.broadNoiseDetail,
                                      program.broadNoiseRoughness,
                                      program.broadNoiseLacunarity)
        uniforms.wave = SIMD4<Float>(program.mowingWaveScale,
                                     program.mowingWaveDistortion, 1, 1)
        uniforms.scanRange = SIMD4<Float>(program.scanFromRange.x,
                                          program.scanFromRange.y,
                                          program.scanToRange.x,
                                          program.scanToRange.y)
        uniforms.roughnessRange = SIMD4<Float>(program.roughnessFromRange.x,
                                               program.roughnessFromRange.y,
                                               program.roughnessToRange.x,
                                               program.roughnessToRange.y)
        uniforms.heightRange = SIMD4<Float>(program.heightFromRange.x,
                                            program.heightFromRange.y,
                                            program.heightToRange.x,
                                            program.heightToRange.y)
        uniforms.bump = SIMD4<Float>(program.bump.x, program.bump.y, program.bump.z, 0)
        uniforms.weights = SIMD4<Float>(program.mowingMixFactor,
                                        program.ambientOcclusionMixFactor,
                                        program.fineScanScale, 1)
        uniforms.flags = SIMD4<Float>(1, 1, 1, hasOpacityTexture ? 1 : 0)
        uniforms.broad0 = SIMD4<Float>(program.broadTone0Position,
                                       program.broadTone0.y, program.broadTone0.z,
                                       program.broadTone0.w)
        uniforms.broad1 = SIMD4<Float>(program.broadTone1Position,
                                       program.broadTone1.y, program.broadTone1.z,
                                       program.broadTone1.w)
        uniforms.mowing0 = SIMD4<Float>(program.mowingTone0Position,
                                        program.mowingTone0.y, program.mowingTone0.z,
                                        program.mowingTone0.w)
        uniforms.mowing1 = SIMD4<Float>(program.mowingTone1Position,
                                        program.mowingTone1.y, program.mowingTone1.z,
                                        program.mowingTone1.w)
        uniforms.teeJoinRange = SIMD4<Float>(program.teeJoinFromRange.x,
                                             program.teeJoinFromRange.y,
                                             program.teeJoinToRange.x,
                                             program.teeJoinToRange.y)
        uniforms.teeJoinSemantics = SIMD4<Float>(semantics, teeJoinSemantics.clamp ? 1 : 0,
                                                 Float(teeJoinSemantics.steps), 0)
        uniforms.teeColor0 = program.teeJoinColor0
        uniforms.teeColor1 = program.teeJoinColor1
        guard uniforms.forestShadowBounds == .zero,
              uniforms.forestShadowInfo == .zero else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let payload: Native29FloorPrelightConstantsPayload
        do {
            payload = try numericPayload(from: uniforms)
        } catch {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = constantsSurface(
            named: Native29FloorNumericTransportPolicy.constantsShaderIdentity,
            library: library,
            payload: payload)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        material.baseColor = .init(tint: .white, texture: .init(baseColor))
        // FineRelief's active Displacement image is transported through the
        // standard normal slot. NormalGL is deliberately not sampled.
        material.normal = .init(texture: .init(height))
        material.roughness = .init(texture: .init(roughness))
        material.ambientOcclusion = .init(texture: .init(ambientOcclusion))
        return material
    }
}


/// ABI for the source-qualified tree leaf color closure. sourceRandom is
/// deliberately a material-instance input: the loader refuses this shader
/// when the manifest does not carry a source-qualified value.
struct RangeTreeLeafSurfaceUniforms {
    var hsv: SIMD4<Float> = SIMD4<Float>(0.45, 1.02, 1.10, 0)
    var noise: SIMD4<Float> = SIMD4<Float>(1.1200001239776611, 2, 0.5, 2)
    var darken: SIMD4<Float> = SIMD4<Float>(0.05, 0.15, 0, 1)
    var colorRamp: SIMD4<Float> = SIMD4<Float>(0.3349999785, 0.7949999571, 0, 0.7237898707)
    var multiplyColor: SIMD4<Float> = SIMD4<Float>(0.05020831, 0.19359882, 0.02915691, 1)
    var blendColor: SIMD4<Float> = SIMD4<Float>(0.69481933, 0.99485624, 0.06572599, 1)
    var uvTransform: SIMD4<Float> = SIMD4<Float>(0, 1, 1, 0)
    var uvTransform2: SIMD4<Float> = SIMD4<Float>(0, 0, 1, 0)
    var mapFlags: SIMD4<Float> = .zero
    var emissionFlags: SIMD4<Float> = .zero
}

/// ABI for the source-qualified wood Generated/POINT closure.  All three
/// wood materials share their map handles; only these compact grade values
/// differ.  Bounds are per imported model resource, because Blender's
/// Generated coordinate is object-local rather than material-global.
struct RangeWoodSurfaceUniforms {
    var mapping: SIMD4<Float> = SIMD4<Float>(3.2, 1.25, 0, 0) // scaleXY, AO factor, reserved
    var warm: SIMD4<Float> = SIMD4<Float>(0.3, 0.5, 0.31, 0.16) // factor, RGB
    var hsv: SIMD4<Float> = SIMD4<Float>(0.5, 0.52, 0.8, 0) // hue, saturation, value
    var grade: SIMD4<Float> = SIMD4<Float>(0.48, 0.16, 0.055, 0.015) // factor, RGB
    var generatedMinimum: SIMD4<Float> = .zero
    var generatedMaximum: SIMD4<Float> = .zero
    var flags: SIMD4<Float> = SIMD4<Float>(0.28, 1, 1, 2911) // normal strength, reserved, reserved, marker
}

/// ABI for ordinary Source image sockets whose Blender Vector input is
/// unconnected and therefore uses object-local Generated coordinates. This is
/// deliberately separate from the wood grade: the bag/club materials keep
/// their authored image/scalar PBR response without inheriting a wood recipe.
struct RangeSourceGeneratedPBRUniforms {
    var generatedMinimum: SIMD4<Float> = .zero
    var generatedMaximum: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0)
    var flags: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 2922)
}

/// ABI for the shared source rock image consumer. The RGB/roughness/normal
/// handles remain ordinary PBR resources; this compact closure applies the
/// captured HSV grade without selecting a reachable but inactive source map.
struct RangeRockSurfaceUniforms {
    var hsv: SIMD4<Float> = SIMD4<Float>(0, 1, 1, 0) // hue shift, saturation, value, reserved
    var wet: SIMD4<Float> = SIMD4<Float>(1, 0, 1, 1) // source Native-Z min/max and grade endpoints
    var bump: SIMD4<Float> = SIMD4<Float>(0.22, 0.1, 0.35, 0) // connected source distance, filter width, strength
    var contact: SIMD4<Float> = SIMD4<Float>(0.65, 1.08, 0.72, 1.0) // Weathered AO distance, gamma, map-range endpoints
    var flags: SIMD4<Float> = SIMD4<Float>(1, 1, 0, 2912) // normal strength, AO, reserved, marker
}

/// ABI for Coast_Seabed_Rock. The source has constant base/roughness and an
/// unlinked 3-D FBM input feeding Bump; retain those parameters as a typed
/// recipe rather than routing the material through an unrelated PBR fallback.
struct RangeSeabedSurfaceUniforms {
    var baseColor: SIMD4<Float> = SIMD4<Float>(0.014, 0.038, 0.046, 1)
    var noise: SIMD4<Float> = SIMD4<Float>(0.18, 4, 0.5, 2)
    var bump: SIMD4<Float> = SIMD4<Float>(0.26, 0.1, 0.34, 0)
    var flags: SIMD4<Float> = SIMD4<Float>(0.91, 0, 0, 2916)
    var generatedMinimum: SIMD4<Float> = .zero
    var generatedMaximum: SIMD4<Float> = .zero
}

struct RangeSurfSurfaceUniforms {
    var baseColor: SIMD4<Float> = SIMD4<Float>(0.8, 0.86, 0.82, 1)
    var noise: SIMD4<Float> = SIMD4<Float>(0.34, 2.6, 0.72, 2)
    var ramp: SIMD4<Float> = SIMD4<Float>(0.36, 0.58, 0, 0.48)
    var flags: SIMD4<Float> = SIMD4<Float>(0.6, 1, 0, 2917)
}

/// ABI for the source Coast_ResolvedSwell_Water closure. UV1.x carries the
/// authored POINT coast_depth value and UV0 is a frame-only Object XY chart.
/// The source transmission lobe remains an explicit bounded PBR residual;
/// RealityKit's current surface setter path has no transmission setter.
struct RangeWaterSurfaceUniforms {
    var depth0: SIMD4<Float> = SIMD4<Float>(0.025, 0.16, 0.135, 0)
    var depth1: SIMD4<Float> = SIMD4<Float>(0.009, 0.067, 0.086, 0.3)
    var depth2: SIMD4<Float> = SIMD4<Float>(0.004, 0.027, 0.047, 1)
    var noise: SIMD4<Float> = SIMD4<Float>(1.6, 3, 0.65, 2)
    var bump: SIMD4<Float> = SIMD4<Float>(0.085, 0.1, 0.38, 0.35)
    var surface: SIMD4<Float> = SIMD4<Float>(0.16, 1.333, 0.28, 1)
}

/// DEBUG Water2 association probe ABI.  It intentionally carries one typed
/// float4, matching the stitchable shader's source/diagnostic contract.
struct RangeWaterUVProbeUniforms {
    var control: SIMD4<Float> = .zero // mode, reference flag, value, reserved
}

/// ABI for nested source foliage groups.  Image Texture Color is the
/// authoritative source endpoint for the current foliage families; the
/// `opacity` channel lane remains explicit so a future Alpha endpoint cannot
/// be silently read as red.  The source translucent branch is represented by
/// the bounded normal-derived rim used by the accepted grass surface path.
struct RangeFoliageSurfaceUniforms {
    var grade: SIMD4<Float> = SIMD4<Float>(0, 1, 1, 0) // hue, saturation, value, translucent mix
    var opacity: SIMD4<Float> = SIMD4<Float>(0, 1, 0, 0) // channel, scalar, threshold, sRGB decode
    var flags: SIMD4<Float> = SIMD4<Float>(1, 1, 0, 2918) // normal, roughness, emission, marker
    var variant: SIMD4<Float> = .zero // family branch, random gain/bias or backface grade/target
}

/// ABI for the small source roof Noise/Bump closure.  Generated is the
/// object-local Native frame reconstructed from the imported Q model frame;
/// bounds are immutable per model resource and must not be replaced by a
/// family-wide or camera-wide normalisation.
struct RangeRoofSurfaceUniforms {
    var baseColor: SIMD4<Float> = SIMD4<Float>(0.2, 0.2, 0.2, 1)
    var generatedMin: SIMD4<Float> = .zero
    var generatedMax: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0)
    var noise: SIMD4<Float> = SIMD4<Float>(1, 2, 0.5, 2)
    var bump: SIMD4<Float> = SIMD4<Float>(0.12, 0.005, 0.12, 0)
    var flags: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 2919)
}

/// ABI for an associated linear fixed-fan radiance card. Radiance is bound to
/// the material base-color slot, while the separate custom texture is an
/// opaque nearest-read numeric metadata table. This keeps profile/mip work on
/// radiance from ever filtering basis/rect floats.
struct RangeFixedFanSurfaceUniforms {
    var atlasRect: SIMD4<Float> = SIMD4<Float>(0, 0, 1, 1)
    var decode: SIMD4<Float> = SIMD4<Float>(1, 1e-5, 0, 0)
    var canonicalRight: SIMD4<Float> = SIMD4<Float>(1, 0, 0, 0)
    var canonicalUp: SIMD4<Float> = SIMD4<Float>(0, 1, 0, 0)
    var canonicalNormal: SIMD4<Float> = SIMD4<Float>(0, 0, 1, 0)
    var physicalSize: SIMD4<Float> = SIMD4<Float>(1, 1, 0, 0)
    var pivotCenter: SIMD4<Float> = .zero
    // x/y are the primary/secondary card IDs. z enables per-fragment
    // selection; w is the complementary screen-pixel threshold.
    var selection: SIMD4<Float> = SIMD4<Float>(-1, -1, 0, 0.5)
    var metadata: SIMD4<Float> = .zero // row (level 0), texels/card, size scale, enabled
    // Regular grid descriptor: x=azimuth count, y=elevation count,
    // z=light-bucket count, w=view count.  The three following vectors carry
    // the bounded row lookup; the shader never scans the full view set.
    var grid: SIMD4<Float> = .zero
    var gridElevations: SIMD4<Float> = .zero
    var gridRowOffsets: SIMD4<Float> = .zero
    var gridRowCounts: SIMD4<Float> = .zero
    var gridRowAzimuths: SIMD4<Float> = .zero
    var gridElevationsHi: SIMD4<Float> = .zero
    var gridRowOffsetsHi: SIMD4<Float> = .zero
    var gridRowCountsHi: SIMD4<Float> = .zero
    var gridRowAzimuthsHi: SIMD4<Float> = .zero
    // x=light-bucket index, y=enabled, z=absolute-instance-yaw mode
    // (zero is the relative-authored-sun compatibility mode), w=the maximum
    // top-ring-to-pole angular approximation in degrees (zero means no pole
    // approximation is published).
    var gridSelection: SIMD4<Float> = .zero
    // x=adjacent-light interpolation enabled, y=equation ABI version,
    // z=reserved, w=marker. The shader derives lower/upper/weight from the
    // recovered owner yaw; this vector makes the behavior explicit in the
    // typed material ABI instead of silently blending a diagnostic shelf.
    var gridLightInterpolation: SIMD4<Float> = SIMD4<Float>(0, 1, 0, 0)
    // x=sourceRandom midpoint bucket, y=endpoint shelf enabled, z=the
    // high-shelf V offset/scale, w=ABI marker.  The endpoint shelves are
    // packed into one associated RGBA atlas because CustomMaterial exposes
    // the metadata table as its separate custom texture.
    var sourceRandomEndpoint: SIMD4<Float> = SIMD4<Float>(0.5, 0, 0.5, 0)
    var boundsCenter: SIMD4<Float> = .zero // source prototype-local RK bounds center
    // Physical combined-atlas dimensions used by the v3 metadata byte-pair
    // edge decoder. Kept in the uniform ABI so normalized metadata never
    // depends on half precision edge values.
    var atlasDimensions: SIMD4<Float> = .zero
    // x = shared physical shelf enabled, y/z = physical width/height, w = ABI marker.
    var sharedPhysicalShelf: SIMD4<Float> = .zero
}

@MainActor
extension RangeGrassMaterialRuntime {
    /// Marker carried in the uniform ABI so a variant pass can target only
    /// materials constructed by the typed tree-leaf recipe.
    static let liveTreeLeafUniformMarker: Float = 2901

    static let liveWoodUniformMarker: Float = 2911

    static let liveRockUniformMarker: Float = 2912

    /// WeatheredPaleRock retains the source ordered contact branch. Its
    /// Ambient Occlusion node has no portable texture payload, so the shader
    /// uses the bounded geometry-normal derivative approximation described in
    /// the manifest contract rather than silently dropping the branch.
    static let liveWeatheredRockUniformMarker: Float = 2915

    static let liveSeabedUniformMarker: Float = 2916

    static let liveSurfUniformMarker: Float = 2917

    /// ConnectedRock uses the original Geometry.Position image/vector chain
    /// in the surface shader. Its normal slot is a typed scalar height image,
    /// not a pre-baked tangent normal.
    static let liveConnectedRockUniformMarker: Float = 2914

    static let liveWaterUniformMarker: Float = 2913

    static let liveFoliageUniformMarker: Float = 2918

    static let liveRoofUniformMarker: Float = 2919

    static let fixedFanUniformMarker: Float = 2920

    static let sourceGeneratedPBRUniformMarker: Float = 2922

    /// Builds the consumed fixed-fan card material. The card geometry and
    /// atlas rect are selected by the hash-bound prototype/LOD contract; the
    /// original source mesh remains the hero resource at larger projected
    /// footprints. This path is intentionally available only on the modern
    /// CustomMaterial ABI; Mac/iOS shader execution remains a separate gate.
    @available(iOS 26.0, *)
    static func makeFixedFanMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        radiance: TextureResource,
        metadata: TextureResource,
        atlasRect: SIMD4<Float>,
        decodeScale: Float,
        canonicalRight: SIMD3<Float> = SIMD3<Float>(1, 0, 0),
        canonicalUp: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        canonicalNormal: SIMD3<Float> = SIMD3<Float>(0, 0, 1),
        physicalSize: SIMD4<Float> = SIMD4<Float>(1, 1, 0, 0),
        pivotCenter: SIMD3<Float> = .zero,
        selectedCardID: Float = -1,
        secondaryCardID: Float = -1,
        selectionThreshold: Float = 0.5,
        metadataRow: Float = 0,
        metadataTexelsPerCard: Float = 0,
        metadataScale: Float = 1,
        metadataEnabled: Bool = false,
        gridAzimuthCount: Float = 0,
        gridElevationCount: Float = 0,
        gridLightBucketCount: Float = 0,
        gridViewCount: Float = 0,
        gridElevations: SIMD4<Float> = .zero,
        gridRowOffsets: SIMD4<Float> = .zero,
        gridRowCounts: SIMD4<Float> = .zero,
        gridRowAzimuths: SIMD4<Float> = .zero,
        gridElevationsHi: SIMD4<Float> = .zero,
        gridRowOffsetsHi: SIMD4<Float> = .zero,
        gridRowCountsHi: SIMD4<Float> = .zero,
        gridRowAzimuthsHi: SIMD4<Float> = .zero,
        gridLightBucketIndex: Float = 0,
        gridLightBucketMode: Float = 0,
        poleCoverageMaxAngularErrorDegrees: Float = 0,
        gridEnabled: Bool = false,
        sourceRandom: Float = 0.5,
        sourceRandomEndpointEnabled: Bool = false,
        endpointShelfScale: Float = 0.5,
        sharedPhysicalShelfEnabled: Bool = false,
        sharedPhysicalShelfDimensions: SIMD2<Float> = .zero,
        boundsCenter: SIMD3<Float> = .zero,
        atlasDimensions: SIMD2<Float> = .zero
    ) throws -> CustomMaterial {
        guard atlasRect.x >= 0, atlasRect.y >= 0, atlasRect.z > atlasRect.x,
              atlasRect.w > atlasRect.y, atlasRect.z <= 1, atlasRect.w <= 1,
              decodeScale.isFinite, decodeScale > 0,
              canonicalRight.x.isFinite && canonicalRight.y.isFinite && canonicalRight.z.isFinite,
              canonicalUp.x.isFinite && canonicalUp.y.isFinite && canonicalUp.z.isFinite,
              canonicalNormal.x.isFinite && canonicalNormal.y.isFinite && canonicalNormal.z.isFinite,
              physicalSize.x.isFinite && physicalSize.y.isFinite && physicalSize.z.isFinite && physicalSize.w.isFinite,
              physicalSize.x > 0, physicalSize.y > 0,
              pivotCenter.x.isFinite, pivotCenter.y.isFinite, pivotCenter.z.isFinite,
              selectedCardID.isFinite,
              secondaryCardID.isFinite,
              selectionThreshold.isFinite, selectionThreshold >= 0, selectionThreshold <= 1,
              metadataRow.isFinite, metadataRow >= 0, abs(metadataRow.rounded() - metadataRow) <= 1e-6,
              metadataTexelsPerCard.isFinite, metadataTexelsPerCard >= 0,
              metadataScale.isFinite, metadataScale > 0,
              gridAzimuthCount.isFinite, gridAzimuthCount >= 0,
              gridElevationCount.isFinite, gridElevationCount >= 0, gridElevationCount <= 8,
              gridLightBucketCount.isFinite, gridLightBucketCount >= 0,
              gridViewCount.isFinite, gridViewCount >= 0,
              sourceRandom.isFinite, sourceRandom >= 0, sourceRandom <= 1,
              endpointShelfScale.isFinite, endpointShelfScale > 0, endpointShelfScale <= 1,
              atlasDimensions.x.isFinite, atlasDimensions.y.isFinite,
              sharedPhysicalShelfDimensions.x.isFinite, sharedPhysicalShelfDimensions.y.isFinite,
              !metadataEnabled || metadataTexelsPerCard < 8 || (atlasDimensions.x > 0 && atlasDimensions.y > 0),
              !sharedPhysicalShelfEnabled || (sharedPhysicalShelfDimensions.x > 0 && sharedPhysicalShelfDimensions.y > 0),
              poleCoverageMaxAngularErrorDegrees.isFinite,
              poleCoverageMaxAngularErrorDegrees >= 0, poleCoverageMaxAngularErrorDegrees <= 180,
              !metadataEnabled || metadataTexelsPerCard >= 1 else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.missingDefaultLibrary
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeFixedFanSurface", in: library)
        var material: CustomMaterial
        do { material = try CustomMaterial(from: base, surfaceShader: surface) }
        catch { throw RangeGrassMaterialRuntimeError.shaderConstructionFailed }
        material.baseColor = .init(tint: .white, texture: .init(radiance))
        material.custom.texture = .init(CustomMaterial.Texture(metadata))
        material.faceCulling = .none
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        var uniforms = RangeFixedFanSurfaceUniforms()
        uniforms.atlasRect = atlasRect
        uniforms.decode = SIMD4<Float>(decodeScale, 1e-5, 0, Self.fixedFanUniformMarker)
        uniforms.canonicalRight = SIMD4<Float>(canonicalRight, 0)
        uniforms.canonicalUp = SIMD4<Float>(canonicalUp, 0)
        uniforms.canonicalNormal = SIMD4<Float>(canonicalNormal, 0)
        uniforms.physicalSize = physicalSize
        uniforms.pivotCenter = SIMD4<Float>(pivotCenter, 0)
        uniforms.selection = SIMD4<Float>(selectedCardID, secondaryCardID, selectedCardID >= 0 ? 1 : 0, selectionThreshold)
        uniforms.metadata = SIMD4<Float>(metadataRow, metadataTexelsPerCard, metadataScale, metadataEnabled ? 1 : 0)
        uniforms.grid = SIMD4<Float>(gridAzimuthCount, gridElevationCount, gridLightBucketCount, gridViewCount)
        uniforms.gridElevations = gridElevations
        uniforms.gridRowOffsets = gridRowOffsets
        uniforms.gridRowCounts = gridRowCounts
        uniforms.gridRowAzimuths = gridRowAzimuths
        uniforms.gridElevationsHi = gridElevationsHi
        uniforms.gridRowOffsetsHi = gridRowOffsetsHi
        uniforms.gridRowCountsHi = gridRowCountsHi
        uniforms.gridRowAzimuthsHi = gridRowAzimuthsHi
        guard gridLightBucketMode.isFinite, (gridLightBucketMode == 0 || gridLightBucketMode == 1) else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        uniforms.gridSelection = SIMD4<Float>(gridLightBucketIndex, gridEnabled ? 1 : 0, gridLightBucketMode, poleCoverageMaxAngularErrorDegrees)
        uniforms.gridLightInterpolation = SIMD4<Float>(
            gridEnabled && gridLightBucketCount > 1 ? 1 : 0,
            gridEnabled && gridLightBucketCount > 1 ? 1 : 0,
            0,
            2931)
        uniforms.sourceRandomEndpoint = SIMD4<Float>(sourceRandom, sourceRandomEndpointEnabled ? 1 : 0, endpointShelfScale, 2930)
        uniforms.boundsCenter = SIMD4<Float>(boundsCenter, 0)
        uniforms.atlasDimensions = SIMD4<Float>(atlasDimensions.x, atlasDimensions.y, 0, 0)
        uniforms.sharedPhysicalShelf = SIMD4<Float>(sharedPhysicalShelfEnabled ? 1 : 0,
                                                     sharedPhysicalShelfDimensions.x,
                                                     sharedPhysicalShelfDimensions.y,
                                                     2932)
        material.withMutableUniforms(ofType: RangeFixedFanSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }

    /// Constructs the source Wood_BayStand/Trim/Walnut Generated closure.
    /// The base material retains the shared PBR TextureResource handles; the
    /// surface owns only the source grade and object-local Generated frame.
    @available(iOS 26.0, *)
    static func makeLiveWoodMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        generatedBoundsNative: [Double],
        mappingScale: SIMD2<Float>,
        normalStrength: Float,
        warmFactor: Float,
        warmColor: SIMD3<Float>,
        hue: Float,
        saturation: Float,
        value: Float,
        aoFactor: Float,
        gradeFactor: Float,
        gradeColor: SIMD3<Float>
    ) throws -> CustomMaterial {
        guard generatedBoundsNative.count == 6,
              generatedBoundsNative.allSatisfy(\.isFinite),
              generatedBoundsNative[0] < generatedBoundsNative[3],
              generatedBoundsNative[1] < generatedBoundsNative[4],
              generatedBoundsNative[2] < generatedBoundsNative[5],
              mappingScale.x.isFinite, mappingScale.y.isFinite,
              mappingScale.x > 0, mappingScale.y > 0,
              [normalStrength, warmFactor, hue, saturation, value, aoFactor, gradeFactor].allSatisfy(\.isFinite),
              (0...1).contains(normalStrength),
              (0...1).contains(warmFactor), (0...1).contains(aoFactor),
              (0...1).contains(gradeFactor) else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.missingDefaultLibrary
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeWoodSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        var uniforms = RangeWoodSurfaceUniforms()
        uniforms.mapping = SIMD4<Float>(mappingScale.x, mappingScale.y, aoFactor, 0)
        uniforms.warm = SIMD4<Float>(warmFactor, warmColor.x, warmColor.y, warmColor.z)
        uniforms.hsv = SIMD4<Float>(hue, saturation, value, 0)
        uniforms.grade = SIMD4<Float>(gradeFactor, gradeColor.x, gradeColor.y, gradeColor.z)
        uniforms.generatedMinimum = SIMD4<Float>(Float(generatedBoundsNative[0]), Float(generatedBoundsNative[1]), Float(generatedBoundsNative[2]), 0)
        uniforms.generatedMaximum = SIMD4<Float>(Float(generatedBoundsNative[3]), Float(generatedBoundsNative[4]), Float(generatedBoundsNative[5]), 0)
        uniforms.flags.x = normalStrength
        uniforms.flags.w = Self.liveWoodUniformMarker
        material.withMutableUniforms(ofType: RangeWoodSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }

    /// Constructs the narrow source-generated PBR image consumer used by the
    /// authenticated ActiveBay bag closure. The base image remains the
    /// manifest-bound PBR resource; only its coordinate frame is reconstructed
    /// from the imported model-resource Native bounds.
    @available(iOS 26.0, *)
    static func makeLiveSourceGeneratedPBRMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        generatedBoundsNative: [Double],
        metallic: Float,
        roughness: Float
    ) throws -> CustomMaterial {
        guard generatedBoundsNative.count == 6,
              generatedBoundsNative.allSatisfy(\.isFinite),
              generatedBoundsNative[0] < generatedBoundsNative[3],
              generatedBoundsNative[1] < generatedBoundsNative[4],
              generatedBoundsNative[2] < generatedBoundsNative[5],
              metallic.isFinite, roughness.isFinite,
              (0...1).contains(metallic), (0...1).contains(roughness),
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeSourceGeneratedPBRSurface", in: library)
        var material: CustomMaterial
        do { material = try CustomMaterial(from: base, surfaceShader: surface) }
        catch { throw RangeGrassMaterialRuntimeError.shaderConstructionFailed }
        var uniforms = RangeSourceGeneratedPBRUniforms()
        uniforms.generatedMinimum = SIMD4<Float>(Float(generatedBoundsNative[0]), Float(generatedBoundsNative[1]), Float(generatedBoundsNative[2]), 0)
        uniforms.generatedMaximum = SIMD4<Float>(Float(generatedBoundsNative[3]), Float(generatedBoundsNative[4]), Float(generatedBoundsNative[5]), 0)
        uniforms.flags = SIMD4<Float>(metallic, roughness, 0, Self.sourceGeneratedPBRUniformMarker)
        material.withMutableUniforms(ofType: RangeSourceGeneratedPBRUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }

    /// Constructs the source image-role rock consumer. Procedural wet-toe and
    /// per-family noise remain explicit manifest residuals; this path still
    /// consumes the verified diffuse/roughness/normal role resources and the
    /// captured HSV source grade on every owner.
    @available(iOS 26.0, *)
    static func makeLiveRockMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        hueShift: Float,
        saturation: Float,
        value: Float,
        normalStrength: Float,
        neutralMix: Float,
        wetMinZ: Float,
        wetMaxZ: Float,
        wetToMin: Float,
        wetToMax: Float,
        sourceObjectPositionClosure: Bool = false,
        sourceBumpDistance: Float = 0.22,
        sourceBumpFilterWidth: Float = 0.1,
        sourceBumpStrength: Float = 0.35,
        sourceContactClosure: Bool = false,
        sourceContactDistance: Float = 0.65,
        sourceContactGamma: Float = 1.08,
        sourceContactToMin: Float = 0.72,
        sourceContactToMax: Float = 1.0
    ) throws -> CustomMaterial {
        guard hueShift.isFinite, saturation.isFinite, value.isFinite,
              normalStrength.isFinite, neutralMix.isFinite,
              wetMinZ.isFinite, wetMaxZ.isFinite, wetToMin.isFinite, wetToMax.isFinite,
              sourceBumpDistance.isFinite, sourceBumpFilterWidth.isFinite, sourceBumpStrength.isFinite,
              sourceContactDistance.isFinite, sourceContactGamma.isFinite,
              sourceContactToMin.isFinite, sourceContactToMax.isFinite,
              saturation >= 0, value >= 0,
              normalStrength >= 0, normalStrength <= 8, (0...1).contains(neutralMix),
              sourceBumpDistance > 0, sourceBumpFilterWidth > 0, sourceBumpFilterWidth <= 1,
              sourceBumpStrength >= 0,
              (!sourceContactClosure || (sourceContactDistance > 0 && sourceContactGamma > 0 &&
                sourceContactToMin >= 0 && sourceContactToMax >= sourceContactToMin)),
              ((wetMinZ < wetMaxZ && wetToMin >= 0 && wetToMax >= 0) ||
               (wetMinZ > wetMaxZ && wetToMin == 1 && wetToMax == 1)),
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeRockSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        var uniforms = RangeRockSurfaceUniforms()
        uniforms.hsv = SIMD4<Float>(hueShift, saturation, value, 0)
        uniforms.wet = SIMD4<Float>(wetMinZ, wetMaxZ, wetToMin, wetToMax)
        uniforms.bump = SIMD4<Float>(sourceBumpDistance, sourceBumpFilterWidth, sourceBumpStrength, 0)
        uniforms.contact = SIMD4<Float>(sourceContactDistance, sourceContactGamma, sourceContactToMin, sourceContactToMax)
        let marker = sourceContactClosure ? Self.liveWeatheredRockUniformMarker :
            (sourceObjectPositionClosure ? Self.liveConnectedRockUniformMarker : Self.liveRockUniformMarker)
        uniforms.flags = SIMD4<Float>(normalStrength, neutralMix, 0, marker)
        material.withMutableUniforms(ofType: RangeRockSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }

    /// Constructs the source Coast_Seabed_Rock closure. Its Noise vector is
    /// unlinked in the captured graph, so Blender supplies implicit Generated
    /// coordinates; bounds are part of the immutable model/material contract.
    @available(iOS 26.0, *)
    static func makeLiveSeabedMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        baseColor: SIMD3<Float>,
        roughness: Float,
        noiseScale: Float,
        noiseDetail: Float,
        noiseRoughness: Float,
        noiseLacunarity: Float,
        bumpDistance: Float,
        bumpFilterWidth: Float,
        bumpStrength: Float,
        generatedBoundsNative: [Double]
    ) throws -> CustomMaterial {
        guard [baseColor.x, baseColor.y, baseColor.z, roughness, noiseScale, noiseDetail,
               noiseRoughness, noiseLacunarity, bumpDistance, bumpFilterWidth, bumpStrength]
            .allSatisfy({ $0.isFinite }),
              roughness >= 0, roughness <= 1, noiseScale >= 0, noiseDetail >= 0,
              noiseRoughness >= 0, noiseLacunarity > 0, bumpDistance >= 0,
              bumpFilterWidth > 0, bumpStrength >= 0,
              generatedBoundsNative.count == 6,
              generatedBoundsNative.allSatisfy(\.isFinite),
              generatedBoundsNative[0] < generatedBoundsNative[3],
              generatedBoundsNative[1] < generatedBoundsNative[4],
              generatedBoundsNative[2] < generatedBoundsNative[5],
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeSeabedSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        var uniforms = RangeSeabedSurfaceUniforms()
        uniforms.baseColor = SIMD4<Float>(baseColor.x, baseColor.y, baseColor.z, 1)
        uniforms.noise = SIMD4<Float>(noiseScale, noiseDetail, noiseRoughness, noiseLacunarity)
        uniforms.bump = SIMD4<Float>(bumpDistance, bumpFilterWidth, bumpStrength, 0)
        uniforms.flags = SIMD4<Float>(roughness, 0, 0, Self.liveSeabedUniformMarker)
        uniforms.generatedMinimum = SIMD4<Float>(Float(generatedBoundsNative[0]), Float(generatedBoundsNative[1]), Float(generatedBoundsNative[2]), 0)
        uniforms.generatedMaximum = SIMD4<Float>(Float(generatedBoundsNative[3]), Float(generatedBoundsNative[4]), Float(generatedBoundsNative[5]), 0)
        material.withMutableUniforms(ofType: RangeSeabedSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }

    /// Source Coast_BrokenSurf_Lace closure. The source `surf_mask`
    /// attribute is transported as UV1.y by the typed mesh contract; the
    /// loader therefore keeps this recipe explicit and fails closed when the
    /// mesh does not carry the declared attribute chart.
    @available(iOS 26.0, *)
    static func makeLiveSurfMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        baseColor: SIMD3<Float>,
        roughness: Float,
        noiseScale: Float,
        noiseDetail: Float,
        noiseRoughness: Float,
        noiseLacunarity: Float,
        distortion: Float,
        rampLow: Float,
        rampHigh: Float
    ) throws -> CustomMaterial {
        guard [baseColor.x, baseColor.y, baseColor.z, roughness, noiseScale, noiseDetail,
               noiseRoughness, noiseLacunarity, distortion, rampLow, rampHigh]
            .allSatisfy({ $0.isFinite }),
              roughness >= 0, roughness <= 1, noiseScale >= 0, noiseDetail >= 0,
              noiseRoughness >= 0, noiseLacunarity > 0, distortion >= 0,
              rampLow >= 0, rampHigh > rampLow,
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeSurfSurface", in: library)
        var material: CustomMaterial
        do { material = try CustomMaterial(from: base, surfaceShader: surface) }
        catch { throw RangeGrassMaterialRuntimeError.shaderConstructionFailed }
        var uniforms = RangeSurfSurfaceUniforms()
        uniforms.baseColor = SIMD4<Float>(baseColor.x, baseColor.y, baseColor.z, 1)
        uniforms.noise = SIMD4<Float>(noiseScale, noiseDetail, noiseRoughness, noiseLacunarity)
        uniforms.ramp = SIMD4<Float>(rampLow, rampHigh, 0, roughness)
        uniforms.flags = SIMD4<Float>(distortion, 1, 0, Self.liveSurfUniformMarker)
        material.withMutableUniforms(ofType: RangeSurfSurfaceUniforms.self, stage: .surfaceShader) { params, _ in params = uniforms }
        return material
    }

    /// Constructs the source water depth/noise closure. The imported model
    /// must carry UV1.x=coast_depth and a valid UV0 tangent chart; silently
    /// falling back to a flat grey PBR would hide a missing source attribute.
    @available(iOS 26.0, *)
    static func makeLiveWaterMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        depth0: SIMD3<Float>,
        depth1: SIMD3<Float>,
        depth2: SIMD3<Float>,
        noise: SIMD4<Float>,
        bump: SIMD3<Float>,
        distortion: Float,
        roughness: Float,
        ior: Float,
        transmission: Float,
        depthUVIndex: Int
    ) throws -> CustomMaterial {
        guard depthUVIndex == 1,
              [depth0.x, depth0.y, depth0.z, depth1.x, depth1.y, depth1.z,
               depth2.x, depth2.y, depth2.z, noise.x, noise.y, noise.z, noise.w,
               bump.x, bump.y, bump.z, distortion, roughness, ior, transmission]
                .allSatisfy({ $0.isFinite }),
              noise.x > 0, noise.y >= 0, noise.z >= 0, noise.w > 0,
              bump.x >= 0, bump.y > 0, bump.z >= 0,
              roughness >= 0, roughness <= 1, ior > 0,
              transmission >= 0, transmission <= 1,
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeWaterSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        var uniforms = RangeWaterSurfaceUniforms()
        uniforms.depth0 = SIMD4<Float>(depth0.x, depth0.y, depth0.z, 0)
        uniforms.depth1 = SIMD4<Float>(depth1.x, depth1.y, depth1.z, 0.3)
        uniforms.depth2 = SIMD4<Float>(depth2.x, depth2.y, depth2.z, 1)
        uniforms.noise = noise
        uniforms.bump = SIMD4<Float>(bump.x, bump.y, bump.z, distortion)
        uniforms.surface = SIMD4<Float>(roughness, ior, transmission, Self.liveWaterUniformMarker)
        material.withMutableUniforms(ofType: RangeWaterSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }

    /// Uses the same typed-uniform CustomMaterial.Program path as production
    /// Water, but selects the unlit diagnostic entry point and never changes a
    /// production manifest/material. A reference value is used only for a
    /// contemporaneous control patch.
    @available(iOS 26.0, *)
    static func makeWaterUVProbeMaterial(
        mode: Native29WaterUVProbeMode,
        uv0Minimum: Float? = nil,
        uv0Maximum: Float? = nil,
        referenceValue: Float? = nil,
        library suppliedLibrary: MTLLibrary? = nil
    ) async throws -> CustomMaterial {
        guard MemoryLayout<RangeWaterUVProbeUniforms>.size == 16,
              MemoryLayout<RangeWaterUVProbeUniforms>.stride == 16 else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.missingDefaultLibrary
        }
        var descriptor = CustomMaterial.Program.Descriptor()
        descriptor.lightingModel = .unlit
        let program = try await CustomMaterial.Program(
            surfaceShader: .init(named: "opsLaunchRangeWaterUVProbeSurface", in: library),
            descriptor: descriptor)
        var material = CustomMaterial(program: program)
        material.faceCulling = .none
        material.blending = .opaque
        var uniforms = RangeWaterUVProbeUniforms()
        if mode == .normalizedUV0X, referenceValue == nil {
            guard let uv0Minimum, let uv0Maximum,
                  uv0Minimum.isFinite, uv0Maximum.isFinite,
                  uv0Maximum > uv0Minimum else {
                throw RangeGrassMaterialRuntimeError.invalidBinding
            }
            let inverseRange = 1 / (uv0Maximum - uv0Minimum)
            guard inverseRange.isFinite, inverseRange > 0 else { throw RangeGrassMaterialRuntimeError.invalidBinding }
            uniforms.control = SIMD4<Float>(1, 0, uv0Minimum, inverseRange)
        } else if let referenceValue {
            guard referenceValue.isFinite, (0...1).contains(referenceValue) else {
                throw RangeGrassMaterialRuntimeError.invalidBinding
            }
            uniforms.control = SIMD4<Float>(mode == .uv1X ? 0 : 1, 1, referenceValue, 0)
        } else {
            uniforms.control = SIMD4<Float>(mode == .uv1X ? 0 : 1, 0, 0, 0)
        }
        material.withMutableUniforms(ofType: RangeWaterUVProbeUniforms.self, stage: .surfaceShader) { value, _ in
            value = uniforms
        }
        return material
    }

    /// Constructs the source nested foliage closure.  The standard PBR
    /// texture slots remain the source-role resources; this shader owns only
    /// the nested HSV/alpha/translucency semantics that ordinary PBR cannot
    /// express without dropping the group contract.
    @available(iOS 26.0, *)
    static func makeLiveFoliageMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        hueShift: Float,
        saturation: Float,
        value: Float,
        translucency: Float,
        opacityChannel: Float,
        opacityScale: Float,
        opacityThreshold: Float,
        opacityUsesSRGB: Bool,
        hasNormalTexture: Bool,
        hasRoughnessTexture: Bool,
        hasTranslucencyTexture: Bool,
        variant: SIMD4<Float> = .zero
    ) throws -> CustomMaterial {
        guard [hueShift, saturation, value, translucency, opacityChannel,
               opacityScale, opacityThreshold].allSatisfy({ $0.isFinite }),
              saturation >= 0, value >= 0, (0...1).contains(translucency),
              opacityChannel == 0 || opacityChannel == 1,
              opacityScale >= 0, opacityThreshold >= 0, opacityThreshold <= 1,
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeFoliageSurface", in: library)
        var material: CustomMaterial
        do { material = try CustomMaterial(from: base, surfaceShader: surface) }
        catch { throw RangeGrassMaterialRuntimeError.shaderConstructionFailed }
        var uniforms = RangeFoliageSurfaceUniforms()
        uniforms.grade = SIMD4<Float>(hueShift, saturation, value, translucency)
        uniforms.opacity = SIMD4<Float>(opacityChannel, opacityScale, opacityThreshold, opacityUsesSRGB ? 1 : 0)
        uniforms.flags = SIMD4<Float>(hasNormalTexture ? 1 : 0,
                                      hasRoughnessTexture ? 1 : 0,
                                      hasTranslucencyTexture ? 1 : 0,
                                      Self.liveFoliageUniformMarker)
        guard [variant.x, variant.y, variant.z, variant.w].allSatisfy(\.isFinite) else { throw RangeGrassMaterialRuntimeError.invalidBinding }
        uniforms.variant = variant
        material.withMutableUniforms(ofType: RangeFoliageSurfaceUniforms.self, stage: .surfaceShader) { params, _ in params = uniforms }
        return material
    }

    /// Constructs the source roof Generated Noise/Bump closure.  Roof color
    /// may be a standard base texture for the clubhouse material, while the
    /// five Pass24 shingle variants use the captured constant in `baseColor`.
    @available(iOS 26.0, *)
    static func makeLiveRoofMaterial(
        from base: PhysicallyBasedMaterial,
        materialID: String,
        baseColor: SIMD3<Float>,
        generatedBoundsNative: [Double],
        noiseScale: Float,
        noiseDetail: Float,
        noiseRoughness: Float,
        noiseLacunarity: Float,
        bumpDistance: Float,
        bumpFilterWidth: Float,
        bumpStrength: Float,
        hasBaseTexture: Bool,
        hasImportedFrame: Bool = false
    ) throws -> CustomMaterial {
        guard generatedBoundsNative.count == 6,
              generatedBoundsNative.allSatisfy(\.isFinite),
              baseColor.x.isFinite, baseColor.y.isFinite, baseColor.z.isFinite,
              noiseScale >= 0, noiseDetail >= 0, noiseRoughness >= 0,
              noiseLacunarity > 0, bumpDistance >= 0, bumpFilterWidth > 0,
              bumpStrength >= 0,
              let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeRoofSurface", in: library)
        var material: CustomMaterial
        do { material = try CustomMaterial(from: base, surfaceShader: surface) }
        catch { throw RangeGrassMaterialRuntimeError.shaderConstructionFailed }
        var uniforms = RangeRoofSurfaceUniforms()
        uniforms.baseColor = SIMD4<Float>(baseColor.x, baseColor.y, baseColor.z, 1)
        uniforms.generatedMin = SIMD4<Float>(Float(generatedBoundsNative[0]), Float(generatedBoundsNative[1]), Float(generatedBoundsNative[2]), 0)
        uniforms.generatedMax = SIMD4<Float>(Float(generatedBoundsNative[3]), Float(generatedBoundsNative[4]), Float(generatedBoundsNative[5]), 0)
        uniforms.noise = SIMD4<Float>(noiseScale, noiseDetail, noiseRoughness, noiseLacunarity)
        uniforms.bump = SIMD4<Float>(bumpDistance, bumpFilterWidth, bumpStrength, 0)
        // The six Pass24 resources currently have no imported UV0/TBN proof;
        // keep that fact in the ABI so the shader's neutral-normal fallback is
        // explicit rather than silently presenting a source-equivalent bump.
        uniforms.flags = SIMD4<Float>(hasBaseTexture ? 1 : 0, hasImportedFrame ? 1 : 0, 0, Self.liveRoofUniformMarker)
        material.withMutableUniforms(ofType: RangeRoofSurfaceUniforms.self, stage: .surfaceShader) { params, _ in params = uniforms }
        return material
    }

    /// Constructs the live source leaf closure only when a source-qualified
    /// random value is supplied. Missing identity data is a hard failure for
    /// this entry point; callers should retain the ordinary PBR material.
    @available(iOS 26.0, *)
    static func makeLiveLeafMaterial(
        from base: PhysicallyBasedMaterial,
        sourceRandom: Float,
        materialID: String,
        uvIndex: Int,
        uvScale: SIMD2<Float>,
        uvOffset: SIMD2<Float>,
        uvRotationRadians: Float,
        hasNormalTexture: Bool,
        hasRoughnessTexture: Bool,
        hasMetallicTexture: Bool,
        hasOpacityTexture: Bool,
        hasEmissiveTexture: Bool
    ) throws -> CustomMaterial {
        guard sourceRandom.isFinite, sourceRandom >= 0, sourceRandom <= 1,
              uvIndex == 0,
              uvScale.x.isFinite, uvScale.y.isFinite,
              uvOffset.x.isFinite, uvOffset.y.isFinite,
              uvRotationRadians.isFinite,
              abs(uvScale.x - 1) <= 1e-6, abs(uvScale.y - 1) <= 1e-6,
              abs(uvOffset.x) <= 1e-6, abs(uvOffset.y) <= 1e-6,
              abs(uvRotationRadians) <= 1e-6 else {
            throw RangeGrassMaterialRuntimeError.invalidBinding
        }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = device.makeDefaultLibrary() else {
            throw RangeGrassMaterialRuntimeError.missingDefaultLibrary
        }
        let surface = CustomMaterial.SurfaceShader(named: "opsLaunchRangeTreeLeafSurface", in: library)
        var material: CustomMaterial
        do {
            material = try CustomMaterial(from: base, surfaceShader: surface)
        } catch {
            throw RangeGrassMaterialRuntimeError.shaderConstructionFailed
        }
        var uniforms = RangeTreeLeafSurfaceUniforms()
        uniforms.hsv.w = sourceRandom
        uniforms.uvTransform = SIMD4<Float>(
            Float(uvIndex), uvScale.x, uvScale.y, 0
        )
        uniforms.uvTransform2 = SIMD4<Float>(
            uvOffset.x, uvOffset.y,
            cos(uvRotationRadians), sin(uvRotationRadians)
        )
        uniforms.mapFlags = SIMD4<Float>(
            hasNormalTexture ? 1 : 0,
            hasRoughnessTexture ? 1 : 0,
            hasMetallicTexture ? 1 : 0,
            hasOpacityTexture ? 1 : 0
        )
        uniforms.emissionFlags = SIMD4<Float>(hasEmissiveTexture ? 1 : 0, 0, 0, Self.liveTreeLeafUniformMarker)
        material.withMutableUniforms(ofType: RangeTreeLeafSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
            params = uniforms
        }
        return material
    }
}

