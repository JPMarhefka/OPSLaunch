// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Selected diagnostic receiver arithmetic. Weight already represents the
/// effective Ramp; no Noise, threshold, gamma, gain, opacity or clamp operation.
public enum RangeSourceRampWeightOperations {
    // Non-inlined scalar boundaries preserve the declared Float32 rounding
    // points in the CPU reference, including optimized callers.
    @inline(never) private static func subtract(_ a:Float,_ b:Float)->Float { a-b }
    @inline(never) private static func multiply(_ a:Float,_ b:Float)->Float { a*b }
    @inline(never) private static func add(_ a:Float,_ b:Float)->Float { a+b }
    public static func ramp(weight:Float,endpoint0:SIMD3<Float>,endpoint1:SIMD3<Float>) throws -> SIMD3<Float> {
        guard weight.isFinite,weight >= -0.00002,weight <= 1.00002,
              (0..<3).allSatisfy({endpoint0[$0].isFinite && endpoint1[$0].isFinite}) else {
            throw RangeSourceRampWeightError.invalid("ramp-operation-input")
        }
        var result=SIMD3<Float>.zero
        for i in 0..<3 { result[i]=add(endpoint0[i],multiply(subtract(endpoint1[i],endpoint0[i]),weight)) }
        guard (0..<3).allSatisfy({result[$0].isFinite}) else { throw RangeSourceRampWeightError.invalid("ramp-operation-output") }
        return result
    }
    public static func receiverRGB(_ source:SIMD3<Float>) throws -> SIMD3<Float> {
        guard (0..<3).allSatisfy({source[$0].isFinite}) else { throw RangeSourceRampWeightError.invalid("receiver-operation-input") }
        let m=RangeSourceRampWeightMaterialContract.outputMatrixBits.map(Float.init(bitPattern:))
        var result=SIMD3<Float>.zero
        for row in 0..<3 {
            result[row]=add(add(multiply(source.x,m[row*3]),multiply(source.y,m[row*3+1])),multiply(source.z,m[row*3+2]))
        }
        guard (0..<3).allSatisfy({result[$0].isFinite}) else { throw RangeSourceRampWeightError.invalid("receiver-operation-output") }
        return result
    }
}
