import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceNormalMapTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
    private var wire: [String: Any] {
        ["schemaVersion": 1, "strengthBits": UInt32(0x3f3851ec), "uvIndex": 0,
         "framePolicy": "nativeUV0TangentV1", "samplerPolicy": "repeatLinearMipLinearAniso4V1"]
    }
    func testPresentWireCannotBeSilentlyDiscardedByMaterialCodec() throws {
        let row: [String: Any] = ["id": "normal-fixture", "mode": "pbr", "mapResourceIDs": [:],
            "scalarParameters": [:], "slotBindings": [:], "sourceNormalMap": wire]
        let material = try decode(RangeBakedMaterial.self, row)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(material)) as? [String: Any])
        XCTAssertNotNil(encoded["sourceNormalMap"], "A present source-normal contract must survive the actual material codec")
    }
    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }
    private func fixture(_ name: String) throws -> [String: Any] {
        let p = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("SourceNormalMapFixtures/\(name)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: p)) as? [String: Any])
    }
    private func records() throws -> (RangeBakedMaterial, [String: RangeBakedResource]) {
        let input = try fixture("REPRESENTATIVE_RECORDS.json")
        let resources = try ["newModelResource", "newNormalResource"].map { try decode(RangeBakedResource.self, input[$0]!) }
        return (try decode(RangeBakedMaterial.self, input["newMaterial"]!), Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }))
    }
    private func manifest() throws -> RangeBakedAssetManifest {
        let (m, resources) = try records(), model = try XCTUnwrap(resources.values.first { $0.kind == .model })
        let source = try fixture("REPRESENTATIVE_RECORDS.json")
        let oldMaterial = try decode(RangeBakedMaterial.self, source["originalMaterial"]!)
        let oldResources = try ["originalModelResource", "originalNormalResource"].map { try decode(RangeBakedResource.self, source[$0]!) }
        let p = RangeBakedPrototype(id: "prototype", category: "fixture", lods: [.init(id: "sourceHero", resourceID: model.id, triangleCount: 760)],
            materialBindings: ["slot0": m.id], boundsMinimum: .init(-1,-1,-1), boundsMaximum: .init(1,1,1))
        let cells = [RangeBakedCell(id: "cell", boundsMinimum: .init(-2,-2,-2), boundsMaximum: .init(2,2,2), instances: [
            .init(id: "owner", prototypeID: "prototype", transformColumnMajor: [1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])])]
        return .init(sceneID: "normal-fixture", source: .init(blendSHA256: String(repeating: "a", count: 64), assetFileCount: resources.count + oldResources.count, assetTotalBytes: 803161),
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1, axisTransformApplied: true,
            resources: Array(resources.values) + oldResources, materials: [m, oldMaterial], prototypes: [p], cells: cells,
            profiles: ["performance", "balanced", "quality"].map { .init(id: $0, preloadHorizonSeconds: 1.5, warmCacheLimitBytes: 100_000_000, textureTier: "fixture") },
            cameraPresets: Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest.cameraPresets, anchorsOPS: [], physicsScenePath: "physics.json")
    }
    private func authority(_ m: RangeBakedAssetManifest) -> RangeSourceNormalMapAuthority {
        let r = Dictionary(uniqueKeysWithValues: m.resources.map { ($0.id, $0) })
        let hash = String(repeating: "a", count: 64)
        return .init(revision: "internal-test-only", manifestSHA256: hash, physicsSHA256: hash, contractSHA256: hash, closureSHA256: hash,
            sourceObservationSHA256: hash, sourceJoinSHA256: hash, admittedManifest: m,
            materialClosureDigests: Dictionary(uniqueKeysWithValues: m.materials.filter { $0.sourceNormalMap != nil }.map { ($0.id, $0.sourceMaterialClosureDigest(resourcesByID: r)) }))
    }

    func testIndependentCanonicalVectorNilAndPermutation() throws {
        let (m,r) = try records(), expected = try fixture("CANONICAL_VECTOR.json")
        let bytes = try RangeSourceNormalMapCanonical.bytes(binding: m.sourceNormalMap, mapResourceIDs: m.mapResourceIDs, resourcesByID: r)
        XCTAssertEqual(bytes, Data(base64Encoded: expected["base64"] as! String))
        XCTAssertEqual(bytes.count, 345)
        XCTAssertEqual(RangeCanonicalWire.sha256Hex(bytes), "f14d5b56717e90aab231f6c6bb3a2e2ba6f4a6131e300e94f95f31f542a1d9d2")
        XCTAssertEqual(try RangeSourceNormalMapCanonical.bytes(binding: nil, mapResourceIDs: [:], resourcesByID: [:]), Data())
        let permuted = Dictionary(uniqueKeysWithValues: r.reversed().map { ($0.key,$0.value) })
        XCTAssertEqual(try RangeSourceNormalMapCanonical.bytes(binding: m.sourceNormalMap, mapResourceIDs: m.mapResourceIDs, resourcesByID: permuted), bytes)
        var other = wire; other["strengthBits"] = UInt32(0x3f000000)
        XCTAssertNotEqual(try RangeSourceNormalMapCanonical.bytes(binding: decode(RangeSourceNormalMapBinding.self, other), mapResourceIDs: m.mapResourceIDs, resourcesByID: r), bytes)
    }

    func testUnknownInvalidAndConflictingFieldsReject() throws {
        for mutation in ["unknown", "missing", "nan", "infinity", "negative", "uv", "frame", "sampler", "version"] {
            var b = wire
            switch mutation {
            case "unknown": b["normalResourceID"] = "duplicate-assertion"
            case "missing": b.removeValue(forKey: "strengthBits")
            case "nan": b["strengthBits"] = UInt32(0x7fc00000)
            case "infinity": b["strengthBits"] = UInt32(0x7f800000)
            case "negative": b["strengthBits"] = UInt32(0xbf800000)
            case "uv": b["uvIndex"] = 1
            case "frame": b["framePolicy"] = "sourceMikk"
            case "sampler": b["samplerPolicy"] = "nearest"
            default: b["schemaVersion"] = 2
            }
            XCTAssertThrowsError(try RangeSourceNormalMapContract.validate(decode(RangeSourceNormalMapBinding.self, b)), mutation)
        }
        let (m,r) = try records()
        for mutation in ["extraMap", "missingMap", "uv", "recipe", "specular", "sidedness"] {
            var row = try object(m)
            switch mutation {
            case "extraMap": row["mapResourceIDs"] = ["normalResourceID": m.mapResourceIDs["normalResourceID"]!, "heightResourceID": m.mapResourceIDs["normalResourceID"]!]
            case "missingMap": row["mapResourceIDs"] = [:]
            case "uv": row["sourceCoordinateContract"] = "unapproved"
            case "recipe": row["shaderRecipeID"] = "pbr"
            case "specular": var p=m.scalarParameters;p["Specular IOR Level"] = 0.38;row["scalarParameters"] = p
            default: row["doubleSided"] = false
            }
            XCTAssertThrowsError(try RangeSourceNormalMapContract.validate(material: decode(RangeBakedMaterial.self, row), resourcesByID: r), mutation)
        }
    }

    func testExactNormalDecodeIdentityAndPayloadCannotBeOmitted() throws {
        let (m,r) = try records(), normal = try XCTUnwrap(r[m.mapResourceIDs["normalResourceID"]!])
        let key = try RangeTextureDecodeContract.contentKey(for: normal)
        XCTAssertEqual(key.decodeSemantic, "normal")
        XCTAssertEqual(key.decodeOptions, "mipmaps=allocateAndGenerateAll;colorSpace=non-color;container=png;textureDecode=1;compression=none;mipmaps=allocateAndGenerateAll")
        for mutation in ["nil", "scalar", "srgb", "mip", "budget", "missing", "format"] {
            var row = try object(normal), changed = r
            switch mutation {
            case "nil": row.removeValue(forKey: "textureDecode")
            case "scalar": row["semantic"] = "ambientOcclusion"
            case "srgb": row["colorSpace"] = "sRGB"
            case "mip": row["mipLevels"] = 1
            case "budget": row["estimatedDecodedBytes"] = 5_592_403
            case "format": row["format"] = "png"
            default: break
            }
            changed[normal.id] = mutation == "missing" ? nil : try decode(RangeBakedResource.self, row)
            XCTAssertThrowsError(try RangeSourceNormalMapContract.validate(material: m, resourcesByID: changed), mutation)
        }
        var row = try object(normal); row.removeValue(forKey: "textureDecode")
        XCTAssertNotEqual(try RangeTextureDecodeContract.contentKey(for: decode(RangeBakedResource.self, row)), key)
    }

    func testOrdinaryPlannerNeedsExactPreparedAuthorityAndLeases() throws {
        let m = try manifest(); XCTAssertNoThrow(try m.validated())
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: m)) { XCTAssertEqual($0 as? RangeSourceNormalMapError, .missingAuthority) }
        let a = authority(m)
        XCTAssertNoThrow(try RangeResidencyPlanner(assets: m, sourceNormalMapAuthority: a))
        let resolved = try XCTUnwrap(a.prepare(manifest: m).values.first)
        XCTAssertEqual(resolved.requiredResourceIDs, Set(m.materials[0].mapResourceIDs.values))
        XCTAssertEqual(rangeConsumedResourceIDs(for: m.materials[0]), resolved.requiredResourceIDs)
        XCTAssertNoThrow(try resolved.requireLeases(resolved.requiredResourceIDs))
        XCTAssertThrowsError(try resolved.requireLeases([])) { XCTAssertEqual($0 as? RangeSourceNormalMapError, .missingLease(resolved.normalResource.id)) }
        XCTAssertNoThrow(try resolved.variantIdentity(modelResourceID: XCTUnwrap(resolved.modelResourceIDs.first)))
        XCTAssertThrowsError(try resolved.variantIdentity(modelResourceID: "uncovered"))
        for mutation in ["owner", "lod", "model", "map", "strength", "scalar", "camera"] {
            var row = try object(m)
            if mutation == "owner" {
                var c=row["cells"] as! [[String:Any]],i=c[0]["instances"] as! [[String:Any]],t=i[0]["transformColumnMajor"] as! [Double];t[12]=0.5;i[0]["transformColumnMajor"]=t;c[0]["instances"]=i;row["cells"]=c
            } else if mutation == "lod" {
                var p=row["prototypes"] as! [[String:Any]],l=p[0]["lods"] as! [[String:Any]];l[0]["minProjectedPixels"]=0.5;p[0]["lods"]=l;row["prototypes"]=p
            } else if mutation == "model" || mutation == "map" {
                var r=row["resources"] as! [[String:Any]];let idx=r.firstIndex { ($0["kind"] as? String) == (mutation == "model" ? "model":"texture") }!;r[idx]["sha256"]=String(repeating:"f",count:64);row["resources"]=r
            } else if mutation == "camera" {
                var c=row["cameraPresets"] as! [[String:Any]];c[0]["id"]="changed-camera";row["cameraPresets"]=c
            } else {
                var materials=row["materials"] as! [[String:Any]]
                if mutation == "strength" { var b=wire;b["strengthBits"]=UInt32(0x3f000000);materials[0]["sourceNormalMap"]=b }
                else { var p=materials[0]["scalarParameters"] as! [String:Any];p["Roughness"]=0.5;materials[0]["scalarParameters"]=p }
                row["materials"]=materials
            }
            let changed = try decode(RangeBakedAssetManifest.self,row)
            XCTAssertThrowsError(try a.prepare(manifest: changed),mutation) { XCTAssertEqual($0 as? RangeSourceNormalMapError,.authorityMismatch("candidate-manifest")) }
        }
    }

    func testLegacyNilMaterialBytesAndClosureStayUnchanged() throws {
        let r=RangeBakedResource(id:"normal",kind:.texture,path:"textures/normal.jpg",sha256:String(repeating:"a",count:64),residencyGroup:"test",estimatedDecodedBytes:5_592_404,width:1024,height:1024,mipLevels:11,colorSpace:"Non-Color",semantic:"normal",channels:4)
        let m=RangeBakedMaterial(id:"legacy",mode:.pbr,mapResourceIDs:["normalResourceID":"normal"],scalarParameters:["roughness":0.5])
        XCTAssertNil(try object(m)["sourceNormalMap"])
        XCTAssertEqual(m.sourceMaterialClosureDigest(resourcesByID:[r.id:r]),"5e0a51badbc697673acd750f8517d7e1ec9d814864fc2d174604603e001907ac")
        XCTAssertEqual(try decode(RangeBakedMaterial.self,object(m)),m)
    }
}
