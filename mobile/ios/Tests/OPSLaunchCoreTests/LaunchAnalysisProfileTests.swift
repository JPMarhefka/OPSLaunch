import XCTest
@testable import OPSLaunchCore

final class LaunchAnalysisProfileTests: XCTestCase {
    func testOptInMissingEvidenceSchedulesAndPersistsSeparateFallback() throws {
        let profile = LaunchAnalysisProfile.legacy.withFallbackEnabled(true)
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let ball = MetricValue(value: 110, unit: "mph", source: "ops243_sz", validity: .valid, kind: "derived_measurement")
        let metrics = ["metric_1": ball]
        let missing = ShotResultEvidenceDecoder.decode(nil)
        guard case .success(nil) = missing else { return XCTFail("missing wire tag must decode as absent evidence") }
        let record = ShotRecord(deviceID: "radar", deviceSequence: 7, deviceCompletedAtUS: 123,
            clubID: club.id, analysisClubSnapshot: club, analysisProfile: profile,
            measurements: ShotMeasurements(metrics: metrics))
        var coordinator = LaunchAnalysisCoordinator()
        let job = try XCTUnwrap(coordinator.schedule(record))
        let result = LaunchMetricsPipeline.analyze(metrics: job.input.metrics, evidence: job.input.evidence,
            evidenceIssue: job.input.evidenceIssue, club: job.input.club, profile: job.input.profile)
        XCTAssertNil(result.verticalLaunchEstimate); XCTAssertNil(result.trajectoryAnalysis)
        XCTAssertEqual(try XCTUnwrap(result.carryFallbackEstimate).assumedVerticalLaunchDegrees, 17.5)
        XCTAssertTrue(coordinator.stage(result, for: job, current: record))
        let saved = try coordinator.persistStaged(records: [record]) { _ in }
        let roundTrip = try JSONDecoder().decode(ShotRecord.self, from: JSONEncoder().encode(saved[0]))
        XCTAssertEqual(roundTrip.carryFallbackEstimate, result.carryFallbackEstimate)
        XCTAssertNil(roundTrip.verticalLaunchEstimate); XCTAssertNil(roundTrip.trajectoryAnalysis)
        let csv = ShotCSVExporter.csv(shots: saved, sessions: [], clubs: [club])
        XCTAssertTrue(csv.contains("club_speed_prior")); XCTAssertTrue(csv.contains("angle_evidence_missing"))
        let off = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil, evidenceIssue: .missing, club: club)
        XCTAssertNil(off.carryFallbackEstimate)
        let malformed = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil, evidenceIssue: .invalidHeader, club: club, profile: profile)
        XCTAssertNil(malformed.carryFallbackEstimate)
        let invalidBall = MetricValue(value: 110, unit: "mph", source: "ops243_sz", validity: .invalid)
        XCTAssertNil(LaunchMetricsPipeline.analyze(metrics: ["metric_1": invalidBall], evidence: nil, evidenceIssue: .missing, club: club, profile: profile).carryFallbackEstimate)
    }

    func testCompactDeviceIQProvidesCarryAndTotalWithEstimatedPriorAngle() throws {
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(
            distanceFeet: 6, radarHeightCM: 19, ballHeightCM: 2.135,
            toleranceFeet: 1, revision: 13)).withFallbackEnabled(true)
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let metrics = [
            "metric_1": MetricValue(value: 112.5, unit: "mph", source: "ops243_iq",
                                     validity: .valid, kind: "derived_measurement"),
            "metric_2": MetricValue(value: 79.5, unit: "mph", source: "ops243_iq",
                                     validity: .valid, kind: "derived_measurement")
        ]
        for issue in [ShotResultEvidenceIssue?.none, .missing] {
            let disabled = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil,
                                                          evidenceIssue: issue, club: club,
                                                          profile: profile.withFallbackEnabled(false))
            XCTAssertNil(disabled.verticalLaunchEstimate)
            XCTAssertNil(disabled.trajectoryAnalysis)
            XCTAssertNotEqual(disabled.metrics["carry"]?.source, "ops243_iq_compact")

            let result = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil,
                                                        evidenceIssue: issue, club: club,
                                                        profile: profile)
            XCTAssertNil(result.carryFallbackEstimate)
            XCTAssertEqual(result.metrics["carry"]?.source, "ops243_iq_compact")
            XCTAssertEqual(result.metrics["total"]?.source, "ops243_iq_compact")
            XCTAssertEqual(result.metrics["verticalLaunch"]?.kind, "ESTIMATED")
            XCTAssertEqual(result.metrics["verticalLaunch"]?.reason, "device_compact_iq_v1:angle_prior")
            XCTAssertEqual(result.verticalLaunchEstimate?.source, .clubPrior)
            XCTAssertEqual(result.verticalLaunchEstimate?.geometryRevision, 13)
            XCTAssertTrue(result.trajectoryAnalysis?.carryYards.isFinite == true)
            XCTAssertTrue(result.trajectoryAnalysis?.totalYards?.isFinite == true)
            XCTAssertTrue(result.trajectoryAnalysis?.assumptions.contains(.clubTypicalSpin) == true)
        }
    }

    func testUserModeSelectsSupport3ProfileForLiveCompactShotAndScheduler() throws {
        let configured = try XCTUnwrap(LaunchAnalysisProfile.configured(
            distanceFeet: 6, radarHeightCM: 19, ballHeightCM: 2.135,
            toleranceFeet: 1, revision: 13))
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let metrics = [
            "metric_1": MetricValue(value: 112.5, unit: "mph", source: "ops243_iq",
                                     validity: .valid, kind: "DERIVED_MEASUREMENT"),
            "metric_2": MetricValue(value: 79.5, unit: "mph", source: "ops243_iq",
                                     validity: .valid, kind: "DERIVED_MEASUREMENT")
        ]
        let selected = LaunchMetricsPipeline.profileForAcceptedShot(
            configured: configured, developerMode: false, transport: .live,
            metrics: metrics, evidence: nil, evidenceIssue: .missing)
        XCTAssertTrue(selected.fallbackEnabled)

        let record = ShotRecord(deviceID: "radar", deviceSequence: 7,
                                deviceCompletedAtUS: 123, clubID: club.id,
                                analysisClubSnapshot: club, analysisProfile: selected,
                                measurements: ShotMeasurements(metrics: metrics),
                                launchEvidenceIssue: .missing)
        var coordinator = LaunchAnalysisCoordinator()
        let job = try XCTUnwrap(coordinator.schedule(record))
        XCTAssertEqual(job.input.profile, selected)
        let result = LaunchMetricsPipeline.analyze(metrics: job.input.metrics,
                                                   evidence: job.input.evidence,
                                                   evidenceIssue: job.input.evidenceIssue,
                                                   club: job.input.club,
                                                   profile: job.input.profile)
        XCTAssertNil(result.carryFallbackEstimate)
        XCTAssertEqual(result.metrics["carry"]?.source, "ops243_iq_compact")
        XCTAssertEqual(result.metrics["total"]?.source, "ops243_iq_compact")
        XCTAssertEqual(result.metrics["verticalLaunch"]?.reason,
                       "device_compact_iq_v1:angle_prior")

        let optIn = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil,
                                                   evidenceIssue: .missing, club: club,
                                                   profile: configured.withFallbackEnabled(true))
        XCTAssertEqual(result.metrics, optIn.metrics)
        XCTAssertEqual(result.verticalLaunchEstimate, optIn.verticalLaunchEstimate)
        XCTAssertEqual(result.trajectoryAnalysis?.carryYards, optIn.trajectoryAnalysis?.carryYards)
        XCTAssertEqual(result.trajectoryAnalysis?.totalYards, optIn.trajectoryAnalysis?.totalYards)
        XCTAssertEqual(result.trajectoryAnalysis?.apexYards, optIn.trajectoryAnalysis?.apexYards)
        XCTAssertEqual(result.trajectoryAnalysis?.modelVersion, optIn.trajectoryAnalysis?.modelVersion)
        XCTAssertEqual(result.trajectoryAnalysis?.assumptions, optIn.trajectoryAnalysis?.assumptions)
    }

    func testUserModeSupport3ProfileRejectsNonLiveOrNonCompactShotsAndDeveloperPreservesStore() throws {
        let configured = try XCTUnwrap(LaunchAnalysisProfile.configured(
            distanceFeet: 6, radarHeightCM: 19, ballHeightCM: 2.135,
            toleranceFeet: 1, revision: 13)).withFallbackEnabled(true)
        let compact = ["metric_1": MetricValue(value: 112.5, unit: "mph",
                                                 source: "ops243_iq", validity: .valid,
                                                 kind: "MEASURED")]
        let sz = ["metric_1": MetricValue(value: 112.5, unit: "mph",
                                           source: "ops243_sz", validity: .valid,
                                           kind: "MEASURED")]

        XCTAssertFalse(LaunchMetricsPipeline.profileForAcceptedShot(
            configured: configured, developerMode: false, transport: .simulated,
            metrics: compact, evidence: nil, evidenceIssue: .missing).fallbackEnabled)
        XCTAssertFalse(LaunchMetricsPipeline.profileForAcceptedShot(
            configured: configured, developerMode: false, transport: .live,
            metrics: sz, evidence: nil, evidenceIssue: .missing).fallbackEnabled)
        XCTAssertFalse(LaunchMetricsPipeline.profileForAcceptedShot(
            configured: configured, developerMode: false, transport: .live,
            metrics: compact, evidence: nil, evidenceIssue: .invalidHeader).fallbackEnabled)
        XCTAssertFalse(LaunchMetricsPipeline.profileForAcceptedShot(
            configured: configured, developerMode: false, transport: .live,
            metrics: ["metric_1": MetricValue(value: .nan, unit: "mph",
                                                source: "ops243_iq", validity: .valid,
                                                kind: "MEASURED")], evidence: nil,
            evidenceIssue: .missing).fallbackEnabled)
        XCTAssertEqual(LaunchMetricsPipeline.profileForAcceptedShot(
            configured: configured, developerMode: true, transport: .live,
            metrics: sz, evidence: nil, evidenceIssue: .invalidHeader), configured)
    }

    func testFullOps243IQEvidenceUsesEvidenceDerivedTrajectoryBeforeCompactBranch() throws {
        let profile = LaunchAnalysisProfile.legacy
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let speed: Float = 141.5665
        let radial: [Float] = [141.5665, 142.3326, 142.8695, 143.2600, 143.5526, 143.7774]
        let points = radial.enumerated().map { index, value in
            ShotResultEvidencePoint(timeOffsetUS: UInt32(4_000 + index * 4_000),
                                    radialSpeedMPH: value, normalizedWeight: 1,
                                    recordIndex: UInt16(index), peakIndex: 0)
        }
        let evidence = ShotResultEvidence(clippingFlags: 0, impactOffsetUS: 2_000,
                                          selectedRecordIndex: 0, selectedPeakIndex: 0,
                                          impactSource: 1, impactReason: 8,
                                          selectedSpeedMPH: speed, points: points)
        let metrics = [
            "metric_1": MetricValue(value: Double(speed), unit: "mph", source: "ops243_iq",
                                     validity: .valid, confidence: 0.99, kind: "MEASURED")
        ]

        let result = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: evidence,
                                                    evidenceIssue: nil, club: club, profile: profile)
        XCTAssertNotNil(result.verticalLaunchEstimate)
        XCTAssertNotNil(result.trajectoryAnalysis)
        XCTAssertNotEqual(result.metrics["carry"]?.source, "ops243_iq_compact")
    }

    func testDeclaredIQEvidenceIssueCannotUseCompactPriorEvenWhenFallbackIsOptedIn() throws {
        let profile = LaunchAnalysisProfile.legacy.withFallbackEnabled(true)
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let metrics = [
            "metric_1": MetricValue(value: 112.5, unit: "mph", source: "ops243_iq",
                                     validity: .valid, confidence: 0.99, kind: "MEASURED")
        ]

        let result = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil,
                                                    evidenceIssue: .invalidHeader, club: club,
                                                    profile: profile)
        XCTAssertNil(result.verticalLaunchEstimate)
        XCTAssertNil(result.trajectoryAnalysis)
        XCTAssertNil(result.carryFallbackEstimate)
        XCTAssertNotEqual(result.metrics["carry"]?.source, "ops243_iq_compact")
    }

    func testCompactDeviceIQDoesNotAcceptSZOrPhoneSource() throws {
        let profile = LaunchAnalysisProfile.legacy.withFallbackEnabled(true)
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let sz = MetricValue(value: 112.5, unit: "mph", source: "ops243_sz",
                             validity: .valid, kind: "derived_measurement")
        let result = LaunchMetricsPipeline.analyze(metrics: ["metric_1": sz], evidence: nil,
                                                    evidenceIssue: .missing, club: club,
                                                    profile: profile)
        XCTAssertNil(result.trajectoryAnalysis)
        XCTAssertNotEqual(result.metrics["carry"]?.source, "ops243_iq_compact")
    }

    func testCompactDeviceIQDisplayUsesFrozenNormalTrajectoryWhileRawIsPending() throws {
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(
            distanceFeet: 6, radarHeightCM: 19, ballHeightCM: 2.135,
            toleranceFeet: 1, revision: 13)).withFallbackEnabled(true)
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .iron && $0.number == 7 })
        let metrics = ["metric_1": MetricValue(value: 112.5, unit: "mph", source: "ops243_iq",
                                                 validity: .valid, kind: "derived_measurement")]
        let analysis = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil,
                                                      evidenceIssue: .missing, club: club,
                                                      profile: profile)
        let display = try XCTUnwrap(LaunchMetricsPipeline.compactDeviceIQDisplayMetrics(
            metrics: metrics, trajectory: analysis.trajectoryAnalysis))
        XCTAssertEqual(display["carry"]?.source, "ops243_iq_compact")
        XCTAssertEqual(display["total"]?.source, "ops243_iq_compact")
        XCTAssertEqual(display["carry"]?.validity, .estimated)
        XCTAssertNil(LaunchMetricsPipeline.compactDeviceIQDisplayMetrics(
            metrics: ["metric_1": MetricValue(value: 112.5, unit: "mph", source: "ops243_sz",
                                                validity: .valid, kind: "derived_measurement")],
            trajectory: analysis.trajectoryAnalysis))
    }

    func testProcessorProvenanceIsShotOwnedAndBackwardCompatible() throws {
        let shot = ShotRecord(deviceID: "radar", deviceSequence: 4,
                              measurements: ShotMeasurements(metrics: [:]),
                              firmwareVersion: "0.1.5",
                              processorProvenance: "ops243_iq_device-v1")
        let restored = try JSONDecoder().decode(ShotRecord.self,
                                                 from: JSONEncoder().encode(shot))
        XCTAssertEqual(restored.processorProvenance, "ops243_iq_device-v1")
        var legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(shot)) as? [String: Any])
        legacyObject.removeValue(forKey: "processorProvenance")
        let legacy = try JSONSerialization.data(withJSONObject: legacyObject)
        let decodedLegacy = try JSONDecoder().decode(ShotRecord.self, from: legacy)
        XCTAssertNil(decodedLegacy.processorProvenance)
    }

    func testFirstCompactShotBeforeDeviceInfoKeepsUnverifiedProvenance() {
        let metrics = ["metric_1": MetricValue(value: 112, unit: "mph",
                                                  source: "ops243_iq", validity: .valid)]
        let frozen = ShotProcessorProvenance.freeze(advertised: nil, metrics: metrics)
        XCTAssertEqual(frozen, ShotProcessorProvenance.compactDeviceIQUnverified)
        // A later DeviceInfo callback is a new connection observation; it
        // cannot rewrite the value frozen on this accepted shot.
        let shot = ShotRecord(deviceID: "radar", deviceSequence: 1,
                              measurements: ShotMeasurements(metrics: metrics),
                              processorProvenance: frozen)
        _ = ShotProcessorProvenance.freeze(advertised: "ops243_iq_device-v1", metrics: metrics)
        XCTAssertEqual(shot.processorProvenance,
                       ShotProcessorProvenance.compactDeviceIQUnverified)
    }

    func testOldProfileDecodesWithFallbackDisabled() throws {
        let data = try JSONEncoder().encode(LaunchAnalysisProfile.legacy)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "fallbackEnabled")
        let old = try JSONDecoder().decode(LaunchAnalysisProfile.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old, .legacy); XCTAssertFalse(old.fallbackEnabled)
    }
    func testPresetConversionsFixedRangeAndInvalidSettingsRetention() throws {
        let suite = "OPSLaunch.ProfileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LaunchAnalysisProfileStore(defaults: defaults)
        XCTAssertEqual(store.load(), .legacy)
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(distanceFeet: 6, radarHeightCM: 20,
                                                                      ballHeightCM: 2.135, toleranceFeet: 1, revision: 2))
        XCTAssertEqual(profile.geometry.nominalRangeMeters, 1.8288, accuracy: 1e-12)
        XCTAssertEqual(profile.geometry.radarHeightMeters, 0.2, accuracy: 1e-12)
        XCTAssertEqual(profile.geometry.minimumRangeMeters, 1.524, accuracy: 1e-12)
        XCTAssertEqual(profile.geometry.maximumRangeMeters, 2.1336, accuracy: 1e-12)
        XCTAssertTrue(store.save(profile))
        XCTAssertEqual(store.load(), profile)
        XCTAssertNil(LaunchAnalysisProfile.configured(distanceFeet: .nan, radarHeightCM: 20, ballHeightCM: 2, toleranceFeet: 1, revision: 3))
        XCTAssertNil(LaunchAnalysisProfile.configured(distanceFeet: 1, radarHeightCM: 20, ballHeightCM: 2, toleranceFeet: 1, revision: 3))
        let invalid = LaunchAnalysisProfile(geometry: RadarGeometryPrior(radarHeightMeters: .nan),
                                            environment: .standard, geometryProvenance: .userConfigured)
        XCTAssertFalse(store.save(invalid))
        XCTAssertEqual(store.load(), profile)
        let fixed = try XCTUnwrap(LaunchAnalysisProfile.configured(distanceFeet: 6, radarHeightCM: 20, ballHeightCM: 2.135, toleranceFeet: 0, revision: 3))
        XCTAssertEqual(fixed.geometry.minimumRangeMeters, fixed.geometry.maximumRangeMeters)
        XCTAssertTrue(fixed.isValid)
    }

    func testLegacyShotAndFrozenProfileRoundTripAndJobIdentity() throws {
        let legacy = ShotRecord(deviceID: "radar", deviceSequence: 1, measurements: ShotMeasurements(metrics: [:]))
        let legacyData = try JSONEncoder().encode(legacy)
        let decoded = try JSONDecoder().decode(ShotRecord.self, from: legacyData)
        XCTAssertNil(decoded.analysisProfile)
        XCTAssertEqual(LaunchAnalysisInput(record: decoded).profile, .legacy)
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(distanceFeet: 6, radarHeightCM: 20,
                                                                      ballHeightCM: 2.135, toleranceFeet: 1, revision: 2))
        var current = legacy
        current.analysisProfile = profile
        let roundTrip = try JSONDecoder().decode(ShotRecord.self, from: JSONEncoder().encode(current))
        XCTAssertEqual(roundTrip.analysisProfile, profile)
        let input = LaunchAnalysisInput(record: current)
        XCTAssertEqual(input.profile, profile)
        current.analysisProfile = .legacy
        XCTAssertFalse(input.matches(record: current))
    }
    func testMeasuredHeightReachesEstimatorAndInvalidProfileIsUnavailable() throws {
        let profile = try XCTUnwrap(LaunchAnalysisProfile.configured(distanceFeet: 6, radarHeightCM: 20,
                                                                      ballHeightCM: 2.135, toleranceFeet: 1, revision: 7))
        let angle = 15.0 * Double.pi / 180
        let vx = 120.0 * 0.44704 * cos(angle), vz = 120.0 * 0.44704 * sin(angle)
        let points = (1...8).map { index -> ShotResultEvidencePoint in
            let time = Double(index) * 0.004
            let x = 1.8288 + vx * time, z = 0.02135 - 0.2 + vz * time
            let radial = (vx * x + vz * z) / hypot(x, z) / 0.44704
            return ShotResultEvidencePoint(timeOffsetUS: UInt32(index * 4000), radialSpeedMPH: Float(radial),
                normalizedWeight: 1, recordIndex: UInt16(index - 1), peakIndex: 0)
        }
        let selected = try XCTUnwrap(points.last?.radialSpeedMPH)
        let evidence = ShotResultEvidence(clippingFlags: 0, impactOffsetUS: 2000, selectedRecordIndex: 7,
            selectedPeakIndex: 0, impactSource: 1, impactReason: 8, selectedSpeedMPH: selected, points: points)
        let metrics = ["metric_1": MetricValue(value: Double(selected), unit: "mph", source: "ops243_sz", validity: .valid)]
        let measured = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: evidence, evidenceIssue: nil,
                                                      club: ClubCatalog.defaults[0], profile: profile)
        let legacy = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: evidence, evidenceIssue: nil,
                                                    club: ClubCatalog.defaults[0], profile: .legacy)
        XCTAssertEqual(measured.verticalLaunchEstimate?.geometryRevision, 7)
        let correct = try XCTUnwrap(measured.verticalLaunchEstimate)
        let old = try XCTUnwrap(legacy.verticalLaunchEstimate)
        XCTAssertGreaterThan(abs(correct.degrees - old.degrees), 0.1)
        XCTAssertEqual(measured.trajectoryAnalysis?.environment, profile.environment)
        let invalid = LaunchAnalysisProfile(geometry: RadarGeometryPrior(minimumRangeMeters: 2, maximumRangeMeters: 1),
                                            environment: .standard, geometryProvenance: .userConfigured)
        let rejected = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: evidence, evidenceIssue: nil,
                                                      club: nil, profile: invalid)
        XCTAssertNil(rejected.verticalLaunchEstimate)
        XCTAssertEqual(rejected.metrics["verticalLaunch"]?.reason, "invalid_profile")
    }

}

final class SpeedAssociationQualityTests: XCTestCase {
    func testUnusualPairWarnsWithoutRejectingFastBallOrMissingClub() {
        func speed(_ value: Double) -> MetricValue { MetricValue(value: value, unit: "mph", source: "ops243_sz", validity: .valid, kind: "derived_measurement") }
        XCTAssertEqual(SpeedAssociationQuality.assess(["metric_1": speed(205.34), "metric_2": speed(81.93)]), .outsideTypicalRange)
        XCTAssertEqual(SpeedAssociationQuality.assess(["metric_1": speed(205.34), "metric_2": speed(140)]), .notFlagged)
        XCTAssertEqual(SpeedAssociationQuality.assess(["metric_1": speed(205.34)]), .unavailable)
        let unknown = MetricValue(value: 80, unit: "mph", source: "unknown", validity: .valid, kind: "derived_measurement")
        XCTAssertEqual(SpeedAssociationQuality.assess(["metric_1": speed(205.34), "metric_2": unknown]), .unavailable)
        XCTAssertEqual(try? XCTUnwrap(SpeedAssociationQuality.ratio(["metric_1": speed(205.34), "metric_2": speed(81.93)])), 205.34 / 81.93)
        XCTAssertEqual(SpeedAssociationQuality.assess(["metric_1": speed(120), "metric_2": MetricValue(value: 0, unit: "mph", source: "x", validity: .valid)]), .unavailable)
    }
}
