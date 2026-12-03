// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29Static17DiagnosticTests: XCTestCase {
    private func input(_ key: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[key] else {
            if ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_REQUIRE"] == "1" {
                throw NSError(domain: "Static17 required fixture missing", code: 1, userInfo: [NSLocalizedDescriptionKey: key])
            }
            throw XCTSkip("Static17 external fixture missing: \(key)")
        }
        return URL(fileURLWithPath: path)
    }

    func testPinnedBoundaryRejectsNonFileOldPairAndChangedContract() throws {
        XCTAssertThrowsError(try Native29Static17DiagnosticContext.load(rootURL: URL(string: "fixture:/missing")!)) {
            XCTAssertEqual($0 as? Native29RangeSourceContextError, .missingRoot)
        }
        let root = try input("NATIVE29_STATIC17_PACKAGE")
        let data = try Data(contentsOf: root.appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29Static17DiagnosticContext.decodePinnedPermit(data))
        var damaged = data; damaged[damaged.count - 1] ^= 1
        XCTAssertThrowsError(try Native29Static17DiagnosticContext.decodePinnedPermit(damaged))
        XCTAssertThrowsError(try Native29SourceImageGrade31DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Combined71DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Combined65DiagnosticContext.decodePinnedPermit(data))
        for key in ["NATIVE29_GRADE31_PACKAGE", "NATIVE29_DIAGNOSTIC_PACKAGE"] {
            XCTAssertThrowsError(try Native29Static17DiagnosticContext.load(rootURL: input(key)))
        }
    }
    private func hash(_ data: Data) -> String { RangeCanonicalWire.sha256Hex(data) }
    private func object<T: Encodable>(_ value: T) throws -> Any {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try JSONSerialization.jsonObject(with: e.encode(value))
    }
    private struct Change: Decodable {
        let prototypeID: String; let newPBLOD: RangeBakedLODVariant
        let oldQualityLOD: RangeBakedLODVariant; let newPBMaterialBindings: [String: String]
        let newResourceIDs: [String]; let ownerIDs: [String]
    }
    private struct Fixture: Decodable { let changes: [Change] }
    private func replacing(_ m: RangeBakedAssetManifest, cells: [RangeBakedCell]? = nil, cameras: [RangeBakedCameraPreset]? = nil, isolated: Bool = false) -> RangeBakedAssetManifest {
        .init(schemaVersion: m.schemaVersion, sceneID: m.sceneID, source: m.source,
            nativeToOPSCalibration: m.nativeToOPSCalibration, visualCoordinateSystem: m.visualCoordinateSystem,
            metersPerUnit: m.metersPerUnit, axisTransformApplied: m.axisTransformApplied, resources: m.resources,
            materials: m.materials, prototypes: m.prototypes, cells: cells ?? m.cells,
            globalCellIDs: isolated ? (cells ?? []).map(\.id) : m.globalCellIDs,
            profiles: m.profiles, cameraPresets: cameras ?? (isolated ? [] : m.cameraPresets), anchorsOPS: m.anchorsOPS,
            physicsScenePath: m.physicsScenePath, attribution: m.attribution,
            lighting: isolated ? nil : m.lighting, roleScopedShadowSelection: isolated ? nil : m.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: isolated ? nil : m.wholeCandidateReconciliationV28)
    }

    func testSourceReceiptMismatchAndSymlinkFailBeforeManifestRead() throws {
        let root = try input("NATIVE29_STATIC17_PACKAGE")
        let scratch = try Native29TestScratch.makeDirectory(prefix: "static17-negative")
        let contract = try Data(contentsOf: root.appendingPathComponent("diagnostic_contract.json"))
        let names = ["static17_producer_closure.json", "static17_producer_pair.json", "static17_resource_closure.json",
                     "static17_slot_join.json", "static17_binding_payload.json", "static17_fixture_inputs.json", "static17_source_batch.json"]
        for (index, missing) in names.enumerated() {
            let folder = scratch.appendingPathComponent(String(index))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try contract.write(to: folder.appendingPathComponent("diagnostic_contract.json"))
            for path in names.prefix(index) {
                try Data(contentsOf: root.appendingPathComponent(path)).write(to: folder.appendingPathComponent(path))
            }
            XCTAssertThrowsError(try Native29Static17DiagnosticContext.load(rootURL: folder))
            var damaged = try Data(contentsOf: root.appendingPathComponent(missing)); damaged[0] ^= 1
            try damaged.write(to: folder.appendingPathComponent(missing))
            XCTAssertThrowsError(try Native29Static17DiagnosticContext.load(rootURL: folder)) {
                XCTAssertEqual($0 as? Native29DiagnosticContextError, .identityMismatch(missing))
            }
        }
        let link = scratch.appendingPathComponent("linked-root")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try Native29Static17DiagnosticContext.load(rootURL: link)) {
            XCTAssertEqual($0 as? Native29DiagnosticContextError, .unsafeRuntimePath("mobile_manifest.json"))
        }
    }

    func testCancelledLoadDoesNotBeginClosureReads() async throws {
        let root = try input("NATIVE29_STATIC17_PACKAGE")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try Native29Static17DiagnosticContext.load(rootURL: root)
        }
        do { _ = try await task.value; XCTFail("Cancelled context load accepted") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
    @MainActor private final class FileLoader: RangeAssetLoading {
        let root: URL; let resources: [String: RangeBakedResource]
        var payloads: [String: Data] = [:]
        var withheld: String?
        init(root: URL, resources: [RangeBakedResource]) { self.root = root; self.resources = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }) }
        func load(resourceID: String) async throws {
            guard withheld != resourceID, let resource = resources[resourceID] else { throw RangeSourceImageGradeError.missingLease(resourceID) }
            let path = try Native29DiagnosticContext.safeResourceURL(rootURL: root, path: resource.path)
            try Native29DiagnosticContext.verifyFile(path, id: resourceID, expected: resource.sha256)
            payloads[resourceID] = try Data(contentsOf: path)
        }
        func release(resourceID: String) { payloads[resourceID] = nil }
    }


    @MainActor func testActualPairSelectionsBindingsProjectedDomainAndResourceLifecycle() async throws {
        let root = try input("NATIVE29_STATIC17_PACKAGE")
        let context = try Native29Static17DiagnosticContext.load(rootURL: root)
        XCTAssertEqual(context.runtimeResourceCount, 861)
        XCTAssertEqual(context.runtimeResourceBytes, 4_223_764_542) // Descriptor-counted inherited counter, not unique disk/GPU bytes.
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 954)
        XCTAssertEqual(context.permit.pendingApprovalCount, 33)
        let m = context.source.visualManifest, composed = context.cameraComposedAssets
        XCTAssertThrowsError(try context.permit.validate(manifest: m, actualManifestSHA256: context.source.visualManifestSHA256,
            actualPhysicsSHA256: context.source.physicsSHA256))
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: m))
        let rawBindings = try context.sourceImageGradeAuthority.prepare(manifest: m)
        XCTAssertEqual(rawBindings.count, 3)
        XCTAssertThrowsError(try context.cameraComposedAuthority.prepare(manifest: replacing(composed, cameras: Array(composed.cameraPresets.dropFirst()))))
        let fixtureData = try Data(contentsOf: root.appendingPathComponent("static17_fixture_inputs.json"))
        XCTAssertEqual(hash(fixtureData), "06af1297647381d179fbf0971094f9394c274bb1c9012ed36cf8b7ae37279c0f")
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData)
        let familyIDs = Set(fixture.changes.map(\.prototypeID)), ownerIDs = Set(fixture.changes.flatMap(\.ownerIDs))
        let expected = Set(fixture.changes.flatMap(\.newResourceIDs))
        XCTAssertEqual(familyIDs.count, 17); XCTAssertEqual(ownerIDs.count, 24); XCTAssertEqual(expected.count, 34)
        let beforeContext = try Native29SourceImageGrade31DiagnosticContext.load(rootURL: input("NATIVE29_GRADE31_PACKAGE"))
        let before = beforeContext.cameraComposedAssets
        XCTAssertThrowsError(try beforeContext.sourceImageGradeAuthority.prepare(manifest: m))
        XCTAssertThrowsError(try context.sourceImageGradeAuthority.prepare(manifest: beforeContext.source.visualManifest))
        XCTAssertEqual(Array(m.resources.prefix(before.resources.count)), before.resources)
        XCTAssertEqual(Array(m.materials.prefix(before.materials.count)), before.materials)
        XCTAssertEqual(m.cells, before.cells); XCTAssertEqual(m.cameraPresets, before.cameraPresets)
        XCTAssertEqual(m.wholeCandidateReconciliationV28, before.wholeCandidateReconciliationV28)
        let resources = Dictionary(uniqueKeysWithValues: m.resources.map { ($0.id, $0) })
        let materials = Dictionary(uniqueKeysWithValues: m.materials.map { ($0.id, $0) })
        let oldPrototypes = Dictionary(uniqueKeysWithValues: before.prototypes.map { ($0.id, $0) })
        XCTAssertEqual(context.staticFixtureModels.count, 17)
        XCTAssertTrue(Set(context.staticFixtureModels.keys).isDisjoint(with: rawBindings.values.flatMap { $0.binding.models.map(\.modelResourceID) }))
        var bindingRows: [[String: Any]] = [], slotCount = 0
        for change in fixture.changes {
            let prototype = try XCTUnwrap(m.prototypes.first { $0.id == change.prototypeID })
            let prior = try XCTUnwrap(oldPrototypes[change.prototypeID])
            XCTAssertEqual(prototype.lods, prior.lods + [change.newPBLOD])
            XCTAssertEqual(prototype.materialBindings, prior.materialBindings)
            XCTAssertEqual(prototype.lodMaterialBindings.filter { $0.key != "static-normal-pb-r1" }, prior.lodMaterialBindings)
            let plan = try XCTUnwrap(context.staticFixtureModels[change.newPBLOD.resourceID])
            XCTAssertEqual(plan.materialBindings, change.newPBMaterialBindings)
            XCTAssertEqual(plan.prototypeID, change.prototypeID); XCTAssertEqual(plan.lodID, "static-normal-pb-r1")
            let model = try XCTUnwrap(resources[change.newPBLOD.resourceID])
            XCTAssertNil(model.auxiliaryUV0); XCTAssertNil(model.roofFrame)
            XCTAssertEqual(model.estimatedDecodedBytes, Int64(change.newPBLOD.triangleCount * 3 * 84))
            var consumed = Set<String>()
            for (_, id) in plan.materialBindings {
                slotCount += 1
                let material = try XCTUnwrap(materials[id])
                XCTAssertEqual(material.mode, .pbr); XCTAssertNil(material.shaderRecipeID); XCTAssertNil(material.shaderContractID)
                XCTAssertNil(material.sourceImageGrade); XCTAssertNil(material.sourceCoordinateContract)
                XCTAssertEqual(Set(material.mapResourceIDs.keys), ["normalResourceID"])
                XCTAssertTrue(material.scalarParameters.values.allSatisfy(\.isFinite))
                consumed.formUnion(rangeConsumedResourceIDs(for: material))
            }
            XCTAssertEqual(consumed, plan.mapResourceIDs); XCTAssertEqual(consumed.count, 1)
            for id in consumed {
                let texture = try XCTUnwrap(resources[id])
                XCTAssertEqual(texture.format, "image/png"); XCTAssertEqual(texture.semantic, "normal")
                XCTAssertEqual(texture.colorSpace, "Non-Color"); XCTAssertEqual(texture.textureDecode, RangeTextureDecodePolicy())
                XCTAssertEqual(texture.width, 512); XCTAssertEqual(texture.height, 512); XCTAssertEqual(texture.mipLevels, 10)
                XCTAssertEqual(texture.estimatedDecodedBytes, 1_398_100)
                let key = try RangeTextureDecodeContract.contentKey(for: texture)
                XCTAssertTrue(key.decodeOptions.contains("compression=none"))
                XCTAssertNoThrow(try RangeTextureDecodeContract.validateImportedTexture(texture, width: 512, height: 512, mipLevels: 10, pixelFormat: "rgba8Unorm"))
                XCTAssertThrowsError(try RangeTextureDecodeContract.validateImportedTexture(texture, width: 512, height: 512, mipLevels: 1, pixelFormat: "rgba8Unorm"))
            }
            bindingRows.append(["prototypeID": prototype.id, "modelID": model.id, "slots": plan.materialBindings,
                "maps": plan.mapResourceIDs.sorted(), "modelDeclaredPayloadBytes": model.estimatedDecodedBytes])
        }
        XCTAssertEqual(slotCount, 25)
        XCTAssertEqual(expected.intersection(context.permit.runtimeResourceIDs), expected)
        let target = try XCTUnwrap(context.source.sceneManifest.targets.first { $0.id == "blue" })
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        var replayRows: [[String: Any]] = []
        for (camera, name, errors) in [(RangeSimulationCamera.tee, "tee", 322), (.overhead, "overhead", 323)] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: context.source.sceneManifest,
                assets: composed, camera: camera, viewport: viewport)
            XCTAssertEqual(samples, try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: beforeContext.source.sceneManifest,
                assets: before, camera: camera, viewport: viewport))
            for profile in ["performance", "balanced", "quality"] {
                func replay(_ assets: RangeBakedAssetManifest, _ authority: RangeSourceImageGradeAuthority) throws -> (RangeLODDiagnosticReplay, [RangeLODDiagnosticObservation]) {
                    var planner = try RangeResidencyPlanner(assets: assets, sourceImageGradeAuthority: authority)
                    let recorder = RangeLODObservationTests.Recorder(); planner.lodDiagnosticRequestID = "static17|\(name)|\(profile)|blue|874x402@3|time0"
                    planner.lodDiagnosticObserver = { recorder.append($0) }
                    let result = try planner.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0, profileID: profile,
                        allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false), roleScopedShadowSelection: assets.roleScopedShadowSelection)
                    return (result, recorder.rows.sorted { $0.instanceID < $1.instanceID })
                }
                let (a, ar) = try replay(before, beforeContext.cameraComposedAuthority)
                let (b, br) = try replay(composed, context.cameraComposedAuthority)
                XCTAssertEqual(a.expectedOwnerCount, b.expectedOwnerCount); XCTAssertEqual(a.resourceCellIDs, b.resourceCellIDs)
                let old = ar.filter { familyIDs.contains($0.prototypeID) }, new = br.filter { familyIDs.contains($0.prototypeID) }
                XCTAssertEqual(Set(new.map(\.instanceID)), ownerIDs); XCTAssertEqual(new.count, 24)
                XCTAssertEqual(ar.filter { !familyIDs.contains($0.prototypeID) }, br.filter { !familyIDs.contains($0.prototypeID) })
                XCTAssertEqual(new.reduce(0) { $0 + ($1.selectedLOD?.triangleCount ?? 0) }, 4_312)
                for (x, y) in zip(old, new) {
                    XCTAssertNil(y.error)
                    if profile == "quality" { XCTAssertEqual(x, y) }
                    else {
                        XCTAssertEqual(x.error, "noCompatibleSourceHero(\"\(x.instanceID)\")")
                        XCTAssertEqual(y.selectedLOD?.id, "static-normal-pb-r1")
                    }
                }
                var ordinary = "not executed for Quality"
                if profile != "quality" {
                    XCTAssertEqual(a.errorCount - b.errorCount, 24); XCTAssertEqual(b.errorCount, errors)
                    var planner = try RangeResidencyPlanner(assets: composed, sourceImageGradeAuthority: context.cameraComposedAuthority)
                    do {
                        _ = try planner.update(samples: samples, currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                            allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false), roleScopedShadowSelection: composed.roleScopedShadowSelection)
                        XCTFail("Whole request must retain independent failures")
                    } catch { guard case RangeResidencyPlannerError.noCompatibleSourceHero = error else { throw error }; ordinary = String(describing: error) }
                } else { XCTAssertEqual(a.errorCount, b.errorCount) }
                replayRows.append(["camera": name, "profile": profile, "before": try object(a), "after": try object(b),
                    "beforeAffected": try object(old), "afterAffected": try object(new), "unrelatedExactEqual": true, "ordinaryPlan": ordinary])
                print("Static17 \(name) \(profile): \(a.errorCount) -> \(b.errorCount); 24 owners, 4312 selected triangles")
            }
        }
        let cells = m.cells.map { RangeBakedCell(id: $0.id, boundsMinimum: $0.boundsMinimum, boundsMaximum: $0.boundsMaximum,
            instances: $0.instances.filter { familyIDs.contains($0.prototypeID) }, isGlobal: true) }
        let isolated = replacing(m, cells: cells, isolated: true)
        XCTAssertThrowsError(try context.sourceImageGradeAuthority.prepare(manifest: isolated))
        let fixtureAuthority = RangeSourceImageGradeAuthority(revision: "test-only-isolated-static17", manifestSHA256: context.source.visualManifestSHA256,
            physicsSHA256: context.source.physicsSHA256, contractSHA256: context.diagnosticContractSHA256,
            closureSHA256: Native29Static17DiagnosticContext.producerClosureSHA256, admittedManifest: isolated,
            materialClosureDigests: context.sourceImageGradeAuthority.materialClosureDigests)
        var leaseRows: [[String: Any]] = [], projectionRows: [[String: Any]] = []
        for profile in ["performance", "balanced"] {
            var planner = try RangeResidencyPlanner(assets: isolated, sourceImageGradeAuthority: fixtureAuthority)
            let decision = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
            XCTAssertEqual(decision.requiredResourceIDs, expected); XCTAssertEqual(decision.admittedResourceIDs, expected)
            XCTAssertEqual(decision.selectedLODByInstance.count, 24); XCTAssertFalse(decision.movementLeaseReady)
            let loader = FileLoader(root: root, resources: m.resources)
            let actual = RangeResidencyCoordinator(loader: loader), lease = try await actual.reconcile(decision)
            XCTAssertTrue(lease.ready); XCTAssertEqual(lease.residentResourceIDs, expected); XCTAssertEqual(Set(loader.payloads.keys), expected)
            let ready = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: expected, nowSeconds: 1,
                allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
            XCTAssertTrue(ready.movementLeaseReady)
            leaseRows.append(["profile": profile, "required": expected.sorted(), "admitted": decision.admittedResourceIDs.sorted(),
                "hostFileLeases": lease.residentResourceIDs.sorted(), "retainedFileBytes": loader.payloads.values.reduce(0) { $0 + $1.count },
                "profileLimits": try object(XCTUnwrap(m.profiles.first { $0.id == profile })), "selectedLODByInstance": decision.selectedLODByInstance])
            XCTAssertTrue(actual.commitRendered(generation: lease.generation, resourceIDs: expected))
            actual.cancel(); XCTAssertTrue(loader.payloads.isEmpty)
            XCTAssertFalse(actual.commitRendered(generation: lease.generation, resourceIDs: expected))
            for missing in expected.sorted() {
                let partial = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: expected.subtracting([missing]), nowSeconds: 2,
                    allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
                XCTAssertFalse(partial.movementLeaseReady, missing)
                loader.withheld = missing
                do { _ = try await actual.reconcile(decision); XCTFail("Withheld dependency accepted: \(missing)") } catch { }
                actual.cancel(); XCTAssertTrue(loader.payloads.isEmpty)
            }
            // This is an isolated chooser-domain fixture, not another scene/view
            // performance sweep. Actual production projection is observed over
            // subpixel through above-1024 footprints; source image fidelity is
            // not inferred from eligibility at those sizes.
            let recorder = RangeLODObservationTests.Recorder()
            planner.lodDiagnosticObserver = { recorder.append($0) }
            for height in [0.0001, 1, 32, 256, 100_000_000] {
                let sample = RangeCameraSample(timeSeconds: 0, positionRealityKit: Vector3D(0, 100, 1000),
                    lookAtRealityKit: Vector3D(0, 0, 0), upRealityKit: Vector3D(0, 1, 0), verticalFOVDegrees: 60,
                    aspect: 2, nearMeters: 0.01, farMeters: 100_000, viewportHeightPixels: height, cellIDs: cells.map(\.id))
                let replay = try planner.diagnosticReplayCurrentOwners(samples: [sample], currentTimeSeconds: 0, profileID: profile,
                    forestShadowPolicy: .init(enabled: false))
                XCTAssertEqual(replay.errorCount, 0); XCTAssertEqual(replay.visitedOwnerCount, 24)
            }
            for id in ownerIDs {
                let rows = recorder.rows.filter { $0.instanceID == id }
                XCTAssertEqual(rows.count, 5)
                XCTAssertTrue(rows.allSatisfy { $0.selectedLOD?.id == "static-normal-pb-r1" })
                let pixels = rows.compactMap(\.rawProjectedPixels)
                XCTAssertEqual(pixels.count, 5); XCTAssertLessThan(try XCTUnwrap(pixels.min()), 1)
                XCTAssertGreaterThan(try XCTUnwrap(pixels.max()), 1024)
            }
            projectionRows.append(["profile": profile, "rows": try object(recorder.rows)])
        }
        // Actual shared byte verifier rejects changed payloads without editing
        // the sealed package. Each of the 34 selected descriptors is exercised.
        let scratch = try Native29TestScratch.makeDirectory(prefix: "static17-payload-negative")
        for id in expected.sorted() {
            let resource = try XCTUnwrap(resources[id]), url = scratch.appendingPathComponent(id)
            XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(url, id: id, expected: resource.sha256))
            var bytes = try Data(contentsOf: root.appendingPathComponent(resource.path)); bytes[0] ^= 1
            try bytes.write(to: url)
            XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(url, id: id, expected: resource.sha256))
        }
        let report: [String: Any] = ["schema": "Native29.Static17.ActualFixtures.v1", "bindings": bindingRows,
            "replays": replayRows, "leases": leaseRows, "isolatedProjectedDomain": projectionRows,
            "runtimeUniquePathCount": context.runtimeResourceCount, "runtimeDescriptorCountedBytes": context.runtimeResourceBytes,
            "productionAdmitted": false, "quality": "Original LOD/model/material records and observed choices unchanged.",
            "scope": "Actual static replay and isolated production chooser/coordinator CPU file leases; no successful whole-scene plan, native GPU residency, whole UIKit loader execution, source appearance or phone admission."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: input("NATIVE29_STATIC17_OUTPUT"), options: .atomic)
    }
}
#endif
