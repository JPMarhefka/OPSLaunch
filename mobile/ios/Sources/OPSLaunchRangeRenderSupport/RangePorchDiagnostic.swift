import Foundation

public enum RangePorchDiagnosticError: Error, Equatable {
    case missingAuthority
    case invalid(String)
}

/// Receiver-only policy for the exact Porch derivative. This is not a new
/// producer material ABI or a general PBR/texture admission rule.
public enum RangePorchDiagnosticContract {
    public static let performanceLOD = "porch-srgb16-performance-r1"
    public static let balancedLOD = "porch-srgb16-balanced-r1"
    public static func isSelectedLOD(_ id: String) -> Bool { id == performanceLOD || id == balancedLOD }
    static func isSelectedResource(_ r: RangeBakedResource) -> Bool {
        r.path.hasPrefix("models/porchtimber/r2/") || r.path.hasPrefix("textures/porchtimber/r2/")
    }
    static func containsCohort(_ m: RangeBakedAssetManifest) -> Bool {
        m.resources.contains(where: isSelectedResource) || m.prototypes.contains { $0.lods.contains { isSelectedLOD($0.id) } }
    }
    public static func requireDomain(projectedPixels x: Double, lod: RangeBakedLODVariant, profileID: String) throws {
        let expected = profileID == "performance" ? performanceLOD : profileID == "balanced" ? balancedLOD : ""
        guard !expected.isEmpty, lod.id == expected, lod.profileIDs == [profileID],
              lod.textureTier == (profileID == "performance" ? "sourceBaseColor512" : "sourceBaseColor1k"),
              x.isFinite, lod.minProjectedPixels.isFinite, let upper=lod.maxProjectedPixels, upper.isFinite,
              x >= lod.minProjectedPixels, x <= upper else { throw RangePorchDiagnosticError.invalid("porch-finite-profile-domain") }
    }
    /// The app uses this exact selector before removing detached cached
    /// templates. A model retirement affects its aliases; a map retirement
    /// affects only signatures actually dependent on that logical map.
    public static func retiredVariantSignatures(resourceID: String, modelResourceID: String,
                                                dependenciesBySignature: [String:Set<String>]) -> Set<String> {
        Set(dependenciesBySignature.compactMap { signature, dependencies in
            resourceID == modelResourceID || dependencies.contains(resourceID) ? signature : nil
        })
    }
    public static func requireSlots(_ observed: [RangePorchSlotObservation], expected: RangePorchSlotObservation) throws {
        guard !expected.path.isEmpty, !expected.materialName.isEmpty, expected.localIndex == 0,
              observed == [expected] else { throw RangePorchDiagnosticError.invalid("porch-imported-slot") }
    }
}

public struct RangePorchSlotObservation: Equatable, Sendable {
    public let path, materialName: String
    public let localIndex: Int
    public init(path: String, materialName: String, localIndex: Int) {
        self.path=path; self.materialName=materialName; self.localIndex=localIndex
    }
}

/// In-memory constructor inputs, not Codable, wire identity or an authority.
/// The resolved variant can only be produced by the compiled exact context.
public struct RangePorchNativeMaterialInputs: Equatable, Sendable {
    public let baseColorResourceID: String
    public let baseColorTint: [Float]
    public let roughness, metallic: Float
}

public struct RangeResolvedPorchVariant: Equatable, Sendable {
    public let prototypeID, profileID: String
    public let ownerIDs: Set<String>
    public let model, texture: RangeBakedResource
    public let material: RangeBakedMaterial
    public let lod: RangeBakedLODVariant
    public let slot: RangePorchSlotObservation
    public let preparationIdentity: String
    public var requiredResourceIDs: Set<String> { [model.id, texture.id] }
    public var materialBindings: [String:String] { ["slot0":material.id] }
    public func requireBindings(_ bindings: [String:String], modelResourceID: String) throws {
        guard bindings == materialBindings, modelResourceID == model.id else { throw RangePorchDiagnosticError.invalid("porch-variant-binding") }
    }
    public func requireLeases(_ ids: Set<String>) throws {
        guard requiredResourceIDs.isSubset(of:ids) else { throw RangePorchDiagnosticError.invalid("porch-missing-live-lease") }
    }
    /// Shared preconstruction guard. This does not replace context, observed
    /// slot, generation or publication checks in the owning loader.
    public func nativeMaterialInputs(leasedResourceIDs: Set<String>, availableTextureIDs: Set<String>) throws -> RangePorchNativeMaterialInputs {
        try requireLeases(leasedResourceIDs)
        guard availableTextureIDs.contains(texture.id) else { throw RangePorchDiagnosticError.invalid("porch-native-texture-missing") }
        let r = material
        guard r.mode == .pbr, r.opacityMode == "opaque", r.doubleSided != true,
              r.mapResourceIDs == ["baseColorResourceID": texture.id], r.textureCoordinates == nil,
              r.shaderRecipeID == nil, r.shaderContractID == nil,
              r.grassField == nil, r.floorField == nil, r.floorLive == nil,
              r.sourceImageGrade == nil, r.sourceNormalMap == nil, r.sourceFourImagePBR == nil,
              r.mulchLinearDiagnostic == nil, r.sourceBunker == nil, r.sourceRampWeight == nil,
              model.auxiliaryUV0 == nil, model.roofFrame == nil,
              r.scalarParameters["Roughness"] == 0.6100000143051147,
              r.scalarParameters["Metallic"] == 0, r.scalarParameters["Alpha"] == 1,
              ["roughness", "metallic", "opacity", "emissionR", "emissionG", "emissionB", "Emission.r", "Emission.g", "Emission.b"].allSatisfy({ r.scalarParameters[$0] == nil }) else {
            throw RangePorchDiagnosticError.invalid("porch-native-pbr-inputs")
        }
        // A linked BaseColor owns its color; source socket defaults are not a
        // second tint. Unlinked Normal catalog zeros do not assign a normal.
        return RangePorchNativeMaterialInputs(baseColorResourceID: texture.id, baseColorTint: [1, 1, 1, 1],
            roughness: Float(r.scalarParameters["Roughness"]!), metallic: Float(r.scalarParameters["Metallic"]!))
    }
}

// Receiver diagnostic policy: only the two literal measured samples, not all
// poses carrying their labels. Source INPUTS.json SHA256
// 2c0c10b1cd424c3eef6db6edf749ab1ffaae7d276cd7a50a33f555587853190f.
// Camera words/cells remain exact. The shared deterministic source-light repair
// yields only sun0; canonical actual-builder capture SHA256
// d89a9a84e51d60430d518700b3016ee700f3b7c5c86d1e24c9f0281cce4be3c4.
// Historical incidental nil captures are not an alternate admitted light.
// This is not producer LOD or all-camera authority.
private enum RangePorchMeasuredCameraPolicy {
    static func accepts(_ s: RangeCameraSample) -> Bool {
        let expectedWords: [UInt64], expectedCellCount: Int, expectedCellsSHA256: String
        switch s.contextAuthority {
        case .staticTee:
            expectedWords = [0x0000000000000000, 0x0000000000000000, 0x3ffb333340000000, 0x40319999a0000000, 0x0000000000000000, 0x3fe19999a0000000, 0xc04b800000000000, 0x0000000000000000, 0x3ff0000000000000, 0x0000000000000000, 0x4036e52b5ca27b89, 0x4001649dee2b4db1, 0x3fa999999999999a, 0x409f400000000000, 0x4092d80000000000]
            expectedCellCount = 1
            expectedCellsSHA256 = "66ef15277de6280256d48140efc3ac7695f048f26e10d65364157a98873ed6ef"
        case .overhead:
            expectedWords = [0x0000000000000000, 0x0000000000000000, 0x407a148b171c71c9, 0xc065ad9168000000, 0x0000000000000000, 0x0000000000000000, 0xc065ad9168000000, 0xbff0000000000000, 0x0000000000000000, 0x0000000000000000, 0x4043e15ec08aec1e, 0x4001649dee2b4db1, 0x3fa999999999999a, 0x409f400000000000, 0x4092d80000000000]
            expectedCellCount = 9933
            expectedCellsSHA256 = "b3fc769d4a53efdfd25a8a4bb74459730f1bff9c98fb0a7714d612b173b814f5"
        default: return false
        }
        let values = [s.timeSeconds, s.positionRealityKit.x, s.positionRealityKit.y, s.positionRealityKit.z,
                      s.lookAtRealityKit.x, s.lookAtRealityKit.y, s.lookAtRealityKit.z,
                      s.upRealityKit.x, s.upRealityKit.y, s.upRealityKit.z,
                      s.verticalFOVDegrees, s.aspect, s.nearMeters, s.farMeters, s.viewportHeightPixels]
        guard values.map(\.bitPattern) == expectedWords, s.lightBucketID == "sun0",
              s.cellIDs.count == expectedCellCount else { return false }
        var cells = Data()
        for id in s.cellIDs {
            let bytes = Data(id.utf8)
            var length = UInt64(bytes.count).littleEndian
            withUnsafeBytes(of: &length) { cells.append(contentsOf: $0) }
            cells.append(bytes)
        }
        return RangeCanonicalWire.sha256Hex(cells) == expectedCellsSHA256
    }
}

public struct RangeResolvedPorchCohort: Equatable, Sendable {
    public let variants: [RangeResolvedPorchVariant]
    public var materialIDs: Set<String> { Set(variants.map { $0.material.id }) }
    public var resourceIDs: Set<String> { Set(variants.flatMap(\.requiredResourceIDs)) }
    public func variant(modelResourceID: String, bindings: [String:String]) throws -> RangeResolvedPorchVariant {
        let matches=variants.filter { $0.model.id==modelResourceID && $0.materialBindings==bindings }
        guard matches.count==1 else { throw RangePorchDiagnosticError.invalid("porch-incomplete-or-foreign-variant") }
        return matches[0]
    }
    public func requireSelection(instance: RangeBakedInstance, prototype: RangeBakedPrototype, lod: RangeBakedLODVariant,
                                 sample: RangeCameraSample?, forceSourceHero: Bool) throws {
        let v=try variant(modelResourceID:lod.resourceID,bindings:prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings)
        guard v.prototypeID==prototype.id, v.ownerIDs.contains(instance.id), lod==v.lod,
              !forceSourceHero, let s=sample, RangePorchMeasuredCameraPolicy.accepts(s) else {
            throw RangePorchDiagnosticError.invalid("porch-unqualified-camera-owner-or-role")
        }
    }
}

/// Minted only inside an exact compiled context. Whole-manifest comparison is
/// performed once at preparation, not per material or frame. Producer flags
/// and caller slot tables cannot manufacture this capability.
public struct RangePorchDiagnosticAuthority: Sendable {
    let revision: String
    let admittedManifest: RangeBakedAssetManifest
    let permittedResourceIDs: Set<String>
    let cohort: RangeResolvedPorchCohort
    internal init(revision: String, manifest: RangeBakedAssetManifest, permittedResourceIDs: Set<String>, variants: [RangeResolvedPorchVariant]) {
        self.revision=revision;self.admittedManifest=manifest;self.permittedResourceIDs=permittedResourceIDs
        self.cohort=RangeResolvedPorchCohort(variants:variants)
    }
    public func prepare(manifest: RangeBakedAssetManifest) throws -> RangeResolvedPorchCohort {
        guard manifest==admittedManifest, !revision.isEmpty, cohort.variants.count==6,
              cohort.materialIDs.count==6, cohort.resourceIDs.count==9,
              Set(cohort.variants.map(\.prototypeID)).count==3 else { throw RangePorchDiagnosticError.invalid("porch-authority-manifest") }
        try requirePermittedResources(cohort.resourceIDs)
        return cohort
    }
    public func requirePermittedResources(_ ids: Set<String>) throws {
        guard ids.isSubset(of:permittedResourceIDs) else { throw RangePorchDiagnosticError.invalid("porch-excluded-resource") }
    }
}

/// The ordinary app initializer uses this same admission result before I/O.
/// A supplied authority is checked even if a caller strips every Porch row.
public struct RangePorchLoadAdmission {
    private let authority: RangePorchDiagnosticAuthority?
    public let prepared: Result<RangeResolvedPorchCohort?,Error>
    public init(manifest: RangeBakedAssetManifest, authority: RangePorchDiagnosticAuthority?) {
        self.authority=authority
        self.prepared=Result {
            if let authority { return try authority.prepare(manifest:manifest) }
            guard !RangePorchDiagnosticContract.containsCohort(manifest) else { throw RangePorchDiagnosticError.missingAuthority }
            return nil
        }
    }
    public func requireResource(_ id: String) throws {
        _ = try prepared.get(); try authority?.requirePermittedResources([id])
    }
}

/// Synchronous PBR construction has no Program await. Its asynchronous model
/// and map loads still must not publish after their owning epoch is retired.
public struct RangePorchLoadGeneration {
    public struct Ticket: Equatable, Sendable {
        public let resourceID: String
        public let generation: UInt64
    }
    private var epochs: [String:UInt64] = [:]
    public init() {}
    public func ticket(for resourceID: String) -> Ticket { .init(resourceID:resourceID,generation:epochs[resourceID,default:0]) }
    public mutating func retire(_ resourceID: String) { epochs[resourceID,default:0] &+= 1 }
    public func requireCurrent(_ ticket: Ticket) throws {
        try Task.checkCancellation()
        guard ticket == self.ticket(for:ticket.resourceID) else { throw CancellationError() }
    }
    public func identity(_ ids: Set<String>) -> String {
        ids.sorted().map { "\($0):\(epochs[$0,default:0])" }.joined(separator:"|")
    }
}
