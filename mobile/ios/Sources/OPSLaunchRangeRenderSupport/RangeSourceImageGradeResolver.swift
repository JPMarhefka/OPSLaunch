// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceImageGradeContract {
    public static let recipeID = "sourceFilteredImageGradeV1"
    public static let contractID = "Native29SourceFilteredImageGradeContractV1"
    public static let oracleSHA256 = "48b2cd268d1301f9e37b7954af3db5e5f44206346fbaaa3ebbd916939bd86e32"
    public static let resourceRoles = ["baseColorResourceID", "roughnessResourceID", "normalResourceID", "aoColorResourceID"]
    static func require(_ condition: Bool, _ reason: String) throws {
        guard condition else { throw RangeSourceImageGradeError.invalid(reason) }
    }
    static func hash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func proof(_ p: RangeSourceImageGradeProof) throws {
        try require(hash(p.documentSHA256) && (p.jsonPointer.isEmpty || p.jsonPointer.hasPrefix("/")), "source-proof")
        // RFC6901 only permits ~0 and ~1 escapes; reject dangling/unknown ~.
        let a = Array(p.jsonPointer.utf8)
        for i in a.indices where a[i] == 126 {
            try require(i + 1 < a.count && (a[i + 1] == 48 || a[i + 1] == 49), "source-pointer")
        }
    }
    static func triple(_ bits: [UInt32]) throws -> SIMD3<Float> {
        try require(bits.count == 3 && bits.allSatisfy { Float(bitPattern: $0).isFinite }, "finite-triple")
        return .init(Float(bitPattern: bits[0]), Float(bitPattern: bits[1]), Float(bitPattern: bits[2]))
    }
    public static func validate(_ b: RangeSourceImageGradeBinding) throws {
        try require(b.schemaVersion == 1 && hash(b.sourceBlendSHA256) && b.colourOracleSHA256 == oracleSHA256, "binding-version-source")
        try proof(b.sourceNodes); try proof(b.coordinateContext.sourceEvidence)
        let g = b.grade
        let scalars = [g.warmFactorBits, g.hueBits, g.saturationBits, g.valueBits, g.hsvFactorBits, g.aoFactorBits, g.finalFactorBits].map(Float.init(bitPattern:))
        try require(scalars.allSatisfy { $0.isFinite && $0 >= 0 }, "grade-finite-positive-domain")
        for bits in [g.warmFactorBits, g.hsvFactorBits, g.aoFactorBits, g.finalFactorBits] {
            try require((0...1).contains(Float(bitPattern: bits)), "grade-factor")
        }
        let warm = try triple(g.warmTintBits), final = try triple(g.finalTintBits)
        try require([warm.x, warm.y, warm.z, final.x, final.y, final.z].allSatisfy { $0 >= 0 }, "grade-tint-domain")
        let c = b.imageCoordinates
        let location = try triple(c.locationBits), rotation = try triple(c.rotationEulerBits), scale = try triple(c.scaleBits)
        try require(location == .zero && rotation == .zero && scale.x > 0 && scale.y > 0 && scale.z > 0,
                    "image-point-transform")
        try require(c.mappingType == "POINT" && c.projection == "FLAT" && c.extensionMode == "REPEAT" && c.interpolation == "Linear", "image-sampler")
        try require((c.route == .generated && b.sourceMaterialName == "Wood_BayStand") ||
            (c.route == .uv && ["Pass22_Opening_Trim", "Pass22_Opening_Timber"].contains(b.sourceMaterialName)), "material-image-route")
        let n = b.normalMap, cc = b.coordinateContext
        let strength = Float(bitPattern: n.strengthBits)
        try require(strength.isFinite && strength >= 0 && n.space == "TANGENT" && n.base == "DISPLACED" && n.convention == "OPENGL" && n.requestedUVMap.isEmpty, "normal-contract")
        try require(!cc.fromInstancer && cc.coordinateObjectName == nil && !cc.coordinateNodeMuted && !cc.mappingNodeMuted, "coordinate-context")
        try require(!b.models.isEmpty && Set(b.models.map(\.modelResourceID)).count == b.models.count, "model-coverage-unique")
        for model in b.models { try validate(model, route: c.route) }
    }
    static func validate(_ m: RangeSourceImageGradeModel, route: RangeSourceImageGradeRoute) throws {
        try require(!m.modelResourceID.isEmpty && hash(m.modelSHA256) && m.normalUVIndex == 0 && ["UVMap", "PracticeWoodMetres"].contains(m.normalUVName), "model-normal-route")
        try proof(m.sourceEvidence)
        switch route {
        case .generated:
            try require(m.positionAttribute == "evaluatedModelPosition" && m.modelPositionToSourceLocal == "native29LocalQInverseV1" && m.imageUVName == nil && m.imageUVIndex == nil, "generated-model")
            _ = try RangeSourceImageGradeCoordinates(center: triple(m.texspaceCenterBits ?? []), size: triple(m.texspaceSizeBits ?? []))
        case .uv:
            try require(m.imageUVName == "UVMap" && m.imageUVIndex == 0 && m.positionAttribute == nil && m.modelPositionToSourceLocal == nil && m.texspaceCenterBits == nil && m.texspaceSizeBits == nil, "uv-model")
        }
    }
    static func resources(maps: [String: String], byID: [String: RangeBakedResource]) throws -> [RangeBakedResource] {
        try require(Set(maps.keys) == Set(resourceRoles), "exact-four-maps")
        var result: [RangeBakedResource] = []
        for (i, role) in resourceRoles.enumerated() {
            guard let id = maps[role], let r = byID[id] else { throw RangeSourceImageGradeError.invalid("missing-map:\(role)") }
            let semantic = ["baseColor", "roughness", "normal", "raw"][i]
            try require(r.kind == .texture && hash(r.sha256) && r.semantic.flatMap(RangeTextureDecodeContract.canonicalSemantic) == semantic && r.colorSpace == (i == 0 ? "sRGB" : "Non-Color"), "map-role:\(role)")
            guard let w = r.width, let h = r.height, let levels = r.mipLevels, let channels = r.channels else { throw RangeSourceImageGradeError.invalid("map-dimensions:\(role)") }
            try require(w <= Int(UInt32.max) && h <= Int(UInt32.max) && levels == (try RangeTextureDecodeContract.fullMipCount(width: w, height: h)) && (1...4).contains(channels), "map-layout:\(role)")
            try require(i < 2 || r.textureDecode != nil, "map-explicit-decode:\(role)")
            _ = try RangeTextureDecodeContract.contentKey(for: r)
            result.append(r)
        }
        return result
    }
}

/// Float32 source utility construction, with separately rounded operations.
/// This names the admitted axis encoding; it is not an ORCO/TBN assertion.
public struct RangeSourceImageGradeCoordinates: Equatable, Sendable {
    public let scale: SIMD3<Float>
    public let location: SIMD3<Float>
    @inline(never) private static func multiply(_ a: Float, _ b: Float) -> Float { a * b }
    @inline(never) private static func subtract(_ a: Float, _ b: Float) -> Float { a - b }
    public init(center: SIMD3<Float>, size: SIMD3<Float>) throws {
        try RangeSourceImageGradeContract.require([center.x, center.y, center.z].allSatisfy(\.isFinite) && [size.x, size.y, size.z].allSatisfy { $0.isFinite && $0 > 0 }, "texspace-input")
        let s = SIMD3<Float>(repeating: 0.5) / size
        let l = SIMD3<Float>(Self.subtract(Self.multiply(center.x, s.x), 0.5), Self.subtract(Self.multiply(center.y, s.y), 0.5), Self.subtract(Self.multiply(center.z, s.z), 0.5))
        try RangeSourceImageGradeContract.require([s.x, s.y, s.z, l.x, l.y, l.z].allSatisfy(\.isFinite), "texspace-derived")
        scale = s; location = l
    }
    public static func sourceLocal(modelPosition p: SIMD3<Float>) -> SIMD3<Float> { [-p.z, -p.x, p.y] }
    public func generated(modelPosition: SIMD3<Float>) throws -> SIMD3<Float> {
        let p = Self.sourceLocal(modelPosition: modelPosition)
        let g = SIMD3<Float>(Self.subtract(Self.multiply(p.x, scale.x), location.x), Self.subtract(Self.multiply(p.y, scale.y), location.y), Self.subtract(Self.multiply(p.z, scale.z), location.z))
        try RangeSourceImageGradeContract.require([g.x, g.y, g.z].allSatisfy(\.isFinite), "generated-nonfinite")
        return g
    }
}

public struct RangeResolvedSourceImageGrade: Equatable, Sendable {
    public let binding: RangeSourceImageGradeBinding
    public let canonicalBytes: Data
    public let digest: String
    public let resources: [RangeBakedResource]
    let modelDigests: [String: String]
    public var requiredResourceIDs: Set<String> { Set(resources.map(\.id)) }
    public func model(_ id: String) throws -> RangeSourceImageGradeModel {
        guard let model = binding.models.first(where: { $0.modelResourceID == id }) else { throw RangeSourceImageGradeError.invalid("uncovered-model:\(id)") }
        return model
    }
    public func requireLeases(_ leased: Set<String>) throws {
        for id in requiredResourceIDs.sorted() where !leased.contains(id) { throw RangeSourceImageGradeError.missingLease(id) }
    }
    public func variantIdentity(modelResourceID: String) throws -> String {
        guard let modelDigest = modelDigests[modelResourceID] else { throw RangeSourceImageGradeError.invalid("uncovered-model:\(modelResourceID)") }
        return "\(digest):\(modelDigest)"
    }
}

public enum RangeSourceImageGradeResolver {
    /// Structural resolution is shared by manifest validation and identities.
    /// Rendering/planning additionally requires the opaque candidate below.
    public static func resolve(material: RangeBakedMaterial, resourcesByID: [String: RangeBakedResource], expectedModelIDs: Set<String>? = nil) throws -> RangeResolvedSourceImageGrade {
        guard material.shaderRecipeID == RangeSourceImageGradeContract.recipeID,
              material.shaderContractID == RangeSourceImageGradeContract.contractID,
              let b = material.sourceImageGrade, material.mode == .pbr,
              material.opacityMode == "opaque", material.doubleSided == true,
              material.textureCoordinates?.isEmpty ?? true,
              material.sourceNormalMap == nil, material.sourceFourImagePBR == nil, material.mulchLinearDiagnostic == nil,
              material.sourceCoordinateContract == nil, material.grassField == nil,
              material.floorField == nil, material.floorLive == nil else { throw RangeSourceImageGradeError.invalid("material-recipe:\(material.id)") }
        let bytes = try RangeSourceImageGradeCanonical.bytes(binding: b, mapResourceIDs: material.mapResourceIDs, resourcesByID: resourcesByID)
        for model in b.models {
            guard let r = resourcesByID[model.modelResourceID], r.kind == .model, r.sha256 == model.modelSHA256 else { throw RangeSourceImageGradeError.invalid("model-resource:\(model.modelResourceID)") }
        }
        if let expectedModelIDs {
            try RangeSourceImageGradeContract.require(Set(b.models.map(\.modelResourceID)) == expectedModelIDs, "model-coverage")
        }
        return .init(binding: b, canonicalBytes: bytes, digest: RangeCanonicalWire.sha256Hex(bytes),
                     resources: try RangeSourceImageGradeContract.resources(maps: material.mapResourceIDs, byID: resourcesByID),
                     modelDigests: try Dictionary(uniqueKeysWithValues: b.models.map {
                        ($0.modelResourceID, try RangeSourceImageGradeCanonical.modelDigest($0, route: b.imageCoordinates.route))
                     }))
    }
    public static func modelCoverage(materialID: String, manifest: RangeBakedAssetManifest) -> Set<String> {
        var ids = Set<String>()
        for p in manifest.prototypes {
            for lod in p.lods where (p.lodMaterialBindings[lod.id] ?? p.materialBindings).values.contains(materialID) { ids.insert(lod.resourceID) }
            for child in p.partitionedChildren ?? [] where child.materialIDs.contains(materialID) { ids.insert(child.resourceID) }
        }
        return ids
    }
}

/// A capability created only by an exact compiled candidate context after its
/// manifest/physics/contract/closure bytes have been verified. Not Codable and
/// no public initializer: material JSON or a hash supplied by it cannot grant it.
public struct RangeSourceImageGradeAuthority: Sendable {
    let revision: String
    let manifestSHA256: String
    let physicsSHA256: String
    let contractSHA256: String
    let closureSHA256: String
    let admittedManifest: RangeBakedAssetManifest
    let materialClosureDigests: [String: String]

    /// Once per package preparation, never per material construction/frame.
    public func prepare(manifest: RangeBakedAssetManifest) throws -> [String: RangeResolvedSourceImageGrade] {
        guard manifest == admittedManifest else { throw RangeSourceImageGradeError.authorityMismatch("candidate-manifest") }
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        var result: [String: RangeResolvedSourceImageGrade] = [:]
        for material in manifest.materials where material.sourceImageGrade != nil {
            result[material.id] = try resolve(material: material, resourcesByID: resources,
                expectedModelIDs: RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest))
        }
        guard Set(result.keys) == Set(materialClosureDigests.keys) else { throw RangeSourceImageGradeError.authorityMismatch("material-coverage") }
        return result
    }

    public func resolve(material: RangeBakedMaterial, resourcesByID: [String: RangeBakedResource], expectedModelIDs: Set<String>? = nil) throws -> RangeResolvedSourceImageGrade {
        let result = try RangeSourceImageGradeResolver.resolve(material: material, resourcesByID: resourcesByID, expectedModelIDs: expectedModelIDs)
        guard materialClosureDigests[material.id] == material.sourceMaterialClosureDigest(resourcesByID: resourcesByID) else { throw RangeSourceImageGradeError.authorityMismatch(material.id) }
        return result
    }
}

