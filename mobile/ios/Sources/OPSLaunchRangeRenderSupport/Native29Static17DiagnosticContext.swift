// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// A single reviewed proposal revision, never a registry selected by a file.
/// This context is not wired into ordinary Range or a phone launch route.
/// The original Native29DiagnosticPermit validator retains its sealed pair.
public struct Native29Static17DiagnosticContext: @unchecked Sendable {
    public static let manifestSHA256 = "d509567db9eee609c9e786b9293c3ebed5986d1ad286a075124911d0bf55616e"
    public static let contractSHA256 = "acb6c1498d08f9192642181fa9a483f57adda765fa08ba29e2c9bb3120b571b2"
    public static let contractByteCount = 60_785
    public static let runtimeClosureSHA256 = "2f379600bbdd41c98dfe61c6934c08f641fdfb0355391c797124cfca80888e29"
    public static let pendingRowsSHA256 = "e395eaba41dc9c004ebdfbeb43f8f39ff8cc3d8adcb9c613eae9addc68109edc"
    public static let producerClosureSHA256 = "a485d2cceb998bd34dad4e2daabc1896ae0e9f808b5b58518f7602e9016d00a6"
    public static let producerPairDocumentSHA256 = "bba22fe334d4d2f9bc40029ce5bb5d7f3d955e37f762e10018b9728a851ab6b3"
    public static let pairIdentitySHA256 = "bb20e0fedaf5f1db14f0f153525ebc6e6397c26e1027985a577a10eed19ab094"
    // These exact canonical bindings were independently resolved against the
    // original source nodes/owner joins. JSON cannot add a revision here.
    private static let canonicalBindings = [
        "mat-wood-baystand-0139-source-image-grade-r1": "5793742f7ad013817911ce2b78b9a2b5433fe6c6775830d1b478082e0148fd4e",
        "mat-pass22-opening-trim-0078-source-image-grade-r1": "bfca93e0098129be127b431aafbc3b92e6bf207f15960c577ab27b9aa58ddc84",
        "mat-pass22-opening-timber-0077-source-image-grade-r1": "df772fb1a9b11a898cddb1c38a8e72d26fa28df836409272a3c20e560e19fa79"
    ]
    /// Constructed only after all exact pair/source/closure checks. This
    /// fixture plan is not a general-purpose material admission capability.
    public struct FixtureModel: Equatable, Sendable {
        public let prototypeID: String
        public let lodID: String
        public let materialBindings: [String: String]
        public let mapResourceIDs: Set<String>
    }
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
        self.sourceImageGradeAuthority = try Self.authority(for: source.visualManifest, representation: "raw")
        self.cameraComposedAssets = try RangeNativeCameraComposition.applying(native: source.sceneManifest, to: source.visualManifest).validated()
        self.cameraComposedAuthority = try Self.authority(for: cameraComposedAssets, representation: "native-camera-composed")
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
            throw Native29DiagnosticContextError.invalidPermit("static17 runtime qualification")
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
        return RangeSourceImageGradeAuthority(revision: "static17-r1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            admittedManifest: manifest, materialClosureDigests: closure)
    }

    static func decodePinnedPermit(_ data: Data) throws -> Native29DiagnosticPermit {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == contractByteCount, digest == contractSHA256 else {
            throw Native29DiagnosticContextError.invalidPermit("static17 contract bytes")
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
              permit.runtimeResourceIDs.count == 954,
              Set(permit.runtimeResourceIDs).count == 954,
              permit.runtimeResourceIDs == permit.runtimeResourceIDs.sorted(),
              Native29DiagnosticPermit.runtimeClosureDigest(permit.runtimeResourceIDs) == runtimeClosureSHA256,
              permit.pointIndexBindingsBound, !permit.optionalV48Promoted, !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            throw Native29DiagnosticContextError.invalidPermit("static17 identity/contract fields")
        }
        return permit
    }
}
#endif
