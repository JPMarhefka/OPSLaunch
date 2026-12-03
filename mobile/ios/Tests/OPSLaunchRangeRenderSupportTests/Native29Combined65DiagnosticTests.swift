// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

/// Exact producer proposal, outside ordinary Range. Host byte leases below
/// establish resource policy only; they are not native/GPU residency.
final class Native29Combined65DiagnosticTests: XCTestCase {
    private func input(_ key: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[key] else {
            throw XCTSkip("Combined65 external fixture missing: \(key)")
        }
        return URL(fileURLWithPath: path)
    }
    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private func encoded<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return try e.encode(value)
    }
    private func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: encoded(value))
    }

    func testNonFileRootFailsBeforeAnyInputRead() throws {
        let root = try XCTUnwrap(URL(string: "native29-fixture:/unreadable-root"))
        XCTAssertThrowsError(try Native29Combined65DiagnosticContext.load(rootURL: root)) { error in
            XCTAssertEqual(error as? Native29RangeSourceContextError, .missingRoot)
        }
    }

    func testExactNewPairLoadsOnlyThroughSeparateTypedBoundary() throws {
        let root = try input("NATIVE29_COMBINED65_PACKAGE")
        let context = try Native29Combined65DiagnosticContext.load(rootURL: root)
        XCTAssertEqual(context.source.visualManifestSHA256, "f0563fa40ee54c1dc3f387f3c6b10be68b05ec33b10ee0e2440bf24b7351f17f")
        XCTAssertEqual(context.source.physicsSHA256, Native29RangeSourceContext.physicsSHA256)
        XCTAssertEqual(context.diagnosticContractSHA256, "f2cb16cd4b0c54728f7cf78e57b57a564ffdc170ab9e0ffa7d5702240a650bcb")
        XCTAssertEqual(context.runtimeResourceCount, 827)
        XCTAssertEqual(context.runtimeResourceBytes, 4_219_464_786)
        XCTAssertEqual(context.permit.pendingApprovalCount, 33)
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 918)
        XCTAssertThrowsError(try Native29DiagnosticContext.load(rootURL: root)) { error in
            guard case Native29RangeSourceContextError.manifestHashMismatch = error else {
                return XCTFail("Expected original manifest authority, got \(error)")
            }
        }
        XCTAssertThrowsError(try context.permit.validate(manifest: context.source.visualManifest,
            actualManifestSHA256: context.source.visualManifestSHA256,
            actualPhysicsSHA256: context.source.physicsSHA256))
        let old = try input("NATIVE29_DIAGNOSTIC_PACKAGE")
        XCTAssertThrowsError(try Native29Combined65DiagnosticContext.load(rootURL: old))
    }

    func testContractMutationAndLinkedInputsAreRejectedBeforeClosureReads() throws {
        let root = try input("NATIVE29_COMBINED65_PACKAGE")
        let data = try Data(contentsOf: root.appendingPathComponent("diagnostic_contract.json"))
        XCTAssertNoThrow(try Native29Combined65DiagnosticContext.decodePinnedPermit(data))
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, value) in [("defaultManifestSHA256", Native29RangeSourceContext.visualManifestSHA256 as Any),
                             ("appAdmissionBypass", true as Any), ("pendingSparseRowIDs", [] as Any),
                             ("runtimeResourceIDs", [] as Any), ("productionAdmission", "ADMITTED" as Any)] {
            let old = json[key]; json[key] = value
            XCTAssertThrowsError(try Native29Combined65DiagnosticContext.decodePinnedPermit(
                JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])))
            json[key] = old
        }
        let scratch = try Native29TestScratch.makeDirectory(prefix: "combined65-links")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let alias = scratch.appendingPathComponent("package")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertThrowsError(try Native29Combined65DiagnosticContext.load(rootURL: alias)) { error in
            guard case Native29DiagnosticContextError.unsafeRuntimePath = error else {
                return XCTFail("Expected package link rejection, got \(error)")
            }
        }
    }

    private struct Family: Decodable {
        let prototypeID: String
        let status: String
        let beforePrototype: RangeBakedPrototype
        let afterPrototype: RangeBakedPrototype?
    }
    private struct Fixture: Decodable { let families: [Family] }
    private func families() throws -> [Family] {
        let intake = try input("NATIVE29_COMBINED65_INTAKE")
        let files = [
            ("components/R2/p78/analysis/small_family_proposal_R1/SMALL_FAMILY_SWIFT_FIXTURES_R1.json", "3a8c1d8f9e877fc0d280dff0bffc57a65da3b7aa3b9f544a305f83586d76cef9", 46),
            ("components/R3/p78/analysis/native_constant_proposal_R1/NATIVE_CONSTANT_SWIFT_FIXTURES_R1.json", "9c1c94ec16eff22a5fb3562805e12db532dee8209d75bf56679fae756b0bd6e7", 19)
        ]
        return try files.flatMap { path, digest, count in
            let data = try Data(contentsOf: intake.appendingPathComponent(path))
            guard hash(data) == digest else { throw Native29DiagnosticContextError.identityMismatch(path) }
            let rows = try JSONDecoder().decode(Fixture.self, from: data).families
                .filter { $0.status == "candidate_compatibility_proposal" }
            XCTAssertEqual(rows.count, count)
            return rows
        }
    }

    private func replacing(_ m: RangeBakedAssetManifest, prototypes: [RangeBakedPrototype]? = nil,
                           materials: [RangeBakedMaterial]? = nil, cells: [RangeBakedCell]? = nil,
                           isolated: Bool = false) -> RangeBakedAssetManifest {
        RangeBakedAssetManifest(schemaVersion: m.schemaVersion, sceneID: m.sceneID, source: m.source,
            nativeToOPSCalibration: m.nativeToOPSCalibration, visualCoordinateSystem: m.visualCoordinateSystem,
            metersPerUnit: m.metersPerUnit, axisTransformApplied: m.axisTransformApplied, resources: m.resources,
            materials: materials ?? m.materials, prototypes: prototypes ?? m.prototypes, cells: cells ?? m.cells,
            globalCellIDs: isolated ? (cells ?? []).map(\.id) : m.globalCellIDs,
            profiles: m.profiles, cameraPresets: isolated ? [] : m.cameraPresets, anchorsOPS: m.anchorsOPS,
            physicsScenePath: m.physicsScenePath, attribution: m.attribution,
            lighting: isolated ? nil : m.lighting, roleScopedShadowSelection: isolated ? nil : m.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: isolated ? nil : m.wholeCandidateReconciliationV28)
    }

    func testActualCombined65ChooserAndQualityGeometryPreservation() throws {
        let base = try Native29RangeSourceContext.load(rootURL: input("NATIVE29_DIAGNOSTIC_PACKAGE"))
        let proposed = try Native29Combined65DiagnosticContext.load(rootURL: input("NATIVE29_COMBINED65_PACKAGE"))
        let families = try families(), ids = Set(families.map(\.prototypeID))
        XCTAssertEqual(ids.count, 65)
        let baseByID = Dictionary(uniqueKeysWithValues: base.visualManifest.prototypes.map { ($0.id, $0) })
        let afterByID = Dictionary(uniqueKeysWithValues: proposed.source.visualManifest.prototypes.map { ($0.id, $0) })
        for f in families {
            XCTAssertEqual(baseByID[f.prototypeID], f.beforePrototype)
            XCTAssertEqual(afterByID[f.prototypeID], f.afterPrototype)
        }
        XCTAssertEqual(replacing(proposed.source.visualManifest, prototypes: base.visualManifest.prototypes,
                                 materials: base.visualManifest.materials), base.visualManifest)
        XCTAssertEqual(base.visualManifest.prototypes.filter { !ids.contains($0.id) },
                       proposed.source.visualManifest.prototypes.filter { !ids.contains($0.id) })
        XCTAssertEqual(Array(proposed.source.visualManifest.materials.prefix(base.visualManifest.materials.count)),
                       base.visualManifest.materials, "Existing shared materials are not mutated")
        let clones = Array(proposed.source.visualManifest.materials.dropFirst(base.visualManifest.materials.count))
        XCTAssertEqual(clones.count, 22)
        XCTAssertTrue(clones.allSatisfy { $0.doubleSided == true && $0.mapResourceIDs.isEmpty })
        let manifest = try RangeNativeCameraComposition.applying(native: base.sceneManifest, to: base.visualManifest).validated()
        let candidate = try RangeNativeCameraComposition.applying(native: proposed.source.sceneManifest, to: proposed.source.visualManifest).validated()
        let target = try XCTUnwrap(base.sceneManifest.targets.first { $0.id == "blue" })
        XCTAssertEqual(target.flagColor, .blue); XCTAssertEqual(target.nominalDistanceYards, 200)
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let policy = RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        var cases: [[String: Any]] = []
        for (camera, name) in [(RangeSimulationCamera.tee, "tee"), (.overhead, "overhead")] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: base.sceneManifest,
                assets: manifest, camera: camera, viewport: viewport)
            XCTAssertEqual(samples.count, 1)
            XCTAssertEqual(samples, try RangeCameraPathBuilder.samples(playback: nil, target: target,
                scene: proposed.source.sceneManifest, assets: candidate, camera: camera, viewport: viewport))
            for profile in ["performance", "balanced", "quality"] {
                let request = "combined65|\(name)|\(profile)|blue|874x402@3|time0"
                func replay(_ assets: RangeBakedAssetManifest) throws -> (RangeLODDiagnosticReplay, [RangeLODDiagnosticObservation]) {
                    var planner = try RangeResidencyPlanner(assets: assets); let rows = RangeLODObservationTests.Recorder()
                    planner.lodDiagnosticRequestID = request; planner.lodDiagnosticObserver = { rows.append($0) }
                    let replay = try planner.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0,
                        profileID: profile, allowCandidateFixedFan: false, forestShadowPolicy: policy,
                        roleScopedShadowSelection: assets.roleScopedShadowSelection)
                    return (replay, rows.rows.sorted { $0.instanceID < $1.instanceID })
                }
                let (before, beforeRows) = try replay(manifest), (after, afterRows) = try replay(candidate)
                XCTAssertEqual(before.expectedOwnerCount, after.expectedOwnerCount)
                XCTAssertEqual(before.resourceCellIDs, after.resourceCellIDs)
                XCTAssertEqual(before.visitedOwnerCount, after.visitedOwnerCount)
                XCTAssertEqual(after.visitedOwnerCount, afterRows.count)
                XCTAssertEqual(after.expectedOwnerCount, after.visitedOwnerCount + after.cullFilteredOwnerCount + after.missingPrototypeCount)
                let affectedBefore = beforeRows.filter { ids.contains($0.prototypeID) }
                let affectedAfter = afterRows.filter { ids.contains($0.prototypeID) }
                let absentFamilies = ids.subtracting(affectedAfter.map(\.prototypeID))
                XCTAssertEqual(absentFamilies, name == "tee" ? ["prototype-ac3226e1b2ca244c"] : [])
                XCTAssertEqual(affectedBefore.map(\.instanceID), affectedAfter.map(\.instanceID))
                let unaffectedBefore = beforeRows.filter { !ids.contains($0.prototypeID) }
                XCTAssertEqual(unaffectedBefore, afterRows.filter { !ids.contains($0.prototypeID) })
                for (old, new) in zip(affectedBefore, affectedAfter) {
                    XCTAssertNil(new.error)
                    let expected = try XCTUnwrap(afterByID[new.prototypeID]?.lods.first)
                    XCTAssertEqual(new.selectedLOD?.resourceID, expected.resourceID)
                    XCTAssertEqual(new.selectedLOD?.triangleCount, expected.triangleCount)
                    if profile == "quality" {
                        XCTAssertNil(old.error)
                        XCTAssertEqual(old.selectedLOD?.resourceID, new.selectedLOD?.resourceID)
                        XCTAssertEqual(old.selectedLOD?.id, new.selectedLOD?.id)
                        XCTAssertEqual(old.selectedLOD?.triangleCount, new.selectedLOD?.triangleCount)
                    } else { XCTAssertEqual(old.error, "noCompatibleSourceHero(\"\(old.instanceID)\")") }
                }
                var ordinary: [String: Any] = ["status": "notExecutedForQuality", "successfulFullPlan": false]
                if profile != "quality" {
                    XCTAssertEqual(before.errorCount, name == "tee" ? 706 : 708)
                    XCTAssertEqual(after.errorCount, name == "tee" ? 541 : 542)
                    XCTAssertEqual(affectedAfter.count, name == "tee" ? 165 : 166)
                    var planner = try RangeResidencyPlanner(assets: candidate)
                    let rows = RangeLODObservationTests.Recorder(); planner.lodDiagnosticRequestID = request
                    planner.lodDiagnosticObserver = { rows.append($0) }
                    do {
                        _ = try planner.update(samples: samples, currentTimeSeconds: 0, profileID: profile,
                            residentResourceIDs: [], nowSeconds: 0, allowCandidateFixedFan: false,
                            forestShadowPolicy: policy, roleScopedShadowSelection: candidate.roleScopedShadowSelection)
                        XCTFail("Whole request must retain independent failures")
                    } catch {
                        guard case RangeResidencyPlannerError.noCompatibleSourceHero = error else { throw error }
                        let lookup = Dictionary(uniqueKeysWithValues: afterRows.map { ($0.instanceID, $0) })
                        for row in rows.rows { XCTAssertEqual(row, lookup[row.instanceID]) }
                        ordinary = ["status": "typedFailure", "successfulFullPlan": false,
                                    "error": String(describing: error), "prefix": try object(rows.rows)]
                    }
                } else { XCTAssertEqual(before.errorCount, after.errorCount) }
                cases.append(["requestID": request, "beforeCoverage": try object(before), "afterCoverage": try object(after),
                    "beforeAffected": try object(affectedBefore), "afterAffected": try object(affectedAfter),
                    "unaffectedCount": unaffectedBefore.count, "unaffectedExactEqual": true,
                    "candidateFamiliesOutsideCurrentRequest": absentFamilies.sorted(),
                    "unaffectedSHA256": hash(try encoded(unaffectedBefore)), "ordinaryProduction": ordinary])
            }
        }
        let report: [String: Any] = ["schema": "Native29.Combined65.ActualChooser.v1", "productionAdmission": false,
            "manifestSHA256": proposed.source.visualManifestSHA256, "physicsSHA256": proposed.source.physicsSHA256,
            "contractSHA256": proposed.diagnosticContractSHA256, "targetID": "blue", "familyCount": 65,
            "cases": cases, "sourceMaterialClones": try object(clones),
            "qualityPreservation": "Same geometry eligibility and choice; source-bound constant/culling corrections intentionally also apply to Quality. No rendered appearance claim.",
            "scope": "Static time0 actual request replay. Ordinary P/B plans fail; no complete native residency, rendered appearance or phone result."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: input("NATIVE29_COMBINED65_OUTPUT"), options: .atomic)
    }

    @MainActor
    private final class VerifiedFileLeaseLoader: RangeAssetLoading {
        let root: URL
        let resources: [String: RangeBakedResource]
        private(set) var payloads: [String: Data] = [:]
        init(root: URL, resources: [RangeBakedResource]) {
            self.root = root
            self.resources = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) })
        }
        func load(resourceID: String) async throws {
            guard let resource = resources[resourceID] else {
                throw Native29DiagnosticContextError.missingRuntimeResource(resourceID)
            }
            let path = try Native29DiagnosticContext.safeResourceURL(rootURL: root, path: resource.path)
            try Native29DiagnosticContext.verifyFile(path, id: resourceID, expected: resource.sha256)
            // Retain actual immutable bytes until coordinator release. This
            // deliberately does not pretend to decode a RealityKit resource.
            payloads[resourceID] = try Data(contentsOf: path)
        }
        func release(resourceID: String) { payloads[resourceID] = nil }
    }

    @MainActor
    func testIsolatedFamiliesAndBallRequiredAdmittedAndHostByteLeases() async throws {
        let root = try input("NATIVE29_COMBINED65_PACKAGE")
        let source = try Native29Combined65DiagnosticContext.load(rootURL: root).source
        let families = try families(), familyIDs = Set(families.map(\.prototypeID))
        let ballID = "prototype-2b829c5856b58372"
        let normalID = "tex-sha256c69dc2c1562179ff613fab8ccd6ee9e1eace347395870c84aa23708e8beb770e-png-normal"
        let manifest = source.visualManifest
        let sourceOwners = manifest.cells.flatMap(\.instances)
        var rows: [[String: Any]] = []
        for (label, ids, profiles) in [("65constantFamilies", familyIDs, ["performance", "balanced", "quality"]),
                                       ("ballSource760", Set([ballID]), ["quality"])] {
            let owners = try ids.sorted().map { id in try XCTUnwrap(sourceOwners.first { $0.prototypeID == id }) }
            let ownerIDs = Set(owners.map(\.id))
            // Keep the exact source cell IDs/bounds and owner visibility
            // references. Empty unrelated contents; global fixture scope
            // ensures every requested family reaches the real chooser.
            let cells = manifest.cells.map { cell in
                RangeBakedCell(id: cell.id, boundsMinimum: cell.boundsMinimum, boundsMaximum: cell.boundsMaximum,
                    instances: cell.instances.filter { ownerIDs.contains($0.id) }, isGlobal: true)
            }
            let fixture = replacing(manifest, cells: cells, isolated: true)
            // No camera is intentional: this tests the existing global-cell
            // resource collector for every family, independently of the real
            // blue camera replay above. It makes no projected/view claim.
            let expectedModels = Set(families.filter { ids.contains($0.prototypeID) }
                .compactMap { $0.afterPrototype?.lods.first?.resourceID })
            let expected: Set<String> = label == "ballSource760" ? ["model-\(ballID)", normalID] : expectedModels
            XCTAssertEqual(expected.count, label == "ballSource760" ? 2 : 65)
            for profile in profiles {
                var planner = try RangeResidencyPlanner(assets: fixture)
                let decision = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile,
                    residentResourceIDs: [], nowSeconds: 0, allowCandidateFixedFan: false,
                    forestShadowPolicy: .init(enabled: false))
                XCTAssertEqual(decision.selectedLODByInstance.count, owners.count)
                XCTAssertEqual(decision.requiredResourceIDs, expected)
                XCTAssertEqual(decision.admittedResourceIDs, expected)
                XCTAssertTrue(decision.admissionResourceIDs.isEmpty)
                XCTAssertFalse(decision.movementLeaseReady)
                let loader = VerifiedFileLeaseLoader(root: root, resources: fixture.resources)
                let coordinator = RangeResidencyCoordinator(loader: loader)
                let lease = try await coordinator.reconcile(decision)
                XCTAssertTrue(lease.ready)
                XCTAssertEqual(lease.requiredResourceIDs, expected)
                XCTAssertEqual(lease.residentResourceIDs, expected)
                XCTAssertEqual(Set(loader.payloads.keys), expected)
                let byteCount = loader.payloads.values.reduce(0) { $0 + $1.count }
                let resident = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile,
                    residentResourceIDs: lease.residentResourceIDs, nowSeconds: 1, allowCandidateFixedFan: false,
                    forestShadowPolicy: .init(enabled: false))
                XCTAssertTrue(resident.movementLeaseReady)
                if label == "ballSource760" {
                    let withheld = try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile,
                        residentResourceIDs: lease.residentResourceIDs.subtracting([normalID]), nowSeconds: 2,
                        allowCandidateFixedFan: false, forestShadowPolicy: .init(enabled: false))
                    XCTAssertFalse(withheld.movementLeaseReady, "Missing real normal prevents readiness")
                    XCTAssertFalse(expected.isSubset(of: decision.requiredResourceIDs.subtracting([normalID])),
                        "Independent closure oracle catches a removed map")
                }
                rows.append(["fixture": label, "profile": profile, "ownerIDs": owners.map(\.id).sorted(),
                    "required": decision.requiredResourceIDs.sorted(), "admitted": decision.admittedResourceIDs.sorted(),
                    "hostFileLeases": lease.residentResourceIDs.sorted(), "retainedFileBytes": byteCount,
                    "nativeGPUResidencyObserved": false, "selectedLODByInstance": decision.selectedLODByInstance])
                coordinator.cancel()
                XCTAssertTrue(loader.payloads.isEmpty)
            }
            if label == "ballSource760" {
                for profile in ["performance", "balanced"] {
                    var planner = try RangeResidencyPlanner(assets: fixture)
                    XCTAssertThrowsError(try planner.update(samples: [], currentTimeSeconds: 0, profileID: profile,
                        residentResourceIDs: [], nowSeconds: 0, allowCandidateFixedFan: false)) { error in
                        guard case RangeResidencyPlannerError.noCompatibleSourceHero = error else {
                            return XCTFail("Ball compatibility remains unqualified: \(error)")
                        }
                    }
                }
            }
        }
        let output = try input("NATIVE29_COMBINED65_OUTPUT").deletingLastPathComponent().appendingPathComponent("resource-leases.json")
        let report: [String: Any] = ["schema": "Native29.Combined65.IsolatedResourceLeases.v1", "cases": rows,
            "scope": "Isolated no-camera global-cell fixtures with exact real source owners/models/materials and original cell references. Production planner and coordinator, byte-verifying host file loader. No full scene, native importer, GPU, presentation or phone residency claim.",
            "sourcePosePreserved": true, "fullSceneAdmitted": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output, options: .atomic)
    }
}
#endif
