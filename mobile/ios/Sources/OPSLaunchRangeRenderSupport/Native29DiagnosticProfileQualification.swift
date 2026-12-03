// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit

/// A diagnostic-only, source-identity-bound compatibility result.  This is a
/// selection overlay: it does not alter the sealed manifest, promote source
/// appearance, or make a production package admissible.
public struct Native29DiagnosticProfileQualification: Equatable, Sendable {
    public static let schema = "Native29.diagnostic-source-profile-qualification.v1"
    public static let profileIDs = ["balanced", "performance"]

    public let baseManifestSHA256: String
    public let diagnosticContractSHA256: String
    public let profileIDs: [String]
    public let qualifiedPrototypeIDs: [String]
    public let qualifiedLODIDs: [String]
    /// Per-row proof is intentionally retained instead of treating the
    /// prototype ID as an authority.  The camera composition path creates an
    /// in-memory manifest, so applying must still reject a same-ID row whose
    /// model/material/dependency bytes or owner contract changed.
    public let qualifiedProfileIDsByLOD: [String: [String]]
    public let qualifiedRowProofs: [String: String]
    public let rejectedPrototypeIDs: [String: String]
    public let structuralScopeSHA256: String
    public let proofSHA256: String

    public var identity: String {
        "\(Self.schema)|base=\(baseManifestSHA256)|contract=\(diagnosticContractSHA256)|proof=\(proofSHA256)"
    }

    private init(baseManifestSHA256: String,
                 diagnosticContractSHA256: String,
                 qualifiedPrototypeIDs: [String],
                 qualifiedLODIDs: [String],
                 qualifiedProfileIDsByLOD: [String: [String]],
                 qualifiedRowProofs: [String: String],
                 rejectedPrototypeIDs: [String: String],
                 structuralScopeSHA256: String,
                 proofSHA256: String) {
        self.baseManifestSHA256 = baseManifestSHA256.lowercased()
        self.diagnosticContractSHA256 = diagnosticContractSHA256.lowercased()
        self.profileIDs = Self.profileIDs
        self.qualifiedPrototypeIDs = qualifiedPrototypeIDs.sorted()
        self.qualifiedLODIDs = qualifiedLODIDs.sorted()
        self.qualifiedProfileIDsByLOD = qualifiedProfileIDsByLOD
        self.qualifiedRowProofs = qualifiedRowProofs
        self.rejectedPrototypeIDs = rejectedPrototypeIDs
        self.structuralScopeSHA256 = structuralScopeSHA256.lowercased()
        self.proofSHA256 = proofSHA256.lowercased()
    }

    public enum Error: Swift.Error, Equatable, Sendable {
        case invalidContext(String)
        case invalidManifest(String)
        case missingSourceFile(String)
        case sourceHashMismatch(String)
        case embeddedImageDependency(String)
    }

    /// Derives the overlay from the already authenticated diagnostic context.
    /// The permit's runtime closure is the source-file authority; every
    /// selected model/map is independently checked for identity and structural
    /// compatibility before a profile ID is added.
    public static func derive(manifest: RangeBakedAssetManifest,
                              context: Native29DiagnosticContext,
                              rootURL: URL) throws -> Self {
        try deriveImpl(manifest: manifest,
                       context: context,
                       rootURL: rootURL,
                       verifyResource: nil,
                       verifyArchive: nil)
    }

    /// Test-only verification seam. It keeps the production path bound to
    /// authenticated bytes while allowing cache-failure tests to inject one
    /// deterministic shared-resource failure without copying or mutating the
    /// sealed source package.
    static func deriveForTesting(
        manifest: RangeBakedAssetManifest,
        context: Native29DiagnosticContext,
        rootURL: URL,
        verifyResource: @escaping (RangeBakedResource, URL) throws -> Void
    ) throws -> Self {
        try deriveImpl(manifest: manifest,
                       context: context,
                       rootURL: rootURL,
                       verifyResource: verifyResource,
                       verifyArchive: { _, _ in })
    }

    private static func deriveImpl(
        manifest: RangeBakedAssetManifest,
        context: Native29DiagnosticContext,
        rootURL: URL,
        verifyResource: ((RangeBakedResource, URL) throws -> Void)?,
        verifyArchive: ((RangeBakedResource, URL) throws -> Void)?
    ) throws -> Self {
        guard context.source.visualManifestSHA256.count == 64,
              context.diagnosticContractSHA256.count == 64,
              context.permit.diagnosticOnly,
              context.permit.productionAdmission == "BLOCKED",
              context.permit.defaultManifestSHA256 == context.source.visualManifestSHA256,
              manifest == context.source.visualManifest,
              manifest.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted != true else {
            throw Error.invalidContext("diagnostic source/permit or base manifest identity")
        }
        let expectedRoot = URL(fileURLWithPath: context.source.rootPath,
                               isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        let actualRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard actualRoot == expectedRoot else {
            throw Error.invalidContext("diagnostic root identity")
        }

        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let runtimeIDs = Set(context.permit.runtimeResourceIDs)
        let compatibilityTextureIDs = Set(manifest.materials.compactMap { $0.floorField?.compatibilityTextureResourceID })
        // The same shared material textures and partition resources appear in
        // many owners. Keep verification at the derive boundary so startup
        // hashes/parses each immutable file/archive at most once while still
        // requiring every row to reference the authenticated descriptor.
        var verifiedResourceIDs = Set<String>()
        var verifiedArchiveIDs = Set<String>()
        func verifyCached(_ resource: RangeBakedResource) throws {
            guard !verifiedResourceIDs.contains(resource.id) else { return }
            // Publish a cache hit only after verification succeeds. A shared
            // bad hash/missing file must remain a failure for every owner in
            // this derive; inserting before the throwing call would let a
            // later row silently inherit an unverified resource.
            if let verifyResource {
                let url: URL
                do {
                    url = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: resource.path)
                } catch {
                    throw Error.missingSourceFile(resource.id)
                }
                try verifyResource(resource, url)
            } else {
                try verifySourceFile(resource, rootURL: rootURL)
            }
            verifiedResourceIDs.insert(resource.id)
        }
        func verifyArchiveCached(_ resource: RangeBakedResource) throws {
            try verifyCached(resource)
            guard resource.path.lowercased().hasSuffix(".usdz"),
                  !verifiedArchiveIDs.contains(resource.id) else { return }
            if let verifyArchive {
                let url: URL
                do {
                    url = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: resource.path)
                } catch {
                    throw Error.missingSourceFile(resource.id)
                }
                try verifyArchive(resource, url)
            } else {
                try rejectEmbeddedImagesIfUSDZ(resource, rootURL: rootURL)
            }
            verifiedArchiveIDs.insert(resource.id)
        }
        var qualified: [String] = []
        var qualifiedLODIDs: [String] = []
        var qualifiedProfiles: [String: [String]] = [:]
        var rowProofs: [String: String] = [:]
        var rejected: [String: String] = [:]
        var proofRows: [String] = []

        for prototype in manifest.prototypes {
            for lod in prototype.lods where lod.id == "native" &&
                lod.textureTier == "hero4k" && (lod.profileIDs?.isEmpty ?? true) {
                do {
                    guard prototype.fixedFan == nil else { throw Error.invalidManifest("fixed-fan") }
                    guard let model = resourcesByID[lod.resourceID], model.kind == .model else {
                        throw Error.invalidManifest("model-resource")
                    }
                    guard runtimeIDs.contains(model.id),
                          model.estimatedDecodedBytes > 0 else {
                        throw Error.invalidManifest("model-closure")
                    }
                    try verifyArchiveCached(model)

                    // The diagnostic permit authenticates a finite runtime
                    // closure, but it does not make arbitrary model/dependency
                    // IDs meaningful.  Walk every dependency recursively and
                    // require it to be in that authenticated closure.  Model
                    // containers are intentionally narrow: only the sealed
                    // USDZ source contract is understood here; unknown
                    // container formats fail closed rather than inheriting a
                    // profile by file extension/name.
                    guard model.path.lowercased().hasSuffix(".usdz") else {
                        throw Error.invalidManifest("unsupported-model-container")
                    }

                    let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                    // Empty material tables are a valid authored opaque mesh
                    // contract. The model bytes and ZIP closure still need
                    // proof; absence of a material table is not permission to
                    // invent one.
                    var closureIDs = Set<String>()
                    func visit(_ resourceID: String) throws {
                        guard runtimeIDs.contains(resourceID),
                              let resource = resourcesByID[resourceID] else {
                            throw Error.invalidManifest("dependency-closure:\(resourceID)")
                        }
                        guard closureIDs.insert(resourceID).inserted else { return }
                        try verifyCached(resource)
                        for dependencyID in resource.dependencies.sorted() {
                            try visit(dependencyID)
                        }
                    }
                    try visit(model.id)
                    var materialRows: [String] = []
                    func validateBindings(_ activeBindings: [String: String], label: String) throws {
                        for (slot, materialID) in activeBindings.sorted(by: { $0.key < $1.key }) {
                            guard let material = materialsByID[materialID] else {
                                throw Error.invalidManifest("material:\(materialID)")
                            }
                            // Match the runtime's actual material-consumption
                            // resolver. Authored forest handles are provenance
                            // aliases, not required conservative resources when
                            // the optional field consumer is disabled. The
                            // loader/planner both use this same policy-aware
                            // closure; walking mapResourceIDs directly would
                            // reject a valid source row because its optional
                            // packed forest field is intentionally supplied by
                            // the later runtime overlay.
                            let consumedIDs = rangeConsumedResourceIDs(
                                for: material,
                                forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy(enabled: false))
                            var textureRows: [String] = []
                            for resourceID in consumedIDs.sorted() {
                                guard let resource = resourcesByID[resourceID],
                                      runtimeIDs.contains(resource.id) else {
                                    throw Error.invalidManifest("consumed-closure:\(materialID):\(resourceID)")
                                }
                                try visit(resource.id)
                                if resource.kind == .texture {
                                    let isFloorCompatibilityTexture = compatibilityTextureIDs.contains(resource.id)
                                    guard let width = resource.width, let height = resource.height,
                                          width > 0, height > 0, width <= 2048,
                                          (isFloorCompatibilityTexture ? height >= 10 : height <= 2048),
                                          let mips = resource.mipLevels, mips > 0 else {
                                        throw Error.invalidManifest("texture-envelope:\(resourceID)")
                                    }
                                    if isFloorCompatibilityTexture {
                                        guard resource.semantic == "raw",
                                              resource.colorSpace == "scene-linear-HDR" else {
                                            throw Error.invalidManifest("compatibility-texture-contract:\(resourceID)")
                                        }
                                    }
                                    let semantic = resource.semantic?.lowercased()
                                    if semantic != "raw" {
                                        guard mips == (try RangeTextureDecodeContract.fullMipCount(width: width, height: height)) else {
                                            throw Error.invalidManifest("texture-mip-envelope:\(resourceID)")
                                        }
                                    }
                                    try RangeTextureDecodeContract.validateExplicitPolicy(resource)
                                    textureRows.append("resource:\(resource.id):\(resource.sha256.lowercased()):\(width)x\(height):mips=\(mips):\(resource.semantic ?? "unknown"):color=\(resource.colorSpace ?? "unknown")")
                                } else {
                                    textureRows.append("resource:\(resource.id):kind=\(resource.kind)")
                                }
                            }
                            let materialDigest = material.sourceMaterialClosureDigest(resourcesByID: resourcesByID)
                            materialRows.append("group=\(label):slot=\(slot):material=\(material.id):digest=\(materialDigest):maps=\(textureRows.joined(separator: ","))")
                        }
                    }
                    try validateBindings(bindings, label: "native")
                    if let children = prototype.partitionedChildren {
                        // Mixed source/caster prototypes retain explicit child
                        // contracts. They are eligible only when every child
                        // model and its resolved material closure is in the
                        // same authenticated runtime proof; the parent row is
                        // never a blanket fallback for an unproved child.
                        for (index, child) in children.enumerated() {
                            guard child.isValid else { throw Error.invalidManifest("partitioned-child-invalid:\(index)") }
                            guard let childModel = resourcesByID[child.resourceID], childModel.kind == .model else {
                                throw Error.invalidManifest("partitioned-child-model:\(index)")
                            }
                            guard runtimeIDs.contains(childModel.id), childModel.estimatedDecodedBytes > 0 else {
                                throw Error.invalidManifest("partitioned-child-closure:\(index)")
                            }
                            guard childModel.path.lowercased().hasSuffix(".usdz") else {
                                throw Error.invalidManifest("partitioned-child-container:\(index)")
                            }
                            guard let childBindings = child.resolvedMaterialBindings(parentBindings: bindings) else {
                                throw Error.invalidManifest("partitioned-child-bindings:\(index)")
                            }
                            try visit(childModel.id)
                            try verifyArchiveCached(childModel)
                            try validateBindings(childBindings, label: "child\(index)")
                        }
                    }
                    // Material contracts may reference auxiliary source maps
                    // (supplied/ramp/sparse/decode/factory fields) through
                    // mapResourceIDs or a recursively-declared dependency.
                    // Validate every consumed texture, not just the direct
                    // map keys, so an untyped nested resource cannot acquire
                    // profile compatibility through a valid parent map.
                    for resourceID in closureIDs {
                        guard let texture = resourcesByID[resourceID] else {
                            throw Error.invalidManifest("dependency-closure:\(resourceID)")
                        }
                        let isFloorCompatibilityTexture = compatibilityTextureIDs.contains(texture.id)
                        guard texture.kind != .texture ||
                            (texture.width.map { $0 > 0 && $0 <= 2048 } == true &&
                             texture.height.map { isFloorCompatibilityTexture ? $0 >= 10 : ($0 > 0 && $0 <= 2048) } == true &&
                             texture.mipLevels.map { $0 > 0 } == true) else {
                            throw Error.invalidManifest("texture-envelope:\(resourceID)")
                        }
                        if texture.kind == .texture {
                            if isFloorCompatibilityTexture {
                                guard texture.semantic == "raw",
                                      texture.colorSpace == "scene-linear-HDR" else {
                                    throw Error.invalidManifest("compatibility-texture-contract:\(resourceID)")
                                }
                            }
                            if texture.semantic?.lowercased() != "raw",
                               let width = texture.width,
                               let height = texture.height,
                               let mips = texture.mipLevels {
                                guard mips == (try RangeTextureDecodeContract.fullMipCount(width: width, height: height)) else {
                                    throw Error.invalidManifest("texture-mip-envelope:\(resourceID)")
                                }
                            } else if texture.semantic == nil {
                                throw Error.invalidManifest("texture-semantic:\(resourceID)")
                            }
                            try RangeTextureDecodeContract.validateExplicitPolicy(texture)
                        }
                    }
                    let dependencyRows = closureIDs.sorted().compactMap { id -> String? in
                        guard let resource = resourcesByID[id] else { return nil }
                        return "dep=\(id):\(resource.sha256.lowercased()):\(resource.dependencies.sorted().joined(separator: ","))"
                    }
                    guard dependencyRows.count == closureIDs.count else {
                        throw Error.invalidManifest("dependency-closure")
                    }
                    let maxTextureDimension = closureIDs.compactMap { resourcesByID[$0] }
                        .filter { $0.kind == .texture && !compatibilityTextureIDs.contains($0.id) }
                        .compactMap { max($0.width ?? 0, $0.height ?? 0) }
                        .max() ?? 0
                    let provedProfiles: [String]
                    if maxTextureDimension <= 1024 {
                        // The legacy hero4k tier is already eligible for
                        // Quality. Explicit IDs must add (not replace) that
                        // existing eligibility while proving the P/B
                        // envelopes from the actual closure.
                        provedProfiles = ["quality", "balanced", "performance"]
                    } else if maxTextureDimension <= 2048 {
                        // Balanced is the package's explicit mixed2k envelope;
                        // performance remains a 1K-only contract. Quality's
                        // legacy hero4k eligibility is retained as well.
                        provedProfiles = ["quality", "balanced"]
                    } else {
                        throw Error.invalidManifest("texture-envelope-profile")
                    }
                    let rowKey = "\(prototype.id)/\(lod.id)"
                    let rowProof = try rowFingerprint(prototype: prototype,
                                                       lod: lod,
                                                       bindings: bindings,
                                                       closureIDs: closureIDs,
                                                       resourcesByID: resourcesByID,
                                                       materialsByID: materialsByID)
                    qualified.append(prototype.id)
                    qualifiedLODIDs.append(rowKey)
                    qualifiedProfiles[rowKey] = provedProfiles
                    rowProofs[rowKey] = rowProof
                    proofRows.append("prototype=\(prototype.id)|lod=\(lod.id)|profiles=\(provedProfiles.joined(separator: ","))|proof=\(rowProof)|materials=\(materialRows.joined(separator: ";"))|\(dependencyRows.joined(separator: ";"))")
                } catch let error as Error {
                    rejected[prototype.id] = String(describing: error)
                } catch {
                    rejected[prototype.id] = String(describing: error)
                }
            }
        }
        guard !qualified.isEmpty else { throw Error.invalidManifest("no structurally eligible native rows") }
        let canonical = proofRows.sorted().joined(separator: "\n") + "\n"
        let proof = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        return Self(baseManifestSHA256: context.source.visualManifestSHA256,
                    diagnosticContractSHA256: context.diagnosticContractSHA256,
                    qualifiedPrototypeIDs: qualified,
                    qualifiedLODIDs: qualifiedLODIDs,
                    qualifiedProfileIDsByLOD: qualifiedProfiles,
                    qualifiedRowProofs: rowProofs,
                    rejectedPrototypeIDs: rejected,
                    structuralScopeSHA256: structuralScopeDigest(manifest),
                    proofSHA256: proof)
    }

    /// Applies only the validated row aliases to a derived in-memory
    /// descriptor. Geometry, source/resource IDs, material bytes, package
    /// admission, and the sealed source receipt are copied verbatim.
    public func applying(to manifest: RangeBakedAssetManifest) throws -> RangeBakedAssetManifest {
        guard Self.structuralScopeDigest(manifest) == structuralScopeSHA256 else {
            throw Error.invalidContext("diagnostic structural scope changed")
        }
        let allowed = Set(qualifiedPrototypeIDs)
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let prototypes = try manifest.prototypes.map { prototype in
            guard allowed.contains(prototype.id) else { return prototype }
            let lods = try prototype.lods.map { lod in
                guard qualifiedLODIDs.contains("\(prototype.id)/\(lod.id)"),
                      lod.id == "native", lod.textureTier == "hero4k",
                      lod.profileIDs?.isEmpty ?? true else { return lod }
                let rowKey = "\(prototype.id)/\(lod.id)"
                guard let expectedProof = qualifiedRowProofs[rowKey],
                      let bindings = Optional(prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings),
                      let actualProof = try? Self.rowFingerprint(prototype: prototype,
                                                            lod: lod,
                                                            bindings: bindings,
                                                            closureIDs: Self.closureIDs(prototype: prototype,
                                                                                   lod: lod,
                                                                                   resourcesByID: resourcesByID,
                                                                                   materialsByID: materialsByID),
                                                            resourcesByID: resourcesByID,
                                                            materialsByID: materialsByID),
                      expectedProof == actualProof else {
                    throw Error.invalidContext("qualified row proof changed:\(rowKey)")
                }
                return RangeBakedLODVariant(id: lod.id, resourceID: lod.resourceID,
                                            minProjectedPixels: lod.minProjectedPixels,
                                            maxProjectedPixels: lod.maxProjectedPixels,
                                            triangleCount: lod.triangleCount,
                                            textureTier: lod.textureTier,
                                            profileIDs: qualifiedProfileIDsByLOD[rowKey] ?? profileIDs)
            }
            return RangeBakedPrototype(id: prototype.id, category: prototype.category,
                                       lods: lods, materialBindings: prototype.materialBindings,
                                       lodMaterialBindings: prototype.lodMaterialBindings,
                                       boundsMinimum: prototype.boundsMinimum,
                                       boundsMaximum: prototype.boundsMaximum,
                                       sourceMeshbinSHA256: prototype.sourceMeshbinSHA256,
                                       fixedFan: prototype.fixedFan,
                                       partitionedChildren: prototype.partitionedChildren)
        }
        return try RangeBakedAssetManifest(
            schemaVersion: manifest.schemaVersion, sceneID: manifest.sceneID,
            source: manifest.source, nativeToOPSCalibration: manifest.nativeToOPSCalibration,
            visualCoordinateSystem: manifest.visualCoordinateSystem,
            metersPerUnit: manifest.metersPerUnit,
            axisTransformApplied: manifest.axisTransformApplied,
            resources: manifest.resources, materials: manifest.materials,
            prototypes: prototypes, cells: manifest.cells,
            globalCellIDs: manifest.globalCellIDs, profiles: manifest.profiles,
            cameraPresets: manifest.cameraPresets, anchorsOPS: manifest.anchorsOPS,
            physicsScenePath: manifest.physicsScenePath, attribution: manifest.attribution,
            lighting: manifest.lighting,
            roleScopedShadowSelection: manifest.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28).validated()
    }

    private struct StructuralScope: Codable {
        let schemaVersion: Int
        let sceneID: String
        let source: RangeBakedSourceReceipt
        let nativeToOPSCalibration: RangeNativeToOPSCalibration
        let visualCoordinateSystem: String
        let metersPerUnit: Double
        let axisTransformApplied: Bool
        let resources: [RangeBakedResource]
        let materials: [RangeBakedMaterial]
        let prototypes: [RangeBakedPrototype]
        let cells: [RangeBakedCell]
        let globalCellIDs: [String]
        let profiles: [RangeBakedQualityProfile]
        let anchorsOPS: [RangeBakedAnchor]
        let physicsScenePath: String
        let attribution: [String]
        let lighting: RangeBakedLightingContract?
        let roleScopedShadowSelection: RangeRoleScopedShadowSelection?
        let wholeCandidateReconciliationV28: RangeBakedWholeCandidateReconciliationV28?
    }

    private static func structuralScopeDigest(_ manifest: RangeBakedAssetManifest) -> String {
        let scope = StructuralScope(schemaVersion: manifest.schemaVersion,
                                    sceneID: manifest.sceneID,
                                    source: manifest.source,
                                    nativeToOPSCalibration: manifest.nativeToOPSCalibration,
                                    visualCoordinateSystem: manifest.visualCoordinateSystem,
                                    metersPerUnit: manifest.metersPerUnit,
                                    axisTransformApplied: manifest.axisTransformApplied,
                                    resources: manifest.resources,
                                    materials: manifest.materials,
                                    prototypes: manifest.prototypes,
                                    cells: manifest.cells,
                                    globalCellIDs: manifest.globalCellIDs,
                                    profiles: manifest.profiles,
                                    anchorsOPS: manifest.anchorsOPS,
                                    physicsScenePath: manifest.physicsScenePath,
                                    attribution: manifest.attribution,
                                    lighting: manifest.lighting,
                                    roleScopedShadowSelection: manifest.roleScopedShadowSelection,
                                    wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(scope) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func descriptorDigest<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    private static func closureIDs(prototype: RangeBakedPrototype,
                                   lod: RangeBakedLODVariant,
                                   resourcesByID: [String: RangeBakedResource],
                                   materialsByID: [String: RangeBakedMaterial]) -> Set<String> {
        var result = Set<String>()
        let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
        var pending = [lod.resourceID]
        for materialID in bindings.values {
            if let material = materialsByID[materialID] {
                pending.append(contentsOf: rangeConsumedResourceIDs(
                    for: material,
                    forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy(enabled: false)))
            }
        }
        if let children = prototype.partitionedChildren {
            for child in children {
                pending.append(child.resourceID)
                if let childBindings = child.resolvedMaterialBindings(parentBindings: bindings) {
                    for materialID in childBindings.values {
                        if let material = materialsByID[materialID] {
                            pending.append(contentsOf: rangeConsumedResourceIDs(
                                for: material,
                                forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy(enabled: false)))
                        }
                    }
                }
            }
        }
        while let id = pending.popLast() {
            guard result.insert(id).inserted, let resource = resourcesByID[id] else { continue }
            pending.append(contentsOf: resource.dependencies)
        }
        return result
    }

    private static func rowFingerprint(prototype: RangeBakedPrototype,
                                       lod: RangeBakedLODVariant,
                                       bindings: [String: String],
                                       closureIDs: Set<String>,
                                       resourcesByID: [String: RangeBakedResource],
                                       materialsByID: [String: RangeBakedMaterial]) throws -> String {
        let materialRows = try bindings.sorted(by: { $0.key < $1.key }).map { slot, materialID -> String in
            guard let material = materialsByID[materialID] else { throw Error.invalidManifest("material:\(materialID)") }
            return "\(slot):\(materialID):\(try descriptorDigest(material)):\(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID))"
        }
        let resourceRows = try closureIDs.sorted().map { id -> String in
            guard let resource = resourcesByID[id] else { throw Error.invalidManifest("dependency-closure:\(id)") }
            return "\(id):\(try descriptorDigest(resource))"
        }
        return SHA256.hash(data: Data((
            "prototype=\(try descriptorDigest(prototype))|lod=\(try descriptorDigest(lod))|bindings=\(materialRows.joined(separator: ";"))|resources=\(resourceRows.joined(separator: ";"))"
        ).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func verifySourceFile(_ resource: RangeBakedResource, rootURL: URL) throws {
        let url: URL
        do { url = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: resource.path) }
        catch { throw Error.missingSourceFile(resource.id) }
        do { try Native29DiagnosticContext.verifyFile(url, id: resource.id, expected: resource.sha256) }
        catch let error as Native29DiagnosticContextError {
            switch error {
            case .runtimeResourceHashMismatch: throw Error.sourceHashMismatch(resource.id)
            default: throw Error.missingSourceFile(resource.id)
            }
        } catch { throw Error.missingSourceFile(resource.id) }
    }

    private static func rejectEmbeddedImagesIfUSDZ(_ resource: RangeBakedResource, rootURL: URL) throws {
        guard resource.path.lowercased().hasSuffix(".usdz") else { return }
        let url = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: resource.path)
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            throw Error.missingSourceFile(resource.id)
        }
        guard let end = lastSignature(data, value: 0x06054b50),
              end + 22 <= data.count else {
            throw Error.embeddedImageDependency(resource.id)
        }
        let centralDirectoryOffset = Int(readUInt32(data, end + 16))
        let centralDirectorySize = Int(readUInt32(data, end + 12))
        guard centralDirectoryOffset >= 0,
              centralDirectorySize >= 0,
              centralDirectoryOffset + centralDirectorySize <= data.count else {
            throw Error.embeddedImageDependency(resource.id)
        }
        var cursor = centralDirectoryOffset
        let endCursor = centralDirectoryOffset + centralDirectorySize
        while cursor + 46 <= endCursor, readUInt32(data, cursor) == 0x02014b50 {
            let nameLength = Int(readUInt16(data, cursor + 28))
            let extraLength = Int(readUInt16(data, cursor + 30))
            let commentLength = Int(readUInt16(data, cursor + 32))
            let nameStart = cursor + 46
            guard nameStart + nameLength + extraLength + commentLength <= endCursor else {
                throw Error.embeddedImageDependency(resource.id)
            }
            let name = String(decoding: data[nameStart..<(nameStart + nameLength)], as: UTF8.self).lowercased()
            // The authenticated Native29 source models are geometry-only
            // USDZ containers with a single USDA/USDC payload.  Do not rely
            // on a short image-extension blacklist: an unknown embedded
            // payload (TIFF, DDS, HDR, or a future container) is an unproved
            // dependency and must fail closed.
            let extensionName = URL(fileURLWithPath: name).pathExtension
            guard ["usdc", "usd", "usda"].contains(extensionName) else {
                throw Error.embeddedImageDependency(resource.id)
            }
            cursor = nameStart + nameLength + extraLength + commentLength
        }
        guard cursor == endCursor else { throw Error.embeddedImageDependency(resource.id) }
    }

    private static func lastSignature(_ data: Data, value: UInt32) -> Int? {
        guard data.count >= 4 else { return nil }
        var index = data.count - 4
        while true {
            if readUInt32(data, index) == value { return index }
            if index == 0 { return nil }
            index -= 1
        }
    }

    private static func readUInt16(_ data: Data, _ index: Int) -> UInt16 {
        UInt16(data[index]) | (UInt16(data[index + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ index: Int) -> UInt32 {
        UInt32(readUInt16(data, index)) | (UInt32(readUInt16(data, index + 2)) << 16)
    }
}
