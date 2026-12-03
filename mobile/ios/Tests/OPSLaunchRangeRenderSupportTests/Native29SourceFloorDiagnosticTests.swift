#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29SourceFloorDiagnosticTests: XCTestCase {
    private func input(_ key:String)throws->URL {
        guard let path=ProcessInfo.processInfo.environment[key] else { throw XCTSkip("external Porch fixture missing: \(key)") }
        return URL(fileURLWithPath:path)
    }
    private func object<T:Encodable>(_ value:T)throws->Any { try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) }
    private func copy(_ m:RangeBakedAssetManifest,resources:[RangeBakedResource]?=nil,materials:[RangeBakedMaterial]?=nil,prototypes:[RangeBakedPrototype]?=nil,cells:[RangeBakedCell]?=nil,isolated:Bool=false)->RangeBakedAssetManifest {
        .init(schemaVersion:m.schemaVersion,sceneID:m.sceneID,source:m.source,nativeToOPSCalibration:m.nativeToOPSCalibration,visualCoordinateSystem:m.visualCoordinateSystem,metersPerUnit:m.metersPerUnit,axisTransformApplied:m.axisTransformApplied,resources:resources ?? m.resources,materials:materials ?? m.materials,prototypes:prototypes ?? m.prototypes,cells:cells ?? m.cells,globalCellIDs:isolated ? (cells ?? []).filter(\.isGlobal).map(\.id):m.globalCellIDs,profiles:m.profiles,cameraPresets:isolated ? []:m.cameraPresets,anchorsOPS:m.anchorsOPS,physicsScenePath:m.physicsScenePath,attribution:m.attribution,lighting:isolated ? nil:m.lighting,roleScopedShadowSelection:isolated ? nil:m.roleScopedShadowSelection,wholeCandidateReconciliationV28:m.wholeCandidateReconciliationV28)
    }
    func testExactContractPathAndSidecarBoundaries() throws {
        let root=try input("NATIVE29_SOURCE_FLOOR_PACKAGE"), data=try Data(contentsOf:root.appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29SourceFloorDiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29PorchDiagnosticContext.decodePinnedPermit(data))
        var bad=data;bad[0]^=1;XCTAssertThrowsError(try Native29SourceFloorDiagnosticContext.decodePinnedPermit(bad))
        XCTAssertThrowsError(try Native29SourceFloorDiagnosticContext.load(rootURL:URL(string:"fixture:/invalid")!))
        let scratch=try Native29TestScratch.makeDirectory(prefix:"porch-boundary")
        let link=scratch.appendingPathComponent("link");try FileManager.default.createSymbolicLink(at:link,withDestinationURL:root)
        XCTAssertThrowsError(try Native29SourceFloorDiagnosticContext.load(rootURL:link))
        try data.write(to:scratch.appendingPathComponent("diagnostic_contract.json"))
        let path="source_floor_models.json";var side=try Data(contentsOf:root.appendingPathComponent(path));side[0]^=1
        try side.write(to:scratch.appendingPathComponent(path))
        XCTAssertThrowsError(try Native29SourceFloorDiagnosticContext.load(rootURL:scratch)) { XCTAssertEqual($0 as? Native29DiagnosticContextError,.identityMismatch(path)) }
    }
    func testPinnedModelTableAuthenticatesTheActualDecodeBuffer() throws {
        let root=try input("NATIVE29_SOURCE_FLOOR_PACKAGE")
        let path=root.appendingPathComponent("source_floor_models.json")
        let first=try Data(contentsOf:path)
        XCTAssertEqual(try Native29SourceFloorDiagnosticContext.decodePinnedFloorModels(first).count,12)
        // A syntactically valid, same-length second buffer must not inherit the
        // first read's successful pin check, even though the schema decodes it.
        var replacement=first
        let needle=Data("model-source-floor-".utf8),range=try XCTUnwrap(replacement.range(of:needle))
        replacement[range.lowerBound]=UInt8(ascii:"n")
        XCTAssertNoThrow(try JSONDecoder().decode([RangeSourceFloorModelBinding].self,from:replacement))
        XCTAssertThrowsError(try Native29SourceFloorDiagnosticContext.decodePinnedFloorModels(replacement)) {
            XCTAssertEqual($0 as? Native29DiagnosticContextError,.identityMismatch("source_floor_models.json"))
        }
        XCTAssertThrowsError(try Native29SourceFloorDiagnosticContext.decodePinnedFloorModels(first.dropLast()))
    }
    func testCancelledContextStopsBeforePayloads() async throws {
        let root=try input("NATIVE29_SOURCE_FLOOR_PACKAGE")
        let task=Task { withUnsafeCurrentTask { $0?.cancel() };return try Native29SourceFloorDiagnosticContext.load(rootURL:root) }
        do { _=try await task.value;XCTFail("cancelled context") } catch { XCTAssertTrue(error is CancellationError) }
    }
    private func planner(_ c:Native29SourceFloorDiagnosticContext,composed:Bool=true)throws->RangeResidencyPlanner {
        try .init(assets:composed ? c.cameraComposedAssets:c.source.visualManifest,
            sourceImageGradeAuthority:composed ? c.cameraComposedAuthority:c.sourceImageGradeAuthority,
            sourceNormalMapAuthority:composed ? c.cameraComposedNormalAuthority:c.sourceNormalMapAuthority,
            sourceFourImagePBRAuthority:composed ? c.cameraComposedFourImageAuthority:c.sourceFourImagePBRAuthority,
            mulchLinearDiagnosticAuthority:composed ? c.cameraComposedMulchAuthority:c.mulchLinearDiagnosticAuthority,
            sourceBunkerAuthority:composed ? c.cameraComposedBunkerAuthority:c.sourceBunkerAuthority,
            sourceRampWeightAuthority:composed ? c.cameraComposedRampAuthority:c.sourceRampWeightAuthority,
            porchAuthority:composed ? c.cameraComposedPorchAuthority:c.porchAuthority,
            sourceFloorAuthority:composed ? c.cameraComposedFloorAuthority:c.sourceFloorAuthority)
    }
    private func planner(_ c:Native29PorchDiagnosticContext)throws->RangeResidencyPlanner {
        try .init(assets:c.cameraComposedAssets,sourceImageGradeAuthority:c.cameraComposedAuthority,sourceNormalMapAuthority:c.cameraComposedNormalAuthority,sourceFourImagePBRAuthority:c.cameraComposedFourImageAuthority,mulchLinearDiagnosticAuthority:c.cameraComposedMulchAuthority,sourceBunkerAuthority:c.cameraComposedBunkerAuthority,sourceRampWeightAuthority:c.cameraComposedRampAuthority,porchAuthority:c.cameraComposedPorchAuthority)
    }
    @MainActor private final class Files:RangeAssetLoading {
        let root:URL,resources:[String:RangeBakedResource],admission:RangeSourceFloorLoadAdmission
        var bytes:[String:Data]=[:],withheld:String?,attempted:[String]=[]
        var generations=RangePorchLoadGeneration()
        var delayed:String?,continuation:CheckedContinuation<Void,Never>?
        init(root:URL,manifest:RangeBakedAssetManifest,authority:RangeSourceFloorDiagnosticAuthority) {
            self.root=root;resources=Dictionary(uniqueKeysWithValues:manifest.resources.map{($0.id,$0)});admission = .init(manifest:manifest,authority:authority)
        }
        func load(resourceID:String) async throws {
            try admission.requireResource(resourceID);let ticket=generations.ticket(for:resourceID);attempted.append(resourceID)
            if delayed==resourceID { await withCheckedContinuation { continuation=$0 } }
            try generations.requireCurrent(ticket)
            guard withheld != resourceID, let r=resources[resourceID] else { throw RangePorchDiagnosticError.invalid("withheld") }
            let url=try Native29DiagnosticContext.safeResourceURL(rootURL:root,path:r.path)
            try Native29DiagnosticContext.verifyFile(url,id:r.id,expected:r.sha256)
            bytes[resourceID]=try Data(contentsOf:url)
        }
        func cancel(resourceID:String) { generations.retire(resourceID) }
        func release(resourceID:String) { generations.retire(resourceID);bytes[resourceID]=nil }
    }
    @MainActor func testGenuineChildAuthorityCurrentOwnerReplayAndProfileLifecycle() async throws {
        let root=try input("NATIVE29_SOURCE_FLOOR_PACKAGE"),context=try Native29SourceFloorDiagnosticContext.load(rootURL:root)
        let m=context.source.visualManifest,c=context.floorFamily,a=context.sourceFloorAuthority
        let composed=try context.cameraComposedFloorAuthority.prepare(manifest:context.cameraComposedAssets)
        XCTAssertEqual(c.variants.count,12);XCTAssertEqual(c.resourceIDs.count,20);XCTAssertEqual(context.permit.runtimeResourceIDs.count,1032)
        XCTAssertEqual(c.variants.reduce(0){$0+$1.cohort.model.sections.count},13)
        XCTAssertEqual(c.variants.reduce(0){$0+$1.modelResource.triangleCount},26226)
        XCTAssertEqual(c.variants.map(\.modelResource),composed.variants.map(\.modelResource))
        XCTAssertEqual(c.variants.map(\.material),composed.variants.map(\.material))
        for i in c.variants.indices {XCTAssertNotEqual(c.variants[i].cohort.identity,composed.variants[i].cohort.identity)}
        // The same seam used by every app detached-template signature must
        // distinguish model and context even when the source material is shared.
        let rawKeys=try c.variants.map { try $0.detachedCacheIdentity(bindings:$0.materialBindings,modelResourceID:$0.modelResource.id) }
        let composedKeys=try composed.variants.map { try $0.detachedCacheIdentity(bindings:$0.materialBindings,modelResourceID:$0.modelResource.id) }
        XCTAssertEqual(Set(rawKeys).count,12);XCTAssertTrue(Set(rawKeys).isDisjoint(with:composedKeys))
        let peer=c.variants[0],sameMaterial=c.variants.filter{$0.material.id==peer.material.id}
        XCTAssertEqual(sameMaterial.count,6)
        var sharedState=RangeSourceFloorPreparation()
        let live=c.resourceIDs
        let sharedTickets=try sameMaterial.map { try XCTUnwrap(sharedState.begin(cohort:$0.cohort,residentIDs:live)) }
        XCTAssertEqual(Set(sharedTickets.map(\.identity)).count,6)
        for (v,t) in zip(sameMaterial,sharedTickets) {
            XCTAssertTrue(sharedState.publish(t,residentIDs:live))
            XCTAssertThrowsError(try v.detachedCacheIdentity(bindings:["slot9":v.material.id],modelResourceID:v.modelResource.id))
            XCTAssertThrowsError(try v.detachedCacheIdentity(bindings:v.materialBindings,modelResourceID:"foreign"))
        }
        let retired=sharedState.retire(dependingOn:peer.cohort.resources[0].id)
        XCTAssertEqual(Set(retired),Set(sharedTickets))
        for (v,t) in zip(sameMaterial,sharedTickets) {
            XCTAssertFalse(sharedState.isReady(t));XCTAssertFalse(sharedState.publish(t,residentIDs:live))
            XCTAssertThrowsError(try sharedState.requireCurrent(t,cohort:v.cohort,residentIDs:live))
            let fresh=try XCTUnwrap(sharedState.begin(cohort:v.cohort,residentIDs:live));XCTAssertNotEqual(fresh,t)
        }
        let admission=RangeSourceFloorLoadAdmission(manifest:m,authority:a)
        XCTAssertEqual(try admission.prepared.get()?.resourceIDs,c.resourceIDs)
        for id in c.resourceIDs {XCTAssertNoThrow(try admission.requireResource(id))}
        XCTAssertThrowsError(try RangeSourceFloorLoadAdmission(manifest:m,authority:nil).requireResource(c.variants[0].modelResource.id))
        let prototypeIDs=Set(c.variants.map{$0.cohort.model.prototypeID}),ownerIDs=Set(c.variants.map{$0.cohort.model.ownerID})
        let stripped=copy(m,resources:m.resources.filter{!c.resourceIDs.contains($0.id)},materials:m.materials.filter{!c.materialIDs.contains($0.id)},prototypes:m.prototypes.filter{!prototypeIDs.contains($0.id)})
        XCTAssertThrowsError(try RangeSourceFloorLoadAdmission(manifest:stripped,authority:a).requireResource(c.variants[0].modelResource.id))
        XCTAssertNil(try RangeSourceFloorLoadAdmission(manifest:stripped,authority:nil).prepared.get())
        let excluded=Set(m.resources.map(\.id)).subtracting(context.permit.runtimeResourceIDs)
        for id in excluded {XCTAssertThrowsError(try admission.requireResource(id))}
        XCTAssertThrowsError(try m.validated())
        XCTAssertThrowsError(try m.validated(sourceRampWeightAuthority:context.sourceRampWeightAuthority))
        try autoreleasepool {let raw=try Data(contentsOf:root.appendingPathComponent("mobile_manifest.json"),options:.mappedIfSafe);XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedAssetManifest.self,from:raw))}
        var lifecycleControls=0
        for v in c.variants {
            let cohort=v.cohort,ids=cohort.dependencyIDs
            XCTAssertEqual(ids.count,5);XCTAssertEqual(v.modelResource.submissionCount,cohort.model.sections.count)
            try v.requireBindings(v.materialBindings,modelResourceID:v.modelResource.id)
            XCTAssertThrowsError(try v.requireBindings(["slot9":v.material.id],modelResourceID:v.modelResource.id))
            for profile in ["performance","balanced"] {
                for x in [v.lod.minProjectedPixels,(v.lod.minProjectedPixels+v.lod.maxProjectedPixels!)/2,v.lod.maxProjectedPixels!] {XCTAssertNoThrow(try RangeSourceFloorMaterialContract.requireDomain(projectedPixels:x,lod:v.lod,profileID:profile))}
                for x in [v.lod.minProjectedPixels.nextDown,v.lod.maxProjectedPixels!.nextUp,Double.nan,Double.infinity] {XCTAssertThrowsError(try RangeSourceFloorMaterialContract.requireDomain(projectedPixels:x,lod:v.lod,profileID:profile))}
            }
            XCTAssertThrowsError(try RangeSourceFloorMaterialContract.requireDomain(projectedPixels:v.lod.minProjectedPixels,lod:v.lod,profileID:"quality"))
            var state=RangeSourceFloorPreparation()
            for id in ids {XCTAssertNil(state.begin(cohort:cohort,residentIDs:ids.subtracting([id])));lifecycleControls+=1}
            let t=try XCTUnwrap(state.begin(cohort:cohort,residentIDs:ids));try state.requireCurrent(t,cohort:cohort,residentIDs:ids)
            XCTAssertFalse(state.isReady(t));XCTAssertTrue(state.publish(t,residentIDs:ids));XCTAssertTrue(state.isReady(t))
            XCTAssertThrowsError(try state.requireCurrent(t,cohort:composed.variants.first{$0.modelResource.id==v.modelResource.id}!.cohort,residentIDs:ids))
            _=state.retire(dependingOn:cohort.resources[0].id);XCTAssertFalse(state.publish(t,residentIDs:ids));XCTAssertThrowsError(try state.requireCurrent(t,cohort:cohort,residentIDs:ids))
            let fresh=try XCTUnwrap(state.begin(cohort:cohort,residentIDs:ids));XCTAssertNotEqual(t,fresh)
            try await RangeSourceFloorPreparation.withProgram(preflight:{try state.requireCurrent(fresh,cohort:cohort,residentIDs:ids)},createProgram:{_ = state.retire(dependingOn:cohort.model.resourceID);return 1},construct:{_ in XCTAssertThrowsError(try state.requireCurrent(fresh,cohort:cohort,residentIDs:ids))})
        }
        for mutation in ["modelHash","modelCost","mapPolicy","program","materialMap","sourceCarrier","slot","profile","domain","owner"] {
            try autoreleasepool {
                let v=c.variants[0];var rs=m.resources,ms=m.materials,ps=m.prototypes,cs=m.cells
                if ["modelHash","modelCost","sourceCarrier"].contains(mutation) {
                    let id=mutation=="sourceCarrier" ? v.cohort.model.sourceResourceID:v.modelResource.id
                    let i=rs.firstIndex{$0.id==id}!;var j=try object(rs[i]) as! [String:Any]
                    j[mutation=="modelCost" ? "estimatedDecodedBytes":"sha256"]=mutation=="modelCost" ? 27_217 as Any:String(repeating:"0",count:64) as Any
                    rs[i]=try JSONDecoder().decode(RangeBakedResource.self,from:JSONSerialization.data(withJSONObject:j))
                } else if ["program","materialMap","mapPolicy"].contains(mutation) {
                    let i=ms.firstIndex{$0.id==v.material.id}!;var j=try object(ms[i]) as! [String:Any]
                    if mutation=="materialMap" {j["mapResourceIDs"]=["normalResourceID":v.cohort.resources[0].id]}
                    else {var b=j["sourceFloor"] as! [String:Any]
                        if mutation=="program" {b["program"]="Target_Green"}
                        else {var maps=b["maps"] as! [[String:Any]];maps[0]["sourceDescriptorSHA256"]=String(repeating:"0",count:64);b["maps"]=maps};j["sourceFloor"]=b}
                    ms[i]=try JSONDecoder().decode(RangeBakedMaterial.self,from:JSONSerialization.data(withJSONObject:j))
                } else if mutation=="owner" {
                    let i=cs.firstIndex{$0.instances.contains{$0.id==v.cohort.model.ownerID}}!,x=cs[i]
                    cs[i] = .init(id:x.id,boundsMinimum:x.boundsMinimum,boundsMaximum:x.boundsMaximum,instances:x.instances.filter{$0.id != v.cohort.model.ownerID},isGlobal:x.isGlobal)
                } else {
                    let i=ps.firstIndex{$0.id==v.cohort.model.prototypeID}!;var j=try object(ps[i]) as! [String:Any]
                    if mutation=="slot" {var slots=j["lodMaterialBindings"] as! [String:[String:String]];slots[v.lod.id]=["slot9":v.material.id];j["lodMaterialBindings"]=slots}
                    else {var ls=j["lods"] as! [[String:Any]];let k=ls.firstIndex{$0["id"] as? String==v.lod.id}!;ls[k][mutation=="profile" ? "profileIDs":"maxProjectedPixels"]=mutation=="profile" ? ["quality"] as Any:1_000_000.0 as Any;j["lods"]=ls}
                    ps[i]=try JSONDecoder().decode(RangeBakedPrototype.self,from:JSONSerialization.data(withJSONObject:j))
                }
                XCTAssertThrowsError(try a.prepare(manifest:copy(m,resources:rs,materials:ms,prototypes:ps,cells:cs)),mutation)
            }
        }
        let parent=try Native29PorchDiagnosticContext.load(rootURL:input("NATIVE29_SOURCE_FLOOR_PARENT")),before=parent.cameraComposedAssets
        let parentExcluded=Set(parent.source.visualManifest.resources.map(\.id)).subtracting(parent.permit.runtimeResourceIDs)
        XCTAssertEqual(excluded,parentExcluded);XCTAssertEqual(excluded.count,240)
        XCTAssertEqual(Set(context.permit.runtimeResourceIDs).subtracting(parent.permit.runtimeResourceIDs),c.resourceIDs)
        let explicitScope=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("ceiling_structural_vs_permitted_r2.json"))) as! [String:Any]
        let candidates=Set(explicitScope["inheritedExcludedDependencyIDs"] as! [String])
        XCTAssertEqual(candidates.count,84);XCTAssertTrue(candidates.isSubset(of:excluded))
        for id in candidates { XCTAssertEqual(m.resources.first{$0.id==id}?.kind,.model) }
        XCTAssertEqual(Array(m.resources.prefix(before.resources.count)),before.resources);XCTAssertEqual(Array(m.materials.prefix(before.materials.count)),before.materials)
        XCTAssertEqual(m.cells,parent.source.visualManifest.cells);XCTAssertEqual(m.cameraPresets,parent.source.visualManifest.cameraPresets)
        XCTAssertEqual(context.source.sceneManifest,parent.source.sceneManifest)
        XCTAssertEqual(context.sourceImageGradeAuthority.materialClosureDigests,parent.sourceImageGradeAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceNormalMapAuthority.materialClosureDigests,parent.sourceNormalMapAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceFourImagePBRAuthority.materialClosureDigests,parent.sourceFourImagePBRAuthority.materialClosureDigests)
        XCTAssertEqual(context.mulchLinearDiagnosticAuthority.materialClosureDigests,parent.mulchLinearDiagnosticAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceBunkerAuthority.materialClosureDigests,parent.sourceBunkerAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceRampWeightAuthority.materialClosureDigests,parent.sourceRampWeightAuthority.materialClosureDigests)
        for p in m.prototypes.filter({prototypeIDs.contains($0.id)}) { let old=before.prototypes.first{$0.id==p.id}!;XCTAssertEqual(p.lods.filter{ $0.id != RangeSourceFloorMaterialContract.lodID},old.lods);XCTAssertEqual(p.materialBindings,old.materialBindings);XCTAssertEqual(p.lodMaterialBindings.filter{ $0.key != RangeSourceFloorMaterialContract.lodID},old.lodMaterialBindings) }
        let target=try XCTUnwrap(context.source.sceneManifest.targets.first{$0.id=="blue"}),viewport=try RangeViewport(widthPoints:874,heightPoints:402,scale:3)
        var replays:[[String:Any]]=[],remaining:[[String:Any]]=[],retainedSamples:[RangeCameraSample]=[]
        for (camera,name) in [(RangeSimulationCamera.tee,"tee"),(.overhead,"overhead")] {
            let samples=try RangeCameraPathBuilder.samples(playback:nil,target:target,scene:context.source.sceneManifest,assets:context.cameraComposedAssets,camera:camera,viewport:viewport)
            XCTAssertEqual(samples,try RangeCameraPathBuilder.samples(playback:nil,target:target,scene:parent.source.sceneManifest,assets:before,camera:camera,viewport:viewport))
            // Both genuine retained samples must pass all exact camera fields.
            // Same label + an independently inside-band footprint cannot grant
            // authority to a changed pose, clip, FOV or other sample field.
            let v=c.variants[0],prototype=try XCTUnwrap(m.prototypes.first{$0.id==v.cohort.model.prototypeID})
            let owner=try XCTUnwrap(m.cells.flatMap(\.instances).first{$0.id == v.cohort.model.ownerID})
            for sample in samples {
                XCTAssertEqual(sample.lightBucketID,"sun0")
                XCTAssertNoThrow(try c.requireSelection(instance:owner,prototype:prototype,lod:v.lod,sample:sample,forceSourceHero:false))
                let values=[sample.timeSeconds,sample.positionRealityKit.x,sample.positionRealityKit.y,sample.positionRealityKit.z,
                            sample.lookAtRealityKit.x,sample.lookAtRealityKit.y,sample.lookAtRealityKit.z,
                            sample.upRealityKit.x,sample.upRealityKit.y,sample.upRealityKit.z,
                            sample.verticalFOVDegrees,sample.aspect,sample.nearMeters,sample.farMeters,sample.viewportHeightPixels]
                for field in 0..<19 {
                    var words=values
                    if field<15 { words[field]=words[field].nextUp }
                    let bad=RangeCameraSample(timeSeconds:words[0],positionRealityKit:Vector3D(words[1],words[2],words[3]),lookAtRealityKit:Vector3D(words[4],words[5],words[6]),upRealityKit:Vector3D(words[7],words[8],words[9]),verticalFOVDegrees:words[10],aspect:words[11],nearMeters:words[12],farMeters:words[13],viewportHeightPixels:words[14],cellIDs:field==15 ? Array(sample.cellIDs.dropLast()):sample.cellIDs,lightBucketID:field==16 ? "unqualified":field==18 ? nil:sample.lightBucketID,contextAuthority:field==17 ? .hole:sample.contextAuthority)
                    XCTAssertNoThrow(try RangeSourceFloorMaterialContract.requireDomain(projectedPixels:(v.lod.minProjectedPixels+v.lod.maxProjectedPixels!)/2,lod:v.lod,profileID:"performance"))
                    XCTAssertThrowsError(try c.requireSelection(instance:owner,prototype:prototype,lod:v.lod,sample:bad,forceSourceHero:false),"\(name) field \(field)")
                }
            }
            if name=="overhead" { retainedSamples=samples }
            for profile in ["performance","balanced","quality"] {
                var pa=try planner(parent);let ra=RangeLODObservationTests.Recorder();pa.lodDiagnosticObserver={ra.append($0)}
                let x=try pa.diagnosticReplayCurrentOwners(samples:samples,currentTimeSeconds:0,profileID:profile,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:before.roleScopedShadowSelection)
                let ar=ra.rows.sorted{$0.instanceID<$1.instanceID}
                for composed in [false,true] {
                    var pb=try planner(context,composed:composed);let rb=RangeLODObservationTests.Recorder();pb.lodDiagnosticObserver={rb.append($0)}
                    let assets=composed ? context.cameraComposedAssets:m
                    let y=try pb.diagnosticReplayCurrentOwners(samples:samples,currentTimeSeconds:0,profileID:profile,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:assets.roleScopedShadowSelection)
                    let br=rb.rows.sorted{$0.instanceID<$1.instanceID}
                    XCTAssertEqual(x.expectedOwnerCount,y.expectedOwnerCount);XCTAssertEqual(x.resourceCellIDs,y.resourceCellIDs)
                    XCTAssertEqual(ar.filter{!prototypeIDs.contains($0.prototypeID)},br.filter{!prototypeIDs.contains($0.prototypeID)})
                    let old=ar.filter{ownerIDs.contains($0.instanceID)},new=br.filter{ownerIDs.contains($0.instanceID)};XCTAssertEqual(new.count,12)
                    var whole="whole Quality transaction unexecuted"
                    if profile=="quality" { XCTAssertEqual(ar,br);XCTAssertEqual(x.errorCount,y.errorCount) }
                    else {
                        XCTAssertEqual(x.errorCount-y.errorCount,12);XCTAssertTrue(new.allSatisfy{$0.error==nil && $0.selectedLOD?.id==RangeSourceFloorMaterialContract.lodID})
                        do { _=try pb.update(samples:samples,currentTimeSeconds:0,profileID:profile,residentResourceIDs:[],nowSeconds:0,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:assets.roleScopedShadowSelection);XCTFail("whole scene unexpectedly ready") } catch { whole=String(describing:error) }
                    }
                    let count=Set(br.filter{$0.error != nil}.map(\.prototypeID)).count
                    replays.append(["camera":name,"profile":profile,"representation":composed ? "composed":"raw","before":try object(x),"after":try object(y),"beforeAffected":try object(old),"afterAffected":try object(new),"remainingFamilyCount":count,"unrelatedExact":true,"wholePlan":whole])
                    if composed && profile=="performance" { remaining.append(["camera":name,"rows":try object(br.filter{$0.error != nil})]) }
                    print("SourceFloor \(name) \(profile) \(composed ? "composed":"raw"): \(x.errorCount) -> \(y.errorCount), \(count) families")
                }
            }
        }
        // Isolated actual planner/coordinator, visibly test-only authority and
        // CPU files. The real whole-manifest authority rejects this subset.
        let ps=m.prototypes.filter{prototypeIDs.contains($0.id)}
        var materialIDs=Set(ps.flatMap { Array($0.materialBindings.values)+$0.lodMaterialBindings.values.flatMap { Array($0.values) } })
        let materialsByID=Dictionary(uniqueKeysWithValues:m.materials.map{($0.id,$0)})
        var materialQueue=Array(materialIDs)
        while let id=materialQueue.popLast() {
            let material=try XCTUnwrap(materialsByID[id])
            for referenced in material.slotBindings.values {
                if materialIDs.insert(referenced).inserted { materialQueue.append(referenced) }
            }
        }
        let ms=m.materials.filter{materialIDs.contains($0.id)}
        XCTAssertTrue(ms.allSatisfy{$0.slotBindings.values.allSatisfy(materialIDs.contains)})
        var ids=Set(ps.flatMap{$0.lods.map(\.resourceID)}).union(ms.flatMap{rangeConsumedResourceIDs(for:$0)})
        let byID=Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)});var queue=Array(ids)
        while let id=queue.popLast() { for dep in byID[id]?.dependencies ?? [] { if ids.insert(dep).inserted { queue.append(dep) } } }
        let cells=m.cells.map { RangeBakedCell(id:$0.id,boundsMinimum:$0.boundsMinimum,boundsMaximum:$0.boundsMaximum,instances:$0.instances.filter{ownerIDs.contains($0.id)},isGlobal:true) }
        let isolated=copy(context.cameraComposedAssets,resources:m.resources.filter{ids.contains($0.id)},materials:ms,prototypes:ps,cells:cells,isolated:true)
        XCTAssertThrowsError(try a.prepare(manifest:isolated))
        let testAuthority=try RangeSourceFloorDiagnosticAuthority(revision:"TEST-ONLY-isolated-cohort",manifest:isolated,permittedResourceIDs:Set(context.permit.runtimeResourceIDs),models:c.variants.map{$0.cohort.model})
        var ip=try RangeResidencyPlanner(assets:isolated,sourceFloorAuthority:testAuthority)
        let files=Files(root:root,manifest:isolated,authority:testAuthority),coordinator=RangeResidencyCoordinator(loader:files)
        func decision(_ profile:String,_ t:Double)throws->RangeResidencyDecision { try ip.update(samples:retainedSamples,currentTimeSeconds:0,profileID:profile,residentResourceIDs:[],nowSeconds:t,forestShadowPolicy:.init(enabled:false)) }
        let p=try decision("performance",0),b=try decision("balanced",10),q=try decision("quality",20)
        let pIDs=c.resourceIDs,bIDs=c.resourceIDs
        XCTAssertEqual(p.requiredResourceIDs,pIDs);XCTAssertEqual(b.requiredResourceIDs,bIDs);XCTAssertEqual(pIDs.union(bIDs),c.resourceIDs)
        XCTAssertEqual(pIDs.count,20);XCTAssertEqual(bIDs.count,20);XCTAssertTrue(q.requiredResourceIDs.isDisjoint(with:c.resourceIDs))
        var leaseReports:[[String:Any]]=[]
        var oldGeneration:UInt64?
        for (name,decision) in [("performance",p),("balanced",b),("quality",q),("performance-restored",p)] {
            let snapshot=try await coordinator.reconcile(decision);XCTAssertTrue(snapshot.ready);XCTAssertTrue(decision.requiredResourceIDs.isSubset(of:Set(files.bytes.keys)))
            if let oldGeneration { XCTAssertFalse(coordinator.commitRendered(generation:oldGeneration,resourceIDs:decision.requiredResourceIDs)) }
            XCTAssertTrue(coordinator.commitRendered(generation:snapshot.generation,resourceIDs:decision.requiredResourceIDs));oldGeneration=snapshot.generation
            leaseReports.append(["profile":name,"ids":decision.requiredResourceIDs.sorted(),"cpuFileBytes":decision.requiredResourceIDs.reduce(0){$0+(files.bytes[$1]?.count ?? 0)}])
        }
        coordinator.cancel();XCTAssertTrue(files.bytes.isEmpty)
        for (decision,ids) in [(p,pIDs),(b,bIDs),(q,q.requiredResourceIDs)] { for id in ids.sorted() {
            files.withheld=id;do { _=try await coordinator.reconcile(decision);XCTFail("missing \(id)") } catch {} ;coordinator.cancel();XCTAssertTrue(files.bytes.isEmpty)
        } }
        files.withheld=c.variants[0].cohort.resources[0].id;let qWithoutNew=try await coordinator.reconcile(q);XCTAssertTrue(qWithoutNew.ready);coordinator.cancel()
        files.withheld=q.requiredResourceIDs.sorted().first;let pWithoutOld=try await coordinator.reconcile(p);XCTAssertTrue(pWithoutOld.ready);coordinator.cancel();files.withheld=nil
        // A real production coordinator cancellation while the shared epoch
        // seam is delayed cannot publish that retired model/map continuation.
        for delayed in [c.variants[0].modelResource.id,c.variants[0].cohort.resources[0].id] {
            files.delayed=delayed;let task=Task { try await coordinator.reconcile(p) }
            while files.continuation==nil { await Task.yield() }
            coordinator.cancel();let continuation=files.continuation;files.continuation=nil;files.delayed=nil;continuation?.resume()
            do { _=try await task.value;XCTFail("stale completion") } catch {}
            XCTAssertTrue(files.bytes.isEmpty)
        }
        let report:[String:Any]=["schema":"Native29.SourceFloor.ActualFixture.v1","replays":replays,"remainingFailures":remaining,"leases":leaseReports,"allTwentyIDs":c.resourceIDs.sorted(),"runtimePermitCount":1032,"excludedCatalogIDs":excluded.sorted(),"excludedCatalogCount":excluded.count,"excludedStructuralCandidates":candidates.count,"contextClosurePathCountIncludingStreams":context.runtimeResourceCount,"descriptorCountedPlusStreamBytes":context.runtimeResourceBytes,"nativeInvocations":0,"all33Pending":true,"wholeSceneReady":false,"scope":"Real per-owner chooser and isolated actual planner/coordinator CPU file leases. UIKit atomic source-floor publication, native material rendering and whole Quality transaction unexecuted."]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:input("NATIVE29_SOURCE_FLOOR_OUTPUT").appendingPathComponent("ACTUAL_FIXTURE_R1.json"),options:.withoutOverwriting)
    }
}
#endif
