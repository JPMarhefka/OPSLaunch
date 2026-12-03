// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceFourImageError: Error, Equatable, Sendable {
    case invalid(String)
    case missingAuthority
    case authorityMismatch(String)
    case missingLease(String)
}

/// Source operation/coordinate declaration. Independent compiled context pins
/// authenticate its material, model, slot and owner correspondence.
public struct RangeSourceFourImagePBRBinding: Codable, Equatable, Sendable {
    public let schemaVersion, normalStrengthBits: UInt32
    public let colorToFloatWeightBits: [UInt32]
    public let sourceImageUVIndex, nativeImageUVIndex, sourceNormalUVIndex, nativeNormalUVIndex: UInt32
    public let normalSpace, normalBase, normalConvention, framePolicy, samplerPolicy: String
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, normalStrengthBits, colorToFloatWeightBits, sourceImageUVIndex, nativeImageUVIndex, sourceNormalUVIndex, nativeNormalUVIndex
        case normalSpace, normalBase, normalConvention, framePolicy, samplerPolicy
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion); normalStrengthBits = try c.decode(UInt32.self, forKey: .normalStrengthBits)
        colorToFloatWeightBits = try c.decode([UInt32].self, forKey: .colorToFloatWeightBits)
        sourceImageUVIndex = try c.decode(UInt32.self, forKey: .sourceImageUVIndex); nativeImageUVIndex = try c.decode(UInt32.self, forKey: .nativeImageUVIndex)
        sourceNormalUVIndex = try c.decode(UInt32.self, forKey: .sourceNormalUVIndex); nativeNormalUVIndex = try c.decode(UInt32.self, forKey: .nativeNormalUVIndex)
        normalSpace = try c.decode(String.self, forKey: .normalSpace); normalBase = try c.decode(String.self, forKey: .normalBase)
        normalConvention = try c.decode(String.self, forKey: .normalConvention); framePolicy = try c.decode(String.self, forKey: .framePolicy)
        samplerPolicy = try c.decode(String.self, forKey: .samplerPolicy)
    }
}

public enum RangeSourceFourImagePBRContract {
    public static let recipeID = "sourceFilteredFourImagePBRV1"
    public static let contractID = "Native29SourceFilteredFourImagePBRContractV1"
    public static let resourceRoles = ["baseColorResourceID", "normalResourceID", "roughnessResourceID", "metallicResourceID"]
    public static let weightBits: [UInt32] = [1046068752,1060574547,1033099722]
    static func require(_ b: Bool, _ why: String) throws { if !b { throw RangeSourceFourImageError.invalid(why) } }
    public static func validate(_ b: RangeSourceFourImagePBRBinding) throws {
        try require(b.schemaVersion == 1 && b.normalStrengthBits == 1065353216 && b.colorToFloatWeightBits == weightBits &&
            [b.sourceImageUVIndex,b.nativeImageUVIndex,b.sourceNormalUVIndex,b.nativeNormalUVIndex].allSatisfy { $0 == 0 } &&
            b.normalSpace == "TANGENT" && b.normalBase == "DISPLACED" && b.normalConvention == "OPENGL" &&
            b.framePolicy == "nativeUV0TangentV1" && b.samplerPolicy == "repeatLinearMipLinearAniso4V1", "four-image-operation")
    }
    static func resources(maps: [String:String], byID: [String:RangeBakedResource]) throws -> [RangeBakedResource] {
        try require(Set(maps.keys) == Set(resourceRoles) && Set(maps.values).count == 4, "exact-four-maps")
        return try resourceRoles.enumerated().map { index, role in
            guard let id = maps[role], let r = byID[id], let p = r.suppliedTextureMips else { throw RangeSourceFourImageError.invalid("four-image-resource:\(role)") }
            try RangeSuppliedTextureContract.validate(resource: r)
            try require(p.interpretation == (index == 0 ? "linearDisplayP3D65" : "sourceNonColorRGB"), "four-image-role:\(role)")
            return r
        }
    }
    public static func validate(material m: RangeBakedMaterial, resourcesByID: [String:RangeBakedResource]) throws {
        guard m.shaderRecipeID == recipeID, m.shaderContractID == contractID, let b = m.sourceFourImagePBR,
              m.mode == .pbr, m.opacityMode == "opaque", m.doubleSided == true,
              m.mulchLinearDiagnostic == nil, m.sourceNormalMap == nil, m.sourceImageGrade == nil, m.sourceCoordinateContract == nil,
              m.textureCoordinates?.isEmpty ?? true, m.grassField == nil, m.floorField == nil, m.floorLive == nil,
              m.sourceMaterialRandomInvariant == nil else { throw RangeSourceFourImageError.invalid("four-image-recipe") }
        try validate(b); _ = try resources(maps: m.mapResourceIDs, byID: resourcesByID)
        // Linked-map defaults remain source provenance only; the constructor
        // binds unit scales/untinted color and never multiplies these values.
        let s=m.scalarParameters
        let keys:Set<String> = ["Alpha","Base Color.a","Base Color.r","Base Color.g","Base Color.b","Metallic","Roughness","Normal.x","Normal.y","Normal.z"]
        try require(Set(s.keys)==keys && s.values.allSatisfy(\.isFinite) && s["Alpha"]==1 && s["Base Color.a"]==1 && ["Normal.x","Normal.y","Normal.z"].allSatisfy { s[$0]==0 }, "four-image-source-defaults")
    }
}

public enum RangeSourceFourImagePBRCanonical {
    public static func bytes(binding: RangeSourceFourImagePBRBinding?, mapResourceIDs: [String:String], resourcesByID: [String:RangeBakedResource]) throws -> Data {
        guard let b=binding else { return Data() }; try RangeSourceFourImagePBRContract.validate(b)
        let resources=try RangeSourceFourImagePBRContract.resources(maps: mapResourceIDs, byID: resourcesByID)
        var w=RangeFourImageWriter();try w.string("Native29SourceFourImagePBRCanonicalV1")
        w.uint(b.schemaVersion);w.uint(b.normalStrengthBits);b.colorToFloatWeightBits.forEach { w.uint($0) }
        for n in [b.sourceImageUVIndex,b.nativeImageUVIndex,b.sourceNormalUVIndex,b.nativeNormalUVIndex] { w.uint(n) }
        for s in [b.normalSpace,b.normalBase,b.normalConvention,b.framePolicy,b.samplerPolicy] { try w.string(s) }
        for (role,r) in zip(RangeSourceFourImagePBRContract.resourceRoles,resources) {
            for s in [role,r.id,r.sha256,r.semantic!,r.colorSpace!,r.format!,RangeTextureDecodeContract.containerExtension(for:r)] { try w.string(s) }
            for n in [r.width!,r.height!,r.mipLevels!,r.channels!] { w.uint(UInt32(n)) }
            try w.bytes(RangeSuppliedTextureContract.canonicalBytes(r.suppliedTextureMips))
        }
        return w.data
    }
    public static func modelDigest(_ resource: RangeBakedResource) throws -> String {
        var w=RangeFourImageWriter();try w.string("Native29SourceFourImageModelCanonicalV1");try w.string(resource.id);try w.string(resource.sha256)
        return RangeCanonicalWire.sha256Hex(w.data)
    }
}

public struct RangeResolvedSourceFourImagePBR: Equatable, Sendable {
    public let material: RangeBakedMaterial
    public let binding: RangeSourceFourImagePBRBinding
    public let canonicalBytes: Data
    public let digest, materialClosureDigest: String
    public let resources: [RangeBakedResource]
    fileprivate let models: [String:RangeBakedResource]
    fileprivate let authorityRevision: String
    public var requiredResourceIDs: Set<String> { Set(resources.map(\.id)) }
    public var modelResourceIDs: Set<String> { Set(models.keys) }
    public func requireLeases(_ leased: Set<String>) throws {
        for id in requiredResourceIDs.sorted() where !leased.contains(id) { throw RangeSourceFourImageError.missingLease(id) }
    }
    public func variantIdentity(modelResourceID: String) throws -> String {
        guard let model=models[modelResourceID] else { throw RangeSourceFourImageError.invalid("uncovered-model:\(modelResourceID)") }
        return "\(materialClosureDigest):\(try RangeSourceFourImagePBRCanonical.modelDigest(model))"
    }
}

/// No public initializer or Codable minting. Only a separately pinned context
/// may create a production capability; internal tests use their own fixtures.
public struct RangeSourceFourImagePBRAuthority: Sendable {
    let revision, manifestSHA256, physicsSHA256, contractSHA256, closureSHA256, sourceObservationSHA256, sourceJoinSHA256: String
    let admittedManifest: RangeBakedAssetManifest
    let materialClosureDigests: [String:String]
    public func prepare(manifest: RangeBakedAssetManifest) throws -> [String:RangeResolvedSourceFourImagePBR] {
        guard manifest == admittedManifest else { throw RangeSourceFourImageError.authorityMismatch("candidate-manifest") }
        let byID=Dictionary(uniqueKeysWithValues:manifest.resources.map { ($0.id,$0) });var result:[String:RangeResolvedSourceFourImagePBR]=[:]
        for m in manifest.materials where m.sourceFourImagePBR != nil || m.shaderRecipeID == RangeSourceFourImagePBRContract.recipeID {
            try RangeSourceFourImagePBRContract.validate(material:m,resourcesByID:byID)
            let closure=m.sourceMaterialClosureDigest(resourcesByID:byID)
            guard materialClosureDigests[m.id]==closure else { throw RangeSourceFourImageError.authorityMismatch(m.id) }
            let ids=RangeSourceImageGradeResolver.modelCoverage(materialID:m.id,manifest:manifest);try RangeSourceFourImagePBRContract.require(!ids.isEmpty,"four-image-model-coverage")
            var models:[String:RangeBakedResource]=[:]
            for id in ids {
                guard let r=byID[id],r.kind == .model,RangeSuppliedTextureContract.hash(r.sha256),r.auxiliaryUV0 == nil,r.roofFrame == nil else { throw RangeSourceFourImageError.invalid("four-image-model:\(id)") }
                models[id]=r
            }
            let b=m.sourceFourImagePBR!,bytes=try RangeSourceFourImagePBRCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:byID)
            result[m.id] = .init(material:m,binding:b,canonicalBytes:bytes,digest:RangeCanonicalWire.sha256Hex(bytes),materialClosureDigest:closure,resources:try RangeSourceFourImagePBRContract.resources(maps:m.mapResourceIDs,byID:byID),models:models,authorityRevision:revision)
        }
        guard Set(result.keys)==Set(materialClosureDigests.keys) else { throw RangeSourceFourImageError.authorityMismatch("material-coverage") }
        return result
    }
}
