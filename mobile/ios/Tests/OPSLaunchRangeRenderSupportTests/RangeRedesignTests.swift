// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeRedesignTests: XCTestCase {
    func testNative29StartupPlanningFailureIsTerminalAndActionable() {
        var state = Native29RangeStartupState.sourceVerified
        XCTAssertFalse(state.isTerminal)
        XCTAssertTrue(state.statusMessage.localizedCaseInsensitiveContains("source"))

        state = .planning(profileID: "balanced", requestSerial: 7)
        XCTAssertTrue(state.isActive)
        XCTAssertFalse(state.isTerminal)

        state = .failed(stage: .planning,
                        message: "profile=balanced · noCompatibleSourceHero(obj-bunker-red-100-b-4928)")
        XCTAssertFalse(state.isActive)
        XCTAssertTrue(state.isTerminal)
        XCTAssertTrue(state.statusMessage.contains("noCompatibleSourceHero"))
        XCTAssertTrue(state.statusMessage.contains("balanced"))
    }

    func testResidencyPlanningWorkerReturnsCommittedPlannerOnlyAfterSuccessfulPlan() throws {
        let context = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange)
        let viewport = try RangeViewport(widthPoints: 852, heightPoints: 393, scale: 3)
        let target = try XCTUnwrap(context.sceneManifest.targets.first)
        let samples = try RangeCameraPathBuilder.samples(
            playback: nil,
            target: target,
            scene: context.sceneManifest,
            assets: context.visualManifest,
            camera: .tee,
            viewport: viewport)
        let planner = try RangeResidencyPlanner(assets: context.visualManifest)
        let request = RangeResidencyPlanningRequest(
            planner: planner,
            samples: samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)

        let result = try RangeResidencyPlanningWorker.plan(request)
        XCTAssertEqual(result.decision.visibleCellIDs, Set(samples[0].cellIDs))
    }

    func testResidencyPlanningWorkerCancellationStopsBeforeReturningCandidate() throws {
        let context = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange)
        let viewport = try RangeViewport(widthPoints: 852, heightPoints: 393, scale: 3)
        let target = try XCTUnwrap(context.sceneManifest.targets.first)
        let samples = try RangeCameraPathBuilder.samples(
            playback: nil,
            target: target,
            scene: context.sceneManifest,
            assets: context.visualManifest,
            camera: .tee,
            viewport: viewport)
        let planner = try RangeResidencyPlanner(assets: context.visualManifest)
        let request = RangeResidencyPlanningRequest(
            planner: planner,
            samples: samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)

        XCTAssertThrowsError(try RangeResidencyPlanningWorker.plan(request) {
            throw CancellationError()
        }) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testResidencyPlanningWorkerOffMainRejectsPrecancelledParent() async throws {
        let context = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange)
        let viewport = try RangeViewport(widthPoints: 852, heightPoints: 393, scale: 3)
        let target = try XCTUnwrap(context.sceneManifest.targets.first)
        let samples = try RangeCameraPathBuilder.samples(
            playback: nil,
            target: target,
            scene: context.sceneManifest,
            assets: context.visualManifest,
            camera: .tee,
            viewport: viewport)
        let planner = try RangeResidencyPlanner(assets: context.visualManifest)
        let request = RangeResidencyPlanningRequest(
            planner: planner,
            samples: samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)

        let worker = Task {
            // Cancel before entry, independently of executor scheduling. An
            // external yield/cancel can arrive after this tiny fixture completes.
            withUnsafeCurrentTask { $0?.cancel() }
            return try await RangeResidencyPlanningWorker.planOffMain(request)
        }
        do {
            _ = try await worker.value
            XCTFail("cancelled planning must not return a candidate")
        } catch is CancellationError {
            // Expected: parent cancellation reaches the detached planner.
        } catch {
            XCTFail("unexpected planning error: \(error)")
        }
    }

    func testHUDCaptionsUseShortVisualLabelsAndFullSpokenNames() {
        let expected: [(RangeHUDMetric, String, String, String)] = [
            (.carry, "CARRY", "YD", "yards"), (.total, "TOTAL", "YD", "yards"),
            (.ballSpeed, "BALL", "MPH", "miles per hour"), (.clubSpeed, "CLUB", "MPH", "miles per hour"),
            (.spin, "SPIN", "RPM", "revolutions per minute"), (.apex, "APEX", "FT", "feet"),
            (.smashFactor, "SMASH", "×", "smash factor"), (.launchAngle, "LAUNCH", "°", "degrees")
        ]
        for (metric, title, unit, spokenUnit) in expected {
            XCTAssertEqual(metric.shortTitle, title)
            XCTAssertEqual(metric.displayUnit, unit)
            XCTAssertEqual(metric.spokenUnit, spokenUnit)
        }
    }

    func testRangeMapAspectFitKeepsForwardAxisRightAndWorldYUp() throws {
        let bounds = try RangeBounds2D(minimum: TerrainPoint2D(0, -10), maximum: TerrainPoint2D(100, 10))
        let projection = RangeMapProjection(bounds: bounds, viewport: RangeMapViewport(width: 320, height: 180), edgePadding: 10)
        let tee = try XCTUnwrap(projection.project(TerrainPoint2D(0, 0)))
        let far = try XCTUnwrap(projection.project(TerrainPoint2D(100, 0)))
        let upper = try XCTUnwrap(projection.project(TerrainPoint2D(50, 10)))
        let lower = try XCTUnwrap(projection.project(TerrainPoint2D(50, -10)))
        XCTAssertLessThan(tee.x, far.x)
        XCTAssertLessThan(upper.y, lower.y)
        XCTAssertEqual(tee.y, far.y, accuracy: 1e-9)
        XCTAssertEqual(projection.contentSize.width / projection.contentSize.height, 5, accuracy: 1e-9)
    }

    func testRangeMapProductionOrientationPutsMinimumYAtTop() throws {
        let bounds = try RangeBounds2D(minimum: TerrainPoint2D(-10, -20), maximum: TerrainPoint2D(100, 20))
        let projection = RangeMapProjection(bounds: bounds,
                                            viewport: RangeMapViewport(width: 440, height: 240),
                                            edgePadding: 0,
                                            orientation: .worldYDown)
        let minimum = try XCTUnwrap(projection.project(TerrainPoint2D(20, -20)))
        let maximum = try XCTUnwrap(projection.project(TerrainPoint2D(20, 20)))
        XCTAssertLessThan(minimum.y, maximum.y)
        XCTAssertEqual(minimum.x, maximum.x, accuracy: 1e-9)
    }

    func testOverheadFitUsesPlayableBoundsAndLowestTerrainHeight() throws {
        let bounds = try RangeBounds2D(minimum: TerrainPoint2D(-18.288, -91.44),
                                       maximum: TerrainPoint2D(365.76, 91.44))
        let fit = RangeOverheadFit(bounds: bounds,
                                   viewport: RangeMapViewport(width: 852, height: 393),
                                   verticalFOVDegrees: 45,
                                   lowestTerrainHeight: -3.5)
        XCTAssertEqual(fit.center.x, (bounds.minimum.x + bounds.maximum.x) * 0.5, accuracy: 1e-9)
        XCTAssertEqual(fit.center.y, (bounds.minimum.y + bounds.maximum.y) * 0.5, accuracy: 1e-9)
        XCTAssertGreaterThan(fit.eyeHeight, -3.5)
        XCTAssertLessThanOrEqual(fit.footprintWidth, bounds.maximum.x - bounds.minimum.x + 1e-9)
        XCTAssertLessThanOrEqual(fit.footprintHeight, bounds.maximum.y - bounds.minimum.y + 1e-9)
        let portrait = RangeOverheadFit(bounds: bounds,
                                         viewport: RangeMapViewport(width: 393, height: 852),
                                         verticalFOVDegrees: 45,
                                         lowestTerrainHeight: -3.5)
        XCTAssertNotEqual(fit.eyeHeight, portrait.eyeHeight)
    }

    func testRangeMapProjectionHandlesInvalidViewportAndNearestOverlapTieDeterministically() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let invalid = RangeMapProjection(bounds: manifest.playableBounds, viewport: RangeMapViewport(width: 0, height: 320))
        XCTAssertFalse(invalid.isValid)
        XCTAssertNil(invalid.project(manifest.targets[0].flagPositionMeters))

        let first = try RangeTarget(id: "z-target", nominalDistanceYards: 10, flagColor: .red,
                                    flagPositionMeters: TerrainPoint2D(10, 0), greenRegionID: "g", fringeRegionID: "f",
                                    bunkerRegionIDs: ["b1", "b2"], visualElevationIntent: manifest.targets[0].visualElevationIntent,
                                    holeCameraPresetID: "camera.hole")
        let second = try RangeTarget(id: "a-target", nominalDistanceYards: 20, flagColor: .white,
                                     flagPositionMeters: TerrainPoint2D(10, 0), greenRegionID: "g", fringeRegionID: "f",
                                     bunkerRegionIDs: ["b1", "b2"], visualElevationIntent: manifest.targets[0].visualElevationIntent,
                                     holeCameraPresetID: "camera.hole")
        let projection = RangeMapProjection(bounds: try RangeBounds2D(minimum: TerrainPoint2D(0, -1), maximum: TerrainPoint2D(20, 1)), viewport: RangeMapViewport(width: 200, height: 100))
        let marker = try XCTUnwrap(projection.project(first.flagPositionMeters))
        XCTAssertEqual(projection.nearestTarget(at: marker, targets: [first, second])?.id, "a-target")
        XCTAssertNil(projection.nearestTarget(at: marker, targets: [first, second], hitRadius: 21))
    }

    func testCameraIDsStayStableAndComplete() {
        XCTAssertEqual(RangeCameraOption.allCases.map(\.rawValue), ["camera.tee", "camera.follow", "camera.landing", "camera.overhead", "camera.hole"])
        XCTAssertEqual(RangeCameraOption(id: "camera.overhead")?.title, "OVERHEAD")
        XCTAssertNil(RangeCameraOption(id: "camera.unknown"))
    }

    func testRangeHeaderSearchPolicySeparatesSearchFromDeviceAndHonorsLifecycleStates() {
        let idle = RangeHeaderStatusPolicy.resolve(presentation: .disconnected,
                                                    connected: false, mockMode: false,
                                                    scanning: false, scanPending: false)
        XCTAssertEqual(idle.action, .search)
        XCTAssertTrue(idle.isPersistent)
        XCTAssertTrue(idle.isInteractive)

        let active = RangeHeaderStatusPolicy.resolve(presentation: .disconnected,
                                                      connected: false, mockMode: false,
                                                      scanning: true, scanPending: false)
        XCTAssertEqual(active.action, .stopSearch)

        let pending = RangeHeaderStatusPolicy.resolve(presentation: .disconnected,
                                                       connected: false, mockMode: false,
                                                       scanning: false, scanPending: true)
        XCTAssertEqual(pending.action, .cancelSearch)

        let connecting = RangeHeaderStatusPolicy.resolve(presentation: .connecting,
                                                          connected: false, mockMode: false,
                                                          scanning: false, scanPending: false)
        XCTAssertEqual(connecting.action, .connectingDisabled)
        XCTAssertFalse(connecting.isInteractive)

        let connected = RangeHeaderStatusPolicy.resolve(presentation: .ready,
                                                         connected: true, mockMode: false,
                                                         scanning: false, scanPending: false)
        XCTAssertEqual(connected.action, .workflow)
        let simulated = RangeHeaderStatusPolicy.resolve(presentation: .simulation,
                                                         connected: false, mockMode: true,
                                                         scanning: false, scanPending: false)
        XCTAssertEqual(simulated.action, .workflow)
    }

    func testRangeHeaderWidthReservesPersistentStatusAndReplayGaps() {
        let required = RangeHeaderWidthPolicy.requiredWidth(transport: 100, club: 120,
                                                            status: 110, replay: 44, rowSpacing: 4)
        XCTAssertEqual(required, 386, accuracy: 1e-9)
        XCTAssertTrue(RangeHeaderWidthPolicy.fits(availableWidth: required,
                                                  transport: 100, club: 120,
                                                  status: 110, replay: 44, rowSpacing: 4))
        XCTAssertFalse(RangeHeaderWidthPolicy.fits(availableWidth: required - 1,
                                                   transport: 100, club: 120,
                                                   status: 110, replay: 44, rowSpacing: 4))
    }

    func testRangeControlsLayoutKeepsMapDominantAndThreeColumnCameraGrid() {
        let overlayProxyWidth = 568.0
        let layout = RangeControlsLayout(width: overlayProxyWidth - 16)
        XCTAssertTrue(layout.hasUsableColumns)
        XCTAssertEqual(layout.usableWidth, overlayProxyWidth - 16 - 28, accuracy: 1e-9)
        XCTAssertEqual(layout.rightColumnWidth, RangeControlsLayout.maximumCameraColumnWidth, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(layout.leftColumnWidth, RangeControlsLayout.minimumMapColumnWidth)
        XCTAssertGreaterThanOrEqual(layout.rightColumnWidth, RangeControlsLayout.minimumCameraColumnWidth)
        XCTAssertGreaterThanOrEqual(layout.cameraTargetWidth, RangeControlsLayout.cameraTargetMinimum)
        XCTAssertGreaterThanOrEqual(layout.cameraIconSize, 28)
        XCTAssertLessThanOrEqual(layout.cameraIconSize, 36)
        XCTAssertGreaterThanOrEqual(layout.cameraCaptionFontSize, 10)
        XCTAssertLessThanOrEqual(layout.cameraCaptionFontSize, 11)
        XCTAssertGreaterThanOrEqual(layout.cameraTileHeight, 64)
        XCTAssertEqual(RangeControlsLayout.cameraGridColumnCount, 3)
        XCTAssertEqual(RangeControlsLayout.cameraGridRowCount, 2)
        XCTAssertEqual(layout.cameraGridHeight, layout.cameraTileHeight * 2 + RangeControlsLayout.cameraTargetSpacing, accuracy: 1e-9)
        XCTAssertGreaterThan(layout.rightColumnWidth, 0)
        XCTAssertGreaterThan(layout.leftColumnWidth, layout.rightColumnWidth)

        let landscape = RangeControlsLayout(width: 354 - 16, height: 354)
        XCTAssertGreaterThanOrEqual(landscape.leftColumnWidth, RangeControlsLayout.minimumMapColumnWidth)
        XCTAssertGreaterThanOrEqual(landscape.rightColumnWidth, RangeControlsLayout.minimumCameraColumnWidth)
        XCTAssertGreaterThanOrEqual(landscape.cameraTargetWidth, RangeControlsLayout.cameraTargetMinimum)
        XCTAssertEqual(landscape.bodyHeight, 270, accuracy: 1e-9)
        XCTAssertFalse(landscape.usesCompactCameraLayout)
        XCTAssertTrue(landscape.usesCompactHeaderQualityMenu)

        let compact = RangeControlsLayout(width: 354 - 16, height: 150)
        XCTAssertGreaterThanOrEqual(compact.leftColumnWidth, RangeControlsLayout.minimumMapColumnWidth)
        XCTAssertGreaterThanOrEqual(compact.rightColumnWidth, RangeControlsLayout.minimumCameraColumnWidth)
        XCTAssertGreaterThanOrEqual(compact.cameraTargetWidth, RangeControlsLayout.cameraTargetMinimum)
        XCTAssertEqual(compact.cameraIconSize, RangeControlsLayout.compactCameraIconSize, accuracy: 1e-9)
        XCTAssertEqual(compact.cameraTileHeight, RangeControlsLayout.compactCameraTileHeight, accuracy: 1e-9)
        XCTAssertEqual(compact.cameraGridHeight, 92, accuracy: 1e-9)
        XCTAssertEqual(compact.bodyHeight, 66, accuracy: 1e-9)
        XCTAssertTrue(compact.usesCompactHeaderQualityMenu)
        XCTAssertTrue(compact.usesCompactCameraLayout)

        let tallLandscape = RangeControlsLayout(width: 354 - 16, height: 430)
        XCTAssertFalse(tallLandscape.usesCompactCameraLayout)
        XCTAssertEqual(tallLandscape.cameraTileHeight, landscape.cameraTileHeight, accuracy: 1e-9)
        XCTAssertGreaterThan(tallLandscape.bodyHeight, landscape.bodyHeight)

        let invalid = RangeControlsLayout(width: .nan)
        XCTAssertFalse(invalid.hasUsableColumns)
        XCTAssertEqual(invalid.cameraTargetWidth, 0)
    }

    func testRangeControlsLayoutBudgetMatchesMeasuredColumnsAfterPopupChrome() {
        let columnsHeight = 220.0
        let popupHeight = RangeControlsLayout.popupHeight(forColumnsHeight: columnsHeight)
        let layout = RangeControlsLayout(width: 540, height: popupHeight)

        XCTAssertEqual(RangeControlsLayout.controlsVerticalInsets, 32, accuracy: 1e-9)
        XCTAssertEqual(layout.bodyHeight, columnsHeight, accuracy: 1e-9)
    }

    func testCameraIconPayloadIsCenteredInBodyBeforeVideoLens() {
        let size = 26.0
        let layout = RangeCameraIconLayout(size: size)
        XCTAssertGreaterThan(layout.payloadWidth, 0)
        XCTAssertEqual(layout.payloadCenterX, layout.payloadX + layout.payloadWidth / 2, accuracy: 1e-9)
        XCTAssertEqual(layout.canvasCenterX, layout.canvasSize / 2, accuracy: 1e-9)
        XCTAssertGreaterThan(layout.payloadY, 0)
        XCTAssertLessThan(layout.payloadY + layout.payloadHeight, size)
        XCTAssertEqual(layout.payloadCenterX, layout.canvasCenterX - size * 0.14, accuracy: 1e-9)
        XCTAssertEqual(layout.payloadWidth / size, 0.38, accuracy: 1e-9)
        XCTAssertEqual(layout.payloadHeight / size, 0.44, accuracy: 1e-9)
        XCTAssertLessThan(layout.payloadMaxX, layout.canvasSize)
        XCTAssertEqual(RangeCameraIconLayout(size: size), RangeCameraIconLayout(size: size))
    }

    func testDismissalGateNavigatesDeviceOnlyAfterOneSuccessfulCompletion() {
        var gate = RangeDismissalGate()
        XCTAssertTrue(gate.request(.device))
        XCTAssertFalse(gate.request(.launch))
        XCTAssertEqual(gate.complete(portraitRestored: true), .device)
        XCTAssertNil(gate.complete(portraitRestored: true))
        gate.reset()
        XCTAssertTrue(gate.request(.device))
        XCTAssertEqual(gate.complete(portraitRestored: false), .launch)
        XCTAssertNil(gate.complete(portraitRestored: true))
    }

    func testDismissalGateIgnoresCompletionWithoutAnActiveDestination() {
        var gate = RangeDismissalGate()

        XCTAssertNil(gate.complete(portraitRestored: true))
        XCTAssertNil(gate.complete(portraitRestored: true))
        XCTAssertFalse(gate.completed)
        XCTAssertNil(gate.requestedDestination)

        XCTAssertTrue(gate.request(.launch))
        XCTAssertEqual(gate.complete(portraitRestored: true), .launch)
        XCTAssertNil(gate.complete(portraitRestored: true))
        gate.reset()
        XCTAssertNil(gate.complete(portraitRestored: true))
        XCTAssertTrue(gate.request(.device))
    }

    func testExternalDismissalLatchesLaunchBeforePortraitCompletion() {
        var gate = RangeDismissalGate()

        XCTAssertTrue(gate.requestLaunchIfNeeded())
        XCTAssertEqual(gate.requestedDestination, .launch)
        XCTAssertEqual(gate.complete(portraitRestored: true), .launch)

        gate.reset()
        XCTAssertTrue(gate.request(.device))
        XCTAssertTrue(gate.requestLaunchIfNeeded())
        XCTAssertEqual(gate.requestedDestination, .device)
        XCTAssertEqual(gate.complete(portraitRestored: true), .device)
        XCTAssertFalse(gate.requestLaunchIfNeeded())
    }

    func testLatePresentationCompletionCannotRestartLandscapeAfterDismissal() {
        XCTAssertTrue(RangePresentationLifecycleGate.canStartLandscape(
            activeGeneration: 7,
            candidateGeneration: 7,
            isPresentedIntent: true,
            dismissalInFlight: false,
            portraitRestorationInFlight: false,
            isStillPresented: true))
        XCTAssertFalse(RangePresentationLifecycleGate.canStartLandscape(
            activeGeneration: 7,
            candidateGeneration: 6,
            isPresentedIntent: true,
            dismissalInFlight: false,
            portraitRestorationInFlight: false,
            isStillPresented: true))
        XCTAssertFalse(RangePresentationLifecycleGate.canStartLandscape(
            activeGeneration: 7,
            candidateGeneration: 7,
            isPresentedIntent: false,
            dismissalInFlight: true,
            portraitRestorationInFlight: false,
            isStillPresented: false))
        XCTAssertFalse(RangePresentationLifecycleGate.canStartLandscape(
            activeGeneration: 7,
            candidateGeneration: 7,
            isPresentedIntent: true,
            dismissalInFlight: false,
            portraitRestorationInFlight: true,
            isStillPresented: true))
    }

    func testStaleTrueUpdateDefersAcrossUIKitDismissalAndPortraitRestoration() {
        XCTAssertFalse(RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: false,
            portraitRestorationInFlight: false,
            dismissalCompleted: false))

        // Direct diagnostic revocation starts UIKit dismissal. The parent
        // binding can still be true while either transition is in flight.
        XCTAssertTrue(RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: true,
            portraitRestorationInFlight: false,
            dismissalCompleted: false))
        XCTAssertTrue(RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: false,
            portraitRestorationInFlight: true,
            dismissalCompleted: false))
        XCTAssertTrue(RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: false,
            portraitRestorationInFlight: false,
            dismissalCompleted: true))

        // Only after portrait restoration and the one-shot callback finish
        // may a subsequent binding update reconcile a new presentation.
        XCTAssertFalse(RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: false,
            portraitRestorationInFlight: false,
            dismissalCompleted: false))

        // Pair the transition predicate with the real one-shot dismissal
        // authority: portrait failure cannot publish the callback, and a
        // later duplicate completion cannot publish it twice.
        var dismissal = RangeDismissalGate()
        XCTAssertTrue(dismissal.requestLaunchIfNeeded())
        XCTAssertEqual(dismissal.complete(portraitRestored: false), .launch)
        XCTAssertTrue(RangePresentationLifecycleGate.shouldDeferPresentationReconciliation(
            dismissalInFlight: false,
            portraitRestorationInFlight: true,
            dismissalCompleted: false))
        dismissal.reset()
        XCTAssertTrue(dismissal.requestLaunchIfNeeded())
        XCTAssertEqual(dismissal.complete(portraitRestored: true), .launch)
        XCTAssertNil(dismissal.complete(portraitRestored: true))
    }

    func testOrientationSettlementWaitsForTransitionCompletion() {
        XCTAssertFalse(RangeOrientationSettlement.isComplete(
            settledSamples: 2,
            hasActiveTransition: true,
            beforeDeadline: true
        ))
        XCTAssertTrue(RangeOrientationSettlement.isComplete(
            settledSamples: 2,
            hasActiveTransition: false,
            beforeDeadline: true
        ))
        XCTAssertFalse(RangeOrientationSettlement.isComplete(
            settledSamples: 1,
            hasActiveTransition: false,
            beforeDeadline: true
        ))
        XCTAssertFalse(RangeOrientationSettlement.isComplete(
            settledSamples: 2,
            hasActiveTransition: false,
            beforeDeadline: false
        ))
    }

    func testRangeLayoutUsesOneSixMetricRowOnlyAtNormalWideWidth() {
        XCTAssertEqual(RangePresentationPolicy.resolve(width: 720, isAccessibilitySize: false).metricsPlacement, .sixMetricRow)
        XCTAssertEqual(RangePresentationPolicy.resolve(width: 719, isAccessibilitySize: false).metricsPlacement, .twoByThreeGrid)
        XCTAssertEqual(RangePresentationPolicy.resolve(width: 900, isAccessibilitySize: true).metricsPlacement, .twoByThreeGrid)
    }

    func testAutoQualityResolvesBalancedNormallyAndPerformanceForPowerOrThermalPressure() {
        XCTAssertEqual(RangeQualityPolicy.resolve(preference: .auto, lowPowerMode: false, thermalState: .nominal), .balanced)
        XCTAssertEqual(RangeQualityPolicy.resolve(preference: .auto, lowPowerMode: true, thermalState: .nominal), .performance)
        XCTAssertEqual(RangeQualityPolicy.resolve(preference: .auto, lowPowerMode: false, thermalState: .serious), .performance)
        XCTAssertEqual(RangeQualityPolicy.resolve(preference: .quality, lowPowerMode: true, thermalState: .critical), .quality)
    }

    func testRangePreferencesRestoreTargetCameraAndManualQuality() {
        let suiteName = "OPSLaunch.RangeRedesignTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = RangePreferenceStore(defaults: defaults)
        store.save(RangePreferences(sceneID: .targetRange, targetID: "blue", cameraID: "camera.overhead", quality: .quality))
        XCTAssertEqual(store.load(), RangePreferences(sceneID: .targetRange, targetID: "blue", cameraID: "camera.overhead", quality: .quality))
    }

    func testRangePreferencesDefaultToFlatForAnExistingInstallWithoutSceneKey() {
        let suiteName = "OPSLaunch.RangeRedesignTests.migration.(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("target.180", forKey: "OPSLaunch.range.targetID")
        defaults.set("camera.hole", forKey: "OPSLaunch.range.cameraID")
        defaults.set("balanced", forKey: "OPSLaunch.range.quality")
        XCTAssertEqual(RangePreferenceStore(defaults: defaults).load(),
                       RangePreferences(sceneID: .flatPractice,
                                        targetID: "target.180",
                                        cameraID: "camera.hole",
                                        quality: .balanced))
    }

    func testHUDSnapshotFormatsEightReadoutsAndStatesWithoutMixingIdentity() {
        let identity = RangeShotIdentity(deviceID: "radar-a", transport: .live, sequence: 7, completedAtUS: 700)
        let points = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, 1), spinRPM: 3000, phase: .flight),
            TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(30, 0, 4), velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 3000, phase: .stopped)
        ]
        let analysis = TrajectoryAnalysis(modelVersion: "test", carryYards: 123.46, rolloutYards: 8,
                                          totalYards: 131.46, apexYards: 20.25,
                                          flightTimeSeconds: 1, landingSpeedMPH: 40,
                                          landingAngleDegrees: 40, confidence: 0.8, points: points)
        let snapshot = RangeHUDSnapshot(identity: identity, metrics: [
            "metric_1": MetricValue(value: 118.4, unit: "mph", source: "radar", validity: .valid, confidence: 1, kind: "MEASURED"),
            "metric_2": MetricValue(value: 73.2, unit: "mph", source: "radar", validity: .valid, confidence: 0.5, kind: "MEASURED"),
            "metric_3": MetricValue(value: 1.48, unit: "ratio", source: "radar", validity: .valid, confidence: 0.8, kind: "MEASURED"),
            "metric_5": MetricValue(value: 99999, unit: "rpm", source: "radar", validity: .valid, confidence: 0.75, kind: "MEASURED")
        ], analysis: analysis, verticalLaunchEstimate: VerticalLaunchEstimate(degrees: 15.6, confidence: 0.6, source: .opsGroundReflection, modelVersion: "test", geometryRevision: 1))

        XCTAssertEqual(snapshot.readout(for: .carry).valueText, "123.5")
        XCTAssertEqual(snapshot.readout(for: .total).valueText, "131.5")
        XCTAssertEqual(snapshot.readout(for: .apex).valueText, "60.8")
        XCTAssertEqual(snapshot.readout(for: .launchAngle).valueText, "15.6")
        XCTAssertEqual(snapshot.readout(for: .ballSpeed).valueText, "118.4")
        XCTAssertEqual(snapshot.readout(for: .spin).valueText, "99999")
        XCTAssertEqual(snapshot.readout(for: .smashFactor).valueText, "1.48")
        XCTAssertEqual(snapshot.readout(for: .carry).state, .estimated)
        XCTAssertTrue(snapshot.hasUsableTrajectory)
        XCTAssertFalse(identity.matches(deviceID: "radar-b", transport: .live, sequence: 7, completedAtUS: 700))
    }

    func testHUDSnapshotPreservesAbsentAndInvalidStates() {
        let snapshot = RangeHUDSnapshot(identity: RangeShotIdentity(deviceID: "radar", transport: .simulated, sequence: 1, completedAtUS: 2), metrics: [
            "metric_1": .absent(unit: "mph", reason: "not_reported"),
            "metric_2": MetricValue(value: nil, unit: "mph", source: "radar", validity: .invalid, reason: "bad", kind: "MEASURED", present: true),
            "metric_3": MetricValue(value: .nan, unit: "ratio", source: "radar", validity: .valid, reason: nil, kind: "MEASURED", present: true),
            "metric_5": MetricValue(value: .infinity, unit: "rpm", source: "radar", validity: .valid, reason: nil, kind: "MEASURED", present: true)
        ], analysis: nil, verticalLaunchEstimate: nil)

        XCTAssertEqual(snapshot.readout(for: .ballSpeed).valueText, "—")
        XCTAssertEqual(snapshot.readout(for: .ballSpeed).state, .absent)
        XCTAssertEqual(snapshot.readout(for: .clubSpeed).valueText, "—")
        XCTAssertEqual(snapshot.readout(for: .clubSpeed).state, .invalid)
        XCTAssertEqual(snapshot.readout(for: .smashFactor).state, .invalid)
        XCTAssertEqual(snapshot.readout(for: .spin).state, .invalid)
        XCTAssertFalse(snapshot.hasUsableTrajectory)
    }

    func testPlaybackCoordinatorStartsDelayedMatchingAnalysisOnceAndQueuesLatestWhileControlsOpen() {
        let first = makeSnapshot(sequence: 1, completedAtUS: 10, withAnalysis: true)
        let second = makeSnapshot(sequence: 2, completedAtUS: 20, withAnalysis: true)
        var coordinator = RangePlaybackCoordinator()
        XCTAssertTrue(coordinator.accept(first))
        XCTAssertFalse(coordinator.accept(first))
        coordinator.setControlsPresented(true)
        XCTAssertFalse(coordinator.accept(first))
        XCTAssertFalse(coordinator.accept(second))
        XCTAssertEqual(coordinator.queuedIdentity, second.identity)
        XCTAssertTrue(coordinator.setControlsPresented(false))
        XCTAssertEqual(coordinator.activeIdentity, second.identity)
        XCTAssertTrue(coordinator.replayLastShot())
        XCTAssertEqual(coordinator.activeIdentity, second.identity)
    }

    func testPlaybackCacheIsScopedByNativeContextIdentity() {
        let legacy = makeSnapshot(sequence: 11, completedAtUS: 110, withAnalysis: true)
        let native = legacy.withContextIdentity("visual|physics|camera")
        var coordinator = RangePlaybackCoordinator()
        XCTAssertTrue(coordinator.accept(legacy))
        XCTAssertTrue(coordinator.accept(native), "the same accepted shot must not reuse a flat cache in Native29 mode")
        XCTAssertEqual(coordinator.activeSnapshot?.contextIdentity, native.contextIdentity)
        XCTAssertTrue(coordinator.replayLastShot())
        XCTAssertEqual(coordinator.activeSnapshot?.contextIdentity, native.contextIdentity)
    }

    func testNativeReplayClockConsumesHeldWallTimeWithoutCatchUp() {
        var clock = RangeReplayClock()
        clock.start(at: 10)
        XCTAssertEqual(clock.advance(to: 12), 2, accuracy: 1e-9)
        clock.pause(at: 2)
        XCTAssertEqual(clock.advance(to: 100), 2, accuracy: 1e-9)
        clock.resume(at: 100)
        XCTAssertEqual(clock.advance(to: 101), 3, accuracy: 1e-9)
    }

    func testStaticInstancePolicyExcludesOnlyAuthoredGameplayBall() {
        XCTAssertFalse(Native29StaticInstancePolicy.includeInStaticAssembly(instanceID: "obj-shot-teed-ball-4836"))
        XCTAssertTrue(Native29StaticInstancePolicy.includeInStaticAssembly(instanceID: "GolfBallPyramid_06"))
        XCTAssertTrue(Native29StaticInstancePolicy.includeInStaticAssembly(instanceID: "another-ball-prop"))
    }

    func testTargetChangeResetsVisualWithoutAutomaticallyReplayingSameShot() {
        let shot = makeSnapshot(sequence: 6, completedAtUS: 60, withAnalysis: true)
        var coordinator = RangePlaybackCoordinator()

        XCTAssertTrue(coordinator.accept(shot))
        coordinator.targetChanged()
        XCTAssertNil(coordinator.activeIdentity)

        // A target alignment reset must not turn the same publication into a
        // second automatic playback. The user can still explicitly replay it.
        XCTAssertFalse(coordinator.accept(shot))
        XCTAssertNil(coordinator.activeIdentity)
        XCTAssertTrue(coordinator.replayLastShot())
        XCTAssertEqual(coordinator.activeIdentity, shot.identity)
    }

    func testTargetChangeWhileControlsOpenDoesNotQueueAlreadyPlayedShot() {
        let shot = makeSnapshot(sequence: 9, completedAtUS: 90, withAnalysis: true)
        var coordinator = RangePlaybackCoordinator()

        XCTAssertTrue(coordinator.accept(shot))
        XCTAssertFalse(coordinator.setControlsPresented(true))
        coordinator.targetChanged()

        XCTAssertFalse(coordinator.accept(shot))
        XCTAssertNil(coordinator.queuedIdentity)
        XCTAssertFalse(coordinator.setControlsPresented(false))
        XCTAssertNil(coordinator.activeIdentity)
        XCTAssertTrue(coordinator.replayLastShot())
        XCTAssertEqual(coordinator.activeIdentity, shot.identity)
    }

    func testControlsPauseAndResumeStateIsClearedByTargetReset() {
        var state = RangeOverlayPlaybackState()
        state.controlsOpened(isPlaying: true)
        XCTAssertTrue(state.shouldResume)
        XCTAssertTrue(state.controlsClosed(startedQueuedShot: false))
        XCTAssertFalse(state.shouldResume)

        state.controlsOpened(isPlaying: true)
        state.targetChanged()
        XCTAssertFalse(state.controlsClosed(startedQueuedShot: false))

        state.controlsOpened(isPlaying: true)
        XCTAssertFalse(state.controlsClosed(startedQueuedShot: true))
    }

    func testPlaybackCoordinatorDoesNotAcceptStaleOrUnusableAnalysisAndAllowsDelayedAnalysis() {
        let noAnalysis = makeSnapshot(sequence: 3, completedAtUS: 30, withAnalysis: false)
        let usable = makeSnapshot(sequence: 3, completedAtUS: 30, withAnalysis: true)
        var coordinator = RangePlaybackCoordinator()
        XCTAssertFalse(coordinator.accept(noAnalysis))
        XCTAssertTrue(coordinator.accept(usable))
        XCTAssertFalse(coordinator.accept(usable))
    }

    func testPlaybackEligibilityRejectsNonIncreasingTrajectoryTimes() {
        let points = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: .zero, spinRPM: 3000, phase: .flight),
            TrajectoryPoint(timeSeconds: 0, positionMeters: Vector3D(1, 0, 1), velocityMetersPerSecond: .zero, spinRPM: 3000, phase: .stopped)
        ]
        let analysis = TrajectoryAnalysis(modelVersion: "test", carryYards: 1, totalYards: 1, apexYards: 1, flightTimeSeconds: 1, landingSpeedMPH: 1, landingAngleDegrees: 1, confidence: 1, points: points)
        let snapshot = RangeHUDSnapshot(identity: RangeShotIdentity(deviceID: "radar", transport: .live, sequence: 4, completedAtUS: 40), metrics: [:], analysis: analysis, verticalLaunchEstimate: nil)
        XCTAssertFalse(snapshot.hasUsableTrajectory)
        var coordinator = RangePlaybackCoordinator()
        XCTAssertFalse(coordinator.accept(snapshot))
    }

    func testPlaybackEligibilityUsesBuilderFrameLimitAndRetriesCorrectedSameIdentity() {
        let identity = RangeShotIdentity(deviceID: "radar", transport: .live, sequence: 8, completedAtUS: 80)
        let tooLongPoints = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: .zero, spinRPM: 3_000, phase: .flight),
            TrajectoryPoint(timeSeconds: 400, positionMeters: Vector3D(1, 0, 1), velocityMetersPerSecond: .zero, spinRPM: 3_000, phase: .stopped)
        ]
        let tooLongAnalysis = TrajectoryAnalysis(modelVersion: "test", carryYards: 1, totalYards: 1,
                                                  apexYards: 1, flightTimeSeconds: 400, landingSpeedMPH: 1,
                                                  landingAngleDegrees: 1, confidence: 1, points: tooLongPoints)
        let rejected = RangeHUDSnapshot(identity: identity, metrics: [:], analysis: tooLongAnalysis, verticalLaunchEstimate: nil)
        XCTAssertFalse(rejected.hasUsableTrajectory)

        var coordinator = RangePlaybackCoordinator()
        XCTAssertFalse(coordinator.accept(rejected))

        // The identity is immutable, but a corrected analysis publication may
        // arrive later. A failed builder must not consume the auto-play latch.
        let corrected = makeSnapshot(sequence: identity.sequence, completedAtUS: identity.completedAtUS, withAnalysis: true)
        XCTAssertEqual(corrected.identity, identity)
        XCTAssertTrue(corrected.hasUsableTrajectory)
        XCTAssertTrue(coordinator.accept(corrected))
    }

    func testPlaybackRevisionChangeInvalidatesOldReplayUntilFreshAnalysis() {
        let usable = makeSnapshot(sequence: 14, completedAtUS: 140, withAnalysis: true, inputRevision: "evidence-a")
        var coordinator = RangePlaybackCoordinator()
        XCTAssertTrue(coordinator.accept(usable))
        XCTAssertTrue(coordinator.latestHasUsableTrajectory)

        let rawCorrection = RangeHUDSnapshot(identity: usable.identity,
                                              metrics: ["metric_1": .absent(unit: "mph", reason: "corrected")],
                                              analysis: nil,
                                              verticalLaunchEstimate: nil,
                                              contextIdentity: nil,
                                              inputRevision: "evidence-b")
        XCTAssertFalse(coordinator.accept(rawCorrection))
        XCTAssertFalse(coordinator.latestHasUsableTrajectory)
        XCTAssertFalse(coordinator.replayLastShot(), "a corrected input must not replay the superseded path")
    }

    func testNativePlaybackIntentSerializesRepeatedReplayAndClear() {
        let replay0 = Native29PlaybackIntent(command: .replay, serial: 1)
        let replay1 = Native29PlaybackIntent(command: .replay, serial: 2)
        XCTAssertNotEqual(replay0, replay1)
        XCTAssertEqual(replay1.command, .replay)
        XCTAssertEqual(Native29PlaybackIntent(command: .clear, serial: 3).command, .clear)
    }

    func testNativePlaybackClearAuthorityRawOnlyNoShotBranchIgnoresInitialAndDuplicateClears() {
        var authority = Native29PlaybackClearAuthority()

        XCTAssertEqual(authority.clearCommand(), .none)
        XCTAssertFalse(authority.hasActiveExternalPlayback)

        XCTAssertEqual(authority.clearCommand(), .none)
        XCTAssertFalse(authority.hasActiveExternalPlayback)
    }

    func testNativePlaybackClearAuthorityReplansExactlyOnceForPlaybackToNil() {
        var authority = Native29PlaybackClearAuthority()

        XCTAssertEqual(authority.updateExternalPlayback(isActive: true, changed: true), .replaceExternalPlayback)
        XCTAssertTrue(authority.hasActiveExternalPlayback)

        XCTAssertEqual(authority.updateExternalPlayback(isActive: false, changed: true), .replaceStaticResidency)
        XCTAssertFalse(authority.hasActiveExternalPlayback)
        XCTAssertEqual(authority.clearCommand(), .none)
    }

    func testNativePlaybackClearAuthorityConvergesWhenClearArrivesBeforeExternalNil() {
        var authority = Native29PlaybackClearAuthority()

        XCTAssertEqual(authority.updateExternalPlayback(isActive: true, changed: true), .replaceExternalPlayback)
        XCTAssertEqual(authority.clearCommand(), .replaceStaticResidency)
        XCTAssertFalse(authority.hasActiveExternalPlayback)
        XCTAssertEqual(authority.updateExternalPlayback(isActive: false, changed: true), .none)
    }

    func testNativePlaybackClearAuthoritySameNilPublicationDoesNotRetireStaticResidency() {
        var authority = Native29PlaybackClearAuthority()

        XCTAssertEqual(authority.updateExternalPlayback(isActive: false, changed: false), .none)
        XCTAssertEqual(authority.updateExternalPlayback(isActive: false, changed: true), .none)
        XCTAssertEqual(authority.clearCommand(), .none)
    }

    func testNativePlaybackTransitionKeepsStaticLeaseForStaleTokenOnlyNilPublication() {
        var authority = Native29PlaybackClearAuthority()
        var lease = Native29TrajectoryLeaseState()
        let staticRequest = lease.beginResidencyRequest()

        // RangeSurface can republish an old token while the playback value is
        // already nil after rebuildPlayback. It is metadata, not a world
        // trajectory, so the production transition must leave the static
        // request owner and its token intact.
        XCTAssertEqual(authority.updateExternalPlayback(isActive: false, changed: true), .none)
        XCTAssertTrue(lease.accepts(staticRequest))

        // A real playback publication owns a new trajectory and is the only
        // path allowed to retire the static lease. The typed planner failure
        // remains terminal without reviving the stale token.
        XCTAssertEqual(authority.updateExternalPlayback(isActive: true, changed: true), .replaceExternalPlayback)
        _ = lease.invalidateForTrajectory()
        let playbackRequest = lease.beginResidencyRequest()
        XCTAssertFalse(lease.accepts(staticRequest))
        XCTAssertTrue(lease.accepts(playbackRequest))

        let clearAction = authority.updateExternalPlayback(isActive: false, changed: true)
        XCTAssertEqual(clearAction, .replaceStaticResidency)
        _ = lease.invalidateForTrajectory()
        let replacementRequest = lease.beginResidencyRequest()
        let startup: Native29RangeStartupState = .failed(
            stage: .planning,
            message: "profile=performance · noCompatibleSourceHero(obj-coastalbunchgrass-011-0587)")
        XCTAssertTrue(startup.isTerminal)
        XCTAssertFalse(lease.accepts(playbackRequest))
        XCTAssertTrue(lease.accepts(replacementRequest))
        XCTAssertTrue(startup.statusMessage.contains("noCompatibleSourceHero"))
    }

    func testNativeTrajectoryLeaseReplacementClearsFollowLandingAndRejectsStaleCallbacks() {
        var lease = Native29TrajectoryLeaseState()
        lease.admitFollow(time: 4, through: 6)
        lease.admitLanding(time: 3, through: 5)
        let stale = lease.beginResidencyRequest()
        XCTAssertEqual(lease.lastAdmittedFollowTime, 4)
        XCTAssertEqual(lease.committedFollowThroughTime, 6)

        let replacement = lease.invalidateForTrajectory()
        XCTAssertGreaterThan(replacement.epoch, stale.epoch)
        XCTAssertNil(lease.lastAdmittedFollowTime)
        XCTAssertNil(lease.lastAdmittedLandingTime)
        XCTAssertNil(lease.committedFollowThroughTime)
        XCTAssertNil(lease.committedLandingThroughTime)
        XCTAssertFalse(lease.accepts(stale), "the old trajectory's residency callback must not advance the new path")

        let fresh = lease.beginResidencyRequest()
        XCTAssertTrue(lease.accepts(fresh))
        XCTAssertEqual(fresh.epoch, replacement.epoch)
    }

    func testNativeTrajectoryLeaseReplayStartsAtZeroAndInvalidatesLandingLease() {
        var lease = Native29TrajectoryLeaseState()
        lease.admitFollow(time: 2.5, through: 4)
        let beforeReplay = lease.beginResidencyRequest()
        let replay = lease.invalidateForTrajectory()

        XCTAssertGreaterThan(replay.epoch, beforeReplay.epoch)
        XCTAssertNil(lease.lastAdmittedFollowTime)
        XCTAssertNil(lease.committedFollowThroughTime)
        XCTAssertFalse(lease.accepts(beforeReplay))

        lease.admitFollow(time: 0, through: 0)
        XCTAssertEqual(lease.lastAdmittedFollowTime, 0)
        XCTAssertEqual(lease.committedFollowThroughTime, 0)
    }

    func testNativeTrajectoryLeaseCommittedRecoveryIsEpochQualifiedForSupersessionAndRollback() {
        var lease = Native29TrajectoryLeaseState()
        lease.admitFollow(time: 4, through: 6)
        lease.admitLanding(time: 3, through: 5)
        _ = lease.beginResidencyRequest()
        lease.commitPresented(elapsedSeconds: 4, decisionIdentity: "shot-a")
        XCTAssertTrue(lease.canRestoreCommitted(decisionIdentity: "shot-a"))

        // A new shot/replay keeps the static root available for visual
        // rollback but must not restore its old decision or four-second
        // clock. This is the same authority consumed by the production model
        // for Follow/Landing horizons and committed recovery.
        let replacement = lease.invalidateForTrajectory()
        XCTAssertFalse(lease.canRestoreCommitted(decisionIdentity: "shot-a"))
        XCTAssertNil(lease.committedElapsedSeconds)
        XCTAssertNil(lease.lastAdmittedFollowTime)
        XCTAssertNil(lease.lastAdmittedLandingTime)

        _ = lease.beginResidencyRequest()
        lease.admitFollow(time: 0, through: 2)
        lease.commitPresented(elapsedSeconds: 0, decisionIdentity: "shot-b")
        XCTAssertEqual(lease.epoch, replacement.epoch)
        XCTAssertFalse(lease.canRestoreCommitted(decisionIdentity: "shot-a"))
        XCTAssertTrue(lease.canRestoreCommitted(decisionIdentity: "shot-b"))
        XCTAssertEqual(lease.committedElapsedSeconds, 0)
    }

    func testNativeTrajectoryLeaseReplayAndFailedSupersessionNeverRestoreOldDecision() {
        var lease = Native29TrajectoryLeaseState()
        lease.admitFollow(time: 4, through: 6)
        lease.admitLanding(time: 3, through: 5)
        _ = lease.beginResidencyRequest()
        lease.commitPresented(elapsedSeconds: 4, decisionIdentity: "shot-a")

        // Same-shot Replay is a trajectory replacement, so a successful
        // fresh residency request must commit a new zero-based decision.
        _ = lease.invalidateForTrajectory()
        XCTAssertFalse(lease.canRestoreCommitted(decisionIdentity: "shot-a"))
        _ = lease.beginResidencyRequest()
        lease.admitFollow(time: 0, through: 2)
        lease.commitPresented(elapsedSeconds: 0, decisionIdentity: "shot-a-replay")
        XCTAssertTrue(lease.canRestoreCommitted(decisionIdentity: "shot-a-replay"))
        XCTAssertFalse(lease.canRestoreCommitted(decisionIdentity: "shot-a"))

        // A failed successor leaves the static root available but cannot
        // roll back into the prior replay's trajectory clock/horizons.
        _ = lease.invalidateForTrajectory()
        XCTAssertFalse(lease.canRestoreCommitted(decisionIdentity: "shot-a-replay"))
        XCTAssertNil(lease.committedElapsedSeconds)
        XCTAssertNil(lease.committedFollowThroughTime)
        XCTAssertNil(lease.committedLandingThroughTime)
    }

    func testNativeTrajectoryHandoffTokenRejectsStaleUIKitAcknowledgementEpoch() {
        let old = RangeRenderHandoffToken(generation: 10, resourceIDs: ["old"], trajectoryEpoch: 2)
        let fresh = RangeRenderHandoffToken(generation: 11, resourceIDs: ["fresh"], trajectoryEpoch: 3)
        XCTAssertNotEqual(old, fresh)
        XCTAssertNotEqual(old.trajectoryEpoch, fresh.trajectoryEpoch)
    }

    func testRenderHandoffGateAllowsNewerAttemptAtSameGenerationAndSuppressesDuplicates() {
        let token = RangeRenderHandoffToken(generation: 10,
                                            resourceIDs: ["terrain"],
                                            trajectoryEpoch: 2)
        var gate = RangeRenderHandoffGate()

        XCTAssertTrue(gate.prepare(token, attempt: 4))
        XCTAssertFalse(gate.prepare(token, attempt: 4), "exact duplicate must not enqueue a second callback")
        XCTAssertTrue(gate.isCurrent(token, attempt: 4))
        XCTAssertTrue(gate.acknowledge(token, attempt: 4))
        XCTAssertFalse(gate.acknowledge(token, attempt: 4), "exact duplicate ACK must be suppressed")

        XCTAssertTrue(gate.prepare(token, attempt: 5), "a new camera attempt may reuse a valid generation")
        XCTAssertFalse(gate.isCurrent(token, attempt: 4), "the superseded same-generation attempt is stale")
        XCTAssertTrue(gate.isCurrent(token, attempt: 5))
        XCTAssertTrue(gate.acknowledge(token, attempt: 5))
        XCTAssertEqual(gate.displayedGeneration, 10)
        XCTAssertEqual(gate.displayedAttempt, 5)
    }

    func testRenderHandoffGateRejectsStaleInterleaveLowerGenerationAndOldEpoch() {
        let shared = RangeRenderHandoffToken(generation: 10,
                                             resourceIDs: ["terrain"],
                                             trajectoryEpoch: 2)
        let oldEpoch = RangeRenderHandoffToken(generation: 10,
                                               resourceIDs: ["terrain"],
                                               trajectoryEpoch: 1)
        let successor = RangeRenderHandoffToken(generation: 11,
                                                resourceIDs: ["terrain", "water"],
                                                trajectoryEpoch: 2)
        var coordinatorGate = RangeRenderHandoffGate()
        XCTAssertTrue(coordinatorGate.prepare(shared, attempt: 4))
        XCTAssertTrue(coordinatorGate.acknowledge(shared, attempt: 4))

        // The model may stage the successor before UIKit's coordinator has
        // prepared it. A delayed callback for the old same-root transaction
        // must not be able to complete that newer model attempt.
        XCTAssertTrue(coordinatorGate.prepare(shared, attempt: 5))
        XCTAssertFalse(coordinatorGate.isCurrent(shared, attempt: 4))
        XCTAssertFalse(coordinatorGate.acknowledge(shared, attempt: 4))
        XCTAssertFalse(coordinatorGate.prepare(oldEpoch, attempt: 6), "a stale trajectory token is not a replacement")
        XCTAssertTrue(coordinatorGate.acknowledge(shared, attempt: 5))

        XCTAssertFalse(coordinatorGate.prepare(RangeRenderHandoffToken(generation: 9,
                                                                        resourceIDs: ["older"],
                                                                        trajectoryEpoch: 2),
                                               attempt: 6),
                       "lower generations remain rejected")
        XCTAssertTrue(coordinatorGate.prepare(successor, attempt: 1),
                      "a newer generation supersedes regardless of attempt serial")
        XCTAssertTrue(coordinatorGate.acknowledge(successor, attempt: 1))
    }

    func testRenderAdmissionInterleaveUsesCapturedAttemptAndEpoch() {
        let token = RangeRenderHandoffToken(generation: 10,
                                            resourceIDs: ["terrain"],
                                            trajectoryEpoch: 2)
        let oldEpoch = RangeRenderHandoffToken(generation: 10,
                                               resourceIDs: ["terrain"],
                                               trajectoryEpoch: 1)
        var state = RangeRenderAdmissionState()
        state.prepare(token, attempt: 4)
        XCTAssertTrue(state.markPresented(token, attempt: 4))

        // The model stages a same-generation successor before the old UIKit
        // callback arrives. Matching token contents alone is insufficient;
        // the immutable captured attempt keeps the old callback stale.
        state.prepare(token, attempt: 5)
        XCTAssertFalse(state.acknowledge(token, attempt: 4))
        XCTAssertFalse(state.acknowledge(oldEpoch, attempt: 5))
        XCTAssertTrue(state.markPresented(token, attempt: 5))
        XCTAssertTrue(state.acknowledge(token, attempt: 5))
        XCTAssertEqual(state.displayedGeneration, 10)
        XCTAssertEqual(state.displayedAttempt, 5)
        XCTAssertEqual(state.displayedTrajectoryEpoch, 2)
    }

    func testRenderAdmissionRejectsStalePrepareWithoutReplacingPendingOwner() {
        let displayed = RangeRenderHandoffToken(generation: 10,
                                                 resourceIDs: ["terrain"],
                                                 trajectoryEpoch: 2)
        let successor = RangeRenderHandoffToken(generation: 11,
                                                resourceIDs: ["terrain", "water"],
                                                trajectoryEpoch: 2)
        let lowerGeneration = RangeRenderHandoffToken(generation: 9,
                                                      resourceIDs: ["old"],
                                                      trajectoryEpoch: 2)
        let oldEpoch = RangeRenderHandoffToken(generation: 11,
                                               resourceIDs: ["old-epoch"],
                                               trajectoryEpoch: 1)
        var state = RangeRenderAdmissionState()
        state.prepare(displayed, attempt: 4)
        XCTAssertTrue(state.markPresented(displayed, attempt: 4))
        XCTAssertTrue(state.acknowledge(displayed, attempt: 4))

        state.prepare(successor, attempt: 5)
        XCTAssertEqual(state.pending, successor)
        XCTAssertEqual(state.pendingAttempt, 5)

        state.prepare(lowerGeneration, attempt: 6)
        XCTAssertEqual(state.pending, successor,
                       "a lower generation must not replace the pending successor")
        XCTAssertEqual(state.pendingAttempt, 5)
        state.prepare(oldEpoch, attempt: 7)
        XCTAssertEqual(state.pending, successor,
                       "an older trajectory epoch must not replace the pending successor")
        XCTAssertEqual(state.pendingAttempt, 5)
        XCTAssertFalse(state.markPresented(lowerGeneration, attempt: 6))
        XCTAssertFalse(state.markPresented(oldEpoch, attempt: 7))
        XCTAssertTrue(state.markPresented(successor, attempt: 5))
        XCTAssertTrue(state.acknowledge(successor, attempt: 5))
        XCTAssertEqual(state.displayedGeneration, 11)
        XCTAssertEqual(state.displayedTrajectoryEpoch, 2)
    }

    func testRenderAdmissionRejectsDuplicatePresentationBeforeAsyncAck() {
        let token = RangeRenderHandoffToken(generation: 10,
                                            resourceIDs: ["terrain"],
                                            trajectoryEpoch: 2)
        var state = RangeRenderAdmissionState()
        state.prepare(token, attempt: 4)

        XCTAssertTrue(state.markPresented(token, attempt: 4))
        let admitted = state

        XCTAssertFalse(state.markPresented(token, attempt: 4))
        XCTAssertEqual(state, admitted)
        XCTAssertEqual(state.pending, token)
        XCTAssertEqual(state.pendingAttempt, 4)
        XCTAssertTrue(state.acknowledge(token, attempt: 4))
        XCTAssertNil(state.pending)
        XCTAssertEqual(state.displayedGeneration, 10)
        XCTAssertEqual(state.displayedAttempt, 4)
    }

    func testRenderAdmissionAllowsNewAttemptForSameTokenAfterRejection() {
        let token = RangeRenderHandoffToken(generation: 10,
                                            resourceIDs: ["terrain"],
                                            trajectoryEpoch: 2)
        var state = RangeRenderAdmissionState()
        state.prepare(token, attempt: 4)
        XCTAssertTrue(state.markPresented(token, attempt: 4))
        XCTAssertTrue(state.reject(token, attempt: 4))

        state.prepare(token, attempt: 5)
        XCTAssertTrue(state.markPresented(token, attempt: 5))
        XCTAssertEqual(state.presented, token)
        XCTAssertEqual(state.presentedAttempt, 5)
        XCTAssertTrue(state.acknowledge(token, attempt: 5))
    }

    func testRenderAdmissionRequiresTheCurrentFullTokenAndAttempt() {
        let old = RangeRenderHandoffToken(generation: 10,
                                          resourceIDs: ["terrain"],
                                          trajectoryEpoch: 2)
        let successor = RangeRenderHandoffToken(generation: 11,
                                                resourceIDs: ["terrain", "water"],
                                                trajectoryEpoch: 3)
        var state = RangeRenderAdmissionState()
        state.prepare(successor, attempt: 8)

        XCTAssertFalse(state.markPresented(old, attempt: 8))
        XCTAssertFalse(state.markPresented(successor, attempt: 7))
        XCTAssertTrue(state.markPresented(successor, attempt: 8))
        XCTAssertEqual(state.presented, successor)
        XCTAssertEqual(state.presentedAttempt, 8)
    }

    func testWholeCandidateAdmissionRequiresTypedPositiveApproval() {
        XCTAssertFalse(RangeBakedWholeCandidateReconciliationV28().isProductionRuntimeAdmitted)
        XCTAssertFalse(RangeBakedWholeCandidateReconciliationV28(appearanceConformanceAdmitted: false).isProductionRuntimeAdmitted)
        XCTAssertTrue(RangeBakedWholeCandidateReconciliationV28(appearanceConformanceAdmitted: true).isProductionRuntimeAdmitted)
    }

    func testPreviewContractValidatesOptionalNativeFallbackAssets() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let contract = RangePreviewAssetContract(targetMapImageName: nil, targetMarkers: [:], cameraThumbnailNames: [:])
        XCTAssertEqual(try contract.validated(for: manifest), contract)
        let invalid = RangePreviewAssetContract(targetMapImageName: "map", targetMarkers: ["missing": RangeNormalizedPoint(x: 0.5, y: 0.5)], cameraThumbnailNames: [:])
        XCTAssertThrowsError(try invalid.validated(for: manifest))

        let target = try XCTUnwrap(manifest.targets.first)
        let mapWithoutThumbnails = RangePreviewAssetContract(targetMapImageName: "map",
                                                              targetMarkers: Dictionary(uniqueKeysWithValues: manifest.targets.map { ($0.id, RangeNormalizedPoint(x: 0.5, y: 0.5)) }),
                                                              cameraThumbnailNames: [:])
        XCTAssertNoThrow(try mapWithoutThumbnails.validated(for: manifest))
        let holeID = target.holeCameraPresetID
        let withHoleThumbnail = RangePreviewAssetContract(targetMapImageName: nil, targetMarkers: [:], cameraThumbnailNames: [holeID: "hole.png"])
        XCTAssertEqual(withHoleThumbnail.cameraThumbnailName(for: "camera.hole", target: target), "hole.png")
    }

    func testCapturedPlaybackTransformsPositionsOnceForSelectedTargetAndTracerSkipsZeroLengthSegments() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let target = try XCTUnwrap(manifest.targets.first)
        let points = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(10, 0, 0), spinRPM: 2500, phase: .flight),
            TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(10, 0, 2), velocityMetersPerSecond: Vector3D(5, 0, 0), spinRPM: 2000, phase: .stopped)
        ]
        let analysis = TrajectoryAnalysis(modelVersion: "test", carryYards: 10, totalYards: 10,
                                          apexYards: 1, flightTimeSeconds: 1, landingSpeedMPH: 10,
                                          landingAngleDegrees: 10, confidence: 1, points: points)
        let playback = try RangeCapturedPlaybackBuilder.build(analysis: analysis, target: target, manifest: manifest)
        let aim = try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                       flagPositionMeters: target.flagPositionMeters)
        XCTAssertEqual(playback.frames.first?.positionMeters, aim.worldPosition(for: points[0].positionMeters))
        XCTAssertEqual(playback.frames.last?.positionMeters, aim.worldPosition(for: points[1].positionMeters))
        XCTAssertEqual(playback.coordinateSystem, .targetLineSI)

        let tracerFrames = [
            TrajectoryPlaybackFrame(timeSeconds: 0, normalizedProgress: 0, positionMeters: .zero, velocityMetersPerSecond: .zero, phase: .flight),
            TrajectoryPlaybackFrame(timeSeconds: 0.1, normalizedProgress: 0.2, positionMeters: .zero, velocityMetersPerSecond: .zero, phase: .flight),
            TrajectoryPlaybackFrame(timeSeconds: 0.2, normalizedProgress: 0.4, positionMeters: Vector3D(1, 0, 0), velocityMetersPerSecond: .zero, phase: .stopped)
        ]
        XCTAssertEqual(RangeTracerPathBuilder.build(frames: tracerFrames), [
            RangeTracerSegment(start: .zero, end: Vector3D(1, 0, 0), normalizedProgress: 0.4)
        ])
    }

    func testTracerThresholdsRetainFractionalProgressAndFinishAtOne() {
        let frames = [
            TrajectoryPlaybackFrame(timeSeconds: 0, normalizedProgress: 0, positionMeters: .zero, velocityMetersPerSecond: .zero, phase: .flight),
            TrajectoryPlaybackFrame(timeSeconds: 0.1, normalizedProgress: 0.013, positionMeters: Vector3D(1, 0, 0), velocityMetersPerSecond: .zero, phase: .flight),
            TrajectoryPlaybackFrame(timeSeconds: 0.2, normalizedProgress: 1, positionMeters: Vector3D(2, 0, 0), velocityMetersPerSecond: .zero, phase: .stopped)
        ]
        let segments = RangeTracerPathBuilder.build(frames: frames)
        XCTAssertEqual(segments.map(\.normalizedProgress), [0.013, 1])
        XCTAssertEqual(segments.last?.normalizedProgress, 1)
    }

    func testCappedTracerRetainsContactBoundaryAndEndpoint() {
        let frames = (0..<500).map { index in
            let phase: TrajectoryPhase = index < 210 ? .flight : (index < 360 ? .bounce : .roll)
            let interaction: TrajectoryInteractionKind? = index == 210 ? .bounceContact : nil
            return TrajectoryPlaybackFrame(timeSeconds: Double(index) / 60,
                                           normalizedProgress: Double(index) / 499,
                                           positionMeters: Vector3D(Double(index), sin(Double(index) * 0.03), phase == .flight ? 1 : 0),
                                           velocityMetersPerSecond: Vector3D(1, 0, 0),
                                           phase: phase,
                                           interaction: interaction)
        }
        let segments = RangeTracerPathBuilder.build(frames: frames, maxSegments: 220)
        XCTAssertLessThanOrEqual(segments.count, 220)
        let contactPoint = frames[210].positionMeters
        XCTAssertTrue(segments.contains { $0.start == contactPoint || $0.end == contactPoint })
        XCTAssertEqual(segments.last?.end, frames.last?.positionMeters)
        XCTAssertTrue(zip(segments, segments.dropFirst()).allSatisfy { $0.normalizedProgress <= $1.normalizedProgress })
    }

    private func makeSnapshot(sequence: UInt32, completedAtUS: UInt64, withAnalysis: Bool, inputRevision: String? = nil) -> RangeHUDSnapshot {
        let points = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, 1), spinRPM: 3000, phase: .flight),
            TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(30, 0, 4), velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 3000, phase: .stopped)
        ]
        let analysis = withAnalysis ? TrajectoryAnalysis(modelVersion: "test", carryYards: 20, totalYards: 22, apexYards: 3, flightTimeSeconds: 1, landingSpeedMPH: 20, landingAngleDegrees: 30, confidence: 0.8, points: points) : nil
        return RangeHUDSnapshot(identity: RangeShotIdentity(deviceID: "radar", transport: .live, sequence: sequence, completedAtUS: completedAtUS), metrics: [:], analysis: analysis, verticalLaunchEstimate: nil, inputRevision: inputRevision)
    }
}

final class RangeCameraLightBucketTests: XCTestCase {
    private let sourceDirection = Vector3D(-0.2592373192310333, -0.8186547756195068, -0.5124455094337463)
    private let ids = ["sun0", "sun90", "sun180", "sun270"]

    private func permutations(_ values: [String]) -> [[String]] {
        guard !values.isEmpty else { return [[]] }
        return values.indices.flatMap { i in
            var rest = values; let first = rest.remove(at: i)
            return permutations(rest).map { [first] + $0 }
        }
    }
    private func select(_ ids: [String], direction: Vector3D? = nil,
                        modes: Set<String> = ["absolute-instance-yaw"]) -> String? {
        RangeCameraPathBuilder.composedFixedFanLightBucket(
            lightBucketIDs: ids, lightBucketModes: modes, sunDirection: direction ?? sourceDirection)
    }
    private func direction(yaw: Double) -> Vector3D {
        Vector3D(sin(yaw * .pi / 180), 0, -cos(yaw * .pi / 180))
    }

    func testNumericCircularOrderIsIndependentOfEveryCandidatePermutation() {
        for order in permutations(ids) {
            XCTAssertEqual(select(order), "sun0", "source direction / \(order)")
            XCTAssertEqual(select(order, direction: Vector3D(1, 0, 0)), "sun90", "numeric rather than lexical / \(order)")
            XCTAssertEqual(select(order, direction: Vector3D(0, 0, 1)), "sun180")
        }
        XCTAssertEqual(select(["sun270", "sun360", "sun90", "sun180"]), "sun360")
        XCTAssertEqual(select(["sun0", "sun90", "sun180", "sun-90"], direction: Vector3D(-1, 0, 0)), "sun-90")
    }

    func testHalfStepWrapAndExistingDistanceGateArePreserved() {
        for (yaw, expected) in [(44.999, "sun0"), (45.0, "sun90"), (45.001, "sun90"),
                                (-45.001, "sun270"), (-45.0, "sun0"), (-44.999, "sun0"),
                                (359.0, "sun0"), (361.0, "sun0")] {
            XCTAssertEqual(select(ids, direction: direction(yaw: yaw)), expected, "yaw \(yaw)")
        }
        // Ordering does not widen the existing equal-bin index/distance policy
        // into a nearest-neighbor selector for arbitrary irregular directions.
        XCTAssertNil(select(["sun0", "sun10", "sun180", "sun270"], direction: direction(yaw: 90)))
    }

    func testMalformedNonfiniteAndNormalizedDirectionAliasesReject() {
        for bad in ["moon90", "sun", "sunnope", "sunNaN", "suninf", "sun1e999"] {
            for order in permutations(["sun0", bad, "sun180", "sun270"]) {
                XCTAssertNil(select(order), bad)
            }
        }
        for duplicate in ["sun360", "sun-360", "sun-0", "sun0.0", "SUN0"] {
            XCTAssertNil(select(["sun0", duplicate, "sun180", "sun270"]), duplicate)
        }
    }

    func testZeroSingleModeAndLightRejectionsPreserveLegacyBoundary() {
        XCTAssertNil(select([]))
        // The established single-bucket fast path is deliberately unchanged.
        XCTAssertEqual(RangeCameraPathBuilder.composedFixedFanLightBucket(
            lightBucketIDs: ["single-authored-id"], lightBucketModes: [], sunDirection: nil), "single-authored-id")
        for modes: Set<String> in [[], ["relative-authored-sun"], ["unknown"],
                                  ["absolute-instance-yaw", "relative-authored-sun"]] {
            XCTAssertNil(select(ids, modes: modes))
        }
        XCTAssertNil(RangeCameraPathBuilder.composedFixedFanLightBucket(
            lightBucketIDs: ids, lightBucketModes: ["absolute-instance-yaw"], sunDirection: nil))
        for bad in [Vector3D.zero, Vector3D(0, -1, 0), Vector3D(.nan, 0, 0), Vector3D(.infinity, 0, 0)] {
            XCTAssertNil(select(ids, direction: bad))
        }
    }

    func testActualCameraBuilderIgnoresPrototypeAndViewOrder() throws {
        let scene = RangeSceneManifest.privateCourseDrivingRange
        let target = try XCTUnwrap(scene.targets.first)
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let basis = RangeBakedFixedFanBasis(right: Vector3D(1, 0, 0), up: Vector3D(0, 1, 0), normal: Vector3D(0, 0, 1))
        func prototype(_ id: String, _ buckets: [String]) -> RangeBakedPrototype {
            let views = buckets.enumerated().map { i, bucket in
                RangeBakedFixedFanView(id: "\(id)-\(i)", azimuthDegrees: 0, elevationDegrees: 0,
                    lightBucketID: bucket, atlasResourceID: "atlas", atlasRectPixels: [0, 0, 1, 1],
                    physicalSizeMeters: [1, 1], pivotOffsetMeters: .zero, canonicalBasis: basis)
            }
            let fan = RangeBakedFixedFanContract(sourcePrototypeID: id, sourceModelResourceID: "source",
                sourceModelSHA256: String(repeating: "0", count: 64), sourceBlendSHA256: String(repeating: "1", count: 64),
                cardModelResourceID: "card", atlasResourceIDs: ["atlas"], decodeScale: 1,
                lightBucketMode: "absolute-instance-yaw", canonicalBasis: basis, views: views)
            return RangeBakedPrototype(id: id, category: "test", lods: [], materialBindings: [:],
                boundsMinimum: .zero, boundsMaximum: Vector3D(1, 1, 1), fixedFan: fan)
        }
        for order in permutations(ids) {
            let prototypes = [prototype("a", Array(order.prefix(2))), prototype("b", Array(order.suffix(2)))]
            for rows in [prototypes, Array(prototypes.reversed())] {
                let assets = RangeBakedAssetManifest(sceneID: "light-permutation-test",
                    source: .init(blendSHA256: String(repeating: "0", count: 64), assetFileCount: 0, assetTotalBytes: 0),
                    visualCoordinateSystem: "realitykit", metersPerUnit: 1, axisTransformApplied: true,
                    resources: [], materials: [], prototypes: rows, cells: [], profiles: [],
                    cameraPresets: [.init(id: "camera.tee", family: "tee", positionRealityKit: Vector3D(0, 1, 2),
                        lookAtRealityKit: .zero, verticalFOVDegrees: 60)], anchorsOPS: [], physicsScenePath: "physics.json",
                    lighting: .init(environmentResourceID: "environment", sunDirectionRealityKit: sourceDirection))
                let sample = try XCTUnwrap(RangeCameraPathBuilder.samples(playback: nil, target: target, scene: scene,
                    assets: assets, camera: .tee, viewport: viewport).first)
                XCTAssertEqual(sample.lightBucketID, "sun0", "\(order) / \(rows.map(\.id))")
                XCTAssertEqual(sample.positionRealityKit, Vector3D(0, 1, 2))
                XCTAssertEqual(sample.contextAuthority, .staticTee)
            }
        }
    }
}
