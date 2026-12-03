import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceImageGradeTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("SourceImageGradeFixtures/\(name)"))
    }
    private func object(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: fixture(name)) as? [String: Any])
    }
    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
    private func resources(_ input: [String: Any]) throws -> [String: RangeBakedResource] {
        var result: [String: RangeBakedResource] = [:]
        for var row in input["resolvedResources"] as? [[String: Any]] ?? [] {
            let id = try XCTUnwrap(row["id"] as? String)
            row["path"] = "textures/\(id).\(row["containerExtension"]!)"
            row["kind"] = "texture"; row["residencyGroup"] = "test"
            row["estimatedDecodedBytes"] = 5_592_404
            result[id] = try decode(RangeBakedResource.self, row)
        }
        return result
    }

    func testFrozenCrossLanguageCanonicalBytesAndModelDigests() throws {
        let vectors = try XCTUnwrap(object("canonical-inputs.json")["vectors"] as? [[String: Any]])
        let expected = try XCTUnwrap(object("python-results.json")["vectors"] as? [[String: Any]])
        for (vector, reference) in zip(vectors, expected) {
            let name = try XCTUnwrap(vector["name"] as? String)
            let input = try XCTUnwrap(vector["input"] as? [String: Any])
            let raw = input["sourceImageGrade"]
            let binding = raw == nil || raw is NSNull ? nil : try decode(RangeSourceImageGradeBinding.self, raw!)
            let bytes = try RangeSourceImageGradeCanonical.bytes(binding: binding,
                mapResourceIDs: input["mapResourceIDs"] as? [String: String] ?? [:], resourcesByID: resources(input))
            XCTAssertEqual(bytes, try fixture(name + ".canonical.bin"), name)
            XCTAssertEqual(RangeCanonicalWire.sha256Hex(bytes), reference["sha256"] as? String, name)
            for model in binding?.models ?? [] {
                let row = try XCTUnwrap((reference["modelDigests"] as? [[String: Any]])?.first { $0["modelResourceID"] as? String == model.modelResourceID })
                XCTAssertEqual(try RangeSourceImageGradeCanonical.modelDigest(model, route: binding!.imageCoordinates.route), row["sha256"] as? String)
            }
        }
    }

    func testCompiledCoordinateEncodingMatchesAllFrozenFloat32Bits() throws {
        let inputs = try XCTUnwrap(object("coordinate-inputs.json")["vectors"] as? [[String: Any]])
        let expected = try XCTUnwrap(object("python-results.json")["coordinates"] as? [[String: Any]])
        for (row, result) in zip(inputs, expected) {
            func floats(_ key: String) throws -> SIMD3<Float> {
                let a = try XCTUnwrap(row[key] as? [UInt32]); return .init(Float(bitPattern: a[0]), Float(bitPattern: a[1]), Float(bitPattern: a[2]))
            }
            let frame = try RangeSourceImageGradeCoordinates(center: floats("centerBits"), size: floats("sizeBits"))
            let source = RangeSourceImageGradeCoordinates.sourceLocal(modelPosition: try floats("modelPositionBits"))
            let generated = try frame.generated(modelPosition: floats("modelPositionBits"))
            func bits(_ v: SIMD3<Float>) -> [UInt32] { [v.x.bitPattern, v.y.bitPattern, v.z.bitPattern] }
            XCTAssertEqual(bits(source), result["sourceLocalBits"] as? [UInt32])
            XCTAssertEqual(bits(frame.scale), result["scaleBits"] as? [UInt32])
            XCTAssertEqual(bits(frame.location), result["locBits"] as? [UInt32])
            XCTAssertEqual(bits(generated), result["generatedFromEvaluatedPositionBits"] as? [UInt32])
        }
        XCTAssertThrowsError(try RangeSourceImageGradeCoordinates(center: .zero, size: [0, 1, 1]))
        XCTAssertThrowsError(try RangeSourceImageGradeCoordinates(center: [.greatestFiniteMagnitude, 0, 0], size: [.leastNonzeroMagnitude, 1, 1]))
    }

    func testExplicitDecodePolicySeparatesStorageAndRejectsUnderreportedPayload() throws {
        let input = try XCTUnwrap((object("canonical-inputs.json")["vectors"] as? [[String: Any]])?.first?["input"] as? [String: Any])
        let resource = try XCTUnwrap(resources(input)["vector-normalResourceID"])
        let bytes = try JSONEncoder().encode(resource)
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        row.removeValue(forKey: "textureDecode")
        let legacy = try decode(RangeBakedResource.self, row)
        let old = try RangeTextureDecodeContract.contentKey(for: legacy)
        let next = try RangeTextureDecodeContract.contentKey(for: resource)
        XCTAssertEqual(old.decodeOptions, "mipmaps=allocateAndGenerateAll;colorSpace=non-color;container=jpg")
        XCTAssertNotEqual(old, next)
        XCTAssertEqual(try RangeTextureDecodeContract.logicalRGBA8MipPayload(width: 1024, height: 1024), 5_592_404)
        XCTAssertNoThrow(try RangeTextureDecodeContract.validateExplicitPolicy(resource))
        row["textureDecode"] = ["schemaVersion": 1, "compression": "none", "mipmaps": "allocateAndGenerateAll"]
        row["estimatedDecodedBytes"] = 1_398_101
        XCTAssertThrowsError(try RangeTextureDecodeContract.validateExplicitPolicy(decode(RangeBakedResource.self, row)))
        row["estimatedDecodedBytes"] = 5_592_404; row["mipLevels"] = 1
        XCTAssertThrowsError(try RangeTextureDecodeContract.validateExplicitPolicy(decode(RangeBakedResource.self, row)))
        row["mipLevels"] = 11; row["textureDecode"] = ["schemaVersion": 1, "compression": "default", "mipmaps": "allocateAndGenerateAll"]
        XCTAssertThrowsError(try decode(RangeBakedResource.self, row))
    }

    private func input() throws -> [String: Any] {
        try XCTUnwrap((object("canonical-inputs.json")["vectors"] as? [[String: Any]])?.first?["input"] as? [String: Any])
    }
    private func materialAndResources() throws -> (RangeBakedMaterial, [String: RangeBakedResource]) {
        let input = try input(), binding = try decode(RangeSourceImageGradeBinding.self, input["sourceImageGrade"]!)
        var resources = try resources(input)
        for m in binding.models {
            resources[m.modelResourceID] = RangeBakedResource(id: m.modelResourceID, kind: .model,
                path: "models/\(m.modelResourceID).usdz", sha256: m.modelSHA256, residencyGroup: "test", estimatedDecodedBytes: 1024, triangleCount: 1)
        }
        return (RangeBakedMaterial(id: "test-source", mode: .pbr, mapResourceIDs: input["mapResourceIDs"] as! [String: String],
            opacityMode: "opaque", doubleSided: true, shaderRecipeID: RangeSourceImageGradeContract.recipeID,
            shaderContractID: RangeSourceImageGradeContract.contractID, sourceImageGrade: binding), resources)
    }
    private func manifest() throws -> RangeBakedAssetManifest {
        let (material, resources) = try materialAndResources()
        let prototypes = material.sourceImageGrade!.models.enumerated().map { i, m in
            RangeBakedPrototype(id: "prototype-\(i)", category: "fixture",
                lods: [.init(id: "sourceHero", resourceID: m.modelResourceID, triangleCount: 1)],
                materialBindings: ["slot0": material.id], boundsMinimum: .init(-1,-1,-1), boundsMaximum: .init(1,1,1))
        }
        let cells = [RangeBakedCell(id: "cell", boundsMinimum: .init(-2,-2,-2), boundsMaximum: .init(2,2,2), instances: [
            .init(id: "owner", prototypeID: "prototype-0", transformColumnMajor: [1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])])]
        return .init(sceneID: "fixture", source: .init(blendSHA256: String(repeating: "a", count: 64), assetFileCount: resources.count, assetTotalBytes: 1),
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1, axisTransformApplied: true,
            resources: Array(resources.values), materials: [material], prototypes: prototypes, cells: cells,
            profiles: ["performance", "balanced", "quality"].map { .init(id: $0, preloadHorizonSeconds: 1.5, warmCacheLimitBytes: 100_000_000, textureTier: "fixture") },
            cameraPresets: Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest.cameraPresets, anchorsOPS: [], physicsScenePath: "physics.json")
    }
    private func authority(_ manifest: RangeBakedAssetManifest) -> RangeSourceImageGradeAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        return .init(revision: "test-only", manifestSHA256: String(repeating: "a", count: 64),
            physicsSHA256: String(repeating: "b", count: 64), contractSHA256: String(repeating: "c", count: 64),
            closureSHA256: String(repeating: "d", count: 64), admittedManifest: manifest,
            materialClosureDigests: Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0.sourceMaterialClosureDigest(resourcesByID: resources)) }))
    }

    func testPublicPlannerFailsClosedWithoutCompiledCandidateAndRejectsReusedCapability() throws {
        let manifest = try manifest()
        XCTAssertNoThrow(try manifest.validated())
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: manifest)) { XCTAssertEqual($0 as? RangeSourceImageGradeError, .missingAuthority) }
        let capability = authority(manifest)
        XCTAssertNoThrow(try RangeResidencyPlanner(assets: manifest, sourceImageGradeAuthority: capability))
        for mutation in ["owner", "model", "lod"] {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
            if mutation == "owner" {
                var cells = json["cells"] as! [[String: Any]], instances = cells[0]["instances"] as! [[String: Any]]
                var matrix = instances[0]["transformColumnMajor"] as! [Double]; matrix[12] = 0.25
                instances[0]["transformColumnMajor"] = matrix; cells[0]["instances"] = instances; json["cells"] = cells
            } else {
                var prototypes = json["prototypes"] as! [[String: Any]], lods = prototypes[0]["lods"] as! [[String: Any]]
                if mutation == "model" { prototypes[0]["boundsMinimum"] = ["x": -1.25, "y": -1, "z": -1] }
                else { lods[0]["minProjectedPixels"] = 0.25 }
                prototypes[0]["lods"] = lods; json["prototypes"] = prototypes
            }
            let changed = try decode(RangeBakedAssetManifest.self, json)
            XCTAssertThrowsError(try capability.prepare(manifest: changed), mutation) {
                XCTAssertEqual($0 as? RangeSourceImageGradeError, .authorityMismatch("candidate-manifest"))
            }
            XCTAssertThrowsError(try RangeResidencyPlanner(assets: changed, sourceImageGradeAuthority: capability), mutation)
        }
    }

    func testResolvedFourMapLeasesCoverageAndSelectedModelVariant() throws {
        let (material, resources) = try materialAndResources()
        let models = Set(material.sourceImageGrade!.models.map(\.modelResourceID))
        let resolved = try RangeSourceImageGradeResolver.resolve(material: material, resourcesByID: resources, expectedModelIDs: models)
        XCTAssertEqual(resolved.requiredResourceIDs, Set(material.mapResourceIDs.values))
        XCTAssertEqual(rangeConsumedResourceIDs(for: material), resolved.requiredResourceIDs)
        XCTAssertEqual(resolved.requiredResourceIDs.count, 4)
        XCTAssertNoThrow(try resolved.requireLeases(resolved.requiredResourceIDs))
        for id in resolved.requiredResourceIDs {
            XCTAssertThrowsError(try resolved.requireLeases(resolved.requiredResourceIDs.subtracting([id]))) { XCTAssertEqual($0 as? RangeSourceImageGradeError, .missingLease(id)) }
            var missing = resources; missing[id] = nil
            XCTAssertThrowsError(try RangeSourceImageGradeResolver.resolve(material: material, resourcesByID: missing))
        }
        let variants = try material.sourceImageGrade!.models.map { try resolved.variantIdentity(modelResourceID: $0.modelResourceID) }
        XCTAssertEqual(Set(variants).count, 4)
        XCTAssertThrowsError(try resolved.variantIdentity(modelResourceID: "uncovered"))
        XCTAssertThrowsError(try RangeSourceImageGradeResolver.resolve(material: material, resourcesByID: resources, expectedModelIDs: []))
    }

    func testStrictWireAndSourceMutationsCannotRetainAuthority() throws {
        let original = try input()["sourceImageGrade"] as! [String: Any]
        for key in ["unknown", "nan", "mapping", "normalUV", "route", "duplicate", "proof", "zeroSize", "missingObjectObservation"] {
            var b = original
            switch key {
            case "unknown": b["unsupported"] = 1
            case "nan": var g = b["grade"] as! [String: Any]; g["valueBits"] = UInt32(0x7fc00000); b["grade"] = g
            case "mapping": var c = b["imageCoordinates"] as! [String: Any]; c["locationBits"] = [1065353216,0,0]; b["imageCoordinates"] = c
            case "normalUV": var m = b["models"] as! [[String: Any]]; m[0]["normalUVIndex"] = 1; b["models"] = m
            case "route": var m = b["models"] as! [[String: Any]]; m[0]["imageUVName"] = "UVMap"; b["models"] = m
            case "duplicate": var m = b["models"] as! [[String: Any]]; m.append(m[0]); b["models"] = m
            case "proof": b["sourceNodes"] = ["documentSHA256": "bad", "jsonPointer": "/~2"]
            case "zeroSize": var m = b["models"] as! [[String: Any]]; m[0]["texspaceSizeBits"] = [0,1065353216,1065353216]; b["models"] = m
            default: var c = b["coordinateContext"] as! [String: Any]; c.removeValue(forKey: "coordinateObjectName"); b["coordinateContext"] = c
            }
            XCTAssertThrowsError(try RangeSourceImageGradeContract.validate(decode(RangeSourceImageGradeBinding.self, b)), key)
        }
        let manifest = try manifest(), capability = authority(manifest)
        var material = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest.materials[0])) as? [String: Any])
        var b = original, g = b["grade"] as! [String: Any]
        g["valueBits"] = UInt32(1061997774); b["grade"] = g; material["sourceImageGrade"] = b
        let changed = try decode(RangeBakedMaterial.self, material)
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        XCTAssertThrowsError(try capability.resolve(material: changed, resourcesByID: resources)) { XCTAssertEqual($0 as? RangeSourceImageGradeError, .authorityMismatch(changed.id)) }
    }

    func testImportedLayoutAndDecodeCancellationRemainPolicySpecific() throws {
        let resource = try XCTUnwrap(materialAndResources().1["vector-normalResourceID"])
        XCTAssertNoThrow(try RangeTextureDecodeContract.validateImportedTexture(resource, width: 1024, height: 1024, mipLevels: 11, pixelFormat: "rgba8Unorm"))
        for layout in [(512,1024,11,"rgba8Unorm"),(1024,1024,1,"rgba8Unorm"),(1024,1024,11,"rgba8Unorm_srgb"),(1024,1024,11,"r8Unorm")] {
            XCTAssertThrowsError(try RangeTextureDecodeContract.validateImportedTexture(resource, width: layout.0, height: layout.1, mipLevels: layout.2, pixelFormat: layout.3))
        }
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(resource)) as? [String: Any]); json.removeValue(forKey: "textureDecode")
        let oldKey = try RangeTextureDecodeContract.contentKey(for: decode(RangeBakedResource.self, json))
        let newKey = try RangeTextureDecodeContract.contentKey(for: resource)
        var state = RangeTextureDecodeLifecycle<RangeTextureContentKey>()
        state.registerWaiter(1, for: oldKey); let oldGeneration = state.beginGeneration(for: oldKey)
        state.registerWaiter(2, for: newKey); let newGeneration = state.beginGeneration(for: newKey)
        XCTAssertTrue(state.retireWaiter(1)!.lastWaiter)
        XCTAssertTrue(state.retireGeneration(oldGeneration, for: oldKey))
        XCTAssertFalse(state.isCurrent(oldGeneration, for: oldKey))
        XCTAssertTrue(state.isCurrent(newGeneration, for: newKey))
        var leases = RangeTextureStorageLeaseBook()
        try leases.acquire(logicalID: "original", key: oldKey); try leases.acquire(logicalID: "alias", key: newKey)
        XCTAssertEqual(leases.release(logicalID: "original"), .physicalStorageRetired)
        XCTAssertEqual(leases.physicalReferenceCount(for: newKey), 1)
        XCTAssertEqual(leases.release(logicalID: "alias"), .physicalStorageRetired)
    }

    func testLegacyNilSerializationClosureAndContentIdentityAreUnchanged() throws {
        let resource = RangeBakedResource(id: "normal", kind: .texture, path: "textures/normal.jpg", sha256: String(repeating: "a", count: 64),
            residencyGroup: "test", estimatedDecodedBytes: 5_592_404, width: 1024, height: 1024, mipLevels: 11, colorSpace: "Non-Color", semantic: "normal", channels: 4)
        let material = RangeBakedMaterial(id: "legacy", mode: .pbr, mapResourceIDs: ["normalResourceID": "normal"], scalarParameters: ["roughness": 0.5])
        // Frozen pre-change canonical bytes, including the historical Double bits.
        XCTAssertEqual(material.sourceMaterialClosureDigest(resourcesByID: [resource.id: resource]), "5e0a51badbc697673acd750f8517d7e1ec9d814864fc2d174604603e001907ac")
        let encodedMaterial = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(material)) as? [String: Any])
        let encodedResource = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(resource)) as? [String: Any])
        XCTAssertNil(encodedMaterial["sourceImageGrade"]); XCTAssertNil(encodedResource["textureDecode"])
        XCTAssertEqual(try decode(RangeBakedMaterial.self, encodedMaterial), material)
        XCTAssertEqual(try decode(RangeBakedResource.self, encodedResource), resource)
        let key = try RangeTextureDecodeContract.contentKey(for: resource)
        XCTAssertEqual(key, RangeTextureContentKey(imageSHA256: String(repeating: "a", count: 64), semantic: "normal", decodeSemantic: "normal", pixelFormat: "image/jpg", width: 1024, height: 1024, mipLevels: 11, channels: 4, usage: "sampled", decodeOptions: "mipmaps=allocateAndGenerateAll;colorSpace=non-color;container=jpg"))
        var alias = encodedResource; alias["id"] = "normal-alias"
        XCTAssertEqual(try RangeTextureDecodeContract.contentKey(for: decode(RangeBakedResource.self, alias)), key)
        alias["textureDecode"] = ["schemaVersion": 1, "compression": "none", "mipmaps": "allocateAndGenerateAll"]
        XCTAssertNotEqual(try RangeTextureDecodeContract.contentKey(for: decode(RangeBakedResource.self, alias)), key)
        alias["textureDecode"] = nil; alias["width"] = nil
        XCTAssertEqual(try RangeTextureDecodeContract.contentKey(for: decode(RangeBakedResource.self, alias)).decodeOptions,
            "mipmaps=allocateAndGenerateAll;colorSpace=non-color;container=jpg;logical=normal-alias")
    }
}
