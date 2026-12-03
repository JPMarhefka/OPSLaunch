// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29Bunker12DiagnosticTests: XCTestCase {
    private func input(_ key: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[key] else {
            if ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_REQUIRE"] == "1" {
                throw NSError(domain: "Bunker12 required fixture missing", code: 1, userInfo: [NSLocalizedDescriptionKey: key])
            }
            throw XCTSkip("Bunker12 external fixture missing: \(key)")
        }
        return URL(fileURLWithPath: path)
    }

    func testPinnedBoundaryRejectsNonFileOldPairAndChangedContract() throws {
        XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.load(rootURL: URL(string: "fixture:/missing")!)) {
            XCTAssertEqual($0 as? Native29RangeSourceContextError, .missingRoot)
        }
        let root = try input("NATIVE29_BUNKER12_PACKAGE")
        let data = try Data(contentsOf: root.appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29Bunker12DiagnosticContext.decodePinnedPermit(data))
        var damaged = data; damaged[damaged.count - 1] ^= 1
        XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.decodePinnedPermit(damaged))
        XCTAssertThrowsError(try Native29ChairTableDiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Ball92DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Static17DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29SourceImageGrade31DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Combined71DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Combined65DiagnosticContext.decodePinnedPermit(data))
        for key in ["NATIVE29_MULCH6_PACKAGE", "NATIVE29_CHAIR4_PACKAGE", "NATIVE29_BALL92_PACKAGE", "NATIVE29_STATIC17_PACKAGE", "NATIVE29_GRADE31_PACKAGE", "NATIVE29_DIAGNOSTIC_PACKAGE"] {
            XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.load(rootURL: input(key)))
        }
    }
    private func hash(_ data: Data) -> String { RangeCanonicalWire.sha256Hex(data) }
    private func object<T: Encodable>(_ value: T) throws -> Any {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try JSONSerialization.jsonObject(with: e.encode(value))
    }
    private struct ExpectedPB: Decodable { let lodID: String; let modelResourceID: String; let slot0MaterialID: String; let recursiveResourceIDs: [String] }
    private struct Fixture: Decodable { let prototypeID: String; let ownerIDs: [String]; let expectedPB: ExpectedPB }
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
        let root = try input("NATIVE29_BUNKER12_PACKAGE")
        let scratch = try Native29TestScratch.makeDirectory(prefix: "bunker12-negative")
        let contract = try Data(contentsOf: root.appendingPathComponent("diagnostic_contract.json"))
        let names = ["bunker12_records.json", "bunker12_exact_delta.json", "bunker12_lineage.json",
                     "bunker12_resource_closure.json", "bunker12_pair.json", "bunker12_source_maprange.json"]
        for (index, missing) in names.enumerated() {
            let folder = scratch.appendingPathComponent(String(index))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try contract.write(to: folder.appendingPathComponent("diagnostic_contract.json"))
            for path in names.prefix(index) {
                try Data(contentsOf: root.appendingPathComponent(path)).write(to: folder.appendingPathComponent(path))
            }
            XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.load(rootURL: folder))
            var damaged = try Data(contentsOf: root.appendingPathComponent(missing)); damaged[0] ^= 1
            try damaged.write(to: folder.appendingPathComponent(missing))
            XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.load(rootURL: folder)) {
                XCTAssertEqual($0 as? Native29DiagnosticContextError, .identityMismatch(missing))
            }
        }
        let link = scratch.appendingPathComponent("linked-root")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try Native29Bunker12DiagnosticContext.load(rootURL: link)) {
            XCTAssertEqual($0 as? Native29DiagnosticContextError, .unsafeRuntimePath("mobile_manifest.json"))
        }
    }

    func testCancelledLoadDoesNotBeginClosureReads() async throws {
        let root = try input("NATIVE29_BUNKER12_PACKAGE")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try Native29Bunker12DiagnosticContext.load(rootURL: root)
        }
        do { _ = try await task.value; XCTFail("Cancelled context load accepted") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
    private func assertMutationRejections(context: Native29Bunker12DiagnosticContext, manifest: RangeBakedAssetManifest) throws {
        let encoded = try JSONEncoder().encode(manifest)
        let original = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        func rejected(_ mutate: (inout [String: Any]) -> Void) throws {
            try autoreleasepool {
                var value = original; mutate(&value)
                let data = try JSONSerialization.data(withJSONObject: value)
                let changed: RangeBakedAssetManifest
                do { changed = try JSONDecoder().decode(RangeBakedAssetManifest.self, from: data) }
                catch let error as RangeSourceBunkerError {
                    // The real typed manifest decoder validates this new family.
                    // Invalid cost/AO fields can fail before capability comparison.
                    print("Bunker12 mutation rejected by strict decoder: \(error)")
                    return
                }
                XCTAssertNotEqual(changed, manifest, "Mutation must survive typed decoding")
                XCTAssertThrowsError(try context.mulchLinearDiagnosticAuthority.prepare(manifest: changed))
                XCTAssertThrowsError(try context.sourceBunkerAuthority.prepare(manifest: changed))
                XCTAssertThrowsError(try context.sourceFourImagePBRAuthority.prepare(manifest: changed))
                XCTAssertThrowsError(try context.sourceNormalMapAuthority.prepare(manifest: changed))
                XCTAssertThrowsError(try context.sourceImageGradeAuthority.prepare(manifest: changed))
            }
        }
        try rejected { value in
            var ps = value["prototypes"] as! [[String: Any]]; let i = ps.firstIndex { $0["id"] as? String == "prototype-127b015a0354e97c" }!
            var all = ps[i]["lodMaterialBindings"] as! [String: [String: String]]
            all["source-frame-bunker-pb-v1"] = ["slot0": "mat-bunker-sand-0003"]
            ps[i]["lodMaterialBindings"] = all; value["prototypes"] = ps
        }
        try rejected { value in
            var rs = value["resources"] as! [[String: Any]]; let i = rs.firstIndex { $0["id"] as? String == "model-bunker-source-frame-v1-127b015a0354e97c" }!
            rs[i]["estimatedDecodedBytes"] = 1; value["resources"] = rs
        }
        try rejected { value in
            var ps = value["prototypes"] as! [[String: Any]]; let i = ps.firstIndex { $0["id"] as? String == "prototype-127b015a0354e97c" }!
            var lods = ps[i]["lods"] as! [[String: Any]]; let l = lods.firstIndex { $0["id"] as? String == "source-frame-bunker-pb-v1" }!
            lods[l]["profileIDs"] = ["performance", "balanced", "quality"]; ps[i]["lods"] = lods; value["prototypes"] = ps
        }
        try rejected { value in
            var rs = value["resources"] as! [[String: Any]]; let i = rs.firstIndex { ($0["id"] as? String)?.hasPrefix("tex-bunker-source-v1-normal-") == true }!
            var policy = rs[i]["suppliedTextureMips"] as! [String: Any]
            var preparation = policy["preparation"] as! [String: Any]
            preparation["sourceArraySHA256"] = String(repeating: "0", count: 64); policy["preparation"] = preparation
            rs[i]["suppliedTextureMips"] = policy; value["resources"] = rs
        }
        for key in ["clamp", "ao"] {
            try rejected { value in
                var materials = value["materials"] as! [[String: Any]]
                let index = materials.firstIndex { $0["sourceBunker"] != nil }!
                var binding = materials[index]["sourceBunker"] as! [String: Any]
                if key == "clamp" {
                    var policy = binding["mapRangePolicy"] as! [String: Any]; policy["clamp"] = [false, true]; binding["mapRangePolicy"] = policy
                } else {
                    var ao = binding["aoIdentity"] as! [String: Any]; ao["factorLinked"] = true; binding["aoIdentity"] = ao
                }
                materials[index]["sourceBunker"] = binding; value["materials"] = materials
            }
        }
        try rejected { value in
            var resources = value["resources"] as! [[String: Any]]
            resources[0]["estimatedDecodedBytes"] = (resources[0]["estimatedDecodedBytes"] as! NSNumber).int64Value + 1
            value["resources"] = resources
        }
    }

    @MainActor private final class FileLoader: RangeAssetLoading {
        let root: URL; let resources: [String: RangeBakedResource]
        var payloads: [String: Data] = [:]
        var withheld: String?
        var bunker: RangeResolvedSourceBunkerMaterial?
        init(root: URL, resources: [RangeBakedResource]) { self.root = root; self.resources = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }) }
        func load(resourceID: String) async throws {
            guard withheld != resourceID, let resource = resources[resourceID] else { throw RangeSourceImageGradeError.missingLease(resourceID) }
            let path = try Native29DiagnosticContext.safeResourceURL(rootURL: root, path: resource.path)
            try Native29DiagnosticContext.verifyFile(path, id: resourceID, expected: resource.sha256)
            let bytes = try Data(contentsOf: path)
            if resource.suppliedTextureMips != nil { try RangeSuppliedTextureContract.validatePayload(bytes, resource: resource) }
            if resource.format == RangeSourceBunkerFrame.format {
                let frame = try XCTUnwrap(bunker).decodeFrame(bytes, modelResourceID: resourceID)
                XCTAssertEqual(frame.cornerCount, resource.triangleCount * 3)
            }
            payloads[resourceID] = bytes
        }
        func release(resourceID: String) { payloads[resourceID] = nil }
    }


    private func familyTriangleCount(_ r: RangeBakedResource) -> Int { r.triangleCount }

    @MainActor func testActualPairSelectionsBindingsProjectedDomainAndResourceLifecycle() async throws {
        let root = try input("NATIVE29_BUNKER12_PACKAGE")
        let context = try Native29Bunker12DiagnosticContext.load(rootURL: root)
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 999)
        XCTAssertEqual(context.permit.pendingApprovalCount, 33)
        let m = context.source.visualManifest, composed = context.cameraComposedAssets
        XCTAssertThrowsError(try context.permit.validate(manifest: m, actualManifestSHA256: context.source.visualManifestSHA256,
            actualPhysicsSHA256: context.source.physicsSHA256))
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: m))
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: m, sourceImageGradeAuthority: context.sourceImageGradeAuthority,
            sourceNormalMapAuthority: context.sourceNormalMapAuthority)) { XCTAssertEqual($0 as? RangeSourceFourImageError, .missingAuthority) }
        let grades = try context.sourceImageGradeAuthority.prepare(manifest: m)
        let normals = try context.sourceNormalMapAuthority.prepare(manifest: m)
        let four = try context.sourceFourImagePBRAuthority.prepare(manifest: m)
        let mulch = try context.mulchLinearDiagnosticAuthority.prepare(manifest: m)
        let bunker = try context.sourceBunkerAuthority.prepare(manifest: m)
        XCTAssertEqual(bunker.count, 1)
        XCTAssertEqual(mulch.count, 1)
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: m, sourceImageGradeAuthority: context.sourceImageGradeAuthority,
            sourceNormalMapAuthority: context.sourceNormalMapAuthority, sourceFourImagePBRAuthority: context.sourceFourImagePBRAuthority)) { XCTAssertEqual($0 as? RangeMulchLinearDiagnosticError, .missingAuthority) }
        XCTAssertEqual(grades.count, 3); XCTAssertEqual(normals.count, 1); XCTAssertEqual(four.count, 7)
        let alteredCamera = replacing(composed, cameras: Array(composed.cameraPresets.dropFirst()))
        XCTAssertThrowsError(try context.cameraComposedAuthority.prepare(manifest: alteredCamera))
        XCTAssertThrowsError(try context.cameraComposedNormalAuthority.prepare(manifest: alteredCamera))
        XCTAssertThrowsError(try context.cameraComposedFourImageAuthority.prepare(manifest: alteredCamera))
        XCTAssertThrowsError(try context.cameraComposedMulchAuthority.prepare(manifest: alteredCamera))
        XCTAssertThrowsError(try context.cameraComposedBunkerAuthority.prepare(manifest: alteredCamera))
        let fixtures = context.bunkerFixtureModels
        let familyIDs = Set(fixtures.values.map(\.prototypeID))
        let ownerIDs = Set(m.cells.flatMap(\.instances).filter { familyIDs.contains($0.prototypeID) }.map(\.id))
        let expected = Set(fixtures.keys).union(fixtures.values.flatMap(\.mapResourceIDs))
        XCTAssertEqual(ownerIDs.count, 12); XCTAssertEqual(familyIDs.count, 12); XCTAssertEqual(expected.count, 16)
        let beforeContext = try Native29Mulch6DiagnosticContext.load(rootURL: input("NATIVE29_MULCH6_PACKAGE"))
        let before = beforeContext.cameraComposedAssets
        XCTAssertThrowsError(try beforeContext.sourceImageGradeAuthority.prepare(manifest: m))
        XCTAssertThrowsError(try beforeContext.sourceNormalMapAuthority.prepare(manifest: m))
        XCTAssertThrowsError(try context.sourceImageGradeAuthority.prepare(manifest: beforeContext.source.visualManifest))
        XCTAssertThrowsError(try context.sourceNormalMapAuthority.prepare(manifest: beforeContext.source.visualManifest))
        XCTAssertThrowsError(try context.sourceFourImagePBRAuthority.prepare(manifest: beforeContext.source.visualManifest))
        XCTAssertEqual(Array(m.resources.prefix(before.resources.count)), before.resources)
        XCTAssertEqual(Array(m.materials.prefix(before.materials.count)), before.materials)
        XCTAssertEqual(m.cells, before.cells); XCTAssertEqual(m.cameraPresets, before.cameraPresets)
        XCTAssertEqual(m.wholeCandidateReconciliationV28, before.wholeCandidateReconciliationV28)
        XCTAssertEqual(context.staticFixtureModels, beforeContext.staticFixtureModels)
        XCTAssertEqual(context.ballFixtureModel, beforeContext.ballFixtureModel)
        XCTAssertEqual(context.runtimeResourceCount, beforeContext.runtimeResourceCount + 16)
        XCTAssertEqual(context.runtimeResourceBytes, beforeContext.runtimeResourceBytes + 47_590_576) // Descriptor-counted, not allocation.
        let oldGrades = try beforeContext.sourceImageGradeAuthority.prepare(manifest: beforeContext.source.visualManifest)
        for (id, value) in grades { XCTAssertEqual(value.binding, oldGrades[id]?.binding); XCTAssertEqual(value.canonicalBytes, oldGrades[id]?.canonicalBytes) }
        XCTAssertEqual(context.sourceImageGradeAuthority.materialClosureDigests, beforeContext.sourceImageGradeAuthority.materialClosureDigests)
        let oldNormal = try beforeContext.sourceNormalMapAuthority.prepare(manifest: beforeContext.source.visualManifest)
        XCTAssertEqual(normals[Native29Ball92DiagnosticContext.ballMaterialID]?.canonicalBytes, oldNormal[Native29Ball92DiagnosticContext.ballMaterialID]?.canonicalBytes)
        let oldFour = try beforeContext.sourceFourImagePBRAuthority.prepare(manifest: beforeContext.source.visualManifest)
        XCTAssertEqual(oldFour.count, 7)
        for (id, value) in oldFour { XCTAssertEqual(four[id]?.canonicalBytes, value.canonicalBytes) }
        XCTAssertEqual(context.planterFixtureModels, beforeContext.planterFixtureModels)
        XCTAssertEqual(context.chairFixtureModels, beforeContext.chairFixtureModels)
        XCTAssertThrowsError(try beforeContext.sourceFourImagePBRAuthority.prepare(manifest: m))
        XCTAssertEqual(context.mulchFixtureModels, beforeContext.mulchFixtureModels)
        let oldMulch = try beforeContext.mulchLinearDiagnosticAuthority.prepare(manifest: beforeContext.source.visualManifest)
        XCTAssertEqual(mulch.keys.sorted(), oldMulch.keys.sorted())
        for (id, value) in oldMulch { XCTAssertEqual(mulch[id]?.canonicalBytes, value.canonicalBytes) }
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: m, sourceImageGradeAuthority: context.sourceImageGradeAuthority,
            sourceNormalMapAuthority: context.sourceNormalMapAuthority, sourceFourImagePBRAuthority: context.sourceFourImagePBRAuthority,
            mulchLinearDiagnosticAuthority: context.mulchLinearDiagnosticAuthority)) { XCTAssertEqual($0 as? RangeSourceBunkerError, .missingAuthority) }
        try assertMutationRejections(context: context, manifest: m)
        let resources = Dictionary(uniqueKeysWithValues: m.resources.map { ($0.id, $0) })
        XCTAssertEqual(expected.reduce(Int64(0)) { $0 + (resources[$1]?.estimatedDecodedBytes ?? 0) }, 47_588_656)
        var unusedOriginalMaps = Set<String>()
        for (id, f) in fixtures {
            let original = try XCTUnwrap(before.prototypes.first { $0.id == f.prototypeID })
            let revised = try XCTUnwrap(m.prototypes.first { $0.id == f.prototypeID })
            XCTAssertEqual(revised.lods.filter { $0.id != f.lodID }, original.lods)
            XCTAssertEqual(revised.materialBindings, original.materialBindings)
            XCTAssertEqual(revised.lodMaterialBindings.filter { $0.key != f.lodID }, original.lodMaterialBindings)
            let oldModel = try XCTUnwrap(resources[original.lods[0].resourceID]), newModel = try XCTUnwrap(resources[id])
            XCTAssertNotEqual(oldModel.path, newModel.path); XCTAssertNotEqual(oldModel.sha256, newModel.sha256)
            XCTAssertEqual(newModel.format, RangeSourceBunkerFrame.format)
            XCTAssertEqual(newModel.estimatedDecodedBytes, Int64(familyTriangleCount(newModel) * 3 * 116))
            XCTAssertEqual(newModel.submissionCount, oldModel.submissionCount)
            for oldID in original.materialBindings.values {
                let mat = try XCTUnwrap(m.materials.first { $0.id == oldID }); unusedOriginalMaps.formUnion(rangeConsumedResourceIDs(for: mat))
            }
            let material = try XCTUnwrap(bunker[f.materialBindings["slot0"]!])
            XCTAssertEqual(material.digest, "b604004826e21e302f108b09da51443bfc564fa4f1445844b3cc4cafe1e65255")
            XCTAssertEqual(material.materialClosureDigest, "001a1659faf8e6049dd3e67de0425fa2fad229c4c5d270a655ebd9e96689d28e")
            XCTAssertEqual(material.canonicalBytes.count, 11749); XCTAssertEqual(material.requiredResourceIDs.count, 4)
            XCTAssertEqual(material.modelResourceIDs, Set(fixtures.keys)); XCTAssertEqual(material.requiredResourceIDs, f.mapResourceIDs)
            try material.requireLeases(f.mapResourceIDs)
            for missing in material.requiredResourceIDs { XCTAssertThrowsError(try material.requireLeases(f.mapResourceIDs.subtracting([missing]))) }
            XCTAssertThrowsError(try material.variantIdentity(modelResourceID: oldModel.id))
            XCTAssertNotEqual(try material.variantIdentity(modelResourceID: id), oldModel.id)
        }

        XCTAssertTrue(unusedOriginalMaps.isDisjoint(with: expected)); XCTAssertEqual(unusedOriginalMaps.count, 5)
        XCTAssertEqual(expected.intersection(context.permit.runtimeResourceIDs), expected)
        XCTAssertEqual(try RangeSourceBunkerCanonical.bytes(binding: nil, mapResourceIDs: [:], resourcesByID: [:]), Data())
        let target = try XCTUnwrap(context.source.sceneManifest.targets.first { $0.id == "blue" })
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        var replayRows: [[String: Any]] = []
        var remainingRows: [[String: Any]] = []
        for (camera, name, errors) in [(RangeSimulationCamera.tee, "tee", 198), (.overhead, "overhead", 199)] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: context.source.sceneManifest,
                assets: composed, camera: camera, viewport: viewport)
            XCTAssertEqual(samples, try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: beforeContext.source.sceneManifest,
                assets: before, camera: camera, viewport: viewport))
            for profile in ["performance", "balanced", "quality"] {
                func replay(_ assets: RangeBakedAssetManifest, _ grade: RangeSourceImageGradeAuthority, _ normal: RangeSourceNormalMapAuthority,
                            _ four: RangeSourceFourImagePBRAuthority? = nil, _ mulch: RangeMulchLinearDiagnosticAuthority? = nil, _ bunker: RangeSourceBunkerAuthority? = nil) throws -> (RangeLODDiagnosticReplay, [RangeLODDiagnosticObservation]) {
                    var planner = try RangeResidencyPlanner(assets: assets, sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four, mulchLinearDiagnosticAuthority: mulch, sourceBunkerAuthority: bunker)
                    let recorder = RangeLODObservationTests.Recorder(); planner.lodDiagnosticRequestID = "bunker12|\(name)|\(profile)|blue|874x402@3|time0"
                    planner.lodDiagnosticObserver = { recorder.append($0) }
                    let result = try planner.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0, profileID: profile,
                        allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false), roleScopedShadowSelection: assets.roleScopedShadowSelection)
                    return (result, recorder.rows.sorted { $0.instanceID < $1.instanceID })
                }
                let (a, ar) = try replay(before, beforeContext.cameraComposedAuthority, beforeContext.cameraComposedNormalAuthority, beforeContext.cameraComposedFourImageAuthority, beforeContext.cameraComposedMulchAuthority)
                let (b, br) = try replay(composed, context.cameraComposedAuthority, context.cameraComposedNormalAuthority, context.cameraComposedFourImageAuthority, context.cameraComposedMulchAuthority, context.cameraComposedBunkerAuthority)
                XCTAssertEqual(a.expectedOwnerCount, b.expectedOwnerCount); XCTAssertEqual(a.resourceCellIDs, b.resourceCellIDs)
                let old = ar.filter { familyIDs.contains($0.prototypeID) }, new = br.filter { familyIDs.contains($0.prototypeID) }
                XCTAssertEqual(Set(new.map(\.instanceID)), ownerIDs); XCTAssertEqual(new.count, 12)
                XCTAssertEqual(ar.filter { !familyIDs.contains($0.prototypeID) }, br.filter { !familyIDs.contains($0.prototypeID) })
                XCTAssertEqual(new.reduce(0) { $0 + ($1.selectedLOD?.triangleCount ?? 0) }, 8188)
                for (x, y) in zip(old, new) {
                    XCTAssertNil(y.error)
                    if profile == "quality" { XCTAssertEqual(x, y) }
                    else { XCTAssertEqual(x.error, "noCompatibleSourceHero(\"\(x.instanceID)\")"); XCTAssertEqual(y.selectedLOD?.id, "source-frame-bunker-pb-v1") }
                }
                var ordinary = "not executed for Quality"
                if profile != "quality" {
                    XCTAssertEqual(a.errorCount - b.errorCount, 12); XCTAssertEqual(b.errorCount, errors)
                    XCTAssertEqual(Set(br.filter { $0.error != nil }.map(\.prototypeID)).count, 83)
                    var planner = try RangeResidencyPlanner(assets: composed, sourceImageGradeAuthority: context.cameraComposedAuthority,
                        sourceNormalMapAuthority: context.cameraComposedNormalAuthority, sourceFourImagePBRAuthority: context.cameraComposedFourImageAuthority, mulchLinearDiagnosticAuthority: context.cameraComposedMulchAuthority, sourceBunkerAuthority: context.cameraComposedBunkerAuthority)
                    do {
                        _ = try planner.update(samples: samples, currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                            allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false), roleScopedShadowSelection: composed.roleScopedShadowSelection)
                        XCTFail("Whole request must retain independent failures")
                    } catch { guard case RangeResidencyPlannerError.noCompatibleSourceHero = error else { throw error }; ordinary = String(describing: error) }
                } else { XCTAssertEqual(a.errorCount, b.errorCount) }
                if profile == "performance" {
                    remainingRows.append(["camera": name, "rows": try object(br.filter { $0.error != nil })])
                }
                replayRows.append(["camera": name, "profile": profile, "before": try object(a), "after": try object(b),
                    "beforeAffected": try object(old), "afterAffected": try object(new), "unrelatedExactEqual": true, "ordinaryPlan": ordinary])
                print("Bunker12 \(name) \(profile): \(a.errorCount) -> \(b.errorCount); 12 owners, 8188 selected triangles")
            }
        }
        let cells = m.cells.map { RangeBakedCell(id: $0.id, boundsMinimum: $0.boundsMinimum, boundsMaximum: $0.boundsMaximum,
            instances: $0.instances.filter { familyIDs.contains($0.prototypeID) }, isGlobal: true) }
        let isolated = replacing(m, cells: cells, isolated: true)
        XCTAssertThrowsError(try context.sourceFourImagePBRAuthority.prepare(manifest: isolated))
        XCTAssertThrowsError(try context.mulchLinearDiagnosticAuthority.prepare(manifest: isolated))
        XCTAssertThrowsError(try context.sourceBunkerAuthority.prepare(manifest: isolated))
        let grade = RangeSourceImageGradeAuthority(revision: "test-only-isolated-bunker12", manifestSHA256: context.source.visualManifestSHA256,
            physicsSHA256: context.source.physicsSHA256, contractSHA256: context.diagnosticContractSHA256,
            closureSHA256: Native29Bunker12DiagnosticContext.producerClosureSHA256, admittedManifest: isolated,
            materialClosureDigests: context.sourceImageGradeAuthority.materialClosureDigests)
        let normal = RangeSourceNormalMapAuthority(revision: "test-only-isolated-bunker12", manifestSHA256: context.source.visualManifestSHA256,
            physicsSHA256: context.source.physicsSHA256, contractSHA256: context.diagnosticContractSHA256,
            closureSHA256: Native29Bunker12DiagnosticContext.producerClosureSHA256,
            sourceObservationSHA256: Native29Bunker12DiagnosticContext.sourceObservationSHA256,
            sourceJoinSHA256: Native29Bunker12DiagnosticContext.sourceJoinSHA256, admittedManifest: isolated,
            materialClosureDigests: context.sourceNormalMapAuthority.materialClosureDigests)
        let image = RangeSourceFourImagePBRAuthority(revision: "test-only-isolated-bunker12", manifestSHA256: context.source.visualManifestSHA256,
            physicsSHA256: context.source.physicsSHA256, contractSHA256: context.diagnosticContractSHA256,
            closureSHA256: Native29Bunker12DiagnosticContext.producerClosureSHA256,
            sourceObservationSHA256: context.sourceFourImagePBRAuthority.sourceObservationSHA256,
            sourceJoinSHA256: context.sourceFourImagePBRAuthority.sourceJoinSHA256, admittedManifest: isolated,
            materialClosureDigests: context.sourceFourImagePBRAuthority.materialClosureDigests)
        let mulchAuthority = RangeMulchLinearDiagnosticAuthority(revision: "test-only-isolated-bunker12",
            manifestSHA256: context.source.visualManifestSHA256, physicsSHA256: context.source.physicsSHA256,
            contractSHA256: context.diagnosticContractSHA256, closureSHA256: Native29Bunker12DiagnosticContext.producerClosureSHA256,
            sourceObservationSHA256: Native29Bunker12DiagnosticContext.mulchSourceObservationSHA256,
            sourceJoinSHA256: Native29Bunker12DiagnosticContext.mulchSourceJoinSHA256,
            sourceConfigurationSHA256: Native29Bunker12DiagnosticContext.mulchSourceConfigurationSHA256,
            admittedManifest: isolated, materialClosureDigests: context.mulchLinearDiagnosticAuthority.materialClosureDigests)
        let bunkerAuthority = RangeSourceBunkerAuthority(revision: "test-only-isolated-bunker12",
            manifestSHA256: context.source.visualManifestSHA256, physicsSHA256: context.source.physicsSHA256,
            contractSHA256: context.diagnosticContractSHA256, closureSHA256: Native29Bunker12DiagnosticContext.producerClosureSHA256,
            admittedManifest: isolated, materialClosureDigests: context.sourceBunkerAuthority.materialClosureDigests)
        var leaseRows: [[String: Any]] = [], projectionRows: [[String: Any]] = []
        for profile in ["performance", "balanced"] {
            var planner = try RangeResidencyPlanner(assets: isolated, sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: image, mulchLinearDiagnosticAuthority: mulchAuthority, sourceBunkerAuthority: bunkerAuthority)
            let decision = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
            XCTAssertEqual(decision.requiredResourceIDs, expected); XCTAssertEqual(decision.admittedResourceIDs, expected)
            XCTAssertEqual(decision.selectedLODByInstance.count, 12); XCTAssertFalse(decision.movementLeaseReady)
            let loader = FileLoader(root: root, resources: m.resources)
            loader.bunker = bunker.values.first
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
            loader.withheld = unusedOriginalMaps.first!
            let withoutUnused = try await actual.reconcile(decision)
            XCTAssertTrue(withoutUnused.ready); XCTAssertEqual(Set(loader.payloads.keys), expected)
            actual.cancel(); XCTAssertTrue(loader.payloads.isEmpty)
            for missing in expected.sorted() {
                let partial = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: expected.subtracting([missing]), nowSeconds: 2,
                    allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
                XCTAssertFalse(partial.movementLeaseReady, missing); loader.withheld = missing
                do { _ = try await actual.reconcile(decision); XCTFail("Withheld dependency accepted: \(missing)") } catch { }
                actual.cancel(); XCTAssertTrue(loader.payloads.isEmpty)
            }
            let recorder = RangeLODObservationTests.Recorder(); planner.lodDiagnosticObserver = { recorder.append($0) }
            for height in [0.0001, 1, 32, 256, 100_000_000] {
                let sample = RangeCameraSample(timeSeconds: 0, positionRealityKit: Vector3D(0, 100, 1000),
                    lookAtRealityKit: Vector3D(0, 0, 0), upRealityKit: Vector3D(0, 1, 0), verticalFOVDegrees: 60,
                    aspect: 2, nearMeters: 0.01, farMeters: 100_000, viewportHeightPixels: height, cellIDs: cells.map(\.id))
                let replay = try planner.diagnosticReplayCurrentOwners(samples: [sample], currentTimeSeconds: 0, profileID: profile,
                    forestShadowPolicy: .init(enabled: false))
                XCTAssertEqual(replay.errorCount, 0); XCTAssertEqual(replay.visitedOwnerCount, 12)
            }
            for id in ownerIDs {
                let rows = recorder.rows.filter { $0.instanceID == id }; XCTAssertEqual(rows.count, 5)
                XCTAssertTrue(rows.allSatisfy { $0.selectedLOD?.id == "source-frame-bunker-pb-v1" })
                let pixels = rows.compactMap(\.rawProjectedPixels); XCTAssertEqual(pixels.count, 5)
                XCTAssertLessThan(try XCTUnwrap(pixels.min()), 1); XCTAssertGreaterThan(try XCTUnwrap(pixels.max()), 1024)
            }
            projectionRows.append(["profile": profile, "rows": try object(recorder.rows)])
        }
        // One real isolated coordinator switches P/B -> Q -> P/B. Selected
        // identities, not path aliases, determine dependencies and readiness.
        var switchPlanner = try RangeResidencyPlanner(assets: isolated, sourceImageGradeAuthority: grade,
            sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: image, mulchLinearDiagnosticAuthority: mulchAuthority, sourceBunkerAuthority: bunkerAuthority)
        func decision(_ profile: String, _ resident: Set<String>, _ time: Double) throws -> RangeResidencyDecision {
            try switchPlanner.update(samples: [], currentTimeSeconds: 0, profileID: profile,
                residentResourceIDs: resident, nowSeconds: time, allowCandidateFixedFan: false,
                forestShadowPolicy: .init(enabled: false))
        }
        let switchLoader = FileLoader(root: root, resources: m.resources)
        switchLoader.bunker = bunker.values.first
        let switchCoordinator = RangeResidencyCoordinator(loader: switchLoader)
        let firstPB = try decision("performance", [], 100)
        let firstLease = try await switchCoordinator.reconcile(firstPB)
        XCTAssertTrue(firstLease.ready); XCTAssertEqual(firstPB.requiredResourceIDs, expected)
        XCTAssertTrue(switchCoordinator.commitRendered(generation: firstLease.generation, resourceIDs: firstPB.requiredResourceIDs))
        let quality = try decision("quality", firstLease.residentResourceIDs, 200)
        let oldModelIDs = Set(before.prototypes.filter { familyIDs.contains($0.id) }.flatMap { $0.lods.filter { ($0.profileIDs ?? ["quality"]).contains("quality") }.map(\.resourceID) })
        let qRequired = quality.requiredResourceIDs
        XCTAssertTrue(qRequired.isDisjoint(with: expected)); XCTAssertTrue(unusedOriginalMaps.isSubset(of: qRequired))
        XCTAssertTrue(qRequired.subtracting(unusedOriginalMaps).isSubset(of: oldModelIDs))
        XCTAssertNotEqual(quality.selectedLODByInstance, firstPB.selectedLODByInstance)
        switchLoader.withheld = fixtures.values.first!.mapResourceIDs.sorted().first!
        let qLease = try await switchCoordinator.reconcile(quality)
        XCTAssertTrue(qLease.ready)
        XCTAssertFalse(switchCoordinator.commitRendered(generation: firstLease.generation, resourceIDs: expected))
        XCTAssertTrue(switchCoordinator.commitRendered(generation: qLease.generation, resourceIDs: qRequired))
        switchCoordinator.cancel(); XCTAssertTrue(switchLoader.payloads.isEmpty)
        for missing in unusedOriginalMaps.sorted() {
            switchLoader.withheld = missing
            do { _ = try await switchCoordinator.reconcile(quality); XCTFail("Quality accepted withheld original map") } catch { }
            switchCoordinator.cancel()
        }
        switchLoader.withheld = unusedOriginalMaps.sorted().first!
        let secondPB = try decision("balanced", [], 300)
        let secondLease = try await switchCoordinator.reconcile(secondPB)
        XCTAssertTrue(secondLease.ready); XCTAssertEqual(secondPB.requiredResourceIDs, expected)
        switchCoordinator.cancel(); XCTAssertTrue(switchLoader.payloads.isEmpty)
        let profileSwitch: [String: Any] = ["pbRequired": expected.sorted(), "qualityRequired": qRequired.sorted(),
            "pbModelIDs": fixtures.keys.sorted(), "qualityModelIDs": qRequired.subtracting(unusedOriginalMaps).sorted(),
            "qualityNewMapWithholdReady": true, "qualityOldMapWithholdRejected": true,
            "pbUnusedOldMapWithholdReady": true, "staleCommitRejected": true,
            "scope": "Actual isolated planner/coordinator CPU leases; no whole Quality transaction or immediate physical eviction claim."]
        let scratch = try Native29TestScratch.makeDirectory(prefix: "bunker12-payload-negative")
        for id in expected.sorted() {
            let resource = try XCTUnwrap(resources[id]), url = scratch.appendingPathComponent(id)
            XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(url, id: id, expected: resource.sha256))
            var bytes = try Data(contentsOf: root.appendingPathComponent(resource.path)); bytes[0] ^= 1; try bytes.write(to: url)
            XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(url, id: id, expected: resource.sha256))
            if resource.format == RangeSourceBunkerFrame.format {
                var reads = 0
                let resolved = try XCTUnwrap(bunker.values.first)
                XCTAssertThrowsError(try resolved.readFrame(modelResourceID: id, supportsNativeTransport: false) { reads += 1; return bytes })
                XCTAssertEqual(reads, 0)
                XCTAssertThrowsError(try resolved.decodeFrame(bytes, modelResourceID: id))
            }
            if resource.suppliedTextureMips != nil {
                XCTAssertThrowsError(try RangeSuppliedTextureContract.validatePayload(bytes, resource: resource))
                var reads = 0
                XCTAssertThrowsError(try RangeSuppliedTextureContract.readPayload(resource: resource, iOSMajorVersion: 17) { reads += 1; return bytes })
                XCTAssertEqual(reads, 0)
            }
        }
        let report: [String: Any] = ["schema": "Native29.Bunker12.ActualFixtures.v1", "consumedIDs": expected.sorted(),
            "unusedProvenanceMapIDs": unusedOriginalMaps.sorted(), "unusedProvenanceWithholdDoesNotBlock": true,
            "replays": replayRows, "remainingFailures": remainingRows, "leases": leaseRows, "profileSwitch": profileSwitch, "isolatedProjectedDomain": projectionRows,
            "runtimeUniquePathCount": context.runtimeResourceCount, "runtimeDescriptorCountedBytes": context.runtimeResourceBytes,
            "productionAdmitted": false, "quality": "Original LOD/model/material records and per-owner observed choices unchanged; whole Q transaction not executed.",
            "scope": "Actual static replay and isolated production chooser/coordinator CPU file leases; no successful whole-scene plan, native GPU residency, whole UIKit loader execution, source appearance or phone admission."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: input("NATIVE29_BUNKER12_OUTPUT"), options: .atomic)
    }
}
#endif
