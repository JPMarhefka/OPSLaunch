// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29FloorPrelightConstantsPayloadTests: XCTestCase {
    func testPayloadPreservesExactGroupAndLaneBitPatterns() throws {
        let groups = sentinelGroups()
        let payload = try Native29FloorPrelightConstantsPayload(groups: groups)

        XCTAssertEqual(payload.groups.count, Native29FloorPrelightConstantsPayload.groupCount)
        XCTAssertEqual(payload.groups[0][0].bitPattern, (-0.0 as Float).bitPattern)
        XCTAssertEqual(
            payload.groups[0][1].bitPattern,
            Float.leastNonzeroMagnitude.bitPattern)
        XCTAssertEqual(
            payload.groups[0][2].bitPattern,
            (-Float.leastNonzeroMagnitude).bitPattern)
        XCTAssertEqual(
            payload.groups[27][3].bitPattern,
            SIMD4<Float>(27.25, -27.5, 27.75, -27.875)[3].bitPattern)
    }

    func testKnownChecksumUsesTwoWrappingAccumulatorsAndFourExactLanes() throws {
        let payload = try Native29FloorPrelightConstantsPayload(groups: sentinelGroups())

        XCTAssertEqual(payload.token, SIMD4<Float>(60995, 39059, 19767, 44203))
        XCTAssertTrue(payload.matches(token: payload.token))
        XCTAssertFalse(
            payload.matches(token: SIMD4<Float>(payload.token[0] + 1, payload.token[1], payload.token[2], payload.token[3])))
    }

    func testPayloadRejectsWrongCountAndNonFiniteComponents() {
        XCTAssertThrowsError(
            try Native29FloorPrelightConstantsPayload(
                groups: Array(repeating: SIMD4<Float>(repeating: 1), count: 27)))

        var nonFinite = sentinelGroups()
        nonFinite[12][2] = .nan
        XCTAssertThrowsError(
            try Native29FloorPrelightConstantsPayload(groups: nonFinite))

        nonFinite[12][2] = .infinity
        XCTAssertThrowsError(
            try Native29FloorPrelightConstantsPayload(groups: nonFinite))
    }

    private func sentinelGroups() -> [SIMD4<Float>] {
        var groups = (0..<Native29FloorPrelightConstantsPayload.groupCount).map { index in
            let value = Float(index)
            return SIMD4<Float>(value + 0.25, -value - 0.5, value + 0.75, -value - 0.875)
        }
        groups[0] = SIMD4<Float>(-0.0, .leastNonzeroMagnitude, -.leastNonzeroMagnitude, 1.0)
        return groups
    }
}
