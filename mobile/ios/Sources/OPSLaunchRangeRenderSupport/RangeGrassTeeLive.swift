// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OPSLaunchCore

/// The authored MapRange interpolation is represented explicitly so the
/// runtime cannot substitute a renderer default for the captured source enum.
public enum RangeGrassTeeJoinInterpolation: String, Equatable, Sendable {
    case linear
    case stepped
    case smoothstep
    case smootherstep

    public var metalCode: Float? {
        switch self {
        case .linear: return 0
        case .stepped: return 1
        case .smoothstep: return 2
        case .smootherstep: return 3
        }
    }
}

public struct RangeGrassTeeJoinSemantics: Equatable, Sendable {
    public let interpolation: RangeGrassTeeJoinInterpolation
    public let clamp: Bool
    public let steps: Double

    public init?(interpolation: RangeGrassTeeJoinInterpolation,
                 clamp: Bool,
                 steps: Double = 4) {
        guard steps.isFinite,
              interpolation != .stepped || steps > 0 else { return nil }
        self.interpolation = interpolation
        self.clamp = clamp
        self.steps = steps
    }
}

/// Small immutable projection of the recovered Grass_Tee source graph. It is
/// intentionally independent of the serialized 133 KB receipt; only values
/// consumed by the runtime are carried here.
public struct RangeGrassTeeLiveSourceProgram: Equatable, Sendable {
    public let objectCoordinateEncoding: String
    public let worldCoordinateEncoding: String
    public let objectMappingScale: SIMD2<Float>
    public let objectMappingRotationRadians: Float
    public let fineScanScale: Float
    public let teeJoinFromRange: SIMD2<Float>
    public let teeJoinToRange: SIMD2<Float>
    public let teeJoinColor0: SIMD4<Float>
    public let teeJoinColor1: SIMD4<Float>
    public let broadNoiseScale: Float
    public let broadNoiseDetail: Float
    public let broadNoiseRoughness: Float
    public let broadNoiseLacunarity: Float
    public let broadNoiseDistortion: Float
    public let broadTone0Position: Float
    public let broadTone0: SIMD4<Float>
    public let broadTone1Position: Float
    public let broadTone1: SIMD4<Float>
    public let mowingWaveScale: Float
    public let mowingWaveDistortion: Float
    public let mowingMixFactor: Float
    public let mowingTone0Position: Float
    public let mowingTone0: SIMD4<Float>
    public let mowingTone1Position: Float
    public let mowingTone1: SIMD4<Float>
    public let ambientOcclusionMixFactor: Float
    public let scanFromRange: SIMD2<Float>
    public let scanToRange: SIMD2<Float>
    public let roughnessFromRange: SIMD2<Float>
    public let roughnessToRange: SIMD2<Float>
    public let heightFromRange: SIMD2<Float>
    public let heightToRange: SIMD2<Float>
    public let bump: SIMD3<Float>

    public static let recovered = Self(
        objectCoordinateEncoding: "native-object-point-q-inverse-v1",
        worldCoordinateEncoding: "native-world-xyz-from-world-position-v1",
        objectMappingScale: SIMD2(0.47999998927116394, 0.47999998927116394),
        objectMappingRotationRadians: 0.05235987901687622,
        fineScanScale: 4,
        teeJoinFromRange: SIMD2(8, 12),
        teeJoinToRange: SIMD2(0, 1),
        teeJoinColor0: SIMD4(0.08399999886751175, 0.18799999356269836, 0.04500000178813934, 1),
        teeJoinColor1: SIMD4(0.07500000298023224, 0.17100000381469727, 0.039000000804662704, 1),
        broadNoiseScale: 0.04500000178813934,
        broadNoiseDetail: 2,
        broadNoiseRoughness: 0.550000011920929,
        broadNoiseLacunarity: 2,
        broadNoiseDistortion: 0,
        broadTone0Position: 0.20000000298023224,
        broadTone0: SIMD4(0.8899999856948853, 0.9200000166893005, 0.8600000143051147, 1),
        broadTone1Position: 0.800000011920929,
        broadTone1: SIMD4(1.0800000429153442, 1.059999942779541, 1.090000033378601, 1),
        mowingWaveScale: 0.039269909262657166,
        mowingWaveDistortion: 0,
        mowingMixFactor: 0.10000000149011612,
        mowingTone0Position: 0.20000000298023224,
        mowingTone0: SIMD4(0.7400000095367432, 0.800000011920929, 0.7200000286102295, 1),
        mowingTone1Position: 0.800000011920929,
        mowingTone1: SIMD4(1.2400000095367432, 1.1799999475479126, 1.2000000476837158, 1),
        ambientOcclusionMixFactor: 0.41999998688697815,
        scanFromRange: SIMD2(0.10999999940395355, 0.30000001192092896),
        scanToRange: SIMD2(0.46000000834465027, 1.340000033378601),
        roughnessFromRange: SIMD2(0, 1),
        roughnessToRange: SIMD2(0.5799999833106995, 0.75),
        heightFromRange: SIMD2(0.10000000149011612, 0.44999998807907104),
        heightToRange: SIMD2(0, 1),
        bump: SIMD3(0.550000011920929, 0.0044999998062849045, 0.10000000149011612))

    private init(objectCoordinateEncoding: String,
                 worldCoordinateEncoding: String,
                 objectMappingScale: SIMD2<Float>,
                 objectMappingRotationRadians: Float,
                 fineScanScale: Float,
                 teeJoinFromRange: SIMD2<Float>,
                 teeJoinToRange: SIMD2<Float>,
                 teeJoinColor0: SIMD4<Float>,
                 teeJoinColor1: SIMD4<Float>,
                 broadNoiseScale: Float,
                 broadNoiseDetail: Float,
                 broadNoiseRoughness: Float,
                 broadNoiseLacunarity: Float,
                 broadNoiseDistortion: Float,
                 broadTone0Position: Float,
                 broadTone0: SIMD4<Float>,
                 broadTone1Position: Float,
                 broadTone1: SIMD4<Float>,
                 mowingWaveScale: Float,
                 mowingWaveDistortion: Float,
                 mowingMixFactor: Float,
                 mowingTone0Position: Float,
                 mowingTone0: SIMD4<Float>,
                 mowingTone1Position: Float,
                 mowingTone1: SIMD4<Float>,
                 ambientOcclusionMixFactor: Float,
                 scanFromRange: SIMD2<Float>,
                 scanToRange: SIMD2<Float>,
                 roughnessFromRange: SIMD2<Float>,
                 roughnessToRange: SIMD2<Float>,
                 heightFromRange: SIMD2<Float>,
                 heightToRange: SIMD2<Float>,
                 bump: SIMD3<Float>) {
        self.objectCoordinateEncoding = objectCoordinateEncoding
        self.worldCoordinateEncoding = worldCoordinateEncoding
        self.objectMappingScale = objectMappingScale
        self.objectMappingRotationRadians = objectMappingRotationRadians
        self.fineScanScale = fineScanScale
        self.teeJoinFromRange = teeJoinFromRange
        self.teeJoinToRange = teeJoinToRange
        self.teeJoinColor0 = teeJoinColor0
        self.teeJoinColor1 = teeJoinColor1
        self.broadNoiseScale = broadNoiseScale
        self.broadNoiseDetail = broadNoiseDetail
        self.broadNoiseRoughness = broadNoiseRoughness
        self.broadNoiseLacunarity = broadNoiseLacunarity
        self.broadNoiseDistortion = broadNoiseDistortion
        self.broadTone0Position = broadTone0Position
        self.broadTone0 = broadTone0
        self.broadTone1Position = broadTone1Position
        self.broadTone1 = broadTone1
        self.mowingWaveScale = mowingWaveScale
        self.mowingWaveDistortion = mowingWaveDistortion
        self.mowingMixFactor = mowingMixFactor
        self.mowingTone0Position = mowingTone0Position
        self.mowingTone0 = mowingTone0
        self.mowingTone1Position = mowingTone1Position
        self.mowingTone1 = mowingTone1
        self.ambientOcclusionMixFactor = ambientOcclusionMixFactor
        self.scanFromRange = scanFromRange
        self.scanToRange = scanToRange
        self.roughnessFromRange = roughnessFromRange
        self.roughnessToRange = roughnessToRange
        self.heightFromRange = heightFromRange
        self.heightToRange = heightToRange
        self.bump = bump
    }
}

/// Minimal decoded projection of the producer's sourceRoleContract. The
/// remaining active-socket graph stays in the retained evidence; these pins
/// are the only fields required to bind this runtime material to that graph.
public struct RangeBakedSourceRoleContract: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let sourceMaterialName: String
    public let sourceCaptureSHA256: String

    public init(schemaVersion: String = "Native29SourceRoleContractV1",
                sourceMaterialName: String,
                sourceCaptureSHA256: String) {
        self.schemaVersion = schemaVersion
        self.sourceMaterialName = sourceMaterialName
        self.sourceCaptureSHA256 = sourceCaptureSHA256
    }
}

/// Source identity and arithmetic for the one recovered Tee material. This
/// is an admission authority, not a candidate-appearance qualification.
public enum RangeGrassTeeLiveAuthority {
    public static let materialID = "mat-grass-tee-0046-sourcepbr-live-domain-v2"
    public static let modelResourceID = "model-prototype-75fc32de130ae2b8"
    public static let prototypeID = "prototype-75fc32de130ae2b8"
    public static let ownerInstanceID = "obj-pass16-rearpathshoulder-2247"
    public static let sourceMasterSHA256 = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
    public static let sourceCaptureSHA256 = "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7"
    public static let meshbinSHA256 = "d3e83662c9ad69a103377debb9258f079c2723e001aaf332657efed9ff5410a5"
    public static let usdZSHA256 = "3142dfa9376fc101fd55ddbaa16513eeb8bf858383f5b4c21fcacf1adb3ba3c4"
    public static let modelResourcePath = "models/auxuv0_candidate/usdz/prototype-75fc32de130ae2b8.auxuv0.usdz"
    public static let sourceReceiptMarker = "source-receipt=grass_tee_serialized_consumer_receipt.json"
    public static let nativeImportedEntityName = "Prototype"
    public static let nativeImportedMaterialNames = [
        "slot_0000_Grass_Rough__0",
        "slot_0001_Grass_Fairway__1",
        "slot_0002_Grass_Tee__2"
    ]
    public static let nativeImportedPartIDs = ["MeshPart", "MeshPart[1]", "MeshPart[2]"]
    public static let nativeImportedPartTriangleCounts = [15114, 9555, 3823]
    public static let identityTransform = [Double](arrayLiteral: 1, 0, 0, 0,
                                                   0, 1, 0, 0,
                                                   0, 0, 1, 0,
                                                   0, 0, 0, 1)

    /// Authenticated by the bounded PC Blender metadata probe against the
    /// pinned source capture: MapRange FLOAT, LINEAR, clamp=true.
    public static let approvedTeeJoinSemantics: RangeGrassTeeJoinSemantics? =
        RangeGrassTeeJoinSemantics(interpolation: .linear, clamp: true)
    public static let sourceProgram = RangeGrassTeeLiveSourceProgram.recovered

    public static let expectedImageMap: [String: String] = [
        "baseColorResourceID": "floor-live-shared-98e09cd022a0c78f-baseColor",
        "floorHeight": "floor-grass-tee-height",
        "floorMicroAO": "floor-grass-tee-micro-ao",
        "floorMicroColor": "floor-grass-tee-micro-color",
        "floorMowingTone": "floor-grass-tee-macro-mowing-tone",
        "floorWorldPalette": "floor-grass-tee-macro-world-palette",
        "roughnessResourceID": "floor-grass-tee-micro-roughness"
    ]

    public static let expectedResourceSHA256ByID: [String: String] = [
        modelResourceID: usdZSHA256,
        "floor-live-shared-98e09cd022a0c78f-baseColor": "98e09cd022a0c78f0fdd876519f92fa57ad20bffabbaadbe455fe482a8fffb50",
        "floor-grass-tee-height": "dccbba3299a9b450b4e031a019734bca4ad8ac86b3b7cf33b7a312c195e69a91",
        "floor-grass-tee-micro-ao": "d63940666ef3117ae5f2e04fcfbefd3aff420b4546062a7d94bad8137a9c4771",
        "floor-grass-tee-micro-color": "98e09cd022a0c78f0fdd876519f92fa57ad20bffabbaadbe455fe482a8fffb50",
        "floor-grass-tee-macro-mowing-tone": "6f3574d41022adb1e23a11c4376a1d13ada31cda4d1f9edd9dfdf3caddb11944",
        "floor-grass-tee-macro-world-palette": "0b644b8e768de0c7a71ab09481a8f75a1478564e3c437e41e0b8e72af4d0f12d",
        "floor-grass-tee-micro-roughness": "0b62cac2a0f003dc351b502b1762182428af39518c436018c80178a6d12396c1"
    ]

    public static func isAdmissible(material: RangeBakedMaterial,
                                    modelResourceID: String,
                                    manifest: RangeBakedAssetManifest,
                                    teeJoinSemantics: RangeGrassTeeJoinSemantics? = approvedTeeJoinSemantics) -> Bool {
        guard let teeJoinSemantics,
              teeJoinSemantics == approvedTeeJoinSemantics,
              material.id == materialID,
              material.mode == .pbr,
              material.opacityMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "opaque",
              material.shaderRecipeID == nil,
              material.shaderContractID == nil,
              material.grassField == nil,
              material.floorField == nil,
              material.floorLive == nil,
              material.sourceMaterialRandomInvariant == nil,
              material.sourceCoordinateContract == nil,
              material.sourceImageGrade == nil,
              material.sourceGeneratedConstantBump == nil,
              material.sourceNormalMap == nil,
              material.sourceFourImagePBR == nil,
              material.mulchLinearDiagnostic == nil,
              material.sourceBunker == nil,
              material.sourceRampWeight == nil,
              material.sourceFloor == nil,
              material.mapResourceIDs == expectedImageMap,
              material.shaderProvenance?.contains(sourceReceiptMarker) == true,
              material.sourceRoleContract?.schemaVersion == "Native29SourceRoleContractV1",
              material.sourceRoleContract?.sourceMaterialName == "Grass_Tee",
              material.sourceRoleContract?.sourceCaptureSHA256.caseInsensitiveCompare(sourceCaptureSHA256) == .orderedSame,
              modelResourceID == self.modelResourceID,
              manifest.materials.filter({ $0.id == materialID }).count == 1,
              manifest.prototypes.filter({ $0.id == prototypeID }).count == 1,
              manifest.source.blendSHA256.caseInsensitiveCompare(sourceMasterSHA256) == .orderedSame,
              manifest.nativeToOPSCalibration == .nativeBlenderYLeftToOPSYRight,
              manifest.visualCoordinateSystem == "realityKitYUp",
              manifest.metersPerUnit == 1,
              manifest.axisTransformApplied,
              let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }),
              manifest.prototypes.filter({ $0.lods.contains(where: { $0.resourceID == self.modelResourceID }) }).count == 1,
              // This package stores the selected prototype's authenticated
              // mesh pin on the model resource's auxiliary-UV0 record below.
              // Preserve the optional prototype-level pin when a package
              // carries it, but do not reject the canonical package merely
              // because that redundant field is absent.
              (prototype.sourceMeshbinSHA256 == nil ||
               prototype.sourceMeshbinSHA256?.caseInsensitiveCompare(meshbinSHA256) == .orderedSame),
              prototype.materialBindings["slot2"] == materialID,
              prototype.lodMaterialBindings["native"]?["slot2"] == materialID,
              prototype.lods.contains(where: { $0.id == "native" && $0.resourceID == self.modelResourceID }),
              manifest.materials.contains(where: { $0 == material }),
              expectedResourceSHA256ByID.keys.allSatisfy({ resourceID in
                  manifest.resources.filter({ $0.id == resourceID }).count == 1
              }),
              let modelResource = manifest.resources.first(where: { $0.id == self.modelResourceID }),
              modelResource.kind == .model,
              modelResource.sha256.caseInsensitiveCompare(usdZSHA256) == .orderedSame,
              modelResource.path == modelResourcePath,
              modelResource.triangleCount == 28492,
              modelResource.uvNames == ["WorldXY", "UV0"],
              let auxiliary = modelResource.auxiliaryUV0,
              auxiliary.sourceUV0Present == false,
              auxiliary.textureLookupAllowed == false,
              auxiliary.geometryChanged == false,
              auxiliary.triangleVertexIndicesPreserved,
              auxiliary.triangleMaterialIndicesPreserved,
              auxiliary.sourceCornerNormalsCopied,
              auxiliary.sourceTriangleCount == 28492,
              auxiliary.outputTriangleCount == 28492,
              auxiliary.sourceMeshbinSHA256.caseInsensitiveCompare(meshbinSHA256) == .orderedSame else { return false }
        for (resourceID, expectedSHA) in expectedResourceSHA256ByID where resourceID != self.modelResourceID {
            guard let resource = manifest.resources.first(where: { $0.id == resourceID }),
                  resource.kind == .texture,
                  resource.sha256.caseInsensitiveCompare(expectedSHA) == .orderedSame else { return false }
        }
        let owners = manifest.cells.flatMap(\.instances).filter { $0.id == ownerInstanceID }
        let prototypeOwners = manifest.cells.flatMap(\.instances).filter { $0.prototypeID == prototypeID }
        guard owners.count == 1,
              prototypeOwners.count == 1,
              let owner = owners.first,
              owner.prototypeID == prototypeID,
              owner.lodID == "native",
              owner.transformColumnMajor == identityTransform,
              owner.lodTransformColumnMajorOverrides == nil else { return false }
        return true
    }

    public static func teeJoinFactor(worldX: Double,
                                     semantics: RangeGrassTeeJoinSemantics?) -> Double? {
        guard let semantics,
              worldX.isFinite,
              sourceProgram.teeJoinFromRange.x.isFinite,
              sourceProgram.teeJoinFromRange.y.isFinite,
              sourceProgram.teeJoinFromRange.x != sourceProgram.teeJoinFromRange.y else { return nil }
        let from = Double(sourceProgram.teeJoinFromRange.x)
        let to = Double(sourceProgram.teeJoinFromRange.y)
        var t = (worldX - from) / (to - from)
        guard t.isFinite else { return nil }
        if semantics.clamp { t = min(1, max(0, t)) }
        switch semantics.interpolation {
        case .linear:
            break
        case .stepped:
            guard semantics.steps > 0 else { return nil }
            t = floor(t * semantics.steps) / semantics.steps
        case .smoothstep:
            t = t * t * (3 - 2 * t)
        case .smootherstep:
            t = t * t * t * (t * (t * 6 - 15) + 10)
        }
        let output = Double(sourceProgram.teeJoinToRange.x) +
            t * (Double(sourceProgram.teeJoinToRange.y) - Double(sourceProgram.teeJoinToRange.x))
        return output.isFinite ? output : nil
    }

    public static func teeJoinPalette(worldX: Double,
                                      semantics: RangeGrassTeeJoinSemantics?) -> SIMD4<Float>? {
        guard let factor = teeJoinFactor(worldX: worldX, semantics: semantics), factor.isFinite else { return nil }
        let a = sourceProgram.teeJoinColor0
        let b = sourceProgram.teeJoinColor1
        let f = Float(factor)
        guard f.isFinite else { return nil }
        let output = a + (b - a) * f
        guard output.x.isFinite, output.y.isFinite, output.z.isFinite, output.w.isFinite else { return nil }
        return output
    }

    /// RealityKit's imported model position is Q-encoded. The captured
    /// owner frame is identity, so this is the complete source Native inverse
    /// used by both the world and Object consumers.
    public static func nativeWorldXYZ(fromRealityKit position: Vector3D) -> Vector3D {
        Vector3D(-position.z, -position.x, position.y)
    }

    /// Object-point mapping for the four micro image roles. No imported UV0
    /// lookup participates in this calculation.
    public static func microCoordinates(fromRealityKit position: Vector3D) -> SIMD2<Float> {
        let native = nativeWorldXYZ(fromRealityKit: position)
        let scale = sourceProgram.objectMappingScale
        let x = Float(native.x) * scale.x
        let y = Float(native.y) * scale.y
        let c = cos(sourceProgram.objectMappingRotationRadians)
        let s = sin(sourceProgram.objectMappingRotationRadians)
        return SIMD2((x * c - y * s) * sourceProgram.fineScanScale,
                     (x * s + y * c) * sourceProgram.fineScanScale)
    }

    public static func linearMap(_ value: Float,
                                 from: SIMD2<Float>,
                                 to: SIMD2<Float>,
                                 clamp: Bool = true) -> Float? {
        guard value.isFinite, from.x.isFinite, from.y.isFinite,
              to.x.isFinite, to.y.isFinite, from.x != from.y else { return nil }
        var t = (value - from.x) / (from.y - from.x)
        if clamp { t = min(1, max(0, t)) }
        let result = to.x + t * (to.y - to.x)
        return result.isFinite ? result : nil
    }

    public static func scan(value: Float) -> Float? {
        linearMap(value, from: sourceProgram.scanFromRange, to: sourceProgram.scanToRange)
    }

    public static func roughness(value: Float) -> Float? {
        linearMap(value, from: sourceProgram.roughnessFromRange, to: sourceProgram.roughnessToRange)
    }

    public static func height(value: Float) -> Float? {
        linearMap(value, from: sourceProgram.heightFromRange, to: sourceProgram.heightToRange)
    }

    public static func ambientOcclusion(sample: Float) -> Float? {
        guard sample.isFinite else { return nil }
        let result = 1 + (sample - 1) * sourceProgram.ambientOcclusionMixFactor
        return result.isFinite ? result : nil
    }

    public static func ramp(value: Float,
                            firstPosition: Float,
                            first: SIMD4<Float>,
                            secondPosition: Float,
                            second: SIMD4<Float>) -> SIMD4<Float>? {
        guard value.isFinite, firstPosition.isFinite, secondPosition.isFinite,
              firstPosition != secondPosition else { return nil }
        let t = min(1, max(0, (value - firstPosition) / (secondPosition - firstPosition)))
        return first + (second - first) * t
    }
}

/// Immutable, per-manifest projection of the Tee authority used by the
/// RealityKit loader.  `isAdmissible` remains the complete source contract
/// and is evaluated once here; repeated cache/variant lookups compare the
/// current material value and perform O(1) resource membership instead of
/// rescanning every prototype, LOD, resource and instance in the manifest.
/// No admission decision is shared across manifests or loader generations.
public struct RangeGrassTeeLiveAuthorityContext: Equatable, Sendable {
    private let canonicalMaterial: RangeBakedMaterial?
    private let canonicalManifestAdmission: Bool
    private let teeBindingsByResource: [String: [[String: String]]]
    private let hasUniqueCanonicalConsumer: Bool

    public init(manifest: RangeBakedAssetManifest) {
        let canonical = manifest.materials.first { $0.id == RangeGrassTeeLiveAuthority.materialID }
        self.canonicalMaterial = canonical

        var bindingsByResource: [String: [[String: String]]] = [:]
        for prototype in manifest.prototypes {
            for lod in prototype.lods {
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                guard bindings.values.contains(RangeGrassTeeLiveAuthority.materialID) else { continue }
                bindingsByResource[lod.resourceID, default: []].append(bindings)
            }
        }
        self.teeBindingsByResource = bindingsByResource
        let canonicalBindings = bindingsByResource[RangeGrassTeeLiveAuthority.modelResourceID] ?? []
        // Uniqueness is scoped to the selected canonical resource. The
        // Authored noncanonical Tee declarations must not invalidate the
        // canonical live3D authority merely because they reuse the material
        // record.
        self.hasUniqueCanonicalConsumer = canonicalBindings.count == 1
        if let canonical {
            self.canonicalManifestAdmission = RangeGrassTeeLiveAuthority.isAdmissible(
                material: canonical,
                modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
                manifest: manifest)
        } else {
            // A manifest without Grass_Tee is a no-op only when it also has
            // no authored Tee consumer. A dangling Tee binding must fail
            // closed, including when a stale variant was warmed earlier.
            self.canonicalManifestAdmission = bindingsByResource.isEmpty
        }
    }

    /// Whether this resource has an authored Tee consumer. Non-Tee resources
    /// intentionally return true from `admits` so their existing material
    /// paths do not pay or inherit the Tee authority gate.
    public func hasTeeConsumer(resourceID: String) -> Bool {
        teeBindingsByResource[resourceID] != nil
    }

    /// Whether a resource is the authenticated native-import model selected by
    /// the Tee source contract. Other authored models may legitimately reuse
    /// the Grass_Tee material record (for example a receiver/caster surface),
    /// but they are not witnesses for this model's RealityKit slot proof.
    public func isCanonicalModelResource(resourceID: String) -> Bool {
        resourceID == RangeGrassTeeLiveAuthority.modelResourceID
    }

    /// The immutable authored bindings are used only to select the native
    /// import witness cache key. The returned dictionaries are value copies.
    public func teeBindings(resourceID: String) -> [[String: String]] {
        teeBindingsByResource[resourceID] ?? []
    }

    /// Fast resource-only gate for loader cache fences. The manifest and its
    /// selected material are immutable for this context; the constructor
    /// performs the exact record check again when it creates a new material.
    public func admits(resourceID: String) -> Bool {
        guard !teeBindingsByResource.isEmpty else { return true }
        guard canonicalMaterial != nil else { return false }
        guard hasTeeConsumer(resourceID: resourceID) else { return true }
        if resourceID == RangeGrassTeeLiveAuthority.modelResourceID {
            return hasUniqueCanonicalConsumer && canonicalManifestAdmission
        }
        // Other authored Tee declarations are not runtime witnesses for the
        // selected model. They remain explicitly unsupported and fail closed
        // if a caller attempts to load them.
        return false
    }

    /// Fast admission seam used immediately before a material/template cache
    /// lookup. The material equality check keeps a mutated record from using
    /// an older validated context, while the context identity remains tied to
    /// this loader's one immutable manifest.
    public func admits(material: RangeBakedMaterial,
                       modelResourceID: String) -> Bool {
        // This overload is called only for a Grass_Tee material record. Unlike
        // the resource-only fence, it must never early-accept an unbound or
        // noncanonical model. That keeps the source/frame/material contract
        // closed even if a caller supplies a record outside the authored
        // resource closure.
        guard modelResourceID == RangeGrassTeeLiveAuthority.modelResourceID,
              let canonicalMaterial,
              hasUniqueCanonicalConsumer,
              canonicalManifestAdmission,
              material == canonicalMaterial else { return false }
        return true
    }
}

/// Generation-scoped key used by the app's native-import witness memo.  A
/// replacement or retirement must advance the generation before any new
/// witness can be cached; this key is deliberately value-only so its
/// lifecycle can be regression-tested without importing RealityKit entities.
public struct RangeGrassTeeNativeImportMemoKey: Hashable, Sendable {
    public let resourceID: String
    public let rawEntityIdentity: UInt64
    public let generation: UInt64

    public init(resourceID: String,
                rawEntityIdentity: UInt64,
                generation: UInt64) {
        self.resourceID = resourceID
        self.rawEntityIdentity = rawEntityIdentity
        self.generation = generation
    }
}

/// Small value cache for one loader generation.  It has no cross-loader or
/// cross-resource fallback and exposes only the invalidation operation used
/// when a raw RealityKit entity is replaced or retired.
public struct RangeGrassTeeNativeImportMemo<Value> {
    private var values: [RangeGrassTeeNativeImportMemoKey: Value] = [:]

    public init() {}

    public func value(for key: RangeGrassTeeNativeImportMemoKey) -> Value? {
        values[key]
    }

    public mutating func insert(_ value: Value,
                                for key: RangeGrassTeeNativeImportMemoKey) {
        values[key] = value
    }

    public mutating func invalidate(resourceID: String) {
        values = values.filter { $0.key.resourceID != resourceID }
    }

    public var count: Int { values.count }
}
