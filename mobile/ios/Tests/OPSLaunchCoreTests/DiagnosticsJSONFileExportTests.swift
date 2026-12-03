import Foundation
import XCTest
@testable import OPSLaunchCore

final class DiagnosticsJSONFileExportTests: XCTestCase {
    func testWriterCreatesPortableJSONFileWithExactSnapshotBytes() throws {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: "2026-10-20T20:30:40Z", state: .ready, status: "Connected",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: .init(discovered: 6, required: 6, notifications: 4,
                             requiredNotifications: 4),
            counters: .init(transportTXFrames: 7, rxMessages: 8, decodedMessages: 8,
                            acceptedShots: 2),
            lastProtocolError: "fragment timeout", lastConfigurationError: nil,
            shots: [], protocolRecords: [], transportRecords: [],
            fragmentDiagnostics: [DiagnosticBLEFragmentRecord(
                timestampUS: 125, channel: 4, reason: "timeout", byteCount: 20,
                flags: 0, transferID: 3, totalLength: 124, offset: 12,
                headerHex: "a50003007c000c00", previewHex: "a50003007c000c00")],
            fragmentTransitions: [DiagnosticBLEFragmentTransitionRecord(
                timestampUS: 126, expiredTransferID: 2, expiredTotalLength: 124,
                expiredReceivedLength: 12, newTransferID: 3,
                reason: "expired_transfer_replaced")])
        let expected = try Redaction.diagnosticsJSON(snapshot: snapshot)
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let url = try DiagnosticsJSONFileWriter.write(
            expected, temporaryDirectory: root,
            date: Date(timeIntervalSince1970: 1_792_525_840), uniqueID: UUID())

        XCTAssertEqual(url.pathExtension, "json")
        XCTAssertTrue(url.lastPathComponent.hasPrefix("OPSLaunch-Diagnostics-"))
        XCTAssertFalse(url.lastPathComponent.contains(":"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: url), expected)

        let decoded = try JSONDecoder().decode(DiagnosticsSnapshot.self, from: Data(contentsOf: url))
        XCTAssertEqual(decoded.fragmentDiagnostics.count, 1)
        XCTAssertEqual(decoded.fragmentDiagnostics[0].transferID, 3)
        XCTAssertEqual(decoded.fragmentTransitions.count, 1)
        XCTAssertEqual(decoded.fragmentTransitions[0].newTransferID, 3)
    }

    func testRepeatedExportsUseDistinctDirectoriesAndKeepEarlierBytes() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = Data("{\"export\":1}".utf8)
        let second = Data("{\"export\":2}".utf8)
        let timestamp = Date(timeIntervalSince1970: 1_792_525_840)

        let firstURL = try DiagnosticsJSONFileWriter.write(
            first, temporaryDirectory: root, date: timestamp)
        let secondURL = try DiagnosticsJSONFileWriter.write(
            first, temporaryDirectory: root, date: timestamp)
        let thirdURL = try DiagnosticsJSONFileWriter.write(
            second, temporaryDirectory: root, date: timestamp)

        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertNotEqual(firstURL.deletingLastPathComponent(), secondURL.deletingLastPathComponent())
        XCTAssertEqual(try Data(contentsOf: firstURL), first)
        XCTAssertEqual(try Data(contentsOf: secondURL), first)
        XCTAssertEqual(try Data(contentsOf: thirdURL), second)
    }

    func testRepeatedCurrentSnapshotSelectionsCaptureFreshImmutablePayloads() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let timestamp = Date(timeIntervalSince1970: 1_792_525_840)
        let fallback = Data("retained fallback".utf8)
        let firstSnapshot = try Redaction.diagnosticsJSON(snapshot: makeSnapshot(
            generatedAt: "2026-10-20T20:29:52Z"))
        let firstPayload = DiagnosticsExportPayload.select(
            completeSnapshot: firstSnapshot, retainedLogFallback: fallback)
        let firstURL = try DiagnosticsJSONFileWriter.write(
            firstPayload, temporaryDirectory: root, date: timestamp, uniqueID: UUID())

        let secondSnapshot = try Redaction.diagnosticsJSON(snapshot: makeSnapshot(
            generatedAt: "2026-10-20T20:30:52Z"))
        let secondPayload = DiagnosticsExportPayload.select(
            completeSnapshot: secondSnapshot, retainedLogFallback: fallback)
        let secondURL = try DiagnosticsJSONFileWriter.write(
            secondPayload, temporaryDirectory: root, date: timestamp, uniqueID: UUID())

        XCTAssertNotEqual(firstPayload, secondPayload)
        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertEqual(try Data(contentsOf: firstURL), firstPayload)
        XCTAssertEqual(try Data(contentsOf: secondURL), secondPayload)
        XCTAssertTrue(String(decoding: try Data(contentsOf: firstURL), as: UTF8.self)
            .contains("2026-10-20T20:29:52Z"))
        XCTAssertTrue(String(decoding: try Data(contentsOf: secondURL), as: UTF8.self)
            .contains("2026-10-20T20:30:52Z"))
    }

    func testWriterPropagatesFilesystemFailure() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let blockingFile = root.appendingPathComponent("not-a-directory")
        try Data("blocking".utf8).write(to: blockingFile, options: [.atomic])

        XCTAssertThrowsError(try DiagnosticsJSONFileWriter.write(
            Data("{}".utf8), temporaryDirectory: blockingFile,
            date: Date(timeIntervalSince1970: 1_792_525_840), uniqueID: UUID()))
    }

    func testSupportDiagnosticsIsTypedBoundedAndNeverExportsRawPayload() throws {
        let failure = Data([1, 2, 4, 1,
                            5, 0, 0, 0, 9, 0, 0, 0,
                            32, 0, 0, 0,
                            0, 0, 0, 16, 0, 16, 0, 0])
        let status = BLEMessage(type: 2, sequence: 4, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([2])),
            BLEField(tag: 2, wireType: .u32, value: Data([0, 0, 0, 0])),
            BLEField(tag: 3, wireType: .u32, value: Data([0, 0, 0, 0])),
            BLEField(tag: 4, wireType: .u64, value: le64(123_456)),
            BLEField(tag: 5, wireType: .bytes, value: failure)
        ])
        let shot = BLEMessage(type: 8, sequence: 5, fields: [
            BLEField(tag: 1, wireType: .u64, value: le64(777)),
            BLEField(tag: 2, wireType: .u32, value: Data([0, 0, 0, 0]))
        ] + (1...5).map { id in
            var value = Data([UInt8(id), 0, id == 1 || id == 5 ? 1 : 0,
                              1, 2, 1, 0, id == 5 ? 22 : 0])
            if id == 1 || id == 5 { value.append(contentsOf: le64(0x3ff0000000000000)) }
            return BLEField(tag: 0x20, wireType: .bytes, value: value)
        })
        let statusData = try BLECodec.encode(status)
        let shotData = try BLECodec.encode(shot)
        let logs = [
            DiagnosticLogRecord(timestampUS: 20, direction: "rx", purpose: "accepted shot",
                                byteCount: shotData.count, redacted: false,
                                summary: "shot", payloadHex: shotData.hexString),
            DiagnosticLogRecord(timestampUS: 10, direction: "rx", purpose: "controller status",
                                byteCount: statusData.count, redacted: false,
                                summary: "status", payloadHex: statusData.hexString)
        ]

        let document = SupportDiagnosticsDocument.make(
            logs: logs, generatedAt: "2026-12-02T20:00:00Z",
            appVersion: "0.1.115", appBuild: "117", firmwareVersion: "0.1.13")
        XCTAssertEqual(document.events.map { $0.event }, ["status", "shot_result"])
        XCTAssertEqual(document.events[0].state, ControllerState.processing.rawValue)
        XCTAssertEqual(document.events[0].radarUptimeUS, 123_456)
        XCTAssertEqual(document.events[0].parserFailureReason, "incomplete_capture")
        XCTAssertEqual(document.events[0].iCount, 4096)
        XCTAssertEqual(document.events[0].qCount, 4096)
        XCTAssertEqual(document.events[1].acceptedShotSequence, 5)
        XCTAssertTrue(document.events[1].ballPresent == true)
        XCTAssertTrue(document.events[1].spinPresent == true)

        let json = try SupportDiagnosticsDocument.jsonData(document)
        let text = String(decoding: json, as: UTF8.self)
        XCTAssertFalse(text.contains(statusData.hexString))
        XCTAssertFalse(text.contains(shotData.hexString))
        XCTAssertFalse(text.contains("device-name"))
        XCTAssertEqual(try JSONDecoder().decode(SupportDiagnosticsDocument.self, from: json), document)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OPSLaunch-DiagnosticsJSONFileExport-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func makeSnapshot(generatedAt: String) -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(
            generatedAt: generatedAt, state: .ready, status: "Connected",
            protocolVersion: "OP/1.0", transport: .live, connected: true, bonded: true,
            discovery: .init(discovered: 6, required: 6, notifications: 4,
                             requiredNotifications: 4),
            counters: .init(transportTXFrames: 1, rxMessages: 1, decodedMessages: 1,
                            acceptedShots: 0),
            lastProtocolError: nil, lastConfigurationError: nil,
            shots: [], protocolRecords: [], transportRecords: [])
    }

    private func le64(_ value: UInt64) -> Data {
        Data((0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }
}

private extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
