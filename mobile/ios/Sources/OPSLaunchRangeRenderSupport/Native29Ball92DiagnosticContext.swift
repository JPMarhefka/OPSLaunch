// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// A single reviewed proposal revision, never a registry selected by a file.
/// This context is not wired into ordinary Range or a phone launch route.
/// The original Native29DiagnosticPermit validator retains its sealed pair.
public struct Native29Ball92DiagnosticContext: @unchecked Sendable {
    public static let manifestSHA256 = "2dac3df0d8e4ff8303f0290ebeafc0e0a11dbc8a547dd0a8fa2a0bec6bbcadd2"
    public static let contractSHA256 = "5570929c1a0a13a1c76a756068946de2fec3d136768a2dbeabba93fe474badfa"
    public static let contractByteCount = 60_879
    public static let runtimeClosureSHA256 = "634f54814243e06858d29ba20e8698511768176bcd6d210c4631934a199713d3"
    public static let pendingRowsSHA256 = "e395eaba41dc9c004ebdfbeb43f8f39ff8cc3d8adcb9c613eae9addc68109edc"
    public static let producerClosureSHA256 = "41c36da5ce4144b7abe6e6bdc837fb70e92f5ef97eff8253c3e1b7ff7943ea67"
    public static let producerPairDocumentSHA256 = "b73fec6634602ea43e207623fb6ec83588aeba4b63aad225d6bd26d52409ca01"
    public static let pairIdentitySHA256 = "2dfa11208a48d3b855de9713239049386a5acf4d9d5041bf897b424651220c12"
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
        self.staticFixtureModels = try Self.fixtureModels(in: source.visualManifest)
        self.ballFixtureModel = try Self.ballFixture(in: source.visualManifest)
        self.sourceNormalMapAuthority = try Self.normalAuthority(for: source.visualManifest, representation: "raw")
        self.sourceImageGradeAuthority = try Self.authority(for: source.visualManifest, representation: "raw")
        self.cameraComposedAssets = try RangeNativeCameraComposition.applying(native: source.sceneManifest, to: source.visualManifest).validated()
        self.cameraComposedAuthority = try Self.authority(for: cameraComposedAssets, representation: "native-camera-composed")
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
            throw Native29DiagnosticContextError.invalidPermit("ball92 runtime qualification")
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
        return RangeSourceImageGradeAuthority(revision: "ball92-r1|" + representation,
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
        return RangeSourceNormalMapAuthority(revision: "ball92-r1|" + representation,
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

    static func decodePinnedPermit(_ data: Data) throws -> Native29DiagnosticPermit {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == contractByteCount, digest == contractSHA256 else {
            throw Native29DiagnosticContextError.invalidPermit("ball92 contract bytes")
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
              permit.runtimeResourceIDs.count == 956,
              Set(permit.runtimeResourceIDs).count == 956,
              permit.runtimeResourceIDs == permit.runtimeResourceIDs.sorted(),
              Native29DiagnosticPermit.runtimeClosureDigest(permit.runtimeResourceIDs) == runtimeClosureSHA256,
              permit.pointIndexBindingsBound, !permit.optionalV48Promoted, !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            throw Native29DiagnosticContextError.invalidPermit("ball92 identity/contract fields")
        }
        return permit
    }
}
#endif
