import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceRampWeightOperationsTests: XCTestCase {
    func testFiniteObservationDomainIsInclusiveAndRejectsFallbackOutside() throws {
        let lower=77.409272037142415,upper=2905.1161137434106
        let lod=RangeBakedLODVariant(id:"candidate",resourceID:"carrier",minProjectedPixels:lower,maxProjectedPixels:upper,triangleCount:28_728,textureTier:"sourceScalar2k",profileIDs:["performance","balanced"])
        for p in ["performance","balanced"] {
            for x in [lower,(lower+upper)/2,upper] { XCTAssertNoThrow(try RangeSourceRampWeightDomain.require(projectedPixels:x,lod:lod,profileID:p)) }
            for x in [lower.nextDown,upper.nextUp,Double.nan,Double.infinity] { XCTAssertThrowsError(try RangeSourceRampWeightDomain.require(projectedPixels:x,lod:lod,profileID:p)) }
        }
        XCTAssertThrowsError(try RangeSourceRampWeightDomain.require(projectedPixels:lower,lod:lod,profileID:"quality"))
    }
    func testUniformABIUsesAllExactBindingWordsAndSlotIdentity() throws {
        let url=try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("RampWeightFixtures/MATERIAL_RECORDS.json")
        let materials=try JSONDecoder().decode([RangeBakedMaterial].self,from:Data(contentsOf:url))
        XCTAssertEqual(MemoryLayout<RangeSourceRampWeightUniforms>.size,96)
        XCTAssertEqual(MemoryLayout<RangeSourceRampWeightUniforms>.stride,96)
        XCTAssertEqual(MemoryLayout<RangeSourceRampWeightUniforms>.alignment,16)
        for m in materials {
            let b=try XCTUnwrap(m.sourceRampWeight),u=try RangeSourceRampWeightUniforms(binding:b)
            func bits(_ v:SIMD4<Float>)->[UInt32] { (0..<4).map{v[$0].bitPattern} }
            XCTAssertEqual(bits(u.endpoint0),b.endpoint0Bits+[Float(b.sourceSlot).bitPattern])
            XCTAssertEqual(bits(u.endpoint1),b.endpoint1Bits+[0])
            XCTAssertEqual(Array(bits(u.row0).prefix(3))+Array(bits(u.row1).prefix(3))+Array(bits(u.row2).prefix(3)),b.outputMatrixBits)
            XCTAssertEqual(bits(u.surface),[b.roughnessBits,b.metallicBits,b.opacityBits,Float(18437).bitPattern])
        }
    }
    func testLiteralRampDoesNotReevaluateNoiseOrThresholdAndKeepsOpacitySeparate() throws {
        let result=try RangeSourceRampWeightOperations.ramp(weight:0.25,endpoint0:.init(0.125,0.25,0.5),endpoint1:.init(0.875,0.75,0.25))
        XCTAssertEqual(result,SIMD3<Float>(0.3125,0.375,0.4375))
        XCTAssertEqual(try RangeSourceRampWeightOperations.ramp(weight:0,endpoint0:.zero,endpoint1:.one),.zero)
        XCTAssertEqual(try RangeSourceRampWeightOperations.ramp(weight:1,endpoint0:.zero,endpoint1:.one),.one)
        let under=try RangeSourceRampWeightOperations.ramp(weight:-0.00001,endpoint0:.zero,endpoint1:.one)
        XCTAssertLessThan(under.x,0,"Declared finite input margin is not clamped")
        for invalid:Float in [.nan,.infinity,-0.01,1.01] {
            XCTAssertThrowsError(try RangeSourceRampWeightOperations.ramp(weight:invalid,endpoint0:.zero,endpoint1:.one))
        }
    }
    func testSeparateFloat32RoundingsDiscriminateFusedRamp() throws {
        // Independently derived from genuine slot0 endpoints and one exact HALF weight.
        let a=Float(bitPattern:1040252488),b=Float(bitPattern:1043937435),w=Float(bitPattern:1040228352)
        let result=try RangeSourceRampWeightOperations.ramp(weight:w,endpoint0:.init(repeating:a),endpoint1:.init(repeating:b))
        XCTAssertEqual(result.x.bitPattern,1040715356)
        XCTAssertEqual(a.addingProduct(b-a,w).bitPattern,1040715355)
        XCTAssertNotEqual(result.x.bitPattern,a.addingProduct(b-a,w).bitPattern)
    }
    func testReceiverMatrixUsesDeclaredRowsAndNoTransferOrGain() throws {
        let input=SIMD3<Float>(0.125,0.5,0.875)
        let output=try RangeSourceRampWeightOperations.receiverRGB(input)
        let words=RangeSourceRampWeightMaterialContract.outputMatrixBits
        for row in 0..<3 {
            let expected=Double(input.x)*Double(Float(bitPattern:words[row*3])) + Double(input.y)*Double(Float(bitPattern:words[row*3+1])) + Double(input.z)*Double(Float(bitPattern:words[row*3+2]))
            XCTAssertEqual(Double(output[row]),expected,accuracy:1e-7)
        }
        XCTAssertGreaterThan(abs(output.x-input.x),0.01,"Identity/sRGB decode is not the selected output policy")
        XCTAssertThrowsError(try RangeSourceRampWeightOperations.receiverRGB(.init(.nan,0,0)))
    }
}
