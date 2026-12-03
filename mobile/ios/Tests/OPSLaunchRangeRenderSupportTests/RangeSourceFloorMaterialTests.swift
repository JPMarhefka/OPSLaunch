import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFloorMaterialTests: XCTestCase {
    func object(_ p:RangeSourceFloorProgram)throws->[String:Any] {
        let url=try XCTUnwrap(Bundle.module.url(forResource:p.rawValue,withExtension:"json",subdirectory:"SourceFloorFixtures"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
    }
    func decode(_ j:[String:Any])throws->RangeSourceFloorBinding { try JSONDecoder().decode(RangeSourceFloorBinding.self,from:JSONSerialization.data(withJSONObject:j)) }
    func reject(_ mutate:(inout [String:Any])->Void,file:StaticString=#filePath,line:UInt=#line)throws {
        var j=try object(.fringe);mutate(&j)
        XCTAssertThrowsError(try RangeSourceFloorContract.validate(decode(j)),file:file,line:line)
    }
    func testBothGenuineProgramPoliciesAndEightDescriptorRoles()throws {
        for program in RangeSourceFloorProgram.allCases {
            let b=try decode(object(program));try RangeSourceFloorContract.validate(b)
            XCTAssertEqual(b.maps.map(\.role),["baseColor","roughness","height","ambientOcclusion"])
            XCTAssertEqual(try b.maps.map { try RangeSuppliedTextureContract.validate($0.suppliedTextureMips) }.reduce(UInt32(0),+),44_739_232)
            XCTAssertEqual(b.operationBits["filmWeights"],[1046068752,1060574547,1033099722])
            XCTAssertFalse(try RangeSourceFloorContract.canonicalBytes(b).isEmpty)
        }
        XCTAssertEqual(try RangeSourceFloorContract.canonicalBytes(nil),Data())
    }
    func testUnknownFieldsProgramNonfiniteBitsAndUnselectedPoliciesReject()throws {
        try reject{$0["extra"]=true};try reject{$0["program"]="Target_Bunker"};try reject{$0["sourceGraphSHA256"]=String(repeating:"0",count:64)}
        try reject { j in var w=j["operationBits"] as! [String:[UInt32]];w["broadNoise"]![0]=0x7f800000;j["operationBits"]=w }
        try reject { j in var w=j["operationBits"] as! [String:[UInt32]];w["unusedNormalStrength"]=[1065353216];j["operationBits"]=w }
        for key in ["coordinates","normal","sampler","colour","film","noise","bump","brdf","permutation"] {
            try reject { j in var p=j["policies"] as! [String:String];p[key]="invented";j["policies"]=p }
        }
    }
    func testWrongRoleSwappedInterpretationAndMipRuleReject()throws {
        try reject { j in var m=j["maps"] as! [[String:Any]];m.swapAt(1,2);j["maps"]=m }
        try reject { j in var m=j["maps"] as! [[String:Any]];m[1]["resourceID"]=m[0]["resourceID"];j["maps"]=m }
        try reject { j in var m=j["maps"] as! [[String:Any]];m[1]["extra"]=false;j["maps"]=m }
        try reject { j in var m=j["maps"] as! [[String:Any]];m[0]["suppliedTextureMips"]=m[1]["suppliedTextureMips"];j["maps"]=m }
        try reject { j in var m=j["maps"] as! [[String:Any]],p=m[1]["suppliedTextureMips"] as! [String:Any];p["mipRule"]="unquantizedFloat32BoxV1";m[1]["suppliedTextureMips"]=p;j["maps"]=m }
    }
    func testCanonicalOrderIsStableButResourceAndSourceDescriptorIdentityMatter()throws {
        let a=try object(.fringe);let bytes=try RangeSourceFloorContract.canonicalBytes(decode(a))
        let reordered=Dictionary(uniqueKeysWithValues:a.sorted{$0.key>$1.key}.map{($0.key,$0.value)})
        XCTAssertEqual(bytes,try RangeSourceFloorContract.canonicalBytes(decode(reordered)))
        for key in ["resourceID","payloadSHA256","sourceDescriptorSHA256"] {
            var j=a,m=j["maps"] as! [[String:Any]];m[0][key]=key=="resourceID" ? "fixture-other":String(repeating:"a",count:64);j["maps"]=m
            XCTAssertNotEqual(bytes,try RangeSourceFloorContract.canonicalBytes(decode(j)))
        }
        XCTAssertNotEqual(bytes,try RangeSourceFloorContract.canonicalBytes(decode(object(.green))))
    }
    func testBothPuttingGreenSourceSlotsAndEffectiveObjectOverridesRemainDistinct()throws {
        func sections(_ rows:[[String:Any]])throws->[RangeSourceFloorSection] { try JSONDecoder().decode([RangeSourceFloorSection].self,from:JSONSerialization.data(withJSONObject:rows)) }
        let a:[String:Any]=["sourceSlot":0,"triangleCount":4834,"dataMaterial":"Pass24_PuttingTurf","effectiveMaterial":"Target_Green","link":"OBJECT"]
        let b:[String:Any]=["sourceSlot":1,"triangleCount":4606,"dataMaterial":"Pass24_PuttingStripe","effectiveMaterial":"Target_Green","link":"OBJECT"]
        try RangeSourceFloorContract.validateSections(sections([a,b]),program:.green)
        for rows in [[b,a],[a],[a,a]] { XCTAssertThrowsError(try RangeSourceFloorContract.validateSections(sections(rows),program:.green)) }
        var bad=b;bad["link"]="DATA";XCTAssertThrowsError(try RangeSourceFloorContract.validateSections(sections([a,bad]),program:.green))
        bad=b;bad["effectiveMaterial"]="Pass24_PuttingStripe";XCTAssertThrowsError(try RangeSourceFloorContract.validateSections(sections([a,bad]),program:.green))
    }
}
