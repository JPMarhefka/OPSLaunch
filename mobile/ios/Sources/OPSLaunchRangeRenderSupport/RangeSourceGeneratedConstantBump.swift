// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceGeneratedConstantBumpError: Error, Equatable, Sendable {
    case invalid(String)
    case unknownField(String)
    case unsupported(String)
    case normalTransportUnverified
}

private struct RangeConstantWireKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

private func rangeConstantContainer<K: CodingKey & CaseIterable>(_ decoder: Decoder, _ type: K.Type) throws -> KeyedDecodingContainer<K> where K.AllCases: Collection {
    let raw = try decoder.container(keyedBy: RangeConstantWireKey.self)
    let allowed = Set(K.allCases.map(\.stringValue))
    if let key = raw.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
        throw RangeSourceGeneratedConstantBumpError.unknownField(key.stringValue)
    }
    return try decoder.container(keyedBy: type)
}

public struct RangeSourceGeneratedConstantBumpProof: Codable, Equatable, Sendable {
    public let documentSHA256: String
    public let jsonPointer: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case documentSHA256, jsonPointer }
    public init(documentSHA256: String, jsonPointer: String) {
        self.documentSHA256 = documentSHA256; self.jsonPointer = jsonPointer
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeConstantContainer(decoder, CodingKeys.self)
        documentSHA256 = try c.decode(String.self, forKey: .documentSHA256)
        jsonPointer = try c.decode(String.self, forKey: .jsonPointer)
    }
}

public struct RangeSourceGeneratedConstantBumpPrincipled: Codable, Equatable, Sendable {
    public let alphaBits: UInt32
    public let baseColorBits: [UInt32]
    public let metallicBits: UInt32
    public let roughnessBits: UInt32
    private enum CodingKeys: String, CodingKey, CaseIterable { case alphaBits, baseColorBits, metallicBits, roughnessBits }
    public init(alphaBits: UInt32, baseColorBits: [UInt32], metallicBits: UInt32, roughnessBits: UInt32) {
        self.alphaBits = alphaBits; self.baseColorBits = baseColorBits; self.metallicBits = metallicBits; self.roughnessBits = roughnessBits
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeConstantContainer(decoder, CodingKeys.self)
        alphaBits = try c.decode(UInt32.self, forKey: .alphaBits)
        baseColorBits = try c.decode([UInt32].self, forKey: .baseColorBits)
        metallicBits = try c.decode(UInt32.self, forKey: .metallicBits)
        roughnessBits = try c.decode(UInt32.self, forKey: .roughnessBits)
    }
}

public struct RangeSourceGeneratedConstantBumpNoise: Codable, Equatable, Sendable {
    public let detailBits: UInt32
    public let dimensions: UInt32
    public let distortionBits: UInt32
    public let lacunarityBits: UInt32
    public let noiseType: String
    public let normalize: Bool
    public let roughnessBits: UInt32
    public let scaleBits: UInt32
    private enum CodingKeys: String, CodingKey, CaseIterable { case detailBits, dimensions, distortionBits, lacunarityBits, noiseType, normalize, roughnessBits, scaleBits }
    public init(detailBits: UInt32, dimensions: UInt32, distortionBits: UInt32, lacunarityBits: UInt32, noiseType: String, normalize: Bool, roughnessBits: UInt32, scaleBits: UInt32) {
        self.detailBits = detailBits; self.dimensions = dimensions; self.distortionBits = distortionBits; self.lacunarityBits = lacunarityBits; self.noiseType = noiseType; self.normalize = normalize; self.roughnessBits = roughnessBits; self.scaleBits = scaleBits
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeConstantContainer(decoder, CodingKeys.self)
        detailBits = try c.decode(UInt32.self, forKey: .detailBits)
        dimensions = try c.decode(UInt32.self, forKey: .dimensions)
        distortionBits = try c.decode(UInt32.self, forKey: .distortionBits)
        lacunarityBits = try c.decode(UInt32.self, forKey: .lacunarityBits)
        noiseType = try c.decode(String.self, forKey: .noiseType)
        normalize = try c.decode(Bool.self, forKey: .normalize)
        roughnessBits = try c.decode(UInt32.self, forKey: .roughnessBits)
        scaleBits = try c.decode(UInt32.self, forKey: .scaleBits)
    }
}

public struct RangeSourceGeneratedConstantBumpParameters: Codable, Equatable, Sendable {
    public let distanceBits: UInt32
    public let filterWidthBits: UInt32
    public let invert: Bool
    public let normalSource: String
    public let strengthBits: UInt32
    private enum CodingKeys: String, CodingKey, CaseIterable { case distanceBits, filterWidthBits, invert, normalSource, strengthBits }
    public init(distanceBits: UInt32, filterWidthBits: UInt32, invert: Bool, normalSource: String, strengthBits: UInt32) {
        self.distanceBits = distanceBits; self.filterWidthBits = filterWidthBits; self.invert = invert; self.normalSource = normalSource; self.strengthBits = strengthBits
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeConstantContainer(decoder, CodingKeys.self)
        distanceBits = try c.decode(UInt32.self, forKey: .distanceBits)
        filterWidthBits = try c.decode(UInt32.self, forKey: .filterWidthBits)
        invert = try c.decode(Bool.self, forKey: .invert)
        normalSource = try c.decode(String.self, forKey: .normalSource)
        strengthBits = try c.decode(UInt32.self, forKey: .strengthBits)
    }
}

public struct RangeSourceGeneratedConstantBumpModel: Codable, Equatable, Sendable {
    public let modelPositionToSourceLocal: String
    public let modelResourceID: String
    public let modelSHA256: String
    public let ownerID: String
    public let positionAttribute: String
    public let prototypeID: String
    public let sourceEvidence: RangeSourceGeneratedConstantBumpProof
    public let texspaceCenterBits: [UInt32]
    public let texspaceSizeBits: [UInt32]
    public var identity: RangeSourceGeneratedConstantBumpModelIdentity {
        .init(ownerID: ownerID, prototypeID: prototypeID, modelResourceID: modelResourceID)
    }
    private enum CodingKeys: String, CodingKey, CaseIterable { case modelPositionToSourceLocal, modelResourceID, modelSHA256, ownerID, positionAttribute, prototypeID, sourceEvidence, texspaceCenterBits, texspaceSizeBits }
    public init(modelPositionToSourceLocal: String, modelResourceID: String, modelSHA256: String, ownerID: String, positionAttribute: String, prototypeID: String, sourceEvidence: RangeSourceGeneratedConstantBumpProof, texspaceCenterBits: [UInt32], texspaceSizeBits: [UInt32]) {
        self.modelPositionToSourceLocal = modelPositionToSourceLocal; self.modelResourceID = modelResourceID; self.modelSHA256 = modelSHA256; self.ownerID = ownerID; self.positionAttribute = positionAttribute; self.prototypeID = prototypeID; self.sourceEvidence = sourceEvidence; self.texspaceCenterBits = texspaceCenterBits; self.texspaceSizeBits = texspaceSizeBits
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeConstantContainer(decoder, CodingKeys.self)
        modelPositionToSourceLocal = try c.decode(String.self, forKey: .modelPositionToSourceLocal)
        modelResourceID = try c.decode(String.self, forKey: .modelResourceID)
        modelSHA256 = try c.decode(String.self, forKey: .modelSHA256)
        ownerID = try c.decode(String.self, forKey: .ownerID)
        positionAttribute = try c.decode(String.self, forKey: .positionAttribute)
        prototypeID = try c.decode(String.self, forKey: .prototypeID)
        sourceEvidence = try c.decode(RangeSourceGeneratedConstantBumpProof.self, forKey: .sourceEvidence)
        texspaceCenterBits = try c.decode([UInt32].self, forKey: .texspaceCenterBits)
        texspaceSizeBits = try c.decode([UInt32].self, forKey: .texspaceSizeBits)
    }
}

/// The manifest must qualify the complete owner/prototype/resource join. A
/// resource ID by itself is insufficient because one imported model may be
/// instanced by more than one source owner or prototype.
public struct RangeSourceGeneratedConstantBumpModelIdentity: Hashable, Sendable {
    public let ownerID: String
    public let prototypeID: String
    public let modelResourceID: String

    public init(ownerID: String, prototypeID: String, modelResourceID: String) {
        self.ownerID = ownerID
        self.prototypeID = prototypeID
        self.modelResourceID = modelResourceID
    }
}

/// The exact source-generated wire carried by the PC row41 courier. This is
/// source data and does not imply that RealityKit has a usable tangent basis.
public struct RangeSourceGeneratedConstantBumpBinding: Codable, Equatable, Sendable {
    public let bump: RangeSourceGeneratedConstantBumpParameters
    public let models: [RangeSourceGeneratedConstantBumpModel]
    public let noise: RangeSourceGeneratedConstantBumpNoise
    public let principled: RangeSourceGeneratedConstantBumpPrincipled
    public let schemaVersion: UInt32
    public let sourceBlendSHA256: String
    public let sourceMaterialID: String
    public let sourceNodes: RangeSourceGeneratedConstantBumpProof
    private enum CodingKeys: String, CodingKey, CaseIterable { case bump, models, noise, principled, schemaVersion, sourceBlendSHA256, sourceMaterialID, sourceNodes }
    public init(bump: RangeSourceGeneratedConstantBumpParameters, models: [RangeSourceGeneratedConstantBumpModel], noise: RangeSourceGeneratedConstantBumpNoise, principled: RangeSourceGeneratedConstantBumpPrincipled, schemaVersion: UInt32, sourceBlendSHA256: String, sourceMaterialID: String, sourceNodes: RangeSourceGeneratedConstantBumpProof) {
        self.bump = bump; self.models = models; self.noise = noise; self.principled = principled; self.schemaVersion = schemaVersion; self.sourceBlendSHA256 = sourceBlendSHA256; self.sourceMaterialID = sourceMaterialID; self.sourceNodes = sourceNodes
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeConstantContainer(decoder, CodingKeys.self)
        bump = try c.decode(RangeSourceGeneratedConstantBumpParameters.self, forKey: .bump)
        models = try c.decode([RangeSourceGeneratedConstantBumpModel].self, forKey: .models)
        noise = try c.decode(RangeSourceGeneratedConstantBumpNoise.self, forKey: .noise)
        principled = try c.decode(RangeSourceGeneratedConstantBumpPrincipled.self, forKey: .principled)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        sourceBlendSHA256 = try c.decode(String.self, forKey: .sourceBlendSHA256)
        sourceMaterialID = try c.decode(String.self, forKey: .sourceMaterialID)
        sourceNodes = try c.decode(RangeSourceGeneratedConstantBumpProof.self, forKey: .sourceNodes)
    }
}

public enum RangeSourceGeneratedConstantBumpContract {
    public static let recipeID = "sourceGeneratedConstantBumpV1"
    public static let contractID = "Native29SourceGeneratedConstantBumpContractV1"
    public static let sourceBlendSHA256 = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
    public static let sourceMaterialID = "mat-pass24-patinatedmetal-0109"
    public static let sourceNodesSHA256 = "164434f2cd008fa5250d4bcd63975f3671b514f01cebe39036f76ac62b460b50"
    public static let sourceNodesPointer = "/materials/Pass24_PatinatedMetal"
    public static let sourceEvidenceSHA256 = "7d2e7abb2e298e7edaa10bfc11307e62476e8f8826039160dd454eff8c0f8703"
    public static let sourceEvidencePointer = "/owners/0"
    public static let modelOwnerID = "obj-pass24-scenicshortflags-2703"
    public static let modelPrototypeID = "prototype-a46be4ba04b716e2"
    public static let modelResourceID = "model-prototype-a46be4ba04b716e2"
    public static let modelSHA256 = "5198be060b86d60f225fe402efa0add36fc176630034235210b8b28007444cfc"
    public static let parentManifestSHA256 = "354e46e8838f4af8fa5ad726ab8ea0e5a5b1e9a583b8199d8a10da3cbb46b5fe"
    public static let canonicalSHA256 = "6dcc0595a01cbd78403db237e76e61ae3f25cf7af6c94b92e9237e986e898d92"
    public static let authoredNormalTransport = "unverified-native-tangent-basis"

    static func hash(_ value: String) -> Bool { value.count == 64 && value.allSatisfy { $0.isHexDigit } }
    static func f(_ bits: UInt32) -> Float { Float(bitPattern: bits) }
    static func finite(_ bits: UInt32) -> Bool { f(bits).isFinite }
    static func require(_ condition: Bool, _ reason: String) throws { guard condition else { throw RangeSourceGeneratedConstantBumpError.invalid(reason) } }

    public static func validate(_ binding: RangeSourceGeneratedConstantBumpBinding,
                                expectedModelIDs: Set<String>? = nil,
                                expectedModelTuples: Set<RangeSourceGeneratedConstantBumpModelIdentity>? = nil) throws {
        try require(binding.schemaVersion == 1, "schema-version")
        try require(binding.sourceBlendSHA256 == sourceBlendSHA256 && binding.sourceMaterialID == sourceMaterialID, "source-material-pin")
        try require(binding.sourceNodes.documentSHA256 == sourceNodesSHA256 && binding.sourceNodes.jsonPointer == sourceNodesPointer, "source-nodes-proof")
        let p = binding.principled
        try require(p.baseColorBits.count == 4 && ([p.alphaBits, p.metallicBits, p.roughnessBits] + p.baseColorBits).allSatisfy(finite), "principled-finite")
        try require(p.baseColorBits == [1040522936, 1041529569, 1040187392, 1065353216] && p.alphaBits == 1065353216 && p.metallicBits == 1056964608 && p.roughnessBits == 1060655596, "principled-source-bits")
        let n = binding.noise
        try require(n.dimensions == 3 && n.noiseType == "FBM" && n.normalize && n.detailBits == 1073741824 && n.distortionBits == 0 && n.lacunarityBits == 1073741824 && n.roughnessBits == 1056964608 && n.scaleBits == 1106247680, "noise-source-closure")
        try require([n.detailBits, n.distortionBits, n.lacunarityBits, n.roughnessBits, n.scaleBits].allSatisfy(finite), "noise-finite")
        let b = binding.bump
        try require(!b.invert && b.normalSource == "geometry" && b.distanceBits == 1000593162 && b.filterWidthBits == 1036831949 && b.strengthBits == 1039516303, "bump-source-closure")
        try require([b.distanceBits, b.filterWidthBits, b.strengthBits].allSatisfy(finite) && f(b.distanceBits) > 0 && f(b.filterWidthBits) > 0 && f(b.strengthBits) >= 0, "bump-domain")
        try require(binding.models.count == 1, "model-count")
        if let expectedModelIDs { try require(expectedModelIDs == Set([modelResourceID]), "model-coverage") }
        guard let model = binding.models.first else { throw RangeSourceGeneratedConstantBumpError.invalid("model-count") }
        try require(model.ownerID == modelOwnerID && model.prototypeID == modelPrototypeID && model.modelResourceID == modelResourceID && model.modelSHA256 == modelSHA256, "model-join")
        if let expectedModelTuples {
            try require(expectedModelTuples == Set(binding.models.map(\.identity)), "model-tuple-coverage")
        }
        try require(model.positionAttribute == "evaluatedModelPosition" && model.modelPositionToSourceLocal == "native29LocalQInverseV1", "position-transport")
        try require(model.sourceEvidence.documentSHA256 == sourceEvidenceSHA256 && model.sourceEvidence.jsonPointer == sourceEvidencePointer, "model-source-proof")
        try require(model.texspaceCenterBits == [3257846988, 1104438886, 1057453515] && model.texspaceSizeBits == [1082985020, 1070029864, 1056020818], "texspace-source-bits")
        try require(model.texspaceCenterBits.count == 3 && model.texspaceSizeBits.count == 3,
                    "texspace-shape")
        let center = model.texspaceCenterBits.map(f), size = model.texspaceSizeBits.map(f)
        try require(center.allSatisfy(\.isFinite) && size.allSatisfy { $0.isFinite && $0 > 0 }, "texspace-domain")
        let frame = try RangeSourceGeneratedConstantBumpFrame(center: SIMD3<Float>(center[0], center[1], center[2]), size: SIMD3<Float>(size[0], size[1], size[2]))
        // Q maps source (x,y,z) to model (-y,z,-x).
        let centerGenerated = try frame.generated(modelPosition: SIMD3<Float>(-center[1], center[2], -center[0]))
        try require(centerGenerated == SIMD3<Float>(repeating: 0.5), "texspace-center-witness")
    }
}

public enum RangeSourceGeneratedConstantBumpCanonical {
    private struct Payload: Encodable {
        let contractID: String
        let recipeID: String
        let sourceBlendSHA256: String
        let sourceMaterialID: String
        let sourceNodes: RangeSourceGeneratedConstantBumpProof
        let wire: RangeSourceGeneratedConstantBumpBinding
    }

    public static func bytes(_ binding: RangeSourceGeneratedConstantBumpBinding) throws -> Data {
        try RangeSourceGeneratedConstantBumpContract.validate(binding)
        let payload = Payload(contractID: RangeSourceGeneratedConstantBumpContract.contractID,
                              recipeID: RangeSourceGeneratedConstantBumpContract.recipeID,
                              sourceBlendSHA256: binding.sourceBlendSHA256,
                              sourceMaterialID: binding.sourceMaterialID,
                              sourceNodes: binding.sourceNodes,
                              wire: binding)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(payload)
    }
    public static func digest(_ binding: RangeSourceGeneratedConstantBumpBinding) throws -> String {
        RangeCanonicalWire.sha256Hex(try bytes(binding))
    }
}

public struct RangeResolvedSourceGeneratedConstantBump: Equatable, Sendable {
    public let binding: RangeSourceGeneratedConstantBumpBinding
    public let canonicalBytes: Data
    public let digest: String
    public let normalTransport: String
    public let model: RangeSourceGeneratedConstantBumpModel
    public var variantIdentity: String { "\(digest):\(model.ownerID):\(model.prototypeID):\(model.modelResourceID):\(model.modelSHA256)" }
    public func sourceFrame() throws -> RangeSourceGeneratedConstantBumpFrame {
        let center = model.texspaceCenterBits.map(RangeSourceGeneratedConstantBumpContract.f)
        let size = model.texspaceSizeBits.map(RangeSourceGeneratedConstantBumpContract.f)
        return try RangeSourceGeneratedConstantBumpFrame(center: SIMD3(center[0], center[1], center[2]),
                                                         size: SIMD3(size[0], size[1], size[2]))
    }
    public func generated(modelPosition: SIMD3<Float>) throws -> SIMD3<Float> {
        try sourceFrame().generated(modelPosition: modelPosition)
    }
}

public enum RangeSourceGeneratedConstantBumpResolver {
    public static func modelCoverage(materialID: String, manifest: RangeBakedAssetManifest) -> Set<RangeSourceGeneratedConstantBumpModelIdentity> {
        var tuples = Set<RangeSourceGeneratedConstantBumpModelIdentity>()
        let prototypes = Dictionary(uniqueKeysWithValues: manifest.prototypes.map { ($0.id, $0) })
        for cell in manifest.cells {
            for instance in cell.instances {
                guard let prototype = prototypes[instance.prototypeID] else { continue }
                for lod in prototype.lods {
                    let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                    if bindings.values.contains(materialID) {
                        tuples.insert(.init(ownerID: instance.id, prototypeID: prototype.id, modelResourceID: lod.resourceID))
                    }
                }
                for child in prototype.partitionedChildren ?? [] where child.materialIDs.contains(materialID) {
                    tuples.insert(.init(ownerID: instance.id, prototypeID: prototype.id, modelResourceID: child.resourceID))
                }
            }
        }
        return tuples
    }

    public static func resolve(material: RangeBakedMaterial,
                               resourcesByID: [String: RangeBakedResource],
                               expectedModelIDs: Set<String>? = nil,
                               expectedModelTuples: Set<RangeSourceGeneratedConstantBumpModelIdentity>? = nil) throws -> RangeResolvedSourceGeneratedConstantBump {
        guard material.mode == .pbr, material.opacityMode == "opaque", material.doubleSided == true,
              material.shaderRecipeID == RangeSourceGeneratedConstantBumpContract.recipeID,
              material.shaderContractID == RangeSourceGeneratedConstantBumpContract.contractID,
              material.sourceGeneratedConstantBump != nil,
              material.mapResourceIDs.isEmpty, material.textureCoordinates == nil,
              material.sourceImageGrade == nil, material.sourceNormalMap == nil,
              material.sourceFourImagePBR == nil, material.sourceCoordinateContract == nil,
              material.grassField == nil, material.floorField == nil, material.floorLive == nil,
              material.sourceBunker == nil, material.sourceFloor == nil, material.sourceRampWeight == nil,
              material.mulchLinearDiagnostic == nil else {
            throw RangeSourceGeneratedConstantBumpError.invalid("mutually-exclusive-material-route")
        }
        guard let binding = material.sourceGeneratedConstantBump else { throw RangeSourceGeneratedConstantBumpError.invalid("missing-binding") }
        try RangeSourceGeneratedConstantBumpContract.validate(binding, expectedModelIDs: expectedModelIDs, expectedModelTuples: expectedModelTuples)
        guard let modelResource = resourcesByID[binding.models[0].modelResourceID], modelResource.kind == .model,
              modelResource.sha256 == binding.models[0].modelSHA256 else {
            throw RangeSourceGeneratedConstantBumpError.invalid("model-resource-pin")
        }
        let bytes = try RangeSourceGeneratedConstantBumpCanonical.bytes(binding)
        let digest = RangeCanonicalWire.sha256Hex(bytes)
        guard digest == RangeSourceGeneratedConstantBumpContract.canonicalSHA256 else { throw RangeSourceGeneratedConstantBumpError.invalid("canonical-source-pin") }
        return .init(binding: binding, canonicalBytes: bytes, digest: digest,
                     normalTransport: RangeSourceGeneratedConstantBumpContract.authoredNormalTransport,
                     model: binding.models[0])
    }
}
