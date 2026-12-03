// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation

/// The imported RealityKit shape observed for one source-default USDZ.  This
/// deliberately carries names/counts only; it never carries or manufactures a
/// replacement Material.  A mismatch is a hard rejection.
public struct Native29SourceDefaultImportedModelObservation: Equatable, Sendable {
    public let modelEntityCount: Int
    public let modelEntityPath: String
    public let modelEntityName: String
    public let materialSlotCount: Int
    public let materialSlotNames: [String]
    public let materialSlotIndex: Int

    public init(modelEntityCount: Int,
                modelEntityPath: String,
                modelEntityName: String,
                materialSlotCount: Int,
                materialSlotNames: [String],
                materialSlotIndex: Int) {
        self.modelEntityCount = modelEntityCount
        self.modelEntityPath = modelEntityPath
        self.modelEntityName = modelEntityName
        self.materialSlotCount = materialSlotCount
        self.materialSlotNames = materialSlotNames
        self.materialSlotIndex = materialSlotIndex
    }
}

/// One exact source-default proof row.  The row is intentionally verbose: the
/// source graph, native mesh, signed model, USD subset and imported slot are
/// one typed closure.  A resource/name shortcut must not be able to satisfy
/// this contract.
public struct Native29SourceDefaultDiagnosticProof: Equatable, Sendable {
    public let prototypeID: String
    public let lodID: String
    public let resourceID: String
    public let resourcePath: String
    public let resourceSHA256: String
    public let resourceTriangleCount: Int
    public let ownerID: String
    public let ownerCellID: String
    public let sourceObjectID: String
    public let sourceObjectName: String
    public let sourceCollection: String
    public let sourceMeshName: String
    public let sourceMeshbinSHA256: String
    public let sourceRoleRenderable: Bool
    public let sourceIsPhysics: Bool
    public let sourceHideRender: Bool
    public let sourceHideViewport: Bool
    public let sourceMaterialSlotCount: Int
    public let sourceMaterialNames: [String]
    public let allMaterialIndicesImplicitZero: Bool
    public let usdSubsetName: String
    public let usdMaterialPath: String
    public let expectedModelEntityCount: Int
    public let expectedModelEntityPath: String
    public let expectedModelEntityName: String
    public let expectedMaterialSlotCount: Int
    public let expectedMaterialSlotName: String
    public let expectedMaterialSlotIndex: Int
    public let dependencyReceiptSHA256: String
    public let sourceGraphSHA256: String
    public let usdProofSHA256: String
    public let sourceMasterSHA256: String

    public init(prototypeID: String,
                lodID: String,
                resourceID: String,
                resourcePath: String,
                resourceSHA256: String,
                resourceTriangleCount: Int,
                ownerID: String,
                ownerCellID: String,
                sourceObjectID: String,
                sourceObjectName: String,
                sourceCollection: String,
                sourceMeshName: String,
                sourceMeshbinSHA256: String,
                sourceRoleRenderable: Bool = true,
                sourceIsPhysics: Bool = false,
                sourceHideRender: Bool = false,
                sourceHideViewport: Bool = false,
                sourceMaterialSlotCount: Int = 0,
                sourceMaterialNames: [String] = [],
                allMaterialIndicesImplicitZero: Bool = true,
                usdSubsetName: String = "slot_0",
                usdMaterialPath: String = "/Materials/slot_0000_slot_0__0/PreviewSurface",
                expectedModelEntityCount: Int = 1,
                expectedModelEntityPath: String = "/0:Prototype",
                expectedModelEntityName: String = "Prototype",
                expectedMaterialSlotCount: Int = 1,
                expectedMaterialSlotName: String = "slot_0000_slot_0__0",
                expectedMaterialSlotIndex: Int = 0,
                dependencyReceiptSHA256: String,
                sourceGraphSHA256: String,
                usdProofSHA256: String,
                sourceMasterSHA256: String) {
        self.prototypeID = prototypeID
        self.lodID = lodID
        self.resourceID = resourceID
        self.resourcePath = resourcePath
        self.resourceSHA256 = resourceSHA256.lowercased()
        self.resourceTriangleCount = resourceTriangleCount
        self.ownerID = ownerID
        self.ownerCellID = ownerCellID
        self.sourceObjectID = sourceObjectID
        self.sourceObjectName = sourceObjectName
        self.sourceCollection = sourceCollection
        self.sourceMeshName = sourceMeshName
        self.sourceMeshbinSHA256 = sourceMeshbinSHA256.lowercased()
        self.sourceRoleRenderable = sourceRoleRenderable
        self.sourceIsPhysics = sourceIsPhysics
        self.sourceHideRender = sourceHideRender
        self.sourceHideViewport = sourceHideViewport
        self.sourceMaterialSlotCount = sourceMaterialSlotCount
        self.sourceMaterialNames = sourceMaterialNames
        self.allMaterialIndicesImplicitZero = allMaterialIndicesImplicitZero
        self.usdSubsetName = usdSubsetName
        self.usdMaterialPath = usdMaterialPath
        self.expectedModelEntityCount = expectedModelEntityCount
        self.expectedModelEntityPath = expectedModelEntityPath
        self.expectedModelEntityName = expectedModelEntityName
        self.expectedMaterialSlotCount = expectedMaterialSlotCount
        self.expectedMaterialSlotName = expectedMaterialSlotName
        self.expectedMaterialSlotIndex = expectedMaterialSlotIndex
        self.dependencyReceiptSHA256 = dependencyReceiptSHA256.lowercased()
        self.sourceGraphSHA256 = sourceGraphSHA256.lowercased()
        self.usdProofSHA256 = usdProofSHA256.lowercased()
        self.sourceMasterSHA256 = sourceMasterSHA256.lowercased()
    }

    public var isSourceDefaultEvidenceComplete: Bool {
        sourceObjectID == ownerID && !sourceObjectName.isEmpty &&
            !sourceCollection.isEmpty && !sourceMeshName.isEmpty &&
            !resourceID.isEmpty && !resourcePath.isEmpty && !ownerCellID.isEmpty &&
            sourceMaterialSlotCount == 0 && sourceMaterialNames.isEmpty &&
            allMaterialIndicesImplicitZero && sourceRoleRenderable &&
            !sourceIsPhysics && !sourceHideRender && !sourceHideViewport &&
            usdSubsetName == "slot_0" &&
            usdMaterialPath == "/Materials/slot_0000_slot_0__0/PreviewSurface" &&
            expectedModelEntityCount == 1 && !expectedModelEntityPath.isEmpty &&
            !expectedModelEntityName.isEmpty && expectedMaterialSlotCount == 1 &&
            expectedMaterialSlotIndex == 0 && !expectedMaterialSlotName.isEmpty &&
            dependencyReceiptSHA256 == Native29SourceDefaultDiagnosticAuthority.dependencyReceiptSHA256 &&
            sourceGraphSHA256 == Native29SourceDefaultDiagnosticAuthority.sourceGraphSHA256 &&
            usdProofSHA256 == Native29SourceDefaultDiagnosticAuthority.usdProofSHA256 &&
            sourceMasterSHA256 == Native29SourceDefaultDiagnosticAuthority.sourceMasterSHA256 &&
            [resourceSHA256, sourceMeshbinSHA256, dependencyReceiptSHA256,
             sourceGraphSHA256, usdProofSHA256, sourceMasterSHA256]
                .allSatisfy(Self.isSHA256)
    }

    fileprivate static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }
}

public enum Native29SourceDefaultDiagnosticError: Error, Equatable, Sendable {
    case invalidContext(String)
    case invalidManifest(String)
    case missingProof(String)
}

/// Immutable audit input for the six source-default rows.  This is evidence,
/// not runtime authority: it intentionally exposes only proof records and has
/// no preservation decision API.  A caller must pass the records through
/// `Native29SourceDefaultDiagnosticAuthority.prepare(...)` first.
public struct Native29SourceDefaultDiagnosticEvidence: Equatable, Sendable {
    public let proofs: [Native29SourceDefaultDiagnosticProof]
    public static let pinned = Self(proofs: Native29SourceDefaultDiagnosticAuthority.makePinnedProofs())

    fileprivate init(proofs: [Native29SourceDefaultDiagnosticProof]) {
        self.proofs = proofs
    }
}

/// Completes the material-binding signature used by the app's model-template
/// cache. Empty bindings are the only shape admitted by the source-default
/// diagnostic authority, so their signature must carry the prepared authority
/// identity outside the per-binding map. The app calls this exact helper and
/// the focused tests exercise the same production boundary.
public enum Native29SourceDefaultDiagnosticSignatureFence {
    public static func apply(baseSignature: String,
                             bindingsAreEmpty: Bool,
                             preparedAuthorityIdentity: String?) -> String {
        #if DEBUG
        guard bindingsAreEmpty else { return baseSignature }
        return "\(baseSignature):sourceDefaultAuthority=\(preparedAuthorityIdentity ?? "unprepared")"
        #else
        return baseSignature
        #endif
    }
}

/// Shared generation/identity state for the DEBUG source-default cache.  The
/// loader uses this exact helper when installing and retiring authority, and
/// tests use it to prove a published variant cannot survive retirement.
public struct Native29SourceDefaultDiagnosticLifecycle: Equatable, Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var currentAuthorityIdentity: String?

    public init() {}

    @discardableResult
    public mutating func install(_ authority: Native29SourceDefaultDiagnosticAuthority?) -> UInt64 {
        generation &+= 1
        currentAuthorityIdentity = authority?.identity
        return generation
    }

    @discardableResult
    public mutating func retire() -> UInt64 {
        install(nil)
    }

    public func permitsVariant(generation: UInt64, authorityIdentity: String) -> Bool {
        self.generation == generation && currentAuthorityIdentity == authorityIdentity
    }
}

/// DEBUG-only source-default preservation authority.  It is constructed from
/// the live, already validated Native29 diagnostic context and then checks the
/// signed manifest against this six-row, independently pinned proof cohort.
/// No release loader can carry this type and no empty generic binding is
/// admitted by this authority.
public struct Native29SourceDefaultDiagnosticAuthority: Equatable, Sendable {
    public static let schema = "Native29.source-default-diagnostic.v1"
    public static let dependencyReceiptSHA256 = "5074def281ccd0104aa39859301f9b74a48057f3dfd0788033674dc09b449a32"
    public static let sourceGraphSHA256 = "739097d61fb8a03a5c0c76aa118d5b5d18dfe2142277795c6a57e3d4197b1532"
    public static let usdProofSHA256 = "7618a77e5fc1b5aef6963cc896d88128dc4c39adbb82dbc2653f0540a74991a5"
    public static let sourceMasterSHA256 = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"

    public let proofs: [Native29SourceDefaultDiagnosticProof]
    public let identity: String

    private let contextIdentity: String

    private init(proofs: [Native29SourceDefaultDiagnosticProof], contextIdentity: String) {
        self.proofs = proofs
        self.contextIdentity = contextIdentity
        let proofIdentity = proofs.map { proof in
            [proof.prototypeID, proof.resourceID, proof.resourceSHA256,
             proof.sourceMeshbinSHA256].joined(separator: ":")
        }.joined(separator: "|")
        self.identity = [Self.schema, Self.dependencyReceiptSHA256,
                         Self.sourceGraphSHA256, Self.usdProofSHA256,
                         Self.sourceMasterSHA256, contextIdentity, proofIdentity]
            .joined(separator: "|")
    }

    /// Installs the authority only after the existing Native29 permit has
    /// authenticated the current visual/physics/source context.  The
    /// canonical manifest remains immutable; this only validates its rows.
    public static func prepare(manifest: RangeBakedAssetManifest,
                               source: Native29RangeSourceContext,
                               permit: Native29DiagnosticPermit) throws -> Self {
        guard source.visualManifestSHA256.caseInsensitiveCompare(Native29RangeSourceContext.visualManifestSHA256) == .orderedSame,
              source.physicsSHA256.caseInsensitiveCompare(Native29RangeSourceContext.physicsSHA256) == .orderedSame,
              source.identity.geometrySourceSHA256.caseInsensitiveCompare(Self.sourceMasterSHA256) == .orderedSame,
              manifest.source.blendSHA256.caseInsensitiveCompare(Self.sourceMasterSHA256) == .orderedSame else {
            throw Native29SourceDefaultDiagnosticError.invalidContext("visual-physics-source-pins")
        }
        try permit.validate(manifest: manifest,
                            actualManifestSHA256: source.visualManifestSHA256,
                            actualPhysicsSHA256: source.physicsSHA256)
        let authority = Self(proofs: Native29SourceDefaultDiagnosticEvidence.pinned.proofs,
                             contextIdentity: source.identity.composite)
        try authority.validate(manifest: manifest)
        return authority
    }

    /// The only preservation decision used by the app loader.  All inputs
    /// are explicit so generic empty bindings, release mode, an invalid permit,
    /// unknown resource IDs and imported-shape drift fail closed.
    public func shouldPreserve(proof: Native29SourceDefaultDiagnosticProof,
                               resourceID: String,
                               prototypeID: String,
                               lodID: String,
                               bindings: [String: String],
                               imported: Native29SourceDefaultImportedModelObservation) -> Bool {
        guard contextIdentity != "",
              bindings.isEmpty,
              proofs.contains(proof),
              proof.isSourceDefaultEvidenceComplete,
              proof.resourceID == resourceID,
              proof.prototypeID == prototypeID,
              proof.lodID == lodID,
              imported.modelEntityCount == proof.expectedModelEntityCount,
              imported.modelEntityPath == proof.expectedModelEntityPath,
              imported.modelEntityName == proof.expectedModelEntityName,
              imported.materialSlotCount == proof.expectedMaterialSlotCount,
              imported.materialSlotNames == [proof.expectedMaterialSlotName],
              imported.materialSlotIndex == proof.expectedMaterialSlotIndex else {
            return false
        }
        return true
    }

    private func validate(manifest: RangeBakedAssetManifest) throws {
        guard proofs.count == 6, Set(proofs.map(\.prototypeID)).count == proofs.count else {
            throw Native29SourceDefaultDiagnosticError.invalidManifest("proof-cohort")
        }
        let protectedResourceIDs = Set(proofs.map(\.resourceID))
        guard !manifest.cells.contains(where: { cell in
            cell.staticResourceIDs.contains(where: protectedResourceIDs.contains)
        }) else {
            throw Native29SourceDefaultDiagnosticError.invalidManifest("protected-static-reference")
        }
        var protectedReferences: [(prototypeID: String, lodID: String, resourceID: String)] = []
        for prototype in manifest.prototypes {
            for lod in prototype.lods where protectedResourceIDs.contains(lod.resourceID) {
                protectedReferences.append((prototype.id, lod.id, lod.resourceID))
            }
            for child in prototype.partitionedChildren ?? [] where protectedResourceIDs.contains(child.resourceID) {
                throw Native29SourceDefaultDiagnosticError.invalidManifest("protected-partition-reference:\(prototype.id):\(child.resourceID)")
            }
        }
        guard protectedReferences.count == proofs.count,
              proofs.allSatisfy({ proof in
                  protectedReferences.filter {
                      $0.prototypeID == proof.prototypeID &&
                      $0.lodID == proof.lodID &&
                      $0.resourceID == proof.resourceID
                  }.count == 1
              }),
              protectedReferences.allSatisfy({ reference in
                  proofs.contains {
                      $0.prototypeID == reference.prototypeID &&
                      $0.lodID == reference.lodID &&
                      $0.resourceID == reference.resourceID
                  }
              }) else {
            throw Native29SourceDefaultDiagnosticError.invalidManifest("protected-resource-reference-closure")
        }
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        for proof in proofs {
            guard proof.isSourceDefaultEvidenceComplete,
                  let prototype = manifest.prototypes.first(where: { $0.id == proof.prototypeID }),
                  manifest.prototypes.filter({ $0.id == proof.prototypeID }).count == 1,
                  prototype.materialBindings.isEmpty,
                  prototype.lodMaterialBindings == [proof.lodID: [:]],
                  prototype.lods.count == 1,
                  let lod = prototype.lods.first,
                  lod.id == proof.lodID,
                  lod.resourceID == proof.resourceID,
                  lod.triangleCount == proof.resourceTriangleCount,
                  let resource = resourcesByID[proof.resourceID],
                  resource.kind == .model,
                  resource.path == proof.resourcePath,
                  resource.sha256.caseInsensitiveCompare(proof.resourceSHA256) == .orderedSame,
                  resource.triangleCount == proof.resourceTriangleCount,
                  resource.dependencies.isEmpty,
                  resource.submissionCount == 1 else {
                throw Native29SourceDefaultDiagnosticError.invalidManifest("proof-row:\(proof.prototypeID)")
            }

            let ownerRows = manifest.cells.flatMap { cell in
                cell.instances.filter { $0.id == proof.ownerID && $0.prototypeID == proof.prototypeID }
                    .map { (cellID: cell.id, instance: $0) }
            }
            guard ownerRows.count == 1,
                  let owner = ownerRows.first,
                  owner.cellID == proof.ownerCellID,
                  owner.instance.lodID == proof.lodID,
                  owner.instance.visibilityCellIDs?.contains(proof.ownerCellID) == true else {
                throw Native29SourceDefaultDiagnosticError.invalidManifest("owner-row:\(proof.prototypeID)")
            }
        }
    }

    fileprivate static func makePinnedProofs() -> [Native29SourceDefaultDiagnosticProof] {
        let rows: [(String, String, String, String, Int, String, String, String, String, String, Int, String)] = [
            ("prototype-1fbbb28e9653c901", "obj-zsolnayfountain-beziercurve-001-4918", "ZsolnayFountain_BezierCurve.001", "BezierCurve.001", 864, "7b33768c6a39deec001f10a84a28ab968d6894f6213c5efe9ed43d456215ed97", "model-prototype-1fbbb28e9653c901", "models/usdz/non_gn/prototype-1fbbb28e9653c901.usdz", "77f917ae378ac38d81de2279bed0e3799a6b1593cbc06f2f47014d05b9517c42", "cell-x001-z001", 864, "ARCHITECTURE"),
            ("prototype-43244f2bb2812171", "obj-zsolnayfountain-beziercurve-002-4919", "ZsolnayFountain_BezierCurve.002", "BezierCurve.002", 576, "07403cdaf4ef5d434caff6ac2a237419efb9d3687e0191235dfd30d32a9b4101", "model-prototype-43244f2bb2812171", "models/usdz/non_gn/prototype-43244f2bb2812171.usdz", "ee9ca43f1825e5abb87de1d113c92b5dbd6909162a558469b28f98cb975c4a13", "cell-x001-z001", 576, "ARCHITECTURE"),
            ("prototype-471d83db012fe82a", "obj-zsolnayfountain-beziercurve-003-4920", "ZsolnayFountain_BezierCurve.003", "BezierCurve.003", 576, "5088db76754b4e4942af7eaf03e8693689b9494b621b09873f6e37487dcb60b2", "model-prototype-471d83db012fe82a", "models/usdz/non_gn/prototype-471d83db012fe82a.usdz", "5b5fe90a5a927ef00064fc404b06e4400cd472251f831162f0f171363033fbfa", "cell-x001-z001", 576, "ARCHITECTURE"),
            ("prototype-6a10e7a27d9728c5", "obj-zsolnayfountain-beziercurve-004-4921", "ZsolnayFountain_BezierCurve.004", "BezierCurve.004", 576, "b5fd5d327655c0efa144f0b403f73abe02cf8a1cd2c7ed122ed591450744e004", "model-prototype-6a10e7a27d9728c5", "models/usdz/non_gn/prototype-6a10e7a27d9728c5.usdz", "7a9a6d2f9a54f0ed1ba4817bf7a5258e837e5190559b6188dfdae8592180bd42", "cell-x001-z001", 576, "ARCHITECTURE"),
            ("prototype-6e049127a4919a18", "obj-zsolnayfountain-beziercurve-4917", "ZsolnayFountain_BezierCurve", "BezierCurve", 33088, "2b928b455ea71cb0c3224bd7c36e9bd573c83242cb5399b328b7ebe0af318f00", "model-prototype-6e049127a4919a18", "models/usdz/non_gn/prototype-6e049127a4919a18.usdz", "ada567c00f06c6faed212fc2de47566692fb7b2f1e4cafd1aac28bd629c2b26e", "cell-x001-z001", 33088, "ARCHITECTURE"),
            ("prototype-c00b28a21c8e218b", "obj-pass19-bededgeandplantermask-2248", "Pass19_BedEdgeAndPlanterMask", "Pass19_BedEdgeAndPlanterMask.Mesh", 9235, "91649dc429b28c2ca9a4f9a26aa0e1339fda5bd8283355245ec4fcf20772200d", "model-prototype-c00b28a21c8e218b", "models/usdz/non_gn/prototype-c00b28a21c8e218b.usdz", "d1df37a0052cb033a657e68e97735e2a2e55b23a68e3ad82fc1e8ab1dc32fab1", "cell-x-001-z001", 9235, "PASS19_CLUBHOUSE_LANDSCAPE")
        ]
        return rows.map { row in
            Native29SourceDefaultDiagnosticProof(
                prototypeID: row.0,
                lodID: "native",
                resourceID: row.6,
                resourcePath: row.7,
                resourceSHA256: row.8,
                resourceTriangleCount: row.10,
                ownerID: row.1,
                ownerCellID: row.9,
                sourceObjectID: row.1,
                sourceObjectName: row.2,
                sourceCollection: row.11,
                sourceMeshName: row.3,
                sourceMeshbinSHA256: row.5,
                dependencyReceiptSHA256: Self.dependencyReceiptSHA256,
                sourceGraphSHA256: Self.sourceGraphSHA256,
                usdProofSHA256: Self.usdProofSHA256,
                sourceMasterSHA256: Self.sourceMasterSHA256)
        }
    }
}
#endif
