// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public struct RangeSourceRampWeightModelBinding: Codable, Equatable, Sendable {
    public let ownerID: String
    public let prototypeID: String
    public let sourceModelID: String
    public let sourceCarrierSHA256: String
    public let modelID: String
    public let sourceMaterialID: String
    public let materialID: String
    public let slot: UInt32
    public let carrierSHA256: String
    public let sectionAuthoritySHA256: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case ownerID, prototypeID, sourceModelID, sourceCarrierSHA256, modelID, sourceMaterialID, materialID, slot, carrierSHA256, sectionAuthoritySHA256 }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        ownerID = try c.decode(String.self, forKey: .ownerID)
        prototypeID = try c.decode(String.self, forKey: .prototypeID)
        sourceModelID = try c.decode(String.self, forKey: .sourceModelID)
        sourceCarrierSHA256 = try c.decode(String.self, forKey: .sourceCarrierSHA256)
        modelID = try c.decode(String.self, forKey: .modelID)
        sourceMaterialID = try c.decode(String.self, forKey: .sourceMaterialID)
        materialID = try c.decode(String.self, forKey: .materialID)
        slot = try c.decode(UInt32.self, forKey: .slot)
        carrierSHA256 = try c.decode(String.self, forKey: .carrierSHA256)
        sectionAuthoritySHA256 = try c.decode(String.self, forKey: .sectionAuthoritySHA256)
    }
}

public struct RangeSourceRampWeightBinding: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let sourceSlot: UInt32
    public let weightResourceID: String
    public let sourceGraphSHA256: String
    public let sourceGraphCanonicalSHA256: String
    public let sourceProgramSHA256: String
    public let sourceContractSHA256: String
    public let descriptorSHA256: String
    public let sourceBindingSHA256: String
    public let representationColorAuthority: String
    public let representationColorAuthoritySHA256: String
    public let receiverOutputPolicySHA256: String
    public let parentManifestSHA256: String
    public let parentAppContractSHA256: String
    public let physicsSHA256: String
    public let endpoint0Bits: [UInt32]
    public let endpoint1Bits: [UInt32]
    public let roughnessBits: UInt32
    public let metallicBits: UInt32
    public let opacityBits: UInt32
    public let sourceIORBits: UInt32
    public let sourceSpecularIORLevelBits: UInt32
    public let outputMatrixBits: [UInt32]
    public let reconstructionPolicy: String
    public let uvPolicy: String
    public let samplerPolicy: String
    public let models: [RangeSourceRampWeightModelBinding]
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, sourceSlot, weightResourceID, sourceGraphSHA256, sourceGraphCanonicalSHA256, sourceProgramSHA256, sourceContractSHA256, descriptorSHA256, sourceBindingSHA256, representationColorAuthority, representationColorAuthoritySHA256, receiverOutputPolicySHA256, parentManifestSHA256, parentAppContractSHA256, physicsSHA256, endpoint0Bits, endpoint1Bits, roughnessBits, metallicBits, opacityBits, sourceIORBits, sourceSpecularIORLevelBits, outputMatrixBits, reconstructionPolicy, uvPolicy, samplerPolicy, models }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        sourceSlot = try c.decode(UInt32.self, forKey: .sourceSlot)
        weightResourceID = try c.decode(String.self, forKey: .weightResourceID)
        sourceGraphSHA256 = try c.decode(String.self, forKey: .sourceGraphSHA256)
        sourceGraphCanonicalSHA256 = try c.decode(String.self, forKey: .sourceGraphCanonicalSHA256)
        sourceProgramSHA256 = try c.decode(String.self, forKey: .sourceProgramSHA256)
        sourceContractSHA256 = try c.decode(String.self, forKey: .sourceContractSHA256)
        descriptorSHA256 = try c.decode(String.self, forKey: .descriptorSHA256)
        sourceBindingSHA256 = try c.decode(String.self, forKey: .sourceBindingSHA256)
        representationColorAuthority = try c.decode(String.self, forKey: .representationColorAuthority)
        representationColorAuthoritySHA256 = try c.decode(String.self, forKey: .representationColorAuthoritySHA256)
        receiverOutputPolicySHA256 = try c.decode(String.self, forKey: .receiverOutputPolicySHA256)
        parentManifestSHA256 = try c.decode(String.self, forKey: .parentManifestSHA256)
        parentAppContractSHA256 = try c.decode(String.self, forKey: .parentAppContractSHA256)
        physicsSHA256 = try c.decode(String.self, forKey: .physicsSHA256)
        endpoint0Bits = try c.decode([UInt32].self, forKey: .endpoint0Bits)
        endpoint1Bits = try c.decode([UInt32].self, forKey: .endpoint1Bits)
        roughnessBits = try c.decode(UInt32.self, forKey: .roughnessBits)
        metallicBits = try c.decode(UInt32.self, forKey: .metallicBits)
        opacityBits = try c.decode(UInt32.self, forKey: .opacityBits)
        sourceIORBits = try c.decode(UInt32.self, forKey: .sourceIORBits)
        sourceSpecularIORLevelBits = try c.decode(UInt32.self, forKey: .sourceSpecularIORLevelBits)
        outputMatrixBits = try c.decode([UInt32].self, forKey: .outputMatrixBits)
        reconstructionPolicy = try c.decode(String.self, forKey: .reconstructionPolicy)
        uvPolicy = try c.decode(String.self, forKey: .uvPolicy)
        samplerPolicy = try c.decode(String.self, forKey: .samplerPolicy)
        models = try c.decode([RangeSourceRampWeightModelBinding].self, forKey: .models)
    }
}

/// Wire/canonical validation only. These values do not prepare a capability.
public enum RangeSourceRampWeightMaterialContract {
    public static let recipeID = "sourceRampWeightDiagnosticV1"
    public static let contractID = "Native29SourceRampWeightDiagnosticV1"
    public static let receiverOutputPolicySHA256 = "2d0900ea81a87513f976931656aff31efc5ea0c7b85d18783ea2825747fdaf7d"
    public static let outputMatrixBits:[UInt32] = [1062374622,1043713162,846934414,1023932063,1064796310,3004016349,1015804119,1033127196,1063851989]
    private static func require(_ b:Bool,_ reason:String) throws { try RangeSourceRampWeightContract.require(b,reason) }
    static func ordered(_ models:[RangeSourceRampWeightModelBinding]) -> [RangeSourceRampWeightModelBinding] {
        models.sorted { RangeCanonicalWire.utf8OrdinalLess($0.materialID,$1.materialID) }
    }
    public static func decodeBinding(_ data:Data) throws -> RangeSourceRampWeightBinding {
        try require(data.count<=65_536,"binding-cap")
        var scanner=RangeRampIntegerJSON(data);_ = try scanner.validate()
        let b=try JSONDecoder().decode(RangeSourceRampWeightBinding.self,from:data)
        try validate(b);return b
    }
    public static func validate(_ b:RangeSourceRampWeightBinding) throws {
        try require(b.schemaVersion == 1 && b.sourceSlot<3 && !b.weightResourceID.isEmpty,"ramp-binding")
        try require([b.sourceGraphSHA256,b.sourceGraphCanonicalSHA256,b.sourceProgramSHA256,b.sourceContractSHA256,
            b.descriptorSHA256,b.sourceBindingSHA256,b.representationColorAuthoritySHA256,b.parentManifestSHA256,
            b.parentAppContractSHA256,b.physicsSHA256].allSatisfy(RangeSourceRampWeightContract.hash),"ramp-source-pins")
        try require(b.representationColorAuthority == "canonicalLinearRec709_afterLiteralRampReconstruction" &&
            b.representationColorAuthoritySHA256 == b.descriptorSHA256 && b.receiverOutputPolicySHA256 == receiverOutputPolicySHA256 &&
            b.outputMatrixBits == outputMatrixBits && b.reconstructionPolicy == "literalFloat32RampThenReceiverMatrixNoFMAV1" &&
            b.uvPolicy == "uv0FlipVCandidateV1" && b.samplerPolicy == "normalizedClampLinearMipLinearAniso4CandidateV1","ramp-policy")
        try require(b.endpoint0Bits.count==3 && b.endpoint1Bits.count==3 &&
            (b.endpoint0Bits+b.endpoint1Bits).allSatisfy { let x=Float(bitPattern:$0);return x.isFinite && x>=0 && x<=1 } &&
            b.roughnessBits == 1058810102 && b.metallicBits == 0 && b.opacityBits == 1065353216 &&
            b.sourceIORBits == 1069547520 && b.sourceSpecularIORLevelBits == 1056964608,"ramp-source-constants")
        let ms=b.models
        try require(ms.count==3 && Set(ms.map(\.slot)) == [0,1,2] && Set(ms.map(\.materialID)).count==3 &&
            Set(ms.map(\.sourceMaterialID)).count==3,"ramp-three-sections")
        guard let first=ms.first else { throw RangeSourceRampWeightError.invalid("ramp-empty-coverage") }
        for m in ms {
            try require([m.ownerID,m.prototypeID,m.sourceModelID,m.modelID,m.sourceMaterialID,m.materialID].allSatisfy { !$0.isEmpty && $0.utf8.count<=256 } &&
                m.modelID != m.sourceModelID && m.materialID != m.sourceMaterialID &&
                m.ownerID == first.ownerID && m.prototypeID == first.prototypeID && m.sourceModelID == first.sourceModelID &&
                m.sourceCarrierSHA256 == first.sourceCarrierSHA256 && RangeSourceRampWeightContract.hash(m.sourceCarrierSHA256) &&
                m.modelID == first.modelID && m.carrierSHA256 == first.carrierSHA256 &&
                RangeSourceRampWeightContract.hash(m.carrierSHA256) && m.sectionAuthoritySHA256 == b.sourceContractSHA256,
                "ramp-model-coverage")
        }
    }
    static func resource(binding b:RangeSourceRampWeightBinding,mapResourceIDs:[String:String],resourcesByID:[String:RangeBakedResource]) throws -> RangeBakedResource {
        try validate(b)
        try require(mapResourceIDs == ["rampWeightResourceID":b.weightResourceID],"ramp-map-binding")
        guard let r=resourcesByID[b.weightResourceID],let p=r.sourceRampWeightMips else { throw RangeSourceRampWeightError.invalid("ramp-map-missing") }
        try RangeSourceRampWeightContract.validate(resource:r)
        try require(r.id == b.weightResourceID && p.descriptorSHA256 == b.descriptorSHA256 &&
            p.sourceBindingSHA256 == b.sourceBindingSHA256 && p.sourceContractSHA256 == b.sourceContractSHA256,"ramp-map-source")
        return r
    }
    public static func validate(material m:RangeBakedMaterial,resourcesByID:[String:RangeBakedResource]) throws {
        guard let b=m.sourceRampWeight else { throw RangeSourceRampWeightError.invalid("ramp-binding-missing") }
        _ = try resource(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:resourcesByID)
        try require(m.shaderRecipeID == recipeID && m.shaderContractID == contractID && m.mode == .pbr && m.opacityMode == "opaque" &&
            m.sourceImageGrade == nil && m.sourceNormalMap == nil && m.sourceFourImagePBR == nil && m.mulchLinearDiagnostic == nil &&
            m.sourceBunker == nil && m.sourceCoordinateContract == nil && (m.textureCoordinates?.isEmpty ?? true) &&
            m.grassField == nil && m.floorField == nil && m.floorLive == nil && m.sourceMaterialRandomInvariant == nil,"ramp-recipe")
        try require(b.models.first(where:{$0.slot==b.sourceSlot})?.materialID == m.id,"ramp-material-slot")
        try require(m.scalarParameters == ["Roughness":Double(Float(bitPattern:b.roughnessBits)),"Metallic":0,"Alpha":1],"ramp-material-scalars")
    }
    /// All three siblings are mandatory. A later async factory must also retain
    /// and revalidate all three current-generation leases before publishing.
    public static func validateCohort(materials:[RangeBakedMaterial],resourcesByID:[String:RangeBakedResource]) throws {
        try require(materials.count==3 && Set(materials.map(\.id)).count==3,"ramp-cohort-count")
        for m in materials { try validate(material:m,resourcesByID:resourcesByID) }
        let bs=materials.map{$0.sourceRampWeight!},first=bs[0]
        try require(Set(bs.map(\.sourceSlot)) == [0,1,2] && Set(bs.map(\.weightResourceID)).count==3,"ramp-cohort-slots")
        for b in bs {
            try require(ordered(b.models)==ordered(first.models) && b.parentManifestSHA256==first.parentManifestSHA256 &&
                b.parentAppContractSHA256==first.parentAppContractSHA256 && b.physicsSHA256==first.physicsSHA256 &&
                b.sourceContractSHA256==first.sourceContractSHA256,"ramp-cohort-authority")
        }
    }
}

public enum RangeSourceRampWeightCanonical {
    /// Fixed V1 order documented with full Swift-produced byte vectors. Nil adds
    /// no marker. Model rows sort by materialID using UTF8 ordinal comparison.
    public static func bytes(binding:RangeSourceRampWeightBinding?,mapResourceIDs:[String:String],resourcesByID:[String:RangeBakedResource]) throws -> Data {
        guard let b=binding else { return Data() }
        let r=try RangeSourceRampWeightMaterialContract.resource(binding:b,mapResourceIDs:mapResourceIDs,resourcesByID:resourcesByID)
        var w=RangeFourImageWriter();try w.string("Native29SourceRampWeightMaterialCanonicalV1");w.uint(b.schemaVersion);w.uint(b.sourceSlot)
        for s in [b.weightResourceID,b.sourceGraphSHA256,b.sourceGraphCanonicalSHA256,b.sourceProgramSHA256,b.sourceContractSHA256,
            b.descriptorSHA256,b.sourceBindingSHA256,b.representationColorAuthority,b.representationColorAuthoritySHA256,
            b.receiverOutputPolicySHA256,b.parentManifestSHA256,b.parentAppContractSHA256,b.physicsSHA256] { try w.string(s) }
        for words in [b.endpoint0Bits,b.endpoint1Bits] { w.uint(UInt32(words.count));words.forEach { w.uint($0) } }
        for n in [b.roughnessBits,b.metallicBits,b.opacityBits,b.sourceIORBits,b.sourceSpecularIORLevelBits] { w.uint(n) }
        w.uint(UInt32(b.outputMatrixBits.count));b.outputMatrixBits.forEach { w.uint($0) }
        for s in [b.reconstructionPolicy,b.uvPolicy,b.samplerPolicy] { try w.string(s) }
        w.uint(UInt32(b.models.count))
        for m in RangeSourceRampWeightMaterialContract.ordered(b.models) {
            for s in [m.ownerID,m.prototypeID,m.sourceModelID,m.sourceCarrierSHA256,m.modelID,m.sourceMaterialID,m.materialID] { try w.string(s) }
            w.uint(m.slot);try w.string(m.carrierSHA256);try w.string(m.sectionAuthoritySHA256)
        }
        for s in ["rampWeightResourceID",r.id,r.sha256,r.semantic!,r.colorSpace!,r.format!,"r16f"] { try w.string(s) }
        for n:UInt32 in [2048,2048,12,1] { w.uint(n) }
        try w.bytes(RangeSourceRampWeightContract.canonicalBytes(r.sourceRampWeightMips))
        return w.data
    }
}
