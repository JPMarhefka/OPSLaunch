// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29SourceImageGrade31DiagnosticTests: XCTestCase {
    private func input(_ key: String) throws -> URL {
        guard let p = ProcessInfo.processInfo.environment[key] else { throw XCTSkip("Grade31 external fixture missing: \(key)") }
        return URL(fileURLWithPath: p)
    }
    private func hash(_ data: Data) -> String { RangeCanonicalWire.sha256Hex(data) }
    private func object<T: Encodable>(_ value: T) throws -> Any {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try JSONSerialization.jsonObject(with: e.encode(value))
    }
    private struct Family: Decodable { let prototypeID: String; let modelResourceID: String; let newMaterialID: String; let ownerCount: Int }
    private struct Fixture: Decodable { let families: [Family]; let requiredResourceIDs: [String] }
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
    func testNonFileAndMutatedPermitFailBeforeRuntimeReads() throws {
        XCTAssertThrowsError(try Native29SourceImageGrade31DiagnosticContext.load(rootURL: URL(string: "fixture:/missing")!)) {
            XCTAssertEqual($0 as? Native29RangeSourceContextError, .missingRoot)
        }
        let data = try Data(contentsOf: input("NATIVE29_GRADE31_PACKAGE").appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29SourceImageGrade31DiagnosticContext.decodePinnedPermit(data))
        var damaged = data; damaged[damaged.count - 1] ^= 1
        XCTAssertThrowsError(try Native29SourceImageGrade31DiagnosticContext.decodePinnedPermit(damaged))
        XCTAssertThrowsError(try Native29Combined71DiagnosticContext.decodePinnedPermit(data))
        XCTAssertThrowsError(try Native29Combined65DiagnosticContext.decodePinnedPermit(data))
        for key in ["NATIVE29_COMBINED71_PACKAGE", "NATIVE29_DIAGNOSTIC_PACKAGE"] {
            XCTAssertThrowsError(try Native29SourceImageGrade31DiagnosticContext.load(rootURL: input(key)))
        }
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

    @MainActor func testReviewedPairActualChooserCanonicalBindingsAndThirtyFiveResourceLeases() async throws {
        let root = try input("NATIVE29_GRADE31_PACKAGE")
        let context = try Native29SourceImageGrade31DiagnosticContext.load(rootURL: root)
        XCTAssertEqual(context.runtimeResourceCount, 827)
        XCTAssertEqual(context.runtimeResourceBytes, 4_221_203_533) // inherited descriptor-counted counter, not unique disk/GPU bytes
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 920)
        XCTAssertEqual(context.permit.pendingApprovalCount, 33)
        XCTAssertThrowsError(try context.permit.validate(manifest: context.source.visualManifest,
            actualManifestSHA256: context.source.visualManifestSHA256, actualPhysicsSHA256: context.source.physicsSHA256))
        XCTAssertThrowsError(try RangeResidencyPlanner(assets: context.source.visualManifest)) {
            XCTAssertEqual($0 as? RangeSourceImageGradeError, .missingAuthority)
        }
        let m = context.source.visualManifest, composed = context.cameraComposedAssets
        let rawBindings = try context.sourceImageGradeAuthority.prepare(manifest: m)
        XCTAssertEqual(rawBindings.count, 3)
        // The current exact manifest already carries the native camera rows,
        // so composition may be value-identical. Authority compares values,
        // not object provenance; an actually changed camera remains rejected.
        if m != composed { XCTAssertThrowsError(try context.sourceImageGradeAuthority.prepare(manifest: composed)) }
        else { XCTAssertNoThrow(try context.sourceImageGradeAuthority.prepare(manifest: composed)) }
        XCTAssertThrowsError(try context.cameraComposedAuthority.prepare(manifest: replacing(composed, cameras: Array(composed.cameraPresets.dropFirst()))))
        let intake = try input("NATIVE29_GRADE31_INTAKE").appendingPathComponent("payload/source_filtered_image_grade_producer_R1/closed_R1")
        let fixtureData = try Data(contentsOf: intake.appendingPathComponent("SOURCE_IMAGE_GRADE31_SWIFT_INPUT_FIXTURES_R1.json"))
        XCTAssertEqual(hash(fixtureData), "93701cdf1697fc5e432d8741070eaa712209029f52b14ca48089499dddb5e03f")
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData), familyIDs = Set(fixture.families.map(\.prototypeID))
        XCTAssertEqual(familyIDs.count, 31)
        var canonicalRows: [[String: Any]] = []
        for (id, binding) in rawBindings.sorted(by: { $0.key < $1.key }) {
            let name = binding.binding.sourceMaterialName.lowercased()
            let bytes = try Data(contentsOf: intake.appendingPathComponent(name + ".canonical.bin"))
            XCTAssertEqual(binding.canonicalBytes, bytes)
            XCTAssertEqual(binding.requiredResourceIDs.count, 4)
            var variants = Set<String>()
            for model in binding.binding.models {
                XCTAssertTrue(variants.insert(try binding.variantIdentity(modelResourceID: model.modelResourceID)).inserted)
                XCTAssertEqual(try binding.model(model.modelResourceID), model)
            }
            for missing in binding.requiredResourceIDs { XCTAssertThrowsError(try binding.requireLeases(binding.requiredResourceIDs.subtracting([missing]))) }
            canonicalRows.append(["id": id, "canonicalSHA256": binding.digest, "canonicalBytes": bytes.count,
                "models": binding.binding.models.count, "requiredMaps": binding.requiredResourceIDs.sorted(), "variants": variants.sorted()])
        }
        let beforeSource = try Native29RangeSourceContext.load(rootURL: input("NATIVE29_COMBINED71_PACKAGE"),
            expectedVisualManifestSHA256: Native29Combined71DiagnosticContext.manifestSHA256,
            expectedPhysicsSHA256: Native29RangeSourceContext.physicsSHA256)
        let before = try RangeNativeCameraComposition.applying(native: beforeSource.sceneManifest, to: beforeSource.visualManifest).validated()
        let target = try XCTUnwrap(context.source.sceneManifest.targets.first { $0.id == "blue" })
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        var replayRows: [[String: Any]] = []
        for (camera, name, errors) in [(RangeSimulationCamera.tee, "tee", 346), (.overhead, "overhead", 347)] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: context.source.sceneManifest,
                assets: composed, camera: camera, viewport: viewport)
            XCTAssertEqual(samples, try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: beforeSource.sceneManifest,
                assets: before, camera: camera, viewport: viewport))
            for profile in ["performance", "balanced", "quality"] {
                func replay(_ assets: RangeBakedAssetManifest, _ authority: RangeSourceImageGradeAuthority?) throws -> (RangeLODDiagnosticReplay, [RangeLODDiagnosticObservation]) {
                    var planner = try RangeResidencyPlanner(assets: assets, sourceImageGradeAuthority: authority)
                    let recorder = RangeLODObservationTests.Recorder(); planner.lodDiagnosticRequestID = "grade31|\(name)|\(profile)|blue|874x402@3|time0"
                    planner.lodDiagnosticObserver = { recorder.append($0) }
                    let result = try planner.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0, profileID: profile,
                        allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false), roleScopedShadowSelection: assets.roleScopedShadowSelection)
                    return (result, recorder.rows.sorted { $0.instanceID < $1.instanceID })
                }
                let (a, ar) = try replay(before, nil), (b, br) = try replay(composed, context.cameraComposedAuthority)
                XCTAssertEqual(a.expectedOwnerCount, b.expectedOwnerCount); XCTAssertEqual(a.resourceCellIDs, b.resourceCellIDs)
                let old = ar.filter { familyIDs.contains($0.prototypeID) }, new = br.filter { familyIDs.contains($0.prototypeID) }
                XCTAssertEqual(old.map(\.instanceID), new.map(\.instanceID)); XCTAssertEqual(new.count, 189)
                XCTAssertEqual(ar.filter { !familyIDs.contains($0.prototypeID) }, br.filter { !familyIDs.contains($0.prototypeID) })
                XCTAssertEqual(new.reduce(0) { $0 + ($1.selectedLOD?.triangleCount ?? 0) }, 62_476)
                for (x, y) in zip(old, new) {
                    XCTAssertNil(y.error)
                    if profile == "quality" {
                        XCTAssertNil(x.error); XCTAssertEqual(x.selectedLOD?.resourceID, y.selectedLOD?.resourceID)
                        XCTAssertEqual(x.selectedLOD?.triangleCount, y.selectedLOD?.triangleCount); XCTAssertEqual(x.selectedLOD?.id, y.selectedLOD?.id)
                    } else { XCTAssertEqual(x.error, "noCompatibleSourceHero(\"\(x.instanceID)\")") }
                }
                var ordinary = "not executed for Quality"
                if profile != "quality" {
                    XCTAssertEqual(a.errorCount - b.errorCount, 189); XCTAssertEqual(b.errorCount, errors)
                    var planner = try RangeResidencyPlanner(assets: composed, sourceImageGradeAuthority: context.cameraComposedAuthority)
                    do {
                        _ = try planner.update(samples: samples, currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                            allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false), roleScopedShadowSelection: composed.roleScopedShadowSelection)
                        XCTFail("Whole request must retain independent failures")
                    } catch { guard case RangeResidencyPlannerError.noCompatibleSourceHero = error else { throw error }; ordinary = String(describing: error) }
                } else { XCTAssertEqual(a.errorCount, b.errorCount) }
                replayRows.append(["camera": name, "profile": profile, "before": try object(a), "after": try object(b),
                    "beforeAffected": try object(old), "afterAffected": try object(new), "unrelatedExactEqual": true, "ordinaryPlan": ordinary])
            }
        }
        // Test-only isolation preserves every source owner/pose/model, while
        // emptying unrelated cells. It cannot reuse either public capability.
        let cells = m.cells.map { RangeBakedCell(id: $0.id, boundsMinimum: $0.boundsMinimum, boundsMaximum: $0.boundsMaximum,
            instances: $0.instances.filter { familyIDs.contains($0.prototypeID) }, isGlobal: true) }
        let isolated = replacing(m, cells: cells, isolated: true)
        XCTAssertThrowsError(try context.sourceImageGradeAuthority.prepare(manifest: isolated))
        let fixtureAuthority = RangeSourceImageGradeAuthority(revision: "test-only-isolated-grade31", manifestSHA256: context.source.visualManifestSHA256,
            physicsSHA256: context.source.physicsSHA256, contractSHA256: context.diagnosticContractSHA256,
            closureSHA256: Native29SourceImageGrade31DiagnosticContext.producerClosureSHA256, admittedManifest: isolated,
            materialClosureDigests: context.sourceImageGradeAuthority.materialClosureDigests)
        let expected = Set(fixture.requiredResourceIDs); XCTAssertEqual(expected.count, 35)
        var leaseRows: [[String: Any]] = []
        for profile in ["performance", "balanced", "quality"] {
            var planner = try RangeResidencyPlanner(assets: isolated, sourceImageGradeAuthority: fixtureAuthority)
            let decision = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
            XCTAssertEqual(decision.requiredResourceIDs, expected); XCTAssertEqual(decision.admittedResourceIDs, expected)
            XCTAssertEqual(decision.selectedLODByInstance.count, 189); XCTAssertFalse(decision.movementLeaseReady)
            let loader = FileLoader(root: root, resources: m.resources)
            let actual = RangeResidencyCoordinator(loader: loader), lease = try await actual.reconcile(decision)
            XCTAssertTrue(lease.ready); XCTAssertEqual(lease.residentResourceIDs, expected); XCTAssertEqual(Set(loader.payloads.keys), expected)
            for binding in rawBindings.values { XCTAssertNoThrow(try binding.requireLeases(lease.residentResourceIDs)) }
            let ready = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: expected, nowSeconds: 1,
                allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
            XCTAssertTrue(ready.movementLeaseReady)
            for missing in expected.sorted() {
                let partial = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile, residentResourceIDs: expected.subtracting([missing]), nowSeconds: 2,
                    allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
                XCTAssertFalse(partial.movementLeaseReady, missing)
            }
            leaseRows.append(["profile": profile, "required": expected.sorted(), "admitted": decision.admittedResourceIDs.sorted(),
                "hostFileLeases": lease.residentResourceIDs.sorted(), "retainedFileBytes": loader.payloads.values.reduce(0) { $0 + $1.count },
                "profileLimits": try object(XCTUnwrap(m.profiles.first { $0.id == profile })), "selectedLODByInstance": decision.selectedLODByInstance])
            XCTAssertTrue(actual.commitRendered(generation: lease.generation, resourceIDs: expected))
            actual.cancel(); XCTAssertTrue(loader.payloads.isEmpty)
            XCTAssertFalse(actual.commitRendered(generation: lease.generation, resourceIDs: expected))
            let missing = rawBindings.values.first!.requiredResourceIDs.sorted().first!; loader.withheld = missing
            do { _ = try await actual.reconcile(decision); XCTFail("Withheld source map must fail") } catch { }
            actual.cancel(); XCTAssertTrue(loader.payloads.isEmpty)
        }
        let report: [String: Any] = ["schema": "Native29.Grade31.ActualFixtures.v1", "canonical": canonicalRows,
            "replays": replayRows, "leases": leaseRows, "runtimeUniquePathCount": context.runtimeResourceCount,
            "runtimeDescriptorCountedBytes": context.runtimeResourceBytes, "productionAdmitted": false,
            "quality": "Geometry eligibility/choice preserved; source-grade material behavior intentionally corrected.",
            "scope": "Static replay and isolated production chooser/coordinator CPU byte leases. Not a successful whole-scene plan, native GPU residency, source appearance or phone admission."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: input("NATIVE29_GRADE31_OUTPUT"), options: .atomic)
    }
}
#endif
