import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceGeneratedConstantBumpOperatorTests: XCTestCase {
    private func close(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, _ tolerance: Float = 1e-5,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(actual.x - expected.x), tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.y - expected.y), tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.z - expected.z), tolerance, file: file, line: line)
    }

    func testPlanarGradientUsesSourcePositionDerivativesAndIndependentExpectedNormal() throws {
        let actual = try RangeSourceGeneratedConstantBumpOperator.apply(
            strength: 0.5, distance: 1, filterWidth: 0.1, height: 0,
            heightXY: SIMD2<Float>(0.2, -0.1), normal: SIMD3<Float>(0, 0, 1),
            dPdx: SIMD3<Float>(1, 0, 0), dPdy: SIMD3<Float>(0, 1, 0),
            frontFacing: true, invertSign: 1)

        // Rx=(1,0,0), Ry=(0,1,0), det=1.  Thus full=(-.2,.1,.1),
        // and the final result is normalize(mix((0,0,1),full,.5)).
        let full = SIMD3<Float>(-0.2, 0.1, 0.1)
        let fullLength = sqrt((full.x * full.x + full.y * full.y) + full.z * full.z)
        let unitFull = full / fullLength
        let mixed = SIMD3<Float>(0.5 * unitFull.x, 0.5 * unitFull.y,
                                 0.5 + 0.5 * unitFull.z)
        let mixedLength = sqrt((mixed.x * mixed.x + mixed.y * mixed.y) + mixed.z * mixed.z)
        close(actual, mixed / mixedLength)
    }

    func testFrontBackAndInvertSignReverseTheGradientWithoutChangingNormalBase() throws {
        let common: (Bool, Float) -> SIMD3<Float> = { frontFacing, invertSign in
            try! RangeSourceGeneratedConstantBumpOperator.apply(
                strength: 1, distance: 0.5, filterWidth: 0.25, height: 0,
                heightXY: SIMD2<Float>(0.25, 0), normal: SIMD3<Float>(0, 0, 1),
                dPdx: SIMD3<Float>(1, 0, 0), dPdy: SIMD3<Float>(0, 1, 0),
                frontFacing: frontFacing, invertSign: invertSign)
        }
        let front = common(true, 1)
        let back = common(false, 1)
        let inverted = common(true, -1)
        // filterWidth*det*N=(0,0,.25) and the x gradient contributes
        // +/-distance*.25=(+/- .125,0,0), so the full vectors are
        // normalize((-.125,0,.25)) and normalize((+.125,0,.25)).
        close(front, SIMD3<Float>(-0.4472136, 0, 0.8944272), 2e-5)
        close(back, SIMD3<Float>(0.4472136, 0, 0.8944272), 2e-5)
        close(inverted, back, 2e-5)

        // The source caller flips both the face-oriented normal and the
        // signed distance on a back face.  Keep that paired contract
        // separate from the fixed-normal controls above: the complete
        // back-face result must be the negation of the front result.
        let pairedBack = try! RangeSourceGeneratedConstantBumpOperator.apply(
            strength: 1, distance: 0.5, filterWidth: 0.25, height: 0,
            heightXY: SIMD2<Float>(0.25, 0), normal: SIMD3<Float>(0, 0, -1),
            dPdx: SIMD3<Float>(1, 0, 0), dPdy: SIMD3<Float>(0, 1, 0),
            frontFacing: false, invertSign: 1)
        close(pairedBack, -front, 2e-5)
    }

    func testConstantHeightAndNegativeStrengthFollowCapturedSemantics() throws {
        let normal = SIMD3<Float>(1, 2, 3)
        let constant = try RangeSourceGeneratedConstantBumpOperator.apply(
            strength: 0.12, distance: 0.005, filterWidth: 0.1, height: 4,
            heightXY: SIMD2<Float>(4, 4), normal: normal,
            dPdx: SIMD3<Float>(2, 0, 0), dPdy: SIMD3<Float>(0, 3, 0),
            frontFacing: true, invertSign: 1)
        let length = sqrt((normal.x * normal.x + normal.y * normal.y) + normal.z * normal.z)
        close(constant, normal / length, 2e-5)

        let negativeStrength = try RangeSourceGeneratedConstantBumpOperator.apply(
            strength: -3, distance: 0.005, filterWidth: 0.1, height: 0,
            heightXY: SIMD2<Float>(1, 0), normal: normal,
            dPdx: SIMD3<Float>(2, 0, 0), dPdy: SIMD3<Float>(0, 3, 0),
            frontFacing: true, invertSign: 1)
        close(negativeStrength, normal / length, 2e-5)
    }

    func testDegenerateAndUnresolvedInvertInputsRejectBeforeOutput() {
        let args = (strength: Float(0.12), distance: Float(0.005), filterWidth: Float(0.1),
                    height: Float(0), heightXY: SIMD2<Float>(1, 0), normal: SIMD3<Float>(0, 0, 1),
                    dPdx: SIMD3<Float>(1, 0, 0), dPdy: SIMD3<Float>(0, 1, 0))
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpOperator.apply(
            strength: args.strength, distance: args.distance, filterWidth: args.filterWidth,
            height: args.height, heightXY: args.heightXY, normal: args.normal,
            dPdx: args.dPdx, dPdy: SIMD3<Float>(2, 0, 0), frontFacing: true, invertSign: 1)) { error in
            XCTAssertEqual(error as? RangeSourceGeneratedConstantBumpOperatorError, .degenerateSurface)
        }
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpOperator.apply(
            strength: args.strength, distance: args.distance, filterWidth: args.filterWidth,
            height: args.height, heightXY: args.heightXY, normal: args.normal,
            dPdx: args.dPdx, dPdy: args.dPdy, frontFacing: true, invertSign: 0)) { error in
            XCTAssertEqual(error as? RangeSourceGeneratedConstantBumpOperatorError,
                           .invalid("invert-sign-must-be-plus-or-minus-one"))
        }
    }
}
