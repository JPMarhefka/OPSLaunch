import XCTest
@testable import OPSLaunchCore

final class CSVExportTests: XCTestCase {
    func testShotCSVIsDeterministicAndEscapesLiteralText() {
        let club = ClubProfile(displayName: "7, \"Iron\"\n=FORMULA", category: .iron, sortOrder: 0)
        let session = PracticeSession(id: UUID(), deviceID: "radar,one", transport: .live,
                                      startedAt: Date(timeIntervalSince1970: 0), lastAcceptedAt: Date(timeIntervalSince1970: 1))
        let shot = ShotRecord(deviceID: "radar,one", deviceSequence: 1, capturedAt: Date(timeIntervalSince1970: 1),
                              sessionID: session.id, clubID: club.id, analysisClubSnapshot: club,
                              measurements: ShotMeasurements(metrics: [
                                  "metric_1": MetricValue(value: 120, unit: "mph", source: "radar", validity: .valid)
                              ]), firmwareVersion: "1.0", protocolVersion: "OP/1.0")
        let csv = ShotCSVExporter.csv(shots: [shot], sessions: [session], clubs: [club])
        XCTAssertTrue(csv.hasPrefix("shot_id,session_id,captured_at"))
        XCTAssertTrue(csv.contains("\"7, \"\"Iron\"\"\n=FORMULA\""))
        XCTAssertTrue(csv.contains("radar,one") == false || csv.contains("\"radar,one\""))
        XCTAssertTrue(csv == ShotCSVExporter.csv(shots: [shot], sessions: [session], clubs: [club]))
    }

    func testDiagnosticCSVRedactsPayloadAndUsesStableRows() {
        let log = DiagnosticLogRecord(timestampUS: 1_000_000, direction: "rx", purpose: "test, event",
                                      byteCount: 4, redacted: true, summary: "payload\nredacted", payloadHex: "deadbeef")
        let csv = DiagnosticCSVExporter.csv(logs: [log])
        XCTAssertTrue(csv.contains("event_id,timestamp,level"))
        XCTAssertTrue(csv.contains("\"test, event\""))
        XCTAssertFalse(csv.contains("deadbeef"))
    }

    func testShotCSVExportsRawStatesAndLaunchTrajectoryProvenance() {
        var shot = ShotRecord(
            deviceID: "radar", deviceSequence: 7,
            measurements: ShotMeasurements(metrics: [
                "metric_1": MetricValue(value: 170, unit: "mph", source: "radar",
                                         validity: .invalid, reason: "clipped", confidence: 0.2,
                                         kind: "MEASURED", present: true),
                "metric_2": MetricValue(value: 115, unit: "mph", source: "radar",
                                         validity: .valid, confidence: 0.9, kind: "MEASURED")
            ]), firmwareVersion: "2.0", protocolVersion: "OP/1.0")
        shot.verticalLaunchEstimate = VerticalLaunchEstimate(
            degrees: 14.5, confidence: 0.81, source: .opsGroundReflection,
            modelVersion: "launch-v2", geometryRevision: 3)
        shot.trajectoryAnalysis = TrajectoryAnalysis(
            modelVersion: "trajectory-v4", calculatedAt: Date(timeIntervalSince1970: 5),
            carryYards: 151.2, rolloutYards: 4.5, totalYards: 155.7,
            apexYards: 31.0, flightTimeSeconds: 5.2, landingSpeedMPH: 42,
            landingAngleDegrees: 39, confidence: 0.77,
            assumptions: [.standardAtmosphere, .clubTypicalSpin], environment: .standard)

        let csv = ShotCSVExporter.csv(shots: [shot], sessions: [], clubs: [])
        XCTAssertTrue(csv.contains("metric_1_unit"))
        XCTAssertTrue(csv.contains("metric_1_source"))
        XCTAssertTrue(csv.contains("metric_1_validity"))
        XCTAssertTrue(csv.contains("170,mph,radar,MEASURED,invalid,clipped"))
        XCTAssertTrue(csv.contains(",true,"))
        XCTAssertTrue(csv.contains("vertical_launch_degrees"))
        XCTAssertTrue(csv.contains("14.5,°,opsGroundReflection,launch-v2,0.81,3"))
        XCTAssertTrue(csv.contains("trajectory-v4"))
        XCTAssertTrue(csv.contains("standardAtmosphere|clubTypicalSpin"))
    }

    func testDiagnosticCSVIncludesRedactedSnapshotCountersAndReasons() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-13T21:30:00.000Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4,
                                           requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 20, rxMessages: 5,
                                          decodedMessages: 3, acceptedShots: 2),
            lastProtocolError: "clipped metric", lastConfigurationError: nil,
            shots: [], protocolRecords: [], transportRecords: [], appVersion: "0.1.20",
            appBuild: "21")
        let data = try JSONEncoder().encode(snapshot)
        let log = DiagnosticLogRecord(timestampUS: 1, direction: "tx-maintenance-redacted",
                                      purpose: "credentials", byteCount: 18, redacted: true,
                                      summary: "Credentials redacted", payloadHex: "secret")
        let csv = DiagnosticCSVExporter.csv(logs: [log], completeSnapshot: data)

        XCTAssertTrue(csv.contains("row_type"))
        XCTAssertTrue(csv.contains("snapshot_tx_frames"))
        XCTAssertTrue(csv.contains("20,5,3,2"))
        XCTAssertTrue(csv.contains("clipped metric"))
        XCTAssertTrue(csv.contains("2026-10-13T21:30:00.000Z"))
        XCTAssertFalse(csv.contains("secret"))
    }
    func testDiagnosticCSVIncludesDecodedShotMetricsWithUniformColumns() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-27T20:12:27Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4,
                                           requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1, acceptedShots: 1),
            lastProtocolError: nil, lastConfigurationError: nil,
            shots: [DiagnosticShotRecord(sequence: 7, timestampUS: 232631965,
                metrics: [DiagnosticMetricRecord(id: 1, value: 199.28, unit: "mph", status: "Derived"),
                          DiagnosticMetricRecord(id: 5, value: nil, unit: "rpm", status: "Not available")])],
            protocolRecords: [], transportRecords: [])
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: try JSONEncoder().encode(snapshot))
        let rows = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }.map { $0.components(separatedBy: ",") }
        let header = try XCTUnwrap(rows.first)
        XCTAssertTrue(rows.allSatisfy { $0.count == header.count })
        let type = try XCTUnwrap(header.firstIndex(of: "row_type"))
        let sequence = try XCTUnwrap(header.firstIndex(of: "shot_sequence"))
        let metric = try XCTUnwrap(header.firstIndex(of: "metric_id"))
        let value = try XCTUnwrap(header.firstIndex(of: "metric_value"))
        let metricRows = rows.filter { $0[type] == "shot_metric" }
        XCTAssertEqual(metricRows.count, 2)
        XCTAssertEqual(metricRows.first?[sequence], "7")
        XCTAssertEqual(metricRows.first?[metric], "1")
        XCTAssertEqual(metricRows.first?[value], "199.28")
        XCTAssertEqual(metricRows.last?[value], "")
    }

    func testDiagnosticCSVIncludesPersistenceErrorEvidence() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-27T20:12:27Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4,
                                           requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1, acceptedShots: 1),
            lastProtocolError: nil, lastConfigurationError: nil, shots: [], protocolRecords: [], transportRecords: [])
        let encoded = try JSONEncoder().encode(snapshot)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["persistence"] = ["stage": "encoding", "reason": "nonfinite_value", "pending_count": 16]
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: try JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(csv.contains("persistence_stage"))
        XCTAssertTrue(csv.contains("encoding,nonfinite_value,16"))
    }

    func testDiagnosticCSVIncludesMetricProvenance() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-27T20:12:27Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4,
                                           requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1, acceptedShots: 1),
            lastProtocolError: nil, lastConfigurationError: nil,
            shots: [DiagnosticShotRecord(sequence: 7, timestampUS: 1, metrics: [DiagnosticMetricRecord(id: 1, value: 199.28, unit: "mph", status: "Derived")])],
            protocolRecords: [], transportRecords: [])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        object["shots"] = [["sequence": 7, "timestamp_us": 1, "metrics": [["id": 1, "value": 199.28, "unit": "mph", "status": "Derived", "source": "ops243_sz", "kind": "derived_measurement", "validity": "valid", "reason": "ball_selected", "confidence": 0.7, "present": true]]]]
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: try JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(csv.contains("metric_source"))
        XCTAssertTrue(csv.contains("ops243_sz,derived_measurement,valid,ball_selected"))
    }

    func testDiagnosticCSVIncludesStructuredBLEErrors() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-27T20:12:27Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4,
                                           requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1, acceptedShots: 0),
            lastProtocolError: nil, lastConfigurationError: nil, shots: [], protocolRecords: [], transportRecords: [],
            bleErrors: [DiagnosticBLEErrorRecord(timestampUS: 1793128252729776, operation: "subscribe", channel: 1, domain: "CBATTErrorDomain", code: 15)])
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: try JSONEncoder().encode(snapshot))
        XCTAssertTrue(csv.contains("error_domain"))
        XCTAssertTrue(csv.contains("subscribe,CBATTErrorDomain,15"))
    }

    func testSuppliedDiagnosticSnapshotWhenAvailable() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_DIAGNOSTIC_FIXTURE"] else { throw XCTSkip("No supplied session fixture") }
        let snapshot = try Data(contentsOf: URL(fileURLWithPath: path))
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: snapshot)
        let rows = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }.map { $0.components(separatedBy: ",") }
        let header = try XCTUnwrap(rows.first); let type = try XCTUnwrap(header.firstIndex(of: "row_type"))
        XCTAssertTrue(rows.allSatisfy { $0.count == header.count })
        XCTAssertEqual(rows.filter { $0[type] == "shot_metric" }.count, 80)
    }

    func testShotCSVIncludesFrozenMeasurementSetupAndUnavailableInputs() throws {
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(distanceFeet: 6, radarHeightCM: 20,
                                                                      ballHeightCM: 2.135, toleranceFeet: 1, revision: 5))
        let shot = ShotRecord(deviceID: "radar", deviceSequence: 1, analysisProfile: profile,
                              measurements: ShotMeasurements(metrics: ["metric_1": MetricValue(value: 100, unit: "mph", source: "radar", validity: .valid)]),
                              launchEvidenceIssue: .missing)
        let csv = ShotCSVExporter.csv(shots: [shot], sessions: [], clubs: [])
        XCTAssertTrue(csv.contains("profile_geometry_provenance"))
        XCTAssertTrue(csv.contains("userConfigured"))
        XCTAssertTrue(csv.contains("missing"))
        XCTAssertTrue(csv.contains("club_prior_if_calculated"))
    }

    func testDiagnosticCSVIncludesRepairAndSetupEvidence() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-27T20:12:27Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4, requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1, acceptedShots: 1),
            lastProtocolError: nil, lastConfigurationError: nil, shots: [], protocolRecords: [], transportRecords: [])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        object["history_repair"] = ["originalShotCount": 11, "repairedSessionCount": 2, "provenance": "inferred"]
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(distanceFeet: 6, radarHeightCM: 20, ballHeightCM: 2.135, toleranceFeet: 1, revision: 5))
        object["analysis_profile"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile))
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: try JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(csv.contains("repair_original_shot_count"))
        XCTAssertTrue(csv.contains("11,2,inferred"))
        XCTAssertTrue(csv.contains("userConfigured"))
    }

    func testDiagnosticCSVIncludesSpeedPairAdvisory() throws {
        let snapshot = DiagnosticsSnapshot(generatedAt: "2026-10-27T20:12:27Z", state: .ready, status: "Ready",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: DiagnosticBLEHealth(discovered: 6, required: 6, notifications: 4, requiredNotifications: 4, connected: true, bonded: true),
            counters: DiagnosticsCounters(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1, acceptedShots: 1),
            lastProtocolError: nil, lastConfigurationError: nil,
            shots: [DiagnosticShotRecord(sequence: 7, timestampUS: 1, metrics: [DiagnosticMetricRecord(id: 1, value: 199.28, unit: "mph", status: "Derived")])],
            protocolRecords: [], transportRecords: [])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        object["shots"] = [["sequence": 7, "timestamp_us": 1, "speed_pair_quality": "outsideTypicalRange", "speed_pair_ratio": 2.493,
                            "metrics": [["id": 1, "value": 199.28, "unit": "mph", "status": "Derived"]]]]
        let csv = DiagnosticCSVExporter.csv(logs: [], completeSnapshot: try JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(csv.contains("shot_speed_pair_quality"))
        XCTAssertTrue(csv.contains("outsideTypicalRange,2.493,above_typical_1_5"))
    }

}
