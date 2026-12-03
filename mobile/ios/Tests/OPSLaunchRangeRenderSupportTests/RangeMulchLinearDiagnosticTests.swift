import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeMulchLinearDiagnosticTests: XCTestCase {
    private let bindingJSON = #"{"schemaVersion":1,"multiplyFactorBits":1061662228,"multiplyTintBits":[1047233823,1036160860,1021665346],"normalStrengthBits":1051595899,"objectXYScaleBits":1059061760,"colorToFloatWeightBits":[1046068752,1060574547,1033099722],"nativeImageUVIndex":0,"sourceNormalUVIndex":0,"nativeNormalUVIndex":0,"sourceImageRoute":"OBJECT_XY","nativeImageRoute":"sourceObjectXYAffineNamedUV0SixV1","normalSpace":"TANGENT","normalBase":"DISPLACED","normalConvention":"OPENGL","framePolicy":"nativeUV0TangentDiagnosticV1","samplerPolicy":"repeatLinearMipLinearAniso4V1","samplingApproximation":"linearDecodedSuppliedMipV1","luminanceApproximation":"priorSameBuildRGBToYCalibrationV1","brdfApproximation":"nativeDefaultPBRV1"}"#
    func testMaterialDecoderMustRetainStrictMulchBinding() throws {
        let source = Data((#"{"id":"synthetic-mulch","mode":"pbr","mapResourceIDs":{},"scalarParameters":{},"slotBindings":{},"mulchLinearDiagnostic":"# + bindingJSON + "}").utf8)
        let material = try JSONDecoder().decode(RangeBakedMaterial.self, from: source)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(material)) as? [String:Any])
        XCTAssertNotNil(encoded["mulchLinearDiagnostic"], "A typed material declaration must not silently disappear during decoding")
    }

    private func decode<T: Decodable>(_ t:T.Type,_ value:Any) throws -> T {
        try JSONDecoder().decode(t,from:JSONSerialization.data(withJSONObject:value))
    }
    private func object<T: Encodable>(_ v:T) throws -> [String:Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(v)) as? [String:Any])
    }
    private func fixture() throws -> [String:Any] {
        let url=try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("MulchLinearFixtures/SYNTHETIC_FIXTURE_R1.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
    }
    private func records() throws -> (RangeBakedMaterial,[String:RangeBakedResource],RangeBakedResource) {
        let f=try fixture(),rs=try decode([RangeBakedResource].self,f["resources"]!)
        return (try decode(RangeBakedMaterial.self,f["material"]!),Dictionary(uniqueKeysWithValues:rs.map { ($0.id,$0) }),try decode(RangeBakedResource.self,f["model"]!))
    }
    private func manifest() throws -> RangeBakedAssetManifest {
        let (m,rs,model)=try records()
        let old=RangeBakedMaterial(id:"synthetic-old-material",mode:.pbr,mapResourceIDs:["baseColorResourceID":"old-base"])
        let oldBase=RangeBakedResource(id:"old-base",kind:.texture,path:"old/base.png",sha256:String(repeating:"a",count:64),residencyGroup:"old",estimatedDecodedBytes:20,width:2,height:2,mipLevels:2,colorSpace:"sRGB",semantic:"baseColor",channels:4)
        let oldModel=RangeBakedResource(id:"old-model",kind:.model,path:model.path,sha256:model.sha256,residencyGroup:"old",estimatedDecodedBytes:100,triangleCount:1)
        let p=RangeBakedPrototype(id:"prototype",category:"synthetic",lods:[.init(id:"native",resourceID:oldModel.id,triangleCount:1,textureTier:"hero4k"),.init(id:"mulch-pb",resourceID:model.id,triangleCount:1,textureTier:"mobile1k",profileIDs:["performance","balanced"])],materialBindings:["slot0":old.id],lodMaterialBindings:["mulch-pb":["slot0":m.id]],boundsMinimum:.init(-1,-1,-1),boundsMaximum:.init(1,1,1))
        return .init(sceneID:"synthetic-mulch-only",source:.init(blendSHA256:String(repeating:"a",count:64),assetFileCount:6,assetTotalBytes:120),visualCoordinateSystem:"realityKitYUp",metersPerUnit:1,axisTransformApplied:true,resources:Array(rs.values)+[model,oldModel,oldBase],materials:[m,old],prototypes:[p],cells:[.init(id:"cell",boundsMinimum:.init(-2,-2,-2),boundsMaximum:.init(2,2,2),instances:[.init(id:"synthetic-owner",prototypeID:p.id,transformColumnMajor:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])])],profiles:["performance","balanced","quality"].map{.init(id:$0,preloadHorizonSeconds:1.5,warmCacheLimitBytes:1000000,textureTier:$0=="quality" ? "hero4k":"mobile1k")},cameraPresets:Native29RangeSourceContext.fixture(scene:.privateCourseDrivingRange).visualManifest.cameraPresets,anchorsOPS:[],physicsScenePath:"physics.json")
    }
    private func authority(_ m:RangeBakedAssetManifest) -> RangeMulchLinearDiagnosticAuthority {
        let h=String(repeating:"a",count:64),rs=Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)})
        return .init(revision:"SYNTHETIC-test-only",manifestSHA256:h,physicsSHA256:h,contractSHA256:h,closureSHA256:h,sourceObservationSHA256:h,sourceJoinSHA256:h,sourceConfigurationSHA256:h,admittedManifest:m,materialClosureDigests:Dictionary(uniqueKeysWithValues:m.materials.filter{$0.mulchLinearDiagnostic != nil}.map{($0.id,$0.sourceMaterialClosureDigest(resourcesByID:rs))}))
    }
    func testEveryStrictFieldRejectsUnknownMissingNullWrongTypeAndPolicyChanges() throws {
        let original=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(bindingJSON.utf8)) as? [String:Any])
        for key in original.keys.sorted() {
            for mode in ["missing","null","type","value"] {
                var row=original
                switch mode {
                case "missing":row.removeValue(forKey:key)
                case "null":row[key]=NSNull()
                case "type":row[key]=["invalid":true]
                default:
                    if original[key] is String { row[key]="not-the-frozen-policy" }
                    else if original[key] is [Any] { row[key]=[0] }
                    else { row[key]=42 }
                }
                XCTAssertThrowsError(try RangeMulchLinearDiagnosticContract.validate(decode(RangeMulchLinearDiagnosticBinding.self,row)),"\(key):\(mode)")
            }
        }
        var unknown=original;unknown["authority"]=true
        XCTAssertThrowsError(try decode(RangeMulchLinearDiagnosticBinding.self,unknown))
    }
    func testCanonicalExactOrderNilPermutationAndThreeResourceIdentities() throws {
        let (m,r,model)=try records(),b=try XCTUnwrap(m.mulchLinearDiagnostic)
        let bytes=try RangeMulchLinearDiagnosticCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:r)
        var offset=0
        func uint() -> UInt32 { defer{offset+=4};return (0..<4).reduce(0){$0 | UInt32(bytes[offset+$1]) << (8*$1)} }
        func string() -> String { let n=Int(uint());defer{offset+=n};return String(decoding:bytes[offset..<offset+n],as:UTF8.self) }
        XCTAssertEqual(string(),"Native29MulchLinearSamplingDiagnosticCanonicalV1")
        XCTAssertEqual((0..<13).map{_ in uint()},[1,1061662228,1047233823,1036160860,1021665346,1051595899,1059061760,1046068752,1060574547,1033099722,0,0,0])
        XCTAssertEqual((0..<10).map{_ in string()},["OBJECT_XY","sourceObjectXYAffineNamedUV0SixV1","TANGENT","DISPLACED","OPENGL","nativeUV0TangentDiagnosticV1","repeatLinearMipLinearAniso4V1","linearDecodedSuppliedMipV1","priorSameBuildRGBToYCalibrationV1","nativeDefaultPBRV1"])
        XCTAssertEqual(string(),"baseColorResourceID")
        XCTAssertEqual(try RangeMulchLinearDiagnosticCanonical.bytes(binding:nil,mapResourceIDs:[:],resourcesByID:[:]),Data())
        XCTAssertEqual(try RangeMulchLinearDiagnosticCanonical.bytes(binding:b,mapResourceIDs:Dictionary(uniqueKeysWithValues:m.mapResourceIDs.reversed()),resourcesByID:Dictionary(uniqueKeysWithValues:r.reversed())),bytes)
        for id in r.keys {
            var map=r,row=try object(r[id]!)
            row["sha256"]=String(repeating:"b",count:64);map[id]=try decode(RangeBakedResource.self,row)
            XCTAssertNotEqual(try RangeMulchLinearDiagnosticCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:map),bytes)
            row=try object(r[id]!);var p=row["suppliedTextureMips"] as! [String:Any],c=p["preparation"] as! [String:Any]
            c["sourceArraySHA256"]=String(repeating:"c",count:64);p["preparation"]=c;row["suppliedTextureMips"]=p;map[id]=try decode(RangeBakedResource.self,row)
            XCTAssertNotEqual(try RangeMulchLinearDiagnosticCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:map),bytes)
            XCTAssertNotEqual(try RangeTextureDecodeContract.contentKey(for:map[id]!),try RangeTextureDecodeContract.contentKey(for:r[id]!))
        }
        if let out=ProcessInfo.processInfo.environment["NATIVE29_MULCH_GOLDEN_OUT"] {
            let root=URL(fileURLWithPath:out);try bytes.write(to:root.appendingPathComponent("MATERIAL_CANONICAL_R1.bin"))
            var vectors:[[String:Any]]=[["name":"material","bytes":bytes.count,"sha256":RangeCanonicalWire.sha256Hex(bytes),"base64":bytes.base64EncodedString()],["name":"model","sha256":try RangeMulchLinearDiagnosticCanonical.modelDigest(model)],["name":"materialClosure","sha256":m.sourceMaterialClosureDigest(resourcesByID:r)],["name":"nil","bytes":0,"base64":"","sha256":RangeCanonicalWire.sha256Hex(Data())]]
            for role in RangeMulchLinearDiagnosticContract.resourceRoles {
                let resource=r[m.mapResourceIDs[role]!]!,data=try RangeSuppliedTextureContract.canonicalBytes(resource.suppliedTextureMips)
                vectors.append(["name":role+":policy","bytes":data.count,"sha256":RangeCanonicalWire.sha256Hex(data),"base64":data.base64EncodedString()])
                let e=JSONEncoder();e.outputFormatting=[.sortedKeys,.withoutEscapingSlashes];let key=try e.encode(RangeTextureDecodeContract.contentKey(for:resource))
                vectors.append(["name":role+":contentKey","bytes":key.count,"sha256":RangeCanonicalWire.sha256Hex(key),"base64":key.base64EncodedString()])
            }
            try JSONSerialization.data(withJSONObject:vectors,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("SWIFT_CANONICAL_VECTORS_R1.json"))
        }
    }
    func testMaterialRolesConflictsNoSecondUVScaleAndNativeDefaultsAreStrict() throws {
        let (m,r,_)=try records()
        XCTAssertNoThrow(try RangeMulchLinearDiagnosticContract.validate(material:m,resourcesByID:r))
        for mode in ["missing","duplicate","extra","swap","recipe","contract","four","normal","grade","scale","specular","metallic"] {
            var row=try object(m),maps=m.mapResourceIDs
            switch mode {
            case "missing":maps.removeValue(forKey:"roughnessResourceID")
            case "duplicate":maps["roughnessResourceID"]=maps["normalResourceID"]
            case "extra":maps["metallicResourceID"]=maps["normalResourceID"]
            case "swap":let v=maps["baseColorResourceID"];maps["baseColorResourceID"]=maps["normalResourceID"];maps["normalResourceID"]=v
            case "recipe":row["shaderRecipeID"]="pbr"
            case "contract":row["shaderContractID"]="wrong"
            case "four":row["sourceFourImagePBR"]=["schemaVersion":1]
            case "normal":row["sourceNormalMap"]=["schemaVersion":1,"strengthBits":1065353216,"uvIndex":0,"framePolicy":"nativeUV0TangentV1","samplerPolicy":"repeatLinearMipLinearAniso4V1"]
            case "grade":row["sourceImageGrade"]=["schemaVersion":1]
            case "scale":row["textureCoordinates"]=["baseColorResourceID":["uvIndex":0,"scale":[0.625,0.625],"offset":[0,0],"rotationRadians":0]]
            default:var s=m.scalarParameters;s[mode == "metallic" ? "Metallic":"Specular IOR Level"]=0.18;row["scalarParameters"]=s
            }
            row["mapResourceIDs"]=maps
            XCTAssertThrowsError(try RangeMulchLinearDiagnosticContract.validate(material:decode(RangeBakedMaterial.self,row),resourcesByID:r),mode)
        }
    }
    func testPreparedCandidateRequiresExactManifestModelsSlotsAndAllThreeLeases() throws {
        let m=try manifest(),a=authority(m);_ = try m.validated()
        XCTAssertThrowsError(try RangeResidencyPlanner(assets:m)){XCTAssertEqual($0 as? RangeMulchLinearDiagnosticError,.missingAuthority)}
        XCTAssertNoThrow(try RangeResidencyPlanner(assets:m,mulchLinearDiagnosticAuthority:a))
        let prepared=try a.prepare(manifest:m),x=try XCTUnwrap(prepared.values.first)
        XCTAssertEqual(prepared.count,1);XCTAssertEqual(x.requiredResourceIDs.count,3);XCTAssertEqual(x.requiredResourceIDs,rangeConsumedResourceIDs(for:x.material));try x.requireLeases(x.requiredResourceIDs)
        for id in x.requiredResourceIDs {XCTAssertThrowsError(try x.requireLeases(x.requiredResourceIDs.subtracting([id]).union(["foreign"]))) {XCTAssertEqual($0 as? RangeMulchLinearDiagnosticError,.missingLease(id))}}
        XCTAssertNoThrow(try x.variantIdentity(modelResourceID:"synthetic-mulch-model-pb"));XCTAssertThrowsError(try x.variantIdentity(modelResourceID:"old-model"))
        for mode in ["owner","slot","model","policy","profile"] {
            var row=try object(m)
            if mode=="owner" {var cells=row["cells"] as! [[String:Any]],os=cells[0]["instances"] as! [[String:Any]];os[0]["id"]="foreign";cells[0]["instances"]=os;row["cells"]=cells}
            else if mode=="model" || mode=="policy" {
                var rs=row["resources"] as! [[String:Any]]
                if mode=="model" { let i=rs.firstIndex{$0["id"] as? String=="synthetic-mulch-model-pb"}!;rs[i]["sha256"]=String(repeating:"f",count:64) }
                else { let i=rs.firstIndex{$0["suppliedTextureMips"] != nil}!;var p=rs[i]["suppliedTextureMips"] as! [String:Any],c=p["preparation"] as! [String:Any];c["sourceArraySHA256"]=String(repeating:"e",count:64);p["preparation"]=c;rs[i]["suppliedTextureMips"]=p }
                row["resources"]=rs
            }
            else {var ps=row["prototypes"] as! [[String:Any]];if mode=="slot"{ps[0]["lodMaterialBindings"]=[:]}else{var ls=ps[0]["lods"] as! [[String:Any]];ls[1]["profileIDs"]=["quality"];ps[0]["lods"]=ls};row["prototypes"]=ps}
            XCTAssertThrowsError(try a.prepare(manifest:decode(RangeBakedAssetManifest.self,row)),mode){XCTAssertEqual($0 as? RangeMulchLinearDiagnosticError,.authorityMismatch("candidate-manifest"),"\(mode): \($0)")}
        }
        let old=m.materials[1];XCTAssertEqual(rangeConsumedResourceIDs(for:old),["old-base"])
        XCTAssertNil(try object(old)["mulchLinearDiagnostic"])
        XCTAssertNotEqual(old.sourceMaterialClosureDigest(resourcesByID:Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)})),x.materialClosureDigest)
    }
    func testActualSyntheticPayloadsLayoutBeforeReadAndLifecyclePolicyIdentity() throws {
        let (_,rs,_)=try records();var reads=0
        for r in rs.values {
            let url=try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("MulchLinearFixtures/\(r.id).rgba16f"),data=try Data(contentsOf:url)
            try RangeSuppliedTextureContract.validatePayload(data,resource:r)
            XCTAssertThrowsError(try RangeSuppliedTextureContract.readPayload(resource:r,iOSMajorVersion:17){reads+=1;return data}){XCTAssertEqual($0 as? RangeSuppliedTextureError,.unsupportedPlatform(requiredIOS:18))}
            XCTAssertEqual(try RangeSuppliedTextureContract.readPayload(resource:r,iOSMajorVersion:18){reads+=1;return data},data)
            var changed=data;changed[0]^=1;XCTAssertThrowsError(try RangeSuppliedTextureContract.validatePayload(changed,resource:r))
            try RangeSuppliedTextureContract.validateImportedTexture(r,width:2,height:2,mipLevels:2,pixelFormat:"rgba16Float",semantic:r.semantic=="baseColor" ? "color":"raw")
            XCTAssertThrowsError(try RangeSuppliedTextureContract.validateImportedTexture(r,width:2,height:2,mipLevels:1,pixelFormat:"rgba16Float",semantic:"raw"))
        }
        XCTAssertEqual(reads,3)
        let r=rs.values.first!,key=try RangeTextureDecodeContract.contentKey(for:r)
        var lifecycle=RangeTextureDecodeLifecycle<RangeTextureContentKey>();lifecycle.registerWaiter(1,for:key);let g1=lifecycle.beginGeneration(for:key)
        XCTAssertTrue(lifecycle.retireWaiter(1)!.lastWaiter);XCTAssertTrue(lifecycle.retireGeneration(g1,for:key));lifecycle.registerWaiter(2,for:key);let g2=lifecycle.beginGeneration(for:key)
        XCTAssertFalse(lifecycle.isCurrent(g1,for:key));XCTAssertTrue(lifecycle.isCurrent(g2,for:key))
        var leases=RangeTextureStorageLeaseBook();for r in rs.values {try leases.acquire(logicalID:r.id,key:RangeTextureDecodeContract.contentKey(for:r))}
        for r in rs.values {XCTAssertEqual(leases.release(logicalID:r.id),.physicalStorageRetired)}
    }
}
