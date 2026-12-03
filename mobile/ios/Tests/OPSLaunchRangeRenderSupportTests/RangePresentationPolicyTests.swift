import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangePresentationPolicyTests: XCTestCase {
    func testWideLandscapeUsesStandardHeaderAndRightRail() {
        let policy = RangePresentationPolicy.resolve(width: 844, isAccessibilitySize: false)

        XCTAssertEqual(policy.metricsPlacement, .sixMetricRow)
        XCTAssertEqual(policy.headerDensity, .standard)
    }

    func testModernPhoneLandscapeUsableWidthKeepsRightRail() {
        let policy = RangePresentationPolicy.resolve(width: 720, isAccessibilitySize: false)

        XCTAssertEqual(policy.metricsPlacement, .sixMetricRow)
        XCTAssertEqual(policy.headerDensity, .standard)
    }

    func testNarrowLandscapeUsesBottomStripWithoutOverflow() {
        let policy = RangePresentationPolicy.resolve(width: 620, isAccessibilitySize: false)

        XCTAssertEqual(policy.metricsPlacement, .twoByThreeGrid)
        XCTAssertEqual(policy.headerDensity, .compact)
    }

    func testAccessibilitySizeAlwaysUsesCompactBottomStrip() {
        let policy = RangePresentationPolicy.resolve(width: 900, isAccessibilitySize: true)

        XCTAssertEqual(policy.metricsPlacement, .twoByThreeGrid)
        XCTAssertEqual(policy.headerDensity, .compact)
    }

    func testShortLandscapeHeightUsesCompactHeaderDensityEvenWhenWide() {
        let policy = RangePresentationPolicy.resolve(width: 844, height: 354, isAccessibilitySize: false)

        XCTAssertEqual(policy.metricsPlacement, .sixMetricRow)
        XCTAssertEqual(policy.headerDensity, .compact)
    }

    func testUltraShortLandscapeUsesInlineStateBudgetForTwoByThreeReadouts() {
        let policy = RangePresentationPolicy.resolve(width: 568, height: 320, isAccessibilitySize: false)

        XCTAssertTrue(policy.isUltraShortHeight)
        XCTAssertEqual(policy.metricsPlacement, .twoByThreeGrid)

        let budget = RangeVerticalLayoutBudget.forPolicy(policy)
        XCTAssertEqual(budget.requiredHeight, 306, accuracy: 0.001)
        XCTAssertTrue(budget.fits(in: 320))
        XCTAssertTrue(budget.fits(in: 354))
    }
}
