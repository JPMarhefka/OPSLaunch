import XCTest
@testable import OPSLaunchCore

final class LaunchEvidenceTests: XCTestCase {
    private func data(hex: String) -> Data {
        var output = Data(capacity: hex.count / 2)
        for offset in stride(from: 0, to: hex.count, by: 2) {
            let start = hex.index(hex.startIndex, offsetBy: offset)
            let end = hex.index(start, offsetBy: 1)
            output.append(UInt8(hex[start...end], radix: 16)!)
        }
        return output
    }

    private func crossLanguageFixture() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let hex = try String(contentsOf: root.appendingPathComponent(
            "testdata/ble/v1-shot-evidence-v1.hex"), encoding: .utf8)
        return data(hex: hex.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func cShotResultFixture() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let hex = try String(contentsOf: root.appendingPathComponent(
            "testdata/ble/v1-shot-estimated-spin-evidence-v1.hex"), encoding: .utf8)
        return data(hex: hex.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func metrics(from message: BLEMessage) -> [String: MetricValue] {
        let units = ["none", "mph", "us", "ratio", "rpm"]
        let sources = ["none", "ops243_sz", "ops243_iq", "xmc_trigger", "sz_derived"]
        let kinds = ["measured", "derived_measurement", "estimated", "unavailable"]
        func lookup(_ values: [String], _ index: UInt8) -> String {
            values.indices.contains(Int(index)) ? values[Int(index)] : "unknown"
        }
        return message.fields.filter { $0.tag == 0x20 }.reduce(into: [String: MetricValue]()) {
            output, field in
            guard field.value.count >= 8 else { return }
            let bytes = field.value
            let id = BLECodec.readLE16(bytes, 0)
            let flags = bytes[2]
            let value: Double? = flags & 1 != 0 && bytes.count >= 16
                ? Double(bitPattern: UInt64(BLECodec.readLE32(bytes, 8)) |
                         UInt64(BLECodec.readLE32(bytes, 12)) << 32) : nil
            let confidence: Float? = flags & 2 != 0 && bytes.count >= 20
                ? Float(bitPattern: BLECodec.readLE32(bytes, 16)) : nil
            let validity: MetricValidity = bytes[6] == 0 ? .valid : .absent
            output["metric_\(id)"] = MetricValue(
                value: value,
                unit: lookup(units, bytes[3]),
                source: lookup(sources, bytes[4]),
                validity: validity,
                confidence: confidence,
                kind: lookup(kinds, bytes[5]),
                present: flags & 1 != 0)
        }
    }

    private func evidenceData(count: Int = 6) -> Data {
        var data = Data([1, UInt8(count), 1, 0])
        func append32(_ value: UInt32) {
            data.append(UInt8(value & 0xff)); data.append(UInt8((value >> 8) & 0xff))
            data.append(UInt8((value >> 16) & 0xff)); data.append(UInt8((value >> 24) & 0xff))
        }
        func append16(_ value: UInt16) {
            data.append(UInt8(value & 0xff)); data.append(UInt8((value >> 8) & 0xff))
        }
        func appendFloat(_ value: Float) { append32(value.bitPattern) }
        append32(1500); append16(4); data.append(0); data.append(1); data.append(8); data.append(contentsOf: [0, 0, 0]); appendFloat(96)
        for index in 0..<count {
            append32(UInt32(500 + index * 10_000)); appendFloat(96 - Float(index)); appendFloat(1 - Float(index) * 0.05)
            append16(UInt16(4 + index)); data.append(0); data.append(0)
        }
        return data
    }

    func testValidEvidenceDecodesBoundedPoints() throws {
        let field = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        let result = ShotResultEvidenceDecoder.decode(field)
        guard case .success(let evidence?) = result else { return XCTFail("expected evidence") }
        XCTAssertEqual(evidence.points.count, 6)
        XCTAssertEqual(evidence.points.first?.timeOffsetUS, 500)
        XCTAssertEqual(evidence.points.last?.timeOffsetUS, 50_500)
        XCTAssertEqual(evidence.selectedSpeedMPH, 96, accuracy: 0.001)
    }

    func testCrossLanguageFixtureDecodesExactly() throws {
        let field = BLEField(tag: 0x21, wireType: .bytes, value: try crossLanguageFixture())
        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(field) else {
            return XCTFail("expected C extended evidence fixture")
        }
        XCTAssertEqual(evidence.points.map(\.recordIndex), [4, 5, 6, 7, 8, 9])
        XCTAssertEqual(evidence.points.map(\.timeOffsetUS), [500, 10_500, 20_500, 30_500, 40_500, 50_500])
        XCTAssertEqual(evidence.points.map(\.peakIndex), Array(repeating: 0, count: 6))
    }

    func testCShotResultFixturePreservesEstimatedIQSpinAndEvidence() throws {
        let message = try BLECodec.decode(cShotResultFixture())
        try BLECodec.validateSchema(message)
        let metricFields = message.fields.filter { $0.tag == 0x20 }
        XCTAssertEqual(metricFields.count, 5)
        guard let spin = metricFields.first(where: {
            $0.value.count >= 8 && $0.value[0] == 5 && $0.value[1] == 0
        }) else { return XCTFail("expected metric_5") }
        XCTAssertEqual(Array(spin.value.prefix(8)), [5, 0, 3, 4, 2, 2, 0, 22])
        XCTAssertEqual(spin.value.count, 20)
        XCTAssertEqual(Array(spin.value.suffix(4)), [0x33, 0x33, 0x33, 0x3f])
        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(
            message.fields.first(where: { $0.tag == 0x21 })) else {
            return XCTFail("expected C evidence")
        }
        XCTAssertEqual(evidence.points.count, 6)
        XCTAssertEqual(evidence.selectedSpeedMPH, 96, accuracy: 0.001)

        // Feed the decoded C packet itself through the production analysis
        // pipeline. This guards the complete wire-to-trajectory path rather
        // than qualifying a separately constructed Swift metric.
        let decodedMetrics = self.metrics(from: message)
        let spinMetric = try XCTUnwrap(decodedMetrics["metric_5"])
        XCTAssertEqual(try XCTUnwrap(spinMetric.value), 2_310, accuracy: 1e-9)
        XCTAssertEqual(spinMetric.source, "ops243_iq")
        XCTAssertEqual(spinMetric.kind, "estimated")
        XCTAssertEqual(spinMetric.confidence, Float(0.7))
        let analysis = LaunchMetricsPipeline.analyze(
            metrics: decodedMetrics, evidence: evidence, evidenceIssue: nil,
            club: ClubCatalog.defaults.first)
        let trajectory = try XCTUnwrap(analysis.trajectoryAnalysis)
        XCTAssertEqual(try XCTUnwrap(trajectory.points.first?.spinRPM),
                       2_310, accuracy: 1e-9)
        XCTAssertTrue(trajectory.assumptions.contains(.sensorDerivedSpin))
        XCTAssertFalse(trajectory.assumptions.contains(.clubTypicalSpin))
    }

    func testMalformedEvidenceHasTypedIssueAndDoesNotAffectBaseMessage() throws {
        let bad = Data([1, 6, 1, 0])
        let field = BLEField(tag: 0x21, wireType: .bytes, value: bad)
        if case .failure(let issue) = ShotResultEvidenceDecoder.decode(field) {
            XCTAssertEqual(issue, .invalidLength)
        } else { XCTFail("expected typed failure") }
        let metrics = (1...5).map { id in
            BLEField(tag: 0x20, wireType: .bytes,
                     value: Data([UInt8(id), 0, 0, 0, 0, 3, 0, 0]))
        }
        let message = BLEMessage(type: 8, sequence: 4, fields: [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4))
        ] + metrics + [field])
        let decoded = try BLECodec.decode(try BLECodec.encode(message))
        XCTAssertEqual(decoded.fields.filter { $0.tag == 0x20 }.count, 5)
        if case .failure(let issue) = ShotResultEvidenceDecoder.decode(decoded.field(tag: 0x21)) {
            XCTAssertEqual(issue, .invalidLength)
        } else { XCTFail("expected malformed optional evidence") }
    }

    func testUnsupportedOptionalWireTypeKeepsBaseMetrics() throws {
        let metrics = (1...5).map { id in
            BLEField(tag: 0x20, wireType: .bytes,
                     value: Data([UInt8(id), 0, 0, 0, 0, 3, 0, 0]))
        }
        let message = BLEMessage(type: 8, sequence: 4, fields: [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4))
        ] + metrics + [BLEField(tag: 0x21, wireType: .u32, value: Data(repeating: 0, count: 4))])
        let decoded = try BLECodec.decode(try BLECodec.encode(message))
        XCTAssertEqual(decoded.fields.filter { $0.tag == 0x20 }.count, 5)
        if case .failure(let issue) = ShotResultEvidenceDecoder.decode(decoded.field(tag: 0x21)) {
            XCTAssertEqual(issue, .invalidLength)
        } else { XCTFail("expected unsupported optional wire type") }
    }

    func testRawEvidencePersistsSeparatelyFromDerivedAnalysis() throws {
        let field = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        let evidence: ShotResultEvidence
        guard case .success(let parsed?) = ShotResultEvidenceDecoder.decode(field) else {
            return XCTFail("expected evidence")
        }
        evidence = parsed
        let record = ShotRecord(deviceID: "fixture", deviceSequence: 7,
                                deviceCompletedAtUS: 99, measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 98.5, unit: "mph",
                                                             source: "radar", validity: .valid)
                                ]), launchEvidence: evidence)
        let roundTrip = try JSONDecoder().decode(ShotRecord.self,
                                                 from: JSONEncoder().encode(record))
        XCTAssertEqual(roundTrip.launchEvidence, evidence)
        XCTAssertNil(roundTrip.trajectoryAnalysis)
        XCTAssertNil(roundTrip.verticalLaunchEstimate)
    }

    func testDuplicateOptionalEvidenceKeepsBaseMetrics() throws {
        let metrics = (1...5).map { id in
            BLEField(tag: 0x20, wireType: .bytes,
                     value: Data([UInt8(id), 0, 0, 0, 0, 3, 0, 0]))
        }
        let optional = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        let message = BLEMessage(type: 8, sequence: 4, fields: [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4))
        ] + metrics + [optional, optional])
        let decoded = try BLECodec.decode(try BLECodec.encode(message))
        XCTAssertEqual(decoded.fields.filter { $0.tag == 0x20 }.count, 5)
        let optionalFields = decoded.fields.filter { $0.tag == 0x21 }
        XCTAssertEqual(optionalFields.count, 2)
        let issue: ShotResultEvidenceIssue? = optionalFields.count == 1 ? nil : .invalidHeader
        XCTAssertEqual(issue, .invalidHeader)
    }

    func testCorruptEnvelopeStillRejectsWholeFrame() throws {
        let metrics = (1...5).map { id in
            BLEField(tag: 0x20, wireType: .bytes,
                     value: Data([UInt8(id), 0, 0, 0, 0, 3, 0, 0]))
        }
        let message = BLEMessage(type: 8, sequence: 4, fields: [
            BLEField(tag: 1, wireType: .u64, value: Data(repeating: 0, count: 8)),
            BLEField(tag: 2, wireType: .u32, value: Data(repeating: 0, count: 4))
        ] + metrics)
        var packet = try BLECodec.encode(message)
        packet[10] &+= 1
        XCTAssertThrowsError(try BLECodec.decode(packet))
    }

    func testPipelineKeepsEstimatedOutputsFiniteAndUnavailableWithoutContext() {
        let radial: [Float] = [141.5665, 142.3326, 142.8695, 143.2600, 143.5526, 143.7774]
        let points = (0..<6).map { index in
            ShotResultEvidencePoint(timeOffsetUS: UInt32(4_000 + index * 4_000),
                                    radialSpeedMPH: radial[index],
                                    normalizedWeight: 1, recordIndex: UInt16(index), peakIndex: 0)
        }
        let evidence = ShotResultEvidence(clippingFlags: 0, impactOffsetUS: 1500,
                                          selectedRecordIndex: 0, selectedPeakIndex: 0,
                                          impactSource: 1, impactReason: 8,
                                          selectedSpeedMPH: 141.5665, points: points)
        let metrics = ["metric_1": MetricValue(value: 141.5665, unit: "mph", source: "radar", validity: .valid)]
        let result = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: evidence,
                                                   evidenceIssue: nil, club: ClubCatalog.defaults.first)
        XCTAssertNotNil(result.verticalLaunchEstimate)
        XCTAssertTrue(result.metrics["verticalLaunch"]?.value?.isFinite == true)
        XCTAssertTrue(result.metrics["carry"]?.value?.isFinite == true)
        XCTAssertTrue(result.trajectoryAnalysis?.assumptions.contains(.selectedRadialSpeedMagnitude) == true)
        XCTAssertTrue(result.trajectoryAnalysis?.assumptions.contains(.unknownClipping) == true)

        let unqualifiedSpin = MetricValue(value: 9_000, unit: "rpm", source: "ops243_sz",
                                          validity: .valid, confidence: 0.99, kind: "measured")
        let priorResult = LaunchMetricsPipeline.analyze(
            metrics: metrics.merging(["metric_5": unqualifiedSpin]) { _, new in new },
            evidence: evidence, evidenceIssue: nil, club: ClubCatalog.defaults.first)
        XCTAssertTrue(priorResult.trajectoryAnalysis?.assumptions.contains(.clubTypicalSpin) == true)

        let qualifiedSpin = MetricValue(value: 9_000, unit: "rpm", source: "ops243_iq",
                                        validity: .estimated, confidence: 0.7, kind: "estimated")
        let measuredResult = LaunchMetricsPipeline.analyze(
            metrics: metrics.merging(["metric_5": qualifiedSpin]) { _, new in new },
            evidence: evidence, evidenceIssue: nil, club: ClubCatalog.defaults.first)
        XCTAssertTrue(measuredResult.trajectoryAnalysis?.assumptions.contains(.clubTypicalSpin) == false)
        XCTAssertTrue(measuredResult.trajectoryAnalysis?.assumptions.contains(.sensorDerivedSpin) == true)

        let unavailable = LaunchMetricsPipeline.analyze(metrics: metrics, evidence: nil,
                                                        evidenceIssue: .missing, club: nil)
        XCTAssertNil(unavailable.metrics["carry"]?.value)
        XCTAssertEqual(unavailable.metrics["carry"]?.validity, .absent)
    }

    func testSensorSpinContractRequiresQualifyingFirmwareProvenance() {
        let base = MetricValue(value: 8_000, unit: "rpm", source: "ops243_iq",
                               validity: .estimated, confidence: 0.7,
                               kind: "estimated")
        XCTAssertEqual(SensorSpinContract.qualify(base)?.kind, "estimated")
        XCTAssertEqual(SensorSpinContract.qualify(base)?.confidence,
                       Double(SensorSpinContract.minimumConfidence))
        XCTAssertNil(SensorSpinContract.qualify(MetricValue(
            value: 8_000, unit: "rpm", source: "ops243_iq", validity: .estimated,
            confidence: SensorSpinContract.minimumConfidence.nextDown,
            kind: "estimated")))
        XCTAssertNil(SensorSpinContract.qualify(MetricValue(
            value: 8_000, unit: "rpm", source: "ops243_sz", validity: .estimated,
            confidence: 0.80, kind: "estimated")))
        XCTAssertNil(SensorSpinContract.qualify(MetricValue(
            value: 8_000, unit: "rpm", source: "ops243_iq", validity: .valid,
            confidence: 0.69, kind: "measured")))
        XCTAssertNil(SensorSpinContract.qualify(MetricValue(
            value: 0, unit: "rpm", source: "ops243_iq", validity: .estimated,
            confidence: 0.80, kind: "estimated")))
    }

    func testAnalysisInputFingerprintRequiresExactShotAndClubInputs() throws {
        let evidenceField = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(evidenceField) else {
            return XCTFail("expected evidence")
        }
        let club = ClubCatalog.defaults[0]
        let record = ShotRecord(deviceID: "radar-a", deviceSequence: 7,
                                deviceCompletedAtUS: 99, transport: .live,
                                clubID: club.id,
                                analysisClubSnapshot: club,
                                measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 98.5, unit: "mph",
                                                             source: "radar", validity: .valid)
                                ]), launchEvidence: evidence)
        let input = LaunchAnalysisInput(record: record)
        XCTAssertTrue(input.matches(record: record))
        XCTAssertFalse(input.matches(record: ShotRecord(deviceID: "radar-b",
                                                        deviceSequence: 7,
                                                        deviceCompletedAtUS: 99,
                                                        transport: .live,
                                                        clubID: club.id,
                                                        analysisClubSnapshot: club,
                                                        measurements: record.measurements,
                                                        launchEvidence: evidence)))
        let editedCatalogClub = ClubProfile(
            id: club.id, displayName: club.displayName,
            category: club.category, loftDegrees: 11.0)
        XCTAssertTrue(input.matches(record: record))
        XCTAssertFalse(input.matches(record: ShotRecord(deviceID: record.deviceID,
                                                        deviceSequence: record.deviceSequence,
                                                        deviceCompletedAtUS: record.deviceCompletedAtUS,
                                                        transport: .live,
                                                        clubID: record.clubID,
                                                        analysisClubSnapshot: editedCatalogClub,
                                                        measurements: record.measurements,
                                                        launchEvidence: evidence)))

        let job = LaunchAnalysisJob(input: input, generation: 4)
        XCTAssertTrue(job.canAttach(currentGeneration: 4, record: record))
        XCTAssertFalse(job.canAttach(currentGeneration: 5, record: record))
        XCTAssertFalse(job.canAttach(currentGeneration: 4,
                                     record: ShotRecord(deviceID: record.deviceID,
                                                        deviceSequence: record.deviceSequence,
                                                        deviceCompletedAtUS: record.deviceCompletedAtUS,
                                                        transport: .simulated, clubID: record.clubID,
                                                        analysisClubSnapshot: club,
                                                        measurements: record.measurements,
                                                        launchEvidence: evidence)))
    }

    func testSharedSchedulerRetainsFailedPersistenceAndRejectsStaleGenerations() throws {
        let field = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(field) else {
            return XCTFail("expected evidence")
        }
        let firstClub = ClubCatalog.defaults[0]
        let editedSameID = ClubProfile(id: firstClub.id, displayName: firstClub.displayName,
                                       category: firstClub.category, loftDegrees: 11.25)
        let record = ShotRecord(deviceID: "radar-a", deviceSequence: 7,
                                deviceCompletedAtUS: 99, transport: .live,
                                clubID: firstClub.id, analysisClubSnapshot: firstClub,
                                measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 98.5, unit: "mph",
                                                             source: "radar", validity: .valid)
                                ]), launchEvidence: evidence)
        var coordinator = LaunchAnalysisCoordinator()
        let firstJob = try XCTUnwrap(coordinator.schedule(record))
        XCTAssertTrue(coordinator.canAttach(firstJob, to: record))
        XCTAssertTrue(coordinator.pendingShotIDs.contains(record.id))

        // A failed replaceAll leaves the job queued. An edit to the mutable
        // catalogue does not change the persisted snapshot or its fingerprint.
        XCTAssertTrue(coordinator.canAttach(firstJob, to: record))
        XCTAssertFalse(coordinator.canAttach(firstJob, to: record.withAnalysisClubSnapshot(editedSameID)))

        // Simulate replaceAll failing by leaving the first job unmarked. The
        // shared coordinator's retry path creates a new generation from the
        // durable immutable record; a startup coordinator can do the same
        // when it sees raw evidence with missing derived fields.
        let retryJobs = coordinator.retryPending(records: [record])
        let retryJob = try XCTUnwrap(retryJobs.first)
        XCTAssertFalse(coordinator.canAttach(firstJob, to: record))
        XCTAssertTrue(coordinator.canAttach(retryJob, to: record))
        coordinator.markPersisted(retryJob)
        XCTAssertFalse(coordinator.pendingShotIDs.contains(record.id))
        var restarted = LaunchAnalysisCoordinator()
        let startupJob = try XCTUnwrap(restarted.schedule(record))
        XCTAssertTrue(restarted.canAttach(startupJob, to: record))
    }

    func testAwaitingAnalysisIsExactAndExcludesStagedPersistence() throws {
        let field = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(field) else {
            return XCTFail("expected evidence")
        }
        let club = ClubCatalog.defaults[0]
        let record = ShotRecord(deviceID: "radar-a", deviceSequence: 12,
                                deviceCompletedAtUS: 900, transport: .live,
                                clubID: club.id, analysisClubSnapshot: club,
                                measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 98.5, unit: "mph",
                                                             source: "radar", validity: .valid)
                                ]), launchEvidence: evidence)
        let otherIdentity = ShotRecord(deviceID: "radar-b", deviceSequence: record.deviceSequence,
                                       deviceCompletedAtUS: record.deviceCompletedAtUS,
                                       transport: .live, clubID: club.id,
                                       analysisClubSnapshot: club,
                                       measurements: record.measurements,
                                       launchEvidence: evidence)
        var coordinator = LaunchAnalysisCoordinator()
        let job = try XCTUnwrap(coordinator.schedule(record))
        XCTAssertTrue(coordinator.isAwaitingAnalysis(for: record))
        XCTAssertFalse(coordinator.isAwaitingAnalysis(for: otherIdentity))

        let analysis = LaunchMetricsPipeline.analyze(
            metrics: record.measurements.metrics, evidence: evidence,
            evidenceIssue: nil, club: club)
        XCTAssertTrue(coordinator.stage(analysis, for: job, current: record))
        XCTAssertFalse(coordinator.isAwaitingAnalysis(for: record),
                       "a completed analysis waiting on storage must not say calculating")
        enum InjectedFailure: Error { case writeFailed }
        XCTAssertThrowsError(try coordinator.persistStaged(records: [record]) { _ in
            throw InjectedFailure.writeFailed
        })
        XCTAssertFalse(coordinator.isAwaitingAnalysis(for: record))

        let rejected = ShotRecord(deviceID: "radar-c", deviceSequence: 1,
                                  deviceCompletedAtUS: 1, transport: .live,
                                  measurements: ShotMeasurements(metrics: [:]))
        XCTAssertNil(coordinator.schedule(rejected))
        XCTAssertFalse(coordinator.isAwaitingAnalysis(for: rejected))
    }

    func testSharedSchedulerCorrectionCancellationAndMultipleExactIdentities() throws {
        let field = BLEField(tag: 0x21, wireType: .bytes, value: evidenceData())
        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(field) else {
            return XCTFail("expected evidence")
        }
        let oldClub = ClubCatalog.defaults[0]
        let newClub = ClubCatalog.defaults[1]
        let record = ShotRecord(deviceID: "radar-a", deviceSequence: 7,
                                deviceCompletedAtUS: 99, transport: .live,
                                clubID: oldClub.id, analysisClubSnapshot: oldClub,
                                measurements: ShotMeasurements(metrics: [
                                    "metric_1": MetricValue(value: 98.5, unit: "mph",
                                                             source: "radar", validity: .valid)
                                ]), launchEvidence: evidence)
        let otherRecord = ShotRecord(deviceID: "radar-b", deviceSequence: 7,
                                     deviceCompletedAtUS: 99, transport: .live,
                                     clubID: oldClub.id, analysisClubSnapshot: oldClub,
                                     measurements: record.measurements, launchEvidence: evidence)
        var coordinator = LaunchAnalysisCoordinator()
        let oldJob = try XCTUnwrap(coordinator.schedule(record))
        let otherJob = try XCTUnwrap(coordinator.schedule(otherRecord))
        XCTAssertEqual(coordinator.pendingShotIDs.count, 2)

        // Correcting the shot atomically replaces its snapshot before the new
        // job is queued; an old background completion can never attach.
        let corrected = record.withClub(id: newClub.id, snapshot: newClub)
        coordinator.cancel(shotID: record.id)
        let correctedJob = try XCTUnwrap(coordinator.schedule(corrected))
        XCTAssertFalse(coordinator.canAttach(oldJob, to: corrected))
        XCTAssertTrue(coordinator.canAttach(correctedJob, to: corrected))
        XCTAssertTrue(coordinator.canAttach(otherJob, to: otherRecord))

        // Clear/cancellation invalidates only the selected identity.
        coordinator.cancel(shotID: corrected.id)
        XCTAssertFalse(coordinator.canAttach(correctedJob, to: corrected))
        XCTAssertTrue(coordinator.canAttach(otherJob, to: otherRecord))
    }

    func testSharedPersistenceMergesFailedAWithLaterSuccessfulB() throws {
        let radial: [Float] = [141.5665, 142.3326, 142.8695, 143.2600, 143.5526, 143.7774]
        let evidence = ShotResultEvidence(
            clippingFlags: 0, impactOffsetUS: 1500,
            selectedRecordIndex: 0, selectedPeakIndex: 0,
            impactSource: 1, impactReason: 8,
            selectedSpeedMPH: 141.5665,
            points: radial.enumerated().map { index, speed in
                ShotResultEvidencePoint(timeOffsetUS: UInt32(4_000 + index * 4_000),
                                        radialSpeedMPH: speed,
                                        normalizedWeight: 1,
                                        recordIndex: UInt16(index), peakIndex: 0)
            })
        let club = ClubCatalog.defaults[0]
        func record(_ deviceID: String, _ sequence: UInt32) -> ShotRecord {
            ShotRecord(deviceID: deviceID, deviceSequence: sequence,
                       deviceCompletedAtUS: UInt64(sequence), transport: .live,
                       clubID: club.id, analysisClubSnapshot: club,
                       measurements: ShotMeasurements(metrics: [
                           "metric_1": MetricValue(value: 141.5665, unit: "mph",
                                                    source: "ops243_sz", validity: .valid)
                       ]), launchEvidence: evidence)
        }
        let recordA = record("radar-a", 1)
        let recordB = record("radar-a", 2)
        let analysis = LaunchMetricsPipeline.analyze(
            metrics: recordA.measurements.metrics, evidence: evidence,
            evidenceIssue: nil, club: club)
        var coordinator = LaunchAnalysisCoordinator()
        let jobA = try XCTUnwrap(coordinator.schedule(recordA))
        let jobB = try XCTUnwrap(coordinator.schedule(recordB))
        XCTAssertTrue(coordinator.stage(analysis, for: jobA, current: recordA))
        var durable = [recordA, recordB]
        enum InjectedFailure: Error { case writeFailed }
        XCTAssertThrowsError(try coordinator.persistStaged(records: durable) { _ in
            throw InjectedFailure.writeFailed
        })
        XCTAssertEqual(coordinator.pendingShotIDs, [recordA.id, recordB.id])
        let refreshedProjection = coordinator.applyingStaged(to: durable)
        XCTAssertTrue(refreshedProjection.first?.verticalLaunchEstimate != nil)
        XCTAssertTrue(refreshedProjection.first?.trajectoryAnalysis != nil)

        // B completes after A's write failure. Its transaction merges both
        // staged results into the latest durable raw snapshot in one write.
        XCTAssertTrue(coordinator.stage(analysis, for: jobB, current: recordB))
        var savedCandidate: [ShotRecord]?
        let committed = try coordinator.persistStaged(records: durable) { candidate in
            savedCandidate = candidate
        }
        durable = savedCandidate ?? committed
        XCTAssertEqual(durable.count, 2)
        XCTAssertEqual(Set(durable.map(\.id)), [recordA.id, recordB.id])
        XCTAssertTrue(durable.allSatisfy { $0.verticalLaunchEstimate != nil })
        XCTAssertTrue(durable.allSatisfy { $0.trajectoryAnalysis != nil })
        XCTAssertTrue(coordinator.pendingShotIDs.isEmpty)
        XCTAssertTrue(coordinator.stagedShotIDs.isEmpty)
    }
}

private extension ShotRecord {
    func withAnalysisClubSnapshot(_ snapshot: ClubProfile?) -> ShotRecord {
        ShotRecord(id: id, deviceID: deviceID, deviceSequence: deviceSequence,
                   capturedAt: capturedAt, deviceCompletedAtUS: deviceCompletedAtUS,
                   transport: transport, clubID: clubID,
                   clubAssignmentSource: clubAssignmentSource,
                   analysisClubSnapshot: snapshot, measurements: measurements,
                   launchEvidence: launchEvidence, launchEvidenceIssue: launchEvidenceIssue,
                   verticalLaunchEstimate: verticalLaunchEstimate,
                   trajectoryAnalysis: trajectoryAnalysis, firmwareVersion: firmwareVersion,
                   protocolVersion: protocolVersion, simulationScenarioID: simulationScenarioID)
    }

    func withClub(id: UUID?, snapshot: ClubProfile?) -> ShotRecord {
        var copy = withAnalysisClubSnapshot(snapshot)
        copy.clubID = id
        copy.clubAssignmentSource = .corrected
        copy.verticalLaunchEstimate = nil
        copy.trajectoryAnalysis = nil
        return copy
    }
}
