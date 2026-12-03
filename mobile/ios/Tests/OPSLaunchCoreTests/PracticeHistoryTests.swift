import XCTest
@testable import OPSLaunchCore

final class PracticeHistoryTests: XCTestCase {
    private func shot(_ id: UUID = UUID(), at date: Date,
                      device: String = "radar", transport: ShotTransport = .live) -> ShotRecord {
        ShotRecord(id: id, deviceID: device, deviceSequence: UInt32.random(in: 1...UInt32.max),
                   capturedAt: date, transport: transport,
                   measurements: ShotMeasurements(metrics: [
                       "metric_1": MetricValue(value: 120, unit: "mph", source: "radar", validity: .valid)
                   ]))
    }

    func testHistorySelectionFollowsOnlyTheFirstDurableShotOfANewLiveSession() {
        let oldID = UUID()
        let newID = UUID()
        let oldSession = PracticeSession(id: oldID, deviceID: "radar", transport: .live,
                                          startedAt: Date(timeIntervalSince1970: 1),
                                          lastAcceptedAt: Date(timeIntervalSince1970: 2))
        let newSession = PracticeSession(id: newID, deviceID: "radar", transport: .live,
                                          startedAt: Date(timeIntervalSince1970: 3),
                                          lastAcceptedAt: Date(timeIntervalSince1970: 4))
        var selection = PracticeHistorySelection(scope: .allTime, lastSessionID: oldID)

        XCTAssertTrue(selection.followingNewLiveSession(previousActiveSessionID: oldID,
                                                        newActiveSessionID: newID,
                                                        existingSessionIDs: [oldID],
                                                        sessions: [newSession, oldSession]))
        XCTAssertEqual(selection.scope, .session(newID))
        XCTAssertEqual(selection.lastSessionID, newID)

        XCTAssertFalse(selection.followingNewLiveSession(previousActiveSessionID: newID,
                                                         newActiveSessionID: newID,
                                                         existingSessionIDs: [oldID, newID],
                                                         sessions: [newSession, oldSession]))
        XCTAssertFalse(selection.followingNewLiveSession(previousActiveSessionID: newID,
                                                         newActiveSessionID: oldID,
                                                         existingSessionIDs: [oldID, newID],
                                                         sessions: [newSession, oldSession]))
    }

    func testBoundaryPolicyAndNoEmptyManualSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        let first = try XCTUnwrap(repository.sessions.first?.id)
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(30 * 60 - 1))))
        XCTAssertEqual(repository.sessions.count, 1)
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(60 * 60 - 1))))
        XCTAssertEqual(repository.sessions.count, 2)
        try repository.requestNewSession()
        XCTAssertEqual(repository.sessions.count, 2)
        let manual = shot(at: start.addingTimeInterval(60 * 60))
        XCTAssertTrue(try repository.append(manual))
        XCTAssertEqual(repository.sessions.count, 3)
        XCTAssertEqual(repository.shots.last(where: { $0.id == manual.id })?.sessionID,
                       repository.sessions.first?.id)
        XCTAssertNotNil(first)
    }

    func testDeviceChangeAndClockCorrectionDoNotMergeWrongly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let a = shot(at: date)
        let b = shot(at: date.addingTimeInterval(10), device: "radar-b")
        let c = shot(at: date.addingTimeInterval(-10), device: "radar-b")
        XCTAssertTrue(try repository.append(a))
        XCTAssertTrue(try repository.append(b))
        XCTAssertTrue(try repository.append(c))
        XCTAssertEqual(repository.sessions.count, 2)
        XCTAssertNotEqual(repository.shots.first(where: { $0.id == a.id })?.sessionID,
                          repository.shots.first(where: { $0.id == b.id })?.sessionID)
        XCTAssertEqual(repository.shots.first(where: { $0.id == b.id })?.sessionID,
                       repository.shots.first(where: { $0.id == c.id })?.sessionID)
    }

    func testNextBoundaryUsesPreviousAcceptanceAfterClockReversal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_700_050_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(10))))
        let reversed = shot(at: start.addingTimeInterval(-10))
        XCTAssertTrue(try repository.append(reversed))
        let current = try XCTUnwrap(repository.activeSessionID)
        XCTAssertEqual(repository.shots.first(where: { $0.id == reversed.id })?.sessionID, current)
        XCTAssertEqual(repository.sessions.first(where: { $0.id == current })?.startedAt, start)
        XCTAssertEqual(repository.sessions.first(where: { $0.id == current })?.lastAcceptedAt,
                       reversed.capturedAt)

        // Exactly 30 minutes after the previous accepted timestamp must split;
        // comparing against the old wall-clock maximum would incorrectly merge.
        XCTAssertTrue(try repository.append(shot(at: reversed.capturedAt.addingTimeInterval(30 * 60))))
        XCTAssertEqual(repository.sessions.count, 2)
        XCTAssertEqual(try ShotRepository(url: repository.url).sessions.count, 2)
    }

    func testReplaceAllPreservesPersistedActiveSessionAcrossWallClockReversal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_700_060_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        try repository.requestNewSession()
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(-100))))
        let active = try XCTUnwrap(repository.activeSessionID)
        XCTAssertNotEqual(active, repository.shots.first(where: { $0.capturedAt == start })?.sessionID)

        try repository.replaceAll(repository.shots)
        XCTAssertEqual(repository.activeSessionID, active)
        XCTAssertEqual(try ShotRepository(url: repository.url).activeSessionID, active)
    }

    func testFailedWriteKeepsPendingMembershipForRetry() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = parent.appendingPathComponent("shots.json")
        defer { try? FileManager.default.removeItem(at: parent) }
        let repository = try ShotRepository(url: url)
        let original = shot(at: Date())
        let prepared = repository.prepareForAcceptance(original)
        XCTAssertEqual(prepared.sessionID, repository.prepareForAcceptance(original).sessionID)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(prepared))
        XCTAssertTrue(repository.shots.isEmpty)
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(try repository.append(prepared))
        XCTAssertEqual(repository.shots.first?.sessionID, prepared.sessionID)
    }

    func testManualBoundaryPersistsWithoutCreatingAnEmptySession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let start = Date(timeIntervalSince1970: 1_700_200_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        try repository.requestNewSession()
        XCTAssertEqual(repository.sessions.count, 1)
        XCTAssertTrue(repository.snapshot.pendingNewSessionBoundary)

        let reopened = try ShotRepository(url: url)
        XCTAssertTrue(reopened.snapshot.pendingNewSessionBoundary)
        XCTAssertTrue(try reopened.append(shot(at: start.addingTimeInterval(10))))
        XCTAssertEqual(reopened.sessions.count, 2)
        XCTAssertFalse(reopened.snapshot.pendingNewSessionBoundary)
        XCTAssertEqual(reopened.activeSessionID, reopened.shots.first?.sessionID)
        XCTAssertEqual(try ShotRepository(url: url).snapshot.pendingNewSessionBoundary, false)
    }

    func testDelayedOlderRetryCannotMoveActiveSessionBackward() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_700_300_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        let delayed = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(30 * 60)))
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(60 * 60))))
        let current = try XCTUnwrap(repository.activeSessionID)
        XCTAssertTrue(try repository.append(delayed))
        XCTAssertEqual(repository.activeSessionID, current)
        XCTAssertNil(repository.sessions.first(where: { $0.id == current })?.endedAt)
        XCTAssertNotNil(repository.sessions.first(where: { $0.id == delayed.sessionID })?.endedAt)
        XCTAssertEqual(repository.sessions.filter { $0.transport == .live && $0.endedAt == nil }.map(\.id), [current])
        let reopened = try ShotRepository(url: repository.url)
        XCTAssertEqual(reopened.activeSessionID, current)
        XCTAssertNotNil(reopened.sessions.first(where: { $0.id == delayed.sessionID })?.endedAt)
    }

    func testFailedManualFirstAcceptanceConsumesBoundaryForLaterPendingShot() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let start = Date(timeIntervalSince1970: 1_700_360_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        try repository.requestNewSession()

        let first = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(1)))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(first))
        try FileManager.default.removeItem(at: url)

        let later = shot(at: start.addingTimeInterval(10))
        let preparedLater = repository.prepareForAcceptance(later)
        XCTAssertEqual(preparedLater.sessionID, first.sessionID)
        XCTAssertTrue(try repository.append(preparedLater))
        XCTAssertTrue(try repository.append(first))
        XCTAssertEqual(repository.sessions.count, 2)
        XCTAssertEqual(repository.shots.first(where: { $0.id == first.id })?.sessionID, first.sessionID)
        XCTAssertEqual(repository.shots.first(where: { $0.id == later.id })?.sessionID, first.sessionID)
        XCTAssertEqual(repository.sessions.filter { $0.transport == .live && $0.endedAt == nil }.count, 1)
    }

    func testFailedManualAcceptancePersistsConsumedBoundaryBeforeRetryAcrossRelaunch() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let start = Date(timeIntervalSince1970: 1_700_361_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        try repository.requestNewSession()
        let first = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(1)))
        let durableBeforeFailure = try Data(contentsOf: url)

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(first))
        try FileManager.default.removeItem(at: url)
        try durableBeforeFailure.write(to: url)

        let later = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(10)))
        XCTAssertEqual(later.sessionID, first.sessionID)
        XCTAssertTrue(try repository.append(later))
        XCTAssertFalse(repository.snapshot.pendingNewSessionBoundary)

        let reopened = try ShotRepository(url: url)
        let next = shot(at: start.addingTimeInterval(20))
        XCTAssertTrue(try reopened.append(next))
        XCTAssertEqual(reopened.sessions.count, 2)
        XCTAssertEqual(reopened.shots.first(where: { $0.id == next.id })?.sessionID, first.sessionID)
        XCTAssertFalse(reopened.snapshot.pendingNewSessionBoundary)
    }

    func testDelayedOldRetryCannotClearNewManualBoundaryGeneration() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let start = Date(timeIntervalSince1970: 1_700_362_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        try repository.requestNewSession()
        let first = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(1)))
        let durableBeforeFailure = try Data(contentsOf: url)

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(first))
        try FileManager.default.removeItem(at: url)
        try durableBeforeFailure.write(to: url)

        let later = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(10)))
        XCTAssertTrue(try repository.append(later))
        try repository.requestNewSession()
        XCTAssertTrue(repository.snapshot.pendingNewSessionBoundary)
        XCTAssertTrue(try repository.append(first))
        XCTAssertTrue(repository.snapshot.pendingNewSessionBoundary)

        let next = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(20)))
        XCTAssertNotEqual(next.sessionID, first.sessionID)
        XCTAssertTrue(try repository.append(next))
        XCTAssertEqual(repository.sessions.count, 3)
        XCTAssertEqual(repository.shots.first(where: { $0.id == next.id })?.sessionID, next.sessionID)
        XCTAssertFalse(repository.snapshot.pendingNewSessionBoundary)
    }

    func testOldRetryCannotConsumeFailedNewGenerationBeforeRelaunch() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let start = Date(timeIntervalSince1970: 1_700_363_000)
        XCTAssertTrue(try repository.append(shot(at: start)))

        // Generation 1: A allocates P but its durable write fails.
        try repository.requestNewSession()
        let first = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(1)))
        let durableBeforeFirstFailure = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(first))
        try FileManager.default.removeItem(at: url)
        try durableBeforeFirstFailure.write(to: url)

        // B inherits generation 1 and saves P, consuming generation 1.
        let later = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(10)))
        XCTAssertEqual(later.sessionID, first.sessionID)
        XCTAssertTrue(try repository.append(later))
        XCTAssertFalse(repository.snapshot.pendingNewSessionBoundary)

        // Generation 2: C allocates Q but its write fails. An old A retry must
        // not consume this newer request.
        try repository.requestNewSession()
        let second = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(11)))
        XCTAssertNotEqual(second.sessionID, first.sessionID)
        let durableBeforeSecondFailure = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(second))
        try FileManager.default.removeItem(at: url)
        try durableBeforeSecondFailure.write(to: url)

        XCTAssertTrue(try repository.append(first))
        XCTAssertTrue(repository.snapshot.pendingNewSessionBoundary)
        XCTAssertEqual(repository.activeSessionID, first.sessionID)

        // Relaunch before C's retry. D must materialize the requested new
        // group rather than joining the durable P session.
        let reopened = try ShotRepository(url: url)
        let next = shot(at: start.addingTimeInterval(20))
        let preparedNext = reopened.prepareForAcceptance(next)
        XCTAssertNotEqual(preparedNext.sessionID, first.sessionID)
        XCTAssertTrue(try reopened.append(preparedNext))
        XCTAssertEqual(reopened.sessions.count, 3)
        XCTAssertEqual(reopened.activeSessionID, preparedNext.sessionID)
        XCTAssertFalse(reopened.snapshot.pendingNewSessionBoundary)
    }

    func testDelayedRetryDoesNotReopenAClosedExistingSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_700_350_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        let delayed = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(10)))
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(60 * 60))))
        let current = try XCTUnwrap(repository.activeSessionID)
        let original = try XCTUnwrap(delayed.sessionID)
        XCTAssertNotEqual(original, current)
        XCTAssertNotNil(repository.sessions.first(where: { $0.id == original })?.endedAt)

        XCTAssertTrue(try repository.append(delayed))
        XCTAssertEqual(repository.activeSessionID, current)
        XCTAssertNotNil(repository.sessions.first(where: { $0.id == original })?.endedAt)
    }

    func testSchemaOneMigrationPreservesBytesAndReconstructsDeterministically() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let start = Date(timeIntervalSince1970: 1_700_100_000)
        let legacy = [shot(firstID, at: start.addingTimeInterval(60)),
                      shot(secondID, at: start)]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(VersionedStoreEnvelope(schemaVersion: 1, value: legacy))
        try bytes.write(to: url)

        let repository = try ShotRepository(url: url)
        XCTAssertEqual(try Data(contentsOf: repository.legacyBackupURL), bytes)
        XCTAssertEqual(Set(repository.shots.map(\.id)), Set(legacy.map(\.id)))
        XCTAssertEqual(repository.sessions.count, 1)
        XCTAssertEqual(repository.sessions.first?.origin, .reconstructed)
        XCTAssertEqual(repository.shots.compactMap(\.sessionID).count, 2)
        XCTAssertEqual(repository.shots.first?.id, firstID)
        let migrated = try Data(contentsOf: url)
        XCTAssertNotEqual(migrated, bytes)
        let reopened = try ShotRepository(url: url)
        XCTAssertEqual(reopened.snapshot, repository.snapshot)
    }

    func testUnknownOrCorruptHistoryIsLeftUntouched() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let newer = Data("{\"schemaVersion\":99,\"value\":{}}".utf8)
        try newer.write(to: url)
        XCTAssertThrowsError(try ShotRepository(url: url)) { error in
            XCTAssertEqual(error as? LocalStoreError, .newerSchema(found: 99, supported: 2))
        }
        XCTAssertEqual(try Data(contentsOf: url), newer)

        let corrupt = Data("{\"schemaVersion\":2,\"value\":\"broken\"}".utf8)
        try corrupt.write(to: url)
        XCTAssertThrowsError(try ShotRepository(url: url)) { error in
            XCTAssertEqual(error as? LocalStoreError, .invalidStore)
        }
        XCTAssertEqual(try Data(contentsOf: url), corrupt)

        let legacyShot = shot(at: Date(timeIntervalSince1970: 1_700_500_000))
        let legacyBytes = try JSONEncoder().encode(
            VersionedStoreEnvelope(schemaVersion: 1, value: [legacyShot, legacyShot]))
        try legacyBytes.write(to: url)
        XCTAssertThrowsError(try ShotRepository(url: url)) { error in
            XCTAssertEqual(error as? LocalStoreError, .invalidStore)
        }
        XCTAssertEqual(try Data(contentsOf: url), legacyBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("schema1.backup").path))
    }

    func testDuplicateSessionIDsAreRejectedWithoutTrapping() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_700_400_000)
        let record = shot(at: date, device: "radar")
        var linked = record
        linked.sessionID = id
        let session = PracticeSession(id: id, deviceID: "radar", transport: .live,
                                      startedAt: date, lastAcceptedAt: date)
        let snapshot = PracticeHistorySnapshot(shots: [linked], sessions: [session, session],
                                                activeSessionID: id)
        let encoder = JSONEncoder()
        try encoder.encode(VersionedStoreEnvelope(schemaVersion: 2, value: snapshot)).write(to: url)
        XCTAssertThrowsError(try ShotRepository(url: url)) { error in
            XCTAssertEqual(error as? LocalStoreError, .invalidStore)
        }
    }
    func testEncodingFailureIsDistinguishableFromFilesystemFailure() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("shots.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = try ShotRepository(url: url)
        let record = ShotRecord(deviceID: "radar", deviceSequence: 1,
            measurements: ShotMeasurements(metrics: ["metric_1": MetricValue(value: .nan, unit: "mph", source: "test", validity: .valid)]))
        XCTAssertThrowsError(try repository.append(record)) { error in
            XCTAssertTrue(String(describing: error).contains("encodingFailed"), "actual: \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testFilesystemFailureExposesSanitizedErrorCode() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try repository.append(shot(at: Date()))) { error in
            XCTAssertTrue(String(describing: error).contains("filesystemFailed"), "actual: \(error)")
            XCTAssertFalse(String(describing: error).contains(parent.path))
        }
    }

    func testRetryReopensUnavailableRepositoryAndPreservesSixteenAcceptedShots() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let club = UUID()
        let records: [ShotRecord] = (1...16).map { i in
            let metrics: [String: MetricValue] = [
                "metric_1": MetricValue(value: i == 7 ? 199.28 : 71.99, unit: "mph", source: "ops243_sz", validity: .valid, kind: "derived_measurement"),
                "metric_5": MetricValue.absent(unit: "rpm", reason: "no_seam_bins")]
            return ShotRecord(deviceID: "radar", deviceSequence: UInt32(i),
                capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(i)),
                deviceCompletedAtUS: UInt64(i), clubID: club,
                measurements: ShotMeasurements(metrics: metrics), launchEvidenceIssue: .missing)
        }
        try Data("corrupt".utf8).write(to: url)
        let blocked = ShotRepositoryRetry.retry(repository: nil, url: url, records: records)
        XCTAssertNil(blocked.repository)
        XCTAssertEqual(blocked.remaining, records)
        XCTAssertEqual(try Data(contentsOf: url), Data("corrupt".utf8))
        try FileManager.default.removeItem(at: url)
        let recovered = ShotRepositoryRetry.retry(repository: nil, url: url, records: blocked.remaining)
        let repository = try XCTUnwrap(recovered.repository)
        XCTAssertNil(recovered.failure)
        XCTAssertTrue(recovered.remaining.isEmpty)
        XCTAssertEqual(repository.shots.count, 16)
        XCTAssertEqual(Set(repository.shots.map(\.id)), Set(records.map(\.id)))
        XCTAssertEqual(Set(repository.shots.compactMap(\.clubID)), [club])
        XCTAssertEqual(Set(repository.shots.compactMap(\.sessionID)).count, 1)
        let repeated = ShotRepositoryRetry.retry(repository: repository, url: url, records: records)
        XCTAssertTrue(repeated.remaining.isEmpty)
        XCTAssertEqual(try ShotRepository(url: url).shots.count, 16)
    }

    func testSuppliedLiveResultsSaveAndReopenWhenFixtureAvailable() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_DIAGNOSTIC_FIXTURE"] else { throw XCTSkip("No supplied session fixture") }
        let snapshot = try JSONDecoder().decode(DiagnosticsSnapshot.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        XCTAssertEqual(snapshot.shots.count, 16)
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let club = UUID()
        for shot in snapshot.shots {
            let metrics = Dictionary(uniqueKeysWithValues: shot.metrics.map { metric in
                ("metric_\(metric.id)", MetricValue(value: metric.value, unit: metric.unit, source: "diagnostic_fixture", validity: metric.value == nil ? .absent : .valid))
            })
            let record = ShotRecord(deviceID: "radar", deviceSequence: shot.sequence,
                capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(shot.sequence)),
                deviceCompletedAtUS: shot.timestampUS, clubID: club,
                measurements: ShotMeasurements(metrics: metrics), launchEvidenceIssue: .missing)
            XCTAssertTrue(try repository.append(repository.prepareForAcceptance(record)))
        }
        let reopened = try ShotRepository(url: url)
        XCTAssertEqual(reopened.shots.count, 16)
        XCTAssertEqual(reopened.sessions.count, 1)
        XCTAssertEqual(reopened.shots.first(where: { $0.deviceSequence == 7 })?.measurements.metrics["metric_1"]?.value, 199.27999877929688)
        XCTAssertNil(reopened.shots.first(where: { $0.deviceSequence == 16 })?.measurements.metrics["metric_2"]?.value)
        XCTAssertTrue(reopened.shots.allSatisfy { $0.clubID == club && $0.launchEvidenceIssue == .missing })
    }

    func testHistoricalOpenSessionsLoadWithoutDiscardingData() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var shots: [ShotRecord] = []
        var sessions: [PracticeSession] = []
        for i in 0..<3 {
            let time = start.addingTimeInterval(Double(i * 4000))
            let session = PracticeSession(id: UUID(), deviceID: "radar", transport: .live,
                                          startedAt: time, lastAcceptedAt: time)
            var item = shot(at: time); item.sessionID = session.id
            sessions.append(session); shots.append(item)
        }
        let snapshot = PracticeHistorySnapshot(shots: shots, sessions: sessions,
                                               activeSessionID: sessions[2].id)
        let original = try JSONEncoder().encode(VersionedStoreEnvelope(schemaVersion: 2, value: snapshot))
        try original.write(to: url)
        let repository = try ShotRepository(url: url)
        XCTAssertEqual(repository.shots.count, 3)
        XCTAssertEqual(repository.activeSessionID, sessions[2].id)
        let backups = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("schema2-open-sessions") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
        XCTAssertEqual(repository.sessions.filter { $0.endedAt == nil }.count, 1)
        XCTAssertEqual(repository.sessions.filter { $0.closureProvenance == .inferredFromLastAcceptedAt }.count, 2)
        XCTAssertEqual(repository.repairReport?.originalShotCount, 3)
        XCTAssertEqual(repository.repairReport?.repairedSessionCount, 2)
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(8_001))))
        let reopened = try ShotRepository(url: url)
        XCTAssertEqual(reopened.shots.count, 4)
        XCTAssertEqual(reopened.repairReport?.originalShotCount, 3)
        XCTAssertEqual(reopened.repairReport?.repairedSessionCount, 2)
        XCTAssertEqual(reopened.activeSessionID, sessions[2].id)
        XCTAssertEqual(reopened.sessions.filter { $0.endedAt == nil }.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("schema2-open-sessions") }.count, 1)
    }

    func testInstalledPhoneStoreLoadsWhenFixtureAvailable() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_PHONE_STORE_FIXTURE"] else { throw XCTSkip("No phone store fixture") }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        try bytes.write(to: url)
        let repository = try ShotRepository(url: url)
        XCTAssertEqual(repository.shots.count, 11)
        let backups = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("schema2-open-sessions") }
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), bytes)
        XCTAssertEqual(repository.sessions.filter { $0.transport == .live && $0.endedAt == nil }.count, 1)
        XCTAssertEqual(try ShotRepository(url: url).shots.count, 11)
    }

    func testRepairFailuresPreserveOriginalBytes() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent("shots.json")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let sessions = (0..<2).map { i in PracticeSession(id: UUID(), deviceID: "radar", transport: .live,
            startedAt: date.addingTimeInterval(Double(i * 4000)), lastAcceptedAt: date.addingTimeInterval(Double(i * 4000))) }
        let records = sessions.map { session -> ShotRecord in var record = shot(at: session.startedAt); record.sessionID = session.id; return record }
        let snapshot = PracticeHistorySnapshot(shots: records, sessions: sessions, activeSessionID: sessions[1].id)
        let original = try JSONEncoder().encode(VersionedStoreEnvelope(schemaVersion: 2, value: snapshot))
        try original.write(to: url)
        var wroteStore = false
        XCTAssertThrowsError(try ShotRepository(url: url, repairBackupWriter: { _, _ in throw CocoaError(.fileWriteNoPermission) },
            repairStoreWriter: { _, _ in wroteStore = true }))
        XCTAssertFalse(wroteStore)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertThrowsError(try ShotRepository(url: url, repairBackupWriter: { data, target in try data.write(to: target, options: .withoutOverwriting) },
            repairStoreWriter: { _, _ in throw CocoaError(.fileWriteOutOfSpace) }))
        XCTAssertEqual(try Data(contentsOf: url), original)
        let backups = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("schema2-open-sessions") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
    }

    func testSessionRenamePersistsAndMissingNameDecodesAsLegacyNil() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let record = shot(at: Date(timeIntervalSince1970: 1_701_000_000))
        XCTAssertTrue(try repository.append(record))
        let sessionID = try XCTUnwrap(repository.sessions.first?.id)

        try repository.renameSession(id: sessionID, name: "  Morning round  ")
        XCTAssertEqual(repository.sessions.first?.name, "Morning round")
        XCTAssertEqual(try ShotRepository(url: url).sessions.first?.name, "Morning round")

        let named = try XCTUnwrap(repository.sessions.first)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(named)) as? [String: Any])
        object.removeValue(forKey: "name")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(PracticeSession.self, from: legacy)
        XCTAssertNil(decoded.name)

        try repository.renameSession(id: sessionID, name: " \n ")
        XCTAssertNil(repository.sessions.first?.name)
    }

    func testDeletingOneSessionRemovesOnlyItsShotsAndPersists() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let repository = try ShotRepository(url: url)
        let start = Date(timeIntervalSince1970: 1_701_100_000)
        let first = shot(at: start)
        XCTAssertTrue(try repository.append(first))
        let firstSessionID = try XCTUnwrap(repository.shots.first?.sessionID)
        try repository.requestNewSession()
        let second = shot(at: start.addingTimeInterval(1))
        XCTAssertTrue(try repository.append(second))
        let secondSessionID = try XCTUnwrap(repository.shots.first?.sessionID)
        XCTAssertNotEqual(firstSessionID, secondSessionID)

        XCTAssertEqual(try repository.deleteSession(id: firstSessionID), 1)
        XCTAssertNil(repository.shots.first(where: { $0.id == first.id }))
        XCTAssertEqual(repository.shots.map(\.id), [second.id])
        XCTAssertEqual(repository.sessions.map(\.id), [secondSessionID])
        let reopened = try ShotRepository(url: url)
        XCTAssertEqual(reopened.shots.map(\.id), [second.id])
        XCTAssertEqual(reopened.sessions.map(\.id), [secondSessionID])
    }

    func testDeletingCurrentSessionLeavesClosedHistoryAndStartsFreshSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_701_200_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        let closedID = try XCTUnwrap(repository.activeSessionID)
        try repository.requestNewSession()
        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(1))))
        let deletedID = try XCTUnwrap(repository.activeSessionID)
        XCTAssertNotEqual(closedID, deletedID)

        XCTAssertEqual(try repository.deleteSession(id: deletedID), 1)
        XCTAssertNil(repository.activeSessionID)
        XCTAssertEqual(repository.sessions.map(\.id), [closedID])
        XCTAssertNotNil(repository.sessions.first?.endedAt)

        XCTAssertTrue(try repository.append(shot(at: start.addingTimeInterval(2))))
        let freshID = try XCTUnwrap(repository.activeSessionID)
        XCTAssertNotEqual(freshID, deletedID)
        XCTAssertNotEqual(freshID, closedID)
        XCTAssertEqual(repository.sessions.filter { $0.endedAt == nil }.map(\.id), [freshID])
    }

    func testPendingAcceptanceCannotResurrectDeletedSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_701_300_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        let deletedID = try XCTUnwrap(repository.activeSessionID)
        let pending = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(1)))
        XCTAssertEqual(pending.sessionID, deletedID)
        XCTAssertEqual(try repository.deleteSession(id: deletedID), 1)

        XCTAssertTrue(try repository.append(pending))
        let replacementID = try XCTUnwrap(repository.shots.first?.sessionID)
        XCTAssertNotEqual(replacementID, deletedID)
        XCTAssertNil(repository.sessions.first(where: { $0.id == deletedID }))
    }

    func testPendingNewSessionBecomesCurrentAfterItsPreviousOwnerIsDeleted() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ShotRepository(url: directory.appendingPathComponent("shots.json"))
        let start = Date(timeIntervalSince1970: 1_701_350_000)
        XCTAssertTrue(try repository.append(shot(at: start)))
        let deletedID = try XCTUnwrap(repository.activeSessionID)
        try repository.requestNewSession()
        let pending = repository.prepareForAcceptance(shot(at: start.addingTimeInterval(1)))
        let pendingID = try XCTUnwrap(pending.sessionID)
        XCTAssertNotEqual(pendingID, deletedID)

        XCTAssertEqual(try repository.deleteSession(id: deletedID), 1)
        XCTAssertNil(repository.activeSessionID)
        XCTAssertTrue(try repository.append(pending))
        XCTAssertEqual(repository.activeSessionID, pendingID)
        XCTAssertNil(repository.sessions.first(where: { $0.id == pendingID })?.endedAt)
    }

    func testOpenLiveSessionWithoutOwnerRemainsInvalid() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shots.json")
        let start = Date(timeIntervalSince1970: 1_701_400_000)
        let session = PracticeSession(id: UUID(), deviceID: "radar", transport: .live,
                                      startedAt: start, lastAcceptedAt: start)
        var record = shot(at: start); record.sessionID = session.id
        let snapshot = PracticeHistorySnapshot(shots: [record], sessions: [session], activeSessionID: nil)
        try JSONEncoder().encode(VersionedStoreEnvelope(schemaVersion: 2, value: snapshot)).write(to: url)
        XCTAssertThrowsError(try ShotRepository(url: url)) { error in
            XCTAssertEqual(error as? LocalStoreError, .invalidStore)
        }
    }

}
