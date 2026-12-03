import XCTest
@testable import OPSLaunchCore

final class DiagnosticsCompletenessTests: XCTestCase {
    func testCDeviceInfoFixtureRetainsAdvertisedRawCapability() throws {
        guard let path = ProcessInfo.processInfo.environment["OPS_DEVICE_INFO_FIXTURE"] else { throw XCTSkip("C DeviceInfo fixture not supplied") }
        let message = try BLECodec.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        try BLECodec.validateSchema(message)
        let info = try XCTUnwrap(AlphaDeviceInfo(message: message))
        XCTAssertEqual(info.firmware, "0.1.1")
        let field = try XCTUnwrap(message.field(tag: 4))
        XCTAssertEqual(field.wireType, .u32)
        let capabilities = BLECodec.readLE32(field.value, 0)
        XCTAssertEqual(capabilities, 0x7f)
        XCTAssertNotEqual(capabilities & 0x40, 0)
    }
    private let initialValues = DiagnosticConfigurationValues(
        thresholdTenthsMPH: 250, magnitude: 40, powerReduction: 0)
    private let appliedValues = DiagnosticConfigurationValues(
        thresholdTenthsMPH: 375, magnitude: 62, powerReduction: 3)

    func testTrackerKeepsDefaultsUnconfirmedAndSeparatesPendingProposalFromReadback() {
        var tracker = DiagnosticsConfigurationTracker(connectionID: "app-connection-1")

        XCTAssertNil(tracker.confirmed)
        tracker.stageProposal(expectedRevision: 40, values: appliedValues)
        XCTAssertEqual(tracker.proposal?.expectedRevision, 40)
        XCTAssertEqual(tracker.proposal?.proposedRevision, 41)
        XCTAssertEqual(tracker.proposal?.values, appliedValues)
        XCTAssertNil(tracker.confirmed)

        tracker.recordAck(
            timestampUS: 1_000, sequence: 12, status: 0,
            appliedRevision: 41, pendingRevision: 0, values: appliedValues,
            operation: .configSet, applicationOutcome: .accepted)

        XCTAssertEqual(tracker.confirmed?.appliedRevision, 41)
        XCTAssertEqual(tracker.confirmed?.pendingRevision, 0)
        XCTAssertEqual(tracker.confirmed?.values, appliedValues)
        XCTAssertNil(tracker.proposal)
        XCTAssertEqual(tracker.acknowledgements.count, 1)
    }

    func testTrackerLeavesUncorrelatedAndStaleAcksVisibleWithoutChangingConfirmedState() {
        var tracker = DiagnosticsConfigurationTracker(connectionID: "app-connection-1")
        tracker.recordAck(
            timestampUS: 2_000, sequence: 20, status: 0,
            appliedRevision: 40, pendingRevision: 0, values: initialValues,
            operation: .uncorrelated, applicationOutcome: .uncorrelated)
        XCTAssertNil(tracker.confirmed)

        tracker.stageProposal(expectedRevision: 40, values: appliedValues)
        tracker.recordAck(
            timestampUS: 2_001, sequence: 21, status: 0,
            appliedRevision: 99, pendingRevision: 0, values: appliedValues,
            operation: .configSet, applicationOutcome: .rejectedStaleReadback)

        XCTAssertNil(tracker.confirmed)
        XCTAssertNil(tracker.proposal)
        XCTAssertEqual(tracker.acknowledgements.map(\.applicationOutcome),
                       [.uncorrelated, .rejectedStaleReadback])
    }

    func testValidatedDeviceInfoAndConfigAckFixturesRetainCompleteEvidence() throws {
        let infoMessage = BLEMessage(type: 1, sequence: 7, fields: [
            BLEField(tag: 1, wireType: .utf8, value: Data("OPSLaunch-ESP32".utf8)),
            BLEField(tag: 2, wireType: .utf8, value: Data("0.1.0".utf8)),
            BLEField(tag: 3, wireType: .utf8, value: Data("OP/1.0".utf8)),
            BLEField(tag: 4, wireType: .u32, value: Data([0x3f, 0, 0, 0])),
            BLEField(tag: 5, wireType: .bytes,
                     value: Data([0x24, 0x6f, 0x28, 0x12, 0x34, 0x56])),
            BLEField(tag: 6, wireType: .utf8, value: Data("1.3.2".utf8))
        ])
        try BLECodec.validateSchema(infoMessage)
        let info = try XCTUnwrap(AlphaDeviceInfo(message: infoMessage))

        var tracker = DiagnosticsConfigurationTracker(connectionID: "app-connection-1")
        tracker.setDeviceInfo(DiagnosticDeviceInfo(
            model: info.model, espFirmware: info.firmware, xmcFirmware: info.xmcFirmware,
            advertisedProtocol: info.protocolVersion,
            advertisedCapabilities: BLECodec.readLE32(infoMessage.field(tag: 4)!.value, 0),
            advertisedStableIdentifier: info.stableIdentifier,
            coreBluetoothIdentifier: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))

        let ackMessage = BLEMessage(type: 5, sequence: 8, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([0])),
            BLEField(tag: 2, wireType: .u32, value: Data([41, 0, 0, 0])),
            BLEField(tag: 3, wireType: .u32, value: Data([0, 0, 0, 0])),
            BLEField(tag: 4, wireType: .u16, value: Data([0x77, 0x01])),
            BLEField(tag: 5, wireType: .u16, value: Data([62, 0])),
            BLEField(tag: 6, wireType: .u8, value: Data([3]))
        ])
        try BLECodec.validateSchema(ackMessage)
        let ackValues = DiagnosticConfigurationValues(
            thresholdTenthsMPH: BLECodec.readLE16(ackMessage.field(tag: 4)!.value, 0),
            magnitude: BLECodec.readLE16(ackMessage.field(tag: 5)!.value, 0),
            powerReduction: ackMessage.field(tag: 6)!.value[0])
        tracker.recordAck(
            timestampUS: 4_000, sequence: ackMessage.sequence, status: 0,
            appliedRevision: BLECodec.readLE32(ackMessage.field(tag: 2)!.value, 0),
            pendingRevision: BLECodec.readLE32(ackMessage.field(tag: 3)!.value, 0),
            values: ackValues, operation: .configGet, applicationOutcome: .accepted)

        XCTAssertEqual(tracker.deviceInfo?.advertisedStableIdentifier, "246f28123456")
        XCTAssertEqual(tracker.deviceInfo?.espFirmware, "0.1.0")
        XCTAssertEqual(tracker.deviceInfo?.xmcFirmware, "1.3.2")
        XCTAssertEqual(tracker.confirmed?.values.thresholdTenthsMPH, 375)
        XCTAssertEqual(tracker.confirmed?.values.magnitude, 62)
        XCTAssertEqual(tracker.confirmed?.values.powerReduction, 3)

        let failedAck = BLEMessage(type: 5, sequence: 9, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([4])),
            BLEField(tag: 2, wireType: .u32, value: Data([41, 0, 0, 0])),
            BLEField(tag: 3, wireType: .u32, value: Data([0, 0, 0, 0])),
            BLEField(tag: 4, wireType: .u16, value: Data([0x77, 0x01])),
            BLEField(tag: 5, wireType: .u16, value: Data([62, 0])),
            BLEField(tag: 6, wireType: .u8, value: Data([3]))
        ])
        try BLECodec.validateSchema(failedAck)
        tracker.recordAck(
            timestampUS: 4_001, sequence: failedAck.sequence, status: 4,
            appliedRevision: 41, pendingRevision: 0, values: ackValues,
            operation: .configSet, applicationOutcome: .rejectedFirmwareStatus)
        XCTAssertEqual(tracker.confirmed?.values.thresholdTenthsMPH, 375)
        XCTAssertEqual(tracker.acknowledgements.last?.statusDescription, "firmware_status_4")
    }

    func testTrackerResetsCurrentEvidenceAcrossConnectionsAndClearKeepsLiveEvidence() {
        var tracker = DiagnosticsConfigurationTracker(connectionID: "app-connection-1")
        let device = DiagnosticDeviceInfo(
            model: "OPSLaunch-ESP32", espFirmware: "0.1.0", xmcFirmware: "1.3.2",
            advertisedProtocol: "OP/1.0", advertisedCapabilities: 0x3f,
            advertisedStableIdentifier: "246f28123456",
            coreBluetoothIdentifier: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")
        tracker.setDeviceInfo(device)
        tracker.recordAck(
            timestampUS: 3_000, sequence: 30, status: 0,
            appliedRevision: 41, pendingRevision: 0, values: appliedValues,
            operation: .configGet, applicationOutcome: .accepted)
        tracker.clearAcknowledgements()
        XCTAssertEqual(tracker.deviceInfo, device)
        XCTAssertEqual(tracker.confirmed?.appliedRevision, 41)
        XCTAssertTrue(tracker.acknowledgements.isEmpty)

        tracker.resetCurrentConnection()
        XCTAssertNil(tracker.currentConnectionID)
        XCTAssertNil(tracker.deviceInfo)
        XCTAssertNil(tracker.confirmed)
        XCTAssertTrue(tracker.acknowledgements.isEmpty)

        tracker.beginConnection("app-connection-2")
        XCTAssertEqual(tracker.currentConnectionID, "app-connection-2")
        XCTAssertNil(tracker.confirmed)
    }

    func testTrackerBoundsAckHistoryAndCarriesConnectionProvenance() {
        var tracker = DiagnosticsConfigurationTracker(connectionID: "app-connection-1")
        for sequence in 0..<50 {
            tracker.recordAck(
                timestampUS: UInt64(sequence), sequence: UInt32(sequence), status: 0,
                appliedRevision: 1, pendingRevision: 0, values: initialValues,
                operation: .unsolicited, applicationOutcome: .uncorrelated)
        }

        XCTAssertEqual(tracker.acknowledgements.count,
                       DiagnosticsSnapshot.maxRecentConfigurationAcks)
        XCTAssertEqual(tracker.acknowledgements.first?.envelopeSequence, 10)
        XCTAssertTrue(tracker.acknowledgements.allSatisfy {
            $0.connectionID == "app-connection-1"
        })
    }

    func testImportedConfigurationEvidenceAlsoBoundsAckHistory() throws {
        let record = DiagnosticConfigAckRecord(
            receiptTimestampUS: 1, envelopeSequence: 1, status: 0,
            appliedRevision: 1, pendingRevision: 0, values: initialValues,
            requestOperation: .uncorrelated, applicationOutcome: .uncorrelated,
            connectionID: "app-connection-1")
        let recordObject = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(record)) as? [String: Any])
        let rawObject: [String: Any] = [
            "connection_id": "app-connection-1",
            "acknowledgements": Array(repeating: recordObject, count: 80),
        ]
        let decoded = try JSONDecoder().decode(
            DiagnosticConfigurationEvidence.self,
            from: JSONSerialization.data(withJSONObject: rawObject))
        XCTAssertEqual(decoded.acknowledgements.count,
                       DiagnosticsSnapshot.maxRecentConfigurationAcks)
    }

    func testSnapshotDecodesLegacyJSONWithoutCompletenessFields() throws {
        let legacy = #"{"generated_at":"2026-10-06T00:00:00Z","state":"ready","status":"Ready","protocol_version":"OP/1.0","transport":"live","connected":false,"bonded":false,"ble_health":{"discovered":0,"required":6,"notifications":0,"required_notifications":4,"connected":false,"bonded":false},"counters":{"transport_tx_frames":0,"rx_messages":0,"decoded_messages":0,"accepted_shots":0},"last_protocol_error":null,"last_configuration_error":null,"latest_shot":null,"shots":[],"protocol_records":[],"transport_records":[],"gatt_characteristics":[],"ble_errors":[],"subscription_events":[]}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(DiagnosticsSnapshot.self, from: legacy)

        XCTAssertNil(decoded.deviceInfo)
        XCTAssertNil(decoded.configuration)
        XCTAssertNil(decoded.appVersion)
        XCTAssertNil(decoded.appBuild)
    }
}
