// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceFloorDiagnosticError: Error, Equatable { case missingAuthority, invalid(String) }

/// A receiver diagnostic policy, not a producer quality band or public registry.
public enum RangeSourceFloorMaterialContract {
    public static let recipeID = "sourceFloorDiagnosticV1"
    public static let contractID = "Native29SourceFloorContractV1"
    public static let lodID = "source-floor-pb-r1"
    public static let attributeContract = "native29-source-floor-corner96-stable-slots-v1"
    static func containsCohort(_ m: RangeBakedAssetManifest) -> Bool {
        m.materials.contains { $0.sourceFloor != nil || $0.shaderRecipeID == recipeID } ||
        m.resources.contains { $0.attributeContract == attributeContract || $0.path.hasPrefix("models/source-floor-r1/") || $0.path.hasPrefix("textures/source-floor-r1/") } ||
        m.prototypes.contains { $0.lods.contains { $0.id == lodID } }
    }
    public static func validate(material m: RangeBakedMaterial, resourcesByID: [String:RangeBakedResource]) throws {
        guard let b=m.sourceFloor, m.shaderRecipeID==recipeID, m.shaderContractID==contractID,
              m.mode == .pbr, m.opacityMode=="opaque", m.doubleSided==true,
              m.scalarParameters==["Alpha":1,"Metallic":0], m.textureCoordinates==nil,
              m.grassField==nil, m.floorField==nil, m.floorLive==nil, m.sourceMaterialRandomInvariant==nil,
              m.sourceCoordinateContract==nil, m.sourceImageGrade==nil, m.sourceNormalMap==nil,
              m.sourceFourImagePBR==nil, m.mulchLinearDiagnostic==nil, m.sourceBunker==nil, m.sourceRampWeight==nil else {
            throw RangeSourceFloorDiagnosticError.invalid("floor-material")
        }
        try RangeSourceFloorContract.validate(b)
        guard m.mapResourceIDs == Dictionary(uniqueKeysWithValues:b.maps.map{($0.role+"ResourceID",$0.resourceID)}) else { throw RangeSourceFloorDiagnosticError.invalid("floor-role-table") }
        for map in b.maps {
            guard let r=resourcesByID[map.resourceID], r.sha256==map.payloadSHA256, r.suppliedTextureMips==map.suppliedTextureMips else { throw RangeSourceFloorDiagnosticError.invalid("floor-map-record") }
            try RangeSuppliedTextureContract.validate(resource:r)
        }
    }
    public static func validateModel(_ r:RangeBakedResource,binding:RangeSourceFloorModelBinding) throws {
        guard let p=RangeSourceFloorProgram(rawValue:binding.sections.first?.effectiveMaterial ?? "") else { throw RangeSourceFloorDiagnosticError.invalid("floor-model-program") }
        try binding.validate(program:p)
        guard r.id==binding.resourceID, r.kind == .model, r.sha256==binding.framePayloadSHA256,
              r.format==RangeSourceFloorFrame.format, r.attributeContract==attributeContract,
              r.path=="models/source-floor-r1/\(binding.prototypeID).floorframe",
              r.triangleCount==Int(binding.cornerCount)/3, r.submissionCount==binding.sections.count,
              r.estimatedDecodedBytes==Int64(binding.cornerCount)*100+Int64(binding.cornerCount/3)*4+Int64(binding.sections.count)*16,
              r.dependencies.isEmpty, r.auxiliaryUV0==nil, r.roofFrame==nil, r.uvNames==nil,
              r.suppliedTextureMips==nil, r.sourceRampWeightMips==nil, r.textureDecode==nil else { throw RangeSourceFloorDiagnosticError.invalid("floor-model-record") }
    }
    public static func requireDomain(projectedPixels x:Double,lod:RangeBakedLODVariant,profileID:String) throws {
        guard ["performance","balanced"].contains(profileID), lod.id==lodID,
              lod.profileIDs==["performance","balanced"], lod.textureTier=="sourceFloor1k",
              x.isFinite, lod.minProjectedPixels.isFinite, lod.minProjectedPixels>0,
              let high=lod.maxProjectedPixels, high.isFinite, high>=lod.minProjectedPixels,
              x>=lod.minProjectedPixels, x<=high else { throw RangeSourceFloorDiagnosticError.invalid("floor-finite-domain") }
    }
}

public struct RangeResolvedSourceFloorVariant: Sendable {
    public let modelResource:RangeBakedResource
    public let material:RangeBakedMaterial
    public let lod:RangeBakedLODVariant
    public let cohort:RangeResolvedSourceFloorCohort
    public var materialBindings:[String:String] { Dictionary(uniqueKeysWithValues:cohort.model.sections.map{("slot\($0.sourceSlot)",material.id)}) }
    /// Detached templates bind the complete context/program/model identity,
    /// even when different models share the same material and four maps.
    public func detachedCacheIdentity(bindings:[String:String],modelResourceID:String) throws -> String {
        try requireBindings(bindings,modelResourceID:modelResourceID)
        return cohort.identity
    }
    public func requireBindings(_ bindings:[String:String],modelResourceID:String) throws {
        guard modelResourceID==modelResource.id, bindings==materialBindings else { throw RangeSourceFloorDiagnosticError.invalid("floor-complete-section-bindings") }
    }
}

public struct RangeResolvedSourceFloorFamily:Sendable {
    public let variants:[RangeResolvedSourceFloorVariant]
    public var resourceIDs:Set<String> { Set(variants.flatMap{$0.cohort.dependencyIDs}) }
    public var materialIDs:Set<String> { Set(variants.map{$0.material.id}) }
    public var models:[String:RangeSourceFloorModelBinding] { Dictionary(uniqueKeysWithValues:variants.map{($0.modelResource.id,$0.cohort.model)}) }
    public func variant(modelResourceID:String,bindings:[String:String]) throws -> RangeResolvedSourceFloorVariant {
        let hits=variants.filter{$0.modelResource.id==modelResourceID && $0.materialBindings==bindings}
        guard hits.count==1 else { throw RangeSourceFloorDiagnosticError.invalid("floor-foreign-or-incomplete-variant") };return hits[0]
    }
    public func requireSelection(instance:RangeBakedInstance,prototype:RangeBakedPrototype,lod:RangeBakedLODVariant,sample:RangeCameraSample?,forceSourceHero:Bool)throws {
        let v=try variant(modelResourceID:lod.resourceID,bindings:prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings)
        guard v.cohort.model.ownerID==instance.id, v.cohort.model.prototypeID==prototype.id,
              v.lod==lod, !forceSourceHero, let sample, RangeSourceFloorMeasuredCameraPolicy.accepts(sample) else { throw RangeSourceFloorDiagnosticError.invalid("floor-camera-owner-role") }
    }
}

/// No public initializer or Codable route; minted only by a pinned descendant.
public struct RangeSourceFloorDiagnosticAuthority:Sendable {
    let revision:String
    let admittedManifest:RangeBakedAssetManifest
    let permittedResourceIDs:Set<String>
    let family:RangeResolvedSourceFloorFamily
    internal init(revision:String,manifest:RangeBakedAssetManifest,permittedResourceIDs:Set<String>,models:[RangeSourceFloorModelBinding]) throws {
        guard !revision.isEmpty,models.count==12,Set(models.map(\.resourceID)).count==12,
              Set(models.map(\.ownerID)).count==12,Set(models.map(\.prototypeID)).count==12 else { throw RangeSourceFloorDiagnosticError.invalid("floor-model-table") }
        let byID=Dictionary(uniqueKeysWithValues:manifest.resources.map{($0.id,$0)})
        let mats=manifest.materials.filter{$0.sourceFloor != nil || $0.shaderRecipeID==RangeSourceFloorMaterialContract.recipeID}
        guard mats.count==2,Set(mats.compactMap{$0.sourceFloor?.program.rawValue}).count==2 else { throw RangeSourceFloorDiagnosticError.invalid("floor-program-count") }
        for m in mats {try RangeSourceFloorMaterialContract.validate(material:m,resourcesByID:byID)}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        var variants:[RangeResolvedSourceFloorVariant]=[]
        for model in models {
            guard let r=byID[model.resourceID],let old=byID[model.sourceResourceID],old.kind == .model,old.sha256==model.sourcePayloadSHA256,
                  let p=manifest.prototypes.first(where:{$0.id==model.prototypeID}),
                  let material=mats.first(where:{$0.sourceFloor?.program.rawValue==model.sections.first?.effectiveMaterial}) else { throw RangeSourceFloorDiagnosticError.invalid("floor-model-source-join") }
            try RangeSourceFloorMaterialContract.validateModel(r,binding:model)
            let lods=p.lods.filter{$0.resourceID==r.id}
            guard lods.count==1,let lod=lods.first,lod.id==RangeSourceFloorMaterialContract.lodID,lod.triangleCount==r.triangleCount,
                  p.lods.contains(where:{$0.resourceID==old.id}),p.partitionedChildren==nil,
                  p.lodMaterialBindings[lod.id]==Dictionary(uniqueKeysWithValues:model.sections.map{("slot\($0.sourceSlot)",material.id)}),
                  !p.materialBindings.values.contains(material.id) else { throw RangeSourceFloorDiagnosticError.invalid("floor-source-lod-slots") }
            try RangeSourceFloorMaterialContract.requireDomain(projectedPixels:lod.minProjectedPixels,lod:lod,profileID:"performance")
            let owners=manifest.cells.flatMap(\.instances).filter{$0.prototypeID==p.id}
            guard owners.count==1,owners[0].id==model.ownerID,(owners[0].lodTransformColumnMajorOverrides?.isEmpty ?? true) else {throw RangeSourceFloorDiagnosticError.invalid("floor-source-owner")}
            var w=RangeFourImageWriter();try w.string(revision);try w.bytes(encoder.encode(r));try w.bytes(encoder.encode(lod));try w.string(material.sourceMaterialClosureDigest(resourcesByID:byID))
            let binding=material.sourceFloor!
            let resources=try binding.maps.map { map -> RangeBakedResource in guard let r=byID[map.resourceID] else {throw RangeSourceFloorDiagnosticError.invalid("floor-map")};return r }
            let cohort=try RangeResolvedSourceFloorCohort(contextIdentity:RangeCanonicalWire.sha256Hex(w.data),binding:binding,model:model,resources:resources)
            variants.append(.init(modelResource:r,material:material,lod:lod,cohort:cohort))
        }
        self.revision=revision;self.admittedManifest=manifest;self.permittedResourceIDs=permittedResourceIDs;self.family = .init(variants:variants)
        guard family.resourceIDs.count==20,family.materialIDs.count==2,family.variants.reduce(0,{$0+$1.cohort.model.sections.count})==13 else {throw RangeSourceFloorDiagnosticError.invalid("floor-family-counts")}
        try requirePermittedResources(family.resourceIDs)
    }
    public func prepare(manifest:RangeBakedAssetManifest)throws->RangeResolvedSourceFloorFamily {
        guard manifest==admittedManifest else {throw RangeSourceFloorDiagnosticError.invalid("floor-authority-manifest")};return family
    }
    public func requirePermittedResources(_ ids:Set<String>)throws {
        guard ids.isSubset(of:permittedResourceIDs) else {throw RangeSourceFloorDiagnosticError.invalid("floor-excluded-resource")}
    }
}

public struct RangeSourceFloorLoadAdmission {
    private let authority:RangeSourceFloorDiagnosticAuthority?
    public let prepared:Result<RangeResolvedSourceFloorFamily?,Error>
    public init(manifest:RangeBakedAssetManifest,authority:RangeSourceFloorDiagnosticAuthority?) {
        self.authority=authority;self.prepared=Result {
            if let authority {return try authority.prepare(manifest:manifest)}
            guard !RangeSourceFloorMaterialContract.containsCohort(manifest) else {throw RangeSourceFloorDiagnosticError.missingAuthority};return nil
        }
    }
    public func requireResource(_ id:String)throws {_=try prepared.get();try authority?.requirePermittedResources([id])}
}

// Exact measured camera words and ordered cells; no label-only authority.
private enum RangeSourceFloorMeasuredCameraPolicy {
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

