// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct ValidationComparisonValue: Codable, Equatable, Sendable {
    public let metric: ValidationMetric
    public let sourceLabel: String
    public let comparisonUnit: String
    public let referenceOriginal: Double
    public let referenceUnit: String
    public let sensorValue: Double?
    public let sensorUnit: String?
    public let experimentalValue: Double?
    public let experimentalUnit: String?
    public let signedError: Double?
    public let absoluteError: Double?
    public let experimentalSignedError: Double?
    public let experimentalAbsoluteError: Double?
    public let basis: ValidationDistanceBasis
    public let comparable: Bool
    public let reason: String?

    public init(metric: ValidationMetric, sourceLabel: String = "paired", referenceOriginal: Double, referenceUnit: String,
                sensorValue: Double?, sensorUnit: String?, experimentalValue: Double? = nil, experimentalUnit: String? = nil,
                signedError: Double?, absoluteError: Double?, experimentalSignedError: Double? = nil,
                experimentalAbsoluteError: Double? = nil, basis: ValidationDistanceBasis, comparable: Bool,
                reason: String? = nil, comparisonUnit: String? = nil) {
        self.metric = metric; self.sourceLabel = sourceLabel; self.comparisonUnit = comparisonUnit ?? metric.defaultUnit; self.referenceOriginal = referenceOriginal; self.referenceUnit = referenceUnit
        self.sensorValue = sensorValue; self.sensorUnit = sensorUnit; self.experimentalValue = experimentalValue; self.experimentalUnit = experimentalUnit
        self.signedError = signedError; self.absoluteError = absoluteError; self.experimentalSignedError = experimentalSignedError
        self.experimentalAbsoluteError = experimentalAbsoluteError; self.basis = basis; self.comparable = comparable; self.reason = reason
    }
}

public struct ValidationComparisonRow: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let attemptID: UUID
    public let shotID: UUID?
    public let clubID: UUID?
    public let clubName: String?
    public let status: ValidationAttemptStatus
    public let photoCount: Int
    public let values: [ValidationComparisonValue]
    public init(id: UUID = UUID(), attemptID: UUID, shotID: UUID?, clubID: UUID?, clubName: String?, status: ValidationAttemptStatus, photoCount: Int, values: [ValidationComparisonValue]) { self.id = id; self.attemptID = attemptID; self.shotID = shotID; self.clubID = clubID; self.clubName = clubName; self.status = status; self.photoCount = photoCount; self.values = values }
}

public struct ValidationMetricSummary: Codable, Equatable, Sendable {
    public let clubID: UUID?
    public let clubName: String?
    public let metric: ValidationMetric
    public let sourceLabel: String
    public let errorUnit: String
    public let basis: ValidationDistanceBasis
    public let count: Int
    public let meanSignedError: Double?
    public let meanAbsoluteError: Double?
    public init(clubID: UUID?, clubName: String?, metric: ValidationMetric, sourceLabel: String = "sensor", errorUnit: String? = nil, basis: ValidationDistanceBasis, count: Int, meanSignedError: Double?, meanAbsoluteError: Double?) {
        self.clubID = clubID; self.clubName = clubName; self.metric = metric; self.sourceLabel = sourceLabel; self.errorUnit = errorUnit ?? metric.defaultUnit; self.basis = basis; self.count = count; self.meanSignedError = meanSignedError; self.meanAbsoluteError = meanAbsoluteError
    }
}

public struct ValidationComparisonReport: Codable, Equatable, Sendable {
    public let rows: [ValidationComparisonRow]
    public let summaries: [ValidationMetricSummary]
    public let generatedAt: Date
    public init(rows: [ValidationComparisonRow], summaries: [ValidationMetricSummary], generatedAt: Date = Date()) { self.rows = rows; self.summaries = summaries; self.generatedAt = generatedAt }
}

public enum ValidationComparison {
    /// Returns an independently labelled comparison for every available
    /// source. Normal trajectory and selected I/Q variants are never
    /// collapsed by metric or arrival order.
    public static func compare(session: ValidationSession) -> ValidationComparisonReport {
        let rows = session.attempts.sorted { $0.ordinal < $1.ordinal }.map { attempt in
            let values = attempt.referenceValues.filter { reference in
                !attempt.referenceConflicts.contains(where: { $0.metric == reference.metric })
            }.flatMap { reference -> [ValidationComparisonValue] in
                let sensor = attempt.shot?.sensorValues.first { $0.metric == reference.metric }
                let experimental = attempt.shot?.experimentalValues.filter { $0.metric == reference.metric } ?? []
                var result: [ValidationComparisonValue] = []
                if let sensor { result.append(make(reference: reference, observed: sensor, sourceLabel: "sensor:\(sensor.source ?? "unspecified")", session: session, sensor: true)) }
                for value in experimental { result.append(make(reference: reference, observed: value, sourceLabel: value.source ?? "unavailable", session: session, sensor: false)) }
                if result.isEmpty {
                    result.append(ValidationComparisonValue(metric: reference.metric, sourceLabel: "unavailable", referenceOriginal: reference.value,
                                                            referenceUnit: reference.unit, sensorValue: nil, sensorUnit: nil, signedError: nil,
                                                            absoluteError: nil, basis: session.settings.distanceBasis, comparable: false,
                                                            reason: "sensor_and_derived_sources_unavailable"))
                }
                return result
            }
            // A linked attempt is being compared against the current linked
            // shot, so its club attribution must follow that immutable shot
            // context.  The attempt's editable club fields describe a
            // reference-only entry (or its original source) and must not
            // overwrite the linked comparison club after correction.
            let comparisonClubID = attempt.shotID == nil ? attempt.clubID : attempt.shot?.clubID
            let comparisonClubName = attempt.shotID == nil ? attempt.clubName : attempt.shot?.clubName
            return ValidationComparisonRow(attemptID: attempt.id, shotID: attempt.shotID, clubID: comparisonClubID,
                                           clubName: comparisonClubName, status: attempt.status,
                                           photoCount: attempt.photos.count, values: values)
        }
        var grouped: [SummaryKey: [Double]] = [:]
        for row in rows {
            for value in row.values where value.comparable {
                let error = value.sourceLabel.hasPrefix("sensor:") ? value.signedError : value.experimentalSignedError
                if let error { grouped[SummaryKey(clubID: row.clubID, clubName: row.clubName, metric: value.metric, sourceLabel: value.sourceLabel, basis: value.basis), default: []].append(error) }
            }
        }
        let summaries = grouped.keys.sorted(by: SummaryKey.sort).compactMap { key -> ValidationMetricSummary? in
            guard let errors = grouped[key], !errors.isEmpty else { return nil }
            return ValidationMetricSummary(clubID: key.clubID, clubName: key.clubName, metric: key.metric, sourceLabel: key.sourceLabel,
                                           errorUnit: key.metric.defaultUnit, basis: key.basis, count: errors.count, meanSignedError: errors.reduce(0, +) / Double(errors.count),
                                           meanAbsoluteError: errors.map(Swift.abs).reduce(0, +) / Double(errors.count))
        }
        return ValidationComparisonReport(rows: rows, summaries: summaries)
    }

    private static func make(reference: ValidationMetricValue, observed: ValidationMetricValue, sourceLabel: String,
                             session: ValidationSession, sensor: Bool) -> ValidationComparisonValue {
        let convertedReference = convert(reference.value, unit: reference.unit, metric: reference.metric)
        let convertedObserved = compatible(reference, observed, session: session) ? convert(observed.value, unit: observed.unit, metric: reference.metric) : nil
        let error = convertedReference.flatMap { ref in convertedObserved.map { $0 - ref } }
        return ValidationComparisonValue(metric: reference.metric, sourceLabel: sourceLabel, referenceOriginal: reference.value, referenceUnit: reference.unit,
                                         sensorValue: sensor ? observed.value : nil, sensorUnit: sensor ? observed.unit : nil,
                                         experimentalValue: sensor ? nil : observed.value, experimentalUnit: sensor ? nil : observed.unit,
                                         signedError: sensor ? error : nil, absoluteError: sensor ? error.map(Swift.abs) : nil,
                                         experimentalSignedError: sensor ? nil : error, experimentalAbsoluteError: sensor ? nil : error.map(Swift.abs),
                                         basis: session.settings.distanceBasis, comparable: error != nil, reason: error == nil ? "unit_or_definition_mismatch" : nil)
    }

    public static func convert(_ value: Double, unit: String, metric: ValidationMetric) -> Double? {
        guard value.isFinite, ValidationMetricValue.isMeaningful(value, metric: metric) else { return nil }
        let normalized = unit.lowercased().replacingOccurrences(of: " ", with: "")
        if metric.isSpeed {
            switch normalized { case "mph", "mi/h": return value; case "km/h", "kmh", "kph": return value * 0.621371192237334; case "m/s", "mps": return value * 2.2369362920544; default: return nil }
        }
        if metric.isDistance {
            switch normalized { case "yd", "yds", "yard", "yards": return value; case "m", "meter", "meters": return value * 1.0936132983377078; case "ft", "feet", "foot": return value / 3.0; default: return nil }
        }
        if metric == .spin { return ["rpm", "rev/min", "revolutionsperminute"].contains(normalized) ? value : nil }
        if metric == .hangTime { return ["s", "sec", "seconds"].contains(normalized) ? value : nil }
        if metric == .verticalLaunch || metric == .landingAngle { return ["°", "deg", "degree", "degrees"].contains(normalized) ? value : nil }
        return nil
    }

    private static func compatible(_ reference: ValidationMetricValue, _ observed: ValidationMetricValue, session: ValidationSession) -> Bool {
        guard reference.metric == observed.metric, convert(reference.value, unit: reference.unit, metric: reference.metric) != nil,
              convert(observed.value, unit: observed.unit, metric: observed.metric) != nil else { return false }
        if reference.metric == .carry && session.settings.distanceBasis == .total { return false }
        if reference.metric == .total && session.settings.distanceBasis != .total { return false }
        return true
    }
    private struct SummaryKey: Hashable {
        let clubID: UUID?; let clubName: String?; let metric: ValidationMetric; let sourceLabel: String; let basis: ValidationDistanceBasis
        static func sort(_ lhs: Self, _ rhs: Self) -> Bool {
            let left = "\(lhs.clubName ?? "")|\(lhs.metric.rawValue)|\(lhs.sourceLabel)"; let right = "\(rhs.clubName ?? "")|\(rhs.metric.rawValue)|\(rhs.sourceLabel)"
            return left == right ? lhs.basis.rawValue < rhs.basis.rawValue : left < right
        }
    }
}
