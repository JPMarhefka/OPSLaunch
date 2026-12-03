// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceFloorProgram: String, Codable, CaseIterable, Sendable {
    case fringe = "Target_Fringe", green = "Target_Green"
}
public enum RangeSourceFloorError: Error, Equatable, Sendable { case invalid(String) }

/// Finite source operations using recorded F32 constants and separately named
/// diagnostic film weights. Inputs to Noise/mowing are explicit reference values;
/// this does not claim executed Cycles arithmetic, native sampling or BRDF parity.
public enum RangeSourceFloorOperations {
    public struct Sample: Equatable, Sendable {
        public let sourceRGB, displayP3: SIMD3<Float>
        public let roughness, height: Float
    }
    public static let filmWeightBits: [UInt32] = [1046068752,1060574547,1033099722]
    static func f(_ bits: UInt32) -> Float { Float(bitPattern:bits) }
    static func rgb(_ x:UInt32,_ y:UInt32,_ z:UInt32)->SIMD3<Float> { [f(x),f(y),f(z)] }
    static func finite(_ v:SIMD3<Float>)->Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }
    static func require(_ c:Bool,_ message:String)throws { if !c { throw RangeSourceFloorError.invalid(message) } }
    static func dot(_ a:SIMD3<Float>,_ b:SIMD3<Float>)->Float { (a.x*b.x+a.y*b.y)+a.z*b.z }
    static func unit(_ n:SIMD3<Float>)->SIMD3<Float>? {
        let s=dot(n,n); guard s.isFinite,s>0 else { return nil };let v=n/s.squareRoot();return finite(v) ? v:nil
    }
    static func multiply(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ factor:Float)->SIMD3<Float> { a+factor*(a*b-a) }
    static func range(_ value:Float,_ start:Float,_ end:Float,_ low:Float,_ high:Float)->Float {
        let t=(value-start)/(end-start),result=low+t*(high-low)
        return min(max(result,min(low,high)),max(low,high))
    }
    static func ramp(_ v:Float,_ a:SIMD3<Float>,_ b:SIMD3<Float>)->SIMD3<Float> {
        let t=min(max((v-f(1045220557))/(f(1061997773)-f(1045220557)),0),1)
        return a+t*(b-a)
    }
    static func colourToFloat(_ rgb:SIMD3<Float>)->Float { dot(rgb,Self.rgb(1046068752,1060574547,1033099722)) }
    public static func evaluate(program:RangeSourceFloorProgram,sourceBaseRGB:SIMD3<Float>,roughnessRGB:SIMD3<Float>,heightRGB:SIMD3<Float>,aoRGB:SIMD3<Float>,noiseFactor:Float,mowingFactor:Float)throws->Sample {
        try require([sourceBaseRGB,roughnessRGB,heightRGB,aoRGB].allSatisfy(finite) && noiseFactor.isFinite && mowingFactor.isFinite,"floor-input-nonfinite")
        let fringe=program == .fringe
        let palette=fringe ? rgb(1032939635,1042066440,1024148374):rgb(1037503037,1046898278,1032000111)
        let broad=ramp(noiseFactor,rgb(1063507722,1064011039,1063004406),rgb(1066024305,1065856532,1066108191))
        let scan=range(colourToFloat(sourceBaseRGB),f(1038174126),f(1050253722),f(1055622431),f(1068205343))
        let mowing=ramp(mowingFactor,rgb(1060991140,1061997773,1060655596),rgb(1067366482,1066863165,1067030938))
        let broadProduct=multiply(palette,broad,1)
        let scanProduct=multiply(broadProduct,SIMD3(repeating:scan),1)
        let mowingProduct=multiply(scanProduct,mowing,fringe ? 0:f(1042536202))
        let source=multiply(mowingProduct,aoRGB,f(1054280253))
        let rough=range(colourToFloat(roughnessRGB),0,1,fringe ? f(1059145646):f(1057635697),fringe ? f(1061997773):f(1060487823))
        let height=range(colourToFloat(heightRGB),f(1036831949),f(1055286886),0,1)
        try require(finite(source) && rough.isFinite && height.isFinite,"floor-operation-overflow")
        return Sample(sourceRGB:source,displayP3:try RangeMulchMaterialOperations.sourceLinearToDisplayP3(source),roughness:rough,height:height)
    }
    public static func evaluateFiltered(program:RangeSourceFloorProgram,displayP3:SIMD3<Float>,roughnessRGB:SIMD3<Float>,heightRGB:SIMD3<Float>,aoRGB:SIMD3<Float>,noiseFactor:Float,mowingFactor:Float)throws->Sample {
        try evaluate(program:program,sourceBaseRGB:RangeMulchMaterialOperations.displayP3ToSourceLinear(displayP3),roughnessRGB:roughnessRGB,heightRGB:heightRGB,aoRGB:aoRGB,noiseFactor:noiseFactor,mowingFactor:mowingFactor)
    }
    /// POINT mapping scales, then rotates, then translates. The anisotropic test
    /// discriminates this general order; current source XY scales are uniform.
    public static func pointMapping(_ p:SIMD3<Float>,scale:SIMD3<Float>,rotationZ:Float,location:SIMD3<Float>)throws->SIMD3<Float> {
        try require([p,scale,location].allSatisfy(finite) && rotationZ.isFinite,"floor-point-mapping")
        let scaled=p*scale,c=cosf(rotationZ),s=sinf(rotationZ)
        let result=SIMD3(c*scaled.x-s*scaled.y,s*scaled.x+c*scaled.y,scaled.z)+location
        try require(finite(result),"floor-point-mapping-overflow");return result
    }
    /// Identity source owner matrix is required by the finite binding. Native
    /// presentation is intentionally absent from this source WORLD operation.
    public static func sourceWorld(nativeLocalQ:SIMD3<Float>)throws->SIMD3<Float> {
        try require(finite(nativeLocalQ),"floor-coordinate-nonfinite")
        return [-nativeLocalQ.z,-nativeLocalQ.x,nativeLocalQ.y]
    }
    public static func imageUV(program:RangeSourceFloorProgram,nativeLocalQ:SIMD3<Float>)throws->SIMD2<Float> {
        let fringe=program == .fringe,scale=fringe ? f(1055622431):f(1056964608)
        let p=try pointMapping(sourceWorld(nativeLocalQ:nativeLocalQ),scale:[scale,scale,1],rotationZ:fringe ? f(1053071369):f(3204068829),location:[0,0,0])
        let scan:Float=fringe ? 4:8
        let uv=SIMD2(p.x*scan,p.y*scan);try require(uv.x.isFinite && uv.y.isFinite,"floor-image-uv-overflow");return uv
    }
    /// Saved POINT smooth setup: normalize only after interpolation; use the
    /// geometric normal for an exactly zero interpolant, then face orientation.
    /// No Bunker tangent normal-map branch and no presentation transform here.
    public static func sourceNormal(rawPointInterpolant:SIMD3<Float>,unorientedGeometricNormal:SIMD3<Float>,backFacing:Bool)throws->SIMD3<Float> {
        try require(finite(rawPointInterpolant) && finite(unorientedGeometricNormal),"floor-normal-nonfinite")
        guard let ng=unit(unorientedGeometricNormal) else { throw RangeSourceFloorError.invalid("floor-zero-geometric-normal") }
        let n:SIMD3<Float>
        if rawPointInterpolant == .zero { n=ng }
        else { guard let smooth=unit(rawPointInterpolant) else { throw RangeSourceFloorError.invalid("floor-normal-overflow") };n=smooth }
        return n*(backFacing ? -1:1)
    }
}
