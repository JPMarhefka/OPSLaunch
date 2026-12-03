// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeCameraSamplePreparationTests: XCTestCase {
    private final class LockedObservation: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Bool] = []
        private var count = 0

        func append(isMainThread: Bool) {
            lock.lock()
            values.append(isMainThread)
            lock.unlock()
        }

        func increment() -> Int {
            lock.lock()
            count += 1
            let value = count
            lock.unlock()
            return value
        }

        var allValues: [Bool] {
            lock.lock()
            let copy = values
            lock.unlock()
            return copy
        }
    }

    private func request(camera: RangeSimulationCamera = .tee,
                         playback: TrajectoryPlayback? = nil,
                         cacheKey: String = "context|epoch:1|tee",
                         teeViewpoint: RangeTeeViewpoint = .authored) throws -> RangeCameraSamplePreparationRequest {
        let context = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange)
        let target = try XCTUnwrap(context.sceneManifest.targets.first)
        let viewport = try RangeViewport(widthPoints: 852, heightPoints: 393, scale: 3)
        let assets: RangeBakedAssetManifest
        if camera == .followBall {
            let base = try XCTUnwrap(context.visualManifest.cameraPresets.first)
            let follow = RangeBakedCameraPreset(
                id: "camera.follow",
                family: "followBall",
                positionRealityKit: base.positionRealityKit,
                lookAtRealityKit: base.lookAtRealityKit,
                upRealityKit: base.upRealityKit,
                verticalFOVDegrees: base.verticalFOVDegrees,
                nearMeters: base.nearMeters,
                farMeters: base.farMeters,
                cellIDs: base.cellIDs,
                lightingDependencies: base.lightingDependencies)
            assets = RangeBakedAssetManifest(
                schemaVersion: context.visualManifest.schemaVersion,
                sceneID: context.visualManifest.sceneID,
                source: context.visualManifest.source,
                nativeToOPSCalibration: context.visualManifest.nativeToOPSCalibration,
                visualCoordinateSystem: context.visualManifest.visualCoordinateSystem,
                metersPerUnit: context.visualManifest.metersPerUnit,
                axisTransformApplied: context.visualManifest.axisTransformApplied,
                resources: context.visualManifest.resources,
                materials: context.visualManifest.materials,
                prototypes: context.visualManifest.prototypes,
                cells: context.visualManifest.cells,
                globalCellIDs: context.visualManifest.globalCellIDs,
                profiles: context.visualManifest.profiles,
                cameraPresets: context.visualManifest.cameraPresets + [follow],
                anchorsOPS: context.visualManifest.anchorsOPS,
                physicsScenePath: context.visualManifest.physicsScenePath,
                attribution: context.visualManifest.attribution,
                lighting: context.visualManifest.lighting,
                roleScopedShadowSelection: context.visualManifest.roleScopedShadowSelection,
                wholeCandidateReconciliationV28: context.visualManifest.wholeCandidateReconciliationV28)
        } else {
            assets = context.visualManifest
        }
        return RangeCameraSamplePreparationRequest(
            playback: playback,
            target: target,
            scene: context.sceneManifest,
            assets: assets,
            camera: camera,
            viewport: viewport,
            cacheKey: cacheKey,
            contextLoadGeneration: 11,
            manifestGeneration: 13,
            trajectoryEpoch: 17,
            residencySerial: 19,
            requestElapsedSeconds: 0,
            teeViewpoint: teeViewpoint)
    }

    func testElevatedTeeKeepsAuthoredFrustumAndPlacesEyeBehindLaunchBall() throws {
        let request = try request()
        let authored = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport,
            teeViewpoint: .authored).first
        let elevated = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport,
            teeViewpoint: .elevatedBehindBall).first
        let authoredSample = try XCTUnwrap(authored)
        let elevatedSample = try XCTUnwrap(elevated)

        XCTAssertNotEqual(elevatedSample.positionRealityKit, authoredSample.positionRealityKit)
        XCTAssertEqual(elevatedSample.lookAtRealityKit, authoredSample.lookAtRealityKit)
        XCTAssertEqual(elevatedSample.upRealityKit, authoredSample.upRealityKit)
        XCTAssertEqual(elevatedSample.verticalFOVDegrees, authoredSample.verticalFOVDegrees)
        XCTAssertEqual(elevatedSample.nearMeters, authoredSample.nearMeters)
        XCTAssertEqual(elevatedSample.farMeters, authoredSample.farMeters)
        XCTAssertEqual(elevatedSample.cellIDs, authoredSample.cellIDs)
        XCTAssertEqual(elevatedSample.contextAuthority, .staticTee)

        let ground = RangeRealityCoordinateAdapter.realityKitPosition(from: request.scene.launchAnchor.groundPositionMeters)
        let ball = RangeRealityCoordinateAdapter.realityKitBallCenter(
            from: request.scene.launchAnchor.groundPositionMeters,
            radiusMeters: request.scene.launchAnchor.ballRadiusMeters)
        XCTAssertEqual(elevatedSample.positionRealityKit.y, ground.y + 4, accuracy: 1e-9)
        let authoredForward = authoredSample.lookAtRealityKit - authoredSample.positionRealityKit
        let horizontalForward = Vector3D(authoredForward.x, 0, authoredForward.z).normalized()
        let behindOffset = Vector3D(elevatedSample.positionRealityKit.x - ball.x,
                                    0,
                                    elevatedSample.positionRealityKit.z - ball.z)
        XCTAssertNotNil(horizontalForward)
        XCTAssertEqual(behindOffset.magnitude, 20, accuracy: 1e-9)
        XCTAssertEqual(behindOffset.dot(horizontalForward ?? .zero), -20, accuracy: 1e-9)
    }

    func testDefaultTeeViewpointMatchesExplicitAuthoredViewpoint() throws {
        let request = try request()
        let implicit = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport)
        let explicit = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport,
            teeViewpoint: .authored)
        XCTAssertEqual(implicit, explicit)
    }

    func testFollowIdleUsesAuthoredTeeFramingUntilPlaybackIsReady() throws {
        let teeRequest = try request(camera: .tee)
        let followRequest = try request(camera: .followBall)
        let tee = try XCTUnwrap(RangeCameraPathBuilder.samples(
            playback: nil,
            target: teeRequest.target,
            scene: teeRequest.scene,
            assets: teeRequest.assets,
            camera: .tee,
            viewport: teeRequest.viewport).first)
        let follow = try XCTUnwrap(RangeCameraPathBuilder.samples(
            playback: nil,
            target: followRequest.target,
            scene: followRequest.scene,
            assets: followRequest.assets,
            camera: .followBall,
            viewport: followRequest.viewport).first)

        XCTAssertEqual(follow.positionRealityKit, tee.positionRealityKit)
        XCTAssertEqual(follow.lookAtRealityKit, tee.lookAtRealityKit)
        XCTAssertEqual(follow.upRealityKit, tee.upRealityKit)
        XCTAssertEqual(follow.verticalFOVDegrees, tee.verticalFOVDegrees)
        XCTAssertEqual(follow.nearMeters, tee.nearMeters)
        XCTAssertEqual(follow.farMeters, tee.farMeters)
        XCTAssertEqual(follow.cellIDs, tee.cellIDs)
        XCTAssertEqual(follow.contextAuthority, .staticTee)
    }

    func testFollowPresentationHoldsStoppedBallForOneSecondOnlyWithLiveRenderClock() {
        let moving = TrajectoryPlaybackFrame(timeSeconds: 1.25,
                                             normalizedProgress: 0.8,
                                             positionMeters: Vector3D(12, 0, 0.2),
                                             velocityMetersPerSecond: Vector3D(2, 0, 0),
                                             phase: .roll)
        let stopped = TrajectoryPlaybackFrame(timeSeconds: 2.0,
                                              normalizedProgress: 1,
                                              positionMeters: Vector3D(14, 0, 0.2),
                                              velocityMetersPerSecond: .zero,
                                              phase: .stopped)

        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.follow", frame: nil, renderElapsed: nil),
            "camera.tee")
        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.follow", frame: moving, renderElapsed: nil),
            "camera.follow")
        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.follow", frame: stopped, renderElapsed: 2.999),
            "camera.follow")
        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.follow", frame: stopped, renderElapsed: 3.0),
            "camera.tee")
        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.follow", frame: stopped, renderElapsed: nil),
            "camera.tee")

        // A new replay revision with a live moving frame immediately chases
        // again; the prior stopped hold must not leak across shots.
        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.follow", frame: moving, renderElapsed: 0.05),
            "camera.follow")
        XCTAssertEqual(
            RangeFollowPresentationPolicy.effectiveCameraID(
                selectedCameraID: "camera.tee", frame: stopped, renderElapsed: 2.5),
            "camera.tee")
    }

    private func landingPlayback(surface: GroundSurfaceKind? = .rough,
                                 terrainRegionID: String? = "challenge-rough") -> TrajectoryPlayback {
        let frames = [
            TrajectoryPlaybackFrame(timeSeconds: 0,
                                    normalizedProgress: 0,
                                    positionMeters: Vector3D(0, 0, 1.2),
                                    velocityMetersPerSecond: Vector3D(18, 0, -3),
                                    phase: .flight),
            TrajectoryPlaybackFrame(timeSeconds: 1.0,
                                    normalizedProgress: 0.5,
                                    positionMeters: Vector3D(18, 0, 0),
                                    velocityMetersPerSecond: Vector3D(7, 0, -1),
                                    phase: .flight,
                                    surfaceKind: surface,
                                    terrainRegionID: terrainRegionID),
            TrajectoryPlaybackFrame(timeSeconds: 1.1,
                                    normalizedProgress: 0.55,
                                    positionMeters: Vector3D(18.8, 0, 0),
                                    velocityMetersPerSecond: Vector3D(7, 0, 0),
                                    phase: .roll,
                                    surfaceKind: surface,
                                    terrainRegionID: terrainRegionID),
            TrajectoryPlaybackFrame(timeSeconds: 1.5,
                                    normalizedProgress: 0.75,
                                    positionMeters: Vector3D(21.6, 0, 0),
                                    velocityMetersPerSecond: Vector3D(4, 0, 0),
                                    phase: .roll,
                                    surfaceKind: surface,
                                    terrainRegionID: terrainRegionID),
            TrajectoryPlaybackFrame(timeSeconds: 2.0,
                                    normalizedProgress: 1,
                                    positionMeters: Vector3D(23, 0, 0),
                                    velocityMetersPerSecond: .zero,
                                    phase: .stopped,
                                    surfaceKind: surface,
                                    terrainRegionID: terrainRegionID)
        ]
        let events = [
            TrajectoryPlaybackEvent(kind: .landing,
                                    timeSeconds: 1.0,
                                    positionMeters: Vector3D(18, 0, 0),
                                    toSurfaceKind: surface,
                                    terrainRegionID: terrainRegionID),
            TrajectoryPlaybackEvent(kind: .rollStarted,
                                    timeSeconds: 1.1,
                                    positionMeters: Vector3D(18.8, 0, 0)),
            TrajectoryPlaybackEvent(kind: .stopped,
                                    timeSeconds: 2.0,
                                    positionMeters: Vector3D(23, 0, 0))
        ]
        return TrajectoryPlayback(frames: frames, events: events, durationSeconds: 2, frameRateHz: 10)
    }

    func testLandingTracksBallAfterFirstContactAcrossOffGreenRoll() throws {
        let request = try request(camera: .landing, playback: landingPlayback())
        let samples = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: .landing,
            viewport: request.viewport)
        let contact = try XCTUnwrap(samples.first(where: { $0.timeSeconds == 1.0 }))
        let roll = try XCTUnwrap(samples.first(where: { $0.timeSeconds == 1.5 }))
        let stopped = try XCTUnwrap(samples.first(where: { $0.timeSeconds == 2.0 }))
        let contactBall = RangeRealityCoordinateAdapter.realityKitBallCenter(from: Vector3D(18, 0, 0))
        let rollBall = RangeRealityCoordinateAdapter.realityKitBallCenter(from: Vector3D(21.6, 0, 0))
        let stoppedBall = RangeRealityCoordinateAdapter.realityKitBallCenter(from: Vector3D(23, 0, 0))

        assertVector(contact.lookAtRealityKit, equals: contactBall)
        assertVector(roll.lookAtRealityKit, equals: rollBall)
        assertVector(stopped.lookAtRealityKit, equals: stoppedBall)
        XCTAssertNotEqual(roll.lookAtRealityKit, contact.lookAtRealityKit)
        XCTAssertTrue([contact, roll, stopped].allSatisfy { $0.positionRealityKit.isFinite && $0.lookAtRealityKit.isFinite })
    }

    private func assertVector(_ actual: Vector3D, equals expected: Vector3D,
                              accuracy: Double = 1e-9,
                              file: StaticString = #filePath,
                              line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: accuracy, file: file, line: line)
    }

    func testViewpointIsForwardedByWorkerAndSeparatesPreparationIdentity() throws {
        let authored = try request(teeViewpoint: .authored)
        let elevated = try request(teeViewpoint: .elevatedBehindBall)
        XCTAssertNotEqual(authored.identity, elevated.identity)
        let authoredResult = try RangeCameraSamplePreparationWorker.prepare(authored)
        let elevatedResult = try RangeCameraSamplePreparationWorker.prepare(elevated)
        XCTAssertNotEqual(authoredResult.samples, elevatedResult.samples)
        XCTAssertNotEqual(authoredResult.samples.first?.positionRealityKit,
                          elevatedResult.samples.first?.positionRealityKit)
    }

    func testNonTeeCamerasIgnoreTeeViewpointSelection() throws {
        let authored = try request(camera: .hole, teeViewpoint: .authored)
        let elevated = try request(camera: .hole, teeViewpoint: .elevatedBehindBall)
        XCTAssertEqual(
            try RangeCameraPathBuilder.samples(playback: authored.playback,
                                               target: authored.target,
                                               scene: authored.scene,
                                               assets: authored.assets,
                                               camera: authored.camera,
                                               viewport: authored.viewport,
                                               teeViewpoint: authored.teeViewpoint),
            try RangeCameraPathBuilder.samples(playback: elevated.playback,
                                               target: elevated.target,
                                               scene: elevated.scene,
                                               assets: elevated.assets,
                                               camera: elevated.camera,
                                               viewport: elevated.viewport,
                                               teeViewpoint: elevated.teeViewpoint))
    }

    private func followPlayback(frameCount: Int) throws -> TrajectoryPlayback {
        let frames = (0..<frameCount).map { index in
            let time = Double(index) / 60
            return TrajectoryPlaybackFrame(
                timeSeconds: time,
                normalizedProgress: Double(index) / Double(max(1, frameCount - 1)),
                positionMeters: Vector3D(Double(index) * 0.1, 0, 0.25),
                velocityMetersPerSecond: Vector3D(6, 0, 0),
                phase: .flight)
        }
        return TrajectoryPlayback(frames: frames,
                                  events: [],
                                  durationSeconds: frames.last?.timeSeconds ?? 0,
                                  frameRateHz: 60)
    }

    func testPreparationPreservesSynchronousBuilderOutput() throws {
        let request = try request()
        let expected = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport)

        let prepared = try RangeCameraSamplePreparationWorker.prepare(request)

        XCTAssertEqual(prepared.identity, request.identity)
        XCTAssertEqual(prepared.samples, expected)
    }

    func testFollowPreparationPreservesFullSynchronousBuilderOutput() throws {
        let request = try request(camera: .followBall,
                                  playback: try followPlayback(frameCount: 240),
                                  cacheKey: "context|epoch:1|follow")
        let expected = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport)

        let prepared = try RangeCameraSamplePreparationWorker.prepare(request)

        XCTAssertEqual(prepared.identity, request.identity)
        XCTAssertEqual(prepared.samples, expected)
        XCTAssertGreaterThan(prepared.samples.count, 1)
    }

    func testCacheMissPreparationExecutesOffMainActor() async throws {
        let request = try request()
        let observation = LockedObservation()
        let prepared = try await RangeCameraSamplePreparationWorker.prepareOffMain(
            request,
            cancellationCheck: { observation.append(isMainThread: Thread.isMainThread) })

        XCTAssertFalse(prepared.samples.isEmpty)
        XCTAssertFalse(observation.allValues.isEmpty)
        XCTAssertTrue(observation.allValues.allSatisfy { !$0 })
    }

    func testBuilderCancellationIsObservedDuringExpensiveFollowLoop() throws {
        let request = try request(camera: .followBall, playback: try followPlayback(frameCount: 2_000))
        let observation = LockedObservation()

        XCTAssertThrowsError(try RangeCameraSamplePreparationWorker.prepare(
            request,
            cancellationCheck: {
                if observation.increment() > 3 { throw CancellationError() }
            })) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertGreaterThan(observation.increment(), 3)
    }

    func testDetachedCancellationPropagatesToSampleWorker() async throws {
        let request = try request(camera: .followBall, playback: try followPlayback(frameCount: 20_000))
        let task = Task {
            try await RangeCameraSamplePreparationWorker.prepareOffMain(request)
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("cancelled sample preparation must not return a candidate")
        } catch is CancellationError {
            // Expected: parent cancellation reaches the detached worker.
        }
    }

    func testStalePreparationIdentityCannotBeAcceptedAfterSupersession() throws {
        let oldRequest = try request(cacheKey: "context|epoch:1|tee")
        var newRequest = try request(cacheKey: "context|epoch:1|follow")
        newRequest = RangeCameraSamplePreparationRequest(
            playback: newRequest.playback,
            target: newRequest.target,
            scene: newRequest.scene,
            assets: newRequest.assets,
            camera: newRequest.camera,
            viewport: newRequest.viewport,
            cacheKey: newRequest.cacheKey,
            contextLoadGeneration: newRequest.contextLoadGeneration + 1,
            manifestGeneration: newRequest.manifestGeneration,
            trajectoryEpoch: newRequest.trajectoryEpoch,
            residencySerial: newRequest.residencySerial + 1,
            requestElapsedSeconds: newRequest.requestElapsedSeconds)

        XCTAssertNotEqual(oldRequest.identity, newRequest.identity)
        let oldResult = try RangeCameraSamplePreparationWorker.prepare(oldRequest)
        XCTAssertFalse(oldResult.identity == newRequest.identity)
    }

    func testFailedPreparationDoesNotPreventAValidRetry() throws {
        let request = try request()
        let observation = LockedObservation()
        XCTAssertThrowsError(try RangeCameraSamplePreparationWorker.prepare(
            request,
            cancellationCheck: {
                if observation.increment() == 1 { throw CancellationError() }
            }))

        let retry = try RangeCameraSamplePreparationWorker.prepare(request)
        XCTAssertEqual(retry.identity, request.identity)
        XCTAssertFalse(retry.samples.isEmpty)
    }
}
