// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The origin is retained so a migrated history can be distinguished from a
/// session recorded by the current app without changing the user's shots.
public enum PracticeSessionOrigin: String, Codable, Equatable, Sendable {
    case recorded
    case reconstructed
}

/// A durable group of accepted shots.  Sessions are created lazily: a session
/// does not become visible until its first shot is written successfully.
public enum PracticeSessionClosureProvenance: String, Codable, Equatable, Sendable {
    case inferredFromLastAcceptedAt
}

public struct PracticeSession: Identifiable, Codable, Equatable {
    public let id: UUID
    public let deviceID: String
    public let transport: ShotTransport
    /// An optional user label. A missing value keeps the historical date-based
    /// title and preserves decoding of pre-name session records.
    public var name: String?
    public var startedAt: Date
    public var lastAcceptedAt: Date
    public var endedAt: Date?
    public var closureProvenance: PracticeSessionClosureProvenance?
    public let origin: PracticeSessionOrigin

    public init(id: UUID = UUID(), deviceID: String, transport: ShotTransport,
                name: String? = nil,
                startedAt: Date, lastAcceptedAt: Date,
                endedAt: Date? = nil,
                closureProvenance: PracticeSessionClosureProvenance? = nil,
                origin: PracticeSessionOrigin = .recorded) {
        self.id = id
        self.deviceID = deviceID
        self.transport = transport
        self.name = name
        self.startedAt = startedAt
        self.lastAcceptedAt = lastAcceptedAt
        self.endedAt = endedAt
        self.closureProvenance = closureProvenance
        self.origin = origin
    }

}

/// The schema-2 value written to shots.json.  The envelope itself is kept
/// compatible with VersionedStoreEnvelope so generic schema-1 callers remain
/// unchanged.
public struct PracticeHistoryRepairReport: Codable, Equatable {
    public let originalShotCount: Int
    public let repairedSessionCount: Int
    public let provenance: String
    public init(originalShotCount: Int, repairedSessionCount: Int, provenance: String) {
        self.originalShotCount = originalShotCount; self.repairedSessionCount = repairedSessionCount
        self.provenance = provenance
    }
}

public struct PracticeHistorySnapshot: Codable, Equatable {
    public let shots: [ShotRecord]
    public let sessions: [PracticeSession]
    public let activeSessionID: UUID?
    public let pendingNewSessionBoundary: Bool
    public let repairReport: PracticeHistoryRepairReport?

    public init(shots: [ShotRecord], sessions: [PracticeSession],
                activeSessionID: UUID? = nil,
                pendingNewSessionBoundary: Bool = false,
                repairReport: PracticeHistoryRepairReport? = nil) {
        self.shots = shots
        self.sessions = sessions
        self.activeSessionID = activeSessionID
        self.pendingNewSessionBoundary = pendingNewSessionBoundary
        self.repairReport = repairReport
    }
}

public enum PracticeHistoryScope: Codable, Equatable, Hashable, Sendable {
    case session(UUID?)
    case allTime
}

/// Selection state is intentionally separate from recording state.  A live
/// capture can advance the active recording session while the golfer continues
/// browsing an older session.
public struct PracticeHistorySelection: Codable, Equatable, Sendable {
    public private(set) var scope: PracticeHistoryScope
    public private(set) var lastSessionID: UUID?

    public init(scope: PracticeHistoryScope = .session(nil), lastSessionID: UUID? = nil) {
        self.scope = scope
        self.lastSessionID = lastSessionID
    }

    public mutating func selectAllTime() { scope = .allTime }

    public mutating func selectSession(_ id: UUID?) {
        if let id { lastSessionID = id }
        scope = .session(id)
    }

    /// Follows the first durably accepted shot that materializes a new live
    /// session.  Recording ownership and browsing scope are separate, but a
    /// newly created session is the one safe boundary where the Shots view
    /// should follow the live capture even when the user was browsing an
    /// older session or all-time history.  Existing sessions and delayed
    /// retries must not steal the user's manual selection.
    @discardableResult
    public mutating func followingNewLiveSession(previousActiveSessionID: UUID?,
                                                  newActiveSessionID: UUID?,
                                                  existingSessionIDs: Set<UUID>,
                                                  sessions: [PracticeSession]) -> Bool {
        guard let newActiveSessionID,
              newActiveSessionID != previousActiveSessionID,
              !existingSessionIDs.contains(newActiveSessionID),
              sessions.contains(where: { $0.id == newActiveSessionID && $0.transport == .live }) else {
            return false
        }
        selectSession(newActiveSessionID)
        return true
    }

    /// Resolves a missing selection only when the saved history no longer
    /// contains it.  Captures in a different session do not affect this value.
    @discardableResult
    public mutating func resolve(sessions: [PracticeSession]) -> UUID? {
        guard case .session(let selected) = scope else { return lastSessionID }
        guard let selected else {
            let newest = sessions.sorted(by: PracticeHistoryOrdering.newestFirst).first?.id
            if let newest { lastSessionID = newest; scope = .session(newest) }
            return newest
        }
        guard sessions.contains(where: { $0.id == selected }) else {
            let fallback = sessions.sorted(by: PracticeHistoryOrdering.newestFirst).first?.id
            lastSessionID = fallback
            scope = .session(fallback)
            return fallback
        }
        lastSessionID = selected
        return selected
    }

    public mutating func clear() {
        scope = .session(nil)
        lastSessionID = nil
    }
}

public enum PracticeHistoryOrdering {
    public static let newestFirst: (PracticeSession, PracticeSession) -> Bool = {
        if $0.startedAt != $1.startedAt { return $0.startedAt > $1.startedAt }
        return $0.id.uuidString > $1.id.uuidString
    }
}

public struct ClubMetricSummary: Codable, Equatable, Sendable {
    public let mean: Double?
    public let sampleSpread: Double?
    public let sampleCount: Int

    public init(mean: Double?, sampleSpread: Double?, sampleCount: Int) {
        self.mean = mean
        self.sampleSpread = sampleSpread
        self.sampleCount = sampleCount
    }

    public static let unavailable = Self(mean: nil, sampleSpread: nil, sampleCount: 0)

    public var isAvailable: Bool { mean != nil }
    public var sampleStandardDeviation: Double? { sampleSpread }
    public var spread: Double? { sampleSpread }
}

public struct ClubDistanceRow: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let club: ClubProfile
    public let carry: ClubMetricSummary
    /// Difference from this row's carry to the next shorter usable club.
    public let nextShorterGap: Double?
    public let nextShorterClub: ClubProfile?

    public init(id: UUID, club: ClubProfile, carry: ClubMetricSummary,
                nextShorterGap: Double? = nil,
                nextShorterClub: ClubProfile? = nil) {
        self.id = id
        self.club = club
        self.carry = carry
        self.nextShorterGap = nextShorterGap
        self.nextShorterClub = nextShorterClub
    }

    public var nextClubGap: Double? { nextShorterGap }
}

public struct ClubAnalyticsResult: Equatable, Sendable {
    public let scope: PracticeHistoryScope
    public let selectedClubID: UUID?
    public let summary: ClubMetricSummary
    public let carrySamples: [Double]
    public let carrySampleShotIDs: [UUID]
    public let metricSummaries: [String: ClubMetricSummary]
    public let bagRows: [ClubDistanceRow]

    public init(scope: PracticeHistoryScope, selectedClubID: UUID?,
                summary: ClubMetricSummary, carrySamples: [Double],
                metricSummaries: [String: ClubMetricSummary],
                bagRows: [ClubDistanceRow], carrySampleShotIDs: [UUID] = []) {
        self.scope = scope
        self.selectedClubID = selectedClubID
        self.summary = summary
        self.carrySamples = carrySamples
        self.carrySampleShotIDs = carrySampleShotIDs
        self.metricSummaries = metricSummaries
        self.bagRows = bagRows
    }

    public var carry: ClubMetricSummary { summary }
    public var rows: [ClubDistanceRow] { bagRows }

    public func summary(forMetric metric: String) -> ClubMetricSummary {
        metricSummaries[metric] ?? .unavailable
    }
}

public enum ClubAnalytics {
    /// Computes immutable summaries from the accepted records already present
    /// in history.  No trajectory model or estimate is run here.
    public static func calculate(shots: [ShotRecord], clubs: [ClubProfile],
                                 scope: PracticeHistoryScope,
                                 clubID: UUID? = nil) -> ClubAnalyticsResult {
        let scoped = shots.filter { shot in
            guard shot.transport == .live else { return false }
            switch scope {
            case .allTime: return true
            case .session(let id): return id != nil && shot.sessionID == id
            }
        }
        let selectedShots = clubID.map { id in scoped.filter { $0.clubID == id } } ?? scoped
        let carryPairs = selectedShots.compactMap { shot -> (UUID, Double)? in
            guard let value = carryValue(from: shot) else { return nil }
            return (shot.id, value)
        }
        let carrySampleShotIDs = carryPairs.map(\.0)
        let carrySamples = carryPairs.map(\.1)
        let metricIDs: [(String, String)] = [
            ("ballSpeed", "metric_1"), ("clubSpeed", "metric_2"),
            ("smashFactor", "metric_3"), ("impactTime", "metric_4"),
            ("spin", "metric_5")
        ]
        var metricSummaries: [String: ClubMetricSummary] = ["carry": summarize(carrySamples)]
        for (name, key) in metricIDs {
            let values = selectedShots.compactMap { validMetricValue($0.measurements.metrics[key]) }
            metricSummaries[name] = summarize(values)
        }

        let activeClubs = clubs.filter { $0.isActive && $0.category != .putter }
            .sorted { $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder }
        let bagRows = activeClubs.map { club in
            let values = scoped.filter { $0.clubID == club.id }.compactMap(carryValue(from:))
            return ClubDistanceRow(id: club.id, club: club, carry: summarize(values))
        }
        // Usable clubs are ordered by descending measured carry. Unavailable
        // clubs stay visible afterward in the user's stable bag order.
        var rows = bagRows.filter { $0.carry.mean != nil }
            .sorted {
                let lhs = $0.carry.mean ?? -.infinity
                let rhs = $1.carry.mean ?? -.infinity
                return lhs == rhs ? $0.id.uuidString < $1.id.uuidString : lhs > rhs
            }
        rows.append(contentsOf: bagRows.filter { $0.carry.mean == nil })
        let usable = rows.indices.filter { rows[$0].carry.mean != nil }
        // Gaps bridge only adjacent usable clubs after distance ordering.
        for index in rows.indices {
            guard let current = rows[index].carry.mean else { continue }
            let next = usable.first(where: { $0 > index }).flatMap { rows[$0].carry.mean }
            let nextClub = usable.first(where: { $0 > index }).map { rows[$0].club }
            rows[index] = ClubDistanceRow(id: rows[index].id, club: rows[index].club,
                                          carry: rows[index].carry,
                                          nextShorterGap: next.map { current - $0 },
                                          nextShorterClub: nextClub)
        }
        return ClubAnalyticsResult(scope: scope, selectedClubID: clubID,
                                   summary: summarize(carrySamples),
                                   carrySamples: carrySamples,
                                   metricSummaries: metricSummaries, bagRows: rows,
                                   carrySampleShotIDs: carrySampleShotIDs)
    }

    private static func validMetricValue(_ metric: MetricValue?) -> Double? {
        guard let metric, metric.present, metric.validity != .invalid,
              metric.validity != .absent, let value = metric.value,
              value.isFinite else { return nil }
        return value
    }

    private static func carryValue(from shot: ShotRecord) -> Double? {
        guard let analysis = shot.trajectoryAnalysis,
              analysis.carryYards.isFinite, analysis.carryYards >= 0 else { return nil }
        return analysis.carryYards
    }

    private static func summarize(_ values: [Double]) -> ClubMetricSummary {
        guard !values.isEmpty else { return .unavailable }
        var mean = 0.0
        var sumSquares = 0.0
        for (offset, value) in values.enumerated() {
            let count = Double(offset + 1)
            let delta = value - mean
            mean += delta / count
            sumSquares += delta * (value - mean)
        }
        let spread = values.count > 1 ? sqrt(max(0, sumSquares / Double(values.count - 1))) : nil
        return ClubMetricSummary(mean: mean, sampleSpread: spread, sampleCount: values.count)
    }
}
