// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum ProtocolCompatibility: Equatable {
    case compatible(major: UInt8, minor: UInt8)
    case mismatch(expectedMajor: UInt8, actualMajor: UInt8)

    public static func check(major: UInt8, minor: UInt8) -> Self {
        major == 1 ? .compatible(major: major, minor: minor)
                   : .mismatch(expectedMajor: 1, actualMajor: major)
    }
}

public enum ControllerState: String, Codable, Equatable {
    case disconnected, scanning, connecting, ready, receiving, processing, failed
}

public struct FirmwareStatusReducer: Equatable {
    public private(set) var state: ControllerState = .disconnected

    public init() {}

    public mutating func connected() {
        state = .connecting
    }

    public mutating func subscriptionCompleted() {
        if state == .disconnected { state = .connecting }
    }

    public static func subscriptionCompletedState(_ state: ControllerState) -> ControllerState {
        state == .disconnected ? .connecting : state
    }

    public static func firmwareState(status: UInt8) -> ControllerState {
        /* Wire state 4 is the truthful preboot snapshot published before the
           UART owner has completed XMC startup. Reuse the existing connecting
           state so arm/rearm remain gated while legacy 0=READY semantics are
           unchanged. */
        [0: .ready, 1: .receiving, 2: .processing, 3: .failed,
         4: .connecting][status] ?? .failed
    }

    public mutating func apply(status: UInt8) {
        state = Self.firmwareState(status: status)
    }
}

public enum MetricValidity: String, Codable, Equatable {
    case valid, estimated, invalid, absent
}

public struct MetricValue: Codable, Equatable {
    public let value: Double?
    public let unit: String
    public let source: String
    public let kind: String
    public let validity: MetricValidity
    public let reason: String?
    public let confidence: Float?
    public let present: Bool

    public init(value: Double?, unit: String, source: String,
                validity: MetricValidity, reason: String? = nil,
                confidence: Float? = nil, kind: String = "UNKNOWN",
                present: Bool? = nil) {
        self.value = value; self.unit = unit; self.source = source
        self.kind = kind; self.validity = validity; self.reason = reason
        self.confidence = confidence; self.present = present ?? (value != nil)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try container.decodeIfPresent(Double.self, forKey: .value)
        unit = try container.decode(String.self, forKey: .unit)
        source = try container.decode(String.self, forKey: .source)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "UNKNOWN"
        validity = try container.decode(MetricValidity.self, forKey: .validity)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        confidence = try container.decodeIfPresent(Float.self, forKey: .confidence)
        present = try container.decodeIfPresent(Bool.self, forKey: .present) ?? (value != nil)
    }

    private enum CodingKeys: String, CodingKey {
        case value, unit, source, kind, validity, reason, confidence, present
    }

    public static func absent(unit: String, reason: String,
                             kind: String = "UNAVAILABLE") -> Self {
        Self(value: nil, unit: unit, source: "NONE", validity: .absent,
             reason: reason, kind: kind, present: false)
    }
}

public enum AlphaTransport: String, Codable, Equatable {
    case live
    case simulated
}

/// Determines whether protected alpha operations may be presented or issued.
/// Simulation uses explicit replay access without asserting a BLE bond; live
/// transport requires both a bond and complete discovery/notification health.
public struct AlphaProtectedAccessPolicy {
    public init() {}

    public func allows(transport: AlphaTransport, bonded: Bool,
                       discoveryHealth: BLEDiscoveryHealth) -> Bool {
        transport == .simulated || (bonded && discoveryHealth.isReady)
    }
}

/// Coordinates the live connection's deferred ConfigGet. Both discovery
/// health and a successful protected access are required before a request may
/// begin. Beginning a request reserves the opportunity while the request is
/// in flight; reservation/write failure reopens it, and only a validated
/// current-session readback completes it.
public struct AlphaAutomaticConfigRefreshGate: Equatable {
    public private(set) var discoveryReady = false
    public private(set) var bondEstablished = false
    public private(set) var requestInFlight = false
    public private(set) var confirmed = false

    public init() {}

    public mutating func reset() {
        discoveryReady = false
        bondEstablished = false
        requestInFlight = false
        confirmed = false
    }

    public mutating func markDiscoveryReady() {
        discoveryReady = true
    }

    public mutating func markBondEstablished() {
        bondEstablished = true
    }

    @discardableResult
    public mutating func beginRequestIfEligible() -> Bool {
        guard discoveryReady, bondEstablished, !requestInFlight, !confirmed else { return false }
        requestInFlight = true
        return true
    }

    /// Releases an automatic refresh after reservation, encoding, or transport
    /// failure so a later protected callback or explicit retry can recover.
    public mutating func markRequestFailed() {
        requestInFlight = false
    }

    /// Completes the current-session opportunity after a validated ConfigAck.
    public mutating func markRequestConfirmed() {
        requestInFlight = false
        confirmed = true
    }
}

/// Bounded recovery coordinator for an insufficient-encryption notification
/// subscription. The app owns the CoreBluetooth calls; this gate serializes a
/// protected channel 1 read, then permits each failed protected channel to be
/// retried once. Failed channels are retained so overlapping ATT callbacks do
/// not let one retry consume another channel's recovery opportunity.
public struct AlphaNotificationRecoveryGate: Equatable {
    public enum Action: Equatable {
        case ignored
        case requestProtectedRead
        case retryChannel(UInt8)
        case recoveryFailed
        case unavailable
    }

    public private(set) var awaitingProtectedRead = false
    public private(set) var retryIssued = false
    public private(set) var unavailable = false
    public private(set) var awaitingProtectedChannel: UInt8?
    private var failedChannels: [UInt8] = []
    private var retriedChannels: Set<UInt8> = []
    private var unavailableChannels: Set<UInt8> = []
    private var protectedAccessEstablished = false
    private let protectedNotificationChannels: Set<UInt8> = [1, 2, 4, 5]

    public init() {}

    public mutating func reset() {
        awaitingProtectedRead = false
        retryIssued = false
        unavailable = false
        awaitingProtectedChannel = nil
        failedChannels.removeAll()
        retriedChannels.removeAll()
        unavailableChannels.removeAll()
        protectedAccessEstablished = false
    }

    @discardableResult
    public mutating func observeSubscribeCallback(channel: UInt8,
                                                  errorCode: Int?,
                                                  errorDomain: String? = nil) -> Action {
        // Once protected access has been established, any second callback for
        // a channel already retried exhausts that channel's bounded recovery,
        // even when CoreBluetooth reports a different/undecodable error code.
        if retriedChannels.contains(channel) {
            unavailableChannels.insert(channel)
            unavailable = true
            return .unavailable
        }
        guard !unavailable,
              protectedNotificationChannels.contains(channel), errorCode == 15,
              errorDomain == "CBATTErrorDomain" else { return .ignored }
        if !failedChannels.contains(channel) { failedChannels.append(channel) }
        if protectedAccessEstablished {
            return dequeueRetryAction()
        }
        guard !awaitingProtectedRead else { return .ignored }
        awaitingProtectedRead = true
        awaitingProtectedChannel = channel
        return .requestProtectedRead
    }

    @discardableResult
    public mutating func observeProtectedReadResult(success: Bool) -> Action {
        guard awaitingProtectedRead, !unavailable else { return .ignored }
        awaitingProtectedRead = false
        awaitingProtectedChannel = nil
        guard success else {
            unavailableChannels.formUnion(failedChannels)
            failedChannels.removeAll()
            unavailable = true
            return .recoveryFailed
        }
        protectedAccessEstablished = true
        return dequeueRetryAction()
    }

    /// Returns the next failed channel that still needs its one allowed
    /// notification retry after protected access has been established.
    @discardableResult
    public mutating func nextRecoveryRetry() -> Action {
        guard protectedAccessEstablished else { return .ignored }
        return dequeueRetryAction()
    }

    public func retryOrdinal(for channel: UInt8) -> UInt8 {
        retriedChannels.contains(channel) ? 1 : 0
    }

    /// Channels that still need an explicit user-triggered recovery after the
    /// bounded automatic attempt was exhausted or failed.
    public var recoveryChannels: [UInt8] {
        Array(Set(failedChannels).union(unavailableChannels)).sorted()
    }
    /// Only channels currently owned by protected recovery are withheld from
    /// the independent silent-callback watchdog.
    public var watchdogBlockedChannels: Set<UInt8> { Set(recoveryChannels) }
    /// An additional encryption failure is queued behind the one in-flight
    /// protected read; it is not an independent terminal failure.
    public func isQueuedForProtectedRead(channel: UInt8, errorCode: Int?, errorDomain: String?) -> Bool {
        awaitingProtectedRead && !unavailable && failedChannels.contains(channel) &&
            errorCode == 15 && errorDomain == "CBATTErrorDomain"
    }

    private mutating func dequeueRetryAction() -> Action {
        guard let channel = failedChannels.first else { return .ignored }
        failedChannels.removeFirst()
        retriedChannels.insert(channel)
        retryIssued = true
        return .retryChannel(channel)
    }
}

/// Coordinates the single protected status read that follows a healthy live
/// subscription. The request is one-shot per connection; an explicit retry
/// reopens only this read and never bypasses protected access.
public struct AlphaProtectedStatusSyncGate: Equatable {
    public enum FailureAction: Equatable {
        case retry
        case unavailable
        case ignored
    }

    public static let maximumAutomaticRetries = 2
    public private(set) var discoveryReady = false
    public private(set) var statusSyncRequested = false
    public private(set) var protectedAccessSucceeded = false
    public private(set) var automaticRetryCount = 0
    public private(set) var unavailable = false

    public init() {}

    public mutating func reset() {
        discoveryReady = false
        statusSyncRequested = false
        protectedAccessSucceeded = false
        automaticRetryCount = 0
        unavailable = false
    }

    public mutating func markDiscoveryReady() { discoveryReady = true }

    @discardableResult
    public mutating func requestStatusSync() -> Bool {
        guard discoveryReady, !statusSyncRequested, !protectedAccessSucceeded,
              !unavailable else { return false }
        statusSyncRequested = true
        return true
    }

    public mutating func markProtectedAccessSucceeded() {
        /* A protected callback can arrive while characteristics are still
           being discovered.  It is a valid recovery observation, but it
           must not consume the normal post-discovery status read gate; only a
           snapshot received in the current fully-discovered session closes
           that gate. */
        protectedAccessSucceeded = discoveryReady
        statusSyncRequested = false
        unavailable = false
    }

    /// Reopens the protected status read after one transient ATT/read failure.
    /// The retry count is session-bound and finite; explicit retryDeviceSync()
    /// resets the bounded automatic budget through resetForExplicitRetry().
    @discardableResult
    public mutating func observeTransientFailure() -> FailureAction {
        guard discoveryReady, !protectedAccessSucceeded, statusSyncRequested else {
            return .ignored
        }
        guard automaticRetryCount < Self.maximumAutomaticRetries else {
            unavailable = true
            return .unavailable
        }
        automaticRetryCount += 1
        statusSyncRequested = false
        return .retry
    }

    public mutating func resetForExplicitRetry() {
        automaticRetryCount = 0
        unavailable = false
        protectedAccessSucceeded = false
        statusSyncRequested = false
    }

    /// Compatibility shim for existing explicit retry callers.
    public mutating func retry() { resetForExplicitRetry() }
}

/// Coordinates the one bounded DeviceInfo reread needed when firmware
/// publishes its XMC version only after startup. A READY event may arrive
/// repeatedly, so an outstanding read is explicitly coalesced.
public struct AlphaXMCFirmwareReadGate: Equatable {
    public private(set) var deviceInfoObserved = false
    public private(set) var xmcFirmwareReported = false
    public private(set) var readyObserved = false
    public private(set) var readPending = false
    private var readAttempted = false

    public init() {}

    public mutating func reset() {
        deviceInfoObserved = false
        xmcFirmwareReported = false
        readyObserved = false
        readPending = false
        readAttempted = false
    }

    @discardableResult
    public mutating func observeDeviceInfo(hasXMCFirmware: Bool) -> Bool {
        deviceInfoObserved = true
        xmcFirmwareReported = hasXMCFirmware
        if hasXMCFirmware { readPending = false }
        return requestIfEligible()
    }

    @discardableResult
    public mutating func observeReady() -> Bool {
        return observeOperational(.ready)
    }

    /// Startup is operational while the controller is ready, receiving, or
    /// processing. Firmware normally remains in receiving, so waiting for a
    /// literal READY status would miss the one bounded DeviceInfo reread.
    @discardableResult
    public mutating func observeOperational(_ state: ControllerState) -> Bool {
        guard state == .ready || state == .receiving || state == .processing else {
            return false
        }
        readyObserved = true
        return requestIfEligible()
    }

    public mutating func markReadCompleted(hasXMCFirmware: Bool) {
        readPending = false
        deviceInfoObserved = true
        xmcFirmwareReported = hasXMCFirmware
    }

    public mutating func markReadError() {
        readPending = false
        readAttempted = true
    }

    @discardableResult
    public mutating func retry() -> Bool {
        guard readyObserved, !xmcFirmwareReported, !readPending else { return false }
        readAttempted = false
        return requestIfEligible()
    }

    private mutating func requestIfEligible() -> Bool {
        guard readyObserved, deviceInfoObserved, !xmcFirmwareReported,
              !readPending, !readAttempted else { return false }
        readPending = true
        readAttempted = true
        return true
    }
}

/// Parsed, transport-neutral DeviceInfo data. Stable identity is kept
/// separate from CoreBluetooth's per-installation peripheral UUID.
public struct AlphaDeviceInfo: Equatable {
    public let model: String
    public let firmware: String
    public let xmcFirmware: String?
    public let protocolVersion: String
    public let stableIdentifier: String
    public let deviceName: String?
    public let hasCustomName: Bool?
    public let supportsNaming: Bool

    public init?(message: BLEMessage) {
        guard message.type == 1,
              let model = Self.text(message.field(tag: 1)),
              let firmware = Self.text(message.field(tag: 2)),
              let protocolVersion = Self.text(message.field(tag: 3)),
              let stable = message.field(tag: 5)?.value,
              !stable.isEmpty else { return nil }
        self.model = model
        self.firmware = firmware
        if let xmcField = message.field(tag: 6) {
            guard xmcField.wireType == .utf8,
                  !xmcField.value.isEmpty,
                  xmcField.value.count <= 32,
                  let xmcFirmware = Self.text(xmcField) else { return nil }
            self.xmcFirmware = xmcFirmware
        } else {
            self.xmcFirmware = nil
        }
        self.protocolVersion = protocolVersion
        self.stableIdentifier = stable.map { String(format: "%02x", $0) }.joined()
        let capabilities = message.field(tag: 4).flatMap { field -> UInt32? in
            guard field.wireType == .u32, field.value.count == 4 else { return nil }
            return BLECodec.readLE32(field.value, 0)
        }
        self.supportsNaming = (capabilities ?? 0) & 0x100 != 0
        if let name = message.field(tag: 7), name.wireType == .utf8,
           name.value.count <= DeviceNameContract.maximumUTF8Bytes,
           let decoded = String(data: name.value, encoding: .utf8),
           DeviceNameContract.validate(decoded) == .valid {
            self.deviceName = decoded
        } else {
            self.deviceName = nil
        }
        if let custom = message.field(tag: 8), custom.wireType == .bool,
           custom.value.count == 1, custom.value[0] <= 1 {
            self.hasCustomName = custom.value[0] != 0
        } else {
            self.hasCustomName = nil
        }
    }

    private static func text(_ field: BLEField?) -> String? {
        guard let value = field?.value,
              let decoded = String(data: value, encoding: .utf8) else { return nil }
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct BLEDiscoveryHealth: Equatable {
    public static let requiredCharacteristicCount = 6
    /// Channels 1, 2, 4, and 5 are required before a live session is ready:
    /// channel 2 carries the ConfigAck indication for the automatic ConfigGet
    /// readback. Channel 0 is the read-only DeviceInfo snapshot, while the
    /// protected command/ack channel 3 is optional until commands are used.
    public static let requiredNotificationChannels: Set<UInt8> = [1, 2, 4, 5]

    public private(set) var discovered: Set<UInt8> = []
    public private(set) var subscribed: Set<UInt8> = []

    public init() {}

    public var hasAllCharacteristics: Bool {
        discovered.count == Self.requiredCharacteristicCount &&
            discovered.isSuperset(of: Set(0..<Self.requiredCharacteristicCount).map(UInt8.init))
    }

    public var hasRequiredNotifications: Bool {
        subscribed.isSuperset(of: Self.requiredNotificationChannels)
    }

    public var isReady: Bool { hasAllCharacteristics && hasRequiredNotifications }

    public mutating func markDiscovered(_ channel: UInt8) { discovered.insert(channel) }
    public mutating func markSubscribed(_ channel: UInt8) { subscribed.insert(channel) }
    public mutating func setSubscribed(_ channel: UInt8, enabled: Bool) {
        if enabled { subscribed.insert(channel) } else { subscribed.remove(channel) }
    }
    public mutating func reset() { discovered.removeAll(); subscribed.removeAll() }
}

public enum RecentShotClubCorrectionDecision: Equatable {
    case ignore
    case synchronize(UUID?)
}

/// Decides whether a persisted club correction may also change the current
/// Launch selection. Only the newest shot owns that synchronization boundary;
/// archived/inactive clubs and an in-flight shot are deliberately ignored.
public enum RecentShotClubCorrectionPolicy {
    public static func decision(correctedShotID: UUID, latestShotID: UUID?,
                                targetClubID: UUID?, allowedClubIDs: Set<UUID>,
                                canSelectClub: Bool) -> RecentShotClubCorrectionDecision {
        guard canSelectClub, correctedShotID == latestShotID else { return .ignore }
        if let targetClubID, !allowedClubIDs.contains(targetClubID) {
            return .ignore
        }
        return .synchronize(targetClubID)
    }
}

/// Transport-neutral identity and phase gate for one live CoreBluetooth
/// session. A callback is valid only for the current peripheral and phase;
/// invalidation moves the gate to idle until a new generation starts.
public struct AlphaLiveSessionGate: Equatable {
    public enum Phase: String, Codable, CaseIterable, Hashable {
        case idle, connecting, discovering, subscribing, active
    }

    public private(set) var peripheralID: UUID?
    public private(set) var generation: UInt32
    public private(set) var phase: Phase

    public init(initialGeneration: UInt32 = 0) {
        self.peripheralID = nil
        self.generation = initialGeneration
        self.phase = .idle
    }

    @discardableResult
    public mutating func begin(peripheralID: UUID) -> UInt32 {
        generation &+= 1
        if generation == 0 { generation = 1 }
        self.peripheralID = peripheralID
        phase = .connecting
        return generation
    }

    public mutating func advance(peripheralID: UUID, to nextPhase: Phase) -> Bool {
        guard self.peripheralID == peripheralID,
              Self.canAdvance(from: phase, to: nextPhase) else { return false }
        phase = nextPhase
        return true
    }

    public func accepts(peripheralID: UUID, phase: Phase) -> Bool {
        phase != .idle && self.peripheralID == peripheralID && self.phase == phase
    }

    public func accepts(peripheralID: UUID, phases: Set<Phase>) -> Bool {
        phase != .idle && self.peripheralID == peripheralID && phases.contains(phase)
    }

    public mutating func invalidate(peripheralID: UUID) -> Bool {
        guard self.peripheralID == peripheralID else { return false }
        phase = .idle
        return true
    }

    public mutating func teardown() {
        peripheralID = nil
        phase = .idle
    }

    private static func canAdvance(from current: Phase, to next: Phase) -> Bool {
        switch (current, next) {
        case (.connecting, .discovering),
             (.discovering, .subscribing),
             (.subscribing, .active):
            return true
        default:
            return false
        }
    }
}

public struct ShotCard: Codable, Equatable {
    public let sequence: UInt32
    public let timestampUS: UInt64
    public let metrics: [String: MetricValue]
    public let launchEvidence: ShotResultEvidence?
    public let launchEvidenceIssue: ShotResultEvidenceIssue?
    public let processingTiming: ShotProcessingTiming?

    public init(sequence: UInt32, timestampUS: UInt64, metrics: [String: MetricValue],
                launchEvidence: ShotResultEvidence? = nil,
                launchEvidenceIssue: ShotResultEvidenceIssue? = nil,
                processingTiming: ShotProcessingTiming? = nil) {
        self.sequence = sequence; self.timestampUS = timestampUS; self.metrics = metrics
        self.launchEvidence = launchEvidence; self.launchEvidenceIssue = launchEvidenceIssue
        self.processingTiming = processingTiming
    }
}

public struct SessionHistory: Equatable {
    public private(set) var shots: [ShotCard] = []
    private let limit: Int

    public init(limit: Int = 100) { self.limit = max(1, limit) }

    public mutating func append(_ shot: ShotCard) {
        shots.append(shot)
        if shots.count > limit { shots.removeFirst(shots.count - limit) }
    }
}

public struct AckCorrelator<Value> {
    private var next: UInt32 = 0
    private var pending: [UInt32: Value] = [:]
    private let capacity: Int

    public init(capacity: Int = 8, initialSequence: UInt32 = 0) {
        self.capacity = max(1, capacity); self.next = initialSequence
    }

    public mutating func reserve(_ value: Value) -> UInt32? {
        guard pending.count < capacity else { return nil }
        var sequence = next
        var attempts = 0
        while pending[sequence] != nil && attempts < capacity {
            sequence &+= 1
            attempts += 1
        }
        guard pending[sequence] == nil else { return nil }
        next &+= 1
        pending[sequence] = value
        return sequence
    }

    /// Reserves a caller-selected sequence without advancing the normal
    /// monotonic allocator. Naming transactions use this to avoid replaying
    /// a bonded sensor's small firmware idempotency cache after app restart.
    @discardableResult
    public mutating func reserve(_ value: Value, sequence: UInt32) -> Bool {
        guard pending.count < capacity, pending[sequence] == nil else { return false }
        pending[sequence] = value
        return true
    }

    public func peek(sequence: UInt32) -> Value? {
        pending[sequence]
    }

    public mutating func resolve(sequence: UInt32) -> Value? {
        pending.removeValue(forKey: sequence)
    }

    /// Retires all outstanding operations without changing the next sequence
    /// value, so stale acknowledgements cannot mutate a later session.
    public mutating func retireAll() {
        pending.removeAll(keepingCapacity: true)
    }

    public var count: Int { pending.count }
}

public enum PendingOperation: Equatable {
    case command(GuardedCommand)
    case setDeviceName(name: String)
    case configGet
    case configSet(proposal: ConfigEditor.Values, expectedRevision: UInt32)
    case maintenanceSet
    case rawCapture
}

public struct MockBLETransport {
    public enum Event: Equatable {
        case scanStarted, discovered(name: String, rssi: Int)
        case connected, disconnected, subscribed(characteristic: UInt8)
        case received(Data), write(Data)
    }

    public private(set) var events: [Event] = []
    public private(set) var connected = false
    public private(set) var subscribed: Set<UInt8> = []
    public private(set) var latest: Data?

    public init() {}

    public mutating func scan() {
        events.append(.scanStarted)
    }

    public mutating func discover(name: String, rssi: Int) {
        events.append(.discovered(name: name, rssi: rssi))
    }

    public mutating func connect() {
        connected = true; events.append(.connected)
    }

    public mutating func disconnect() {
        connected = false; subscribed.removeAll(); events.append(.disconnected)
    }

    public mutating func subscribe(characteristic: UInt8) {
        guard connected else { return }
        subscribed.insert(characteristic)
        events.append(.subscribed(characteristic: characteristic))
    }

    public mutating func write(_ message: Data) throws {
        guard connected else { throw BLECodecError.argument }
        _ = try BLECodec.decode(message)
        events.append(.write(message))
    }

    public mutating func receive(_ message: Data, latest: Bool = true) {
        if latest { self.latest = message }
        events.append(.received(message))
    }
}

public struct MaintenanceCredentials: Equatable {
    public let ssid: String
    public let passphrase: String
    public let httpsURL: String
    public let expectedSHA256: String

    public init(ssid: String, passphrase: String, httpsURL: String, expectedSHA256: String) {
        self.ssid = ssid; self.passphrase = passphrase; self.httpsURL = httpsURL
        self.expectedSHA256 = expectedSHA256
    }

    public func validate() -> Bool {
        guard let parsedURL = URL(string: httpsURL),
              parsedURL.scheme?.caseInsensitiveCompare("https") == .orderedSame,
              let host = parsedURL.host, !host.isEmpty else { return false }
        return (1...32).contains(ssid.utf8.count) && (8...63).contains(passphrase.utf8.count) &&
            (13...256).contains(httpsURL.utf8.count) &&
            expectedSHA256.count == 64 && expectedSHA256.allSatisfy { $0.isHexDigit }
    }

    public static func isValidVersion(_ version: String) -> Bool {
        (1...32).contains(version.utf8.count)
    }

    public func redactedDictionary() -> [String: String] {
        ["ssid": "<redacted>", "passphrase": "<redacted>",
         "https_url": "<redacted>", "expected_sha256": "<redacted>"]
    }
}

public enum OTAState: String, Equatable {
    case idle, requested, downloading, verifying, ready, failed, cancelled
}

public struct ConfigEditor: Equatable {
    public struct Values: Equatable {
        public static let `default` = Values(thresholdTenthsMPH: 500,
                                              magnitude: 100,
                                              powerReduction: 0)

        public var thresholdTenthsMPH: UInt16
        public var magnitude: UInt16
        public var powerReduction: UInt8

        public init(thresholdTenthsMPH: UInt16, magnitude: UInt16, powerReduction: UInt8) {
            self.thresholdTenthsMPH = thresholdTenthsMPH; self.magnitude = magnitude
            self.powerReduction = powerReduction
        }
    }

    public enum Error: Swift.Error, Equatable { case staleRevision, invalidValues, noPending }
    public static let minimumThresholdTenthsMPH: UInt16 = 10
    public static let maximumThresholdTenthsMPH: UInt16 = 2000
    public static let minimumMagnitude: UInt16 = 1
    public static let maximumMagnitude: UInt16 = 2000
    public struct Pending: Equatable {
        public let revision: UInt32
        public let values: Values
    }
    public private(set) var appliedRevision: UInt32
    public private(set) var applied: Values
    public private(set) var pending: Pending?

    public init(revision: UInt32, values: Values) {
        self.appliedRevision = revision; self.applied = values
    }

    public mutating func stage(expectedRevision: UInt32, values: Values) throws {
        guard expectedRevision == appliedRevision else { throw Error.staleRevision }
        guard (Self.minimumThresholdTenthsMPH...Self.maximumThresholdTenthsMPH).contains(values.thresholdTenthsMPH),
              (Self.minimumMagnitude...Self.maximumMagnitude).contains(values.magnitude),
              values.powerReduction <= 7 else {
            throw Error.invalidValues
        }
        pending = Pending(revision: appliedRevision &+ 1, values: values)
    }

    public mutating func apply(atSafeBoundary: Bool) throws {
        guard let pending else { throw Error.noPending }
        guard atSafeBoundary else { return }
        appliedRevision = pending.revision; applied = pending.values; self.pending = nil
    }

    /// Drops an unconfirmed proposal while leaving firmware-confirmed values
    /// and revision untouched.
    public mutating func discardPending() { pending = nil }

    public mutating func applyReadback(status: UInt8, appliedRevision: UInt32,
                                       pendingRevision: UInt32,
                                       values: Values) throws {
        guard status == 0 else { throw Error.invalidValues }
        guard (Self.minimumThresholdTenthsMPH...Self.maximumThresholdTenthsMPH).contains(values.thresholdTenthsMPH),
              (Self.minimumMagnitude...Self.maximumMagnitude).contains(values.magnitude),
              values.powerReduction <= 7 else {
            throw Error.invalidValues
        }
        self.appliedRevision = appliedRevision
        self.applied = values
        self.pending = pendingRevision == 0 ? nil : Pending(revision: pendingRevision, values: values)
    }

    public mutating func applyConfirmedReadback(status: UInt8, baseRevision: UInt32,
                                                appliedRevision: UInt32,
                                                pendingRevision: UInt32,
                                                values: Values) throws {
        guard appliedRevision == baseRevision &+ 1 else { throw Error.staleRevision }
        try applyReadback(status: status, appliedRevision: appliedRevision,
                          pendingRevision: pendingRevision, values: values)
    }
}

public enum GuardedCommand: String, Equatable {
    case arm, rearm, reinitialize, reboot, enterMaintenance, exitMaintenance,
         getLatestShot, startOTA
}

public struct CommandGate {
    public init() {}

    public func canIssue(_ command: GuardedCommand, state: ControllerState, bonded: Bool) -> Bool {
        guard bonded else { return false }
        if command == .reinitialize {
            return state != .disconnected
        }
        if command == .arm || command == .rearm { return state == .ready }
        return state != .disconnected && state != .failed
    }
}

public struct BLELogEntry: Equatable {
    public let timestampUS: UInt64
    public let direction: String
    public let bytes: Data
    public let byteCount: Int
    public let purpose: String
    public let channel: UInt8?
    public let fragmentIndex: UInt16?
    public let fragmentCount: UInt16?
    public let redacted: Bool

    public init(timestampUS: UInt64, direction: String, bytes: Data,
                purpose: String = "transport", channel: UInt8? = nil,
                fragmentIndex: UInt16? = nil, fragmentCount: UInt16? = nil,
                byteCount: Int? = nil, redacted: Bool = false) {
        self.timestampUS = timestampUS
        self.direction = direction
        self.bytes = bytes
        self.byteCount = byteCount ?? bytes.count
        self.purpose = purpose
        self.channel = channel
        self.fragmentIndex = fragmentIndex
        self.fragmentCount = fragmentCount
        self.redacted = redacted
    }
}

public struct OTAStatus: Equatable {
    public private(set) var state: OTAState = .idle
    public private(set) var reason: String?

    public init() {}

    /* Decode the firmware's numeric status/reason pair without conflating a
       validated image with an in-progress download.  Keeping this in Core
       makes the terminal-reason mapping testable without CoreBluetooth. */
    public mutating func applyFirmwareStatus(state: UInt8, reason: UInt8) {
        switch state {
        case 0: self.state = .idle
        case 1: self.state = .requested
        case 2: self.state = .downloading
        case 3, 4: self.state = .verifying
        case 5: self.state = .ready
        case 6, 7: self.state = .failed
        default: self.state = .failed
        }
        guard reason != 0 else { self.reason = nil; return }
        /* Numeric values 1..12 are historical persisted/BLE values. New
           terminal reasons are appended at 13 and 14. */
        let names = ["none", "invalid_url", "invalid_hash", "downgrade",
                     "invalid_version", "invalid_mode", "hash_mismatch", "health_timeout",
                     "fatal_diagnostic", "exit_maintenance", "download_failure",
                     "health_gate", "terminal_persist_failure", "success", "select_failure"]
        self.reason = Int(reason) < names.count ? names[Int(reason)] : "unknown_reason_\(reason)"
    }

    public mutating func request(_ credentials: MaintenanceCredentials) {
        guard credentials.validate() else { state = .failed; reason = "invalid_maintenance_request"; return }
        state = .requested; reason = nil
    }

    public mutating func requestValidated() {
        state = .requested; reason = nil
    }

    public mutating func beginDownload() {
        guard state == .requested else { state = .failed; reason = "unexpected_download"; return }
        state = .downloading
    }

    public mutating func verify(expectedSHA256: String, actualSHA256: String) {
        guard state == .downloading else { state = .failed; reason = "unexpected_verify"; return }
        state = .verifying
        if expectedSHA256.lowercased() == actualSHA256.lowercased() {
            state = .ready; reason = nil
        } else {
            state = .failed; reason = "sha256_mismatch"
        }
    }

    public mutating func cancel() { state = .cancelled; reason = "cancelled" }
}

public enum Redaction {
    public static func diagnosticsJSON(snapshot: DiagnosticsSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    public static func diagnosticsJSON(state: ControllerState,
                                       protocolVersion: String,
                                       counters: [String: UInt32],
                                       maintenance: MaintenanceCredentials? = nil) throws -> Data {
        var object: [String: Any] = ["state": state.rawValue,
                                     "protocol": protocolVersion,
                                     "counters": counters]
        if let maintenance { object["maintenance"] = maintenance.redactedDictionary() }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}
