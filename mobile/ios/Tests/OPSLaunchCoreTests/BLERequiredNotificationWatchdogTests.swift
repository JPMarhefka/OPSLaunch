import XCTest
@testable import OPSLaunchCore

final class BLERequiredNotificationWatchdogTests: XCTestCase {
    private let required: Set<UInt8> = [1, 2, 4, 5]

    func testMissingCallbackTraceReconcilesRealNotificationWithoutExtendingDeadline() throws {
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 9, nowUS: 0, deadlineUS: 30_000_000))
        let three: Set<UInt8> = [1, 2, 4]
        XCTAssertEqual(policy.evaluate(generation: 9, nowUS: 4_999_999, subscribed: three, notifying: required, blocked: []), .none)
        let action = policy.evaluate(generation: 9, nowUS: 5_000_000, subscribed: three, notifying: required, blocked: [])
        XCTAssertEqual(action.confirmed, [5]); XCTAssertTrue(action.retry.isEmpty)
        XCTAssertEqual(policy.deadlineUS, 30_000_000)
        var health = BLEDiscoveryHealth()
        for channel in UInt8(0)...5 { health.markDiscovered(channel) }
        for channel in three.union(action.confirmed) { health.markSubscribed(channel) }
        XCTAssertTrue(policy.claimActivation(generation: 9, nowUS: 5_000_000, health: health))
        XCTAssertFalse(policy.claimActivation(generation: 9, nowUS: 5_000_001, health: health))
        XCTAssertEqual(RangePresentationMapper.map(state: .ready, handshakePending: true), .connecting)
        XCTAssertEqual(RangePresentationMapper.map(state: .processing, handshakePending: true), .processing)
        XCTAssertEqual(RangePresentationMapper.map(state: .ready, handshakePending: false), .ready)
    }

    func testSilentRetryIsBoundedAndExpiresAtOriginalDeadline() {
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 4, nowUS: 0, deadlineUS: 30_000_000))
        let three: Set<UInt8> = [1, 2, 4]
        XCTAssertEqual(policy.evaluate(generation: 4, nowUS: 5_000_000, subscribed: three, notifying: three, blocked: []).retry, [5])
        XCTAssertEqual(policy.evaluate(generation: 4, nowUS: 10_000_000, subscribed: three, notifying: three, blocked: []).retry, [5])
        XCTAssertTrue(policy.evaluate(generation: 4, nowUS: 15_000_000, subscribed: three, notifying: three, blocked: []).retry.isEmpty)
        XCTAssertEqual(policy.evaluate(generation: 4, nowUS: 30_000_000, subscribed: three, notifying: required, blocked: []), .none)
        XCTAssertEqual(policy.deadlineUS, 30_000_000)
    }

    func testRetrySuccessStaleGenerationCancellationAndEncryptionRecoveryCoordination() {
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 2, nowUS: 0, deadlineUS: 30_000_000))
        let three: Set<UInt8> = [1, 2, 4]
        XCTAssertEqual(policy.evaluate(generation: 1, nowUS: 5_000_000, subscribed: three, notifying: required, blocked: []), .none)
        XCTAssertTrue(policy.evaluate(generation: 2, nowUS: 5_000_000, subscribed: three, notifying: three, blocked: [5]).retry.isEmpty)
        XCTAssertEqual(policy.evaluate(generation: 2, nowUS: 10_000_000, subscribed: three, notifying: three, blocked: []).retry, [5])
        XCTAssertEqual(policy.reserveRetry(channel: 5, generation: 2), 2)
        XCTAssertNil(policy.reserveRetry(channel: 5, generation: 2))
        XCTAssertTrue(policy.evaluate(generation: 2, nowUS: 15_000_000, subscribed: required, notifying: required, blocked: []).retry.isEmpty)
        policy.cancel()
        XCTAssertEqual(policy.evaluate(generation: 2, nowUS: 20_000_000, subscribed: three, notifying: required, blocked: []), .none)
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testHistoricalFailurePreservesExactMissingChannelAndCapability() throws {
        let info = DiagnosticDeviceInfo(model: "OPSLaunch-ESP32", espFirmware: "0.1.0", xmcFirmware: nil,
            advertisedProtocol: "OP/1.0", advertisedCapabilities: 0x7f,
            advertisedStableIdentifier: "246f28123456", coreBluetoothIdentifier: "peripheral")
        let failure = DiagnosticHandshakeFailure(connectionID: "connection", peripheralID: "peripheral", generation: 12,
            phase: "subscribing", deadlineUS: 30_000_000, reason: "deadlineExpired", discovered: [0,1,2,3,4,5],
            subscribed: [1,2,4], deviceInfo: info, gattCharacteristics: [])
        let decoded = try JSONDecoder().decode(DiagnosticHandshakeFailure.self, from: JSONEncoder().encode(failure))
        XCTAssertEqual(decoded.missing, [5]); XCTAssertEqual(decoded.deviceInfo?.advertisedCapabilities, 0x7f)
        XCTAssertEqual(decoded.generation, 12); XCTAssertEqual(decoded.reason, "deadlineExpired")
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testConnectionEndDoesNotInventIncompleteCapture() {
        XCTAssertFalse(RawCaptureLifecycle.shouldReportConnectionEnd(enabled: false, desired: false, pending: false, transfer: false, holding: false, unconfirmed: false, waitingForSubscription: false))
        XCTAssertTrue(RawCaptureLifecycle.shouldReportConnectionEnd(enabled: true, desired: true, pending: false, transfer: true, holding: true, unconfirmed: false, waitingForSubscription: false))
        XCTAssertTrue(RawCaptureLifecycle.shouldReportConnectionEnd(enabled: false, desired: false, pending: true, transfer: false, holding: false, unconfirmed: true, waitingForSubscription: false))
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testCapturedFailureTraceLeavesChannelFiveUnconfirmed() throws {
        guard let path = ProcessInfo.processInfo.environment["OPS_HANDSHAKE_DIAGNOSTICS"] else { throw XCTSkip("captured diagnostics not supplied") }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        XCTAssertEqual(root["last_protocol_error"] as? String, "handshake:deadlineExpired")
        XCTAssertEqual(root["connected"] as? Bool, false)
        let events = try XCTUnwrap(root["subscription_events"] as? [[String: Any]])
        let requests = Set(events.filter { $0["event"] as? String == "subscribe_request" }.compactMap { ($0["channel"] as? NSNumber)?.uint8Value })
        let confirmed = Set(events.filter { $0["event"] as? String == "subscribe_callback" && $0["is_notifying"] as? Bool == true }.compactMap { ($0["channel"] as? NSNumber)?.uint8Value })
        XCTAssertEqual(requests, [1,2,4,5]); XCTAssertEqual(confirmed, [1,2,4])
        XCTAssertEqual((root["latest_shot"] as? [String: Any])?["sequence"] as? Int, 1)
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 1, nowUS: 0, deadlineUS: 30_000_000))
        XCTAssertEqual(policy.evaluate(generation: 1, nowUS: 5_000_000, subscribed: confirmed, notifying: confirmed, blocked: []).retry, [5])
        XCTAssertEqual(RangePresentationMapper.map(state: .ready, handshakePending: true), .connecting)
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testProtectedRecoveryRetryCanReconcileActualStateWithinSharedBudget() {
        var recovery = AlphaNotificationRecoveryGate()
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 17, nowUS: 0, deadlineUS: 30_000_000))
        let confirmed: Set<UInt8> = [1,2,4]
        XCTAssertEqual(policy.evaluate(generation: 17, nowUS: 5_000_000, subscribed: confirmed, notifying: confirmed, blocked: []).retry, [5])
        XCTAssertEqual(recovery.observeSubscribeCallback(channel: 5, errorCode: 15, errorDomain: "CBATTErrorDomain"), .requestProtectedRead)
        XCTAssertTrue(recovery.recoveryChannels.contains(5))
        XCTAssertEqual(recovery.observeProtectedReadResult(success: true), .retryChannel(5))
        XCTAssertEqual(policy.reserveRetry(channel: 5, generation: 17), 2)
        XCTAssertTrue(recovery.recoveryChannels.isEmpty)
        let blocked = Set(recovery.recoveryChannels)
        XCTAssertEqual(policy.evaluate(generation: 17, nowUS: 10_000_000, subscribed: confirmed, notifying: [1,2,4,5], blocked: blocked).confirmed, [5])
        XCTAssertNil(policy.reserveRetry(channel: 5, generation: 17))
    }

    func testActiveCallbackUsesActualNotificationStateAndDoesNotReactivate() {
        XCTAssertEqual(BLERequiredNotificationCallbackPolicy.active(isNotifying: true), .retain)
        XCTAssertEqual(BLERequiredNotificationCallbackPolicy.active(isNotifying: false), .lost)
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 1, nowUS: 0, deadlineUS: 30_000_000))
        var health = BLEDiscoveryHealth()
        for channel in UInt8(0)...5 { health.markDiscovered(channel) }
        for channel in [UInt8(1),2,4,5] { health.markSubscribed(channel) }
        XCTAssertTrue(policy.claimActivation(generation: 1, nowUS: 5_000_000, health: health))
        XCTAssertFalse(policy.claimActivation(generation: 1, nowUS: 6_000_000, health: health))
    }

    func testCancellationPreservesRawModeUnknownUntilTerminalDisconnect() {
        XCTAssertTrue(RawCaptureLifecycle.modeUnconfirmedAfterTeardown(wasUnconfirmed: true, awaitingTerminalDisconnect: true))
        XCTAssertFalse(RawCaptureLifecycle.modeUnconfirmedAfterTeardown(wasUnconfirmed: true, awaitingTerminalDisconnect: false))
        XCTAssertFalse(RawCaptureLifecycle.modeUnconfirmedAfterTeardown(wasUnconfirmed: false, awaitingTerminalDisconnect: true))
        let expected = UUID(), other = UUID()
        XCTAssertFalse(RawCaptureLifecycle.terminalCallbackConfirmsDisconnect(expected: expected, actual: other, consumed: true))
        XCTAssertFalse(RawCaptureLifecycle.terminalCallbackConfirmsDisconnect(expected: expected, actual: expected, consumed: false))
        XCTAssertTrue(RawCaptureLifecycle.terminalCallbackConfirmsDisconnect(expected: expected, actual: expected, consumed: true))
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testProtectedReadBlocksOwnedChannelButNotIndependentSilentChannel() {
        var recovery = AlphaNotificationRecoveryGate()
        var policy = BLERequiredNotificationWatchdog()
        XCTAssertTrue(policy.begin(generation: 22, nowUS: 0, deadlineUS: 30_000_000))
        XCTAssertEqual(recovery.observeSubscribeCallback(channel: 2, errorCode: 15, errorDomain: "CBATTErrorDomain"), .requestProtectedRead)
        XCTAssertTrue(recovery.awaitingProtectedRead)
        let actions = policy.evaluate(generation: 22, nowUS: 5_000_000, subscribed: [1,4], notifying: [1,4], blocked: recovery.watchdogBlockedChannels)
        XCTAssertEqual(actions.retry, [5])
        XCTAssertFalse(actions.retry.contains(2))
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testSecondInsufficientEncryptionCallbackWaitsForInFlightProtectedRead() {
        var recovery = AlphaNotificationRecoveryGate()
        XCTAssertEqual(recovery.observeSubscribeCallback(channel: 2, errorCode: 15, errorDomain: "CBATTErrorDomain"), .requestProtectedRead)
        XCTAssertEqual(recovery.observeSubscribeCallback(channel: 5, errorCode: 15, errorDomain: "CBATTErrorDomain"), .ignored)
        XCTAssertTrue(recovery.isQueuedForProtectedRead(channel: 5, errorCode: 15, errorDomain: "CBATTErrorDomain"))
        XCTAssertFalse(recovery.isQueuedForProtectedRead(channel: 5, errorCode: 1, errorDomain: "CBATTErrorDomain"))
        XCTAssertEqual(recovery.observeProtectedReadResult(success: true), .retryChannel(2))
        XCTAssertEqual(recovery.nextRecoveryRetry(), .retryChannel(5))
    }
}

extension BLERequiredNotificationWatchdogTests {
    func testReconciledProtectedRetryDrainsNextQueuedChannel() {
        var recovery = AlphaNotificationRecoveryGate()
        var watchdog = BLERequiredNotificationWatchdog()
        XCTAssertTrue(watchdog.begin(generation: 33, nowUS: 0, deadlineUS: 30_000_000))
        XCTAssertEqual(recovery.observeSubscribeCallback(channel: 2, errorCode: 15, errorDomain: "CBATTErrorDomain"), .requestProtectedRead)
        XCTAssertEqual(recovery.observeSubscribeCallback(channel: 5, errorCode: 15, errorDomain: "CBATTErrorDomain"), .ignored)
        XCTAssertEqual(recovery.observeProtectedReadResult(success: true), .retryChannel(2))
        XCTAssertEqual(watchdog.reserveRetry(channel: 2, generation: 33), 1)
        let actions = watchdog.evaluate(generation: 33, nowUS: 5_000_000, subscribed: [1,4], notifying: [1,2,4], blocked: recovery.watchdogBlockedChannels)
        XCTAssertEqual(actions.confirmed, [2]); XCTAssertTrue(actions.retry.isEmpty)
        XCTAssertEqual(BLERequiredNotificationCallbackPolicy.afterConfirmation(&recovery), .retryChannel(5))
        XCTAssertEqual(watchdog.reserveRetry(channel: 5, generation: 33), 1)
        var health = BLEDiscoveryHealth()
        for channel in UInt8(0)...5 { health.markDiscovered(channel) }
        for channel in [UInt8(1),2,4,5] { health.markSubscribed(channel) }
        XCTAssertTrue(watchdog.claimActivation(generation: 33, nowUS: 6_000_000, health: health))
        XCTAssertFalse(watchdog.claimActivation(generation: 33, nowUS: 6_000_001, health: health))
        XCTAssertEqual(BLERequiredNotificationCallbackPolicy.afterConfirmation(&recovery), .ignored)
    }
}
