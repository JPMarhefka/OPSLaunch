// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

/// Actual source-composed requests. Failed production prefixes and diagnostic
/// per-owner replay are separate records; neither qualifies missing assets.
final class Native29LODPlannerObservationTests: XCTestCase {
    func testSealedCurrentOwnerLODObservations() throws {
        let env = ProcessInfo.processInfo.environment
        guard let package = env["NATIVE29_V72_PACKAGE"], let v72Output = env["NATIVE29_V72_PLANNER_OUTPUT"] else {
            throw XCTSkip("Actual sealed planner package/output not supplied")
        }
        let output = URL(fileURLWithPath: env["NATIVE29_LOD_OBSERVATION_OUTPUT"] ?? v72Output + ".lod-observations.json")
        let context = try Native29RangeSourceContext.load(rootURL: URL(fileURLWithPath: package))
        let manifest = try RangeNativeCameraComposition.applying(native: context.sceneManifest, to: context.visualManifest).validated()
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let target = try XCTUnwrap(context.sceneManifest.targets.first(where: { $0.flagColor == .red }) ?? context.sceneManifest.targets.first)
        let policy = RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        let descriptor = manifest.roleScopedShadowSelection
        func object<T: Encodable>(_ value: T) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        }
        var cases: [[String: Any]] = []
        for (camera, cameraName) in [(RangeSimulationCamera.tee, "tee"), (.overhead, "overhead")] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target,
                scene: context.sceneManifest, assets: manifest, camera: camera, viewport: viewport)
            XCTAssertEqual(samples.count, 1, "This report is explicitly a single current static request")
            let sample = try XCTUnwrap(samples.first)
            let cameraRecord: [String: Any] = ["timeSeconds": sample.timeSeconds,
                "positionRealityKit": [sample.positionRealityKit.x, sample.positionRealityKit.y, sample.positionRealityKit.z],
                "lookAtRealityKit": [sample.lookAtRealityKit.x, sample.lookAtRealityKit.y, sample.lookAtRealityKit.z],
                "upRealityKit": [sample.upRealityKit.x, sample.upRealityKit.y, sample.upRealityKit.z],
                "verticalFOVDegrees": sample.verticalFOVDegrees, "aspect": sample.aspect,
                "nearMeters": sample.nearMeters, "farMeters": sample.farMeters,
                "viewportHeightPixels": sample.viewportHeightPixels, "cellIDs": sample.cellIDs.sorted(),
                "lightBucketID": sample.lightBucketID as Any? ?? NSNull(),
                "contextAuthority": sample.contextAuthority?.rawValue ?? "absent"]
            for profileID in ["performance", "balanced"] {
                let request = "\(cameraName)|\(profileID)|red|874x402@3|time0"
                var production = try RangeResidencyPlanner(assets: manifest)
                let productionRows = RangeLODObservationTests.Recorder()
                production.lodDiagnosticRequestID = request + "|production"
                production.lodDiagnosticObserver = { productionRows.append($0) }
                var productionError: String?
                do {
                    _ = try production.update(samples: samples, currentTimeSeconds: 0, profileID: profileID,
                        residentResourceIDs: [], nowSeconds: 0, allowCandidateFixedFan: false,
                        additionalRequiredResourceIDs: [], forestShadowPolicy: policy,
                        roleScopedShadowSelection: descriptor, usesVerifiedChildPartitions: false)
                    XCTFail("The sealed unqualified package must retain its source-hero failure")
                } catch { productionError = String(describing: error) }
                XCTAssertTrue(productionError?.hasPrefix("noCompatibleSourceHero(") == true)
                XCTAssertEqual(productionRows.rows.last?.error, productionError)

                var diagnostic = try RangeResidencyPlanner(assets: manifest)
                let diagnosticRows = RangeLODObservationTests.Recorder()
                diagnostic.lodDiagnosticRequestID = request + "|diagnosticReplay"
                diagnostic.lodDiagnosticObserver = { diagnosticRows.append($0) }
                let replay = try diagnostic.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0,
                    profileID: profileID, allowCandidateFixedFan: false, forestShadowPolicy: policy,
                    roleScopedShadowSelection: descriptor)
                XCTAssertEqual(replay.expectedOwnerCount, replay.visitedOwnerCount + replay.cullFilteredOwnerCount + replay.missingPrototypeCount)
                XCTAssertEqual(replay.visitedOwnerCount, diagnosticRows.rows.count)
                XCTAssertEqual(replay.errorCount, diagnosticRows.rows.filter { $0.error != nil }.count)
                XCTAssertEqual(Set(diagnosticRows.rows.map(\.instanceID)).count, diagnosticRows.rows.count)
                XCTAssertGreaterThan(replay.errorCount, 0)
                XCTAssertGreaterThan(diagnosticRows.rows.filter { $0.prototypeID == "gn-prototype-234f12cdf0ad0fee" }.count, 0)
                let roles = Dictionary(uniqueKeysWithValues: replay.owners.map { ($0.instanceID, $0) })
                let replayByID = Dictionary(uniqueKeysWithValues: diagnosticRows.rows.map { ($0.instanceID, $0) })
                for row in productionRows.rows {
                    XCTAssertEqual(row.forceSourceHero, roles[row.instanceID]?.forceSourceHero)
                    let mirror = try XCTUnwrap(replayByID[row.instanceID])
                    var ordinary = try XCTUnwrap(try object(row) as? [String: Any])
                    var replayed = try XCTUnwrap(try object(mirror) as? [String: Any])
                    ordinary.removeValue(forKey: "requestID")
                    replayed.removeValue(forKey: "requestID")
                    XCTAssertTrue(NSDictionary(dictionary: ordinary).isEqual(to: replayed),
                        "Every actual chooser field must match for \(row.instanceID); only request-mode suffix differs")
                }
                XCTAssertFalse(policy.enabled)
                XCTAssertTrue(replay.owners.allSatisfy { $0.roleScopeIdentity == nil })
                cases.append(["requestID": request, "camera": cameraName, "profileID": profileID,
                    "cameraSample": cameraRecord, "profile": try object(XCTUnwrap(manifest.profiles.first { $0.id == profileID })),
                    "production": ["status": "failure", "complete": false, "error": productionError ?? "missing",
                        "ordering": "Actual Set iteration prefix; no whole-request coverage claim",
                        "observations": try object(productionRows.rows)],
                    "diagnosticReplay": ["coverage": try object(replay), "observations": try object(diagnosticRows.rows),
                        "outsideRequestOwnerCount": replay.manifestOwnerCount - replay.expectedOwnerCount,
                        "outsideRequestOwnersVisited": false,
                        "outsideRequestReason": "Owner storage cells absent from current production resource-cell projection",
                        "scope": "Static current sample time0 only; no movement lease or prefetch transaction. Only visited owner rows contribute to distributions.",
                        "optimizedRoleScopePresent": false,
                        "roleScopeReason": "Pinned forestShadow.enabled=false returns binding=false before source-proof evaluation; conservative assembly/caster fallback applies. Visible/SunA/SunB membership is unknown, not a visible-frame claim.",
                        "roleJoin": "Observation instanceID joins coverage.owners for actual role flags and filtering"]])
            }
        }
        // Pin the corrected current owner, separately from historical geometry9.
        let grassCell = try XCTUnwrap(context.visualManifest.cells.first { $0.instances.contains { $0.id == "obj-coastalbunchgrass-010-0586" } })
        let grass = try XCTUnwrap(grassCell.instances.first { $0.id == "obj-coastalbunchgrass-010-0586" })
        XCTAssertEqual(Array(grass.transformColumnMajor[12...14]), [123.58684539794922, 1.2707420587539673, -263.25341796875])
        let report: [String: Any] = ["schema": "Native29.ActualChooserObservations.v1", "productionAdmission": false,
            "bandIndexConvention": "Compatible LODs sorted by descending minProjectedPixels; selectedBandIndex includes clamped profile.lodBias. Fixed-fan and early returns have null generic band indices.",
            "visualManifestSHA256": context.visualManifestSHA256, "physicsSHA256": context.physicsSHA256,
            "geometrySourceSHA256": context.identity.geometrySourceSHA256,
            "cameraSourceSHA256": context.identity.cameraSourceSHA256,
            "targetID": target.id, "viewport": ["widthPoints": 874, "heightPoints": 402, "scale": 3],
            "policy": ["forestShadow": policy.identity, "forestShadowEnabled": policy.enabled, "roleDescriptorPresent": descriptor != nil,
                "allowCandidateFixedFan": false, "usesVerifiedChildPartitions": false],
            "grassCurrentSealedOwner": ["cellID": grassCell.id, "instance": try object(grass),
                "manifestArrayCellIndex": try XCTUnwrap(context.visualManifest.cells.firstIndex { $0.id == grassCell.id }),
                "instanceArrayIndex": try XCTUnwrap(grassCell.instances.firstIndex { $0.id == grass.id })],
            "cases": cases,
            "limits": ["Diagnostic replay only evaluates ordinary instance rows in the current resource-cell projection; static resources and point-stream per-record choices are not included.",
                "Actual chooser early errors or forced/unknown-camera returns have null projected pixels; no surrogate calculation.",
                "No missing asset qualification, source role alteration or successful full-scene residency plan."]]
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: output, options: .atomic)
    }
}
#endif
