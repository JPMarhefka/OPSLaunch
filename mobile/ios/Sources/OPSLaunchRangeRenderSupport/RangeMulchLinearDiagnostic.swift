// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeMulchLinearDiagnosticError: Error, Equatable, Sendable {
    case invalid(String)
    case missingAuthority
    case authorityMismatch(String)
    case missingLease(String)
}

/// Source operation/coordinate declaration. Independent compiled context pins
/// authenticate its material, model, slot and owner correspondence. The three
/// approximation policies are intentional and cannot imply source appearance.
public struct RangeMulchLinearDiagnosticBinding: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let multiplyFactorBits: UInt32
    public let multiplyTintBits: [UInt32]
    public let normalStrengthBits: UInt32
    public let objectXYScaleBits: UInt32
    public let colorToFloatWeightBits: [UInt32]
    public let nativeImageUVIndex: UInt32
    public let sourceNormalUVIndex: UInt32
    public let nativeNormalUVIndex: UInt32
    public let sourceImageRoute: String
    public let nativeImageRoute: String
    public let normalSpace: String
    public let normalBase: String
    public let normalConvention: String
    public let framePolicy: String
    public let samplerPolicy: String
    public let samplingApproximation: String
    public let luminanceApproximation: String
    public let brdfApproximation: String
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, multiplyFactorBits, multiplyTintBits, normalStrengthBits, objectXYScaleBits, colorToFloatWeightBits, nativeImageUVIndex, sourceNormalUVIndex, nativeNormalUVIndex, sourceImageRoute, nativeImageRoute, normalSpace, normalBase, normalConvention, framePolicy, samplerPolicy, samplingApproximation, luminanceApproximation, brdfApproximation
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        multiplyFactorBits = try c.decode(UInt32.self, forKey: .multiplyFactorBits)
        multiplyTintBits = try c.decode([UInt32].self, forKey: .multiplyTintBits)
        normalStrengthBits = try c.decode(UInt32.self, forKey: .normalStrengthBits)
        objectXYScaleBits = try c.decode(UInt32.self, forKey: .objectXYScaleBits)
        colorToFloatWeightBits = try c.decode([UInt32].self, forKey: .colorToFloatWeightBits)
        nativeImageUVIndex = try c.decode(UInt32.self, forKey: .nativeImageUVIndex)
        sourceNormalUVIndex = try c.decode(UInt32.self, forKey: .sourceNormalUVIndex)
        nativeNormalUVIndex = try c.decode(UInt32.self, forKey: .nativeNormalUVIndex)
        sourceImageRoute = try c.decode(String.self, forKey: .sourceImageRoute)
        nativeImageRoute = try c.decode(String.self, forKey: .nativeImageRoute)
        normalSpace = try c.decode(String.self, forKey: .normalSpace)
        normalBase = try c.decode(String.self, forKey: .normalBase)
        normalConvention = try c.decode(String.self, forKey: .normalConvention)
        framePolicy = try c.decode(String.self, forKey: .framePolicy)
        samplerPolicy = try c.decode(String.self, forKey: .samplerPolicy)
        samplingApproximation = try c.decode(String.self, forKey: .samplingApproximation)
        luminanceApproximation = try c.decode(String.self, forKey: .luminanceApproximation)
        brdfApproximation = try c.decode(String.self, forKey: .brdfApproximation)
    }
}

public enum RangeMulchLinearDiagnosticContract {
    public static let recipeID = "mulchLinearSamplingDiagnosticV1"
    public static let contractID = "Native29MulchLinearSamplingDiagnosticContractV1"
    public static let resourceRoles = ["baseColorResourceID", "normalResourceID", "roughnessResourceID"]
    public static let weightBits: [UInt32] = [1046068752,1060574547,1033099722]
    static func require(_ b: Bool, _ why: String) throws { if !b { throw RangeMulchLinearDiagnosticError.invalid(why) } }
    public static func validate(_ b: RangeMulchLinearDiagnosticBinding) throws {
        try require(b.schemaVersion == 1 && b.multiplyFactorBits == 1061662228 &&
            b.multiplyTintBits == [1047233823,1036160860,1021665346] &&
            b.normalStrengthBits == 1051595899 && b.objectXYScaleBits == 1059061760 &&
            b.colorToFloatWeightBits == weightBits &&
            [b.nativeImageUVIndex,b.sourceNormalUVIndex,b.nativeNormalUVIndex].allSatisfy { $0 == 0 } &&
            b.sourceImageRoute == "OBJECT_XY" && b.nativeImageRoute == "sourceObjectXYAffineNamedUV0SixV1" &&
            b.normalSpace == "TANGENT" && b.normalBase == "DISPLACED" && b.normalConvention == "OPENGL" &&
            b.framePolicy == "nativeUV0TangentDiagnosticV1" && b.samplerPolicy == "repeatLinearMipLinearAniso4V1" &&
            b.samplingApproximation == "linearDecodedSuppliedMipV1" &&
            b.luminanceApproximation == "priorSameBuildRGBToYCalibrationV1" && b.brdfApproximation == "nativeDefaultPBRV1",
            "mulch-linear-operation")
    }

    static func resources(maps: [String:String], byID: [String:RangeBakedResource]) throws -> [RangeBakedResource] {
        try require(Set(maps.keys) == Set(resourceRoles) && Set(maps.values).count == 3, "exact-three-maps")
        return try resourceRoles.enumerated().map { index, role in
            guard let id = maps[role], let r = byID[id], let p = r.suppliedTextureMips else { throw RangeMulchLinearDiagnosticError.invalid("mulch-linear-resource:\(role)") }
            try RangeSuppliedTextureContract.validate(resource: r)
            try require(p.interpretation == (index == 0 ? "linearDisplayP3D65" : "sourceNonColorRGB"), "mulch-linear-role:\(role)")
            return r
        }
    }
    public static func validate(material m: RangeBakedMaterial, resourcesByID: [String:RangeBakedResource]) throws {
        guard m.shaderRecipeID == recipeID, m.shaderContractID == contractID, let b = m.mulchLinearDiagnostic,
              m.mode == .pbr, m.opacityMode == "opaque", m.doubleSided == true,
              m.sourceNormalMap == nil, m.sourceImageGrade == nil, m.sourceFourImagePBR == nil, m.sourceCoordinateContract == nil,
              m.textureCoordinates?.isEmpty ?? true, m.grassField == nil, m.floorField == nil, m.floorLive == nil,
              m.sourceMaterialRandomInvariant == nil else { throw RangeMulchLinearDiagnosticError.invalid("mulch-linear-recipe") }
        try validate(b); _ = try resources(maps: m.mapResourceIDs, byID: resourcesByID)
        // Linked-map defaults remain source provenance only; the constructor
        // binds unit scales/untinted color and never multiplies these values.
        let s=m.scalarParameters
        let keys:Set<String> = ["Alpha","Base Color.a","Base Color.r","Base Color.g","Base Color.b","Metallic","Roughness","Normal.x","Normal.y","Normal.z"]
        try require(Set(s.keys)==keys && s.values.allSatisfy(\.isFinite) && s["Alpha"]==1 && s["Base Color.a"]==1 && s["Metallic"]==0 && ["Normal.x","Normal.y","Normal.z"].allSatisfy { s[$0]==0 }, "mulch-linear-source-defaults")
    }
}

public enum RangeMulchLinearDiagnosticCanonical {
    public static func bytes(binding: RangeMulchLinearDiagnosticBinding?, mapResourceIDs: [String:String], resourcesByID: [String:RangeBakedResource]) throws -> Data {
        guard let b=binding else { return Data() }; try RangeMulchLinearDiagnosticContract.validate(b)
        let resources=try RangeMulchLinearDiagnosticContract.resources(maps: mapResourceIDs, byID: resourcesByID)
        var w=RangeFourImageWriter();try w.string("Native29MulchLinearSamplingDiagnosticCanonicalV1")
        // Frozen wire: THIRTEEN UInt32 words, then TEN strings. Object scale
        // is correspondence metadata only: the shader never applies it to UV0.
        w.uint(b.schemaVersion); w.uint(b.multiplyFactorBits)
        b.multiplyTintBits.forEach { w.uint($0) }
        w.uint(b.normalStrengthBits); w.uint(b.objectXYScaleBits)
        b.colorToFloatWeightBits.forEach { w.uint($0) }
        for n in [b.nativeImageUVIndex,b.sourceNormalUVIndex,b.nativeNormalUVIndex] { w.uint(n) }
        for s in [b.sourceImageRoute,b.nativeImageRoute,b.normalSpace,b.normalBase,b.normalConvention,
                  b.framePolicy,b.samplerPolicy,b.samplingApproximation,b.luminanceApproximation,b.brdfApproximation] { try w.string(s) }
        for (role,r) in zip(RangeMulchLinearDiagnosticContract.resourceRoles,resources) {
            for s in [role,r.id,r.sha256,r.semantic!,r.colorSpace!,r.format!,RangeTextureDecodeContract.containerExtension(for:r)] { try w.string(s) }
            for n in [r.width!,r.height!,r.mipLevels!,r.channels!] { w.uint(UInt32(n)) }
            try w.bytes(RangeSuppliedTextureContract.canonicalBytes(r.suppliedTextureMips))
        }
        return w.data
    }
    public static func modelDigest(_ resource: RangeBakedResource) throws -> String {
        var w=RangeFourImageWriter();try w.string("Native29MulchLinearSamplingDiagnosticModelCanonicalV1");try w.string(resource.id);try w.string(resource.sha256)
        return RangeCanonicalWire.sha256Hex(w.data)
    }
}

public struct RangeResolvedMulchLinearDiagnostic: Equatable, Sendable {
    public let material: RangeBakedMaterial
    public let binding: RangeMulchLinearDiagnosticBinding
    public let canonicalBytes: Data
    public let digest, materialClosureDigest: String
    public let resources: [RangeBakedResource]
    fileprivate let models: [String:RangeBakedResource]
    fileprivate let authorityRevision: String
    public var requiredResourceIDs: Set<String> { Set(resources.map(\.id)) }
    public var modelResourceIDs: Set<String> { Set(models.keys) }
    public func requireLeases(_ leased: Set<String>) throws {
        for id in requiredResourceIDs.sorted() where !leased.contains(id) { throw RangeMulchLinearDiagnosticError.missingLease(id) }
    }
    public func variantIdentity(modelResourceID: String) throws -> String {
        guard let model=models[modelResourceID] else { throw RangeMulchLinearDiagnosticError.invalid("uncovered-model:\(modelResourceID)") }
        return "\(materialClosureDigest):\(try RangeMulchLinearDiagnosticCanonical.modelDigest(model))"
    }
}

/// No public initializer or Codable minting. Only a separately pinned context
/// may create a production capability; internal tests use their own fixtures.
public struct RangeMulchLinearDiagnosticAuthority: Sendable {
    let revision, manifestSHA256, physicsSHA256, contractSHA256, closureSHA256, sourceObservationSHA256, sourceJoinSHA256, sourceConfigurationSHA256: String
    let admittedManifest: RangeBakedAssetManifest
    let materialClosureDigests: [String:String]
    public func prepare(manifest: RangeBakedAssetManifest) throws -> [String:RangeResolvedMulchLinearDiagnostic] {
        guard manifest == admittedManifest else { throw RangeMulchLinearDiagnosticError.authorityMismatch("candidate-manifest") }
        let byID=Dictionary(uniqueKeysWithValues:manifest.resources.map { ($0.id,$0) });var result:[String:RangeResolvedMulchLinearDiagnostic]=[:]
        for m in manifest.materials where m.mulchLinearDiagnostic != nil || m.shaderRecipeID == RangeMulchLinearDiagnosticContract.recipeID {
            try RangeMulchLinearDiagnosticContract.validate(material:m,resourcesByID:byID)
            let closure=m.sourceMaterialClosureDigest(resourcesByID:byID)
            guard materialClosureDigests[m.id]==closure else { throw RangeMulchLinearDiagnosticError.authorityMismatch(m.id) }
            let ids=RangeSourceImageGradeResolver.modelCoverage(materialID:m.id,manifest:manifest);try RangeMulchLinearDiagnosticContract.require(!ids.isEmpty,"mulch-linear-model-coverage")
            var models:[String:RangeBakedResource]=[:]
            for id in ids {
                guard let r=byID[id],r.kind == .model,RangeSuppliedTextureContract.hash(r.sha256),r.auxiliaryUV0 == nil,r.roofFrame == nil else { throw RangeMulchLinearDiagnosticError.invalid("mulch-linear-model:\(id)") }
                models[id]=r
            }
            let b=m.mulchLinearDiagnostic!,bytes=try RangeMulchLinearDiagnosticCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:byID)
            result[m.id] = .init(material:m,binding:b,canonicalBytes:bytes,digest:RangeCanonicalWire.sha256Hex(bytes),materialClosureDigest:closure,resources:try RangeMulchLinearDiagnosticContract.resources(maps:m.mapResourceIDs,byID:byID),models:models,authorityRevision:revision)
        }
        guard Set(result.keys)==Set(materialClosureDigests.keys) else { throw RangeMulchLinearDiagnosticError.authorityMismatch("material-coverage") }
        return result
    }
}
