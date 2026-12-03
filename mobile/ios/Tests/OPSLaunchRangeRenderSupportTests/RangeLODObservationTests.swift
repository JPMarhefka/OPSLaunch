// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeLODObservationTests: XCTestCase {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [RangeLODDiagnosticObservation] = []
        func append(_ value: RangeLODDiagnosticObservation) { lock.lock(); defer { lock.unlock() }; values.append(value) }
        var rows: [RangeLODDiagnosticObservation] { lock.lock(); defer { lock.unlock() }; return values }
    }

    func testObserverDoesNotChangeSelectionsAndRecordsActualProjection() throws {
        let assets = fixture(includeFailure: false)
        var plain = try RangeResidencyPlanner(assets: assets)
        var observed = try RangeResidencyPlanner(assets: assets)
        let recorder = Recorder()
        observed.lodDiagnosticRequestID = "fixture|production"
        observed.lodDiagnosticObserver = { recorder.append($0) }
        let a = try plain.update(samples: [sample], currentTimeSeconds: 0, profileID: "performance", residentResourceIDs: [], nowSeconds: 0)
        let b = try observed.update(samples: [sample], currentTimeSeconds: 0, profileID: "performance", residentResourceIDs: [], nowSeconds: 0)
        XCTAssertEqual(a, b)
        let row = try XCTUnwrap(recorder.rows.first)
        XCTAssertEqual(row.requestID, "fixture|production")
        XCTAssertEqual(row.instanceID, "good")
        XCTAssertEqual(row.selectedLOD?.id, "near")
        XCTAssertEqual(row.branchReason, "projectedBand")
        XCTAssertGreaterThan(try XCTUnwrap(row.rawProjectedPixels), 100)
        XCTAssertEqual(row.rawProjectedPixels, row.cappedProjectedPixels)
        XCTAssertNil(row.error)
        XCTAssertFalse(row.forceSourceHero)
    }

    func testReplayRetainsPerOwnerFailureAndContinuesWithoutChangingProductionError() throws {
        let assets = fixture(includeFailure: true)
        var plain = try RangeResidencyPlanner(assets: assets)
        var observed = try RangeResidencyPlanner(assets: assets)
        let recorder = Recorder()
        observed.lodDiagnosticObserver = { recorder.append($0) }
        for planner in [plain, observed] {
            var p = planner
            XCTAssertThrowsError(try p.update(samples: [sample], currentTimeSeconds: 0, profileID: "performance", residentResourceIDs: [], nowSeconds: 0)) {
                XCTAssertEqual($0 as? RangeResidencyPlannerError, .noCompatibleSourceHero("bad"))
            }
        }
        let failure = try XCTUnwrap(recorder.rows.first)
        XCTAssertEqual(failure.branchReason, "noCompatibleProfileLOD")
        XCTAssertNil(failure.rawProjectedPixels)
        XCTAssertNil(failure.selectedLOD)
        XCTAssertNotNil(failure.error)
        let replay = try plain.diagnosticReplayCurrentOwners(samples: [sample], currentTimeSeconds: 0, profileID: "performance")
        XCTAssertEqual(replay.expectedOwnerCount, 2)
        XCTAssertEqual(replay.visitedOwnerCount, 2)
        XCTAssertEqual(replay.cullFilteredOwnerCount, 0)
        XCTAssertEqual(replay.errorCount, 1)
        XCTAssertEqual(replay.owners.first(where: { $0.instanceID == "good" })?.selectedLODID, "near")
        XCTAssertNotNil(replay.owners.first(where: { $0.instanceID == "bad" })?.error)
    }

    func testUnknownCameraDoesNotInventProjectedPixelsAndCancellationStopsReplay() throws {
        var planner = try RangeResidencyPlanner(assets: fixture(includeFailure: false, global: true))
        let recorder = Recorder()
        planner.lodDiagnosticObserver = { recorder.append($0) }
        _ = try planner.update(samples: [], currentTimeSeconds: 0, profileID: "performance", residentResourceIDs: [], nowSeconds: 0)
        let row = try XCTUnwrap(recorder.rows.first)
        XCTAssertEqual(row.branchReason, "unknownCameraOrTransformAuthoredLOD")
        XCTAssertNil(row.rawProjectedPixels)
        XCTAssertNil(row.cappedProjectedPixels)
        XCTAssertEqual(row.selectedLOD?.id, "far")
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        XCTAssertTrue(encoded["rawProjectedPixels"] is NSNull)
        XCTAssertTrue(encoded["cappedProjectedPixels"] is NSNull)
        XCTAssertThrowsError(try planner.diagnosticReplayCurrentOwners(samples: [sample], currentTimeSeconds: 0, profileID: "performance", cancellationCheck: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testReplayCountsFilteredOwnersAndChooserRecordsBackgroundCap() throws {
        var planner = try RangeResidencyPlanner(assets: fixture(includeFailure: false, includeOutsideOwner: true, category: "terrain"))
        let recorder = Recorder()
        planner.lodDiagnosticObserver = { recorder.append($0) }
        let replay = try planner.diagnosticReplayCurrentOwners(samples: [sample], currentTimeSeconds: 0, profileID: "performance")
        XCTAssertEqual(replay.expectedOwnerCount, 2)
        XCTAssertEqual(replay.visitedOwnerCount, 1)
        XCTAssertEqual(replay.cullFilteredOwnerCount, 1)
        XCTAssertEqual(replay.owners.first { $0.instanceID == "outside" }?.selectionStatus, "filteredByAssemblyScope")
        let row = try XCTUnwrap(recorder.rows.first)
        XCTAssertGreaterThan(try XCTUnwrap(row.rawProjectedPixels), 100)
        XCTAssertEqual(row.cappedProjectedPixels, 0)
        XCTAssertEqual(row.selectedLOD?.id, "far")
    }

    private var sample: RangeCameraSample {
        RangeCameraSample(timeSeconds: 0, positionRealityKit: Vector3D(0, 0, 0), lookAtRealityKit: Vector3D(0, 0, -10), upRealityKit: Vector3D(0, 1, 0), verticalFOVDegrees: 60, aspect: 1, nearMeters: 0.05, farMeters: 100, viewportHeightPixels: 1000, cellIDs: ["cell"])
    }

    private func fixture(includeFailure: Bool, global: Bool = false, includeOutsideOwner: Bool = false, category: String = "tree") -> RangeBakedAssetManifest {
        let base = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        let lods = [RangeBakedLODVariant(id: "near", resourceID: "near-model", minProjectedPixels: 100, triangleCount: 20, textureTier: "fixture"),
                    RangeBakedLODVariant(id: "far", resourceID: "far-model", maxProjectedPixels: 100, triangleCount: 2, textureTier: "fixture")]
        var prototypes = [RangeBakedPrototype(id: "ok", category: category, lods: lods, materialBindings: [:], boundsMinimum: Vector3D(-1, -1, -1), boundsMaximum: Vector3D(1, 1, 1))]
        let matrix: [Double] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,-10,1]
        var owners = [RangeBakedInstance(id: "good", prototypeID: "ok", transformColumnMajor: matrix, lodID: "far")]
        if includeOutsideOwner {
            var outside = matrix; outside[12] = 1000
            owners.append(RangeBakedInstance(id: "outside", prototypeID: "ok", transformColumnMajor: outside, lodID: "far"))
        }
        if includeFailure {
            prototypes.append(RangeBakedPrototype(id: "incompatible", category: "tree", lods: [RangeBakedLODVariant(id: "quality-only", resourceID: "near-model", triangleCount: 20, textureTier: "hero4k")], materialBindings: [:], boundsMinimum: Vector3D(-1, -1, -1), boundsMaximum: Vector3D(1, 1, 1)))
            owners.insert(RangeBakedInstance(id: "bad", prototypeID: "incompatible", transformColumnMajor: matrix), at: 0)
        }
        return RangeBakedAssetManifest(sceneID: base.sceneID, source: base.source, visualCoordinateSystem: base.visualCoordinateSystem, metersPerUnit: 1, axisTransformApplied: true,
            resources: lods.map { RangeBakedResource(id: $0.resourceID, kind: .model, path: "\($0.id).usdz", sha256: String(repeating: "a", count: 64), residencyGroup: "fixture", estimatedDecodedBytes: 64, triangleCount: $0.triangleCount) }, materials: [], prototypes: prototypes,
            cells: [RangeBakedCell(id: "cell", boundsMinimum: Vector3D(-2, -2, -12), boundsMaximum: Vector3D(2, 2, -8), instances: owners, isGlobal: global)], globalCellIDs: global ? ["cell"] : [], profiles: base.profiles, cameraPresets: base.cameraPresets, anchorsOPS: base.anchorsOPS, physicsScenePath: base.physicsScenePath)
    }
}
#endif
