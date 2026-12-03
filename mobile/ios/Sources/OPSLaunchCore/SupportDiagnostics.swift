// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The small, User Mode support artifact. This is deliberately separate from
/// the complete Developer diagnostics snapshot: it is built from the bounded
/// durable log, contains only typed scalar observations, and never carries a
/// packet, device identifier, address, waveform, or shot history.
public struct SupportDiagnosticsEvent: Codable, Equatable {
    public let timestampUS: UInt64
    public let direction: String
    public let event: String
    public let byteCount: Int
    public let sequence: UInt32?
    public let state: String?
    public let radarUptimeUS: UInt64?
    public let acceptedShotSequence: UInt32?
    public let ballPresent: Bool?
    public let ballReasonCode: UInt8?
    public let spinPresent: Bool?
    public let spinReasonCode: UInt8?
    public let controllerFailureCode: UInt8?
    public let controllerFailure: String?
    public let parserReasonCode: UInt8?
    public let parserFailureReason: String?
    public let parserBytesReceived: UInt32?
    public let iCount: UInt16?
    public let qCount: UInt16?
    public let szCount: UInt16?

    public init(timestampUS: UInt64, direction: String, event: String,
                byteCount: Int, sequence: UInt32? = nil, state: String? = nil,
                radarUptimeUS: UInt64? = nil,
                acceptedShotSequence: UInt32? = nil,
                ballPresent: Bool? = nil, ballReasonCode: UInt8? = nil,
                spinPresent: Bool? = nil, spinReasonCode: UInt8? = nil,
                controllerFailureCode: UInt8? = nil,
                controllerFailure: String? = nil,
                parserReasonCode: UInt8? = nil,
                parserFailureReason: String? = nil,
                parserBytesReceived: UInt32? = nil,
                iCount: UInt16? = nil, qCount: UInt16? = nil,
                szCount: UInt16? = nil) {
        self.timestampUS = timestampUS
        self.direction = direction
        self.event = event
        self.byteCount = max(0, byteCount)
        self.sequence = sequence
        self.state = state
        self.radarUptimeUS = radarUptimeUS
        self.acceptedShotSequence = acceptedShotSequence
        self.ballPresent = ballPresent
        self.ballReasonCode = ballReasonCode
        self.spinPresent = spinPresent
        self.spinReasonCode = spinReasonCode
        self.controllerFailureCode = controllerFailureCode
        self.controllerFailure = controllerFailure
        self.parserReasonCode = parserReasonCode
        self.parserFailureReason = parserFailureReason
        self.parserBytesReceived = parserBytesReceived
        self.iCount = iCount
        self.qCount = qCount
        self.szCount = szCount
    }

    private enum CodingKeys: String, CodingKey {
        case timestampUS = "timestamp_us"
        case direction, event
        case byteCount = "byte_count"
        case sequence, state
        case radarUptimeUS = "radar_uptime_us"
        case acceptedShotSequence = "accepted_shot_sequence"
        case ballPresent = "ball_present"
        case ballReasonCode = "ball_reason_code"
        case spinPresent = "spin_present"
        case spinReasonCode = "spin_reason_code"
        case controllerFailureCode = "controller_failure_code"
        case controllerFailure = "controller_failure"
        case parserReasonCode = "parser_reason_code"
        case parserFailureReason = "parser_failure_reason"
        case parserBytesReceived = "parser_bytes_received"
        case iCount = "i_count"
        case qCount = "q_count"
        case szCount = "sz_count"
    }
}

public struct SupportDiagnosticsDocument: Codable, Equatable {
    public static let schemaVersion = 1
    public static let maximumEvents = 200

    public let schemaVersion: Int
    public let generatedAt: String
    public let appVersion: String?
    public let appBuild: String?
    public let firmwareVersion: String?
    public let events: [SupportDiagnosticsEvent]

    public init(generatedAt: String, appVersion: String?, appBuild: String?,
                firmwareVersion: String?, events: [SupportDiagnosticsEvent]) {
        self.schemaVersion = Self.schemaVersion
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.firmwareVersion = firmwareVersion
        self.events = Array(events.suffix(Self.maximumEvents))
    }

    /// Builds the User Mode projection from the retained durable records.
    /// Payload hex is used only as an input to the existing decoder; no raw
    /// bytes or free-form payload text are copied into the returned document.
    public static func make(logs: [DiagnosticLogRecord],
                            generatedAt: String,
                            appVersion: String? = nil,
                            appBuild: String? = nil,
                            firmwareVersion: String? = nil) -> Self {
        let sorted = logs.sorted {
            if $0.timestampUS != $1.timestampUS { return $0.timestampUS < $1.timestampUS }
            return $0.id.uuidString < $1.id.uuidString
        }
        let events = sorted.compactMap { event(from: $0) }
        return Self(generatedAt: generatedAt, appVersion: appVersion,
                    appBuild: appBuild, firmwareVersion: firmwareVersion,
                    events: events)
    }

    public static func jsonData(_ document: Self) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }

    private static func event(from record: DiagnosticLogRecord) -> SupportDiagnosticsEvent? {
        let direction: String
        if record.direction.hasPrefix("rx") { direction = "rx" }
        else if record.direction.hasPrefix("tx") { direction = "tx" }
        else { direction = "other" }

        guard !record.redacted, let hex = record.payloadHex,
              let bytes = Data(hexString: hex),
              let message = try? BLECodec.decode(bytes),
              (try? BLECodec.validateSchema(message)) != nil else {
            // Transport records may be useful for chronology even when their
            // packet was intentionally redacted or could not be decoded.
            return SupportDiagnosticsEvent(timestampUS: record.timestampUS,
                                           direction: direction, event: "transport",
                                           byteCount: record.byteCount)
        }

        switch message.type {
        case 2:
            let status = message.field(tag: 1)?.value.first
                .map { FirmwareStatusReducer.firmwareState(status: $0).rawValue }
            let uptime = message.field(tag: 4).flatMap { field -> UInt64? in
                guard field.value.count == 8 else { return nil }
                return UInt64(BLECodec.readLE32(field.value, 0)) |
                    UInt64(BLECodec.readLE32(field.value, 4)) << 32
            }
            var failureFields: (code: UInt8, failure: String, reasonCode: UInt8,
                                reason: String, bytes: UInt32, i: UInt16,
                                q: UInt16, sz: UInt16)?
            if let failureField = message.field(tag: 5), failureField.wireType == .bytes,
               let failure = DiagnosticControllerFailure(
                    bytes: failureField.value,
                    receivedAt: ISO8601DateFormatter().string(
                        from: Date(timeIntervalSince1970: Double(record.timestampUS) / 1_000_000))) {
                failureFields = (failure.controllerFailure, failure.controllerFailureName,
                                 failure.parserReason, failure.parserReasonName,
                                 failure.parserBytesReceived, failure.iCount,
                                 failure.qCount, failure.szCount)
            }
            return SupportDiagnosticsEvent(
                timestampUS: record.timestampUS, direction: direction, event: "status",
                byteCount: record.byteCount, sequence: message.sequence, state: status,
                radarUptimeUS: uptime, controllerFailureCode: failureFields?.code,
                controllerFailure: failureFields?.failure,
                parserReasonCode: failureFields?.reasonCode,
                parserFailureReason: failureFields?.reason,
                parserBytesReceived: failureFields?.bytes,
                iCount: failureFields?.i, qCount: failureFields?.q,
                szCount: failureFields?.sz)

        case 8:
            var ballPresent: Bool?
            var ballReason: UInt8?
            var spinPresent: Bool?
            var spinReason: UInt8?
            for field in message.fields where field.tag == 0x20 && field.value.count >= 8 {
                let id = BLECodec.readLE16(field.value, 0)
                let hasValue = field.value[2] & 1 != 0
                let valid = field.value[6] == 0
                let present = hasValue && valid
                if id == 1 { ballPresent = present; ballReason = field.value[7] }
                if id == 5 { spinPresent = present; spinReason = field.value[7] }
            }
            return SupportDiagnosticsEvent(
                timestampUS: record.timestampUS, direction: direction, event: "shot_result",
                byteCount: record.byteCount, sequence: message.sequence,
                acceptedShotSequence: message.sequence, ballPresent: ballPresent,
                ballReasonCode: ballReason, spinPresent: spinPresent,
                spinReasonCode: spinReason)

        default:
            return SupportDiagnosticsEvent(timestampUS: record.timestampUS,
                                           direction: direction,
                                           event: ProtocolSemantic.forType(message.type).name,
                                           byteCount: record.byteCount,
                                           sequence: message.sequence)
        }
    }
}

private extension Data {
    init?(hexString: String) {
        let value = String(hexString)
        guard value.count.isMultiple(of: 2) else { return nil }
        var bytes = Data(capacity: value.count / 2)
        var index = value.startIndex
        while index < value.endIndex {
            let next = value.index(index, offsetBy: 2)
            guard let byte = UInt8(value[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self = bytes
    }
}
