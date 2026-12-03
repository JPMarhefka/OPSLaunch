// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// A single reviewed proposal revision, never a registry selected by a file.
/// This context is not wired into ordinary Range or a phone launch route.
/// The original Native29DiagnosticPermit validator retains its sealed pair.
public struct Native29Combined71DiagnosticContext: @unchecked Sendable {
    public static let manifestSHA256 = "68b4758594eb7e7152813b5bf3d48a6914a5cbba55fa08b8317506dbd0b5d5cc"
    public static let contractSHA256 = "98d0c4f8a54cfac9f427abaf264b71812cd6b032fe3c02e5dd6116f84cb574d7"
    public static let contractByteCount = 58_638
    public static let runtimeClosureSHA256 = "4a8351f44b75f6599150656b4ec05baf72e83c7175e032dd8c490a1ff22691bb"
    public static let pendingRowsSHA256 = "e395eaba41dc9c004ebdfbeb43f8f39ff8cc3d8adcb9c613eae9addc68109edc"
    public let source: Native29RangeSourceContext
    public let permit: Native29DiagnosticPermit
    public let runtimeResourceCount: Int
    public let runtimeResourceBytes: Int64
    public let diagnosticContractSHA256: String

    private init(source: Native29RangeSourceContext, permit: Native29DiagnosticPermit,
                 runtimeResourceCount: Int, runtimeResourceBytes: Int64) {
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
            throw Native29DiagnosticContextError.invalidPermit("combined71 runtime qualification")
        }
        let (count, bytes) = try Native29DiagnosticContext.validateRuntimeClosure(
            rootURL: rootURL, manifest: manifest, resourceIDs: ids)
        try Task.checkCancellation()
        return Self(source: source, permit: permit, runtimeResourceCount: count, runtimeResourceBytes: bytes)
    }

    static func decodePinnedPermit(_ data: Data) throws -> Native29DiagnosticPermit {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == contractByteCount, digest == contractSHA256 else {
            throw Native29DiagnosticContextError.invalidPermit("combined71 contract bytes")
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
              permit.runtimeResourceIDs.count == 918,
              Set(permit.runtimeResourceIDs).count == 918,
              permit.runtimeResourceIDs == permit.runtimeResourceIDs.sorted(),
              Native29DiagnosticPermit.runtimeClosureDigest(permit.runtimeResourceIDs) == runtimeClosureSHA256,
              permit.pointIndexBindingsBound, !permit.optionalV48Promoted, !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            throw Native29DiagnosticContextError.invalidPermit("combined71 identity/contract fields")
        }
        return permit
    }
}
#endif
