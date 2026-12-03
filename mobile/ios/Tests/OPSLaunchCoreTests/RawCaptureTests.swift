import XCTest
@testable import OPSLaunchCore

final class RawCaptureTests: XCTestCase {
    func testModeRepliesRespectNewerIntentAndShotMatchingIsExact() {
        XCTAssertEqual(RawCaptureModeReconciliation.requestedChange(desired: true, actual: false), true)
        XCTAssertEqual(RawCaptureModeReconciliation.requestedChange(desired: false, actual: true), false)
        XCTAssertNil(RawCaptureModeReconciliation.requestedChange(desired: true, actual: true))
        XCTAssertTrue(RawCaptureModeReconciliation.matchesShot(captureSequence: 7, captureTimeUS: 99, shotSequence: 7, shotTimeUS: 99))
        XCTAssertFalse(RawCaptureModeReconciliation.matchesShot(captureSequence: 7, captureTimeUS: 99, shotSequence: 7, shotTimeUS: 100))
    }
    func testRawRequestMetadataRetiresAcrossManyPollsAndChunks() {
        var purposes: [UInt32: String] = [1: "ordinary request"]
        for sequence in UInt32(2)..<10_002 {
            purposes[sequence] = "raw capture request"
            RawCaptureRequestBookkeeping.retire(sequence, purposes: &purposes)
            XCTAssertEqual(purposes.count, 1)
        }
        RawCaptureRequestBookkeeping.retire(1, purposes: &purposes)
        XCTAssertEqual(purposes[1], "ordinary request")
    }
    func testDisableTimeoutCannotStartEndlessFreshDisableRequests() {
        XCTAssertEqual(RawCaptureTimeoutPolicy.action(cancellationRequested: true, pendingDisable: false, retries: 0, writeIdle: true), .disable)
        XCTAssertEqual(RawCaptureTimeoutPolicy.action(cancellationRequested: true, pendingDisable: true, retries: 0, writeIdle: true), .retry)
        XCTAssertEqual(RawCaptureTimeoutPolicy.action(cancellationRequested: true, pendingDisable: true, retries: 1, writeIdle: true), .retry)
        XCTAssertEqual(RawCaptureTimeoutPolicy.action(cancellationRequested: true, pendingDisable: true, retries: 2, writeIdle: true), .disableUnconfirmed)
        XCTAssertEqual(RawCaptureTimeoutPolicy.action(cancellationRequested: false, pendingDisable: true, retries: 2, writeIdle: true), .disableUnconfirmed)
    }

    func testStaleCaptureRecoveryIsBoundedAndRequiresActiveOptIn() {
        XCTAssertEqual(RawCaptureStaleRecoveryPolicy.action(attempts: 0, desired: true, enabled: true, cancelled: false), .retry)
        XCTAssertEqual(RawCaptureStaleRecoveryPolicy.action(attempts: 1, desired: true, enabled: true, cancelled: false), .retry)
        XCTAssertEqual(RawCaptureStaleRecoveryPolicy.action(attempts: 2, desired: true, enabled: true, cancelled: false), .stop)
        XCTAssertEqual(RawCaptureStaleRecoveryPolicy.action(attempts: 0, desired: false, enabled: true, cancelled: false), .stop)
        XCTAssertEqual(RawCaptureStaleRecoveryPolicy.action(attempts: 0, desired: true, enabled: false, cancelled: false), .rearm)
        XCTAssertEqual(RawCaptureStaleRecoveryPolicy.action(attempts: 0, desired: true, enabled: true, cancelled: true), .stop)
    }
    func testTransportFailuresDoNotClaimUnknownModeIsOff() {
        // Initial or callback failure of either mode request may occur after
        // delivery, even when the local write reports failure.
        for lastKnownEnabled in [false, true] {
            XCTAssertTrue(RawCaptureModeReconciliation.failureLeavesModeUnconfirmed(previouslyUnconfirmed: false, lastKnownEnabled: lastKnownEnabled, modeRequestMayHaveReachedDevice: true))
        }
        // A read failure while enabled cannot prove that mode has turned off.
        XCTAssertTrue(RawCaptureModeReconciliation.failureLeavesModeUnconfirmed(previouslyUnconfirmed: false, lastKnownEnabled: true, modeRequestMayHaveReachedDevice: false))
        XCTAssertTrue(RawCaptureModeReconciliation.failureLeavesModeUnconfirmed(previouslyUnconfirmed: true, lastKnownEnabled: false, modeRequestMayHaveReachedDevice: false))
        XCTAssertFalse(RawCaptureModeReconciliation.failureLeavesModeUnconfirmed(previouslyUnconfirmed: false, lastKnownEnabled: false, modeRequestMayHaveReachedDevice: false))
    }
    private func sample() -> Data {
        var d = Data(repeating: 0, count: 132)
        d.replaceSubrange(0..<4, with: Data("OPRC".utf8))
        d[4] = 1; d[6] = 128; d[8] = 132; d[12] = 7
        d[16] = 99; d[28] = 0x30; d[29] = 0x75
        d[32] = 1; d[34] = 1; d[38] = 0x18; d[125] = 1
        d[128] = 0x34; d[129] = 0x12; d[130] = 0x78; d[131] = 0x56
        return d
    }
    func testCanonicalCRCAndBounds() throws {
        let data = sample()
        let capture = try RawCaptureCodec.decode(data, expectedCRC: RawCaptureCodec.crc32(data))
        XCTAssertEqual(capture.sequence, 7); XCTAssertEqual(capture.completedAtUS, 99)
        XCTAssertEqual(capture.iCount, 1); XCTAssertEqual(capture.qCount, 1)
        XCTAssertThrowsError(try RawCaptureCodec.decode(data, expectedCRC: 0))
        var truncated = data; truncated.removeLast()
        XCTAssertThrowsError(try RawCaptureCodec.decode(truncated, expectedCRC: RawCaptureCodec.crc32(truncated)))
        var reserved = data; reserved[127] = 1
        XCTAssertThrowsError(try RawCaptureCodec.decode(reserved, expectedCRC: RawCaptureCodec.crc32(reserved)))
    }

    func testTransferRejectsStaleAndOutOfOrderAndPreservesCompleteBytes() throws {
        let data = sample(), crc = RawCaptureCodec.crc32(data)
        var transfer = RawCaptureTransferCoordinator(deviceID: "radar", connectionEpoch: 7)
        XCTAssertTrue(transfer.begin(token: 4, sequence: 7, completedAtUS: 99, total: data.count, crc: crc))
        XCTAssertFalse(transfer.accept(token: 5, sequence: 7, completedAtUS: 99, offset: 0, bytes: data))
        XCTAssertFalse(transfer.accept(token: 4, sequence: 7, completedAtUS: 99, offset: 1, bytes: data))
        XCTAssertTrue(transfer.accept(token: 4, sequence: 7, completedAtUS: 99, offset: 0, bytes: data))
        XCTAssertEqual(try transfer.finish(), data)
    }
    func testPersistentStoreRetainsLatestHundredAndRejectsCorruptBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RawCaptureStore(root: root)
        let data = sample(), crc = RawCaptureCodec.crc32(data)
        for token in 1...100 {
            try store.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "connection", token: UInt64(token), sequence: 7, completedAtUS: 99))
        }
        let evictedID = try XCTUnwrap(store.records().first?.id)
        try store.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "connection", token: 101, sequence: 7, completedAtUS: 99))
        let records = try store.records()
        XCTAssertEqual(records.count, RawCaptureRetention.limit)
        XCTAssertEqual(records.map(\.identity.token), Array(2...101).map(UInt64.init))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(evictedID.uuidString + ".oprc").path))
        let retainedBeforeReopen = records.map(\.identity.token)
        let reopened = RawCaptureStore(root: root)
        let export = try reopened.export()
        XCTAssertEqual(export.captures.count, RawCaptureRetention.limit)
        XCTAssertEqual(export.captures.map(\.identity.token), retainedBeforeReopen)
        XCTAssertThrowsError(try reopened.save(data, crc: 0, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "connection", token: 999, sequence: 7, completedAtUS: 99)))
        XCTAssertEqual(try reopened.records().count, RawCaptureRetention.limit)
        let oldGeneration = try reopened.generation()
        try reopened.clear()
        XCTAssertThrowsError(try reopened.save(data, crc: crc,
            identity: RawCaptureIdentity(deviceID: "radar", connectionID: "late", token: 8, sequence: 7, completedAtUS: 99), expectedGeneration: oldGeneration))
        XCTAssertTrue(try reopened.records().isEmpty)
    }

    func testExistingTwentyRecordIndexMigratesToHundredAndPreservesGeneration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = sample(), crc = RawCaptureCodec.crc32(data)
        let initial = RawCaptureStore(root: root)
        for token in 1...20 {
            try initial.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "connection", token: UInt64(token), sequence: 7, completedAtUS: 99))
        }
        let generation = try initial.generation()
        let reopened = RawCaptureStore(root: root)
        XCTAssertEqual(try reopened.records().map(\.identity.token), Array(1...20).map(UInt64.init))
        for token in 21...100 {
            try reopened.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "connection", token: UInt64(token), sequence: 7, completedAtUS: 99), expectedGeneration: generation)
        }
        XCTAssertEqual(try reopened.records().count, RawCaptureRetention.limit)
        XCTAssertEqual(try reopened.generation(), generation)
    }

    func testFullIndexFitsWithMaximumIdentitiesAndHundredIncompleteRecords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RawCaptureStore(root: root)
        let data = sample(), crc = RawCaptureCodec.crc32(data)
        let deviceID = String(repeating: "d", count: 128)
        let connectionID = String(repeating: "c", count: 128)
        let reason = String(repeating: "r", count: 128)
        for token in 1...100 {
            try store.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: deviceID, connectionID: connectionID, token: UInt64(token), sequence: 7, completedAtUS: 99))
        }
        for token in 1...100 {
            try store.recordIncomplete(RawCaptureIncomplete(
                identity: RawCaptureIdentity(deviceID: deviceID, connectionID: connectionID, token: UInt64(10_000 + token), sequence: 7, completedAtUS: 99),
                reason: reason, receivedBytes: RawCaptureCodec.maxBytes))
        }
        let reopened = RawCaptureStore(root: root)
        let export = try reopened.export()
        XCTAssertEqual(export.captures.count, RawCaptureRetention.limit)
        XCTAssertEqual(export.incomplete.count, RawCaptureRetention.limit)
        XCTAssertEqual(export.incomplete.last?.reason, reason)
    }

    func testClearRetriesOwnedOrphansAfterDeletionFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var shouldFail = true
        let store = RawCaptureStore(root: root) { url in
            if shouldFail { shouldFail = false; throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: url)
        }
        let data = sample(), crc = RawCaptureCodec.crc32(data)
        try store.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "connection", token: 1, sequence: 7, completedAtUS: 99))
        let generation = try store.generation()
        XCTAssertThrowsError(try store.clear())
        XCTAssertThrowsError(try store.save(data, crc: crc, identity: RawCaptureIdentity(deviceID: "radar", connectionID: "late", token: 2, sequence: 7, completedAtUS: 99), expectedGeneration: generation))
        try store.clear()
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.pathExtension == "oprc" }.isEmpty)
    }

    func testRawRequestSchemaRequiresExactConditionalFields() throws {
        let query = BLEMessage(type: 13, sequence: 1, fields: [BLEField(tag: 1, wireType: .u8, value: Data([0]))])
        XCTAssertNoThrow(try BLECodec.validateSchema(query))
        let missingToken = BLEMessage(type: 13, sequence: 2, fields: [BLEField(tag: 1, wireType: .u8, value: Data([2]))])
        XCTAssertThrowsError(try BLECodec.validateSchema(missingToken))
        let mode = BLEMessage(type: 13, sequence: 3, fields: [BLEField(tag: 1, wireType: .u8, value: Data([1])), BLEField(tag: 4, wireType: .bool, value: Data([1]))])
        XCTAssertNoThrow(try BLECodec.validateSchema(mode))
    }

    func testRawProtocolRoundTripsAndValidatesReplyFields() throws {
        let request = try RawCaptureProtocol.request(operation: .read, sequence: 42, token: 7, offset: 512)
        let decoded = try BLECodec.decode(BLECodec.encodeValidated(request))
        XCTAssertEqual(decoded.type, 13)
        XCTAssertEqual(decoded.field(tag: 3).map { BLECodec.readLE32($0.value, 0) }, 512)
        guard let path = ProcessInfo.processInfo.environment["OPS_RAW_REPLY_FIXTURE"] else { return }
        let reply = try RawCaptureProtocol.reply(BLECodec.decode(Data(contentsOf: URL(fileURLWithPath: path))))
        XCTAssertEqual(reply.operation, .read); XCTAssertEqual(reply.sequence, 44)
        XCTAssertEqual(reply.chunk.count, 512); XCTAssertEqual(reply.total, RawCaptureCodec.maxBytes)
    }

    func testCFixtureThroughTransferStoreAndSelfContainedExport() throws {
        guard let path = ProcessInfo.processInfo.environment["OPS_RAW_CAPTURE_FIXTURE"],
              let rootPath = ProcessInfo.processInfo.environment["OPS_RAW_PROOF_ROOT"] else { throw XCTSkip("cross-language fixture not supplied") }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path)), crc = RawCaptureCodec.crc32(bytes)
        let metadata = try RawCaptureCodec.decode(bytes, expectedCRC: crc)
        var transfer = RawCaptureTransferCoordinator(deviceID: "fixture", connectionEpoch: 1)
        XCTAssertTrue(transfer.begin(token: 99, sequence: metadata.sequence, completedAtUS: metadata.completedAtUS, total: bytes.count, crc: crc))
        for offset in stride(from: 0, to: bytes.count, by: RawCaptureCodec.chunkBytes) {
            let chunk = bytes.subdata(in: offset..<min(bytes.count, offset + RawCaptureCodec.chunkBytes))
            XCTAssertTrue(transfer.accept(token: 99, sequence: metadata.sequence, completedAtUS: metadata.completedAtUS, offset: offset, bytes: chunk))
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        let store = RawCaptureStore(root: root.appendingPathComponent("store"))
        try store.save(transfer.finish(), crc: crc, identity: RawCaptureIdentity(deviceID: "fixture", connectionID: UUID().uuidString, token: 99, sequence: metadata.sequence, completedAtUS: metadata.completedAtUS))
        let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(store.export()))
        try JSONSerialization.data(withJSONObject: ["raw_captures": raw], options: .prettyPrinted).write(to: root.appendingPathComponent("swift-export.json"), options: .atomic)
    }

    func testActualCOutboundFramesReassembleFullCaptureAtAllMTUs() throws {
        guard let capturePath = ProcessInfo.processInfo.environment["OPS_FRAMING_CAPTURE_FIXTURE"],
              let rootPath = ProcessInfo.processInfo.environment["OPS_FRAMING_PROOF_ROOT"] else {
            throw XCTSkip("C outbound frame fixture not supplied")
        }
        let capture = try Data(contentsOf: URL(fileURLWithPath: capturePath))
        XCTAssertEqual(capture.count, RawCaptureCodec.maxBytes)
        let crc = RawCaptureCodec.crc32(capture)
        for mtu in [23, 185, 247] {
            let path = URL(fileURLWithPath: rootPath).appendingPathComponent("frames-\(mtu).bin")
            let frames = try Data(contentsOf: path)
            var index = 0, messages = 0, framesInMessage = 0
            var reassembler = BLEFragmentReassembler()
            var completed: Data?
            var transfer = RawCaptureTransferCoordinator(deviceID: "fixture", connectionEpoch: 1)
            XCTAssertTrue(transfer.begin(token: 99, sequence: 42, completedAtUS: 987654321,
                                         total: capture.count, crc: crc))
            while index < frames.count {
                guard index + 2 <= frames.count else { XCTFail("truncated frame length"); return }
                let size = Int(frames[index]) | Int(frames[index + 1]) << 8
                index += 2
                if size == 0 {
                    let wire = try XCTUnwrap(completed)
                    let reply = try RawCaptureProtocol.reply(BLECodec.decode(wire))
                    XCTAssertEqual(reply.operation, .read)
                    XCTAssertEqual(reply.crc32, crc)
                    XCTAssertTrue(transfer.accept(token: reply.token, sequence: reply.captureSequence,
                        completedAtUS: reply.completedAtUS, offset: reply.offset, bytes: reply.chunk))
                    messages += 1; framesInMessage = 0; completed = nil
                    reassembler = BLEFragmentReassembler()
                    continue
                }
                guard index + size <= frames.count, size <= min(mtu - 3, 244) else {
                    XCTFail("invalid frame extent"); return
                }
                let frame = frames.subdata(in: index..<(index + size)); index += size
                if case let .complete(wire) = try reassembler.feed(frame, nowUS: UInt64(index)) {
                    XCTAssertNil(completed); completed = wire
                }
                framesInMessage += 1
            }
            XCTAssertEqual(framesInMessage, 0)
            XCTAssertEqual(messages, (capture.count + 511) / 512)
            XCTAssertEqual(try transfer.finish(), capture)
        }
    }

}
