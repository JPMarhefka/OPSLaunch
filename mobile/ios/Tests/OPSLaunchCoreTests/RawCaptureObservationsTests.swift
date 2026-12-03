import XCTest
@testable import OPSLaunchCore

final class RawCaptureObservationsTests: XCTestCase {
    func testTerminalStopRetainsOneEvidenceEventEvenWithoutCaptureIdentity() {
        XCTAssertTrue(RawCaptureLifecycle.shouldRecordIncompleteEvidence(
            persistIncomplete: true, alreadyRecorded: false))
        XCTAssertFalse(RawCaptureLifecycle.shouldRecordIncompleteEvidence(
            persistIncomplete: true, alreadyRecorded: true))
        XCTAssertFalse(RawCaptureLifecycle.shouldRecordIncompleteEvidence(
            persistIncomplete: false, alreadyRecorded: false))
    }

    private func sample() -> Data {
        var data = Data(repeating: 0, count: 128 + 2 * 2 + 2 * 2 + 48 * 3)
        data.replaceSubrange(0..<4, with: Data("OPRC".utf8))
        data[4] = 1; data[6] = 128
        data[8] = UInt8(data.count & 0xff); data[9] = UInt8(data.count >> 8)
        data[12] = 7; data[16] = 99
        data[28] = 0x30; data[29] = 0x75 // 30 kHz
        data[32] = 2; data[34] = 2; data[36] = 3
        data[38] = 0x19; data[39] = 1 // sample time, I/Q valid, ball present
        data[80] = 1; data[82] = 0
        data[88] = 0; data[89] = 0; data[90] = 0; data[91] = 0
        data[125] = 1
        // I: 0, 4095. Q: 8, 16.
        data[128] = 0; data[129] = 0; data[130] = 0xff; data[131] = 0x0f
        data[132] = 8; data[133] = 0; data[134] = 16; data[135] = 0

        func put32(_ index: Int, _ value: UInt32) {
            data[index] = UInt8(value & 0xff)
            data[index + 1] = UInt8((value >> 8) & 0xff)
            data[index + 2] = UInt8((value >> 16) & 0xff)
            data[index + 3] = UInt8((value >> 24) & 0xff)
        }
        func putFloat(_ index: Int, _ value: Float) { put32(index, value.bitPattern) }
        // Record 0: two outbound candidates, one paired magnitude.
        var base = 136
        put32(base, 100); data[base + 4] = 1; data[base + 5] = 1; data[base + 6] = 1
        putFloat(base + 8, -99.0); putFloat(base + 28, 5.0)
        // Record 1: the selected speed and a second +/-2 candidate.
        base += 48
        data[80] = 1; data[82] = 0
        data[88] = 0x00; data[89] = 0x00; data[90] = 0x00; data[91] = 0x00
        data[92] = 0; data[93] = 0; data[94] = 0; data[95] = 0
        data[96] = 0; data[97] = 0; data[98] = 0; data[99] = 0
        put32(base, 300); data[base + 4] = 2; data[base + 5] = 2; data[base + 6] = 1
        putFloat(base + 8, -100.0); putFloat(base + 12, -101.5)
        putFloat(base + 28, 20.0); putFloat(base + 32, 10.0)
        // Record 2: an outbound competing speed is outside the selected
        // neighborhood but remains part of strongest-magnitude diagnostics.
        base += 48
        put32(base, 500); data[base + 4] = 1; data[base + 5] = 1; data[base + 6] = 1
        putFloat(base + 8, -56.0); putFloat(base + 28, 100.0)
        // Header selected speed = 100 MPH (binary64).
        data[88] = 0; data[89] = 0; data[90] = 0; data[91] = 0
        data[92] = 0; data[93] = 0; data[94] = 0x59; data[95] = 0x40
        return data
    }

    func testObservationsReportUnsignedEdgesAndExplicitNeighborhood() throws {
        let data = sample()
        let metadata = try RawCaptureCodec.decode(data, expectedCRC: RawCaptureCodec.crc32(data))
        let observations = try XCTUnwrap(
            RawCaptureObservations.fromVerifiedData(data, metadata: metadata))
        XCTAssertEqual(observations.semantics,
                       "unsigned_12bit_interpretation_advisory")
        XCTAssertEqual(observations.i.minimum, 0)
        XCTAssertEqual(observations.i.maximum, 4095)
        XCTAssertEqual(observations.i.exactZeroCount, 1)
        XCTAssertEqual(observations.i.exactFullScaleCount, 1)
        XCTAssertEqual(observations.i.bands[0].count, 1)
        XCTAssertEqual(observations.i.bands[1].count, 1)
        XCTAssertEqual(observations.q.bands[2].count, 2)
        let ball = try XCTUnwrap(observations.selectedBall)
        XCTAssertEqual(ball.selectedRecord, 1)
        XCTAssertEqual(ball.selectedPeak, 0)
        XCTAssertEqual(ball.candidateCount, 3)
        XCTAssertEqual(ball.distinctRecordCount, 2)
        XCTAssertEqual(ball.distinctTimestampCount, 2)
        XCTAssertEqual(ball.timeSpanUS, 200)
        XCTAssertEqual(ball.selectedPeakMagnitude, 20)
        XCTAssertEqual(ball.sameRecordStrongestMagnitude, 20)
        XCTAssertEqual(ball.captureStrongestMagnitude, 100)
    }

    func testStoreAddsAdvisoryObservationsWithoutChangingCanonicalBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = sample()
        let crc = RawCaptureCodec.crc32(data)
        let store = RawCaptureStore(root: root)
        let identity = RawCaptureIdentity(deviceID: "radar", connectionID: "connection",
                                          token: 1, sequence: 7, completedAtUS: 99)
        try store.save(data, crc: crc, identity: identity)
        let exported = try store.export()
        let record = try XCTUnwrap(exported.captures.first)
        XCTAssertEqual(record.dataBase64, data.base64EncodedString())
        XCTAssertEqual(record.crc32, crc)
        XCTAssertNotNil(record.observations)
        XCTAssertEqual(Data(base64Encoded: record.dataBase64), data)
    }

    func testObservationsRejectMalformedMetadataUnsupportedUnitsAndNonfiniteValues() throws {
        let data = sample()
        let crc = RawCaptureCodec.crc32(data)
        let metadata = try RawCaptureCodec.decode(data, expectedCRC: crc)

        let malformed = RawCaptureMetadata(
            sequence: metadata.sequence, completedAtUS: metadata.completedAtUS,
            byteCount: metadata.byteCount, crc32: metadata.crc32,
            iCount: 4_097, qCount: metadata.qCount, szCount: metadata.szCount,
            flags: metadata.flags)
        XCTAssertNil(RawCaptureObservations.fromVerifiedData(data, metadata: malformed))

        var unsupportedUnit = data
        unsupportedUnit[136 + 48 + 6] = 2 // selected record is not MPH
        let unsupportedCRC = RawCaptureCodec.crc32(unsupportedUnit)
        let unsupportedMetadata = try RawCaptureCodec.decode(
            unsupportedUnit, expectedCRC: unsupportedCRC)
        XCTAssertNil(RawCaptureObservations.fromVerifiedData(
            unsupportedUnit, metadata: unsupportedMetadata)?.selectedBall)

        var nonfiniteSelectedSpeed = data
        let nanBits = Double.nan.bitPattern
        for byte in 0..<8 {
            nonfiniteSelectedSpeed[88 + byte] = UInt8((nanBits >> (byte * 8)) & 0xff)
        }
        let nonfiniteCRC = RawCaptureCodec.crc32(nonfiniteSelectedSpeed)
        let nonfiniteMetadata = try RawCaptureCodec.decode(
            nonfiniteSelectedSpeed, expectedCRC: nonfiniteCRC)
        XCTAssertNil(RawCaptureObservations.fromVerifiedData(
            nonfiniteSelectedSpeed, metadata: nonfiniteMetadata)?.selectedBall)

        var nonfiniteMagnitude = data
        let magnitudeBits = Float.nan.bitPattern
        for byte in 0..<4 {
            nonfiniteMagnitude[136 + 2 * 48 + 28 + byte] =
                UInt8((magnitudeBits >> (byte * 8)) & 0xff)
        }
        let magnitudeCRC = RawCaptureCodec.crc32(nonfiniteMagnitude)
        let magnitudeMetadata = try RawCaptureCodec.decode(
            nonfiniteMagnitude, expectedCRC: magnitudeCRC)
        let observations = try XCTUnwrap(RawCaptureObservations.fromVerifiedData(
            nonfiniteMagnitude, metadata: magnitudeMetadata))
        XCTAssertEqual(observations.selectedBall?.captureStrongestMagnitude, 20)
        XCTAssertNoThrow(try JSONEncoder().encode(observations))
    }

    func testLatestCapturedBlobObservationProofWhenSupplied() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_OBSERVATION_CAPTURE"] else {
            throw XCTSkip("actual capture proof not supplied")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let crc = RawCaptureCodec.crc32(data)
        XCTAssertEqual(crc, 4_060_324_603)
        let metadata = try RawCaptureCodec.decode(data, expectedCRC: crc)
        let observations = try XCTUnwrap(
            RawCaptureObservations.fromVerifiedData(data, metadata: metadata))
        XCTAssertEqual(observations.i.bands[0].count, 1_402)
        XCTAssertEqual(observations.i.bands[0].longestRun, 205)
        XCTAssertEqual(observations.i.bands[1].count, 1_315)
        XCTAssertEqual(observations.i.bands[1].longestRun, 361)
        XCTAssertEqual(observations.q.bands[0].count, 1_249)
        XCTAssertEqual(observations.q.bands[0].longestRun, 237)
        XCTAssertEqual(observations.q.bands[1].count, 745)
        XCTAssertEqual(observations.q.bands[1].longestRun, 16)
        XCTAssertEqual(observations.q.bands[3].count, 1_267)
        XCTAssertEqual(observations.q.bands[3].longestRun, 182)
        let ball = try XCTUnwrap(observations.selectedBall)
        XCTAssertEqual(ball.selectedRecord, 16)
        XCTAssertEqual(ball.selectedPeak, 3)
        XCTAssertEqual(ball.candidateCount, 2)
        XCTAssertEqual(ball.distinctRecordCount, 2)
        XCTAssertEqual(ball.distinctTimestampCount, 2)
        XCTAssertEqual(ball.timeSpanUS, 500)
        XCTAssertEqual(ball.selectedPeakMagnitude ?? 0, 37.21, accuracy: 0.001)
        XCTAssertEqual(ball.sameRecordStrongestMagnitude ?? 0, 160.72, accuracy: 0.001)
        XCTAssertEqual(ball.captureStrongestMagnitude ?? 0, 183.92, accuracy: 0.001)
    }
}
