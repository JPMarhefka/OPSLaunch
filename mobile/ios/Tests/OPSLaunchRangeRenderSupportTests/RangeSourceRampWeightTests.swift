import XCTest
import Darwin
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceRampWeightTests: XCTestCase {
    func testPresentScalarPolicyCannotSilentlyDecodeAsLegacyResource() throws {
        let data = Data(#"{"id":"scalar","kind":"texture","path":"weight.r16f","sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","residencyGroup":"scalar","estimatedDecodedBytes":11184810,"sourceRampWeightMips":{"schemaVersion":1}}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedResource.self, from:data))
    }
    func testPresentRampBindingCannotSilentlyDecodeAsLegacyMaterial() throws {
        let data=Data(#"{"id":"scalar","mode":"pbr","mapResourceIDs":{},"scalarParameters":{},"slotBindings":{},"sourceRampWeight":{"schemaVersion":1}}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedMaterial.self,from:data))
    }
    func testStrictEntryPointAcceptsGenuineReceiverDescriptor() throws {
        let data = try input("resource-0.json")
        let r = try RangeSourceRampWeightContract.decodeDescriptor(data)
        XCTAssertEqual(r.width, 2048)
        XCTAssertEqual(r.sourceRampWeightMips?.levels.last?.byteCount, 2)
        XCTAssertEqual(r.sha256, "4e6a69310be59ccfbe82a02ba127fec056e45954c1002d68a18f9ae45505e777")
    }
}

extension RangeSourceRampWeightTests {
    private func input(_ name:String) throws -> Data {
        if name == "GENUINE_INPUTS.json" {
            guard let root=ProcessInfo.processInfo.environment["NATIVE29_RAMP_FIXTURES"] else { throw XCTSkip("External genuine Ramp pools not configured") }
            return try Data(contentsOf:URL(fileURLWithPath:root).appendingPathComponent(name))
        }
        return try Data(contentsOf: XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("RampWeightFixtures/"+name))
    }
    private func dictionary(_ data:Data) throws -> [String:Any] { try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any]) }
    private func encoded(_ d:[String:Any]) throws -> Data { try JSONSerialization.data(withJSONObject:d,options:[.sortedKeys]) }
    private func resource(_ slot:Int=0) throws -> RangeBakedResource { try RangeSourceRampWeightContract.decodeDescriptor(input("resource-\(slot).json")) }
    func testStrictDescriptorRejectsDuplicatesUnknownKeysAndNonIntegerLexemes() throws {
        let row=try dictionary(input("resource-0.json")), data=try encoded(row), text=String(decoding:data,as:UTF8.self)
        XCTAssertNoThrow(try RangeSourceRampWeightContract.decodeDescriptor(data))
        for lexical in ["12.0","1.2e1","-12","true","null","\"12\"","18446744073709551616","012"] {
            let mutation=text.replacingOccurrences(of:"\"mipLevels\":12",with:"\"mipLevels\":\(lexical)")
            XCTAssertNotEqual(mutation,text)
            XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(Data(mutation.utf8)),lexical)
        }
        for mutation in ["{\"id\":\"duplicate\","+String(text.dropFirst()),text.replacingOccurrences(of:"\"storage\":",with:"\"\\u0073torage\":\"r16FloatLE\",\"storage\":")] {
            XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(Data(mutation.utf8)))
        }
        var changed=row;changed["unknown"]=0;XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)))
        changed=row;var policy=changed["sourceRampWeightMips"] as! [String:Any];policy["unknown"]=0;changed["sourceRampWeightMips"]=policy
        XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)))
        XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(Data(repeating:32,count:65_537)))
    }
    func testLayoutOverflowGapsOverlapAndCrossPolicyCannotBeAccepted() throws {
        let row=try dictionary(input("resource-0.json"))
        for key in ["level","width","height","offsetBytes","bytesPerRow","byteCount","sha256"] {
            var changed=row,p=row["sourceRampWeightMips"] as! [String:Any],ls=p["levels"] as! [[String:Any]]
            ls[1][key] = key == "sha256" ? "BAD" : 4_294_967_295
            p["levels"]=ls;changed["sourceRampWeightMips"]=p
            XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)),key)
        }
        for key in ["rowOrder","mipRule","quantization","interpretation","storage"] {
            var changed=row,p=row["sourceRampWeightMips"] as! [String:Any];p[key]="unsupported";changed["sourceRampWeightMips"]=p
            XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)),key)
        }
        var changed=row;changed["channels"]=4;XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)))
        changed=row;changed["dependencies"]=["old-image"];XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)))
        for path in ["/absolute.r16f","../escape.r16f","a/../b.r16f","a//b.r16f","a\\b.r16f","a\u{0}.r16f"] {
            changed=row;changed["path"]=path;XCTAssertThrowsError(try RangeSourceRampWeightContract.decodeDescriptor(encoded(changed)),path)
        }
    }
    func testHALFDomainRejectsNonfiniteAndOutOfRangeWithoutRepair() throws {
        func data(_ bits:UInt16)->Data { Data([UInt8(truncatingIfNeeded:bits),UInt8(bits>>8)]) }
        for bits:UInt16 in [0,0x8000,0x3c00,0x3400,0x8001] { XCTAssertNoThrow(try RangeSourceRampWeightContract.validateSamples(data(bits))) }
        for bits:UInt16 in [0x7c00,0xfc00,0x7e00,0x3c01,0xbc00] { XCTAssertThrowsError(try RangeSourceRampWeightContract.validateSamples(data(bits))) }
    }
    func testAllThreeGenuinePoolsThroughRetainedHandleReader() throws {
        let inputs=try dictionary(input("GENUINE_INPUTS.json")),root=URL(fileURLWithPath:inputs["packetRoot"] as! String)
        let package=try RangeSourceRampWeightPackage(root:root)
        var total=0, audit:[[String:Any]]=[]
        for row in inputs["pools"] as! [[String:Any]] {
            let slot=row["slot"] as! Int
            var descriptor=try dictionary(input("resource-\(slot).json"));descriptor["path"]=row["localRelativePath"]
            let r=try RangeSourceRampWeightContract.decodeDescriptor(encoded(descriptor))
            let payload=try package.readPayload(resource:r)
            XCTAssertEqual(payload.count,11_184_810);XCTAssertEqual(RangeCanonicalWire.sha256Hex(payload),row["payloadSHA256"] as? String)
            total += payload.count
            var levels:[[String:Any]]=[]
            for l in r.sourceRampWeightMips!.levels {
                let bytes=payload.subdata(in:Int(l.offsetBytes)..<Int(l.offsetBytes+l.byteCount))
                var minimum=Float.infinity,maximum = -Float.infinity
                bytes.withUnsafeBytes { (raw:UnsafeRawBufferPointer) in
                    for i in stride(from:0,to:raw.count,by:2) {
                        let v=Float(Float16(bitPattern:UInt16(raw[i]) | (UInt16(raw[i+1])<<8)))
                        minimum=min(minimum,v);maximum=max(maximum,v)
                    }
                }
                levels.append(["level":l.level,"bytes":bytes.count,"sha256":RangeCanonicalWire.sha256Hex(bytes),"samples":bytes.count/2,"minimum":minimum,"maximum":maximum])
            }
            audit.append(["slot":slot,"openedRelativePath":r.path,"runtimeDescriptorPath":try resource(slot).path,
                "bytes":payload.count,"sha256":RangeCanonicalWire.sha256Hex(payload),"levels":levels])
        }
        XCTAssertEqual(total,33_554_430)
        if let output=ProcessInfo.processInfo.environment["NATIVE29_RAMP_OUTPUT"] {
            try JSONSerialization.data(withJSONObject:["status":"PASS","pools":audit,"totalBytes":total,"samples":total/2,
                "scope":"Actual shared openat/fstat bounded reader and payload validators; audit path relocation only, exact SHA identity. No native upload/filter/color/appearance proof."],options:[.prettyPrinted,.sortedKeys])
                .write(to:URL(fileURLWithPath:output).appendingPathComponent("GENUINE_PAYLOAD_AUDIT.json"),options:.withoutOverwriting)
        }
    }
    func testUnsupportedPlatformRejectsBeforeOpeningMissingRoot() throws {
        XCTAssertThrowsError(try RangeSourceRampWeightPackage(root:URL(fileURLWithPath:"/does/not/exist"),denyPlatformForTesting:true)) {
            XCTAssertEqual($0 as? RangeSourceRampWeightError,.unsupportedPlatform(requiredIOS:18))
        }
    }
}

extension RangeSourceRampWeightTests {
    private func scratch() throws -> URL {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("ramp-reader-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        return root
    }
    func testOpenatRejectsSymlinksDirectoriesTraversalAndOversizedDescriptor() throws {
        let root=try scratch(),fm=FileManager.default
        try fm.createDirectory(at:root.appendingPathComponent("directory"),withIntermediateDirectories:false)
        let valid=try input("resource-0.json")
        try valid.write(to:root.appendingPathComponent("valid.json"))
        try fm.createSymbolicLink(atPath:root.appendingPathComponent("link.json").path,withDestinationPath:"valid.json")
        try fm.createSymbolicLink(atPath:root.appendingPathComponent("alias").path,withDestinationPath:".")
        try Data(repeating:0,count:65_537).write(to:root.appendingPathComponent("large.json"))
        let package=try RangeSourceRampWeightPackage(root:root)
        XCTAssertEqual(try package.readDescriptor(relativePath:"valid.json").id,try resource().id)
        for path in ["link.json","alias/valid.json","directory","large.json","../valid.json","/valid.json"] {
            XCTAssertThrowsError(try package.readDescriptor(relativePath:path),path)
        }
        XCTAssertThrowsError(try package.readDescriptor(relativePath:"valid.json",cancelled:{true}))
    }
    func testOpenHandleDetectsShortOversizedGrowthMetadataAndCancellation() throws {
        let root=try scratch(),url=root.appendingPathComponent("data"),body=Data(repeating:42,count:4096)
        func run(_ hooks:RangeSourceRampWeightPackage.ReadHooks = .init(), exact:Int=4096, cancel:()->Bool = {false}) throws -> Data {
            let fd=Darwin.open(url.path,O_RDONLY);XCTAssertGreaterThanOrEqual(fd,0);defer { Darwin.close(fd) }
            return try RangeSourceRampWeightPackage.readOpened(fd,exactBytes:exact,maximumBytes:4096,cancelled:cancel,hooks:hooks)
        }
        try body.write(to:url)
        XCTAssertEqual(try run(.init(read:{fd,p,n in Darwin.read(fd,p,min(n,17))})),body,"positive short reads accumulate")
        XCTAssertThrowsError(try run(exact:4095))
        XCTAssertThrowsError(try run(.init(read:{_,_,_ in 0})),"premature EOF")
        var calls=0
        XCTAssertThrowsError(try run(cancel:{calls += 1;return calls>1}))
        XCTAssertThrowsError(try run(.init(beforeRead:{i in if i==0 {
            let fd=Darwin.open(url.path,O_WRONLY);_ = Darwin.ftruncate(fd,1024);Darwin.close(fd)
        }})),"shrink after initial stat")
        try body.write(to:url)
        XCTAssertThrowsError(try run(.init(beforeRead:{i in if i==0 {
            let fd=Darwin.open(url.path,O_WRONLY|O_APPEND);var b:UInt8=9;_ = Darwin.write(fd,&b,1);Darwin.close(fd)
        }})),"growth detected by exact EOF")
        try body.write(to:url)
        XCTAssertThrowsError(try run(.init(beforeRead:{i in if i==0 {
            var times=[timespec(tv_sec:1,tv_nsec:0),timespec(tv_sec:2,tv_nsec:0)]
            let fd=Darwin.open(url.path,O_WRONLY);_ = Darwin.futimens(fd,&times);Darwin.close(fd)
        }})),"same length changed opened-handle metadata")
    }
}

extension RangeSourceRampWeightTests {
    private func materials() throws -> [RangeBakedMaterial] { try JSONDecoder().decode([RangeBakedMaterial].self,from:input("MATERIAL_RECORDS.json")) }
    private func resources() throws -> [String:RangeBakedResource] { try Dictionary(uniqueKeysWithValues:(0..<3).map { let r=try resource($0);return (r.id,r) }) }
    func testScalarContentKeyIsSeparateAndRejectsEncodedOverrides() throws {
        let r=try resource(),key=try RangeTextureDecodeContract.contentKey(for:r)
        XCTAssertEqual(key,try RangeSourceRampWeightContract.contentKey(for:r))
        XCTAssertEqual(key.channels,1);XCTAssertEqual(key.pixelFormat,"r16Float")
        XCTAssertThrowsError(try RangeTextureDecodeContract.contentKey(for:r,imageSHA256Override:r.sha256))
        XCTAssertThrowsError(try RangeTextureDecodeContract.contentKey(for:r,compiledDecodeSuffix:"old-pilot"))
    }
    func testCompleteThreeSlotCohortAndCanonicalVectors() throws {
        let ms=try materials(),rs=try resources()
        try RangeSourceRampWeightMaterialContract.validateCohort(materials:ms,resourcesByID:rs)
        var digests=Set<String>()
        for m in ms {
            let bytes=try RangeSourceRampWeightCanonical.bytes(binding:m.sourceRampWeight,mapResourceIDs:m.mapResourceIDs,resourcesByID:rs)
            XCTAssertGreaterThan(bytes.count,1000);digests.insert(RangeCanonicalWire.sha256Hex(bytes))
        }
        XCTAssertEqual(digests.count,3)
        XCTAssertEqual(try RangeSourceRampWeightCanonical.bytes(binding:nil,mapResourceIDs:[:],resourcesByID:[:]),Data())
        XCTAssertEqual(try RangeSourceRampWeightContract.canonicalBytes(nil),Data())
        let legacy=RangeBakedMaterial(id:"legacy",mode:.pbr)
        XCTAssertEqual(legacy.sourceMaterialClosureDigest(resourcesByID:[:]),"f66e98f65e4590b7c4285971166eedded22fc61b0ffc7107c00ce25c33110225")
    }
}

extension RangeSourceRampWeightTests {
    private func decodedMaterials(_ objects:[[String:Any]]) throws -> [RangeBakedMaterial] {
        try JSONDecoder().decode([RangeBakedMaterial].self,from:JSONSerialization.data(withJSONObject:objects))
    }
    func testMissingSwappedSiblingCoverageAndOutputPolicyFailClosed() throws {
        let ms=try materials(),rs=try resources(),objects=try ms.map { try dictionary(JSONEncoder().encode($0)) }
        XCTAssertThrowsError(try RangeSourceRampWeightMaterialContract.validateCohort(materials:Array(ms.prefix(2)),resourcesByID:rs))
        for index in 0..<3 {
            var missing=rs;missing.removeValue(forKey:ms[index].sourceRampWeight!.weightResourceID)
            XCTAssertThrowsError(try RangeSourceRampWeightMaterialContract.validateCohort(materials:ms,resourcesByID:missing))
        }
        for key in ["sourceSlot","weightResourceID","receiverOutputPolicySHA256","representationColorAuthoritySHA256","parentManifestSHA256","sourceContractSHA256","uvPolicy","samplerPolicy"] {
            var rows=objects,b=rows[0]["sourceRampWeight"] as! [String:Any]
            if key=="sourceSlot" {b[key]=1}
            else if key=="weightResourceID" {b[key]=ms[1].sourceRampWeight!.weightResourceID}
            else {b[key]=String(repeating:"a",count:64)}
            rows[0]["sourceRampWeight"]=b
            XCTAssertThrowsError(try RangeSourceRampWeightMaterialContract.validateCohort(materials:decodedMaterials(rows),resourcesByID:rs),key)
        }
        for key in ["ownerID","prototypeID","sourceModelID","modelID","slot","materialID","sourceCarrierSHA256","carrierSHA256","sectionAuthoritySHA256"] {
            var rows=objects,b=rows[0]["sourceRampWeight"] as! [String:Any],models=b["models"] as! [[String:Any]]
            models[1][key] = key=="slot" ? 0 : "foreign"
            b["models"]=models;rows[0]["sourceRampWeight"]=b
            XCTAssertThrowsError(try RangeSourceRampWeightMaterialContract.validateCohort(materials:decodedMaterials(rows),resourcesByID:rs),key)
        }
        var binding=try dictionary(JSONEncoder().encode(ms[0].sourceRampWeight!));binding["sourceConfigSHA256"]=String(repeating:"a",count:64)
        XCTAssertThrowsError(try RangeSourceRampWeightMaterialContract.decodeBinding(encoded(binding)),"no fabricated config alias")
    }
    func testCanonicalMutationCoverageAndOrderIndependence() throws {
        let ms=try materials(),rs=try resources(),m=ms[0],original=try dictionary(JSONEncoder().encode(m.sourceRampWeight!))
        let bytes=try RangeSourceRampWeightCanonical.bytes(binding:m.sourceRampWeight,mapResourceIDs:m.mapResourceIDs,resourcesByID:rs)
        for key in ["sourceGraphSHA256","sourceGraphCanonicalSHA256","sourceProgramSHA256","parentManifestSHA256","parentAppContractSHA256","physicsSHA256","endpoint0Bits","endpoint1Bits"] {
            var row=original
            if key.hasPrefix("endpoint") { var words=row[key] as! [UInt32];words[0] ^= 1;row[key]=words }
            else { row[key]=String(repeating:"e",count:64) }
            let b=try RangeSourceRampWeightMaterialContract.decodeBinding(encoded(row))
            XCTAssertNotEqual(try RangeSourceRampWeightCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:rs),bytes,key)
        }
        var row=original;row["models"]=Array((row["models"] as! [[String:Any]]).reversed())
        let b=try RangeSourceRampWeightMaterialContract.decodeBinding(encoded(row))
        XCTAssertEqual(try RangeSourceRampWeightCanonical.bytes(binding:b,mapResourceIDs:m.mapResourceIDs,resourcesByID:Dictionary(uniqueKeysWithValues:rs.reversed())),bytes)
        var rrow=try dictionary(input("resource-0.json")),p=rrow["sourceRampWeightMips"] as! [String:Any]
        p["sourceBindingSHA256"]=String(repeating:"f",count:64);rrow["sourceRampWeightMips"]=p
        let changed=try RangeSourceRampWeightContract.decodeDescriptor(encoded(rrow))
        XCTAssertNotEqual(try RangeTextureDecodeContract.contentKey(for:changed),try RangeTextureDecodeContract.contentKey(for:resource()))
    }
    func testPayloadWholeAndLevelHashesCannotBeBypassed() throws {
        let inputs=try dictionary(input("GENUINE_INPUTS.json")),pool=(inputs["pools"] as! [[String:Any]])[0]
        var bytes=try Data(contentsOf:URL(fileURLWithPath:pool["payload"] as! String));bytes[bytes.count-1] ^= 1
        XCTAssertThrowsError(try RangeSourceRampWeightContract.validatePayload(bytes,resource:resource()))
        var row=try dictionary(input("resource-0.json"));row["sha256"]=RangeCanonicalWire.sha256Hex(bytes)
        XCTAssertThrowsError(try RangeSourceRampWeightContract.validatePayload(bytes,resource:RangeSourceRampWeightContract.decodeDescriptor(encoded(row))),"level hash still binds after altered whole hash")
    }
    func testEmitActualSwiftVectorsAndAuditReceipt() throws {
        guard let output=ProcessInfo.processInfo.environment["NATIVE29_RAMP_OUTPUT"] else { return }
        let root=URL(fileURLWithPath:output),ms=try materials(),rs=try resources()
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        var full:[[String:Any]]=[],digests:[[String:Any]]=[]
        func emit(_ name:String,_ bytes:Data) throws {
            try bytes.write(to:root.appendingPathComponent(name),options:.withoutOverwriting)
            full.append(["file":name,"bytes":bytes.count,"sha256":RangeCanonicalWire.sha256Hex(bytes)])
        }
        for i in 0..<3 {
            let r=try resource(i),m=ms.first{$0.sourceRampWeight!.sourceSlot==i}!
            try emit("policy-\(i).bin",RangeSourceRampWeightContract.canonicalBytes(r.sourceRampWeightMips))
            try emit("content-key-\(i).json",encoder.encode(RangeTextureDecodeContract.contentKey(for:r)))
            try emit("material-\(i).bin",RangeSourceRampWeightCanonical.bytes(binding:m.sourceRampWeight,mapResourceIDs:m.mapResourceIDs,resourcesByID:rs))
            digests.append(["kind":"public-sourceMaterialClosureDigest","id":m.id,"sha256":m.sourceMaterialClosureDigest(resourcesByID:rs),"preimageExposed":false])
        }
        try emit("nil-policy.bin",RangeSourceRampWeightContract.canonicalBytes(nil))
        try emit("nil-material.bin",RangeSourceRampWeightCanonical.bytes(binding:nil,mapResourceIDs:[:],resourcesByID:[:]))
        let report:[String:Any]=["fullByteVectors":full,"digestOnly":digests,"declaredPools":3,"declaredPayloadBytes":33_554_430,"declaredLevels":36,
            "nativeCalls":0,"authorityMinted":false,"uvSamplerStatus":"candidate-unqualified","scope":"Swift wire/reader only; standalone integer lexeme strictness is not claimed for legacy whole-manifest JSON."]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("SWIFT_VECTORS.json"),options:.withoutOverwriting)
    }
}

extension RangeSourceRampWeightTests {
    func testWireAloneCannotEnterManifestOrPlannerAdmission() throws {
        let ms=try materials(),rs=try resources(),coverage=ms[0].sourceRampWeight!.models[0]
        let model=RangeBakedResource(id:coverage.modelID,kind:.model,path:"models/carrier.usdz",sha256:coverage.carrierSHA256,
            residencyGroup:"synthetic-test",estimatedDecodedBytes:7_239_456,triangleCount:28_728,submissionCount:3)
        let prototype=RangeBakedPrototype(id:coverage.prototypeID,category:"synthetic-test",
            lods:[.init(id:"native",resourceID:model.id,triangleCount:28_728,textureTier:"hero4k")],
            materialBindings:Dictionary(uniqueKeysWithValues:ms.map{("slot\($0.sourceRampWeight!.sourceSlot)",$0.id)}),
            boundsMinimum:.init(-1,-1,-1),boundsMaximum:.init(1,1,1))
        let manifest=RangeBakedAssetManifest(sceneID:"SYNTHETIC-wire-cannot-admit",source:.init(blendSHA256:String(repeating:"a",count:64),assetFileCount:4,assetTotalBytes:35_460_266),
            visualCoordinateSystem:"realityKitYUp",metersPerUnit:1,axisTransformApplied:true,resources:Array(rs.values)+[model],materials:ms,
            prototypes:[prototype],cells:[.init(id:"cell",boundsMinimum:.init(-2,-2,-2),boundsMaximum:.init(2,2,2),instances:[.init(id:coverage.ownerID,prototypeID:coverage.prototypeID,transformColumnMajor:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])])],
            profiles:[.init(id:"quality",preloadHorizonSeconds:1,warmCacheLimitBytes:100_000_000,textureTier:"hero4k")],
            cameraPresets:Native29RangeSourceContext.fixture(scene:.privateCourseDrivingRange).visualManifest.cameraPresets,anchorsOPS:[],physicsScenePath:"physics.json")
        XCTAssertThrowsError(try manifest.validated()) { XCTAssertEqual($0 as? RangeSourceRampWeightError,.missingAuthority) }
        XCTAssertThrowsError(try RangeResidencyPlanner(assets:manifest)) { XCTAssertEqual($0 as? RangeSourceRampWeightError,.missingAuthority) }
    }
}


extension RangeSourceRampWeightTests {
    func testOldSourceCarrierHashIsRequiredAndBoundIntoMaterialIdentity() throws {
        let ms=try materials(),rs=try resources(),m=ms[0]
        let original=try dictionary(JSONEncoder().encode(m.sourceRampWeight!))
        let models=original["models"] as! [[String:Any]]
        let expected="5401ca8df040dc115e92350acdb8470659e0860a4cf9bd66fbcf6aa27ab2b729"
        for model in models { XCTAssertEqual(model["sourceCarrierSHA256"] as? String,expected) }
        let before=try RangeSourceRampWeightCanonical.bytes(binding:m.sourceRampWeight,mapResourceIDs:m.mapResourceIDs,resourcesByID:rs)
        for value:String? in [nil,"BAD",String(repeating:"A",count:64),String(repeating:"f",count:64)] {
            var row=original,changed=models
            changed[1]["sourceCarrierSHA256"]=value
            row["models"]=changed
            XCTAssertThrowsError(try RangeSourceRampWeightMaterialContract.decodeBinding(encoded(row)),"missing/malformed or inconsistent old-carrier identity")
        }
        // A consistent alternate source identity is distinct wire, never source authority.
        var row=original,changed=models
        for i in changed.indices { changed[i]["sourceCarrierSHA256"]=String(repeating:"f",count:64) }
        row["models"]=changed
        let binding=try RangeSourceRampWeightMaterialContract.decodeBinding(encoded(row))
        XCTAssertNotEqual(try RangeSourceRampWeightCanonical.bytes(binding:binding,mapResourceIDs:m.mapResourceIDs,resourcesByID:rs),before)
        var material=try dictionary(JSONEncoder().encode(m));material["sourceRampWeight"]=row
        let alternate=try JSONDecoder().decode(RangeBakedMaterial.self,from:encoded(material))
        XCTAssertNotEqual(alternate.sourceMaterialClosureDigest(resourcesByID:rs),m.sourceMaterialClosureDigest(resourcesByID:rs))
        // Geometry/source identity cannot alter the independent scalar texture content key.
        let map=try XCTUnwrap(rs[m.sourceRampWeight!.weightResourceID])
        XCTAssertEqual(try RangeTextureDecodeContract.contentKey(for:map),try RangeSourceRampWeightContract.contentKey(for:map))
        for material in ms {
            let b=try dictionary(JSONEncoder().encode(material.sourceRampWeight!))
            XCTAssertTrue((b["models"] as! [[String:Any]]).allSatisfy { $0["sourceCarrierSHA256"] as? String == expected })
        }
    }
}
