import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceRampWeightAuthorityTests: XCTestCase {
    private func fixture(_ name:String)throws->Data { try Data(contentsOf:XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("RampWeightFixtures/"+name)) }
    private func object<T:Encodable>(_ x:T)throws->[String:Any] { try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(x)) as? [String:Any]) }
    private func decode<T:Decodable>(_ type:T.Type,_ o:Any)throws->T { try JSONDecoder().decode(type,from:JSONSerialization.data(withJSONObject:o)) }
    private func manifest()throws->RangeBakedAssetManifest {
        let ms=try JSONDecoder().decode([RangeBakedMaterial].self,from:fixture("MATERIAL_RECORDS.json")),rows=ms[0].sourceRampWeight!.models
        let maps=try (0..<3).map{try RangeSourceRampWeightContract.decodeDescriptor(fixture("resource-\($0).json"))}
        let b=rows[0]
        let old=RangeBakedResource(id:b.sourceModelID,kind:.model,path:"SYNTHETIC-old.usdz",sha256:b.sourceCarrierSHA256,residencyGroup:"test",estimatedDecodedBytes:1_787_986,triangleCount:28_728)
        let carrier=RangeBakedResource(id:b.modelID,kind:.model,path:"SYNTHETIC-carrier.usdz",sha256:b.carrierSHA256,residencyGroup:"test",estimatedDecodedBytes:7_239_456,triangleCount:28_728,submissionCount:3)
        let oldM=rows.map{RangeBakedMaterial(id:$0.sourceMaterialID,mode:.pbr)}
        let selected=RangeBakedLODVariant(id:"SYNTHETIC-bounded",resourceID:carrier.id,minProjectedPixels:1,maxProjectedPixels:2,triangleCount:28_728,textureTier:"sourceScalar2k",profileIDs:["performance","balanced"])
        let p=RangeBakedPrototype(id:b.prototypeID,category:"SYNTHETIC-only",lods:[.init(id:"native",resourceID:old.id,triangleCount:28_728,textureTier:"hero4k"),selected],materialBindings:Dictionary(uniqueKeysWithValues:rows.map{("slot\($0.slot)",$0.sourceMaterialID)}),lodMaterialBindings:[selected.id:Dictionary(uniqueKeysWithValues:rows.map{("slot\($0.slot)",$0.materialID)})],boundsMinimum:.init(-1,-1,-1),boundsMaximum:.init(1,1,1))
        return .init(sceneID:"SYNTHETIC-only-not-a-real-child",source:.init(blendSHA256:String(repeating:"a",count:64),assetFileCount:5,assetTotalBytes:1),visualCoordinateSystem:"realityKitYUp",metersPerUnit:1,axisTransformApplied:true,resources:maps+[old,carrier],materials:ms+oldM,prototypes:[p],cells:[.init(id:"test",boundsMinimum:.init(-2,-2,-2),boundsMaximum:.init(2,2,2),instances:[.init(id:b.ownerID,prototypeID:p.id,transformColumnMajor:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])])],profiles:["performance","balanced","quality"].map{.init(id:$0,preloadHorizonSeconds:1,warmCacheLimitBytes:100_000_000,textureTier:$0=="quality" ? "hero4k":"mobile1k")},cameraPresets:[],anchorsOPS:[],physicsScenePath:"synthetic.json")
    }
    private func authority(_ m:RangeBakedAssetManifest,contract:String=String(repeating:"a",count:64))->RangeSourceRampWeightAuthority {
        let maps=Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)}),materials=m.materials.filter{$0.sourceRampWeight != nil},hash=String(repeating:"a",count:64)
        let slots=materials.map{ x in RangeRampSlotExpectation(observation:.init(path:"/Prototype/slot_\(x.sourceRampWeight!.sourceSlot)",materialName:"SYNTHETIC-\(x.sourceRampWeight!.sourceSlot)",localIndex:0),sourceSlot:x.sourceRampWeight!.sourceSlot,materialID:x.id) }
        return .init(revision:"SYNTHETIC-test-only",manifestSHA256:hash,physicsSHA256:hash,contractSHA256:contract,closureSHA256:hash,admittedManifest:m,materialClosureDigests:Dictionary(uniqueKeysWithValues:materials.map{($0.id,$0.sourceMaterialClosureDigest(resourcesByID:maps))}),selectedLOD:m.prototypes[0].lods[1],slotExpectations:slots)
    }
    func testInternalAuthorityPreparesWholeCohortButDoesNotAdmitScene()throws {
        let m=try manifest(),a=authority(m),c=try a.prepare(manifest:m)
        XCTAssertEqual(c.materials.count,3);XCTAssertEqual(c.resources.count,3);XCTAssertEqual(c.requiredResourceIDs.count,4)
        XCTAssertEqual(c.materials.map{$0.sourceRampWeight!.sourceSlot},[0,1,2])
        for id in c.requiredResourceIDs { XCTAssertThrowsError(try c.requireLeases(c.requiredResourceIDs.subtracting([id]))) }
        XCTAssertNoThrow(try c.requireLeases(c.requiredResourceIDs))
        XCTAssertThrowsError(try m.validated()) { XCTAssertEqual($0 as? RangeSourceRampWeightError,.missingAuthority) }
        let other=try authority(m,contract:String(repeating:"b",count:64)).prepare(manifest:m)
        XCTAssertEqual(c.variantIdentity,other.variantIdentity);XCTAssertNotEqual(c.preparationIdentity,other.preparationIdentity)
    }
    func testAllOldAndNewIdentityProfileCostAndSlotMutationsFailClosed()throws {
        let m=try manifest(),a=authority(m)
        for mode in ["old-sha","new-sha","cost","submission","quality","unbounded","slot","owner","payload","endpoint"] {
            var j=try object(m)
            if ["old-sha","new-sha","cost","submission","payload"].contains(mode) {
                var r=j["resources"] as! [[String:Any]];let i=mode=="old-sha" ? 3 : mode=="payload" ? 0:4
                if mode=="cost"{r[i]["estimatedDecodedBytes"]=1}else if mode=="submission"{r[i]["submissionCount"]=1}else{r[i]["sha256"]=String(repeating:"e",count:64)};j["resources"]=r
            } else if mode=="quality" || mode=="unbounded" || mode=="slot" {
                var p=j["prototypes"] as! [[String:Any]],l=p[0]["lods"] as! [[String:Any]]
                if mode=="quality"{l[1]["profileIDs"]=["quality"]}else if mode=="unbounded"{l[1].removeValue(forKey:"maxProjectedPixels")}else{p[0]["lodMaterialBindings"]=[:]}
                p[0]["lods"]=l;j["prototypes"]=p
            } else if mode=="owner" {
                var cs=j["cells"] as! [[String:Any]],os=cs[0]["instances"] as! [[String:Any]];os[0]["id"]="wrong";cs[0]["instances"]=os;j["cells"]=cs
            } else {
                var ms=j["materials"] as! [[String:Any]],b=ms[0]["sourceRampWeight"] as! [String:Any];b["endpoint0Bits"]=[0,0,0];ms[0]["sourceRampWeight"]=b;j["materials"]=ms
            }
            // Whole-manifest public decoding intentionally remains denied for
            // this unregistered recipe; build only the test-owned value from
            // individually decoded records to exercise the internal boundary.
            XCTAssertThrowsError(try decode(RangeBakedAssetManifest.self,j))
            let changed=RangeBakedAssetManifest(sceneID:m.sceneID,source:m.source,visualCoordinateSystem:m.visualCoordinateSystem,metersPerUnit:m.metersPerUnit,axisTransformApplied:m.axisTransformApplied,
                resources:try decode([RangeBakedResource].self,j["resources"]!),materials:try decode([RangeBakedMaterial].self,j["materials"]!),prototypes:try decode([RangeBakedPrototype].self,j["prototypes"]!),cells:try decode([RangeBakedCell].self,j["cells"]!),profiles:m.profiles,cameraPresets:m.cameraPresets,anchorsOPS:m.anchorsOPS,physicsScenePath:m.physicsScenePath)
            XCTAssertThrowsError(try a.prepare(manifest:changed),mode)
            // Re-minting even a TEST authority cannot bypass structural guards.
            if mode != "payload" && mode != "endpoint" { XCTAssertThrowsError(try authority(changed).prepare(manifest:changed),mode) }
        }
    }
    func testExactPathNameLocalSlotMappingDoesNotInferGlobalIndexFromOrder()throws {
        let c=try authority(manifest()).prepare(manifest:manifest()),es=c.slotExpectations
        let reversed=Array(es.reversed())
        XCTAssertEqual(try RangeSourceRampWeightSlotContract.match(reversed.map(\.observation),expected:es),reversed.map(\.materialID))
        let rows=es.map(\.observation)
        for replacement in [RangeRampSlotObservation(path:rows[0].path,materialName:"",localIndex:0),.init(path:"/different",materialName:rows[0].materialName,localIndex:0),.init(path:rows[0].path,materialName:rows[0].materialName,localIndex:1),rows[1]] {
            var changed=rows;changed[0]=replacement
            XCTAssertThrowsError(try RangeSourceRampWeightSlotContract.match(changed,expected:es))
        }
        XCTAssertThrowsError(try RangeSourceRampWeightSlotContract.match(Array(rows.dropLast()),expected:es))
    }
    func testPreparedCohortRequiresExactWholeBindingAndSeparateQualityModel() throws {
        let m = try manifest(), c = try authority(m).prepare(manifest:m)
        let selected = try XCTUnwrap(m.prototypes[0].lodMaterialBindings[m.prototypes[0].lods[1].id])
        XCTAssertNoThrow(try c.requireBindings(selected,modelResourceID:c.model.id))
        for slot in ["slot0","slot1","slot2"] {
            var missing = selected; missing[slot] = nil
            XCTAssertThrowsError(try c.requireBindings(missing,modelResourceID:c.model.id))
        }
        var swapped = selected
        swapped["slot0"] = selected["slot1"]; swapped["slot1"] = selected["slot0"]
        XCTAssertThrowsError(try c.requireBindings(swapped,modelResourceID:c.model.id))
        var extra = selected; extra["slot3"] = selected["slot0"]
        XCTAssertThrowsError(try c.requireBindings(extra,modelResourceID:c.model.id))
        XCTAssertThrowsError(try c.requireBindings(selected,modelResourceID:m.prototypes[0].lods[0].resourceID))
        XCTAssertThrowsError(try c.requireBindings(m.prototypes[0].materialBindings,modelResourceID:c.model.id))
        // The legacy Q binding remains a different model and material set;
        // this CPU contract check does not execute a whole Q transaction.
        XCTAssertTrue(Set(m.prototypes[0].materialBindings.values).isDisjoint(with:c.materialIDs))
    }
    func testImmutableLoaderAdmissionRejectsMissingMismatchedAndExcludedBeforeRead() throws {
        let m = try manifest(), original = authority(m)
        let allowed = Set(m.resources.map(\.id)).subtracting([m.resources[3].id])
        let a = RangeSourceRampWeightAuthority(revision:original.revision,manifestSHA256:original.manifestSHA256,
            physicsSHA256:original.physicsSHA256,contractSHA256:original.contractSHA256,closureSHA256:original.closureSHA256,
            admittedManifest:m,materialClosureDigests:original.materialClosureDigests,selectedLOD:original.selectedLOD,
            slotExpectations:original.slotExpectations,permittedResourceIDs:allowed)
        let admission = RangeSourceRampWeightLoadAdmission(manifest:m,authority:a)
        var readCalls = 0
        func read(_ gate:RangeSourceRampWeightLoadAdmission,_ id:String) throws {
            try gate.requireResource(id); readCalls += 1
        }
        for id in allowed { XCTAssertNoThrow(try read(admission,id)) }
        let previous = readCalls
        XCTAssertThrowsError(try read(admission,m.resources[3].id))
        XCTAssertThrowsError(try read(admission,"unknown"))
        XCTAssertThrowsError(try read(.init(manifest:m,authority:nil),m.resources[0].id))
        let legacy = RangeBakedAssetManifest(sceneID:"TEST-ONLY-legacy",source:m.source,
            visualCoordinateSystem:m.visualCoordinateSystem,metersPerUnit:m.metersPerUnit,axisTransformApplied:m.axisTransformApplied,
            resources:m.resources,materials:[],prototypes:[],cells:[],profiles:m.profiles,cameraPresets:[],anchorsOPS:[],physicsScenePath:m.physicsScenePath)
        XCTAssertThrowsError(try read(.init(manifest:legacy,authority:a),m.resources[0].id))
        XCTAssertEqual(readCalls,previous)
        XCTAssertNoThrow(try read(.init(manifest:legacy,authority:nil),m.resources[3].id))
        XCTAssertEqual(readCalls,previous+1)
        // This exercises the exact pure admission owned by the app initializer,
        // not execution of the UIKit loader or a real iOS 17 device.
    }

}
