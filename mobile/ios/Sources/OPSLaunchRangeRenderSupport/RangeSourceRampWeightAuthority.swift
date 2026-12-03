import Foundation

/// An observed local material entry. Paths are exact hierarchy paths, never
/// traversal ordinals or a source-global slot inferred from local index zero.
public struct RangeRampSlotObservation: Equatable, Sendable {
    public let path, materialName: String
    public let localIndex: Int
    public init(path:String, materialName:String, localIndex:Int) {
        self.path=path;self.materialName=materialName;self.localIndex=localIndex
    }
}
public struct RangeRampSlotExpectation: Equatable, Sendable {
    public let observation: RangeRampSlotObservation
    public let sourceSlot: UInt32
    public let materialID: String
    public init(observation:RangeRampSlotObservation,sourceSlot:UInt32,materialID:String) {
        self.observation=observation;self.sourceSlot=sourceSlot;self.materialID=materialID
    }
}
public enum RangeSourceRampWeightSlotContract {
    public static func match(_ observed:[RangeRampSlotObservation], expected:[RangeRampSlotExpectation]) throws -> [String] {
        guard observed.count==3, expected.count==3, Set(expected.map(\.sourceSlot)) == [0,1,2],
              Set(expected.map(\.materialID)).count==3,
              expected.allSatisfy({ !$0.materialID.isEmpty && !$0.observation.path.isEmpty && !$0.observation.materialName.isEmpty && $0.observation.localIndex>=0 }) else {
            throw RangeSourceRampWeightError.invalid("ramp-slot-cohort")
        }
        var used=Set<Int>(), result:[String]=[]
        for row in observed {
            let hits=expected.indices.filter{expected[$0].observation==row}
            guard hits.count==1, used.insert(hits[0]).inserted else { throw RangeSourceRampWeightError.invalid("ramp-slot-unknown-or-duplicate") }
            result.append(expected[hits[0]].materialID)
        }
        return result
    }
}

public struct RangeResolvedSourceRampWeightCohort: Equatable, Sendable {
    /// Ordered by sourceSlot, not an importer traversal order.
    public let materials:[RangeBakedMaterial]
    public let resources:[RangeBakedResource]
    public let model:RangeBakedResource
    public let slotExpectations:[RangeRampSlotExpectation]
    public let variantIdentity, preparationIdentity:String
    fileprivate init(materials:[RangeBakedMaterial],resources:[RangeBakedResource],model:RangeBakedResource,
                     slotExpectations:[RangeRampSlotExpectation],variantIdentity:String,preparationIdentity:String) {
        self.materials=materials;self.resources=resources;self.model=model;self.slotExpectations=slotExpectations
        self.variantIdentity=variantIdentity;self.preparationIdentity=preparationIdentity
    }
    public var materialIDs:Set<String>{Set(materials.map(\.id))}
    public var mapResourceIDs:Set<String>{Set(resources.map(\.id))}
    public var requiredResourceIDs:Set<String>{mapResourceIDs.union([model.id])}
    public func requireNativeSlotMapping() throws {
        // An exact CPU descendant is useful before the importer is observed.
        // Empty expectations never authorize Program creation or publication.
        _ = try RangeSourceRampWeightSlotContract.match(slotExpectations.map(\.observation),expected:slotExpectations)
    }
    public func requireBindings(_ bindings:[String:String],modelResourceID:String) throws {
        let expected=Dictionary(uniqueKeysWithValues:materials.map{("slot\($0.sourceRampWeight!.sourceSlot)",$0.id)})
        guard modelResourceID==model.id,bindings==expected else {
            throw RangeSourceRampWeightError.invalid("ramp-incomplete-or-foreign-slot-bindings")
        }
    }
    public func requireLeases(_ leased:Set<String>) throws {
        guard requiredResourceIDs.isSubset(of:leased) else { throw RangeSourceRampWeightError.invalid("ramp-missing-live-lease") }
    }
}

/// No public initializer. Only a later compiled, exact child context may mint
/// this authority. Tests may use an explicitly SYNTHETIC manifest; public
/// decoding/validation still rejects the recipe without the exact capability.
public struct RangeSourceRampWeightAuthority: Sendable {
    let revision, manifestSHA256, physicsSHA256, contractSHA256, closureSHA256:String
    let admittedManifest:RangeBakedAssetManifest
    let materialClosureDigests:[String:String]
    let selectedLOD:RangeBakedLODVariant
    let slotExpectations:[RangeRampSlotExpectation]
    let permittedResourceIDs:Set<String>
    internal init(revision:String,manifestSHA256:String,physicsSHA256:String,contractSHA256:String,closureSHA256:String,
                  admittedManifest:RangeBakedAssetManifest,materialClosureDigests:[String:String],selectedLOD:RangeBakedLODVariant,
                  slotExpectations:[RangeRampSlotExpectation],permittedResourceIDs:Set<String>?=nil) {
        self.revision=revision;self.manifestSHA256=manifestSHA256;self.physicsSHA256=physicsSHA256;self.contractSHA256=contractSHA256;self.closureSHA256=closureSHA256
        self.admittedManifest=admittedManifest;self.materialClosureDigests=materialClosureDigests;self.selectedLOD=selectedLOD;self.slotExpectations=slotExpectations
        self.permittedResourceIDs=permittedResourceIDs ?? Set(admittedManifest.resources.map(\.id))
    }
    public func requirePermittedResources(_ ids:Set<String>) throws {
        guard ids.isSubset(of:permittedResourceIDs) else { throw RangeSourceRampWeightError.invalid("ramp-context-excluded-resource") }
    }

    public func prepare(manifest:RangeBakedAssetManifest) throws -> RangeResolvedSourceRampWeightCohort {
        func require(_ b:Bool,_ why:String)throws { if !b { throw RangeSourceRampWeightError.invalid(why) } }
        try require(manifest==admittedManifest,"ramp-authority-manifest")
        try require(!revision.isEmpty && [manifestSHA256,physicsSHA256,contractSHA256,closureSHA256].allSatisfy(RangeSourceRampWeightContract.hash),"ramp-context-pins")
        try require(Set(manifest.resources.map(\.id)).count==manifest.resources.count && Set(manifest.materials.map(\.id)).count==manifest.materials.count && Set(manifest.prototypes.map(\.id)).count==manifest.prototypes.count,"ramp-duplicate-id")
        let byID=Dictionary(uniqueKeysWithValues:manifest.resources.map{($0.id,$0)})
        let materials=manifest.materials.filter{$0.sourceRampWeight != nil || $0.shaderRecipeID==RangeSourceRampWeightMaterialContract.recipeID}.sorted{($0.sourceRampWeight?.sourceSlot ?? .max)<($1.sourceRampWeight?.sourceSlot ?? .max)}
        try RangeSourceRampWeightMaterialContract.validateCohort(materials:materials,resourcesByID:byID)
        try require(Set(materials.map(\.id))==Set(materialClosureDigests.keys),"ramp-authority-materials")
        for m in materials { try require(m.sourceMaterialClosureDigest(resourcesByID:byID)==materialClosureDigests[m.id],"ramp-authority-closure") }
        let coverage=materials[0].sourceRampWeight!.models
        let first=coverage[0]
        guard let model=byID[first.modelID],let old=byID[first.sourceModelID],let prototype=manifest.prototypes.first(where:{$0.id==first.prototypeID}) else { throw RangeSourceRampWeightError.invalid("ramp-model-missing") }
        try require(model.kind == .model && old.kind == .model && model.sha256==first.carrierSHA256 && old.sha256==first.sourceCarrierSHA256 &&
            model.triangleCount==28_728 && model.estimatedDecodedBytes>=7_239_456 && model.submissionCount==3 && model.dependencies.isEmpty && model.sourceRampWeightMips==nil,"ramp-carrier-contract")
        let lods=prototype.lods.filter{$0.resourceID==model.id}
        try require(lods==[selectedLOD] && selectedLOD.triangleCount==model.triangleCount && selectedLOD.textureTier=="sourceScalar2k" &&
            selectedLOD.profileIDs?.count==2 && Set(selectedLOD.profileIDs ?? [])==["performance","balanced"] &&
            selectedLOD.minProjectedPixels.isFinite && selectedLOD.minProjectedPixels>=0 && selectedLOD.maxProjectedPixels?.isFinite==true &&
            selectedLOD.maxProjectedPixels!>=selectedLOD.minProjectedPixels,"ramp-bounded-pb-domain")
        let bindings=Dictionary(uniqueKeysWithValues:coverage.map{("slot\($0.slot)",$0.materialID)})
        try require(prototype.lodMaterialBindings[selectedLOD.id]==bindings && prototype.lods.contains{$0.resourceID==old.id} &&
            !prototype.materialBindings.values.contains(where:Set(materials.map(\.id)).contains) && prototype.partitionedChildren==nil,"ramp-profile-slots")
        let owners=manifest.cells.flatMap(\.instances).filter{$0.prototypeID==prototype.id}
        try require(owners.count==1 && owners[0].id==first.ownerID && (owners[0].lodTransformColumnMajorOverrides?.isEmpty ?? true),"ramp-owner-coverage")
        for row in coverage {
            try require(manifest.materials.contains{$0.id==row.sourceMaterialID} &&
                RangeSourceImageGradeResolver.modelCoverage(materialID:row.materialID,manifest:manifest)==[model.id],"ramp-old-material-and-model-coverage")
        }
        // Empty means imported correspondence is not yet observed. CPU
        // qualification does not invent a path/index mapping. Native binding
        // and publication still require the complete three-entry matcher.
        if !slotExpectations.isEmpty { _ = try RangeSourceRampWeightSlotContract.match(slotExpectations.map(\.observation),expected:slotExpectations) }
        try requirePermittedResources(Set(materials.compactMap{$0.sourceRampWeight?.weightResourceID}).union([model.id]))
        try require(slotExpectations.allSatisfy{ e in coverage.contains{$0.slot==e.sourceSlot && $0.materialID==e.materialID} },"ramp-slot-authority")
        var w=RangeFourImageWriter();try w.string("Native29SourceRampWeightPreparedCohortV1")
        // Full model record includes physical identity, path, costs, dependency
        // and slot policy. Sorted JSON is internal identity, not producer wire.
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        try w.bytes(encoder.encode(model));try w.bytes(encoder.encode(selectedLOD))
        for m in materials { try w.string(m.sourceMaterialClosureDigest(resourcesByID:byID)) }
        for e in slotExpectations.sorted(by:{$0.sourceSlot<$1.sourceSlot}) {
            try w.string(e.observation.path);try w.string(e.observation.materialName);w.uint(UInt32(e.observation.localIndex));w.uint(e.sourceSlot);try w.string(e.materialID)
        }
        let variant=RangeCanonicalWire.sha256Hex(w.data)
        return .init(materials:materials,resources:materials.map{byID[$0.sourceRampWeight!.weightResourceID]!},model:model,slotExpectations:slotExpectations,
            variantIdentity:variant,preparationIdentity:[revision,manifestSHA256,physicsSHA256,contractSHA256,closureSHA256,variant].joined(separator:":"))
    }
}

/// Immutable read admission used by the app loader's ordinary initializer.
/// Preparation failure is retained and checked before any resource file I/O;
/// a legacy manifest with no supplied authority keeps its existing nil path.
public struct RangeSourceRampWeightLoadAdmission {
    private let authority: RangeSourceRampWeightAuthority?
    public let prepared: Result<RangeResolvedSourceRampWeightCohort?, Error>
    public init(manifest: RangeBakedAssetManifest, authority: RangeSourceRampWeightAuthority?) {
        self.authority = authority
        self.prepared = Result {
            if let authority { return try authority.prepare(manifest: manifest) }
            guard !manifest.materials.contains(where: {
                $0.sourceRampWeight != nil || $0.shaderRecipeID == RangeSourceRampWeightMaterialContract.recipeID
            }) else { throw RangeSourceRampWeightError.missingAuthority }
            return nil
        }
    }
    public func requireResource(_ resourceID: String) throws {
        _ = try prepared.get()
        try authority?.requirePermittedResources([resourceID])
    }
}
