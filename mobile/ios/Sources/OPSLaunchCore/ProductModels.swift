// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// MARK: - Product metadata

public enum ClubCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case wood, hybrid, iron, wedge, putter, custom
    public var id: String { rawValue }
}

public struct ClubProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var displayName: String
    public var category: ClubCategory
    public var number: Int?
    public var loftDegrees: Double?
    public var isActive: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var archivedAt: Date?

    public init(id: UUID = UUID(), displayName: String, category: ClubCategory,
                number: Int? = nil, loftDegrees: Double? = nil,
                isActive: Bool = true, sortOrder: Int = 0,
                createdAt: Date = Date(), archivedAt: Date? = nil) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.number = number
        self.loftDegrees = loftDegrees
        self.isActive = isActive
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.archivedAt = archivedAt
    }
}

/// The stable catalog used by a new installation. UUIDs are intentionally
/// fixed so a saved shot can still resolve its club after an app reinstall or
/// a catalog migration.
public enum ClubCatalog {
    private static let presets: [(String, ClubCategory, Int?, Double?)] = [
        ("Driver", .wood, nil, 10.5), ("3-Wood", .wood, 3, 15),
        ("5-Wood", .wood, 5, 19), ("4-Iron", .iron, 4, 24),
        ("5-Iron", .iron, 5, 27), ("6-Iron", .iron, 6, 30),
        ("7-Iron", .iron, 7, 34), ("8-Iron", .iron, 8, 38),
        ("9-Iron", .iron, 9, 42), ("Pitching Wedge", .wedge, nil, 46),
        ("Gap Wedge", .wedge, nil, 50), ("Sand Wedge", .wedge, nil, 56),
        ("Lob Wedge", .wedge, nil, 60)
    ]

    public static var defaults: [ClubProfile] {
        presets.enumerated().map { index, item in
            ClubProfile(id: stableID(index), displayName: item.0,
                        category: item.1, number: item.2, loftDegrees: item.3,
                        sortOrder: index)
        }
    }

    /// Developer-only preset retained at its historical stable ID. It is not
    /// part of a new user's playable bag, but remains available for explicit
    /// engineering workflows and for non-destructive migration of saved data.
    public static var developerPresets: [ClubProfile] {
        [ClubProfile(id: stableID(13), displayName: "Putter", category: .putter,
                     sortOrder: defaults.count)]
    }

    public static var allPresets: [ClubProfile] {
        var result = defaults
        result.append(contentsOf: developerPresets)
        for number in 2...9 { result.append(ClubProfile(displayName: "\(number)-Wood", category: .wood, number: number, sortOrder: result.count)) }
        for number in 1...9 { result.append(ClubProfile(displayName: "\(number)-Hybrid", category: .hybrid, number: number, sortOrder: result.count)) }
        for number in 1...9 { result.append(ClubProfile(displayName: "\(number)-Iron", category: .iron, number: number, sortOrder: result.count)) }
        for name in ["Approach Wedge", "Exact Loft Wedge"] { result.append(ClubProfile(displayName: name, category: .wedge, sortOrder: result.count)) }
        for loft in stride(from: 42, through: 60, by: 1) { result.append(ClubProfile(displayName: "\(loft)° Wedge", category: .wedge, loftDegrees: Double(loft), sortOrder: result.count)) }
        result.append(ClubProfile(displayName: "Custom Club", category: .custom, sortOrder: result.count))
        return result
    }

    private static func stableID(_ index: Int) -> UUID {
        let suffix = String(format: "%012d", index + 1)
        return UUID(uuidString: "9A0B0001-2B8B-4A5B-8D3E-\(suffix)")!
    }
}

public enum ClubAssignmentSource: String, Codable, Equatable {
    case processingSnapshot
    case fallbackActiveSelection
    case corrected
    case ambiguousTimedOutSnapshot
}

/// Shot-owned processor provenance. A first compact-I/Q result can arrive
/// before DeviceInfo; preserve that fact without claiming the optional
/// support-qualified firmware identity. Later DeviceInfo must not rewrite an
/// accepted record.
public enum ShotProcessorProvenance {
    public static let compactDeviceIQUnverified = "ops243_iq_device-unverified"

    public static func freeze(advertised: String?,
                              metrics: [String: MetricValue]) -> String? {
        if let advertised, !advertised.isEmpty { return advertised }
        return metrics["metric_1"]?.source == "ops243_iq"
            ? compactDeviceIQUnverified : nil
    }
}

public enum ShotTransport: String, Codable, Equatable, Sendable {
    case live, simulated
}

/// Named replay checkpoints exposed to Developer Mode. These names describe
/// an event or evidence condition; they never fabricate a live measurement.
public enum SimulationScenario: String, Codable, CaseIterable, Identifiable {
    case disconnected, connecting, ready, processing
    case highConfidence, mixedConfidence, missingMetric, lowConfidenceSpin
    case confidenceUnavailable, deviceAttention, replayLatest
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting"
        case .ready: return "Ready"
        case .processing: return "Processing"
        case .highConfidence: return "High confidence result"
        case .mixedConfidence: return "Mixed confidence result"
        case .missingMetric: return "Missing metric"
        case .lowConfidenceSpin: return "Low confidence spin"
        case .confidenceUnavailable: return "Confidence unavailable"
        case .deviceAttention: return "Device attention"
        case .replayLatest: return "Replay latest result"
        }
    }
}

/// Measurements are immutable. Club corrections and future model output live
/// in the mutable fields on ShotRecord, so changing metadata cannot rewrite
/// what the radar accepted.
public struct ShotMeasurements: Codable, Equatable {
    public let metrics: [String: MetricValue]
    public init(metrics: [String: MetricValue]) { self.metrics = metrics }
}

public enum VerticalLaunchSource: String, Codable, Equatable, Sendable {
    case opsGroundReflection, opsRadialSpeedGeometry, externalReference, clubPrior
}

public struct VerticalLaunchEstimate: Codable, Equatable, Sendable {
    public let degrees: Double
    public let confidence: Double
    public let source: VerticalLaunchSource
    public let modelVersion: String
    public let geometryRevision: Int
    public let diagnostics: VerticalLaunchDiagnostics?
    public init(degrees: Double, confidence: Double, source: VerticalLaunchSource,
                modelVersion: String, geometryRevision: Int,
                diagnostics: VerticalLaunchDiagnostics? = nil) {
        self.degrees = degrees; self.confidence = confidence; self.source = source
        self.modelVersion = modelVersion; self.geometryRevision = geometryRevision
        self.diagnostics = diagnostics
    }
}

public struct TrajectoryAnalysis: Codable, Equatable {
    public let modelVersion: String
    public let calculatedAt: Date
    public let carryYards: Double
    public let rolloutYards: Double?
    public let totalYards: Double?
    public let apexYards: Double
    public let flightTimeSeconds: Double
    public let landingSpeedMPH: Double
    public let landingAngleDegrees: Double
    public let confidence: Double
    public let assumptions: [TrajectoryAssumption]
    public let points: [TrajectoryPoint]
    public let lateralYards: Double?
    public let surface: GroundSurfaceKind?
    public let environment: EnvironmentProfile?
    public let verticalLaunchEstimate: VerticalLaunchEstimate?
    public init(modelVersion: String, calculatedAt: Date = Date(), carryYards: Double,
                rolloutYards: Double? = nil, totalYards: Double? = nil,
                apexYards: Double, flightTimeSeconds: Double,
                landingSpeedMPH: Double, landingAngleDegrees: Double,
                confidence: Double, assumptions: [TrajectoryAssumption] = [], points: [TrajectoryPoint] = [],
                lateralYards: Double? = nil, surface: GroundSurfaceKind? = nil,
                environment: EnvironmentProfile? = nil, verticalLaunchEstimate: VerticalLaunchEstimate? = nil) {
        self.modelVersion = modelVersion; self.calculatedAt = calculatedAt
        self.carryYards = carryYards; self.rolloutYards = rolloutYards; self.totalYards = totalYards
        self.apexYards = apexYards; self.flightTimeSeconds = flightTimeSeconds
        self.landingSpeedMPH = landingSpeedMPH; self.landingAngleDegrees = landingAngleDegrees
        self.confidence = confidence; self.assumptions = assumptions; self.points = points
        self.lateralYards = lateralYards; self.surface = surface; self.environment = environment
        self.verticalLaunchEstimate = verticalLaunchEstimate
    }

    private enum CodingKeys: String, CodingKey { case modelVersion, calculatedAt, carryYards, rolloutYards, totalYards, apexYards, flightTimeSeconds, landingSpeedMPH, landingAngleDegrees, confidence, assumptions, points, lateralYards, surface, environment, verticalLaunchEstimate }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modelVersion = try c.decode(String.self, forKey: .modelVersion); calculatedAt = try c.decode(Date.self, forKey: .calculatedAt)
        carryYards = try c.decode(Double.self, forKey: .carryYards); rolloutYards = try c.decodeIfPresent(Double.self, forKey: .rolloutYards); totalYards = try c.decodeIfPresent(Double.self, forKey: .totalYards)
        apexYards = try c.decode(Double.self, forKey: .apexYards); flightTimeSeconds = try c.decode(Double.self, forKey: .flightTimeSeconds); landingSpeedMPH = try c.decode(Double.self, forKey: .landingSpeedMPH); landingAngleDegrees = try c.decode(Double.self, forKey: .landingAngleDegrees); confidence = try c.decode(Double.self, forKey: .confidence)
        assumptions = (try? c.decode([TrajectoryAssumption].self, forKey: .assumptions)) ?? []
        if let decoded = try? c.decode([TrajectoryPoint].self, forKey: .points) { points = decoded }
        else if let legacy = try? c.decode([[String: Double]].self, forKey: .points) {
            points = legacy.map { value in
                let position = Vector3D(x: value["x"] ?? 0, y: value["y"] ?? 0, z: value["z"] ?? 0)
                let velocity = Vector3D(x: 0, y: 0, z: 0)
                return TrajectoryPoint(timeSeconds: value["t"] ?? 0, positionMeters: position, velocityMetersPerSecond: velocity, spinRPM: value["spinRPM"] ?? 0, phase: .flight)
            }
        } else { points = [] }
        lateralYards = try c.decodeIfPresent(Double.self, forKey: .lateralYards); surface = try c.decodeIfPresent(GroundSurfaceKind.self, forKey: .surface); environment = try c.decodeIfPresent(EnvironmentProfile.self, forKey: .environment)
        verticalLaunchEstimate = try c.decodeIfPresent(VerticalLaunchEstimate.self, forKey: .verticalLaunchEstimate)
    }
}

public struct ShotRecord: Identifiable, Codable, Equatable {
    public let id: UUID
    public let deviceID: String
    public let deviceSequence: UInt32
    public let capturedAt: Date
    public let deviceCompletedAtUS: UInt64?
    public let transport: ShotTransport
    /// Frozen practice-group membership. This is deliberately excluded from
    /// accepted-shot analysis fingerprints.
    public var sessionID: UUID?
    public var clubID: UUID?
    public var clubAssignmentSource: ClubAssignmentSource
    /// Value captured with the accepted shot. Historical analysis must use
    /// this snapshot even when the editable club catalogue later changes.
    /// It is optional for legacy records written before derived analysis.
    public var analysisClubSnapshot: ClubProfile?
    public var analysisProfile: LaunchAnalysisProfile?
    public let measurements: ShotMeasurements
    public let launchEvidence: ShotResultEvidence?
    public let launchEvidenceIssue: ShotResultEvidenceIssue?
    public let processingTiming: ShotProcessingTiming?
    public var verticalLaunchEstimate: VerticalLaunchEstimate?
    public var trajectoryAnalysis: TrajectoryAnalysis?
    public var carryFallbackEstimate: CarryFallbackEstimate?
    /// Optional phone-side experimental I/Q evidence.  It is shot-owned and
    /// absent in every legacy record, so adding it preserves old stores.
    public var experimentalIQAnalysis: ExperimentalIQShotAnalysis?
    /// Connection identity captured at acceptance so an unsaved shot can be
    /// associated with a raw-first capture when storage is retried.
    public var experimentalIQConnectionID: String?
    /// Frozen opt-in/variant selection captured with the accepted shot. This
    /// remains optional so legacy stores decode unchanged and lets a delayed
    /// raw worker survive an app restart or a later global picker change.
    public var experimentalIQSettingsSnapshot: ExperimentalIQSettings?
    public let firmwareVersion: String?
    /// Processor method frozen at accepted-shot time. Nil is retained for
    /// historical records captured before DeviceInfo advertised this field;
    /// never infer it from a later reconnect.
    public let processorProvenance: String?
    public let protocolVersion: String
    public var simulationScenarioID: String?

    public init(id: UUID = UUID(), deviceID: String, deviceSequence: UInt32,
                capturedAt: Date = Date(), deviceCompletedAtUS: UInt64? = nil,
                transport: ShotTransport = .live, sessionID: UUID? = nil, clubID: UUID? = nil,
                clubAssignmentSource: ClubAssignmentSource = .fallbackActiveSelection,
                analysisClubSnapshot: ClubProfile? = nil,
                analysisProfile: LaunchAnalysisProfile? = nil,
                measurements: ShotMeasurements, launchEvidence: ShotResultEvidence? = nil,
                launchEvidenceIssue: ShotResultEvidenceIssue? = nil,
                processingTiming: ShotProcessingTiming? = nil,
                verticalLaunchEstimate: VerticalLaunchEstimate? = nil,
                trajectoryAnalysis: TrajectoryAnalysis? = nil, carryFallbackEstimate: CarryFallbackEstimate? = nil,
                experimentalIQAnalysis: ExperimentalIQShotAnalysis? = nil,
                experimentalIQConnectionID: String? = nil,
                experimentalIQSettingsSnapshot: ExperimentalIQSettings? = nil,
                firmwareVersion: String? = nil,
                processorProvenance: String? = nil,
                protocolVersion: String = "OP/1.0", simulationScenarioID: String? = nil) {
        self.id = id; self.deviceID = deviceID; self.deviceSequence = deviceSequence
        self.capturedAt = capturedAt; self.deviceCompletedAtUS = deviceCompletedAtUS
        self.transport = transport; self.sessionID = sessionID; self.clubID = clubID
        self.clubAssignmentSource = clubAssignmentSource; self.analysisClubSnapshot = analysisClubSnapshot
        self.analysisProfile = analysisProfile
        self.measurements = measurements
        self.launchEvidence = launchEvidence; self.launchEvidenceIssue = launchEvidenceIssue
        self.processingTiming = processingTiming
        self.verticalLaunchEstimate = verticalLaunchEstimate; self.trajectoryAnalysis = trajectoryAnalysis
        self.carryFallbackEstimate = carryFallbackEstimate
        self.experimentalIQAnalysis = experimentalIQAnalysis
        self.experimentalIQConnectionID = experimentalIQConnectionID
        self.experimentalIQSettingsSnapshot = experimentalIQSettingsSnapshot
        self.firmwareVersion = firmwareVersion; self.processorProvenance = processorProvenance
        self.protocolVersion = protocolVersion
        self.simulationScenarioID = simulationScenarioID
    }
}

public enum ConfidenceDots {
    /// Returns 0...3. Missing, NaN, and infinity use the unavailable state.
    public static func filled(for confidence: Float?) -> Int? {
        guard let confidence, confidence.isFinite, (0...1).contains(confidence) else { return nil }
        if confidence == 0 { return 0 }
        if confidence < 0.50 { return 1 }
        if confidence < 0.75 { return 2 }
        return 3
    }
}

public enum RangePresentationState: Equatable {
    case disconnected, connecting, ready, processing
    case attention(message: String, recovery: RecoveryAction?)
    case simulation

    public var title: String {
        switch self {
        case .disconnected: return "Offline"
        case .connecting: return "Connecting"
        case .ready: return "Ready"
        case .processing: return "Processing"
        case .attention: return "Attention"
        case .simulation: return "Simulation"
        }
    }
}

public enum RecoveryAction: String, Codable, Equatable {
    case connect, reconnect, resync, returnToRange
}

public enum RangePresentationMapper {
    public static func map(state: ControllerState, simulated: Bool = false, handshakePending: Bool = false) -> RangePresentationState {
        // Simulation is a transport/device-pill concern. Keep the workflow
        // state visible so deterministic scenarios exercise the same Ready,
        // Processing, and Attention presentation as live events.
        _ = simulated
        if handshakePending && (state == .ready || state == .receiving) { return .connecting }
        switch state {
        case .disconnected, .scanning: return .disconnected
        case .connecting: return .connecting
        // Firmware's READY is the post-result boundary; RECEIVING is the
        // armed state that can honestly be shown as golfer-facing Ready.
        case .ready: return .ready
        case .receiving: return .ready
        case .processing: return .processing
        case .failed: return .attention(message: "Radar needs attention", recovery: .reconnect)
        }
    }
}

// MARK: - Pending shot lifecycle

public struct PendingShotContext: Equatable {
    public let startedAt: Date
    public let clubID: UUID?
    public let source: ClubAssignmentSource
    public init(startedAt: Date, clubID: UUID?, source: ClubAssignmentSource = .processingSnapshot) {
        self.startedAt = startedAt; self.clubID = clubID; self.source = source
    }
}

public struct ShotSessionCoordinator {
    /// Bounded end-to-end Processing budget for the live device pipeline.
    ///
    /// Device-I/Q validation observed 21.420124 s and 22.889975 s from a
    /// retained controller-health record to the accepted result. The archive
    /// omits the status bytes, so these are end-to-end timing observations,
    /// not proof that either record decoded as Processing. Keep a finite hard
    /// deadline for a genuinely hung capture, but leave enough margin that
    /// the normal I/Q pipeline does not briefly present generic timeout
    /// attention before its result arrives.
    public static let defaultTimeout: TimeInterval = 30
    public private(set) var selectedClubID: UUID?
    public private(set) var pending: PendingShotContext?
    public private(set) var state: RangePresentationState = .disconnected
    public let timeout: TimeInterval
    public let timeoutGrace: TimeInterval = 15
    private var retiredTimeout: PendingShotContext? = nil
    private var retiredAt: Date? = nil

    public init(selectedClubID: UUID? = nil, timeout: TimeInterval = Self.defaultTimeout) {
        self.selectedClubID = selectedClubID; self.timeout = max(1, timeout)
    }

    @discardableResult public mutating func selectClub(_ clubID: UUID?) -> Bool {
        guard pending == nil, state == .ready || state == .connecting || state == .simulation else { return false }
        selectedClubID = clubID; return true
    }

    public mutating func apply(_ presentation: RangePresentationState, at date: Date = Date()) {
        if case .processing = presentation, case .attention = state, pending == nil {
            // Ignore a duplicate late Processing notification until the
            // device reports a real recovery boundary.
            return
        }
        state = presentation
        if case .processing = presentation {
            if pending == nil { pending = PendingShotContext(startedAt: date, clubID: selectedClubID) }
        } else if case .attention = presentation {
            pending = nil
        } else if case .disconnected = presentation {
            // A retired transport cannot deliver the result belonging to its
            // old Processing state. Leave the next shot to explicit fallback.
            pending = nil
            retiredTimeout = nil
            retiredAt = nil
        }
    }

    public mutating func processingStarted(at date: Date = Date()) {
        apply(.processing, at: date)
    }

    /// The transport may report an authoritative READY boundary while the
    /// accepted result for the current shot is still being assembled. Keep
    /// that witness in `state`, but derive the user-facing workflow state
    /// from the pending shot until the result is resolved.
    public var presentedState: RangePresentationState {
        pending == nil ? state : .processing
    }

    public mutating func pendingTimeout(at date: Date = Date()) -> Bool {
        guard let pending, date.timeIntervalSince(pending.startedAt) >= timeout else { return false }
        self.pending = nil
        self.retiredTimeout = pending
        self.retiredAt = date
        state = .attention(message: "Shot could not be processed", recovery: .resync)
        return true
    }

    /// Resolves a result to the Processing snapshot, or records the explicit
    /// fallback source when a reconnect skipped the Processing notification.
    public mutating func resolveResult(at date: Date = Date()) -> (clubID: UUID?, source: ClubAssignmentSource) {
        if let retiredAt, date.timeIntervalSince(retiredAt) > timeoutGrace {
            // A new Processing epoch after the grace window is independent of
            // the retired shot and may use its own snapshot.
            retiredTimeout = nil
            self.retiredAt = nil
        }
        let result: (UUID?, ClubAssignmentSource)
        if pending != nil, retiredTimeout != nil {
            // The wire protocol has no result correlation. Preserve the
            // accepted measurement without assigning either competing club.
            result = (nil, .ambiguousTimedOutSnapshot)
        } else if let pending { result = (pending.clubID, pending.source) }
        else if let retiredTimeout, let retiredAt,
                date.timeIntervalSince(retiredAt) <= timeoutGrace {
            result = (retiredTimeout.clubID, .ambiguousTimedOutSnapshot)
        } else { result = (selectedClubID, .fallbackActiveSelection) }
        // A result is complete, but firmware READY is still the neutral
        // post-result boundary until RECEIVING proves the next shot is armed.
        pending = nil; self.retiredTimeout = nil; self.retiredAt = nil
        // Preserve an authoritative RECEIVING/Ready event observed while a
        // result was being reassembled. Otherwise remain neutral Preparing.
        if state != .ready { state = .connecting }
        return result
    }
}

// MARK: - Versioned local persistence

public enum LocalStoreError: Error, Equatable {
    case unreadable(URL)
    case writeFailed(URL)
    case encodingFailed
    case storageUnavailable
    case filesystemFailed(domain: String, code: Int)
    case newerSchema(found: Int, supported: Int)
    case unsupportedSchema(found: Int, supported: Int)
    case invalidStore
}

public struct VersionedStoreEnvelope<Value: Codable>: Codable {
    public let schemaVersion: Int
    public var value: Value
    public init(schemaVersion: Int, value: Value) { self.schemaVersion = schemaVersion; self.value = value }
}

public final class VersionedJSONStore<Value: Codable> {
    public let url: URL
    public let schemaVersion: Int
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(url: URL, schemaVersion: Int = 1) {
        self.url = url; self.schemaVersion = schemaVersion
        encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
    }

    public func load(default defaultValue: @autoclosure () -> Value) throws -> Value {
        guard FileManager.default.fileExists(atPath: url.path) else { return `defaultValue`() }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw LocalStoreError.unreadable(url) }
        do {
            let envelope = try decoder.decode(VersionedStoreEnvelope<Value>.self, from: data)
            guard envelope.schemaVersion == schemaVersion else {
                if envelope.schemaVersion > schemaVersion {
                throw LocalStoreError.newerSchema(found: envelope.schemaVersion, supported: schemaVersion)
                }
                throw LocalStoreError.unsupportedSchema(found: envelope.schemaVersion, supported: schemaVersion)
            }
            return envelope.value
        } catch let error as LocalStoreError { throw error }
        catch { throw LocalStoreError.unreadable(url) }
    }

    public func save(_ value: Value) throws {
        let data: Data
        do { data = try encoder.encode(VersionedStoreEnvelope(schemaVersion: schemaVersion, value: value)) }
        catch { throw LocalStoreError.writeFailed(url) }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
        } catch { throw LocalStoreError.writeFailed(url) }
    }
}

public final class ClubRepository {
    private let store: VersionedJSONStore<[ClubProfile]>
    public private(set) var clubs: [ClubProfile]

    public init(url: URL) throws {
        store = VersionedJSONStore(url: url)
        clubs = try store.load(default: ClubCatalog.defaults)
    }
    public func save() throws { try store.save(clubs) }
    public func replaceAll(_ values: [ClubProfile]) throws { try store.save(values); clubs = values }
    public func upsert(_ club: ClubProfile) throws {
        var candidate = clubs
        if let index = candidate.firstIndex(where: { $0.id == club.id }) { candidate[index] = club }
        else { var value = club; value.sortOrder = candidate.count; candidate.append(value) }
        try store.save(candidate); clubs = candidate
    }
    public func archive(id: UUID, at date: Date = Date()) throws {
        guard let index = clubs.firstIndex(where: { $0.id == id }) else { return }
        var candidate = clubs
        candidate[index].isActive = false; candidate[index].archivedAt = date
        try store.save(candidate); clubs = candidate
    }
    public var activeClubs: [ClubProfile] { clubs.filter(\.isActive).sorted { $0.sortOrder < $1.sortOrder } }
}

public final class ShotRepository {
    public static let currentSchemaVersion = 2
    public let url: URL
    /// Exact bytes read from a schema-1 file before migration. Keeping this
    /// separate makes an interrupted migration recoverable by the user.
    public let legacyBackupURL: URL
    public private(set) var shots: [ShotRecord]
    public private(set) var sessions: [PracticeSession]
    public private(set) var activeSessionID: UUID?
    public private(set) var historyRevision: UInt64 = 0
    public private(set) var repairReport: PracticeHistoryRepairReport?

    private var pendingSessionIDs: [UUID: UUID] = [:]
    private var pendingSessionPlans: [UUID: PracticeSession] = [:]
    private struct PendingAcceptanceState {
        let previousActiveSessionID: UUID?
        /// Identifies the New Session request inherited by this acceptance.
        /// Keeping the generation separate from the persisted boolean lets a
        /// delayed retry finish an older request without clearing a newer one.
        let inheritedManualBoundaryGeneration: UInt64?
    }
    private var pendingAcceptanceStates: [UUID: PendingAcceptanceState] = [:]
    private var manualBoundaryRequested = false
    private var manualBoundaryGeneration: UInt64 = 0
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public convenience init(url: URL) throws {
        try self.init(url: url, repairBackupWriter: Self.writeUniqueBackup,
                      repairStoreWriter: Self.writeAtomically)
    }

    init(url: URL, repairBackupWriter: (Data, URL) throws -> Void,
         repairStoreWriter: (Data, URL) throws -> Void) throws {
        self.url = url
        self.legacyBackupURL = url.appendingPathExtension("schema1.backup")
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]

        guard FileManager.default.fileExists(atPath: url.path) else {
            self.shots = []
            self.sessions = []
            self.activeSessionID = nil
            return
        }
        let bytes: Data
        do { bytes = try Data(contentsOf: url) }
        catch { throw LocalStoreError.unreadable(url) }
        struct Header: Decodable { let schemaVersion: Int }
        let header: Header
        do { header = try decoder.decode(Header.self, from: bytes) }
        catch { throw LocalStoreError.unreadable(url) }
        if header.schemaVersion > Self.currentSchemaVersion {
            throw LocalStoreError.newerSchema(found: header.schemaVersion, supported: Self.currentSchemaVersion)
        }
        guard header.schemaVersion >= 1 else {
            throw LocalStoreError.unsupportedSchema(found: header.schemaVersion, supported: Self.currentSchemaVersion)
        }
        // Establish all stored properties before using the instance helper to
        // persist a migrated snapshot.
        self.shots = []
        self.sessions = []
        self.activeSessionID = nil
        var loaded: PracticeHistorySnapshot
        if header.schemaVersion == 1 {
            let legacy: VersionedStoreEnvelope<[ShotRecord]>
            do { legacy = try decoder.decode(VersionedStoreEnvelope<[ShotRecord]>.self, from: bytes) }
            catch { throw LocalStoreError.invalidStore }
            loaded = Self.reconstruct(legacy.value)
            guard Self.isValid(loaded) else { throw LocalStoreError.invalidStore }
            do { try Self.writeAtomically(bytes, to: legacyBackupURL) }
            catch { throw LocalStoreError.writeFailed(legacyBackupURL) }
            do { try write(snapshot: loaded) }
            catch { throw error }
        } else {
            do { loaded = try decoder.decode(VersionedStoreEnvelope<PracticeHistorySnapshot>.self, from: bytes).value }
            catch { throw LocalStoreError.invalidStore }
            guard Self.isValid(loaded, permitHistoricalOpenSessions: true) else { throw LocalStoreError.invalidStore }
            let normalized = Self.closeHistoricalOpenSessions(loaded, reportRepair: true)
            if normalized != loaded {
                guard Self.isValid(normalized) else { throw LocalStoreError.invalidStore }
                let normalizedBytes: Data
                do { normalizedBytes = try encoder.encode(VersionedStoreEnvelope(schemaVersion: Self.currentSchemaVersion, value: normalized)) }
                catch { throw LocalStoreError.encodingFailed }
                let backup = url.appendingPathExtension("schema2-open-sessions.\(UUID().uuidString).backup")
                do {
                    try repairBackupWriter(bytes, backup)
                    guard try Data(contentsOf: backup) == bytes else { throw LocalStoreError.invalidStore }
                    try repairStoreWriter(normalizedBytes, url)
                } catch { throw LocalStoreError.writeFailed(url) }
                loaded = normalized
            }
        }
        guard Self.isValid(loaded) else { throw LocalStoreError.invalidStore }
        self.shots = loaded.shots.sorted(by: Self.newestShotFirst)
        self.sessions = loaded.sessions.sorted(by: PracticeHistoryOrdering.newestFirst)
        // Schema 2 persists recording ownership explicitly. Do not infer it
        // from wall-clock ordering when reopening a valid snapshot.
        self.activeSessionID = loaded.activeSessionID
        self.manualBoundaryRequested = loaded.pendingNewSessionBoundary
        self.repairReport = loaded.repairReport
    }

    public var snapshot: PracticeHistorySnapshot {
        PracticeHistorySnapshot(shots: shots, sessions: sessions,
                                activeSessionID: activeSessionID,
                                pendingNewSessionBoundary: manualBoundaryRequested,
                                repairReport: repairReport)
    }

    public func save() throws { try write(snapshot: snapshot) }

    /// Requests a boundary without creating an empty session. The request is
    /// consumed by the next newly accepted record only.
    public func requestNewSession() throws {
        let previous = manualBoundaryRequested
        let previousGeneration = manualBoundaryGeneration
        manualBoundaryRequested = true
        manualBoundaryGeneration &+= 1
        do {
            try write(snapshot: snapshot)
            historyRevision &+= 1
        } catch {
            manualBoundaryRequested = previous
            manualBoundaryGeneration = previousGeneration
            throw error
        }
    }

    /// Updates only the selected session's optional user label. Whitespace-only
    /// labels restore the date-based title by persisting nil.
    public func renameSession(id: UUID, name: String?) throws {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        var candidateSessions = sessions
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        candidateSessions[index].name = trimmed?.isEmpty == false ? trimmed : nil
        let candidate = PracticeHistorySnapshot(shots: shots, sessions: candidateSessions,
                                                activeSessionID: activeSessionID,
                                                pendingNewSessionBoundary: manualBoundaryRequested,
                                                repairReport: repairReport)
        guard Self.isValid(candidate) else { throw LocalStoreError.invalidStore }
        try write(snapshot: candidate)
        sessions = candidateSessions.sorted(by: PracticeHistoryOrdering.newestFirst)
        historyRevision &+= 1
    }

    /// Deletes one durable session and exactly its shots in a single atomic
    /// snapshot write. Pending acceptance state for that same session is
    /// discarded so a delayed retry cannot recreate the deleted group.
    @discardableResult
    public func deleteSession(id: UUID) throws -> Int {
        guard sessions.contains(where: { $0.id == id }) else { return 0 }
        let deletedShotIDs = Set(shots.filter { $0.sessionID == id }.map(\.id))
        let candidate = PracticeHistorySnapshot(
            shots: shots.filter { $0.sessionID != id },
            sessions: sessions.filter { $0.id != id },
            activeSessionID: activeSessionID == id ? nil : activeSessionID,
            pendingNewSessionBoundary: manualBoundaryRequested,
            repairReport: repairReport)
        guard Self.isValid(candidate) else { throw LocalStoreError.invalidStore }
        try write(snapshot: candidate)
        shots = candidate.shots.sorted(by: Self.newestShotFirst)
        sessions = candidate.sessions.sorted(by: PracticeHistoryOrdering.newestFirst)
        activeSessionID = candidate.activeSessionID
        let pendingShotIDsToRemove = pendingSessionIDs.compactMap { shotID, sessionID in
            sessionID == id ? shotID : nil
        }
        for shotID in pendingShotIDsToRemove {
            pendingSessionIDs.removeValue(forKey: shotID)
            pendingAcceptanceStates.removeValue(forKey: shotID)
        }
        pendingSessionPlans.removeValue(forKey: id)
        historyRevision &+= 1
        return deletedShotIDs.count
    }

    /// Assigns durable membership before a write. If the write fails, the
    /// pending assignment remains keyed by shot identity and will be reused by
    /// retryUnsavedShots instead of being reclassified in a newer session.
    public func prepareForAcceptance(_ shot: ShotRecord) -> ShotRecord {
        if let existing = pendingSessionIDs[shot.id] {
            var copy = shot; copy.sessionID = existing; return copy
        }
        if let supplied = shot.sessionID, sessions.contains(where: { $0.id == supplied }) {
            pendingSessionIDs[shot.id] = supplied
            pendingAcceptanceStates[shot.id] = PendingAcceptanceState(
                previousActiveSessionID: activeSessionID,
                inheritedManualBoundaryGeneration: nil)
            return shot
        }
        let sessionID = sessionIDForNewAcceptance(shot)
        pendingSessionIDs[shot.id] = sessionID
        // Every newly accepted shot after a pending New Session request
        // inherits that generation. Session allocation separately decides
        // whether this is the first consumer; persistence is decided later
        // from the acceptance that is actually being written.
        let inheritedGeneration = manualBoundaryRequested ? manualBoundaryGeneration : nil
        pendingAcceptanceStates[shot.id] = PendingAcceptanceState(
            previousActiveSessionID: activeSessionID,
            inheritedManualBoundaryGeneration: inheritedGeneration)
        if pendingSessionPlans[sessionID] == nil {
            pendingSessionPlans[sessionID] = PracticeSession(id: sessionID,
                                                              deviceID: shot.deviceID,
                                                              transport: shot.transport,
                                                              startedAt: shot.capturedAt,
                                                              lastAcceptedAt: shot.capturedAt)
        } else if var plan = pendingSessionPlans[sessionID] {
            // This is acceptance order, not wall-clock order. A device clock
            // can move backwards; the next boundary must compare against this
            // accepted shot's timestamp rather than a timestamp maximum.
            plan.lastAcceptedAt = shot.capturedAt
            pendingSessionPlans[sessionID] = plan
        }
        var copy = shot
        copy.sessionID = sessionID
        return copy
    }

    public func contains(deviceID: String, deviceSequence: UInt32,
                         transport: ShotTransport, deviceCompletedAtUS: UInt64?) -> Bool {
        shots.contains {
            $0.deviceID == deviceID && $0.deviceSequence == deviceSequence &&
            $0.transport == transport && $0.deviceCompletedAtUS != nil &&
            $0.deviceCompletedAtUS == deviceCompletedAtUS
        }
    }

    @discardableResult public func append(_ shot: ShotRecord) throws -> Bool {
        // This guard intentionally precedes prepareForAcceptance: replaying an
        // older result must never consume a requested/newer session boundary.
        guard !contains(deviceID: shot.deviceID, deviceSequence: shot.deviceSequence,
                        transport: shot.transport, deviceCompletedAtUS: shot.deviceCompletedAtUS) else { return false }
        let prepared = prepareForAcceptance(shot)
        let pendingState = pendingAcceptanceStates[shot.id]
        var candidateShots = shots
        candidateShots.append(prepared)
        candidateShots.sort(by: Self.newestShotFirst)
        var candidateSessions = sessions
        let sessionID = prepared.sessionID!
        var candidateActiveSessionID = activeSessionID
        if prepared.transport == .live {
            let previousOwnerUnavailable = pendingState?.previousActiveSessionID.map { previousID in
                !candidateSessions.contains { $0.id == previousID && $0.endedAt == nil }
            } ?? false
            let mayAdvanceActive = pendingState.map {
                candidateActiveSessionID == $0.previousActiveSessionID ||
                    (candidateActiveSessionID == nil && previousOwnerUnavailable)
            } ?? true
            if mayAdvanceActive { candidateActiveSessionID = sessionID }
        }
        if let index = candidateSessions.firstIndex(where: { $0.id == sessionID }) {
            var session = candidateSessions[index]
            // `lastAcceptedAt` follows acceptance order. It intentionally may
            // precede `startedAt` after a genuine backwards clock correction.
            // A pending plan tracks the latest accepted timestamp even when
            // that shot is saved before an older retry. Preserve acceptance
            // order rather than allowing retry/save order to move the bound
            // backwards.
            session.lastAcceptedAt = pendingSessionPlans[sessionID]?.lastAcceptedAt ?? prepared.capturedAt
            // A delayed retry may belong to a session that was already closed
            // by a newer accepted shot. Keep that historical boundary closed;
            // only the current acceptance owner can reopen a session.
            if candidateActiveSessionID == sessionID {
                session.endedAt = nil
            }
            candidateSessions[index] = session
        } else if let plan = pendingSessionPlans[sessionID] {
            if candidateActiveSessionID == sessionID,
               let previousIndex = candidateSessions.firstIndex(where: {
                   $0.transport == prepared.transport && $0.id != sessionID && $0.endedAt == nil
               }) {
                candidateSessions[previousIndex].endedAt = candidateSessions[previousIndex].lastAcceptedAt
            }
            var finalizedPlan = plan
            // A delayed retry can materialize an older accepted session after
            // a newer live session became active. Only the active live session
            // may remain open in the durable snapshot.
            if prepared.transport == .live && candidateActiveSessionID != sessionID {
                finalizedPlan.endedAt = plan.lastAcceptedAt
            }
            candidateSessions.append(finalizedPlan)
        } else {
            candidateSessions.append(PracticeSession(id: sessionID, deviceID: prepared.deviceID,
                                                      transport: prepared.transport,
                                                      startedAt: prepared.capturedAt,
                                                      lastAcceptedAt: prepared.capturedAt))
        }
        candidateSessions.sort(by: PracticeHistoryOrdering.newestFirst)
        // A later accepted shot can materialize the session created by an
        // earlier failed write. Only the acceptance being written may consume
        // the current request; unrelated pending shots must not clear a newer
        // boundary when an old retry is saved.
        let consumesCurrentBoundary = manualBoundaryRequested &&
            pendingState?.inheritedManualBoundaryGeneration == manualBoundaryGeneration
        let candidate = PracticeHistorySnapshot(
            shots: candidateShots,
            sessions: candidateSessions,
            activeSessionID: candidateActiveSessionID,
            pendingNewSessionBoundary: manualBoundaryRequested && !consumesCurrentBoundary,
            repairReport: repairReport)
        guard Self.isValid(candidate) else { throw LocalStoreError.invalidStore }
        try write(snapshot: candidate)
        shots = candidateShots
        sessions = candidateSessions
        activeSessionID = candidateActiveSessionID
        manualBoundaryRequested = candidate.pendingNewSessionBoundary
        pendingSessionIDs.removeValue(forKey: shot.id)
        if !pendingSessionIDs.values.contains(sessionID) {
            pendingSessionPlans.removeValue(forKey: sessionID)
        }
        pendingAcceptanceStates.removeValue(forKey: shot.id)
        historyRevision &+= 1
        return true
    }
    public func correctClub(shotID: UUID, clubID: UUID?, analysisClubSnapshot: ClubProfile? = nil) throws {
        guard let index = shots.firstIndex(where: { $0.id == shotID }) else { return }
        var candidate = shots
        candidate[index].clubID = clubID
        candidate[index].clubAssignmentSource = .corrected
        candidate[index].analysisClubSnapshot = analysisClubSnapshot
        candidate[index].verticalLaunchEstimate = nil
        candidate[index].trajectoryAnalysis = nil
        candidate[index].carryFallbackEstimate = nil
        candidate[index].experimentalIQAnalysis = nil
        try write(snapshot: PracticeHistorySnapshot(shots: candidate, sessions: sessions,
                                                    activeSessionID: activeSessionID,
                                                    pendingNewSessionBoundary: manualBoundaryRequested,
                                                    repairReport: repairReport))
        shots = candidate; historyRevision &+= 1
    }
    /// Replaces the durable snapshot in one atomic write. This is used for
    /// coordinated maintenance operations that need best-effort rollback.
    public func replaceAll(_ values: [ShotRecord]) throws {
        var candidateShots = values
        let priorByID = Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0) })
        for index in candidateShots.indices where candidateShots[index].sessionID == nil {
            candidateShots[index].sessionID = priorByID[candidateShots[index].id]?.sessionID
        }
        let candidateSessions = candidateShots.isEmpty ? [] : sessions
        let candidate = PracticeHistorySnapshot(shots: candidateShots, sessions: candidateSessions,
                                                activeSessionID: activeSessionID,
                                                pendingNewSessionBoundary: manualBoundaryRequested,
                                                repairReport: repairReport)
        guard Self.isValid(candidate) else { throw LocalStoreError.invalidStore }
        try write(snapshot: candidate)
        shots = candidateShots; sessions = candidateSessions
        activeSessionID = candidate.activeSessionID
        historyRevision &+= 1
    }
    /// Clears the durable shot snapshot and updates the in-memory projection
    /// only after the atomic write succeeds.
    public func clear() throws {
        try write(snapshot: PracticeHistorySnapshot(shots: [], sessions: [],
                                                    activeSessionID: nil,
                                                    pendingNewSessionBoundary: false))
        shots = []; sessions = []; activeSessionID = nil; repairReport = nil
        pendingSessionIDs.removeAll(); pendingSessionPlans.removeAll(); pendingAcceptanceStates.removeAll(); manualBoundaryRequested = false
        historyRevision &+= 1
    }

    public func restore(_ snapshot: PracticeHistorySnapshot) throws {
        guard Self.isValid(snapshot) else { throw LocalStoreError.invalidStore }
        try write(snapshot: snapshot)
        shots = snapshot.shots.sorted(by: Self.newestShotFirst)
        sessions = snapshot.sessions.sorted(by: PracticeHistoryOrdering.newestFirst)
        activeSessionID = snapshot.activeSessionID
        manualBoundaryRequested = snapshot.pendingNewSessionBoundary
        repairReport = snapshot.repairReport
        pendingSessionIDs.removeAll(); pendingSessionPlans.removeAll(); pendingAcceptanceStates.removeAll()
        historyRevision &+= 1
    }

    public func shots(for clubID: UUID?) -> [ShotRecord] {
        guard let clubID else { return shots }
        return shots.filter { $0.clubID == clubID }
    }

    private func sessionIDForNewAcceptance(_ shot: ShotRecord) -> UUID {
        let pendingManualBoundary = pendingAcceptanceStates.values.contains {
            $0.inheritedManualBoundaryGeneration == manualBoundaryGeneration
        }
        if manualBoundaryRequested && !pendingManualBoundary { return UUID() }
        if let pending = pendingSessionPlans.values
            .filter({ $0.transport == shot.transport })
            .sorted(by: PracticeHistoryOrdering.newestFirst).first,
           pending.deviceID == shot.deviceID {
            let delta = shot.capturedAt.timeIntervalSince(pending.lastAcceptedAt)
            if delta < 0 || delta < 30 * 60 { return pending.id }
        }
        let currentID = shot.transport == .live
            ? activeSessionID
            : Self.activeSession(from: shots, sessions: sessions, transport: shot.transport)
        guard let currentID,
              let current = sessions.first(where: { $0.id == currentID }),
              current.deviceID == shot.deviceID else { return UUID() }
        let delta = shot.capturedAt.timeIntervalSince(current.lastAcceptedAt)
        // Negative clock corrections and a short cross-midnight interval stay
        // in the existing group. A nonnegative interval of 30 minutes splits.
        if delta < 0 || delta < 30 * 60 { return currentID }
        return UUID()
    }

    private func write(snapshot: PracticeHistorySnapshot) throws {
        guard Self.isValid(snapshot) else { throw LocalStoreError.invalidStore }
        let envelope = VersionedStoreEnvelope(schemaVersion: Self.currentSchemaVersion, value: snapshot)
        let data: Data
        do { data = try encoder.encode(envelope) }
        catch { throw LocalStoreError.encodingFailed }
        do { try Self.writeAtomically(data, to: url) }
        catch {
            let nsError = error as NSError
            let domain = nsError.domain == NSCocoaErrorDomain ? "cocoa" :
                nsError.domain == NSPOSIXErrorDomain ? "posix" : "other"
            throw LocalStoreError.filesystemFailed(domain: domain, code: nsError.code)
        }
    }

    private static func writeUniqueBackup(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
    }

    private static func writeAtomically(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
    }

    private static func newestShotFirst(_ lhs: ShotRecord, _ rhs: ShotRecord) -> Bool {
        if lhs.capturedAt != rhs.capturedAt { return lhs.capturedAt > rhs.capturedAt }
        return lhs.id.uuidString > rhs.id.uuidString
    }

    private static func activeSession(from shots: [ShotRecord], sessions: [PracticeSession],
                                      transport: ShotTransport) -> UUID? {
        let latest = shots.filter { $0.transport == transport }
            .sorted(by: newestShotFirst).first
        return latest?.sessionID ?? sessions.filter { $0.transport == transport }
            .sorted(by: PracticeHistoryOrdering.newestFirst).first?.id
    }

    private static func reconstruct(_ legacyShots: [ShotRecord]) -> PracticeHistorySnapshot {
        let ordered = legacyShots.sorted {
            if $0.capturedAt != $1.capturedAt { return $0.capturedAt < $1.capturedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        var sessions: [PracticeSession] = []
        var output: [ShotRecord] = []
        for original in ordered {
            var shot = original
            let previous = output.last
            let same = previous.flatMap { previousShot -> PracticeSession? in
                guard let id = previousShot.sessionID,
                      let value = sessions.first(where: { $0.id == id }),
                      value.transport == shot.transport, value.deviceID == shot.deviceID else { return nil }
                let delta = shot.capturedAt.timeIntervalSince(value.lastAcceptedAt)
                return delta < 0 || delta < 30 * 60 ? value : nil
            }
            let id = same?.id ?? shot.id
            shot.sessionID = id
            if let index = sessions.firstIndex(where: { $0.id == id }) {
                sessions[index].lastAcceptedAt = shot.capturedAt
            } else {
                sessions.append(PracticeSession(id: id, deviceID: shot.deviceID,
                                                 transport: shot.transport,
                                                 startedAt: shot.capturedAt,
                                                 lastAcceptedAt: shot.capturedAt,
                                                 origin: .reconstructed))
            }
            output.append(shot)
        }
        let orderedSessions = sessions.sorted(by: PracticeHistoryOrdering.newestFirst)
        return closeHistoricalOpenSessions(PracticeHistorySnapshot(
            shots: output.sorted(by: newestShotFirst),
            sessions: orderedSessions,
            activeSessionID: orderedSessions.first(where: { $0.transport == .live })?.id,
            pendingNewSessionBoundary: false))
    }

    private static func closeHistoricalOpenSessions(_ snapshot: PracticeHistorySnapshot, reportRepair: Bool = false) -> PracticeHistorySnapshot {
        guard let active = snapshot.activeSessionID else { return snapshot }
        let sessions = snapshot.sessions.map { session -> PracticeSession in
            guard session.transport == .live, session.id != active, session.endedAt == nil else { return session }
            var copy = session
            copy.endedAt = max(session.startedAt, session.lastAcceptedAt)
            copy.closureProvenance = .inferredFromLastAcceptedAt
            return copy
        }
        let repairedCount = zip(snapshot.sessions, sessions).filter { $0.0.endedAt == nil && $0.1.closureProvenance == .inferredFromLastAcceptedAt }.count
        let report = reportRepair && repairedCount > 0
            ? PracticeHistoryRepairReport(originalShotCount: snapshot.shots.count, repairedSessionCount: repairedCount,
                                          provenance: "historical_open_sessions_closed_at_last_accepted_or_start")
            : snapshot.repairReport
        return PracticeHistorySnapshot(shots: snapshot.shots, sessions: sessions,
                                       activeSessionID: snapshot.activeSessionID,
                                       pendingNewSessionBoundary: snapshot.pendingNewSessionBoundary,
                                       repairReport: report)
    }

    private static func isValid(_ snapshot: PracticeHistorySnapshot, permitHistoricalOpenSessions: Bool = false) -> Bool {
        let sessionIDs = snapshot.sessions.map(\.id)
        guard Set(sessionIDs).count == snapshot.sessions.count else { return false }
        let sessionMap = Dictionary(uniqueKeysWithValues: snapshot.sessions.map { ($0.id, $0) })
        let shotIDs = Set(snapshot.shots.map(\.id))
        guard shotIDs.count == snapshot.shots.count else { return false }
        let liveSessions = snapshot.sessions.filter { $0.transport == .live }
        if let activeSessionID = snapshot.activeSessionID {
            guard let active = sessionMap[activeSessionID], active.transport == .live else { return false }
            guard active.endedAt == nil else { return false }
            if !permitHistoricalOpenSessions {
                guard liveSessions.allSatisfy({ $0.id == activeSessionID || $0.endedAt != nil }) else { return false }
            }
        } else if !liveSessions.allSatisfy({ $0.endedAt != nil }) {
            // A nil owner is valid only after the current recording was
            // explicitly deleted. Any remaining open live session would make
            // ownership ambiguous and is rejected rather than inferred.
            return false
        }
        guard snapshot.sessions.allSatisfy({
            $0.startedAt.timeIntervalSince1970.isFinite &&
            $0.lastAcceptedAt.timeIntervalSince1970.isFinite &&
            ($0.endedAt?.timeIntervalSince1970.isFinite ?? true)
        }) else { return false }
        for shot in snapshot.shots {
            guard let sessionID = shot.sessionID, let session = sessionMap[sessionID],
                  session.deviceID == shot.deviceID, session.transport == shot.transport else { return false }
        }
        for session in snapshot.sessions {
            guard snapshot.shots.contains(where: { $0.sessionID == session.id }) else { return false }
        }
        return snapshot.shots.isEmpty ? snapshot.sessions.isEmpty : true
    }
}

/// Reopens a failed store without replacing unreadable or newer data, then
/// retries accepted records in their original order. Failed records retain
/// their frozen identity and session assignment for the next attempt.
public enum ShotRepositoryRetry {
    public struct Result {
        public let repository: ShotRepository?
        public let remaining: [ShotRecord]
        public let appended: [ShotRecord]
        public let failure: Error?
    }
    public static func retry(repository: ShotRepository?, url: URL?, records: [ShotRecord]) -> Result {
        let store: ShotRepository
        if let repository { store = repository }
        else {
            guard let url else { return Result(repository: nil, remaining: records, appended: [], failure: LocalStoreError.storageUnavailable) }
            do { store = try ShotRepository(url: url) }
            catch { return Result(repository: nil, remaining: records, appended: [], failure: error) }
        }
        var remaining: [ShotRecord] = []
        var appended: [ShotRecord] = []
        var failure: Error?
        for record in records {
            if store.contains(deviceID: record.deviceID, deviceSequence: record.deviceSequence,
                              transport: record.transport, deviceCompletedAtUS: record.deviceCompletedAtUS) { continue }
            let prepared = store.prepareForAcceptance(record)
            do {
                if try store.append(prepared) { appended.append(prepared) }
            } catch { remaining.append(prepared); failure = error }
        }
        return Result(repository: store, remaining: remaining, appended: appended, failure: failure)
    }
}

/// Performs the durable part of clearing diagnostics and resets the caller's
/// append watermark only after the atomic store write succeeds.
public enum DiagnosticsClearTransaction {
    public static func clear(store: DiagnosticsLogStore,
                             lastLoggedTimestampUS: inout UInt64) throws {
        try store.clear()
        lastLoggedTimestampUS = 0
    }
}

public enum ShotStatistics {
    /// Computes an average from accepted finite measurements only. Invalid and
    /// absent values stay out of the denominator; finite estimated values are
    /// included because they are accepted measurements with explicit state.
    public static func average(_ shots: [ShotRecord], metricID: UInt16,
                               transport: ShotTransport = .live) -> (value: Double, count: Int)? {
        let values = shots.compactMap { shot -> Double? in
            guard shot.transport == transport else { return nil }
            guard let metric = shot.measurements.metrics["metric_\(metricID)"],
                  metric.validity != .invalid, metric.validity != .absent,
                  metric.present, let value = metric.value, value.isFinite else { return nil }
            return value
        }
        guard !values.isEmpty else { return nil }
        return (values.reduce(0, +) / Double(values.count), values.count)
    }
}

public struct DiagnosticLogRecord: Codable, Equatable, Identifiable {
    public let id: UUID
    public let timestampUS: UInt64
    public let level: String
    public let direction: String
    public let purpose: String
    public let byteCount: Int
    public let redacted: Bool
    public let summary: String
    public let channel: UInt8?
    public let fragmentIndex: UInt16?
    public let fragmentCount: UInt16?
    public let payloadHex: String?
    public init(id: UUID = UUID(), timestampUS: UInt64, level: String = "info",
                direction: String, purpose: String, byteCount: Int,
                redacted: Bool, summary: String, channel: UInt8? = nil,
                fragmentIndex: UInt16? = nil, fragmentCount: UInt16? = nil,
                payloadHex: String? = nil) {
        self.id = id; self.timestampUS = timestampUS; self.level = level
        self.direction = direction; self.purpose = purpose; self.byteCount = byteCount
        self.redacted = redacted; self.summary = summary; self.channel = channel
        self.fragmentIndex = fragmentIndex; self.fragmentCount = fragmentCount
        self.payloadHex = redacted ? nil : payloadHex
    }
}

/// Bounded, redacted session history for Developer Mode. Raw BLE bytes and
/// credentials never enter this store; older records rotate out atomically.
public final class DiagnosticsLogStore {
    private let store: VersionedJSONStore<[DiagnosticLogRecord]>
    public let maximumRecords: Int
    public private(set) var records: [DiagnosticLogRecord]
    public init(url: URL, maximumRecords: Int = 500) throws {
        self.store = VersionedJSONStore(url: url)
        self.maximumRecords = max(1, maximumRecords)
        self.records = try store.load(default: [])
    }
    public func append(_ record: DiagnosticLogRecord) throws {
        try appendBatch([record])
    }
    /// Appends a tick's records with one rotation and one atomic store write.
    /// The in-memory projection changes only after that write succeeds.
    public func appendBatch(_ newRecords: [DiagnosticLogRecord]) throws {
        guard !newRecords.isEmpty else { return }
        var candidate = records
        candidate.append(contentsOf: newRecords)
        if candidate.count > maximumRecords { candidate.removeFirst(candidate.count - maximumRecords) }
        try store.save(candidate)
        records = candidate
    }
    /// Replaces the durable diagnostic snapshot in one atomic write so callers
    /// can restore it if a coordinated clear fails in a second store.
    public func replaceAll(_ values: [DiagnosticLogRecord]) throws {
        try store.save(values)
        records = values
    }
    /// Clears the durable diagnostic snapshot and updates memory after the
    /// atomic write succeeds.
    public func clear() throws { try replaceAll([]) }
    public func filtered(level: String? = nil, purpose: String? = nil) -> [DiagnosticLogRecord] {
        records.filter { (level == nil || $0.level == level) && (purpose == nil || $0.purpose == purpose) }
    }
}
