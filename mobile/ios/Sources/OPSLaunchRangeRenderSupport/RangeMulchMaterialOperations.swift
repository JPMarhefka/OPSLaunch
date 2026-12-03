// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeMulchOperationError: Error, Equatable, Sendable {
    case nonFinite
    case negativeStrength
    case zeroNormal
}

/// Pure numerical reference, not a material binding or asset/frame admission.
/// Source: Blender 9e2066aef7ef, Mulch NUMERICAL_WITNESSES_R1 SHA256
/// 16f2102fdb113efdc1dec6b150117b182bd8b35349d4f0dc0149d27df6dd0a27.
/// Those witnesses are real-arithmetic equations, not executed shader outputs.
public enum RangeMulchMaterialOperations {
    public static let objectScale: Float = 0.625
    public static let multiplyFactor = Float(bitPattern: 1061662228)
    public static let multiplyTint = SIMD3<Float>(
        Float(bitPattern: 1047233823), Float(bitPattern: 1036160860), Float(bitPattern: 1021665346))
    public static let normalStrength = Float(bitPattern: 1051595899)

    /// Prior same-build calibration only. The current Mulch film buffer was not
    /// observed; colorToFloat/roughness deliberately require explicit weights.
    public static let priorCalibratedRGBToY = SIMD3<Float>(
        Float(bitPattern: 1046068752), Float(bitPattern: 1060574547), Float(bitPattern: 1033099722))

    // Row-major B matches the pinned supplied-texture source-config transform.
    private static let forwardRows: [SIMD3<Float>] = [
        bits(1062374622, 1043713162, 846934414),
        bits(1023932063, 1064796310, 3004016349),
        bits(1015804119, 1033127196, 1063851989)]
    // Inverse of exact Float32 B in Decimal70, each coefficient rounded once
    // to Float32 RNTE. This is a numerical inverse, not another OCIO observation.
    private static let inverseRows: [SIMD3<Float>] = [
        bits(1067240151, 3194377914, 3002004721),
        bits(3173794788, 1065706015, 858063897),
        bits(3164659430, 3181448176, 1066177595)]

    /// Object output -> identity POINT rotation/location, scale .625 -> FLAT XY.
    /// Caller supplies source-local coordinates; no shader getter space is inferred.
    public static func objectXY(sourceLocal: SIMD3<Float>) throws -> SIMD2<Float> {
        let p = try finite(sourceLocal)
        return SIMD2(p.x * objectScale, p.y * objectScale)
    }

    /// Algebraic inverse of native Q=(-source.y, source.z, -source.x).
    /// Does not assert that an arbitrary native/world getter has this encoding.
    public static func objectXY(nativeQPosition: SIMD3<Float>) throws -> SIMD2<Float> {
        let p = try finite(nativeQPosition)
        return try objectXY(sourceLocal: SIMD3(-p.z, -p.x, p.y))
    }

    /// Source mix_mul -> interp(a,a*tint,saturate(f)); interp is a+f*(b-a).
    /// Preserve this order, negative values and HDR. No Principled base clamp here.
    public static func multiplySourceLinearRec709(_ rgb: SIMD3<Float>) throws -> SIMD3<Float> {
        let a = try finite(rgb)
        let product = a * multiplyTint
        return try finite(a + clamp01(multiplyFactor) * (product - a))
    }

    public static func sourceLinearToDisplayP3(_ rgb: SIMD3<Float>) throws -> SIMD3<Float> {
        try transform(forwardRows, rgb)
    }

    public static func displayP3ToSourceLinear(_ rgb: SIMD3<Float>) throws -> SIMD3<Float> {
        try transform(inverseRows, rgb)
    }

    /// B * sourceOperation(B^-1 * rgb). Never apply a Rec709 tint directly in P3.
    /// For |P3 input component| <=16, documented nonfused Float32 absolute bound
    /// is 4e-5 against real B*D*B^-1 (not bit equality/source shader execution).
    public static func multiplyLinearDisplayP3(_ rgb: SIMD3<Float>) throws -> SIMD3<Float> {
        try sourceLinearToDisplayP3(multiplySourceLinearRec709(displayP3ToSourceLinear(rgb)))
    }

    /// Full sampled RGB decode then TANGENT/DISPLACED/OPENGL strength, BEFORE
    /// source TBN application. Zero is a valid algebraic vector here, not a normal.
    /// No sample normalization, positive-Z reconstruction, green flip or RGB clamp.
    public static func normalBeforeBasis(_ rgb: SIMD3<Float>, strength: Float = normalStrength) throws -> SIMD3<Float> {
        let sample = try finite(rgb)
        guard strength.isFinite else { throw RangeMulchOperationError.nonFinite }
        guard strength >= 0 else { throw RangeMulchOperationError.negativeStrength }
        let c = try finite(2 * (sample - SIMD3(repeating: 0.5)))
        return try finite(SIMD3(c.x * strength, c.y * strength, 1 + clamp01(strength) * (c.z - 1)))
    }

    /// Unit tangent-space reference only. Source normalizes AFTER its actual TBN;
    /// this does not substitute for a nonorthonormal frame, world/backface handling
    /// or source sd.N fallback. Undefined zero is rejected explicitly.
    public static func unitTangentReference(_ rgb: SIMD3<Float>, strength: Float = normalStrength) throws -> SIMD3<Float> {
        let c = try normalBeforeBasis(rgb, strength: strength)
        let lengthSquared = dot(c, c)
        guard lengthSquared.isFinite else { throw RangeMulchOperationError.nonFinite }
        guard lengthSquared > 0 else { throw RangeMulchOperationError.zeroNormal }
        return try finite(c / lengthSquared.squareRoot())
    }

    /// Explicit working-basis film weights; no red-only/mean conversion or clamp.
    public static func colorToFloat(_ rgb: SIMD3<Float>, rgbToY: SIMD3<Float>) throws -> Float {
        let value = dot(try finite(rgb), try finite(rgbToY))
        guard value.isFinite else { throw RangeMulchOperationError.nonFinite }
        return value
    }

    /// Principled saturation occurs AFTER sampled RGB -> Color-to-Float.
    public static func roughness(_ rgb: SIMD3<Float>, rgbToY: SIMD3<Float>) throws -> Float {
        clamp01(try colorToFloat(rgb, rgbToY: rgbToY))
    }

    /// Conditional source byte-sRGB branch only: decode the ALREADY FILTERED
    /// encoded sample. Does not select the actual Mulch decoder/backend/mip path.
    /// Linear-input data must bypass this operation. No image IO is performed.
    public static func decodeConditionalByteSRGB(_ rgb: SIMD3<Float>) throws -> SIMD3<Float> {
        let c = try finite(rgb)
        func decode(_ v: Float) -> Float {
            if v < 0.04045 { return v < 0 ? 0 : v * (1 / Float(12.92)) }
            return powf((v + 0.055) * (1 / Float(1.055)), 2.4)
        }
        return try finite(SIMD3(decode(c.x), decode(c.y), decode(c.z)))
    }

    private static func bits(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> SIMD3<Float> {
        SIMD3(Float(bitPattern: x), Float(bitPattern: y), Float(bitPattern: z))
    }
    private static func finite(_ v: SIMD3<Float>) throws -> SIMD3<Float> {
        guard v.x.isFinite && v.y.isFinite && v.z.isFinite else { throw RangeMulchOperationError.nonFinite }
        return v
    }
    private static func clamp01(_ v: Float) -> Float { min(max(v, 0), 1) }
    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        ((a.x * b.x) + (a.y * b.y)) + (a.z * b.z)
    }
    private static func transform(_ rows: [SIMD3<Float>], _ rgb: SIMD3<Float>) throws -> SIMD3<Float> {
        let c = try finite(rgb)
        return try finite(SIMD3(dot(rows[0], c), dot(rows[1], c), dot(rows[2], c)))
    }
}
