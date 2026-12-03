import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeHeaderCapsulePolicyTests: XCTestCase {
    func testSharedCapsuleRowUsesOnlyVisibleCapsulesForSpacing() {
        let hiddenReplay = RangeHeaderWidthPolicy.sharedCapsuleRowWidth(
            transport: 100,
            club: 120,
            status: 110,
            replay: 0,
            rowSpacing: 4,
            includeReplay: false)
        let visibleReplay = RangeHeaderWidthPolicy.sharedCapsuleRowWidth(
            transport: 100,
            club: 120,
            status: 110,
            replay: 44,
            rowSpacing: 4,
            includeReplay: true)

        XCTAssertEqual(hiddenReplay, 368, accuracy: 1e-9)
        XCTAssertEqual(visibleReplay, 416, accuracy: 1e-9)
    }

    func testSharedCapsuleWidthUsesWidestCentralContent() {
        XCTAssertEqual(
            RangeHeaderWidthPolicy.sharedCapsuleWidth(transport: 100, club: 120, status: 110),
            120,
            accuracy: 1e-9)
    }
}
