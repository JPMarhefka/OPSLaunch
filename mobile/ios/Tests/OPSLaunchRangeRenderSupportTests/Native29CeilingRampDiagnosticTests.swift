// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29CeilingRampDiagnosticTests: XCTestCase {
    private func input(_ key:String)throws->URL {
        guard let p=ProcessInfo.processInfo.environment[key] else { throw XCTSkip("Ceiling external fixture missing: \(key)") }
        return URL(fileURLWithPath:p)
    }
    private func object<T:Encodable>(_ x:T)throws->Any { try JSONSerialization.jsonObject(with:JSONEncoder().encode(x)) }
    private func copy(_ m:RangeBakedAssetManifest,resources:[RangeBakedResource]?=nil,materials:[RangeBakedMaterial]?=nil,prototypes:[RangeBakedPrototype]?=nil,cells:[RangeBakedCell]?=nil,cameras:[RangeBakedCameraPreset]?=nil,isolated:Bool=false)->RangeBakedAssetManifest {
        .init(schemaVersion:m.schemaVersion,sceneID:m.sceneID,source:m.source,nativeToOPSCalibration:m.nativeToOPSCalibration,visualCoordinateSystem:m.visualCoordinateSystem,metersPerUnit:m.metersPerUnit,axisTransformApplied:m.axisTransformApplied,resources:resources ?? m.resources,materials:materials ?? m.materials,prototypes:prototypes ?? m.prototypes,cells:cells ?? m.cells,globalCellIDs:isolated ? (cells ?? []).filter(\.isGlobal).map(\.id):m.globalCellIDs,profiles:m.profiles,cameraPresets:cameras ?? (isolated ? []:m.cameraPresets),anchorsOPS:m.anchorsOPS,physicsScenePath:m.physicsScenePath,attribution:m.attribution,lighting:isolated ? nil:m.lighting,roleScopedShadowSelection:isolated ? nil:m.roleScopedShadowSelection,wholeCandidateReconciliationV28:m.wholeCandidateReconciliationV28)
    }
    func testPinnedContractAndPathBoundariesRejectBeforeChildDecode()throws {
        let root=try input("NATIVE29_CEILING_PACKAGE"),data=try Data(contentsOf:root.appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29CeilingRampDiagnosticContext.decodePinnedPermit(data))
        var changed=data;changed[0]^=1
        XCTAssertThrowsError(try Native29CeilingRampDiagnosticContext.decodePinnedPermit(changed))
        XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29CeilingRampDiagnosticContext.load(rootURL:URL(string:"fixture:/no")!))
        let scratch=try Native29TestScratch.makeDirectory(prefix:"ceiling-boundary")
        let link=scratch.appendingPathComponent("linked-root")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:root)
        XCTAssertThrowsError(try Native29CeilingRampDiagnosticContext.load(rootURL:link))
        try data.write(to:scratch.appendingPathComponent("diagnostic_contract.json"))
        let path="ceiling_proposed_context_lineage_r1.json"
        var sidecar=try Data(contentsOf:root.appendingPathComponent(path));sidecar[0]^=1
        try sidecar.write(to:scratch.appendingPathComponent(path))
        XCTAssertThrowsError(try Native29CeilingRampDiagnosticContext.load(rootURL:scratch)) {
            XCTAssertEqual($0 as? Native29DiagnosticContextError,.identityMismatch(path))
        }
    }
    func testCancelledContextDoesNotReadClosure() async throws {
        let root=try input("NATIVE29_CEILING_PACKAGE")
        let t=Task { withUnsafeCurrentTask{$0?.cancel()};return try Native29CeilingRampDiagnosticContext.load(rootURL:root) }
        do{_=try await t.value;XCTFail("cancelled load") }catch{XCTAssertTrue(error is CancellationError)}
    }
    @MainActor private final class Files:RangeAssetLoading {
        let root:URL,resources:[String:RangeBakedResource],authority:RangeSourceRampWeightAuthority
        var bytes:[String:Data]=[:],withheld:String?,attempted:[String]=[]
        init(root:URL,resources:[RangeBakedResource],authority:RangeSourceRampWeightAuthority){self.root=root;self.resources=Dictionary(uniqueKeysWithValues:resources.map{($0.id,$0)});self.authority=authority}
        func load(resourceID:String) async throws {
            // Same explicit authority check as the new child loader factory,
            // before payload path or package open; old loaders are untouched.
            try authority.requirePermittedResources([resourceID]);attempted.append(resourceID)
            guard withheld != resourceID,let r=resources[resourceID] else{throw RangeSourceRampWeightError.invalid("withheld")}
            if r.sourceRampWeightMips != nil { bytes[resourceID]=try RangeSourceRampWeightPackage(root:root).readPayload(resource:r) }
            else {let url=try Native29DiagnosticContext.safeResourceURL(rootURL:root,path:r.path);try Native29DiagnosticContext.verifyFile(url,id:r.id,expected:r.sha256);bytes[resourceID]=try Data(contentsOf:url)}
        }
        func release(resourceID:String){bytes[resourceID]=nil}
    }
    @MainActor func testRegisteredObservedSlotsAdmissionAndTicketIsolation() throws {
        let root = try input("NATIVE29_CEILING_PACKAGE")
        let context = try Native29CeilingRampDiagnosticContext.load(rootURL: root)
        let m = context.source.visualManifest, a = context.sourceRampWeightAuthority, c = context.rampCohort
        let composed = try context.cameraComposedRampAuthority.prepare(manifest: context.cameraComposedAssets)
        let receipt = "2a9fc67cff08c8528012b4722e2e273bce13d2245342cf59f72095a6b5142caf"
        let expected: [RangeRampSlotExpectation] = (0..<3).map { i in
            .init(observation:.init(path:"/Prototype",materialName:"slot_000\(i)_Pass23_CeilingTimber_\(i)__\(i)",localIndex:i),sourceSlot:UInt32(i),materialID:"mat-ceilingtimber1-rampweight-slot\(i)-r1")
        }
        XCTAssertEqual(c.slotExpectations, expected); XCTAssertEqual(composed.slotExpectations, expected)
        XCTAssertNoThrow(try c.requireNativeSlotMapping()); XCTAssertNoThrow(try composed.requireNativeSlotMapping())
        XCTAssertTrue(a.revision.contains(receipt)); XCTAssertTrue(a.revision.contains("nativeImportedNormalV1"))
        XCTAssertTrue(a.revision.contains(c.model.sha256)); XCTAssertNotEqual(a.revision, "ceiling-ramp-v1|raw")
        XCTAssertNotEqual(c.preparationIdentity, composed.preparationIdentity)
        XCTAssertEqual(c.model.id, "model-ceilingtimber1-rampweight-r1-7715e034f91e28fe")
        XCTAssertEqual(c.model.path, "models/ceilingtimber1-rampweight-r1/prototype-7715e034f91e28fe.ceiling-atlas.usdz")
        XCTAssertEqual(c.model.sha256, "8e4edbdc62dd000792952cc4971b471bdb3ae5059fd2c2e24a4b1bf682614df3")
        XCTAssertEqual(c.materials, composed.materials); XCTAssertEqual(c.resources, composed.resources); XCTAssertEqual(c.model, composed.model)
        let observed = expected.map(\.observation)
        XCTAssertEqual(try RangeSourceRampWeightSlotContract.match([observed[2],observed[0],observed[1]],expected:expected),[expected[2].materialID,expected[0].materialID,expected[1].materialID])
        for wrong in [RangeRampSlotObservation(path:"/Prototype/slot_0",materialName:observed[0].materialName,localIndex:0),.init(path:"/Prototype",materialName:"wrong",localIndex:0),.init(path:"/Prototype",materialName:observed[0].materialName,localIndex:1)] {
            XCTAssertThrowsError(try RangeSourceRampWeightSlotContract.match([wrong,observed[1],observed[2]],expected:expected))
        }
        for invalid in [[observed[0],observed[0],observed[2]],Array(observed.dropLast()),observed+[observed[0]]] {
            XCTAssertThrowsError(try RangeSourceRampWeightSlotContract.match(invalid,expected:expected))
        }
        let old = RangeSourceRampWeightAuthority(revision:"ceiling-ramp-v1|raw",manifestSHA256:a.manifestSHA256,physicsSHA256:a.physicsSHA256,contractSHA256:a.contractSHA256,closureSHA256:a.closureSHA256,admittedManifest:m,materialClosureDigests:a.materialClosureDigests,selectedLOD:a.selectedLOD,slotExpectations:[],permittedResourceIDs:a.permittedResourceIDs)
        let oldCohort = try old.prepare(manifest:m)
        XCTAssertThrowsError(try oldCohort.requireNativeSlotMapping())
        XCTAssertNotEqual(c.preparationIdentity,oldCohort.preparationIdentity)
        XCTAssertNotEqual(c.variantIdentity,oldCohort.variantIdentity)
        let admission = RangeSourceRampWeightLoadAdmission(manifest:m,authority:a)
        XCTAssertEqual(try admission.prepared.get(),c)
        for id in c.requiredResourceIDs { XCTAssertNoThrow(try admission.requireResource(id)) }
        let excluded = try XCTUnwrap(Set(m.resources.map(\.id)).subtracting(context.permit.runtimeResourceIDs).sorted().first)
        XCTAssertThrowsError(try admission.requireResource(excluded))
        XCTAssertThrowsError(try RangeSourceRampWeightLoadAdmission(manifest:m,authority:nil).requireResource(c.model.id))
        let stripped = copy(m,materials:m.materials.filter{$0.sourceRampWeight==nil})
        XCTAssertThrowsError(try RangeSourceRampWeightLoadAdmission(manifest:stripped,authority:a).requireResource(c.model.id))
        let legacyAdmission = RangeSourceRampWeightLoadAdmission(manifest:stripped,authority:nil)
        XCTAssertNil(try legacyAdmission.prepared.get())
        XCTAssertThrowsError(try m.validated())
        try autoreleasepool {
            let raw = try Data(contentsOf:root.appendingPathComponent("mobile_manifest.json"),options:.mappedIfSafe)
            XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedAssetManifest.self,from:raw))
        }
        var oldState=RangeSourceRampWeightPreparation(),state=RangeSourceRampWeightPreparation()
        let previous=try XCTUnwrap(oldState.begin(identity:oldCohort.preparationIdentity,modelResourceID:c.model.id,materialIDs:c.materialIDs,mapIDs:c.mapResourceIDs,residentIDs:c.requiredResourceIDs))
        let current=try XCTUnwrap(state.begin(identity:c.preparationIdentity,modelResourceID:c.model.id,materialIDs:c.materialIDs,mapIDs:c.mapResourceIDs,residentIDs:c.requiredResourceIDs))
        XCTAssertThrowsError(try state.requireCurrent(previous,residentIDs:c.requiredResourceIDs))
        XCTAssertFalse(state.publish(previous,materialIDs:c.materialIDs,residentIDs:c.requiredResourceIDs))
        for id in c.requiredResourceIDs {
            XCTAssertThrowsError(try c.requireLeases(c.requiredResourceIDs.subtracting([id])))
            XCTAssertFalse(state.publish(current,materialIDs:c.materialIDs,residentIDs:c.requiredResourceIDs.subtracting([id])))
        }
        XCTAssertTrue(state.publish(current,materialIDs:c.materialIDs,residentIDs:c.requiredResourceIDs))
        XCTAssertEqual(state.retire(dependingOn:c.model.id),[current]) // P/B to Quality retirement.
        let resumed=try XCTUnwrap(state.begin(identity:c.preparationIdentity,modelResourceID:c.model.id,materialIDs:c.materialIDs,mapIDs:c.mapResourceIDs,residentIDs:c.requiredResourceIDs))
        XCTAssertNotEqual(resumed.generation,current.generation)
        XCTAssertFalse(state.publish(current,materialIDs:c.materialIDs,residentIDs:c.requiredResourceIDs))
        XCTAssertTrue(state.publish(resumed,materialIDs:c.materialIDs,residentIDs:c.requiredResourceIDs))
        let other=try XCTUnwrap(state.begin(identity:composed.preparationIdentity,modelResourceID:c.model.id,materialIDs:c.materialIDs,mapIDs:c.mapResourceIDs,residentIDs:c.requiredResourceIDs))
        XCTAssertNotEqual(other,resumed); XCTAssertFalse(state.isReady(other))
        let qualifiedRoot=try input("NATIVE29_CEILING_QUALIFIED_RESULT")
        let authorityData=try Data(contentsOf:qualifiedRoot.appendingPathComponent("AUTHORITY.json"))
        let materialsData=try Data(contentsOf:qualifiedRoot.appendingPathComponent("MATERIALS.json"))
        XCTAssertEqual(RangeCanonicalWire.sha256Hex(authorityData),"899f866cf8a7cc9433e5e1c5de5f6fcbbf85892cd5adcd246aef2bb449a79c88")
        XCTAssertEqual(RangeCanonicalWire.sha256Hex(materialsData),"b1c8a29604cfcd9abd0b663fd97db382744b0df8782d0bb2024de76956d8bf7e")
        let qualified=(try JSONSerialization.jsonObject(with:authorityData)as! [String:Any])["detail"]as! [String:Any]
        XCTAssertEqual(c.variantIdentity,qualified["variantIdentity"]as? String)
        XCTAssertEqual(c.model.id,qualified["modelID"]as? String)
        XCTAssertEqual(c.materials.map(\.id),qualified["materialIDs"]as? [String])
        XCTAssertEqual(c.requiredResourceIDs.sorted(),qualified["resourceIDs"]as? [String])
        let materialRows=((try JSONSerialization.jsonObject(with:materialsData)as! [String:Any])["detail"]as! [String:Any])["rows"]as! [[String:Any]]
        for i in c.materials.indices {
            var u=try RangeSourceRampWeightUniforms(binding:c.materials[i].sourceRampWeight!)
            let words=withUnsafeBytes(of:&u){Array($0.bindMemory(to:UInt32.self))}
            XCTAssertEqual(words,(materialRows[i]["uniformBits"]as! [NSNumber]).map(\.uint32Value))
        }
        let report:[String:Any] = ["rawPreparationIdentity":c.preparationIdentity,"composedPreparationIdentity":composed.preparationIdentity,"oldEmptyPreparationIdentity":oldCohort.preparationIdentity,"variantIdentity":c.variantIdentity,"qualifiedRenderedVariant":qualified["variantIdentity"]!,"exactSlots":expected.map{["path":$0.observation.path,"name":$0.observation.materialName,"localIndex":$0.observation.localIndex,"sourceSlot":$0.sourceSlot,"materialID":$0.materialID]as[String:Any]},"requiredIDs":c.requiredResourceIDs.sorted(),"permitCount":context.permit.runtimeResourceIDs.count,"nativeInvocations":0,"scope":"Genuine context and actual load admission seam; no UIKit or native re-execution. Existing whole replay/Quality data retained unchanged."]
        let output=try input("NATIVE29_CEILING_SLOT_OUTPUT")
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output,options:.withoutOverwriting)
    }
    @MainActor func testActualChildContextReplayPermitAndAtomicLifecycle() async throws {
        let root=try input("NATIVE29_CEILING_PACKAGE"),context=try Native29CeilingRampDiagnosticContext.load(rootURL:root)
        let m=context.source.visualManifest,c=context.rampCohort,composed=context.cameraComposedAssets,a=context.sourceRampWeightAuthority
        XCTAssertEqual(context.permit.runtimeResourceIDs.count,1003);XCTAssertEqual(context.permit.pendingApprovalCount,33)
        XCTAssertEqual(context.source.physicsSHA256,Native29RangeSourceContext.physicsSHA256)
        let observed: [RangeRampSlotExpectation] = (0..<3).map { i in
            .init(observation:.init(path:"/Prototype",materialName:"slot_000\(i)_Pass23_CeilingTimber_\(i)__\(i)",localIndex:i),sourceSlot:UInt32(i),materialID:"mat-ceilingtimber1-rampweight-slot\(i)-r1")
        }
        XCTAssertEqual(c.slotExpectations,observed,"Exact compiled import observation; no traversal fallback")
        XCTAssertNoThrow(try c.requireNativeSlotMapping())
        XCTAssertEqual(c.materials.count,3);XCTAssertEqual(c.resources.count,3);XCTAssertEqual(c.requiredResourceIDs.count,4)
        XCTAssertEqual(c.model.estimatedDecodedBytes+c.resources.reduce(0){$0+$1.estimatedDecodedBytes},40_793_886)
        XCTAssertThrowsError(try m.validated());XCTAssertThrowsError(try RangeResidencyPlanner(assets:m))
        let raw=try Data(contentsOf:root.appendingPathComponent("mobile_manifest.json"),options:.mappedIfSafe)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedAssetManifest.self,from:raw))
        let forged=JSONDecoder();forged.userInfo[RangeSourceRampWeightManifestPermit.decoderKey]=true
        XCTAssertThrowsError(try forged.decode(RangeBakedAssetManifest.self,from:raw))
        XCTAssertNoThrow(try m.validated(sourceRampWeightAuthority:a))
        // Camera composition can be value-identical for this actual parent.
        // Distinct preparation identity does not imply different manifest bytes.
        let composedCohort = try context.cameraComposedRampAuthority.prepare(manifest:composed)
        XCTAssertNotEqual(c.preparationIdentity,composedCohort.preparationIdentity)
        var changedCameras = composed.cameraPresets
        let camera = try XCTUnwrap(changedCameras.first)
        changedCameras[0] = .init(id:camera.id,family:camera.family,targetID:camera.targetID,
            positionRealityKit:camera.positionRealityKit,lookAtRealityKit:camera.lookAtRealityKit,
            upRealityKit:camera.upRealityKit,verticalFOVDegrees:camera.verticalFOVDegrees+0.125,
            nearMeters:camera.nearMeters,farMeters:camera.farMeters,cellIDs:camera.cellIDs,lightingDependencies:camera.lightingDependencies)
        let alteredCamera = copy(composed,cameras:changedCameras)
        XCTAssertThrowsError(try a.prepare(manifest:alteredCamera))
        XCTAssertThrowsError(try context.cameraComposedRampAuthority.prepare(manifest:alteredCamera))
        let forbidden=Set(m.resources.map(\.id)).subtracting(context.permit.runtimeResourceIDs)
        XCTAssertFalse(forbidden.isEmpty)
        let explicitScope=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("ceiling_structural_vs_permitted_r2.json"))) as! [String:Any]
        let excluded=Set(explicitScope["inheritedExcludedDependencyIDs"] as! [String]);XCTAssertEqual(excluded.count,84)
        XCTAssertTrue(excluded.isSubset(of:forbidden));for id in excluded{XCTAssertThrowsError(try a.requirePermittedResources([id]))}
        let loader=Files(root:root,resources:m.resources,authority:a)
        do{try await loader.load(resourceID:excluded.sorted()[0]);XCTFail("excluded read")}catch{}
        XCTAssertTrue(loader.attempted.isEmpty)
        let parent=try Native29Bunker12DiagnosticContext.load(rootURL:input("NATIVE29_BUNKER12_PACKAGE")),before=parent.cameraComposedAssets
        XCTAssertEqual(Array(m.resources.prefix(before.resources.count)),before.resources)
        XCTAssertEqual(Array(m.materials.prefix(before.materials.count)),before.materials)
        XCTAssertEqual(m.cells,parent.source.visualManifest.cells);XCTAssertEqual(m.cameraPresets,parent.source.visualManifest.cameraPresets)
        XCTAssertEqual(m.wholeCandidateReconciliationV28,before.wholeCandidateReconciliationV28)
        XCTAssertEqual(context.staticFixtureModels,parent.staticFixtureModels);XCTAssertEqual(context.ballFixtureModel,parent.ballFixtureModel)
        XCTAssertEqual(context.planterFixtureModels,parent.planterFixtureModels);XCTAssertEqual(context.chairFixtureModels,parent.chairFixtureModels)
        XCTAssertEqual(context.mulchFixtureModels,parent.mulchFixtureModels);XCTAssertEqual(context.bunkerFixtureModels,parent.bunkerFixtureModels)
        XCTAssertEqual(context.sourceImageGradeAuthority.materialClosureDigests,parent.sourceImageGradeAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceNormalMapAuthority.materialClosureDigests,parent.sourceNormalMapAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceFourImagePBRAuthority.materialClosureDigests,parent.sourceFourImagePBRAuthority.materialClosureDigests)
        XCTAssertEqual(context.mulchLinearDiagnosticAuthority.materialClosureDigests,parent.mulchLinearDiagnosticAuthority.materialClosureDigests)
        XCTAssertEqual(context.sourceBunkerAuthority.materialClosureDigests,parent.sourceBunkerAuthority.materialClosureDigests)
        let protoID="prototype-7715e034f91e28fe",ownerID="obj-pass23-veranda-ceilingboards-2362"
        let p=try XCTUnwrap(m.prototypes.first{$0.id==protoID}),oldP=try XCTUnwrap(before.prototypes.first{$0.id==protoID})
        XCTAssertEqual(p.lods.filter{$0.id != a.selectedLOD.id},oldP.lods);XCTAssertEqual(p.materialBindings,oldP.materialBindings)
        XCTAssertEqual(p.lodMaterialBindings.filter{$0.key != a.selectedLOD.id},oldP.lodMaterialBindings)
        for i in c.materials.indices {
            var mats=m.materials;let index=try XCTUnwrap(mats.firstIndex{$0.id==c.materials[i].id})
            var j=try object(mats[index]) as! [String:Any],binding=j["sourceRampWeight"] as! [String:Any],models=binding["models"] as! [[String:Any]]
            models[0]["sourceCarrierSHA256"]=String(repeating:"0",count:64);binding["models"]=models;j["sourceRampWeight"]=binding
            mats[index]=try JSONDecoder().decode(RangeBakedMaterial.self,from:JSONSerialization.data(withJSONObject:j))
            XCTAssertThrowsError(try a.prepare(manifest:copy(m,materials:mats)))
        }
        for mutation in ["slot","quality","domain","owner"] {
            var ps=m.prototypes,cs=m.cells
            if mutation=="owner" {
                let ci=try XCTUnwrap(cs.firstIndex{$0.instances.contains{$0.id==ownerID}})
                let cell=cs[ci];cs[ci]=RangeBakedCell(id:cell.id,boundsMinimum:cell.boundsMinimum,boundsMaximum:cell.boundsMaximum,instances:cell.instances.filter{$0.id != ownerID},isGlobal:cell.isGlobal)
            }else{
                let pi=try XCTUnwrap(ps.firstIndex{$0.id==protoID});var j=try object(ps[pi]) as! [String:Any]
                if mutation=="slot"{var slots=j["lodMaterialBindings"] as! [String:[String:String]];slots[a.selectedLOD.id]?["slot1"]=c.materials[0].id;j["lodMaterialBindings"]=slots}
                else{var ls=j["lods"] as! [[String:Any]];let li=ls.firstIndex{$0["id"] as? String==a.selectedLOD.id}!;if mutation=="quality"{ls[li]["profileIDs"]=["quality"]}else{ls[li]["maxProjectedPixels"]=2906};j["lods"]=ls}
                ps[pi]=try JSONDecoder().decode(RangeBakedPrototype.self,from:JSONSerialization.data(withJSONObject:j))
            }
            XCTAssertThrowsError(try a.prepare(manifest:copy(m,prototypes:ps,cells:cs)),mutation)
        }
        let target=try XCTUnwrap(context.source.sceneManifest.targets.first{$0.id=="blue"}),viewport=try RangeViewport(widthPoints:874,heightPoints:402,scale:3)
        var replays:[[String:Any]]=[],remaining:[[String:Any]]=[];var retainedSamples:[RangeCameraSample]=[]
        for(camera,name)in[(RangeSimulationCamera.tee,"tee"),(.overhead,"overhead")]{
            let samples=try RangeCameraPathBuilder.samples(playback:nil,target:target,scene:context.source.sceneManifest,assets:composed,camera:camera,viewport:viewport)
            if name=="overhead"{retainedSamples=samples}
            XCTAssertEqual(samples,try RangeCameraPathBuilder.samples(playback:nil,target:target,scene:parent.source.sceneManifest,assets:before,camera:camera,viewport:viewport))
            for profile in ["performance","balanced","quality"]{
                var pa=try RangeResidencyPlanner(assets:before,sourceImageGradeAuthority:parent.cameraComposedAuthority,sourceNormalMapAuthority:parent.cameraComposedNormalAuthority,sourceFourImagePBRAuthority:parent.cameraComposedFourImageAuthority,mulchLinearDiagnosticAuthority:parent.cameraComposedMulchAuthority,sourceBunkerAuthority:parent.cameraComposedBunkerAuthority)
                var pb=try RangeResidencyPlanner(assets:composed,sourceImageGradeAuthority:context.cameraComposedAuthority,sourceNormalMapAuthority:context.cameraComposedNormalAuthority,sourceFourImagePBRAuthority:context.cameraComposedFourImageAuthority,mulchLinearDiagnosticAuthority:context.cameraComposedMulchAuthority,sourceBunkerAuthority:context.cameraComposedBunkerAuthority,sourceRampWeightAuthority:context.cameraComposedRampAuthority)
                let ra=RangeLODObservationTests.Recorder(),rb=RangeLODObservationTests.Recorder();pa.lodDiagnosticObserver={ra.append($0)};pb.lodDiagnosticObserver={rb.append($0)}
                let x=try pa.diagnosticReplayCurrentOwners(samples:samples,currentTimeSeconds:0,profileID:profile,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:before.roleScopedShadowSelection)
                let y=try pb.diagnosticReplayCurrentOwners(samples:samples,currentTimeSeconds:0,profileID:profile,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:composed.roleScopedShadowSelection)
                let ar=ra.rows.sorted{$0.instanceID<$1.instanceID},br=rb.rows.sorted{$0.instanceID<$1.instanceID}
                XCTAssertEqual(x.expectedOwnerCount,y.expectedOwnerCount);XCTAssertEqual(x.resourceCellIDs,y.resourceCellIDs)
                XCTAssertEqual(ar.filter{$0.prototypeID != protoID},br.filter{$0.prototypeID != protoID})
                let old=ar.filter{$0.instanceID==ownerID},new=br.filter{$0.instanceID==ownerID};XCTAssertEqual(new.count,1)
                var ordinary="whole Quality transaction unexecuted"
                if profile=="quality"{XCTAssertEqual(ar,br);XCTAssertEqual(x.errorCount,y.errorCount)}else{
                    XCTAssertEqual(x.errorCount-y.errorCount,1);XCTAssertNil(new[0].error);XCTAssertEqual(new[0].selectedLOD?.id,a.selectedLOD.id)
                    do{_=try pb.update(samples:samples,currentTimeSeconds:0,profileID:profile,residentResourceIDs:[],nowSeconds:0,forestShadowPolicy:.init(enabled:false),roleScopedShadowSelection:composed.roleScopedShadowSelection);XCTFail("whole scene unexpectedly ready")}catch{ordinary=String(describing:error)}
                }
                let families=Set(br.filter{$0.error != nil}.map(\.prototypeID)).count
                replays.append(["camera":name,"profile":profile,"before":try object(x),"after":try object(y),"beforeAffected":try object(old),"afterAffected":try object(new),"remainingFamilyCount":families,"unrelatedExact":true,"ordinaryPlan":ordinary])
                if profile=="performance"{remaining.append(["camera":name,"rows":try object(br.filter{$0.error != nil})])}
                print("Ceiling \(name) \(profile): \(x.errorCount) -> \(y.errorCount), \(families) remaining families")
            }
        }
        // Isolated CPU fixture uses the actual production planner/coordinator.
        // Its authorities are visibly test-only, never returned by the context.
        var cells=m.cells.map{RangeBakedCell(id:$0.id,boundsMinimum:$0.boundsMinimum,boundsMaximum:$0.boundsMaximum,instances:$0.instances.filter{$0.id==ownerID},isGlobal:true)}
        // Retained Bunker authority requires its twelve source owners. Keep
        // those exact identities/transforms in a TEST-ONLY out-of-view cell,
        // clearing only their diagnostic visibility relations. They must not
        // enter this isolated transaction (asserted by its exact four IDs).
        let bunkerOwnerIDs = Set(m.materials.compactMap(\.sourceBunker).flatMap { $0.models.map(\.ownerID) })
        let parked = m.cells.flatMap(\.instances).filter { bunkerOwnerIDs.contains($0.id) }.map {
            RangeBakedInstance(id:$0.id,prototypeID:$0.prototypeID,transformColumnMajor:$0.transformColumnMajor,
                lodID:$0.lodID,sourceRandom:$0.sourceRandom,visibilityCellIDs:nil,lodTransformColumnMajorOverrides:$0.lodTransformColumnMajorOverrides)
        }
        XCTAssertEqual(parked.count,12)
        cells.append(.init(id:"TEST-ONLY-unselected-authority-owners",boundsMinimum:.init(1_000_000,1_000_000,1_000_000),boundsMaximum:.init(1_000_001,1_000_001,1_000_001),instances:parked,isGlobal:false))
        let isolated=copy(composed,cells:cells,isolated:true)
        XCTAssertThrowsError(try a.prepare(manifest:isolated))
        let testRamp=RangeSourceRampWeightAuthority(revision:"TEST-ONLY-isolated-ceiling",manifestSHA256:a.manifestSHA256,physicsSHA256:a.physicsSHA256,contractSHA256:a.contractSHA256,closureSHA256:a.closureSHA256,admittedManifest:isolated,materialClosureDigests:a.materialClosureDigests,selectedLOD:a.selectedLOD,slotExpectations:c.slotExpectations,permittedResourceIDs:a.permittedResourceIDs)
        let g=context.sourceImageGradeAuthority,n=context.sourceNormalMapAuthority,f=context.sourceFourImagePBRAuthority,u=context.mulchLinearDiagnosticAuthority,b=context.sourceBunkerAuthority
        var planner=try RangeResidencyPlanner(assets:isolated,
            sourceImageGradeAuthority:.init(revision:"TEST-ONLY",manifestSHA256:g.manifestSHA256,physicsSHA256:g.physicsSHA256,contractSHA256:g.contractSHA256,closureSHA256:g.closureSHA256,admittedManifest:isolated,materialClosureDigests:g.materialClosureDigests),
            sourceNormalMapAuthority:.init(revision:"TEST-ONLY",manifestSHA256:n.manifestSHA256,physicsSHA256:n.physicsSHA256,contractSHA256:n.contractSHA256,closureSHA256:n.closureSHA256,sourceObservationSHA256:n.sourceObservationSHA256,sourceJoinSHA256:n.sourceJoinSHA256,admittedManifest:isolated,materialClosureDigests:n.materialClosureDigests),
            sourceFourImagePBRAuthority:.init(revision:"TEST-ONLY",manifestSHA256:f.manifestSHA256,physicsSHA256:f.physicsSHA256,contractSHA256:f.contractSHA256,closureSHA256:f.closureSHA256,sourceObservationSHA256:f.sourceObservationSHA256,sourceJoinSHA256:f.sourceJoinSHA256,admittedManifest:isolated,materialClosureDigests:f.materialClosureDigests),
            mulchLinearDiagnosticAuthority:.init(revision:"TEST-ONLY",manifestSHA256:u.manifestSHA256,physicsSHA256:u.physicsSHA256,contractSHA256:u.contractSHA256,closureSHA256:u.closureSHA256,sourceObservationSHA256:u.sourceObservationSHA256,sourceJoinSHA256:u.sourceJoinSHA256,sourceConfigurationSHA256:u.sourceConfigurationSHA256,admittedManifest:isolated,materialClosureDigests:u.materialClosureDigests),
            sourceBunkerAuthority:.init(revision:"TEST-ONLY",manifestSHA256:b.manifestSHA256,physicsSHA256:b.physicsSHA256,contractSHA256:b.contractSHA256,closureSHA256:b.closureSHA256,admittedManifest:isolated,materialClosureDigests:b.materialClosureDigests),sourceRampWeightAuthority:testRamp)
        let expected=c.requiredResourceIDs,coordinator=RangeResidencyCoordinator(loader:loader)
        func decision(_ profile:String,_ resident:Set<String>,_ t:Double)throws->RangeResidencyDecision{try planner.update(samples:retainedSamples,currentTimeSeconds:0,profileID:profile,residentResourceIDs:resident,nowSeconds:t,forestShadowPolicy:.init(enabled:false))}
        let first=try decision("performance",[],0);XCTAssertEqual(first.requiredResourceIDs,expected)
        let lease=try await coordinator.reconcile(first);XCTAssertTrue(lease.ready);XCTAssertEqual(Set(loader.bytes.keys),expected)
        let retainedBytes=loader.bytes.values.reduce(0){$0+$1.count};XCTAssertEqual(retainedBytes,35_460_266)
        XCTAssertTrue(coordinator.commitRendered(generation:lease.generation,resourceIDs:expected));coordinator.cancel();XCTAssertTrue(loader.bytes.isEmpty)
        for id in expected.sorted(){loader.withheld=id;do{_=try await coordinator.reconcile(first);XCTFail("missing \(id)")}catch{};coordinator.cancel();XCTAssertTrue(loader.bytes.isEmpty)}
        let quality=try decision("quality",[],10);XCTAssertTrue(quality.requiredResourceIDs.isDisjoint(with:expected))
        loader.withheld=c.resources[0].id;let q=try await coordinator.reconcile(quality);XCTAssertTrue(q.ready)
        XCTAssertFalse(coordinator.commitRendered(generation:lease.generation,resourceIDs:expected));coordinator.cancel()
        for id in quality.requiredResourceIDs{loader.withheld=id;do{_=try await coordinator.reconcile(quality);XCTFail("Q missing \(id)")}catch{};coordinator.cancel()}
        loader.withheld=quality.requiredResourceIDs.sorted()[0];let second=try decision("balanced",[],20);XCTAssertEqual(second.requiredResourceIDs,expected)
        let secondLease=try await coordinator.reconcile(second);XCTAssertTrue(secondLease.ready);coordinator.cancel();XCTAssertTrue(loader.bytes.isEmpty)
        let report:[String:Any]=["schema":"Native29.Ceiling.ActualFixture.v1","replays":replays,"remainingFailures":remaining,"consumedIDs":expected.sorted(),"qualityRequiredIDs":quality.requiredResourceIDs.sorted(),"cpuRetainedFileBytes":retainedBytes,"logicalBytes":40_793_886,"runtimePermitCount":1003,"excludedStructuralCandidates":84,"contextClosurePathCountIncludingStreams":context.runtimeResourceCount,"descriptorCountedPlusStreamBytes":context.runtimeResourceBytes,"nativeSlotMappingObserved":true,"nativeSlotMappingReceipt":"2a9fc67cff08c8528012b4722e2e273bce13d2245342cf59f72095a6b5142caf","nativeInvocations":0,"all33Pending":true,"wholeSceneReady":false,"scope":"Per-owner real chooser replay plus isolated production planner/coordinator CPU file leases; not whole Quality, UIKit, native residency or appearance admission."]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:input("NATIVE29_CEILING_OUTPUT"),options:.withoutOverwriting)
    }
}
#endif
