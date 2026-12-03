import XCTest
@testable import OPSLaunchCore

#if DEBUG
final class Native29FullIQWireFixtureTests: XCTestCase {
    func testFixtureTraversesWireDecodersAndFullEvidenceAnalysis() throws {
        let encoded = try Native29FullIQWireFixture.encodedShot(
            sequence: 0x7f29_0123, timestampUS: 1_700_000_123_456)
        let message = try BLECodec.decode(encoded)
        XCTAssertEqual(message.type, 8)
        XCTAssertEqual(message.sequence, 0x7f29_0123)
        XCTAssertNoThrow(try BLECodec.validateSchema(message))

        guard case .success(let evidence?) = ShotResultEvidenceDecoder.decode(
            message.field(tag: 0x21)) else {
            return XCTFail("fixture evidence must decode")
        }
        XCTAssertEqual(evidence.points.count, 6)
        XCTAssertEqual(evidence.selectedSpeedMPH, 141.5665, accuracy: 0.0001)
        XCTAssertEqual(evidence.points.map(\.recordIndex), Array(0..<6))

        let metrics = try XCTUnwrap(Self.metrics(from: message))
        XCTAssertEqual(metrics["metric_1"]?.source, "ops243_iq")
        XCTAssertEqual(metrics["metric_1"]?.unit, "mph")
        XCTAssertEqual(try XCTUnwrap(metrics["metric_2"]?.value), 95.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(metrics["metric_5"]?.value), 3_200, accuracy: 0.001)
        XCTAssertEqual(Native29FullIQWireFixture.scenarioID,
                       "native29-full-iq-wire-v1")

        let club = try XCTUnwrap(ClubCatalog.defaults.first)
        let analysis = LaunchMetricsPipeline.analyze(
            metrics: metrics, evidence: evidence, evidenceIssue: nil,
            club: club, profile: .legacy)
        XCTAssertNotNil(analysis.verticalLaunchEstimate)
        XCTAssertNotNil(analysis.trajectoryAnalysis)
        XCTAssertNotEqual(analysis.metrics["carry"]?.source,
                          "ops243_iq_compact")
    }

    private static func metrics(from message: BLEMessage) -> [String: MetricValue]? {
        let units = ["none", "mph", "us", "ratio", "rpm"]
        let sources = ["none", "ops243_sz", "ops243_iq", "xmc_trigger", "sz_derived"]
        let kinds = ["measured", "derived_measurement", "estimated", "unavailable"]
        var output: [String: MetricValue] = [:]
        for field in message.fields.filter({ $0.tag == 0x20 }) {
            guard field.value.count >= 8 else { return nil }
            let bytes = field.value
            let id = BLECodec.readLE16(bytes, 0)
            let flags = bytes[2]
            let value: Double? = flags & 1 != 0
                ? Double(bitPattern: UInt64(BLECodec.readLE32(bytes, 8)) |
                         UInt64(BLECodec.readLE32(bytes, 12)) << 32) : nil
            let confidence: Float? = flags & 2 != 0
                ? Float(bitPattern: BLECodec.readLE32(bytes, 16)) : nil
            guard Int(bytes[3]) < units.count, Int(bytes[4]) < sources.count,
                  Int(bytes[5]) < kinds.count else { return nil }
            output["metric_\(id)"] = MetricValue(
                value: value, unit: units[Int(bytes[3])],
                source: sources[Int(bytes[4])],
                validity: bytes[6] == 0 ? .valid : .absent,
                confidence: confidence, kind: kinds[Int(bytes[5])],
                present: flags & 1 != 0)
        }
        return output.count == 5 ? output : nil
    }
}
#endif
