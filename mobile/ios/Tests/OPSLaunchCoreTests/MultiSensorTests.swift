import Foundation
import XCTest
@testable import OPSLaunchCore

final class MultiSensorTests: XCTestCase {
    func testOneFreshCandidateConnectsAtSettlingBoundary() {
        var policy = BLEDeviceDiscoveryPolicy()
        XCTAssertEqual(policy.start(generation: 7), .none)
        XCTAssertEqual(policy.discover(id: "A", name: "OPSLaunch A", rssi: -42, now: 10), .none)
        XCTAssertEqual(policy.settle(now: 11.9), .none)
        guard case .connect(let candidate) = policy.settle(now: 12) else {
            return XCTFail("expected one-device auto-connect")
        }
        XCTAssertEqual(candidate.id, "A")
    }

    func testMultipleCandidatesLatchExplicitPickerAndStableOrder() {
        var policy = BLEDeviceDiscoveryPolicy()
        _ = policy.start(generation: 2)
        XCTAssertEqual(policy.discover(id: "B", name: "Same", rssi: -30, now: 1), .none)
        guard case .choose(let candidates) = policy.discover(id: "A", name: "Same", rssi: -70, now: 1.2) else {
            return XCTFail("expected explicit picker")
        }
        XCTAssertEqual(candidates.map(\.id), ["B", "A"])
        XCTAssertEqual(policy.settle(now: 4), .none)
        guard case .choose(let refreshed) = policy.discover(
            id: "C", name: "Late", rssi: -20, now: 5) else {
            return XCTFail("explicit choice must remain latched after prior candidates expire")
        }
        XCTAssertEqual(refreshed.map(\.id), ["B", "A", "C"])
    }

    func testDuplicateAdvertisementsUpdateCandidateWithoutMovingItsRow() {
        var policy = BLEDeviceDiscoveryPolicy()
        _ = policy.start(generation: 3)
        _ = policy.discover(id: "A", name: "One", rssi: -60, now: 1)
        _ = policy.discover(id: "B", name: "Two", rssi: -50, now: 1.1)
        _ = policy.discover(id: "A", name: "Renamed", rssi: -40, now: 1.2)
        XCTAssertEqual(policy.candidates.map(\.id), ["A", "B"])
        XCTAssertEqual(policy.candidates[0].advertisedName, "Renamed")
        XCTAssertEqual(policy.candidates[0].firstSeenOrder, 0)
    }

    func testExpiredSingletonStartsFreshSettleWindow() {
        var policy = BLEDeviceDiscoveryPolicy()
        _ = policy.start(generation: 8)
        _ = policy.discover(id: "A", name: "One", rssi: -60, now: 0)
        XCTAssertEqual(policy.settle(now: 11), .none)
        _ = policy.discover(id: "B", name: "Two", rssi: -50, now: 12)
        XCTAssertEqual(policy.candidates.map(\.id), ["B"])
        XCTAssertEqual(policy.settle(now: 13.9), .none)
        guard case .connect(let candidate) = policy.settle(now: 14) else {
            return XCTFail("expected a fresh two-second settle window")
        }
        XCTAssertEqual(candidate.id, "B")
    }

    func testSelectionRejectsStaleOrUnknownCandidateAndNamesValidateBoundaries() {
        var policy = BLEDeviceDiscoveryPolicy()
        _ = policy.start(generation: 4)
        _ = policy.discover(id: "A", name: "One", rssi: -60, now: 1)
        XCTAssertEqual(policy.select(id: "missing", now: 1.5), .invalidSelection)
        XCTAssertTrue(policy.isScanning, "an invalid picker row must leave the scan usable")
        XCTAssertEqual(policy.select(id: "A", now: 12), .invalidSelection)
        XCTAssertTrue(policy.isScanning, "a stale picker row must leave the scan usable")
        XCTAssertEqual(DeviceNameContract.validate("éééééééééééé"), .valid)
        XCTAssertEqual(DeviceNameContract.validate(String(repeating: "é", count: 13)), .tooLong)
        XCTAssertEqual(DeviceNameContract.validate(" OPS"), .leadingOrTrailingWhitespace)
        XCTAssertEqual(DeviceNameContract.validate("x\u{0001}"), .controlCharacter)
    }

    func testSetDeviceNameUsesOpcodeNineAndNameTagTwo() throws {
        let message = try DeviceNameContract.setMessage(sequence: 9, name: "Garage")
        XCTAssertEqual(message.type, 6)
        XCTAssertEqual(message.field(tag: 1)?.value, Data([9]))
        XCTAssertEqual(message.field(tag: 2)?.value, Data("Garage".utf8))
        try BLECodec.validateSchema(message)
    }

    func testDeviceNameAvailabilityAllowsArmedReceivingButRejectsOwnerHeldStates() {
        func allows(_ state: ControllerState, rawHolding: Bool = false,
                    maintenanceReady: Bool = false) -> Bool {
            DeviceNameAvailabilityPolicy.allows(
                connected: true, namingSupported: true, sessionActive: true,
                state: state, rawHolding: rawHolding,
                maintenanceReady: maintenanceReady)
        }

        XCTAssertTrue(allows(.ready))
        XCTAssertTrue(allows(.receiving))
        XCTAssertFalse(allows(.processing))
        XCTAssertFalse(allows(.failed))
        XCTAssertFalse(allows(.disconnected))
        XCTAssertFalse(allows(.connecting))
        XCTAssertFalse(allows(.receiving, rawHolding: true))
        XCTAssertFalse(allows(.receiving, maintenanceReady: true))
        XCTAssertFalse(DeviceNameAvailabilityPolicy.allows(
            connected: true, namingSupported: true, sessionActive: true,
            state: .ready, rawEnabled: true))
        XCTAssertFalse(DeviceNameAvailabilityPolicy.allows(
            connected: true, namingSupported: true, sessionActive: true,
            state: .ready, rawModeUnconfirmed: true))
        XCTAssertEqual(
            DeviceNameAvailabilityPolicy.unavailableReason(
                connected: true, namingSupported: true, sessionActive: true,
                state: .ready, rawEnabled: true),
            "Turn off Raw SZ/IQ logging before renaming")
        XCTAssertFalse(DeviceNameAvailabilityPolicy.allows(
            connected: true, namingSupported: true, sessionActive: true,
            state: .receiving, firmwareVersion: "0.1.10"))
        XCTAssertTrue(DeviceNameAvailabilityPolicy.allows(
            connected: true, namingSupported: true, sessionActive: true,
            state: .ready, firmwareVersion: "0.1.10"))
        XCTAssertEqual(
            DeviceNameAvailabilityPolicy.unavailableReason(
                connected: true, namingSupported: true, sessionActive: true,
                state: .receiving, firmwareVersion: "0.1.10"),
            "Update sensor firmware to 0.1.12 before renaming while armed")
        XCTAssertEqual(
            DeviceNameAvailabilityPolicy.unavailableReason(
                connected: true, namingSupported: true, sessionActive: true,
                state: .processing),
            "Rename unavailable while processing")
    }

    func testSignalStrengthBarsUseStableRSSIThresholdsAndNeutralInvalidValues() {
        XCTAssertEqual(BLESignalStrength.bars(for: -45), 4)
        XCTAssertEqual(BLESignalStrength.bars(for: -60), 4)
        XCTAssertEqual(BLESignalStrength.bars(for: -61), 3)
        XCTAssertEqual(BLESignalStrength.bars(for: -70), 3)
        XCTAssertEqual(BLESignalStrength.bars(for: -71), 2)
        XCTAssertEqual(BLESignalStrength.bars(for: -80), 2)
        XCTAssertEqual(BLESignalStrength.bars(for: -81), 1)
        XCTAssertEqual(BLESignalStrength.bars(for: -100), 1)
        XCTAssertEqual(BLESignalStrength.bars(for: -121), 0)
        XCTAssertEqual(BLESignalStrength.bars(for: 127), 0)
    }

    func testNameSaveTransactionFencesPhasePeerGenerationAndReadback() {
        var transaction = BLEDeviceNameSaveTransaction(
            name: "Garage", sequence: 77, generation: 4, peerID: "A",
            phase: .waitingSubscription, nowUS: 100)
        XCTAssertFalse(transaction.isExpired(nowUS: 9_999_999))
        XCTAssertTrue(transaction.isExpired(nowUS: 10_000_100))
        transaction.advance(to: .waitingAck, nowUS: 20)
        XCTAssertFalse(transaction.acceptsAck(sequence: 77, generation: 5,
                                              peerID: "A", opcode: 9))
        XCTAssertFalse(transaction.acceptsAck(sequence: 77, generation: 4,
                                              peerID: "B", opcode: 9))
        XCTAssertFalse(transaction.acceptsAck(sequence: 77, generation: 4,
                                              peerID: "A", opcode: 8))
        XCTAssertTrue(transaction.acceptsAck(sequence: 77, generation: 4,
                                             peerID: "A", opcode: 9))
        transaction.advance(to: .waitingReadback, nowUS: 30)
        XCTAssertFalse(transaction.acceptsReadback(name: "Other", generation: 4, peerID: "A"))
        XCTAssertFalse(transaction.acceptsReadback(name: "Garage", generation: 4, peerID: "B"))
        XCTAssertTrue(transaction.acceptsReadback(name: "Garage", generation: 4, peerID: "A"))
    }

    func testNameSequenceReservationAvoidsFirmwareCacheReplayAndNormalCounter() {
        var correlator = AckCorrelator<String>(capacity: 4, initialSequence: 0)
        XCTAssertTrue(correlator.reserve("name", sequence: 0))
        XCTAssertFalse(correlator.reserve("different", sequence: 0))
        XCTAssertEqual(correlator.reserve("config"), 1)
        XCTAssertEqual(correlator.peek(sequence: 0), "name")
        XCTAssertEqual(correlator.peek(sequence: 1), "config")
        XCTAssertEqual(correlator.resolve(sequence: 0), "name")
        XCTAssertEqual(correlator.resolve(sequence: 1), "config")
    }
}
