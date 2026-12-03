#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29PorchDiagnosticTests: XCTestCase {
    private func input(_ key:String)throws->URL {
        guard let path=ProcessInfo.processInfo.environment[key] else { throw XCTSkip("external Porch fixture missing: \(key)") }
        return URL(fileURLWithPath:path)
    }
    private func object<T:Encodable>(_ value:T)throws->Any { try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) }
    private func copy(_ m:RangeBakedAssetManifest,resources:[RangeBakedResource]?=nil,materials:[RangeBakedMaterial]?=nil,prototypes:[RangeBakedPrototype]?=nil,cells:[RangeBakedCell]?=nil,isolated:Bool=false)->RangeBakedAssetManifest {
        .init(schemaVersion:m.schemaVersion,sceneID:m.sceneID,source:m.source,nativeToOPSCalibration:m.nativeToOPSCalibration,visualCoordinateSystem:m.visualCoordinateSystem,metersPerUnit:m.metersPerUnit,axisTransformApplied:m.axisTransformApplied,resources:resources ?? m.resources,materials:materials ?? m.materials,prototypes:prototypes ?? m.prototypes,cells:cells ?? m.cells,globalCellIDs:isolated ? (cells ?? []).filter(\.isGlobal).map(\.id):m.globalCellIDs,profiles:m.profiles,cameraPresets:isolated ? []:m.cameraPresets,anchorsOPS:m.anchorsOPS,physicsScenePath:m.physicsScenePath,attribution:m.attribution,lighting:isolated ? nil:m.lighting,roleScopedShadowSelection:isolated ? nil:m.roleScopedShadowSelection,wholeCandidateReconciliationV28:m.wholeCandidateReconciliationV28)
    }
    func testExactContractPathAndSidecarBoundaries() throws {
        let root=try input("NATIVE29_PORCH_PACKAGE"), data=try Data(contentsOf:root.appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29PorchDiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29CeilingRampDiagnosticContext.decodePinnedPermit(data))
        var bad=data;bad[0]^=1;XCTAssertThrowsError(try Native29PorchDiagnosticContext.decodePinnedPermit(bad))
        XCTAssertThrowsError(try Native29PorchDiagnosticContext.load(rootURL:URL(string:"fixture:/invalid")!))
        let scratch=try Native29TestScratch.makeDirectory(prefix:"porch-boundary")
        let link=scratch.appendingPathComponent("link");try FileManager.default.createSymbolicLink(at:link,withDestinationURL:root)
        XCTAssertThrowsError(try Native29PorchDiagnosticContext.load(rootURL:link))
        try data.write(to:scratch.appendingPathComponent("diagnostic_contract.json"))
        let path="porch_exact_delta.json";var side=try Data(contentsOf:root.appendingPathComponent(path));side[0]^=1
        try side.write(to:scratch.appendingPathComponent(path))
        XCTAssertThrowsError(try Native29PorchDiagnosticContext.load(rootURL:scratch)) { XCTAssertEqual($0 as? Native29DiagnosticContextError,.identityMismatch(path)) }
    }
    func testCancelledContextStopsBeforePayloads() async throws {
        let root=try input("NATIVE29_PORCH_PACKAGE")
        let task=Task { withUnsafeCurrentTask { $0?.cancel() };return try Native29PorchDiagnosticContext.load(rootURL:root) }
        do { _=try await task.value;XCTFail("cancelled context") } catch { XCTAssertTrue(error is CancellationError) }
    }
    private func planner(_ c:Native29PorchDiagnosticContext,composed:Bool=true)throws->RangeResidencyPlanner {
        try .init(assets:composed ? c.cameraComposedAssets:c.source.visualManifest,
            sourceImageGradeAuthority:composed ? c.cameraComposedAuthority:c.sourceImageGradeAuthority,
            sourceNormalMapAuthority:composed ? c.cameraComposedNormalAuthority:c.sourceNormalMapAuthority,
            sourceFourImagePBRAuthority:composed ? c.cameraComposedFourImageAuthority:c.sourceFourImagePBRAuthority,
            mulchLinearDiagnosticAuthority:composed ? c.cameraComposedMulchAuthority:c.mulchLinearDiagnosticAuthority,
            sourceBunkerAuthority:composed ? c.cameraComposedBunkerAuthority:c.sourceBunkerAuthority,
            sourceRampWeightAuthority:composed ? c.cameraComposedRampAuthority:c.sourceRampWeightAuthority,
            porchAuthority:composed ? c.cameraComposedPorchAuthority:c.porchAuthority)
    }
    private func planner(_ c:Native29CeilingRampDiagnosticContext)throws->RangeResidencyPlanner {
        try .init(assets:c.cameraComposedAssets,sourceImageGradeAuthority:c.cameraComposedAuthority,sourceNormalMapAuthority:c.cameraComposedNormalAuthority,sourceFourImagePBRAuthority:c.cameraComposedFourImageAuthority,mulchLinearDiagnosticAuthority:c.cameraComposedMulchAuthority,sourceBunkerAuthority:c.cameraComposedBunkerAuthority,sourceRampWeightAuthority:c.cameraComposedRampAuthority)
    }
    @MainActor private final class Files:RangeAssetLoading {
        let root:URL,resources:[String:RangeBakedResource],admission:RangePorchLoadAdmission
        var bytes:[String:Data]=[:],withheld:String?,attempted:[String]=[]
        var generations=RangePorchLoadGeneration()
        var delayed:String?,continuation:CheckedContinuation<Void,Never>?
        init(root:URL,manifest:RangeBakedAssetManifest,authority:RangePorchDiagnosticAuthority) {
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
        let root=try input("NATIVE29_PORCH_PACKAGE"),context=try Native29PorchDiagnosticContext.load(rootURL:root)
        let m=context.source.visualManifest,c=context.porchCohort,a=context.porchAuthority
        let composed=try context.cameraComposedPorchAuthority.prepare(manifest:context.cameraComposedAssets)
        XCTAssertEqual(c.variants.count,6);XCTAssertEqual(c.resourceIDs.count,9);XCTAssertEqual(context.permit.runtimeResourceIDs.count,1012)
        XCTAssertEqual(Set(c.variants.flatMap(\.ownerIDs)).count,7)
        XCTAssertEqual(c.variants.map(\.model),composed.variants.map(\.model));XCTAssertEqual(c.variants.map(\.material),composed.variants.map(\.material))
        for i in c.variants.indices { XCTAssertNotEqual(c.variants[i].preparationIdentity,composed.variants[i].preparationIdentity) }
        let admission=RangePorchLoadAdmission(manifest:m,authority:a)
        XCTAssertEqual(try admission.prepared.get(),c)
        for id in c.resourceIDs { XCTAssertNoThrow(try admission.requireResource(id)) }
        XCTAssertThrowsError(try RangePorchLoadAdmission(manifest:m,authority:nil).requireResource(c.variants[0].model.id))
        let stripped=copy(m,resources:m.resources.filter{!c.resourceIDs.contains($0.id)},materials:m.materials.filter{!c.materialIDs.contains($0.id)},prototypes:m.prototypes.filter{!Set(c.variants.map(\.prototypeID)).contains($0.id)})
        XCTAssertThrowsError(try RangePorchLoadAdmission(manifest:stripped,authority:a).requireResource(c.variants[0].model.id))
        XCTAssertNil(try RangePorchLoadAdmission(manifest:stripped,authority:nil).prepared.get())
        let excluded=Set(m.resources.map(\.id)).subtracting(context.permit.runtimeResourceIDs)
        for id in excluded { XCTAssertThrowsError(try admission.requireResource(id)) }
        XCTAssertThrowsError(try m.validated());XCTAssertThrowsError(try RangeResidencyPlanner(assets:m,sourceRampWeightAuthority:context.sourceRampWeightAuthority))
        try autoreleasepool { let raw=try Data(contentsOf:root.appendingPathComponent("mobile_manifest.json"),options:.mappedIfSafe);XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedAssetManifest.self,from:raw)) }
        for v in c.variants {
            XCTAssertEqual(v.material.mapResourceIDs,["baseColorResourceID":v.texture.id]);XCTAssertNil(v.material.textureCoordinates)
            XCTAssertEqual(v.material.scalarParameters["Roughness"],0.6100000143051147);XCTAssertEqual(v.material.scalarParameters["Metallic"],0)
            XCTAssertEqual(v.material.opacityMode,"opaque");XCTAssertEqual(v.model.submissionCount,1)
            XCTAssertTrue(try RangeTextureDecodeContract.contentKey(for:v.texture).decodeOptions.contains("mipmaps=none"))
            XCTAssertNoThrow(try v.requireBindings(v.materialBindings,modelResourceID:v.model.id))
            XCTAssertThrowsError(try v.requireBindings(["slot1":v.material.id],modelResourceID:v.model.id))
            XCTAssertNoThrow(try RangePorchDiagnosticContract.requireSlots([v.slot],expected:v.slot))
            for id in v.requiredResourceIDs { XCTAssertThrowsError(try v.requireLeases(v.requiredResourceIDs.subtracting([id]))) }
            for x in [v.lod.minProjectedPixels,v.lod.maxProjectedPixels!] { XCTAssertNoThrow(try RangePorchDiagnosticContract.requireDomain(projectedPixels:x,lod:v.lod,profileID:v.profileID)) }
            for x in [v.lod.minProjectedPixels.nextDown,v.lod.maxProjectedPixels!.nextUp] { XCTAssertThrowsError(try RangePorchDiagnosticContract.requireDomain(projectedPixels:x,lod:v.lod,profileID:v.profileID)) }
        }
        // These mutations change real decoded fields, not ignored JSON keys.
        for mutation in ["textureHash","textureUV","materialScalar","materialMap","modelCost","slot","profile","domain","owner"] {
            try autoreleasepool {
                let v=c.variants[0];var rs=m.resources,ms=m.materials,ps=m.prototypes,cs=m.cells
                if ["textureHash","modelCost"].contains(mutation) {
                    let id=mutation=="textureHash" ? v.texture.id:v.model.id;let i=rs.firstIndex{$0.id==id}!;var j=try object(rs[i]) as! [String:Any]
                    j[mutation=="textureHash" ? "sha256":"estimatedDecodedBytes"]=mutation=="textureHash" ? String(repeating:"0",count:64) as Any:27_217 as Any
                    rs[i]=try JSONDecoder().decode(RangeBakedResource.self,from:JSONSerialization.data(withJSONObject:j))
                } else if ["textureUV","materialScalar","materialMap"].contains(mutation) {
                    let i=ms.firstIndex{$0.id==v.material.id}!;var j=try object(ms[i]) as! [String:Any]
                    if mutation=="materialScalar" { var s=j["scalarParameters"] as! [String:Double];s["Roughness"]=0.7;j["scalarParameters"]=s }
                    if mutation=="materialMap" { j["mapResourceIDs"]=["baseColorResourceID":c.variants[1].texture.id] }
                    if mutation=="textureUV" { j["mapResourceIDs"]=["normalResourceID":v.texture.id] } // role/UV interpretation must not silently change
                    ms[i]=try JSONDecoder().decode(RangeBakedMaterial.self,from:JSONSerialization.data(withJSONObject:j))
                } else if mutation=="owner" {
                    let i=cs.firstIndex{$0.instances.contains{v.ownerIDs.contains($0.id)}}!;let x=cs[i]
                    cs[i] = .init(id:x.id,boundsMinimum:x.boundsMinimum,boundsMaximum:x.boundsMaximum,instances:x.instances.filter{!v.ownerIDs.contains($0.id)},isGlobal:x.isGlobal)
                } else {
                    let i=ps.firstIndex{$0.id==v.prototypeID}!;var j=try object(ps[i]) as! [String:Any]
                    if mutation=="slot" { var slots=j["lodMaterialBindings"] as! [String:[String:String]];slots[v.lod.id]=["slot1":v.material.id];j["lodMaterialBindings"]=slots }
                    else { var ls=j["lods"] as! [[String:Any]];let k=ls.firstIndex{$0["id"] as? String==v.lod.id}!;ls[k][mutation=="profile" ? "profileIDs":"maxProjectedPixels"]=mutation=="profile" ? ["quality"] as Any:1_000_000.0 as Any;j["lods"]=ls }
                    ps[i]=try JSONDecoder().decode(RangeBakedPrototype.self,from:JSONSerialization.data(withJSONObject:j))
                }
                XCTAssertThrowsError(try a.prepare(manifest:copy(m,resources:rs,materials:ms,prototypes:ps,cells:cs)),mutation)
            }
        }
        let parent=try Native29CeilingRampDiagnosticContext.load(rootURL:input("NATIVE29_CEILING_PACKAGE")),before=parent.cameraComposedAssets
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
        let prototypeIDs=Set(c.variants.map(\.prototypeID)),ownerIDs=Set(c.variants.flatMap(\.ownerIDs))
        for p in m.prototypes.filter({prototypeIDs.contains($0.id)}) { let old=before.prototypes.first{$0.id==p.id}!;XCTAssertEqual(p.lods.filter{!RangePorchDiagnosticContract.isSelectedLOD($0.id)},old.lods);XCTAssertEqual(p.materialBindings,old.materialBindings);XCTAssertEqual(p.lodMaterialBindings.filter{!RangePorchDiagnosticContract.isSelectedLOD($0.key)},old.lodMaterialBindings) }
        let target=try XCTUnwrap(context.source.sceneManifest.targets.first{$0.id=="blue"}),viewport=try RangeViewport(widthPoints:874,heightPoints:402,scale:3)
        var replays:[[String:Any]]=[],remaining:[[String:Any]]=[],retainedSamples:[RangeCameraSample]=[]
        for (camera,name) in [(RangeSimulationCamera.tee,"tee"),(.overhead,"overhead")] {
            let samples=try RangeCameraPathBuilder.samples(playback:nil,target:target,scene:context.source.sceneManifest,assets:context.cameraComposedAssets,camera:camera,viewport:viewport)
            XCTAssertEqual(samples,try RangeCameraPathBuilder.samples(playback:nil,target:target,scene:parent.source.sceneManifest,assets:before,camera:camera,viewport:viewport))
            // Both genuine retained samples must pass all exact camera fields.
            // Same label + an independently inside-band footprint cannot grant
            // authority to a changed pose, clip, FOV or other sample field.
            let v=c.variants[0],prototype=try XCTUnwrap(m.prototypes.first{$0.id==v.prototypeID})
            let owner=try XCTUnwrap(m.cells.flatMap(\.instances).first{v.ownerIDs.contains($0.id)})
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
                    XCTAssertNoThrow(try RangePorchDiagnosticContract.requireDomain(projectedPixels:(v.lod.minProjectedPixels+v.lod.maxProjectedPixels!)/2,lod:v.lod,profileID:v.profileID))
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
                    let old=ar.filter{ownerIDs.contains($0.instanceID)},new=br.filter{ownerIDs.contains($0.instanceID)};XCTAssertEqual(new.count,7)
                    var whole="whole Quality transaction unexecuted"
                    if profile=="quality" { XCTAssertEqual(ar,br);XCTAssertEqual(x.errorCount,y.errorCount) }
                    else {
                        XCTAssertEqual(x.errorCount-y.errorCount,7);XCTAssertTrue(new.allSatisfy{$0.error==nil && $0.selectedLOD?.id==(profile=="performance" ? RangePorchDiagnosticContract.performanceLOD:RangePorchDiagnosticContract.balancedLOD)})
                        do { _=try pb.update(samples:samples,currentTimeSeconds:0,profileID:profile,residentResourceIDs:[],nowSeconds:0,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:assets.roleScopedShadowSelection);XCTFail("whole scene unexpectedly ready") } catch { whole=String(describing:error) }
                    }
                    let count=Set(br.filter{$0.error != nil}.map(\.prototypeID)).count
                    replays.append(["camera":name,"profile":profile,"representation":composed ? "composed":"raw","before":try object(x),"after":try object(y),"beforeAffected":try object(old),"afterAffected":try object(new),"remainingFamilyCount":count,"unrelatedExact":true,"wholePlan":whole])
                    if composed && profile=="performance" { remaining.append(["camera":name,"rows":try object(br.filter{$0.error != nil})]) }
                    print("Porch \(name) \(profile) \(composed ? "composed":"raw"): \(x.errorCount) -> \(y.errorCount), \(count) families")
                }
            }
        }
        // Isolated actual planner/coordinator, visibly test-only authority and
        // CPU files. The real whole-manifest authority rejects this subset.
        let ps=m.prototypes.filter{prototypeIDs.contains($0.id)}
        let materialIDs=Set(ps.flatMap { Array($0.materialBindings.values)+$0.lodMaterialBindings.values.flatMap { Array($0.values) } })
        let ms=m.materials.filter{materialIDs.contains($0.id)}
        var ids=Set(ps.flatMap{$0.lods.map(\.resourceID)}).union(ms.flatMap{rangeConsumedResourceIDs(for:$0)})
        let byID=Dictionary(uniqueKeysWithValues:m.resources.map{($0.id,$0)});var queue=Array(ids)
        while let id=queue.popLast() { for dep in byID[id]?.dependencies ?? [] { if ids.insert(dep).inserted { queue.append(dep) } } }
        let cells=m.cells.map { RangeBakedCell(id:$0.id,boundsMinimum:$0.boundsMinimum,boundsMaximum:$0.boundsMaximum,instances:$0.instances.filter{ownerIDs.contains($0.id)},isGlobal:true) }
        let isolated=copy(context.cameraComposedAssets,resources:m.resources.filter{ids.contains($0.id)},materials:ms,prototypes:ps,cells:cells,isolated:true)
        XCTAssertThrowsError(try a.prepare(manifest:isolated))
        let testAuthority=RangePorchDiagnosticAuthority(revision:"TEST-ONLY-isolated-cohort",manifest:isolated,permittedResourceIDs:Set(context.permit.runtimeResourceIDs),variants:c.variants)
        var ip=try RangeResidencyPlanner(assets:isolated,porchAuthority:testAuthority)
        let files=Files(root:root,manifest:isolated,authority:testAuthority),coordinator=RangeResidencyCoordinator(loader:files)
        func decision(_ profile:String,_ t:Double)throws->RangeResidencyDecision { try ip.update(samples:retainedSamples,currentTimeSeconds:0,profileID:profile,residentResourceIDs:[],nowSeconds:t,forestShadowPolicy:.init(enabled:false)) }
        let p=try decision("performance",0),b=try decision("balanced",10),q=try decision("quality",20)
        let pIDs=Set(c.variants.filter{$0.profileID=="performance"}.flatMap(\.requiredResourceIDs)),bIDs=Set(c.variants.filter{$0.profileID=="balanced"}.flatMap(\.requiredResourceIDs))
        XCTAssertEqual(p.requiredResourceIDs,pIDs);XCTAssertEqual(b.requiredResourceIDs,bIDs);XCTAssertEqual(pIDs.union(bIDs),c.resourceIDs)
        XCTAssertEqual(pIDs.count,6);XCTAssertEqual(bIDs.count,6);XCTAssertTrue(q.requiredResourceIDs.isDisjoint(with:c.resourceIDs))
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
        files.withheld=c.variants[0].texture.id;let qWithoutNew=try await coordinator.reconcile(q);XCTAssertTrue(qWithoutNew.ready);coordinator.cancel()
        files.withheld=q.requiredResourceIDs.sorted().first;let pWithoutOld=try await coordinator.reconcile(p);XCTAssertTrue(pWithoutOld.ready);coordinator.cancel();files.withheld=nil
        // A real production coordinator cancellation while the shared epoch
        // seam is delayed cannot publish that retired model/map continuation.
        for delayed in [c.variants[0].model.id,c.variants[0].texture.id] {
            files.delayed=delayed;let task=Task { try await coordinator.reconcile(p) }
            while files.continuation==nil { await Task.yield() }
            coordinator.cancel();let continuation=files.continuation;files.continuation=nil;files.delayed=nil;continuation?.resume()
            do { _=try await task.value;XCTFail("stale completion") } catch {}
            XCTAssertTrue(files.bytes.isEmpty)
        }
        let report:[String:Any]=["schema":"Native29.Porch.ActualFixture.v1","replays":replays,"remainingFailures":remaining,"leases":leaseReports,"allNineIDs":c.resourceIDs.sorted(),"runtimePermitCount":1012,"excludedCatalogIDs":excluded.sorted(),"excludedCatalogCount":excluded.count,"excludedStructuralCandidates":candidates.count,"contextClosurePathCountIncludingStreams":context.runtimeResourceCount,"descriptorCountedPlusStreamBytes":context.runtimeResourceBytes,"nativeInvocations":0,"all33Pending":true,"wholeSceneReady":false,"scope":"Real per-owner chooser and isolated actual planner/coordinator CPU file leases. UIKit PBR publication, native material rendering and whole Quality transaction unexecuted."]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:input("NATIVE29_PORCH_OUTPUT"),options:.withoutOverwriting)
    }
}
#endif
