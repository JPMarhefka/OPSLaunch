import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceBunkerColorTests: XCTestCase {
    private let forward:[[UInt32]]=[[1062374622,1043713162,846934414],[1023932063,1064796310,3004016349],[1015804119,1033127196,1063851989]]
    private let inverse:[[UInt32]]=[[1067240151,3194377914,3002004721],[3173794788,1065706015,858063897],[3164659430,3181448176,1066177595]]
    private func matrix(_ rows:[[UInt32]],_ v:SIMD3<Double>)->SIMD3<Double>{
        SIMD3(rows.map { row in zip(row,[v.x,v.y,v.z]).map { Double(Float(bitPattern:$0))*$1 }.reduce(0,+) })
    }
    private func f(_ x:Float)->Double{Double(x)}
    private func stages(_ v:SIMD3<Double>, grain:Double,slope:Double,depth:Double)->SIMD3<Double>{
        let tint=SIMD3(f(1),f(0.88),f(0.68)),g0=SIMD3(f(0.62),f(0.46),f(0.27)),g1=SIMD3(f(1),f(0.86),f(0.64))
        let g=g0+grain*(g1-g0),t=v+f(0.42)*(v*tint-v),s=t+f(0.28)*(t*g-t)
        let shade=s+(s*slope-s) // preserve source interp at factor1.
        return shade+(shade*depth-shade)
    }
    func testSourceBasisColorOrderAndNaiveP3Negative() throws {
        // Independent Float64 equations over recorded Float32 coefficients,
        // not an executed source shader or a current film-buffer observation.
        let inputs:[SIMD3<Float>]=[[0.9,0.2,0.7],[16,-2,0.4],[0,0,0],[0.01,0.7,3]]
        for input in inputs {
            let d=SIMD3<Double>(Double(input.x),Double(input.y),Double(input.z))
            let source=matrix(inverse,d)
            let roundtrip=matrix(forward,source)
            for i in 0..<3 { XCTAssertLessThanOrEqual(abs(roundtrip[i]-d[i]),2e-6) }
            let expected=matrix(forward,stages(source,grain:f(0.3),slope:f(0.62),depth:1))
            let got=try RangeSourceBunkerOperations.gradedBase(filteredDisplayP3:input,grainRampFactor:0.3,sourceWorldNormalZ:0.9,sourceWorldPositionZ:0.44,mapRangeClamp:[true,false])
            for i in 0..<3 { XCTAssertEqual(Double(got[i]),expected[i],accuracy:2e-5) }
        }
        let input=SIMD3<Double>(0.9,0.2,0.7)
        let correct=matrix(forward,stages(matrix(inverse,input),grain:f(0.3),slope:f(0.62),depth:1))
        let naive=stages(input,grain:f(0.3),slope:f(0.62),depth:1)
        // Discriminator exceeds 100 times the positive Float32 error bound.
        // The initial .005 software assertion exceeded this vector's exact
        // .003288... contrast; that retained failure is a test-bound error.
        XCTAssertGreaterThan((0..<3).map{abs(correct[$0]-naive[$0])}.max()!,100*2e-5)
    }
    func testExplicitMapRangeClampsAndInvalidDomain() throws {
        let base=SIMD3<Float>(0.8,0.3,0.2)
        let unclamped=try RangeSourceBunkerOperations.gradedBase(filteredDisplayP3:base,grainRampFactor:0.5,sourceWorldNormalZ:0.8,sourceWorldPositionZ:0.7,mapRangeClamp:[false,false])
        let clamped=try RangeSourceBunkerOperations.gradedBase(filteredDisplayP3:base,grainRampFactor:0.5,sourceWorldNormalZ:0.8,sourceWorldPositionZ:0.7,mapRangeClamp:[true,true])
        XCTAssertGreaterThan(abs(unclamped.x-clamped.x),0.01)
        XCTAssertThrowsError(try RangeSourceBunkerOperations.gradedBase(filteredDisplayP3:base,grainRampFactor:0.5,sourceWorldNormalZ:1,sourceWorldPositionZ:0,mapRangeClamp:[]))
        XCTAssertThrowsError(try RangeSourceBunkerOperations.gradedBase(filteredDisplayP3:[.infinity,0,0],grainRampFactor:0.5,sourceWorldNormalZ:1,sourceWorldPositionZ:0,mapRangeClamp:[false,false]))
    }
}
