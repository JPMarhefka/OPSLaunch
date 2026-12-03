// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceNormalMapError: Error, Equatable, Sendable {
    case invalid(String)
    case missingAuthority
    case authorityMismatch(String)
    case missingLease(String)
}

/// This declares the supported operation, never source or pair authority.
/// The sole normal resource is resolved from mapResourceIDs.normalResourceID.
public struct RangeSourceNormalMapBinding: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let strengthBits: UInt32
    public let uvIndex: UInt32
    public let framePolicy: String
    public let samplerPolicy: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, strengthBits, uvIndex, framePolicy, samplerPolicy }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        strengthBits = try c.decode(UInt32.self, forKey: .strengthBits)
        uvIndex = try c.decode(UInt32.self, forKey: .uvIndex)
        framePolicy = try c.decode(String.self, forKey: .framePolicy)
        samplerPolicy = try c.decode(String.self, forKey: .samplerPolicy)
    }
}

public enum RangeSourceNormalMapContract {
    public static let recipeID = "sourceFilteredNormalMapV1"
    public static let contractID = "Native29SourceFilteredNormalMapContractV1"
    public static let framePolicy = "nativeUV0TangentV1"
    public static let samplerPolicy = "repeatLinearMipLinearAniso4V1"
    static func require(_ condition: Bool, _ reason: String) throws {
        guard condition else { throw RangeSourceNormalMapError.invalid(reason) }
    }
    public static func validate(_ b: RangeSourceNormalMapBinding) throws {
        let strength = Float(bitPattern: b.strengthBits)
        try require(b.schemaVersion == 1 && strength.isFinite && strength >= 0 &&
            b.uvIndex == 0 && b.framePolicy == framePolicy && b.samplerPolicy == samplerPolicy, "normal-operation")
    }
    static func resource(maps: [String: String], byID: [String: RangeBakedResource]) throws -> RangeBakedResource {
        guard Set(maps.keys) == ["normalResourceID"], let id = maps["normalResourceID"], let r = byID[id] else {
            throw RangeSourceNormalMapError.invalid("exact-normal-map")
        }
        try require(r.kind == .texture && RangeSourceImageGradeContract.hash(r.sha256) &&
            r.semantic.flatMap(RangeTextureDecodeContract.canonicalSemantic) == "normal" &&
            r.colorSpace == "Non-Color" && r.textureDecode != nil, "normal-resource")
        _ = try RangeTextureDecodeContract.contentKey(for: r)
        try require([r.width, r.height, r.mipLevels, r.channels].allSatisfy {
            guard let value = $0 else { return false }; return value > 0 && value <= Int(UInt32.max)
        }, "normal-layout")
        return r
    }
    /// Shared structural validation; it deliberately returns no render capability.
    public static func validate(material: RangeBakedMaterial, resourcesByID: [String: RangeBakedResource]) throws {
        guard material.shaderRecipeID == recipeID, material.shaderContractID == contractID,
              let b = material.sourceNormalMap, material.mode == .pbr,
              material.opacityMode == "opaque", material.doubleSided == true,
              material.sourceImageGrade == nil, material.sourceFourImagePBR == nil, material.mulchLinearDiagnostic == nil, material.sourceCoordinateContract == nil,
              material.textureCoordinates?.isEmpty ?? true, material.grassField == nil,
              material.floorField == nil, material.floorLive == nil,
              material.sourceMaterialRandomInvariant == nil else { throw RangeSourceNormalMapError.invalid("material-recipe") }
        try validate(b)
        _ = try resource(maps: material.mapResourceIDs, byID: resourcesByID)
        let p = material.scalarParameters
        let keys: Set<String> = ["Alpha", "Base Color.a", "Base Color.r", "Base Color.g", "Base Color.b", "Metallic", "Roughness", "Normal.x", "Normal.y", "Normal.z"]
        try require(Set(p.keys) == keys && p.values.allSatisfy(\.isFinite) && p["Alpha"] == 1 && p["Base Color.a"] == 1 &&
            (0...1).contains(p["Metallic"] ?? -1) && (0...1).contains(p["Roughness"] ?? -1) &&
            ["Base Color.r", "Base Color.g", "Base Color.b"].allSatisfy { (p[$0] ?? -1) >= 0 } &&
            ["Normal.x", "Normal.y", "Normal.z"].allSatisfy { p[$0] == 0 }, "constant-pbr-scalars")
    }
}

private struct SourceNormalWriter {
    var data = Data()
    mutating func uint(_ value: UInt32) { var le = value.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    mutating func string(_ value: String) throws {
        guard let count = UInt32(exactly: value.utf8.count) else { throw RangeSourceNormalMapError.invalid("canonical-string-length") }
        uint(count); data.append(contentsOf: value.utf8)
    }
}

public enum RangeSourceNormalMapCanonical {
    /// Nil contributes zero bytes, preserving every legacy closure/content key.
    public static func bytes(binding: RangeSourceNormalMapBinding?, mapResourceIDs: [String: String], resourcesByID: [String: RangeBakedResource]) throws -> Data {
        guard let b = binding else { return Data() }
        try RangeSourceNormalMapContract.validate(b)
        let r = try RangeSourceNormalMapContract.resource(maps: mapResourceIDs, byID: resourcesByID)
        var w = SourceNormalWriter()
        try w.string("Native29SourceFilteredNormalMapCanonicalV1")
        w.uint(b.schemaVersion); w.uint(b.strengthBits); w.uint(b.uvIndex)
        try w.string(b.framePolicy); try w.string(b.samplerPolicy)
        for s in ["normalResourceID", r.id, r.sha256, "normal", r.colorSpace!, RangeTextureDecodeContract.resolvedFormat(for: r), RangeTextureDecodeContract.containerExtension(for: r)] { try w.string(s) }
        for n in [r.width!, r.height!, r.mipLevels!, r.channels!] { w.uint(UInt32(n)) }
        let policy = r.textureDecode!
        w.uint(policy.schemaVersion); try w.string(policy.compression.rawValue); try w.string(policy.mipmaps.rawValue)
        return w.data
    }
    static func modelDigest(_ resource: RangeBakedResource) throws -> String {
        var w = SourceNormalWriter(); try w.string("Native29SourceNormalModelCanonicalV1")
        try w.string(resource.id); try w.string(resource.sha256)
        return RangeCanonicalWire.sha256Hex(w.data)
    }
}

/// Only exact authority preparation can construct this immutable capability.
/// Structural validation/canonical encoding do not return this type.
public struct RangeResolvedSourceNormalMap: Equatable, Sendable {
    public let material: RangeBakedMaterial
    public let binding: RangeSourceNormalMapBinding
    public let canonicalBytes: Data
    public let digest: String
    public let materialClosureDigest: String
    public let normalResource: RangeBakedResource
    fileprivate let modelResources: [String: RangeBakedResource]
    fileprivate let authorityRevision: String
    public var requiredResourceIDs: Set<String> { [normalResource.id] }
    public var modelResourceIDs: Set<String> { Set(modelResources.keys) }
    public func requireLeases(_ leased: Set<String>) throws {
        guard leased.contains(normalResource.id) else { throw RangeSourceNormalMapError.missingLease(normalResource.id) }
    }
    public func variantIdentity(modelResourceID: String) throws -> String {
        guard let model = modelResources[modelResourceID] else { throw RangeSourceNormalMapError.invalid("uncovered-model:\(modelResourceID)") }
        return "\(materialClosureDigest):\(try RangeSourceNormalMapCanonical.modelDigest(model))"
    }
}

/// Not Codable and no public initializer. An exact compiled diagnostic context
/// must verify manifest/physics/contract/closure and independent source joins
/// before creating it. No production registry record is introduced here.
public struct RangeSourceNormalMapAuthority: Sendable {
    let revision: String
    let manifestSHA256: String
    let physicsSHA256: String
    let contractSHA256: String
    let closureSHA256: String
    let sourceObservationSHA256: String
    let sourceJoinSHA256: String
    let admittedManifest: RangeBakedAssetManifest
    let materialClosureDigests: [String: String]

    /// Whole candidate equality is checked once per package preparation, never
    /// during material construction or per frame. This binds owners and LODs too.
    public func prepare(manifest: RangeBakedAssetManifest) throws -> [String: RangeResolvedSourceNormalMap] {
        guard manifest == admittedManifest else { throw RangeSourceNormalMapError.authorityMismatch("candidate-manifest") }
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        var result: [String: RangeResolvedSourceNormalMap] = [:]
        for material in manifest.materials where material.sourceNormalMap != nil || material.shaderRecipeID == RangeSourceNormalMapContract.recipeID {
            try RangeSourceNormalMapContract.validate(material: material, resourcesByID: resources)
            let closure = material.sourceMaterialClosureDigest(resourcesByID: resources)
            guard materialClosureDigests[material.id] == closure else { throw RangeSourceNormalMapError.authorityMismatch(material.id) }
            let ids = RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest)
            try RangeSourceNormalMapContract.require(!ids.isEmpty, "model-coverage")
            var models: [String: RangeBakedResource] = [:]
            for id in ids {
                guard let r = resources[id], r.kind == .model, RangeSourceImageGradeContract.hash(r.sha256) else { throw RangeSourceNormalMapError.invalid("model-resource:\(id)") }
                models[id] = r
            }
            let b = material.sourceNormalMap!
            let bytes = try RangeSourceNormalMapCanonical.bytes(binding: b, mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
            result[material.id] = .init(material: material, binding: b, canonicalBytes: bytes, digest: RangeCanonicalWire.sha256Hex(bytes), materialClosureDigest: closure,
                normalResource: try RangeSourceNormalMapContract.resource(maps: material.mapResourceIDs, byID: resources), modelResources: models, authorityRevision: revision)
        }
        guard Set(result.keys) == Set(materialClosureDigests.keys) else { throw RangeSourceNormalMapError.authorityMismatch("material-coverage") }
        return result
    }
}
