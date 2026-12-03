// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum BLEProtocolDiagnostic {
    public static func valueUpdateFailure(channel: UInt8?) -> String {
        guard let channel, channel < BLEDiscoveryHealth.requiredCharacteristicCount else {
            return "BLE value update failed · unknown channel"
        }
        return "BLE value update failed · channel \(channel)"
    }
}

/// Stable, human-readable meaning for an OP/1.0 envelope type.
public struct ProtocolSemantic: Codable, Equatable {
    public let name: String
    public let purpose: String

    public init(name: String, purpose: String) {
        self.name = name
        self.purpose = purpose
    }

    public static func forType(_ type: UInt8) -> Self {
        switch type {
        case 1: return Self(name: "device_info", purpose: "device identity and capabilities")
        case 2: return Self(name: "controller_status", purpose: "controller state and health")
        case 3: return Self(name: "config_get", purpose: "configuration read request")
        case 4: return Self(name: "config_set", purpose: "configuration update request")
        case 5: return Self(name: "config_ack", purpose: "configuration response")
        case 6: return Self(name: "command", purpose: "controller command")
        case 7: return Self(name: "command_ack", purpose: "command outcome")
        case 8: return Self(name: "shot_result", purpose: "accepted shot metrics")
        case 9: return Self(name: "startup_diagnostic", purpose: "startup and fault diagnostics")
        case 10: return Self(name: "maintenance_set", purpose: "maintenance credentials request")
        case 11: return Self(name: "maintenance_ack", purpose: "maintenance outcome")
        case 12: return Self(name: "ota_status", purpose: "OTA progress and outcome")
        default: return Self(name: "unknown_type_\(type)", purpose: "unknown protocol message")
        }
    }
}

public struct DiagnosticBLEHealth: Codable, Equatable {
    public let discovered: Int
    public let required: Int
    public let notifications: Int
    public let requiredNotifications: Int
    public let connected: Bool
    public let bonded: Bool

    public init(discovered: Int, required: Int, notifications: Int,
                requiredNotifications: Int, connected: Bool = false,
                bonded: Bool = false) {
        self.discovered = discovered
        self.required = required
        self.notifications = notifications
        self.requiredNotifications = requiredNotifications
        self.connected = connected
        self.bonded = bonded
    }

    private enum CodingKeys: String, CodingKey {
        case discovered, required, notifications
        case requiredNotifications = "required_notifications"
        case connected, bonded
    }
}

public struct DiagnosticsCounters: Codable, Equatable {
    public let transportTXFrames: UInt32
    public let rxMessages: UInt32
    public let decodedMessages: UInt32
    public let acceptedShots: UInt32

    public init(transportTXFrames: UInt32, rxMessages: UInt32,
                decodedMessages: UInt32, acceptedShots: UInt32) {
        self.transportTXFrames = transportTXFrames
        self.rxMessages = rxMessages
        self.decodedMessages = decodedMessages
        self.acceptedShots = acceptedShots
    }

    private enum CodingKeys: String, CodingKey {
        case transportTXFrames = "transport_tx_frames"
        case rxMessages = "rx_messages"
        case decodedMessages = "decoded_messages"
        case acceptedShots = "accepted_shots"
    }
}

/// Bounded terminal controller failure evidence carried by optional Status
/// tag 5. The wire record is intentionally scalar and versioned so older
/// firmware/status packets remain usable when the extension is absent.
public struct DiagnosticControllerFailure: Codable, Equatable {
    public let receivedAt: String
    public let captureSequence: UInt32
    public let snapshotGeneration: UInt32
    public let controllerFailure: UInt8
    public let controllerFailureName: String
    public let parserReason: UInt8
    public let parserReasonName: String
    public let parserBytesReceived: UInt32
    public let parserProgressAvailable: Bool
    public let validityMask: UInt16
    public let iCount: UInt16
    public let qCount: UInt16
    public let szCount: UInt16

    public init?(bytes: Data, receivedAt: String) {
        guard bytes.count == 24, bytes[0] == 1, bytes[1] != 0,
              bytes[3] & 0xfe == 0 else { return nil }
        let progress = bytes[3] & 1 != 0
        let validityMask = BLECodec.readLE16(bytes, 16)
        let iCount = BLECodec.readLE16(bytes, 18)
        let qCount = BLECodec.readLE16(bytes, 20)
        let szCount = BLECodec.readLE16(bytes, 22)
        guard progress || (validityMask == 0 && iCount == 0 && qCount == 0 && szCount == 0) else {
            return nil
        }
        self.receivedAt = receivedAt
        captureSequence = BLECodec.readLE32(bytes, 4)
        snapshotGeneration = BLECodec.readLE32(bytes, 8)
        controllerFailure = bytes[1]
        controllerFailureName = Self.controllerFailureName(bytes[1])
        parserReason = bytes[2]
        parserReasonName = Self.parserReasonName(bytes[2])
        parserBytesReceived = BLECodec.readLE32(bytes, 12)
        parserProgressAvailable = progress
        self.validityMask = validityMask
        self.iCount = iCount
        self.qCount = qCount
        self.szCount = szCount
    }

    public static func controllerFailureName(_ raw: UInt8) -> String {
        switch raw {
        case 1: return "parser"
        case 2: return "processing"
        case 3: return "config_apply"
        case 4: return "sequence"
        case 5: return "memory"
        default: return "unknown_\(raw)"
        }
    }

    public static func parserReasonName(_ raw: UInt8) -> String {
        switch raw {
        case 0: return "none"
        case 1: return "uart_error"
        case 2: return "reset"
        case 3: return "cancelled"
        case 4: return "incomplete_capture"
        case 5: return "malformed_json"
        case 6: return "invalid_number"
        case 7: return "duplicate_field"
        case 8: return "count_mismatch"
        case 9: return "unsupported_unit"
        case 10: return "unsupported_legacy_format"
        case 11: return "line_overflow"
        case 12: return "token_overflow"
        case 13: return "capture_overflow"
        case 14: return "sz_overflow"
        case 15: return "stack_overflow"
        case 16: return "unexpected_message"
        default: return "unknown_\(raw)"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case receivedAt = "received_at"
        case captureSequence = "capture_sequence"
        case snapshotGeneration = "snapshot_generation"
        case controllerFailure = "controller_failure"
        case controllerFailureName = "controller_failure_name"
        case parserReason = "parser_reason"
        case parserReasonName = "parser_reason_name"
        case parserBytesReceived = "parser_bytes_received"
        case parserProgressAvailable = "parser_progress_available"
        case validityMask = "validity_mask"
        case iCount = "i_count"
        case qCount = "q_count"
        case szCount = "sz_count"
    }
}

/// Keeps one terminal failure record scoped to the selected controller. A
/// reconnect to the same controller retains its last record until a newer
/// record arrives; selecting a different controller clears the old record
/// before that controller's first Status packet is received.
public struct DiagnosticControllerFailureRetention: Equatable {
    public private(set) var deviceIdentifier: String?
    public private(set) var failure: DiagnosticControllerFailure?

    public init(deviceIdentifier: String? = nil,
                failure: DiagnosticControllerFailure? = nil) {
        self.deviceIdentifier = deviceIdentifier
        self.failure = failure
    }

    public mutating func observe(identifier: String,
                                 failure: DiagnosticControllerFailure?) {
        if deviceIdentifier != identifier {
            deviceIdentifier = identifier
            self.failure = nil
        }
        if let failure {
            self.failure = failure
        }
    }
}

public struct DiagnosticMetricRecord: Codable, Equatable {
    public let id: UInt16
    public let value: Double?
    public let unit: String
    public let status: String
    public let source: String?
    public let kind: String?
    public let validity: String?
    public let reason: String?
    public let confidence: Float?
    public let present: Bool?

    public init(id: UInt16, value: Double?, unit: String, status: String,
                source: String? = nil, kind: String? = nil, validity: String? = nil,
                reason: String? = nil, confidence: Float? = nil, present: Bool? = nil) {
        self.id = id; self.value = value; self.unit = unit; self.status = status
        self.source = source; self.kind = kind; self.validity = validity; self.reason = reason
        self.confidence = confidence; self.present = present
    }
}

public struct DiagnosticShotRecord: Codable, Equatable {
    public let sequence: UInt32
    public let timestampUS: UInt64
    public let metrics: [DiagnosticMetricRecord]
    public let analysisProfile: LaunchAnalysisProfile?
    public let launchEvidenceIssue: String?
    public let speedPairQuality: SpeedAssociationQuality?
    public let speedPairRatio: Double?
    public let carryFallbackEstimate: CarryFallbackEstimate?
    public let experimentalIQAnalysis: ExperimentalIQShotAnalysis?
    public let processorProvenance: String?
    public let processingTiming: ShotProcessingTiming?

    public init(sequence: UInt32, timestampUS: UInt64, metrics: [DiagnosticMetricRecord],
                analysisProfile: LaunchAnalysisProfile? = nil, launchEvidenceIssue: String? = nil,
                speedPairQuality: SpeedAssociationQuality? = nil, speedPairRatio: Double? = nil,
                carryFallbackEstimate: CarryFallbackEstimate? = nil,
                experimentalIQAnalysis: ExperimentalIQShotAnalysis? = nil,
                processorProvenance: String? = nil,
                processingTiming: ShotProcessingTiming? = nil) {
        self.sequence = sequence
        self.timestampUS = timestampUS
        self.metrics = metrics
        self.analysisProfile = analysisProfile
        self.launchEvidenceIssue = launchEvidenceIssue
        self.speedPairQuality = speedPairQuality; self.speedPairRatio = speedPairRatio
        self.carryFallbackEstimate = carryFallbackEstimate
        self.experimentalIQAnalysis = experimentalIQAnalysis
        self.processorProvenance = processorProvenance
        self.processingTiming = processingTiming
    }

    private enum CodingKeys: String, CodingKey {
        case sequence
        case timestampUS = "timestamp_us"
        case metrics
        case analysisProfile = "analysis_profile"
        case launchEvidenceIssue = "launch_evidence_issue"
        case speedPairQuality = "speed_pair_quality"
        case speedPairRatio = "speed_pair_ratio"
        case carryFallbackEstimate = "carry_fallback_estimate"
        case experimentalIQAnalysis = "experimental_iq_analysis"
        case processorProvenance = "processor_provenance"
        case processingTiming = "processing_timing"
    }
}

public struct DiagnosticProtocolRecord: Codable, Equatable {
    public let direction: String?
    public let type: UInt8
    public let name: String
    public let purpose: String
    public let sequence: UInt32
    public let tags: [UInt8]
    public let byteCount: Int
    public let hexPreview: String?
    public let redactedBytes: Bool

    public init(direction: String?, type: UInt8, sequence: UInt32, tags: [UInt8],
                byteCount: Int, hexPreview: String?, redactedBytes: Bool) {
        self.direction = direction
        self.type = type
        let semantic = ProtocolSemantic.forType(type)
        self.name = semantic.name
        self.purpose = semantic.purpose
        self.sequence = sequence
        self.tags = tags
        self.byteCount = byteCount
        self.hexPreview = redactedBytes ? nil : hexPreview
        self.redactedBytes = redactedBytes
    }

    private enum CodingKeys: String, CodingKey {
        case direction, type, name, purpose, sequence, tags
        case byteCount = "byte_count"
        case hexPreview = "hex_preview"
        case redactedBytes = "redacted_bytes"
    }
}

public struct DiagnosticTransportRecord: Codable, Equatable {
    public let timestampUS: UInt64
    public let direction: String
    public let byteCount: Int
    public let purpose: String
    public let channel: UInt8?
    public let fragmentIndex: UInt16?
    public let fragmentCount: UInt16?
    public let hexPreview: String?
    public let redactedBytes: Bool

    public init(timestampUS: UInt64, direction: String, byteCount: Int, purpose: String,
                channel: UInt8?, fragmentIndex: UInt16?, fragmentCount: UInt16?,
                hexPreview: String?, redactedBytes: Bool) {
        self.timestampUS = timestampUS
        self.direction = direction
        self.byteCount = byteCount
        self.purpose = purpose
        self.channel = channel
        self.fragmentIndex = fragmentIndex
        self.fragmentCount = fragmentCount
        self.hexPreview = redactedBytes ? nil : hexPreview
        self.redactedBytes = redactedBytes
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUS = "timestamp_us"
        case direction
        case byteCount = "byte_count"
        case purpose, channel
        case fragmentIndex = "fragment_index"
        case fragmentCount = "fragment_count"
        case hexPreview = "hex_preview"
        case redactedBytes = "redacted_bytes"
    }
}

public struct DiagnosticGATTCharacteristicRecord: Codable, Equatable {
    public let channel: UInt8
    public let propertyBits: UInt
    public let isNotifying: Bool

    public init(channel: UInt8, propertyBits: UInt, isNotifying: Bool) {
        self.channel = channel
        self.propertyBits = propertyBits
        self.isNotifying = isNotifying
    }

    private enum CodingKeys: String, CodingKey {
        case channel
        case propertyBits = "property_bits"
        case isNotifying = "is_notifying"
    }
}

public struct DiagnosticBLEErrorRecord: Codable, Equatable {
    public let timestampUS: UInt64
    public let operation: String
    public let channel: UInt8?
    public let domain: String
    public let code: Int

    public init(timestampUS: UInt64, operation: String, channel: UInt8?,
                domain: String, code: Int) {
        self.timestampUS = timestampUS
        self.operation = operation
        self.channel = channel
        self.domain = domain
        self.code = code
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUS = "timestamp_us"
        case operation, channel, domain, code
    }
}

/// Bounded evidence for one malformed, expired, or otherwise rejected ATT
/// fragment. The header and preview are intentionally capped so diagnostics
/// can explain recovery without retaining a raw notification stream.
public struct DiagnosticBLEFragmentRecord: Codable, Equatable {
    public let timestampUS: UInt64
    public let channel: UInt8?
    public let reason: String
    public let byteCount: Int
    public let flags: UInt8?
    public let transferID: UInt16?
    public let totalLength: UInt16?
    public let offset: UInt16?
    public let headerHex: String?
    public let previewHex: String?

    public init(timestampUS: UInt64, channel: UInt8?, reason: String,
                byteCount: Int, flags: UInt8?, transferID: UInt16?,
                totalLength: UInt16?, offset: UInt16?, headerHex: String?,
                previewHex: String?) {
        self.timestampUS = timestampUS
        self.channel = channel
        self.reason = String(reason.prefix(96))
        self.byteCount = min(max(byteCount, 0), 768)
        self.flags = flags
        self.transferID = transferID
        self.totalLength = totalLength
        self.offset = offset
        self.headerHex = headerHex.map { String($0.prefix(16)) }
        self.previewHex = previewHex.map { String($0.prefix(32)) }
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUS = "timestamp_us"
        case channel, reason
        case byteCount = "byte_count"
        case flags
        case transferID = "transfer_id"
        case totalLength = "total_length"
        case offset
        case headerHex = "header_hex"
        case previewHex = "preview_hex"
    }
}

/// Bounded evidence for a valid START that replaced an expired partial
/// transfer. This is a recovery fact, not a current error condition.
public struct DiagnosticBLEFragmentTransitionRecord: Codable, Equatable {
    public let timestampUS: UInt64
    /// Monotonic uptime used to decide that the partial transfer expired.
    /// `timestampUS` remains the calendar epoch at receipt for exported
    /// diagnostics and is therefore directly comparable with other records.
    public let monotonicTimestampUS: UInt64?
    public let expiredTransferID: UInt16
    public let expiredTotalLength: UInt16
    public let expiredReceivedLength: Int
    public let newTransferID: UInt16
    public let reason: String

    public init(timestampUS: UInt64, monotonicTimestampUS: UInt64? = nil,
                expiredTransferID: UInt16,
                expiredTotalLength: UInt16, expiredReceivedLength: Int,
                newTransferID: UInt16, reason: String) {
        self.timestampUS = timestampUS
        self.monotonicTimestampUS = monotonicTimestampUS
        self.expiredTransferID = expiredTransferID
        self.expiredTotalLength = expiredTotalLength
        self.expiredReceivedLength = max(0, expiredReceivedLength)
        self.newTransferID = newTransferID
        self.reason = String(reason.prefix(96))
    }

    public init(_ transition: BLEFragmentExpiryTransition,
                receiptTimestampUS: UInt64) {
        self.init(timestampUS: receiptTimestampUS,
                  monotonicTimestampUS: transition.timestampUS,
                  expiredTransferID: transition.expiredTransferID,
                  expiredTotalLength: transition.expiredTotalLength,
                  expiredReceivedLength: transition.expiredReceivedLength,
                  newTransferID: transition.newTransferID,
                  reason: transition.reason)
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUS = "timestamp_us"
        case monotonicTimestampUS = "monotonic_timestamp_us"
        case expiredTransferID = "expired_transfer_id"
        case expiredTotalLength = "expired_total_length"
        case expiredReceivedLength = "expired_received_length"
        case newTransferID = "new_transfer_id"
        case reason
    }
}

/// Bounded subscription and recovery evidence for one live BLE session.
/// `retryOrdinal` is zero for the initial request and one for the sole
/// channel 2 recovery request.
public struct DiagnosticBLESubscriptionEventRecord: Codable, Equatable {
    public let timestampUS: UInt64
    public let event: String
    public let channel: UInt8?
    public let retryOrdinal: UInt8
    public let reason: String?
    public let isNotifying: Bool?
    public let errorDomain: String?
    public let errorCode: Int?

    public init(timestampUS: UInt64, event: String, channel: UInt8?,
                retryOrdinal: UInt8 = 0, reason: String? = nil,
                isNotifying: Bool? = nil, errorDomain: String? = nil,
                errorCode: Int? = nil) {
        self.timestampUS = timestampUS
        self.event = event
        self.channel = channel
        self.retryOrdinal = retryOrdinal
        self.reason = reason
        self.isNotifying = isNotifying
        self.errorDomain = errorDomain
        self.errorCode = errorCode
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUS = "timestamp_us"
        case event, channel
        case retryOrdinal = "retry_ordinal"
        case reason
        case isNotifying = "is_notifying"
        case errorDomain = "error_domain"
        case errorCode = "error_code"
    }
}

/// Decoded DeviceInfo values from the current live BLE session. The
/// CoreBluetooth identifier is deliberately separate from the firmware's
/// advertised stable identifier; the former is app-local persistence state.
public struct DiagnosticDeviceInfo: Codable, Equatable {
    public let model: String
    public let espFirmware: String
    public let xmcFirmware: String?
    public let advertisedProtocol: String
    public let advertisedCapabilities: UInt32?
    public let processorProvenance: String
    public let advertisedStableIdentifier: String
    public let coreBluetoothIdentifier: String?
    public let deviceName: String?
    public let hasCustomName: Bool?
    public let namingSupported: Bool

    public init(model: String, espFirmware: String, xmcFirmware: String?,
                advertisedProtocol: String, advertisedCapabilities: UInt32?,
                advertisedStableIdentifier: String,
                coreBluetoothIdentifier: String?,
                processorProvenance: String = "ops243_sz_coherent-v2",
                deviceName: String? = nil, hasCustomName: Bool? = nil,
                namingSupported: Bool = false) {
        self.model = model
        self.espFirmware = espFirmware
        self.xmcFirmware = xmcFirmware
        self.advertisedProtocol = advertisedProtocol
        self.advertisedCapabilities = advertisedCapabilities
        self.processorProvenance = processorProvenance
        self.advertisedStableIdentifier = advertisedStableIdentifier
        self.coreBluetoothIdentifier = coreBluetoothIdentifier
        self.deviceName = deviceName
        self.hasCustomName = hasCustomName
        self.namingSupported = namingSupported
    }

    private enum CodingKeys: String, CodingKey {
        case model
        case espFirmware = "esp_firmware"
        case xmcFirmware = "xmc_firmware"
        case advertisedProtocol = "advertised_protocol"
        case advertisedCapabilities = "advertised_capabilities"
        case processorProvenance = "processor_provenance"
        case advertisedStableIdentifier = "advertised_stable_identifier"
        case coreBluetoothIdentifier = "core_bluetooth_identifier"
        case deviceName = "device_name"
        case hasCustomName = "has_custom_name"
        case namingSupported = "naming_supported"
    }
}

/// Full configuration values in the protocol's native units. Threshold is
/// deliberately retained as tenths of a mile per hour; no whole-mph display
/// conversion belongs in diagnostics evidence.
public struct DiagnosticConfigurationValues: Codable, Equatable {
    public let thresholdTenthsMPH: UInt16
    public let magnitude: UInt16
    public let powerReduction: UInt8

    public init(thresholdTenthsMPH: UInt16, magnitude: UInt16, powerReduction: UInt8) {
        self.thresholdTenthsMPH = thresholdTenthsMPH
        self.magnitude = magnitude
        self.powerReduction = powerReduction
    }

    public init(_ values: ConfigEditor.Values) {
        self.init(thresholdTenthsMPH: values.thresholdTenthsMPH,
                  magnitude: values.magnitude, powerReduction: values.powerReduction)
    }

    private enum CodingKeys: String, CodingKey {
        case thresholdTenthsMPH = "threshold_tenths_mph"
        case magnitude
        case powerReduction = "power_reduction"
    }
}

public struct DiagnosticConfigurationConfirmation: Codable, Equatable {
    public let appliedRevision: UInt32
    public let pendingRevision: UInt32
    public let values: DiagnosticConfigurationValues

    public init(appliedRevision: UInt32, pendingRevision: UInt32,
                values: DiagnosticConfigurationValues) {
        self.appliedRevision = appliedRevision
        self.pendingRevision = pendingRevision
        self.values = values
    }

    private enum CodingKeys: String, CodingKey {
        case appliedRevision = "applied_revision"
        case pendingRevision = "pending_revision"
        case values
    }
}

public struct DiagnosticConfigurationProposal: Codable, Equatable {
    public let expectedRevision: UInt32
    public let proposedRevision: UInt32
    public let values: DiagnosticConfigurationValues

    public init(expectedRevision: UInt32, proposedRevision: UInt32,
                values: DiagnosticConfigurationValues) {
        self.expectedRevision = expectedRevision
        self.proposedRevision = proposedRevision
        self.values = values
    }

    private enum CodingKeys: String, CodingKey {
        case expectedRevision = "expected_revision"
        case proposedRevision = "proposed_revision"
        case values
    }
}

public enum DiagnosticConfigAckOperation: String, Codable, Equatable {
    case configGet = "config_get"
    case configSet = "config_set"
    case unsolicited
    case uncorrelated
}

public enum DiagnosticConfigApplicationOutcome: String, Codable, Equatable {
    case accepted
    case rejectedFirmwareStatus = "rejected_firmware_status"
    case rejectedStaleReadback = "rejected_stale_readback"
    case rejectedIncompleteReadback = "rejected_incomplete_readback"
    case rejectedInvalidReadback = "rejected_invalid_readback"
    case uncorrelated
}

/// One schema-valid ConfigAck as received by the phone. Optional readback
/// fields keep malformed/future data visibly unknown if a caller constructs a
/// record outside the validated BLE path; validated firmware ACKs populate all
/// six status/readback values.
public struct DiagnosticConfigAckRecord: Codable, Equatable {
    public let receiptTimestampUS: UInt64
    public let envelopeSequence: UInt32
    public let status: UInt8
    public let statusDescription: String
    public let appliedRevision: UInt32?
    public let pendingRevision: UInt32?
    public let values: DiagnosticConfigurationValues?
    public let requestOperation: DiagnosticConfigAckOperation
    public let applicationOutcome: DiagnosticConfigApplicationOutcome
    public let connectionID: String?

    public init(receiptTimestampUS: UInt64, envelopeSequence: UInt32, status: UInt8,
                appliedRevision: UInt32?, pendingRevision: UInt32?,
                values: DiagnosticConfigurationValues?,
                requestOperation: DiagnosticConfigAckOperation,
                applicationOutcome: DiagnosticConfigApplicationOutcome,
                connectionID: String?) {
        self.receiptTimestampUS = receiptTimestampUS
        self.envelopeSequence = envelopeSequence
        self.status = status
        self.statusDescription = status == 0 ? "success" : "firmware_status_\(status)"
        self.appliedRevision = appliedRevision
        self.pendingRevision = pendingRevision
        self.values = values
        self.requestOperation = requestOperation
        self.applicationOutcome = applicationOutcome
        self.connectionID = connectionID
    }

    private enum CodingKeys: String, CodingKey {
        case receiptTimestampUS = "receipt_timestamp_us"
        case envelopeSequence = "envelope_sequence"
        case status
        case statusDescription = "status_description"
        case appliedRevision = "applied_revision"
        case pendingRevision = "pending_revision"
        case values
        case requestOperation = "request_operation"
        case applicationOutcome = "application_outcome"
        case connectionID = "connection_id"
    }
}

/// Bounded current-session configuration evidence plus app-local ACK history.
public struct DiagnosticConfigurationEvidence: Codable, Equatable {
    public let connectionID: String?
    public let confirmed: DiagnosticConfigurationConfirmation?
    public let localProposal: DiagnosticConfigurationProposal?
    public let acknowledgements: [DiagnosticConfigAckRecord]

    public init(connectionID: String?, confirmed: DiagnosticConfigurationConfirmation?,
                localProposal: DiagnosticConfigurationProposal?,
                acknowledgements: [DiagnosticConfigAckRecord]) {
        self.connectionID = connectionID
        self.confirmed = confirmed
        self.localProposal = localProposal
        self.acknowledgements = Array(acknowledgements.suffix(
            DiagnosticsSnapshot.maxRecentConfigurationAcks))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            connectionID: try container.decodeIfPresent(String.self, forKey: .connectionID),
            confirmed: try container.decodeIfPresent(
                DiagnosticConfigurationConfirmation.self, forKey: .confirmed),
            localProposal: try container.decodeIfPresent(
                DiagnosticConfigurationProposal.self, forKey: .localProposal),
            acknowledgements: try container.decodeIfPresent(
                [DiagnosticConfigAckRecord].self, forKey: .acknowledgements) ?? [])
    }

    private enum CodingKeys: String, CodingKey {
        case connectionID = "connection_id"
        case confirmed
        case localProposal = "local_proposal"
        case acknowledgements
    }
}

/// Core-only projection used by BLEViewModel. It does not issue BLE traffic
/// or alter ConfigEditor semantics; callers provide the validated ACK outcome.
public struct DiagnosticsConfigurationTracker: Equatable {
    public private(set) var currentConnectionID: String?
    public private(set) var deviceInfo: DiagnosticDeviceInfo?
    public private(set) var confirmed: DiagnosticConfigurationConfirmation?
    public private(set) var proposal: DiagnosticConfigurationProposal?
    public private(set) var acknowledgements: [DiagnosticConfigAckRecord] = []

    public init(connectionID: String? = nil) {
        self.currentConnectionID = connectionID
    }

    public mutating func beginConnection(_ connectionID: String) {
        currentConnectionID = connectionID
        deviceInfo = nil
        confirmed = nil
        proposal = nil
    }

    public mutating func resetCurrentConnection() {
        currentConnectionID = nil
        deviceInfo = nil
        confirmed = nil
        proposal = nil
    }

    public mutating func setDeviceInfo(_ info: DiagnosticDeviceInfo) {
        guard currentConnectionID != nil else { return }
        deviceInfo = info
    }

    public mutating func stageProposal(expectedRevision: UInt32,
                                       values: DiagnosticConfigurationValues) {
        proposal = DiagnosticConfigurationProposal(
            expectedRevision: expectedRevision, proposedRevision: expectedRevision &+ 1,
            values: values)
    }

    public mutating func discardProposal() { proposal = nil }

    public mutating func recordAck(
        timestampUS: UInt64, sequence: UInt32, status: UInt8,
        appliedRevision: UInt32?, pendingRevision: UInt32?,
        values: DiagnosticConfigurationValues?,
        operation: DiagnosticConfigAckOperation,
        applicationOutcome: DiagnosticConfigApplicationOutcome) {
        acknowledgements.append(DiagnosticConfigAckRecord(
            receiptTimestampUS: timestampUS, envelopeSequence: sequence, status: status,
            appliedRevision: appliedRevision, pendingRevision: pendingRevision, values: values,
            requestOperation: operation, applicationOutcome: applicationOutcome,
            connectionID: currentConnectionID))
        if acknowledgements.count > DiagnosticsSnapshot.maxRecentConfigurationAcks {
            acknowledgements.removeFirst(
                acknowledgements.count - DiagnosticsSnapshot.maxRecentConfigurationAcks)
        }
        if applicationOutcome == .accepted,
           let appliedRevision, let pendingRevision, let values {
            confirmed = DiagnosticConfigurationConfirmation(
                appliedRevision: appliedRevision, pendingRevision: pendingRevision, values: values)
            if let proposal,
               proposal.proposedRevision == appliedRevision,
               proposal.values == values {
                self.proposal = nil
            }
        } else if operation == .configSet,
                  applicationOutcome != .uncorrelated {
            proposal = nil
        }
    }

    public func evidence() -> DiagnosticConfigurationEvidence {
        DiagnosticConfigurationEvidence(
            connectionID: currentConnectionID, confirmed: confirmed,
            localProposal: proposal, acknowledgements: acknowledgements)
    }

    public mutating func clearAcknowledgements() { acknowledgements.removeAll() }
}

/// Bounded, Codable evidence for a single diagnostics export.
public struct DiagnosticPersistenceRecord: Codable, Equatable {
    public let stage: String?
    public let reason: String?
    public let pendingCount: Int
    public init(stage: String?, reason: String?, pendingCount: Int) {
        self.stage = stage; self.reason = reason; self.pendingCount = pendingCount
    }
    private enum CodingKeys: String, CodingKey {
        case stage, reason
        case pendingCount = "pending_count"
    }
}

/// Bounded timing evidence for the optional Status speed preview. This is
/// intentionally separate from ShotResult records: it measures receipt and
/// completion ordering without asserting a device-side latency measurement.
public struct DiagnosticSpeedPreviewReceipt: Codable, Equatable {
    public let sequence: UInt32
    public let captureUptimeUS: UInt64
    public let connectionGeneration: UInt32
    public let presentFlags: UInt8
    public let previewReceivedAtUS: UInt64
    public let finalReceivedAtUS: UInt64?
    public let previewToFinalUS: UInt64?

    public init(sequence: UInt32, captureUptimeUS: UInt64,
                connectionGeneration: UInt32, presentFlags: UInt8,
                previewReceivedAtUS: UInt64, finalReceivedAtUS: UInt64? = nil,
                previewToFinalUS: UInt64? = nil) {
        self.sequence = sequence
        self.captureUptimeUS = captureUptimeUS
        self.connectionGeneration = connectionGeneration
        self.presentFlags = presentFlags
        self.previewReceivedAtUS = previewReceivedAtUS
        self.finalReceivedAtUS = finalReceivedAtUS
        self.previewToFinalUS = previewToFinalUS
    }

    public func finalized(at timestampUS: UInt64) -> Self {
        Self(sequence: sequence, captureUptimeUS: captureUptimeUS,
             connectionGeneration: connectionGeneration, presentFlags: presentFlags,
             previewReceivedAtUS: previewReceivedAtUS,
             finalReceivedAtUS: timestampUS,
             previewToFinalUS: timestampUS >= previewReceivedAtUS
                ? timestampUS - previewReceivedAtUS : nil)
    }

    private enum CodingKeys: String, CodingKey {
        case sequence
        case captureUptimeUS = "capture_uptime_us"
        case connectionGeneration = "connection_generation"
        case presentFlags = "present_flags"
        case previewReceivedAtUS = "preview_received_at_us"
        case finalReceivedAtUS = "final_received_at_us"
        case previewToFinalUS = "preview_to_final_us"
    }
}

/// One bounded historical failure, captured before the active BLE session is
/// torn down. Monotonic deadline is meaningful only within that connection.
public struct DiagnosticHandshakeFailure: Codable, Equatable {
    public let connectionID: String?
    public let peripheralID: String?
    public let generation: UInt32
    public let phase: String
    public let deadlineUS: UInt64?
    public let reason: String
    public let discovered: [UInt8]
    public let subscribed: [UInt8]
    public let missing: [UInt8]
    public let deviceInfo: DiagnosticDeviceInfo?
    public let gattCharacteristics: [DiagnosticGATTCharacteristicRecord]

    public init(connectionID: String?, peripheralID: String?, generation: UInt32,
                phase: String, deadlineUS: UInt64?, reason: String,
                discovered: [UInt8], subscribed: [UInt8], deviceInfo: DiagnosticDeviceInfo?,
                gattCharacteristics: [DiagnosticGATTCharacteristicRecord]) {
        self.connectionID = connectionID; self.peripheralID = peripheralID; self.generation = generation
        self.phase = String(phase.prefix(32)); self.deadlineUS = deadlineUS; self.reason = String(reason.prefix(64))
        self.discovered = Array(Set(discovered.filter { $0 < 6 })).sorted()
        self.subscribed = Array(Set(subscribed.filter { $0 < 6 })).sorted()
        self.missing = BLEDiscoveryHealth.requiredNotificationChannels.subtracting(self.subscribed).sorted()
        self.deviceInfo = deviceInfo
        self.gattCharacteristics = Array(gattCharacteristics.filter { $0.channel < 6 }.sorted { $0.channel < $1.channel }.prefix(6))
    }
    private enum CodingKeys: String, CodingKey {
        case connectionID = "connection_id", peripheralID = "peripheral_id", generation, phase
        case deadlineUS = "deadline_monotonic_us", reason, discovered, subscribed, missing
        case deviceInfo = "device_info", gattCharacteristics = "gatt_characteristics"
    }
}

public struct DiagnosticsSnapshot: Codable, Equatable {
    /// Durable shot-associated evidence follows the raw-capture retention
    /// ring. Protocol and transport/error rings below remain independently
    /// bounded because they are transient troubleshooting streams.
    public static let maxRecentShots = RawCaptureRetention.limit
    public static let maxRecentProtocolRecords = 40
    public static let maxRecentTransportRecords = 50
    public static let maxRecentBLEErrors = 20
    public static let maxRecentFragmentDiagnostics = 32
    public static let maxRecentFragmentTransitions = 32
    public static let maxRecentSubscriptionEvents = 80
    public static let maxRecentConfigurationAcks = 40
    public static let maxRecentSpeedPreviewReceipts = RawCaptureRetention.limit

    public let generatedAt: String
    public let state: ControllerState
    public let status: String
    public let protocolVersion: String
    public let transport: AlphaTransport
    public let connected: Bool
    public let bonded: Bool
    public let bleHealth: DiagnosticBLEHealth
    public let counters: DiagnosticsCounters
    public let lastProtocolError: String?
    public let lastConfigurationError: String?
    public let latestShot: DiagnosticShotRecord?
    public let shots: [DiagnosticShotRecord]
    public let protocolRecords: [DiagnosticProtocolRecord]
    public let transportRecords: [DiagnosticTransportRecord]
    public let gattCharacteristics: [DiagnosticGATTCharacteristicRecord]
    public let bleErrors: [DiagnosticBLEErrorRecord]
    public let fragmentDiagnostics: [DiagnosticBLEFragmentRecord]
    public let fragmentTransitions: [DiagnosticBLEFragmentTransitionRecord]
    public let subscriptionEvents: [DiagnosticBLESubscriptionEventRecord]
    public let deviceInfo: DiagnosticDeviceInfo?
    public let configuration: DiagnosticConfigurationEvidence?
    public let appVersion: String?
    public let appBuild: String?
    public let lastControllerFailure: DiagnosticControllerFailure?
    public let persistence: DiagnosticPersistenceRecord?
    public let historyRepair: PracticeHistoryRepairReport?
    public let analysisProfile: LaunchAnalysisProfile?
    public let lastHandshakeFailure: DiagnosticHandshakeFailure?
    public let speedPreviewReceipts: [DiagnosticSpeedPreviewReceipt]

    public init(generatedAt: String, state: ControllerState, status: String,
                protocolVersion: String, transport: AlphaTransport, connected: Bool,
                bonded: Bool, discovery: DiagnosticBLEHealth,
                counters: DiagnosticsCounters, lastProtocolError: String?,
                lastConfigurationError: String?, shots: [DiagnosticShotRecord],
                protocolRecords: [DiagnosticProtocolRecord],
                transportRecords: [DiagnosticTransportRecord],
                latestShot: DiagnosticShotRecord? = nil,
                gattCharacteristics: [DiagnosticGATTCharacteristicRecord] = [],
                bleErrors: [DiagnosticBLEErrorRecord] = [],
                fragmentDiagnostics: [DiagnosticBLEFragmentRecord] = [],
                fragmentTransitions: [DiagnosticBLEFragmentTransitionRecord] = [],
                subscriptionEvents: [DiagnosticBLESubscriptionEventRecord] = [],
                deviceInfo: DiagnosticDeviceInfo? = nil,
                configuration: DiagnosticConfigurationEvidence? = nil,
                appVersion: String? = nil,
                appBuild: String? = nil,
                lastControllerFailure: DiagnosticControllerFailure? = nil,
                persistence: DiagnosticPersistenceRecord? = nil,
                historyRepair: PracticeHistoryRepairReport? = nil,
                analysisProfile: LaunchAnalysisProfile? = nil,
                lastHandshakeFailure: DiagnosticHandshakeFailure? = nil,
                speedPreviewReceipts: [DiagnosticSpeedPreviewReceipt] = []) {
        self.generatedAt = generatedAt
        self.state = state
        self.status = status
        self.protocolVersion = protocolVersion
        self.transport = transport
        self.connected = connected
        self.bonded = bonded
        self.bleHealth = discovery
        self.counters = counters
        self.lastProtocolError = lastProtocolError
        self.lastConfigurationError = lastConfigurationError
        self.shots = Array(shots.suffix(Self.maxRecentShots))
        self.latestShot = latestShot ?? self.shots.last
        self.protocolRecords = Array(protocolRecords.suffix(Self.maxRecentProtocolRecords))
        self.transportRecords = Array(transportRecords.suffix(Self.maxRecentTransportRecords))
        self.gattCharacteristics = gattCharacteristics.sorted { $0.channel < $1.channel }
        self.bleErrors = Array(bleErrors.suffix(Self.maxRecentBLEErrors))
        self.fragmentDiagnostics = Array(fragmentDiagnostics.suffix(Self.maxRecentFragmentDiagnostics))
        self.fragmentTransitions = Array(fragmentTransitions.suffix(Self.maxRecentFragmentTransitions))
        self.subscriptionEvents = Array(subscriptionEvents.suffix(Self.maxRecentSubscriptionEvents))
        self.deviceInfo = deviceInfo
        self.configuration = configuration
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.lastControllerFailure = lastControllerFailure
        self.persistence = persistence
        self.historyRepair = historyRepair; self.analysisProfile = analysisProfile
        self.lastHandshakeFailure = lastHandshakeFailure
        self.speedPreviewReceipts = Array(speedPreviewReceipts.suffix(
            Self.maxRecentSpeedPreviewReceipts))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let generatedAt = try container.decode(String.self, forKey: .generatedAt)
        let state = try container.decode(ControllerState.self, forKey: .state)
        let status = try container.decode(String.self, forKey: .status)
        let protocolVersion = try container.decode(String.self, forKey: .protocolVersion)
        let transport = try container.decode(AlphaTransport.self, forKey: .transport)
        let connected = try container.decode(Bool.self, forKey: .connected)
        let bonded = try container.decode(Bool.self, forKey: .bonded)
        let discovery = try container.decode(DiagnosticBLEHealth.self, forKey: .bleHealth)
        let counters = try container.decode(DiagnosticsCounters.self, forKey: .counters)
        let lastProtocolError = try container.decodeIfPresent(String.self, forKey: .lastProtocolError)
        let lastConfigurationError = try container.decodeIfPresent(String.self, forKey: .lastConfigurationError)
        let latestShot = try container.decodeIfPresent(DiagnosticShotRecord.self, forKey: .latestShot)
        let shots = try container.decode([DiagnosticShotRecord].self, forKey: .shots)
        let protocolRecords = try container.decode([DiagnosticProtocolRecord].self, forKey: .protocolRecords)
        let transportRecords = try container.decode([DiagnosticTransportRecord].self, forKey: .transportRecords)
        let gattCharacteristics = try container.decodeIfPresent(
            [DiagnosticGATTCharacteristicRecord].self, forKey: .gattCharacteristics) ?? []
        let bleErrors = try container.decodeIfPresent(
            [DiagnosticBLEErrorRecord].self, forKey: .bleErrors) ?? []
        let fragmentDiagnostics = try container.decodeIfPresent(
            [DiagnosticBLEFragmentRecord].self, forKey: .fragmentDiagnostics) ?? []
        let fragmentTransitions = try container.decodeIfPresent(
            [DiagnosticBLEFragmentTransitionRecord].self, forKey: .fragmentTransitions) ?? []
        let subscriptionEvents = try container.decodeIfPresent(
            [DiagnosticBLESubscriptionEventRecord].self, forKey: .subscriptionEvents) ?? []
        let deviceInfo = try container.decodeIfPresent(DiagnosticDeviceInfo.self, forKey: .deviceInfo)
        let configuration = try container.decodeIfPresent(
            DiagnosticConfigurationEvidence.self, forKey: .configuration)
        let appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion)
        let appBuild = try container.decodeIfPresent(String.self, forKey: .appBuild)
        let lastControllerFailure = try container.decodeIfPresent(
            DiagnosticControllerFailure.self, forKey: .lastControllerFailure)
        let persistence = try container.decodeIfPresent(DiagnosticPersistenceRecord.self, forKey: .persistence)
        let historyRepair = try container.decodeIfPresent(PracticeHistoryRepairReport.self, forKey: .historyRepair)
        let analysisProfile = try container.decodeIfPresent(LaunchAnalysisProfile.self, forKey: .analysisProfile)
        let lastHandshakeFailure = try container.decodeIfPresent(DiagnosticHandshakeFailure.self, forKey: .lastHandshakeFailure)
        let speedPreviewReceipts = try container.decodeIfPresent(
            [DiagnosticSpeedPreviewReceipt].self, forKey: .speedPreviewReceipts) ?? []
        self.init(generatedAt: generatedAt, state: state, status: status,
                  protocolVersion: protocolVersion, transport: transport,
                  connected: connected, bonded: bonded, discovery: discovery,
                  counters: counters, lastProtocolError: lastProtocolError,
                  lastConfigurationError: lastConfigurationError, shots: shots,
                  protocolRecords: protocolRecords, transportRecords: transportRecords,
                  latestShot: latestShot, gattCharacteristics: gattCharacteristics,
                  bleErrors: bleErrors, fragmentDiagnostics: fragmentDiagnostics,
                  fragmentTransitions: fragmentTransitions,
                  subscriptionEvents: subscriptionEvents,
                  deviceInfo: deviceInfo, configuration: configuration,
                  appVersion: appVersion, appBuild: appBuild,
                  lastControllerFailure: lastControllerFailure, persistence: persistence,
                  historyRepair: historyRepair, analysisProfile: analysisProfile,
                  lastHandshakeFailure: lastHandshakeFailure,
                  speedPreviewReceipts: speedPreviewReceipts)
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case state, status
        case protocolVersion = "protocol_version"
        case transport, connected, bonded
        case bleHealth = "ble_health"
        case counters
        case lastProtocolError = "last_protocol_error"
        case lastConfigurationError = "last_configuration_error"
        case latestShot = "latest_shot"
        case shots
        case protocolRecords = "protocol_records"
        case transportRecords = "transport_records"
        case gattCharacteristics = "gatt_characteristics"
        case bleErrors = "ble_errors"
        case fragmentDiagnostics = "fragment_diagnostics"
        case fragmentTransitions = "fragment_transitions"
        case subscriptionEvents = "subscription_events"
        case deviceInfo = "device_info"
        case configuration
        case appVersion = "app_version"
        case appBuild = "app_build"
        case lastControllerFailure = "last_controller_failure"
        case persistence
        case historyRepair = "history_repair"
        case analysisProfile = "analysis_profile"
        case lastHandshakeFailure = "last_handshake_failure"
        case speedPreviewReceipts = "speed_preview_receipts"
    }
}

/// Chooses the live, structured diagnostic snapshot when it is available and
/// retains the durable redacted log as a failure-safe export fallback.
public enum DiagnosticsExportPayload {
    public static func select(completeSnapshot: Data?,
                              retainedLogFallback: Data) -> Data {
        completeSnapshot ?? retainedLogFallback
    }
}
