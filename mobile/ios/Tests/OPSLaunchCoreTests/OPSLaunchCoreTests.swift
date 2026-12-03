// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore

final class OPSLaunchCoreTests: XCTestCase {

    func testSteppedHapticPolicyEmitsOnlyForGenuineChanges() {
        var policy = SteppedHapticTickPolicy(minimumInterval: 0.05)
        policy.begin(value: 25)

        XCTAssertFalse(policy.observe(value: 25, at: 10.01))
        XCTAssertTrue(policy.observe(value: 26, at: 10.02))
        XCTAssertFalse(policy.observe(value: 26, at: 10.03))
    }

    func testSteppedHapticPolicySuppressesFastSweepButEmitsLatestLaterValue() {
        var policy = SteppedHapticTickPolicy(minimumInterval: 0.05)
        policy.begin(value: 0)

        XCTAssertTrue(policy.observe(value: 1, at: 0.01))
        XCTAssertFalse(policy.observe(value: 2, at: 0.02))
        XCTAssertFalse(policy.observe(value: 3, at: 0.04))
        XCTAssertTrue(policy.observe(value: 4, at: 0.07))
        XCTAssertFalse(policy.observe(value: 4, at: 0.08))
    }

    func testSteppedHapticPolicyAllowsReversalAfterThrottleWindow() {
        var policy = SteppedHapticTickPolicy(minimumInterval: 0.05)
        policy.begin(value: 25)

        XCTAssertTrue(policy.observe(value: 26, at: 1.00))
        XCTAssertFalse(policy.observe(value: 27, at: 1.02))
        XCTAssertTrue(policy.observe(value: 26, at: 1.08))
    }

    func testSteppedHapticPolicyResetIsSilentForProgrammaticRefresh() {
        var policy = SteppedHapticTickPolicy(minimumInterval: 0.05)
        policy.begin(value: 20)
        XCTAssertTrue(policy.observe(value: 21, at: 1.1))
        policy.reset(value: 40)
        XCTAssertFalse(policy.observe(value: 40, at: 2.01))
        XCTAssertTrue(policy.observe(value: 41, at: 2.02))
    }

    func testScanRequestWaitsForBluetoothReadinessAndStartsOnce() {
        var policy = BLEScanRequestPolicy()

        XCTAssertEqual(policy.toggle(radioState: .unknown), .waitForReadiness)
        XCTAssertTrue(policy.isRequested)
        XCTAssertFalse(policy.isActive)
        XCTAssertEqual(policy.radioStateChanged(to: .unknown), .none)
        XCTAssertEqual(policy.radioStateChanged(to: .poweredOn), .start)
        XCTAssertTrue(policy.isRequested)
        XCTAssertTrue(policy.isActive)
        XCTAssertEqual(policy.radioStateChanged(to: .poweredOn), .none)
    }

    func testStoppingPendingOrActiveScanClearsIntent() {
        var pending = BLEScanRequestPolicy()
        XCTAssertEqual(pending.toggle(radioState: .resetting), .waitForReadiness)
        XCTAssertEqual(pending.toggle(radioState: .resetting), .none)
        XCTAssertFalse(pending.isRequested)
        XCTAssertFalse(pending.isActive)

        var active = BLEScanRequestPolicy()
        XCTAssertEqual(active.toggle(radioState: .poweredOn), .start)
        XCTAssertEqual(active.toggle(radioState: .poweredOn), .stop)
        XCTAssertFalse(active.isRequested)
        XCTAssertFalse(active.isActive)
    }

    func testUnavailableRadioStatesCancelPendingRequestWithoutResurrection() {
        for state in [BLEScanRadioState.poweredOff, .unauthorized, .unsupported] {
            var policy = BLEScanRequestPolicy()
            XCTAssertEqual(policy.toggle(radioState: .unknown), .waitForReadiness)
            XCTAssertEqual(policy.radioStateChanged(to: state), .none)
            XCTAssertFalse(policy.isRequested)
            XCTAssertFalse(policy.isActive)
            XCTAssertEqual(policy.radioStateChanged(to: .poweredOn), .none)
        }
    }

    func testResettingActiveScanStopsRadioButPreservesRequestUntilReady() {
        var policy = BLEScanRequestPolicy()
        XCTAssertEqual(policy.toggle(radioState: .poweredOn), .start)
        XCTAssertEqual(policy.radioStateChanged(to: .resetting), .stop)
        XCTAssertTrue(policy.isRequested)
        XCTAssertFalse(policy.isActive)
        XCTAssertEqual(policy.radioStateChanged(to: .poweredOn), .start)
    }

    func testDisconnectAndConnectionCompletionClearScanIntent() {
        var policy = BLEScanRequestPolicy()
        XCTAssertEqual(policy.toggle(radioState: .unknown), .waitForReadiness)
        policy.cancel()
        XCTAssertFalse(policy.isRequested)

        XCTAssertEqual(policy.toggle(radioState: .poweredOn), .start)
        policy.cancel()
        XCTAssertFalse(policy.isRequested)
        XCTAssertFalse(policy.isActive)
    }

    func testDiscoveryHealthRequiresAllSixCharacteristicsAndConfigAckIndication() {
        var health = BLEDiscoveryHealth()
        for channel in 0..<6 { health.markDiscovered(UInt8(channel)) }
        XCTAssertFalse(health.isReady)
        XCTAssertEqual(BLEDiscoveryHealth.requiredNotificationChannels,
                       Set([UInt8(1), UInt8(2), UInt8(4), UInt8(5)]))
        for channel in [UInt8(1), UInt8(4), UInt8(5)] {
            health.markSubscribed(UInt8(channel))
        }
        health.markSubscribed(0)
        XCTAssertFalse(health.hasRequiredNotifications)
        XCTAssertFalse(health.isReady)
        health.markSubscribed(2)
        XCTAssertTrue(health.hasRequiredNotifications)
        XCTAssertTrue(health.isReady)
        health.setSubscribed(2, enabled: false)
        XCTAssertFalse(health.isReady)
        health.setSubscribed(2, enabled: true)
        XCTAssertTrue(health.isReady)
    }

    func testCompleteDiagnosticsExportPrefersLiveSnapshotOverRetainedLogFallback() {
        let snapshot = Data("{\"ble_health\":{}}".utf8)
        let retainedLog = Data("[]".utf8)

        XCTAssertEqual(DiagnosticsExportPayload.select(
            completeSnapshot: snapshot,
            retainedLogFallback: retainedLog), snapshot)
        XCTAssertEqual(DiagnosticsExportPayload.select(
            completeSnapshot: nil,
            retainedLogFallback: retainedLog), retainedLog)
    }

    func testDeviceProcessorProvenanceRoundTripsAndDefaultsToCorrectedSZ() throws {
        let base = DiagnosticDeviceInfo(model: "OPSLaunch-ESP32", espFirmware: "0.1.5",
                                        xmcFirmware: nil, advertisedProtocol: "OP/1.0",
                                        advertisedCapabilities: 0x7f,
                                        advertisedStableIdentifier: "id",
                                        coreBluetoothIdentifier: nil)
        XCTAssertEqual(base.processorProvenance, "ops243_sz_coherent-v2")
        let iq = DiagnosticDeviceInfo(model: "OPSLaunch-ESP32", espFirmware: "0.1.5",
                                      xmcFirmware: nil, advertisedProtocol: "OP/1.0",
                                      advertisedCapabilities: 0xff,
                                      advertisedStableIdentifier: "id",
                                      coreBluetoothIdentifier: nil,
                                      processorProvenance: "ops243_iq_device-v1")
        let decoded = try JSONDecoder().decode(DiagnosticDeviceInfo.self,
                                                from: JSONEncoder().encode(iq))
        XCTAssertEqual(decoded.processorProvenance, "ops243_iq_device-v1")
    }

    func testRecentShotCorrectionOnlySynchronizesSafeCurrentLaunchClub() {
        let latest = UUID()
        let historical = UUID()
        let driver = UUID()
        let putter = UUID()
        XCTAssertEqual(
            RecentShotClubCorrectionPolicy.decision(
                correctedShotID: latest, latestShotID: latest, targetClubID: driver,
                allowedClubIDs: [driver], canSelectClub: true),
            .synchronize(driver))
        XCTAssertEqual(
            RecentShotClubCorrectionPolicy.decision(
                correctedShotID: historical, latestShotID: latest, targetClubID: driver,
                allowedClubIDs: [driver], canSelectClub: true),
            .ignore)
        XCTAssertEqual(
            RecentShotClubCorrectionPolicy.decision(
                correctedShotID: latest, latestShotID: latest, targetClubID: putter,
                allowedClubIDs: [driver], canSelectClub: true),
            .ignore)
        XCTAssertEqual(
            RecentShotClubCorrectionPolicy.decision(
                correctedShotID: latest, latestShotID: latest, targetClubID: nil,
                allowedClubIDs: [], canSelectClub: true),
            .synchronize(nil))
        XCTAssertEqual(
            RecentShotClubCorrectionPolicy.decision(
                correctedShotID: latest, latestShotID: latest, targetClubID: driver,
                allowedClubIDs: [driver], canSelectClub: false),
            .ignore)
    }

    func testWriteFailureCleanupRetiresExactRequestAndOnlyItsConfigDraft() {
        let failure = BLEWriteFailure(channel: 2, requestSequence: 41)
        let result = BLEWriteFailureCleanup.resolve(
            failure: failure,
            operation: .configSet(proposal: .init(thresholdTenthsMPH: 250, magnitude: 40,
                                                  powerReduction: 0), expectedRevision: 1))
        XCTAssertEqual(result.failedSequence, 41)
        XCTAssertTrue(result.discardPendingConfig)
        XCTAssertEqual(result.destination, .configuration)
        XCTAssertEqual(result.message, "Configuration write failed on channel 2 (request 41); pending changes were discarded.")
        let commandResult = BLEWriteFailureCleanup.resolve(
            failure: BLEWriteFailure(channel: 3, requestSequence: 42),
            operation: .command(.arm))
        XCTAssertFalse(commandResult.discardPendingConfig)
        XCTAssertEqual(commandResult.destination, .protocol)
        XCTAssertEqual(commandResult.message, "BLE write failed on channel 3 (request 42).")
    }

    func testValueUpdateDiagnosticIsBoundedAndChannelSpecific() {
        XCTAssertEqual(BLEProtocolDiagnostic.valueUpdateFailure(channel: 0),
                       "BLE value update failed · channel 0")
        XCTAssertEqual(BLEProtocolDiagnostic.valueUpdateFailure(channel: nil),
                       "BLE value update failed · unknown channel")
    }

    func testProductCatalogHasStableDefaultBagAndLoftPresets() {
        let bag = ClubCatalog.defaults
        XCTAssertEqual(bag.count, 13)
        XCTAssertEqual(Set(bag.map(\.id)).count, 13)
        XCTAssertEqual(bag.map(\.displayName).first, "Driver")
        XCTAssertFalse(bag.contains(where: { $0.category == .putter }))
        let developerPutter = ClubCatalog.allPresets.first(where: { $0.category == .putter })
        XCTAssertEqual(developerPutter?.displayName, "Putter")
        XCTAssertEqual(developerPutter?.id, UUID(uuidString: "9A0B0001-2B8B-4A5B-8D3E-000000000014"))
        let lofts = ClubCatalog.allPresets.filter { $0.displayName == "42° Wedge" || $0.displayName == "60° Wedge" }
        XCTAssertEqual(lofts.map(\.displayName), ["42° Wedge", "60° Wedge"])
    }

    func testConfidenceDotsUseExactThresholdsAndUnavailableState() {
        XCTAssertEqual(ConfidenceDots.filled(for: 0), 0)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.0001), 1)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.2), 1)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.249), 1)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.25), 1)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.499), 1)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.5), 2)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.749), 2)
        XCTAssertEqual(ConfidenceDots.filled(for: 0.75), 3)
        XCTAssertEqual(ConfidenceDots.filled(for: 1), 3)
        XCTAssertNil(ConfidenceDots.filled(for: nil))
        XCTAssertNil(ConfidenceDots.filled(for: .infinity))
        XCTAssertNil(ConfidenceDots.filled(for: -0.01))
        XCTAssertNil(ConfidenceDots.filled(for: 1.01))
    }

    func testShotPersistenceDeduplicatesSameDeviceSequenceAndSeparatesSimulation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let repo = try ShotRepository(url: url)
        let measurement = ShotMeasurements(metrics: ["metric_1": MetricValue(value: 100, unit: "mph", source: "radar", validity: .valid)])
        let live = ShotRecord(deviceID: "device", deviceSequence: 2, deviceCompletedAtUS: 200, measurements: measurement)
        XCTAssertTrue(try repo.append(live)); XCTAssertFalse(try repo.append(live))
        let simulated = ShotRecord(deviceID: "device", deviceSequence: 2, transport: .simulated, measurements: measurement)
        XCTAssertTrue(try repo.append(simulated)); XCTAssertEqual(repo.shots.count, 2)
    }

    func testShotStatisticsAverageUsesOnlyFiniteValidMeasurements() {
        let valid = ShotRecord(deviceID: "device", deviceSequence: 1,
                               measurements: ShotMeasurements(metrics: [
                                "metric_1": MetricValue(value: 100, unit: "mph", source: "radar", validity: .valid)
                               ]))
        let invalid = ShotRecord(deviceID: "device", deviceSequence: 2,
                                 measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 40, unit: "mph", source: "radar", validity: .invalid)
                                 ]))
        let nonFinite = ShotRecord(deviceID: "device", deviceSequence: 3,
                                   measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: .infinity, unit: "mph", source: "radar", validity: .valid)
                                   ]))
        let result = ShotStatistics.average([valid, invalid, nonFinite], metricID: 1)
        XCTAssertEqual(result?.value, 100)
        XCTAssertEqual(result?.count, 1)
        XCTAssertNil(ShotStatistics.average([invalid], metricID: 1))
        let simulated = ShotRecord(deviceID: "device", deviceSequence: 4, transport: .simulated,
                                    measurements: ShotMeasurements(metrics: [
                                        "metric_1": MetricValue(value: 200, unit: "mph", source: "replay", validity: .valid)
                                    ]))
        XCTAssertEqual(ShotStatistics.average([valid, simulated], metricID: 1)?.value, 100)
        XCTAssertEqual(ShotStatistics.average([valid, simulated], metricID: 1, transport: .simulated)?.value, 200)
        let estimated = ShotRecord(deviceID: "device", deviceSequence: 5,
                                   measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 120, unit: "mph", source: "model", validity: .estimated, kind: "ESTIMATED")
                                   ]))
        XCTAssertEqual(ShotStatistics.average([valid, estimated], metricID: 1)?.value, 110)
    }

    func testShotRepositoryKeepsDurableMemoryUntouchedWhenWriteFails() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repo = try ShotRepository(url: url)
        try repo.save()
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let shot = ShotRecord(deviceID: "device", deviceSequence: 1,
                              deviceCompletedAtUS: 1,
                              measurements: ShotMeasurements(metrics: [:]))
        XCTAssertThrowsError(try repo.append(shot))
        XCTAssertTrue(repo.shots.isEmpty)
    }

    func testShotRepositoryClearPersistsEmptyStateAfterReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let repo = try ShotRepository(url: url)
        let shot = ShotRecord(deviceID: "device", deviceSequence: 1,
                              measurements: ShotMeasurements(metrics: [:]))
        XCTAssertTrue(try repo.append(shot))
        XCTAssertFalse(repo.shots.isEmpty)
        try repo.clear()
        XCTAssertTrue(repo.shots.isEmpty)
        XCTAssertTrue(try ShotRepository(url: url).shots.isEmpty)
    }

    func testDiagnosticsLogStoreClearPersistsEmptyStateAfterReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let store = try DiagnosticsLogStore(url: url)
        try store.append(DiagnosticLogRecord(timestampUS: 1, direction: "rx", purpose: "status",
                                              byteCount: 4, redacted: false, summary: "Ready"))
        XCTAssertFalse(store.records.isEmpty)
        try store.clear()
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertTrue(try DiagnosticsLogStore(url: url).records.isEmpty)
    }

    func testDiagnosticsClearTransactionClearsDurableProjectionResetsWatermarkAndPreservesShots() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let diagnosticsURL = root.appendingPathComponent("diagnostics.json")
        let shotsURL = root.appendingPathComponent("shots.json")
        let diagnostics = try DiagnosticsLogStore(url: diagnosticsURL)
        let shots = try ShotRepository(url: shotsURL)
        let shot = ShotRecord(deviceID: "device", deviceSequence: 7,
                              deviceCompletedAtUS: 700,
                              measurements: ShotMeasurements(metrics: [:]))
        XCTAssertTrue(try shots.append(shot))
        try diagnostics.append(DiagnosticLogRecord(timestampUS: 900, direction: "rx",
                                                    purpose: "status", byteCount: 4,
                                                    redacted: false, summary: "Ready"))
        var watermark: UInt64 = 900

        try DiagnosticsClearTransaction.clear(store: diagnostics, lastLoggedTimestampUS: &watermark)

        XCTAssertEqual(watermark, 0)
        XCTAssertTrue(diagnostics.records.isEmpty)
        XCTAssertTrue(try DiagnosticsLogStore(url: diagnosticsURL).records.isEmpty)
        XCTAssertEqual(try ShotRepository(url: shotsURL).shots.map(\.id), [shot.id])

        try diagnostics.append(DiagnosticLogRecord(timestampUS: 1, direction: "rx",
                                                    purpose: "status", byteCount: 4,
                                                    redacted: false, summary: "Ready again"))
        XCTAssertEqual(try DiagnosticsLogStore(url: diagnosticsURL).records.map(\.timestampUS), [1])
    }

    func testShotCoordinatorSnapshotsClubAndFallsBackAfterMissingProcessing() {
        let first = UUID(); let second = UUID()
        var coordinator = ShotSessionCoordinator(selectedClubID: first, timeout: 2)
        coordinator.apply(.ready)
        XCTAssertTrue(coordinator.selectClub(second))
        coordinator.processingStarted(at: Date(timeIntervalSince1970: 10))
        XCTAssertFalse(coordinator.selectClub(first))
        coordinator.apply(.processing, at: Date(timeIntervalSince1970: 11))
        let captured = coordinator.resolveResult(at: Date(timeIntervalSince1970: 12))
        XCTAssertEqual(captured.clubID, second); XCTAssertEqual(captured.source, .processingSnapshot)
        XCTAssertEqual(coordinator.state, .connecting)
        let fallback = coordinator.resolveResult()
        XCTAssertEqual(fallback.clubID, second); XCTAssertEqual(fallback.source, .fallbackActiveSelection)
    }

    func testShotCoordinatorKeepsPendingProcessingVisibleAcrossEarlyReady() {
        var coordinator = ShotSessionCoordinator(selectedClubID: UUID())
        coordinator.apply(.ready, at: Date(timeIntervalSince1970: 10))
        coordinator.processingStarted(at: Date(timeIntervalSince1970: 11))
        coordinator.apply(.ready, at: Date(timeIntervalSince1970: 12))
        XCTAssertNotNil(coordinator.pending)
        XCTAssertEqual(coordinator.state, .ready)
        if case .processing = coordinator.presentedState {
            // The transport's authoritative Ready witness remains available
            // internally, while the pending shot stays visibly Processing.
        } else {
            XCTFail("A pending shot must remain Processing during early Ready")
        }
        _ = coordinator.resolveResult(at: Date(timeIntervalSince1970: 13))
        XCTAssertEqual(coordinator.presentedState, .ready)
    }

    func testShotCoordinatorAllowsSelectionWhileConnectingWithoutPendingShot() {
        let first = UUID(); let second = UUID()
        var coordinator = ShotSessionCoordinator(selectedClubID: first)
        coordinator.apply(.connecting)
        XCTAssertTrue(coordinator.selectClub(second))
        XCTAssertEqual(coordinator.selectedClubID, second)
        coordinator.processingStarted()
        XCTAssertFalse(coordinator.selectClub(first))
        coordinator.apply(.connecting)
        XCTAssertFalse(coordinator.selectClub(first))
    }

    func testShotCoordinatorTimeoutDoesNotCreateResult() {
        var coordinator = ShotSessionCoordinator(selectedClubID: UUID(), timeout: 2)
        coordinator.apply(.ready); coordinator.processingStarted(at: Date(timeIntervalSince1970: 10))
        XCTAssertFalse(coordinator.pendingTimeout(at: Date(timeIntervalSince1970: 11)))
        XCTAssertTrue(coordinator.pendingTimeout(at: Date(timeIntervalSince1970: 12)))
        XCTAssertNil(coordinator.pending)
        coordinator.apply(.processing, at: Date(timeIntervalSince1970: 13))
        if case .attention = coordinator.state {} else { XCTFail("Duplicate Processing must not clear timeout attention") }
        if case .attention(let message, let recovery) = coordinator.state { XCTAssertEqual(message, "Shot could not be processed"); XCTAssertEqual(recovery, .resync) } else { XCTFail("Expected attention state") }
    }

    func testShotCoordinatorDefaultDeadlineCoversObservedDeviceIQProcessingWithoutUnboundedWait() {
        // The validation archive measured 21.420124 s and 22.889975 s from
        // a controller health record to the accepted result. The status bytes
        // are not in the archive, so these are end-to-end timing fixtures,
        // not proof that either health record decoded as Processing.
        XCTAssertEqual(ShotSessionCoordinator.defaultTimeout, 30)
        let originalClub = UUID()
        for elapsed in [21.420124, 22.889975] {
            var coordinator = ShotSessionCoordinator(selectedClubID: originalClub)
            let startedAt = Date(timeIntervalSince1970: 100)
            coordinator.apply(.ready, at: startedAt)
            coordinator.processingStarted(at: startedAt)

            XCTAssertFalse(coordinator.pendingTimeout(at: startedAt.addingTimeInterval(elapsed)))
            XCTAssertNotNil(coordinator.pending)
            let assignment = coordinator.resolveResult(at: startedAt.addingTimeInterval(elapsed))
            XCTAssertEqual(assignment.clubID, originalClub)
            XCTAssertEqual(assignment.source, .processingSnapshot)
            XCTAssertEqual(coordinator.state, .connecting)
        }

        var hung = ShotSessionCoordinator(selectedClubID: originalClub)
        let hungStartedAt = Date(timeIntervalSince1970: 200)
        hung.apply(.ready, at: hungStartedAt)
        hung.processingStarted(at: hungStartedAt)
        XCTAssertTrue(hung.pendingTimeout(at: hungStartedAt.addingTimeInterval(30)))
        if case .attention(let message, let recovery) = hung.state {
            XCTAssertEqual(message, "Shot could not be processed")
            XCTAssertEqual(recovery, .resync)
        } else {
            XCTFail("Expected bounded timeout attention after the IQ budget")
        }
    }

    func testVersionedStoreReloadsAndRejectsNewerSchemaWithoutOverwriting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let store = VersionedJSONStore<[String]>(url: url)
        try store.save(["one"])
        XCTAssertEqual(try store.load(default: []), ["one"])
        let newer = try JSONEncoder().encode(VersionedStoreEnvelope(schemaVersion: 9, value: ["future"]))
        try newer.write(to: url, options: [.atomic])
        XCTAssertThrowsError(try store.load(default: [])) { error in
            XCTAssertEqual(error as? LocalStoreError, .newerSchema(found: 9, supported: 1))
        }
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testRangeMapperKeepsPostResultReadyNeutralAndReceivingGolferReady() {
        XCTAssertEqual(RangePresentationMapper.map(state: .ready).title, "Ready")
        XCTAssertEqual(RangePresentationMapper.map(state: .receiving).title, "Ready")
        XCTAssertEqual(RangePresentationMapper.map(state: .processing).title, "Processing")
    }

    func testProtectedStatusSyncGateIssuesOnceAfterNotificationsAndCanRetry() {
        var gate = AlphaProtectedStatusSyncGate()
        XCTAssertFalse(gate.requestStatusSync())
        gate.markDiscoveryReady()
        XCTAssertTrue(gate.requestStatusSync())
        XCTAssertFalse(gate.requestStatusSync())
        gate.markProtectedAccessSucceeded()
        XCTAssertTrue(gate.protectedAccessSucceeded)
        gate.retry()
        XCTAssertTrue(gate.requestStatusSync())
        XCTAssertFalse(gate.requestStatusSync())
    }

    func testProtectedStatusSyncGateBoundsTransientRetriesAndAllowsLaterSuccess() {
        var gate = AlphaProtectedStatusSyncGate()
        gate.markDiscoveryReady()
        XCTAssertTrue(gate.requestStatusSync())
        XCTAssertEqual(gate.observeTransientFailure(), .retry)
        XCTAssertTrue(gate.requestStatusSync())
        XCTAssertEqual(gate.observeTransientFailure(), .retry)
        XCTAssertTrue(gate.requestStatusSync())
        XCTAssertEqual(gate.observeTransientFailure(), .unavailable)
        XCTAssertTrue(gate.unavailable)
        XCTAssertFalse(gate.requestStatusSync())

        gate.resetForExplicitRetry()
        XCTAssertTrue(gate.requestStatusSync())
        gate.markProtectedAccessSucceeded()
        XCTAssertTrue(gate.protectedAccessSucceeded)
        XCTAssertFalse(gate.unavailable)
        XCTAssertEqual(gate.observeTransientFailure(), .ignored)
    }

    func testDeviceInfoParsesTrimmedTextAndStableIdentifierBytes() throws {
        let message = BLEMessage(type: 1, sequence: 4, fields: [
            BLEField(tag: 1, wireType: .utf8, value: Data(" XMC-32E \n".utf8)),
            BLEField(tag: 2, wireType: .utf8, value: Data(" FW-1.2 \n".utf8)),
            BLEField(tag: 3, wireType: .utf8, value: Data(" OP/1.0 ".utf8)),
            BLEField(tag: 4, wireType: .u32, value: Data([1, 0, 0, 0])),
            BLEField(tag: 5, wireType: .bytes, value: Data([0x01, 0xab, 0xff]))
        ])
        let info = try XCTUnwrap(AlphaDeviceInfo(message: message))
        XCTAssertEqual(info.model, "XMC-32E")
        XCTAssertEqual(info.firmware, "FW-1.2")
        XCTAssertEqual(info.protocolVersion, "OP/1.0")
        XCTAssertEqual(info.stableIdentifier, "01abff")
        XCTAssertNil(info.xmcFirmware)
    }

    func testDeviceInfoParsesOptionalXMCFirmwareTag() throws {
        let message = BLEMessage(type: 1, flags: 0, sequence: 0, fields: [
            BLEField(tag: 1, wireType: .utf8, value: Data("OPSLaunch-ESP32".utf8)),
            BLEField(tag: 2, wireType: .utf8, value: Data("0.1.0".utf8)),
            BLEField(tag: 3, wireType: .utf8, value: Data("OP/1.0".utf8)),
            BLEField(tag: 4, wireType: .u32, value: Data([0x3f, 0, 0, 0])),
            BLEField(tag: 5, wireType: .bytes, value: Data([0x24, 0x6f, 0x28, 0x12, 0x34, 0x56])),
            BLEField(tag: 6, wireType: .utf8, value: Data("1.3.2".utf8))
        ])
        let encoded = try BLECodec.encodeValidated(message)
        let decoded = try BLECodec.decode(encoded)
        try BLECodec.validateSchema(decoded)
        let info = try XCTUnwrap(AlphaDeviceInfo(message: decoded))
        XCTAssertEqual(info.firmware, "0.1.0")
        XCTAssertEqual(info.protocolVersion, "OP/1.0")
        XCTAssertEqual(info.stableIdentifier, "246f28123456")
        XCTAssertEqual(info.xmcFirmware, "1.3.2")
    }

    func testDeviceInfoRejectsInvalidOptionalXMCFirmwareTag() throws {
        let baseFields = [
            BLEField(tag: 1, wireType: .utf8, value: Data("OPSLaunch-ESP32".utf8)),
			BLEField(tag: 2, wireType: .utf8, value: Data("OPSLaunch-Debug".utf8)),
            BLEField(tag: 3, wireType: .utf8, value: Data("OP/1.0".utf8)),
            BLEField(tag: 4, wireType: .u32, value: Data([0x3f, 0, 0, 0])),
            BLEField(tag: 5, wireType: .bytes, value: Data("local-alpha".utf8))
        ]
        let invalidTags = [
            BLEField(tag: 6, wireType: .u32, value: Data([1, 0, 0, 0])),
            BLEField(tag: 6, wireType: .utf8, value: Data()),
            BLEField(tag: 6, wireType: .utf8, value: Data(repeating: 0x31, count: 33))
        ]
        for invalidTag in invalidTags {
            let message = BLEMessage(type: 1, sequence: 0,
                                     fields: baseFields + [invalidTag])
            XCTAssertThrowsError(try BLECodec.validateSchema(message))
            XCTAssertNil(AlphaDeviceInfo(message: message))
        }
    }

    func testXMCFirmwareReadGateRereadsOnceAfterReadyAndResolves() {
        var gate = AlphaXMCFirmwareReadGate()
        XCTAssertFalse(gate.observeDeviceInfo(hasXMCFirmware: false))
        XCTAssertTrue(gate.observeReady())
        XCTAssertFalse(gate.observeReady())
        XCTAssertTrue(gate.readPending)
        gate.markReadCompleted(hasXMCFirmware: true)
        XCTAssertTrue(gate.xmcFirmwareReported)
        XCTAssertFalse(gate.readPending)
        XCTAssertFalse(gate.observeReady())

        var readyFirst = AlphaXMCFirmwareReadGate()
        XCTAssertFalse(readyFirst.observeReady())
        XCTAssertTrue(readyFirst.observeDeviceInfo(hasXMCFirmware: false))
    }

    func testXMCFirmwareReadGateRereadsOnceAfterReceivingButNotFailed() {
        var receiving = AlphaXMCFirmwareReadGate()
        XCTAssertFalse(receiving.observeDeviceInfo(hasXMCFirmware: false))
        XCTAssertTrue(receiving.observeOperational(.receiving))
        XCTAssertFalse(receiving.observeOperational(.receiving))

        var failed = AlphaXMCFirmwareReadGate()
        XCTAssertFalse(failed.observeDeviceInfo(hasXMCFirmware: false))
        XCTAssertFalse(failed.observeOperational(.failed))
        XCTAssertFalse(failed.readPending)
    }

    func testXMCFirmwareReadGateRetriesAfterErrorAndResets() {
        var gate = AlphaXMCFirmwareReadGate()
        _ = gate.observeDeviceInfo(hasXMCFirmware: false)
        XCTAssertTrue(gate.observeReady())
        gate.markReadError()
        XCTAssertFalse(gate.readPending)
        XCTAssertFalse(gate.observeReady())
        XCTAssertTrue(gate.retry())
        XCTAssertFalse(gate.retry())
        gate.markReadCompleted(hasXMCFirmware: false)
        XCTAssertFalse(gate.xmcFirmwareReported)
        gate.reset()
        XCTAssertFalse(gate.readyObserved)
        XCTAssertFalse(gate.retry())
    }

    func testSchemaRejectsConfidenceOutsideNormalizedRange() throws {
        func metric(_ id: UInt16, confidence: Float) -> BLEField {
            var bytes = Data()
            BLECodec.appendLE(id, to: &bytes)
            // flags=3 means both the finite Double value and confidence are
            // present; this reaches the confidence range check specifically.
            bytes.append(contentsOf: [3, 1, 1, 0, 0, 0])
            var valueBits = Data()
            let value = Double(100).bitPattern
            BLECodec.appendLE(UInt32(value & 0xffff_ffff), to: &valueBits)
            BLECodec.appendLE(UInt32(value >> 32), to: &valueBits)
            bytes.append(valueBits)
            var confidenceBits = Data(); BLECodec.appendLE(confidence.bitPattern, to: &confidenceBits)
            bytes.append(confidenceBits)
            return BLEField(tag: 0x20, wireType: .bytes, value: bytes)
        }
        func fields(confidence: Float) -> [BLEField] {
            [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4)),
            metric(1, confidence: 0.5), metric(2, confidence: 0.5),
            metric(3, confidence: 0.5), metric(4, confidence: 0.5),
            metric(5, confidence: confidence)
            ]
        }
        XCTAssertNoThrow(try BLECodec.validateSchema(BLEMessage(type: 8, sequence: 8, fields: fields(confidence: 0.5))))
        for confidence in [Float(1.5), Float(-0.1)] {
            XCTAssertThrowsError(try BLECodec.validateSchema(BLEMessage(type: 8, sequence: 8, fields: fields(confidence: confidence)))) {
                XCTAssertEqual($0 as? BLECodecError, .range)
            }
        }
    }

    func testShotCoordinatorHandlesImmediateProcessingResultReadySequence() {
        var coordinator = ShotSessionCoordinator(selectedClubID: UUID())
        coordinator.apply(.ready)
        coordinator.apply(.processing, at: Date(timeIntervalSince1970: 10))
        coordinator.apply(.processing, at: Date(timeIntervalSince1970: 10.001))
        XCTAssertEqual(coordinator.resolveResult().source, .processingSnapshot)
        coordinator.apply(.ready)
        XCTAssertNil(coordinator.pending)
    }

    func testShotCoordinatorPreservesReadyObservedBeforeResult() {
        var coordinator = ShotSessionCoordinator(selectedClubID: UUID())
        coordinator.apply(.ready)
        coordinator.apply(.processing)
        coordinator.apply(.ready)
        _ = coordinator.resolveResult()
        XCTAssertEqual(coordinator.state, .ready)
    }

    func testShotCoordinatorRetiresPendingContextWhenTransportDisconnects() {
        var coordinator = ShotSessionCoordinator(selectedClubID: UUID())
        coordinator.apply(.ready)
        coordinator.apply(.processing)
        XCTAssertNotNil(coordinator.pending)
        coordinator.apply(.disconnected)
        XCTAssertNil(coordinator.pending)
    }

    func testLateResultAfterTimeoutKeepsAmbiguousRetiredClubContext() {
        let driver = UUID(); let iron = UUID()
        var coordinator = ShotSessionCoordinator(selectedClubID: driver, timeout: 2)
        coordinator.apply(.ready); coordinator.apply(.processing, at: Date(timeIntervalSince1970: 10))
        XCTAssertTrue(coordinator.pendingTimeout(at: Date(timeIntervalSince1970: 12)))
        coordinator.apply(.ready)
        XCTAssertTrue(coordinator.selectClub(iron))
        let result = coordinator.resolveResult(at: Date(timeIntervalSince1970: 13))
        XCTAssertEqual(result.clubID, driver)
        XCTAssertEqual(result.source, .ambiguousTimedOutSnapshot)

        var overlap = ShotSessionCoordinator(selectedClubID: driver, timeout: 2)
        overlap.apply(.ready); overlap.apply(.processing, at: Date(timeIntervalSince1970: 10))
        XCTAssertTrue(overlap.pendingTimeout(at: Date(timeIntervalSince1970: 12)))
        overlap.apply(.ready); XCTAssertTrue(overlap.selectClub(iron))
        overlap.apply(.processing, at: Date(timeIntervalSince1970: 14))
        let ambiguous = overlap.resolveResult(at: Date(timeIntervalSince1970: 15))
        XCTAssertNil(ambiguous.clubID)
        XCTAssertEqual(ambiguous.source, .ambiguousTimedOutSnapshot)

        var nextEpoch = ShotSessionCoordinator(selectedClubID: driver, timeout: 15)
        nextEpoch.apply(.ready); nextEpoch.apply(.processing, at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(nextEpoch.pendingTimeout(at: Date(timeIntervalSince1970: 15)))
        nextEpoch.apply(.ready); XCTAssertTrue(nextEpoch.selectClub(iron))
        nextEpoch.apply(.processing, at: Date(timeIntervalSince1970: 60))
        let current = nextEpoch.resolveResult(at: Date(timeIntervalSince1970: 61))
        XCTAssertEqual(current.clubID, iron)
        XCTAssertEqual(current.source, .processingSnapshot)
    }

    func testDiagnosticsLogStoreRotatesAndStoresOnlyRedactedProjection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let store = try DiagnosticsLogStore(url: url, maximumRecords: 2)
        try store.append(DiagnosticLogRecord(timestampUS: 1, direction: "rx", purpose: "status", byteCount: 10, redacted: false, summary: "Ready", payloadHex: "aabbcc"))
        try store.append(DiagnosticLogRecord(timestampUS: 2, direction: "tx", purpose: "maintenance", byteCount: 20, redacted: true, summary: "Credentials redacted"))
        try store.append(DiagnosticLogRecord(timestampUS: 3, direction: "rx", purpose: "shot", byteCount: 30, redacted: false, summary: "Shot accepted", payloadHex: "ddeeff"))
        XCTAssertEqual(store.records.map(\.timestampUS), [2, 3])
        XCTAssertTrue(store.records[0].redacted)
        XCTAssertEqual(store.records[1].payloadHex, "ddeeff")
        XCTAssertNil(DiagnosticLogRecord(timestampUS: 4, direction: "rx", purpose: "maintenance", byteCount: 4, redacted: true, summary: "redacted", payloadHex: "secret").payloadHex)
        XCTAssertFalse(String(data: try Data(contentsOf: url), encoding: .utf8)?.contains("password") ?? true)
    }

    func testDiagnosticsLogStoreBatchAppendPersistsAndRotates() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let store = try DiagnosticsLogStore(url: url, maximumRecords: 2)
        let records = (1...3).map { value in
            DiagnosticLogRecord(timestampUS: UInt64(value), direction: "rx", purpose: "status",
                                byteCount: value, redacted: false, summary: "status (value)")
        }
        try store.appendBatch(records)
        XCTAssertEqual(store.records.map(\.timestampUS), [2, 3])
        XCTAssertEqual(try DiagnosticsLogStore(url: url, maximumRecords: 2).records.map(\.timestampUS), [2, 3])
    }
    private struct Golden: Decodable {
        let name: String
        let type: UInt8
        let sequence: UInt64
        let hex: String
    }
    private struct GoldenFile: Decodable { let packets: [Golden] }

    private func canonicalGoldens() throws -> GoldenFile {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let data = try Data(contentsOf: root.appendingPathComponent("testdata/ble/v1-golden-packets.json"))
        return try JSONDecoder().decode(GoldenFile.self, from: data)
    }

    private func data(hex: String) throws -> Data {
        guard hex.count.isMultiple(of: 2) else { throw BLECodecError.length }
        var output = Data(capacity: hex.count / 2)
        for offset in stride(from: 0, to: hex.count, by: 2) {
            let start = hex.index(hex.startIndex, offsetBy: offset)
            let end = hex.index(start, offsetBy: 1)
            guard let byte = UInt8(hex[start...end], radix: 16) else {
                throw BLECodecError.type
            }
            output.append(byte)
        }
        return output
    }

    private func generatedMaintenanceCredentials() -> MaintenanceCredentials {
        let network = String(decoding: [0x6e, 0x6f, 0x6e, 0x73, 0x65, 0x6e, 0x73, 0x65], as: UTF8.self)
        let passphrase = String(repeating: Character("x"), count: 8)
        let url = ["https", "://", "example.invalid", "/ota.bin"].joined()
        return MaintenanceCredentials(ssid: network, passphrase: passphrase,
                                       httpsURL: url,
                                       expectedSHA256: String(repeating: "a", count: 64))
    }

    private func generatedMaintenanceRequest(sequence: UInt32) -> BLEMessage {
        let credentials = generatedMaintenanceCredentials()
        let hash = Data(repeating: 0xa5, count: 32)
        return BLEMessage(type: 10, sequence: sequence, fields: [
            BLEField(tag: 1, wireType: .utf8, value: Data(credentials.ssid.utf8)),
            BLEField(tag: 2, wireType: .utf8, value: Data(credentials.passphrase.utf8)),
            BLEField(tag: 3, wireType: .utf8, value: Data(credentials.httpsURL.utf8)),
            BLEField(tag: 4, wireType: .bytes, value: hash),
            BLEField(tag: 5, wireType: .utf8, value: Data("0.1".utf8))
        ])
    }

    private func maintenanceMessage(url: String, version: String) -> BLEMessage {
        let credentials = generatedMaintenanceCredentials()
        return BLEMessage(type: 10, sequence: 19, fields: [
            BLEField(tag: 1, wireType: .utf8, value: Data(credentials.ssid.utf8)),
            BLEField(tag: 2, wireType: .utf8, value: Data(credentials.passphrase.utf8)),
            BLEField(tag: 3, wireType: .utf8, value: Data(url.utf8)),
            BLEField(tag: 4, wireType: .bytes, value: Data(repeating: 0xa5, count: 32)),
            BLEField(tag: 5, wireType: .utf8, value: Data(version.utf8))
        ])
    }

    func testCGoldenPacketsRoundTripByteForByte() throws {
        let goldens = try canonicalGoldens().packets
        let status = BLEMessage(type: 2, sequence: 42, fields: [
            BLEField(tag: 2, wireType: .u32, value: Data([7, 0, 0, 0])),
            BLEField(tag: 3, wireType: .u64,
                     value: Data([0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11])),
            BLEField(tag: 1, wireType: .u8, value: Data([2])),
        ])
        let statusData = try BLECodec.encode(status)
        XCTAssertEqual(statusData, try data(hex: goldens.first { $0.name == "status-ready" }!.hex))
        let decoded = try BLECodec.decode(statusData)
        XCTAssertEqual(decoded.fields.map(\.tag), [1, 2, 3])
        for packet in goldens.dropFirst() {
            let decoded = try BLECodec.decode(try data(hex: packet.hex))
            XCTAssertEqual(decoded.type, packet.type)
            XCTAssertEqual(UInt64(decoded.sequence), packet.sequence)
            XCTAssertEqual(try BLECodec.encode(decoded), try data(hex: packet.hex))
        }
    }

    func testCodecRejectsInvalidSchemaValuesAndCanonicalOrder() throws {
        XCTAssertThrowsError(try data(hex: "0g"))
        XCTAssertThrowsError(try BLECodec.encode(BLEMessage(major: 2, type: 2, sequence: 1, fields: [])))
        XCTAssertThrowsError(try BLECodec.encode(BLEMessage(type: 2, sequence: 1, fields: [
            BLEField(tag: 1, wireType: .u16, value: Data([1]))
        ])))
        XCTAssertThrowsError(try BLECodec.encode(BLEMessage(type: 2, sequence: 1, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([1])),
            BLEField(tag: 1, wireType: .u8, value: Data([2]))
        ])))
        let nan = Data([1, 0, 0, 0, 0, 0, 0xf8, 0x7f])
        XCTAssertThrowsError(try BLECodec.encode(BLEMessage(type: 2, sequence: 1, fields: [
            BLEField(tag: 1, wireType: .f64, value: nan)
        ])))
        let unsortedMetrics = BLEMessage(type: 2, sequence: 1, fields: [
            BLEField(tag: 0x20, wireType: .u32, value: Data([2, 0, 0, 0])),
            BLEField(tag: 0x20, wireType: .u32, value: Data([1, 0, 0, 0]))
        ])
        let canonical = try BLECodec.encode(unsortedMetrics)
        let decodedCanonical = try BLECodec.decode(canonical)
        XCTAssertEqual(decodedCanonical.fields.filter { $0.tag == 0x20 }.map {
            BLECodec.readLE16($0.value, 0)
        }, [1, 2])
    }

    func testDecoderRejectsHandConstructedNonCanonicalMetricOrder() {
        let envelope = Data([
            0x4f, 0x50, 0x01, 0x00, 0x08, 0x00,
            0x01, 0x00, 0x00, 0x00, 0x18, 0x00,
            0x20, 0x0d, 0x08, 0x00, 0x02, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00,
            0x20, 0x0d, 0x08, 0x00, 0x01, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00
        ])
        XCTAssertThrowsError(try BLECodec.decode(envelope)) { error in
            XCTAssertEqual(error as? BLECodecError, .order)
        }
    }

    func testFragmentsDuplicateOverlapTimeoutAndBoundary() throws {
        let first = try BLEFragmentReassembler.encode(flags: 1, transferID: 9,
                                                      totalLength: 6, offset: 0,
                                                      data: Data("abc".utf8))
        let second = try BLEFragmentReassembler.encode(flags: 2, transferID: 9,
                                                       totalLength: 6, offset: 3,
                                                       data: Data("def".utf8))
        var reassembler = BLEFragmentReassembler()
        XCTAssertEqual(try reassembler.feed(first, nowUS: 100), .incomplete)
        XCTAssertEqual(try reassembler.feed(first, nowUS: 101), .incomplete)
        XCTAssertEqual(try reassembler.feed(second, nowUS: 102), .complete(Data("abcdef".utf8)))
        var conflicting = BLEFragmentReassembler()
        _ = try conflicting.feed(first, nowUS: 100)
        var conflict = first; conflict[8] = Character("z").asciiValue!
        XCTAssertThrowsError(try conflicting.feed(conflict, nowUS: 101)) { error in
            XCTAssertEqual(error as? BLECodecError, .overlap)
        }
        var timedOut = BLEFragmentReassembler()
        _ = try timedOut.feed(first, nowUS: 100)
        XCTAssertThrowsError(try timedOut.feed(second, nowUS: 5_000_101)) { error in
            XCTAssertEqual(error as? BLECodecError, .timeout)
        }
        XCTAssertThrowsError(try BLEFragmentReassembler.encode(flags: 1, transferID: 1,
                                                               totalLength: 769, offset: 0,
                                                               data: Data()))
    }

    func testFragmentStartAfterExpiryRecoversInSameFeedCall() throws {
        let staleStart = try BLEFragmentReassembler.encode(
            flags: 1, transferID: 2, totalLength: 6, offset: 0,
            data: Data("abc".utf8))
        let freshStart = try BLEFragmentReassembler.encode(
            flags: 1, transferID: 3, totalLength: 6, offset: 0,
            data: Data("uvw".utf8))
        let freshContinuation = try BLEFragmentReassembler.encode(
            flags: 2, transferID: 3, totalLength: 6, offset: 3,
            data: Data("xyz".utf8))
        var reassembler = BLEFragmentReassembler()
        XCTAssertEqual(try reassembler.feed(staleStart, nowUS: 100), .incomplete)
        XCTAssertEqual(try reassembler.feed(freshStart, nowUS: 5_000_101), .incomplete)
        let transition = try XCTUnwrap(reassembler.lastExpiryTransition)
        XCTAssertEqual(transition.timestampUS, 5_000_101)
        XCTAssertEqual(transition.expiredTransferID, 2)
        XCTAssertEqual(transition.expiredTotalLength, 6)
        XCTAssertEqual(transition.expiredReceivedLength, 3)
        XCTAssertEqual(transition.newTransferID, 3)
        XCTAssertEqual(transition.reason, "expired_transfer_replaced")
        XCTAssertEqual(try reassembler.feed(freshContinuation, nowUS: 5_000_102),
                       .complete(Data("uvwxyz".utf8)))
    }

    func testFragmentClockRegressionReplacesStaleTransferAndCompletesNext() throws {
        let staleStart = try BLEFragmentReassembler.encode(
            flags: 1, transferID: 41, totalLength: 4, offset: 0,
            data: Data([1, 2]))
        let freshStart = try BLEFragmentReassembler.encode(
            flags: 1, transferID: 42, totalLength: 4, offset: 0,
            data: Data([3, 4]))
        let freshEnd = try BLEFragmentReassembler.encode(
            flags: 2, transferID: 42, totalLength: 4, offset: 2,
            data: Data([5, 6]))
        var reassembler = BLEFragmentReassembler()
        XCTAssertEqual(try reassembler.feed(staleStart, nowUS: 10_000), .incomplete)
        XCTAssertEqual(try reassembler.feed(freshStart, nowUS: 9_000), .incomplete)
        XCTAssertEqual(reassembler.lastExpiryTransition?.reason,
                       "clock_regression_transfer_replaced")
        XCTAssertEqual(try reassembler.feed(freshEnd, nowUS: 9_100),
                       .complete(Data([3, 4, 5, 6])))
    }

    func testFragmentTransitionDiagnosticSeparatesCalendarAndMonotonicClocks() throws {
        let frame = try BLEFragmentReassembler.encode(
            flags: 1, transferID: 51, totalLength: 4, offset: 0,
            data: Data([1, 2]))
        var reassembler = BLEFragmentReassembler()
        _ = try reassembler.feed(frame, nowUS: 4_000)
        _ = try reassembler.feed(frame, nowUS: 9_000_001)
        let transition = try XCTUnwrap(reassembler.lastExpiryTransition)
        let calendarReceiptUS: UInt64 = 1_792_525_840_123_456
        let record = DiagnosticBLEFragmentTransitionRecord(
            transition, receiptTimestampUS: calendarReceiptUS)
        XCTAssertEqual(record.timestampUS, calendarReceiptUS)
        XCTAssertEqual(record.monotonicTimestampUS, transition.timestampUS)
        XCTAssertNotEqual(record.timestampUS, record.monotonicTimestampUS)
    }

    func testConnectionHandshakePolicyBoundsPhasesAndRejectsStaleCallbacks() {
        var policy = BLEConnectionHandshakePolicy()
        XCTAssertTrue(policy.begin(generation: 7, nowUS: 100))
        let deadline = BLEConnectionHandshakePolicy.phaseBudgetUS + 100
        XCTAssertTrue(policy.advance(generation: 7, to: .discovering, nowUS: 200))
        XCTAssertEqual(policy.deadlineUS, 200 + BLEConnectionHandshakePolicy.phaseBudgetUS)
        XCTAssertFalse(policy.advance(generation: 7, to: .discovering, nowUS: deadline))
        XCTAssertNil(policy.expire(nowUS: deadline, generation: 6))
        XCTAssertEqual(policy.expire(nowUS: 200 + BLEConnectionHandshakePolicy.phaseBudgetUS,
                                     generation: 7), .deadlineExpired)
        XCTAssertTrue(policy.retryAvailable)
        XCTAssertFalse(policy.advance(generation: 7, to: .subscribing, nowUS: 300))
    }

    func testConnectionHandshakePolicySuccessCancelsDeadlineAndTerminalFailureIsBounded() {
        var success = BLEConnectionHandshakePolicy()
        XCTAssertTrue(success.begin(generation: 1, nowUS: 0))
        XCTAssertTrue(success.advance(generation: 1, to: .discovering, nowUS: 1))
        XCTAssertTrue(success.advance(generation: 1, to: .subscribing, nowUS: 2))
        XCTAssertTrue(success.advance(generation: 1, to: .ready, nowUS: 3))
        XCTAssertNil(success.deadlineUS)
        XCTAssertNil(success.expire(nowUS: UInt64.max, generation: 1))

        var failed = BLEConnectionHandshakePolicy()
        XCTAssertTrue(failed.begin(generation: 2, nowUS: 10))
        XCTAssertTrue(failed.fail(generation: 2, reason: .missingService))
        XCTAssertEqual(failed.failure, .missingService)
        XCTAssertEqual(BLEConnectionHandshakePolicy.Failure.missingService.displayName,
                       "service missing")
        XCTAssertEqual(BLEConnectionHandshakePolicy.Failure.deadlineExpired.displayName,
                       "handshake timed out")
        XCTAssertFalse(failed.fail(generation: 2, reason: .discoveryFailed))
        XCTAssertFalse(failed.fail(generation: 1, reason: .discoveryFailed))
    }

    func testConnectionCancellationQueuesRetryUntilOldTerminalCallbackExactlyOnce() {
        let peripheralID = UUID(uuidString: "B4E6F9A1-0DF2-4FC5-8D34-CE4D2B999001")!
        var policy = BLEConnectionCancellationPolicy()
        policy.begin(peripheralID: peripheralID, awaitingTerminalCallback: true)
        XCTAssertTrue(policy.isAwaitingTerminalCallback)
        XCTAssertEqual(policy.requestRetry(peripheralID: peripheralID),
                       .waitingForTerminalCallback)
        XCTAssertEqual(policy.requestRetry(peripheralID: peripheralID),
                       .waitingForTerminalCallback)
        XCTAssertEqual(policy.consumeTerminalCallback(peripheralID: peripheralID),
                       .startRetry)
        XCTAssertEqual(policy.consumeTerminalCallback(peripheralID: peripheralID),
                       .ignored)
        XCTAssertFalse(policy.hasPendingRetry)
    }

    func testConnectionCancellationAlreadyDisconnectedStartsWithoutAwaitingCallback() {
        let peripheralID = UUID(uuidString: "B4E6F9A1-0DF2-4FC5-8D34-CE4D2B999002")!
        var policy = BLEConnectionCancellationPolicy()
        policy.begin(peripheralID: peripheralID, awaitingTerminalCallback: false)
        XCTAssertFalse(policy.isAwaitingTerminalCallback)
        XCTAssertEqual(policy.requestRetry(peripheralID: peripheralID), .startNow)
        XCTAssertEqual(policy.consumeTerminalCallback(peripheralID: peripheralID), .ignored)
        policy.clear()
        XCTAssertEqual(policy.requestRetry(peripheralID: peripheralID), .ignored)
    }

    func testMockReconnectResubscribeAndLatest() throws {
        var transport = MockBLETransport()
        transport.scan(); transport.discover(name: "OPSLaunch", rssi: -42)
        transport.connect(); transport.subscribe(characteristic: 1)
        let packet = Data([0x4f, 0x50, 1, 0, 2, 0, 1, 0, 0, 0, 0, 0])
        transport.receive(packet)
        XCTAssertTrue(transport.connected); XCTAssertEqual(transport.latest, packet)
        transport.disconnect(); XCTAssertFalse(transport.connected)
        transport.connect(); transport.subscribe(characteristic: 1)
        XCTAssertEqual(transport.subscribed, Set([UInt8(1)]))
    }

    func testAckRolloverAndCapacity() {
        var correlator = AckCorrelator<String>(capacity: 2, initialSequence: UInt32.max)
        XCTAssertEqual(correlator.reserve("max"), UInt32.max)
        XCTAssertEqual(correlator.reserve("zero"), 0)
        XCTAssertNil(correlator.reserve("full"))
        XCTAssertEqual(correlator.resolve(sequence: UInt32.max), "max")
        XCTAssertEqual(correlator.count, 1)
    }

    func testRadarConfigurationDefaultsMatchFirmwareProfileAndSupportedBounds() throws {
        XCTAssertEqual(ConfigEditor.Values.default,
                       ConfigEditor.Values(thresholdTenthsMPH: 500, magnitude: 100,
                                            powerReduction: 0))
        XCTAssertEqual(ConfigEditor.minimumThresholdTenthsMPH, 10)
        XCTAssertEqual(ConfigEditor.maximumThresholdTenthsMPH, 2000)
        XCTAssertEqual(ConfigEditor.minimumMagnitude, 1)
        XCTAssertEqual(ConfigEditor.maximumMagnitude, 2000)
        var editor = ConfigEditor(revision: 1, values: .default)
        try editor.stage(expectedRevision: 1,
                         values: .init(thresholdTenthsMPH: ConfigEditor.minimumThresholdTenthsMPH,
                                       magnitude: ConfigEditor.minimumMagnitude,
                                       powerReduction: 0))
        XCTAssertEqual(editor.pending?.values.thresholdTenthsMPH, 10)
        XCTAssertEqual(editor.pending?.values.magnitude, 1)
    }

    func testRadarPowerPresentationMatchesOmniPreSenseTableAndRoundTrips() {
        let expected: [(UInt8, Double, String)] = [
            (7, -9.0, "P7 · -9 dB"),
            (6, -6.0, "P6 · -6 dB"),
            (5, -4.0, "P5 · -4 dB"),
            (4, -2.5, "P4 · -2.5 dB"),
            (3, -1.4, "P3 · -1.4 dB"),
            (2, -0.8, "P2 · -0.8 dB"),
            (1, -0.4, "P1 · -0.4 dB"),
            (0, 0.0, "P0 · 0 dB")
        ]

        XCTAssertEqual(RadarConfigurationPresentation.powerOptions.count, expected.count)
        for (index, (rawPower, relativePowerDB, label)) in expected.enumerated() {
            let option = RadarConfigurationPresentation.powerOption(forSliderIndex: UInt8(index))
            XCTAssertEqual(option.powerReduction, rawPower)
            XCTAssertEqual(option.relativePowerDB, relativePowerDB)
            XCTAssertEqual(option.command, "P\(rawPower)")
            XCTAssertEqual(option.label, label)
            XCTAssertEqual(RadarConfigurationPresentation.powerLabel(forSliderIndex: Double(index)), label)
            XCTAssertEqual(RadarConfigurationPresentation.sliderIndex(forPowerReduction: rawPower), UInt8(index))
            XCTAssertEqual(RadarConfigurationPresentation.powerReduction(forSliderIndex: Double(index)), rawPower)
        }
    }

    func testRadarPowerPresentationIsMonotonicAndUsesP0ReferenceDefault() {
        let relativePower = RadarConfigurationPresentation.powerOptions.map(\.relativePowerDB)
        XCTAssertEqual(relativePower, relativePower.sorted())
        XCTAssertEqual(RadarConfigurationPresentation.defaultPowerSliderIndex, 7)
        XCTAssertEqual(RadarConfigurationPresentation
            .sliderIndex(forPowerReduction: ConfigEditor.Values.default.powerReduction), 7)
        XCTAssertEqual(RadarConfigurationPresentation.powerReduction(forSliderIndex: 0), 7)
    }

    func testRadarConfigurationPresentationStagesInversePowerForNonEndpointEdit() throws {
        let proposal = RadarConfigurationPresentation.values(
            triggerSpeedMPH: 75,
            triggerSensitivity: 200,
            powerSliderIndex: 3)
        XCTAssertEqual(proposal.thresholdTenthsMPH, 750)
        XCTAssertEqual(proposal.magnitude, 200)
        XCTAssertEqual(proposal.powerReduction, 4)

        var editor = ConfigEditor(revision: 1, values: .default)
        try editor.stage(expectedRevision: 1, values: proposal)
        XCTAssertEqual(editor.pending?.values, proposal)
    }

    func testRadarConfigurationPresentationPreservesReadbackAboveSliderBounds() {
        XCTAssertEqual(RadarConfigurationPresentation.maximumTriggerSpeedMPH, 150)
        XCTAssertEqual(RadarConfigurationPresentation.maximumTriggerSensitivity, 500)

        let readback = RadarConfigurationPresentation.values(
            triggerSpeedMPH: 200,
            triggerSensitivity: 2000,
            powerSliderIndex: 2)
        XCTAssertEqual(readback.thresholdTenthsMPH, 2000)
        XCTAssertEqual(readback.magnitude, 2000)
        XCTAssertEqual(readback.powerReduction, 5)

        let reopened = RadarConfigurationPresentation.values(
            triggerSpeedMPH: Double(readback.thresholdTenthsMPH) / 10,
            triggerSensitivity: Double(readback.magnitude),
            powerSliderIndex: Double(RadarConfigurationPresentation
                .sliderIndex(forPowerReduction: readback.powerReduction)))
        XCTAssertEqual(reopened, readback)
    }

    func testRadarConfigurationPresentationUpperBoundsStageAndConfirm() throws {
        let proposal = RadarConfigurationPresentation.values(
            triggerSpeedMPH: RadarConfigurationPresentation.maximumTriggerSpeedMPH,
            triggerSensitivity: RadarConfigurationPresentation.maximumTriggerSensitivity,
            powerSliderIndex: 7)
        XCTAssertEqual(proposal.thresholdTenthsMPH, 1500)
        XCTAssertEqual(proposal.magnitude, 500)
        XCTAssertEqual(proposal.powerReduction, 0)

        var editor = ConfigEditor(revision: 11, values: .default)
        try editor.stage(expectedRevision: 11, values: proposal)
        try editor.applyConfirmedReadback(status: 0,
                                          baseRevision: 11,
                                          appliedRevision: 12,
                                          pendingRevision: 0,
                                          values: proposal)
        XCTAssertEqual(editor.appliedRevision, 12)
        XCTAssertNil(editor.pending)
        XCTAssertEqual(editor.applied, proposal)
    }

    func testConfigConflictAndSafeApply() throws {
        var editor = ConfigEditor(revision: 7, values: .init(thresholdTenthsMPH: 250,
                                                              magnitude: 40, powerReduction: 0))
        XCTAssertThrowsError(try editor.stage(expectedRevision: 6, values: editor.applied)) {
            XCTAssertEqual($0 as? ConfigEditor.Error, .staleRevision)
        }
        try editor.stage(expectedRevision: 7, values: .init(thresholdTenthsMPH: 300,
                                                             magnitude: 50, powerReduction: 1))
        try editor.apply(atSafeBoundary: false)
        XCTAssertEqual(editor.appliedRevision, 7); XCTAssertNotNil(editor.pending)
        try editor.apply(atSafeBoundary: true)
        XCTAssertEqual(editor.appliedRevision, 8); XCTAssertNil(editor.pending)
    }

    func testCurrentRevisionEightReadbackBecomesBaseForRevisionNineApply() throws {
        var editor = ConfigEditor(revision: 1,
                                  values: .init(thresholdTenthsMPH: 250,
                                                magnitude: 40, powerReduction: 0))
        let firmwareValues = ConfigEditor.Values(thresholdTenthsMPH: 250,
                                                 magnitude: 41, powerReduction: 0)
        try editor.applyReadback(status: 0, appliedRevision: 8, pendingRevision: 0,
                                 values: firmwareValues)
        XCTAssertEqual(editor.appliedRevision, 8)
        XCTAssertEqual(editor.applied, firmwareValues)

        let proposal = ConfigEditor.Values(thresholdTenthsMPH: 300,
                                           magnitude: 42, powerReduction: 1)
        try editor.stage(expectedRevision: 8, values: proposal)
        XCTAssertEqual(editor.pending?.revision, 9)
    }

    func testMetricsDistinguishEstimatedInvalidAndAbsent() {
        let metrics: [String: MetricValue] = [
            "ball": .init(value: 98.0, unit: "mph", source: "SZ", validity: .valid),
            "spin": .init(value: 1200, unit: "rpm", source: "IQ", validity: .estimated,
                           reason: "low_snr", confidence: 0.5),
            "carry": .absent(unit: "yards", reason: "no_accepted_model"),
            "impact": .init(value: nil, unit: "us", source: "SZ", validity: .invalid,
                            reason: "out_of_range"),
        ]
        XCTAssertNil(metrics["carry"]?.value)
        XCTAssertEqual(metrics["spin"]?.validity, .estimated)
        XCTAssertEqual(metrics["impact"]?.validity, .invalid)
    }

    func testSchemaValidationAndMetricSortBounds() throws {
        let status = BLEMessage(type: 2, sequence: 1, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([2])),
            BLEField(tag: 2, wireType: .u32, value: Data([1, 0, 0, 0])),
            BLEField(tag: 3, wireType: .u32, value: Data([0, 0, 0, 0])),
            BLEField(tag: 4, wireType: .u64, value: Data(repeating: 0, count: 8))
        ])
        try BLECodec.validateSchema(status)
        XCTAssertThrowsError(try BLECodec.validateSchema(
            BLEMessage(type: 2, sequence: 2,
                       fields: [BLEField(tag: 1, wireType: .u8, value: Data([2]))])))
        XCTAssertThrowsError(try BLECodec.encode(
            BLEMessage(type: 8, sequence: 3,
                       fields: [BLEField(tag: 0x20, wireType: .bytes, value: Data([1]))])))
    }

    func testValidatedEncodingEnforcesMaintenanceURLAndVersionBounds() throws {
        let exactMinimumURL = "https://a.co/"
        XCTAssertEqual(exactMinimumURL.utf8.count, 13)
        _ = try BLECodec.encodeValidated(maintenanceMessage(url: exactMinimumURL, version: "v"))
        _ = try BLECodec.encodeValidated(maintenanceMessage(
            url: String(repeating: "u", count: 256),
            version: String(repeating: "v", count: 32)))
        XCTAssertThrowsError(try BLECodec.encodeValidated(
            maintenanceMessage(url: String(repeating: "u", count: 12), version: "v")))
        XCTAssertThrowsError(try BLECodec.encodeValidated(
            maintenanceMessage(url: exactMinimumURL, version: "")))
        XCTAssertThrowsError(try BLECodec.encodeValidated(
            maintenanceMessage(url: exactMinimumURL, version: String(repeating: "v", count: 33))))
    }

    func testMismatchRedactionGuardAndOTAStates() throws {
        XCTAssertEqual(ProtocolCompatibility.check(major: 2, minor: 0),
                       .mismatch(expectedMajor: 1, actualMajor: 2))
        let credentials = generatedMaintenanceCredentials()
        XCTAssertTrue(credentials.validate())
        let json = try Redaction.diagnosticsJSON(state: .ready, protocolVersion: "1.0",
                                                  counters: ["rx": 2], maintenance: credentials)
        let rendered = String(decoding: json, as: UTF8.self)
        XCTAssertTrue(rendered.contains("<redacted>"))
        XCTAssertFalse(rendered.contains(credentials.ssid))
        XCTAssertFalse(rendered.contains(credentials.passphrase))
        XCTAssertFalse(rendered.contains(credentials.httpsURL))
        XCTAssertFalse(rendered.contains(credentials.expectedSHA256))
        XCTAssertFalse(CommandGate().canIssue(.arm, state: .ready, bonded: false))
        XCTAssertTrue(CommandGate().canIssue(.arm, state: .ready, bonded: true))
        XCTAssertTrue(CommandGate().canIssue(.reinitialize, state: .failed, bonded: true))
        XCTAssertFalse(CommandGate().canIssue(.rearm, state: .failed, bonded: true))
        XCTAssertFalse(CommandGate().canIssue(.getLatestShot, state: .failed, bonded: true))
        XCTAssertFalse(CommandGate().canIssue(.reinitialize, state: .failed, bonded: false))
        var ota = OTAStatus(); ota.request(credentials); ota.beginDownload()
        ota.verify(expectedSHA256: String(repeating: "a", count: 64),
                   actualSHA256: String(repeating: "b", count: 64))
        XCTAssertEqual(ota.state, .failed); XCTAssertEqual(ota.reason, "sha256_mismatch")
    }

    func testMaintenanceValidationRequiresParsedHTTPSHost() {
        let valid = generatedMaintenanceCredentials()
        XCTAssertTrue(valid.validate())
        XCTAssertFalse(MaintenanceCredentials(
            ssid: valid.ssid, passphrase: valid.passphrase,
            httpsURL: ["https", "://"].joined(), expectedSHA256: valid.expectedSHA256).validate())
        XCTAssertFalse(MaintenanceCredentials(
            ssid: valid.ssid, passphrase: valid.passphrase,
            httpsURL: ["http", "://", "example.invalid"].joined(),
            expectedSHA256: valid.expectedSHA256).validate())
        let twelveBytes = "https://a.co"
        XCTAssertEqual(twelveBytes.utf8.count, 12)
        XCTAssertFalse(MaintenanceCredentials(
            ssid: valid.ssid, passphrase: valid.passphrase,
            httpsURL: twelveBytes, expectedSHA256: valid.expectedSHA256).validate())
        let twoHundredFiftySevenBytes = "https://a.co/" + String(repeating: "u", count: 244)
        XCTAssertEqual(twoHundredFiftySevenBytes.utf8.count, 257)
        XCTAssertFalse(MaintenanceCredentials(
            ssid: valid.ssid, passphrase: valid.passphrase,
            httpsURL: twoHundredFiftySevenBytes,
            expectedSHA256: valid.expectedSHA256).validate())
        XCTAssertTrue(MaintenanceCredentials.isValidVersion("v"))
        XCTAssertTrue(MaintenanceCredentials.isValidVersion(String(repeating: "v", count: 32)))
        XCTAssertFalse(MaintenanceCredentials.isValidVersion(""))
        XCTAssertFalse(MaintenanceCredentials.isValidVersion(String(repeating: "v", count: 33)))
    }

    func testTypedOperationsReserveRealSequencesWithoutSecretRetention() throws {
        var correlator = AckCorrelator<PendingOperation>(initialSequence: 41)
        let maintenanceSequence = try XCTUnwrap(correlator.reserve(.maintenanceSet))
        XCTAssertEqual(correlator.resolve(sequence: maintenanceSequence), .maintenanceSet)
        let proposal = ConfigEditor.Values(thresholdTenthsMPH: 300, magnitude: 50,
                                           powerReduction: 1)
        let configSequence = try XCTUnwrap(correlator.reserve(
            .configSet(proposal: proposal, expectedRevision: 7)))
        XCTAssertEqual(correlator.resolve(sequence: configSequence),
                       .configSet(proposal: proposal, expectedRevision: 7))
        let credentials = generatedMaintenanceCredentials()
        let json = try Redaction.diagnosticsJSON(state: .ready, protocolVersion: "OP/1.0",
                                                 counters: ["rx": 1], maintenance: credentials)
        let text = String(decoding: json, as: UTF8.self)
        XCTAssertFalse(text.contains(credentials.ssid))
        XCTAssertFalse(text.contains(credentials.passphrase))
    }

    func testAckRetirementPreservesSequenceContinuityAndWraps() throws {
        var correlator = AckCorrelator<String>(initialSequence: 41)
        XCTAssertEqual(correlator.reserve("retired"), 41)
        correlator.retireAll()
        XCTAssertEqual(correlator.count, 0)
        XCTAssertNil(correlator.resolve(sequence: 41))
        XCTAssertEqual(correlator.reserve("successor"), 42)

        var rollover = AckCorrelator<String>(initialSequence: UInt32.max)
        XCTAssertEqual(rollover.reserve("max"), UInt32.max)
        rollover.retireAll()
        XCTAssertNil(rollover.resolve(sequence: UInt32.max))
        XCTAssertEqual(rollover.reserve("wrapped"), 0)
    }

    func testLiveSessionGateRejectsStaleIdentityAndOrderedPhaseViolations() {
        let firstID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let otherID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        var gate = AlphaLiveSessionGate()
        let firstGeneration = gate.begin(peripheralID: firstID)
        XCTAssertNotEqual(firstGeneration, 0)
        XCTAssertTrue(gate.accepts(peripheralID: firstID, phase: .connecting))
        XCTAssertFalse(gate.accepts(peripheralID: otherID, phase: .connecting))
        XCTAssertFalse(gate.accepts(peripheralID: firstID, phase: .active))
        XCTAssertFalse(gate.advance(peripheralID: firstID, to: .active))
        XCTAssertTrue(gate.advance(peripheralID: firstID, to: .discovering))
        XCTAssertTrue(gate.advance(peripheralID: firstID, to: .subscribing))
        XCTAssertTrue(gate.advance(peripheralID: firstID, to: .active))
        XCTAssertFalse(gate.advance(peripheralID: otherID, to: .idle))
        XCTAssertTrue(gate.invalidate(peripheralID: firstID))
        for phase in AlphaLiveSessionGate.Phase.allCases {
            XCTAssertFalse(gate.accepts(peripheralID: firstID, phase: phase))
        }
        XCTAssertFalse(gate.advance(peripheralID: firstID, to: .discovering))
        let restartedGeneration = gate.begin(peripheralID: firstID)
        XCTAssertNotEqual(restartedGeneration, firstGeneration)
        XCTAssertTrue(gate.accepts(peripheralID: firstID, phase: .connecting))

        var rollover = AlphaLiveSessionGate(initialGeneration: UInt32.max)
        XCTAssertEqual(rollover.begin(peripheralID: otherID), 1)
    }

    func testConfigProposalDoesNotChangeAppliedUntilConfirmedReadback() throws {
        var editor = ConfigEditor(revision: 4,
                                   values: .init(thresholdTenthsMPH: 250,
                                                 magnitude: 40, powerReduction: 0))
        let proposal = ConfigEditor.Values(thresholdTenthsMPH: 300, magnitude: 55,
                                           powerReduction: 2)
        try editor.stage(expectedRevision: 4, values: proposal)
        XCTAssertEqual(editor.appliedRevision, 4)
        XCTAssertEqual(editor.applied.magnitude, 40)
        XCTAssertNotNil(editor.pending)
        XCTAssertThrowsError(try editor.applyReadback(status: 3, appliedRevision: 4,
                                                       pendingRevision: 5, values: proposal))
        XCTAssertEqual(editor.appliedRevision, 4)
        XCTAssertEqual(editor.applied.magnitude, 40)
        try editor.applyReadback(status: 0, appliedRevision: 5, pendingRevision: 0,
                                 values: proposal)
        XCTAssertEqual(editor.appliedRevision, 5)
        XCTAssertEqual(editor.applied, proposal)
        XCTAssertNil(editor.pending)
    }

    func testConfigEditorDiscardPendingPreservesAppliedValues() throws {
        var editor = ConfigEditor(revision: 4,
                                  values: .init(thresholdTenthsMPH: 250,
                                                magnitude: 40, powerReduction: 0))
        let original = editor.applied
        try editor.stage(expectedRevision: 4,
                         values: .init(thresholdTenthsMPH: 300, magnitude: 55, powerReduction: 2))
        XCTAssertNotNil(editor.pending)
        editor.discardPending()
        XCTAssertEqual(editor.appliedRevision, 4)
        XCTAssertEqual(editor.applied, original)
        XCTAssertNil(editor.pending)
    }

    func testSuccessfulButStaleConfigReadbackLeavesStateUntouched() throws {
        var editor = ConfigEditor(revision: 4,
                                   values: .init(thresholdTenthsMPH: 250,
                                                 magnitude: 40, powerReduction: 0))
        let proposal = ConfigEditor.Values(thresholdTenthsMPH: 300, magnitude: 55,
                                           powerReduction: 2)
        try editor.stage(expectedRevision: 4, values: proposal)
        XCTAssertThrowsError(try editor.applyConfirmedReadback(
            status: 0, baseRevision: 4, appliedRevision: 9, pendingRevision: 0,
            values: proposal)) { error in
            XCTAssertEqual(error as? ConfigEditor.Error, .staleRevision)
        }
        XCTAssertEqual(editor.appliedRevision, 4)
        XCTAssertEqual(editor.applied.magnitude, 40)
        XCTAssertEqual(editor.pending?.revision, 5)
    }

    func testSubscriptionDoesNotBecomeReadyWithoutFirmwareStatus() {
        var reducer = FirmwareStatusReducer()
        reducer.connected(); reducer.subscriptionCompleted()
        XCTAssertEqual(reducer.state, .connecting)
        reducer.apply(status: 0)
        XCTAssertEqual(reducer.state, .ready)
        reducer.apply(status: 3)
        XCTAssertEqual(reducer.state, .failed)
    }

    func testPrebootFirmwareStatusRemainsConnectingAndCannotArm() {
        XCTAssertEqual(FirmwareStatusReducer.firmwareState(status: 4), .connecting)
        XCTAssertFalse(CommandGate().canIssue(.arm, state: .connecting, bonded: true))
        XCTAssertFalse(CommandGate().canIssue(.rearm, state: .connecting, bonded: true))
        XCTAssertEqual(FirmwareStatusReducer.firmwareState(status: 0), .ready)
        XCTAssertTrue(CommandGate().canIssue(.arm, state: .ready, bonded: true))
    }

    func testOTAStatusPreservesTypedSelectFailureAndValidatedState() {
        var status = OTAStatus()
        status.applyFirmwareStatus(state: 6, reason: 14)
        XCTAssertEqual(status.state, .failed)
        XCTAssertEqual(status.reason, "select_failure")
        status.applyFirmwareStatus(state: 5, reason: 13)
        XCTAssertEqual(status.state, .ready)
        XCTAssertEqual(status.reason, "success")
    }

    func testMetricRecordsRequireFiveCanonicalIdsAndExactFlags() throws {
        var fields: [BLEField] = [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4))
        ]
        for id in 1...5 {
            let reason: UInt8 = id == 5 ? 22 : 0
            fields.append(BLEField(tag: 0x20, wireType: .bytes,
                                   value: Data([UInt8(id), 0, 0, 1, 1, 0, 0, reason])))
        }
        let message = BLEMessage(type: 8, sequence: 4, fields: fields)
        try BLECodec.validateSchema(try BLECodec.decode(try BLECodec.encode(message)))
        var malformed = fields
        malformed[2] = BLEField(tag: 0x20, wireType: .bytes,
                                value: Data([1, 0, 2, 1, 1, 0, 0, 0]))
        XCTAssertThrowsError(try BLECodec.validateSchema(
            try BLECodec.decode(try BLECodec.encode(BLEMessage(type: 8, sequence: 4,
                                                               fields: malformed)))))
    }

    func testShotProcessingTimingIsOptionalVersionedAndUnknownDataIsAbsent() throws {
        func metric(_ id: UInt8) -> BLEField {
            BLEField(tag: 0x20, wireType: .bytes,
                     value: Data([id, 0, 0, 1, 1, 0, 0, 0]))
        }
        var timingBytes = Data(repeating: 0, count: ShotProcessingTiming.wireSize)
        timingBytes[0] = ShotProcessingTiming.version
        timingBytes[1] = 1 << 0 | 1 << 3 | 1 << 6
        timingBytes[4] = 9
        timingBytes[8] = 0x2a
        timingBytes[20] = 0x3b
        timingBytes[32] = 0x4c
        let fields = [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4)),
            metric(1), metric(2), metric(3), metric(4), metric(5),
            BLEField(tag: 0x22, wireType: .bytes, value: timingBytes)
        ]
        let encoded = try BLECodec.encode(BLEMessage(type: 8, sequence: 9, fields: fields))
        let decoded = try BLECodec.decode(encoded)
        XCTAssertNoThrow(try BLECodec.validateSchema(decoded))
        let parsed = try XCTUnwrap(ShotProcessingTiming.decode(
            decoded.field(tag: 0x22), expectedSequence: 9))
        XCTAssertEqual(parsed.captureSequence, 9)
        XCTAssertEqual(parsed.iqCoefficientsUS, 42)
        XCTAssertEqual(parsed.iqTotalUS, 59)
        XCTAssertEqual(parsed.overallUS, 76)
        XCTAssertNil(parsed.iqFFTUS)
        XCTAssertEqual(parsed.schemaVersion, ShotProcessingTiming.version)
        let json = try JSONEncoder().encode(parsed)
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains("schema_version"))
        XCTAssertEqual(try JSONDecoder().decode(ShotProcessingTiming.self, from: json), parsed)

        let legacyJSON = Data("{\"capture_sequence\":9,\"valid_mask\":9,\"iq_coefficients_us\":42,\"iq_total_us\":59,\"overall_us\":76}".utf8)
        XCTAssertEqual(try JSONDecoder().decode(ShotProcessingTiming.self, from: legacyJSON).schemaVersion,
                       ShotProcessingTiming.version)

        var futureBytes = timingBytes
        futureBytes[0] = 99
        let future = BLEMessage(type: 8, sequence: 9,
                                fields: Array(fields.dropLast()) + [
                                    BLEField(tag: 0x22, wireType: .bytes, value: futureBytes)
                                ])
        XCTAssertNoThrow(try BLECodec.validateSchema(future))
        XCTAssertNil(ShotProcessingTiming.decode(future.field(tag: 0x22),
                                                  expectedSequence: 9))
    }

    func testSharedInvalidRequiredTagFixtureMatchesC() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let hex = try String(contentsOf: root.appendingPathComponent(
            "testdata/ble/v1-invalid-required-tag.hex"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertThrowsError(try BLECodec.decode(try data(hex: hex))) { error in
            XCTAssertEqual(error as? BLECodecError, .requiredTag)
        }
    }

    func testWriteSchedulerEmitsOneFrameAdvancesFIFOAndCompletes() throws {
        var scheduler = BLEWriteScheduler()
        let first = try XCTUnwrap(scheduler.enqueue(
            message: Data(repeating: 0x31, count: 30), channel: 2,
            transferID: 7, requestSequence: 100))
        XCTAssertEqual(first.offset, 0)
        XCTAssertEqual(first.data.count, BLEFragmentReassembler.headerSize + 12)
        XCTAssertTrue(first.isStart)
        XCTAssertFalse(first.isEnd)

        let queued = try scheduler.enqueue(
            message: Data(repeating: 0x42, count: 12), channel: 4,
            transferID: 8, requestSequence: 101)
        XCTAssertNil(queued)

        guard case .frame(let second) = scheduler.acknowledgeSuccess(channel: 2) else {
            return XCTFail("successful callback must emit the next frame")
        }
        XCTAssertEqual(second.offset, 12)
        XCTAssertEqual(second.requestSequence, 100)
        guard case .frame(let final) = scheduler.acknowledgeSuccess(channel: 2) else {
            return XCTFail("successful callback must emit the final frame")
        }
        XCTAssertEqual(final.offset, 24)
        XCTAssertTrue(final.isEnd)

        guard case .frame(let nextTransfer) = scheduler.acknowledgeSuccess(channel: 2) else {
            return XCTFail("completed FIFO transfer must emit the queued channel")
        }
        XCTAssertEqual(nextTransfer.channel, 4)
        XCTAssertEqual(nextTransfer.requestSequence, 101)
        guard case .completed(let sequence, let channel) = scheduler.acknowledgeSuccess(channel: 4) else {
            return XCTFail("final queued frame must complete")
        }
        XCTAssertEqual(sequence, 101)
        XCTAssertEqual(channel, 4)
    }

    func testWriteSchedulerRejectsOversizeAndBoundsQueuedTransfers() throws {
        var scheduler = BLEWriteScheduler()
        for index in 0..<8 {
            _ = try scheduler.enqueue(message: Data([UInt8(index)]), channel: UInt8(index),
                                       transferID: UInt16(index), requestSequence: UInt32(index))
        }
        XCTAssertThrowsError(try scheduler.enqueue(message: Data([0xff]), channel: 9,
                                                    transferID: 9, requestSequence: 9))
        XCTAssertThrowsError(try scheduler.enqueue(
            message: Data(repeating: 0, count: BLECodec.maxMessage + 1), channel: 1,
            transferID: 10, requestSequence: 10))
    }

    func testWriteSchedulerFailureAbortsWithoutNextFrameAndRetainsCorrelation() throws {
        var scheduler = BLEWriteScheduler()
        _ = try scheduler.enqueue(message: Data(repeating: 0x51, count: 30), channel: 5,
                                   transferID: 11, requestSequence: 222,
                                   redacted: true)
        guard case .failed(let failure) = scheduler.acknowledgeFailure(channel: 5) else {
            return XCTFail("failed callback must return failed request correlation")
        }
        XCTAssertEqual(failure.channel, 5)
        XCTAssertEqual(failure.requestSequence, 222)
        XCTAssertNil(scheduler.currentFrame)
        XCTAssertEqual(scheduler.acknowledgeSuccess(channel: 5), .ignored)
    }

    func testReconnectPolicyUsesCappedExponentialSequenceAndReset() {
        var policy = AlphaReconnectPolicy()
        XCTAssertEqual((0..<5).map { _ in policy.nextDelay() }, [1, 2, 4, 8, 8])
        policy.reset()
        XCTAssertEqual(policy.nextDelay(), 1)
    }

    func testDiscoveryHealthRequiresAllCharacteristicsAndRequiredNotifications() {
        var health = BLEDiscoveryHealth()
        for channel in 0..<6 { health.markDiscovered(UInt8(channel)) }
        XCTAssertTrue(health.hasAllCharacteristics)
        XCTAssertFalse(health.isReady)
        for channel in BLEDiscoveryHealth.requiredNotificationChannels {
            health.markSubscribed(channel)
        }
        XCTAssertTrue(health.hasRequiredNotifications)
        XCTAssertTrue(health.isReady)
        health.reset()
        XCTAssertFalse(health.hasAllCharacteristics)
    }

    func testProtectedAccessPolicyTableMatchesTransportAndHealth() {
        var ready = BLEDiscoveryHealth()
        for channel in 0..<6 { ready.markDiscovered(UInt8(channel)) }
        for channel in BLEDiscoveryHealth.requiredNotificationChannels {
            ready.markSubscribed(channel)
        }
        let incomplete = BLEDiscoveryHealth()
        let cases: [(AlphaTransport, Bool, BLEDiscoveryHealth, Bool)] = [
            (.simulated, false, incomplete, true),
            (.simulated, true, incomplete, true),
            (.live, false, incomplete, false),
            (.live, true, incomplete, false),
            (.live, false, ready, false),
            (.live, true, ready, true)
        ]
        let policy = AlphaProtectedAccessPolicy()
        for (transport, bonded, health, expected) in cases {
            XCTAssertEqual(policy.allows(transport: transport, bonded: bonded,
                                        discoveryHealth: health), expected)
        }
    }

    func testAutomaticConfigRefreshGateWaitsForEitherCallbackOrdering() {
        var discoveryFirst = AlphaAutomaticConfigRefreshGate()
        discoveryFirst.markDiscoveryReady()
        XCTAssertFalse(discoveryFirst.beginRequestIfEligible())
        discoveryFirst.markBondEstablished()
        XCTAssertTrue(discoveryFirst.beginRequestIfEligible())

        var bondFirst = AlphaAutomaticConfigRefreshGate()
        bondFirst.markBondEstablished()
        XCTAssertFalse(bondFirst.beginRequestIfEligible())
        bondFirst.markDiscoveryReady()
        XCTAssertTrue(bondFirst.beginRequestIfEligible())
    }

    func testAutomaticConfigRefreshGateReopensAfterUnqueuedOrFailedRequest() {
        var gate = AlphaAutomaticConfigRefreshGate()
        gate.markDiscoveryReady()
        gate.markBondEstablished()

        // A full correlator or a failed write must leave the current session
        // recoverable without creating a second request while one is active.
        XCTAssertTrue(gate.beginRequestIfEligible())
        XCTAssertFalse(gate.beginRequestIfEligible())
        gate.markRequestFailed()
        XCTAssertTrue(gate.beginRequestIfEligible())

        gate.markRequestConfirmed()
        XCTAssertFalse(gate.beginRequestIfEligible())
        XCTAssertFalse(gate.requestInFlight)
        XCTAssertTrue(gate.confirmed)
    }

    func testAutomaticConfigRefreshGateResetsForReconnect() {
        var gate = AlphaAutomaticConfigRefreshGate()
        gate.markDiscoveryReady()
        gate.markBondEstablished()
        XCTAssertTrue(gate.beginRequestIfEligible())
        gate.markRequestConfirmed()

        gate.reset()
        XCTAssertFalse(gate.confirmed)
        XCTAssertFalse(gate.requestInFlight)
        XCTAssertFalse(gate.beginRequestIfEligible())
        gate.markBondEstablished()
        gate.markDiscoveryReady()
        XCTAssertTrue(gate.beginRequestIfEligible())
    }

    func testAutomaticConfigRefreshGateLeavesSimulatedProtectedAccessUnchanged() {
        XCTAssertTrue(AlphaProtectedAccessPolicy().allows(
            transport: .simulated, bonded: false, discoveryHealth: BLEDiscoveryHealth()))
    }

    func testRecoveryProtectedAccessDoesNotConsumeFullDiscoveryStatusOrConfigGates() {
        var statusSync = AlphaProtectedStatusSyncGate()
        var configRefresh = AlphaAutomaticConfigRefreshGate()

        // Recovery succeeds while the connection is still subscribing.
        statusSync.markProtectedAccessSucceeded()
        configRefresh.markBondEstablished()
        XCTAssertFalse(statusSync.requestStatusSync())
        XCTAssertFalse(configRefresh.beginRequestIfEligible())

        // The normal full-4 transition still owns the status read and ConfigGet.
        statusSync.markDiscoveryReady()
        configRefresh.markDiscoveryReady()
        XCTAssertTrue(statusSync.requestStatusSync())
        XCTAssertTrue(configRefresh.beginRequestIfEligible())
        XCTAssertFalse(configRefresh.beginRequestIfEligible())
    }

    func testNotificationRecoveryRequestsOneProtectedReadForFirstChannel2ATT15() {
        var gate = AlphaNotificationRecoveryGate()

        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertTrue(gate.awaitingProtectedRead)
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"), .ignored)
        XCTAssertTrue(gate.awaitingProtectedRead)
    }

    func testNotificationRecoveryRequestsProtectedReadForObservedChannel1ATT15() {
        var gate = AlphaNotificationRecoveryGate()

        XCTAssertEqual(gate.observeSubscribeCallback(channel: 1, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(gate.awaitingProtectedChannel, 1)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(1))
        XCTAssertEqual(gate.nextRecoveryRetry(), .ignored)
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 1, errorCode: 15), .unavailable)
        XCTAssertTrue(gate.unavailable)
    }

    func testNotificationRecoveryQueuesOverlappingFailedChannelsAfterProtectedAccess() {
        var gate = AlphaNotificationRecoveryGate()
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 1, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .ignored)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(1))
        XCTAssertEqual(gate.nextRecoveryRetry(), .retryChannel(2))
        XCTAssertEqual(gate.nextRecoveryRetry(), .ignored)
    }

    func testNotificationRecoveryRetriesAChannelThatFailsAfterProtectedAccess() {
        var gate = AlphaNotificationRecoveryGate()
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 1, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(1))

        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .retryChannel(2))
        XCTAssertEqual(gate.retryOrdinal(for: 2), 1)
    }

    func testNotificationRecoveryRequiresCoreBluetoothATTErrorDomain() {
        var missingDomain = AlphaNotificationRecoveryGate()
        XCTAssertEqual(missingDomain.observeSubscribeCallback(channel: 2, errorCode: 15), .ignored)
        XCTAssertFalse(missingDomain.awaitingProtectedRead)

        var otherDomain = AlphaNotificationRecoveryGate()
        XCTAssertEqual(otherDomain.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                             errorDomain: "OtherDomain"), .ignored)
        XCTAssertFalse(otherDomain.awaitingProtectedRead)
    }

    func testNotificationRecoveryRetriesChannel2OnceAfterProtectedReadSuccess() {
        var gate = AlphaNotificationRecoveryGate()
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)

        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(2))
        XCTAssertTrue(gate.retryIssued)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .ignored)
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15),
                       .unavailable)
        XCTAssertTrue(gate.unavailable)
    }

    func testNotificationRecoveryDoesNotRetryOtherErrorsAndReadFailureStopsLoop() {
        var otherError = AlphaNotificationRecoveryGate()
        XCTAssertEqual(otherError.observeSubscribeCallback(channel: 2, errorCode: 3), .ignored)
        XCTAssertEqual(otherError.observeSubscribeCallback(channel: 1, errorCode: 15), .ignored)
        XCTAssertEqual(otherError.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                            errorDomain: "OtherDomain"), .ignored)
        XCTAssertFalse(otherError.awaitingProtectedRead)

        var readFailure = AlphaNotificationRecoveryGate()
        XCTAssertEqual(readFailure.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                             errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(readFailure.observeProtectedReadResult(success: false), .recoveryFailed)
        XCTAssertTrue(readFailure.unavailable)
        XCTAssertEqual(readFailure.observeProtectedReadResult(success: true), .ignored)
        XCTAssertEqual(readFailure.observeSubscribeCallback(channel: 2, errorCode: 15), .ignored)
    }

    func testNotificationRecoveryTreatsAnySecondChannel2ErrorAsUnavailable() {
        var gate = AlphaNotificationRecoveryGate()
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(2))
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 3), .unavailable)
        XCTAssertTrue(gate.unavailable)

        gate.reset()
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(2))
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: nil), .unavailable)
    }

    func testNotificationRecoveryResetAllowsExactlyOneRecoveryOnNewSession() {
        var gate = AlphaNotificationRecoveryGate()
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
        XCTAssertEqual(gate.observeProtectedReadResult(success: true), .retryChannel(2))
        gate.reset()

        XCTAssertFalse(gate.awaitingProtectedRead)
        XCTAssertFalse(gate.retryIssued)
        XCTAssertFalse(gate.unavailable)
        XCTAssertEqual(gate.observeSubscribeCallback(channel: 2, errorCode: 15,
                                                      errorDomain: "CBATTErrorDomain"),
                       .requestProtectedRead)
    }

    func testAlphaMockResponsesAreSchemaValidAndCorrelateRequests() throws {
        var scenario = AlphaMockScenario()
        let configGet = BLEMessage(type: 3, sequence: 41, fields: [])
        let configGetResponse = try scenario.respond(to: configGet)
        let configAck = try BLECodec.decode(configGetResponse)
        try BLECodec.validateSchema(configAck)
        XCTAssertEqual(configAck.type, 5)
        XCTAssertEqual(configAck.sequence, 41)
        XCTAssertEqual(BLECodec.readLE16(try XCTUnwrap(configAck.field(tag: 4)?.value), 0), 500)
        XCTAssertEqual(BLECodec.readLE16(try XCTUnwrap(configAck.field(tag: 5)?.value), 0), 100)

        var threshold = Data(); BLECodec.appendLE(UInt16(300), to: &threshold)
        var magnitude = Data(); BLECodec.appendLE(UInt16(55), to: &magnitude)
        var revision = Data(); BLECodec.appendLE(UInt32(1), to: &revision)
        let configSet = BLEMessage(type: 4, sequence: 42, fields: [
            BLEField(tag: 1, wireType: .u16, value: threshold),
            BLEField(tag: 2, wireType: .u16, value: magnitude),
            BLEField(tag: 3, wireType: .u8, value: Data([2])),
            BLEField(tag: 4, wireType: .u32, value: revision)
        ])
        let configSetResponse = try scenario.respond(to: configSet)
        let configSetAck = try BLECodec.decode(configSetResponse)
        try BLECodec.validateSchema(configSetAck)
        XCTAssertEqual(configSetAck.sequence, 42)

        let command = BLEMessage(type: 6, sequence: 43, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([1]))
        ])
        let commandResponse = try scenario.respond(to: command)
        let commandAck = try BLECodec.decode(commandResponse)
        try BLECodec.validateSchema(commandAck)
        XCTAssertEqual(commandAck.sequence, 43)

        let maintenance = generatedMaintenanceRequest(sequence: 44)
        let maintenanceResponse = try scenario.respond(to: maintenance)
        let maintenanceAck = try BLECodec.decode(maintenanceResponse)
        try BLECodec.validateSchema(maintenanceAck)
        XCTAssertEqual(maintenanceAck.sequence, 44)
        XCTAssertThrowsError(try scenario.respond(to: BLEMessage(type: 1, sequence: 45, fields: [])))
    }

    func testAlphaMockReplayProducesEverySchemaValidStepAndCanonicalMetrics() throws {
        let scenario = AlphaMockScenario()
        for step in AlphaMockReplayStep.allCases {
            let encoded = try scenario.replay(step)
            let decoded = try BLECodec.decode(encoded)
            try BLECodec.validateSchema(decoded)
        }
        var replaying = AlphaMockScenario()
        for _ in AlphaMockReplayStep.allCases {
            let next = try replaying.replayNext()
            XCTAssertNotNil(next)
        }
        let exhausted = try replaying.replayNext()
        XCTAssertNil(exhausted)
        let shot = try BLECodec.decode(try scenario.replay(.shot))
        let metricIDs = shot.fields.filter { $0.tag == 0x20 }.map {
            BLECodec.readLE16($0.value, 0)
        }
        XCTAssertEqual(metricIDs, [1, 2, 3, 4, 5])
        for field in shot.fields where field.tag == 0x20 {
            let flags = field.value[2]
            if flags & 1 == 0 { XCTAssertNotEqual(field.value[6], 0) }
        }
    }

    func testNamedSimulationReplayClosesShotLifecycleAndResyncsCachedResult() throws {
        var scenario = AlphaMockScenario()
        let frames = try scenario.replaySelected(.highConfidence, timestampUS: 123_456)
        XCTAssertEqual(frames.count, 3)
        XCTAssertTrue(scenario.hasCachedShot)
        for frame in frames {
            let message = try BLECodec.decode(frame)
            try BLECodec.validateSchema(message)
        }
        let shot = try XCTUnwrap(frames.map { try? BLECodec.decode($0) }.compactMap { $0 }.first(where: { $0.type == 8 }))
        let resync = try scenario.replaySelected(.replayLatest, timestampUS: 999_999)
        XCTAssertEqual(resync.count, 2)
        XCTAssertEqual(try BLECodec.decode(resync[1]), shot)
        XCTAssertEqual(try scenario.replaySelected(.replayLatest, timestampUS: 1).count, 2)
    }

    func testCanonicalMetricPresentationUsesFrozenIdentityAndStates() {
        XCTAssertEqual(MetricPresentation.definitions.map(\.id), [1, 2, 3, 4, 5])
        XCTAssertEqual(MetricPresentation.definition(for: 1)?.title, "Ball Speed")
        XCTAssertEqual(MetricPresentation.definition(for: 3)?.unit, "ratio")
        XCTAssertEqual(MetricPresentation.definition(for: 4)?.unit, "µs")

        let measured = MetricValue(value: 98.4, unit: "mph", source: "OPS243_SZ",
                                   validity: .valid, kind: "MEASURED")
        XCTAssertEqual(MetricPresentation.primaryValue(for: measured, metricID: 1), "98.4")
        XCTAssertEqual(MetricPresentation.stateText(for: measured), "Measured")

        let derived = MetricValue(value: 1.48, unit: "ratio", source: "SZ_DERIVED",
                                  validity: .valid, confidence: 0.91,
                                  kind: "DERIVED_MEASUREMENT")
        XCTAssertEqual(MetricPresentation.primaryValue(for: derived, metricID: 3), "1.48")
        XCTAssertEqual(MetricPresentation.stateText(for: derived), "Derived")
        XCTAssertTrue(MetricPresentation.detailText(for: derived).contains("SZ_DERIVED"))
        XCTAssertTrue(MetricPresentation.detailText(for: derived).contains("91%"))

        let estimated = MetricValue(value: 73.2, unit: "mph", source: "OPS243_IQ",
                                    validity: .estimated, kind: "ESTIMATED")
        XCTAssertEqual(MetricPresentation.stateText(for: estimated), "Estimated")
        XCTAssertEqual(MetricPresentation.primaryValue(for: estimated, metricID: 2), "73.2")

        let invalid = MetricValue(value: nil, unit: "rpm", source: "OPS243_IQ",
                                  validity: .invalid, reason: "filter_failed", kind: "MEASURED",
                                  present: false)
        XCTAssertEqual(MetricPresentation.primaryValue(for: invalid, metricID: 5), "Invalid")
        XCTAssertEqual(MetricPresentation.stateText(for: invalid), "Invalid")

        let absent = MetricValue.absent(unit: "mph", reason: "no_club")
        XCTAssertEqual(MetricPresentation.primaryValue(for: absent, metricID: 2), "—")
        XCTAssertEqual(MetricPresentation.stateText(for: absent), "Not available")
    }

    func testAlphaMockReplayUsesFrozenMetricUnits() throws {
        let shot = try BLECodec.decode(try AlphaMockScenario().replay(.shot))
        let units = Dictionary(uniqueKeysWithValues: shot.fields.filter { $0.tag == 0x20 }.map {
            (BLECodec.readLE16($0.value, 0), $0.value[3])
        })
        XCTAssertEqual(units[1], 1) // mph
        XCTAssertEqual(units[2], 1) // mph
        XCTAssertEqual(units[3], 3) // ratio
        XCTAssertEqual(units[4], 2) // microseconds
        XCTAssertEqual(units[5], 4) // rpm

        let kinds = Dictionary(uniqueKeysWithValues: shot.fields.filter { $0.tag == 0x20 }.map {
            (BLECodec.readLE16($0.value, 0), $0.value[5])
        })
        XCTAssertEqual(kinds[1], 0) // measured ball speed
        XCTAssertEqual(kinds[3], 1) // derived smash factor
        XCTAssertEqual(kinds[4], 0) // measured impact time
        XCTAssertEqual(MetricPresentation.stateText(for: MetricValue(
            value: 98.4, unit: "mph", source: "OPS243_SZ", validity: .valid,
            kind: kinds[1].map { $0 == 0 ? "MEASURED" : "DERIVED_MEASUREMENT" } ?? "UNKNOWN"
        )), "Measured")
        XCTAssertEqual(MetricPresentation.stateText(for: MetricValue(
            value: 1.48, unit: "ratio", source: "SZ_DERIVED", validity: .valid,
            kind: kinds[3].map { $0 == 1 ? "DERIVED_MEASUREMENT" : "MEASURED" } ?? "UNKNOWN"
        )), "Derived")
        XCTAssertEqual(MetricPresentation.stateText(for: MetricValue(
            value: 12_345, unit: "us", source: "XMC_TRIGGER", validity: .valid,
            kind: kinds[4].map { $0 == 0 ? "MEASURED" : "DERIVED_MEASUREMENT" } ?? "UNKNOWN"
        )), "Measured")
    }

    func testConfigFormDraftSynchronizesConfirmedReadbackForSubmission() {
        let initial = ConfigEditor.Values(thresholdTenthsMPH: 250, magnitude: 40,
                                          powerReduction: 0)
        let readback = ConfigEditor.Values(thresholdTenthsMPH: 300, magnitude: 55,
                                           powerReduction: 2)
        var draft = ConfigFormDraft(values: initial)
        draft.thresholdText = "310"
        draft.synchronize(to: initial)
        XCTAssertEqual(draft.submittedValues?.thresholdTenthsMPH, 310)

        draft.synchronize(to: readback)
        XCTAssertEqual(draft.submittedValues, readback)
    }

    func testMaintenanceFormDraftClearsOnlyPassphrase() {
        var draft = MaintenanceFormDraft(
            ssid: "range-wifi", passphrase: "correct-horse-battery",
            httpsURL: "https://example.invalid/ota.bin",
            expectedSHA256: String(repeating: "a", count: 64), version: "0.1")
        draft.clearSensitive()
        XCTAssertTrue(draft.passphrase.isEmpty)
        XCTAssertEqual(draft.ssid, "range-wifi")
        XCTAssertEqual(draft.httpsURL, "https://example.invalid/ota.bin")
        XCTAssertEqual(draft.expectedSHA256, String(repeating: "a", count: 64))
        XCTAssertEqual(draft.version, "0.1")
    }

    func testRedactedSchedulerFramesExposeOnlyRedactedLogProjection() throws {
        var scheduler = BLEWriteScheduler()
        let sensitiveBytes = Data((0..<16).map { UInt8($0 + 0x40) })
        let frame = try XCTUnwrap(scheduler.enqueue(message: sensitiveBytes, channel: 2,
                                                     transferID: 12, requestSequence: 300,
                                                     redacted: true))
        XCTAssertTrue(frame.redacted)
        XCTAssertTrue(frame.data.contains(0x40))
        XCTAssertTrue(frame.logData.isEmpty)
    }

    func testProtocolSemanticMappingNamesKnownTypesAndProvidesStableUnknownFallback() {
        XCTAssertEqual(ProtocolSemantic.forType(2).name, "controller_status")
        XCTAssertEqual(ProtocolSemantic.forType(6).name, "command")
        XCTAssertEqual(ProtocolSemantic.forType(7).name, "command_ack")
        XCTAssertEqual(ProtocolSemantic.forType(8).name, "shot_result")
        XCTAssertEqual(ProtocolSemantic.forType(9).name, "startup_diagnostic")
        XCTAssertEqual(ProtocolSemantic.forType(8).purpose, "accepted shot metrics")
        XCTAssertEqual(ProtocolSemantic.forType(200).name, "unknown_type_200")
        XCTAssertEqual(ProtocolSemantic.forType(200).purpose, "unknown protocol message")
    }

    func testDiagnosticsSnapshotIsBoundedAndEncodesHealthErrorsShotsAndSemanticRecords() throws {
        let metric = DiagnosticMetricRecord(id: 1, value: 98.4, unit: "mph", status: "valid")
        let shot = DiagnosticShotRecord(sequence: 8, timestampUS: 123, metrics: [metric])
        let protocolRecord = DiagnosticProtocolRecord(
            direction: "rx", type: 8, sequence: 8, tags: [32], byteCount: 24,
            hexPreview: "4f50", redactedBytes: false)
        let transportRecord = DiagnosticTransportRecord(
            timestampUS: 123, direction: "rx", byteCount: 24, purpose: "shot result",
            channel: 5, fragmentIndex: nil, fragmentCount: nil,
            hexPreview: "4f50", redactedBytes: false)
        let subscriptionEvent = DiagnosticBLESubscriptionEventRecord(
            timestampUS: 124, event: "subscribe_callback", channel: 2,
            retryOrdinal: 1, reason: "insufficient_encryption", isNotifying: false,
            errorDomain: "CBATTErrorDomain", errorCode: 15)
        let fragmentDiagnostic = DiagnosticBLEFragmentRecord(
            timestampUS: 125, channel: 4, reason: "timeout", byteCount: 20,
            flags: 0, transferID: 3, totalLength: 124, offset: 12,
            headerHex: "a50003007c000c00", previewHex: "a50003007c000c00")
        let fragmentTransition = DiagnosticBLEFragmentTransitionRecord(
            timestampUS: 126, expiredTransferID: 2, expiredTotalLength: 124,
            expiredReceivedLength: 12, newTransferID: 3,
            reason: "expired_transfer_replaced")
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-09-01T00:00:00Z", state: .ready, status: "Connected",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: .init(discovered: 6, required: 6, notifications: 4, requiredNotifications: 4),
            counters: .init(transportTXFrames: 7, rxMessages: 8, decodedMessages: 8,
                            acceptedShots: 2),
            lastProtocolError: "fragment timeout", lastConfigurationError: "none",
            shots: Array(repeating: shot, count: 100),
            protocolRecords: Array(repeating: protocolRecord, count: 100),
            transportRecords: Array(repeating: transportRecord, count: 100),
            fragmentDiagnostics: Array(repeating: fragmentDiagnostic, count: 100),
            fragmentTransitions: Array(repeating: fragmentTransition, count: 100),
            subscriptionEvents: Array(repeating: subscriptionEvent, count: 100))

        XCTAssertEqual(snapshot.shots.count, DiagnosticsSnapshot.maxRecentShots)
        XCTAssertEqual(snapshot.protocolRecords.count, DiagnosticsSnapshot.maxRecentProtocolRecords)
        XCTAssertEqual(snapshot.transportRecords.count, DiagnosticsSnapshot.maxRecentTransportRecords)
        XCTAssertEqual(snapshot.subscriptionEvents.count,
                       DiagnosticsSnapshot.maxRecentSubscriptionEvents)
        XCTAssertEqual(snapshot.fragmentDiagnostics.count,
                       DiagnosticsSnapshot.maxRecentFragmentDiagnostics)
        XCTAssertEqual(snapshot.fragmentTransitions.count,
                       DiagnosticsSnapshot.maxRecentFragmentTransitions)

        let json = try Redaction.diagnosticsJSON(snapshot: snapshot)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(object["generated_at"] as? String, "2026-09-01T00:00:00Z")
        XCTAssertNotNil(object["ble_health"] as? [String: Any])
        XCTAssertNotNil(object["counters"] as? [String: Any])
        XCTAssertNotNil(object["shots"] as? [[String: Any]])
        XCTAssertNotNil(object["protocol_records"] as? [[String: Any]])
        XCTAssertNotNil(object["transport_records"] as? [[String: Any]])
        let exportedEvents = try XCTUnwrap(object["subscription_events"] as? [[String: Any]])
        XCTAssertEqual(exportedEvents.last?["channel"] as? Int, 2)
        XCTAssertEqual(exportedEvents.last?["retry_ordinal"] as? Int, 1)
        XCTAssertEqual(exportedEvents.last?["error_code"] as? Int, 15)
        let exportedFragments = try XCTUnwrap(
            object["fragment_diagnostics"] as? [[String: Any]])
        XCTAssertEqual(exportedFragments.last?["reason"] as? String, "timeout")
        XCTAssertEqual(exportedFragments.last?["transfer_id"] as? Int, 3)
        let exportedTransitions = try XCTUnwrap(
            object["fragment_transitions"] as? [[String: Any]])
        XCTAssertEqual(exportedTransitions.last?["expired_transfer_id"] as? Int, 2)
        XCTAssertEqual(exportedTransitions.last?["new_transfer_id"] as? Int, 3)
        XCTAssertEqual(exportedTransitions.last?["expired_received_length"] as? Int, 12)
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains("fragment timeout"))

        var oldObject = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        oldObject.removeValue(forKey: "subscription_events")
        oldObject.removeValue(forKey: "fragment_diagnostics")
        oldObject.removeValue(forKey: "fragment_transitions")
        let oldJSON = try JSONSerialization.data(withJSONObject: oldObject)
        let decodedOld = try JSONDecoder().decode(DiagnosticsSnapshot.self, from: oldJSON)
        XCTAssertTrue(decodedOld.subscriptionEvents.isEmpty)
    }

    func testDiagnosticsRetainsLatestHundredShotsAndPreviewsButKeepsBLEErrorRingBounded() {
        let shots = (0..<120).map { index in
            DiagnosticShotRecord(sequence: UInt32(index), timestampUS: UInt64(index), metrics: [])
        }
        let previews = (0..<120).map { index in
            DiagnosticSpeedPreviewReceipt(sequence: UInt32(index), captureUptimeUS: UInt64(index),
                                          connectionGeneration: 1, presentFlags: 1,
                                          previewReceivedAtUS: UInt64(index))
        }
        let errors = (0..<120).map { index in
            DiagnosticBLEErrorRecord(timestampUS: UInt64(index), operation: "read",
                                     channel: 1, domain: "CBErrorDomain", code: index)
        }
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-11-28T00:00:00Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: false,
            discovery: .init(discovered: 6, required: 6, notifications: 4, requiredNotifications: 4),
            counters: .init(transportTXFrames: 0, rxMessages: 0, decodedMessages: 0,
                            acceptedShots: 120),
            lastProtocolError: nil, lastConfigurationError: nil, shots: shots,
            protocolRecords: [], transportRecords: [], bleErrors: errors,
            speedPreviewReceipts: previews)

        XCTAssertEqual(DiagnosticsSnapshot.maxRecentShots, RawCaptureRetention.limit)
        XCTAssertEqual(DiagnosticsSnapshot.maxRecentSpeedPreviewReceipts, RawCaptureRetention.limit)
        XCTAssertEqual(snapshot.shots.count, RawCaptureRetention.limit)
        XCTAssertEqual(snapshot.shots.first?.sequence, 20)
        XCTAssertEqual(snapshot.shots.last?.sequence, 119)
        XCTAssertEqual(snapshot.latestShot?.sequence, 119)
        XCTAssertEqual(snapshot.speedPreviewReceipts.count, RawCaptureRetention.limit)
        XCTAssertEqual(snapshot.speedPreviewReceipts.first?.sequence, 20)
        XCTAssertEqual(snapshot.speedPreviewReceipts.last?.sequence, 119)
        XCTAssertEqual(snapshot.bleErrors.count, DiagnosticsSnapshot.maxRecentBLEErrors)
        XCTAssertEqual(snapshot.bleErrors.first?.code, 100)
        XCTAssertEqual(snapshot.bleErrors.last?.code, 119)
    }

    func testControllerFailureStatusRecordDecodesExactV1AndRejectsMalformedExtensions() throws {
        let bytes = Data([
            0x01, 0x05, 0x09, 0x01,
            0x44, 0x33, 0x22, 0x11,
            0x88, 0x77, 0x66, 0x55,
            0xcc, 0xbb, 0xaa, 0x99,
            0xe7, 0x00, 0x02, 0x01,
            0x04, 0x03, 0x06, 0x05,
        ])
        let failure = try XCTUnwrap(DiagnosticControllerFailure(
            bytes: bytes, receivedAt: "2026-10-20T21:00:00Z"))
        XCTAssertEqual(failure.controllerFailureName, "memory")
        XCTAssertEqual(failure.parserReasonName, "unsupported_unit")
        XCTAssertEqual(failure.captureSequence, 0x11223344)
        XCTAssertEqual(failure.snapshotGeneration, 0x55667788)
        XCTAssertEqual(failure.parserBytesReceived, 0x99aabbcc)
        XCTAssertEqual(failure.validityMask, 0x00e7)
        XCTAssertEqual(failure.iCount, 0x0102)
        XCTAssertEqual(failure.qCount, 0x0304)
        XCTAssertEqual(failure.szCount, 0x0506)

        var unknownVersion = bytes; unknownVersion[0] = 2
        XCTAssertNil(DiagnosticControllerFailure(bytes: unknownVersion,
                                                 receivedAt: "now"))
        var reservedFlags = bytes; reservedFlags[3] = 0x02
        XCTAssertNil(DiagnosticControllerFailure(bytes: reservedFlags,
                                                 receivedAt: "now"))
        var unavailableWithCounts = bytes; unavailableWithCounts[3] = 0
        XCTAssertNil(DiagnosticControllerFailure(bytes: unavailableWithCounts,
                                                 receivedAt: "now"))
        XCTAssertNil(DiagnosticControllerFailure(bytes: Data(bytes.dropLast()),
                                                 receivedAt: "now"))
    }

    func testControllerFailureRecordWithoutProgressAndDiagnosticsOptionalRetention() throws {
        var bytes = Data(repeating: 0, count: 24)
        bytes[0] = 1; bytes[1] = 3; bytes[2] = 0; bytes[3] = 0
        bytes[4] = 9; bytes[8] = 11; bytes[12] = 13
        let failure = try XCTUnwrap(DiagnosticControllerFailure(
            bytes: bytes, receivedAt: "2026-10-20T21:01:00Z"))
        XCTAssertFalse(failure.parserProgressAvailable)
        XCTAssertEqual(failure.controllerFailureName, "config_apply")
        XCTAssertEqual(failure.parserReasonName, "none")
        XCTAssertEqual(failure.validityMask, 0)
        let encoded = try JSONEncoder().encode(failure)
        XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains("parser_progress_available"))

        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-20T21:01:01Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: .init(discovered: 6, required: 6, notifications: 4,
                             requiredNotifications: 4),
            counters: .init(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1,
                            acceptedShots: 0),
            lastProtocolError: nil, lastConfigurationError: nil,
            shots: [], protocolRecords: [], transportRecords: [],
            lastControllerFailure: failure)
        let json = try Redaction.diagnosticsJSON(snapshot: snapshot)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let exported = try XCTUnwrap(object["last_controller_failure"] as? [String: Any])
        XCTAssertEqual(exported["controller_failure_name"] as? String, "config_apply")
        XCTAssertEqual(exported["parser_reason_name"] as? String, "none")
        XCTAssertEqual(exported["parser_bytes_received"] as? Int, 13)
        XCTAssertEqual(exported["parser_progress_available"] as? Bool, false)
        let roundTrip = try JSONDecoder().decode(DiagnosticsSnapshot.self, from: json)
        XCTAssertEqual(roundTrip.lastControllerFailure, failure)

        var oldObject = object
        oldObject.removeValue(forKey: "last_controller_failure")
        let oldJSON = try JSONSerialization.data(withJSONObject: oldObject)
        let oldRoundTrip = try JSONDecoder().decode(DiagnosticsSnapshot.self, from: oldJSON)
        XCTAssertNil(oldRoundTrip.lastControllerFailure)
    }

    func testControllerFailureRetentionClearsOnDeviceSelectionButSurvivesReconnect() throws {
        let bytes = Data([
            0x01, 0x01, 0x04, 0x01,
            0x01, 0x00, 0x00, 0x00,
            0x02, 0x00, 0x00, 0x00,
            0x03, 0x00, 0x00, 0x00,
            0x01, 0x00, 0x01, 0x00,
            0x01, 0x00, 0x01, 0x00,
        ])
        let failure = try XCTUnwrap(DiagnosticControllerFailure(
            bytes: bytes, receivedAt: "2026-10-20T21:02:00Z"))
        var retention = DiagnosticControllerFailureRetention()

        retention.observe(identifier: "controller-A", failure: failure)
        XCTAssertEqual(retention.failure, failure)
        retention.observe(identifier: "controller-A", failure: nil)
        XCTAssertEqual(retention.failure, failure)

        retention.observe(identifier: "controller-B", failure: nil)
        XCTAssertNil(retention.failure)
        retention.observe(identifier: "controller-B", failure: failure)
        XCTAssertEqual(retention.failure, failure)
    }

    func testDiagnosticsSnapshotExportsGattCapabilitiesAndExactBLEErrors() throws {
        let characteristics = [
            DiagnosticGATTCharacteristicRecord(channel: 0, propertyBits: 0x02,
                                               isNotifying: false),
            DiagnosticGATTCharacteristicRecord(channel: 2, propertyBits: 0x2a,
                                               isNotifying: false)
        ]
        let errors = [
            DiagnosticBLEErrorRecord(timestampUS: 123, operation: "write",
                                     channel: 2, domain: "CBATTErrorDomain", code: 3)
        ]
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-09-04T00:00:00Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: false,
            discovery: .init(discovered: 6, required: 6, notifications: 4,
                             requiredNotifications: 4),
            counters: .init(transportTXFrames: 1, rxMessages: 0,
                            decodedMessages: 0, acceptedShots: 0),
            lastProtocolError: nil, lastConfigurationError: nil,
            shots: [], protocolRecords: [], transportRecords: [],
            gattCharacteristics: characteristics, bleErrors: errors)

        let json = try Redaction.diagnosticsJSON(snapshot: snapshot)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let exportedCharacteristics = try XCTUnwrap(
            object["gatt_characteristics"] as? [[String: Any]])
        let exportedErrors = try XCTUnwrap(object["ble_errors"] as? [[String: Any]])
        XCTAssertEqual(exportedCharacteristics[1]["channel"] as? Int, 2)
        XCTAssertEqual(exportedCharacteristics[1]["property_bits"] as? Int, 0x2a)
        XCTAssertEqual(exportedErrors[0]["operation"] as? String, "write")
        XCTAssertEqual(exportedErrors[0]["domain"] as? String, "CBATTErrorDomain")
        XCTAssertEqual(exportedErrors[0]["code"] as? Int, 3)
    }

    func testDiagnosticsNeverSerializesRedactedFrameBytes() throws {
        let secretHex = "00112233445566778899aabbccddeeff"
        let record = DiagnosticTransportRecord(
            timestampUS: 1, direction: "tx-maintenance-redacted", byteCount: 32,
            purpose: "maintenance credentials", channel: 2, fragmentIndex: nil,
            fragmentCount: nil, hexPreview: nil, redactedBytes: true)
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-09-01T00:00:00Z", state: .ready, status: "ok",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: .init(discovered: 6, required: 6, notifications: 4, requiredNotifications: 4),
            counters: .init(transportTXFrames: 1, rxMessages: 0, decodedMessages: 0,
                            acceptedShots: 0), lastProtocolError: nil,
            lastConfigurationError: nil, shots: [], protocolRecords: [],
            transportRecords: [record])
        let rendered = String(decoding: try Redaction.diagnosticsJSON(snapshot: snapshot), as: UTF8.self)
        XCTAssertFalse(rendered.contains(secretHex))
        XCTAssertTrue(rendered.contains("redacted"))
    }

    func testCommandReplySubscriptionRequestsBeforeSendingWhenUnavailable() {
        var policy = AlphaCommandReplySubscriptionPolicy()

        XCTAssertEqual(
            policy.request(.reinitialize, nowUS: 100, connectionGeneration: 7,
                           replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(policy.pendingCommand, .reinitialize)
        XCTAssertEqual(policy.connectionGeneration, 7)
        XCTAssertEqual(policy.deadlineUS, 100 + AlphaCommandReplySubscriptionPolicy.subscriptionDeadlineUS)
    }

    func testCommandReplySubscriptionReleasesOriginalCommandOnceAfterSuccess() {
        var policy = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            policy.request(.reinitialize, nowUS: 100, connectionGeneration: 7,
                           replyChannelSubscribed: false),
            .requestSubscription)

        XCTAssertEqual(
            policy.observeSubscription(nowUS: 200, connectionGeneration: 7,
                                       isNotifying: true, hasError: false),
            .send(.reinitialize))
        XCTAssertTrue(policy.markSent(.reinitialize, sequence: 11, connectionGeneration: 7))
        XCTAssertEqual(policy.pendingCommand, .reinitialize)
        XCTAssertNil(policy.deadlineUS)
        XCTAssertEqual(
            policy.observeSubscription(nowUS: 300, connectionGeneration: 7,
                                       isNotifying: true, hasError: false),
            .none)
        XCTAssertFalse(policy.observeAcknowledgement(sequence: 12))
        XCTAssertTrue(policy.observeAcknowledgement(sequence: 11))
        XCTAssertNil(policy.pendingCommand)
    }

    func testCommandReplySubscriptionIgnoresDuplicateTapAndAlreadySubscribedSendsImmediately() {
        var waiting = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            waiting.request(.reinitialize, nowUS: 100, connectionGeneration: 1,
                            replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(
            waiting.request(.reinitialize, nowUS: 101, connectionGeneration: 1,
                            replyChannelSubscribed: false),
            .none)

        var ready = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            ready.request(.reboot, nowUS: 100, connectionGeneration: 1,
                          replyChannelSubscribed: true),
            .send(.reboot))
        XCTAssertTrue(ready.markSent(.reboot, sequence: 3, connectionGeneration: 1))
        XCTAssertEqual(ready.pendingCommand, .reboot)
    }

    func testCommandReplySubscriptionFailureTimeoutResetAndStaleCallbacksNeverSend() {
        var failed = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            failed.request(.reinitialize, nowUS: 100, connectionGeneration: 4,
                           replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(
            failed.observeSubscription(nowUS: 200, connectionGeneration: 4,
                                       isNotifying: false, hasError: true),
            .failed(.reinitialize, .subscriptionFailed))
        XCTAssertEqual(
            failed.observeSubscription(nowUS: 300, connectionGeneration: 4,
                                       isNotifying: true, hasError: false),
            .none)

        var timedOut = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            timedOut.request(.reinitialize, nowUS: 1_000, connectionGeneration: 5,
                             replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(
            timedOut.expire(nowUS: 1_000 + AlphaCommandReplySubscriptionPolicy.subscriptionDeadlineUS,
                            connectionGeneration: 5),
            .failed(.reinitialize, .timedOut))

        var stale = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            stale.request(.reinitialize, nowUS: 1_000, connectionGeneration: 6,
                          replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(
            stale.observeSubscription(nowUS: 1_100, connectionGeneration: 7,
                                      isNotifying: true, hasError: false),
            .none)
        XCTAssertEqual(
            stale.cancel(),
            .failed(.reinitialize, .connectionEnded))
        XCTAssertEqual(
            stale.observeSubscription(nowUS: 1_200, connectionGeneration: 6,
                                      isNotifying: true, hasError: false),
            .none)
    }

    func testCommandReplySubscriptionReconnectRequiresFreshChannelHandshake() {
        var policy = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            policy.request(.reinitialize, nowUS: 10, connectionGeneration: 1,
                           replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(policy.cancel(), .failed(.reinitialize, .connectionEnded))
        XCTAssertEqual(
            policy.request(.reinitialize, nowUS: 20, connectionGeneration: 2,
                           replyChannelSubscribed: false),
            .requestSubscription)
        XCTAssertEqual(
            policy.observeSubscription(nowUS: 30, connectionGeneration: 1,
                                       isNotifying: true, hasError: false),
            .none)
        XCTAssertEqual(
            policy.observeSubscription(nowUS: 40, connectionGeneration: 2,
                                       isNotifying: true, hasError: false),
            .send(.reinitialize))
    }

    func testCommandReplySubscriptionSendFailureReleasesCommandForRetry() {
        var policy = AlphaCommandReplySubscriptionPolicy()
        XCTAssertEqual(
            policy.request(.reinitialize, nowUS: 100, connectionGeneration: 9,
                           replyChannelSubscribed: true),
            .send(.reinitialize))
        XCTAssertEqual(
            policy.cancel(reason: .sendFailed),
            .failed(.reinitialize, .sendFailed))
        XCTAssertNil(policy.pendingCommand)
        XCTAssertEqual(
            policy.request(.reinitialize, nowUS: 200, connectionGeneration: 9,
                           replyChannelSubscribed: true),
            .send(.reinitialize))
        XCTAssertTrue(policy.markSent(.reinitialize, sequence: 12, connectionGeneration: 9))
        XCTAssertTrue(policy.isAwaitingAcknowledgement)
        XCTAssertEqual(
            policy.cancel(reason: .unknownOutcome),
            .failed(.reinitialize, .unknownOutcome))
        XCTAssertNil(policy.pendingCommand)
    }
}
