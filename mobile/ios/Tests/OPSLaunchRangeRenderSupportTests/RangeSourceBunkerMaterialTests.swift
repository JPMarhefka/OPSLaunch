import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceBunkerMaterialTests: XCTestCase {
    private func decode<T: Decodable>(_ type:T.Type,_ object:Any) throws -> T { try JSONDecoder().decode(type,from:JSONSerialization.data(withJSONObject:object)) }
    private func object<T: Encodable>(_ value:T) throws -> [String:Any] { try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as? [String:Any]) }
    private func records() throws -> (RangeBakedMaterial,[RangeBakedResource],RangeBakedResource) {
        let url=try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("BunkerFrameFixtures/SYNTHETIC_MATERIAL.json")
        let f=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
        return (try decode(RangeBakedMaterial.self,f["material"]!),try decode([RangeBakedResource].self,f["resources"]!),try decode(RangeBakedResource.self,f["model"]!))
    }
    private func manifest() throws -> RangeBakedAssetManifest {
        let (m,rs,model)=try records(),b=m.sourceBunker!.models[0]
        let old=RangeBakedMaterial(id:"old-bunker",mode:.pbr,mapResourceIDs:["baseColorResourceID":"old-base"])
        let oldBase=RangeBakedResource(id:"old-base",kind:.texture,path:"old.png",sha256:String(repeating:"a",count:64),residencyGroup:"old",estimatedDecodedBytes:4)
        let oldModel=RangeBakedResource(id:b.sourceResourceID,kind:.model,path:"old.usdz",sha256:String(repeating:"b",count:64),residencyGroup:"old",estimatedDecodedBytes:100,triangleCount:model.triangleCount)
        let p=RangeBakedPrototype(id:b.prototypeID,category:"test-only",lods:[.init(id:"native",resourceID:oldModel.id,triangleCount:model.triangleCount,textureTier:"hero4k"),.init(id:RangeSourceBunkerContract.lodID,resourceID:model.id,triangleCount:model.triangleCount,textureTier:"mobile1k",profileIDs:["performance","balanced"])],materialBindings:["slot0":old.id],lodMaterialBindings:[RangeSourceBunkerContract.lodID:["slot0":m.id]],boundsMinimum:.init(-1,-1,-1),boundsMaximum:.init(1,1,1))
        return .init(sceneID:"SYNTHETIC-bunker-only",source:.init(blendSHA256:String(repeating:"a",count:64),assetFileCount:7,assetTotalBytes:120),visualCoordinateSystem:"realityKitYUp",metersPerUnit:1,axisTransformApplied:true,resources:rs+[model,oldModel,oldBase],materials:[m,old],prototypes:[p],cells:[.init(id:"cell",boundsMinimum:.init(-2,-2,-2),boundsMaximum:.init(2,2,2),instances:[.init(id:b.ownerID,prototypeID:p.id,transformColumnMajor:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])])],profiles:["performance","balanced","quality"].map{.init(id:$0,preloadHorizonSeconds:1.5,warmCacheLimitBytes:100_000_000,textureTier:$0=="quality" ? "hero4k":"mobile1k")},cameraPresets:Native29RangeSourceContext.fixture(scene:.privateCourseDrivingRange).visualManifest.cameraPresets,anchorsOPS:[],physicsScenePath:"physics.json")
    }
    private func authority(_ m:RangeBakedAssetManifest) -> RangeSourceBunkerAuthority {
        let h=String(repeating:"a",count:64),r=Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)})
        return .init(revision:"SYNTHETIC-only",manifestSHA256:h,physicsSHA256:h,contractSHA256:h,closureSHA256:h,admittedManifest:m,materialClosureDigests:[m.materials[0].id:m.materials[0].sourceMaterialClosureDigest(resourcesByID:r)])
    }
    func testPresentSourceBunkerBindingMustNotSilentlyDisappear() throws {
        let data = Data(#"{"id":"test-only","mode":"pbr","mapResourceIDs":{},"scalarParameters":{},"slotBindings":{},"sourceBunker":{"schemaVersion":1}}"#.utf8)
        // A malformed PRESENT binding must be rejected, never decoded as an
        // unbound legacy material. This test intentionally requires no authority.
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedMaterial.self,from:data))
    }
    func testExactSourceWordsRequiredNestedFieldsAndAOEliminationGuard() throws {
        let (m,rs,_)=try records(),r=Dictionary(uniqueKeysWithValues:rs.map{($0.id,$0)}),b=try XCTUnwrap(m.sourceBunker)
        XCTAssertNoThrow(try RangeSourceBunkerContract.validate(material:m,resourcesByID:r))
        let original=try object(b)
        for key in original.keys {
            var row=original;row.removeValue(forKey:key)
            XCTAssertThrowsError(try decode(RangeSourceBunkerBinding.self,row),key)
            row=original;row[key]=NSNull();XCTAssertThrowsError(try decode(RangeSourceBunkerBinding.self,row),key)
        }
        for key in ["factorBits","factorLinked","useClamp","mute","blendType","unknown"] {
            var row=original,a=try object(b.aoIdentity)
            if key=="factorBits" { a[key]=Float(0.25).bitPattern }
            else if key=="blendType" { a[key]="MIX" } else { a[key]=true }
            row["aoIdentity"]=a
            XCTAssertThrowsError(try RangeSourceBunkerContract.validate(decode(RangeSourceBunkerBinding.self,row)),key)
        }
        var row=original,ops=b.operationBits;ops["normalStrength"]=[Float(1).bitPattern];row["operationBits"]=ops
        XCTAssertThrowsError(try RangeSourceBunkerContract.validate(decode(RangeSourceBunkerBinding.self,row)))
        row=original;row["mapRangePolicy"]=["dataType":"FLOAT","interpolation":"LINEAR"]
        XCTAssertThrowsError(try decode(RangeSourceBunkerBinding.self,row),"No inferred clamp defaults")
        var mr=try object(m),maps=m.mapResourceIDs;maps["ambientOcclusionResourceID"]=maps["heightResourceID"];mr["mapResourceIDs"]=maps
        XCTAssertThrowsError(try RangeSourceBunkerContract.validate(material:decode(RangeBakedMaterial.self,mr),resourcesByID:r))
    }
    func testCanonicalIdentityIncludesPoliciesAllMapsModelsAndPreservesNil() throws {
        let (m,rs,model)=try records(),r=Dictionary(uniqueKeysWithValues:rs.map{($0.id,$0)})
        let bytes=try RangeSourceBunkerCanonical.bytes(binding:m.sourceBunker,mapResourceIDs:m.mapResourceIDs,resourcesByID:r)
        XCTAssertGreaterThan(bytes.count,1000)
        XCTAssertEqual(try RangeSourceBunkerCanonical.bytes(binding:nil,mapResourceIDs:[:],resourcesByID:[:]),Data())
        XCTAssertEqual(try RangeSourceBunkerCanonical.bytes(binding:m.sourceBunker,mapResourceIDs:Dictionary(uniqueKeysWithValues:m.mapResourceIDs.reversed()),resourcesByID:Dictionary(uniqueKeysWithValues:r.reversed())),bytes)
        for id in r.keys {
            var changed=r,row=try object(r[id]!);row["sha256"]=String(repeating:"e",count:64);changed[id]=try decode(RangeBakedResource.self,row)
            XCTAssertNotEqual(try RangeSourceBunkerCanonical.bytes(binding:m.sourceBunker,mapResourceIDs:m.mapResourceIDs,resourcesByID:changed),bytes)
        }
        let md=try RangeSourceBunkerCanonical.modelDigest(model,binding:m.sourceBunker!.models[0]);XCTAssertEqual(md.count,64)
        var row=try object(model);row["sha256"]=String(repeating:"c",count:64)
        XCTAssertNotEqual(try RangeSourceBunkerCanonical.modelDigest(decode(RangeBakedResource.self,row),binding:m.sourceBunker!.models[0]),md)
    }
    func testImmutableAuthorityExactOwnerProfileAndFourLeases() throws {
        let m=try manifest(),a=authority(m),x=try XCTUnwrap(a.prepare(manifest:m)[m.materials[0].id])
        XCTAssertEqual(x.requiredResourceIDs.count,4);XCTAssertEqual(x.modelResourceIDs.count,1)
        try x.requireLeases(x.requiredResourceIDs)
        for id in x.requiredResourceIDs { XCTAssertThrowsError(try x.requireLeases(x.requiredResourceIDs.subtracting([id]))) }
        let modelID=try XCTUnwrap(x.modelResourceIDs.first),data=try Data(contentsOf:XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("BunkerFrameFixtures/zero-t.bunkerframe"))
        XCTAssertEqual(try x.decodeFrame(data,modelResourceID:modelID).cornerCount,2394)
        XCTAssertThrowsError(try x.decodeFrame(data,modelResourceID:"old-model"))
        for mode in ["owner","model","slot","profile","clamp","source-policy"] {
            var row=try object(m)
            if mode=="owner" {var c=row["cells"] as! [[String:Any]],owners=c[0]["instances"] as! [[String:Any]];owners[0]["id"]="wrong";c[0]["instances"]=owners;row["cells"]=c}
            else if mode=="model" || mode=="source-policy" {var rs=row["resources"] as! [[String:Any]];if mode=="model"{let i=rs.firstIndex{$0["id"] as? String==modelID}!;rs[i]["sha256"]=String(repeating:"e",count:64)}else{var p=rs[0]["suppliedTextureMips"] as! [String:Any],prep=p["preparation"] as! [String:Any];prep["sourceArraySHA256"]=String(repeating:"f",count:64);p["preparation"]=prep;rs[0]["suppliedTextureMips"]=p};row["resources"]=rs}
            else if mode=="clamp"{var ms=row["materials"] as! [[String:Any]],b=ms[0]["sourceBunker"] as! [String:Any],p=b["mapRangePolicy"] as! [String:Any];p["clamp"]=[false,true];b["mapRangePolicy"]=p;ms[0]["sourceBunker"]=b;row["materials"]=ms}
            else{var ps=row["prototypes"] as! [[String:Any]];if mode=="slot"{ps[0]["lodMaterialBindings"]=[:]}else{var ls=ps[0]["lods"] as! [[String:Any]];ls[1]["profileIDs"]=["quality"];ps[0]["lods"]=ls};row["prototypes"]=ps}
            XCTAssertThrowsError(try a.prepare(manifest:decode(RangeBakedAssetManifest.self,row)),mode)
        }
    }
    func testManifestPlannerGateAndSourcePolicyClosure() throws {
        let m=try manifest(),a=authority(m)
        XCTAssertNoThrow(try m.validated())
        XCTAssertThrowsError(try RangeResidencyPlanner(assets:m)) { error in
            XCTAssertEqual(error as? RangeSourceBunkerError,.missingAuthority)
        }
        let byID=Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)})
        let old=m.materials[0].sourceMaterialClosureDigest(resourcesByID:byID)
        var row=try object(m.materials[0]),b=row["sourceBunker"] as! [String:Any],policy=b["mapRangePolicy"] as! [String:Any]
        policy["clamp"]=[false,true];b["mapRangePolicy"]=policy;row["sourceBunker"]=b
        let altered=try decode(RangeBakedMaterial.self,row)
        XCTAssertNotEqual(altered.sourceMaterialClosureDigest(resourcesByID:byID),old)
        XCTAssertNoThrow(try RangeResidencyPlanner(assets:m,sourceBunkerAuthority:a))
    }
    func testPreparationIdentityIncludesOwningContextAndUnsupportedPlatformPrecedesIO() throws {
        let m=try manifest(),a=authority(m),x=try XCTUnwrap(a.prepare(manifest:m)[m.materials[0].id])
        let changed=RangeSourceBunkerAuthority(revision:a.revision,manifestSHA256:a.manifestSHA256,
            physicsSHA256:a.physicsSHA256,contractSHA256:String(repeating:"c",count:64),closureSHA256:a.closureSHA256,
            admittedManifest:m,materialClosureDigests:a.materialClosureDigests)
        let y=try XCTUnwrap(changed.prepare(manifest:m)[m.materials[0].id]),id=try XCTUnwrap(x.modelResourceIDs.first)
        XCTAssertEqual(try x.variantIdentity(modelResourceID:id),try y.variantIdentity(modelResourceID:id))
        XCTAssertNotEqual(try x.preparationIdentity(modelResourceID:id),try y.preparationIdentity(modelResourceID:id))
        var reads=0
        XCTAssertThrowsError(try x.readFrame(modelResourceID:id,supportsNativeTransport:false) { reads += 1;return Data() }) { error in
            XCTAssertEqual(error as? RangeSuppliedTextureError,.unsupportedPlatform(requiredIOS:18))
        }
        XCTAssertEqual(reads,0)
        XCTAssertThrowsError(try x.readFrame(modelResourceID:"old-model",supportsNativeTransport:true) { reads += 1;return Data() })
        XCTAssertEqual(reads,0)
        let data=try Data(contentsOf:XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("BunkerFrameFixtures/zero-t.bunkerframe"))
        XCTAssertEqual(try x.readFrame(modelResourceID:id,supportsNativeTransport:true) { reads += 1;return data }.cornerCount,2394)
        XCTAssertEqual(reads,1)
    }
}
