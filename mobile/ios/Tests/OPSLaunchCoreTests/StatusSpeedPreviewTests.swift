// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore

final class StatusSpeedPreviewTests: XCTestCase {
    func testOptionalStatusExtensionDecodesAndLegacySchemaRemainsUsable() throws {
        let field = BLEField(tag: StatusSpeedPreview.tag, wireType: .bytes,
                             value: wire(sequence: 17, uptime: 123_456,
                                         ball: 154.25, club: 103.5, smash: 1.48))
        let message = BLEMessage(type: 2, sequence: 17, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([2])),
            BLEField(tag: 2, wireType: .u32, value: Data([1, 0, 0, 0])),
            BLEField(tag: 3, wireType: .u32, value: Data([0, 0, 0, 0])),
            BLEField(tag: 4, wireType: .u64, value: Data(repeating: 0, count: 8)),
            field
        ])
        try BLECodec.validateSchema(message)
        let decoded = try XCTUnwrap(StatusSpeedPreviewDecoder.decode(
            field, expectedSequence: message.sequence))
        XCTAssertEqual(decoded.sequence, 17)
        XCTAssertEqual(decoded.captureUptimeUS, 123_456)
        XCTAssertEqual(decoded.ballSpeedMPH, 154.25)
        XCTAssertEqual(decoded.clubSpeedMPH, 103.5)
        XCTAssertEqual(decoded.smashFactor, 1.48)
    }

    func testDecoderUsesInclusiveFirmwareBoundsAndRejectsMalformedExtension() {
        let boundary = BLEField(tag: StatusSpeedPreview.tag, wireType: .bytes,
                                value: wire(sequence: 4, uptime: 9,
                                            ball: 300, club: 300, smash: 5))
        XCTAssertNotNil(StatusSpeedPreviewDecoder.decode(boundary, expectedSequence: 4))

        var malformed = wire(sequence: 4, uptime: 9,
                             ball: 100, club: 90, smash: 1.1)
        malformed[3] = 1
        XCTAssertNil(StatusSpeedPreviewDecoder.decode(
            BLEField(tag: StatusSpeedPreview.tag, wireType: .bytes, value: malformed),
            expectedSequence: 4))
        malformed[3] = 0
        malformed[2] = 3
        XCTAssertNil(StatusSpeedPreviewDecoder.decode(
            BLEField(tag: StatusSpeedPreview.tag, wireType: .bytes, value: malformed),
            expectedSequence: 4))
    }

    func testReducerRejectsFinalizedOldPreviewAndStatusWatermark() {
        let preview1 = make(sequence: 1, uptime: 100)
        let preview2 = make(sequence: 2, uptime: 200)
        var reducer = StatusSpeedPreviewReducer()
        XCTAssertTrue(reducer.observePreview(preview2, generation: 8))
        reducer.observeFinal(sequence: 2, generation: 8)
        XCTAssertNil(reducer.current)
        XCTAssertFalse(reducer.observePreview(preview1, generation: 8))

        reducer.observeStatus(sequence: 4, state: .processing, generation: 8)
        XCTAssertFalse(reducer.observePreview(make(sequence: 3, uptime: 300), generation: 8))
        XCTAssertTrue(reducer.observePreview(make(sequence: 4, uptime: 400), generation: 8))
        reducer.observeStatus(sequence: 5, state: .receiving, generation: 8)
        XCTAssertNil(reducer.current)
        XCTAssertFalse(reducer.observePreview(make(sequence: 4, uptime: 401), generation: 8))
    }

    func testDelayedFailedStatusCannotClearNewerPreview() {
        var reducer = StatusSpeedPreviewReducer()
        XCTAssertTrue(reducer.observePreview(make(sequence: 42, uptime: 420), generation: 9))
        reducer.observeStatus(sequence: 41, state: .failed, generation: 9)
        XCTAssertEqual(reducer.current?.sequence, 42)
        reducer.observeStatus(sequence: 42, state: .failed, generation: 9)
        XCTAssertNil(reducer.current)
    }

    func testReducerKeepsPreviewAcrossReadyButClearsOnNewCaptureAndEpoch() {
        var reducer = StatusSpeedPreviewReducer()
        XCTAssertTrue(reducer.observePreview(make(sequence: 9, uptime: 900), generation: 3))
        reducer.observeStatus(sequence: 10, state: .ready, generation: 3)
        XCTAssertEqual(reducer.current?.sequence, 9)
        reducer.observeStatus(sequence: 10, state: .receiving, generation: 3)
        XCTAssertNil(reducer.current)
        XCTAssertTrue(reducer.observePreview(make(sequence: 10, uptime: 1), generation: 4))
        XCTAssertFalse(reducer.observePreview(make(sequence: 10, uptime: 0), generation: 3))
    }

    private func make(sequence: UInt32, uptime: UInt64) -> StatusSpeedPreview {
        StatusSpeedPreview(sequence: sequence, captureUptimeUS: uptime,
                           presentFlags: StatusSpeedPreview.ballFlag,
                           source: 1, ballSpeedMPH: 140)
    }

    private func wire(sequence: UInt32, uptime: UInt64,
                      ball: Double, club: Double, smash: Double) -> Data {
        var bytes = Data(repeating: 0, count: StatusSpeedPreview.wireSize)
        bytes[0] = StatusSpeedPreview.version
        bytes[1] = StatusSpeedPreview.ballFlag | StatusSpeedPreview.clubFlag |
            StatusSpeedPreview.smashFlag
        bytes[2] = 2
        writeLE(sequence, into: &bytes, offset: 4)
        writeLE(uptime, into: &bytes, offset: 8)
        writeLE(ball.bitPattern, into: &bytes, offset: 16)
        writeLE(club.bitPattern, into: &bytes, offset: 24)
        writeLE(smash.bitPattern, into: &bytes, offset: 32)
        return bytes
    }

    private func writeLE<T: FixedWidthInteger>(_ value: T, into data: inout Data,
                                                offset: Int) {
        for index in 0..<MemoryLayout<T>.size {
            data[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8))
        }
    }
}
