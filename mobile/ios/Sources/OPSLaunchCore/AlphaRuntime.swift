// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Conservative CoreBluetooth value-length policy for fragmented writes.
///
/// CoreBluetooth can report different limits for acknowledged and
/// unacknowledged writes.  The scheduler uses the smaller current value so a
/// frame submitted with response never exceeds either reported ATT value.
/// Reports that are unavailable or below the minimum ATT value use the
/// legacy 20-byte value fallback.  The negotiated value is capped at 244,
/// which is the largest value this transport permits without a separate
/// negotiation protocol.
public enum BLEWriteValueCapacityPolicy {
    public static let fallbackValueCapacity = 20
    public static let maximumValueCapacity = 244

    public static func valueCapacity(withResponse: Int?, withoutResponse: Int?) -> Int {
        guard let withResponse, let withoutResponse,
              withResponse >= fallbackValueCapacity,
              withoutResponse >= fallbackValueCapacity else {
            return fallbackValueCapacity
        }
        return min(maximumValueCapacity, min(withResponse, withoutResponse))
    }

    public static func payloadCapacity(withResponse: Int?, withoutResponse: Int?) -> Int {
        valueCapacity(withResponse: withResponse, withoutResponse: withoutResponse) -
            BLEFragmentReassembler.headerSize
    }
}

/// The channel used by a CoreBluetooth write-with-response stream.
///
/// The app maps the six frozen characteristics to these small identities. A
/// scheduler deliberately knows nothing about CoreBluetooth itself, so it can
/// be exercised on the host and reused by a different transport.
public struct BLEWriteRequest: Equatable {
    public let message: Data
    public let channel: UInt8
    public let transferID: UInt16
    public let requestSequence: UInt32
    public let redacted: Bool

    public init(message: Data, channel: UInt8, transferID: UInt16,
                requestSequence: UInt32, redacted: Bool = false) {
        self.message = message
        self.channel = channel
        self.transferID = transferID
        self.requestSequence = requestSequence
        self.redacted = redacted
    }
}

public struct BLEWriteFrame: Equatable {
    public let data: Data
    public let channel: UInt8
    public let transferID: UInt16
    public let requestSequence: UInt32
    public let offset: Int
    public let isStart: Bool
    public let isEnd: Bool
    public let redacted: Bool
    public let payloadCapacity: Int

    public init(data: Data, channel: UInt8, transferID: UInt16,
                requestSequence: UInt32, offset: Int, isStart: Bool,
                isEnd: Bool, redacted: Bool,
                payloadCapacity: Int = BLEWriteScheduler.fragmentPayloadLength) {
        self.data = data
        self.channel = channel
        self.transferID = transferID
        self.requestSequence = requestSequence
        self.offset = offset
        self.isStart = isStart
        self.isEnd = isEnd
        self.redacted = redacted
        self.payloadCapacity = payloadCapacity
    }

    /// Zero-based index within the transfer represented by this frame.
    public var fragmentIndex: UInt16 {
        UInt16(offset / max(1, payloadCapacity))
    }

    /// Data safe to place in an application protocol log. The transport frame
    /// itself remains intact for a real write; only its diagnostic projection
    /// is redacted.
    public var logData: Data { redacted ? Data() : data }
}

public struct BLEWriteFailure: Equatable {
    public let channel: UInt8
    public let requestSequence: UInt32

    public init(channel: UInt8, requestSequence: UInt32) {
        self.channel = channel
        self.requestSequence = requestSequence
    }
}

public struct BLEWriteFailureCleanupResult: Equatable {
    public let failedSequence: UInt32
    public let discardPendingConfig: Bool
    public let destination: BLEWriteFailureDestination
    public let message: String

    public init(failedSequence: UInt32, discardPendingConfig: Bool,
                destination: BLEWriteFailureDestination, message: String) {
        self.failedSequence = failedSequence
        self.discardPendingConfig = discardPendingConfig
        self.destination = destination
        self.message = message
    }
}

public enum BLEWriteFailureDestination: Equatable {
    case configuration
    case `protocol`
}

/// Pure decision logic for the CoreBluetooth write-error callback. The app
/// resolves the exact sequence before retiring any remaining queued work, so
/// only the failed Config Set can discard the editor's pending draft.
public enum BLEWriteFailureCleanup {
    public static func resolve(failure: BLEWriteFailure,
                               operation: PendingOperation?) -> BLEWriteFailureCleanupResult {
        let discard = if case .configSet? = operation { true } else { false }
        let destination: BLEWriteFailureDestination = switch operation {
        case .configGet?, .configSet?: .configuration
        default: .protocol
        }
        let message = discard
            ? "Configuration write failed on channel \(failure.channel) (request \(failure.requestSequence)); pending changes were discarded."
            : "BLE write failed on channel \(failure.channel) (request \(failure.requestSequence))."
        return BLEWriteFailureCleanupResult(
            failedSequence: failure.requestSequence,
            discardPendingConfig: discard,
            destination: destination,
            message: message)
    }
}

public enum BLEWriteAdvance: Equatable {
    case frame(BLEWriteFrame)
    case completed(requestSequence: UInt32, channel: UInt8)
    case failed(BLEWriteFailure)
    case ignored
}

/// A bounded, callback-serialized write-with-response scheduler.
///
/// There is one active transfer across the scheduler. This is intentionally
/// more conservative than CoreBluetooth's per-characteristic allowance: it
/// keeps callback ordering deterministic while preserving FIFO order across
/// channels. A successful callback advances exactly one frame; an error drops
/// the active transfer and all queued work so no later frame is emitted for an
/// aborted logical write.
public struct BLEWriteScheduler {
    public static let maxQueuedTransfers = 8
    public static let maxMessageLength = BLECodec.maxMessage
    public static let fragmentPayloadLength = 12

    private struct ActiveTransfer {
        let request: BLEWriteRequest
        var offset: Int
        let payloadCapacity: Int
    }

    private var active: ActiveTransfer?
    private var queue: [ActiveTransfer] = []

    public init() {}

    public var queuedTransferCount: Int {
        queue.count + (active == nil ? 0 : 1)
    }

    public var currentFrame: BLEWriteFrame? {
        guard let active else { return nil }
        return Self.frame(for: active)
    }

    @discardableResult
    public mutating func enqueue(message: Data, channel: UInt8, transferID: UInt16,
                                 requestSequence: UInt32,
                                 redacted: Bool = false,
                                 payloadCapacity: Int = BLEWriteScheduler.fragmentPayloadLength) throws -> BLEWriteFrame? {
        try enqueue(BLEWriteRequest(message: message, channel: channel,
                                    transferID: transferID,
                                    requestSequence: requestSequence,
                                    redacted: redacted),
                    payloadCapacity: payloadCapacity)
    }

    /// Enqueues an already encoded OP/1 message. The scheduler only applies
    /// the protocol's bounded message size here; schema validation belongs to
    /// the codec boundary that created the message.
    @discardableResult
    public mutating func enqueue(_ request: BLEWriteRequest,
                                 payloadCapacity: Int = BLEWriteScheduler.fragmentPayloadLength) throws -> BLEWriteFrame? {
        guard !request.message.isEmpty,
              request.message.count <= Self.maxMessageLength else {
            throw BLECodecError.capacity
        }
        guard (1...(BLEWriteValueCapacityPolicy.maximumValueCapacity - BLEFragmentReassembler.headerSize)).contains(payloadCapacity) else {
            throw BLECodecError.capacity
        }
        guard queuedTransferCount < Self.maxQueuedTransfers else {
            throw BLECodecError.capacity
        }
        let transfer = ActiveTransfer(request: request, offset: 0,
                                      payloadCapacity: payloadCapacity)
        guard active == nil else {
            queue.append(transfer)
            return nil
        }
        active = transfer
        return currentFrame
    }

    /// Handles the callback for the currently in-flight frame. A wrong
    /// characteristic callback is ignored and cannot advance the stream.
    public mutating func acknowledgeSuccess(channel: UInt8) -> BLEWriteAdvance {
        guard var active, active.request.channel == channel else { return .ignored }
        let nextOffset = active.offset + active.payloadCapacity
        if nextOffset < active.request.message.count {
            active.offset = nextOffset
            self.active = active
            return .frame(Self.frame(for: active))
        }

        let completed = BLEWriteAdvance.completed(
            requestSequence: active.request.requestSequence,
            channel: active.request.channel)
        if queue.isEmpty {
            self.active = nil
            return completed
        }
        let next = queue.removeFirst()
        self.active = next
        return .frame(Self.frame(for: next))
    }

    /// Aborts the current logical transfer and returns the request correlation
    /// needed by the app to resolve its pending operation. Queued work is also
    /// discarded because a failed write-with-response stream has no safe
    /// ordering boundary for the remaining requests.
    public mutating func acknowledgeFailure(channel: UInt8) -> BLEWriteAdvance {
        guard let active, active.request.channel == channel else { return .ignored }
        let failure = BLEWriteFailure(channel: channel,
                                      requestSequence: active.request.requestSequence)
        self.active = nil
        queue.removeAll(keepingCapacity: true)
        return .failed(failure)
    }

    public mutating func cancelAll() {
        active = nil
        queue.removeAll(keepingCapacity: true)
    }

    private static func frame(for transfer: ActiveTransfer) -> BLEWriteFrame {
        let remaining = transfer.request.message.count - transfer.offset
        let count = min(transfer.payloadCapacity, remaining)
        let isStart = transfer.offset == 0
        let isEnd = transfer.offset + count == transfer.request.message.count
        let flags: UInt8 = (isStart ? 1 : 0) | (isEnd ? 2 : 0)
        let payload = transfer.request.message.subdata(in: transfer.offset..<(transfer.offset + count))
        // The bounds above are guaranteed by enqueue and the transfer offset
        // progression. Keep this conversion non-throwing for callback paths.
        let data = (try? BLEFragmentReassembler.encode(
            flags: flags,
            transferID: transfer.request.transferID,
            totalLength: UInt16(transfer.request.message.count),
            offset: UInt16(transfer.offset),
            data: payload)) ?? Data()
        return BLEWriteFrame(data: data,
                             channel: transfer.request.channel,
                             transferID: transfer.request.transferID,
                             requestSequence: transfer.request.requestSequence,
                             offset: transfer.offset,
                             isStart: isStart,
                             isEnd: isEnd,
                             redacted: transfer.request.redacted,
                             payloadCapacity: transfer.payloadCapacity)
    }
}

/// Capped exponential reconnect delays for the native transport.
public struct AlphaReconnectPolicy: Equatable {
    public static let initialDelay: TimeInterval = 1
    public static let maximumDelay: TimeInterval = 8

    private var next: TimeInterval = Self.initialDelay

    public init() {}

    public var nextDelaySeconds: TimeInterval { next }

    public mutating func nextDelay() -> TimeInterval {
        let result = next
        next = min(Self.maximumDelay, next * 2)
        return result
    }

    public mutating func reset() { next = Self.initialDelay }
}

public typealias ReconnectPolicy = AlphaReconnectPolicy

public enum AlphaMockReplayStep: String, CaseIterable, Equatable {
    case ready
    case receiving
    case processing
    case shot
    case diagnostics
    case otaStatus
}

/// A deterministic, transport-neutral controller response and replay source.
/// It accepts decoded protocol messages, then returns encoded bytes so callers
/// can feed those bytes through their normal decode/schema/reducer path.
public struct AlphaMockScenario {
    private var appliedRevision: UInt32 = 1
    private var appliedValues = ConfigEditor.Values.default
    private var replayIndex = 0
    private var simulationState: UInt8 = 4
    private var simulationSequence: UInt32 = 0x8000
    private var lastSimulationTimestampUS: UInt64 = 0
    private var latestSimulationShot: Data?

    public init() {}

    public var replaySteps: [AlphaMockReplayStep] { AlphaMockReplayStep.allCases }
    public var hasCachedShot: Bool { latestSimulationShot != nil }

    public mutating func respond(to request: BLEMessage) throws -> Data {
        try BLECodec.validateSchema(request)
        if request.type == 6 {
            let commandResponses = try responses(to: request)
            guard let response = commandResponses.last else { throw BLECodecError.type }
            return response
        }
        return try respondWithoutCommand(to: request)
    }

    public mutating func responses(to request: BLEMessage) throws -> [Data] {
        try BLECodec.validateSchema(request)
        if request.type == 6 { return try commandResponses(to: request) }
        return [try respondWithoutCommand(to: request)]
    }

    private mutating func respondWithoutCommand(to request: BLEMessage) throws -> Data {
        let response: BLEMessage
        switch request.type {
        case 3:
            response = configAck(sequence: request.sequence)
        case 4:
            guard let expectedField = request.field(tag: 4),
                  let thresholdField = request.field(tag: 1),
                  let magnitudeField = request.field(tag: 2),
                  let powerField = request.field(tag: 3),
                  powerField.value.first != nil else { throw BLECodecError.requiredTag }
            let expected = BLECodec.readLE32(expectedField.value, 0)
            guard expected == appliedRevision else {
                response = configAck(sequence: request.sequence, status: 1)
                return try encodeValidated(response)
            }
            appliedValues = ConfigEditor.Values(
                thresholdTenthsMPH: BLECodec.readLE16(thresholdField.value, 0),
                magnitude: BLECodec.readLE16(magnitudeField.value, 0),
                powerReduction: powerField.value[powerField.value.startIndex])
            appliedRevision &+= 1
            response = configAck(sequence: request.sequence)
        case 10:
            response = BLEMessage(type: 11, sequence: request.sequence, fields: [
                BLEField(tag: 1, wireType: .u8, value: Data([0]))
            ])
        default:
            throw BLECodecError.type
        }
        return try encodeValidated(response)
    }

    private mutating func commandResponses(to request: BLEMessage) throws -> [Data] {
        guard let opcode = request.field(tag: 1)?.value.first else {
            throw BLECodecError.requiredTag
        }
        switch opcode {
        case 1, 2:
            guard simulationState == 0 else {
                return [try encodeValidated(commandAck(sequence: request.sequence,
                                                       status: 3, opcode: opcode))]
            }
            simulationState = 1
            let transition = statusMessage(sequence: nextSimulationSequence(), state: 1,
                                           timestampUS: lastSimulationTimestampUS)
            let ack = commandAck(sequence: request.sequence, status: 0, opcode: opcode)
            return [try encodeValidated(transition), try encodeValidated(ack)]
        case 7:
            let currentStatus = statusMessage(sequence: nextSimulationSequence(),
                                              state: simulationState,
                                              timestampUS: lastSimulationTimestampUS)
            let ack = commandAck(sequence: request.sequence, status: 0, opcode: opcode)
            if let latestSimulationShot {
                return [try encodeValidated(currentStatus), latestSimulationShot,
                        try encodeValidated(ack)]
            }
            return [try encodeValidated(currentStatus), try encodeValidated(ack)]
        default:
            return [try encodeValidated(commandAck(sequence: request.sequence,
                                                   status: 0, opcode: opcode))]
        }
    }

    public mutating func respond(to encodedRequest: Data) throws -> Data {
        try respond(to: BLECodec.decode(encodedRequest))
    }

    public func replay(_ step: AlphaMockReplayStep) throws -> Data {
        try encodeValidated(replayMessage(step))
    }

    public mutating func replayNext() throws -> Data? {
        guard replayIndex < AlphaMockReplayStep.allCases.count else { return nil }
        let step = AlphaMockReplayStep.allCases[replayIndex]
        replayIndex += 1
        return try replay(step)
    }

    public mutating func resetReplay() { replayIndex = 0 }

    /// Builds a complete named simulation event through the validated inbound
    /// wire path. Result scenarios close Processing -> ShotResult -> READY;
    /// replayLatest reuses the retained result and does not create a new shot.
    public mutating func replaySelected(_ scenario: SimulationScenario,
                                        timestampUS: UInt64) throws -> [Data] {
        switch scenario {
        case .disconnected:
            simulationState = 4
            return []
        case .connecting:
            simulationState = 4
            return [try encodeValidated(statusMessage(sequence: nextSimulationSequence(),
                                                      state: 4, timestampUS: timestampUS))]
        case .ready:
            simulationState = 0
            return [try encodeValidated(statusMessage(sequence: nextSimulationSequence(),
                                                      state: 0, timestampUS: timestampUS))]
        case .processing:
            simulationState = 2
            return [try encodeValidated(statusMessage(sequence: nextSimulationSequence(),
                                                      state: 2, timestampUS: timestampUS))]
        case .deviceAttention:
            simulationState = 3
            return [try encodeValidated(statusMessage(sequence: nextSimulationSequence(),
                                                      state: 3, timestampUS: timestampUS))]
        case .replayLatest:
            guard let latestSimulationShot else { return [] }
            simulationState = 0
            let ready = statusMessage(sequence: nextSimulationSequence(), state: 0,
                                      timestampUS: lastSimulationTimestampUS)
            return [try encodeValidated(ready), latestSimulationShot]
        case .highConfidence, .mixedConfidence, .missingMetric,
             .lowConfidenceSpin, .confidenceUnavailable:
            let shotTimestamp = max(timestampUS, lastSimulationTimestampUS &+ 1)
            lastSimulationTimestampUS = shotTimestamp
            let captureSequence = nextSimulationSequence()
            let shot = try encodeValidated(scenarioShotMessage(
                scenario: scenario, sequence: captureSequence,
                timestampUS: shotTimestamp))
            latestSimulationShot = shot
            simulationState = 0
            let processing = statusMessage(sequence: captureSequence, state: 2,
                                           timestampUS: shotTimestamp)
            let ready = statusMessage(sequence: nextSimulationSequence(), state: 0,
                                      timestampUS: shotTimestamp)
            return [try encodeValidated(processing), shot, try encodeValidated(ready)]
        }
    }

    private func configAck(sequence: UInt32, status: UInt8 = 0) -> BLEMessage {
        var threshold = Data(); BLECodec.appendLE(appliedValues.thresholdTenthsMPH, to: &threshold)
        var magnitude = Data(); BLECodec.appendLE(appliedValues.magnitude, to: &magnitude)
        var applied = Data(); BLECodec.appendLE(appliedRevision, to: &applied)
        var pending = Data(); BLECodec.appendLE(UInt32(0), to: &pending)
        return BLEMessage(type: 5, sequence: sequence, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([status])),
            BLEField(tag: 2, wireType: .u32, value: applied),
            BLEField(tag: 3, wireType: .u32, value: pending),
            BLEField(tag: 4, wireType: .u16, value: threshold),
            BLEField(tag: 5, wireType: .u16, value: magnitude),
            BLEField(tag: 6, wireType: .u8, value: Data([appliedValues.powerReduction]))
        ])
    }

    private func replayMessage(_ step: AlphaMockReplayStep) -> BLEMessage {
        let index = AlphaMockReplayStep.allCases.firstIndex(of: step) ?? 0
        let sequence = UInt32(0x7000 + index)
        switch step {
        case .ready:
            return statusMessage(sequence: sequence, state: 0, timestampUS: 1_000)
        case .receiving:
            return statusMessage(sequence: sequence, state: 1, timestampUS: 2_000)
        case .processing:
            return statusMessage(sequence: sequence, state: 2, timestampUS: 3_000)
        case .shot:
            return shotMessage(sequence: sequence)
        case .diagnostics:
            return BLEMessage(type: 9, sequence: sequence, fields: [
                BLEField(tag: 1, wireType: .bytes,
                         value: Data("mock-diagnostic:sample=1".utf8))
            ])
        case .otaStatus:
            return BLEMessage(type: 12, sequence: sequence, fields: [
                BLEField(tag: 1, wireType: .u8, value: Data([5])),
                BLEField(tag: 2, wireType: .u8, value: Data([13]))
            ])
        }
    }

    private func statusMessage(sequence: UInt32, state: UInt8,
                               timestampUS: UInt64) -> BLEMessage {
        BLEMessage(type: 2, sequence: sequence, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([state])),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4)),
            BLEField(tag: 3, wireType: .u32, value: Data(repeating: 0, count: 4)),
            BLEField(tag: 4, wireType: .u64, value: u64(timestampUS))
        ])
    }

    private func shotMessage(sequence: UInt32) -> BLEMessage {
        var fields: [BLEField] = [
            BLEField(tag: 1, wireType: .u64, value: u64(4_000)),
            BLEField(tag: 2, wireType: .u32, value: Data([1, 0, 0, 0]))
        ]
        fields.append(metric(id: 1, unit: 1, source: 1,
                             kind: 0, validity: 0, reason: 1, value: 98.4))
        fields.append(metric(id: 2, unit: 1, source: 0,
                             kind: 3, validity: 6, reason: 6))
        fields.append(metric(id: 3, unit: 3, source: 4,
                             kind: 1, validity: 0, reason: 14, value: 1.48))
        fields.append(metric(id: 4, unit: 2, source: 3,
                             kind: 0, validity: 0, reason: 8, value: 12_345))
        fields.append(metric(id: 5, unit: 4, source: 2,
                             kind: 1, validity: 1, reason: 22))
        return BLEMessage(type: 8, sequence: sequence, fields: fields)
    }

    private func scenarioShotMessage(scenario: SimulationScenario, sequence: UInt32,
                                     timestampUS: UInt64) -> BLEMessage {
        let confidence: [Float?]
        switch scenario {
        case .highConfidence:
            confidence = [0.98, 0.95, 0.96, 0.93, 0.92]
        case .mixedConfidence:
            confidence = [0.90, 0.60, 0.40, 0.80, 0.20]
        case .lowConfidenceSpin:
            confidence = [0.95, 0.90, 0.92, 0.88, 0.40]
        case .confidenceUnavailable:
            confidence = [nil, nil, nil, nil, nil]
        default:
            confidence = [0.98, nil, 0.96, 0.93, 0.92]
        }
        let values: [Double?] = [98.4, scenario == .missingMetric ? nil : 75.3,
                                 1.31, 12_345, 2_800]
        let validity: [UInt8] = [0, scenario == .missingMetric ? 2 : 0, 0, 0, 0]
        let reasons: [UInt8] = [1, scenario == .missingMetric ? 6 : 2, 14, 8, 0]
        let units: [UInt8] = [1, 1, 3, 2, 4]
        let sources: [UInt8] = [1, 1, 4, 3, 2]
        let kinds: [UInt8] = [0, 0, 1, 0, 2]
        var fields: [BLEField] = [
            BLEField(tag: 1, wireType: .u64, value: u64(timestampUS)),
            BLEField(tag: 2, wireType: .u32, value: Data([1, 0, 0, 0]))
        ]
        for index in 0..<5 {
            fields.append(metric(id: UInt16(index + 1),
                                 unit: units[index], source: sources[index],
                                 kind: kinds[index], validity: validity[index],
                                 reason: reasons[index], value: values[index],
                                 confidence: confidence[index]))
        }
        return BLEMessage(type: 8, sequence: sequence, fields: fields)
    }

    private func metric(id: UInt16, unit: UInt8, source: UInt8,
                        kind: UInt8, validity: UInt8, reason: UInt8,
                        value: Double? = nil, confidence: Float? = nil) -> BLEField {
        var bytes = Data()
        BLECodec.appendLE(id, to: &bytes)
        let hasValue: UInt8 = value == nil ? 0 : 1
        let hasConfidence: UInt8 = confidence == nil ? 0 : 2
        bytes.append(contentsOf: [hasValue | hasConfidence, unit, source, kind, validity, reason])
        if let value {
            bytes.append(contentsOf: u64(value.bitPattern))
        }
        if let confidence { BLECodec.appendLE(confidence.bitPattern, to: &bytes) }
        return BLEField(tag: 0x20, wireType: .bytes, value: bytes)
    }

    private func encodeValidated(_ message: BLEMessage) throws -> Data {
        let encoded = try BLECodec.encode(message)
        let decoded = try BLECodec.decode(encoded)
        try BLECodec.validateSchema(decoded)
        return encoded
    }

    private func u64(_ value: UInt64) -> Data {
        var data = Data()
        BLECodec.appendLE(UInt32(value & 0xffff_ffff), to: &data)
        BLECodec.appendLE(UInt32(value >> 32), to: &data)
        return data
    }

    private mutating func nextSimulationSequence() -> UInt32 {
        let value = simulationSequence
        simulationSequence &+= 1
        return value
    }

    private func commandAck(sequence: UInt32, status: UInt8, opcode: UInt8) -> BLEMessage {
        BLEMessage(type: 7, sequence: sequence, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([status])),
            BLEField(tag: 2, wireType: .u8, value: Data([opcode]))
        ])
    }
}
