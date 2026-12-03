// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum CSVFieldSerializer {
    /// Escapes a field according to RFC 4180 and protects user-entered text
    /// that spreadsheet applications would otherwise interpret as a formula.
    /// Stored values are never changed; safeguarding exists only in the export.
    public static func field(_ value: String?) -> String {
        guard var value else { return "" }
        if isSpreadsheetExpression(value) { value = "'" + value }
        if value.contains(",") || value.contains("\"") || value.contains("\r") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    public static func numeric(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.10g", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    public static func integer(_ value: Int?) -> String { value.map(String.init) ?? "" }
    public static func unsigned(_ value: UInt64?) -> String { value.map(String.init) ?? "" }
    public static func boolean(_ value: Bool?) -> String {
        value.map { $0 ? "true" : "false" } ?? ""
    }

    private static func isSpreadsheetExpression(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first else { return false }
        let dangerous: Set<UnicodeScalar> = ["=", "+", "-", "@"]
        if dangerous.contains(first) { return true }
        if first.value < 0x20 { return true }
        let trimmed = value.drop { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" }
        guard let effective = trimmed.unicodeScalars.first else { return false }
        return dangerous.contains(effective)
    }
}

private enum CSVExportFormat {
    static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func row(_ values: [String]) -> String { values.joined(separator: ",") }
}

public enum ShotCSVExporter {
    private static let rawMetricIDs = Array(1...6)
    private static let rawMetricFields = ["value", "unit", "source", "kind", "validity", "reason", "confidence", "present"]

    public static let header: [String] = {
        var result = [
            "shot_id", "session_id", "captured_at", "device_id", "device_sequence", "transport",
            "club_id", "club_name", "ball_speed_mph", "club_speed_mph", "smash_factor",
            "impact_time_us", "spin_rpm"
        ]
        for id in rawMetricIDs {
            result.append(contentsOf: rawMetricFields.map { "metric_\(id)_\($0)" })
        }
        result.append(contentsOf: [
            "carry_yards", "carry_unit", "carry_source", "carry_kind", "carry_validity",
            "carry_reason", "carry_confidence", "carry_present",
            "vertical_launch_degrees", "vertical_launch_unit", "vertical_launch_source",
            "vertical_launch_model_version", "vertical_launch_confidence", "vertical_launch_geometry_revision",
            "trajectory_model_version", "trajectory_calculated_at", "trajectory_carry_yards",
            "trajectory_rollout_yards", "trajectory_total_yards", "trajectory_apex_yards",
            "trajectory_flight_time_seconds", "trajectory_landing_speed_mph", "trajectory_landing_angle_degrees",
            "trajectory_confidence", "trajectory_assumptions", "trajectory_surface",
            "trajectory_air_density", "trajectory_gravity", "trajectory_wind_x", "trajectory_wind_y",
            "trajectory_wind_z", "firmware_version", "processor_provenance", "protocol_version", "simulation_scenario",
            "profile_schema_version", "profile_geometry_provenance", "profile_geometry_revision",
            "profile_radar_height_m", "profile_ball_center_height_m", "profile_nominal_range_m",
            "profile_minimum_range_m", "profile_maximum_range_m", "profile_mount_pitch_degrees",
            "profile_air_density", "profile_gravity", "profile_wind_x", "profile_wind_y", "profile_wind_z",
            "launch_evidence_issue", "spin_input", "speed_pair_quality", "speed_pair_ratio", "speed_pair_reason",
            "fallback_enabled", "fallback_model", "fallback_source", "fallback_reference_revision", "fallback_assumed_angle_degrees", "fallback_confidence", "fallback_trigger_reason"
        ])
        return result
    }()

    public static func csv(shots: [ShotRecord], sessions: [PracticeSession],
                           clubs: [ClubProfile]) -> String {
        let sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let clubMap = Dictionary(uniqueKeysWithValues: clubs.map { ($0.id, $0) })
        let sorted = shots.sorted {
            if $0.capturedAt != $1.capturedAt { return $0.capturedAt < $1.capturedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        var rows = [CSVExportFormat.row(header)]
        rows.reserveCapacity(sorted.count + 1)
        for shot in sorted {
            let rawMetrics = rawMetricIDs.map { metric(shot, key: "metric_\($0)") }
            let carryMetric = carryMetric(for: shot)
            let launch = shot.verticalLaunchEstimate ?? shot.trajectoryAnalysis?.verticalLaunchEstimate
            let trajectory = shot.trajectoryAnalysis
            let profile = shot.analysisProfile ?? .legacy
            let geometry = profile.geometry
            let environment = profile.environment
            let values: [String] = [
                CSVFieldSerializer.field(shot.id.uuidString),
                CSVFieldSerializer.field(shot.sessionID.flatMap { sessionMap[$0]?.id.uuidString ?? $0.uuidString }),
                CSVFieldSerializer.field(CSVExportFormat.iso8601.string(from: shot.capturedAt)),
                CSVFieldSerializer.field(shot.deviceID),
                CSVFieldSerializer.unsigned(UInt64(shot.deviceSequence)),
                CSVFieldSerializer.field(shot.transport.rawValue),
                CSVFieldSerializer.field(shot.clubID?.uuidString),
                CSVFieldSerializer.field(shot.clubID.flatMap { clubMap[$0]?.displayName ?? shot.analysisClubSnapshot?.displayName }),
                // Compact aliases preserve the original export columns;
                // metric_N_* fields below carry each raw value's state.
                CSVFieldSerializer.numeric(metric(shot, key: "metric_1")?.value),
                CSVFieldSerializer.numeric(metric(shot, key: "metric_2")?.value),
                CSVFieldSerializer.numeric(metric(shot, key: "metric_3")?.value),
                CSVFieldSerializer.numeric(metric(shot, key: "metric_4")?.value),
                CSVFieldSerializer.numeric(metric(shot, key: "metric_5")?.value)
            ] + rawMetrics.flatMap(metricFields) + [
                CSVFieldSerializer.numeric(carryMetric.value),
                CSVFieldSerializer.field(carryMetric.unit),
                CSVFieldSerializer.field(carryMetric.source),
                CSVFieldSerializer.field(carryMetric.kind),
                CSVFieldSerializer.field(carryMetric.validity),
                CSVFieldSerializer.field(carryMetric.reason),
                CSVFieldSerializer.numeric(carryMetric.confidence),
                CSVFieldSerializer.boolean(carryMetric.present),
                CSVFieldSerializer.numeric(launch?.degrees),
                CSVFieldSerializer.field(launch.map { _ in "°" }),
                CSVFieldSerializer.field(launch?.source.rawValue),
                CSVFieldSerializer.field(launch?.modelVersion),
                CSVFieldSerializer.numeric(launch?.confidence),
                CSVFieldSerializer.integer(launch?.geometryRevision),
                CSVFieldSerializer.field(trajectory?.modelVersion),
                CSVFieldSerializer.field(trajectory.map { CSVExportFormat.iso8601.string(from: $0.calculatedAt) }),
                CSVFieldSerializer.numeric(trajectory?.carryYards),
                CSVFieldSerializer.numeric(trajectory?.rolloutYards),
                CSVFieldSerializer.numeric(trajectory?.totalYards),
                CSVFieldSerializer.numeric(trajectory?.apexYards),
                CSVFieldSerializer.numeric(trajectory?.flightTimeSeconds),
                CSVFieldSerializer.numeric(trajectory?.landingSpeedMPH),
                CSVFieldSerializer.numeric(trajectory?.landingAngleDegrees),
                CSVFieldSerializer.numeric(trajectory?.confidence),
                CSVFieldSerializer.field(trajectory.map { $0.assumptions.map(\.rawValue).joined(separator: "|") }),
                CSVFieldSerializer.field(trajectory?.surface?.rawValue),
                CSVFieldSerializer.numeric(trajectory?.environment?.airDensityKilogramsPerCubicMeter),
                CSVFieldSerializer.numeric(trajectory?.environment?.gravityMetersPerSecondSquared),
                CSVFieldSerializer.numeric(trajectory?.environment?.windVelocityMetersPerSecond.x),
                CSVFieldSerializer.numeric(trajectory?.environment?.windVelocityMetersPerSecond.y),
                CSVFieldSerializer.numeric(trajectory?.environment?.windVelocityMetersPerSecond.z),
                CSVFieldSerializer.field(shot.firmwareVersion),
                CSVFieldSerializer.field(shot.processorProvenance),
                CSVFieldSerializer.field(shot.protocolVersion),
                CSVFieldSerializer.field(shot.simulationScenarioID),
                CSVFieldSerializer.integer(profile.schemaVersion),
                CSVFieldSerializer.field(profile.geometryProvenance.rawValue),
                CSVFieldSerializer.integer(geometry.geometryRevision),
                CSVFieldSerializer.numeric(geometry.radarHeightMeters), CSVFieldSerializer.numeric(geometry.launchHeightMeters),
                CSVFieldSerializer.numeric(geometry.nominalRangeMeters), CSVFieldSerializer.numeric(geometry.minimumRangeMeters),
                CSVFieldSerializer.numeric(geometry.maximumRangeMeters), CSVFieldSerializer.numeric(geometry.mountPitchDegrees),
                CSVFieldSerializer.numeric(environment.airDensityKilogramsPerCubicMeter),
                CSVFieldSerializer.numeric(environment.gravityMetersPerSecondSquared),
                CSVFieldSerializer.numeric(environment.windVelocityMetersPerSecond.x),
                CSVFieldSerializer.numeric(environment.windVelocityMetersPerSecond.y),
                CSVFieldSerializer.numeric(environment.windVelocityMetersPerSecond.z),
                CSVFieldSerializer.field(shot.launchEvidenceIssue?.rawValue ?? (shot.launchEvidence == nil ? "missing" : nil)),
                CSVFieldSerializer.field(SensorSpinContract.qualify(shot.measurements.metrics["metric_5"]) != nil ? "sensor_derived" : "club_prior_if_calculated"),
                CSVFieldSerializer.field(SpeedAssociationQuality.assess(shot.measurements.metrics).rawValue),
                CSVFieldSerializer.numeric(SpeedAssociationQuality.ratio(shot.measurements.metrics)),
                CSVFieldSerializer.field(SpeedAssociationQuality.assess(shot.measurements.metrics) == .outsideTypicalRange ? "above_typical_1_5" : nil),
                CSVFieldSerializer.boolean(profile.fallbackEnabled), CSVFieldSerializer.field(shot.carryFallbackEstimate?.modelVersion),
                CSVFieldSerializer.field(shot.carryFallbackEstimate?.source), CSVFieldSerializer.field(shot.carryFallbackEstimate?.referenceRevision),
                CSVFieldSerializer.numeric(shot.carryFallbackEstimate?.assumedVerticalLaunchDegrees), CSVFieldSerializer.numeric(shot.carryFallbackEstimate?.confidence),
                CSVFieldSerializer.field(shot.carryFallbackEstimate?.triggerReason)
            ]
            rows.append(CSVExportFormat.row(values))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    private struct ExportMetric {
        let value: Double?
        let unit: String?
        let source: String?
        let kind: String?
        let validity: String?
        let reason: String?
        let confidence: Double?
        let present: Bool?

        init(value: Double?, unit: String? = nil, source: String? = nil,
             kind: String?, validity: String?, reason: String?, confidence: Double?,
             present: Bool? = nil) {
            self.value = value; self.unit = unit; self.source = source
            self.kind = kind; self.validity = validity; self.reason = reason
            self.confidence = confidence; self.present = present
        }
    }

    private static func metric(_ shot: ShotRecord, key: String) -> ExportMetric? {
        guard let value = shot.measurements.metrics[key] else { return nil }
        return ExportMetric(value: value.value, unit: value.unit, source: value.source,
                            kind: value.kind, validity: value.validity.rawValue,
                            reason: value.reason, confidence: value.confidence.map(Double.init),
                            present: value.present)
    }

    private static func carryMetric(for shot: ShotRecord) -> ExportMetric {
        if let analysis = shot.trajectoryAnalysis,
           analysis.carryYards.isFinite, analysis.carryYards >= 0 {
            return ExportMetric(value: analysis.carryYards, unit: "yd", source: "trajectory",
                                kind: "DERIVED", validity: "estimated",
                                reason: analysis.modelVersion, confidence: analysis.confidence,
                                present: true)
        }
        if let fallback = shot.carryFallbackEstimate, fallback.carryYards.isFinite, fallback.carryYards >= 0 {
            return ExportMetric(value: fallback.carryYards, unit: "yd", source: fallback.source,
                                kind: "DERIVED", validity: "estimated", reason: fallback.modelVersion,
                                confidence: fallback.confidence, present: true)
        }
        return ExportMetric(value: nil, unit: "yd", source: "trajectory", kind: "DERIVED",
                            validity: "absent", reason: "not_available", confidence: nil,
                            present: false)
    }

    private static func metricFields(_ metric: ExportMetric?) -> [String] {
        guard let metric else { return Array(repeating: "", count: rawMetricFields.count) }
        return [
            CSVFieldSerializer.numeric(metric.value),
            CSVFieldSerializer.field(metric.unit),
            CSVFieldSerializer.field(metric.source),
            CSVFieldSerializer.field(metric.kind),
            CSVFieldSerializer.field(metric.validity),
            CSVFieldSerializer.field(metric.reason),
            CSVFieldSerializer.numeric(metric.confidence),
            CSVFieldSerializer.boolean(metric.present)
        ]
    }
}

public enum DiagnosticCSVExporter {
    private static let snapshotFields = [
        "snapshot_state", "snapshot_status", "snapshot_protocol_version", "snapshot_transport",
        "snapshot_connected", "snapshot_bonded", "snapshot_ble_discovered", "snapshot_ble_required",
        "snapshot_notifications", "snapshot_required_notifications", "snapshot_tx_frames",
        "snapshot_rx_messages", "snapshot_decoded_messages", "snapshot_accepted_shots",
        "snapshot_last_protocol_error", "snapshot_last_configuration_error", "snapshot_shot_count",
        "snapshot_protocol_record_count", "snapshot_transport_record_count", "snapshot_ble_error_count",
        "snapshot_subscription_event_count", "snapshot_app_version", "snapshot_app_build",
        "persistence_stage", "persistence_reason", "persistence_pending_count",
        "repair_original_shot_count", "repair_session_count", "repair_provenance",
        "current_profile_provenance", "current_profile_revision", "current_radar_height_m", "current_ball_height_m",
        "current_nominal_range_m", "current_min_range_m", "current_max_range_m"
    ]
    private static let metricFields = ["shot_sequence", "shot_device_timestamp_us", "metric_id", "metric_value", "metric_unit", "metric_status", "metric_source", "metric_kind", "metric_validity", "metric_reason", "metric_confidence", "metric_present", "shot_profile_provenance", "shot_profile_revision", "shot_processor_provenance", "shot_radar_height_m", "shot_nominal_range_m", "shot_launch_evidence_issue", "shot_speed_pair_quality", "shot_speed_pair_ratio", "shot_speed_pair_reason"]
    private static let errorFields = ["error_operation", "error_domain", "error_code"]
    private static let rawFields = ["raw_id", "raw_device_id", "raw_sequence", "raw_device_timestamp_us", "raw_bytes", "raw_i_count", "raw_q_count", "raw_sz_count", "raw_crc32", "fallback_enabled", "fallback_carry_yards", "fallback_model", "fallback_source", "fallback_reference_revision", "fallback_assumed_angle_degrees", "fallback_confidence", "fallback_trigger_reason"]
    public static let header = [
        "event_id", "timestamp", "level", "direction", "purpose", "byte_count", "redacted",
        "summary", "channel", "fragment_index", "fragment_count", "payload_hex", "row_type"
    ] + snapshotFields + metricFields + errorFields + rawFields

    public static func csv(logs: [DiagnosticLogRecord], completeSnapshot: Data? = nil, rawRecords: [RawCaptureRecord] = []) -> String {
        let sorted = logs.sorted {
            if $0.timestampUS != $1.timestampUS { return $0.timestampUS < $1.timestampUS }
            return $0.id.uuidString < $1.id.uuidString
        }
        var rows = [CSVExportFormat.row(header)]
        var fallbackRows: [(Int, [String])] = []
        for log in sorted {
            let timestamp = Date(timeIntervalSince1970: Double(log.timestampUS) / 1_000_000)
            rows.append(CSVExportFormat.row([
                CSVFieldSerializer.field(log.id.uuidString),
                CSVFieldSerializer.field(CSVExportFormat.iso8601.string(from: timestamp)),
                CSVFieldSerializer.field(log.level),
                CSVFieldSerializer.field(log.direction),
                CSVFieldSerializer.field(log.purpose),
                CSVFieldSerializer.integer(log.byteCount),
                CSVFieldSerializer.field(log.redacted ? "true" : "false"),
                CSVFieldSerializer.field(log.summary),
                CSVFieldSerializer.integer(log.channel.map(Int.init)),
                CSVFieldSerializer.integer(log.fragmentIndex.map(Int.init)),
                CSVFieldSerializer.integer(log.fragmentCount.map(Int.init)),
                CSVFieldSerializer.field(log.redacted ? nil : log.payloadHex),
                "log"
            ] + Array(repeating: "", count: snapshotFields.count + metricFields.count + errorFields.count)))
        }
        if let completeSnapshot,
           let snapshot = try? JSONDecoder().decode(DiagnosticsSnapshot.self, from: completeSnapshot) {
            rows.append(CSVExportFormat.row(snapshotRow(snapshot) + Array(repeating: "", count: metricFields.count + errorFields.count)))
            for shot in snapshot.shots {
                for metric in shot.metrics {
                    let prefix = ["", "", "", "", "decoded shot metric", "", "true", "", "", "", "", "", "shot_metric"]
                    let fields = [CSVFieldSerializer.unsigned(UInt64(shot.sequence)),
                                  CSVFieldSerializer.unsigned(shot.timestampUS),
                                  CSVFieldSerializer.unsigned(UInt64(metric.id)),
                                  CSVFieldSerializer.numeric(metric.value),
                                  CSVFieldSerializer.field(metric.unit),
                                  CSVFieldSerializer.field(metric.status),
                                  CSVFieldSerializer.field(metric.source), CSVFieldSerializer.field(metric.kind),
                                  CSVFieldSerializer.field(metric.validity), CSVFieldSerializer.field(metric.reason),
                                  CSVFieldSerializer.numeric(metric.confidence.map(Double.init)),
                                  CSVFieldSerializer.boolean(metric.present),
                                  CSVFieldSerializer.field(shot.analysisProfile?.geometryProvenance.rawValue),
                                  CSVFieldSerializer.integer(shot.analysisProfile?.geometry.geometryRevision),
                                  CSVFieldSerializer.field(shot.processorProvenance),
                                  CSVFieldSerializer.numeric(shot.analysisProfile?.geometry.radarHeightMeters),
                                  CSVFieldSerializer.numeric(shot.analysisProfile?.geometry.nominalRangeMeters),
                                  CSVFieldSerializer.field(shot.launchEvidenceIssue),
                                  CSVFieldSerializer.field(shot.speedPairQuality?.rawValue),
                                  CSVFieldSerializer.numeric(shot.speedPairRatio),
                                  CSVFieldSerializer.field(shot.speedPairQuality == .outsideTypicalRange ? "above_typical_1_5" : nil)]
                    rows.append(CSVExportFormat.row(prefix + Array(repeating: "", count: snapshotFields.count) + fields + Array(repeating: "", count: errorFields.count)))
                }
                if let fallback = shot.carryFallbackEstimate {
                    let prefix = ["", "", "", "", "fallback carry estimate", "", "true", "", "", "", "", "", "fallback_estimate"]
                    let fields = ["", "", CSVFieldSerializer.unsigned(UInt64(shot.sequence)), CSVFieldSerializer.unsigned(shot.timestampUS), "", "", "", "", ""] + [CSVFieldSerializer.boolean(shot.analysisProfile?.fallbackEnabled),
                        CSVFieldSerializer.numeric(fallback.carryYards), CSVFieldSerializer.field(fallback.modelVersion), CSVFieldSerializer.field(fallback.source),
                        CSVFieldSerializer.field(fallback.referenceRevision), CSVFieldSerializer.numeric(fallback.assumedVerticalLaunchDegrees),
                        CSVFieldSerializer.numeric(fallback.confidence), CSVFieldSerializer.field(fallback.triggerReason)]
                    // Add this row after the common empty-column extension below.
                    rows.append(CSVExportFormat.row(prefix + Array(repeating: "", count: snapshotFields.count + metricFields.count + errorFields.count)))
                    fallbackRows.append((rows.count - 1, fields))
                }
            }
            for error in snapshot.bleErrors {
                let timestamp = Date(timeIntervalSince1970: Double(error.timestampUS) / 1_000_000)
                let prefix = ["", CSVFieldSerializer.field(CSVExportFormat.iso8601.string(from: timestamp)),
                              "error", "", "BLE error", "", "true", "",
                              CSVFieldSerializer.integer(error.channel.map(Int.init)), "", "", "", "ble_error"]
                let fields = [CSVFieldSerializer.field(error.operation), CSVFieldSerializer.field(error.domain),
                              CSVFieldSerializer.integer(error.code)]
                rows.append(CSVExportFormat.row(prefix + Array(repeating: "", count: snapshotFields.count + metricFields.count) + fields))
            }
        }
        for index in 1..<rows.count { rows[index] += String(repeating: ",", count: rawFields.count) }
        for (index, fields) in fallbackRows {
            rows[index] = String(rows[index].dropLast(rawFields.count)) + "," + CSVExportFormat.row(fields)
        }
        for record in rawRecords {
            let prefix = ["", "", "", "", "raw capture summary", "", "true", "", "", "", "", "", "raw_capture_summary"]
            let metadata = record.metadata
            let fields = [CSVFieldSerializer.field(record.id.uuidString), CSVFieldSerializer.field(record.identity.deviceID),
                          CSVFieldSerializer.unsigned(UInt64(record.identity.sequence)), CSVFieldSerializer.unsigned(record.identity.completedAtUS),
                          CSVFieldSerializer.integer(metadata.byteCount), CSVFieldSerializer.integer(metadata.iCount),
                          CSVFieldSerializer.integer(metadata.qCount), CSVFieldSerializer.integer(metadata.szCount),
                          CSVFieldSerializer.unsigned(UInt64(metadata.crc32))] + Array(repeating: "", count: rawFields.count - 9)
            rows.append(CSVExportFormat.row(prefix + Array(repeating: "", count: snapshotFields.count + metricFields.count + errorFields.count) + fields))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    private static func snapshotRow(_ snapshot: DiagnosticsSnapshot) -> [String] {
        let health = snapshot.bleHealth
        let counters = snapshot.counters
        return [
            "", CSVFieldSerializer.field(snapshot.generatedAt), "snapshot",
            CSVFieldSerializer.field(snapshot.transport.rawValue), "diagnostic snapshot", "", "true",
            CSVFieldSerializer.field(snapshot.status), "", "", "", "", "snapshot",
            CSVFieldSerializer.field(snapshot.state.rawValue),
            CSVFieldSerializer.field(snapshot.status),
            CSVFieldSerializer.field(snapshot.protocolVersion),
            CSVFieldSerializer.field(snapshot.transport.rawValue),
            CSVFieldSerializer.boolean(snapshot.connected),
            CSVFieldSerializer.boolean(snapshot.bonded),
            CSVFieldSerializer.integer(health.discovered),
            CSVFieldSerializer.integer(health.required),
            CSVFieldSerializer.integer(health.notifications),
            CSVFieldSerializer.integer(health.requiredNotifications),
            CSVFieldSerializer.unsigned(UInt64(counters.transportTXFrames)),
            CSVFieldSerializer.unsigned(UInt64(counters.rxMessages)),
            CSVFieldSerializer.unsigned(UInt64(counters.decodedMessages)),
            CSVFieldSerializer.unsigned(UInt64(counters.acceptedShots)),
            CSVFieldSerializer.field(snapshot.lastProtocolError),
            CSVFieldSerializer.field(snapshot.lastConfigurationError),
            CSVFieldSerializer.integer(snapshot.shots.count),
            CSVFieldSerializer.integer(snapshot.protocolRecords.count),
            CSVFieldSerializer.integer(snapshot.transportRecords.count),
            CSVFieldSerializer.integer(snapshot.bleErrors.count),
            CSVFieldSerializer.integer(snapshot.subscriptionEvents.count),
            CSVFieldSerializer.field(snapshot.appVersion),
            CSVFieldSerializer.field(snapshot.appBuild),
            CSVFieldSerializer.field(snapshot.persistence?.stage),
            CSVFieldSerializer.field(snapshot.persistence?.reason),
            CSVFieldSerializer.integer(snapshot.persistence?.pendingCount),
            CSVFieldSerializer.integer(snapshot.historyRepair?.originalShotCount),
            CSVFieldSerializer.integer(snapshot.historyRepair?.repairedSessionCount),
            CSVFieldSerializer.field(snapshot.historyRepair?.provenance),
            CSVFieldSerializer.field(snapshot.analysisProfile?.geometryProvenance.rawValue),
            CSVFieldSerializer.integer(snapshot.analysisProfile?.geometry.geometryRevision),
            CSVFieldSerializer.numeric(snapshot.analysisProfile?.geometry.radarHeightMeters),
            CSVFieldSerializer.numeric(snapshot.analysisProfile?.geometry.launchHeightMeters),
            CSVFieldSerializer.numeric(snapshot.analysisProfile?.geometry.nominalRangeMeters),
            CSVFieldSerializer.numeric(snapshot.analysisProfile?.geometry.minimumRangeMeters),
            CSVFieldSerializer.numeric(snapshot.analysisProfile?.geometry.maximumRangeMeters)
        ]
    }
}
