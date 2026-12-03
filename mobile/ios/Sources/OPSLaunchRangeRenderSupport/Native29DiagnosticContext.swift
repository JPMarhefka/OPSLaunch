// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit
import OPSLaunchCore

/// Presentation is an explicit ownership boundary. Normal Range is always
/// production-gated; the validation route has a separate source permit and
/// never changes production admission fields in the manifest.
public enum Native29RangePresentationMode: String, Codable, Equatable, Hashable, Sendable {
    case production
    case diagnosticValidation

    public var isDiagnosticValidation: Bool { self == .diagnosticValidation }
}

public enum Native29RangeEntryAvailability: String, Codable, Equatable, Hashable, Sendable {
    case available
    case requiresDeveloperMode
    case assetsUnavailable
    case unsupportedOS
    case validationBuildRequired

    public var canOpenDiagnostic: Bool { self == .available }

    /// Plain UI copy keeps the source and approval vocabulary out of the
    /// ordinary Range controls while still making the next action clear.
    public var statusMessage: String {
        switch self {
        case .available:
            return "Blender validation is available in this build."
        case .requiresDeveloperMode:
            return "Enable OPSLaunch Developer Mode to open Blender validation."
        case .assetsUnavailable:
            return "Validation assets are not bundled in this build."
        case .unsupportedOS:
            return "Blender validation requires iOS 26 or newer."
        case .validationBuildRequired:
            return "Blender validation requires a DEBUG validation build."
        }
    }
}

/// Main Range entry policy. Quality remains a render-profile choice. The
/// policy is deliberately descriptive in every build/state so the Blender
/// entry can stay visible and explain why it cannot open.
public struct Native29RangeEntryPolicy: Equatable, Sendable {
    public let availability: Native29RangeEntryAvailability
    public let showsDiagnosticChoice: Bool
    public let diagnosticAssetsAvailable: Bool

    public var canOpenDiagnostic: Bool { availability.canOpenDiagnostic }
    public var statusMessage: String { availability.statusMessage }

    public static func resolve(developerMode: Bool,
                               osMajorVersion: Int,
                               diagnosticAssetsAvailable: Bool,
                               // Kept as a source-compatible argument for
                               // callers from the earlier validation-only
                               // entry point. Eligibility is intentionally
                               // independent of optimization configuration:
                               // the typed permit and exact bundled package
                               // are the security boundary.
                               isDebugBuild: Bool = true) -> Self {
        let osSupported = osMajorVersion >= 26
        let availability: Native29RangeEntryAvailability
        if !osSupported {
            availability = .unsupportedOS
        } else if !diagnosticAssetsAvailable {
            availability = .assetsUnavailable
        } else if !developerMode {
            availability = .requiresDeveloperMode
        } else {
            availability = .available
        }
        return Self(availability: availability,
                    showsDiagnosticChoice: osSupported,
                    diagnosticAssetsAvailable: osSupported && diagnosticAssetsAvailable)
    }

    public init(availability: Native29RangeEntryAvailability = .assetsUnavailable,
                showsDiagnosticChoice: Bool,
                diagnosticAssetsAvailable: Bool) {
        self.availability = availability
        self.showsDiagnosticChoice = showsDiagnosticChoice
        self.diagnosticAssetsAvailable = diagnosticAssetsAvailable
    }
}

/// The presenter uses this portable decision before it allocates an
/// orientation lease or publishes a diagnostic root. Keeping the decision in
/// the render-support module makes the initial-denial and active-revocation
/// rules testable without constructing UIKit views.
public enum Native29RangePresentationReconciliation: Equatable, Sendable {
    case allow
    case resetDiagnosticIntent
    case dismissActiveDiagnostic
}

public enum Native29RangePresentationAdmission {
    public static func reconcile(
        isPresented: Bool,
        requestedMode: Native29RangePresentationMode,
        activeMode: Native29RangePresentationMode?,
        policy: Native29RangeEntryPolicy
    ) -> Native29RangePresentationReconciliation {
        // A caller-driven false binding is already a dismissal request. Let
        // the UIKit presenter finish its normal portrait/orientation gates.
        guard isPresented else { return .allow }

        if activeMode == .diagnosticValidation && !policy.canOpenDiagnostic {
            return .dismissActiveDiagnostic
        }
        if activeMode == nil && requestedMode == .diagnosticValidation && !policy.canOpenDiagnostic {
            return .resetDiagnosticIntent
        }
        return .allow
    }
}

/// State used by the UIKit presenter to reject callbacks from an old Range
/// scene after an explicit Standard/Blender replacement. The modal generation
/// belongs to orientation/dismissal; the scene generation belongs only to the
/// mounted SwiftUI Range root.
public struct Native29RangeSceneSessionGuard: Equatable, Sendable {
    public private(set) var modalGeneration: UInt64?
    public private(set) var sceneGeneration: UInt64?
    public private(set) var mode: Native29RangePresentationMode?

    public init() {
        modalGeneration = nil
        sceneGeneration = nil
        mode = nil
    }

    @discardableResult
    public mutating func begin(modalGeneration: UInt64,
                               sceneGeneration: UInt64,
                               mode: Native29RangePresentationMode) -> UInt64 {
        self.modalGeneration = modalGeneration
        self.sceneGeneration = sceneGeneration
        self.mode = mode
        return sceneGeneration
    }

    public func accepts(modalGeneration: UInt64, sceneGeneration: UInt64) -> Bool {
        self.modalGeneration == modalGeneration && self.sceneGeneration == sceneGeneration
    }

    /// Returns false for same-mode requests or stale callbacks. A successful
    /// request advances the scene generation exactly once.
    @discardableResult
    public mutating func request(mode: Native29RangePresentationMode,
                                 modalGeneration: UInt64,
                                 sceneGeneration: UInt64) -> Bool {
        guard accepts(modalGeneration: modalGeneration, sceneGeneration: sceneGeneration),
              self.mode != mode,
              let current = self.sceneGeneration else { return false }
        self.sceneGeneration = current &+ 1
        self.mode = mode
        return true
    }

    public mutating func invalidate() {
        modalGeneration = nil
        sceneGeneration = nil
        mode = nil
    }
}

public enum Native29DiagnosticContextError: Error, Equatable, Sendable {
    case missingPermit
    case invalidPermit(String)
    case identityMismatch(String)
    case pendingRowsMismatch(expected: Int, actual: Int)
    case pendingIDsMismatch
    case productionAdmissionWasNotBlocked
    case runtimeClosureMismatch(expectedCount: Int, actualCount: Int,
                                expectedDigest: String, actualDigest: String)
    case missingRuntimeResource(String)
    case unsafeRuntimePath(String)
    case runtimeResourceHashMismatch(id: String, expected: String, actual: String)
    case runtimeStreamHashMismatch(id: String, expected: String, actual: String)
}

/// The app-readable subset of the v59r2 diagnostic contract. The source
/// completion report and sidecar evidence remain external audit artifacts;
/// this value is intentionally small and cryptographically bound to them.
public struct Native29DiagnosticPermit: Codable, Equatable, Sendable {
    public static let schema = "Native29.source-completion-diagnostic-contract.v59r2"
    public static let expectedPendingApprovalCount = 33
    public static let expectedPendingRowCount = 32
    /// This digest is bound to the sealed manifest hash above and is computed
    /// over the sorted IDs selected by the production residency policy. The
    /// permit cannot choose a smaller self-declared subset: validation checks
    /// this independent pin before any runtime resource is opened.
    public static let expectedRuntimeResourceCount = 918
    public static let expectedRuntimeClosureSHA256 = "4a8351f44b75f6599150656b4ec05baf72e83c7175e032dd8c490a1ff22691bb"

    public let schema: String
    public let diagnosticOnly: Bool
    public let productionAdmission: String
    public let pendingApprovalCount: Int
    public let pendingSparseRowIDs: [String]
    public let sourceMasterSHA256: String
    public let approvedCSHA256: String
    public let defaultManifestSHA256: String
    public let physicsSHA256: String
    public let pointIndexBindingsBound: Bool
    public let optionalV48Promoted: Bool
    public let appAdmissionBypass: Bool
    /// Resource IDs in the planner's exact runtime closure. Candidate banks
    /// outside this set remain absent from the diagnostic phone package even
    /// though their descriptors are retained in the sealed manifest.
    public let runtimeResourceIDs: [String]
    /// Evidence-only sidecars are retained in the external source package but
    /// are not read by the p29points runtime. The hash/count receipt stays
    /// pinned in the staged contract for auditability.
    public let sparseAttributeEvidenceRuntimeReadRequired: Bool

    public init(schema: String = Native29DiagnosticPermit.schema,
                diagnosticOnly: Bool = true,
                productionAdmission: String = "BLOCKED",
                pendingApprovalCount: Int = Native29DiagnosticPermit.expectedPendingApprovalCount,
                pendingSparseRowIDs: [String],
                sourceMasterSHA256: String = Native29RangeSourceContext.geometrySourceSHA256,
                approvedCSHA256: String = Native29RangeSourceContext.cameraSourceSHA256,
                defaultManifestSHA256: String = Native29RangeSourceContext.visualManifestSHA256,
                physicsSHA256: String = Native29RangeSourceContext.physicsSHA256,
                pointIndexBindingsBound: Bool = true,
                optionalV48Promoted: Bool = false,
                appAdmissionBypass: Bool = false,
                runtimeResourceIDs: [String] = [],
                sparseAttributeEvidenceRuntimeReadRequired: Bool = false) {
        self.schema = schema
        self.diagnosticOnly = diagnosticOnly
        self.productionAdmission = productionAdmission
        self.pendingApprovalCount = pendingApprovalCount
        self.pendingSparseRowIDs = pendingSparseRowIDs.sorted()
        self.sourceMasterSHA256 = sourceMasterSHA256.lowercased()
        self.approvedCSHA256 = approvedCSHA256.lowercased()
        self.defaultManifestSHA256 = defaultManifestSHA256.lowercased()
        self.physicsSHA256 = physicsSHA256.lowercased()
        self.pointIndexBindingsBound = pointIndexBindingsBound
        self.optionalV48Promoted = optionalV48Promoted
        self.appAdmissionBypass = appAdmissionBypass
        self.runtimeResourceIDs = runtimeResourceIDs.sorted()
        self.sparseAttributeEvidenceRuntimeReadRequired = sparseAttributeEvidenceRuntimeReadRequired
    }

    public static func pendingSparseRowIDs(in manifest: RangeBakedAssetManifest) -> [String] {
        manifest.resources
            .compactMap { resource -> [String]? in
                guard let stream = resource.turfSpatial,
                      stream.meshOnlySparse == true else { return nil }
                return (stream.sparseLODResources ?? [])
                    .filter { !$0.isFinalRuntimeLoadable }
                    .map(\.resourceID)
            }
            .flatMap { $0 }
            .sorted()
    }

    public static func runtimeClosureDigest(_ resourceIDs: [String]) -> String {
        let canonical = resourceIDs.sorted().joined(separator: "\n") + "\n"
        return CryptoKit.SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Validates both the externally authored permit and the decoded sealed
    /// manifest. No status string can satisfy this check.
    public func validate(manifest: RangeBakedAssetManifest,
                         actualManifestSHA256: String,
                         actualPhysicsSHA256: String) throws {
        guard schema == Self.schema,
              diagnosticOnly,
              productionAdmission == "BLOCKED",
              pendingApprovalCount == Self.expectedPendingApprovalCount,
              pendingSparseRowIDs.count == Self.expectedPendingRowCount,
              sourceMasterSHA256 == Native29RangeSourceContext.geometrySourceSHA256,
              approvedCSHA256 == Native29RangeSourceContext.cameraSourceSHA256,
              defaultManifestSHA256 == Native29RangeSourceContext.visualManifestSHA256,
              physicsSHA256 == Native29RangeSourceContext.physicsSHA256,
              actualManifestSHA256.lowercased() == defaultManifestSHA256,
              actualPhysicsSHA256.lowercased() == physicsSHA256,
              pointIndexBindingsBound,
              optionalV48Promoted == false,
              appAdmissionBypass == false,
              !runtimeResourceIDs.isEmpty,
              sparseAttributeEvidenceRuntimeReadRequired == false else {
            throw Native29DiagnosticContextError.invalidPermit("identity/contract fields")
        }
        guard manifest.source.blendSHA256.caseInsensitiveCompare(sourceMasterSHA256) == .orderedSame else {
            throw Native29DiagnosticContextError.identityMismatch("source geometry")
        }
        guard manifest.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted != true else {
            throw Native29DiagnosticContextError.productionAdmissionWasNotBlocked
        }
        let actual = Self.pendingSparseRowIDs(in: manifest)
        guard actual.count == Self.expectedPendingRowCount else {
            throw Native29DiagnosticContextError.pendingRowsMismatch(expected: Self.expectedPendingRowCount,
                                                                      actual: actual.count)
        }
        guard actual == pendingSparseRowIDs else {
            throw Native29DiagnosticContextError.pendingIDsMismatch
        }
        let sortedResourceIDs = runtimeResourceIDs.sorted()
        guard runtimeResourceIDs == sortedResourceIDs,
              Set(runtimeResourceIDs).count == runtimeResourceIDs.count else {
            throw Native29DiagnosticContextError.invalidPermit("duplicate or unsorted runtime closure IDs")
        }
        let closureDigest = Self.runtimeClosureDigest(runtimeResourceIDs)
        guard runtimeResourceIDs.count == Self.expectedRuntimeResourceCount,
              closureDigest.caseInsensitiveCompare(Self.expectedRuntimeClosureSHA256) == .orderedSame else {
            throw Native29DiagnosticContextError.runtimeClosureMismatch(
                expectedCount: Self.expectedRuntimeResourceCount,
                actualCount: runtimeResourceIDs.count,
                expectedDigest: Self.expectedRuntimeClosureSHA256,
                actualDigest: closureDigest)
        }
        let manifestResourceIDs = Set(manifest.resources.map(\.id))
        guard Set(runtimeResourceIDs).isSubset(of: manifestResourceIDs) else {
            throw Native29DiagnosticContextError.invalidPermit("runtime closure resource IDs")
        }
        let selectedResources = manifest.resources.filter { runtimeResourceIDs.contains($0.id) }
        guard selectedResources.allSatisfy({ self.admits(resource: $0) }) else {
            throw Native29DiagnosticContextError.invalidPermit("runtime closure qualification")
        }
    }

    /// Only the fixed source-pending mesh rows are relaxed. Every model,
    /// dependency, stream index and payload is still checked independently by
    /// the runtime closure preflight before this method is used.
    public func admits(resource: RangeBakedResource) -> Bool {
        guard let stream = resource.turfSpatial else { return true }
        guard stream.meshOnlySparse == true,
              let rows = stream.sparseLODResources,
              !rows.isEmpty else { return stream.isFinalRuntimeLoadable }
        return rows.allSatisfy(admits(row:))
    }

    public func admits(row: RangeBakedTurfSparseLODResource) -> Bool {
        guard pendingSparseRowIDs.contains(row.resourceID) else {
            return row.isFinalRuntimeLoadable
        }
        // The diagnostic permit relaxes appearance only. Runtime loadability,
        // source mesh/attribute hashes, pose/normal evidence, and the
        // non-candidate structural contract remain mandatory for each known
        // pending row.
        return row.runtimeLoadable == true &&
            row.candidateOnly == false &&
            row.attributesComplete == true &&
            row.heightToneUV1 &&
            row.hasHashBoundSourceEvidence
    }
}

/// Immutable source/physics/permit context shared by the diagnostic model,
/// analysis and RealityKit loader. Heavy hash and JSON work is performed in a
/// detached task before the main actor publishes this value.
public struct Native29DiagnosticContext: @unchecked Sendable {
    public let source: Native29RangeSourceContext
    public let permit: Native29DiagnosticPermit
    public let runtimeResourceCount: Int
    public let runtimeResourceBytes: Int64
    /// Identity of the exact contract bytes decoded for this context.  The
    /// generic loader records this for every fixture; typed experiments apply
    /// their own expected byte pin at their boundary.
    public let diagnosticContractByteCount: Int
    public let diagnosticContractSHA256: String

    public var identity: Native29RangeContextIdentity { source.identity }

    public static func loadOffMain(rootPath: String,
                                   phaseObserver: (@Sendable (String) -> Void)? = nil) async -> Result<Self, Error> {
        let worker = Task.detached(priority: .userInitiated) {
            () -> Result<Self, Error> in
            do {
                try Task.checkCancellation()
                let result = try load(rootURL: URL(fileURLWithPath: rootPath, isDirectory: true),
                                      phaseObserver: phaseObserver)
                try Task.checkCancellation()
                return .success(result)
            } catch {
                return .failure(error)
            }
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    public static func load(rootURL: URL,
                            phaseObserver: (@Sendable (String) -> Void)? = nil) throws -> Self {
        func observed<T>(_ phase: String, _ operation: () throws -> T) rethrows -> T {
            phaseObserver?("context-\(phase)-begin")
            defer { phaseObserver?("context-\(phase)-end") }
            return try operation()
        }

        let source = try observed("source-load") {
            try Native29RangeSourceContext.load(rootURL: rootURL)
        }
        let permitURL = rootURL.appendingPathComponent("diagnostic_contract.json")
        let data: Data = try observed("permit-read") {
            guard let data = try? Data(contentsOf: permitURL, options: [.mappedIfSafe]) else {
                throw Native29DiagnosticContextError.missingPermit
            }
            return data
        }
        let permit: Native29DiagnosticPermit
        do {
            permit = try observed("permit-decode") {
                try JSONDecoder().decode(Native29DiagnosticPermit.self, from: data)
            }
        }
        catch { throw Native29DiagnosticContextError.invalidPermit(String(describing: error)) }
        try observed("permit-validate") {
            try permit.validate(manifest: source.visualManifest,
                                actualManifestSHA256: source.visualManifestSHA256,
                                actualPhysicsSHA256: source.physicsSHA256)
        }
        let (count, bytes) = try observed("runtime-closure") {
            try validateRuntimeClosure(rootURL: rootURL,
                                       manifest: source.visualManifest,
                                       resourceIDs: Set(permit.runtimeResourceIDs))
        }
        return Self(source: source,
                    permit: permit,
                    runtimeResourceCount: count,
                    runtimeResourceBytes: bytes,
                    diagnosticContractByteCount: data.count,
                    diagnosticContractSHA256: SHA256.hex(data))
    }

    internal static func validateRuntimeClosure(rootURL: URL,
                                               manifest: RangeBakedAssetManifest,
                                               resourceIDs: Set<String>) throws -> (Int, Int64) {
        var seen = Set<String>()
        var bytes: Int64 = 0
        for resource in manifest.resources where resourceIDs.contains(resource.id) {
            try Task.checkCancellation()
            let path = try safeResourceURL(rootURL: rootURL, path: resource.path)
            try verifyFile(path, id: resource.id, expected: resource.sha256)
            seen.insert(resource.path)
            bytes += (try path.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            if let stream = resource.turfSpatial {
                let streamURL = try safeResourceURL(rootURL: rootURL, path: stream.streamPath)
                try verifyFile(streamURL, id: resource.id, expected: stream.streamSHA256, stream: true)
                if seen.insert(stream.streamPath).inserted {
                    bytes += (try streamURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                }
                if let operation = resource.turfOperationFields {
                    let operationPath = operation.operationPath
                    let operationURL = try safeResourceURL(rootURL: rootURL, path: operationPath)
                    try verifyFile(operationURL, id: resource.id, expected: operation.operationSHA256, stream: true)
                    if seen.insert(operationPath).inserted {
                        bytes += (try operationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                    }
                }
            }
        }
        return (seen.count, bytes)
    }

    /// Resolves one manifest-relative runtime path while keeping the package
    /// directory as the trust boundary.  The bundle URL can have a system
    /// alias in its ancestry (for example `/var` -> `/private/var` on Apple
    /// platforms), so ancestry outside the package is canonicalized rather
    /// than treated as an app-controlled link.  Links at the package root or
    /// below it remain rejected before canonical containment is evaluated.
    static func safeResourceURL(rootURL: URL, path: String) throws -> URL {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.contains(":"),
              !normalized.split(separator: "/").contains("..") else {
            throw Native29DiagnosticContextError.unsafeRuntimePath(path)
        }
        let root = rootURL.standardizedFileURL
        let candidate = root.appendingPathComponent(normalized).standardizedFileURL
        // A symlink at the package root would replace the trust boundary.
        // Ancestor aliases above it are allowed, but every component from
        // the regular root into the candidate must remain link-free.
        guard !isSymlink(root), containsOnlySafePackageComponents(root: root, candidate: candidate) else {
            throw Native29DiagnosticContextError.unsafeRuntimePath(path)
        }
        let resolvedRoot = root.resolvingSymlinksInPath().path
        let resolvedCandidate = candidate.resolvingSymlinksInPath().path
        guard resolvedCandidate == resolvedRoot || resolvedCandidate.hasPrefix(resolvedRoot + "/") else {
            throw Native29DiagnosticContextError.unsafeRuntimePath(path)
        }
        return candidate
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private static func containsOnlySafePackageComponents(root: URL, candidate: URL) -> Bool {
        let rootPath = root.path.hasSuffix("/") ? String(root.path.dropLast()) : root.path
        let candidatePath = candidate.path
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") else {
            return false
        }
        let relative = String(candidatePath.dropFirst(rootPath.count))
            .split(separator: "/", omittingEmptySubsequences: true)
        var current = root
        for component in relative {
            current.appendPathComponent(String(component), isDirectory: true)
            if isSymlink(current) {
                return false
            }
        }
        return true
    }

    /// The complete closure validator calls this after `safeResourceURL`.
    /// Keep it internal so focused tests can exercise the same missing/hash
    /// failure boundary without cloning the 3.9 GB diagnostic package.
    static func verifyFile(_ url: URL, id: String, expected: String, stream: Bool = false) throws {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
              FileManager.default.fileExists(atPath: url.path) else {
            throw Native29DiagnosticContextError.missingRuntimeResource(id)
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let actual = SHA256.hex(data)
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            if stream {
                throw Native29DiagnosticContextError.runtimeStreamHashMismatch(id: id, expected: expected, actual: actual)
            }
            throw Native29DiagnosticContextError.runtimeResourceHashMismatch(id: id, expected: expected, actual: actual)
        }
    }
}

private enum SHA256 {
    static func hex(_ data: Data) -> String {
        SHA256Digest(data: data).hex
    }
}

private struct SHA256Digest {
    let hex: String
    init(data: Data) {
        hex = CryptoKit.SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
