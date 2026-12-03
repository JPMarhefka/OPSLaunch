// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29SourceBaselineTexturePilotTests: XCTestCase {
    private typealias Pilot = Native29SourceBaselineTexturePilot
    private func source(id: String = Pilot.sourceID, sha: String = Pilot.sourceSHA256, semantic: String = "normal") throws -> RangeBakedResource {
        let row: [String: Any] = ["id": id, "kind": "texture", "path": "textures/\(Pilot.sourceID).exr", "sha256": sha,
                                "residencyGroup": "shared-textures", "dependencies": [],
                                "semantic": semantic, "colorSpace": "linear-non-color", "width": 1024, "height": 1024, "mipLevels": 11]
        return try JSONDecoder().decode(RangeBakedResource.self, from: JSONSerialization.data(withJSONObject: row))
    }
    private func context() throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent(Pilot.contextFile))
    }
    func testWrongSourceOrSemanticCannotUseRepresentation() throws {
        for row in [try source(id: "branch-normal"), try source(sha: String(repeating: "0", count: 64)), try source(semantic: "color")] {
            XCTAssertThrowsError(try Pilot.validate(source: row, contextData: context(), derivativeData: Data())) {
                XCTAssertEqual($0 as? Pilot.Failure, .sourceIdentity)
            }
        }
    }
    func testAbsentOrModifiedContextFailsBeforeDerivative() throws {
        var changed = try context(); changed[0] ^= 1
        for data in [Data(), changed] {
            XCTAssertThrowsError(try Pilot.validate(source: source(), contextData: data, derivativeData: Data())) {
                XCTAssertEqual($0 as? Pilot.Failure, .contextIdentity)
            }
        }
    }
    func testAbsentWrongSizeAndWrongHashDerivativeFail() throws {
        for data in [Data(), Data(repeating: 0, count: Pilot.derivativeBytes - 1), Data(repeating: 0, count: Pilot.derivativeBytes)] {
            XCTAssertThrowsError(try Pilot.validate(source: source(), contextData: context(), derivativeData: data)) {
                XCTAssertEqual($0 as? Pilot.Failure, .derivativeIdentity)
            }
        }
    }
    func testAuthenticatedExternalPilotAcceptsAndSingleByteMutationRejects() throws {
        guard let path = ProcessInfo.processInfo.environment["NATIVE29_SOURCE_BASELINE_TEXTURE_PILOT_ROOT"] else {
            throw XCTSkip("Set the immutable external texture pilot root for actual-byte validation")
        }
        var bytes = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent(Pilot.derivativeMember))
        XCTAssertNoThrow(try Pilot.validate(source: source(), contextData: context(), derivativeData: bytes))
        bytes[bytes.count - 1] ^= 1
        XCTAssertThrowsError(try Pilot.validate(source: source(), contextData: context(), derivativeData: bytes)) {
            XCTAssertEqual($0 as? Pilot.Failure, .derivativeIdentity)
        }
    }
}
#endif
