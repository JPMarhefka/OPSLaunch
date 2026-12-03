// SPDX-License-Identifier: AGPL-3.0-or-later

#if os(macOS) && canImport(Metal)
import Foundation
import Metal
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeOpenEXRMetalMipBuilderTests: XCTestCase {
    private enum FixtureError: Error { case noDevice, noQueue, noEncoder, commandFailed }

    private func requireDevice() throws -> MTLDevice {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable on this host")
        }
        return device
    }

    private func bytesPerPixel(for format: MTLPixelFormat) -> Int {
        switch format {
        case .rgba16Float: return 8
        case .rgba32Float: return 16
        default: return 0
        }
    }

    private func acceptedPrivateSharedReference(data: Data,
                                                width: Int,
                                                height: Int,
                                                pixelFormat: MTLPixelFormat,
                                                mipCount: Int) async throws -> [Data] {
        let device = try requireDevice()
        guard let queue = device.makeCommandQueue() else { throw FixtureError.noQueue }
        let bytesPerPixel = bytesPerPixel(for: pixelFormat)
        let rowBytes = width * bytesPerPixel
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: true)
        descriptor.mipmapLevelCount = mipCount
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let source = device.makeTexture(descriptor: descriptor) else {
            throw FixtureError.noDevice
        }
        guard let staging = data.withUnsafeBytes({ raw -> MTLBuffer? in
            guard let baseAddress = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: baseAddress, length: data.count, options: .storageModeShared)
        }), let upload = queue.makeCommandBuffer(),
              let uploadEncoder = upload.makeBlitCommandEncoder() else {
            throw FixtureError.noEncoder
        }
        uploadEncoder.copy(from: staging,
                           sourceOffset: 0,
                           sourceBytesPerRow: rowBytes,
                           sourceBytesPerImage: data.count,
                           sourceSize: MTLSize(width: width, height: height, depth: 1),
                           to: source,
                           destinationSlice: 0,
                           destinationLevel: 0,
                           destinationOrigin: MTLOrigin())
        uploadEncoder.generateMipmaps(for: source)
        uploadEncoder.endEncoding()
        try await waitForCompletion(upload)

        let readbackDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: true)
        readbackDescriptor.mipmapLevelCount = mipCount
        readbackDescriptor.storageMode = .shared
        readbackDescriptor.usage = [.shaderRead, .shaderWrite]
        guard let readback = device.makeTexture(descriptor: readbackDescriptor),
              let copy = queue.makeCommandBuffer(),
              let copyEncoder = copy.makeBlitCommandEncoder() else {
            throw FixtureError.noEncoder
        }
        for level in 0..<mipCount {
            let levelWidth = max(1, width >> level)
            let levelHeight = max(1, height >> level)
            copyEncoder.copy(from: source,
                             sourceSlice: 0,
                             sourceLevel: level,
                             sourceOrigin: MTLOrigin(),
                             sourceSize: MTLSize(width: levelWidth, height: levelHeight, depth: 1),
                             to: readback,
                             destinationSlice: 0,
                             destinationLevel: level,
                             destinationOrigin: MTLOrigin())
        }
        copyEncoder.endEncoding()
        try await waitForCompletion(copy)

        var result: [Data] = []
        result.reserveCapacity(mipCount)
        for level in 0..<mipCount {
            let levelWidth = max(1, width >> level)
            let levelHeight = max(1, height >> level)
            let levelRowBytes = levelWidth * bytesPerPixel
            var levelData = Data(count: levelRowBytes * levelHeight)
            levelData.withUnsafeMutableBytes { raw in
                readback.getBytes(raw.baseAddress!, bytesPerRow: levelRowBytes,
                                  from: MTLRegionMake2D(0, 0, levelWidth, levelHeight),
                                  mipmapLevel: level)
            }
            result.append(levelData)
        }
        return result
    }

    private func waitForCompletion(_ commandBuffer: MTLCommandBuffer) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            commandBuffer.addCompletedHandler { buffer in
                if let error = buffer.error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
            commandBuffer.commit()
        }
    }

    private func patternedBytes(width: Int, height: Int, format: MTLPixelFormat) -> Data {
        let count = width * height * 4
        if format == .rgba16Float {
            let values: [UInt16] = [0x0000, 0x3c00, 0xbc00, 0x3a00,
                                    0x4000, 0x3555, 0x7bff, 0x3800,
                                    0x0400, 0xc000, 0x3e00, 0x3c00,
                                    0x7c00, 0x0001, 0x0000, 0x3c00]
            return (0..<count).map { values[$0 % values.count] }.withUnsafeBytes { Data($0) }
        }
        let values: [Float] = [-4.0, -0.25, 0.5, 1.0,
                               0.0, 0.75, 2.0, 1.0,
                               3.5, 1.25, -1.0, 0.5,
                               10.0, -2.0, 0.25, 1.0]
        return (0..<count).map { values[$0 % values.count] }.withUnsafeBytes { Data($0) }
    }

    func testNewSharedSurfaceMatchesPrivateSharedReferenceAcrossShapesAndFormats() async throws {
        _ = try requireDevice()
        let cases: [(Int, Int, MTLPixelFormat)] = [
            (2, 2, .rgba16Float),
            (3, 5, .rgba16Float),
            (7, 3, .rgba32Float),
            (1, 9, .rgba16Float),
            (9, 1, .rgba32Float),
        ]
        for (width, height, format) in cases {
            let maxDimension = max(width, height)
            var mipCount = 1
            var dimension = maxDimension
            while dimension > 1 {
                dimension >>= 1
                mipCount += 1
            }
            let input = patternedBytes(width: width, height: height, format: format)
            let expected = try await acceptedPrivateSharedReference(
                data: input, width: width, height: height,
                pixelFormat: format, mipCount: mipCount)
            let actual = try await RangeOpenEXRMetalMipBuilder.generate(
                data: input, width: width, height: height,
                pixelFormat: format, mipCount: mipCount)
            XCTAssertEqual(actual, expected, "(width)x(height) (format)")
            XCTAssertEqual(actual.first, input, "base level must preserve authenticated source bytes")
        }
    }

    func testTwoByTwoFloatMipUsesExactAverageAndPreservesBase() async throws {
        _ = try requireDevice()
        let pixels: [Float] = [
            0, 0, 0, 1,
            1, 1, 1, 1,
            2, 2, 2, 1,
            3, 3, 3, 1,
        ]
        let input = pixels.withUnsafeBytes { Data($0) }
        let output = try await RangeOpenEXRMetalMipBuilder.generate(
            data: input, width: 2, height: 2,
            pixelFormat: .rgba32Float, mipCount: 2)
        XCTAssertEqual(output.count, 2)
        XCTAssertEqual(output[0], input)
        let expectedMip: [Float] = [1.5, 1.5, 1.5, 1.0]
        XCTAssertEqual(output[1], expectedMip.withUnsafeBytes { Data($0) })
    }

    func testSourceShapeValidationRemainsFailClosed() async {
        do {
            _ = try await RangeOpenEXRMetalMipBuilder.generate(
                data: Data(repeating: 0, count: 7), width: 2, height: 2,
                pixelFormat: .rgba16Float, mipCount: 2)
            XCTFail("invalid source size must fail closed")
        } catch let error as RangeOpenEXRTextureFactoryError {
            XCTAssertEqual(error, .invalid("exr-metal-source-size"))
        } catch {
            XCTFail("unexpected error: (error)")
        }
    }
}
#endif
