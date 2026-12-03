import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeMulchMaterialOperationsTests: XCTestCase {
    private typealias M = RangeMulchMaterialOperations
    private func close(_ a: SIMD3<Float>, _ b: SIMD3<Double>, _ tolerance: Double = 2e-7,
                       file: StaticString = #filePath, line: UInt = #line) {
        for i in 0..<3 { XCTAssertEqual(Double(a[i]), b[i], accuracy: tolerance, file: file, line: line) }
    }

    func testObjectMappingUsesSourceXYAndInverseQWithoutClampingOrVFlip() throws {
        XCTAssertEqual(try M.objectXY(sourceLocal: [2, -4, 99]), [1.25, -2.5])
        XCTAssertEqual(try M.objectXY(nativeQPosition: [4, 99, -2]), [1.25, -2.5])
        XCTAssertEqual(try M.objectXY(nativeQPosition: [0, 7, 0]), [0, 0])
        XCTAssertEqual(try M.objectXY(nativeQPosition: [1, 0, 0]), [0, -0.625])
        XCTAssertEqual(try M.objectXY(nativeQPosition: [0, 0, 1]), [-0.625, 0])
    }

    // Pinned NUMERICAL_WITNESSES_R1 (SHA16f210...0a27) is Float64 algebra,
    // NOT an executed Cycles shader oracle. Literal expected values are independent.
    func testMultiplyKeepsFactorSemanticsNegativeAndHDRResults() throws {
        let ones = try M.multiplySourceLinearRec709([1, 1, 1])
        close(ones,
              [0.3994000252842902, 0.29410002496242527, 0.24184002848327157])
        // Independent RNTE-per-operation reference for recorded interp ordering.
        // Precomputing (1-f)+f*tint changes all three bits here; no GPU bit claim.
        XCTAssertEqual([ones.x.bitPattern, ones.y.bitPattern, ones.z.bitPattern],
                       [1053589034, 1050055752, 1048028392])
        close(try M.multiplySourceLinearRec709([-2, 8, 4]),
              [-0.7988000505685804, 2.352800199699402, 0.9673601139330863], 6e-7)
        let correct = try M.multiplySourceLinearRec709([0.8, 0.2, 0.05])
        let tintOnly = SIMD3<Float>(0.8, 0.2, 0.05) * SIMD3<Float>(0.23, 0.095, 0.028)
        XCTAssertGreaterThan(abs(correct.x - tintOnly.x), 0.1)
    }

    func testP3ReferenceUsesConjugatedSourceOperationWithBoundedRounding() throws {
        // Decimal70 inverse of exact pinned B, then real B*D*B^-1; bounds
        // declared before running: |input|<=16, absolute Float32 error <=4e-5.
        let cases: [(SIMD3<Float>, SIMD3<Double>)] = [
            ([1,0,0], [0.4001862695138934,0.004281591234428539,0.0031378495211225733]),
            ([0,1,0], [-0.019481002557968908,0.2933137806623312,0.003337177123151148]),
            ([0,0,1], [-3.2484109899481164e-9,1.7957289402392895e-9,0.24184002855376244]),
            ([16,-16,16], [6.7146763011752215,-4.624515002114779,3.8662512152277415]),
            ([-16,16,-16], [-6.7146763011752215,4.624515002114779,-3.8662512152277415]),
            ([0.8,0.2,0.05], [0.3162528196496346,0.06208803013497925,0.015269716696752917]),
            ([-0.25,4,2], [-0.17797058410717095,1.1721847284321756,0.4962443032198488]),
            ([0,0,0], [0,0,0])
        ]
        var maxError = 0.0
        for (input, expected) in cases {
            let actual = try M.multiplyLinearDisplayP3(input)
            close(actual, expected, 4e-5)
            for i in 0..<3 { maxError = max(maxError, abs(Double(actual[i]) - expected[i])) }
        }
        print("MULCH_P3_REFERENCE rows=8 maxAbsError=\(maxError) bound=0.00004 inputMaxAbs=16")
        let p3 = try M.sourceLinearToDisplayP3([0.8, 0.2, 0.05])
        close(try M.multiplyLinearDisplayP3(p3),
              [0.2732358531282855,0.06747372775695305,0.020726663158516463], 4e-5)
        let wrong = try M.multiplySourceLinearRec709(p3)
        XCTAssertGreaterThan(abs(wrong.x - (try M.multiplyLinearDisplayP3(p3)).x), 0.003)
        close(try M.displayP3ToSourceLinear(p3), [0.8,0.2,0.05], 1e-6)
    }

    func testNormalKeepsBlueAppliesStrengthBeforeBasisAndPreservesNegativeZ() throws {
        close(try M.normalBeforeBasis([0.8,0.2,0.1]),
              [0.20400000214576725,-0.20400000214576722,0.3879999935626984])
        close(try M.normalBeforeBasis([0.8,0.2,0.1], strength: 0), [0,0,1])
        close(try M.normalBeforeBasis([0.8,0.2,0.1], strength: 1), [0.6,-0.6,-0.8])
        close(try M.normalBeforeBasis([0.8,0.2,0.1], strength: 2), [1.2,-1.2,-0.8])
        close(try M.unitTangentReference([0.5,0.5,0], strength: 1), [0,0,-1])
        let lowBlue = try M.unitTangentReference([0.8,0.2,0.1])
        let highBlue = try M.unitTangentReference([0.8,0.2,0.9])
        XCTAssertGreaterThan(abs(lowBlue.z - highBlue.z), 0.1)
        close(try M.unitTangentReference([0.8,0.2,0.1]),
              [0.42192009797955304,-0.421920097979553,0.8024754587162455], 2e-6)
    }

    func testPerTexelNormalizationBeforeFilteringIsNotEquivalentButRawStrengthIsAffine() throws {
        let a = SIMD3<Float>(0.8,0.2,0.1), b = SIMD3<Float>(0.3,0.9,0.7)
        let rawAfter = try M.normalBeforeBasis((a + b) * 0.5)
        let rawBefore = try (M.normalBeforeBasis(a) + M.normalBeforeBasis(b)) * 0.5
        close(rawAfter, SIMD3<Double>(Double(rawBefore.x), Double(rawBefore.y), Double(rawBefore.z)))
        let after = try M.unitTangentReference((a + b) * 0.5)
        let wrong = try (M.unitTangentReference(a) + M.unitTangentReference(b)) * 0.5
        let length = (wrong.x*wrong.x + wrong.y*wrong.y + wrong.z*wrong.z).squareRoot()
        XCTAssertGreaterThan(abs(after.x - wrong.x/length), 0.03)
    }

    func testConditionalByteTransferOrderIsDistinctFromLinearInput() throws {
        let decodedAfterFilter = try M.decodeConditionalByteSRGB([0.5,0.5,0.5])
        close(decodedAfterFilter, SIMD3<Double>(repeating: 0.21404114048223255), 2e-7)
        let linearBeforeFilter = try (M.decodeConditionalByteSRGB([0,0,0]) + M.decodeConditionalByteSRGB([1,1,1])) * 0.5
        close(try M.multiplySourceLinearRec709(decodedAfterFilter),
              [0.08548803692048199,0.06294950475881056,0.05176371551081505])
        close(try M.multiplySourceLinearRec709(linearBeforeFilter),
              [0.1997000126421451,0.14705001248121263,0.12092001424163579])
        XCTAssertGreaterThan(linearBeforeFilter.x - decodedAfterFilter.x, 0.28)
        close(try M.decodeConditionalByteSRGB([-0.25,0.01292,0]), [0,0.001,0])
    }

    func testExplicitColorToFloatWeightsPrecedeRoughnessClamp() throws {
        let weights = M.priorCalibratedRGBToY // prior same-build calibration, not Mulch film observation
        XCTAssertEqual(try M.colorToFloat([0,1,0], rgbToY: weights), 0.7151691317558289)
        XCTAssertEqual(try M.roughness([0,1,0], rgbToY: [1,0,0]), 0)
        XCTAssertEqual(try M.roughness([8,8,8], rgbToY: weights), 1)
        XCTAssertEqual(try M.roughness([-1,-1,-1], rgbToY: weights), 0)
        // Clamp after dot: per-channel preclamp would produce a different answer.
        XCTAssertEqual(try M.roughness([-1,1,0], rgbToY: [0.25,0.75,0]), 0.5)
    }

    func testUndefinedNormalAndNonfiniteInputsRejectWithoutFallbackAuthority() throws {
        XCTAssertThrowsError(try M.unitTangentReference([0.5,0.5,0.5], strength: 1)) {
            XCTAssertEqual($0 as? RangeMulchOperationError, .zeroNormal)
        }
        XCTAssertThrowsError(try M.normalBeforeBasis([0.5,0.5,1], strength: -1)) {
            XCTAssertEqual($0 as? RangeMulchOperationError, .negativeStrength)
        }
        for bad: Float in [.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try M.objectXY(sourceLocal: [0,0,bad]))
            XCTAssertThrowsError(try M.objectXY(nativeQPosition: [0,bad,0]))
            XCTAssertThrowsError(try M.multiplySourceLinearRec709([bad,0,0]))
            XCTAssertThrowsError(try M.multiplyLinearDisplayP3([0,bad,0]))
            XCTAssertThrowsError(try M.normalBeforeBasis([0,0,bad]))
            XCTAssertThrowsError(try M.unitTangentReference([0,0,1], strength: bad))
            XCTAssertThrowsError(try M.roughness([0,0,1], rgbToY: [0,bad,0]))
            XCTAssertThrowsError(try M.decodeConditionalByteSRGB([0,0,bad]))
        }
        XCTAssertThrowsError(try M.normalBeforeBasis([Float.greatestFiniteMagnitude,0,0]))
        XCTAssertThrowsError(try M.colorToFloat([Float.greatestFiniteMagnitude,1,1], rgbToY: [2,1,1]))
    }
}
