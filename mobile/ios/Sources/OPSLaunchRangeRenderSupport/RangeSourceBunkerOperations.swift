// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Scalar reference for the separately authenticated saved CORNER / smooth /
/// DISPLACED / OpenGL / transform-not-applied branch. It does not qualify source
/// evaluated flags, raster derivatives, native TBN, source filtering or BRDF.
public enum RangeSourceBunkerOperations {
    /// Reference for the declared native sampling approximation; MapRange flags
    /// are explicit inputs and have no inferred source defaults.
    public static func gradedBase(filteredDisplayP3: SIMD3<Float>, grainRampFactor: Float,
        sourceWorldNormalZ: Float, sourceWorldPositionZ: Float, mapRangeClamp: [Bool]) throws -> SIMD3<Float> {
        guard finite(filteredDisplayP3),grainRampFactor.isFinite,sourceWorldNormalZ.isFinite,
              sourceWorldPositionZ.isFinite,mapRangeClamp.count==2 else { throw RangeSourceBunkerError.invalid("source-color-input") }
        let words=RangeSourceBunkerContract.operationBits
        func values(_ key:String)->[Float] { words[key]!.map(Float.init(bitPattern:)) }
        func mixMultiply(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ f:Float)->SIMD3<Float> { a+f*(a*b-a) }
        func range(_ x:Float,_ v:[Float],_ clamp:Bool)->Float {
            let factor=(x-v[0])/(v[1]-v[0]);let y=v[2]+factor*(v[3]-v[2])
            return clamp ? min(max(y,min(v[2],v[3])),max(v[2],v[3])):y
        }
        let rgb=try RangeMulchMaterialOperations.displayP3ToSourceLinear(filteredDisplayP3)
        let t=values("tintRGB"),a=values("grainRamp0"),b=values("grainRamp1")
        let tint=mixMultiply(rgb,SIMD3(t[0],t[1],t[2]),values("tintFactor")[0])
        let factor=min(max((grainRampFactor-a[0])/(b[0]-a[0]),0),1)
        let ramp0=SIMD3(a[1],a[2],a[3]),ramp1=SIMD3(b[1],b[2],b[3])
        let grain=ramp0+factor*(ramp1-ramp0)
        // Reachable AO mix is identity only under the validated finite factor0,
        // unlinked/use_clamp=false policy. It is not sampled by this helper.
        let surface=mixMultiply(tint,grain,values("surfaceFactor")[0])
        let slope=mixMultiply(surface,SIMD3(repeating:range(sourceWorldNormalZ,values("slopeRange"),mapRangeClamp[0])),values("slopeFactor")[0])
        let depth=mixMultiply(slope,SIMD3(repeating:range(sourceWorldPositionZ,values("depthRange"),mapRangeClamp[1])),values("depthFactor")[0])
        guard finite(depth) else { throw RangeSourceBunkerError.invalid("source-color-overflow") }
        return try RangeMulchMaterialOperations.sourceLinearToDisplayP3(depth)
    }
    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        (a.x*b.x+a.y*b.y)+a.z*b.z
    }
    private static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
    }
    private static func finite(_ a: SIMD3<Float>) -> Bool { a.x.isFinite && a.y.isFinite && a.z.isFinite }
    private static func unit(_ a: SIMD3<Float>) -> SIMD3<Float>? {
        let lengthSquared = dot(a,a)
        guard lengthSquared.isFinite && lengthSquared > 0 else { return nil }
        let result = a / lengthSquared.squareRoot()
        return finite(result) ? result : nil
    }
    public static func mappedNormal(rgb: SIMD3<Float>, rawNormal: SIMD3<Float>, tangent: SIMD3<Float>,
        sign: Float, strength: Float, geometricNormalSource: SIMD3<Float>,
        normalTransformRows: [SIMD3<Float>], backFacing: Bool) throws -> SIMD3<Float> {
        guard finite(rawNormal), finite(tangent), sign.isFinite, strength.isFinite,
              normalTransformRows.count == 3, normalTransformRows.allSatisfy(finite),
              let ng = unit(geometricNormalSource) else { throw RangeSourceBunkerError.invalid("source-fallback-input") }
        let r = normalTransformRows, determinant = dot(r[0],cross(r[1],r[2]))
        guard determinant.isFinite && determinant != 0 else { throw RangeSourceBunkerError.invalid("source-normal-transform") }
        let face: Float = backFacing ? -1 : 1
        // Matching triangle.h:231-239 normalizes AFTER interpolation. Its
        // zero fallback is sd.Ng, already face-oriented by shader_data.h.
        // Admitted source owners are identity; the separate transform below
        // converts source coordinates to the native presentation frame.
        let smooth = unit(rawNormal)
        let normal = smooth ?? ng * face
        func world(_ n: SIMD3<Float>) -> SIMD3<Float>? {
            let q = SIMD3<Float>(-n.y,n.z,-n.x)
            return unit(SIMD3(dot(r[0],q),dot(r[1],q),dot(r[2],q)))
        }
        // Unperturbed sd.N comes from the ordinary smooth-normal setup; it
        // must not be derived from the normal-map function's oriented fallback.
        guard let unflipped = world(smooth ?? ng) else { throw RangeSourceBunkerError.invalid("source-unperturbed-normal") }
        let sdN = unflipped * face
        var decoded = (rgb - SIMD3<Float>(repeating:0.5))*2
        decoded.x *= strength; decoded.y *= strength
        decoded.z = 1 + min(max(strength,0),1)*(decoded.z-1)
        let bitangent = cross(normal,tangent)*sign
        let combined = (tangent*decoded.x+bitangent*decoded.y)+normal*decoded.z
        // The source's final zero/nonfinite result returns sd.N. A zero tangent
        // alone does not trigger fallback or discard a surviving normal axis.
        guard let local = unit(combined), let result = world(local) else { return sdN }
        return result * face
    }
}
