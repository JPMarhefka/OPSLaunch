// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreBluetooth
import Foundation
import OPSLaunchCore

struct SensorNameEditorIdentity: Equatable {
    let stableID: String
    let peerID: String
    let generation: UInt32
}

final class BLEViewModel: NSObject, ObservableObject {
    /// Ordered app-boundary events. SwiftUI redraws may coalesce Published
    /// values; these callbacks are invoked at the validated BLE decode point.
    var onAcceptedShot: ((ShotCard) -> Void)?
    /// Carries the connection identity alongside the accepted result so a
    /// deferred raw capture cannot attach by sequence number alone.
    var onAcceptedShotIdentity: ((ShotCard, String, String?) -> Void)?
    /// Called only after the verified OPRC bytes have been durably stored. The
    /// FFT/flight worker is scheduled by the app and never delays raw release.
    var onRawCaptureSaved: ((RawCaptureIdentity, Data) -> Void)?
    /// Invoked with verified bytes before the rolling RawCaptureStore save
    /// begins. Validation archiving is independent and never holds rearm.
    var onRawCaptureReadyForValidation: ((RawCaptureIdentity, Data) -> Void)?
    var onRawCaptureIncompleteForValidation: ((RawCaptureIdentity?, String, Int) -> Void)?
    var onRawCaptureCleared: (() -> Void)?
    var experimentalIQAnalysisProvider: (() -> [ExperimentalIQCaptureIdentity: ExperimentalIQShotAnalysis])?
    var onControllerState: ((ControllerState) -> Void)?
    private let serviceUUID = CBUUID(string: "7A420000-7C6D-4D4E-8F15-0A9D5E6B2430")
    private let uuids: [UInt8: CBUUID] = [
        0: CBUUID(string: "7A420001-7C6D-4D4E-8F15-0A9D5E6B2430"),
        1: CBUUID(string: "7A420002-7C6D-4D4E-8F15-0A9D5E6B2430"),
        2: CBUUID(string: "7A420003-7C6D-4D4E-8F15-0A9D5E6B2430"),
        3: CBUUID(string: "7A420004-7C6D-4D4E-8F15-0A9D5E6B2430"),
        4: CBUUID(string: "7A420005-7C6D-4D4E-8F15-0A9D5E6B2430"),
        5: CBUUID(string: "7A420006-7C6D-4D4E-8F15-0A9D5E6B2430")
    ]
    private lazy var central = CBCentralManager(delegate: self, queue: .main)
    private var peripheral: CBPeripheral?
    private var discoveredService: CBService?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var reassemblers: [CBUUID: BLEFragmentReassembler] = [:]
    private var sequence = AckCorrelator<PendingOperation>()
    private var sessionGate = AlphaLiveSessionGate()
    private var handshakePolicy = BLEConnectionHandshakePolicy()
    private var cancellationPolicy = BLEConnectionCancellationPolicy()
    private var rawModeAwaitingTerminalPeripheralID: UUID?
    private var handshakeDeadlineWorkItem: DispatchWorkItem?
    private var notificationWatchdogWorkItem: DispatchWorkItem?
    private var notificationWatchdog = BLERequiredNotificationWatchdog()
    private var writeScheduler = BLEWriteScheduler()
    private var mockScenario = AlphaMockScenario()
    private var reconnectPolicy = AlphaReconnectPolicy()
    private var reconnectWorkItem: DispatchWorkItem?
    private var explicitDisconnect = false
    private var scanPolicy = BLEScanRequestPolicy()
    private var discoveryPolicy = BLEDeviceDiscoveryPolicy()
    private var discoveryTimer: DispatchWorkItem?
    private var discoveredPeripherals: [String: CBPeripheral] = [:]
    private var discoveryGeneration: UInt64 = 0
    private var automaticConfigRefreshGate = AlphaAutomaticConfigRefreshGate()
    private var protectedStatusSyncGate = AlphaProtectedStatusSyncGate()
    private var protectedStatusRetryWorkItem: DispatchWorkItem?
    private var notificationRecoveryGate = AlphaNotificationRecoveryGate()
    private var xmcFirmwareReadGate = AlphaXMCFirmwareReadGate()
    private var commandReplySubscriptionPolicy = AlphaCommandReplySubscriptionPolicy()
    private var commandReplySubscriptionTimeoutWorkItem: DispatchWorkItem?
    private var pendingNameSave: BLEDeviceNameSaveTransaction?
    private var nameSaveTimeoutWorkItem: DispatchWorkItem?
    private var pendingNameDraft: String?
    private var pendingNameSubscriptionGeneration: UInt32?
    private var writePurposes: [UInt32: String] = [:]
    private var configReadbackRequestSequence: UInt32?
    private var configReadbackTimeoutWorkItem: DispatchWorkItem?
    private var diagnosticGATTCharacteristics: [DiagnosticGATTCharacteristicRecord] = []
    private var diagnosticBLEErrors: [DiagnosticBLEErrorRecord] = []
    private var diagnosticFragmentDiagnostics: [DiagnosticBLEFragmentRecord] = []
    private var diagnosticFragmentTransitions: [DiagnosticBLEFragmentTransitionRecord] = []
    private var diagnosticBLESubscriptionEvents: [DiagnosticBLESubscriptionEventRecord] = []
    private var speedPreviewReceipts: [DiagnosticSpeedPreviewReceipt] = []
    private var diagnosticConfiguration = DiagnosticsConfigurationTracker()
    private var lastHandshakeFailure: DiagnosticHandshakeFailure?
    private var lastControllerFailureRetention = DiagnosticControllerFailureRetention()
    private struct RawPendingRequest {
        let message: BLEMessage
        let operation: RawCaptureOperation
        let generation: UInt32
        var retries: Int
    }
    private let rawIO = DispatchQueue(label: "OPSLaunch.raw-capture.storage", qos: .utility)
    private lazy var rawStore: RawCaptureStore = {
#if DEBUG
        if let root = ProcessInfo.processInfo.environment["OPSLAUNCH_FIXTURE_ROOT"] {
            return RawCaptureStore(root: URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("raw-captures", isDirectory: true))
        }
#endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return RawCaptureStore(root: support.appendingPathComponent("OPSLaunch/raw-captures", isDirectory: true))
    }()
    private var rawPending: RawPendingRequest?
    private var rawTimeoutWork: DispatchWorkItem?
    private var rawPollWork: DispatchWorkItem?
    private var rawTransfer: RawCaptureTransferCoordinator?
    private var rawIdentity: RawCaptureIdentity?
    private var rawStoreGeneration: UInt64?
    private var rawConnectionID = UUID().uuidString
    private var rawCurrentShots: [(UInt32, UInt64)] = []
    private var rawEpoch = UUID()
    private var rawEnableAfterSubscription = false
    private var rawCancelRequested = false
    private var rawSaveSucceeded = false
    private var rawStaleRecoveryAttempts = 0
    private var rawStaleEvidenceIdentity: RawCaptureIdentity?
    private var rawStaleEvidenceWithoutIdentityRecorded = false
    /// Prevents repeated terminal callbacks for one opt-in attempt from
    /// creating duplicate no-identity incomplete records.
    private var rawStopEvidenceRecorded = false
    private var rawLastQueryUS: UInt64 = 0
    @Published private(set) var rawCapability = false
    @Published private(set) var rawEnabled = false
    @Published private(set) var rawModeUnconfirmed = false
    @Published private(set) var rawDesired = false
    @Published private(set) var rawHolding = false
    @Published private(set) var rawProgress = 0.0
    @Published private(set) var rawStatus = "Off"
    @Published private(set) var rawError: String?
    @Published private(set) var rawRecords: [RawCaptureRecord] = []
    @Published private(set) var rawTXFrames: UInt32 = 0
    @Published private(set) var rawRXMessages: UInt32 = 0
    @Published private(set) var maintenanceStaged = false
    private var maintenanceEntered = false

    @Published private(set) var status = "Bluetooth unavailable"
    @Published private(set) var connected = false
    @Published private(set) var scanning = false
    @Published private(set) var scanPending = false
    @Published private(set) var sensorCandidates: [BLEDiscoveryCandidate] = []
    @Published private(set) var sensorPickerPresented = false
    @Published private(set) var sensorPickerMessage: String?
    @Published private(set) var rssi: NSNumber?
    @Published private(set) var latestShot: ShotCard?
    /// Processing-only speed values from Status tag 6. This is cleared by a
    /// new capture/failure/disconnect or matching final ShotResult and never
    /// enters history.
    @Published private(set) var speedPreview: StatusSpeedPreview?
    private var speedPreviewReducer = StatusSpeedPreviewReducer()
    @Published private(set) var history = SessionHistory()
    @Published private(set) var controllerState: ControllerState = .disconnected {
        didSet { onControllerState?(controllerState) }
    }
    @Published private(set) var bonded = false
    private(set) var rawMessages: [Data] = []
    private(set) var decodedMessages: [BLEMessage] = []
    private(set) var logs: [BLELogEntry] = []
    @Published private(set) var otaStatus = OTAStatus()
    @Published private(set) var configurationError: String?
    @Published private(set) var commandReplyStatus: String?
    @Published private(set) var mockMode = false
    @Published private(set) var simulationScenario: SimulationScenario = .replayLatest
    @Published private(set) var transport: AlphaTransport = .live
    @Published private(set) var discoveryHealth = BLEDiscoveryHealth()
    @Published private(set) var lastProtocolError: String?
    @Published private(set) var retryDelay: TimeInterval?
    @Published private(set) var firmwareVersion: String?
    /// Processor provenance from DeviceInfo, retained until the next
    /// connection boundary so accepted-shot callbacks can freeze it.
    @Published private(set) var processorProvenance: String?
    @Published private(set) var xmcFirmwareVersion: String?
    @Published private(set) var protocolVersion: String?
    @Published private(set) var deviceModel: String?
    @Published private(set) var advertisedDeviceIdentifier: String?
    @Published private(set) var deviceName: String?
    @Published private(set) var hasCustomDeviceName: Bool?
    @Published private(set) var namingSupported = false
    @Published private(set) var nameSaveStatus: String?
    @Published private(set) var nameEditorRequested = false
    @Published private(set) var reconnectPending = false
    @Published private(set) var handshakeRetryAvailable = false
    @Published private(set) var maintenanceReady = false
    @Published private(set) var txCount: UInt32 = 0
    @Published private(set) var rxCount: UInt32 = 0
    @Published private(set) var acceptedShotCount: UInt32 = 0
    @Published private(set) var decodedMessageCount: UInt32 = 0
    @Published private(set) var config = ConfigEditor(
        revision: 1,
        values: .default)
    /// Set only around the synchronous simulated wire-frame acceptance. The
    /// accepted-shot callback consumes this before the value is cleared, so a
    /// later live/replay event can never inherit the fixture identity.
    private var transientSimulationScenarioID: String?
#if DEBUG && targetEnvironment(simulator)
    private var native29WireFixtureSequence: UInt32 = 0x7f29_0000
#endif

    var protectedAccessAvailable: Bool {
        AlphaProtectedAccessPolicy().allows(transport: transport, bonded: bonded,
                                             discoveryHealth: discoveryHealth)
    }

    /// Configuration values are displayable as firmware-applied only after a
    /// validated ConfigAck in this live connection. The editor's initial
    /// values remain a local draft until this projection is true.
    var configurationReadbackConfirmed: Bool {
        diagnosticConfiguration.confirmed != nil
    }

    /// Device Info currently advertises a placeholder on firmware. Keep that
    /// value visible to diagnostics but use CoreBluetooth's per-device UUID
    /// for local shot dedupe until firmware supplies a stable identity.
    var deviceIdentifier: String {
        // Keep the persistence identity stable for this connection even when
        // Device Info arrives after the first accepted result. The advertised
        // value remains available separately for diagnostics/display.
        return peripheral?.identifier.uuidString ?? (mockMode ? "simulated-device" : "unknown-device")
    }

    var isConfirmingNotifications: Bool { !mockMode && sessionGate.phase == .subscribing && !connected }
    /// Sensor naming is available while READY or armed/waiting RECEIVING. The
    /// firmware remains authoritative once actual UART acquisition begins.
    var canRenameSensor: Bool {
        DeviceNameAvailabilityPolicy.allows(
            connected: connected,
            namingSupported: namingSupported,
            sessionActive: sessionGate.phase == .active,
            state: controllerState,
            rawHolding: rawHolding,
            rawEnabled: rawEnabled,
            rawPending: rawPending != nil || rawEnableAfterSubscription,
            rawModeUnconfirmed: rawModeUnconfirmed,
            maintenanceReady: maintenanceReady,
            maintenanceStaged: maintenanceStaged,
            maintenanceEntered: maintenanceEntered,
            firmwareVersion: firmwareVersion)
    }

    var renameSensorAvailabilityMessage: String? {
        DeviceNameAvailabilityPolicy.unavailableReason(
            connected: connected,
            namingSupported: namingSupported,
            sessionActive: sessionGate.phase == .active,
            state: controllerState,
            rawHolding: rawHolding,
            rawEnabled: rawEnabled,
            rawPending: rawPending != nil || rawEnableAfterSubscription,
            rawModeUnconfirmed: rawModeUnconfirmed,
            maintenanceReady: maintenanceReady,
            maintenanceStaged: maintenanceStaged,
            maintenanceEntered: maintenanceEntered,
            firmwareVersion: firmwareVersion)
    }

    var nameEditorIdentity: SensorNameEditorIdentity? {
        guard let stableID = advertisedDeviceIdentifier,
              let peerID = peripheral?.identifier.uuidString,
              sessionGate.phase == .active else { return nil }
        return SensorNameEditorIdentity(stableID: stableID, peerID: peerID,
                                        generation: sessionGate.generation)
    }

    func requestNameEditor() {
        guard canRenameSensor else { return }
        nameEditorRequested = true
    }

    func dismissNameEditor() {
        nameEditorRequested = false
        cancelPendingNameSave(status: nil)
    }

    func dismissNameEditor(if identity: SensorNameEditorIdentity?) {
        guard let identity, identity == nameEditorIdentity else { return }
        dismissNameEditor()
    }

    func consumeNameEditorRequest() {
        nameEditorRequested = false
    }
    var notificationConfirmationDetail: String {
        let count = discoveryHealth.subscribed.intersection(BLEDiscoveryHealth.requiredNotificationChannels).count
        return "Confirming notifications \(count)/\(BLEDiscoveryHealth.requiredNotificationChannels.count)"
    }
    func presentationState(for state: ControllerState) -> RangePresentationState {
        RangePresentationMapper.map(state: state, simulated: mockMode,
            handshakePending: !mockMode && !connected && sessionGate.phase != .idle)
    }

    func toggleScan() {
        guard !mockMode, !connected, controllerState != .connecting else { return }
        // Launch and Device share this entry point. Once a live handshake has
        // failed, scanning directly could reconnect the same peripheral before
        // its cancellation callback is consumed. Route that explicit retry
        // through the generation-aware teardown barrier instead.
        if handshakeRetryAvailable {
            retryHandshake()
            return
        }
        let radioState = scanRadioState(for: central.state)
        let wasRequested = scanPolicy.isRequested
        switch scanPolicy.toggle(radioState: radioState) {
        case .start:
            reconnectWorkItem?.cancel(); reconnectWorkItem = nil
            retryDelay = nil; reconnectPending = false
            startDiscoveryScan()
            scanning = true
            scanPending = false
            status = "Scanning"
            controllerState = .scanning
        case .stop:
            stopDiscoveryScan()
            scanning = false
            scanPending = false
            if controllerState == .scanning { controllerState = .disconnected }
            status = "Scan stopped"
        case .waitForReadiness:
            scanning = false
            scanPending = true
            status = scanStatus(for: radioState)
        case .none:
            scanning = false
            scanPending = scanPolicy.isRequested && !scanPolicy.isActive
            switch radioState {
            case .poweredOff, .unauthorized, .unsupported:
                status = scanStatus(for: radioState)
            default:
                status = wasRequested ? "Scan cancelled" : scanStatus(for: radioState)
            }
        }
    }

    /// Recovers a connected Attention state without routing through the scan
    /// toggle (which intentionally no-ops while connected). Prefer the
    /// guarded latest-shot command so a valid late result can still be
    /// accepted; only fall back to the existing generation-aware retry/scan
    /// path when command access is unavailable.
    func recoverFromAttention() {
        if mockMode {
            selectSimulationScenario(.connecting)
            replayNextEvent()
            return
        }
        if canIssue(.getLatestShot) {
            issue(.getLatestShot)
            return
        }
        if handshakeRetryAvailable {
            retryHandshake()
            return
        }
        if connected {
            chooseAnotherSensor()
        } else {
            toggleScan()
        }
    }

    /// Deliberately abandons a possibly stale late-result resync and starts
    /// the existing generation-safe reconnect path. This remains available
    /// beside Resync because a device may answer `.getLatestShot` with the
    /// already-persisted previous result, leaving Attention unresolved.
    func reconnectFromAttention() {
        if mockMode {
            selectSimulationScenario(.connecting)
            replayNextEvent()
            return
        }
        if handshakeRetryAvailable {
            retryHandshake()
            return
        }
        if connected {
            chooseAnotherSensor()
        } else {
            toggleScan()
        }
    }

    @discardableResult
    func chooseSensor(id: String) -> Bool {
        guard discoveredPeripherals[id] != nil else {
            sensorPickerMessage = "Sensor no longer nearby; rescan"
            return false
        }
        let now = discoveryNow()
        let action = discoveryPolicy.select(id: id, now: now)
        sensorCandidates = discoveryPolicy.candidates
        let admittedIDs = Set(discoveryPolicy.candidates.map(\.id))
        discoveredPeripherals = discoveredPeripherals.filter {
            admittedIDs.contains($0.key)
        }
        guard case .connect(let candidate) = action,
              let peripheral = discoveredPeripherals[candidate.id] else {
            sensorPickerMessage = "Sensor no longer nearby; rescan"
            return false
        }
        sensorPickerMessage = nil
        stopDiscoveryScan(clearCandidates: false)
        latestShot = nil
        speedPreview = nil
        speedPreviewReducer.reset()
        connectToDiscoveredPeripheral(peripheral, candidate: candidate)
        return true
    }

    func cancelSensorSelection() {
        stopDiscoveryScan()
        if controllerState == .scanning { controllerState = .disconnected }
        status = "Scan cancelled"
    }

    /// Ends a failed/connecting target through the same identity barrier used
    /// by normal disconnect, allowing a deliberate scan for another sensor.
    func chooseAnotherSensor() {
        explicitDisconnect = true
        discoveryTimer?.cancel(); discoveryTimer = nil
        discoveryPolicy.cancel(); sensorCandidates.removeAll(); sensorPickerPresented = false
        scanPolicy.cancel()
        if scanning { central.stopScan(); scanning = false }
        if let current = peripheral {
            let awaiting = current.state != .disconnected
            cancellationPolicy.begin(peripheralID: current.identifier,
                                     awaitingTerminalCallback: awaiting)
            current.delegate = nil
            central.cancelPeripheralConnection(current)
            peripheral = nil
        }
        clearTransportState()
        latestShot = nil
        speedPreview = nil
        speedPreviewReducer.reset()
        explicitDisconnect = false
        guard central.state == .poweredOn else {
            status = "Bluetooth unavailable"
            controllerState = .disconnected
            return
        }
        let radioState = scanRadioState(for: central.state)
        _ = scanPolicy.toggle(radioState: radioState)
        startDiscoveryScan()
        status = "Scanning"
        controllerState = .scanning
    }

    func saveDeviceName(_ draft: String) {
        let name = DeviceNameContract.normalized(draft)
        guard DeviceNameContract.validate(name) == .valid else {
            nameSaveStatus = "Use a shorter name without line breaks or control characters"
            return
        }
        guard connected, namingSupported else {
            nameSaveStatus = "This connected sensor does not support naming"
            return
        }
        guard canRenameSensor else {
            nameSaveStatus = renameSensorAvailabilityMessage ??
                "Rename unavailable; try again when the sensor is ready"
            return
        }
        nameSaveStatus = "Saving name…"
        guard sessionGate.phase == .active, let currentPeripheral = peripheral else {
            nameSaveStatus = "Sensor connection ended; try again"
            return
        }
        guard commandReplySubscriptionPolicy.pendingCommand == nil,
              rawPending == nil,
              let replyUUID = uuids[AlphaCommandReplySubscriptionPolicy.replyChannel],
              let replyCharacteristic = characteristics[replyUUID] else {
            nameSaveStatus = "Command replies unavailable; try again"
            return
        }
        let generation = sessionGate.generation
        if !replyCharacteristic.isNotifying {
            pendingNameDraft = name
            pendingNameSubscriptionGeneration = generation
            nameSaveStatus = "Enabling command replies…"
            recordSubscriptionEvent(
                event: "subscribe_request", channel: AlphaCommandReplySubscriptionPolicy.replyChannel,
                reason: "name_save")
            currentPeripheral.setNotifyValue(true, for: replyCharacteristic)
            scheduleNameSubscriptionTimeout(generation: generation,
                                            peerID: currentPeripheral.identifier.uuidString)
            return
        }
        pendingNameDraft = nil
        pendingNameSubscriptionGeneration = nil
        do {
            guard protectedAccessAvailable,
                  let sequence = reserveNameSequence(name: name) else {
                nameSaveStatus = "Another operation is already pending"
                return
            }
            pendingNameSave = BLEDeviceNameSaveTransaction(
                name: name, sequence: sequence, generation: generation,
                peerID: currentPeripheral.identifier.uuidString,
                phase: .waitingAck, nowUS: monotonicNowUS())
            let message = try DeviceNameContract.setMessage(sequence: sequence, name: name)
            writePurposes[sequence] = "set device name"
            try write(message, channel: 3, sensitive: false)
            scheduleNameSaveTimeout()
        } catch {
            if let pending = pendingNameSave {
                _ = sequence.resolve(sequence: pending.sequence)
            }
            pendingNameSave = nil
            pendingNameDraft = nil
            pendingNameSubscriptionGeneration = nil
            nameSaveTimeoutWorkItem?.cancel()
            nameSaveTimeoutWorkItem = nil
            nameSaveStatus = "Name save failed; try again"
        }
    }

    private func reserveNameSequence(name: String) -> UInt32? {
        guard sequence.count < 8 else { return nil }
        for _ in 0..<16 {
            let candidate = UInt32.random(in: 1...UInt32.max)
            if sequence.reserve(.setDeviceName(name: name), sequence: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func scheduleNameSaveTimeout() {
        nameSaveTimeoutWorkItem?.cancel()
        guard let pending = pendingNameSave else { return }
        let generation = pending.generation
        let sequence = pending.sequence
        let peerID = pending.peerID
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  let current = self.pendingNameSave,
                  current.generation == generation,
                  current.sequence == sequence,
                  current.peerID == peerID,
                  current.isExpired(nowUS: self.monotonicNowUS()) else { return }
            self.cancelPendingNameSave(status: "Name save timed out; try again")
        }
        nameSaveTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(10), execute: work)
    }

    private func scheduleNameSubscriptionTimeout(generation: UInt32, peerID: String) {
        nameSaveTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.pendingNameDraft != nil,
                  self.pendingNameSubscriptionGeneration == generation,
                  self.peripheral?.identifier.uuidString == peerID,
                  self.sessionGate.generation == generation else { return }
            self.cancelPendingNameSave(status: "Command replies unavailable; try again")
        }
        nameSaveTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(10), execute: work)
    }

    private func cancelPendingNameSave(status: String?) {
        if let pending = pendingNameSave {
            _ = sequence.resolve(sequence: pending.sequence)
        }
        pendingNameSave = nil
        pendingNameDraft = nil
        pendingNameSubscriptionGeneration = nil
        nameSaveTimeoutWorkItem?.cancel(); nameSaveTimeoutWorkItem = nil
        nameSaveStatus = status
    }

    private func startDiscoveryScan() {
        discoveryGeneration &+= 1
        let generation = discoveryGeneration
        discoveryPolicy.start(generation: generation)
        discoveredPeripherals.removeAll(keepingCapacity: true)
        sensorCandidates.removeAll()
        sensorPickerMessage = nil
        sensorPickerPresented = false
        discoveryTimer?.cancel()
        central.scanForPeripherals(
            withServices: [serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanning = true
        scanPending = false
        status = "Scanning"
        controllerState = .scanning
    }

    private func stopDiscoveryScan(clearCandidates: Bool = true) {
        discoveryTimer?.cancel(); discoveryTimer = nil
        discoveryPolicy.cancel()
        if scanning { central.stopScan() }
        scanning = false
        scanPolicy.cancel()
        sensorPickerPresented = false
        if clearCandidates {
            sensorCandidates.removeAll()
            sensorPickerMessage = nil
            discoveredPeripherals.removeAll(keepingCapacity: true)
        }
    }

    private func scheduleDiscoverySettle(generation: UInt64, firstSeenAt now: TimeInterval) {
        discoveryTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.discoveryGeneration == generation else { return }
            self.discoveryTimer = nil
            guard self.discoveryPolicy.isScanning else { return }
            let action = self.discoveryPolicy.settle(now: self.discoveryNow())
            self.sensorCandidates = self.discoveryPolicy.candidates
            let admittedIDs = Set(self.discoveryPolicy.candidates.map(\.id))
            self.discoveredPeripherals = self.discoveredPeripherals.filter {
                admittedIDs.contains($0.key)
            }
            self.applyDiscoveryAction(action)
            if self.discoveryPolicy.isScanning,
               !self.discoveryPolicy.explicitChoiceRequired,
               let candidate = self.discoveryPolicy.candidates.first,
               self.discoveryPolicy.candidates.count == 1 {
                self.scheduleDiscoverySettle(generation: generation,
                                             firstSeenAt: candidate.lastSeen)
            }
        }
        discoveryTimer = work
        let delay = max(0, BLEDeviceDiscoveryPolicy.settleDuration - (discoveryNow() - now))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func discoveryNow() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func applyDiscoveryAction(_ action: BLEDiscoveryPolicyAction) {
        switch action {
        case .none: break
        case .choose(let candidates):
            sensorCandidates = candidates
            sensorPickerMessage = nil
            sensorPickerPresented = true
        case .connect(let candidate):
            guard let peripheral = discoveredPeripherals[candidate.id] else { return }
            stopDiscoveryScan(clearCandidates: false)
            connectToDiscoveredPeripheral(peripheral, candidate: candidate)
        case .invalidSelection: break
        }
    }

    private func connectToDiscoveredPeripheral(_ peripheral: CBPeripheral,
                                               candidate: BLEDiscoveryCandidate) {
        // History is global, but the live readout is scoped to the selected
        // sensor.  Clear the previous sensor's transient result before either
        // automatic or explicit selection begins its new handshake.
        latestShot = nil
        speedPreview = nil
        speedPreviewReducer.reset()
        if let current = self.peripheral, current !== peripheral {
            current.delegate = nil
            central.cancelPeripheralConnection(current)
            clearTransportState()
        }
        self.peripheral = peripheral
        lastControllerFailureRetention.observe(identifier: peripheral.identifier.uuidString, failure: nil)
        rssi = NSNumber(value: candidate.rssi)
        peripheral.delegate = self
        let generation = sessionGate.begin(peripheralID: peripheral.identifier)
        beginHandshake(generation: generation)
        beginDiagnosticConnection()
        scanPolicy.cancel()
        status = "Connecting"; controllerState = .connecting
        central.connect(peripheral)
    }

    func canIssue(_ command: GuardedCommand) -> Bool {
        guard commandReplySubscriptionPolicy.pendingCommand == nil, rawPending == nil else { return false }
        return commandAccessAllows(command)
    }

    func disconnect() {
        explicitDisconnect = true
        cancellationPolicy.clear()
        reconnectWorkItem?.cancel(); reconnectWorkItem = nil; retryDelay = nil
        reconnectPending = false
        scanPolicy.cancel()
        scanPending = false
        if mockMode {
            setMockMode(false)
            explicitDisconnect = false
            return
        }
        if scanning { central.stopScan(); scanning = false }
        if let peripheral {
            peripheral.delegate = nil
            central.cancelPeripheralConnection(peripheral)
            clearTransportState()
            self.peripheral = nil
            controllerState = .disconnected
            status = "Disconnected"
        } else {
            clearTransportState()
            self.peripheral = nil
            controllerState = .disconnected
            status = "Disconnected"
            explicitDisconnect = false
        }
    }

    /// Clears the in-memory diagnostics projection without changing the live
    /// BLE session, shot history, configuration, or controller state.
    func clearDiagnostics() {
        logs.removeAll(); rawMessages.removeAll(); decodedMessages.removeAll()
        lastHandshakeFailure = nil
        diagnosticBLEErrors.removeAll()
        diagnosticFragmentDiagnostics.removeAll()
        diagnosticFragmentTransitions.removeAll()
        diagnosticBLESubscriptionEvents.removeAll()
        speedPreviewReceipts.removeAll()
        diagnosticConfiguration.clearAcknowledgements()
        lastProtocolError = nil
        txCount = 0
        rxCount = 0
        acceptedShotCount = 0
        decodedMessageCount = 0
    }

    /// Retries the guarded DeviceInfo/Status synchronization for a live
    /// connection. This rereads the unprotected DeviceInfo and protected
    /// Status characteristics, letting CoreBluetooth perform its normal Just
    /// Works access flow.
    func retryDeviceSync() {
        guard !mockMode, let peripheral else { return }
        if sessionGate.phase == .subscribing {
            if notificationRecoveryGate.awaitingProtectedRead {
                requestNotificationRecoveryRead(peripheral)
                return
            }
            let channels = notificationRecoveryGate.recoveryChannels
            guard !channels.isEmpty else {
                status = "Still confirming protected notifications"
                return
            }
            notificationRecoveryGate.reset()
            for channel in channels {
                guard let uuid = uuids[channel], let characteristic = characteristics[uuid] else {
                    continue
                }
                guard let deadline = handshakePolicy.deadlineUS, monotonicNowUS() < deadline,
                      let ordinal = notificationWatchdog.reserveRetry(channel: channel, generation: sessionGate.generation) else { continue }
                discoveryHealth.setSubscribed(channel, enabled: false)
                recordSubscriptionEvent(
                    event: "subscribe_request", channel: channel, retryOrdinal: ordinal,
                    reason: "explicit_protected_recovery")
                peripheral.setNotifyValue(true, for: characteristic)
            }
            status = "Retrying protected notifications"
            return
        }
        guard sessionGate.phase == .active else { return }
        protectedStatusRetryWorkItem?.cancel()
        protectedStatusRetryWorkItem = nil
        _ = xmcFirmwareReadGate.retry()
        protectedStatusSyncGate.retry()
        requestProtectedStatusSync(peripheral)
    }

    /// Clears shot presentation and diagnostic counters while keeping the BLE
    /// connection, controller state, transport, and applied configuration.
    func clearShotSessionData() {
        latestShot = nil
        speedPreview = nil
        speedPreviewReducer.reset()
        history = SessionHistory()
        rawCurrentShots.removeAll()
        logs.removeAll()
        rawMessages.removeAll()
        decodedMessages.removeAll()
        lastProtocolError = nil
        txCount = 0
        rxCount = 0
        acceptedShotCount = 0
        decodedMessageCount = 0
    }

    func setMockMode(_ enabled: Bool) {
        if enabled {
            guard !mockMode else { return }
            explicitDisconnect = true
            cancellationPolicy.clear()
            reconnectWorkItem?.cancel(); reconnectWorkItem = nil; retryDelay = nil
            reconnectPending = false
            scanPolicy.cancel()
            scanPending = false
            if scanning { central.stopScan(); scanning = false }
            if let peripheral {
                peripheral.delegate = nil
                central.cancelPeripheralConnection(peripheral)
            }
            clearTransportState()
            diagnosticConfiguration.beginConnection("simulated-\(UUID().uuidString)")
            peripheral = nil
            mockScenario = AlphaMockScenario()
            mockScenario.resetReplay()
            simulationScenario = .highConfidence
            mockMode = true
            transport = .simulated
            connected = false
            rssi = nil
            bonded = false
            latestShot = nil
            speedPreview = nil
            speedPreviewReducer.reset()
            controllerState = .disconnected
            status = "Simulated transport · disconnected · High confidence result"
            explicitDisconnect = false
        } else {
            guard mockMode else { return }
            scanPolicy.cancel()
            scanPending = false
            mockMode = false
            cancellationPolicy.clear()
            transport = .live
            reconnectPending = false
            clearTransportState()
            peripheral = nil
            controllerState = .disconnected
            latestShot = nil
            speedPreview = nil
            speedPreviewReducer.reset()
            simulationScenario = .highConfidence
            status = central.state == .poweredOn ? "Live transport · disconnected" : "Bluetooth unavailable"
        }
    }

    /// Feeds one deterministic scenario event through the same inbound path
    /// used by CoreBluetooth notifications and long reads.
    func selectSimulationScenario(_ scenario: SimulationScenario) {
        guard mockMode else { return }
        simulationScenario = scenario
        status = "Simulated transport · \(scenario.title)"
    }

    func replayNextEvent() {
        guard mockMode else { return }
        let timestampUS = UInt64(Date().timeIntervalSince1970 * 1_000_000)
        if simulationScenario == .replayLatest && !mockScenario.hasCachedShot {
            status = "Simulated transport · play a shot first to resync the latest result"
            return
        }
        latestShot = nil
        speedPreview = nil
        speedPreviewReducer.reset()
        // Match a transport lifecycle boundary before a synchronous replay so
        // AppEnvironment cannot retain a stale Processing snapshot.
        controllerState = .disconnected
        do {
            let frames = try mockScenario.replaySelected(simulationScenario,
                                                         timestampUS: timestampUS)
            if frames.isEmpty {
                status = "Simulated transport · disconnected"
                return
            }
            transientSimulationScenarioID = simulationScenario.id
            defer { transientSimulationScenarioID = nil }
            for frame in frames {
                guard handle(frame) else { throw BLECodecError.argument }
            }
            status = "Simulated transport · \(controllerState.rawValue)"
        } catch {
            transientSimulationScenarioID = nil
            lastProtocolError = String(describing: error)
            status = "Simulated replay error"
        }
    }

#if DEBUG && targetEnvironment(simulator)
    /// Accepts one explicit full-I/Q result through the same mock transport,
    /// decoder, schema validation, and shot callback as a simulated replay.
    /// This action is intentionally unavailable in device and release builds.
    func replayNative29FullIQWireFixture() {
        if !mockMode { setMockMode(true) }
        guard mockMode else { return }
        let sequence = native29WireFixtureSequence
        native29WireFixtureSequence &+= 1
        let timestampUS = UInt64(Date().timeIntervalSince1970 * 1_000_000)
        do {
            transientSimulationScenarioID = Native29FullIQWireFixture.scenarioID
            defer { transientSimulationScenarioID = nil }
            let data = try Native29FullIQWireFixture.encodedShot(
                sequence: sequence, timestampUS: timestampUS)
            guard handle(data) else {
                throw Native29FullIQWireFixture.FixtureError.evidenceDecodeFailed
            }
            status = "Simulated transport · Native29 full-I/Q wire shot accepted"
        } catch {
            transientSimulationScenarioID = nil
            lastProtocolError = String(describing: error)
            status = "Simulated Native29 full-I/Q wire shot rejected"
        }
    }
#endif

    func stageConfig(thresholdTenthsMPH: UInt16, magnitude: UInt16,
                     powerReduction: UInt8) {
        guard mockMode || (protectedAccessAvailable && configurationReadbackConfirmed) else {
            configurationError = "Read current device settings before applying changes"
            return
        }
        do {
            let proposal = ConfigEditor.Values(thresholdTenthsMPH: thresholdTenthsMPH,
                                               magnitude: magnitude,
                                               powerReduction: powerReduction)
            let expectedRevision = config.appliedRevision
            /* Publish the pending proposal before writing. Mock transport can
               deliver its ACK synchronously, while live transport completes
               asynchronously; both paths must observe the same editor. */
            var candidate = config
            try candidate.stage(expectedRevision: expectedRevision, values: proposal)
            configurationError = nil
            guard let sequence = sequence.reserve(.configSet(proposal: proposal,
                                                              expectedRevision: expectedRevision))
            else {
                configurationError = "Config update could not be queued; another operation is pending."
                return
            }
            config = candidate
            diagnosticConfiguration.stageProposal(
                expectedRevision: expectedRevision,
                values: DiagnosticConfigurationValues(proposal))
            var threshold = Data(); BLECodec.appendLE(thresholdTenthsMPH, to: &threshold)
            var magnitudeData = Data(); BLECodec.appendLE(magnitude, to: &magnitudeData)
            var expected = Data(); BLECodec.appendLE(config.appliedRevision, to: &expected)
            let message = BLEMessage(type: 4, sequence: sequence, fields: [
                BLEField(tag: 1, wireType: .u16, value: threshold),
                BLEField(tag: 2, wireType: .u16, value: magnitudeData),
                BLEField(tag: 3, wireType: .u8, value: Data([powerReduction])),
                BLEField(tag: 4, wireType: .u32, value: expected)])
            do { try write(message, channel: 2) }
            catch {
                _ = self.sequence.resolve(sequence: sequence)
                config.discardPending()
                diagnosticConfiguration.discardProposal()
                throw error
            }
        } catch {
            configurationError = String(describing: error)
        }
    }

    func applyPendingConfigForMock() {
        do { try config.apply(atSafeBoundary: true); configurationError = nil }
        catch { configurationError = String(describing: error) }
    }

    func maintenance(ssid: String, passphrase: String, url: String,
                     sha256: String, version: String) {
#if OPSLAUNCH_PRIVATE_OTA
        guard canIssue(.enterMaintenance) else {
            configurationError = "Protected access or controller state is not ready"
            return
        }
        maintenanceStaged = false
        let credentials = MaintenanceCredentials(ssid: ssid, passphrase: passphrase,
                                                 httpsURL: url, expectedSHA256: sha256)
        guard credentials.validate() else {
            configurationError = "Invalid maintenance credentials or URL"
            return
        }
        guard MaintenanceCredentials.isValidVersion(version) else {
            configurationError = "Invalid maintenance version"
            return
        }
        guard let hashBytes = maintenanceHashBytes(sha256) else {
            configurationError = "Invalid SHA-256 value"
            return
        }
        do {
            guard let sequence = sequence.reserve(.maintenanceSet) else { return }
            let message = BLEMessage(type: 10, sequence: sequence, fields: [
                BLEField(tag: 1, wireType: .utf8, value: Data(ssid.utf8)),
                BLEField(tag: 2, wireType: .utf8, value: Data(passphrase.utf8)),
                BLEField(tag: 3, wireType: .utf8, value: Data(url.utf8)),
                BLEField(tag: 4, wireType: .bytes, value: hashBytes),
                BLEField(tag: 5, wireType: .utf8, value: Data(version.utf8))])
            do { try write(message, channel: 2, sensitive: true) }
            catch {
                _ = self.sequence.resolve(sequence: sequence)
                throw error
            }
            configurationError = nil
        } catch { configurationError = String(describing: error) }
#endif
    }

#if OPSLAUNCH_PRIVATE_OTA
    private func maintenanceHashBytes(_ value: String) -> Data? {
        let characters = Array(value)
        guard characters.count == 64 else { return nil }
        var bytes = Data(capacity: 32)
        for index in stride(from: 0, to: characters.count, by: 2) {
            let pair = String(characters[index..<(index + 2)])
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes.count == 32 ? bytes : nil
    }
#endif

    func redactedExport(persistence: DiagnosticPersistenceRecord? = nil,
                        historyRepair: PracticeHistoryRepairReport? = nil,
                        analysisProfile: LaunchAnalysisProfile? = nil,
                        acceptedRecords: [ShotRecord] = []) -> Data? {
        let isoFormatter = ISO8601DateFormatter()
        let shots = history.shots.map { shot in
            let metrics = shot.metrics.compactMap { key, metric -> DiagnosticMetricRecord? in
                guard let id = UInt16(key.replacingOccurrences(of: "metric_", with: "")) else {
                    return nil
                }
                return DiagnosticMetricRecord(id: id, value: metric.value, unit: metric.unit,
                                              status: MetricPresentation.stateText(for: metric),
                                              source: metric.source, kind: metric.kind, validity: metric.validity.rawValue,
                                              reason: metric.reason, confidence: metric.confidence, present: metric.present)
            }.sorted { $0.id < $1.id }
            let matches = acceptedRecords.filter { $0.deviceSequence == shot.sequence &&
                $0.deviceCompletedAtUS == shot.timestampUS &&
                $0.transport == (mockMode ? .simulated : .live) }
            let record = matches.count == 1 ? matches.first : nil
            return DiagnosticShotRecord(sequence: shot.sequence, timestampUS: shot.timestampUS,
                                        metrics: metrics, analysisProfile: record.map { $0.analysisProfile ?? .legacy },
                                        launchEvidenceIssue: record.flatMap { $0.launchEvidenceIssue?.rawValue ?? ($0.launchEvidence == nil ? "missing" : nil) },
                                        speedPairQuality: SpeedAssociationQuality.assess(shot.metrics),
                                        speedPairRatio: SpeedAssociationQuality.ratio(shot.metrics),
                                        carryFallbackEstimate: record?.carryFallbackEstimate,
                                        experimentalIQAnalysis: record?.experimentalIQAnalysis,
                                        processorProvenance: record?.processorProvenance,
                                        processingTiming: shot.processingTiming)
        }
        let protocolRecords = decodedMessages.enumerated().map { index, message in
            let raw = rawMessages[safe: index]
            let redacted = message.type == 10
            return DiagnosticProtocolRecord(
                direction: "rx", type: message.type, sequence: message.sequence,
                tags: message.fields.map(\.tag), byteCount: raw?.count ?? 0,
                hexPreview: redacted ? nil : raw.map { hexPreview($0) }, redactedBytes: redacted)
        }
        let transportRecords = logs.map { entry in
            DiagnosticTransportRecord(
                timestampUS: entry.timestampUS, direction: entry.direction,
                byteCount: entry.byteCount, purpose: entry.purpose, channel: entry.channel,
                fragmentIndex: entry.fragmentIndex, fragmentCount: entry.fragmentCount,
                hexPreview: entry.redacted ? nil : hexPreview(entry.bytes),
                redactedBytes: entry.redacted)
        }
        let health = DiagnosticBLEHealth(
            discovered: discoveryHealth.discovered.count, required: BLEDiscoveryHealth.requiredCharacteristicCount,
            notifications: discoveryHealth.subscribed.intersection(BLEDiscoveryHealth.requiredNotificationChannels).count,
            requiredNotifications: BLEDiscoveryHealth.requiredNotificationChannels.count,
            connected: connected, bonded: bonded)
        let snapshot = DiagnosticsSnapshot(
            generatedAt: isoFormatter.string(from: Date()), state: controllerState, status: status,
            protocolVersion: "OP/1.0", transport: transport, connected: connected, bonded: bonded,
            discovery: health,
            counters: DiagnosticsCounters(transportTXFrames: txCount, rxMessages: rxCount,
                                           decodedMessages: decodedMessageCount,
                                           acceptedShots: acceptedShotCount),
            lastProtocolError: lastProtocolError,
            lastConfigurationError: configurationError ?? otaStatus.reason,
            shots: shots, protocolRecords: protocolRecords, transportRecords: transportRecords,
            gattCharacteristics: diagnosticGATTCharacteristics,
            bleErrors: diagnosticBLEErrors,
            fragmentDiagnostics: diagnosticFragmentDiagnostics,
            fragmentTransitions: diagnosticFragmentTransitions,
            subscriptionEvents: diagnosticBLESubscriptionEvents,
            deviceInfo: diagnosticConfiguration.deviceInfo,
            configuration: diagnosticConfiguration.evidence(),
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            lastControllerFailure: lastControllerFailureRetention.failure, persistence: persistence,
            historyRepair: historyRepair, analysisProfile: analysisProfile,
            lastHandshakeFailure: lastHandshakeFailure,
            speedPreviewReceipts: speedPreviewReceipts)
        return try? Redaction.diagnosticsJSON(snapshot: snapshot)
    }

    func issue(_ command: GuardedCommand) {
        guard canIssue(command) else { return }
        commandReplyStatus = nil
        if mockMode {
            commandReplyStatus = "Sending \(commandReplyName(command))… waiting for device reply"
            sendCommand(command, connectionGeneration: nil)
            return
        }
        guard let peripheral,
              let uuid = uuids[AlphaCommandReplySubscriptionPolicy.replyChannel],
              let characteristic = characteristics[uuid],
              sessionGate.phase == .active else {
            commandReplyStatus = "Command replies unavailable · live connection is not ready"
            return
        }
        let generation = sessionGate.generation
        let replySubscribed = discoveryHealth.subscribed.contains(
            AlphaCommandReplySubscriptionPolicy.replyChannel) ||
            characteristic.isNotifying
        let action = commandReplySubscriptionPolicy.request(
            command, nowUS: monotonicNowUS(), connectionGeneration: generation,
            replyChannelSubscribed: replySubscribed)
        switch action {
        case .requestSubscription:
            commandReplyStatus = "Enabling command replies…"
            recordSubscriptionEvent(
                event: "subscribe_request", channel: AlphaCommandReplySubscriptionPolicy.replyChannel,
                reason: "command_reply_handshake")
            peripheral.setNotifyValue(true, for: characteristic)
            scheduleCommandReplySubscriptionTimeout(connectionGeneration: generation)
        case .send(let readyCommand):
            commandReplyStatus = "Sending \(commandReplyName(readyCommand))… waiting for device reply"
            sendCommand(readyCommand, connectionGeneration: generation)
        case .failed(let failedCommand, let reason):
            applyCommandReplyAction(.failed(failedCommand, reason))
        case .none:
            break
        }
    }

    private func commandAccessAllows(_ command: GuardedCommand) -> Bool {
        // Public builds keep the wire enum for passive compatibility but never
        // permit maintenance/OTA writes. The private product enables its
        // maintenance surface with OPSLAUNCH_PRIVATE_OTA.
#if !OPSLAUNCH_PRIVATE_OTA
        guard command != .enterMaintenance,
              command != .startOTA,
              command != .exitMaintenance else { return false }
#endif
        guard protectedAccessAvailable else { return false }
        guard CommandGate().canIssue(command, state: controllerState,
                                     bonded: bonded || mockMode) else {
            return false
        }
        return command != .startOTA || maintenanceEntered
    }

    private func sendCommand(_ command: GuardedCommand, connectionGeneration: UInt32?) {
        if let connectionGeneration {
            guard !mockMode,
                  sessionGate.phase == .active,
                  sessionGate.generation == connectionGeneration,
                  commandAccessAllows(command) else {
                _ = cancelPendingCommandReply(
                    command, reason: .connectionEnded,
                    connectionGeneration: connectionGeneration)
                return
            }
        } else {
            guard mockMode, commandAccessAllows(command) else { return }
        }
        let opcode: UInt8
        switch command {
        case .arm: opcode = 1
        case .rearm: opcode = 2
        case .reinitialize: opcode = 3
        case .reboot: opcode = 4
        case .enterMaintenance: opcode = 5
        case .exitMaintenance: opcode = 6
        case .getLatestShot: opcode = 7
        case .startOTA: opcode = 8
        }
        guard let sequence = sequence.reserve(.command(command)) else {
            if connectionGeneration != nil {
                _ = cancelPendingCommandReply(
                    command, reason: .sendFailed,
                    connectionGeneration: connectionGeneration)
            }
            return
        }
        if let connectionGeneration,
           !commandReplySubscriptionPolicy.markSent(
                command, sequence: sequence, connectionGeneration: connectionGeneration) {
            _ = self.sequence.resolve(sequence: sequence)
            _ = cancelPendingCommandReply(
                command, reason: .sendFailed,
                connectionGeneration: connectionGeneration)
            return
        }
        commandReplySubscriptionTimeoutWorkItem?.cancel()
        commandReplySubscriptionTimeoutWorkItem = nil
        pendingNameSave = nil
        nameSaveTimeoutWorkItem?.cancel(); nameSaveTimeoutWorkItem = nil
        pendingNameDraft = nil
        pendingNameSubscriptionGeneration = nil
        let message = BLEMessage(type: 6, sequence: sequence,
                                 fields: [BLEField(tag: 1, wireType: .u8, value: Data([opcode]))])
        do {
            try write(message, channel: 3)
        } catch {
            _ = self.sequence.resolve(sequence: sequence)
            if connectionGeneration != nil {
                _ = cancelPendingCommandReply(
                    command, reason: .sendFailed,
                    connectionGeneration: connectionGeneration)
            } else {
                status = "Unable to encode command"
            }
        }
    }

    private func scheduleCommandReplySubscriptionTimeout(connectionGeneration: UInt32) {
        commandReplySubscriptionTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.sessionGate.generation == connectionGeneration else { return }
            let action = self.commandReplySubscriptionPolicy.expire(
                nowUS: self.monotonicNowUS(), connectionGeneration: connectionGeneration)
            self.applyCommandReplyAction(action)
            self.commandReplySubscriptionTimeoutWorkItem = nil
        }
        commandReplySubscriptionTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    private func applyCommandReplyAction(
        _ action: AlphaCommandReplySubscriptionPolicy.Action
    ) {
        guard case .failed(let command, let reason) = action else { return }
        commandReplySubscriptionTimeoutWorkItem?.cancel()
        commandReplySubscriptionTimeoutWorkItem = nil
        switch reason {
        case .subscriptionFailed:
            commandReplyStatus = "\(commandReplyName(command)) unavailable · command-reply subscription failed"
        case .timedOut:
            commandReplyStatus = "\(commandReplyName(command)) unavailable · command-reply subscription timed out"
        case .connectionEnded:
            commandReplyStatus = "\(commandReplyName(command)) cancelled · connection ended"
        case .sendFailed:
            commandReplyStatus = "\(commandReplyName(command)) failed · command could not be sent"
        case .unknownOutcome:
            commandReplyStatus = "\(commandReplyName(command)) outcome unknown · BLE write failed; retry explicitly"
        }
    }

    /// Releases the command only when the failure still belongs to the same
    /// command and live connection. A stale callback must not cancel a newer
    /// command that has reused the policy after reconnect.
    @discardableResult
    private func cancelPendingCommandReply(
        _ command: GuardedCommand,
        reason: AlphaCommandReplySubscriptionPolicy.Failure,
        connectionGeneration: UInt32?
    ) -> Bool {
        guard commandReplySubscriptionPolicy.pendingCommand == command else {
            return false
        }
        if let connectionGeneration,
           commandReplySubscriptionPolicy.connectionGeneration != connectionGeneration {
            return false
        }
        let action = commandReplySubscriptionPolicy.cancel(reason: reason)
        applyCommandReplyAction(action)
        return true
    }

    /// A scheduler failure retires every outstanding protocol sequence. If a
    /// command had already been handed to CoreBluetooth, the device outcome
    /// is unknown and the user must choose whether to retry explicitly.
    private func cancelCommandReplyForRetiredSequences() {
        guard let command = commandReplySubscriptionPolicy.pendingCommand else { return }
        let reason: AlphaCommandReplySubscriptionPolicy.Failure =
            commandReplySubscriptionPolicy.isAwaitingAcknowledgement
            ? .unknownOutcome : .sendFailed
        _ = cancelPendingCommandReply(
            command, reason: reason,
            connectionGeneration: commandReplySubscriptionPolicy.connectionGeneration)
    }

    private func commandReplyName(_ command: GuardedCommand) -> String {
        switch command {
        case .arm: return "Arm"
        case .rearm: return "Rearm"
        case .reinitialize: return "Reinitialize"
        case .reboot: return "Reboot"
        case .enterMaintenance: return "Enter maintenance"
        case .exitMaintenance: return "Exit maintenance"
        case .getLatestShot: return "Get latest shot"
        case .startOTA: return "Start OTA"
        }
    }

    func refreshRawRecords() {
        let store = rawStore
        rawIO.async { [weak self] in
            let records = try? store.records(); let generation = try? store.generation()
            DispatchQueue.main.async {
                guard let self else { return }
                if let records { self.rawRecords = records }
                if let generation { self.rawStoreGeneration = generation }
            }
        }
    }

    func setRawLogging(_ enabled: Bool) {
        if !enabled {
            if let transfer = rawTransfer {
                rawStopEvidenceRecorded = true
                let value = RawCaptureIncomplete(identity: rawIdentity, reason: "cancelled", receivedBytes: transfer.bytes.count)
                let store = rawStore, generation = rawStoreGeneration
                rawIO.async { try? store.recordIncomplete(value, expectedGeneration: generation) }
            }
            rawDesired = false; rawCancelRequested = true; rawPollWork?.cancel(); rawPollWork = nil
            if rawEnableAfterSubscription {
                rawEnableAfterSubscription = false; rawCancelRequested = false; rawStatus = "Off"
                return
            }
            if rawPending == nil { sendRaw(.setMode, enabled: false) }
            return
        }
        guard !rawModeUnconfirmed else {
            rawError = "Raw mode state is unconfirmed. Reconnect before retrying raw logging."
            rawStatus = "Reconnect required before retry"
            return
        }
        guard rawCapability else { rawError = "Firmware update required"; rawStatus = "Firmware update required"; return }
        guard connected, bonded, !mockMode, let peripheral,
              let uuid = uuids[3], let characteristic = characteristics[uuid] else {
            rawError = "Encrypted command connection unavailable"; return
        }
        rawDesired = true; rawCancelRequested = false; rawError = nil
        rawStaleRecoveryAttempts = 0
        rawStaleEvidenceIdentity = nil
        rawStaleEvidenceWithoutIdentityRecorded = false
        rawStopEvidenceRecorded = false
        if !characteristic.isNotifying {
            rawEnableAfterSubscription = true; rawStatus = "Enabling command replies…"
            let epoch = rawEpoch, generation = sessionGate.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self, self.rawEpoch == epoch, self.sessionGate.generation == generation,
                      self.rawEnableAfterSubscription else { return }
                self.stopRawLocally(reason: "subscription_timeout", persistIncomplete: false)
            }
            peripheral.setNotifyValue(true, for: characteristic)
            return
        }
        prepareRawEnable()
    }

    private func prepareRawEnable() {
        let store = rawStore, epoch = rawEpoch, generation = sessionGate.generation
        rawStatus = "Preparing raw diagnostics…"
        rawIO.async { [weak self] in
            let result = Result { (try store.generation(), try store.records()) }
            DispatchQueue.main.async {
                guard let self, self.rawEpoch == epoch, self.sessionGate.generation == generation, self.rawDesired else { return }
                switch result {
                case .success(let (storeGeneration, records)):
                    self.rawStoreGeneration = storeGeneration; self.rawRecords = records
                    self.sendRaw(.setMode, enabled: true)
                case .failure: self.stopRawLocally(reason: "storage_unavailable", persistIncomplete: false)
                }
            }
        }
    }

    private func sendRaw(_ operation: RawCaptureOperation, token: UInt64 = 0,
                         offset: UInt32 = 0, enabled: Bool = false) {
        guard rawPending == nil, connected, sessionGate.phase == .active,
              (operation != .query || (rawEnabled && !rawCancelRequested)),
              (operation != .read || (rawEnabled && !rawCancelRequested && rawIdentity?.token == token)),
              (operation != .setMode || !enabled || rawDesired),
              let uuid = uuids[3], characteristics[uuid]?.isNotifying == true else { return }
        guard writeScheduler.queuedTransferCount == 0, commandReplySubscriptionPolicy.pendingCommand == nil else {
            let epoch = rawEpoch, generation = sessionGate.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.rawEpoch == epoch, self.sessionGate.generation == generation else { return }
                self.sendRaw(operation, token: token, offset: offset, enabled: enabled)
            }
            return
        }
        guard let requestSequence = sequence.reserve(.rawCapture) else { stopRawLocally(reason: "sequence_unavailable", persistIncomplete: true); return }
        do {
            let message = try RawCaptureProtocol.request(operation: operation, sequence: requestSequence,
                                                         token: token, offset: offset, enabled: enabled)
            rawPending = RawPendingRequest(message: message, operation: operation,
                                           generation: sessionGate.generation, retries: 0)
            try write(message, channel: 3); scheduleRawTimeout(sequence: requestSequence)
        } catch {
            _ = sequence.resolve(sequence: requestSequence); rawPending = nil
            writePurposes.removeValue(forKey: requestSequence)
            stopRawLocally(reason: "request_write_failed", persistIncomplete: true,
                           mayHaveReachedDevice: operation == .setMode)
        }
    }

    private func scheduleRawTimeout(sequence requestSequence: UInt32) {
        rawTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, var pending = self.rawPending, pending.message.sequence == requestSequence,
                  pending.generation == self.sessionGate.generation else { return }
            let pendingDisable = pending.operation == .setMode && pending.message.field(tag: 4)?.value.first == 0
            switch RawCaptureTimeoutPolicy.action(cancellationRequested: self.rawCancelRequested,
                                                  pendingDisable: pendingDisable, retries: pending.retries,
                                                  writeIdle: self.writeScheduler.queuedTransferCount == 0) {
            case .disable:
                _ = self.sequence.resolve(sequence: requestSequence); self.rawPending = nil
                self.writePurposes.removeValue(forKey: requestSequence)
                self.sendRaw(.setMode, enabled: false); return
            case .retry:
                pending.retries += 1; self.rawPending = pending
                do { try self.write(pending.message, channel: 3); self.scheduleRawTimeout(sequence: requestSequence); return }
                catch {
                    if pendingDisable {
                        self.stopRawLocally(reason: "disable_unconfirmed", persistIncomplete: true, mayHaveReachedDevice: true)
                        return
                    }
                }
            case .disableUnconfirmed:
                _ = self.sequence.resolve(sequence: requestSequence); self.rawPending = nil
                self.writePurposes.removeValue(forKey: requestSequence)
                self.stopRawLocally(reason: "disable_unconfirmed", persistIncomplete: true, mayHaveReachedDevice: true)
                return
            case .stop: break
            }
            _ = self.sequence.resolve(sequence: requestSequence); self.rawPending = nil
            self.writePurposes.removeValue(forKey: requestSequence)
            self.stopRawLocally(reason: "reply_timeout", persistIncomplete: true, mayHaveReachedDevice: pending.operation == .setMode)
            self.sendRaw(.setMode, enabled: false)
        }
        rawTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func requestRawQuery(immediate: Bool = false) {
        guard rawEnabled, rawPending == nil, rawTransfer == nil, !rawCancelRequested else { return }
        let now = monotonicNowUS()
        if !immediate && now >= rawLastQueryUS && now - rawLastQueryUS < 1_000_000 { scheduleRawPoll(); return }
        rawLastQueryUS = now; sendRaw(.query)
    }
    private func scheduleRawPoll() {
        rawPollWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.requestRawQuery() }
        rawPollWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func handleRawReply(_ message: BLEMessage) {
        guard let pending = rawPending, pending.message.sequence == message.sequence,
              pending.generation == sessionGate.generation,
              let reply = try? RawCaptureProtocol.reply(message), reply.operation == pending.operation else { return }
        rawTimeoutWork?.cancel(); rawTimeoutWork = nil
        _ = sequence.resolve(sequence: message.sequence); rawPending = nil
        writePurposes.removeValue(forKey: message.sequence)
        if rawCancelRequested && (pending.operation != .setMode || pending.message.field(tag: 4)?.value.first == 1) {
            sendRaw(.setMode, enabled: false); return
        }
        if reply.status == 3 && pending.operation != .setMode {
            handleRawStaleReply(enabled: reply.enabled)
            return
        }
        if reply.status != 0 {
            if pending.operation == .query && reply.status == 1 && !rawDesired {
                rawEnabled = false; rawHolding = false; rawModeUnconfirmed = false; rawStatus = "Off"; return
            }
            // The mode bit is authoritative even when the operation reports a
            // terminal firmware status (for example timeout/abort). Do not
            // force a reconnect when the device explicitly says it is off.
            if !reply.enabled {
                rawEnabled = false; rawHolding = false; rawModeUnconfirmed = false
            }
            stopRawLocally(reason: reply.status == 5 ? "firmware_timeout" : reply.status == 6 ? "firmware_aborted" : "device_rejected_\(reply.status)", persistIncomplete: true)
            if reply.enabled { sendRaw(.setMode, enabled: false) }
            return
        }
        switch pending.operation {
        case .setMode:
            rawEnabled = reply.enabled; rawModeUnconfirmed = false; rawCancelRequested = false
            if !reply.enabled { rawHolding = false; rawTransfer = nil; rawIdentity = nil }
            if let change = RawCaptureModeReconciliation.requestedChange(desired: rawDesired, actual: reply.enabled) {
                if change { prepareRawEnable() } else { sendRaw(.setMode, enabled: false) }
                return
            }
            if reply.enabled { rawStatus = "On · waiting for a shot"; requestRawQuery(immediate: true) }
            else { rawStatus = "Off" }
        case .query:
            guard reply.enabled else { stopRawLocally(reason: "firmware_disabled", persistIncomplete: true); return }
            guard reply.token != 0 else { rawHolding = false; rawStatus = "On · waiting for a shot"; scheduleRawPoll(); return }
            // Raw evidence is useful even if the separate ShotResult indication
            // was lost. Association is reported only for an exact match.
            guard reply.state == 1 || reply.state == 2, let storeGeneration = rawStoreGeneration else {
                stopRawLocally(reason: "invalid_capture_identity", persistIncomplete: true); return
            }
            _ = storeGeneration
            var transfer = RawCaptureTransferCoordinator(deviceID: deviceIdentifier, connectionEpoch: sessionGate.generation)
            guard transfer.begin(token: reply.token, sequence: reply.captureSequence, completedAtUS: reply.completedAtUS,
                                 total: reply.total, crc: reply.crc32) else {
                stopRawLocally(reason: "invalid_capture_header", persistIncomplete: true); return
            }
            rawIdentity = RawCaptureIdentity(deviceID: deviceIdentifier, connectionID: rawConnectionID,
                                             token: reply.token, sequence: reply.captureSequence, completedAtUS: reply.completedAtUS)
            rawTransfer = transfer; rawHolding = true; rawSaveSucceeded = false
            rawStatus = "Downloading shot \(reply.captureSequence)"; rawProgress = 0
            sendRaw(.read, token: reply.token, offset: 0)
        case .read:
            guard var transfer = rawTransfer, let identity = rawIdentity,
                  reply.state == 2,
                  reply.token == identity.token, reply.captureSequence == identity.sequence,
                  reply.completedAtUS == identity.completedAtUS, reply.total == transfer.total,
                  reply.crc32 == transfer.expectedCRC,
                  transfer.accept(token: reply.token, sequence: reply.captureSequence,
                                  completedAtUS: reply.completedAtUS, offset: reply.offset, bytes: reply.chunk) else {
                stopRawLocally(reason: "invalid_or_stale_chunk", persistIncomplete: true)
                sendRaw(.setMode, enabled: false); return
            }
            rawTransfer = transfer; rawProgress = Double(transfer.bytes.count) / Double(transfer.total)
            if transfer.bytes.count == transfer.total { saveRawTransfer(transfer, identity: identity) }
            else { sendRaw(.read, token: identity.token, offset: UInt32(transfer.bytes.count)) }
        case .release:
            rawTransfer = nil; rawIdentity = nil; rawHolding = false; rawProgress = 1
            rawStatus = rawSaveSucceeded ? "Raw capture saved" : "Raw capture incomplete"; refreshRawRecords()
            if rawEnabled { scheduleRawPoll() }
        }
    }

    private func handleRawStaleReply(enabled: Bool) {
        let attempt = rawStaleRecoveryAttempts
        rawStaleRecoveryAttempts += 1
        recordRawIncompleteEvidence(reason: "firmware_stale_capture")
        rawTransfer = nil; rawIdentity = nil; rawHolding = false; rawProgress = 0
        switch RawCaptureStaleRecoveryPolicy.action(
            attempts: attempt, desired: rawDesired,
            enabled: enabled, cancelled: rawCancelRequested) {
        case .retry:
            rawEnabled = true
            rawStatus = "Recovering raw diagnostics…"
            let epoch = rawEpoch, generation = sessionGate.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.rawEpoch == epoch,
                      self.sessionGate.generation == generation else { return }
                self.requestRawQuery(immediate: true)
            }
        case .rearm:
            rawEnabled = false
            rawStatus = "Re-enabling raw diagnostics…"
            sendRaw(.setMode, enabled: true)
        case .stop:
            // Firmware status 3 may also report that it has already expired
            // and disabled the hold. Treat that explicit wire fact as the
            // local mode truth before the bounded stop path; otherwise a
            // stale local `rawEnabled` bit would incorrectly claim the mode
            // remains unknown after the device confirmed it is off.
            rawEnabled = enabled
            if !enabled { rawModeUnconfirmed = false }
            stopRawLocally(reason: "stale_capture_recovery_exhausted", persistIncomplete: false)
            if enabled { sendRaw(.setMode, enabled: false) }
        }
    }

    private func saveRawTransfer(_ transfer: RawCaptureTransferCoordinator, identity: RawCaptureIdentity) {
        guard let expectedGeneration = rawStoreGeneration else { stopRawLocally(reason: "storage_unavailable", persistIncomplete: true); return }
        rawStatus = "Saving raw diagnostics—wait before the next shot"
        let store = rawStore, epoch = rawEpoch, connection = sessionGate.generation
        rawIO.async { [weak self] in
            let result: Result<Data, Error> = Result {
                let data = try transfer.finish()
                self?.onRawCaptureReadyForValidation?(identity, data)
                try store.save(data, crc: transfer.expectedCRC, identity: identity, expectedGeneration: expectedGeneration)
                return data
            }
            if case .failure = result {
                try? store.recordIncomplete(RawCaptureIncomplete(identity: identity, reason: "verification_or_storage_failed", receivedBytes: transfer.bytes.count), expectedGeneration: expectedGeneration)
            }
            DispatchQueue.main.async {
                guard let self, self.rawEpoch == epoch, self.sessionGate.generation == connection, self.rawIdentity == identity else { return }
                if case .failure = result {
                    self.rawError = "Capture verification or storage failed"; self.rawStatus = "Raw capture incomplete"; self.rawSaveSucceeded = false
                } else {
                    self.rawSaveSucceeded = true
                    self.rawStaleRecoveryAttempts = 0
                    self.rawStaleEvidenceIdentity = nil
                    self.rawStaleEvidenceWithoutIdentityRecorded = false
                    self.rawStopEvidenceRecorded = false
                    if case .success(let data) = result { self.onRawCaptureSaved?(identity, data) }
                }
                self.sendRaw(.release, token: identity.token)
            }
        }
    }

    private func stopRawLocally(reason: String, persistIncomplete: Bool, mayHaveReachedDevice: Bool = false) {
        let unknown = RawCaptureModeReconciliation.failureLeavesModeUnconfirmed(
            previouslyUnconfirmed: rawModeUnconfirmed, lastKnownEnabled: rawEnabled,
            modeRequestMayHaveReachedDevice: mayHaveReachedDevice || rawPending?.operation == .setMode)
        rawTimeoutWork?.cancel(); rawTimeoutWork = nil; rawPollWork?.cancel(); rawPollWork = nil
        if let pending = rawPending {
            _ = sequence.resolve(sequence: pending.message.sequence)
            writePurposes.removeValue(forKey: pending.message.sequence)
        }
        rawPending = nil
        let persistUnexpectedEvidence = persistIncomplete && (!rawCancelRequested || rawTransfer != nil)
        if RawCaptureLifecycle.shouldRecordIncompleteEvidence(
            persistIncomplete: persistUnexpectedEvidence,
            alreadyRecorded: rawStopEvidenceRecorded) {
            rawStopEvidenceRecorded = true
            let transferBytes = rawTransfer?.bytes.count ?? 0
            let value = RawCaptureIncomplete(identity: rawIdentity, reason: reason, receivedBytes: transferBytes)
            let store = rawStore, generation = rawStoreGeneration
            let callback = onRawCaptureIncompleteForValidation
            let identity = rawIdentity
            let bytes = transferBytes
            DispatchQueue.main.async { callback?(identity, reason, bytes) }
            rawIO.async { try? store.recordIncomplete(value, expectedGeneration: generation) }
        }
        rawTransfer = nil; rawIdentity = nil; rawEnabled = false; rawDesired = false
        rawHolding = false; rawEnableAfterSubscription = false; rawCancelRequested = false
        rawModeUnconfirmed = unknown
        rawStatus = "Raw capture incomplete"
        rawError = unknown ? "\(reason): device mode unconfirmed; it may remain enabled until timeout or disconnect." : reason
    }

    /// Retains one exact incomplete event for a stale hold even when firmware
    /// has already cleared the token and no transfer object exists. The raw
    /// index and validation callback therefore preserve the observed failure
    /// without inventing a capture identity.
    private func recordRawIncompleteEvidence(reason: String) {
        if let identity = rawIdentity {
            guard rawStaleEvidenceIdentity != identity else { return }
            rawStaleEvidenceIdentity = identity
        } else {
            guard !rawStaleEvidenceWithoutIdentityRecorded else { return }
            rawStaleEvidenceWithoutIdentityRecorded = true
        }
        let value = RawCaptureIncomplete(identity: rawIdentity, reason: reason,
                                         receivedBytes: rawTransfer?.bytes.count ?? 0)
        let store = rawStore, generation = rawStoreGeneration
        let callback = onRawCaptureIncompleteForValidation
        let identity = rawIdentity
        let bytes = rawTransfer?.bytes.count ?? 0
        DispatchQueue.main.async { callback?(identity, reason, bytes) }
        rawIO.async { try? store.recordIncomplete(value, expectedGeneration: generation) }
    }

    func clearRawDiagnostics() {
        stopRawLocally(reason: "cleared", persistIncomplete: false)
        rawEpoch = UUID(); let epoch = rawEpoch, store = rawStore
        rawIO.async { [weak self] in
            let result = Result { try store.clear(); return try store.generation() }
            DispatchQueue.main.async {
                guard let self, self.rawEpoch == epoch else { return }
                if case .success(let generation) = result {
                    self.rawStoreGeneration = generation; self.rawRecords = []
                    self.onRawCaptureCleared?()
                }
                else { self.rawError = "Could not clear raw diagnostics" }
            }
        }
        sendRaw(.setMode, enabled: false)
    }

    func prepareCompleteDiagnostics(base: Data, completion: @escaping (Result<URL, Error>) -> Void) {
        let store = rawStore, enabled = rawEnabled, unconfirmed = rawModeUnconfirmed, status = rawStatus, error = rawError
        let inProgress = rawTransfer.map { RawCaptureIncomplete(identity: rawIdentity, reason: "transfer_in_progress", receivedBytes: $0.bytes.count) }
        let txFrames = rawTXFrames, rxMessages = rawRXMessages
        let shots = rawCurrentShots, device = deviceIdentifier, connection = rawConnectionID
        let experimentalAnalyses = experimentalIQAnalysisProvider?() ?? [:]
        rawIO.async {
            let result = Result { () -> URL in
                let raw = try store.export()
                let decoded = try JSONSerialization.jsonObject(with: base)
                var object = (decoded as? [String: Any]) ?? ["retained_logs": decoded]
                var section = try JSONSerialization.jsonObject(with: JSONEncoder().encode(raw)) as? [String: Any] ?? [:]
                section["mode_enabled"] = unconfirmed ? NSNull() : enabled as Any; section["transfer_state"] = status
                section["mode_unconfirmed"] = unconfirmed
                section["retained_count"] = raw.captures.count; if let error { section["last_error"] = error }
                section["tx_frames"] = txFrames; section["rx_messages"] = rxMessages
                if var captures = section["captures"] as? [[String: Any]] {
                    for index in captures.indices {
                        let identity = raw.captures[index].identity
                        captures[index]["shot_result_match"] = identity.deviceID == device && identity.connectionID == connection && shots.contains {
                            RawCaptureModeReconciliation.matchesShot(captureSequence: identity.sequence, captureTimeUS: identity.completedAtUS, shotSequence: $0.0, shotTimeUS: $0.1)
                        }
                        let capture = raw.captures[index]
                        if let analysis = experimentalAnalyses.first(where: {
                            let key = $0.key
                            return key.deviceID == capture.identity.deviceID &&
                                key.connectionID == capture.identity.connectionID &&
                                key.token == capture.identity.token &&
                                key.sequence == capture.identity.sequence &&
                                key.completedAtUS == capture.identity.completedAtUS &&
                                key.crc32 == capture.crc32
                        })?.value,
                           let encoded = try? JSONEncoder().encode(analysis),
                           let json = try? JSONSerialization.jsonObject(with: encoded) {
                            captures[index]["experimental_iq_analysis"] = json
                        }
                    }
                    section["captures"] = captures
                }
                if let inProgress, let pending = try JSONSerialization.jsonObject(with: JSONEncoder().encode(inProgress)) as? [String: Any] {
                    var incomplete = section["incomplete"] as? [[String: Any]] ?? []
                    incomplete.append(pending); section["incomplete"] = incomplete
                }
                object["raw_captures"] = section
                let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
                return try DiagnosticsJSONFileWriter.write(data)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func monotonicNowUS() -> UInt64 {
        UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000)
    }

    private func write(_ message: BLEMessage, channel: UInt8,
                       sensitive: Bool = false) throws {
        let data = try BLECodec.encodeValidated(message)
        // Maintenance credentials are sensitive by semantic type even if a
        // caller forgets to pass the optional hint.
        let sensitivePayload = sensitive || message.type == 10
        writePurposes[message.sequence] = message.type == 13 ? "raw capture request" : ProtocolSemantic.forType(message.type).purpose
        if mockMode {
            try sendMock(data, channel: channel, sensitive: sensitivePayload)
            return
        }
        guard discoveryHealth.isReady else { throw BLECodecError.argument }
        guard let uuid = uuids[channel], let characteristic = characteristics[uuid],
              let peripheral else { throw BLECodecError.argument }
        let payloadCapacity = BLEWriteValueCapacityPolicy.payloadCapacity(
            withResponse: peripheral.maximumWriteValueLength(for: .withResponse),
            withoutResponse: peripheral.maximumWriteValueLength(for: .withoutResponse))
        let first = try writeScheduler.enqueue(
            message: data, channel: channel,
            transferID: UInt16(truncatingIfNeeded: message.sequence),
            requestSequence: message.sequence, redacted: sensitivePayload,
            payloadCapacity: payloadCapacity)
        if let first { submit(first, to: characteristic, peripheral: peripheral) }
    }

    private func submit(_ frame: BLEWriteFrame, to characteristic: CBCharacteristic,
                        peripheral: CBPeripheral) {
        peripheral.writeValue(frame.data, for: characteristic, type: .withResponse)
        if writePurposes[frame.requestSequence] == "raw capture request" {
            rawTXFrames &+= 1
        } else {
            appendLog(direction: frame.redacted ? "tx-maintenance-redacted" : "tx",
                      bytes: frame.logData, byteCount: frame.data.count,
                      purpose: writePurposes[frame.requestSequence] ?? "BLE TX frame",
                      channel: frame.channel, fragmentIndex: frame.fragmentIndex,
                      fragmentCount: nil, redacted: frame.redacted)
            txCount &+= 1
        }
    }

    private func sendMock(_ data: Data, channel: UInt8, sensitive: Bool) throws {
        let request = try? BLECodec.decode(data)
        let sensitivePayload = sensitive || request?.type == 10
        let purpose: String
        if let request {
            purpose = ProtocolSemantic.forType(request.type).purpose
        } else {
            purpose = "BLE simulated TX frame"
        }
        appendLog(direction: sensitivePayload ? "tx-simulated-maintenance-redacted" : "tx-simulated",
                  bytes: sensitivePayload ? Data() : data, byteCount: data.count,
                  purpose: purpose, channel: channel, redacted: sensitivePayload)
        txCount &+= 1
        do {
            let request = try BLECodec.decode(data)
            for response in try mockScenario.responses(to: request) {
                guard handle(response) else { throw BLECodecError.argument }
            }
        } catch {
            lastProtocolError = String(describing: error)
            status = "Simulated write error"
            throw error
        }
        _ = channel
    }

    private func appendLog(direction: String, bytes: Data, byteCount: Int? = nil,
                           purpose: String = "transport", channel: UInt8? = nil,
                           fragmentIndex: UInt16? = nil, fragmentCount: UInt16? = nil,
                           redacted: Bool = false) {
        let entry = BLELogEntry(timestampUS: UInt64(Date().timeIntervalSince1970 * 1_000_000),
                                direction: direction, bytes: bytes, purpose: purpose,
                                channel: channel, fragmentIndex: fragmentIndex,
                                fragmentCount: fragmentCount, byteCount: byteCount,
                                redacted: redacted)
        logs.append(entry)
        if logs.count > 200 { logs.removeFirst(logs.count - 200) }
    }

    @discardableResult
    private func handle(_ data: Data, channel: UInt8? = nil) -> Bool {
        do {
            let message = try BLECodec.decode(data)
            try BLECodec.validateSchema(message)
            if message.type == 14 {
                rawRXMessages &+= 1
                handleRawReply(message)
                return true
            }
            let semantic = ProtocolSemantic.forType(message.type)
            let sensitive = message.type == 10
            let safeMessage = sensitive
                ? BLEMessage(type: message.type, sequence: message.sequence,
                             fields: message.fields.map { BLEField(tag: $0.tag, wireType: $0.wireType, value: Data()) })
                : message
            appendLog(direction: sensitive ? "rx-maintenance-redacted" : "rx",
                      bytes: sensitive ? Data() : data, byteCount: data.count,
                      purpose: semantic.purpose, channel: channel, redacted: sensitive)
            rxCount &+= 1
            decodedMessageCount &+= 1
            rawMessages.append(sensitive ? Data() : data)
            if rawMessages.count > 100 { rawMessages.removeFirst(rawMessages.count - 100) }
            decodedMessages.append(safeMessage)
            if decodedMessages.count > 100 { decodedMessages.removeFirst(decodedMessages.count - 100) }
            if (message.type == 2 || message.type == 8),
               lastProtocolError?.hasPrefix("fragment:") == true {
                lastProtocolError = nil
                if status == "Invalid BLE fragment" { status = "Connected" }
            }
            switch message.type {
            case 1:
                if let info = AlphaDeviceInfo(message: message) {
                    deviceModel = info.model
                    firmwareVersion = info.firmware
                    xmcFirmwareVersion = info.xmcFirmware
                    protocolVersion = info.protocolVersion
                    advertisedDeviceIdentifier = info.stableIdentifier
                    deviceName = info.deviceName
                    hasCustomDeviceName = info.hasCustomName
                    namingSupported = info.supportsNaming
                    lastControllerFailureRetention.observe(identifier: deviceIdentifier,
                                                           failure: nil)
                    let capabilities: UInt32? = message.field(tag: 4).flatMap { field in
                        guard field.value.count == 4 else { return nil }
                        return BLECodec.readLE32(field.value, 0)
                    }
                    processorProvenance = (capabilities ?? 0) & 0x80 != 0
                        ? "ops243_iq_device-v1"
                        : "ops243_sz_coherent-v2"
                    rawCapability = (capabilities ?? 0) & 0x40 != 0
                    diagnosticConfiguration.setDeviceInfo(DiagnosticDeviceInfo(
                        model: info.model, espFirmware: info.firmware,
                        xmcFirmware: info.xmcFirmware,
                        advertisedProtocol: info.protocolVersion,
                        advertisedCapabilities: capabilities,
                        advertisedStableIdentifier: info.stableIdentifier,
                        coreBluetoothIdentifier: peripheral?.identifier.uuidString,
                        processorProvenance: processorProvenance ?? "ops243_sz_coherent-v2",
                        deviceName: info.deviceName, hasCustomName: info.hasCustomName,
                        namingSupported: info.supportsNaming))
                    if var pending = pendingNameSave,
                       pending.phase == .waitingReadback,
                       pending.generation == sessionGate.generation,
                       pending.peerID == peripheral?.identifier.uuidString,
                       info.deviceName == pending.name,
                       info.hasCustomName == true {
                        pendingNameSave = nil
                        nameSaveTimeoutWorkItem?.cancel(); nameSaveTimeoutWorkItem = nil
                        nameSaveStatus = "Name saved on sensor"
                    }
                    if xmcFirmwareReadGate.readPending {
                        xmcFirmwareReadGate.markReadCompleted(
                            hasXMCFirmware: info.xmcFirmware != nil)
                    } else if xmcFirmwareReadGate.observeDeviceInfo(
                        hasXMCFirmware: info.xmcFirmware != nil) {
                        requestDeviceInfoReadIfNeeded()
                    }
                }
            case 2:
                if channel == 1 || channel == nil {
                    protectedStatusSyncGate.markProtectedAccessSucceeded()
                    protectedStatusRetryWorkItem?.cancel()
                    protectedStatusRetryWorkItem = nil
                    clearProtectedStatusSyncBanner()
                }
                let identity = deviceIdentifier
                var decodedFailure: DiagnosticControllerFailure?
                if let field = message.field(tag: 5) {
                    if field.wireType == .bytes,
                       let failure = DiagnosticControllerFailure(
                           bytes: field.value,
                           receivedAt: ISO8601DateFormatter().string(from: Date())) {
                        decodedFailure = failure
                        if lastProtocolError == "status_failure_record_invalid" {
                            lastProtocolError = nil
                        }
                    } else {
                        /* Status tag 5 is optional evidence. Keep the base
                           state usable and expose one bounded diagnostic
                           marker when its extension is malformed or uses a
                           different wire type. The raw validated message is
                           already retained in the capped protocol record. */
                        lastProtocolError = "status_failure_record_invalid"
                    }
                }
                lastControllerFailureRetention.observe(identifier: identity,
                                                       failure: decodedFailure)
                let connectionGeneration = mockMode ? 0 : sessionGate.generation
                speedPreviewReducer.beginConnection(generation: connectionGeneration)
                if let raw = message.field(tag: 1)?.value.first {
                    controllerState = FirmwareStatusReducer.firmwareState(status: raw)
                    speedPreviewReducer.observeStatus(sequence: message.sequence,
                                                     state: controllerState,
                                                     generation: connectionGeneration)
                    speedPreview = speedPreviewReducer.current
                    if xmcFirmwareReadGate.observeOperational(controllerState) {
                        requestDeviceInfoReadIfNeeded()
                    }
                }
                if let previewField = message.field(tag: StatusSpeedPreview.tag) {
                    guard let preview = StatusSpeedPreviewDecoder.decode(
                        previewField, expectedSequence: message.sequence) else {
                        lastProtocolError = "status_speed_preview_invalid"
                        break
                    }
                    if speedPreviewReducer.observePreview(
                        preview.withReceipt(at: monotonicNowUS()),
                        generation: connectionGeneration) {
                        speedPreview = speedPreviewReducer.current
                        if let acceptedPreview = speedPreview {
                            recordSpeedPreviewReceipt(acceptedPreview,
                                                      generation: connectionGeneration)
                        }
                    }
                } else {
                    speedPreview = speedPreviewReducer.current
                }
            case 5:
                let status = message.field(tag: 1)?.value.first ?? 1
                let operation = sequence.resolve(sequence: message.sequence)
                let diagnosticOperation: DiagnosticConfigAckOperation
                switch operation {
                case .configGet?: diagnosticOperation = .configGet
                case .configSet?: diagnosticOperation = .configSet
                default: diagnosticOperation = .uncorrelated
                }
                if case .configGet? = operation {
                    configReadbackRequestSequence = nil
                    configReadbackTimeoutWorkItem?.cancel()
                    configReadbackTimeoutWorkItem = nil
                }
                let ackValues = configAckValues(message)
                let appliedRevision = message.field(tag: 2).flatMap { field in
                    field.value.count == 4 ? BLECodec.readLE32(field.value, 0) : nil
                }
                let pendingRevision = message.field(tag: 3).flatMap { field in
                    field.value.count == 4 ? BLECodec.readLE32(field.value, 0) : nil
                }
                var outcome: DiagnosticConfigApplicationOutcome = .uncorrelated
                switch operation {
                case .configGet:
                    if status == 0 {
                        outcome = applyConfigReadback(message)
                        if outcome == .accepted {
                            protectedStatusSyncGate.markProtectedAccessSucceeded()
                            protectedStatusRetryWorkItem?.cancel()
                            protectedStatusRetryWorkItem = nil
                            clearProtectedStatusSyncBanner()
                            automaticConfigRefreshGate.markRequestConfirmed()
                        } else {
                            automaticConfigRefreshGate.markRequestFailed()
                        }
                    } else {
                        configurationError = "Config readback failed"
                        automaticConfigRefreshGate.markRequestFailed()
                        outcome = .rejectedFirmwareStatus
                    }
                case .configSet(_, let baseRevision):
                    if status == 0 {
                        outcome = applyConfigReadback(message, baseRevision: baseRevision)
                        if outcome == .accepted {
                            automaticConfigRefreshGate.markRequestConfirmed()
                        }
                    } else {
                        config.discardPending()
                        diagnosticConfiguration.discardProposal()
                        configurationError = "Config update failed"
                        outcome = .rejectedFirmwareStatus
                    }
                default:
                    if status != 0 { configurationError = "Config readback failed" }
                }
                diagnosticConfiguration.recordAck(
                    timestampUS: UInt64(Date().timeIntervalSince1970 * 1_000_000),
                    sequence: message.sequence, status: status,
                    appliedRevision: appliedRevision, pendingRevision: pendingRevision,
                    values: ackValues, operation: diagnosticOperation,
                    applicationOutcome: operation == nil ? .uncorrelated : outcome)
            case 7:
                let status = message.field(tag: 1)?.value.first ?? 1
                let ackOpcode = message.field(tag: 2)?.value.first
                if let expected = sequence.peek(sequence: message.sequence),
                   case .setDeviceName = expected {
                    guard ackOpcode == 9,
                          var pending = pendingNameSave,
                          pending.acceptsAck(
                            sequence: message.sequence,
                            generation: sessionGate.generation,
                            peerID: peripheral?.identifier.uuidString ?? "",
                            opcode: ackOpcode ?? 0) else { break }
                    _ = sequence.resolve(sequence: message.sequence)
                    if status == 0 {
                        pending.advance(to: .waitingReadback, nowUS: monotonicNowUS())
                        pendingNameSave = pending
                        nameSaveStatus = "Confirming name on sensor…"
                        if let livePeripheral = peripheral,
                           let deviceInfoCharacteristic = uuids[0].flatMap({ characteristics[$0] }) {
                            livePeripheral.readValue(for: deviceInfoCharacteristic)
                        }
                        scheduleNameSaveTimeout()
                    } else {
                        cancelPendingNameSave(status: "Name rejected by sensor")
                    }
                } else if let operation = sequence.resolve(sequence: message.sequence),
                          case .command(let command) = operation {
                    _ = commandReplySubscriptionPolicy.observeAcknowledgement(
                        sequence: message.sequence)
                    commandReplySubscriptionTimeoutWorkItem?.cancel()
                    commandReplySubscriptionTimeoutWorkItem = nil
#if OPSLAUNCH_PRIVATE_OTA
                    if command == .enterMaintenance && status == 0 {
                        maintenanceEntered = true; maintenanceReady = true
                    } else if command == .exitMaintenance && status == 0 {
                        maintenanceEntered = false; maintenanceReady = false; maintenanceStaged = false
                    }
#endif
                    commandReplyStatus = status == 0
                        ? "\(commandReplyName(command)) succeeded"
                        : "\(commandReplyName(command)) failed · device result \(status)"
                    if status != 0 { configurationError = "Command failed" }
                }
            case 11:
#if OPSLAUNCH_PRIVATE_OTA
                let status = message.field(tag: 1)?.value.first ?? 1
                if let operation = sequence.resolve(sequence: message.sequence),
                   case .maintenanceSet = operation {
                    if status == 0 {
                        maintenanceStaged = true
                        otaStatus.requestValidated()
                        issue(.enterMaintenance)
                    } else {
                        maintenanceStaged = false
                        configurationError = "Maintenance staging failed"
                    }
                }
#endif
            case 8:
                decodeShot(message)
            case 12:
                if let raw = message.field(tag: 1)?.value.first {
                    otaStatus.applyFirmwareStatus(
                        state: raw, reason: message.field(tag: 2)?.value.first ?? 0)
                }
            default:
                break
            }
            return true
        } catch {
            if channel == 0 { xmcFirmwareReadGate.markReadError() }
            lastProtocolError = String(describing: error)
            status = "Protocol/schema error"
            return false
        }
    }

    private func decodeShot(_ message: BLEMessage) {
        guard let timestampField = message.field(tag: 1), timestampField.value.count == 8 else { return }
        let timestamp = UInt64(BLECodec.readLE32(timestampField.value, 0)) |
            UInt64(BLECodec.readLE32(timestampField.value, 4)) << 32
        let metrics = message.fields.filter { $0.tag == 0x20 }.reduce(into: [String: MetricValue]()) {
            partial, field in
            guard field.value.count >= 2 else { return }
            let metricID = BLECodec.readLE16(field.value, 0)
            guard field.value.count >= 8 else {
                partial["metric_\(metricID)"] = .absent(unit: "unknown", reason: "truncated_metric")
                return
            }
            let flags = field.value[2]
            let unit = field.value[3]
            let source = field.value[4]
            let kind = field.value[5]
            let validity = field.value[6]
            let reason = field.value[7]
            let value: Double? = flags & 1 != 0 && field.value.count >= 16
                ? Double(bitPattern: UInt64(BLECodec.readLE32(field.value, 8)) |
                         UInt64(BLECodec.readLE32(field.value, 12)) << 32) : nil
            let confidence: Float? = flags & 2 != 0 && field.value.count >= 20
                ? Float(bitPattern: BLECodec.readLE32(field.value, 16)) : nil
            partial["metric_\(metricID)"] = MetricValue(
                value: value,
                unit: metricUnit(unit), source: metricSource(source),
                validity: metricValidity(validity),
                reason: metricReason(reason, metricID: metricID), confidence: confidence,
                kind: metricKind(kind), present: flags & 1 != 0)
        }
        let evidenceFields = message.fields.filter { $0.tag == 0x21 }
        let evidence: ShotResultEvidence?
        let evidenceIssue: ShotResultEvidenceIssue?
        if evidenceFields.count != 1 {
            evidence = nil
            evidenceIssue = evidenceFields.isEmpty ? .missing : .invalidHeader
        } else {
            switch ShotResultEvidenceDecoder.decode(evidenceFields[0]) {
            case .success(let parsed):
                evidence = parsed
                evidenceIssue = parsed == nil ? .missing : nil
            case .failure(let issue):
                evidence = nil
                evidenceIssue = issue
            }
        }
        let processingTiming = ShotProcessingTiming.decode(
            message.field(tag: 0x22), expectedSequence: message.sequence)
        let connectionGeneration = mockMode ? 0 : sessionGate.generation
        let finalReceivedAtUS = monotonicNowUS()
        finalizeSpeedPreviewReceipt(sequence: message.sequence,
                                    generation: connectionGeneration,
                                    at: finalReceivedAtUS)
        speedPreviewReducer.observeFinal(sequence: message.sequence,
                                         generation: connectionGeneration)
        speedPreview = speedPreviewReducer.current
        let shot = ShotCard(sequence: message.sequence, timestampUS: timestamp, metrics: metrics,
                            launchEvidence: evidence, launchEvidenceIssue: evidenceIssue,
                            processingTiming: processingTiming)
        latestShot = shot; history.append(shot); acceptedShotCount &+= 1
        rawCurrentShots.append((shot.sequence, shot.timestampUS))
        if rawCurrentShots.count > RawCaptureRetention.limit {
            rawCurrentShots.removeFirst(rawCurrentShots.count - RawCaptureRetention.limit)
        }
        onAcceptedShot?(shot)
        let simulationScenarioID = mockMode ? transientSimulationScenarioID : nil
        onAcceptedShotIdentity?(shot, rawConnectionID, simulationScenarioID)
        if rawEnabled {
            // A new accepted shot starts a fresh hold, but repeated shot
            // notifications must not make an active transfer jump backwards.
            // The transfer guard keeps an already-active capture from jumping
            // backwards while a repeated shot notification is being handled.
            if !rawHolding && rawTransfer == nil {
                rawProgress = 0
            }
            rawHolding = true
            rawStatus = "Waiting for raw capture"
            requestRawQuery(immediate: true)
        }
    }

    private func metricUnit(_ value: UInt8) -> String {
        ["none", "mph", "us", "ratio", "rpm"][safe: Int(value)] ?? "unknown"
    }

    private func recordSpeedPreviewReceipt(_ preview: StatusSpeedPreview,
                                           generation: UInt32) {
        guard let receivedAtUS = preview.receivedAtUS,
              !speedPreviewReceipts.contains(where: {
                  $0.sequence == preview.sequence &&
                  $0.connectionGeneration == generation
              }) else { return }
        speedPreviewReceipts.append(DiagnosticSpeedPreviewReceipt(
            sequence: preview.sequence, captureUptimeUS: preview.captureUptimeUS,
            connectionGeneration: generation, presentFlags: preview.presentFlags,
            previewReceivedAtUS: receivedAtUS))
        if speedPreviewReceipts.count > DiagnosticsSnapshot.maxRecentSpeedPreviewReceipts {
            speedPreviewReceipts.removeFirst(
                speedPreviewReceipts.count - DiagnosticsSnapshot.maxRecentSpeedPreviewReceipts)
        }
    }

    private func finalizeSpeedPreviewReceipt(sequence: UInt32, generation: UInt32,
                                             at timestampUS: UInt64) {
        guard let index = speedPreviewReceipts.lastIndex(where: {
            $0.sequence == sequence && $0.connectionGeneration == generation &&
            $0.finalReceivedAtUS == nil
        }) else { return }
        speedPreviewReceipts[index] = speedPreviewReceipts[index].finalized(at: timestampUS)
    }

    private func metricSource(_ value: UInt8) -> String {
        ["none", "ops243_sz", "ops243_iq", "xmc_trigger", "sz_derived"][safe: Int(value)] ?? "unknown"
    }
    private func metricKind(_ value: UInt8) -> String {
        ["measured", "derived_measurement", "estimated", "unavailable"][safe: Int(value)] ?? "unknown"
    }
    private func metricValidity(_ value: UInt8) -> MetricValidity {
        switch value { case 0: return .valid; case 1: return .invalid; default: return .absent }
    }
    private func metricReason(_ value: UInt8, metricID: UInt16) -> String {
        let metricReasons = ["none", "ball_selected", "club_selected", "clipped_input",
                              "invalid_capture", "insufficient_data", "no_club", "no_ball",
                              "impact_transition", "impact_no_ball", "impact_no_club",
                              "impact_delta", "trigger_fallback", "trigger_unavailable",
                              "smash_derived"]
        let spinReasons = ["none", "null_input", "capture_invalid", "sample_metadata",
                           "sample_count", "nonfinite_ball_speed", "nonpositive_ball_speed",
                           "nonfinite_timestamp", "negative_timestamp", "nonfinite_prior",
                           "nonpositive_prior", "wrong_doppler_direction", "filter_range",
                           "filter_failed", "signal_too_short", "modulation_too_low",
                           "envelope_variation", "no_seam_bins", "upper_rail", "lower_rail",
                           "too_few_cycles", "snr_too_low", "scratch_capacity"]
        let names = metricID == 5 ? spinReasons : metricReasons
        return names[safe: Int(value)] ?? "unknown_reason_\(value)"
    }

    private func hexPreview(_ data: Data, maxBytes: Int = 24) -> String {
        data.prefix(maxBytes).map { String(format: "%02x", $0) }.joined()
    }

    private func discoverAndSubscribe(_ peripheral: CBPeripheral) {
        guard acceptsLiveCallback(peripheral, phases: [.subscribing]) else { return }
        guard discoveryHealth.hasAllCharacteristics else {
            status = "Discovery incomplete · six characteristics required"
            return
        }
        guard let deadline = handshakePolicy.deadlineUS,
              notificationWatchdog.begin(generation: sessionGate.generation,
                                         nowUS: monotonicNowUS(), deadlineUS: deadline) else { return }
        // DeviceInfo is the only unprotected snapshot. Read it first; the
        // remaining protected snapshots are recovered after notifications
        // establish the encrypted ATT path below.
        if let uuid = uuids[0], let characteristic = characteristics[uuid] {
            peripheral.readValue(for: characteristic)
        }
        for index in BLEDiscoveryHealth.requiredNotificationChannels {
            guard let uuid = uuids[index], let characteristic = characteristics[uuid] else { continue }
            recordSubscriptionEvent(
                event: "subscribe_request", channel: index,
                reason: "initial_discovery")
            peripheral.setNotifyValue(true, for: characteristic)
        }
        status = "Connected; confirming notifications"
        controllerState = FirmwareStatusReducer.subscriptionCompletedState(controllerState)
        scheduleNotificationWatchdog(peripheral)
    }

    private func scheduleNotificationWatchdog(_ peripheral: CBPeripheral) {
        notificationWatchdogWorkItem?.cancel()
        let generation = sessionGate.generation
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  self.acceptsLiveCallback(peripheral, phases: [.subscribing]),
                  self.sessionGate.generation == generation,
                  self.handshakePolicy.generation == generation,
                  self.handshakePolicy.phase == .subscribing else { return }
            let required = BLEDiscoveryHealth.requiredNotificationChannels
            let blocked = self.notificationRecoveryGate.watchdogBlockedChannels
            let notifying = Set(required.filter { channel in
                guard let uuid = self.uuids[channel], let characteristic = self.characteristics[uuid] else { return false }
                return self.acceptsLiveCallback(peripheral, phases: [.subscribing], characteristic: characteristic) && characteristic.isNotifying
            })
            let actions = self.notificationWatchdog.evaluate(generation: generation, nowUS: self.monotonicNowUS(),
                subscribed: self.discoveryHealth.subscribed, notifying: notifying, blocked: blocked)
            for channel in actions.confirmed {
                self.recordSubscriptionEvent(event: "subscribe_reconciled", channel: channel,
                    retryOrdinal: self.notificationWatchdog.retryOrdinal(for: channel), reason: "current_is_notifying", isNotifying: true)
                self.confirmRequiredNotification(channel, peripheral: peripheral)
                guard self.sessionGate.phase == .subscribing else { return }
            }
            for channel in actions.retry {
                guard let uuid = self.uuids[channel], let characteristic = self.characteristics[uuid],
                      self.acceptsLiveCallback(peripheral, phases: [.subscribing], characteristic: characteristic),
                      !characteristic.isNotifying else { continue }
                self.recordSubscriptionEvent(event: "subscribe_request", channel: channel,
                    retryOrdinal: self.notificationWatchdog.retryOrdinal(for: channel), reason: "silent_callback_retry")
                peripheral.setNotifyValue(true, for: characteristic)
            }
            self.snapshotGATTCharacteristics()
            self.completeRequiredNotificationsIfReady(peripheral)
            if self.sessionGate.phase == .subscribing { self.scheduleNotificationWatchdog(peripheral) }
        }
        notificationWatchdogWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// A real callback and a current-state reconciliation both release the
    /// next protected-recovery channel through the same bounded path.
    private func confirmRequiredNotification(_ channel: UInt8, peripheral: CBPeripheral) {
        discoveryHealth.setSubscribed(channel, enabled: true)
        if case .retryChannel(let nextChannel) = BLERequiredNotificationCallbackPolicy.afterConfirmation(&notificationRecoveryGate) {
            retryRecoveredChannel(nextChannel, peripheral)
        }
    }

    private func completeRequiredNotificationsIfReady(_ peripheral: CBPeripheral) {
        guard acceptsLiveCallback(peripheral, phases: [.subscribing]), handshakePolicy.phase == .subscribing,
              notificationWatchdog.claimActivation(generation: sessionGate.generation,
                                                   nowUS: monotonicNowUS(), health: discoveryHealth) else { return }
        guard advanceHandshake(to: .ready), sessionGate.advance(peripheralID: peripheral.identifier, to: .active) else { return }
        notificationWatchdogWorkItem?.cancel(); notificationWatchdogWorkItem = nil
        connected = true
        onControllerState?(controllerState)
        status = "Connected; confirming firmware status"
        protectedStatusSyncGate.markDiscoveryReady()
        requestProtectedStatusSync(peripheral)
        requestDeviceInfoReadIfNeeded()
        automaticConfigRefreshGate.markDiscoveryReady()
        refreshConfigAutomatically()
    }

    private func requestProtectedStatusSync(_ peripheral: CBPeripheral) {
        guard sessionGate.phase == .active,
              protectedStatusSyncGate.requestStatusSync(),
              let uuid = uuids[1],
              let characteristic = characteristics[uuid] else { return }
        // DeviceInfo is unprotected but can arrive late on real hardware;
        // reread it once alongside the guarded status recovery.
        if let deviceInfoUUID = uuids[0],
           let deviceInfo = characteristics[deviceInfoUUID] {
            peripheral.readValue(for: deviceInfo)
        }
        status = "Connected; confirming firmware status"
        peripheral.readValue(for: characteristic)
    }

    private func protectedStatusErrorIsTransient(_ error: Error?) -> Bool {
        guard let error else { return true }
        let nsError = error as NSError
        /* ATT 17 is the observed startup/resource response failure.  ATT 14
           is the bounded invalid/temporary response path from older NimBLE
           builds.  Authentication failures remain terminal and continue to
           require the explicit Device retry/reconnect flow. */
        return nsError.domain == "CBATTErrorDomain" &&
            (nsError.code == 14 || nsError.code == 17)
    }

    private func scheduleProtectedStatusRetry(_ peripheral: CBPeripheral,
                                              reason: String) {
        guard sessionGate.phase == .active,
              let deadline = handshakePolicy.deadlineUS,
              monotonicNowUS() < deadline else { return }
        protectedStatusRetryWorkItem?.cancel()
        let generation = sessionGate.generation
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  self.sessionGate.generation == generation,
                  self.sessionGate.phase == .active,
                  self.handshakePolicy.generation == generation,
                  self.monotonicNowUS() < (self.handshakePolicy.deadlineUS ?? 0) else { return }
            self.recordSubscriptionEvent(event: "protected_status_retry", channel: 1,
                retryOrdinal: UInt8(self.protectedStatusSyncGate.automaticRetryCount),
                reason: reason)
            self.status = "Connected; confirming firmware status"
            self.requestProtectedStatusSync(peripheral)
        }
        protectedStatusRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func observeProtectedStatusTransientFailure(_ peripheral: CBPeripheral,
                                                         reason: String) {
        switch protectedStatusSyncGate.observeTransientFailure() {
        case .retry:
            scheduleProtectedStatusRetry(peripheral, reason: reason)
        case .unavailable:
            status = "Protected sync unavailable · retry from Device"
        case .ignored:
            break
        }
    }

    private func clearProtectedStatusSyncBanner() {
        guard controllerState != .failed,
              status == "Protected sync unavailable · retry from Device" ||
                  status == "Connected; confirming firmware status" else { return }
        status = connected ? "Connected" : status
    }

    private func requestDeviceInfoReadIfNeeded() {
        guard xmcFirmwareReadGate.readPending,
              sessionGate.phase == .active,
              let peripheral,
              let uuid = uuids[0],
              let characteristic = characteristics[uuid] else { return }
        peripheral.readValue(for: characteristic)
    }

    func refreshConfig() {
        guard mockMode || (sessionGate.phase == .active && protectedAccessAvailable) else {
            configurationError = "Protected access is not ready for configuration readback"
            return
        }
        guard configReadbackRequestSequence == nil else {
            configurationError = "Config readback is already in progress"
            return
        }
        issueConfigRefresh()
    }

    private func refreshConfigAutomatically() {
        guard sessionGate.phase == .active else { return }
        issueConfigRefresh(automatic: true)
    }

    private func issueConfigRefresh(automatic: Bool = false) {
        if automatic && !automaticConfigRefreshGate.beginRequestIfEligible() { return }
        guard configReadbackRequestSequence == nil else {
            if automatic { automaticConfigRefreshGate.markRequestFailed() }
            return
        }
        guard let sequence = sequence.reserve(.configGet) else {
            if automatic { automaticConfigRefreshGate.markRequestFailed() }
            configurationError = "Config readback could not be queued; another operation is pending."
            return
        }
        configReadbackRequestSequence = sequence
        let message = BLEMessage(type: 3, sequence: sequence, fields: [])
        do {
            try write(message, channel: 2)
            if configReadbackRequestSequence == sequence {
                scheduleConfigReadbackTimeout(sequence: sequence, automatic: automatic)
            }
        } catch {
            _ = self.sequence.resolve(sequence: sequence)
            configReadbackRequestSequence = nil
            configReadbackTimeoutWorkItem?.cancel()
            configReadbackTimeoutWorkItem = nil
            if automatic { automaticConfigRefreshGate.markRequestFailed() }
            configurationError = "Config read failed"
        }
    }

    private func scheduleConfigReadbackTimeout(sequence: UInt32, automatic: Bool) {
        configReadbackTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.configReadbackRequestSequence == sequence else { return }
            // Retire only this request. A late ACK becomes uncorrelated and
            // cannot mutate a later ConfigGet or ConfigSet operation.
            _ = self.sequence.resolve(sequence: sequence)
            self.configReadbackRequestSequence = nil
            self.writePurposes.removeValue(forKey: sequence)
            if automatic { self.automaticConfigRefreshGate.markRequestFailed() }
            self.configurationError = "Config read timed out; retry settings"
            self.configReadbackTimeoutWorkItem = nil
        }
        configReadbackTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func applyConfigReadback(
        _ message: BLEMessage, baseRevision: UInt32? = nil
    ) -> DiagnosticConfigApplicationOutcome {
        guard let threshold = message.field(tag: 4), threshold.value.count == 2,
              let magnitude = message.field(tag: 5), magnitude.value.count == 2,
              let power = message.field(tag: 6)?.value.first,
              let applied = message.field(tag: 2), applied.value.count == 4,
              let pending = message.field(tag: 3), pending.value.count == 4 else {
            if baseRevision != nil { config.discardPending() }
            configurationError = "Incomplete config readback"
            return .rejectedIncompleteReadback
        }
        do {
            let readbackValues = ConfigEditor.Values(
                thresholdTenthsMPH: BLECodec.readLE16(threshold.value, 0),
                magnitude: BLECodec.readLE16(magnitude.value, 0),
                powerReduction: power)
            if let baseRevision {
                try config.applyConfirmedReadback(
                    status: message.field(tag: 1)?.value.first ?? 1,
                    baseRevision: baseRevision,
                    appliedRevision: BLECodec.readLE32(applied.value, 0),
                    pendingRevision: BLECodec.readLE32(pending.value, 0),
                    values: readbackValues)
            } else {
                try config.applyReadback(
                    status: message.field(tag: 1)?.value.first ?? 1,
                    appliedRevision: BLECodec.readLE32(applied.value, 0),
                    pendingRevision: BLECodec.readLE32(pending.value, 0),
                    values: readbackValues)
            }
            configurationError = nil
            return .accepted
        } catch let error as ConfigEditor.Error {
            if baseRevision != nil { config.discardPending() }
            configurationError = "Config readback rejected: stale or invalid firmware revision"
            switch error {
            case .staleRevision: return .rejectedStaleReadback
            case .invalidValues, .noPending: return .rejectedInvalidReadback
            }
        } catch {
            if baseRevision != nil { config.discardPending() }
            configurationError = "Config readback rejected: invalid firmware values"
            return .rejectedInvalidReadback
        }
    }

    private func configAckValues(_ message: BLEMessage) -> DiagnosticConfigurationValues? {
        guard let threshold = message.field(tag: 4), threshold.value.count == 2,
              let magnitude = message.field(tag: 5), magnitude.value.count == 2,
              let power = message.field(tag: 6)?.value.first else { return nil }
        return DiagnosticConfigurationValues(
            thresholdTenthsMPH: BLECodec.readLE16(threshold.value, 0),
            magnitude: BLECodec.readLE16(magnitude.value, 0),
            powerReduction: power)
    }

    private func characteristicChannel(_ characteristic: CBCharacteristic) -> UInt8? {
        uuids.first(where: { $0.value == characteristic.uuid })?.key
    }

    private func snapshotGATTCharacteristics() {
        diagnosticGATTCharacteristics = characteristics.values.compactMap { characteristic in
            guard let channel = characteristicChannel(characteristic) else { return nil }
            return DiagnosticGATTCharacteristicRecord(
                channel: channel, propertyBits: characteristic.properties.rawValue,
                isNotifying: characteristic.isNotifying)
        }.sorted { $0.channel < $1.channel }
    }

    private func recordBLEError(_ error: Error, operation: String,
                                characteristic: CBCharacteristic) {
        let nsError = error as NSError
        diagnosticBLEErrors.append(DiagnosticBLEErrorRecord(
            timestampUS: UInt64(Date().timeIntervalSince1970 * 1_000_000),
            operation: operation, channel: characteristicChannel(characteristic),
            domain: nsError.domain, code: nsError.code))
        if diagnosticBLEErrors.count > DiagnosticsSnapshot.maxRecentBLEErrors {
            diagnosticBLEErrors.removeFirst(
                diagnosticBLEErrors.count - DiagnosticsSnapshot.maxRecentBLEErrors)
        }
    }

    private func recordSubscriptionEvent(
        event: String, channel: UInt8?, retryOrdinal: UInt8 = 0,
        reason: String? = nil, isNotifying: Bool? = nil, error: Error? = nil) {
        let nsError = error as NSError?
        diagnosticBLESubscriptionEvents.append(DiagnosticBLESubscriptionEventRecord(
            timestampUS: UInt64(Date().timeIntervalSince1970 * 1_000_000),
            event: event, channel: channel, retryOrdinal: retryOrdinal,
            reason: reason, isNotifying: isNotifying,
            errorDomain: nsError?.domain, errorCode: nsError?.code))
        if diagnosticBLESubscriptionEvents.count > DiagnosticsSnapshot.maxRecentSubscriptionEvents {
            diagnosticBLESubscriptionEvents.removeFirst(
                diagnosticBLESubscriptionEvents.count - DiagnosticsSnapshot.maxRecentSubscriptionEvents)
        }
    }

    private func requestNotificationRecoveryRead(_ peripheral: CBPeripheral) {
        guard notificationRecoveryGate.awaitingProtectedRead,
              sessionGate.phase == .subscribing,
              let uuid = uuids[1], let characteristic = characteristics[uuid] else { return }
        // A channel 1 value callback may be a notification rather than this
        // read response; the one-shot gate intentionally treats either as
        // evidence that protected ATT access is available for this session.
        recordSubscriptionEvent(
            event: "recovery_read_request", channel: 1, retryOrdinal: 1,
            reason: "channel\(notificationRecoveryGate.awaitingProtectedChannel ?? 1)_insufficient_encryption")
        peripheral.readValue(for: characteristic)
    }

    private func retryRecoveredChannel(_ channel: UInt8, _ peripheral: CBPeripheral) {
        guard sessionGate.phase == .subscribing,
              let uuid = uuids[channel], let characteristic = characteristics[uuid],
              let deadline = handshakePolicy.deadlineUS, monotonicNowUS() < deadline else { return }
        guard let ordinal = notificationWatchdog.reserveRetry(channel: channel, generation: sessionGate.generation) else {
            failLiveHandshake(.requiredNotificationFailed, generation: sessionGate.generation)
            return
        }
        discoveryHealth.setSubscribed(channel, enabled: false)
        recordSubscriptionEvent(
            event: "subscribe_request", channel: channel, retryOrdinal: ordinal,
            reason: "protected_recovery_succeeded")
        peripheral.setNotifyValue(true, for: characteristic)
    }

    private func scanRadioState(for state: CBManagerState) -> BLEScanRadioState {
        switch state {
        case .unknown: return .unknown
        case .resetting: return .resetting
        case .poweredOn: return .poweredOn
        case .poweredOff: return .poweredOff
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        @unknown default: return .unknown
        }
    }

    private func scanStatus(for state: BLEScanRadioState) -> String {
        switch state {
        case .unknown: return "Waiting for Bluetooth…"
        case .resetting: return "Bluetooth is resetting…"
        case .poweredOff: return "Bluetooth is turned off"
        case .unauthorized: return "Bluetooth permission denied"
        case .unsupported: return "Bluetooth unavailable on this device"
        case .poweredOn: return "Bluetooth ready · live transport"
        }
    }

    private func beginHandshake(generation: UInt32) {
        handshakeDeadlineWorkItem?.cancel()
        handshakeDeadlineWorkItem = nil
        notificationWatchdogWorkItem?.cancel(); notificationWatchdogWorkItem = nil; notificationWatchdog.cancel()
        protectedStatusRetryWorkItem?.cancel(); protectedStatusRetryWorkItem = nil
        handshakeRetryAvailable = false
        guard handshakePolicy.begin(generation: generation, nowUS: monotonicNowUS()) else {
            return
        }
        scheduleHandshakeDeadline()
    }

    @discardableResult
    private func advanceHandshake(to phase: BLEConnectionHandshakePolicy.Phase) -> Bool {
        let advanced = handshakePolicy.advance(
            generation: sessionGate.generation, to: phase, nowUS: monotonicNowUS())
        if advanced { scheduleHandshakeDeadline() }
        return advanced
    }

    private func scheduleHandshakeDeadline() {
        handshakeDeadlineWorkItem?.cancel()
        handshakeDeadlineWorkItem = nil
        guard let deadlineUS = handshakePolicy.deadlineUS,
              handshakePolicy.generation == sessionGate.generation else { return }
        let generation = handshakePolicy.generation
        let nowUS = monotonicNowUS()
        let remainingUS = deadlineUS > nowUS ? deadlineUS - nowUS : 0
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.sessionGate.generation == generation,
                  self.handshakePolicy.generation == generation else { return }
            let failurePhase = self.handshakePolicy.phase.rawValue
            let failureDeadline = self.handshakePolicy.deadlineUS
            if self.handshakePolicy.expire(nowUS: self.monotonicNowUS(),
                                           generation: generation) != nil {
                self.failLiveHandshake(.deadlineExpired, generation: generation,
                                       policyAlreadyFailed: true, failurePhase: failurePhase,
                                       failureDeadline: failureDeadline)
            }
        }
        handshakeDeadlineWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .microseconds(Int(min(remainingUS, UInt64(Int.max)))),
            execute: work)
    }

    private func failLiveHandshake(
        _ reason: BLEConnectionHandshakePolicy.Failure,
        generation: UInt32,
        policyAlreadyFailed: Bool = false,
        error: Error? = nil,
        failurePhase: String? = nil,
        failureDeadline: UInt64? = nil
    ) {
        guard !mockMode, sessionGate.generation == generation else { return }
        let phase = failurePhase ?? handshakePolicy.phase.rawValue
        let deadline = failureDeadline ?? handshakePolicy.deadlineUS
        if !policyAlreadyFailed && !handshakePolicy.fail(generation: generation, reason: reason) {
            return
        }
        captureHandshakeFailure(generation: generation, phase: phase, deadline: deadline, reason: reason.rawValue)
        handshakeDeadlineWorkItem?.cancel()
        handshakeDeadlineWorkItem = nil
        explicitDisconnect = true
        if let peripheral {
            cancellationPolicy.begin(
                peripheralID: peripheral.identifier,
                awaitingTerminalCallback: peripheral.state != .disconnected)
            peripheral.delegate = nil
            central.cancelPeripheralConnection(peripheral)
        }
        clearTransportState()
        handshakeRetryAvailable = true
        controllerState = .disconnected
        explicitDisconnect = false
        let diagnostic = error.map { error in
            let nsError = error as NSError
            return "handshake:\(reason.rawValue):\(nsError.domain)#\(nsError.code)"
        } ?? "handshake:\(reason.rawValue)"
        lastProtocolError = diagnostic
        status = "Connection handshake failed · \(reason.displayName) · Retry"
    }

    private func captureHandshakeFailure(generation: UInt32, phase: String, deadline: UInt64?, reason: String) {
        snapshotGATTCharacteristics()
        lastHandshakeFailure = DiagnosticHandshakeFailure(
            connectionID: diagnosticConfiguration.currentConnectionID,
            peripheralID: peripheral?.identifier.uuidString, generation: generation,
            phase: phase, deadlineUS: deadline, reason: reason,
            discovered: Array(discoveryHealth.discovered), subscribed: Array(discoveryHealth.subscribed),
            deviceInfo: diagnosticConfiguration.deviceInfo, gattCharacteristics: diagnosticGATTCharacteristics)
    }

    private func failActiveRequiredNotification(_ peripheral: CBPeripheral, channel: UInt8) {
        guard acceptsLiveCallback(peripheral, phases: [.active]) else { return }
        captureHandshakeFailure(generation: sessionGate.generation, phase: "active", deadline: nil, reason: "requiredNotificationLost")
        explicitDisconnect = true
        let awaitingTerminal = peripheral.state != .disconnected
        cancellationPolicy.begin(peripheralID: peripheral.identifier, awaitingTerminalCallback: awaitingTerminal)
        peripheral.delegate = nil
        central.cancelPeripheralConnection(peripheral)
        clearTransportState(preserveRawModeUnknown: awaitingTerminal)
        if !awaitingTerminal && rawError?.contains("device mode unconfirmed") == true { rawError = "connection_ended" }
        rawModeAwaitingTerminalPeripheralID = rawModeUnconfirmed ? peripheral.identifier : nil
        handshakeRetryAvailable = true; controllerState = .disconnected; explicitDisconnect = false
        lastProtocolError = "notification:required_channel_\(channel)_lost"
        status = "Required notification lost · channel \(channel) · Retry"
    }

    func retryHandshake() {
        guard !mockMode, handshakeRetryAvailable,
              let peripheral, central.state == .poweredOn else {
            if central.state != .poweredOn { status = scanStatus(for: scanRadioState(for: central.state)) }
            return
        }
        let retryPeripheral = peripheral
        switch cancellationPolicy.requestRetry(peripheralID: retryPeripheral.identifier) {
        case .waitingForTerminalCallback:
            status = "Waiting for failed connection to close"
            return
        case .ignored:
            // A failure without a cancellable connection has no old callback
            // to consume. The retry remains an explicit new attempt.
            break
        case .startNow:
            break
        }
        startRetryHandshake(retryPeripheral)
    }

    private func startRetryHandshake(_ retryPeripheral: CBPeripheral) {
        cancellationPolicy.clear()
        explicitDisconnect = false
        clearTransportState()
        self.peripheral = retryPeripheral
        retryPeripheral.delegate = self
        let generation = sessionGate.begin(peripheralID: retryPeripheral.identifier)
        beginHandshake(generation: generation)
        beginDiagnosticConnection()
        handshakeRetryAvailable = false
        controllerState = .connecting
        status = "Connecting"
        central.connect(retryPeripheral)
    }

    /// Consumes a callback belonging to the cancelled failed generation before
    /// the normal session gate can observe the retried generation. Returning
    /// true prevents the old callback from tearing down a new session.
    private func consumeCancelledHandshakeCallback(
        _ callbackPeripheral: CBPeripheral) -> Bool {
        let result = cancellationPolicy.consumeTerminalCallback(peripheralID: callbackPeripheral.identifier)
        if RawCaptureLifecycle.terminalCallbackConfirmsDisconnect(expected: rawModeAwaitingTerminalPeripheralID,
            actual: callbackPeripheral.identifier, consumed: result != .ignored) {
            rawModeAwaitingTerminalPeripheralID = nil; rawModeUnconfirmed = false
            if rawError?.contains("device mode unconfirmed") == true { rawError = "connection_ended" }
        }
        switch result {
        case .ignored:
            return false
        case .noRetry:
            callbackPeripheral.delegate = nil
            return true
        case .startRetry:
            startRetryHandshake(callbackPeripheral)
            return true
        }
    }

    private func clearTransportState(preserveRawModeUnknown: Bool = false) {
        discoveryTimer?.cancel(); discoveryTimer = nil
        discoveryPolicy.cancel(); sensorCandidates.removeAll(); sensorPickerPresented = false
        sensorPickerMessage = nil
        discoveredPeripherals.removeAll(keepingCapacity: true)
        if RawCaptureLifecycle.shouldReportConnectionEnd(enabled: rawEnabled, desired: rawDesired,
            pending: rawPending != nil, transfer: rawTransfer != nil, holding: rawHolding,
            unconfirmed: rawModeUnconfirmed, waitingForSubscription: rawEnableAfterSubscription) {
            stopRawLocally(reason: "connection_ended", persistIncomplete: true)
        }
        rawModeUnconfirmed = RawCaptureLifecycle.modeUnconfirmedAfterTeardown(
            wasUnconfirmed: rawModeUnconfirmed, awaitingTerminalDisconnect: preserveRawModeUnknown)
        if !preserveRawModeUnknown { rawModeAwaitingTerminalPeripheralID = nil }
        rawCapability = false; rawConnectionID = UUID().uuidString; rawCurrentShots.removeAll()
        handshakeDeadlineWorkItem?.cancel()
        handshakeDeadlineWorkItem = nil
        notificationWatchdogWorkItem?.cancel(); notificationWatchdogWorkItem = nil; notificationWatchdog.cancel()
        handshakeRetryAvailable = false
        handshakePolicy.teardown()
        applyCommandReplyAction(
            commandReplySubscriptionPolicy.cancel(reason: .connectionEnded))
        commandReplySubscriptionTimeoutWorkItem?.cancel()
        commandReplySubscriptionTimeoutWorkItem = nil
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        retryDelay = nil
        peripheral?.delegate = nil
        discoveredService = nil
        sessionGate.teardown()
        speedPreview = nil
        speedPreviewReducer.reset()
        characteristics.removeAll()
        diagnosticGATTCharacteristics.removeAll()
        reassemblers.removeAll()
        discoveryHealth.reset()
        writeScheduler.cancelAll()
        writePurposes.removeAll()
        sequence.retireAll()
        pendingNameSave = nil
        nameSaveTimeoutWorkItem?.cancel(); nameSaveTimeoutWorkItem = nil
        pendingNameDraft = nil
        pendingNameSubscriptionGeneration = nil
        configReadbackRequestSequence = nil
        configReadbackTimeoutWorkItem?.cancel()
        configReadbackTimeoutWorkItem = nil
        diagnosticConfiguration.resetCurrentConnection()
        xmcFirmwareReadGate.reset()
        config.discardPending()
        automaticConfigRefreshGate.reset()
        protectedStatusSyncGate.reset()
        notificationRecoveryGate.reset()
        bonded = false
        maintenanceEntered = false
        maintenanceReady = false
        maintenanceStaged = false
        configurationError = nil
        lastProtocolError = nil
        otaStatus = OTAStatus()
        connected = false
        rssi = nil
        reconnectPending = false
        firmwareVersion = nil
        processorProvenance = nil
        xmcFirmwareVersion = nil
        protocolVersion = nil
        deviceModel = nil
        advertisedDeviceIdentifier = nil
        deviceName = nil
        hasCustomDeviceName = nil
        namingSupported = false
        nameSaveStatus = nil
        nameEditorRequested = false
    }

    private func beginDiagnosticConnection() {
        diagnosticConfiguration.beginConnection(UUID().uuidString)
    }

    private func scheduleReconnect() {
        guard !mockMode, !explicitDisconnect, peripheral != nil else { return }
        reconnectWorkItem?.cancel()
        let delay = reconnectPolicy.nextDelay()
        retryDelay = delay
        reconnectPending = true
        status = "Disconnected; retrying in \(Int(delay))s"
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let peripheral = self.peripheral, !self.mockMode,
                  self.peripheral === peripheral,
                  self.central.state == .poweredOn else {
                self.reconnectPending = false
                self.retryDelay = nil
                return
            }
            self.reconnectPending = false
            self.retryDelay = nil
            self.status = "Reconnecting"
            self.controllerState = .connecting
            peripheral.delegate = self
            let generation = self.sessionGate.begin(peripheralID: peripheral.identifier)
            self.beginHandshake(generation: generation)
            self.beginDiagnosticConnection()
            self.central.connect(peripheral)
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func acceptsLiveCallback(
        _ callbackPeripheral: CBPeripheral,
        phases: Set<AlphaLiveSessionGate.Phase>,
        characteristic: CBCharacteristic? = nil
    ) -> Bool {
        guard !mockMode,
              let currentPeripheral = peripheral,
              currentPeripheral === callbackPeripheral,
              sessionGate.accepts(peripheralID: callbackPeripheral.identifier, phases: phases) else {
            return false
        }
        if let characteristic {
            guard let stored = characteristics[characteristic.uuid], stored === characteristic else {
                return false
            }
        }
        return true
    }

    private func protected(_ characteristic: CBCharacteristic) -> Bool {
        [1, 2, 3, 4, 5].contains { uuids[$0] == characteristic.uuid }
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension BLEViewModel: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !mockMode else { return }
        let radioState = scanRadioState(for: central.state)
        let scanEffect = scanPolicy.radioStateChanged(to: radioState)
        if scanEffect == .stop {
            stopDiscoveryScan()
        }
        guard central.state == .poweredOn else {
            cancellationPolicy.clear()
            reconnectWorkItem?.cancel(); reconnectWorkItem = nil; retryDelay = nil
            discoveryTimer?.cancel(); discoveryTimer = nil
            discoveryPolicy.cancel(); sensorCandidates.removeAll(); sensorPickerPresented = false
            clearTransportState()
            peripheral = nil
            controllerState = .disconnected
            scanPending = scanPolicy.isRequested && !scanPolicy.isActive
            status = scanStatus(for: radioState)
            return
        }
        if scanEffect == .start, !connected, controllerState != .connecting {
            reconnectWorkItem?.cancel(); reconnectWorkItem = nil
            retryDelay = nil; reconnectPending = false
            startDiscoveryScan()
            return
        }
        if scanPolicy.isActive, !connected, controllerState != .connecting {
            // Repeated poweredOn callbacks must leave an existing scan active;
            // CoreBluetooth may send more than one state notification.
            scanning = true
            scanPending = false
            status = "Scanning"
            controllerState = .scanning
            return
        }
        if scanPolicy.isActive, (connected || controllerState == .connecting) {
            scanPolicy.cancel()
            scanning = false
        }
        scanPending = scanPolicy.isRequested && !scanPolicy.isActive
        if !connected { status = "Bluetooth ready · live transport" }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard !mockMode, scanning, !connected else { return }
        let id = peripheral.identifier.uuidString
        let advertised = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name ?? "OPSLaunch sensor"
        let action = discoveryPolicy.discover(id: id, name: advertised,
                                              rssi: RSSI.intValue,
                                              now: discoveryNow())
        sensorCandidates = discoveryPolicy.candidates
        let admittedIDs = Set(discoveryPolicy.candidates.map(\.id))
        if admittedIDs.contains(id) {
            discoveredPeripherals[id] = peripheral
        }
        discoveredPeripherals = discoveredPeripherals.filter { admittedIDs.contains($0.key) }
        if discoveryPolicy.candidates.count == 1 && discoveryTimer == nil {
            scheduleDiscoverySettle(generation: discoveryPolicy.generation,
                                    firstSeenAt: discoveryPolicy.candidates[0].lastSeen)
        }
        applyDiscoveryAction(action)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard acceptsLiveCallback(peripheral, phases: [.connecting]) else { return }
        guard sessionGate.advance(peripheralID: peripheral.identifier, to: .discovering) else { return }
        guard advanceHandshake(to: .discovering) else { return }
        reconnectWorkItem?.cancel(); reconnectWorkItem = nil
        reconnectPolicy.reset(); retryDelay = nil; reconnectPending = false; explicitDisconnect = false
        connected = false
        bonded = false // Encryption/bonding is inferred only from protected access success.
        notificationRecoveryGate.reset()
        transport = .live
        status = "Connected · discovering six characteristics"; controllerState = .connecting
        peripheral.discoverServices([serviceUUID]); peripheral.readRSSI()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if consumeCancelledHandshakeCallback(peripheral) { return }
        guard acceptsLiveCallback(peripheral, phases: [.connecting]) else { return }
        if explicitDisconnect {
            clearTransportState()
            controllerState = .disconnected
            status = "Connection failed"
            explicitDisconnect = false
        } else {
            failLiveHandshake(.connectionFailed, generation: sessionGate.generation)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if consumeCancelledHandshakeCallback(peripheral) { return }
        guard acceptsLiveCallback(peripheral,
                                  phases: [.connecting, .discovering, .subscribing, .active]) else {
            return
        }
        if !explicitDisconnect && sessionGate.phase != .active {
            failLiveHandshake(.connectionFailed, generation: sessionGate.generation)
            return
        }
        let shouldReconnect = !explicitDisconnect
        clearTransportState()
        controllerState = .disconnected
        if shouldReconnect {
            scheduleReconnect()
        } else {
            status = "Disconnected"
            explicitDisconnect = false
        }
    }
}

extension BLEViewModel: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard acceptsLiveCallback(peripheral, phases: [.discovering]) else { return }
        guard error == nil else {
            failLiveHandshake(.discoveryFailed, generation: sessionGate.generation, error: error)
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            failLiveHandshake(.missingService, generation: sessionGate.generation)
            return
        }
        discoveredService = service
        guard sessionGate.advance(peripheralID: peripheral.identifier, to: .subscribing) else { return }
        guard advanceHandshake(to: .subscribing) else { return }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard acceptsLiveCallback(peripheral, phases: [.subscribing]),
              discoveredService === service,
              service.uuid == serviceUUID else { return }
        guard error == nil else {
            failLiveHandshake(.discoveryFailed, generation: sessionGate.generation, error: error)
            return
        }
        characteristics.removeAll()
        reassemblers.removeAll()
        discoveryHealth.reset()
        for characteristic in service.characteristics ?? [] {
            guard let channel = characteristicChannel(characteristic) else { continue }
            characteristics[characteristic.uuid] = characteristic
            reassemblers[characteristic.uuid] = BLEFragmentReassembler()
            discoveryHealth.markDiscovered(channel)
        }
        snapshotGATTCharacteristics()
        guard discoveryHealth.hasAllCharacteristics else {
            failLiveHandshake(.incompleteCharacteristics, generation: sessionGate.generation)
            return
        }
        discoverAndSubscribe(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard acceptsLiveCallback(peripheral, phases: [.subscribing, .active],
                                  characteristic: characteristic) else { return }
        let channel = characteristicChannel(characteristic)
        if let error {
            var recoveryReadFailed = false
            var recoveryChannel: UInt8?
            if channel == 1, notificationRecoveryGate.awaitingProtectedRead {
                recoveryChannel = notificationRecoveryGate.awaitingProtectedChannel ?? 1
                let recoveryAction = notificationRecoveryGate.observeProtectedReadResult(success: false)
                recordSubscriptionEvent(
                    event: "recovery_read_result", channel: recoveryChannel, retryOrdinal: 1,
                    reason: "failed", error: error)
                if recoveryAction == .recoveryFailed {
                    recoveryReadFailed = true
                }
            }
            if channel == 0 { xmcFirmwareReadGate.markReadError() }
            recordBLEError(error, operation: "value_update", characteristic: characteristic)
            lastProtocolError = BLEProtocolDiagnostic.valueUpdateFailure(channel: channel)
            if recoveryReadFailed {
                status = "Notification unavailable · channel \(recoveryChannel ?? 1) · protected recovery read failed"
            } else if channel == 1 {
                if !protectedStatusSyncGate.protectedAccessSucceeded,
                   protectedStatusErrorIsTransient(error) {
                    observeProtectedStatusTransientFailure(peripheral, reason: "att_\((error as NSError).code)")
                } else if !protectedStatusSyncGate.protectedAccessSucceeded {
                    status = "Protected sync unavailable · retry from Device"
                }
            } else {
                status = BLEProtocolDiagnostic.valueUpdateFailure(channel: channel)
            }
            return
        }
        if protected(characteristic) {
            bonded = true
            automaticConfigRefreshGate.markBondEstablished()
            refreshConfigAutomatically()
        }
        guard let data = characteristic.value else {
            var recoveryReadFailed = false
            var recoveryChannel: UInt8?
            if channel == 1, notificationRecoveryGate.awaitingProtectedRead {
                recoveryChannel = notificationRecoveryGate.awaitingProtectedChannel ?? 1
                recoveryReadFailed = notificationRecoveryGate.observeProtectedReadResult(success: false) == .recoveryFailed
                recordSubscriptionEvent(
                    event: "recovery_read_result", channel: recoveryChannel, retryOrdinal: 1,
                    reason: "failed_empty")
            }
            if channel == 0 { xmcFirmwareReadGate.markReadError() }
            lastProtocolError = BLEProtocolDiagnostic.valueUpdateFailure(channel: channel)
            let channelName = channel.map { String($0) } ?? "unknown"
            if channel == 1 && !protectedStatusSyncGate.protectedAccessSucceeded {
                observeProtectedStatusTransientFailure(peripheral, reason: "empty_value")
            }
            status = recoveryReadFailed
                ? "Notification unavailable · channel \(recoveryChannel ?? 1) · protected recovery read failed"
                : (channel == 1 && protectedStatusSyncGate.unavailable
                    ? "Protected sync unavailable · retry from Device"
                    : "BLE value unavailable · channel \(channelName)")
            return
        }
        if channel == 1, notificationRecoveryGate.awaitingProtectedRead {
            let recoveryChannel = notificationRecoveryGate.awaitingProtectedChannel ?? 1
            guard !data.isEmpty else {
                _ = notificationRecoveryGate.observeProtectedReadResult(success: false)
                recordSubscriptionEvent(
                    event: "recovery_read_result", channel: recoveryChannel, retryOrdinal: 1,
                    reason: "failed_empty")
                status = "Notification unavailable · protected recovery read failed"
                return
            }
            let recoveryAction = notificationRecoveryGate.observeProtectedReadResult(success: true)
            recordSubscriptionEvent(
                event: "recovery_read_result", channel: recoveryChannel, retryOrdinal: 1,
                reason: "succeeded")
            if case .retryChannel(let recoveryChannel) = recoveryAction {
                retryRecoveredChannel(recoveryChannel, peripheral)
            }
        }
        /* GATT long reads return the immutable complete value directly;
           notifications/indications carry the ATT-MTU-23 fragment header. */
        if data.count >= BLECodec.headerSize && data[data.startIndex] == 0x4f &&
            data[data.startIndex + 1] == 0x50 {
            handle(data, channel: characteristicChannel(characteristic))
            return
        }
        var reassembler = reassemblers[characteristic.uuid] ?? BLEFragmentReassembler()
        do {
            /* Fragment expiry is elapsed-time bookkeeping. Keep the
               human-readable Date timestamps in diagnostics, but never feed
               a wall clock into the reassembler because device clock changes
               can pin an abandoned transfer indefinitely. */
            let result = try reassembler.feed(data, nowUS: monotonicNowUS())
            if let transition = reassembler.lastExpiryTransition {
                diagnosticFragmentTransitions.append(
                    DiagnosticBLEFragmentTransitionRecord(
                        transition,
                        receiptTimestampUS: UInt64(Date().timeIntervalSince1970 * 1_000_000)))
                if diagnosticFragmentTransitions.count >
                    DiagnosticsSnapshot.maxRecentFragmentTransitions {
                    diagnosticFragmentTransitions.removeFirst(
                        diagnosticFragmentTransitions.count -
                            DiagnosticsSnapshot.maxRecentFragmentTransitions)
                }
                /* A valid START is recovery evidence. It must not leave the
                   previous expired-fragment error as the current banner. */
                if lastProtocolError?.hasPrefix("fragment:") == true {
                    lastProtocolError = nil
                }
                if status == "Invalid BLE fragment" {
                    status = "Connected"
                }
            }
            if case .complete(let message) = result {
                handle(message, channel: characteristicChannel(characteristic))
            }
            reassemblers[characteristic.uuid] = reassembler
        } catch {
            reassemblers[characteristic.uuid] = reassembler
            let channel = characteristicChannel(characteristic)
            let header = data.count >= BLEFragmentReassembler.headerSize
                ? data.prefix(BLEFragmentReassembler.headerSize) : Data()
            let flags = data.count >= 2 ? data[data.startIndex + 1] : nil
            let transferID: UInt16? = data.count >= 4
                ? UInt16(data[data.startIndex + 2]) |
                  UInt16(data[data.startIndex + 3]) << 8 : nil
            let totalLength: UInt16? = data.count >= 6
                ? UInt16(data[data.startIndex + 4]) |
                  UInt16(data[data.startIndex + 5]) << 8 : nil
            let offset: UInt16? = data.count >= 8
                ? UInt16(data[data.startIndex + 6]) |
                  UInt16(data[data.startIndex + 7]) << 8 : nil
            let hex = { (bytes: Data) in bytes.map { String(format: "%02x", $0) }.joined() }
            diagnosticFragmentDiagnostics.append(DiagnosticBLEFragmentRecord(
                timestampUS: UInt64(Date().timeIntervalSince1970 * 1_000_000),
                channel: channel, reason: String(describing: error), byteCount: data.count,
                flags: flags, transferID: transferID, totalLength: totalLength,
                offset: offset, headerHex: header.isEmpty ? nil : hex(header),
                previewHex: data.isEmpty ? nil : hex(Data(data.prefix(16)))))
            if diagnosticFragmentDiagnostics.count > DiagnosticsSnapshot.maxRecentFragmentDiagnostics {
                diagnosticFragmentDiagnostics.removeFirst(
                    diagnosticFragmentDiagnostics.count - DiagnosticsSnapshot.maxRecentFragmentDiagnostics)
            }
            lastProtocolError = "fragment: \(String(describing: error))"
            status = "Invalid BLE fragment"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard acceptsLiveCallback(peripheral, phases: [.active], characteristic: characteristic) else {
            return
        }
        guard let channel = characteristicChannel(characteristic) else { return }
        if error == nil {
            if protected(characteristic) {
                bonded = true
                automaticConfigRefreshGate.markBondEstablished()
                refreshConfigAutomatically()
            }
            switch writeScheduler.acknowledgeSuccess(channel: channel) {
            case .frame(let next):
                guard let nextCharacteristic = uuids[next.channel].flatMap({ characteristics[$0] }) else {
                    status = "Write channel disappeared"
                    writeScheduler.cancelAll()
                    cancelCommandReplyForRetiredSequences()
                    sequence.retireAll()
                    return
                }
                submit(next, to: nextCharacteristic, peripheral: peripheral)
            case .completed(let requestSequence, _):
                RawCaptureRequestBookkeeping.retire(requestSequence, purposes: &writePurposes)
                return
            case .ignored, .failed:
                return
            }
        } else {
            if let error {
                recordBLEError(error, operation: "write", characteristic: characteristic)
            }
            let result = writeScheduler.acknowledgeFailure(channel: channel)
            if case .failed(let failure) = result {
                let operation = sequence.resolve(sequence: failure.requestSequence)
                if case .rawCapture? = operation { stopRawLocally(reason: "write_failed", persistIncomplete: true) }
                if case .setDeviceName? = operation {
                    pendingNameSave = nil
                    nameSaveTimeoutWorkItem?.cancel(); nameSaveTimeoutWorkItem = nil
                    nameSaveStatus = "Name save failed; try again"
                }
                if case .configGet? = operation {
                    configReadbackRequestSequence = nil
                    configReadbackTimeoutWorkItem?.cancel()
                    configReadbackTimeoutWorkItem = nil
                    automaticConfigRefreshGate.markRequestFailed()
                }
                let cleanup = BLEWriteFailureCleanup.resolve(failure: failure,
                                                              operation: operation)
                if cleanup.discardPendingConfig {
                    config.discardPending()
                    diagnosticConfiguration.discardProposal()
                }
                if case .command(let command) = operation {
                    let commandGeneration = commandReplySubscriptionPolicy.connectionGeneration
                    let reason: AlphaCommandReplySubscriptionPolicy.Failure =
                        commandReplySubscriptionPolicy.isAwaitingAcknowledgement
                        ? .unknownOutcome : .sendFailed
                    if cancelPendingCommandReply(
                        command, reason: reason,
                        connectionGeneration: commandGeneration) {
                        if reason == .sendFailed {
                            commandReplyStatus = "\(commandReplyName(command)) failed · command write failed"
                        }
                    }
                }
                cancelCommandReplyForRetiredSequences()
                sequence.retireAll()
                writePurposes.removeAll()
                switch cleanup.destination {
                case .configuration:
                    configurationError = cleanup.message
                case .protocol:
                    lastProtocolError = cleanup.message
                }
                status = "Write failed · channel \(failure.channel) · seq \(failure.requestSequence)"
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard acceptsLiveCallback(peripheral, phases: [.subscribing, .active],
                                  characteristic: characteristic) else {
            return
        }
        guard let channel = characteristicChannel(characteristic) else { return }
        let nsError = error as NSError?
        let errorCode = nsError?.code
        if channel == AlphaCommandReplySubscriptionPolicy.replyChannel {
            let callbackReason: String?
            if error != nil {
                callbackReason = "subscribe_error"
            } else if characteristic.isNotifying {
                callbackReason = "notifying"
            } else {
                callbackReason = "not_notifying"
            }
            recordSubscriptionEvent(
                event: "subscribe_callback", channel: channel,
                retryOrdinal: 0, reason: callbackReason,
                isNotifying: characteristic.isNotifying, error: error)
            if let error {
                recordBLEError(error, operation: "subscribe", characteristic: characteristic)
            }
            snapshotGATTCharacteristics()
            discoveryHealth.setSubscribed(channel, enabled: error == nil && characteristic.isNotifying)
            if let pendingDraft = pendingNameDraft,
               pendingNameSubscriptionGeneration == sessionGate.generation {
                pendingNameDraft = nil
                pendingNameSubscriptionGeneration = nil
                if error == nil && characteristic.isNotifying {
                    saveDeviceName(pendingDraft)
                } else {
                    cancelPendingNameSave(status: "Command replies unavailable; try again")
                }
            }
            if rawEnableAfterSubscription {
                rawEnableAfterSubscription = false
                if error == nil && characteristic.isNotifying { prepareRawEnable() }
                else { stopRawLocally(reason: "command_subscription_failed", persistIncomplete: true) }
            }
            let action = commandReplySubscriptionPolicy.observeSubscription(
                nowUS: monotonicNowUS(), connectionGeneration: sessionGate.generation,
                isNotifying: characteristic.isNotifying, hasError: error != nil)
            switch action {
            case .send(let command):
                commandReplyStatus = "Sending \(commandReplyName(command))… waiting for device reply"
                sendCommand(command, connectionGeneration: sessionGate.generation)
            case .failed:
                applyCommandReplyAction(action)
            case .none, .requestSubscription:
                break
            }
            return
        }
        let isInsufficientEncryption = BLEDiscoveryHealth.requiredNotificationChannels.contains(channel) &&
            nsError?.domain == CBATTErrorDomain && errorCode == 15
        let retryOrdinal = notificationRecoveryGate.retryOrdinal(for: channel)
        let callbackReason: String?
        if isInsufficientEncryption {
            callbackReason = "insufficient_encryption"
        } else if error != nil {
            callbackReason = "subscribe_error"
        } else if characteristic.isNotifying {
            callbackReason = "notifying"
        } else {
            callbackReason = "not_notifying"
        }
        recordSubscriptionEvent(
            event: "subscribe_callback", channel: channel,
            retryOrdinal: retryOrdinal, reason: callbackReason,
            isNotifying: characteristic.isNotifying, error: error)
        if sessionGate.phase == .active && BLEDiscoveryHealth.requiredNotificationChannels.contains(channel) {
            if let error { recordBLEError(error, operation: "subscribe", characteristic: characteristic) }
            if BLERequiredNotificationCallbackPolicy.active(isNotifying: characteristic.isNotifying) == .lost {
                discoveryHealth.setSubscribed(channel, enabled: false)
                failActiveRequiredNotification(peripheral, channel: channel)
            }
            return
        }
        let recoveryAction: AlphaNotificationRecoveryGate.Action
        if error != nil || !characteristic.isNotifying {
            recoveryAction = notificationRecoveryGate.observeSubscribeCallback(
                channel: channel, errorCode: errorCode, errorDomain: nsError?.domain)
        } else {
            recoveryAction = .ignored
        }
        if let error {
            recordBLEError(error, operation: "subscribe", characteristic: characteristic)
        }
        snapshotGATTCharacteristics()
        guard error == nil, characteristic.isNotifying else {
            discoveryHealth.setSubscribed(channel, enabled: false)
            switch recoveryAction {
            case .requestProtectedRead:
                status = "Notification unavailable · channel \(channel) · requesting protected recovery"
                requestNotificationRecoveryRead(peripheral)
            case .unavailable:
                failLiveHandshake(.requiredNotificationFailed,
                                  generation: sessionGate.generation, error: error)
            case .recoveryFailed:
                failLiveHandshake(.requiredNotificationFailed,
                                  generation: sessionGate.generation, error: error)
            case .retryChannel(let retryChannel):
                status = "Retrying protected notification · channel \(retryChannel)"
                retryRecoveredChannel(retryChannel, peripheral)
            case .ignored where notificationRecoveryGate.isQueuedForProtectedRead(
                channel: channel, errorCode: errorCode, errorDomain: nsError?.domain):
                status = "Confirming protected access · channel \(channel) queued"
            default:
                failLiveHandshake(.requiredNotificationFailed,
                                  generation: sessionGate.generation, error: error)
            }
            return
        }
        confirmRequiredNotification(channel, peripheral: peripheral)
        completeRequiredNotificationsIfReady(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard acceptsLiveCallback(peripheral,
                                  phases: [.discovering, .subscribing, .active]),
              invalidatedServices.contains(where: { $0.uuid == serviceUUID }) else { return }
        _ = sessionGate.invalidate(peripheralID: peripheral.identifier)
        peripheral.delegate = nil
        clearTransportState()
        guard self.peripheral === peripheral, !mockMode else { return }
        peripheral.delegate = self
        let generation = sessionGate.begin(peripheralID: peripheral.identifier)
        beginHandshake(generation: generation)
        beginDiagnosticConnection()
        guard sessionGate.advance(peripheralID: peripheral.identifier, to: .discovering) else { return }
        guard advanceHandshake(to: .discovering) else { return }
        controllerState = .connecting
        status = "Service invalidated · rediscovering six characteristics"
        peripheral.discoverServices([serviceUUID])
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard acceptsLiveCallback(peripheral,
                                  phases: [.discovering, .subscribing, .active]) else { return }
        if error == nil { rssi = RSSI }
    }
}
