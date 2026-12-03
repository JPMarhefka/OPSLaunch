// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchRangeRenderSupport

final class BlenderTeeIntegrationTests: XCTestCase {
    func testDefaultContractBindsTheSealedManifestAndExactPair() throws {
        let contract = BlenderTeeDiagnosticContract.diagnosticDefault

        XCTAssertFalse(contract.admissionAuthorized)
        XCTAssertEqual(contract.defaultManifest.path, "package/mobile_manifest.json")
        XCTAssertEqual(contract.defaultManifest.sha256, "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b")
        XCTAssertNotEqual(contract.defaultManifest.path, "package/mobile_manifest_v48_candidate.json")
        XCTAssertEqual(contract.camera.sourceSHA256, "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7")
        XCTAssertNotEqual(contract.admissionKey.projectionHash, contract.camera.projection.matrixSHA256)
        XCTAssertNil(contract.admissionKey.seed)
        XCTAssertTrue(contract.staticSceneState.contains("seed:unqualified"))

        let pair = try contract.requiredPair()
        XCTAssertEqual(pair.color.dimensions, pair.depth.dimensions)
        XCTAssertEqual(pair.reference.dimensions, pair.color.dimensions)
        XCTAssertEqual(pair.depth.channels, 1)
        XCTAssertEqual(pair.depth.semantic, .cameraZ)
        XCTAssertEqual(pair.depth.cameraZSentinel, 1_000_000_000)
    }

    func testStagedDescriptorMatchesTrustedContract() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let stagedURL = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("OPSLaunchApp/RangeAssets/BlenderTeeContract.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: stagedURL.path),
                          "Private Blender Tee diagnostic bundle is not staged")
        let descriptor = try JSONDecoder().decode(
            BlenderTeeDiagnosticContract.self,
            from: Data(contentsOf: stagedURL)
        )
        XCTAssertEqual(descriptor, BlenderTeeDiagnosticContract.diagnosticDefault)
        XCTAssertNoThrow(try descriptor.requiredPair())
    }

    func testAuthoredProjectionUsesMatrixAndPreservesTopOriginAspect() throws {
        let projection = BlenderTeeDiagnosticContract.diagnosticDefault.camera.projection
        let ball = BlenderTeeVector3(x: -8.600000381469727, y: 0, z: 0.07378552854061127)
        let uv = try XCTUnwrap(projection.project(ball))

        XCTAssertEqual(uv.x, 0.499999821, accuracy: 0.000001)
        XCTAssertEqual(uv.y, 0.094123460, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(projection.cameraZ(of: ball)), 9.024627685, accuracy: 0.000001)
        XCTAssertEqual(projection.viewport.aspect, 2622.0 / 1206.0, accuracy: 0.000001)
        XCTAssertEqual(projection.viewport.pixelAspect, 1, accuracy: 0.000001)
        XCTAssertEqual(1 - uv.y, 0.905876540, accuracy: 0.000001)
        XCTAssertNil(projection.project(BlenderTeeVector3(x: 2_000, y: 0, z: 0)))

        var mutatedMatrix = projection.matrixWorld
        mutatedMatrix[3] += 0.001
        let mutatedProjection = BlenderTeeProjection(
            matrixWorld: mutatedMatrix,
            matrixSHA256: projection.matrixSHA256,
            viewport: projection.viewport,
            clipStart: projection.clipStart,
            clipEnd: projection.clipEnd,
            viewFrameUnitCorners: projection.viewFrameUnitCorners
        )
        XCTAssertNotEqual(mutatedProjection.identitySHA256, projection.identitySHA256)
    }

    func testLateralAndOpaqueBagProbesExerciseUVOrientationAndDepthSemantics() throws {
        let projection = BlenderTeeDiagnosticContract.diagnosticDefault.camera.projection
        let positiveY = try XCTUnwrap(projection.project(BlenderTeeVector3(x: -8.6, y: 1, z: 0.0737855285)))
        let negativeY = try XCTUnwrap(projection.project(BlenderTeeVector3(x: -8.6, y: -1, z: 0.0737855285)))
        XCTAssertLessThan(positiveY.x, 0.5)
        XCTAssertGreaterThan(negativeY.x, 0.5)
        XCTAssertEqual(positiveY.y, negativeY.y, accuracy: 0.000001)

        let bag = BlenderTeeVector3(x: -8.734336853, y: 1.294133186, z: 0.478345901)
        let bagUV = try XCTUnwrap(projection.project(bag))
        XCTAssertEqual(bagUV.x, 0.334561974, accuracy: 0.000001)
        XCTAssertEqual(bagUV.y, 0.199529648, accuracy: 0.000001)
        let bagDepth = BlenderTeeDepthSample(cameraZ: 8.732603073)
        XCTAssertTrue(bagDepth.isFiniteSurface(sentinel: 1_000_000_000))
        XCTAssertTrue(BlenderTeeOcclusionProbe.isSurfaceInFront(staticCameraZ: bagDepth.cameraZ, sphereFrontCameraZ: 9.223757744, sentinel: 1_000_000_000))
        XCTAssertFalse(BlenderTeeOcclusionProbe.isSurfaceInFront(staticCameraZ: 1_000_000_000, sphereFrontCameraZ: 9, sentinel: 1_000_000_000))
    }

    func testSphereFrontSurfaceUsesPerPixelCameraRayAndRejectsBehindSurface() throws {
        let projection = BlenderTeeDiagnosticContract.diagnosticDefault.camera.projection
        let sphere = BlenderTeeSphere(center: BlenderTeeVector3(x: -8.6, y: 0, z: 0.0737855285), radius: 0.02135)
        let center = try XCTUnwrap(projection.project(sphere.center))
        let front = try XCTUnwrap(BlenderTeeOcclusionProbe.sphereFrontCameraZ(at: center, sphere: sphere, projection: projection))
        XCTAssertEqual(front, 9.003561019, accuracy: 0.00002)
        XCTAssertFalse(BlenderTeeOcclusionProbe.isSurfaceInFront(staticCameraZ: 9.434561729, sphereFrontCameraZ: front, sentinel: 1_000_000_000))
        XCTAssertTrue(BlenderTeeOcclusionProbe.isSphereVisible(staticCameraZ: 9.434561729, sphereFrontCameraZ: front, sentinel: 1_000_000_000))

        let lateral = BlenderTeeNormalizedPoint(x: center.x - 0.001, y: center.y)
        XCTAssertNotNil(BlenderTeeOcclusionProbe.sphereFrontCameraZ(at: lateral, sphere: sphere, projection: projection))
    }

    func testMismatchedViewportModeAndDynamicCameraCannotAdmitCachedPair() throws {
        let base = BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey
        XCTAssertTrue(base.isExactTee)
        XCTAssertNoThrow(try BlenderTeeDiagnosticContract.diagnosticDefault.validate(key: base))

        var viewport = base
        viewport.viewport = BlenderTeeViewport(width: 1206, height: 2622, pixelAspectX: 1, pixelAspectY: 1)
        XCTAssertThrowsError(try BlenderTeeDiagnosticContract.diagnosticDefault.validate(key: viewport)) { error in
            XCTAssertEqual(error as? BlenderTeeAdmissionError, .viewportMismatch)
        }

        var follow = base
        follow.cameraID = "camera.follow"
        XCTAssertThrowsError(try BlenderTeeDiagnosticContract.diagnosticDefault.validate(key: follow)) { error in
            XCTAssertEqual(error as? BlenderTeeAdmissionError, .dynamicCameraExcluded)
        }

        var wrongCameraSource = base
        wrongCameraSource.cameraSourceSHA256 = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try BlenderTeeDiagnosticContract.diagnosticDefault.validate(key: wrongCameraSource)) { error in
            XCTAssertEqual(error as? BlenderTeeAdmissionError, .sourceMismatch)
        }

        var fitted = base
        fitted.mode = .referencePNG
        XCTAssertThrowsError(try BlenderTeeDiagnosticContract.diagnosticDefault.validate(key: fitted)) { error in
            XCTAssertEqual(error as? BlenderTeeAdmissionError, .modeMismatch)
        }
    }

    func testPresentationTokenKeepsFittedDrawableIdentitySeparateFromAuthoredAdmissionViewport() {
        let key = BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey
        let fittedViewport = BlenderTeeViewport(width: 390, height: 844, pixelAspectX: 1, pixelAspectY: 1)
        let token = BlenderTeePresentationToken(generation: 1, key: key, resourceIDs: [],
                                                presentationViewport: fittedViewport,
                                                presentationMode: .occlusionProbe)
        XCTAssertEqual(token.key.viewport, key.viewport)
        XCTAssertEqual(token.presentationViewport, fittedViewport)
        XCTAssertNotEqual(token.presentationViewport, token.key.viewport)
        XCTAssertEqual(token.presentationMode, .occlusionProbe)
        XCTAssertThrowsError(try BlenderTeeDiagnosticContract.diagnosticDefault.validate(token: token)) { error in
            XCTAssertEqual(error as? BlenderTeeAdmissionError, .viewportMismatch)
        }
    }

    func testPresentationCommitWaitsForDrawableAcknowledgementAndRetainsOldScene() {
        var state = BlenderTeePresentationState()
        let old = BlenderTeePresentationToken(generation: 1, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["old"])
        let next = BlenderTeePresentationToken(generation: 2, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["next"])

        XCTAssertTrue(state.prepare(old))
        XCTAssertTrue(state.markGPUCompleted(old))
        XCTAssertTrue(state.markDrawablePresented(old))
        XCTAssertTrue(state.acknowledgePresented(old))
        XCTAssertEqual(state.committed?.generation, 1)
        XCTAssertTrue(state.prepare(next))
        XCTAssertFalse(state.acknowledgePresented(next))
        XCTAssertEqual(state.committed?.generation, 1)
        XCTAssertTrue(state.markGPUCompleted(next))
        XCTAssertTrue(state.markDrawablePresented(next))
        XCTAssertTrue(state.acknowledgePresented(next))
        XCTAssertEqual(state.committed?.generation, 2)
        XCTAssertFalse(state.acknowledgePresented(old))
    }

    func testPresentationCancellationFailureStaleAndDuplicateCannotReleaseOrReplace() {
        var state = BlenderTeePresentationState()
        let committed = BlenderTeePresentationToken(generation: 3, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["committed"])
        let first = BlenderTeePresentationToken(generation: 4, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["first"])
        let newer = BlenderTeePresentationToken(generation: 5, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["newer"])
        XCTAssertTrue(state.prepare(committed))
        XCTAssertTrue(state.markGPUCompleted(committed))
        XCTAssertTrue(state.markDrawablePresented(committed))
        XCTAssertTrue(state.acknowledgePresented(committed))
        XCTAssertTrue(state.prepare(first))
        XCTAssertFalse(state.prepare(first))
        XCTAssertTrue(state.cancel(first))
        XCTAssertEqual(state.committed?.generation, 3, "Canceling a pending presentation retains the last committed scene.")
        XCTAssertFalse(state.prepare(first), "A canceled generation must never be reused by a delayed callback.")
        XCTAssertFalse(state.markGPUCompleted(first))
        XCTAssertFalse(state.acknowledgePresented(first))

        XCTAssertTrue(state.prepare(newer))
        XCTAssertFalse(state.acknowledgePresented(newer))
        XCTAssertTrue(state.markGPUCompleted(newer))
        XCTAssertTrue(state.reject(newer))
        XCTAssertEqual(state.committed?.generation, 3)
        XCTAssertFalse(state.acknowledgePresented(newer))

        let retry = BlenderTeePresentationToken(generation: 6, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["retry"])
        XCTAssertTrue(state.prepare(retry), "A skipped drawable may retry with a newer generation while retaining the last committed scene.")
        XCTAssertTrue(state.markGPUCompleted(retry))
        XCTAssertTrue(state.markDrawablePresented(retry))
        XCTAssertTrue(state.acknowledgePresented(retry))
        XCTAssertEqual(state.committed?.generation, 6)
        XCTAssertFalse(state.markGPUCompleted(newer), "A stale callback cannot affect a newer committed retry.")
        XCTAssertFalse(state.prepare(retry), "A skipped generation cannot be reused by a delayed callback.")
    }

    func testPresentationTimeoutRetainsCommittedSceneAndUsesStrictlyNewerRetry() {
        var state = BlenderTeePresentationState()
        var budget = BlenderTeePresentationRetryBudget(maximumRetries: 2)
        let committed = BlenderTeePresentationToken(generation: 10, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["committed"])
        let timedOut = BlenderTeePresentationToken(generation: 11, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["timed-out"])
        let retry = BlenderTeePresentationToken(generation: 12, key: BlenderTeeDiagnosticContract.diagnosticDefault.admissionKey, resourceIDs: ["retry"])

        XCTAssertTrue(state.prepare(committed))
        XCTAssertTrue(state.markGPUCompleted(committed))
        XCTAssertTrue(state.markDrawablePresented(committed))
        XCTAssertTrue(state.acknowledgePresented(committed))
        XCTAssertTrue(state.prepare(timedOut))
        XCTAssertTrue(state.timeout(timedOut))
        XCTAssertEqual(state.committed?.generation, 10)
        XCTAssertTrue(budget.consumeRetry())
        XCTAssertFalse(state.markGPUCompleted(timedOut), "A delayed GPU callback after timeout cannot mutate the retained scene.")

        XCTAssertTrue(state.prepare(retry))
        XCTAssertTrue(state.markGPUCompleted(retry))
        XCTAssertTrue(state.markDrawablePresented(retry))
        XCTAssertTrue(state.acknowledgePresented(retry))
        budget.reset()
        XCTAssertEqual(state.committed?.generation, 12)
        XCTAssertFalse(state.markDrawablePresented(timedOut), "A stale presentation callback cannot affect the newer retry.")

        XCTAssertTrue(budget.consumeRetry())
        XCTAssertTrue(budget.consumeRetry())
        XCTAssertFalse(budget.consumeRetry(), "A never-presented drawable has a bounded retry budget.")
    }
}
