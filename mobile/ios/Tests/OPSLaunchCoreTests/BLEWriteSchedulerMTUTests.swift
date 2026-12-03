// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore

final class BLEWriteSchedulerMTUTests: XCTestCase {
    func testConservativeValueCapacityUsesBothLimitsAndSafeFallback() {
        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.valueCapacity(withResponse: 20, withoutResponse: 20),
            20)
        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.valueCapacity(withResponse: 182, withoutResponse: 244),
            182)
        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.valueCapacity(withResponse: 244, withoutResponse: 244),
            244)
        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.valueCapacity(withResponse: 512, withoutResponse: 300),
            244)

        let invalidReports: [(withResponse: Int?, withoutResponse: Int?)] = [
            (withResponse: nil, withoutResponse: 244),
            (withResponse: 244, withoutResponse: nil),
            (withResponse: 0, withoutResponse: 244),
            (withResponse: 19, withoutResponse: 244),
            (withResponse: 244, withoutResponse: -1),
        ]
        for reports in invalidReports {
            XCTAssertEqual(
                BLEWriteValueCapacityPolicy.valueCapacity(
                    withResponse: reports.withResponse,
                    withoutResponse: reports.withoutResponse),
                BLEWriteValueCapacityPolicy.fallbackValueCapacity)
        }

        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.payloadCapacity(withResponse: 20, withoutResponse: 20),
            12)
        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.payloadCapacity(withResponse: 182, withoutResponse: 244),
            174)
        XCTAssertEqual(
            BLEWriteValueCapacityPolicy.payloadCapacity(withResponse: 244, withoutResponse: 244),
            236)
    }

    func testLegacyDefaultRemainsTwelveBytePayload() throws {
        var scheduler = BLEWriteScheduler()
        let first = try XCTUnwrap(scheduler.enqueue(
            message: Data(repeating: 0x31, count: 30), channel: 2,
            transferID: 7, requestSequence: 100))

        XCTAssertEqual(BLEWriteScheduler.fragmentPayloadLength, 12)
        XCTAssertEqual(first.payloadCapacity, 12)
        XCTAssertEqual(first.offset, 0)
        XCTAssertEqual(first.data.count, BLEFragmentReassembler.headerSize + 12)

        guard case .frame(let second) = scheduler.acknowledgeSuccess(channel: 2) else {
            return XCTFail("successful callback must emit the next frame")
        }
        XCTAssertEqual(second.offset, 12)
        guard case .frame(let final) = scheduler.acknowledgeSuccess(channel: 2) else {
            return XCTFail("successful callback must emit the final frame")
        }
        XCTAssertEqual(final.offset, 24)
        XCTAssertEqual(final.data.count, BLEFragmentReassembler.headerSize + 6)
        XCTAssertTrue(final.isEnd)
    }

    func testLargeCapacityUsesExactOffsetsAndLastFragmentForMaximumMessage() throws {
        let message = Data((0..<BLECodec.maxMessage).map { UInt8($0 & 0xff) })
        var scheduler = BLEWriteScheduler()
        var frames: [BLEWriteFrame] = []
        frames.append(try XCTUnwrap(scheduler.enqueue(
            message: message, channel: 3, transferID: 11, requestSequence: 200,
            payloadCapacity: 236)))

        while true {
            switch scheduler.acknowledgeSuccess(channel: 3) {
            case .frame(let frame): frames.append(frame)
            case .completed: break
            case .ignored, .failed:
                return XCTFail("maximum message should complete with successful callbacks")
            }
            if frames.last?.isEnd == true { break }
        }

        XCTAssertEqual(frames.map(\.offset), [0, 236, 472, 708])
        XCTAssertEqual(frames.map { $0.data.count }, [244, 244, 244, 68])
        XCTAssertEqual(frames.map { $0.payloadCapacity }, Array(repeating: 236, count: 4))
        XCTAssertEqual(frames.map { Data($0.data.dropFirst(BLEFragmentReassembler.headerSize)) }, [
            Data(message[0..<236]), Data(message[236..<472]),
            Data(message[472..<708]), Data(message[708..<768]),
        ])

        var reassembler = BLEFragmentReassembler()
        var complete: Data?
        for (index, frame) in frames.enumerated() {
            let result = try reassembler.feed(frame.data, nowUS: UInt64(index + 1))
            if case .complete(let data) = result { complete = data }
        }
        XCTAssertEqual(complete, message)
    }

    func testQueuedTransfersSnapshotDifferentCapacitiesAndRemainFIFO() throws {
        var scheduler = BLEWriteScheduler()
        let first = try XCTUnwrap(scheduler.enqueue(
            message: Data(repeating: 0x11, count: 30), channel: 1,
            transferID: 1, requestSequence: 301, payloadCapacity: 12))
        XCTAssertEqual(first.payloadCapacity, 12)

        XCTAssertNil(try scheduler.enqueue(
            message: Data(repeating: 0x22, count: 250), channel: 4,
            transferID: 2, requestSequence: 302, payloadCapacity: 236))

        guard case .frame = scheduler.acknowledgeSuccess(channel: 1),
              case .frame(let firstFinal) = scheduler.acknowledgeSuccess(channel: 1),
              firstFinal.offset == 24 else {
            return XCTFail("first transfer must keep its twelve-byte snapshot")
        }
        guard case .frame(let queued) = scheduler.acknowledgeSuccess(channel: 1) else {
            return XCTFail("FIFO completion must emit queued transfer")
        }
        XCTAssertEqual(queued.requestSequence, 302)
        XCTAssertEqual(queued.payloadCapacity, 236)
        XCTAssertEqual(queued.offset, 0)
        XCTAssertEqual(queued.data.count, 244)

        guard case .frame(let queuedFinal) = scheduler.acknowledgeSuccess(channel: 4) else {
            return XCTFail("large queued transfer must emit its final frame")
        }
        XCTAssertEqual(queuedFinal.offset, 236)
        XCTAssertEqual(queuedFinal.data.count, BLEFragmentReassembler.headerSize + 14)
        XCTAssertTrue(queuedFinal.isEnd)
    }

    func testWrongChannelDoesNotAdvanceAndFailureCancelsQueuedWork() throws {
        var scheduler = BLEWriteScheduler()
        let first = try XCTUnwrap(scheduler.enqueue(
            message: Data(repeating: 0x44, count: 30), channel: 2,
            transferID: 4, requestSequence: 401, payloadCapacity: 174))
        XCTAssertEqual(scheduler.acknowledgeSuccess(channel: 5), .ignored)
        XCTAssertEqual(scheduler.currentFrame, first)

        XCTAssertNil(try scheduler.enqueue(
            message: Data(repeating: 0x55, count: 5), channel: 3,
            transferID: 5, requestSequence: 402, payloadCapacity: 236))
        guard case .failed(let failure) = scheduler.acknowledgeFailure(channel: 2) else {
            return XCTFail("active failure must retire the active and queued transfers")
        }
        XCTAssertEqual(failure.requestSequence, 401)
        XCTAssertNil(scheduler.currentFrame)
        XCTAssertEqual(scheduler.queuedTransferCount, 0)
        XCTAssertEqual(scheduler.acknowledgeSuccess(channel: 3), .ignored)
    }

    func testCancellationAndRedactionRemainIndependentOfCapacity() throws {
        var scheduler = BLEWriteScheduler()
        let frame = try XCTUnwrap(scheduler.enqueue(
            message: Data((0..<768).map { UInt8($0 & 0xff) }), channel: 2,
            transferID: 6, requestSequence: 501, redacted: true,
            payloadCapacity: 236))
        XCTAssertTrue(frame.redacted)
        XCTAssertFalse(frame.data.isEmpty)
        XCTAssertTrue(frame.logData.isEmpty)
        scheduler.cancelAll()
        XCTAssertNil(scheduler.currentFrame)
        XCTAssertEqual(scheduler.queuedTransferCount, 0)
    }

    func testRawReadRequestIsFourLegacyFramesAndOneLargeFrameByteIdentically() throws {
        let request = try RawCaptureProtocol.request(
            operation: .read, sequence: 42, token: 7, offset: 512)
        let message = try BLECodec.encodeValidated(request)
        XCTAssertEqual(message.count, 37)

        func frames(payloadCapacity: Int) throws -> [BLEWriteFrame] {
            var scheduler = BLEWriteScheduler()
            var result = [try XCTUnwrap(scheduler.enqueue(
                message: message, channel: 3, transferID: 42, requestSequence: 42,
                payloadCapacity: payloadCapacity))]
            while !result.last!.isEnd {
                guard case .frame(let next) = scheduler.acknowledgeSuccess(channel: 3) else {
                    throw BLECodecError.argument
                }
                result.append(next)
            }
            return result
        }

        let legacy = try frames(payloadCapacity: 12)
        let large = try frames(payloadCapacity: 236)
        XCTAssertEqual(legacy.count, 4)
        XCTAssertEqual(large.count, 1)

        func reassemble(_ frames: [BLEWriteFrame]) throws -> Data {
            var reassembler = BLEFragmentReassembler()
            var result: Data?
            for (index, frame) in frames.enumerated() {
                if case .complete(let message) = try reassembler.feed(frame.data, nowUS: UInt64(index + 1)) {
                    result = message
                }
            }
            return try XCTUnwrap(result)
        }
        XCTAssertEqual(try reassemble(legacy), message)
        XCTAssertEqual(try reassemble(large), message)
    }

    /// Optional external-proof fixture export. The fixture is intentionally
    /// produced by this production scheduler test, then consumed by the
    /// portable C decoder proof under the plan's external evidence folder.
    func testWritesPortableCDecoderProofFixtureWhenRequested() throws {
        guard let outputPath = ProcessInfo.processInfo.environment["OPSLAUNCH_MTU_PROOF_FRAMES"] else {
            return
        }
        let request = try RawCaptureProtocol.request(
            operation: .read, sequence: 42, token: 7, offset: 512)
        let message = try BLECodec.encodeValidated(request)

        func frames(payloadCapacity: Int) throws -> [BLEWriteFrame] {
            var scheduler = BLEWriteScheduler()
            var result = [try XCTUnwrap(scheduler.enqueue(
                message: message, channel: 3, transferID: 42, requestSequence: 42,
                payloadCapacity: payloadCapacity))]
            while !result.last!.isEnd {
                guard case .frame(let next) = scheduler.acknowledgeSuccess(channel: 3) else {
                    throw BLECodecError.argument
                }
                result.append(next)
            }
            return result
        }

        var output = Data([0x4d, 0x54, 0x55, 0x31]) // "MTU1"
        appendLE16(UInt16(message.count), to: &output)
        output.append(message)
        output.append(2)
        for (valueCapacity, payloadCapacity) in [(20, 12), (244, 236)] {
            let generated = try frames(payloadCapacity: payloadCapacity)
            appendLE16(UInt16(valueCapacity), to: &output)
            appendLE16(UInt16(generated.count), to: &output)
            for frame in generated {
                appendLE16(UInt16(frame.data.count), to: &output)
                output.append(frame.data)
            }
        }
        try output.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
    }

    private func appendLE16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
    }
}
