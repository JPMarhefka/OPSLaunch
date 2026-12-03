// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
import CryptoKit
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29RangeShotAnalysisTests: XCTestCase {
    private let expectedPhysicsSHA256 = "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df"

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func physicsURL() -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment[
            "OPSLAUNCH_NATIVE29_PHYSICS_FIXTURE"]
            ?? "/private/var/empty/OPSLaunch/range_scene_native29.json")
    }

    private func fixture() throws -> RangeSceneManifest {
        let url = physicsURL()
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path),
                          "Private Native29 physics fixture is not staged")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(digest(data), expectedPhysicsSHA256)
        return try Native29RangeScene.decode(data: data)
    }

    private func acceptedRecord(capturedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
                               spinRPM: Double = 3_200,
                               spinConfidence: Float = 0.95,
                               spinKind: String = "MEASURED") -> ShotRecord {
        let club = ClubCatalog.defaults[0]
        let metrics: [String: MetricValue] = [
            "metric_1": MetricValue(value: 141.5665, unit: "mph", source: "ops243_iq", validity: .valid, confidence: 0.99, kind: "MEASURED"),
            "metric_5": MetricValue(value: spinRPM, unit: "rpm", source: "ops243_iq", validity: .estimated, confidence: spinConfidence, kind: spinKind)
        ]
        let radial: [Float] = [141.5665, 142.3326, 142.8695, 143.2600, 143.5526, 143.7774]
        var points: [ShotResultEvidencePoint] = []
        points.reserveCapacity(6)
        for index in 0..<6 {
            points.append(ShotResultEvidencePoint(
                timeOffsetUS: UInt32(4_000 + index * 4_000),
                radialSpeedMPH: radial[index],
                normalizedWeight: 1,
                recordIndex: UInt16(index),
                peakIndex: 0))
        }
        let evidence = ShotResultEvidence(clippingFlags: 0,
                                          impactOffsetUS: 2_000,
                                          selectedRecordIndex: 0,
                                          selectedPeakIndex: 0,
                                          impactSource: 1,
                                          impactReason: 8,
                                          selectedSpeedMPH: 141.5665,
                                          points: points)
        return ShotRecord(id: UUID(uuidString: "B4E6F9A1-0DF2-4FC5-8D34-CE4D2B999001")!,
                          deviceID: "native29-fixture",
                          deviceSequence: 42,
                          capturedAt: capturedAt,
                          deviceCompletedAtUS: 9_000,
                          transport: .live,
                          clubID: club.id,
                          analysisClubSnapshot: club,
                          measurements: ShotMeasurements(metrics: metrics),
                          launchEvidence: evidence)
    }

    func testPhysicsFixtureHashAnchorsTerrainAndCoordinateRadiusContract() throws {
        let scene = try fixture()
        XCTAssertEqual(scene.id, "ops-private-range-pass29-native29")
        XCTAssertEqual(scene.schemaVersion, 2)
        XCTAssertEqual(scene.physicsMode, .heightAwareV2)
        XCTAssertEqual(scene.terrainMesh?.vertices.count, 8_457)
        XCTAssertEqual(scene.terrainMesh?.triangleCount, 16_384)
        XCTAssertEqual(scene.terrainMesh?.outsideBehavior, .reject)
        XCTAssertEqual(scene.launchAnchor.sourceLaunchSeatMeters, Vector3D(-8.600000381469727, 0, 0.052435532212257385))
        XCTAssertEqual(scene.launchAnchor.sourceBallCenterMeters, Vector3D(-8.600000381469727, 0, 0.07378552854061127))
        XCTAssertEqual(scene.launchAnchor.ballRadiusMeters, 0.021349996328353882, accuracy: 1e-12)
        XCTAssertTrue(scene.launchAnchor.sourceObjectIDs.contains("Shot_Teed_Ball"))

        let center = RangeRealityCoordinateAdapter.realityKitBallCenter(
            from: scene.launchAnchor.sourceLaunchSeatMeters!,
            radiusMeters: scene.launchAnchor.ballRadiusMeters)
        XCTAssertEqual(center, Vector3D(0.0, 0.07378552854061127, 8.600000381469727))
    }

    func testNativeRequestFreezesAimAndKeysFullAcceptedIdentity() throws {
        let scene = try fixture()
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let record = acceptedRecord()
        let target = try XCTUnwrap(scene.targets.first)
        let request = try XCTUnwrap(Native29RangeShotAnalysis.Request(record: record,
                                                                        target: target,
                                                                        context: context,
                                                                        generation: 7))
        XCTAssertEqual(request.aim.teeOriginMeters, scene.launchAnchor.sourceLaunchSeatMeters)
        XCTAssertEqual(request.aim.flagPositionMeters, target.flagPositionMeters)
        XCTAssertEqual(request.key.sceneID, scene.id)
        XCTAssertEqual(request.key.targetID, target.id)
        XCTAssertEqual(request.key.deviceID, record.deviceID)
        XCTAssertEqual(request.key.deviceSequence, record.deviceSequence)
        XCTAssertEqual(request.key.deviceCompletedAtUS, record.deviceCompletedAtUS)
        XCTAssertEqual(request.key.capturedAt, record.capturedAt)
        XCTAssertEqual(request.key.contextIdentity, context.identity.composite)
        XCTAssertEqual(request.key.generation, 7)

        let retargeted = try XCTUnwrap(Native29RangeShotAnalysis.Request(record: record,
                                                                          target: scene.targets[1],
                                                                          context: context,
                                                                          generation: 8))
        XCTAssertNotEqual(request.key, retargeted.key)
        XCTAssertNotEqual(request.aim.flagPositionMeters, retargeted.aim.flagPositionMeters)

        let replaced = acceptedRecord(capturedAt: record.capturedAt.addingTimeInterval(1))
        XCTAssertFalse(request.input.matches(record: replaced))

        let replacedContext = Native29RangeSourceContext(
            rootPath: context.rootPath,
            visualManifest: context.visualManifest,
            sceneManifest: context.sceneManifest,
            visualManifestSHA256: "fixture-visual-replacement",
            physicsSHA256: context.physicsSHA256)
        let replacedContextRequest = try XCTUnwrap(Native29RangeShotAnalysis.Request(
            record: record,
            target: target,
            context: replacedContext,
            generation: 7))
        XCTAssertNotEqual(request.key.contextIdentity, replacedContextRequest.key.contextIdentity)
    }

    func testSourceContextRejectsChangedSchemaValidVisualAndPhysicsBytes() throws {
        let scene = try fixture()
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let visualData = try JSONEncoder().encode(context.visualManifest)
        let physicsData = try Data(contentsOf: physicsURL())
        let visualDigest = digest(visualData)
        let physicsDigest = digest(physicsData)
        let root = try Native29TestScratch.makeDirectory(prefix: "native29-context")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("physics"), withIntermediateDirectories: true)
        try visualData.write(to: root.appendingPathComponent("mobile_manifest.json"))
        try physicsData.write(to: root.appendingPathComponent("physics/range_scene_native29.json"))

        XCTAssertNoThrow(try Native29RangeSourceContext.load(
            rootURL: root,
            expectedVisualManifestSHA256: visualDigest,
            expectedPhysicsSHA256: physicsDigest))

        var changedVisual = try XCTUnwrap(JSONSerialization.jsonObject(with: visualData) as? [String: Any])
        changedVisual["attribution"] = ["schema-valid-replacement"]
        try JSONSerialization.data(withJSONObject: changedVisual, options: [.sortedKeys])
            .write(to: root.appendingPathComponent("mobile_manifest.json"))
        XCTAssertThrowsError(try Native29RangeSourceContext.load(
            rootURL: root,
            expectedVisualManifestSHA256: visualDigest,
            expectedPhysicsSHA256: physicsDigest)) { error in
            guard case Native29RangeSourceContextError.manifestHashMismatch = error else {
                return XCTFail("expected pinned visual hash rejection, got \(error)")
            }
        }

        try visualData.write(to: root.appendingPathComponent("mobile_manifest.json"))
        var changedPhysics = try XCTUnwrap(JSONSerialization.jsonObject(with: physicsData) as? [String: Any])
        changedPhysics["deterministicSeed"] = 0xA11CE29
        try JSONSerialization.data(withJSONObject: changedPhysics, options: [.sortedKeys])
            .write(to: root.appendingPathComponent("physics/range_scene_native29.json"))
        XCTAssertThrowsError(try Native29RangeSourceContext.load(
            rootURL: root,
            expectedVisualManifestSHA256: visualDigest,
            expectedPhysicsSHA256: physicsDigest)) { error in
            guard case Native29RangeSourceContextError.physicsHashMismatch = error else {
                return XCTFail("expected pinned physics hash rejection, got \(error)")
            }
        }
    }

    func testOffMainNativeAnalysisUsesFreshTerrainPathAndPreservesAimOnce() async throws {
        let scene = try fixture()
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let target = try XCTUnwrap(scene.targets.first)
        let request = try XCTUnwrap(Native29RangeShotAnalysis.Request(record: acceptedRecord(),
                                                                        target: target,
                                                                        context: context,
                                                                        generation: 1))
        let analysis = await Native29RangeShotAnalysis.calculateOffMain(request)
        let result = try XCTUnwrap(analysis)
        XCTAssertEqual(result.modelVersion, "ops-trajectory-v2-height-aware")
        XCTAssertGreaterThanOrEqual(result.points.count, 2)
        XCTAssertEqual(result.points.first?.positionMeters, request.aim.teeOriginMeters)
        XCTAssertTrue(result.points.allSatisfy(\.positionMeters.isFinite))
    }

    func testHeightAwareRangeUsesEstimatedIQSpinAtExactWireConfidenceBoundary() throws {
        let scene = try fixture()
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let target = try XCTUnwrap(scene.targets.first)
        let request = try XCTUnwrap(Native29RangeShotAnalysis.Request(
            record: acceptedRecord(spinRPM: 2_310, spinConfidence: 0.7,
                                   spinKind: "ESTIMATED"),
            target: target, context: context, generation: 4))
        let analysis = try XCTUnwrap(Native29RangeShotAnalysis.calculate(request: request))

        XCTAssertEqual(try XCTUnwrap(analysis.points.first?.spinRPM),
                       2_310, accuracy: 1e-9)
        XCTAssertTrue(analysis.assumptions.contains(.sensorDerivedSpin))
        XCTAssertFalse(analysis.assumptions.contains(.clubTypicalSpin))

        let below = acceptedRecord(spinRPM: 2_310,
                                   spinConfidence: SensorSpinContract.minimumConfidence.nextDown,
                                   spinKind: "ESTIMATED")
        let fallbackRequest = try XCTUnwrap(Native29RangeShotAnalysis.Request(
            record: below, target: target, context: context, generation: 5))
        let fallback = try XCTUnwrap(Native29RangeShotAnalysis.calculate(request: fallbackRequest))
        XCTAssertTrue(fallback.assumptions.contains(.clubTypicalSpin))
        XCTAssertFalse(fallback.assumptions.contains(.sensorDerivedSpin))
    }

    func testFrozenRequestRejectsAimThatWouldApplyASecondTransform() throws {
        let scene = try fixture()
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let record = acceptedRecord()
        let target = try XCTUnwrap(scene.targets.first)
        let sourceSeat = try XCTUnwrap(scene.launchAnchor.sourceLaunchSeatMeters)
        let frozenAim = try RangeAimSolution(teeOriginMeters: sourceSeat,
                                              flagPositionMeters: target.flagPositionMeters)
        let rotatedAim = try RangeAimSolution(teeOriginMeters: sourceSeat,
                                              flagPositionMeters: scene.targets[1].flagPositionMeters)
        XCTAssertNil(Native29RangeShotAnalysis.Request(input: LaunchAnalysisInput(record: record),
                                                        target: target,
                                                        context: context,
                                                        aim: rotatedAim,
                                                        generation: 2))
        let request = try XCTUnwrap(Native29RangeShotAnalysis.Request(input: LaunchAnalysisInput(record: record),
                                                                        target: target,
                                                                        context: context,
                                                                        aim: frozenAim,
                                                                        generation: 2))
        XCTAssertEqual(request.aim.yawRadians, atan2(target.flagPositionMeters.y - sourceSeat.y,
                                                     target.flagPositionMeters.x - sourceSeat.x), accuracy: 1e-12)
    }
    func testFrozenProfileReachesFlatAndNativeAnalysisAndInvalidatesRevision() throws {
        let scene = try fixture()
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let target = try XCTUnwrap(scene.targets.first)
        var record = acceptedRecord()
        let geometry = RadarGeometryPrior(geometryRevision: 9)
        let environment = EnvironmentProfile(airDensityKilogramsPerCubicMeter: 1.1, gravityMetersPerSecondSquared: 9.81)
        let profile = LaunchAnalysisProfile(geometry: geometry, environment: environment, geometryProvenance: .userConfigured)
        record.analysisProfile = profile
        let request = try XCTUnwrap(Native29RangeShotAnalysis.Request(record: record, target: target, context: context, generation: 1))
        let flat = LaunchMetricsPipeline.analyze(metrics: request.input.metrics, evidence: request.input.evidence,
            evidenceIssue: request.input.evidenceIssue, club: request.input.club, profile: request.input.profile)
        let native = try XCTUnwrap(Native29RangeShotAnalysis.calculate(request: request))
        XCTAssertEqual(flat.verticalLaunchEstimate?.geometryRevision, 9)
        XCTAssertEqual(native.verticalLaunchEstimate?.geometryRevision, 9)
        XCTAssertEqual(flat.trajectoryAnalysis?.environment, environment)
        XCTAssertEqual(native.environment, environment)
        let frozenRevision = request.key.inputRevision
        record.analysisProfile = .legacy
        XCTAssertEqual(request.input.profile, profile)
        XCTAssertFalse(request.input.matches(record: record))
        let replacement = try XCTUnwrap(Native29RangeShotAnalysis.Request(record: record, target: target, context: context, generation: 1))
        XCTAssertNotEqual(frozenRevision, replacement.key.inputRevision)
    }

}
