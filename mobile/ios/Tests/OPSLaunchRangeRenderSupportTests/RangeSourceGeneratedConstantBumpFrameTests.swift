import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceGeneratedConstantBumpFrameTests: XCTestCase {
    private func close(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, _ tolerance: Float = 1e-5,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(actual.x - expected.x), tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.y - expected.y), tolerance, file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.z - expected.z), tolerance, file: file, line: line)
    }

    func testGeneratedUsesCapturedQAndSeparateFloat32Stages() throws {
        let frame = try RangeSourceGeneratedConstantBumpFrame(
            center: SIMD3<Float>(4, 8, -2), size: SIMD3<Float>(10, 20, 5))
        // Model point (1, -2, 10) maps to source (-10, -1, -2) under Q^-1.
        // scale=(.05,.025,.1), location=(-.3,-.3,-.7), hence the exact
        // Float32 stages below.
        let generated = try frame.generated(modelPosition: SIMD3<Float>(1, -2, 10))
        close(generated, SIMD3<Float>(-0.19999999, 0.275, 0.5), 0)
        XCTAssertEqual(generated.x.bitPattern, 0xbe4ccccc)
        XCTAssertEqual(generated.y.bitPattern, 0x3e8ccccd)
        XCTAssertEqual(generated.z.bitPattern, 0x3f000000)

        let centerModel = RangeSourceGeneratedConstantBumpFrame.sourceToModelPosition(frame.texspaceCenter)
        close(try frame.generated(modelPosition: centerModel), SIMD3<Float>(repeating: 0.5), 0)
    }

    func testIdentityUniformMiniatureNonuniformRotationAndMirrorRoundTrip() throws {
        let normals = [SIMD3<Float>(0, 0, 1), SIMD3<Float>(1, 2, 3)]
        let transforms: [RangeSourceGeneratedConstantBumpLinearTransform] = [
            .identity,
            try .init(column0: SIMD3<Float>(0.25, 0, 0), column1: SIMD3<Float>(0, 0.25, 0), column2: SIMD3<Float>(0, 0, 0.25)),
            try .init(column0: SIMD3<Float>(2, 0, 0), column1: SIMD3<Float>(0, 3, 0), column2: SIMD3<Float>(0, 0, 4)),
            try .init(column0: SIMD3<Float>(0, 1, 0), column1: SIMD3<Float>(-1, 0, 0), column2: SIMD3<Float>(0, 0, 1)),
            try .init(column0: SIMD3<Float>(-1, 0, 0), column1: SIMD3<Float>(0, 1, 0), column2: SIMD3<Float>(0, 0, 1))
        ]
        for transform in transforms {
            for world in normals {
                let source = try RangeSourceGeneratedConstantBumpFrame.worldToSourceNormal(
                    runtimeWorldNormal: world, modelToWorld: transform)
                let roundTrip = try RangeSourceGeneratedConstantBumpFrame.sourceToWorldNormal(
                    sourceNormal: source, modelToWorld: transform)
                close(roundTrip, world / sqrt((world.x * world.x + world.y * world.y) + world.z * world.z), 2e-5)
            }
        }
    }

    func testNonuniformDirectionUsesSignedCofactorSolve() throws {
        let transform = try RangeSourceGeneratedConstantBumpLinearTransform(
            column0: SIMD3<Float>(2, 0, 0), column1: SIMD3<Float>(0, 3, 0), column2: SIMD3<Float>(0, 0, 4))
        let sourceWitness = SIMD3<Float>(1, 2, 3)
        let expectedDiagonal = SIMD3<Float>(-1, 1, -0.25)
        close(try RangeSourceGeneratedConstantBumpFrame.sourceToWorldNormal(
            sourceNormal: sourceWitness, modelToWorld: transform),
            expectedDiagonal / sqrt((expectedDiagonal.x * expectedDiagonal.x + expectedDiagonal.y * expectedDiagonal.y) + expectedDiagonal.z * expectedDiagonal.z), 2e-5)

        let mirrored = try RangeSourceGeneratedConstantBumpLinearTransform(
            column0: SIMD3<Float>(-2, 0, 0), column1: SIMD3<Float>(0, 3, 0), column2: SIMD3<Float>(0, 0, 4))
        let expectedMirror = SIMD3<Float>(1, 1, -0.25)
        close(try RangeSourceGeneratedConstantBumpFrame.sourceToWorldNormal(
            sourceNormal: sourceWitness, modelToWorld: mirrored),
            expectedMirror / sqrt((expectedMirror.x * expectedMirror.x + expectedMirror.y * expectedMirror.y) + expectedMirror.z * expectedMirror.z), 2e-5)

        let sheared = try RangeSourceGeneratedConstantBumpLinearTransform(
            column0: SIMD3<Float>(2, 0, 0), column1: SIMD3<Float>(1, 3, 0), column2: SIMD3<Float>(0, 0, 4))
        // The shear changes the y component through M^-T but preserves the
        // non-axis z component; this expected vector is derived directly
        // from M^-T * Q * (1, 2, 3), not from the round-trip helper.
        let expectedShear = SIMD3<Float>(-1, 4.0 / 3.0, -0.25)
        close(try RangeSourceGeneratedConstantBumpFrame.sourceToWorldNormal(
            sourceNormal: sourceWitness, modelToWorld: sheared),
            expectedShear / sqrt((expectedShear.x * expectedShear.x + expectedShear.y * expectedShear.y) + expectedShear.z * expectedShear.z), 2e-5)

        let source = try RangeSourceGeneratedConstantBumpFrame.worldToSourceNormal(
            runtimeWorldNormal: SIMD3<Float>(0, 0, 1), modelToWorld: transform)
        close(source, SIMD3<Float>(-1, 0, 0), 0)
        close(try RangeSourceGeneratedConstantBumpFrame.sourceToWorldNormal(
            sourceNormal: SIMD3<Float>(-1, 0, 0), modelToWorld: transform), SIMD3<Float>(0, 0, 1), 0)
    }

    func testSingularIllConditionedAndNonfiniteTransformsReject() throws {
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpLinearTransform(
            column0: SIMD3<Float>(1, 0, 0), column1: SIMD3<Float>(0, 1, 0), column2: SIMD3<Float>(0, 0, 0))) { error in
            XCTAssertEqual(error as? RangeSourceGeneratedConstantBumpFrameError, .singularTransform)
        }
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpLinearTransform(
            column0: SIMD3<Float>(1e-8, 0, 0), column1: SIMD3<Float>(0, 1, 0), column2: SIMD3<Float>(0, 0, 1))) { error in
            XCTAssertEqual(error as? RangeSourceGeneratedConstantBumpFrameError, .illConditionedTransform)
        }
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpLinearTransform(
            column0: SIMD3<Float>(.nan, 0, 0), column1: SIMD3<Float>(0, 1, 0), column2: SIMD3<Float>(0, 0, 1))) { error in
            XCTAssertEqual(error as? RangeSourceGeneratedConstantBumpFrameError, .invalid("nonfinite-transform"))
        }
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpFrame(
            center: SIMD3<Float>(0, 0, 0), size: SIMD3<Float>(1, .infinity, 1))) { error in
            XCTAssertEqual(error as? RangeSourceGeneratedConstantBumpFrameError, .invalid("texspace-domain"))
        }
    }

    func testSourceDistanceIsAuthoredSourceWorldValue() {
        XCTAssertEqual(RangeSourceGeneratedConstantBumpFrame.authoredSourceBumpDistance.bitPattern, 0x3ba3d70a)
    }
}
