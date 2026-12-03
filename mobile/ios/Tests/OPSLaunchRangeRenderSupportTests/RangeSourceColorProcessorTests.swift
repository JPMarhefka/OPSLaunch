import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceColorProcessorTests: XCTestCase {
    func testR3ConfigurationPinsGeneratedStageAndOutputContract() throws {
        let configuration = RangeSourceColorProcessorConfiguration.r3
        XCTAssertNoThrow(try configuration.validate())
        XCTAssertEqual(configuration.shaderFunctionName, "opsLaunchRangeSourceAgXDisplayRGBA32F")
        XCTAssertEqual(configuration.generatedShaderSHA256,
                       "5d5563b883c21b6f1b5d0305d20ee787e80546db895acfb5d586bcc37fc46c4f")
        XCTAssertEqual(configuration.lutSHA256,
                       "cb92475f7c9feb46b589847f26c9ce068c89f1d0a2f7a88aecd0857b42c7fe5f")
        XCTAssertEqual(configuration.lutEdgeLength, 57)
        XCTAssertEqual(configuration.outputMode, .displayEncodedSRGBRGBA32Float)
    }

    func testExposureIsAppliedExactlyOnceAndAlphaPassesThrough() throws {
        let input = SIMD4<Float>(-0.25, 1.25, 3.5, 0.375)
        let shaderInput = try RangeSourceColorProcessorConfiguration.r3.shaderInputRGBA(from: input)
        XCTAssertEqual(shaderInput.x.bitPattern, (-0.5 as Float).bitPattern)
        XCTAssertEqual(shaderInput.y.bitPattern, (2.5 as Float).bitPattern)
        XCTAssertEqual(shaderInput.z.bitPattern, (7.0 as Float).bitPattern)
        XCTAssertEqual(shaderInput.w.bitPattern, input.w.bitPattern)
    }

    func testNonFiniteInputIsRejectedBeforeMetalEncoding() {
        XCTAssertThrowsError(try RangeSourceColorProcessorConfiguration.r3.shaderInputRGBA(
            from: SIMD4<Float>(.nan, 0, 0, 1)))
    }

    func testExposurePolicyKeepsLegacyAndColorStagePathsDistinct() throws {
        XCTAssertEqual(
            try RangeSourceColorExposurePolicy.nativeEnvironmentIntensityExponent(
                base: 0, authoredExposureStops: 1, colorProcessorEnabled: false), 1)
        XCTAssertEqual(
            try RangeSourceColorExposurePolicy.nativeSunIntensity(
                base: 2.8, authoredExposureStops: 1, colorProcessorEnabled: false), 5.6,
            accuracy: 1.0e-12)
        XCTAssertEqual(
            try RangeSourceColorExposurePolicy.nativeEnvironmentIntensityExponent(
                base: 0, authoredExposureStops: 1, colorProcessorEnabled: true), 0)
        XCTAssertEqual(
            try RangeSourceColorExposurePolicy.nativeSunIntensity(
                base: 2.8, authoredExposureStops: 1, colorProcessorEnabled: true), 2.8,
            accuracy: 1.0e-12)
    }

    #if canImport(Metal)
    func testPinnedRGBLUTExpandsToRGBAWithoutChangingRGBWords() throws {
        var input = Data()
        let words: [Float] = [0.25, 0.5, 0.75]
        for word in words {
            var value = word
            input.append(Data(bytes: &value, count: MemoryLayout<Float>.size))
        }
        let output = try RangeSourceColorProcessorPipeline.expandRGB32LUTToRGBA32(input, edgeLength: 1)
        XCTAssertEqual(output.count, 4 * MemoryLayout<Float>.size)
        let result = output.withUnsafeBytes { raw -> [UInt32] in
            Array(raw.bindMemory(to: UInt32.self))
        }
        XCTAssertEqual(result[0], words[0].bitPattern)
        XCTAssertEqual(result[1], words[1].bitPattern)
        XCTAssertEqual(result[2], words[2].bitPattern)
        XCTAssertEqual(result[3], Float(1).bitPattern)
        XCTAssertEqual(Array(result[0...2]), words.map { $0.bitPattern })
    }
    #endif
}
