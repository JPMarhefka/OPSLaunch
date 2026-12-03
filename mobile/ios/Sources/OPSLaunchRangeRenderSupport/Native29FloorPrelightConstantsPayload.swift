// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The value-only payload used by the Native29 prelight constants witness.
///
/// The payload deliberately contains no texture handles. The group order is
/// the ABI order shared by the Swift runtime and the Metal function constants,
/// and the token is only a bounded diagnostic integrity check.
public struct Native29FloorPrelightConstantsPayload: Equatable, Sendable {
    public static let groupCount = 28

    public enum PayloadError: Error, Equatable, Sendable {
        case wrongGroupCount(Int)
        case nonFiniteComponent(group: Int, lane: Int)
    }

    public let groups: [SIMD4<Float>]
    public let token: SIMD4<Float>

    public init(groups: [SIMD4<Float>]) throws {
        try Self.validate(groups)
        self.groups = groups
        self.token = Self.integrityToken(for: groups)
    }

    public func matches(token: SIMD4<Float>) -> Bool {
        for lane in 0..<4 {
            guard self.token[lane].bitPattern == token[lane].bitPattern else {
                return false
            }
        }
        return true
    }

    public static func integrityToken(for groups: [SIMD4<Float>]) -> SIMD4<Float> {
        var first: UInt32 = 2_166_136_261
        var second: UInt32 = 0x9E37_79B9
        let prime: UInt32 = 16_777_619

        for group in groups {
            for lane in 0..<4 {
                let component = group[lane]
                let bits = component.bitPattern
                first = (first ^ bits) &* prime
                second = (second ^ bits) &* prime
            }
        }

        return SIMD4<Float>(
            Float(first & 0xFFFF),
            Float((first >> 16) & 0xFFFF),
            Float(second & 0xFFFF),
            Float((second >> 16) & 0xFFFF))
    }

    private static func validate(_ groups: [SIMD4<Float>]) throws {
        guard groups.count == groupCount else {
            throw PayloadError.wrongGroupCount(groups.count)
        }

        for (groupIndex, group) in groups.enumerated() {
            for laneIndex in 0..<4 where !group[laneIndex].isFinite {
                throw PayloadError.nonFiniteComponent(group: groupIndex, lane: laneIndex)
            }
        }
    }
}
