// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// Errors raised while admitting the source-derived Native29 3-D grass field.
/// A field is a data resource, not a Blender/runtime distribution recipe.
public enum RangeGrassFieldError: Error, Equatable, Sendable {
    case truncated
    case invalidMagic
    case unsupportedVersion(UInt32)
    case invalidHeader
    case invalidPayload
    case sourceHashMismatch
    case kernelHashMismatch
    case descriptorMismatch
    case outsideDomain
}

/// The manifest-side descriptor for a `.p29nf` scalar field. Vector values use
/// the keyed Vector3D wire shape shared by the rest of the Swift manifest.
public struct RangeBakedScalarFieldDescriptor: Codable, Equatable, Sendable {
    public let sourceHash: String
    public let kernelHash: String
    public let minimumRK: Vector3D
    public let maximumRK: Vector3D
    public let dimensions: [Int]
    public let spacingRK: Vector3D
    public let halo: [Int]
    public let encoding: String
    public let crossSliceMip: Bool
    public let materials: [String]
    public let runtimeSampling: String

    public init(sourceHash: String, kernelHash: String, minimumRK: Vector3D, maximumRK: Vector3D,
                dimensions: [Int], spacingRK: Vector3D, halo: [Int], encoding: String,
                crossSliceMip: Bool, materials: [String], runtimeSampling: String) {
        self.sourceHash = sourceHash
        self.kernelHash = kernelHash
        self.minimumRK = minimumRK
        self.maximumRK = maximumRK
        self.dimensions = dimensions
        self.spacingRK = spacingRK
        self.halo = halo
        self.encoding = encoding
        self.crossSliceMip = crossSliceMip
        self.materials = materials
        self.runtimeSampling = runtimeSampling
    }
}

/// A linear RGBA source-ramp stop carried by a grass material binding.
public struct RangeBakedGrassRampStop: Codable, Equatable, Sendable {
    public let position: Double
    public let colorLinear: RangeBakedColorRGBA

    public init(position: Double, colorLinear: RangeBakedColorRGBA) {
        self.position = position
        self.colorLinear = colorLinear
    }
}

public struct RangeBakedColorRGBA: Codable, Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
}

/// Source-derived parameters needed by the portable field material. RealityKit
/// CustomMaterial surface shaders do not expose the authored Principled
/// subsurface lobe as a surface setter, so the runtime keeps the authored
/// `translucentMix` and applies the documented normal-rim approximation below.
public struct RangeBakedGrassMaterialBinding: Codable, Equatable, Sendable {
    public let fieldResourceID: String
    public let sourceMaterialName: String
    public let baseColorLinear: Vector3D
    public let broadTone: [RangeBakedGrassRampStop]
    public let rootToCut: [RangeBakedGrassRampStop]
    public let daylightReflectanceLinear: Vector3D
    public let leafNormalWeight: Double
    public let rootNormalWeight: Double
    public let sourceRootNormal: Vector3D
    public let sourceNormalSpace: String
    public let roughness: Double
    public let specularIORLevel: Double
    public let translucentMix: Double
    /// The exact producer-to-runtime attribute transport. Native29 grass
    /// requires UV1.x = authored TurfBladeHeight and UV1.y = authored
    /// TurfBladeTone; a missing/unknown encoding is never treated as a
    /// world-height or neutral-tone fallback.
    public let sourceAttributeEncoding: String?

    public init(fieldResourceID: String, sourceMaterialName: String, baseColorLinear: Vector3D,
                broadTone: [RangeBakedGrassRampStop], rootToCut: [RangeBakedGrassRampStop],
                daylightReflectanceLinear: Vector3D, leafNormalWeight: Double,
                rootNormalWeight: Double, sourceRootNormal: Vector3D,
                roughness: Double, specularIORLevel: Double, translucentMix: Double,
                sourceNormalSpace: String = "source-world-space",
                sourceAttributeEncoding: String? = nil) {
        self.fieldResourceID = fieldResourceID
        self.sourceMaterialName = sourceMaterialName
        self.baseColorLinear = baseColorLinear
        self.broadTone = broadTone
        self.rootToCut = rootToCut
        self.daylightReflectanceLinear = daylightReflectanceLinear
        self.leafNormalWeight = leafNormalWeight
        self.rootNormalWeight = rootNormalWeight
        self.sourceRootNormal = sourceRootNormal
        self.sourceNormalSpace = sourceNormalSpace
        self.roughness = roughness
        self.specularIORLevel = specularIORLevel
        self.translucentMix = translucentMix
        self.sourceAttributeEncoding = sourceAttributeEncoding
    }

    /// The producer binding is authored in the frozen native source-world
    /// frame. Apply Q=(-y,z,-x) exactly once before any RealityKit tangent
    /// conversion; do not reinterpret this vector as a Y-up runtime value.
    public var sourceRootNormalRK: Vector3D {
        let converted = Vector3D(-sourceRootNormal.y, sourceRootNormal.z, -sourceRootNormal.x)
        return converted.normalized() ?? Vector3D(0, 1, 0)
    }

    /// The Metal uniform ABI has eight stop lanes. Producers must provide a
    /// complete, strictly ordered source ramp within that capacity; padding or
    /// truncation would change authored interpolation and is rejected.
    public static func isValidRamp(_ stops: [RangeBakedGrassRampStop]) -> Bool {
        guard (2...8).contains(stops.count), stops.allSatisfy({ stop in
            stop.position.isFinite && stop.colorLinear.r.isFinite && stop.colorLinear.g.isFinite &&
            stop.colorLinear.b.isFinite && stop.colorLinear.a.isFinite
        }) else { return false }
        return zip(stops, stops.dropFirst()).allSatisfy { $0.position < $1.position }
    }
}

/// Source-derived floor material contract for continuous surfaces such as
/// Native29's Grass_Tee. This is intentionally separate from
/// `RangeBakedGrassMaterialBinding`: the latter transports blade UV1
/// Height/Tone attributes, while this binding transports a tiled floor scan
/// plus two independent broad fields. No blade semantics are inferred from a
/// floor binding and no floor material may silently fall back to a constant.
public struct RangeBakedFloorMaterialBinding: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let sourceMaterialName: String
    public let microColorResourceID: String
    public let microAOResourceID: String
    /// The active Grass_Tee normal is a displacement-driven Bump. This
    /// resource is sampled as a tiled height signal; the inactive NormalGL
    /// image is never used as a substitute.
    public let heightResourceID: String
    public let macroWorldPaletteResourceID: String
    public let macroMowingToneResourceID: String
    /// Optional precomposed field for devices without the iOS 26 mutable
    /// resource table. It is derived from the same four source fields and is
    /// never a constant-color fallback.
    public let compatibilityTextureResourceID: String?
    public let compatibilityTextureEncoding: String?
    public let sourceCoordinateEncoding: String
    public let microMappingScale: TerrainPoint2D
    public let microRotationRadians: Double
    public let fineScanScale: Double
    public let macroMinimumSourceXY: TerrainPoint2D
    public let macroMaximumSourceXY: TerrainPoint2D
    public let scanFromMinimum: Double
    public let scanFromMaximum: Double
    public let scanToMinimum: Double
    public let scanToMaximum: Double
    public let scanInputClamp: Bool
    public let roughnessFromMinimum: Double
    public let roughnessFromMaximum: Double
    public let roughnessToMinimum: Double
    public let roughnessToMaximum: Double
    public let roughnessInputClamp: Bool
    public let heightFromMinimum: Double
    public let heightFromMaximum: Double
    public let heightToMinimum: Double
    public let heightToMaximum: Double
    public let heightInputClamp: Bool
    public let mowingStrength: Double
    public let ambientOcclusionStrength: Double
    public let normalStrength: Double
    public let bumpDistanceMeters: Double
    /// Blender's active FineRelief Bump Filter Width. The portable shader
    /// uses this with screen-space UV derivatives for a matched footprint;
    /// it is separate from the source distance/strength semantics.
    public let bumpFilterWidth: Double?
    public let sourceZCoverageMeters: Double
    public let formula: String
    /// Optional source-derived forest receiver shadow overlay. This remains
    /// separate from the authored micro/macro floor maps and is consumed only
    /// by the mutable custom-resource path on supported devices.
    public let forestShadowFieldResourceID: String?
    public let forestShadowMaskResourceID: String?
    /// Optional packed RGBA16Float forest receiver texture. RGB stores the
    /// scene-linear ratio and A stores validity in one top-down texture. When
    /// present it replaces the legacy field+mask pair for the consumer.
    public let forestShadowPackedResourceID: String?
    /// [minX, minY, maxX, maxY] in the Native XY field frame.
    public let forestShadowBoundsNativeXY: [Double]?
    public let forestShadowEncoding: String?

    public init(schemaVersion: String = "pass29.floor-material.v1",
                sourceMaterialName: String,
                microColorResourceID: String,
                microAOResourceID: String,
                heightResourceID: String,
                macroWorldPaletteResourceID: String,
                macroMowingToneResourceID: String,
                sourceCoordinateEncoding: String,
                microMappingScale: TerrainPoint2D,
                microRotationRadians: Double,
                fineScanScale: Double,
                macroMinimumSourceXY: TerrainPoint2D,
                macroMaximumSourceXY: TerrainPoint2D,
                scanFromMinimum: Double,
                scanFromMaximum: Double,
                scanToMinimum: Double,
                scanToMaximum: Double,
                scanInputClamp: Bool,
                roughnessFromMinimum: Double,
                roughnessFromMaximum: Double,
                roughnessToMinimum: Double,
                roughnessToMaximum: Double,
                roughnessInputClamp: Bool,
                heightFromMinimum: Double,
                heightFromMaximum: Double,
                heightToMinimum: Double,
                heightToMaximum: Double,
                heightInputClamp: Bool,
                mowingStrength: Double,
                ambientOcclusionStrength: Double,
                normalStrength: Double,
                bumpDistanceMeters: Double,
                bumpFilterWidth: Double? = 0.1,
                sourceZCoverageMeters: Double,
                formula: String = "micro=scanRange(luma(microColor))*((1-aoStrength)+aoStrength*microAO);macro=worldPalette*((1-mowingStrength)+mowingStrength*mowingTone);baseColor=micro*macro",
                compatibilityTextureResourceID: String? = nil,
                compatibilityTextureEncoding: String? = nil,
                forestShadowFieldResourceID: String? = nil,
                forestShadowMaskResourceID: String? = nil,
                forestShadowPackedResourceID: String? = nil,
                forestShadowBoundsNativeXY: [Double]? = nil,
                forestShadowEncoding: String? = nil) {
        self.schemaVersion = schemaVersion
        self.sourceMaterialName = sourceMaterialName
        self.microColorResourceID = microColorResourceID
        self.microAOResourceID = microAOResourceID
        self.heightResourceID = heightResourceID
        self.macroWorldPaletteResourceID = macroWorldPaletteResourceID
        self.macroMowingToneResourceID = macroMowingToneResourceID
        self.compatibilityTextureResourceID = compatibilityTextureResourceID
        self.compatibilityTextureEncoding = compatibilityTextureEncoding
        self.sourceCoordinateEncoding = sourceCoordinateEncoding
        self.microMappingScale = microMappingScale
        self.microRotationRadians = microRotationRadians
        self.fineScanScale = fineScanScale
        self.macroMinimumSourceXY = macroMinimumSourceXY
        self.macroMaximumSourceXY = macroMaximumSourceXY
        self.scanFromMinimum = scanFromMinimum
        self.scanFromMaximum = scanFromMaximum
        self.scanToMinimum = scanToMinimum
        self.scanToMaximum = scanToMaximum
        self.scanInputClamp = scanInputClamp
        self.roughnessFromMinimum = roughnessFromMinimum
        self.roughnessFromMaximum = roughnessFromMaximum
        self.roughnessToMinimum = roughnessToMinimum
        self.roughnessToMaximum = roughnessToMaximum
        self.roughnessInputClamp = roughnessInputClamp
        self.heightFromMinimum = heightFromMinimum
        self.heightFromMaximum = heightFromMaximum
        self.heightToMinimum = heightToMinimum
        self.heightToMaximum = heightToMaximum
        self.heightInputClamp = heightInputClamp
        self.mowingStrength = mowingStrength
        self.ambientOcclusionStrength = ambientOcclusionStrength
        self.normalStrength = normalStrength
        self.bumpDistanceMeters = bumpDistanceMeters
        self.bumpFilterWidth = bumpFilterWidth
        self.sourceZCoverageMeters = sourceZCoverageMeters
        self.formula = formula
        self.forestShadowFieldResourceID = forestShadowFieldResourceID
        self.forestShadowMaskResourceID = forestShadowMaskResourceID
        self.forestShadowPackedResourceID = forestShadowPackedResourceID
        self.forestShadowBoundsNativeXY = forestShadowBoundsNativeXY
        self.forestShadowEncoding = forestShadowEncoding
    }

    public var isValid: Bool {
        schemaVersion == "pass29.floor-material.v1" &&
        !sourceMaterialName.isEmpty &&
        !microColorResourceID.isEmpty && !microAOResourceID.isEmpty && !heightResourceID.isEmpty &&
        !macroWorldPaletteResourceID.isEmpty && !macroMowingToneResourceID.isEmpty &&
        (compatibilityTextureResourceID == nil || (!compatibilityTextureResourceID!.isEmpty && compatibilityTextureEncoding == "macro-field-standard-micro-nativexy-v1")) &&
        sourceCoordinateEncoding == "native-object-xy-from-model-position-v1" &&
        microMappingScale.isFinite && microMappingScale.x > 0 && microMappingScale.y > 0 &&
        microRotationRadians.isFinite && fineScanScale.isFinite && fineScanScale > 0 &&
        macroMinimumSourceXY.isFinite && macroMaximumSourceXY.isFinite &&
        macroMaximumSourceXY.x > macroMinimumSourceXY.x && macroMaximumSourceXY.y > macroMinimumSourceXY.y &&
        scanFromMinimum.isFinite && scanFromMaximum.isFinite && scanFromMaximum > scanFromMinimum &&
        scanToMinimum.isFinite && scanToMaximum.isFinite && scanToMaximum > scanToMinimum &&
        roughnessFromMinimum.isFinite && roughnessFromMaximum.isFinite && roughnessFromMaximum > roughnessFromMinimum &&
        roughnessToMinimum.isFinite && roughnessToMaximum.isFinite && roughnessToMaximum > roughnessToMinimum &&
        heightFromMinimum.isFinite && heightFromMaximum.isFinite && heightFromMaximum > heightFromMinimum &&
        heightToMinimum.isFinite && heightToMaximum.isFinite && heightToMaximum > heightToMinimum &&
        mowingStrength.isFinite && (0...1).contains(mowingStrength) &&
        ambientOcclusionStrength.isFinite && (0...1).contains(ambientOcclusionStrength) &&
        normalStrength.isFinite && normalStrength >= 0 && bumpDistanceMeters.isFinite && bumpDistanceMeters > 0 &&
        bumpFilterWidth.map { $0.isFinite && $0 > 0 && $0 <= 1 } ?? true &&
        sourceZCoverageMeters.isFinite && sourceZCoverageMeters >= 0 &&
        formula == "micro=scanRange(luma(microColor))*((1-aoStrength)+aoStrength*microAO);macro=worldPalette*((1-mowingStrength)+mowingStrength*mowingTone);baseColor=micro*macro" &&
        isValidForestShadowBinding
    }

    public var isValidForestShadowBinding: Bool {
        let values = forestShadowBoundsNativeXY ?? []
        let none = forestShadowFieldResourceID == nil &&
            forestShadowMaskResourceID == nil &&
            forestShadowPackedResourceID == nil &&
            forestShadowBoundsNativeXY == nil &&
            forestShadowEncoding == nil
        if none { return true }
        if let packed = forestShadowPackedResourceID {
            return !packed.isEmpty && forestShadowFieldResourceID == nil &&
                forestShadowMaskResourceID == nil && values.count == 4 &&
                values.allSatisfy({ $0.isFinite }) && values[2] > values[0] &&
                values[3] > values[1] &&
                forestShadowEncoding == "forest-shadow-packed-rgba16float-native-xy-v1"
        }
        guard let field = forestShadowFieldResourceID,
              let mask = forestShadowMaskResourceID,
              !field.isEmpty, !mask.isEmpty,
              values.count == 4,
              values.allSatisfy({ $0.isFinite }),
              values[2] > values[0], values[3] > values[1],
              forestShadowEncoding == "forest-shadow-ratio-native-xy-v1" else {
            return false
        }
        return true
    }
}

/// Source-qualified live consumer for the non-Tee continuous floor families.
/// The older `RangeBakedFloorMaterialBinding` is a measured Grass_Tee macro
/// field and is intentionally not reused for fairway, rough, green, fringe or
/// bunker surfaces.  This descriptor carries the ordered source parameters,
/// actual Native XYZ coverage and role-specific scan resources needed by the
/// shared 3-D surface shader.  `parameters` and `ramps` are typed numeric
/// maps; unknown or missing values fail validation instead of becoming a flat
/// green/gray fallback.
public struct RangeBakedLiveFloorMaterialBinding: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let sourceHash: String
    public let sourceMaterialName: String
    public let recipeID: String
    public let status: String
    public let sourceCoordinateEncoding: String
    public let sourceBoundsNative: [String: [Double]]
    public let ownerCount: Int
    public let ownerNames: [String]
    public let imageResourceIDs: [String: String]
    public let program: [String: String]
    public let parameters: [String: Double]
    public let ramps: [String: [RangeBakedGrassRampStop]]
    /// Per-resource Native object bounds for Blender's Generated coordinate.
    /// The source Bunker material is shared by twelve object-local meshes plus
    /// the large RangeLandform mesh; Generated is normalized independently for
    /// each object, so one material-wide union cannot reproduce its lookup.
    /// Values are [minX,minY,minZ,maxX,maxY,maxZ] in the captured Native frame.
    public let generatedBoundsNativeByResourceID: [String: [Double]]?
    public let renderMethod: String?
    public let blendMethod: String?
    public let useBackfaceCulling: Bool?
    public let uvContract: [String: String]
    /// Optional forest receiver ratio/mask for source turf materials. The
    /// same Native XY bounds and mutable-resource admission rules as the
    /// Grass_Tee floor binding apply; bunker/pocket-beach records leave these
    /// fields nil because the field coverage contract excludes them.
    public let forestShadowFieldResourceID: String?
    public let forestShadowMaskResourceID: String?
    /// Optional packed RGBA16Float forest receiver texture. RGB stores the
    /// scene-linear ratio and A stores validity in one top-down texture.
    public let forestShadowPackedResourceID: String?
    public let forestShadowBoundsNativeXY: [Double]?
    public let forestShadowEncoding: String?

    public init(schemaVersion: String, sourceHash: String, sourceMaterialName: String,
                recipeID: String, status: String, sourceCoordinateEncoding: String,
                sourceBoundsNative: [String: [Double]], ownerCount: Int,
                ownerNames: [String], imageResourceIDs: [String: String],
                program: [String: String], parameters: [String: Double],
                ramps: [String: [RangeBakedGrassRampStop]],
                generatedBoundsNativeByResourceID: [String: [Double]]? = nil,
                renderMethod: String? = nil, blendMethod: String? = nil,
                useBackfaceCulling: Bool? = nil, uvContract: [String: String] = [:],
                forestShadowFieldResourceID: String? = nil,
                forestShadowMaskResourceID: String? = nil,
                forestShadowPackedResourceID: String? = nil,
                forestShadowBoundsNativeXY: [Double]? = nil,
                forestShadowEncoding: String? = nil) {
        self.schemaVersion = schemaVersion
        self.sourceHash = sourceHash
        self.sourceMaterialName = sourceMaterialName
        self.recipeID = recipeID
        self.status = status
        self.sourceCoordinateEncoding = sourceCoordinateEncoding
        self.sourceBoundsNative = sourceBoundsNative
        self.ownerCount = ownerCount
        self.ownerNames = ownerNames
        self.imageResourceIDs = imageResourceIDs
        self.program = program
        self.parameters = parameters
        self.ramps = ramps
        self.generatedBoundsNativeByResourceID = generatedBoundsNativeByResourceID
        self.renderMethod = renderMethod
        self.blendMethod = blendMethod
        self.useBackfaceCulling = useBackfaceCulling
        self.uvContract = uvContract
        self.forestShadowFieldResourceID = forestShadowFieldResourceID
        self.forestShadowMaskResourceID = forestShadowMaskResourceID
        self.forestShadowPackedResourceID = forestShadowPackedResourceID
        self.forestShadowBoundsNativeXY = forestShadowBoundsNativeXY
        self.forestShadowEncoding = forestShadowEncoding
    }

    public var isValid: Bool {
        guard schemaVersion == "pass29.floor-live-family.v1",
              sourceHash.count == 64 && sourceHash.allSatisfy(\.isHexDigit),
              !sourceMaterialName.isEmpty,
              recipeID == "range.floor.source-live-3d-v1",
              sourceCoordinateEncoding == "native-world-xyz-from-world-position-v1",
              ownerCount > 0 && ownerNames.count == ownerCount,
              ownerNames.allSatisfy({ !$0.isEmpty }),
              Set(imageResourceIDs.keys) == Set(["baseColor", "normal", "roughness", "height", "ambientOcclusion"]),
              imageResourceIDs.values.allSatisfy({ !$0.isEmpty }),
              let familyKind = program["familyKind"], familyKind == "turf" || familyKind == "bunker" || familyKind == "pocketBeach",
              sourceBoundsNative["minimum"]?.count == 3,
              sourceBoundsNative["maximum"]?.count == 3,
              sourceBoundsNative.values.allSatisfy({ values in
                  values.count == 3 && values.allSatisfy { $0.isFinite }
              }),
              zip(sourceBoundsNative["minimum"] ?? [], sourceBoundsNative["maximum"] ?? []).allSatisfy({ $0 < $1 }),
              parameters.values.allSatisfy(\.isFinite),
              ramps.values.allSatisfy({ stops in
                  stops.count >= 2 && stops.allSatisfy { stop in
                      stop.position.isFinite && stop.colorLinear.r.isFinite && stop.colorLinear.g.isFinite &&
                      stop.colorLinear.b.isFinite && stop.colorLinear.a.isFinite
                  } && zip(stops, stops.dropFirst()).allSatisfy { $0.position < $1.position }
              }) else { return false }
        let required: Set<String>
        if familyKind == "turf" {
            required = [
                "mapping.scale[0]", "mapping.scale[1]", "mapping.rotationRadians",
                "worldMapping.scale[0]", "worldMapping.scale[1]", "worldMapping.rotationRadians",
                "worldPaletteColor1[0]", "worldPaletteColor1[1]", "worldPaletteColor1[2]", "worldPaletteColor1[3]",
                "mowingMixFactor", "ambientOcclusionMixFactor", "fineScanScale",
                "broadNoise.Scale", "broadNoise.Detail", "broadNoise.Roughness", "broadNoise.Lacunarity",
                "mowingWave.Scale", "mowingWave.Distortion", "mowingWave.Detail", "mowingWave.DetailScale",
                "scanRange.fromMinimum", "scanRange.fromMaximum", "scanRange.toMinimum", "scanRange.toMaximum",
                "roughnessRange.fromMinimum", "roughnessRange.fromMaximum", "roughnessRange.toMinimum", "roughnessRange.toMaximum",
                "heightRange.fromMinimum", "heightRange.fromMaximum", "heightRange.toMinimum", "heightRange.toMaximum",
                "bump.strength", "bump.distanceMeters", "bump.filterWidth",
            ]
        } else {
            required = [
                "mapping.scale[0]", "mapping.scale[1]", "mapping.rotationRadians",
                "mapping.location[0]", "mapping.location[1]",
                "grainNoise.Scale", "grainNoise.Detail", "grainNoise.Roughness", "grainNoise.Lacunarity",
                "rakeWave.scale", "rakeWave.distortion", "rakeWave.detail", "rakeWave.detailScale",
                "grainMixFactor", "rakeMixFactor", "surfaceMixFactor", "heightMixFactor",
                "slopeRange.fromMinimum", "slopeRange.fromMaximum", "slopeRange.toMinimum", "slopeRange.toMaximum",
                "depthRange.fromMinimum", "depthRange.fromMaximum", "depthRange.toMinimum", "depthRange.toMaximum",
                "bump.strength", "bump.distanceMeters", "bump.filterWidth",
            ]
        }
        let generatedBoundsValid: Bool = {
            guard familyKind == "bunker" || familyKind == "pocketBeach" else { return true }
            guard let bounds = generatedBoundsNativeByResourceID, !bounds.isEmpty else { return false }
            return bounds.values.allSatisfy { values in
                values.count == 6 && values.allSatisfy { $0.isFinite } &&
                    values[0] < values[3] && values[1] < values[4] && values[2] < values[5]
            }
        }()
        let forestShadowValid: Bool = {
            let values = forestShadowBoundsNativeXY ?? []
            let none = forestShadowFieldResourceID == nil && forestShadowMaskResourceID == nil &&
                forestShadowPackedResourceID == nil &&
                forestShadowBoundsNativeXY == nil && forestShadowEncoding == nil
            if none { return true }
            if let packed = forestShadowPackedResourceID {
                return familyKind == "turf" && !packed.isEmpty &&
                    forestShadowFieldResourceID == nil && forestShadowMaskResourceID == nil &&
                    values.count == 4 && values.allSatisfy({ $0.isFinite }) &&
                    values[2] > values[0] && values[3] > values[1] &&
                    forestShadowEncoding == "forest-shadow-packed-rgba16float-native-xy-v1"
            }
            guard familyKind == "turf",
                  let field = forestShadowFieldResourceID,
                  let mask = forestShadowMaskResourceID,
                  !field.isEmpty, !mask.isEmpty,
                  values.count == 4,
                  values.allSatisfy({ $0.isFinite }),
                  values[2] > values[0], values[3] > values[1],
                  forestShadowEncoding == "forest-shadow-ratio-native-xy-v1" else { return false }
            return true
        }()
        return required.isSubset(of: Set(parameters.keys)) && generatedBoundsValid && forestShadowValid &&
            ((familyKind == "bunker" || familyKind == "pocketBeach") ||
             (ramps["broadTone"]?.count == 2 && ramps["mowingTone"]?.count == 2))
    }
}

public enum RangeGrassAtlasLayout: String, Codable, Equatable, Sendable {
    case horizontalSlices
    case verticalSlices
}

/// Swift decoder/sampler for the little-endian P29NF3D1 payload. It rejects
/// malformed dimensions, source/kernel drift, non-finite samples, and outside
/// queries rather than silently clamping a missing field region.
public struct RangeGrassScalarField: Sendable {
    public let sourceHash: String
    public let kernelHash: String
    public let minimumRK: Vector3D
    public let maximumRK: Vector3D
    public let dimensions: (Int, Int, Int)
    public let spacingRK: Vector3D
    public let halo: (Int, Int, Int)
    public let values: [Float]

    /// The default lossless 2-D upload layout used by the RealityKit surface
    /// shader. RealityKit's custom-material texture slot is a UV texture, so
    /// horizontalSlices stores each X/Z slice side by side and keeps Y as the
    /// atlas row. verticalSlices is selected when the device texture limit
    /// would reject that shape. Both layouts retain exact float32 samples;
    /// they are upload layouts, not authored fields or quantized color data.
    public var atlasWidth: Int { dimensions.0 * dimensions.2 }
    public var atlasHeight: Int { dimensions.1 }
    public var atlasBytesPerRow: Int { atlasWidth * MemoryLayout<Float>.size * 4 }

    public func textureWidth(layout: RangeGrassAtlasLayout) -> Int {
        layout == .horizontalSlices ? dimensions.0 * dimensions.2 : dimensions.0
    }

    public func textureHeight(layout: RangeGrassAtlasLayout) -> Int {
        layout == .horizontalSlices ? dimensions.1 : dimensions.1 * dimensions.2
    }

    public func atlasBytesPerRow(layout: RangeGrassAtlasLayout) -> Int {
        textureWidth(layout: layout) * MemoryLayout<Float>.size * 4
    }

    /// Decoded working-set estimate: retained CPU float samples plus the
    /// lossless RGBA32F field atlas and, on compatibility devices, one fixed
    /// metadata trailer per grass material. This is intentionally independent
    /// of the compressed .p29nf payload size used for integrity checks.
    public func estimatedResidentBytes(layout: RangeGrassAtlasLayout, compatibilityMaterialCount: Int = 0) -> Int64 {
        func multiply(_ lhs: Int64, _ rhs: Int64) -> Int64 {
            guard lhs >= 0, rhs >= 0, lhs == 0 || rhs <= Int64.max / lhs else { return Int64.max }
            return lhs * rhs
        }
        func add(_ lhs: Int64, _ rhs: Int64) -> Int64 {
            lhs > Int64.max - rhs ? Int64.max : lhs + rhs
        }
        let cpu = multiply(Int64(values.count), Int64(MemoryLayout<Float>.size))
        let atlasPixels = multiply(Int64(textureWidth(layout: layout)), Int64(textureHeight(layout: layout)))
        let atlas = multiply(atlasPixels, Int64(MemoryLayout<Float>.size * 4))
        let trailerPixels = multiply(Int64(max(0, compatibilityMaterialCount) * 24), Int64(textureWidth(layout: layout)))
        let trailer = multiply(trailerPixels, Int64(MemoryLayout<Float>.size * 4))
        return add(add(cpu, atlas), trailer)
    }

    /// Returns RGBA32F bytes with the source scalar in R and zero in the
    /// unused channels.  Keeping the original Float bit pattern makes the
    /// GPU path independently auditable against `values` and avoids an
    /// implicit sRGB/UNORM conversion.
    public func rgba32FloatAtlasData() -> Data {
        rgba32FloatAtlasData(layout: .horizontalSlices)
    }

    public func rgba32FloatAtlasData(layout: RangeGrassAtlasLayout) -> Data {
        let width = textureWidth(layout: layout)
        let height = textureHeight(layout: layout)
        var result = Data(capacity: height * atlasBytesPerRow(layout: layout))
        result.reserveCapacity(height * atlasBytesPerRow(layout: layout))
        for row in 0..<height {
            for column in 0..<width {
                let x: Int
                let y: Int
                let z: Int
                if layout == .horizontalSlices {
                    z = column / dimensions.0; x = column % dimensions.0; y = row
                } else {
                    z = row / dimensions.1; y = row % dimensions.1; x = column
                }
                let value = values[(z * dimensions.1 + y) * dimensions.0 + x]
                    result.append(contentsOf: Self.littleEndianBytes(value.bitPattern))
                    result.append(contentsOf: Self.littleEndianBytes(Float.zero.bitPattern))
                    result.append(contentsOf: Self.littleEndianBytes(Float.zero.bitPattern))
                    result.append(contentsOf: Self.littleEndianBytes(Float.zero.bitPattern))
            }
        }
        return result
    }

    private struct Header: Decodable {
        let schemaVersion: String
        let coordinateSystem: String
        let minimumRK: [Double]
        let maximumRK: [Double]
        let dimensions: [Int]
        let spacingRK: [Double]
        let halo: [Int]
        let encoding: String
        let crossSliceMip: Bool
        let kernelHash: String
        let sourceHash: String
        let sampleCount: Int
    }

    public init(data: Data, descriptor: RangeBakedScalarFieldDescriptor) throws {
        let magic = Data("P29NF3D1".utf8)
        guard data.count >= 16 else { throw RangeGrassFieldError.truncated }
        guard data.prefix(8) == magic else { throw RangeGrassFieldError.invalidMagic }
        let version = Self.readUInt32LE(data, offset: 8)
        guard version == 1 else { throw RangeGrassFieldError.unsupportedVersion(version) }
        let headerBytesRaw = Self.readUInt32LE(data, offset: 12)
        guard headerBytesRaw > 0, Int64(headerBytesRaw) <= Int64(data.count - 16) else { throw RangeGrassFieldError.truncated }
        let headerBytes = Int(headerBytesRaw)
        let headerStart = 16
        let payloadStart = headerStart + headerBytes
        guard payloadStart <= data.count else { throw RangeGrassFieldError.truncated }
        let headerData = data.subdata(in: headerStart..<payloadStart)
        let header: Header
        do { header = try JSONDecoder().decode(Header.self, from: headerData) }
        catch { throw RangeGrassFieldError.invalidHeader }
        guard descriptor.minimumRK.isFinite, descriptor.maximumRK.isFinite,
              descriptor.maximumRK.x > descriptor.minimumRK.x,
              descriptor.maximumRK.y > descriptor.minimumRK.y,
              descriptor.maximumRK.z > descriptor.minimumRK.z,
              descriptor.dimensions.count == 3,
              descriptor.dimensions.allSatisfy({ $0 >= 2 && $0 <= 4096 }),
              descriptor.halo.count == 3,
              descriptor.halo.allSatisfy({ $0 >= 1 }),
              descriptor.spacingRK.isFinite,
              descriptor.spacingRK.x > 0, descriptor.spacingRK.y > 0, descriptor.spacingRK.z > 0,
              descriptor.encoding == "float32-linear-data",
              descriptor.crossSliceMip == false,
              descriptor.runtimeSampling.contains("trilinear-RK-fullXYZ"),
              descriptor.runtimeSampling.contains("clamp-forbidden-outside-padded-domain"),
              Self.isSHA256(descriptor.sourceHash), Self.isSHA256(descriptor.kernelHash),
              !descriptor.materials.isEmpty, !descriptor.runtimeSampling.isEmpty else {
            throw RangeGrassFieldError.descriptorMismatch
        }

        guard header.schemaVersion == "pass29.source-noise-field.v1",
              header.coordinateSystem == "realityKitYUp",
              header.minimumRK.count == 3, header.maximumRK.count == 3,
              header.dimensions.count == 3, header.spacingRK.count == 3,
              header.halo.count == 3,
              header.encoding == "float32-linear-data", !header.crossSliceMip,
              header.sourceHash == descriptor.sourceHash,
              header.kernelHash == descriptor.kernelHash,
              header.sourceHash.count == 64, header.kernelHash.count == 64,
              header.minimumRK == [descriptor.minimumRK.x, descriptor.minimumRK.y, descriptor.minimumRK.z],
              header.maximumRK == [descriptor.maximumRK.x, descriptor.maximumRK.y, descriptor.maximumRK.z],
              header.dimensions == descriptor.dimensions,
              header.spacingRK == [descriptor.spacingRK.x, descriptor.spacingRK.y, descriptor.spacingRK.z],
              header.halo == descriptor.halo,
              header.encoding == descriptor.encoding,
              header.crossSliceMip == descriptor.crossSliceMip,
              header.minimumRK.allSatisfy(\.isFinite), header.maximumRK.allSatisfy(\.isFinite),
              header.spacingRK.allSatisfy(\.isFinite), header.spacingRK.allSatisfy({ $0 > 0 }),
              header.dimensions.allSatisfy({ $0 >= 2 && $0 <= 4096 }),
              header.halo.allSatisfy({ $0 >= 1 }),
              Self.isSHA256(header.sourceHash), Self.isSHA256(header.kernelHash),
              header.sampleCount > 0 else {
            throw RangeGrassFieldError.descriptorMismatch
        }
        let expectedSpacing = (0..<3).map { index in
            (header.maximumRK[index] - header.minimumRK[index]) / Double(header.dimensions[index] - 1)
        }
        guard expectedSpacing.count == 3,
              zip(expectedSpacing, header.spacingRK).allSatisfy({ abs($0.0 - $0.1) <= max(1e-9, abs($0.0) * 1e-7) }) else {
            throw RangeGrassFieldError.descriptorMismatch
        }
        var count64: Int64 = 1
        for dimension in header.dimensions {
            let (next, overflow) = count64.multipliedReportingOverflow(by: Int64(dimension))
            guard !overflow else { throw RangeGrassFieldError.invalidPayload }
            count64 = next
        }
        let (payloadBytes64, payloadBytesOverflow) = count64.multipliedReportingOverflow(by: 4)
        guard !payloadBytesOverflow,
              payloadBytes64 <= Int64(data.count - payloadStart),
              Int64(header.sampleCount) == count64,
              count64 <= Int64(Int.max),
              payloadBytes64 <= Int64.max - Int64(payloadStart),
              Int64(payloadStart) + payloadBytes64 == Int64(data.count) else {
            throw RangeGrassFieldError.invalidPayload
        }
        let count = Int(count64)
        var decoded: [Float] = []
        decoded.reserveCapacity(count)
        for index in 0..<count {
            let bits = Self.readUInt32LE(data, offset: payloadStart + index * 4)
            let value = Float(bitPattern: bits)
            guard value.isFinite else { throw RangeGrassFieldError.invalidPayload }
            decoded.append(value)
        }
        let dimensions = (header.dimensions[0], header.dimensions[1], header.dimensions[2])
        guard dimensions.0 >= 2, dimensions.1 >= 2, dimensions.2 >= 2,
              header.minimumRK[0] < header.maximumRK[0], header.minimumRK[1] < header.maximumRK[1], header.minimumRK[2] < header.maximumRK[2] else {
            throw RangeGrassFieldError.invalidHeader
        }
        self.sourceHash = header.sourceHash
        self.kernelHash = header.kernelHash
        self.minimumRK = Vector3D(header.minimumRK[0], header.minimumRK[1], header.minimumRK[2])
        self.maximumRK = Vector3D(header.maximumRK[0], header.maximumRK[1], header.maximumRK[2])
        self.dimensions = dimensions
        self.spacingRK = Vector3D(header.spacingRK[0], header.spacingRK[1], header.spacingRK[2])
        self.halo = (header.halo[0], header.halo[1], header.halo[2])
        self.values = decoded
    }

    public func sampleRK(_ point: Vector3D) throws -> Float {
        guard point.isFinite,
              point.x >= minimumRK.x, point.x <= maximumRK.x,
              point.y >= minimumRK.y, point.y <= maximumRK.y,
              point.z >= minimumRK.z, point.z <= maximumRK.z else {
            throw RangeGrassFieldError.outsideDomain
        }
        let tx = (point.x - minimumRK.x) / (maximumRK.x - minimumRK.x) * Double(dimensions.0 - 1)
        let ty = (point.y - minimumRK.y) / (maximumRK.y - minimumRK.y) * Double(dimensions.1 - 1)
        let tz = (point.z - minimumRK.z) / (maximumRK.z - minimumRK.z) * Double(dimensions.2 - 1)
        let x0 = min(dimensions.0 - 1, max(0, Int(floor(tx)))), y0 = min(dimensions.1 - 1, max(0, Int(floor(ty)))), z0 = min(dimensions.2 - 1, max(0, Int(floor(tz))))
        let x1 = min(x0 + 1, dimensions.0 - 1), y1 = min(y0 + 1, dimensions.1 - 1), z1 = min(z0 + 1, dimensions.2 - 1)
        let fx = Float(tx - floor(tx)), fy = Float(ty - floor(ty)), fz = Float(tz - floor(tz))
        func value(_ x: Int, _ y: Int, _ z: Int) -> Float { values[(z * dimensions.1 + y) * dimensions.0 + x] }
        let c000 = value(x0, y0, z0), c100 = value(x1, y0, z0), c010 = value(x0, y1, z0), c110 = value(x1, y1, z0)
        let c001 = value(x0, y0, z1), c101 = value(x1, y0, z1), c011 = value(x0, y1, z1), c111 = value(x1, y1, z1)
        let x00 = c000 + (c100 - c000) * fx, x10 = c010 + (c110 - c010) * fx
        let x01 = c001 + (c101 - c001) * fx, x11 = c011 + (c111 - c011) * fx
        let y0v = x00 + (x10 - x00) * fy, y1v = x01 + (x11 - x01) * fy
        return y0v + (y1v - y0v) * fz
    }

    /// Conservative pre-admission check for a placed geometry/cell AABB. The
    /// shader deliberately discards outside samples, so a field whose domain
    /// does not overlap the visible geometry is a producer/transform error,
    /// not an acceptable empty render.
    public func intersectsGeometryBounds(minimumRK: Vector3D, maximumRK: Vector3D) -> Bool {
        guard minimumRK.isFinite, maximumRK.isFinite,
              maximumRK.x >= minimumRK.x, maximumRK.y >= minimumRK.y, maximumRK.z >= minimumRK.z else { return false }
        return maximumRK.x >= self.minimumRK.x && minimumRK.x <= self.maximumRK.x &&
            maximumRK.y >= self.minimumRK.y && minimumRK.y <= self.maximumRK.y &&
            maximumRK.z >= self.minimumRK.z && minimumRK.z <= self.maximumRK.z
    }

    /// Requires every transformed grass bound to be covered by the field domain.
    /// A mere overlap would let the shader discard an arbitrary subset of a
    /// placed prototype and present an incomplete canopy as a valid render.
    public func containsGeometryBounds(minimumRK: Vector3D, maximumRK: Vector3D) -> Bool {
        guard minimumRK.isFinite, maximumRK.isFinite,
              maximumRK.x >= minimumRK.x, maximumRK.y >= minimumRK.y, maximumRK.z >= minimumRK.z else { return false }
        return minimumRK.x >= self.minimumRK.x && maximumRK.x <= self.maximumRK.x &&
            minimumRK.y >= self.minimumRK.y && maximumRK.y <= self.maximumRK.y &&
            minimumRK.z >= self.minimumRK.z && maximumRK.z <= self.maximumRK.z
    }

    /// Evaluates the source-derived linear scalar branch for one portable
    /// grass vertex. Height/Tone are prototype attributes; the 3-D Noise Fac
    /// comes from this field. A non-zero authored translucentMix is preserved;
    /// the shader applies `RangeGrassTranslucencyApproximation` without changing
    /// opacity.
    public func evaluate(pointRK: Vector3D, height: Double, tone: Double, leafNormal: Vector3D,
                         binding: RangeBakedGrassMaterialBinding) throws -> RangeGrassFieldSample {
        guard height.isFinite, tone.isFinite, leafNormal.isFinite,
              binding.sourceNormalSpace == "source-world-space",
              binding.sourceAttributeEncoding == "uv1-height-tone-float2-v1",
              binding.sourceRootNormal.magnitude > 0,
              binding.translucentMix.isFinite && (0...1).contains(binding.translucentMix),
              binding.baseColorLinear.isFinite, binding.daylightReflectanceLinear.isFinite,
              RangeBakedGrassMaterialBinding.isValidRamp(binding.broadTone),
              RangeBakedGrassMaterialBinding.isValidRamp(binding.rootToCut) else {
            throw RangeGrassFieldError.invalidPayload
        }
        let noise = Double(try sampleRK(pointRK))
        let broad = Self.ramp(noise, binding.broadTone)
        let root = Self.ramp(height, binding.rootToCut)
        let color = Vector3D(
            binding.baseColorLinear.x * broad.r * root.r * tone * binding.daylightReflectanceLinear.x,
            binding.baseColorLinear.y * broad.g * root.g * tone * binding.daylightReflectanceLinear.y,
            binding.baseColorLinear.z * broad.b * root.b * tone * binding.daylightReflectanceLinear.z
        )
        let leaf = leafNormal.normalized()
        guard let leaf else { throw RangeGrassFieldError.invalidPayload }
        let weighted = leaf * binding.leafNormalWeight + binding.sourceRootNormalRK * binding.rootNormalWeight
        guard let normal = weighted.normalized() else { throw RangeGrassFieldError.invalidPayload }
        return RangeGrassFieldSample(noiseFactor: noise, colorLinear: color, wrappedNormal: normal)
    }

    private static func ramp(_ value: Double, _ stops: [RangeBakedGrassRampStop]) -> RangeBakedColorRGBA {
        let ordered = stops.sorted { $0.position < $1.position }
        guard let first = ordered.first, let last = ordered.last else { return RangeBakedColorRGBA(r: 1, g: 1, b: 1) }
        if value <= first.position { return first.colorLinear }
        if value >= last.position { return last.colorLinear }
        for pair in zip(ordered, ordered.dropFirst()) {
            let left = pair.0, right = pair.1
            if value <= right.position {
                let t = (value - left.position) / max(right.position - left.position, 1e-12)
                return RangeBakedColorRGBA(r: left.colorLinear.r + (right.colorLinear.r - left.colorLinear.r) * t,
                                            g: left.colorLinear.g + (right.colorLinear.g - left.colorLinear.g) * t,
                                            b: left.colorLinear.b + (right.colorLinear.b - left.colorLinear.b) * t,
                                            a: left.colorLinear.a + (right.colorLinear.a - left.colorLinear.a) * t)
            }
        }
        return last.colorLinear
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    private static func littleEndianBytes(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 24) & 0xff)]
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }
}

public struct RangeGrassFieldSample: Equatable, Sendable {
    public let noiseFactor: Double
    public let colorLinear: Vector3D
    public let wrappedNormal: Vector3D
}

/// Portable approximation used when a RealityKit CustomMaterial surface shader
/// must represent the source's translucent leaf contribution. The exact source
/// Principled subsurface lobe is not exposed by the documented CustomMaterial
/// surface setters, so this uses source root direction and the transformed
/// surface normal to produce a thin-leaf rim/transmission term. It is additive
/// emissive energy only; authored opacity, mask thresholds, and depth semantics
/// remain untouched.
public enum RangeGrassTranslucencyApproximation {
    public static let identifier = "normal-rim-transmission-v1"

    public static func weight(sourceRootNormalRK: Vector3D,
                              surfaceNormalRK: Vector3D,
                              translucentMix: Double) -> Double {
        guard sourceRootNormalRK.isFinite, surfaceNormalRK.isFinite,
              translucentMix.isFinite, (0...1).contains(translucentMix),
              let root = sourceRootNormalRK.normalized(),
              let surface = surfaceNormalRK.normalized() else { return 0 }
        let alignment = abs(root.dot(surface))
        let edge = max(0, min(1, 1 - alignment))
        return translucentMix * edge * edge
    }
}
