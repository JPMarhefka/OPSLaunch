// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Graph-reachable AO is numerically inactive only under this exact policy.
/// Its payload hash remains provenance, never an effective texture lease.
public struct RangeSourceBunkerAOIdentity: Codable, Equatable, Sendable {
    public let nodeIndex, factorBits: UInt32
    public let factorLinked, useClamp, mute: Bool
    public let blendType, provenancePayloadSHA256: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case nodeIndex, factorBits, factorLinked, useClamp, mute, blendType, provenancePayloadSHA256 }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        nodeIndex = try c.decode(UInt32.self, forKey: .nodeIndex); factorBits = try c.decode(UInt32.self, forKey: .factorBits)
        factorLinked = try c.decode(Bool.self, forKey: .factorLinked); useClamp = try c.decode(Bool.self, forKey: .useClamp); mute = try c.decode(Bool.self, forKey: .mute)
        blendType = try c.decode(String.self, forKey: .blendType); provenancePayloadSHA256 = try c.decode(String.self, forKey: .provenancePayloadSHA256)
    }
}

public struct RangeSourceBunkerModelBinding: Codable, Equatable, Sendable {
    public let resourceID, sourceResourceID, prototypeID, ownerID: String
    public let slot, cornerCount: UInt32
    public let frameIdentity: RangeSourceBunkerFrameIdentity
    private enum CodingKeys: String, CodingKey, CaseIterable { case resourceID, sourceResourceID, prototypeID, ownerID, slot, cornerCount, frameIdentity }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        resourceID = try c.decode(String.self, forKey: .resourceID); sourceResourceID = try c.decode(String.self, forKey: .sourceResourceID)
        prototypeID = try c.decode(String.self, forKey: .prototypeID); ownerID = try c.decode(String.self, forKey: .ownerID)
        slot = try c.decode(UInt32.self, forKey: .slot); cornerCount = try c.decode(UInt32.self, forKey: .cornerCount)
        frameIdentity = try c.decode(RangeSourceBunkerFrameIdentity.self, forKey: .frameIdentity)
    }
}

/// Strict source-operation declaration, not self-authenticating source authority.
/// Exact child/context pins authenticate all model, owner and source relations.
public struct RangeSourceBunkerMapRangePolicy: Codable, Equatable, Sendable {
    public let dataType, interpolation: String
    /// Ordered SlopeShade, DepthShade flags; required, never defaulted.
    public let clamp: [Bool]
    private enum CodingKeys: String, CodingKey, CaseIterable { case dataType, interpolation, clamp }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        dataType = try c.decode(String.self, forKey: .dataType); interpolation = try c.decode(String.self, forKey: .interpolation)
        clamp = try c.decode([Bool].self, forKey: .clamp)
    }
}

public struct RangeSourceBunkerBinding: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let sourceGraphSHA256, sourceFramePolicy, coordinatePolicy, samplerPolicy: String
    public let proceduralApproximation, colorPolicy, luminanceApproximation, brdfApproximation: String
    public let mapRangePolicy: RangeSourceBunkerMapRangePolicy
    public let operationBits: [String: [UInt32]]
    public let aoIdentity: RangeSourceBunkerAOIdentity
    public let models: [RangeSourceBunkerModelBinding]
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, sourceGraphSHA256, sourceFramePolicy, coordinatePolicy, samplerPolicy, mapRangePolicy, proceduralApproximation, colorPolicy, luminanceApproximation, brdfApproximation, operationBits, aoIdentity, models }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        sourceGraphSHA256 = try c.decode(String.self, forKey: .sourceGraphSHA256)
        sourceFramePolicy = try c.decode(String.self, forKey: .sourceFramePolicy); coordinatePolicy = try c.decode(String.self, forKey: .coordinatePolicy)
        samplerPolicy = try c.decode(String.self, forKey: .samplerPolicy); mapRangePolicy = try c.decode(RangeSourceBunkerMapRangePolicy.self, forKey: .mapRangePolicy)
        proceduralApproximation = try c.decode(String.self, forKey: .proceduralApproximation); colorPolicy = try c.decode(String.self, forKey: .colorPolicy)
        luminanceApproximation = try c.decode(String.self, forKey: .luminanceApproximation); brdfApproximation = try c.decode(String.self, forKey: .brdfApproximation)
        operationBits = try c.decode([String:[UInt32]].self, forKey: .operationBits)
        aoIdentity = try c.decode(RangeSourceBunkerAOIdentity.self, forKey: .aoIdentity); models = try c.decode([RangeSourceBunkerModelBinding].self, forKey: .models)
    }
}

public enum RangeSourceBunkerContract {
    public static let recipeID = "sourceFrameBunkerDiagnosticV1"
    public static let contractID = "Native29SourceFrameBunkerContractV1"
    public static let lodID = "source-frame-bunker-pb-v1"
    public static let resourceRoles = ["baseColorResourceID", "normalResourceID", "roughnessResourceID", "heightResourceID"]
    public static let sourceGraphSHA256 = "bb448e35caf6f4a3f470b0404f3412b470b3b57c1dada7ab273ca251bc6a0182"
    /// Captured Float32 source values. Dictionary order is not canonical order.
    public static let operationBits: [String:[UInt32]] = {
        let values: [String:[Float]] = [
            "objectScale":[0.82,0.82,1], "objectLocation":[0,0,0], "objectRotation":[0,0,0],
            "tintFactor":[0.42], "tintRGB":[1,0.88,0.68], "surfaceFactor":[0.28],
            "normalStrength":[0.35], "bump":[0.1,0.005,0.1], "heightFactor":[0.38],
            "grainNoise":[24,4,0.68,2,0], "rakeWave":[3,7,2,3,0.5,0], "rakeFactor":[0.1],
            "grainRamp0":[0,0.62,0.46,0.27,1], "grainRamp1":[1,1,0.86,0.64,1],
            "slopeRange":[0.9,0.999,0.62,1], "depthRange":[-0.16,0.44,0.64,1],
            "slopeFactor":[1], "depthFactor":[1], "sourceIORSpecular":[1.5,0.5]]
        var result = values.mapValues { $0.map(\.bitPattern) }
        result["colorToFloatWeights"] = RangeMulchLinearDiagnosticContract.weightBits
        return result
    }()
    static func require(_ condition: Bool, _ why: String) throws {
        if !condition { throw RangeSourceBunkerError.invalid(why) }
    }
    public static func validate(_ b: RangeSourceBunkerBinding) throws {
        try require(b.schemaVersion == 1 && b.sourceGraphSHA256 == sourceGraphSHA256 && b.operationBits == operationBits,
                    "bunker-source-operations")
        try require(b.sourceFramePolicy == "savedStaticIdentitySmoothCornerDisplacedOpenGLV1" &&
            b.coordinatePolicy == "sourceObjectXYLiteralGeneratedWorldV1" && b.samplerPolicy == "repeatLinearMipLinearAniso4V1" &&
            b.mapRangePolicy.dataType == "FLOAT" && b.mapRangePolicy.interpolation == "LINEAR" && b.mapRangePolicy.clamp.count == 2 &&
            b.proceduralApproximation == "nativeNoiseRasterBumpV1" && b.colorPolicy == "sourceBViaPinnedP3InverseV1" &&
            b.luminanceApproximation == "priorSameBuildRGBToYCalibrationV1" && b.brdfApproximation == "nativeDefaultPBRV1", "bunker-policies")
        let a = b.aoIdentity
        try require(a.nodeIndex == 18 && a.factorBits == 0 && !a.factorLinked && !a.useClamp && !a.mute &&
            a.blendType == "MULTIPLY" && RangeSuppliedTextureContract.hash(a.provenancePayloadSHA256), "bunker-ao-identity")
        try require(!b.models.isEmpty && b.models.count <= 128 && Set(b.models.map(\.resourceID)).count == b.models.count &&
            Set(b.models.map(\.ownerID)).count == b.models.count && Set(b.models.map(\.prototypeID)).count == b.models.count, "bunker-model-coverage")
        for m in b.models {
            try require([m.resourceID,m.sourceResourceID,m.prototypeID,m.ownerID].allSatisfy { !$0.isEmpty } &&
                m.resourceID != m.sourceResourceID && m.slot == 0 && m.cornerCount > 0 && m.cornerCount <= 1_000_000 && m.cornerCount % 3 == 0 &&
                [m.frameIdentity.sourceJoinSHA256,m.frameIdentity.sourceFrameSHA256,m.frameIdentity.generatedSHA256].allSatisfy(RangeSuppliedTextureContract.hash), "bunker-model-binding")
        }
    }
    static func resources(maps: [String:String], byID: [String:RangeBakedResource]) throws -> [RangeBakedResource] {
        try require(Set(maps.keys) == Set(resourceRoles) && Set(maps.values).count == 4, "bunker-four-active-maps")
        return try resourceRoles.enumerated().map { index, role in
            guard let id = maps[role], let r = byID[id], let p = r.suppliedTextureMips else { throw RangeSourceBunkerError.invalid("bunker-resource:\(role)") }
            try RangeSuppliedTextureContract.validate(resource:r)
            try require(p.interpretation == (index == 0 ? "linearDisplayP3D65" : "sourceNonColorRGB"), "bunker-resource-role:\(role)")
            return r
        }
    }
    public static func validate(material m: RangeBakedMaterial, resourcesByID: [String:RangeBakedResource]) throws {
        guard m.shaderRecipeID == recipeID, m.shaderContractID == contractID, let b = m.sourceBunker,
              m.mode == .pbr, m.opacityMode == "opaque", m.doubleSided == true,
              m.sourceImageGrade == nil, m.sourceNormalMap == nil, m.sourceFourImagePBR == nil, m.mulchLinearDiagnostic == nil,
              m.sourceCoordinateContract == nil, m.textureCoordinates?.isEmpty ?? true,
              m.grassField == nil, m.floorField == nil, m.floorLive == nil, m.sourceMaterialRandomInvariant == nil else {
            throw RangeSourceBunkerError.invalid("bunker-recipe")
        }
        try validate(b); _ = try resources(maps:m.mapResourceIDs,byID:resourcesByID)
        // Source linked defaults are provenance; the constructor uses maps and
        // source operations, unit roughness, constant metal0 and opacity1.
        try require(m.scalarParameters.values.allSatisfy(\.isFinite) &&
            Set(m.scalarParameters.keys) == ["Alpha","Metallic"] && m.scalarParameters["Alpha"] == 1 && m.scalarParameters["Metallic"] == 0,
            "bunker-native-constants")
    }
}

public enum RangeSourceBunkerCanonical {
    private static func modelBinding(_ b: RangeSourceBunkerModelBinding, into w: inout RangeFourImageWriter) throws {
        for s in [b.resourceID,b.sourceResourceID,b.prototypeID,b.ownerID] { try w.string(s) }
        w.uint(b.slot); w.uint(b.cornerCount)
        for s in [b.frameIdentity.sourceJoinSHA256,b.frameIdentity.sourceFrameSHA256,b.frameIdentity.generatedSHA256] { try w.string(s) }
    }
    public static func bytes(binding: RangeSourceBunkerBinding?, mapResourceIDs: [String:String], resourcesByID: [String:RangeBakedResource]) throws -> Data {
        guard let b=binding else { return Data() }
        try RangeSourceBunkerContract.validate(b)
        let resources=try RangeSourceBunkerContract.resources(maps:mapResourceIDs,byID:resourcesByID)
        var w=RangeFourImageWriter();try w.string("Native29SourceFrameBunkerCanonicalV1");w.uint(b.schemaVersion)
        for s in [b.sourceGraphSHA256,b.sourceFramePolicy,b.coordinatePolicy,b.samplerPolicy,
                  b.mapRangePolicy.dataType,b.mapRangePolicy.interpolation,b.proceduralApproximation,
                  b.colorPolicy,b.luminanceApproximation,b.brdfApproximation] { try w.string(s) }
        b.mapRangePolicy.clamp.forEach { w.uint($0 ? 1:0) }
        w.uint(UInt32(b.operationBits.count))
        for key in RangeCanonicalWire.utf8Sorted(Array(b.operationBits.keys)) {
            try w.string(key);let words=b.operationBits[key]!;w.uint(UInt32(words.count));words.forEach { w.uint($0) }
        }
        let a=b.aoIdentity
        w.uint(a.nodeIndex);w.uint(a.factorBits)
        for flag in [a.factorLinked,a.useClamp,a.mute] { w.uint(flag ? 1:0) }
        try w.string(a.blendType);try w.string(a.provenancePayloadSHA256)
        w.uint(UInt32(b.models.count))
        for m in b.models.sorted(by:{RangeCanonicalWire.utf8OrdinalLess($0.resourceID,$1.resourceID)}) { try modelBinding(m,into:&w) }
        for (role,r) in zip(RangeSourceBunkerContract.resourceRoles,resources) {
            for s in [role,r.id,r.sha256,r.semantic!,r.colorSpace!,r.format!,RangeTextureDecodeContract.containerExtension(for:r)] { try w.string(s) }
            for n in [r.width!,r.height!,r.mipLevels!,r.channels!] { w.uint(UInt32(n)) }
            try w.bytes(RangeSuppliedTextureContract.canonicalBytes(r.suppliedTextureMips))
        }
        return w.data
    }
    public static func modelDigest(_ resource: RangeBakedResource, binding: RangeSourceBunkerModelBinding) throws -> String {
        try validateModel(resource,binding:binding)
        var w=RangeFourImageWriter();try w.string("Native29SourceFrameBunkerModelCanonicalV1")
        try modelBinding(binding,into:&w)
        for s in [resource.sha256,resource.path,resource.format!,resource.attributeContract!] { try w.string(s) }
        w.uint(UInt32(resource.triangleCount));w.uint(UInt32(resource.submissionCount))
        let cost=UInt64(resource.estimatedDecodedBytes);w.uint(UInt32(truncatingIfNeeded:cost));w.uint(UInt32(cost>>32))
        return RangeCanonicalWire.sha256Hex(w.data)
    }
    static func validateModel(_ r: RangeBakedResource, binding b: RangeSourceBunkerModelBinding) throws {
        try RangeSourceBunkerContract.require(r.id==b.resourceID && r.kind == .model && RangeSuppliedTextureContract.hash(r.sha256) &&
            r.format=="application/x-native29-source-bunker-frame-v1" && r.attributeContract=="native29-source-bunker-corner112-v1" &&
            r.path.hasSuffix(".bunkerframe") && !r.path.hasPrefix("/") && !r.path.split(separator:"/").contains("..") && !r.path.contains("\\") &&
            r.dependencies.isEmpty && r.auxiliaryUV0==nil && r.roofFrame==nil && r.textureDecode==nil && r.suppliedTextureMips==nil &&
            r.scalarField==nil && r.turfSpatial==nil && r.turfOperationFields==nil && r.uvNames==nil &&
            b.cornerCount>0 && b.cornerCount<=1_000_000 && b.cornerCount%3==0 && r.triangleCount==Int(b.cornerCount/3) &&
            r.submissionCount==1 && r.estimatedDecodedBytes>=Int64(b.cornerCount)*116,"bunker-frame-resource")
    }
}

public struct RangeResolvedSourceBunkerMaterial: Equatable, Sendable {
    public let material: RangeBakedMaterial
    public let binding: RangeSourceBunkerBinding
    public let resources: [RangeBakedResource]
    public let canonicalBytes: Data
    public let digest, materialClosureDigest: String
    fileprivate let models: [String:RangeBakedResource]
    fileprivate let authorityIdentity: String
    public var requiredResourceIDs: Set<String> { Set(resources.map(\.id)) }
    public var modelResourceIDs: Set<String> { Set(models.keys) }
    public func requireLeases(_ leased: Set<String>) throws {
        for id in requiredResourceIDs.sorted() where !leased.contains(id) { throw RangeSourceBunkerError.missingLease(id) }
    }
    public func variantIdentity(modelResourceID: String) throws -> String {
        guard let r = models[modelResourceID], let b = binding.models.first(where: { $0.resourceID == modelResourceID }) else { throw RangeSourceBunkerError.invalid("uncovered-model") }
        return "\(materialClosureDigest):\(try RangeSourceBunkerCanonical.modelDigest(r,binding:b))"
    }
    public func preparationIdentity(modelResourceID: String) throws -> String {
        "\(authorityIdentity):\(try variantIdentity(modelResourceID: modelResourceID))"
    }
    public func readFrame(modelResourceID: String, supportsNativeTransport: Bool, read: () throws -> Data) throws -> RangeSourceBunkerFrame {
        guard supportsNativeTransport else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS:18) }
        _ = try variantIdentity(modelResourceID:modelResourceID)
        return try decodeFrame(read(), modelResourceID: modelResourceID)
    }
    public func decodeFrame(_ data: Data, modelResourceID: String) throws -> RangeSourceBunkerFrame {
        guard let r = models[modelResourceID], let b = binding.models.first(where: { $0.resourceID == modelResourceID }) else { throw RangeSourceBunkerError.invalid("uncovered-model") }
        return try RangeSourceBunkerFrame(data:data,sha256:r.sha256,identity:b.frameIdentity,cornerCount:Int(b.cornerCount))
    }
}

/// Internal construction only after independently compiled exact context pins.
/// JSON/hash assertions alone cannot create this immutable capability.
public struct RangeSourceBunkerAuthority: Sendable {
    let revision, manifestSHA256, physicsSHA256, contractSHA256, closureSHA256: String
    let admittedManifest: RangeBakedAssetManifest
    let materialClosureDigests: [String:String]
    public func prepare(manifest: RangeBakedAssetManifest) throws -> [String:RangeResolvedSourceBunkerMaterial] {
        guard manifest==admittedManifest else { throw RangeSourceBunkerError.authorityMismatch("candidate-manifest") }
        try RangeSourceBunkerContract.require(Set(manifest.resources.map(\.id)).count==manifest.resources.count &&
            Set(manifest.prototypes.map(\.id)).count==manifest.prototypes.count && Set(manifest.materials.map(\.id)).count==manifest.materials.count,"bunker-duplicate-identity")
        let byID=Dictionary(uniqueKeysWithValues:manifest.resources.map{($0.id,$0)})
        let prototypes=Dictionary(uniqueKeysWithValues:manifest.prototypes.map{($0.id,$0)})
        let owners=manifest.cells.flatMap(\.instances)
        let identity:[Double]=[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]
        var result:[String:RangeResolvedSourceBunkerMaterial]=[:]
        for m in manifest.materials where m.sourceBunker != nil || m.shaderRecipeID==RangeSourceBunkerContract.recipeID {
            try RangeSourceBunkerContract.validate(material:m,resourcesByID:byID)
            let closure=m.sourceMaterialClosureDigest(resourcesByID:byID)
            guard materialClosureDigests[m.id]==closure else { throw RangeSourceBunkerError.authorityMismatch(m.id) }
            let b=m.sourceBunker!
            try RangeSourceBunkerContract.require(RangeSourceImageGradeResolver.modelCoverage(materialID:m.id,manifest:manifest)==Set(b.models.map(\.resourceID)),"bunker-model-coverage")
            var models:[String:RangeBakedResource]=[:]
            for mb in b.models {
                guard let r=byID[mb.resourceID],let old=byID[mb.sourceResourceID],old.kind == .model,
                      let p=prototypes[mb.prototypeID] else { throw RangeSourceBunkerError.invalid("bunker-source-model") }
                try RangeSourceBunkerCanonical.validateModel(r,binding:mb)
                let selected=p.lods.filter{$0.resourceID==r.id}
                try RangeSourceBunkerContract.require(selected.count==1 && selected[0].id==RangeSourceBunkerContract.lodID &&
                    selected[0].minProjectedPixels==0 && selected[0].maxProjectedPixels==nil && selected[0].triangleCount==r.triangleCount &&
                    selected[0].textureTier=="mobile1k" && selected[0].profileIDs?.count==2 && Set(selected[0].profileIDs ?? [])==["performance","balanced"] &&
                    p.lodMaterialBindings[RangeSourceBunkerContract.lodID]==["slot0":m.id] && !p.materialBindings.values.contains(m.id) &&
                    p.lods.contains{$0.resourceID==old.id} && p.partitionedChildren==nil,"bunker-profile-slot")
                let placements=owners.filter{$0.prototypeID==p.id}
                try RangeSourceBunkerContract.require(placements.count==1 && placements[0].id==mb.ownerID &&
                    placements[0].transformColumnMajor==identity && (placements[0].lodTransformColumnMajorOverrides?.isEmpty ?? true),"bunker-source-owner")
                models[r.id]=r
            }
            let bytes=try RangeSourceBunkerCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:byID)
            result[m.id] = .init(material:m,binding:b,resources:try RangeSourceBunkerContract.resources(maps:m.mapResourceIDs,byID:byID),canonicalBytes:bytes,
                digest:RangeCanonicalWire.sha256Hex(bytes),materialClosureDigest:closure,models:models,
                authorityIdentity:[revision,manifestSHA256,physicsSHA256,contractSHA256,closureSHA256].joined(separator:":"))
        }
        guard Set(result.keys)==Set(materialClosureDigests.keys) else { throw RangeSourceBunkerError.authorityMismatch("material-coverage") }
        return result
    }
}
