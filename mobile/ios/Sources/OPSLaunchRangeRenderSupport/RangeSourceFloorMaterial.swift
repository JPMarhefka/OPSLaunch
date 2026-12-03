// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Describes one closed source program. Decoding does not mint scene authority.
public struct RangeSourceFloorMapBinding: Codable, Equatable, Sendable {
    public let role: String
    public let resourceID: String
    public let payloadSHA256: String
    public let sourceDescriptorSHA256: String
    public let suppliedTextureMips: RangeSuppliedTextureMips
    private enum CodingKeys: String, CodingKey, CaseIterable { case role, resourceID, payloadSHA256, sourceDescriptorSHA256, suppliedTextureMips }
    public init(from decoder: Decoder) throws {
        let c=try rangeImageWireContainer(decoder,CodingKeys.self)
        role=try c.decode(String.self,forKey:.role)
        resourceID=try c.decode(String.self,forKey:.resourceID)
        payloadSHA256=try c.decode(String.self,forKey:.payloadSHA256)
        sourceDescriptorSHA256=try c.decode(String.self,forKey:.sourceDescriptorSHA256)
        suppliedTextureMips=try c.decode(RangeSuppliedTextureMips.self,forKey:.suppliedTextureMips)
    }
}

public struct RangeSourceFloorBinding: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let program: RangeSourceFloorProgram
    public let sourceGraphSHA256: String
    public let sourceObservationSHA256: String
    public let compilerBranchSHA256: String
    public let operationBits: [String:[UInt32]]
    public let policies: [String:String]
    public let maps: [RangeSourceFloorMapBinding]
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, program, sourceGraphSHA256, sourceObservationSHA256, compilerBranchSHA256, operationBits, policies, maps }
    public init(from decoder: Decoder) throws {
        let c=try rangeImageWireContainer(decoder,CodingKeys.self)
        schemaVersion=try c.decode(UInt32.self,forKey:.schemaVersion)
        program=try c.decode(RangeSourceFloorProgram.self,forKey:.program)
        sourceGraphSHA256=try c.decode(String.self,forKey:.sourceGraphSHA256)
        sourceObservationSHA256=try c.decode(String.self,forKey:.sourceObservationSHA256)
        compilerBranchSHA256=try c.decode(String.self,forKey:.compilerBranchSHA256)
        operationBits=try c.decode([String:[UInt32]].self,forKey:.operationBits)
        policies=try c.decode([String:String].self,forKey:.policies)
        maps=try c.decode([RangeSourceFloorMapBinding].self,forKey:.maps)
    }
}

public struct RangeSourceFloorSection: Codable, Equatable, Sendable {
    public let sourceSlot: UInt32
    public let triangleCount: UInt32
    public let dataMaterial: String
    public let effectiveMaterial: String
    public let link: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case sourceSlot, triangleCount, dataMaterial, effectiveMaterial, link }
    public init(from decoder: Decoder) throws {
        let c=try rangeImageWireContainer(decoder,CodingKeys.self)
        sourceSlot=try c.decode(UInt32.self,forKey:.sourceSlot)
        triangleCount=try c.decode(UInt32.self,forKey:.triangleCount)
        dataMaterial=try c.decode(String.self,forKey:.dataMaterial)
        effectiveMaterial=try c.decode(String.self,forKey:.effectiveMaterial)
        link=try c.decode(String.self,forKey:.link)
    }
}

public enum RangeSourceFloorContract {
    public static let roles=["baseColor","roughness","height","ambientOcclusion"]
    public static func operationBits(_ p:RangeSourceFloorProgram)->[String:[UInt32]] {
        switch p {
        case .fringe: return [
            "broadNoise":[1027101164,1073741824,1057803469,1073741824,0],
            "broadRamp0":[1045220557,1063507722,1064011039,1063004406,1065353216],
            "broadRamp1":[1061997773,1066024305,1065856532,1066108191,1065353216],
            "bump":[1057803469,1002740646,1036831949],
            "filmWeights":[1046068752,1060574547,1033099722],
            "fineScan":[1082130432],
            "heightRange":[1036831949,1055286886,0,1065353216],
            "mowingLocation":[0,0,0],
            "mowingRamp0":[1045220557,1060991140,1061997773,1060655596,1065353216],
            "mowingRamp1":[1061997773,1067366482,1066863165,1067030938,1065353216],
            "mowingRotation":[0,0,1053071369],
            "mowingScale":[1065353216,1065353216,1065353216],
            "mowingWave":[1025563004,0,1065353216,1065353216,1056964608,0],
            "multiplyFactors":[1065353216,1065353216,0,1054280253],
            "objectLocation":[0,0,0],
            "objectRotation":[0,0,1053071369],
            "objectScale":[1055622431,1055622431,1065353216],
            "palette":[1032939635,1042066440,1024148374,1065353216],
            "roughnessRange":[0,1065353216,1059145646,1061997773],
            "scanRange":[1038174126,1050253722,1055622431,1068205343],
            "sourceIORSpecular":[1069547520,1049582633],
        ]
        case .green: return [
            "broadNoise":[1027101164,1073741824,1057803469,1073741824,0],
            "broadRamp0":[1045220557,1063507722,1064011039,1063004406,1065353216],
            "broadRamp1":[1061997773,1066024305,1065856532,1066108191,1065353216],
            "bump":[1057803469,991775058,1036831949],
            "filmWeights":[1046068752,1060574547,1033099722],
            "fineScan":[1090519040],
            "heightRange":[1036831949,1055286886,0,1065353216],
            "mowingLocation":[0,0,0],
            "mowingRamp0":[1045220557,1060991140,1061997773,1060655596,1065353216],
            "mowingRamp1":[1061997773,1067366482,1066863165,1067030938,1065353216],
            "mowingRotation":[0,0,3204068829],
            "mowingScale":[1065353216,1065353216,1065353216],
            "mowingWave":[1029076816,0,1065353216,1065353216,1056964608,0],
            "multiplyFactors":[1065353216,1065353216,1042536202,1054280253],
            "objectLocation":[0,0,0],
            "objectRotation":[0,0,3204068829],
            "objectScale":[1056964608,1056964608,1065353216],
            "palette":[1037503037,1046898278,1032000111,1065353216],
            "roughnessRange":[0,1065353216,1057635697,1060487823],
            "scanRange":[1038174126,1050253722,1055622431,1068205343],
            "sourceIORSpecular":[1069547520,1049582633],
        ]
        }
    }
    public static let sourceGraphSHA256="ac6e2b3709a480c162ed16cecdb621b49a9474b5ff49b7b9e9264dc02da26946"
    public static let sourceObservationSHA256="ed35819440200279ff56fb68161b5e5dbc2e51af11c11d6492fa557fed2f6e97"
    public static let compilerBranchSHA256="e105769601347ac475e646be242f340252c76119951bf8996bb032312825fbf9"
    public static let policies:[String:String]=[
        "coordinates":"identitySourceOwnerInverseQObjectAndWorldV1",
        "normal":"savedSmoothPOINTNormalizeAfterInterpolationV1",
        "permutation":"sourceSlotStableGatherV1",
        "sampler":"objectXYFlipVRepeatLinearMipLinearAniso4CandidateV1",
        "colour":"sampledP3InverseBSourceOperationsBV1",
        "film":"controlledFilm1046068752_1060574547_1033099722V1",
        "noise":"nativeNormalizedFBMDiagnosticV1",
        "bump":"sourceWorldRasterBumpConditionalWorldV1",
        "brdf":"nativeDefaultPBROpaqueV1"]
    static func require(_ condition:Bool,_ message:String)throws { try RangeSourceFloorOperations.require(condition,message) }
    public static func validate(_ b:RangeSourceFloorBinding)throws {
        try require(b.schemaVersion==1 && b.sourceGraphSHA256==sourceGraphSHA256 &&
            b.sourceObservationSHA256==sourceObservationSHA256 && b.compilerBranchSHA256==compilerBranchSHA256,
            "floor-source-program")
        try require(b.operationBits==operationBits(b.program) && b.operationBits.values.joined().allSatisfy{Float(bitPattern:$0).isFinite},"floor-source-words")
        try require(b.policies==policies,"floor-policy")
        try require(b.maps.map(\.role)==roles && Set(b.maps.map(\.resourceID)).count==4 && Set(b.maps.map(\.payloadSHA256)).count==4,"floor-four-ordered-roles")
        for (i,m) in b.maps.enumerated() {
            try require(!m.resourceID.isEmpty && m.resourceID.utf8.count<=512 && RangeSuppliedTextureContract.hash(m.payloadSHA256) && RangeSuppliedTextureContract.hash(m.sourceDescriptorSHA256),"floor-map-identity")
            let bytes=try RangeSuppliedTextureContract.validate(m.suppliedTextureMips),p=m.suppliedTextureMips
            try require(bytes==11_184_808 && p.levels.count==11 && p.levels[0].width==1024 && p.levels[0].height==1024 && p.interpretation==(i==0 ? "linearDisplayP3D65":"sourceNonColorRGB"),"floor-map-role-policy")
        }
    }
    /// These are finite source section forms, not authorization for an owner.
    /// Actual model/owner/triangle correspondence requires exact child authority.
    public static func validateSections(_ sections:[RangeSourceFloorSection],program:RangeSourceFloorProgram)throws {
        try require(!sections.isEmpty && sections.count<=2 && sections.enumerated().allSatisfy{
            $0.element.sourceSlot==UInt32($0.offset) && $0.element.triangleCount>0 && $0.element.triangleCount<=1_000_000 && $0.element.effectiveMaterial==program.rawValue
        },"floor-source-sections")
        if sections.count==2 {
            try require(program == .green && sections.map(\.dataMaterial)==["Pass24_PuttingTurf","Pass24_PuttingStripe"] && sections.allSatisfy{$0.link=="OBJECT"},"floor-putting-two-slots")
        } else {
            let s=sections[0]
            try require((s.link=="DATA" && s.dataMaterial==program.rawValue) ||
                (program == .fringe && s.link=="OBJECT" && s.dataMaterial=="Pass24_CollarTurf"),"floor-effective-override")
        }
    }
    public static func canonicalBytes(_ binding:RangeSourceFloorBinding?)throws->Data {
        guard let b=binding else { return Data() };try validate(b)
        var w=RangeFourImageWriter();try w.string("Native29SourceFloorProgramCanonicalV1");w.uint(b.schemaVersion)
        for s in [b.program.rawValue,b.sourceGraphSHA256,b.sourceObservationSHA256,b.compilerBranchSHA256] { try w.string(s) }
        w.uint(UInt32(b.policies.count))
        for key in RangeCanonicalWire.utf8Sorted(Array(b.policies.keys)) { try w.string(key);try w.string(b.policies[key]!) }
        w.uint(UInt32(b.operationBits.count))
        for key in RangeCanonicalWire.utf8Sorted(Array(b.operationBits.keys)) { try w.string(key);let words=b.operationBits[key]!;w.uint(UInt32(words.count));words.forEach{w.uint($0)} }
        w.uint(UInt32(b.maps.count))
        for m in b.maps {
            for s in [m.role,m.resourceID,m.payloadSHA256,m.sourceDescriptorSHA256] { try w.string(s) }
            try w.bytes(RangeSuppliedTextureContract.canonicalBytes(m.suppliedTextureMips))
        }
        return w.data
    }
}

/// Sixteen Float4 lanes (256B), derived only from the strict finite program.
public struct RangeSourceFloorUniforms:Sendable {
    public var objectScaleScan,objectLocationRotation,mowingLocationRotation,mowingScaleWave:SIMD4<Float>
    public var palette,factors,noise,broad0,broad1,mowing0,mowing1,scan,roughness,height,bump,weights:SIMD4<Float>
    public init(_ b:RangeSourceFloorBinding)throws {
        try RangeSourceFloorContract.validate(b)
        func values(_ key:String)->[Float] { b.operationBits[key]!.map(Float.init(bitPattern:)) }
        func vector(_ key:String)->SIMD4<Float> { let a=values(key);return [a[0],a[1],a[2],a.count>3 ? a[3]:0] }
        func ramp(_ key:String)->SIMD4<Float> { let a=values(key);return [a[1],a[2],a[3],a[0]] }
        objectScaleScan=vector("objectScale");objectScaleScan.w=values("fineScan")[0]
        objectLocationRotation=vector("objectLocation");objectLocationRotation.w=values("objectRotation")[2]
        mowingLocationRotation=vector("mowingLocation");mowingLocationRotation.w=values("mowingRotation")[2]
        mowingScaleWave=vector("mowingScale");mowingScaleWave.w=values("mowingWave")[0]
        palette=vector("palette");factors=vector("multiplyFactors");noise=vector("broadNoise")
        broad0=ramp("broadRamp0");broad1=ramp("broadRamp1");mowing0=ramp("mowingRamp0");mowing1=ramp("mowingRamp1")
        scan=vector("scanRange");roughness=vector("roughnessRange");height=vector("heightRange");bump=vector("bump");weights=vector("filmWeights")
        try RangeSourceFloorContract.require(MemoryLayout<Self>.size==256 && MemoryLayout<Self>.stride==256 && MemoryLayout<Self>.alignment==16,"floor-uniform-layout")
    }
}
