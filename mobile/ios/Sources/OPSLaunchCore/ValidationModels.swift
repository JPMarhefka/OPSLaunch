// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// MARK: - Developer validation model

/// The validation archive intentionally has its own vocabulary.  It is not a
/// projection of the rolling practice/history stores, so deleting or rotating
/// those stores cannot change a completed validation run.
public enum ValidationMonitorProfile: Codable, Equatable, Hashable, CaseIterable, Identifiable, Sendable {
    case toptracerRange, trackMan, foresight, garmin, other(String)

    public var id: String { rawValue }
    public var rawValue: String {
        switch self { case .toptracerRange: return "toptracer_range"; case .trackMan: return "trackman"; case .foresight: return "foresight"; case .garmin: return "garmin"; case .other(let value): return "other_\(value)" }
    }
    public var title: String {
        switch self { case .toptracerRange: return "Toptracer Range"; case .trackMan: return "TrackMan"; case .foresight: return "Foresight"; case .garmin: return "Garmin"; case .other(let value): return value.isEmpty ? "Other" : value }
    }
    public static var allCases: [Self] { [.toptracerRange, .trackMan, .foresight, .garmin, .other("")] }
    private enum CodingKeys: String, CodingKey { case kind, value }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self { case .other(let value): try c.encode("other", forKey: .kind); try c.encode(value, forKey: .value); default: try c.encode(rawValue, forKey: .kind) }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind { case "toptracer_range": self = .toptracerRange; case "trackman": self = .trackMan; case "foresight": self = .foresight; case "garmin": self = .garmin; case "other": self = .other(try c.decodeIfPresent(String.self, forKey: .value) ?? ""); default: self = .other(kind) }
    }
}

public enum ValidationCaptureMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case photo, inputValues, both
    public var id: String { rawValue }
    public var title: String { switch self { case .photo: return "Photo"; case .inputValues: return "Input values"; case .both: return "Photo + values" } }
}

public enum ValidationDistanceBasis: String, Codable, CaseIterable, Identifiable, Sendable {
    case flatCarry, otherCarry, total, custom
    public var id: String { rawValue }
    public var title: String { switch self { case .flatCarry: return "Flat Carry"; case .otherCarry: return "Carry"; case .total: return "Total"; case .custom: return "Other" } }
}

public enum ValidationCompensation: String, Codable, CaseIterable, Identifiable, Sendable {
    case on, off, unknown
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public enum ValidationSpeedUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case mph, kmh, mps
    public var id: String { rawValue }
    public var title: String { switch self { case .mph: return "mph"; case .kmh: return "km/h"; case .mps: return "m/s" } }
}

public enum ValidationDistanceUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case yards, meters, feet
    public var id: String { rawValue }
    public var title: String { switch self { case .yards: return "yd"; case .meters: return "m"; case .feet: return "ft" } }
}

public struct ValidationUnitSettings: Codable, Equatable, Sendable {
    public var speed: ValidationSpeedUnit
    public var distance: ValidationDistanceUnit
    public init(speed: ValidationSpeedUnit = .mph, distance: ValidationDistanceUnit = .yards) { self.speed = speed; self.distance = distance }
}

public enum ValidationMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case ballSpeed = "ball_speed"
    case carry
    case total
    case clubSpeed = "club_speed"
    case verticalLaunch = "vertical_launch"
    case spin
    case apex
    case hangTime = "hang_time"
    case landingAngle = "landing_angle"
    case curveOffline = "curve_offline"
    public var id: String { rawValue }
    public var title: String { switch self { case .ballSpeed: return "Ball speed"; case .carry: return "Carry"; case .total: return "Total"; case .clubSpeed: return "Club speed"; case .verticalLaunch: return "Vertical launch"; case .spin: return "Spin"; case .apex: return "Apex"; case .hangTime: return "Hang time"; case .landingAngle: return "Landing angle"; case .curveOffline: return "Curve / offline" } }
    public var isDistance: Bool { [.carry, .total, .apex, .curveOffline].contains(self) }
    public var isSpeed: Bool { [.ballSpeed, .clubSpeed].contains(self) }
    public var defaultUnit: String { switch self { case .ballSpeed, .clubSpeed: return "mph"; case .carry, .total, .apex, .curveOffline: return "yd"; case .verticalLaunch, .landingAngle: return "°"; case .spin: return "rpm"; case .hangTime: return "s" } }
}

/// Values are retained exactly as entered.  Comparison converts a copy to a
/// canonical unit, never rewriting this source value.
public struct ValidationMetricValue: Codable, Equatable, Sendable {
    public let metric: ValidationMetric
    public let value: Double
    public let unit: String
    public let source: String?
    public init(metric: ValidationMetric, value: Double, unit: String, source: String? = nil) throws {
        guard value.isFinite else { throw ValidationModelError.nonFiniteValue(metric.rawValue) }
        guard Self.isMeaningful(value, metric: metric) else { throw ValidationModelError.invalidValue(metric.rawValue) }
        self.metric = metric; self.value = value; self.unit = unit; self.source = source
    }
    public init(unchecked metric: ValidationMetric, value: Double, unit: String, source: String? = nil) {
        self.metric = metric; self.value = value; self.unit = unit; self.source = source
    }
    public static func isMeaningful(_ value: Double, metric: ValidationMetric) -> Bool {
        guard value.isFinite else { return false }
        // Offline/curve can be signed.  Other physical magnitudes cannot.
        return metric == .curveOffline || value >= 0
    }
}

public struct ValidationSourceCaptureIdentity: Codable, Equatable, Hashable, Sendable {
    public let deviceID: String
    public let connectionID: String
    public let sequence: UInt32
    public let completedAtUS: UInt64?
    public let token: UInt64?
    public init(deviceID: String, connectionID: String, sequence: UInt32, completedAtUS: UInt64? = nil, token: UInt64? = nil) { self.deviceID = deviceID; self.connectionID = connectionID; self.sequence = sequence; self.completedAtUS = completedAtUS; self.token = token }
    public init(raw: RawCaptureIdentity) { self.init(deviceID: raw.deviceID, connectionID: raw.connectionID, sequence: raw.sequence, completedAtUS: raw.completedAtUS, token: raw.token) }
}

/// The result of the serialized source upsert.  A late analysis callback can
/// therefore prove that it enriched an existing attempt without pretending it
/// created another physical capture.
public enum ValidationSourceUpsertResult: Codable, Equatable, Sendable {
    case created(UUID)
    case existing(UUID)
    case notFound

    public var attemptID: UUID? {
        switch self { case .created(let id), .existing(let id): return id; case .notFound: return nil }
    }
    public var isCreated: Bool {
        if case .created = self { return true }
        return false
    }
}

public enum ValidationAttemptStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case draft, saved, skipped, awaitingImageInterpretation, incomplete
    public var id: String { rawValue }
    public var title: String { switch self { case .draft: return "Draft"; case .saved: return "Saved"; case .skipped: return "Skipped"; case .awaitingImageInterpretation: return "Awaiting photo interpretation"; case .incomplete: return "Incomplete" } }
}

public enum ValidationSessionStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case active, paused, ended
    public var id: String { rawValue }
}

public struct ValidationSessionSettings: Codable, Equatable, Sendable {
    public var monitor: ValidationMonitorProfile
    public var sourceLabel: String
    public var model: String?
    public var units: ValidationUnitSettings
    public var distanceBasis: ValidationDistanceBasis
    public var customDistanceLabel: String?
    public var compensation: ValidationCompensation
    public var captureMethod: ValidationCaptureMethod
    public init(monitor: ValidationMonitorProfile = .toptracerRange, sourceLabel: String? = nil, model: String? = nil, units: ValidationUnitSettings = .init(), distanceBasis: ValidationDistanceBasis = .flatCarry, customDistanceLabel: String? = nil, compensation: ValidationCompensation = .unknown, captureMethod: ValidationCaptureMethod = .photo) {
        self.monitor = monitor; self.sourceLabel = sourceLabel ?? monitor.title; self.model = model; self.units = units; self.distanceBasis = distanceBasis; self.customDistanceLabel = customDistanceLabel; self.compensation = compensation; self.captureMethod = captureMethod
    }
}

public struct ValidationPhoto: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let relativePath: String
    public let originalFilename: String?
    public let mimeType: String
    public let byteCount: Int
    public let importedAt: Date
    public init(id: UUID = UUID(), relativePath: String, originalFilename: String? = nil, mimeType: String = "image/jpeg", byteCount: Int, importedAt: Date = Date()) { self.id = id; self.relativePath = relativePath; self.originalFilename = originalFilename; self.mimeType = mimeType; self.byteCount = byteCount; self.importedAt = importedAt }
}

public struct ValidationShotSnapshot: Codable, Equatable, Sendable {
    public let shotID: UUID
    public let deviceID: String
    public let connectionID: String?
    public let sequence: UInt32
    public let capturedAt: Date
    public let completedAtUS: UInt64?
    public let clubID: UUID?
    public let clubName: String?
    public let firmwareVersion: String?
    public let protocolVersion: String
    public var sensorValues: [ValidationMetricValue]
    public var experimentalValues: [ValidationMetricValue]
    /// Full immutable Codable shot context for later model comparison. This is
    /// JSON data rather than a live ShotRecord reference, so later analysis
    /// cannot mutate the validation archive or sensor pipeline.
    public let fullShotJSON: Data?
    public init(shotID: UUID, deviceID: String, connectionID: String? = nil, sequence: UInt32, capturedAt: Date, completedAtUS: UInt64? = nil, clubID: UUID? = nil, clubName: String? = nil, firmwareVersion: String? = nil, protocolVersion: String = "OP/1.0", sensorValues: [ValidationMetricValue] = [], experimentalValues: [ValidationMetricValue] = [], fullShotJSON: Data? = nil) {
        self.shotID = shotID; self.deviceID = deviceID; self.connectionID = connectionID; self.sequence = sequence; self.capturedAt = capturedAt; self.completedAtUS = completedAtUS; self.clubID = clubID; self.clubName = clubName; self.firmwareVersion = firmwareVersion; self.protocolVersion = protocolVersion; self.sensorValues = sensorValues; self.experimentalValues = experimentalValues; self.fullShotJSON = fullShotJSON
    }
    public init(shot: ShotRecord) {
        shotID = shot.id; deviceID = shot.deviceID; connectionID = shot.experimentalIQConnectionID; sequence = shot.deviceSequence; capturedAt = shot.capturedAt; completedAtUS = shot.deviceCompletedAtUS; clubID = shot.clubID; clubName = shot.analysisClubSnapshot?.displayName; firmwareVersion = shot.firmwareVersion; protocolVersion = shot.protocolVersion
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; fullShotJSON = try? encoder.encode(shot)
        sensorValues = shot.measurements.metrics.compactMap { key, metric in
            guard metric.present,
                  metric.validity == .valid || metric.validity == .estimated,
                  let value = metric.value, value.isFinite,
                  let validationMetric = ValidationMetric(rawValue: key) ?? Self.metric(for: key) else { return nil }
            return ValidationMetricValue(unchecked: validationMetric, value: value, unit: metric.unit, source: metric.source)
        }
        experimentalValues = []
        if let trajectory = shot.trajectoryAnalysis {
            if trajectory.carryYards.isFinite { experimentalValues.append(.init(unchecked: .carry, value: trajectory.carryYards, unit: "yd", source: "derived:\(trajectory.modelVersion)")) }
            if let total = trajectory.totalYards, total.isFinite { experimentalValues.append(.init(unchecked: .total, value: total, unit: "yd", source: "derived:\(trajectory.modelVersion)")) }
            if trajectory.apexYards.isFinite { experimentalValues.append(.init(unchecked: .apex, value: trajectory.apexYards, unit: "yd", source: "derived:\(trajectory.modelVersion)")) }
        }
        if let vertical = shot.verticalLaunchEstimate, vertical.degrees.isFinite { experimentalValues.append(.init(unchecked: .verticalLaunch, value: vertical.degrees, unit: "°", source: vertical.modelVersion)) }
        if shot.experimentalIQAnalysis != nil, let flight = shot.selectedExperimentalFlightForValidation {
            let source = "iq:\(flight.variant.rawValue):\(flight.modelVersion):\(flight.sourceProvenance)"
            if flight.sourceSpeedMPH.isFinite { experimentalValues.append(.init(unchecked: .ballSpeed, value: flight.sourceSpeedMPH, unit: "mph", source: source)) }
            if flight.trajectory.carryYards.isFinite { experimentalValues.append(.init(unchecked: .carry, value: flight.trajectory.carryYards, unit: "yd", source: source)) }
            if let total = flight.trajectory.totalYards, total.isFinite { experimentalValues.append(.init(unchecked: .total, value: total, unit: "yd", source: source)) }
        }
    }
    private enum CodingKeys: String, CodingKey { case shotID, deviceID, connectionID, sequence, capturedAt, completedAtUS, clubID, clubName, firmwareVersion, protocolVersion, sensorValues, experimentalValues, fullShotJSON }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shotID = try c.decode(UUID.self, forKey: .shotID); deviceID = try c.decode(String.self, forKey: .deviceID); connectionID = try c.decodeIfPresent(String.self, forKey: .connectionID); sequence = try c.decode(UInt32.self, forKey: .sequence); capturedAt = try c.decode(Date.self, forKey: .capturedAt); completedAtUS = try c.decodeIfPresent(UInt64.self, forKey: .completedAtUS); clubID = try c.decodeIfPresent(UUID.self, forKey: .clubID); clubName = try c.decodeIfPresent(String.self, forKey: .clubName); firmwareVersion = try c.decodeIfPresent(String.self, forKey: .firmwareVersion); protocolVersion = try c.decodeIfPresent(String.self, forKey: .protocolVersion) ?? "OP/1.0"; let decodedSensorValues = try c.decodeIfPresent([ValidationMetricValue].self, forKey: .sensorValues) ?? []; experimentalValues = try c.decodeIfPresent([ValidationMetricValue].self, forKey: .experimentalValues) ?? []; fullShotJSON = try c.decodeIfPresent(Data.self, forKey: .fullShotJSON)
        if decodedSensorValues.isEmpty, let fullShotJSON {
            let fullDecoder = JSONDecoder(); fullDecoder.dateDecodingStrategy = .iso8601
            if let shot = try? fullDecoder.decode(ShotRecord.self, from: fullShotJSON), shot.id == shotID {
                sensorValues = Self(shot: shot).sensorValues
            } else {
                sensorValues = []
            }
        } else {
            sensorValues = decodedSensorValues
        }
    }
    private static func metric(for key: String) -> ValidationMetric? {
        switch key.lowercased() {
        case "metric_1": return .ballSpeed
        case "metric_2": return .clubSpeed
        case "metric_5": return .spin
        case "ballspeed", "ball_speed", "ball": return .ballSpeed
        case "clubspeed", "club_speed": return .clubSpeed
        case "carry": return .carry
        case "total": return .total
        case "spin", "spinrpm": return .spin
        case "verticallaunch", "vertical_launch", "launchangle": return .verticalLaunch
        case "apex": return .apex
        case "hangtime", "hang_time": return .hangTime
        case "landingangle", "landing_angle": return .landingAngle
        case "curve", "offline", "curve_offline": return .curveOffline
        default: return nil
        }
    }
}

public struct ValidationRawArchive: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let identity: RawCaptureIdentity
    public let relativePath: String?
    public let byteCount: Int
    public let crc32: UInt32?
    public let complete: Bool
    public let reason: String?
    public let receivedAt: Date
    public init(id: UUID = UUID(), identity: RawCaptureIdentity, relativePath: String?, byteCount: Int, crc32: UInt32?, complete: Bool, reason: String? = nil, receivedAt: Date = Date()) { self.id = id; self.identity = identity; self.relativePath = relativePath; self.byteCount = byteCount; self.crc32 = crc32; self.complete = complete; self.reason = reason; self.receivedAt = receivedAt }
}

public struct ValidationDiagnosticEvidence: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let kind: String
    public let payload: [String: String]
    public init(id: UUID = UUID(), timestamp: Date = Date(), kind: String, payload: [String: String]) { self.id = id; self.timestamp = timestamp; self.kind = kind; self.payload = payload }
}

public struct ValidationReferenceConflict: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let metric: ValidationMetric
    public let values: [ValidationMetricValue]
    public let sourceAttemptIDs: [UUID]
    public let reason: String

    public init(id: UUID = UUID(), metric: ValidationMetric, values: [ValidationMetricValue], sourceAttemptIDs: [UUID] = [], reason: String = "conflicting_reference_values") {
        self.id = id; self.metric = metric; self.values = values; self.sourceAttemptIDs = sourceAttemptIDs; self.reason = reason
    }
}

public struct ValidationAttempt: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var ordinal: Int
    public let createdAt: Date
    public var updatedAt: Date
    public var status: ValidationAttemptStatus
    public var clubID: UUID?
    public var clubName: String?
    public var sourceProfile: String
    public var sourceCaptureIdentity: ValidationSourceCaptureIdentity?
    public var shotID: UUID?
    public var referenceValues: [ValidationMetricValue]
    /// Conflicting manual values are retained for resolution, but are not
    /// emitted as comparable rows (which would double the denominator).
    public var referenceConflicts: [ValidationReferenceConflict]
    public var shot: ValidationShotSnapshot?
    /// Immutable sensor source that created this automatic attempt. The
    /// mutable `shot`/`shotID` pair is the comparison link and may be
    /// unlinked/relinked without losing source identity or raw ownership.
    public var sourceShotID: UUID?
    public var sourceShot: ValidationShotSnapshot?
    /// Full comparison contexts displaced by explicit correction. Legacy
    /// archives may have no source fields; preserve their only known shot
    /// here when raw identity makes provenance ambiguous.
    public var historicalComparisonShots: [ValidationShotSnapshot]
    public var sourceProvenance: String?
    public var photos: [ValidationPhoto]
    public var rawArchives: [ValidationRawArchive]
    public var evidence: [ValidationDiagnosticEvidence]
    public var notes: String?
    public init(id: UUID = UUID(), ordinal: Int = 0, createdAt: Date = Date(), updatedAt: Date = Date(), status: ValidationAttemptStatus = .draft, clubID: UUID? = nil, clubName: String? = nil, sourceProfile: String = "", sourceCaptureIdentity: ValidationSourceCaptureIdentity? = nil, shotID: UUID? = nil, referenceValues: [ValidationMetricValue] = [], referenceConflicts: [ValidationReferenceConflict] = [], shot: ValidationShotSnapshot? = nil, sourceShotID: UUID? = nil, sourceShot: ValidationShotSnapshot? = nil, historicalComparisonShots: [ValidationShotSnapshot] = [], sourceProvenance: String? = nil, photos: [ValidationPhoto] = [], rawArchives: [ValidationRawArchive] = [], evidence: [ValidationDiagnosticEvidence] = [], notes: String? = nil) { self.id = id; self.ordinal = ordinal; self.createdAt = createdAt; self.updatedAt = updatedAt; self.status = status; self.clubID = clubID; self.clubName = clubName; self.sourceProfile = sourceProfile; self.sourceCaptureIdentity = sourceCaptureIdentity; self.shotID = shotID; self.referenceValues = referenceValues; self.referenceConflicts = referenceConflicts; self.shot = shot; self.sourceShotID = sourceShotID; self.sourceShot = sourceShot; self.historicalComparisonShots = historicalComparisonShots; self.sourceProvenance = sourceProvenance; self.photos = photos; self.rawArchives = rawArchives; self.evidence = evidence; self.notes = notes }
    private enum CodingKeys: String, CodingKey { case id, ordinal, createdAt, updatedAt, status, clubID, clubName, sourceProfile, sourceCaptureIdentity, shotID, referenceValues, referenceConflicts, shot, sourceShotID, sourceShot, historicalComparisonShots, sourceProvenance, photos, rawArchives, evidence, notes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); ordinal = try c.decode(Int.self, forKey: .ordinal); createdAt = try c.decode(Date.self, forKey: .createdAt); updatedAt = try c.decode(Date.self, forKey: .updatedAt); status = try c.decode(ValidationAttemptStatus.self, forKey: .status)
        clubID = try c.decodeIfPresent(UUID.self, forKey: .clubID); clubName = try c.decodeIfPresent(String.self, forKey: .clubName); sourceProfile = try c.decodeIfPresent(String.self, forKey: .sourceProfile) ?? ""; sourceCaptureIdentity = try c.decodeIfPresent(ValidationSourceCaptureIdentity.self, forKey: .sourceCaptureIdentity); shotID = try c.decodeIfPresent(UUID.self, forKey: .shotID); referenceValues = try c.decodeIfPresent([ValidationMetricValue].self, forKey: .referenceValues) ?? []; referenceConflicts = try c.decodeIfPresent([ValidationReferenceConflict].self, forKey: .referenceConflicts) ?? []; shot = try c.decodeIfPresent(ValidationShotSnapshot.self, forKey: .shot); sourceShotID = try c.decodeIfPresent(UUID.self, forKey: .sourceShotID); sourceShot = try c.decodeIfPresent(ValidationShotSnapshot.self, forKey: .sourceShot); historicalComparisonShots = try c.decodeIfPresent([ValidationShotSnapshot].self, forKey: .historicalComparisonShots) ?? []; sourceProvenance = try c.decodeIfPresent(String.self, forKey: .sourceProvenance); photos = try c.decodeIfPresent([ValidationPhoto].self, forKey: .photos) ?? []; rawArchives = try c.decodeIfPresent([ValidationRawArchive].self, forKey: .rawArchives) ?? []; evidence = try c.decodeIfPresent([ValidationDiagnosticEvidence].self, forKey: .evidence) ?? []; notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }
}

public struct ValidationRepairRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let canonicalAttemptID: UUID
    public let removedAttemptIDs: [UUID]
    public let originalAttempts: [ValidationAttempt]
    public let reason: String

    public init(id: UUID = UUID(), createdAt: Date = Date(), canonicalAttemptID: UUID, removedAttemptIDs: [UUID], originalAttempts: [ValidationAttempt], reason: String = "coalesced_duplicate_source") {
        self.id = id; self.createdAt = createdAt; self.canonicalAttemptID = canonicalAttemptID; self.removedAttemptIDs = removedAttemptIDs; self.originalAttempts = originalAttempts; self.reason = reason
    }
}

public struct ValidationSession: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var updatedAt: Date
    public var status: ValidationSessionStatus
    public var settings: ValidationSessionSettings
    public var attempts: [ValidationAttempt]
    public var diagnostics: [ValidationDiagnosticEvidence]
    public var rawArchives: [ValidationRawArchive]
    /// Shot IDs explicitly unlinked by a reviewer. This durable tombstone
    /// prevents a late analysis callback from silently creating a replacement
    /// attempt after correction or relinking.
    public var detachedShotIDs: [UUID]
    /// Atomic, durable record of every attempt removed by a proven repair.
    /// These records are exportable evidence, not comparison denominators.
    public var repairHistory: [ValidationRepairRecord]
    public var schemaVersion: Int
    public init(id: UUID = UUID(), createdAt: Date = Date(), updatedAt: Date = Date(), status: ValidationSessionStatus = .active, settings: ValidationSessionSettings = .init(), attempts: [ValidationAttempt] = [], diagnostics: [ValidationDiagnosticEvidence] = [], rawArchives: [ValidationRawArchive] = [], detachedShotIDs: [UUID] = [], repairHistory: [ValidationRepairRecord] = [], schemaVersion: Int = 1) { self.id = id; self.createdAt = createdAt; self.updatedAt = updatedAt; self.status = status; self.settings = settings; self.attempts = attempts; self.diagnostics = diagnostics; self.rawArchives = rawArchives; self.detachedShotIDs = detachedShotIDs; self.repairHistory = repairHistory; self.schemaVersion = schemaVersion }
    private enum CodingKeys: String, CodingKey { case id, createdAt, updatedAt, status, settings, attempts, diagnostics, rawArchives, detachedShotIDs, repairHistory, schemaVersion }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); createdAt = try c.decode(Date.self, forKey: .createdAt); updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        status = try c.decode(ValidationSessionStatus.self, forKey: .status); settings = try c.decode(ValidationSessionSettings.self, forKey: .settings); attempts = try c.decode([ValidationAttempt].self, forKey: .attempts); diagnostics = try c.decodeIfPresent([ValidationDiagnosticEvidence].self, forKey: .diagnostics) ?? []; rawArchives = try c.decodeIfPresent([ValidationRawArchive].self, forKey: .rawArchives) ?? []; detachedShotIDs = try c.decodeIfPresent([UUID].self, forKey: .detachedShotIDs) ?? []; repairHistory = try c.decodeIfPresent([ValidationRepairRecord].self, forKey: .repairHistory) ?? []; schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
    }
}

public struct ValidationSessionSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let updatedAt: Date
    public let status: ValidationSessionStatus
    public let sourceLabel: String
    public let attemptCount: Int
    public let savedCount: Int
    public let incompleteCount: Int
    public init(session: ValidationSession) { id = session.id; createdAt = session.createdAt; updatedAt = session.updatedAt; status = session.status; sourceLabel = session.settings.sourceLabel; attemptCount = session.attempts.count; savedCount = session.attempts.filter { $0.status == .saved }.count; incompleteCount = session.attempts.filter { $0.status == .incomplete || $0.status == .awaitingImageInterpretation }.count }
}

public enum ValidationModelError: Error, Equatable, LocalizedError {
    case nonFiniteValue(String), invalidValue(String), invalidIdentity, conflictingLink, conflictingSourceIdentity, missingSession, missingAttempt
    public var errorDescription: String { switch self { case .nonFiniteValue(let key): return "The \(key) value must be finite."; case .invalidValue(let key): return "The \(key) value is outside its meaningful range."; case .invalidIdentity: return "The capture identity is incomplete or conflicting."; case .conflictingLink: return "That shot is already linked to another validation attempt."; case .conflictingSourceIdentity: return "The source shot identity conflicts with its existing capture identity; no records were merged."; case .missingSession: return "Validation session not found."; case .missingAttempt: return "Validation attempt not found." } }
}

private extension ShotRecord {
    var selectedExperimentalFlightForValidation: ExperimentalIQFlightResult? {
        guard let analysis = experimentalIQAnalysis else { return nil }
        return analysis.selectedFlight
    }
}
