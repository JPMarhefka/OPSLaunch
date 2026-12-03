import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFloorOperationsTests: XCTestCase {
    private func near(_ a: SIMD3<Float>, _ b: SIMD3<Double>, tolerance: Double = 2e-7,
                      file: StaticString = #filePath, line: UInt = #line) {
        for i in 0..<3 { XCTAssertEqual(Double(a[i]),b[i],accuracy:tolerance,file:file,line:line) }
    }
    private func evaluate(_ p: RangeSourceFloorProgram, ao: SIMD3<Float> = [0.8,0.5,0.3], rough: SIMD3<Float> = [0.5,0.2,0.8], height: SIMD3<Float> = [0.2,0.3,0.4]) throws -> RangeSourceFloorOperations.Sample {
        try RangeSourceFloorOperations.evaluate(program:p,sourceBaseRGB:[0.2,0.4,0.7],roughnessRGB:rough,heightRGB:height,aoRGB:ao,noiseFactor:0.35,mowingFactor:0.75)
    }
    func testBothIndependentControlledRows() throws {
        // Producer Decimal70 witnesses use exact recorded F32 constants; not executed source shader output.
        let f=try evaluate(.fringe),g=try evaluate(.green)
        near(f.sourceRGB,[0.08170147980007934,0.15467734075753997,0.029511721071844115])
        near(g.sourceRGB,[0.12466033996906185,0.2328652161595897,0.05697359262599973])
        near(f.displayP3,[0.09465748071670532,0.15225495398044586,0.03946492820978165])
        near(g.displayP3,[0.14387083053588867,0.22927343845367432,0.07086396217346191])
        XCTAssertEqual(f.roughness,0.6822082996368408,accuracy:2e-7)
        XCTAssertEqual(g.roughness,0.5922082662582397,accuracy:2e-7)
        XCTAssertEqual(f.height,0.5313019156455994,accuracy:2e-7)
    }
    func testFullRGBAndMowingAreNotRedOnlyOrSharedFamilyPolicy() throws {
        let a=try evaluate(.green),redAO=try evaluate(.green,ao:[0.8,0.8,0.8])
        XCTAssertGreaterThan(abs(a.sourceRGB.y-redAO.sourceRGB.y),0.02)
        XCTAssertGreaterThan(abs(a.sourceRGB.z-redAO.sourceRGB.z),0.01)
        XCTAssertGreaterThan(abs(a.roughness-(try evaluate(.green,rough:[0.5,0.5,0.5])).roughness),0.02)
        XCTAssertGreaterThan(abs(a.height-(try evaluate(.green,height:[0.2,0.2,0.2])).height),0.1)
        func row(_ p:RangeSourceFloorProgram,_ mowing:Float)throws->SIMD3<Float> {
            try RangeSourceFloorOperations.evaluate(program:p,sourceBaseRGB:[0.2,0.4,0.7],roughnessRGB:[0.5,0.2,0.8],heightRGB:[0.2,0.3,0.4],aoRGB:[0.8,0.5,0.3],noiseFactor:0.35,mowingFactor:mowing).sourceRGB
        }
        XCTAssertEqual(try row(.fringe,0),try row(.fringe,1))
        XCTAssertGreaterThan(abs((try row(.green,0)).y-(try row(.green,1)).y),0.01)
    }
    func testSourceBaseOperationsAreBetweenInverseBAndB() throws {
        let p3=try RangeMulchMaterialOperations.sourceLinearToDisplayP3([0.2,0.4,0.7])
        let actual=try RangeSourceFloorOperations.evaluateFiltered(program:.green,displayP3:p3,roughnessRGB:[0.5,0.2,0.8],heightRGB:[0.2,0.3,0.4],aoRGB:[0.8,0.5,0.3],noiseFactor:0.35,mowingFactor:0.75)
        near(actual.displayP3,SIMD3<Double>((try evaluate(.green)).displayP3),tolerance:2e-5)
        let naive=try RangeSourceFloorOperations.evaluate(program:.green,sourceBaseRGB:p3,roughnessRGB:[0.5,0.2,0.8],heightRGB:[0.2,0.3,0.4],aoRGB:[0.8,0.5,0.3],noiseFactor:0.35,mowingFactor:0.75)
        XCTAssertGreaterThan(abs(naive.sourceRGB.x-actual.displayP3.x),0.005)
        // This separate saturated-red input lies strictly inside ScanRange in
        // both bases; skipping inverse B changes the scalar before any clamp.
        let source=SIMD3<Float>(0.8,0,0.05),encoded=try RangeMulchMaterialOperations.sourceLinearToDisplayP3(source)
        func row(_ value:SIMD3<Float>)throws->RangeSourceFloorOperations.Sample {
            try RangeSourceFloorOperations.evaluate(program:.green,sourceBaseRGB:value,roughnessRGB:[0.5,0.2,0.8],heightRGB:[0.2,0.3,0.4],aoRGB:[0.8,0.5,0.3],noiseFactor:0.35,mowingFactor:0.75)
        }
        let inverse=try RangeMulchMaterialOperations.displayP3ToSourceLinear(encoded)
        near(inverse,SIMD3<Double>(source),tolerance:2e-5)
        near(try row(inverse).displayP3,SIMD3<Double>(try row(source).displayP3),tolerance:2e-5)
        XCTAssertGreaterThan(abs((try row(encoded)).displayP3.y-(try row(inverse)).displayP3.y),0.005)
    }
    func testPointMappingOrderAndSourceWorldSeparateFromPresentation() throws {
        let p=SIMD3<Float>(2,-3,4),q=SIMD3<Float>(3,4,-2)
        for family in RangeSourceFloorProgram.allCases {
            let uv=try RangeSourceFloorOperations.imageUV(program:family,nativeLocalQ:q)
            let rot=family == .fringe ? Double(Float(bitPattern:1053071369)):Double(Float(bitPattern:3204068829))
            let scale=family == .fringe ? Double(Float(bitPattern:1055622431)):0.5
            let scan=family == .fringe ? 4.0:8.0
            XCTAssertEqual(Double(uv.x),(cos(rot)*2-sin(rot)*(-3))*scale*scan,accuracy:2e-6)
            XCTAssertEqual(Double(uv.y),(sin(rot)*2+cos(rot)*(-3))*scale*scan,accuracy:2e-6)
        }
        let mapped=try RangeSourceFloorOperations.pointMapping(p,scale:[2,3,1],rotationZ:0.4,location:[5,6,7])
        near(mapped,[5+cos(Double(Float(0.4)))*4+sin(Double(Float(0.4)))*9,6+sin(Double(Float(0.4)))*4-cos(Double(Float(0.4)))*9,11],tolerance:1e-6)
        let wrong=try RangeSourceFloorOperations.pointMapping(p,scale:[1,1,1],rotationZ:0.4,location:[0,0,0])*SIMD3<Float>(2,3,1)+SIMD3<Float>(5,6,7)
        XCTAssertGreaterThan(abs(mapped.x-wrong.x),1)
        // No presentation input exists in source WORLD reconstruction.
        XCTAssertEqual(try RangeSourceFloorOperations.sourceWorld(nativeLocalQ:q),p)
    }
    func testClampedRangesEndpointsAndNonfiniteFailClosed() throws {
        for p in RangeSourceFloorProgram.allCases {
            let lo=try RangeSourceFloorOperations.evaluate(program:p,sourceBaseRGB:[-3,-3,-3],roughnessRGB:[-3,-3,-3],heightRGB:[-3,-3,-3],aoRGB:[1,1,1],noiseFactor:-2,mowingFactor:3)
            let hi=try RangeSourceFloorOperations.evaluate(program:p,sourceBaseRGB:[3,3,3],roughnessRGB:[3,3,3],heightRGB:[3,3,3],aoRGB:[1,1,1],noiseFactor:3,mowingFactor:-2)
            XCTAssertEqual(lo.height,0);XCTAssertEqual(hi.height,1)
            XCTAssertEqual(lo.roughness,p == .fringe ? Float(bitPattern:1059145646):Float(bitPattern:1057635697))
            XCTAssertEqual(hi.roughness,p == .fringe ? Float(bitPattern:1061997773):Float(bitPattern:1060487823))
        }
        XCTAssertThrowsError(try evaluate(.fringe,ao:[.nan,1,1]))
        XCTAssertThrowsError(try RangeSourceFloorOperations.imageUV(program:.green,nativeLocalQ:[.infinity,1,2]))
    }
    func testLiteralPointNormalInterpolationThenFallbackAndFaceOrientation() throws {
        let n=try RangeSourceFloorOperations.sourceNormal(rawPointInterpolant:[2,0,2],unorientedGeometricNormal:[0,1,0],backFacing:false)
        near(n,[sqrt(0.5),0,sqrt(0.5)])
        XCTAssertEqual(try RangeSourceFloorOperations.sourceNormal(rawPointInterpolant:[0,0,0],unorientedGeometricNormal:[0,2,0],backFacing:true),[0,-1,0])
        XCTAssertEqual(try RangeSourceFloorOperations.sourceNormal(rawPointInterpolant:[0,0,2],unorientedGeometricNormal:[0,1,0],backFacing:true),[0,0,-1])
        XCTAssertThrowsError(try RangeSourceFloorOperations.sourceNormal(rawPointInterpolant:[.nan,0,0],unorientedGeometricNormal:[0,1,0],backFacing:false))
        XCTAssertThrowsError(try RangeSourceFloorOperations.sourceNormal(rawPointInterpolant:[0,0,0],unorientedGeometricNormal:[0,0,0],backFacing:false))
    }
}
