// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29RawGeometryTests: XCTestCase {
    func testExplicitRawGeometryFlagIsRecognizedAndCannotMixWithCapture() {
        let flag = "--opslaunch-native29-raw-geometry"
        XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: ["app", flag]), .rawGeometry)
        for args in [[flag, flag], [flag + "=/tmp/arbitrary.usdz"],
                     [flag, "--opslaunch-source-baseline"], [flag, "--opslaunch-source-baseline-capture"]] {
            XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: args), .malformedArguments)
        }
    }
    private func contextData() throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent(Native29RawGeometry.contextFile))
    }
    func testMissingOrChangedContextFailsClosed() throws {
        var changed = try contextData(); changed[0] ^= 1
        for bytes in [Data(), changed] {
            XCTAssertThrowsError(try Native29RawGeometry.load(bytes)) {
                XCTAssertEqual($0 as? Native29RawGeometry.Failure, .contextIdentity)
            }
        }
    }
    func testActualPinnedModelsAndTamper() throws {
        let context = try Native29RawGeometry.load(contextData())
        XCTAssertEqual(context.models.map(\.id), ["leaf", "branch_control", "remainder"])
        guard let path = ProcessInfo.processInfo.environment["NATIVE29_RAW_GEOMETRY_ROOT"] else {
            throw XCTSkip("Set verified immutable R15 root for actual-byte validation")
        }
        for model in context.models {
            var bytes = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent(model.member))
            XCTAssertNoThrow(try model.validate(bytes))
            bytes[bytes.count - 1] ^= 1
            XCTAssertThrowsError(try model.validate(bytes))
            XCTAssertThrowsError(try model.validate(Data()))
        }
    }
    func testCancelledOrSupersededGenerationCannotWrite() throws {
        var session = Native29SourceBaselineSession()
        let old = session.begin(ownerID: "raw", cameraID: "none")
        let future = Date().addingTimeInterval(100)
        XCTAssertNoThrow(try Native29RawGeometry.check(session: session, generation: old, deadline: future))
        session.cancel()
        XCTAssertThrowsError(try Native29RawGeometry.check(session: session, generation: old, deadline: future))
        let current = session.begin(ownerID: "raw", cameraID: "none")
        XCTAssertThrowsError(try Native29RawGeometry.check(session: session, generation: old, deadline: future))
        session.finish(generation: old)
        XCTAssertTrue(session.accepts(generation: current))
        XCTAssertThrowsError(try Native29RawGeometry.check(session: session, generation: current, deadline: Date.distantPast)) {
            XCTAssertEqual($0 as? Native29RawGeometry.Failure, .deadline)
        }
    }
    func testPreCancelledTaskCannotWriteEvenCurrentGeneration() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            var session = Native29SourceBaselineSession()
            let generation = session.begin(ownerID: "raw", cameraID: "none")
            XCTAssertThrowsError(try Native29RawGeometry.check(session: session, generation: generation,
                                                              deadline: Date.distantFuture)) {
                XCTAssertTrue($0 is CancellationError)
            }
        }
        try await task.value
    }
    func testResumedOldTimerCannotFailRearmedOperationOrCompletedRun() {
        var deadline = Native29RawGeometryDeadline()
        let date = Date().addingTimeInterval(100)
        let old = deadline.arm(until: date)
        XCTAssertTrue(deadline.accepts(old))
        // Same session and even identical wall-clock deadlines are distinct operations.
        let current = deadline.arm(until: date)
        XCTAssertFalse(deadline.accepts(old))
        XCTAssertTrue(deadline.accepts(current))
        deadline.clear() // cancellation or full completion
        XCTAssertFalse(deadline.accepts(current))
        let next = deadline.arm(until: date)
        XCTAssertFalse(deadline.accepts(current))
        XCTAssertTrue(deadline.accepts(next))
    }
}
#endif
