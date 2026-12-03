// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeOpenEXRRuntimeTests: XCTestCase {
    private let cf48Name = "tex-sha256cf482da0939bcf59b013fb0badfa8275c57458c983b7f97872d75848f4efe3b6-png.exr"
    private let b32Name = "tex-sha256b32dcd5e52c0c714db89dea3278f132e121be8057786fef9059efc144f49c83c-png.exr"

    private func textureURL(named name: String) throws -> URL {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE_ROOT"] else {
            throw XCTSkip("set NATIVE29_DIAGNOSTIC_PACKAGE_ROOT to run the sealed-source fidelity gate")
        }
        let root = URL(fileURLWithPath: packagePath, isDirectory: true)
        let url = root.appendingPathComponent("textures", isDirectory: true).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("selected sealed Native29 EXR package is not present: \(url.path)")
            throw XCTSkip("missing selected sealed Native29 EXR fixture")
        }
        return url
    }

    private func environmentURL() throws -> URL {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE_ROOT"] else {
            throw XCTSkip("set NATIVE29_DIAGNOSTIC_PACKAGE_ROOT to run the sealed-source environment gate")
        }
        let url = URL(fileURLWithPath: packagePath, isDirectory: true)
            .appendingPathComponent("lighting", isDirectory: true)
            .appendingPathComponent("source.environment.exr")
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("selected sealed Native29 environment EXR is not present: (url.path)")
            throw XCTSkip("missing selected sealed environment fixture")
        }
        return url
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func channelSHA256(_ data: Data, width: Int, height: Int, pixelBytes: Int, channel: Int) -> String {
        let rowBytes = width * 4 * pixelBytes
        var hasher = SHA256()
        data.withUnsafeBytes { rawBuffer in
            let source = rawBuffer.bindMemory(to: UInt8.self)
            var row = Data(count: width * pixelBytes)
            for y in 0..<height {
                let sourceRow = source.baseAddress! + y * rowBytes
                row.withUnsafeMutableBytes { destinationRaw in
                    let destination = destinationRaw.bindMemory(to: UInt8.self).baseAddress!
                    for x in 0..<width {
                        memcpy(destination + x * pixelBytes,
                               sourceRow + (x * 4 + channel) * pixelBytes,
                               pixelBytes)
                    }
                }
                hasher.update(data: row)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func assertOpaqueAlpha(_ image: RangeOpenEXRDecodedImage) {
        image.rgbaData.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for pixel in 0..<(image.width * image.height) {
                let offset = (pixel * 4 + 3) * image.pixelBytes
                if image.pixelBytes == 2 {
                    XCTAssertEqual(bytes[offset], 0x00)
                    XCTAssertEqual(bytes[offset + 1], 0x3c)
                } else {
                    XCTAssertEqual(bytes[offset], 0x00)
                    XCTAssertEqual(bytes[offset + 1], 0x00)
                    XCTAssertEqual(bytes[offset + 2], 0x80)
                    XCTAssertEqual(bytes[offset + 3], 0x3f)
                }
            }
        }
    }

    func testDWAAHalfRGBPreservesSourceBitsAndTopDownOrientation() throws {
        let data = try Data(contentsOf: textureURL(named: cf48Name), options: [.mappedIfSafe])
        XCTAssertEqual(sha256(data), "cf482da0939bcf59b013fb0badfa8275c57458c983b7f97872d75848f4efe3b6")
        let metadata = try RangeOpenEXRRuntime.inspectMetadata(data: data)
        XCTAssertEqual(metadata.width, 4096)
        XCTAssertEqual(metadata.height, 4096)
        XCTAssertEqual(metadata.pixelBytes, 2)
        XCTAssertEqual(metadata.channelKind, 3)
        XCTAssertEqual(metadata.colorInteropID, nil)
        let image = try RangeOpenEXRRuntime.decode(data: data)
        XCTAssertEqual(image.width, 4096)
        XCTAssertEqual(image.height, 4096)
        XCTAssertEqual(image.pixelBytes, 2)
        XCTAssertEqual(image.channelKind, 3)
        XCTAssertEqual(image.rgbaData.count, 4096 * 4096 * 4 * 2)
        XCTAssertEqual(channelSHA256(image.rgbaData, width: image.width, height: image.height, pixelBytes: 2, channel: 0), "4c3837c333dd67aa2006274f963870392a32ba2915760c65e407936eea14e6d8")
        XCTAssertEqual(channelSHA256(image.rgbaData, width: image.width, height: image.height, pixelBytes: 2, channel: 1), "926dac4d7161b85f336738c81aa50bcd312fa73984fdd01637b516078d7728c4")
        XCTAssertEqual(channelSHA256(image.rgbaData, width: image.width, height: image.height, pixelBytes: 2, channel: 2), "5095b9851cdbd2ff4f2cce0dc1794dac6404825775600c546c0afd526d06427e")
        assertOpaqueAlpha(image)
    }

    func testUncompressedFloatRGBPreservesSourceBitsAndOpaqueAlpha() throws {
        let data = try Data(contentsOf: textureURL(named: b32Name), options: [.mappedIfSafe])
        XCTAssertEqual(sha256(data), "b32dcd5e52c0c714db89dea3278f132e121be8057786fef9059efc144f49c83c")
        let metadata = try RangeOpenEXRRuntime.inspectMetadata(data: data)
        XCTAssertEqual(metadata.width, 512)
        XCTAssertEqual(metadata.height, 512)
        XCTAssertEqual(metadata.pixelBytes, 4)
        XCTAssertEqual(metadata.channelKind, 3)
        XCTAssertEqual(metadata.colorInteropID, "lin_rec709_scene")
        let image = try RangeOpenEXRRuntime.decode(data: data)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 512)
        XCTAssertEqual(image.pixelBytes, 4)
        XCTAssertEqual(image.channelKind, 3)
        XCTAssertEqual(image.rgbaData.count, 512 * 512 * 4 * 4)
        XCTAssertEqual(channelSHA256(image.rgbaData, width: image.width, height: image.height, pixelBytes: 4, channel: 0), "11295b084383a38fe0a42b6e7c239c84310ed47949c004b6ab2850f6aaa5f1e8")
        XCTAssertEqual(channelSHA256(image.rgbaData, width: image.width, height: image.height, pixelBytes: 4, channel: 1), "0c18acddd0d92eec1db8d3a4e0d7cce32aa4e3dd99cfd1f155eeb6dd172eaf4c")
        XCTAssertEqual(channelSHA256(image.rgbaData, width: image.width, height: image.height, pixelBytes: 4, channel: 2), "af5a00eb60b3936094f6d4547b7832f9df354526f852056c96c5de97062898c1")
        assertOpaqueAlpha(image)
    }

    func testEnvironmentHeaderUsesDisplayInteropAuthority() throws {
        let data = try Data(contentsOf: environmentURL(), options: [.mappedIfSafe])
        let metadata = try RangeOpenEXRRuntime.inspectMetadata(data: data)
        XCTAssertEqual(metadata.pixelBytes, 4)
        XCTAssertEqual(metadata.channelKind, RangeOpenEXRRuntime.rgbChannelKind)
        XCTAssertEqual(metadata.colorInteropID, "srgb_rec709_display")
        let image = try RangeOpenEXRRuntime.decode(data: data)
        XCTAssertEqual(image.width, metadata.width)
        XCTAssertEqual(image.height, metadata.height)
        XCTAssertEqual(image.pixelBytes, 4)
    }

    func testBundledSyntheticCompressionAndChannelFamilies() throws {
        XCTAssertEqual(SyntheticOpenEXRFixtures.all.count, 6)
        for fixture in SyntheticOpenEXRFixtures.all {
            let image = try RangeOpenEXRRuntime.decode(data: fixture.data)
            XCTAssertEqual(image.width, fixture.width, fixture.name)
            XCTAssertEqual(image.height, fixture.height, fixture.name)
            XCTAssertEqual(image.pixelBytes, fixture.pixelBytes, fixture.name)
            XCTAssertEqual(image.channelKind, fixture.channelKind, fixture.name)
            XCTAssertEqual(image.compression, fixture.compression, fixture.name)
            XCTAssertEqual(image.rgbaData.count, fixture.width * fixture.height * 4 * fixture.pixelBytes, fixture.name)
            if fixture.channelKind == 3 { assertOpaqueAlpha(image) }
        }
        let reverse = try XCTUnwrap(SyntheticOpenEXRFixtures.all.first { $0.name == "rgb-float-zip-decreasing-y" })
        let reverseImage = try RangeOpenEXRRuntime.decode(data: reverse.data)
        reverseImage.rgbaData.withUnsafeBytes { rawBuffer in
            let base = rawBuffer.baseAddress!
            XCTAssertEqual(base.loadUnaligned(as: Float.self), 1.0)
            let lastRowOffset = reverse.width * 4 * (reverse.height - 1) * MemoryLayout<Float>.size
            XCTAssertEqual(base.advanced(by: lastRowOffset).loadUnaligned(as: Float.self), 20.0)
        }
    }

    func testSyntheticDecreasingYHalfReplicatesLuminanceAndSetsOpaqueAlpha() throws {
        // Generated in-memory test control (not derived from any Native29
        // source asset): distinct rows prove that Core normalizes decreasing
        // file line order to increasing data-window Y for the public texture.
        let encoded = "di8xAQIAAABjaGFubmVscwBjaGxpc3QAEwAAAFkAAQAAAAAAAAABAAAAAQAAAABjb21wcmVzc2lvbgBjb21wcmVzc2lvbgABAAAAAGRhdGFXaW5kb3cAYm94MmkAEAAAAAAAAAAAAAAAAgAAAAIAAABkaXNwbGF5V2luZG93AGJveDJpABAAAAAAAAAAAAAAAAIAAAACAAAAbGluZU9yZGVyAGxpbmVPcmRlcgABAAAAAXBpeGVsQXNwZWN0UmF0aW8AZmxvYXQABAAAAAAAgD9zY3JlZW5XaW5kb3dDZW50ZXIAdjJmAAgAAAAAAAAAAAAAAHNjcmVlbldpbmRvd1dpZHRoAGZsb2F0AAQAAAAAAIA/dHlwZQBzdHJpbmcADQAAAHNjYW5saW5laW1hZ2UAZgEAAAAAAABYAQAAAAAAAEoBAAAAAAAAAgAAAAYAAAAARwBIgEgBAAAABgAAAABEAEUARgAAAAAGAAAAADwAQABC"
        let data = try XCTUnwrap(Data(base64Encoded: encoded))
        let image = try RangeOpenEXRRuntime.decode(data: data)
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.height, 3)
        XCTAssertEqual(image.pixelBytes, 2)
        XCTAssertEqual(image.channelKind, 1)
        XCTAssertEqual(image.compression, 0)
        let expectedHalfRows: [UInt16] = [0x3c00, 0x4000, 0x4200,
                                           0x4400, 0x4500, 0x4600,
                                           0x4700, 0x4800, 0x4880]
        image.rgbaData.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for pixel in 0..<9 {
                let value = expectedHalfRows[pixel]
                let low = UInt8(value & 0xff)
                let high = UInt8(value >> 8)
                for channel in 0..<3 {
                    let offset = (pixel * 4 + channel) * 2
                    XCTAssertEqual(bytes[offset], low)
                    XCTAssertEqual(bytes[offset + 1], high)
                }
            }
        }
        assertOpaqueAlpha(image)
    }

    func testRepresentativeActualEXRFamiliesDecodeSequentially() throws {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE_ROOT"] else {
            throw XCTSkip("set NATIVE29_DIAGNOSTIC_PACKAGE_ROOT to run the sealed-source family gate")
        }
        let override = URL(fileURLWithPath: packagePath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: override.path) else {
            XCTFail("selected sealed Native29 EXR package is not present: \(override.path)")
            throw XCTSkip("missing selected sealed Native29 EXR package")
        }
        let files = try FileManager.default.enumerator(at: override, includingPropertiesForKeys: nil)!.compactMap { item -> URL? in
            guard let url = item as? URL, url.pathExtension.lowercased() == "exr" else { return nil }
            return url
        }
        XCTAssertGreaterThanOrEqual(files.count, 52)
        var families = Set<String>()
        for url in files {
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let image: RangeOpenEXRDecodedImage
            do {
                image = try RangeOpenEXRRuntime.decode(data: data)
            } catch {
                XCTFail("decoder rejected actual EXR \(url.lastPathComponent): \(error)")
                continue
            }
            families.insert("\(image.compression):\(image.pixelBytes):\(image.channelKind)")
            XCTAssertEqual(image.rgbaData.count, image.width * image.height * 4 * image.pixelBytes)
            XCTAssertTrue(image.width > 0 && image.height > 0)
        }
        XCTAssertGreaterThanOrEqual(families.count, 6, "expected representative compression/channel/type families")
    }

    func testMalformedBytesFailClosedWithoutOutput() {
        XCTAssertThrowsError(try RangeOpenEXRRuntime.decode(data: Data([0x76, 0x2f, 0x31])))
    }

    func testDecodeOffMainCancellationDoesNotPublishAStaleResult() async throws {
        let data = try Data(contentsOf: textureURL(named: cf48Name), options: [.mappedIfSafe])
        let task = Task {
            try await RangeOpenEXRRuntime.decodeOffMain(data: data)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("canceled EXR decode must not publish a result")
        } catch is CancellationError {
            // Expected: cancellation is propagated into the detached Core job
            // and checked again before its result crosses the actor boundary.
        } catch {
            XCTFail("unexpected cancellation failure: (error)")
        }
    }

    #if canImport(CoreGraphics)
    @available(macOS 13.0, iOS 17.0, *)
    func testManagedLinearRec709ConversionPreservesFloatRowsAndUnassociatedAlpha() async throws {
        // Synthetic in-memory control: this is intentionally not derived from
        // a Native29 asset. It exercises negative HDR, linear .5 gray,
        // distinct rows, and straight alpha through the official ColorSync
        // CGColorSpace conversion path.
        let source: [Float] = [
            0.2, -0.1, 1.5, 0.25,
            1.0, 1.0, 1.0, 0.5,
            -0.25, 0.5, 2.0, 1.0,
            0.5, 0.5, 0.5, 1.0,
        ]
        let bytes = source.withUnsafeBytes { Data($0) }
        let decoded = RangeOpenEXRDecodedImage(
            width: 2, height: 2, dataWindowMinX: 0, dataWindowMinY: 0,
            pixelBytes: 4, channelKind: RangeOpenEXRRuntime.rgbaChannelKind,
            compression: 0, rgbaData: bytes)
        let converted = try await RangeOpenEXRRuntime.makeLinearDisplayP3RGBA32FloatData(
            from: decoded, colorInteropID: "lin_rec709_scene")
        XCTAssertEqual(converted.count, bytes.count)
        let output = converted.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(output.count, source.count)
        XCTAssertEqual(output[3], 0.25, accuracy: 0.0001)
        XCTAssertEqual(output[7], 0.5, accuracy: 0.0001)
        XCTAssertEqual(output[11], 1.0, accuracy: 0.0001)
        XCTAssertEqual(output[15], 1.0, accuracy: 0.0001)
        XCTAssertTrue(output.allSatisfy { $0.isFinite })
        XCTAssertNotEqual(Array(output[0..<3]), Array(output[12..<15]))
        XCTAssertGreaterThan(output[9], 0.0, "linear .5 gray must remain a nonzero linear value")
        XCTAssertLessThan(output[8], 0.0, "negative HDR input must not be silently clamped")
        XCTAssertGreaterThan(output[10], 1.0, "HDR input must not be silently clamped")
        var zeroAlphaSource = source
        zeroAlphaSource[0] = 0.2
        zeroAlphaSource[1] = -0.1
        zeroAlphaSource[2] = 1.5
        zeroAlphaSource[3] = 0.0
        let zeroAlpha = RangeOpenEXRDecodedImage(
            width: 2, height: 2, dataWindowMinX: 0, dataWindowMinY: 0,
            pixelBytes: 4, channelKind: RangeOpenEXRRuntime.rgbaChannelKind,
            compression: 0, rgbaData: zeroAlphaSource.withUnsafeBytes { Data($0) })
        let zeroAlphaConverted = try await RangeOpenEXRRuntime.makeLinearDisplayP3RGBA32FloatData(
            from: zeroAlpha, colorInteropID: "lin_rec709_scene")
        let zeroAlphaOutput = zeroAlphaConverted.withUnsafeBytes {
            Array($0.bindMemory(to: Float.self))
        }
        XCTAssertEqual(zeroAlphaOutput[3], 0.0, accuracy: 0.0001)
        XCTAssertEqual(zeroAlphaOutput[0], output[0], accuracy: 0.0001)
        XCTAssertEqual(zeroAlphaOutput[1], output[1], accuracy: 0.0001)
        XCTAssertEqual(zeroAlphaOutput[2], output[2], accuracy: 0.0001)
        do {
            _ = try await RangeOpenEXRRuntime.makeLinearDisplayP3RGBA32FloatData(
                from: decoded, colorInteropID: "srgb_rec709_display")
            XCTFail("display-profile source must not enter the linear-scene converter")
        } catch { }
        do {
            _ = try await RangeOpenEXRRuntime.makeLinearDisplayP3RGBA32FloatData(
                from: decoded, colorInteropID: nil)
            XCTFail("absent source profile must fail closed")
        } catch { }
    }
    #endif
}
