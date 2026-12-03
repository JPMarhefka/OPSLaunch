import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFourImagePBRTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
    private func object<T: Encodable>(_ value: T) throws -> [String:Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String:Any])
    }
    private func fixture(_ name: String) throws -> Any {
        let path = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("SourceFourImageFixtures/\(name)")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: path))
    }
    private func records() throws -> ([String:Any],[RangeBakedResource],[[String:Any]]) {
        let row = try XCTUnwrap(fixture("PRODUCER_RECORDS_R1.json") as? [String:Any])
        return (row,try decode([RangeBakedResource].self,row["resources"]!),row["records"] as! [[String:Any]])
    }
    func testActualCodecIndependentCanonicalVectorsAndPermutation() throws {
        let (_,rs,rows)=try records(), vectors=try fixture("CANONICAL_VECTORS_R1.json") as! [[String:Any]]
        let byName=Dictionary(uniqueKeysWithValues:vectors.map { ($0["name"] as! String,$0) })
        func check(_ name:String,_ bytes:Data) throws {
            let v=try XCTUnwrap(byName[name]);XCTAssertEqual(bytes,Data(base64Encoded:v["base64"] as! String),name)
            XCTAssertEqual(bytes.count,v["bytes"] as? Int);XCTAssertEqual(RangeCanonicalWire.sha256Hex(bytes),v["sha256"] as? String)
        }
        for r in rs {
            try RangeSuppliedTextureContract.validate(resource:r)
            try check("policy:\(r.id)",RangeSuppliedTextureContract.canonicalBytes(r.suppliedTextureMips))
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
            try check("contentKey:\(r.id)",encoder.encode(RangeTextureDecodeContract.contentKey(for:r)))
            XCTAssertNotNil(try object(r)["suppliedTextureMips"])
        }
        let resources=Dictionary(uniqueKeysWithValues:rs.map { ($0.id,$0) })
        for row in rows {
            let m=try decode(RangeBakedMaterial.self,row["newMaterial"]!),model=try decode(RangeBakedResource.self,row["newModel"]!)
            try RangeSourceFourImagePBRContract.validate(material:m,resourcesByID:resources)
            let bytes=try RangeSourceFourImagePBRCanonical.bytes(binding:m.sourceFourImagePBR,mapResourceIDs:m.mapResourceIDs,resourcesByID:resources)
            XCTAssertEqual(m.sourceMaterialClosureDigest(resourcesByID:resources),byName["materialClosure:\(m.id)"]?["sha256"] as? String)
            try check("material",bytes);XCTAssertNotNil(try object(m)["sourceFourImagePBR"])
            XCTAssertEqual(try RangeSourceFourImagePBRCanonical.bytes(binding:m.sourceFourImagePBR,mapResourceIDs:Dictionary(uniqueKeysWithValues:m.mapResourceIDs.reversed()),resourcesByID:Dictionary(uniqueKeysWithValues:resources.reversed())),bytes)
            XCTAssertEqual(try RangeSourceFourImagePBRCanonical.modelDigest(model),byName["model:\(model.id)"]?["sha256"] as? String)
            let old=try decode(RangeBakedResource.self,row["originalModel"]!)
            XCTAssertEqual(model.path,old.path);XCTAssertEqual(model.sha256,old.sha256);XCTAssertEqual(model.estimatedDecodedBytes,2_757_888)
        }
        try check("nil-policy",RangeSuppliedTextureContract.canonicalBytes(nil))
        try check("nil-material",RangeSourceFourImagePBRCanonical.bytes(binding:nil,mapResourceIDs:[:],resourcesByID:[:]))
    }
    func testSuppliedContentKeyIncludesCompletePolicyAndKeepsLegacyNil() throws {
        let (_,rs,_)=try records();let r=rs[0],k=try RangeTextureDecodeContract.contentKey(for:r)
        XCTAssertEqual(k.pixelFormat,"rgba16Float")
        XCTAssertEqual(k.decodeSemantic,"color")
        XCTAssertTrue(k.decodeOptions.contains("suppliedTextureMips=1;"))
        XCTAssertTrue(k.decodeOptions.contains("5b0583fdafcad27c1a6872e829e9247c3935d81a57f8617b237b46a238602046"))
        var row=try object(r),p=row["suppliedTextureMips"] as! [String:Any],prep=p["preparation"] as! [String:Any]
        prep["sourceArraySHA256"]=String(repeating:"f",count:64);p["preparation"]=prep;row["suppliedTextureMips"]=p
        XCTAssertNotEqual(try RangeTextureDecodeContract.contentKey(for:decode(RangeBakedResource.self,row)),k)
        let legacy=RangeBakedResource(id:"normal",kind:.texture,path:"textures/normal.jpg",sha256:String(repeating:"a",count:64),residencyGroup:"test",estimatedDecodedBytes:5_592_404,width:1024,height:1024,mipLevels:11,colorSpace:"Non-Color",semantic:"normal",channels:4)
        let m=RangeBakedMaterial(id:"legacy",mode:.pbr,mapResourceIDs:["normalResourceID":"normal"],scalarParameters:["roughness":0.5])
        XCTAssertNil(try object(legacy)["suppliedTextureMips"]);XCTAssertNil(try object(m)["sourceFourImagePBR"])
        XCTAssertEqual(m.sourceMaterialClosureDigest(resourcesByID:[legacy.id:legacy]),"5e0a51badbc697673acd750f8517d7e1ec9d814864fc2d174604603e001907ac")
    }
    func testUnknownConflictingOrUnsupportedWireRejects() throws {
        let (_,rs,rows)=try records();let r=rs[0]
        for kind in ["unknown","missing","version","dual","stride","offset","count","hash","dims","budget","matrix","alpha","overflow"] {
            var row=try object(r),p=row["suppliedTextureMips"] as! [String:Any],ls=p["levels"] as! [[String:Any]]
            switch kind {
            case "unknown":p["compression"]="none"
            case "missing":p.removeValue(forKey:"mipRule")
            case "version":p["schemaVersion"]=2
            case "dual":row["textureDecode"]=["schemaVersion":1,"compression":"none","mipmaps":"allocateAndGenerateAll"]
            case "stride":ls[0]["bytesPerRow"]=4095
            case "offset":ls[1]["offsetBytes"]=1
            case "count":ls.removeLast()
            case "hash":ls[0]["sha256"]="bad"
            case "dims":row["width"]=511
            case "budget":row["estimatedDecodedBytes"]=2_796_199
            case "matrix":var c=p["preparation"] as! [String:Any];c["matrixBits"]=[0];p["preparation"]=c
            case "alpha":p["alphaMode"]="premultiplied"
            default:ls[0]["width"]=UInt32.max
            }
            p["levels"]=ls;row["suppliedTextureMips"]=p
            XCTAssertThrowsError(try RangeSuppliedTextureContract.validate(resource:decode(RangeBakedResource.self,row)),kind)
        }
        let rmap=Dictionary(uniqueKeysWithValues:rs.map { ($0.id,$0) })
        for kind in ["unknown","weight","strength","uv","class","missingMap","extraMap","tint","sidedness"] {
            var m=rows[0]["newMaterial"] as! [String:Any],b=m["sourceFourImagePBR"] as! [String:Any]
            switch kind {
            case "unknown":b["authority"]=true
            case "weight":b["colorToFloatWeightBits"]=[0,0,0]
            case "strength":b["normalStrengthBits"]=0x3f000000
            case "uv":b["nativeNormalUVIndex"]=1
            case "class":m["sourceNormalMap"]=["schemaVersion":1,"strengthBits":1065353216,"uvIndex":0,"framePolicy":"nativeUV0TangentV1","samplerPolicy":"repeatLinearMipLinearAniso4V1"]
            case "missingMap":var maps=m["mapResourceIDs"] as! [String:String];maps.removeValue(forKey:"metallicResourceID");m["mapResourceIDs"]=maps
            case "extraMap":var maps=m["mapResourceIDs"] as! [String:String];maps["heightResourceID"]=rs[1].id;m["mapResourceIDs"]=maps
            case "tint":var s=m["scalarParameters"] as! [String:Any];s["tint"]=1;m["scalarParameters"]=s
            default:m["doubleSided"]=false
            }
            m["sourceFourImagePBR"]=b
            XCTAssertThrowsError(try RangeSourceFourImagePBRContract.validate(material:decode(RangeBakedMaterial.self,m),resourcesByID:rmap),kind)
        }
    }
    func testPayloadFiniteAlphaHashesAndExactCoverage() throws {
        let (_,rs,_)=try records();var row=try object(rs[1]),p=row["suppliedTextureMips"] as! [String:Any]
        let good=Data([0,0x3c,0,0x38,0,0xbc,0,0x3c])
        func resource(_ data:Data,alpha:String="one") throws -> RangeBakedResource {
            let hash=RangeCanonicalWire.sha256Hex(data)
            p["levels"]=[["level":0,"width":1,"height":1,"offsetBytes":0,"bytesPerRow":8,"byteCount":8,"sha256":hash]];p["alphaMode"]=alpha
            row["suppliedTextureMips"]=p;row["sha256"]=hash;row["width"]=1;row["height"]=1;row["mipLevels"]=1;row["estimatedDecodedBytes"]=8
            return try decode(RangeBakedResource.self,row)
        }
        let r=try resource(good);XCTAssertNoThrow(try RangeSuppliedTextureContract.validatePayload(good,resource:r))
        for bad in [Data(good.dropLast()),good+Data([0]),Data([0,0x7c,0,0x38,0,0xbc,0,0x3c]),Data([0,0x3c,0,0x38,0,0xbc,0,0x38])] {
            let rr=try resource(bad);XCTAssertThrowsError(try RangeSuppliedTextureContract.validatePayload(bad,resource:rr))
        }
        var changed=good;changed[0]=1;XCTAssertThrowsError(try RangeSuppliedTextureContract.validatePayload(changed,resource:r))
        XCTAssertThrowsError(try RangeSuppliedTextureContract.requirePlatform(iOSMajorVersion:17)) { XCTAssertEqual($0 as? RangeSuppliedTextureError,.unsupportedPlatform(requiredIOS:18)) }
        XCTAssertNoThrow(try RangeSuppliedTextureContract.requirePlatform(iOSMajorVersion:18))
    }
    private func manifest() throws -> RangeBakedAssetManifest {
        let (_,images,rows)=try records()
        var resources=images,materials:[RangeBakedMaterial]=[],prototypes:[RangeBakedPrototype]=[],owners:[RangeBakedInstance]=[]
        for row in rows {
            resources += try ["originalModel","newModel"].map { try decode(RangeBakedResource.self,row[$0]!) }
            materials += try ["originalMaterial","newMaterial"].map { try decode(RangeBakedMaterial.self,row[$0]!) }
            let model=try decode(RangeBakedResource.self,row["originalModel"]!),old=try decode(RangeBakedMaterial.self,row["originalMaterial"]!)
            let lod=try decode(RangeBakedLODVariant.self,row["newLOD"]!),new=try decode(RangeBakedMaterial.self,row["newMaterial"]!)
            let id=row["prototypeID"] as! String
            prototypes.append(.init(id:id,category:"fixture",lods:[.init(id:"native",resourceID:model.id,triangleCount:10944,textureTier:"hero4k"),lod],
                materialBindings:["slot0":old.id],lodMaterialBindings:["native":["slot0":old.id],lod.id:["slot0":new.id]],boundsMinimum:.init(-1,-1,-1),boundsMaximum:.init(1,1,1)))
            owners += (row["ownerIDs"] as! [String]).map { .init(id:$0,prototypeID:id,transformColumnMajor:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]) }
        }
        let oldBase=materials[0].mapResourceIDs["baseColorResourceID"]!
        resources.append(.init(id:oldBase,kind:.texture,path:"original/base.png",sha256:"2cc00a1c2262ebd107b516670fdb82d75e30d20c41377b7b1414f2d6eeaea5f2",residencyGroup:"original",estimatedDecodedBytes:1_398_100,width:512,height:512,mipLevels:10,colorSpace:"sRGB",semantic:"baseColor",channels:4))
        return .init(sceneID:"internal-four-image-fixture",source:.init(blendSHA256:String(repeating:"a",count:64),assetFileCount:resources.count,assetTotalBytes:1),
            visualCoordinateSystem:"realityKitYUp",metersPerUnit:1,axisTransformApplied:true,resources:resources,materials:materials,prototypes:prototypes,
            cells:[.init(id:"cell",boundsMinimum:.init(-2,-2,-2),boundsMaximum:.init(2,2,2),instances:owners,isGlobal:true)],
            profiles:["performance","balanced","quality"].map { .init(id:$0,preloadHorizonSeconds:1.5,warmCacheLimitBytes:100_000_000,textureTier:$0=="quality" ? "hero4k":"mobile1k") },
            cameraPresets:Native29RangeSourceContext.fixture(scene:.privateCourseDrivingRange).visualManifest.cameraPresets,anchorsOPS:[],physicsScenePath:"physics.json")
    }
    private func authority(_ m:RangeBakedAssetManifest) -> RangeSourceFourImagePBRAuthority {
        let r=Dictionary(uniqueKeysWithValues:m.resources.map { ($0.id,$0) }),h=String(repeating:"a",count:64)
        return .init(revision:"internal-test-only",manifestSHA256:h,physicsSHA256:h,contractSHA256:h,closureSHA256:h,sourceObservationSHA256:h,sourceJoinSHA256:h,admittedManifest:m,
            materialClosureDigests:Dictionary(uniqueKeysWithValues:m.materials.filter { $0.sourceFourImagePBR != nil }.map { ($0.id,$0.sourceMaterialClosureDigest(resourcesByID:r)) }))
    }
    func testPreparedAuthorityBindsFiveModelsOwnersSlotsAndFourDirectLeases() throws {
        let m=try manifest(),a=authority(m);XCTAssertNoThrow(try m.validated())
        XCTAssertThrowsError(try RangeResidencyPlanner(assets:m)) { XCTAssertEqual($0 as? RangeSourceFourImageError,.missingAuthority) }
        XCTAssertNoThrow(try RangeResidencyPlanner(assets:m,sourceFourImagePBRAuthority:a))
        let prepared=try a.prepare(manifest:m);XCTAssertEqual(prepared.count,5);XCTAssertEqual(m.cells[0].instances.count,10)
        var variants=Set<String>()
        for r in prepared.values {
            XCTAssertEqual(r.requiredResourceIDs.count,4);XCTAssertEqual(r.requiredResourceIDs,rangeConsumedResourceIDs(for:r.material));XCTAssertEqual(r.modelResourceIDs.count,1)
            try r.requireLeases(r.requiredResourceIDs)
            for id in r.requiredResourceIDs { XCTAssertThrowsError(try r.requireLeases(r.requiredResourceIDs.subtracting([id]))) { XCTAssertEqual($0 as? RangeSourceFourImageError,.missingLease(id)) } }
            variants.insert(try r.variantIdentity(modelResourceID:XCTUnwrap(r.modelResourceIDs.first)))
            XCTAssertThrowsError(try r.variantIdentity(modelResourceID:"original-model-cannot-borrow-alias"))
        }
        XCTAssertEqual(variants.count,5)
        for kind in ["owner","slot","modelCost","lodProfile","camera","mapPolicy"] {
            var row=try object(m)
            switch kind {
            case "owner":var cells=row["cells"] as! [[String:Any]],o=cells[0]["instances"] as! [[String:Any]];o[0]["id"]="changed-owner";cells[0]["instances"]=o;row["cells"]=cells
            case "camera":var cameras=row["cameraPresets"] as! [[String:Any]];cameras[0]["id"]="changed-camera";row["cameraPresets"]=cameras
            case "slot":var ps=row["prototypes"] as! [[String:Any]];ps[0]["lodMaterialBindings"]=[:];row["prototypes"]=ps
            case "lodProfile":var ps=row["prototypes"] as! [[String:Any]],ls=ps[0]["lods"] as! [[String:Any]];ls[1]["profileIDs"]=["quality"];ps[0]["lods"]=ls;row["prototypes"]=ps
            default:var rs=row["resources"] as! [[String:Any]]
                if kind=="modelCost" { let i=rs.firstIndex { ($0["id"] as? String)?.hasSuffix("fourimage-pb-r1")==true }!;rs[i]["estimatedDecodedBytes"]=1 }
                else { var p=rs[0]["suppliedTextureMips"] as! [String:Any],c=p["preparation"] as! [String:Any];c["sourceArraySHA256"]=String(repeating:"f",count:64);p["preparation"]=c;rs[0]["suppliedTextureMips"]=p }
                row["resources"]=rs
            }
            XCTAssertThrowsError(try a.prepare(manifest:decode(RangeBakedAssetManifest.self,row)),kind) { XCTAssertEqual($0 as? RangeSourceFourImageError,.authorityMismatch("candidate-manifest")) }
        }
    }
    func testUnsupportedPlatformPrecedesReadAndNativeLayoutMustMatch() throws {
        let (_,rs,_)=try records();var reads=0
        XCTAssertThrowsError(try RangeSuppliedTextureContract.readPayload(resource:rs[0],iOSMajorVersion:17) { reads+=1;return Data() }) { XCTAssertEqual($0 as? RangeSuppliedTextureError,.unsupportedPlatform(requiredIOS:18)) }
        XCTAssertEqual(reads,0)
        XCTAssertThrowsError(try RangeSuppliedTextureContract.readPayload(resource:rs[0],iOSMajorVersion:18) { reads+=1;return Data() })
        XCTAssertEqual(reads,1)
        for (i,r) in rs.enumerated() {
            XCTAssertNoThrow(try RangeSuppliedTextureContract.validateImportedTexture(r,width:512,height:512,mipLevels:10,pixelFormat:"rgba16Float",semantic:i==0 ? "color":"raw"))
            for v in [(511,512,10,"rgba16Float","raw"),(512,512,1,"rgba16Float","raw"),(512,512,10,"rgba8Unorm","raw"),(512,512,10,"rgba16Float",i==0 ? "raw":"color")] {
                XCTAssertThrowsError(try RangeSuppliedTextureContract.validateImportedTexture(r,width:v.0,height:v.1,mipLevels:v.2,pixelFormat:v.3,semantic:v.4))
            }
        }
    }
    func testSuppliedPolicySeparatesSharingRetirementAndStaleDecode() throws {
        let (_,rs,_)=try records();let r=rs[0],key=try RangeTextureDecodeContract.contentKey(for:r)
        var row=try object(r);row["id"]="same-payload-alias"
        let alias=try decode(RangeBakedResource.self,row);XCTAssertEqual(try RangeTextureDecodeContract.contentKey(for:alias),key)
        var p=row["suppliedTextureMips"] as! [String:Any],c=p["preparation"] as! [String:Any]
        p["interpretation"]="sourceNonColorRGB";c["transform"]="identityRGBV1";c["matrixBits"]=[];p["preparation"]=c;row["suppliedTextureMips"]=p;row["semantic"]="raw";row["colorSpace"]="Non-Color"
        let rawKey=try RangeTextureDecodeContract.contentKey(for:decode(RangeBakedResource.self,row));XCTAssertNotEqual(rawKey,key)
        var lifecycle=RangeTextureDecodeLifecycle<RangeTextureContentKey>()
        lifecycle.registerWaiter(1,for:key);let old=lifecycle.beginGeneration(for:key)
        XCTAssertTrue(lifecycle.retireWaiter(1)!.lastWaiter);XCTAssertTrue(lifecycle.retireGeneration(old,for:key))
        lifecycle.registerWaiter(2,for:key);let current=lifecycle.beginGeneration(for:key)
        XCTAssertFalse(lifecycle.isCurrent(old,for:key));XCTAssertTrue(lifecycle.isCurrent(current,for:key))
        var book=RangeTextureStorageLeaseBook()
        try book.acquire(logicalID:r.id,key:key);try book.acquire(logicalID:alias.id,key:key);try book.acquire(logicalID:"raw",key:rawKey)
        XCTAssertEqual(book.physicalReferenceCount(for:key),2)
        _=book.release(logicalID:r.id);XCTAssertEqual(book.physicalReferenceCount(for:key),1)
        XCTAssertEqual(book.release(logicalID:alias.id),.physicalStorageRetired);XCTAssertEqual(book.physicalReferenceCount(for:rawKey),1)
        XCTAssertEqual(book.release(logicalID:"raw"),.physicalStorageRetired)
    }

}
