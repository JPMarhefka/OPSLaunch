// SPDX-License-Identifier: AGPL-3.0-or-later

import simd

/// Fail-closed errors for the source EEVEE Bump algebra.  This operator is a
/// pure source-frame substrate; it does not establish a RealityKit normal
/// getter/setter space or admit a material route.
public enum RangeSourceGeneratedConstantBumpOperatorError: Error, Equatable, Sendable {
    case invalid(String)
    case degenerateSurface
    case invalidDeterminant
    case invalidOutput
}

/// The CPU form of the exact captured EEVEE `node_bump` body.  `dPdx` and
/// `dPdy` are already source-world derivatives after the caller's explicit
/// derivative-scale choice.  `heightXY` contains two re-evaluated heights,
/// not height derivatives divided by the filter width.
public enum RangeSourceGeneratedConstantBumpOperator {
    public static func apply(strength: Float,
                              distance: Float,
                              filterWidth: Float,
                              height: Float,
                              heightXY: SIMD2<Float>,
                              normal: SIMD3<Float>,
                              dPdx: SIMD3<Float>,
                              dPdy: SIMD3<Float>,
                              frontFacing: Bool,
                              invertSign: Float) throws -> SIMD3<Float> {
        let scalarValues = [strength, distance, filterWidth, height,
                             heightXY.x, heightXY.y,
                             normal.x, normal.y, normal.z,
                             dPdx.x, dPdx.y, dPdx.z,
                             dPdy.x, dPdy.y, dPdy.z]
        guard scalarValues.allSatisfy(\.isFinite) else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalid("nonfinite-input")
        }
        guard distance > 0, filterWidth > 0 else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalid("positive-distance-filter-required")
        }
        guard invertSign == 1 || invertSign == -1 else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalid("invert-sign-must-be-plus-or-minus-one")
        }
        guard let unitNormal = normalized(normal) else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalid("normal")
        }

        // This is the exact source node ordering: Rx/Ry are derived from the
        // source position derivatives and the normalized interpolated N.
        let rx = cross(dPdy, unitNormal)
        let ry = cross(unitNormal, dPdx)
        let determinant = dot(dPdx, rx)
        guard determinant.isFinite else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalid("determinant-nonfinite")
        }
        guard determinant != 0 else {
            throw RangeSourceGeneratedConstantBumpOperatorError.degenerateSurface
        }

        let dHeight = SIMD2<Float>(heightXY.x - height, heightXY.y - height)
        let surfaceGradient = dHeight.x * rx + dHeight.y * ry
        let effectiveDistance = distance * (frontFacing ? invertSign : -invertSign)
        let determinantSign: Float = determinant > 0 ? 1 : -1
        let full = filterWidth * abs(determinant) * unitNormal
            - effectiveDistance * determinantSign * surfaceGradient
        guard let fullNormal = normalized(full) else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalidOutput
        }

        // EEVEE clamps only the strength lower bound.  It does not clamp to
        // one, so an authored strength above one remains meaningful.
        let appliedStrength = max(strength, 0)
        let mixed = (1 - appliedStrength) * unitNormal + appliedStrength * fullNormal
        guard let result = normalized(mixed) else {
            throw RangeSourceGeneratedConstantBumpOperatorError.invalidOutput
        }
        return result
    }

    private static func dot(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
        (lhs.x * rhs.x + lhs.y * rhs.y) + lhs.z * rhs.z
    }

    private static func cross(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(lhs.y * rhs.z - lhs.z * rhs.y,
              lhs.z * rhs.x - lhs.x * rhs.z,
              lhs.x * rhs.y - lhs.y * rhs.x)
    }

    private static func normalized(_ value: SIMD3<Float>) -> SIMD3<Float>? {
        let lengthSquared = dot(value, value)
        guard lengthSquared.isFinite, lengthSquared > 0 else { return nil }
        let length = sqrt(lengthSquared)
        guard length.isFinite, length > 0 else { return nil }
        let result = value / length
        return [result.x, result.y, result.z].allSatisfy(\.isFinite) ? result : nil
    }
}
