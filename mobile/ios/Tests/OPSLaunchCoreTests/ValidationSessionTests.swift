// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchCore

final class ValidationSessionTests: XCTestCase {
    private func store() throws -> ValidationSessionStore { let url = FileManager.default.temporaryDirectory.appendingPathComponent("validation-tests-\(UUID().uuidString)", isDirectory: true); return try ValidationSessionStore(root: url) }

    private func removeSourceKeys(from sessionURL: URL, attemptID: UUID) throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: sessionURL)) as? [String: Any])
        var attempts = try XCTUnwrap(object["attempts"] as? [[String: Any]])
        guard let index = attempts.firstIndex(where: { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == attemptID }) else { XCTFail("legacy fixture attempt missing"); return }
        attempts[index].removeValue(forKey: "sourceShotID")
        attempts[index].removeValue(forKey: "sourceShot")
        attempts[index].removeValue(forKey: "historicalComparisonShots")
        attempts[index].removeValue(forKey: "sourceProvenance")
        object["attempts"] = attempts
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: sessionURL, options: .atomic)
    }

    private func sourceSnapshot(id: UUID, device: String = "device", connection: String = "connection", sequence: UInt32 = 1, completedAtUS: UInt64 = 100, data: Data? = nil, experimental: [ValidationMetricValue] = []) -> ValidationShotSnapshot {
        ValidationShotSnapshot(shotID: id, deviceID: device, connectionID: connection, sequence: sequence, capturedAt: Date(timeIntervalSince1970: 1_700_000_000), completedAtUS: completedAtUS, protocolVersion: "OP/1.0", experimentalValues: experimental, fullShotJSON: data)
    }

    func testSourceUpsertReturnsExistingAndEnrichesWithoutCreatingSecondAttempt() throws {
        let store = try self.store()
        let session = try store.start(settings: .init())
        let shotID = UUID()
        let identity = ValidationSourceCaptureIdentity(deviceID: "device", connectionID: "connection", sequence: 1, completedAtUS: 100)
        let initial = sourceSnapshot(id: shotID, data: Data("initial".utf8))
        let created = try store.upsertSourceAttempt(sessionID: session.id, sourceShot: initial, sourceCaptureIdentity: identity, sourceProfile: "fixture", allowCreate: true)
        let attemptID = try XCTUnwrap(created.attemptID)
        XCTAssertEqual(created, .created(attemptID))
        let reference = try ValidationMetricValue(metric: .carry, value: 25, unit: "yd")
        _ = try store.saveReference(sessionID: session.id, attemptID: attemptID, values: [reference])
        let enriched = sourceSnapshot(id: shotID, data: Data(String(repeating: "enriched", count: 20).utf8), experimental: [.init(unchecked: .carry, value: 33.3, unit: "yd", source: "derived:trajectory-v2")])
        let existing = try store.upsertSourceAttempt(sessionID: session.id, sourceShot: enriched, sourceCaptureIdentity: identity, sourceProfile: "fixture", allowCreate: false)
        XCTAssertEqual(existing, .existing(attemptID))
        let saved = try store.session(id: session.id)
        XCTAssertEqual(saved.attempts.count, 1)
        XCTAssertEqual(saved.attempts[0].referenceValues, [reference])
        XCTAssertEqual(saved.attempts[0].sourceShot?.experimentalValues.first?.value, 33.3)
        XCTAssertEqual(saved.attempts[0].sourceShot?.fullShotJSON, enriched.fullShotJSON)
    }

    func testSourceUpsertKeepsDistinctShotIDsAndRejectsConflictingIdentity() throws {
        let store = try self.store()
        let session = try store.start(settings: .init())
        let identity = ValidationSourceCaptureIdentity(deviceID: "device", connectionID: "connection", sequence: 1, completedAtUS: 100)
        _ = try store.upsertSourceAttempt(sessionID: session.id, sourceShot: sourceSnapshot(id: UUID()), sourceCaptureIdentity: identity, sourceProfile: "fixture", allowCreate: true)
        _ = try store.upsertSourceAttempt(sessionID: session.id, sourceShot: sourceSnapshot(id: UUID()), sourceCaptureIdentity: identity, sourceProfile: "fixture", allowCreate: true)
        XCTAssertEqual(try store.session(id: session.id).attempts.count, 2)
        let shotID = UUID()
        _ = try store.upsertSourceAttempt(sessionID: session.id, sourceShot: sourceSnapshot(id: shotID), sourceCaptureIdentity: identity, sourceProfile: "fixture", allowCreate: true)
        XCTAssertThrowsError(try store.upsertSourceAttempt(sessionID: session.id, sourceShot: sourceSnapshot(id: shotID, sequence: 9), sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "device", connectionID: "connection", sequence: 9, completedAtUS: 900), sourceProfile: "fixture", allowCreate: false)) { error in
            XCTAssertEqual(error as? ValidationModelError, .conflictingSourceIdentity)
        }
        XCTAssertEqual(try store.session(id: session.id).attempts.count, 3)
    }

    func testRepairCoalescesProvenDuplicateSourcesLosslesslyAndPreservesHistory() throws {
        let store = try self.store()
        let session = try store.start(settings: .init())
        let sourceAID = UUID(); let sourceBID = UUID()
        let identityA = ValidationSourceCaptureIdentity(deviceID: "device", connectionID: "connection", sequence: 2, completedAtUS: 200)
        let identityB = ValidationSourceCaptureIdentity(deviceID: "device", connectionID: "connection", sequence: 3, completedAtUS: 300)
        let refs = [
            try ValidationMetricValue(metric: .ballSpeed, value: 15, unit: "mph"),
            try ValidationMetricValue(metric: .carry, value: 25, unit: "yd"),
            try ValidationMetricValue(metric: .total, value: 35, unit: "yd"),
            try ValidationMetricValue(metric: .clubSpeed, value: 45, unit: "mph"),
            try ValidationMetricValue(metric: .verticalLaunch, value: 25, unit: "°"),
            try ValidationMetricValue(metric: .spin, value: 1500, unit: "rpm")
        ]
        let attemptA1 = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: identityA, shotID: sourceAID, referenceValues: refs, shot: sourceSnapshot(id: sourceAID, sequence: 2, completedAtUS: 200, data: Data("a".utf8)), sourceShotID: sourceAID, sourceShot: sourceSnapshot(id: sourceAID, sequence: 2, completedAtUS: 200, data: Data("a".utf8))))
        _ = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: identityA, shotID: sourceAID, referenceValues: refs, shot: sourceSnapshot(id: sourceAID, sequence: 2, completedAtUS: 200, data: Data("a".utf8)), sourceShotID: sourceAID, sourceShot: sourceSnapshot(id: sourceAID, sequence: 2, completedAtUS: 200, data: Data("a".utf8))))
        let attemptB1 = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: identityB, shotID: sourceBID, shot: sourceSnapshot(id: sourceBID, sequence: 3, completedAtUS: 300, data: Data("b-initial".utf8)), sourceShotID: sourceBID, sourceShot: sourceSnapshot(id: sourceBID, sequence: 3, completedAtUS: 300, data: Data("b-initial".utf8))))
        let enrichedB = sourceSnapshot(id: sourceBID, sequence: 3, completedAtUS: 300, data: Data(String(repeating: "b-enriched", count: 20).utf8), experimental: [.init(unchecked: .carry, value: 33.346, unit: "yd", source: "derived:ops-trajectory-v2"), .init(unchecked: .verticalLaunch, value: 38.2, unit: "°", source: "ops-experimental-iq-flight-v1")])
        _ = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: identityB, shotID: sourceBID, shot: enrichedB, sourceShotID: sourceBID, sourceShot: enrichedB))
        _ = try store.importPhoto(sessionID: session.id, attemptID: attemptA1.id, data: Data([1, 2, 3]), filename: "a-1.jpg", mimeType: "image/jpeg")
        _ = try store.importPhoto(sessionID: session.id, attemptID: attemptA1.id, data: Data([4, 5, 6]), filename: "a-2.jpg", mimeType: "image/jpeg")
        _ = try store.importPhoto(sessionID: session.id, attemptID: attemptB1.id, data: Data([7, 8, 9]), filename: "b.jpg", mimeType: "image/jpeg")
        let repaired = try store.repairDuplicateSources(sessionID: session.id)
        XCTAssertEqual(repaired.attempts.count, 2)
        XCTAssertEqual(repaired.attempts.flatMap(\.photos).count, 3)
        XCTAssertEqual(repaired.attempts.first(where: { $0.sourceShotID == sourceAID })?.referenceValues.count, 6)
        XCTAssertEqual(repaired.attempts.first(where: { $0.sourceShotID == sourceBID })?.sourceShot?.experimentalValues.count, 2)
        XCTAssertEqual(repaired.repairHistory.count, 2)
        XCTAssertEqual(Set(repaired.repairHistory.flatMap { $0.originalAttempts.map(\.id) }).count, 4)
        XCTAssertTrue(repaired.repairHistory.contains { $0.canonicalAttemptID == attemptA1.id })
        let thirdSourceID = UUID()
        let third = try store.upsertSourceAttempt(
            sessionID: session.id,
            sourceShot: sourceSnapshot(id: thirdSourceID, sequence: 9, completedAtUS: 900),
            sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "device", connectionID: "connection", sequence: 9, completedAtUS: 900),
            sourceProfile: "fixture", allowCreate: true)
        XCTAssertNotNil(third.attemptID)
        XCTAssertEqual(try store.session(id: session.id).attempts.map(\.ordinal), [1, 2, 3])
        XCTAssertEqual(try store.session(id: session.id).repairHistory.flatMap { $0.originalAttempts }.count, 4)
    }

    func testRepairFlagsConflictingReferencesWithoutDoubleCounting() throws {
        let store = try self.store(); let session = try store.start(settings: .init())
        let shotID = UUID(); let identity = ValidationSourceCaptureIdentity(deviceID: "d", connectionID: "c", sequence: 1, completedAtUS: 1)
        let first = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: identity, shotID: shotID, referenceValues: [try ValidationMetricValue(metric: .carry, value: 25, unit: "yd")], shot: sourceSnapshot(id: shotID), sourceShotID: shotID, sourceShot: sourceSnapshot(id: shotID)))
        _ = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: identity, shotID: shotID, referenceValues: [try ValidationMetricValue(metric: .carry, value: 26, unit: "yd")], shot: sourceSnapshot(id: shotID), sourceShotID: shotID, sourceShot: sourceSnapshot(id: shotID)))
        let repaired = try store.repairDuplicateSources(sessionID: session.id)
        let canonical = try XCTUnwrap(repaired.attempts.first)
        XCTAssertEqual(canonical.id, first.id)
        XCTAssertEqual(canonical.referenceConflicts.first?.metric, .carry)
        XCTAssertTrue(ValidationComparison.compare(session: repaired).rows.first?.values.isEmpty == true)
    }

    func testValidationSnapshotMapsAcceptedProtocolMetricsOnlyWhenPresentAndValid() throws {
        let record = ShotRecord(deviceID: "device", deviceSequence: 3, deviceCompletedAtUS: 4248891660, measurements: ShotMeasurements(metrics: [
            "metric_1": MetricValue(value: 41.1375, unit: "mph", source: "ops243_iq", validity: .valid, kind: "MEASURED", present: true),
            "metric_2": MetricValue(value: 34.9262, unit: "mph", source: "ops243_iq", validity: .valid, kind: "MEASURED", present: true),
            "metric_5": MetricValue(value: nil, unit: "rpm", source: "ops243_iq", validity: .invalid, reason: "snr_too_low", kind: "MEASURED", present: false)
        ]))
        let snapshot = ValidationShotSnapshot(shot: record)
        XCTAssertEqual(snapshot.sensorValues.first(where: { $0.metric == .ballSpeed })?.value, 41.1375)
        XCTAssertEqual(snapshot.sensorValues.first(where: { $0.metric == .clubSpeed })?.value, 34.9262)
        XCTAssertNil(snapshot.sensorValues.first(where: { $0.metric == .spin }))
    }

    func testSuppliedArchiveReplayRepairsSourcesAndRebuildsMetricProjection() throws {
        guard let fixturePath = ProcessInfo.processInfo.environment["OPSLAUNCH_VALIDATION_REPLAY_ROOT"] else {
            throw XCTSkip("Set OPSLAUNCH_VALIDATION_REPLAY_ROOT to run the supplied archive replay")
        }
        let fixture = URL(fileURLWithPath: fixturePath, isDirectory: true)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let original = try decoder.decode(ValidationSession.self, from: Data(contentsOf: fixture.appendingPathComponent("session.json")))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-supplied-replay-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root)
        _ = try store.start(settings: original.settings, id: original.id, now: original.createdAt)
        for attempt in original.attempts { _ = try store.addAttempt(sessionID: original.id, attempt: attempt, now: attempt.createdAt) }
        for photo in original.attempts.flatMap(\.photos) {
            let source = fixture.appendingPathComponent(photo.relativePath)
            let destination = root.appendingPathComponent("sessions", isDirectory: true)
                .appendingPathComponent(original.id.uuidString, isDirectory: true)
                .appendingPathComponent(photo.relativePath)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        }
        let repaired = try store.repairDuplicateSources(sessionID: original.id)
        XCTAssertEqual(repaired.attempts.count, 2)
        XCTAssertEqual(repaired.attempts.map(\.ordinal), [1, 2])
        XCTAssertEqual(repaired.attempts.flatMap(\.photos).count, 3)
        XCTAssertEqual(repaired.attempts.flatMap(\.referenceValues).count, 6)
        XCTAssertEqual(repaired.repairHistory.last?.originalAttempts.count, 2)
        let source2 = try XCTUnwrap(repaired.attempts.first(where: { $0.sourceShotID == UUID(uuidString: "104B6540-8ADC-4F09-A558-C1DC78122191") }))
        XCTAssertEqual(source2.sourceShot?.sensorValues.first(where: { $0.metric == .ballSpeed })?.value ?? 0, 41.13752365112305, accuracy: 0.000001)
        XCTAssertEqual(source2.sourceShot?.sensorValues.first(where: { $0.metric == .clubSpeed })?.value ?? 0, 34.92616271972656, accuracy: 0.000001)
        XCTAssertNil(source2.sourceShot?.sensorValues.first(where: { $0.metric == .spin }))
        let source1 = try XCTUnwrap(repaired.attempts.first(where: { $0.sourceShotID == UUID(uuidString: "3BF842AE-5C3B-43CC-8851-9D087DCDDE18") }))
        XCTAssertTrue(source1.sourceShot?.sensorValues.isEmpty == true)
        let archive = try ValidationPackageExporter.export(input: store.packageInput(sessionID: original.id), destinationDirectory: root)
        print("SUPPLIED_REPLAY_ZIP=\(archive.path)")
        let package = try store.packageInput(sessionID: original.id)
        XCTAssertEqual(package.photos.count, 3)
    }

    func testOpeningSuppliedArchiveRepairsBeforeListSessionAndExport() throws {
        guard let fixturePath = ProcessInfo.processInfo.environment["OPSLAUNCH_VALIDATION_REPLAY_ROOT"] else {
            throw XCTSkip("Set OPSLAUNCH_VALIDATION_REPLAY_ROOT to run the supplied archive replay")
        }
        let fixture = URL(fileURLWithPath: fixturePath, isDirectory: true)
        let sessionData = try Data(contentsOf: fixture.appendingPathComponent("session.json"))
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let original = try decoder.decode(ValidationSession.self, from: sessionData)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-open-repair-\(UUID().uuidString)", isDirectory: true)
        let sessionDirectory = root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(original.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("pending", isDirectory: true), withIntermediateDirectories: true)
        try sessionData.write(to: sessionDirectory.appendingPathComponent("session.json"), options: .atomic)
        try Data("{\"schemaVersion\":1,\"sessions\":[]}".utf8).write(to: root.appendingPathComponent("index.json"), options: .atomic)
        for photo in original.attempts.flatMap(\.photos) {
            let source = fixture.appendingPathComponent(photo.relativePath)
            let destination = sessionDirectory.appendingPathComponent(photo.relativePath)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        }

        // No store existed before this point: exercise production open, list,
        // session load, export, then a new source after repair.
        let store = try ValidationSessionStore(root: root)
        let summaries = try store.list()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries.first?.attemptCount, 2)
        let opened = try store.session(id: original.id)
        XCTAssertEqual(opened.attempts.count, 2)
        XCTAssertEqual(opened.attempts.map(\.ordinal), [1, 2])
        XCTAssertEqual(opened.attempts.flatMap(\.photos).count, 3)
        XCTAssertEqual(opened.attempts.flatMap(\.referenceValues).count, 6)
        XCTAssertEqual(opened.repairHistory.flatMap { $0.originalAttempts }.count, 4)
        let source2ID = UUID(uuidString: "104B6540-8ADC-4F09-A558-C1DC78122191")!
        let source2 = try XCTUnwrap(opened.attempts.first(where: { $0.sourceShotID == source2ID }))
        XCTAssertEqual(source2.sourceShot?.sensorValues.first(where: { $0.metric == .ballSpeed })?.value ?? 0, 41.13752365112305, accuracy: 0.000001)
        XCTAssertEqual(source2.sourceShot?.sensorValues.first(where: { $0.metric == .clubSpeed })?.value ?? 0, 34.92616271972656, accuracy: 0.000001)
        let archive = try ValidationPackageExporter.export(input: store.packageInput(sessionID: original.id), destinationDirectory: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        print("AUTO_OPEN_REPLAY_ZIP=\(archive.path)")
        let thirdSourceID = UUID()
        _ = try store.upsertSourceAttempt(sessionID: original.id,
                                          sourceShot: sourceSnapshot(id: thirdSourceID, sequence: 99, completedAtUS: 9_900),
                                          sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "new-device", connectionID: "new-connection", sequence: 99, completedAtUS: 9_900),
                                          sourceProfile: "fixture", allowCreate: true)
        let afterThird = try store.session(id: original.id)
        XCTAssertEqual(afterThird.attempts.map(\.ordinal), [1, 2, 3])
        XCTAssertEqual(afterThird.repairHistory.flatMap { $0.originalAttempts }.count, 4)
    }

    func testGoodArchiveReopensWhenCorruptMissingAndFutureSessionsAreIndexed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-mixed-reopen-\(UUID().uuidString)", isDirectory: true)
        let initial = try ValidationSessionStore(root: root)
        let good = try initial.start(settings: .init(sourceLabel: "Good archive"))
        let goodSessionURL = root.appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(good.id.uuidString, isDirectory: true)
            .appendingPathComponent("session.json")
        var indexObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("index.json")), options: []) as? [String: Any])
        var summaries = try XCTUnwrap(indexObject["sessions"] as? [[String: Any]])
        let template: [String: Any] = try XCTUnwrap(summaries.first)
        let corruptID = UUID(); let missingID = UUID(); let futureID = UUID()
        for id in [corruptID, futureID] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true), withIntermediateDirectories: true)
        }
        try Data("not-json".utf8).write(to: root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(corruptID.uuidString, isDirectory: true).appendingPathComponent("session.json"), options: .atomic)
        var futureObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: goodSessionURL), options: []) as? [String: Any])
        futureObject["id"] = futureID.uuidString; futureObject["schemaVersion"] = 99
        try JSONSerialization.data(withJSONObject: futureObject, options: [.sortedKeys]).write(to: root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(futureID.uuidString, isDirectory: true).appendingPathComponent("session.json"), options: .atomic)
        for id in [corruptID, missingID, futureID] {
            var summary = template; summary["id"] = id.uuidString; summaries.append(summary)
        }
        indexObject["sessions"] = summaries
        try JSONSerialization.data(withJSONObject: indexObject, options: [.sortedKeys]).write(to: root.appendingPathComponent("index.json"), options: .atomic)

        let reopened = try ValidationSessionStore(root: root)
        let listed = try reopened.list()
        XCTAssertTrue(listed.contains { $0.id == good.id })
        XCTAssertNoThrow(try reopened.session(id: good.id))
        XCTAssertThrowsError(try reopened.session(id: corruptID)) { XCTAssertTrue($0 is ValidationStoreError) }
        XCTAssertThrowsError(try reopened.session(id: futureID)) { XCTAssertEqual($0 as? ValidationStoreError, .unsupportedSchema(found: 99, supported: 1)) }
        XCTAssertThrowsError(try reopened.session(id: missingID)) { XCTAssertEqual($0 as? ValidationStoreError, .missingSession) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(corruptID.uuidString, isDirectory: true).appendingPathComponent("session.json").path))
    }

    func testDeletingSessionRemovesItImmediatelyAndAfterReopen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-delete-" + UUID().uuidString, isDirectory: true)
        let store = try ValidationSessionStore(root: root)
        let deleted = try store.start(settings: .init(sourceLabel: "Delete me"))
        let retained = try store.start(settings: .init(sourceLabel: "Keep me"))

        try store.delete(sessionID: deleted.id)

        XCTAssertEqual(try store.list().map { $0.id }, [retained.id])
        XCTAssertThrowsError(try store.session(id: deleted.id)) { error in
            XCTAssertEqual(error as? ValidationStoreError, .missingSession)
        }
        XCTAssertNoThrow(try store.delete(sessionID: deleted.id))

        let reopened = try ValidationSessionStore(root: root)
        XCTAssertEqual(try reopened.list().map { $0.id }, [retained.id])
        XCTAssertEqual(try reopened.session(id: retained.id).settings.sourceLabel, "Keep me")
    }

    func testDeletingGhostSummaryRemovesItAndIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-delete-ghost-" + UUID().uuidString, isDirectory: true)
        let store = try ValidationSessionStore(root: root)
        let ghost = try store.start(settings: .init(sourceLabel: "Ghost"))
        let retained = try store.start(settings: .init(sourceLabel: "Retained"))
        let ghostDirectory = root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(ghost.id.uuidString, isDirectory: true)
        try FileManager.default.removeItem(at: ghostDirectory)

        XCTAssertTrue(try store.list().contains(where: { $0.id == ghost.id }))
        try store.delete(sessionID: ghost.id)
        XCTAssertFalse(try store.list().contains(where: { $0.id == ghost.id }))
        XCTAssertTrue(try store.list().contains(where: { $0.id == retained.id }))

        let reopened = try ValidationSessionStore(root: root)
        XCTAssertFalse(try reopened.list().contains(where: { $0.id == ghost.id }))
        XCTAssertNoThrow(try reopened.delete(sessionID: ghost.id))
    }

    func testDeletingSessionPreservesUnrelatedCorruptArchiveSummary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-delete-corrupt-" + UUID().uuidString, isDirectory: true)
        let store = try ValidationSessionStore(root: root)
        let deleted = try store.start(settings: .init(sourceLabel: "Delete me"))
        let corrupt = try store.start(settings: .init(sourceLabel: "Corrupt archive"))
        let corruptURL = root.appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(corrupt.id.uuidString, isDirectory: true)
            .appendingPathComponent("session.json")
        try Data("not-json".utf8).write(to: corruptURL, options: .atomic)

        try store.delete(sessionID: deleted.id)

        let summaries = try store.list()
        XCTAssertFalse(summaries.contains(where: { $0.id == deleted.id }))
        XCTAssertTrue(summaries.contains(where: { $0.id == corrupt.id }))
        XCTAssertThrowsError(try store.session(id: corrupt.id)) { error in
            guard case .corrupt(let url) = error as? ValidationStoreError else {
                return XCTFail("Expected corrupt archive, got " + String(describing: error))
            }
            XCTAssertEqual(url, corruptURL)
        }
        let reopened = try ValidationSessionStore(root: root)
        XCTAssertTrue(try reopened.list().contains(where: { $0.id == corrupt.id }))
    }

    func testDeletingSessionRemovesOwnedPendingAssetsButPreservesOtherEvidence() throws {
        struct PendingFixture: Codable {
            let id: UUID
            let kind: String
            let sessionID: UUID
            let attemptID: UUID?
            let relativePath: String?
            let identity: RawCaptureIdentity?
            let filename: String?
            let mimeType: String?
            let byteCount: Int
            let crc32: UInt32?
            let complete: Bool
            let reason: String?
            let receivedAt: Date
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-delete-assets-" + UUID().uuidString, isDirectory: true)
        let store = try ValidationSessionStore(root: root)
        let deleted = try store.start(settings: .init(sourceLabel: "Delete me"))
        let retained = try store.start(settings: .init(sourceLabel: "Keep evidence"))
        let deletedAttempt = try store.addAttempt(sessionID: deleted.id)
        let retainedAttempt = try store.addAttempt(sessionID: retained.id)
        _ = try store.importPhoto(sessionID: retained.id, attemptID: retainedAttempt.id, data: Data([1, 2, 3]), filename: "retain.jpg")
        let retainedIdentity = RawCaptureIdentity(deviceID: "device", connectionID: "connection", token: 7, sequence: 1, completedAtUS: 100)
        _ = try store.archiveRaw(sessionID: retained.id, attemptID: retainedAttempt.id, identity: retainedIdentity, data: Data([4, 5, 6]), complete: true)

        let pendingDirectory = root.appendingPathComponent("pending", isDirectory: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let deletedPendingID = UUID(); let retainedPendingID = UUID()
        let deletedPending = PendingFixture(id: deletedPendingID, kind: "raw", sessionID: deleted.id, attemptID: deletedAttempt.id, relativePath: nil, identity: nil, filename: nil, mimeType: nil, byteCount: 0, crc32: nil, complete: false, reason: "in-flight", receivedAt: Date())
        let retainedPending = PendingFixture(id: retainedPendingID, kind: "raw", sessionID: retained.id, attemptID: retainedAttempt.id, relativePath: nil, identity: nil, filename: nil, mimeType: nil, byteCount: 0, crc32: nil, complete: false, reason: "in-flight", receivedAt: Date())
        try encoder.encode(deletedPending).write(to: pendingDirectory.appendingPathComponent(deletedPendingID.uuidString + ".json"), options: .atomic)
        try encoder.encode(retainedPending).write(to: pendingDirectory.appendingPathComponent(retainedPendingID.uuidString + ".json"), options: .atomic)

        try store.delete(sessionID: deleted.id)

        let preserved = try store.session(id: retained.id)
        XCTAssertEqual(preserved.attempts.first?.photos.count, 1)
        XCTAssertEqual(preserved.attempts.first?.rawArchives.map { $0.identity }, [retainedIdentity])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pendingDirectory.appendingPathComponent(deletedPendingID.uuidString + ".json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pendingDirectory.appendingPathComponent(retainedPendingID.uuidString + ".json").path))
    }

    func testArchiveRetainsMoreThanRollingTwentyAndRelaunches() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-relaunch-\(UUID().uuidString)", isDirectory: true); let first = try ValidationSessionStore(root: root); let session = try first.start(settings: .init());
        for index in 0..<25 { let identity = RawCaptureIdentity(deviceID: "device", connectionID: "connection-\(index % 2)", token: UInt64(index + 1), sequence: UInt32(index), completedAtUS: UInt64(index + 100)); _ = try first.addAttempt(sessionID: session.id, attempt: ValidationAttempt(sourceCaptureIdentity: ValidationSourceCaptureIdentity(raw: identity))); _ = try first.archiveRaw(sessionID: session.id, identity: identity, complete: false, reason: "fixture") }
        let reopened = try ValidationSessionStore(root: root).session(id: session.id); XCTAssertEqual(reopened.attempts.count, 25); XCTAssertEqual(reopened.attempts.flatMap(\.rawArchives).count + reopened.rawArchives.count, 25); XCTAssertEqual(reopened.attempts.first?.rawArchives.first?.identity.sequence, 0)
    }

    func testDuplicateRawIdentityIsIdempotentAndConflictingRelinkRejected() throws {
        let store = try self.store(); let session = try store.start(settings: .init()); let identity = RawCaptureIdentity(deviceID: "d", connectionID: "c", token: 1, sequence: 9, completedAtUS: 90); let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(sourceCaptureIdentity: ValidationSourceCaptureIdentity(raw: identity))); _ = try store.archiveRaw(sessionID: session.id, identity: identity, complete: false); _ = try store.archiveRaw(sessionID: session.id, identity: identity, complete: false); XCTAssertEqual(try store.session(id: session.id).attempts.flatMap(\.rawArchives).count, 1)
        let shot = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 9, capturedAt: Date()); _ = try store.relinkAttempt(sessionID: session.id, attemptID: attempt.id, shot: shot); let second = try store.addAttempt(sessionID: session.id); XCTAssertThrowsError(try store.relinkAttempt(sessionID: session.id, attemptID: second.id, shot: shot))
    }

    func testOwnedRawLookupFollowsOriginalSessionAcrossSessionBoundary() throws {
        let store = try self.store()
        let original = try store.start(settings: .init(sourceLabel: "Original"))
        let later = try store.start(settings: .init(sourceLabel: "Later"))
        let originalIdentity = RawCaptureIdentity(deviceID: "device", connectionID: "connection-a",
                                                   token: 23, sequence: 23, completedAtUS: 2_300)
        let laterIdentity = RawCaptureIdentity(deviceID: "device", connectionID: "connection-b",
                                                token: 31, sequence: 31, completedAtUS: 3_100)
        _ = try store.upsertSourceAttempt(
            sessionID: original.id,
            sourceShot: sourceSnapshot(id: UUID(), device: "device", connection: "connection-a",
                                       sequence: 23, completedAtUS: 2_300),
            sourceCaptureIdentity: ValidationSourceCaptureIdentity(raw: originalIdentity),
            sourceProfile: "original", allowCreate: true)
        _ = try store.upsertSourceAttempt(
            sessionID: later.id,
            sourceShot: sourceSnapshot(id: UUID(), device: "device", connection: "connection-b",
                                       sequence: 31, completedAtUS: 3_100),
            sourceCaptureIdentity: ValidationSourceCaptureIdentity(raw: laterIdentity),
            sourceProfile: "later", allowCreate: true)

        XCTAssertEqual(try store.sessionIDForOwnedRaw(identity: originalIdentity), original.id)
        XCTAssertNil(try store.sessionIDForOwnedRaw(identity: RawCaptureIdentity(
            deviceID: "device", connectionID: "connection-a", token: 99,
            sequence: 23, completedAtUS: 2_300)))
    }

    func testRawFirstCaptureReconcilesOnlyAfterFullIdentityMatches() throws {
        let store = try self.store(); let session = try store.start(settings: .init())
        let identity = RawCaptureIdentity(deviceID: "d", connectionID: "c", token: 8, sequence: 4, completedAtUS: 40)
        _ = try store.archiveRaw(sessionID: session.id, identity: identity, complete: false, reason: "raw_first")
        let source = ValidationSourceCaptureIdentity(deviceID: "d", connectionID: "c", sequence: 4, completedAtUS: 40)
        let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(sourceCaptureIdentity: source))
        let saved = try store.session(id: session.id)
        XCTAssertEqual(saved.attempts.first(where: { $0.id == attempt.id })?.rawArchives.map(\.identity), [identity])
        XCTAssertTrue(saved.rawArchives.isEmpty)
        let mismatch = RawCaptureIdentity(deviceID: "d", connectionID: "c", token: 9, sequence: 4, completedAtUS: 40)
        _ = try store.archiveRaw(sessionID: session.id, identity: mismatch, complete: false)
        XCTAssertEqual(try store.session(id: session.id).rawArchives.count, 1)
    }

    func testComparisonConvertsUnitsAndKeepsMissingAndBasisMismatchNil() throws {
        let reference = try ValidationMetricValue(metric: .ballSpeed, value: 100, unit: "mph"); let carry = try ValidationMetricValue(metric: .carry, value: 100, unit: "yd"); let shot = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 1, capturedAt: Date(), sensorValues: [.init(unchecked: .ballSpeed, value: 160.934448, unit: "km/h"), .init(unchecked: .carry, value: 91.44, unit: "m")]); var session = ValidationSession(settings: .init(distanceBasis: .flatCarry)); session.attempts = [ValidationAttempt(status: .saved, referenceValues: [reference, carry], shot: shot)]; let report = ValidationComparison.compare(session: session); XCTAssertEqual(report.rows.first?.values.first?.comparable, true); XCTAssertEqual(report.rows.first?.values.first?.signedError ?? 1, 0, accuracy: 0.0001); XCTAssertEqual(report.rows.first?.values[1].signedError ?? 1, 0, accuracy: 0.0001)
        session.settings.distanceBasis = .total; let mismatch = ValidationComparison.compare(session: session); XCTAssertNil(mismatch.rows.first?.values[1].signedError)
    }

    func testComparisonKeepsNormalAndIQSourcesAsIndependentRows() throws {
        let reference = try ValidationMetricValue(metric: .carry, value: 100, unit: "yd")
        let shot = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 1, capturedAt: Date(), experimentalValues: [
            .init(unchecked: .carry, value: 95, unit: "yd", source: "derived:trajectory-v1"),
            .init(unchecked: .carry, value: 105, unit: "yd", source: "iq:support3:model-v2:device")
        ])
        var session = ValidationSession(settings: .init(distanceBasis: .flatCarry)); session.attempts = [ValidationAttempt(status: .saved, referenceValues: [reference], shot: shot)]
        let report = ValidationComparison.compare(session: session)
        XCTAssertEqual(report.rows.first?.values.count, 2)
        XCTAssertEqual(Set(report.rows.first?.values.map(\.sourceLabel) ?? []), ["derived:trajectory-v1", "iq:support3:model-v2:device"])
        XCTAssertEqual(report.rows.first?.values.first(where: { $0.sourceLabel.hasPrefix("derived:") })?.experimentalSignedError ?? .nan, -5, accuracy: 0.0001)
        XCTAssertEqual(report.rows.first?.values.first(where: { $0.sourceLabel.hasPrefix("iq:") })?.experimentalSignedError ?? .nan, 5, accuracy: 0.0001)
        XCTAssertEqual(report.summaries.count, 2)
    }

    func testComparisonKeepsAcceptedIQSpeedAlongsideSensorSpeed() throws {
        let reference = try ValidationMetricValue(metric: .ballSpeed, value: 150, unit: "km/h")
        let shot = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 1, capturedAt: Date(), sensorValues: [.init(unchecked: .ballSpeed, value: 100, unit: "mph", source: "sensor")], experimentalValues: [.init(unchecked: .ballSpeed, value: 95, unit: "mph", source: "iq:support3:model:device")])
        var session = ValidationSession(); session.attempts = [ValidationAttempt(status: .saved, referenceValues: [reference], shot: shot)]
        let values = ValidationComparison.compare(session: session).rows.first?.values ?? []
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(values.contains { $0.sourceLabel == "sensor:sensor" && $0.signedError != nil })
        XCTAssertTrue(values.contains { $0.sourceLabel.hasPrefix("iq:") && $0.experimentalSignedError != nil })
    }

    func testDiagnosticEvidenceSurvivesBeyondRollingLimitsAndRelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-evidence-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root); let session = try store.start(settings: .init())
        for index in 0..<25 { _ = try store.appendEvidence(sessionID: session.id, evidence: ValidationDiagnosticEvidence(timestamp: Date(), kind: "diagnostic_log", payload: ["timestampUS": String(index), "redacted": "true"])) }
        let reopenedStore = try ValidationSessionStore(root: root); let reopened = try reopenedStore.session(id: session.id)
        XCTAssertEqual(reopened.diagnostics.count, 25)
        XCTAssertEqual(reopened.diagnostics.first?.kind, "diagnostic_log")
    }

    func testStaleEditorSavePreservesLatePhotoRawEvidenceAndAnalysis() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-editor-race-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root); let session = try store.start(settings: .init())
        let shotID = UUID(); let initialShot = ValidationShotSnapshot(shotID: shotID, deviceID: "d", sequence: 1, capturedAt: Date()); let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .draft, sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "d", connectionID: "c", sequence: 1, completedAtUS: 10), shotID: shotID, referenceValues: [], shot: initialShot, sourceShotID: shotID, sourceShot: initialShot))
        let stale = attempt
        let identity = RawCaptureIdentity(deviceID: "d", connectionID: "c", token: 1, sequence: 1, completedAtUS: 10)
        _ = try store.importPhoto(sessionID: session.id, attemptID: attempt.id, data: Data([1, 2, 3]), filename: "late.heic", mimeType: "image/heic")
        _ = try store.archiveRaw(sessionID: session.id, attemptID: attempt.id, identity: identity, complete: false, reason: "late")
        _ = try store.appendEvidence(sessionID: session.id, attemptID: attempt.id, evidence: ValidationDiagnosticEvidence(kind: "late_analysis", payload: ["model": "trajectory-v2"]))
        let lateSnapshot = ValidationShotSnapshot(shotID: shotID, deviceID: "d", sequence: 1, capturedAt: Date(), experimentalValues: [.init(unchecked: .carry, value: 101, unit: "yd", source: "derived:trajectory-v2")])
        _ = try store.updateShotSnapshot(sessionID: session.id, attemptID: attempt.id, snapshot: lateSnapshot)
        let reference = try ValidationMetricValue(metric: .carry, value: 100, unit: "yd")
        _ = try store.saveEditableAttempt(sessionID: session.id, attemptID: stale.id, referenceValues: [reference], status: .saved, notes: "edited after capture")
        let reopened = try ValidationSessionStore(root: root).session(id: session.id); let current = try XCTUnwrap(reopened.attempts.first)
        XCTAssertEqual(current.referenceValues, [reference]); XCTAssertEqual(current.photos.count, 1); XCTAssertEqual(current.rawArchives.count, 1); XCTAssertEqual(current.evidence.count, 1); XCTAssertEqual(current.shot?.experimentalValues.first?.value, 101); XCTAssertEqual(current.notes, "edited after capture")
        _ = try store.unlinkAttempt(sessionID: session.id, attemptID: attempt.id)
        XCTAssertThrowsError(try store.updateShotSnapshot(sessionID: session.id, attemptID: attempt.id, snapshot: lateSnapshot))
        let afterUnlink = try store.session(id: session.id); XCTAssertNil(afterUnlink.attempts.first?.shotID); XCTAssertTrue(afterUnlink.detachedShotIDs.contains(shotID))
    }

    func testRelinkKeepsImmutableSourceContextsAndRawMapping() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-relink-source-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root); let session = try store.start(settings: .init())
        let clubA = UUID(); let clubB = UUID()
        let shotA = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 1, capturedAt: Date(), completedAtUS: 11, clubID: clubA, clubName: "Club A", sensorValues: [.init(unchecked: .ballSpeed, value: 90, unit: "mph", source: "A")])
        let shotB = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 2, capturedAt: Date(), completedAtUS: 22, clubID: clubB, clubName: "Club B", sensorValues: [.init(unchecked: .ballSpeed, value: 95, unit: "mph", source: "B")])
        let attemptA = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "d", connectionID: "c", sequence: 1, completedAtUS: 11), shotID: shotA.shotID, shot: shotA, sourceShotID: shotA.shotID, sourceShot: shotA))
        let reference = try ValidationMetricValue(metric: .ballSpeed, value: 100, unit: "mph")
        let attemptB = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(clubID: clubB, clubName: "Club B", sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "d", connectionID: "c", sequence: 2, completedAtUS: 22), shotID: shotB.shotID, referenceValues: [reference], shot: shotB, sourceShotID: shotB.shotID, sourceShot: shotB))
        _ = try store.archiveRaw(sessionID: session.id, attemptID: attemptB.id, identity: RawCaptureIdentity(deviceID: "d", connectionID: "c", token: 2, sequence: 2, completedAtUS: 22), complete: false)
        _ = try store.unlinkAttempt(sessionID: session.id, attemptID: attemptA.id)
        _ = try store.relinkAttempt(sessionID: session.id, attemptID: attemptB.id, shot: shotA)
        let lateA = ValidationShotSnapshot(shotID: shotA.shotID, deviceID: "d", sequence: 1, capturedAt: shotA.capturedAt, completedAtUS: 11, sensorValues: [.init(unchecked: .ballSpeed, value: 91, unit: "mph", source: "A-late")])
        let lateB = ValidationShotSnapshot(shotID: shotB.shotID, deviceID: "d", sequence: 2, capturedAt: shotB.capturedAt, completedAtUS: 22, sensorValues: [.init(unchecked: .ballSpeed, value: 96, unit: "mph", source: "B-late")])
        _ = try store.updateSourceSnapshot(sessionID: session.id, snapshot: lateA); _ = try store.updateSourceSnapshot(sessionID: session.id, snapshot: lateB)
        let reopened = try store.session(id: session.id); let savedA = try XCTUnwrap(reopened.attempts.first(where: { $0.id == attemptA.id })); let savedB = try XCTUnwrap(reopened.attempts.first(where: { $0.id == attemptB.id }))
        XCTAssertNil(savedA.shotID); XCTAssertEqual(savedA.sourceShotID, shotA.shotID); XCTAssertEqual(savedA.sourceShot?.sensorValues.first?.value, 91); XCTAssertEqual(savedB.shotID, shotA.shotID); XCTAssertEqual(savedB.sourceShotID, shotB.shotID); XCTAssertEqual(savedB.shot?.sensorValues.first?.value, 91); XCTAssertEqual(savedB.sourceShot?.sensorValues.first?.value, 96); XCTAssertEqual(savedB.rawArchives.count, 1)
        let correctedRow = try XCTUnwrap(ValidationComparison.compare(session: reopened).rows.first(where: { $0.attemptID == attemptB.id }))
        XCTAssertEqual(correctedRow.clubID, clubA); XCTAssertEqual(correctedRow.clubName, "Club A")
        let url = try ValidationPackageExporter.export(input: store.packageInput(sessionID: session.id), destinationDirectory: FileManager.default.temporaryDirectory); let archive = try XCTUnwrap(try? Data(contentsOf: url)); XCTAssertTrue(archive.range(of: Data("source-map.json".utf8)) != nil); XCTAssertTrue(archive.range(of: Data("source-shots/".utf8)) != nil)
    }

    func testLegacyArchiveUnlinkPreservesCompatibleFullSnapshotAsSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-legacy-compatible-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root); let session = try store.start(settings: .init())
        let shot = ValidationShotSnapshot(shotID: UUID(), deviceID: "legacy-device", sequence: 7, capturedAt: Date(), completedAtUS: 70, clubName: "Legacy Club", sensorValues: [.init(unchecked: .ballSpeed, value: 95, unit: "mph", source: "legacy")])
        let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, shotID: shot.shotID, shot: shot))
        let sessionURL = root.appendingPathComponent("sessions").appendingPathComponent(session.id.uuidString).appendingPathComponent("session.json")
        try removeSourceKeys(from: sessionURL, attemptID: attempt.id)
        let relaunched = try ValidationSessionStore(root: root)
        _ = try relaunched.unlinkAttempt(sessionID: session.id, attemptID: attempt.id)
        let saved = try XCTUnwrap(relaunched.session(id: session.id).attempts.first)
        XCTAssertNil(saved.shotID); XCTAssertEqual(saved.sourceShotID, shot.shotID); XCTAssertEqual(saved.sourceShot?.shotID, shot.shotID); XCTAssertEqual(saved.sourceProvenance, "legacy_inferred")
        let url = try ValidationPackageExporter.export(input: relaunched.packageInput(sessionID: session.id), destinationDirectory: FileManager.default.temporaryDirectory)
        XCTAssertTrue(try Data(contentsOf: url).range(of: Data("source-shots/".utf8)) != nil)
    }

    func testLegacyArchiveConflictPreservesDetachedContextWithoutInventingSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-legacy-conflict-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root); let session = try store.start(settings: .init())
        let linkedA = ValidationShotSnapshot(shotID: UUID(), deviceID: "device-A", sequence: 1, capturedAt: Date(), completedAtUS: 11, clubName: "A", sensorValues: [.init(unchecked: .ballSpeed, value: 90, unit: "mph", source: "A")])
        let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, sourceCaptureIdentity: ValidationSourceCaptureIdentity(deviceID: "device-B", connectionID: "connection-B", sequence: 2, completedAtUS: 22), shotID: linkedA.shotID, shot: linkedA))
        let rawB = RawCaptureIdentity(deviceID: "device-B", connectionID: "connection-B", token: 22, sequence: 2, completedAtUS: 22)
        _ = try store.archiveRaw(sessionID: session.id, attemptID: attempt.id, identity: rawB, complete: false, reason: "legacy-conflict")
        let sessionURL = root.appendingPathComponent("sessions").appendingPathComponent(session.id.uuidString).appendingPathComponent("session.json")
        try removeSourceKeys(from: sessionURL, attemptID: attempt.id)
        let relaunched = try ValidationSessionStore(root: root)
        _ = try relaunched.unlinkAttempt(sessionID: session.id, attemptID: attempt.id)
        let saved = try XCTUnwrap(relaunched.session(id: session.id).attempts.first)
        XCTAssertNil(saved.sourceShotID); XCTAssertNil(saved.sourceShot); XCTAssertEqual(saved.sourceProvenance, "unknown_legacy_conflict"); XCTAssertEqual(saved.historicalComparisonShots.map(\.shotID), [linkedA.shotID]); XCTAssertEqual(saved.rawArchives.first?.identity, rawB)
        let url = try ValidationPackageExporter.export(input: relaunched.packageInput(sessionID: session.id), destinationDirectory: FileManager.default.temporaryDirectory)
        let archive = try Data(contentsOf: url)
        XCTAssertTrue(archive.range(of: Data("historical-shots/".utf8)) != nil); XCTAssertTrue(archive.range(of: Data("source-map.json".utf8)) != nil)
    }

    func testRepresentativePackageRetainsStatusesSourcesAndRawBeyondTwenty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-representative-\(UUID().uuidString)", isDirectory: true); let store = try ValidationSessionStore(root: root); let session = try store.start(settings: .init(sourceLabel: "Representative & Monitor", distanceBasis: .flatCarry))
        _ = try store.appendEvidence(sessionID: session.id, evidence: ValidationDiagnosticEvidence(kind: "diagnostic_baseline", payload: ["recordCount": "2", "redacted": "true"]))
        _ = try store.appendEvidence(sessionID: session.id, evidence: ValidationDiagnosticEvidence(kind: "diagnostic_log", payload: ["timestampUS": "100", "purpose": "fixture", "redacted": "true"]))
        for index in 0..<25 {
            let identity = RawCaptureIdentity(deviceID: "device", connectionID: "connection", token: UInt64(index + 1), sequence: UInt32(index), completedAtUS: UInt64(index + 10))
            let source = ValidationSourceCaptureIdentity(deviceID: identity.deviceID, connectionID: identity.connectionID, sequence: identity.sequence, completedAtUS: identity.completedAtUS)
            if index == 0 { _ = try store.archiveRaw(sessionID: session.id, identity: identity, data: Data([0, 1, 2, 3]), complete: true) }
            let reference = try ValidationMetricValue(metric: .ballSpeed, value: 100, unit: "mph")
            let carryReference = try ValidationMetricValue(metric: .carry, value: 100, unit: "yd")
            let shot = (index == 2 || index == 3) ? nil : ValidationShotSnapshot(shotID: UUID(), deviceID: "device", sequence: UInt32(index), capturedAt: Date(), completedAtUS: identity.completedAtUS, sensorValues: [.init(unchecked: .ballSpeed, value: 95, unit: "mph", source: "sensor")], experimentalValues: [.init(unchecked: .carry, value: 98, unit: "yd", source: "derived:trajectory-v1"), .init(unchecked: .carry, value: 102, unit: "yd", source: "iq:support3:model-v2:device")])
            let status: ValidationAttemptStatus = index == 1 ? .skipped : (index == 2 ? .awaitingImageInterpretation : (index == 4 ? .incomplete : .saved))
            let referenceValues = index == 1 || index == 2 || index == 4 ? [] : [reference, carryReference]
            let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: status, clubName: "Club \(index)", sourceCaptureIdentity: source, referenceValues: referenceValues, shot: shot))
            if index == 0 || index == 2 { _ = try store.importPhoto(sessionID: session.id, attemptID: attempt.id, data: Data([0xff, 0xd8, 0xff]), filename: "first.heic", mimeType: "image/heic") }
            if index > 0 { _ = try store.archiveRaw(sessionID: session.id, attemptID: attempt.id, identity: identity, complete: false, reason: "fixture_incomplete") }
        }
        let reopenedStore = try ValidationSessionStore(root: root); let reopened = try reopenedStore.session(id: session.id)
        let report = ValidationComparison.compare(session: reopened)
        XCTAssertEqual(reopened.attempts.count, 25); XCTAssertEqual(reopened.attempts.flatMap(\.rawArchives).count, 25); XCTAssertEqual(reopened.diagnostics.count, 2); XCTAssertTrue(reopened.attempts.contains { $0.status == .skipped }); XCTAssertTrue(reopened.attempts.contains { $0.photos.count == 1 }); XCTAssertTrue(report.summaries.contains { $0.sourceLabel.hasPrefix("sensor:") }); XCTAssertTrue(report.summaries.contains { $0.sourceLabel.hasPrefix("derived:") }); XCTAssertTrue(report.summaries.contains { $0.sourceLabel.hasPrefix("iq:") })
        let url = try ValidationPackageExporter.export(input: reopenedStore.packageInput(sessionID: session.id), destinationDirectory: FileManager.default.temporaryDirectory)
        print("VALIDATION_REPRESENTATIVE_ZIP=\(url.path)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testStoredZIPRejectsProjectedZIP32OverflowWithoutTrap() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("validation-sparse-\(UUID().uuidString).bin")
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("validation-overflow-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: archive) }
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let handle = try FileHandle(forWritingTo: source); try handle.truncate(atOffset: UInt64(UInt32.max) - 10); try handle.close()
        let writer = try ValidationStoredZIPWriter(url: archive)
        XCTAssertThrowsError(try writer.append(name: "near-limit.bin", fileURL: source)) { error in XCTAssertEqual(error as? ValidationExportError, .archiveTooLarge) }
    }

    func testStoredZIPRejectsCentralDirectoryBoundaryBeforeWritingEntry() throws {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("validation-central-overflow-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: archive) }
        let writer = try ValidationStoredZIPWriter(url: archive, testingInitialOffset: UInt64(UInt32.max) - 40)
        XCTAssertThrowsError(try writer.append(name: "fit.bin", data: Data([0]))) { error in XCTAssertEqual(error as? ValidationExportError, .archiveTooLarge) }
    }

    func testExporterProducesZipWithEscapedWorkbookAndMissingManifest() throws {
        let store = try self.store(); var session = try store.start(settings: .init(sourceLabel: "Monitor & <A>")); let shot = ValidationShotSnapshot(shotID: UUID(), deviceID: "d", sequence: 1, capturedAt: Date(), sensorValues: [.init(unchecked: .ballSpeed, value: 95, unit: "mph", source: "sensor")]); let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved, clubName: "=Unsafe", referenceValues: [try ValidationMetricValue(metric: .ballSpeed, value: 100, unit: "mph")], shot: shot)); var updated = attempt; updated.notes = "<needs escaping>"; _ = try store.updateAttempt(sessionID: session.id, attempt: updated); _ = try store.importPhoto(sessionID: session.id, attemptID: attempt.id, data: Data([1, 2, 3]), filename: "fixture.jpg"); session = try store.session(id: session.id); let url = try ValidationPackageExporter.export(input: store.packageInput(sessionID: session.id), destinationDirectory: FileManager.default.temporaryDirectory); print("VALIDATION_ZIP=\(url.path)"); let bytes = try Data(contentsOf: url); XCTAssertEqual(Array(bytes.prefix(4)), [0x50, 0x4b, 0x03, 0x04]); XCTAssertTrue(bytes.range(of: Data("comparison.xlsx".utf8)) != nil); XCTAssertTrue(bytes.count > 500)
    }

    func testExporterKeepsMetadataAndWorkbookWhenRegisteredAssetsAreUnavailable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-placeholder-\(UUID().uuidString)", isDirectory: true)
        let store = try ValidationSessionStore(root: root)
        let session = try store.start(settings: .init(sourceLabel: "Placeholder assets"))
        let attempt = try store.addAttempt(sessionID: session.id, attempt: ValidationAttempt(status: .saved))
        let photo = try store.importPhoto(sessionID: session.id, attemptID: attempt.id, data: Data([1, 2, 3]), filename: "placeholder.jpg")
        let original = try store.importPhoto(sessionID: session.id, attemptID: attempt.id, data: Data([4, 5, 6]), filename: "original.jpg")
        let identity = RawCaptureIdentity(deviceID: "device", connectionID: "connection", token: 1, sequence: 1, completedAtUS: 100)
        let raw = try store.archiveRaw(sessionID: session.id, attemptID: attempt.id, identity: identity, data: Data([7, 8, 9]), complete: true)

        let sessionDirectory = root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(session.id.uuidString, isDirectory: true)
        let photoURL = sessionDirectory.appendingPathComponent(photo.relativePath)
        try FileManager.default.removeItem(at: photoURL)
        try FileManager.default.createDirectory(at: photoURL, withIntermediateDirectories: false)
        let rawURL = sessionDirectory.appendingPathComponent(raw.relativePath!)
        try FileManager.default.removeItem(at: rawURL)
        try FileManager.default.createDirectory(at: rawURL, withIntermediateDirectories: false)

        let archive = try ValidationPackageExporter.export(input: store.packageInput(sessionID: session.id), destinationDirectory: root)
        let entries = try archiveEntries(archive)
        XCTAssertTrue(entries.contains("manifest.json"))
        XCTAssertTrue(entries.contains("photos/index.json"))
        XCTAssertTrue(entries.contains("comparison.csv"))
        XCTAssertTrue(entries.contains("comparison.xlsx"))
        XCTAssertTrue(entries.contains("photos/\(original.id.uuidString).jpg"))
        XCTAssertFalse(entries.contains("photos/\(photo.id.uuidString).jpg"))
        XCTAssertFalse(entries.contains("raw/\(raw.id.uuidString).oprc"))
        let manifest = try archiveJSON(archive, path: "manifest.json")
        let statuses = Dictionary(uniqueKeysWithValues: manifest.compactMap { row -> (String, String)? in
            guard let path = row["path"], let status = row["status"] else { return nil }
            return (path, status)
        })
        XCTAssertEqual(statuses[photo.relativePath], "missing")
        XCTAssertEqual(statuses[raw.relativePath!], "missing")
        let photoIndex = try archiveJSON(archive, path: "photos/index.json")
        let missingPhoto = try XCTUnwrap(photoIndex.first(where: { $0["id"] == photo.id.uuidString }))
        XCTAssertEqual(missingPhoto["path"], "photos/\(photo.id.uuidString).jpg")
        XCTAssertEqual(missingPhoto["sourcePath"], photo.relativePath)
        XCTAssertEqual(missingPhoto["status"], "missing")
    }

    func testExporterUsesDistinctURLsForRepeatedTimestamp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("validation-export-repeat-\(UUID().uuidString)", isDirectory: true)
        let store = try self.store()
        let session = try store.start(settings: .init(sourceLabel: "Repeated export"))
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)

        let first = try ValidationPackageExporter.export(
            input: store.packageInput(sessionID: session.id),
            destinationDirectory: root,
            timestamp: timestamp)
        let second = try ValidationPackageExporter.export(
            input: store.packageInput(sessionID: session.id),
            destinationDirectory: root,
            timestamp: timestamp)

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(try archiveEntries(first), try archiveEntries(second))
    }

    private func archiveEntries(_ archive: URL) throws -> Set<String> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z1", archive.path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return Set(String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init))
    }

    private func archiveJSON(_ archive: URL, path: String) throws -> [[String: String]] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", archive.path, path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return try JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile()) as! [[String: String]]
    }
}
