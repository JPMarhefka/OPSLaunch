// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// A single reviewed proposal revision, never a registry selected by a file.
/// This context is not wired into ordinary Range or a phone launch route.
/// The original Native29DiagnosticPermit validator retains its sealed pair.
public struct Native29Planter5DiagnosticContext: @unchecked Sendable {
    public static let manifestSHA256 = "362cb1de02bc182c9a8ace3319a5d3c4f0704e8137eb0e4ea681b91801cf595a"
    public static let contractSHA256 = "0437d61d234c2758790d97b74069f7bf12f98ba99d665379c7888b1cf859f2bf"
    public static let contractByteCount = 61_389
    public static let runtimeClosureSHA256 = "1cc12ed4c061b8a64e34ebdceb9f83aba5b5a3188d36bb809abb4c7f0c663f75"
    public static let pendingRowsSHA256 = "e395eaba41dc9c004ebdfbeb43f8f39ff8cc3d8adcb9c613eae9addc68109edc"
    public static let producerClosureSHA256 = "a9abd07b726ee08777aa6ec37bc051525794500146d2bd76a31e9a45a5f38c1a"
    public static let producerPairDocumentSHA256 = "1d60366c38310d799ec9134aa12f1481fd067821f8bb26a59be2f5e3fe3a0532"
    public static let pairIdentitySHA256 = "d06530dbf8109e9d8513e27453b4c3e02271b29db5fc6e20cc8c2508c750d900"
    // These exact canonical bindings were independently resolved against the
    // original source nodes/owner joins. JSON cannot add a revision here.
    private static let canonicalBindings = [
        "mat-wood-baystand-0139-source-image-grade-r1": "5793742f7ad013817911ce2b78b9a2b5433fe6c6775830d1b478082e0148fd4e",
        "mat-pass22-opening-trim-0078-source-image-grade-r1": "bfca93e0098129be127b431aafbc3b92e6bf207f15960c577ab27b9aa58ddc84",
        "mat-pass22-opening-timber-0077-source-image-grade-r1": "df772fb1a9b11a898cddb1c38a8e72d26fa28df836409272a3c20e560e19fa79"
    ]
    /// Constructed only after all exact pair/source/closure checks. This
    /// fixture plan is not a general-purpose material admission capability.
    public typealias FixtureModel = Native29Static17DiagnosticContext.FixtureModel
    public static let ballModelID = "model-ball92-pb-r1-c46aff5b06fa3a35"
    public static let ballMaterialID = "mat-ball92-source-normal-r1"
    public static let sourceObservationSHA256 = "9e9231efcad8f732cb1fbf525af5981f80b66b7b51b286c4b934f70c4e1fed5b"
    public static let sourceJoinSHA256 = "1e393dd77e99a7d894893af6eaf3d224e35f4385fe63546f9330c63ce55198cc"
    public let sourceFourImagePBRAuthority: RangeSourceFourImagePBRAuthority
    public let cameraComposedFourImageAuthority: RangeSourceFourImagePBRAuthority
    public let planterFixtureModels: [String: FixtureModel]
    public let ballFixtureModel: FixtureModel
    public let sourceNormalMapAuthority: RangeSourceNormalMapAuthority
    public let cameraComposedNormalAuthority: RangeSourceNormalMapAuthority
    public let staticFixtureModels: [String: FixtureModel]
    public let sourceImageGradeAuthority: RangeSourceImageGradeAuthority
    public let cameraComposedAssets: RangeBakedAssetManifest
    public let cameraComposedAuthority: RangeSourceImageGradeAuthority
    public let source: Native29RangeSourceContext
    public let permit: Native29DiagnosticPermit
    public let runtimeResourceCount: Int
    public let runtimeResourceBytes: Int64
    public let diagnosticContractSHA256: String

    private init(source: Native29RangeSourceContext, permit: Native29DiagnosticPermit,
                 runtimeResourceCount: Int, runtimeResourceBytes: Int64) throws {
        self.planterFixtureModels = try Self.planterModels(in: source.visualManifest)
        self.sourceFourImagePBRAuthority = try Self.fourImageAuthority(for: source.visualManifest, representation: "raw")
        self.staticFixtureModels = try Self.fixtureModels(in: source.visualManifest)
        self.ballFixtureModel = try Self.ballFixture(in: source.visualManifest)
        self.sourceNormalMapAuthority = try Self.normalAuthority(for: source.visualManifest, representation: "raw")
        self.sourceImageGradeAuthority = try Self.authority(for: source.visualManifest, representation: "raw")
        self.cameraComposedAssets = try RangeNativeCameraComposition.applying(native: source.sceneManifest, to: source.visualManifest).validated()
        self.cameraComposedAuthority = try Self.authority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.cameraComposedFourImageAuthority = try Self.fourImageAuthority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.cameraComposedNormalAuthority = try Self.normalAuthority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.source = source
        self.permit = permit
        self.runtimeResourceCount = runtimeResourceCount
        self.runtimeResourceBytes = runtimeResourceBytes
        self.diagnosticContractSHA256 = Self.contractSHA256
    }

    public static func load(rootURL: URL) throws -> Self {
        guard rootURL.isFileURL else { throw Native29RangeSourceContextError.missingRoot }
        try Task.checkCancellation()
        // Apply the same link/containment boundary before any input read.
        _ = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "mobile_manifest.json")
        _ = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "physics/range_scene_native29.json")
        let contractURL = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "diagnostic_contract.json")
        let data = try Data(contentsOf: contractURL, options: [.mappedIfSafe])
        let permit = try decodePinnedPermit(data)
        for (path, size, digest) in [
            ("planter5_producer_pair.json", 5481, "1d60366c38310d799ec9134aa12f1481fd067821f8bb26a59be2f5e3fe3a0532"),
            ("planter5_lineage.json", 829759, "aa51924acff0fd12366c40b4b22ee1d43f80a0e1b7edcf1715eb46c7e4e55122"),
            ("planter5_source_join.json", 62345, "6498d450d6238cbbabeebc66a663815676e84ac0ce9eab609ee919f52da1006b"),
            ("planter5_resource_closure.json", 727195, "a9abd07b726ee08777aa6ec37bc051525794500146d2bd76a31e9a45a5f38c1a"),
            ("planter5_records.json", 40900, "8e6660e63874fd72f80f4b89b07d5e08e14f90e0e2f8eb39cdf7e09da1cbb8b0"),
            ("planter5_fixture_inputs.json", 31455, "ab0b9c52d8ee91670c96cd54f4c8ff467c4a22a6fd9bf51156349101b865557a"),
            ("planter5_canonical.json", 19711, "9b3bc5abc80485d65176eefea26a4445dd7de2e5e0e753dfd47db56e77559941"),
            ("planter5_exact_delta.json", 35701, "c757813a69b8d0ccd11bb1e10d43756d34b88a93b3316c16ef02c28d5df6a094"),
            ("planter5_historical_union.json", 244380, "debdee9efd6d57ebc677413a11dade474f15f52ff3d76a12d77137e00c9775b2"),
            ("ball92_producer_pair.json", 6379, "b73fec6634602ea43e207623fb6ec83588aeba4b63aad225d6bd26d52409ca01"),
            ("ball92_producer_verification.json", 2130, "67401cb4487bfca45b84cdfe4d072f0ddfbb573f0d1511afaaed4f418a3e603d"),
            ("ball92_resource_closure.json", 6319, "41c36da5ce4144b7abe6e6bdc837fb70e92f5ef97eff8253c3e1b7ff7943ea67"),
            ("ball92_owner_source_join.json", 203310, "1e393dd77e99a7d894893af6eaf3d224e35f4385fe63546f9330c63ce55198cc"),
            ("ball92_fixture_inputs.json", 12259, "84d9580488bcbd8559b6b144e99d76792f860e83afc0912e290acfe4a58d0e2a"),
            ("ball92_records.json", 16056, "31fd5e1b43df8f7b4ebee9c104e0feb1c049e0cf185aaecf27b743bd4008f621"),
            ("ball92_source_observation.json", 26964, "9e9231efcad8f732cb1fbf525af5981f80b66b7b51b286c4b934f70c4e1fed5b"),
            ("ball92_source_scalar_oracle.json", 61506, "816d3a9ab44730d20c29eca580bfbe6f1769614a94f3a48f73dbe6eaed3dda26"),
            ("ball92_source_frame_fixture.json", 23744, "1eb9a1c51ed13ab403412c4d2fcc4007058e455726b1c8f9b67a1cfbed4234b7"),
            ("static17_producer_closure.json", 5361, "a485d2cceb998bd34dad4e2daabc1896ae0e9f808b5b58518f7602e9016d00a6"),
            ("static17_producer_pair.json", 5415, "bba22fe334d4d2f9bc40029ce5bb5d7f3d955e37f762e10018b9728a851ab6b3"),
            ("static17_resource_closure.json", 60294, "0278f6a71f001f6d45763815896e7f6e69700f8b27251cf0696757ac43a66746"),
            ("static17_slot_join.json", 31716, "69a77038ebdc22394bfcce12a513d599824cd61b20ba20517e21f44b40196337"),
            ("static17_binding_payload.json", 212344, "0c7dc477f789701b168fac685e1e7189411ad16a4d80b7707418e27a438933b0"),
            ("static17_fixture_inputs.json", 21497, "06af1297647381d179fbf0971094f9394c274bb1c9012ed36cf8b7ae37279c0f"),
            ("static17_source_batch.json", 129707, "2e652897490b955965421aecdafa8c9defb392e66f758349a68db5ce6c2bde10")] {
            let url = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: path)
            let bytes = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard bytes.count == size, RangeCanonicalWire.sha256Hex(bytes) == digest else {
                throw Native29DiagnosticContextError.identityMismatch(path)
            }
        }
        let lineageData = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "planter5_lineage.json"))
        guard let lineage = try JSONSerialization.jsonObject(with: lineageData) as? [String: Any],
              (lineage["parent"] as? [String: Any])?["sha256"] as? String == Native29Ball92DiagnosticContext.manifestSHA256,
              (lineage["child"] as? [String: Any])?["sha256"] as? String == manifestSHA256,
              (lineage["unchangedRecords"] as? [Any])?.count == 2816,
              (lineage["unchangedRootSHA256"] as? [String: Any])?.count == 67,
              lineage["capabilitiesMinted"] as? Bool == false else {
            throw Native29DiagnosticContextError.invalidPermit("planter5 parent lineage")
        }
        // Exact child and lineage pins bind the independently verified 26-op
        // descendant. Prepare retained typed capabilities once for this child;
        // no parent manifest reparse or per-material candidate rehash is needed.
        let source = try Native29RangeSourceContext.load(rootURL: rootURL,
            expectedVisualManifestSHA256: manifestSHA256,
            expectedPhysicsSHA256: Native29RangeSourceContext.physicsSHA256)
        let manifest = source.visualManifest
        guard manifest.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted != true else {
            throw Native29DiagnosticContextError.productionAdmissionWasNotBlocked
        }
        let pending = Native29DiagnosticPermit.pendingSparseRowIDs(in: manifest)
        guard pending == permit.pendingSparseRowIDs,
              Native29DiagnosticPermit.runtimeClosureDigest(pending) == pendingRowsSHA256 else {
            throw Native29DiagnosticContextError.pendingIDsMismatch
        }
        let ids = Set(permit.runtimeResourceIDs)
        guard ids.isSubset(of: Set(manifest.resources.map(\.id))),
              manifest.resources.filter({ ids.contains($0.id) }).allSatisfy({ permit.admits(resource: $0) }) else {
            throw Native29DiagnosticContextError.invalidPermit("planter5 runtime qualification")
        }
        let (count, bytes) = try Native29DiagnosticContext.validateRuntimeClosure(
            rootURL: rootURL, manifest: manifest, resourceIDs: ids)
        try Task.checkCancellation()
        return try Self(source: source, permit: permit, runtimeResourceCount: count, runtimeResourceBytes: bytes)
    }

    private static func fixtureModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        // The manifest is already authenticated by compiled byte identity.
        // Derive the limited fixture set from that immutable representation;
        // callers cannot supply another manifest or add an eligible model.
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        var result: [String: FixtureModel] = [:]
        for prototype in manifest.prototypes {
            guard let lod = prototype.lods.first(where: { $0.id == "static-normal-pb-r1" }) else { continue }
            guard Set(lod.profileIDs ?? []) == ["performance", "balanced"],
                  lod.textureTier == "mobile1k", lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
                  let model = resources[lod.resourceID], model.kind == .model,
                  model.auxiliaryUV0 == nil, model.roofFrame == nil,
                  let slots = prototype.lodMaterialBindings[lod.id], !slots.isEmpty,
                  result[lod.resourceID] == nil else {
                throw Native29DiagnosticContextError.invalidPermit("static17 fixture model")
            }
            var maps = Set<String>()
            for id in Set(slots.values) {
                guard let material = materials[id], material.mode == .pbr,
                      material.shaderRecipeID == nil, material.shaderContractID == nil,
                      material.sourceImageGrade == nil,
                      Set(material.mapResourceIDs.keys) == ["normalResourceID"] else {
                    throw Native29DiagnosticContextError.invalidPermit("static17 fixture material")
                }
                maps.formUnion(rangeConsumedResourceIDs(for: material))
            }
            for id in maps {
                guard let texture = resources[id], texture.textureDecode != nil else {
                    throw Native29DiagnosticContextError.invalidPermit("static17 fixture texture")
                }
                try RangeTextureDecodeContract.validateExplicitPolicy(texture)
            }
            result[lod.resourceID] = FixtureModel(prototypeID: prototype.id, lodID: lod.id,
                materialBindings: slots, mapResourceIDs: maps)
        }
        guard result.count == 17, result.values.reduce(0, { $0 + $1.materialBindings.count }) == 25,
              Set(result.values.flatMap(\.mapResourceIDs)).count == 17 else {
            throw Native29DiagnosticContextError.invalidPermit("static17 fixture scope")
        }
        return result
    }

    private static func authority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceImageGradeAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceImageGrade != nil }
        guard Set(materials.map(\.id)) == Set(canonicalBindings.keys) else {
            throw RangeSourceImageGradeError.authorityMismatch("static17-material-set")
        }
        var closure: [String: String] = [:]
        for material in materials {
            let binding = try RangeSourceImageGradeResolver.resolve(material: material, resourcesByID: resources,
                expectedModelIDs: RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest))
            guard binding.digest == canonicalBindings[material.id] else {
                throw RangeSourceImageGradeError.authorityMismatch(material.id)
            }
            closure[material.id] = material.sourceMaterialClosureDigest(resourcesByID: resources)
        }
        return RangeSourceImageGradeAuthority(revision: "planter5-r1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            admittedManifest: manifest, materialClosureDigests: closure)
    }

    private static func normalAuthority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceNormalMapAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceNormalMap != nil || $0.shaderRecipeID == RangeSourceNormalMapContract.recipeID }
        guard materials.count == 1, let material = materials.first, material.id == ballMaterialID,
              RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest) == [ballModelID] else {
            throw RangeSourceNormalMapError.authorityMismatch("ball92-material-model-coverage")
        }
        try RangeSourceNormalMapContract.validate(material: material, resourcesByID: resources)
        let bytes = try RangeSourceNormalMapCanonical.bytes(binding: material.sourceNormalMap,
            mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
        guard bytes.count == 345, RangeCanonicalWire.sha256Hex(bytes) == "f14d5b56717e90aab231f6c6bb3a2e2ba6f4a6131e300e94f95f31f542a1d9d2" else {
            throw RangeSourceNormalMapError.authorityMismatch("ball92-canonical")
        }
        return RangeSourceNormalMapAuthority(revision: "planter5-r1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            sourceObservationSHA256: sourceObservationSHA256, sourceJoinSHA256: sourceJoinSHA256,
            admittedManifest: manifest, materialClosureDigests: [material.id: material.sourceMaterialClosureDigest(resourcesByID: resources)])
    }

    private static func ballFixture(in manifest: RangeBakedAssetManifest) throws -> FixtureModel {
        guard let prototype = manifest.prototypes.first(where: { $0.id == "prototype-2b829c5856b58372" }),
              let lod = prototype.lods.first(where: { $0.id == "ball92-normal-pb-r1" }),
              lod.resourceID == ballModelID, lod.triangleCount == 760,
              Set(lod.profileIDs ?? []) == ["performance", "balanced"], lod.textureTier == "mobile1k",
              lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
              prototype.lodMaterialBindings[lod.id] == ["slot0": ballMaterialID],
              manifest.cells.flatMap(\.instances).filter({ $0.prototypeID == prototype.id }).count == 92 else {
            throw Native29DiagnosticContextError.invalidPermit("ball92 fixture scope")
        }
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        var visited = Set<String>(), maps = Set<String>()
        func visit(_ id: String) throws {
            guard visited.insert(id).inserted else { return }
            guard let material = materials[id] else { throw Native29DiagnosticContextError.invalidPermit("ball92 fixture dependency") }
            maps.formUnion(rangeConsumedResourceIDs(for: material))
            for child in material.slotBindings.values { try visit(child) }
        }
        try visit(ballMaterialID)
        guard maps == ["tex-ball92-normal-none-r1-c69dc2c1562179ff6",
                       "tex-sha256c69dc2c1562179ff613fab8ccd6ee9e1eace347395870c84aa23708e8beb770e-png-normal"] else {
            throw Native29DiagnosticContextError.invalidPermit("ball92 recursive maps")
        }
        // The preserved slotBindings link is provenance. The runtime collector
        // and this constructor consume only the selected material's direct map.
        // Both records remain in the exact package/contract closure above.
        let consumed = rangeConsumedResourceIDs(for: materials[ballMaterialID]!)
        return FixtureModel(prototypeID: prototype.id, lodID: lod.id,
            materialBindings: ["slot0": ballMaterialID], mapResourceIDs: consumed)
    }

    private static let planterCoverage: [(String, String, String)] = [
        ("prototype-c151c822ddda0cb1", "model-prototype-c151c822ddda0cb1-fourimage-pb-r1", "mat-planter-box-02-003-0186-fourimage-r1"),
        ("prototype-c5146611aff0a603", "model-prototype-c5146611aff0a603-fourimage-pb-r1", "mat-planter-box-02-0183-fourimage-r1"),
        ("prototype-d3b73731e03b163c", "model-prototype-d3b73731e03b163c-fourimage-pb-r1", "mat-planter-box-02-001-0184-fourimage-r1"),
        ("prototype-deb245016e5a4549", "model-prototype-deb245016e5a4549-fourimage-pb-r1", "mat-planter-box-02-004-0187-fourimage-r1"),
        ("prototype-fd4c831552400840", "model-prototype-fd4c831552400840-fourimage-pb-r1", "mat-planter-box-02-002-0185-fourimage-r1"),
    ]
    private static func planterModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        var result: [String: FixtureModel] = [:]
        for (prototypeID, modelID, materialID) in planterCoverage {
            guard let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }),
                  let lod = prototype.lods.first(where: { $0.id == "source-four-image-pb-r1" }),
                  lod.resourceID == modelID, lod.triangleCount == 10944,
                  Set(lod.profileIDs ?? []) == ["performance", "balanced"], lod.textureTier == "mobile1k",
                  lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
                  prototype.lodMaterialBindings[lod.id] == ["slot0": materialID],
                  let model = resources[modelID], model.estimatedDecodedBytes == 2_757_888,
                  model.auxiliaryUV0 == nil, model.roofFrame == nil,
                  let material = materials[materialID] else {
                throw RangeSourceFourImageError.authorityMismatch("planter5 model/slot")
            }
            result[modelID] = FixtureModel(prototypeID: prototypeID, lodID: lod.id,
                materialBindings: ["slot0": materialID], mapResourceIDs: rangeConsumedResourceIDs(for: material))
        }
        let families = Set(planterCoverage.map { $0.0 })
        guard manifest.cells.flatMap(\.instances).filter({ families.contains($0.prototypeID) }).count == 10,
              Set(result.values.flatMap(\.mapResourceIDs)).count == 4 else {
            throw RangeSourceFourImageError.authorityMismatch("planter5 scope")
        }
        return result
    }
    private static func fourImageAuthority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceFourImagePBRAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceFourImagePBR != nil || $0.shaderRecipeID == RangeSourceFourImagePBRContract.recipeID }
        guard Set(materials.map(\.id)) == Set(planterCoverage.map { $0.2 }) else {
            throw RangeSourceFourImageError.authorityMismatch("planter5 material set")
        }
        _ = try planterModels(in: manifest)
        var closures: [String: String] = [:]
        for material in materials {
            try RangeSourceFourImagePBRContract.validate(material: material, resourcesByID: resources)
            let bytes = try RangeSourceFourImagePBRCanonical.bytes(binding: material.sourceFourImagePBR,
                mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
            guard bytes.count == 6175, RangeCanonicalWire.sha256Hex(bytes) == "26edc72dd893b27ae18dba54db72808e80c0e788c7ca686a39b5e76458628f06",
                  let coverage = planterCoverage.first(where: { $0.2 == material.id }),
                  RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest) == [coverage.1] else {
                throw RangeSourceFourImageError.authorityMismatch("planter5 canonical/model")
            }
            closures[material.id] = material.sourceMaterialClosureDigest(resourcesByID: resources)
        }
        return RangeSourceFourImagePBRAuthority(revision: "planter5-r1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            sourceObservationSHA256: "d72aa4d6475d6bb6cd2c57530d4005e4f5207bcf623bf5e76e636813be4f652e",
            sourceJoinSHA256: "6498d450d6238cbbabeebc66a663815676e84ac0ce9eab609ee919f52da1006b",
            admittedManifest: manifest, materialClosureDigests: closures)
    }

    static func decodePinnedPermit(_ data: Data) throws -> Native29DiagnosticPermit {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == contractByteCount, digest == contractSHA256 else {
            throw Native29DiagnosticContextError.invalidPermit("planter5 contract bytes")
        }
        let permit = try JSONDecoder().decode(Native29DiagnosticPermit.self, from: data)
        guard permit.schema == Native29DiagnosticPermit.schema,
              permit.diagnosticOnly, permit.productionAdmission == "BLOCKED",
              permit.defaultManifestSHA256 == manifestSHA256,
              permit.physicsSHA256 == Native29RangeSourceContext.physicsSHA256,
              permit.sourceMasterSHA256 == Native29RangeSourceContext.geometrySourceSHA256,
              permit.approvedCSHA256 == Native29RangeSourceContext.cameraSourceSHA256,
              permit.pendingApprovalCount == 33,
              permit.pendingSparseRowIDs.count == 32,
              Set(permit.pendingSparseRowIDs).count == 32,
              Native29DiagnosticPermit.runtimeClosureDigest(permit.pendingSparseRowIDs) == pendingRowsSHA256,
              permit.runtimeResourceIDs.count == 965,
              Set(permit.runtimeResourceIDs).count == 965,
              permit.runtimeResourceIDs == permit.runtimeResourceIDs.sorted(),
              Native29DiagnosticPermit.runtimeClosureDigest(permit.runtimeResourceIDs) == runtimeClosureSHA256,
              permit.pointIndexBindingsBound, !permit.optionalV48Promoted, !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            throw Native29DiagnosticContextError.invalidPermit("planter5 identity/contract fields")
        }
        return permit
    }
}
#endif
