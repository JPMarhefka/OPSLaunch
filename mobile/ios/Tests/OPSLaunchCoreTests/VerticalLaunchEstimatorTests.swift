import XCTest
@testable import OPSLaunchCore

final class VerticalLaunchEstimatorTests: XCTestCase {
    private let fixture: [AngleEvidencePoint] = [
        .init(timeOffsetSeconds: 0.004, radialSpeedMPH: 156.566547025, weight: 1), .init(timeOffsetSeconds: 0.008, radialSpeedMPH: 157.332565472, weight: 1), .init(timeOffsetSeconds: 0.012, radialSpeedMPH: 157.869521654, weight: 1), .init(timeOffsetSeconds: 0.016, radialSpeedMPH: 158.259995463, weight: 1), .init(timeOffsetSeconds: 0.020, radialSpeedMPH: 158.552594736, weight: 1), .init(timeOffsetSeconds: 0.024, radialSpeedMPH: 158.777385848, weight: 1), .init(timeOffsetSeconds: 0.028, radialSpeedMPH: 158.953751017, weight: 1), .init(timeOffsetSeconds: 0.032, radialSpeedMPH: 159.094628788, weight: 1)]
    func testNoiselessFixtureRecoversAngleAndRange() throws {
        guard case .accepted(let result) = VerticalLaunchEstimator().estimate(points: fixture, ballSpeedMPH: 160) else { return XCTFail("expected accepted") }
        XCTAssertEqual(result.degrees, 14, accuracy: 0.15); XCTAssertEqual(result.diagnostics!.fittedRangeMeters, 1.8288, accuracy: 0.03); XCTAssertEqual(result.diagnostics?.usedPointCount, 8); XCTAssertLessThanOrEqual(result.confidence, 0.75)
    }
    func testMalformedEvidenceUsesTypedRejections() {
        XCTAssertEqual(VerticalLaunchEstimator().estimate(points: fixture, ballSpeedMPH: 0), .rejected(.invalidBallSpeed))
        XCTAssertEqual(VerticalLaunchEstimator().estimate(points: Array(fixture.prefix(5)), ballSpeedMPH: 160), .rejected(.insufficientEvidence))
        var duplicate = fixture; duplicate[1] = .init(timeOffsetSeconds: fixture[0].timeOffsetSeconds, radialSpeedMPH: fixture[1].radialSpeedMPH, weight: 1)
        XCTAssertEqual(VerticalLaunchEstimator().estimate(points: duplicate, ballSpeedMPH: 160), .rejected(.duplicateTimestamp))
        XCTAssertEqual(VerticalLaunchEstimator().estimate(points: fixture, ballSpeedMPH: 160, geometry: RadarGeometryPrior(minimumRangeMeters: 2, maximumRangeMeters: 1)), .rejected(.invalidGeometry))
        var invalid = fixture; invalid[0] = .init(timeOffsetSeconds: 0, radialSpeedMPH: 150, weight: 1)
        XCTAssertEqual(VerticalLaunchEstimator().estimate(points: invalid, ballSpeedMPH: 160), .rejected(.invalidEvidence))
        invalid = fixture; invalid[0] = .init(timeOffsetSeconds: 0.004, radialSpeedMPH: 164, weight: 1)
        XCTAssertEqual(VerticalLaunchEstimator().estimate(points: invalid, ballSpeedMPH: 160), .rejected(.radialSpeedExceedsBallSpeed))
    }
    func testHuberOutlierRecoveryAndRangePriorSensitivity() throws {
        var noisy = fixture; noisy[3] = .init(timeOffsetSeconds: noisy[3].timeOffsetSeconds, radialSpeedMPH: noisy[3].radialSpeedMPH + 4, weight: 0.25)
        guard case .accepted(let recovered) = VerticalLaunchEstimator().estimate(points: noisy, ballSpeedMPH: 160) else { return XCTFail("expected accepted") }
        XCTAssertEqual(recovered.degrees, 14, accuracy: 1.5)
        guard case .accepted(let correct) = VerticalLaunchEstimator().estimate(points: fixture, ballSpeedMPH: 160), case .accepted(let fiveFoot) = VerticalLaunchEstimator().estimate(points: fixture, ballSpeedMPH: 160, geometry: RadarGeometryPrior(nominalRangeMeters: 1.524, minimumRangeMeters: 1.524, maximumRangeMeters: 1.524)), case .accepted(let sevenFoot) = VerticalLaunchEstimator().estimate(points: fixture, ballSpeedMPH: 160, geometry: RadarGeometryPrior(nominalRangeMeters: 2.1336, minimumRangeMeters: 2.1336, maximumRangeMeters: 2.1336)) else { return XCTFail("expected accepted") }
        XCTAssertLessThan(correct.diagnostics!.weightedRMSEMilesPerHour, fiveFoot.diagnostics!.weightedRMSEMilesPerHour)
        XCTAssertLessThan(correct.diagnostics!.weightedRMSEMilesPerHour, sevenFoot.diagnostics!.weightedRMSEMilesPerHour)
    }
    func testSearchIncludesBothRangeBracketEndpoints() throws {
        let geometry = RadarGeometryPrior()
        for range in [geometry.minimumRangeMeters, geometry.maximumRangeMeters] {
            let angle = 14.0 * Double.pi / 180
            let vx = 160.0 * 0.44704 * cos(angle), vz = 160.0 * 0.44704 * sin(angle)
            let points = (1...8).map { index -> AngleEvidencePoint in
                let t = Double(index) * 0.004
                let x = range + vx * t, z = geometry.launchHeightMeters - geometry.radarHeightMeters + vz * t
                return AngleEvidencePoint(timeOffsetSeconds: t, radialSpeedMPH: (vx*x + vz*z)/hypot(x,z)/0.44704, weight: 1)
            }
            guard case .accepted(let result) = VerticalLaunchEstimator().estimate(points: points, ballSpeedMPH: 160, geometry: geometry) else { return XCTFail("expected endpoint fit") }
            XCTAssertEqual(try XCTUnwrap(result.diagnostics).fittedRangeMeters, range, accuracy: 1e-7)
        }
    }

}
