import XCTest
@testable import OPSLaunchCore

final class ClubAnalyticsTests: XCTestCase {
    private func shot(club: UUID, carry: Double?, session: UUID? = nil,
                      simulated: Bool = false, sequence: UInt32) -> ShotRecord {
        var metrics: [String: MetricValue] = [
            "metric_1": MetricValue(value: 120, unit: "mph", source: "radar", validity: .valid),
            "metric_2": MetricValue(value: 90, unit: "mph", source: "radar", validity: .valid)
        ]
        if let carry { metrics["carry"] = MetricValue(value: carry, unit: "yd", source: "model", validity: .estimated, kind: "ESTIMATED") }
        var record = ShotRecord(deviceID: "radar", deviceSequence: sequence,
                                capturedAt: Date(timeIntervalSince1970: Double(sequence)),
                                transport: simulated ? .simulated : .live, sessionID: session,
                                clubID: club, measurements: ShotMeasurements(metrics: metrics))
        if let carry {
            record.trajectoryAnalysis = TrajectoryAnalysis(modelVersion: "test",
                                                            carryYards: carry,
                                                            apexYards: 10,
                                                            flightTimeSeconds: 1,
                                                            landingSpeedMPH: 10,
                                                            landingAngleDegrees: 20,
                                                            confidence: 1)
        }
        return record
    }

    func testSampleMeanSpreadAndIndependentMetricDenominators() {
        let club = ClubProfile(displayName: "7-Iron", category: .iron, number: 7, sortOrder: 0)
        let shots = [shot(club: club.id, carry: 145, sequence: 1),
                     shot(club: club.id, carry: 150, sequence: 2),
                     shot(club: club.id, carry: 155, sequence: 3),
                     shot(club: club.id, carry: nil, sequence: 4),
                     shot(club: club.id, carry: -1, sequence: 5),
                     shot(club: club.id, carry: 100, simulated: true, sequence: 6)]
        let result = ClubAnalytics.calculate(shots: shots, clubs: [club], scope: .allTime, clubID: club.id)
        XCTAssertEqual(result.summary.mean!, 150, accuracy: 0.0001)
        XCTAssertEqual(result.summary.sampleSpread!, 5, accuracy: 0.0001)
        XCTAssertEqual(result.summary.sampleCount, 3)
        XCTAssertEqual(result.summary(forMetric: "ballSpeed").sampleCount, 5)
    }

    func testUnavailableRowsAndUnroundedGapsStayInBagOrder() {
        let driver = ClubProfile(displayName: "Driver", category: .wood, sortOrder: 0)
        let iron = ClubProfile(displayName: "7-Iron", category: .iron, sortOrder: 1)
        let wedge = ClubProfile(displayName: "Wedge", category: .wedge, sortOrder: 2)
        let shots = [shot(club: driver.id, carry: 245.25, sequence: 1), shot(club: wedge.id, carry: 100.125, sequence: 2)]
        let result = ClubAnalytics.calculate(shots: shots, clubs: [driver, iron, wedge], scope: .allTime)
        XCTAssertEqual(result.bagRows.map(\.id), [driver.id, wedge.id, iron.id])
        XCTAssertNil(result.bagRows[2].carry.mean)
        XCTAssertEqual(result.bagRows[0].nextShorterGap!, 145.125, accuracy: 0.000001)
        XCTAssertNil(result.bagRows[1].nextShorterGap)
    }

    func testUnselectedSessionIsEmptyRatherThanAllTime() {
        let club = ClubProfile(displayName: "7-Iron", category: .iron, sortOrder: 0)
        let result = ClubAnalytics.calculate(
            shots: [shot(club: club.id, carry: 150, sequence: 1)],
            clubs: [club], scope: .session(nil))
        XCTAssertEqual(result.summary, .unavailable)
        XCTAssertTrue(result.carrySamples.isEmpty)
    }
}
