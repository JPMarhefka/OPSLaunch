// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// A single reviewed proposal revision, never a registry selected by a file.
/// This context is not wired into ordinary Range or a phone launch route.
/// The original Native29DiagnosticPermit validator retains its sealed pair.
public struct Native29SourceImageGrade31DiagnosticContext: @unchecked Sendable {
    public static let manifestSHA256 = "f8f45e4d307252b2f6eb1f9ca42a55c5184791d85d06e8f2f9fc86a3bf1d04b1"
    public static let contractSHA256 = "d594f64c9c2926fea80ea7716e4a9deac0c278945b7305125c1f684eee7f82d2"
    public static let contractByteCount = 58_762
    public static let runtimeClosureSHA256 = "bba17ca3ec0d35f62cc397b6af2bbc5aab8e4c738c59da503938f989d72d1399"
    public static let pendingRowsSHA256 = "e395eaba41dc9c004ebdfbeb43f8f39ff8cc3d8adcb9c613eae9addc68109edc"
    public static let producerClosureSHA256 = "95bcaf4e350968161a7ac9303022b44492b1c27b9f3c9989ccd43fc8aeb6491f"
    public static let producerPairDocumentSHA256 = "82442bb0b4235d50afa74b2ef741ec6c8f38696d129e38bd99fee3d7f09884fa"
    public static let pairIdentitySHA256 = "8f40323516b5606088e57a1058b5353c099ce5217359a0037d728c244d7f81c0"
    // These exact canonical bindings were independently resolved against the
    // original source nodes/owner joins. JSON cannot add a revision here.
    private static let canonicalBindings = [
        "mat-wood-baystand-0139-source-image-grade-r1": "5793742f7ad013817911ce2b78b9a2b5433fe6c6775830d1b478082e0148fd4e",
        "mat-pass22-opening-trim-0078-source-image-grade-r1": "bfca93e0098129be127b431aafbc3b92e6bf207f15960c577ab27b9aa58ddc84",
        "mat-pass22-opening-timber-0077-source-image-grade-r1": "df772fb1a9b11a898cddb1c38a8e72d26fa28df836409272a3c20e560e19fa79"
    ]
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
        for (path, size, digest) in [("source_image_grade_closure.json", 15_018, producerClosureSHA256),
                                      ("source_image_grade_pair.json", 20_504, producerPairDocumentSHA256)] {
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
            throw Native29DiagnosticContextError.invalidPermit("grade31 runtime qualification")
        }
        let (count, bytes) = try Native29DiagnosticContext.validateRuntimeClosure(
            rootURL: rootURL, manifest: manifest, resourceIDs: ids)
        try Task.checkCancellation()
        return try Self(source: source, permit: permit, runtimeResourceCount: count, runtimeResourceBytes: bytes)
    }

    private static func authority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceImageGradeAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceImageGrade != nil }
        guard Set(materials.map(\.id)) == Set(canonicalBindings.keys) else {
            throw RangeSourceImageGradeError.authorityMismatch("grade31-material-set")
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
        return RangeSourceImageGradeAuthority(revision: "grade31-r1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            admittedManifest: manifest, materialClosureDigests: closure)
    }

    static func decodePinnedPermit(_ data: Data) throws -> Native29DiagnosticPermit {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == contractByteCount, digest == contractSHA256 else {
            throw Native29DiagnosticContextError.invalidPermit("grade31 contract bytes")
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
              permit.runtimeResourceIDs.count == 920,
              Set(permit.runtimeResourceIDs).count == 920,
              permit.runtimeResourceIDs == permit.runtimeResourceIDs.sorted(),
              Native29DiagnosticPermit.runtimeClosureDigest(permit.runtimeResourceIDs) == runtimeClosureSHA256,
              permit.pointIndexBindingsBound, !permit.optionalV48Promoted, !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            throw Native29DiagnosticContextError.invalidPermit("grade31 identity/contract fields")
        }
        return permit
    }
}
#endif
