// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit
import OPSLaunchOpenEXRCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The source-preserving output of the pinned OpenEXR Core decoder.
///
/// `rgbaData` is tightly packed, top-to-bottom RGBA.  Its element type is
/// retained from the EXR (HALF or FLOAT); this type does not apply a color
/// transform, clamp, premultiply, resample, or mip generation.
public struct RangeOpenEXRDecodedImage: Sendable {
    public let width: Int
    public let height: Int
    public let dataWindowMinX: Int
    public let dataWindowMinY: Int
    public let pixelBytes: Int
    public let channelKind: Int32
    public let compression: Int32
    public let rgbaData: Data

    public var bytesPerRow: Int {
        width * 4 * pixelBytes
    }

    public init(width: Int,
                height: Int,
                dataWindowMinX: Int,
                dataWindowMinY: Int,
                pixelBytes: Int,
                channelKind: Int32,
                compression: Int32,
                rgbaData: Data) {
        self.width = width
        self.height = height
        self.dataWindowMinX = dataWindowMinX
        self.dataWindowMinY = dataWindowMinY
        self.pixelBytes = pixelBytes
        self.channelKind = channelKind
        self.compression = compression
        self.rgbaData = rgbaData
    }
}

/// Header facts obtained from the same authenticated immutable bytes as the
/// decoded image.  `colorInteropID` is OpenEXR's bounded source authority;
/// manifest role labels such as `sRGB` do not substitute for it.
public struct RangeOpenEXRMetadata: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let dataWindowMinX: Int
    public let dataWindowMinY: Int
    public let pixelBytes: Int
    public let channelKind: Int32
    public let compression: Int32
    public let colorInteropID: String?

    public init(width: Int, height: Int, dataWindowMinX: Int,
                dataWindowMinY: Int, pixelBytes: Int, channelKind: Int32,
                compression: Int32, colorInteropID: String?) {
        self.width = width
        self.height = height
        self.dataWindowMinX = dataWindowMinX
        self.dataWindowMinY = dataWindowMinY
        self.pixelBytes = pixelBytes
        self.channelKind = channelKind
        self.compression = compression
        self.colorInteropID = colorInteropID
    }
}

public enum RangeOpenEXRRuntimeError: Error, Equatable, LocalizedError, Sendable {
    case invalidArguments
    case unsupportedOrInvalid(String)
    case outputSizeOverflow

    public var errorDescription: String? {
        switch self {
        case .invalidArguments:
            return "OpenEXR decoder received invalid arguments"
        case let .unsupportedOrInvalid(reason):
            return "OpenEXR decoder rejected the resource: \(reason)"
        case .outputSizeOverflow:
            return "OpenEXR decoder output size overflow"
        }
    }
}

/// Shared production entry point for authenticated EXR bytes.  The caller
/// remains responsible for the existing resource SHA/policy/candidate gates;
/// this function only decodes the already-authorized bytes.
public enum RangeOpenEXRRuntime {
    public static let decoderPolicyVersion = "openexr-core-3.5.3-rgba-v1"
    public static let halfPixelBytes = 2
    public static let floatPixelBytes = 4
    public static let yChannelKind: Int32 = 1
    public static let rgbChannelKind: Int32 = 3
    public static let rgbaChannelKind: Int32 = 4

    /// Reads and authenticates one bounded EXR byte buffer.  Header inspection
    /// and pixel decode must consume this exact returned buffer; callers must
    /// not hash a URL and reopen it later.  The chunked detached read keeps
    /// the main actor free and propagates cancellation between reads.
    public static func readAuthenticatedData(
        at url: URL,
        expectedSHA256: String,
        maximumSourceBytes: Int = 512 * 1024 * 1024
    ) async throws -> Data {
        guard expectedSHA256.count == 64,
              expectedSHA256.allSatisfy(\.isHexDigit),
              maximumSourceBytes > 0 else {
            throw RangeOpenEXRRuntimeError.invalidArguments
        }
        let path = url.path
        let readTask = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { try? handle.close() }
            var data = Data()
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let size = attributes[.size] as? NSNumber,
               size.int64Value >= 0,
               size.int64Value <= Int64(maximumSourceBytes) {
                data.reserveCapacity(Int(size.int64Value))
            }
            var hasher = SHA256()
            while data.count <= maximumSourceBytes {
                try Task.checkCancellation()
                let remaining = maximumSourceBytes + 1 - data.count
                let chunk = try handle.read(upToCount: min(64 * 1024, remaining)) ?? Data()
                if chunk.isEmpty { break }
                data.append(chunk)
                hasher.update(data: chunk)
            }
            guard data.count <= maximumSourceBytes else {
                throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("source exceeds bounded EXR size")
            }
            let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard actual.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
                throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("authenticated EXR SHA-256 mismatch")
            }
            try Task.checkCancellation()
            return data
        }
        return try await withTaskCancellationHandler(operation: {
            try await readTask.value
        }, onCancel: {
            readTask.cancel()
        })
    }

    /// Inspects the authenticated EXR header without reopening a URL or
    /// writing a derivative. Unknown/absent interop IDs are preserved for the
    /// caller's fail-closed source-profile policy.
    public static func inspectMetadata(data: Data) throws -> RangeOpenEXRMetadata {
        guard !data.isEmpty else { throw RangeOpenEXRRuntimeError.invalidArguments }
        var metadata = ops_openexr_metadata_t()
        var errorMessage = [CChar](repeating: 0, count: 512)
        let success = data.withUnsafeBytes { rawBuffer -> Int32 in
            guard let baseAddress = rawBuffer.baseAddress else { return 0 }
            return ops_openexr_inspect_metadata(
                baseAddress.assumingMemoryBound(to: UInt8.self), data.count,
                &metadata, &errorMessage, errorMessage.count)
        }
        guard success != 0 else {
            let message = String(cString: errorMessage)
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid(
                message.isEmpty ? "unsupported or invalid EXR metadata" : message)
        }
        guard metadata.width > 0, metadata.height > 0,
              metadata.pixel_bytes == halfPixelBytes || metadata.pixel_bytes == floatPixelBytes,
              metadata.color_interop_id_length >= 0,
              metadata.color_interop_id_length < 64 else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("metadata returned invalid dimensions or profile")
        }
        let colorInteropID: String?
        if metadata.color_interop_id_length == 0 {
            colorInteropID = nil
        } else {
            colorInteropID = withUnsafePointer(to: &metadata.color_interop_id) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: 64) {
                    let signedBytes = UnsafeBufferPointer(start: $0, count: Int(metadata.color_interop_id_length))
                    return String(decoding: signedBytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                }
            }
        }
        return RangeOpenEXRMetadata(
            width: Int(metadata.width), height: Int(metadata.height),
            dataWindowMinX: Int(metadata.data_window_min_x), dataWindowMinY: Int(metadata.data_window_min_y),
            pixelBytes: Int(metadata.pixel_bytes), channelKind: metadata.channel_kind,
            compression: metadata.compression, colorInteropID: colorInteropID)
    }

    public static func decode(data: Data) throws -> RangeOpenEXRDecodedImage {
        guard !data.isEmpty else { throw RangeOpenEXRRuntimeError.invalidArguments }

        var output: UnsafeMutableRawPointer?
        var outputLength = 0
        var width: Int32 = 0
        var height: Int32 = 0
        var dataWindowMinX: Int32 = 0
        var dataWindowMinY: Int32 = 0
        var pixelBytes: Int32 = 0
        var channelKind: Int32 = 0
        var compression: Int32 = 0
        var errorMessage = [CChar](repeating: 0, count: 512)

        let success = data.withUnsafeBytes { rawBuffer -> Int32 in
            guard let baseAddress = rawBuffer.baseAddress else { return 0 }
            return ops_openexr_decode_rgba(
                baseAddress.assumingMemoryBound(to: UInt8.self),
                data.count,
                &output,
                &outputLength,
                &width,
                &height,
                &dataWindowMinX,
                &dataWindowMinY,
                &pixelBytes,
                &channelKind,
                &compression,
                &errorMessage,
                errorMessage.count)
        }
        guard success != 0, let output else {
            let message = String(cString: errorMessage)
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid(
                message.isEmpty ? "unsupported or invalid EXR layout" : message)
        }
        defer { ops_openexr_free(output) }

        guard width > 0, height > 0,
              pixelBytes == OPS_OPENEXR_PIXEL_HALF || pixelBytes == OPS_OPENEXR_PIXEL_FLOAT else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("decoder returned invalid dimensions or element type")
        }
        let widthValue = Int(width)
        let heightValue = Int(height)
        let (pixels, pixelsOverflow) = widthValue.multipliedReportingOverflow(by: heightValue)
        let (channels, channelsOverflow) = pixels.multipliedReportingOverflow(by: 4)
        let (expectedLength, bytesOverflow) = channels.multipliedReportingOverflow(by: Int(pixelBytes))
        guard !pixelsOverflow, !channelsOverflow, !bytesOverflow,
              expectedLength == outputLength else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }

        return RangeOpenEXRDecodedImage(
            width: widthValue,
            height: heightValue,
            dataWindowMinX: Int(dataWindowMinX),
            dataWindowMinY: Int(dataWindowMinY),
            pixelBytes: Int(pixelBytes),
            channelKind: channelKind,
            compression: compression,
            rgbaData: Data(bytes: output, count: outputLength))
    }

    /// Performs the bounded CPU decode away from the caller's actor.  The
    /// latest-only/cancellation owner remains at the production loader.
    public static func decodeOffMain(data: Data) async throws -> RangeOpenEXRDecodedImage {
        try Task.checkCancellation()
        let decodeTask = Task.detached(priority: .userInitiated) { () throws -> RangeOpenEXRDecodedImage in
            try Task.checkCancellation()
            let result = try Self.decode(data: data)
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler(operation: {
            let result = try await decodeTask.value
            try Task.checkCancellation()
            return result
        }, onCancel: {
            // Task.detached does not inherit cancellation from its caller;
            // explicitly propagate it so a canceled loader cannot continue
            // into the RealityKit construction boundary.
            decodeTask.cancel()
        })
    }

    /// Copies the authored red element from one tightly packed RGBA mip level
    /// into a tightly packed single-channel level. No numeric conversion,
    /// swizzle, transfer function, row transform, or alpha interpretation is
    /// performed. The caller supplies bytes returned by the existing
    /// source-preserving RGBA decoder/mip generator.
    public static func compactRedMipData(_ data: Data,
                                         width: Int,
                                         height: Int,
                                         pixelBytes: Int) throws -> Data {
        guard width > 0, height > 0,
              pixelBytes == halfPixelBytes || pixelBytes == floatPixelBytes else {
            throw RangeOpenEXRRuntimeError.invalidArguments
        }
        let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (rgbaBytesPerPixel, rgbaPixelOverflow) = pixelBytes.multipliedReportingOverflow(by: 4)
        let (expectedInputBytes, inputOverflow) = pixels.multipliedReportingOverflow(by: rgbaBytesPerPixel)
        let (expectedOutputBytes, outputOverflow) = pixels.multipliedReportingOverflow(by: pixelBytes)
        guard !pixelOverflow, !rgbaPixelOverflow, !inputOverflow,
              !outputOverflow, expectedInputBytes > 0, expectedOutputBytes > 0,
              data.count == expectedInputBytes else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }

        var compact = Data(count: expectedOutputBytes)
        try data.withUnsafeBytes { sourceRaw in
            try compact.withUnsafeMutableBytes { destinationRaw in
                guard let source = sourceRaw.baseAddress,
                      let destination = destinationRaw.baseAddress else {
                    throw RangeOpenEXRRuntimeError.outputSizeOverflow
                }
                for pixel in 0..<pixels {
                    if pixel.isMultiple(of: 1024) {
                        try Task.checkCancellation()
                    }
                    destination.advanced(by: pixel * pixelBytes)
                        .copyMemory(from: source.advanced(by: pixel * rgbaBytesPerPixel),
                                    byteCount: pixelBytes)
                }
            }
        }
        try Task.checkCancellation()
        return compact
    }

#if canImport(CoreGraphics)
    /// Creates an in-memory linear-float image for environment consumers.
    /// The bytes are the authenticated decoder output; this does not write a
    /// converted image or apply a color transform, clamp, or premultiply.
    public static func makeLinearRGBA32FloatImage(
        from decoded: RangeOpenEXRDecodedImage
    ) throws -> CGImage {
        try makeFloatImage(from: decoded, sourceColorSpace: "linear-non-color")
    }

    /// Converts authenticated linear Rec.709 scene values to the documented
    /// RealityKit Display-P3 color resource payload without writing an image
    /// derivative. CoreGraphics/ColorSync owns the primaries conversion; no
    /// guessed matrix, transfer, clamp, or alpha premultiplication is used.
    public static func makeLinearDisplayP3RGBA32FloatData(
        from decoded: RangeOpenEXRDecodedImage,
        colorInteropID: String?
    ) async throws -> Data {
        try Task.checkCancellation()
        let conversionTask = Task.detached(priority: .userInitiated) {
            try makeLinearDisplayP3RGBA32FloatDataSynchronously(
                from: decoded, colorInteropID: colorInteropID)
        }
        return try await withTaskCancellationHandler(operation: {
            let result = try await conversionTask.value
            try Task.checkCancellation()
            return result
        }, onCancel: {
            conversionTask.cancel()
        })
    }

    private static func makeLinearDisplayP3RGBA32FloatDataSynchronously(
        from decoded: RangeOpenEXRDecodedImage,
        colorInteropID: String?
    ) throws -> Data {
        guard colorInteropID == "lin_rec709_scene",
              decoded.pixelBytes == floatPixelBytes,
              decoded.channelKind == OPS_OPENEXR_CHANNEL_RGB || decoded.channelKind == OPS_OPENEXR_CHANNEL_RGBA,
              decoded.dataWindowMinX == 0, decoded.dataWindowMinY == 0,
              decoded.width > 0, decoded.height > 0 else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("color-profile-requires-linear-rec709-float-rgba")
        }
        guard let linearRec709 = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("linear-rec709-colorspace")
        }
        let image = try makeOpaqueRGBXFloatImage(from: decoded, colorSpace: linearRec709)
        let (rowBytes, rowOverflow) = decoded.width.multipliedReportingOverflow(by: 4 * floatPixelBytes)
        let (outputBytes, outputOverflow) = rowBytes.multipliedReportingOverflow(by: decoded.height)
        guard !rowOverflow, !outputOverflow, rowBytes > 0, outputBytes > 0 else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }
        guard let destinationSpace = CGColorSpace(name: "kCGColorSpaceExtendedLinearDisplayP3" as CFString) else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("linear-display-p3-colorspace")
        }
        var converted = Data(count: outputBytes)
        // Quartz rejects a straight-alpha FLOAT bitmap context for this
        // extended-linear destination. Use an opaque RGBX carrier instead:
        // RGB is never premultiplied or discarded for A=0, and authored alpha
        // is restored from the authenticated source bytes below.
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
            .union(.floatComponents).union(.byteOrder32Little)
        let rendered = converted.withUnsafeMutableBytes { (rawBuffer: UnsafeMutableRawBufferPointer) -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(data: baseAddress,
                                           width: decoded.width, height: decoded.height,
                                           bitsPerComponent: 32,
                                           bytesPerRow: rowBytes, space: destinationSpace,
                                           bitmapInfo: bitmapInfo.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0,
                                           width: decoded.width, height: decoded.height))
            return true
        }
        guard rendered else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("linear-display-p3-conversion")
        }
        // Restore the source alpha after the opaque RGBX ColorSync conversion.
        // This keeps authored RGB independent of alpha, including A=0, while
        // preserving exact alpha values and the source row order.
        let restoredAlpha = converted.withUnsafeMutableBytes { rawBuffer -> Bool in
            let values = rawBuffer.bindMemory(to: Float.self)
            let sourceValues = decoded.rgbaData.withUnsafeBytes {
                $0.bindMemory(to: Float.self)
            }
            for index in stride(from: 0, to: values.count, by: 4) {
                let alpha = sourceValues[index + 3]
                guard alpha.isFinite else { return false }
                values[index + 3] = alpha
            }
            return true
        }
        guard restoredAlpha else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("linear-display-p3-invalid-alpha")
        }
        return converted
    }

    /// Creates an in-memory CGImage view over the authenticated decoded bytes.
    /// Only manifest-authorized profiles are accepted; no profile is guessed.
    public static func makeFloatImage(
        from decoded: RangeOpenEXRDecodedImage,
        sourceColorSpace: String
    ) throws -> CGImage {
        guard decoded.pixelBytes == halfPixelBytes || decoded.pixelBytes == floatPixelBytes,
              decoded.dataWindowMinX == 0, decoded.dataWindowMinY == 0,
              decoded.width > 0, decoded.height > 0,
              decoded.bytesPerRow > 0 else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("cgimage-requires-rgba-float-origin-zero")
        }
        let (rowPixels, rowOverflow) = decoded.width.multipliedReportingOverflow(by: 4)
        let (bytesPerRow, rowBytesOverflow) = rowPixels.multipliedReportingOverflow(by: decoded.pixelBytes)
        guard !rowOverflow, !rowBytesOverflow,
              bytesPerRow == decoded.bytesPerRow else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }
        let (expectedBytes, overflow) = bytesPerRow.multipliedReportingOverflow(by: decoded.height)
        guard !overflow, expectedBytes == decoded.rgbaData.count else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }
        // The CGImage provider below uses premultipliedLast, matching the
        // established float-image path. OpenEXR RGB/Y output is synthesized
        // with alpha=1; an RGBA environment with any other alpha is rejected
        // rather than silently changing unassociated RGB values.
        let opaque = decoded.rgbaData.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else { return false }
            for pixel in 0..<(decoded.width * decoded.height) {
                let alphaOffset = pixel * decoded.pixelBytes * 4 + decoded.pixelBytes * 3
                let alphaIsOne: Bool
                if decoded.pixelBytes == halfPixelBytes {
                    alphaIsOne = base.advanced(by: alphaOffset).loadUnaligned(as: UInt16.self) == 0x3c00
                } else {
                    alphaIsOne = base.advanced(by: alphaOffset).loadUnaligned(as: Float.self) == 1
                }
                if !alphaIsOne {
                    return false
                }
            }
            return true
        }
        guard opaque else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("cgimage-non-opaque-alpha")
        }
        let colorSpace: CGColorSpace
        switch sourceColorSpace.lowercased() {
        case "srgb":
            guard let resolved = CGColorSpace(name: CGColorSpace.sRGB) else {
                throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("cgimage-srgb-colorspace")
            }
            colorSpace = resolved
        case "non-color", "linear-non-color", "linear-srgb":
            guard let resolved = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
                throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("cgimage-linear-colorspace")
            }
            colorSpace = resolved
        default:
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("cgimage-unsupported-colorspace:\(sourceColorSpace)")
        }
        guard let provider = CGDataProvider(data: decoded.rgbaData as CFData),
              decoded.pixelBytes == halfPixelBytes || decoded.pixelBytes == floatPixelBytes else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("environment-image-provider")
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            .union(.floatComponents)
            .union(decoded.pixelBytes == halfPixelBytes ? .byteOrder16Little : .byteOrder32Little)
        guard let image = CGImage(width: decoded.width,
                                  height: decoded.height,
                                  bitsPerComponent: decoded.pixelBytes * 8,
                                  bitsPerPixel: decoded.pixelBytes * 32,
                                  bytesPerRow: bytesPerRow,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo,
                                  provider: provider,
                                  decode: nil,
                                  shouldInterpolate: false,
                                  intent: .defaultIntent),
              image.width == decoded.width, image.height == decoded.height else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("environment-image")
        }
        return image
    }

    private static func makeOpaqueRGBXFloatImage(
        from decoded: RangeOpenEXRDecodedImage,
        colorSpace: CGColorSpace
    ) throws -> CGImage {
        let (rowPixels, rowOverflow) = decoded.width.multipliedReportingOverflow(by: 4)
        let (bytesPerRow, rowBytesOverflow) = rowPixels.multipliedReportingOverflow(by: decoded.pixelBytes)
        guard !rowOverflow, !rowBytesOverflow, bytesPerRow == decoded.bytesPerRow else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }
        let (expectedBytes, overflow) = bytesPerRow.multipliedReportingOverflow(by: decoded.height)
        guard !overflow, expectedBytes == decoded.rgbaData.count else {
            throw RangeOpenEXRRuntimeError.outputSizeOverflow
        }
        var carrier = decoded.rgbaData
        carrier.withUnsafeMutableBytes { rawBuffer in
            let values = rawBuffer.bindMemory(to: Float.self)
            for index in stride(from: 0, to: values.count, by: 4) {
                values[index + 3] = 1.0
            }
        }
        guard let provider = CGDataProvider(data: carrier as CFData) else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("float-image-provider")
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
            .union(.floatComponents)
            .union(.byteOrder32Little)
        guard let image = CGImage(width: decoded.width,
                                  height: decoded.height,
                                  bitsPerComponent: decoded.pixelBytes * 8,
                                  bitsPerPixel: decoded.pixelBytes * 32,
                                  bytesPerRow: bytesPerRow,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo,
                                  provider: provider,
                                  decode: nil,
                                  shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("float-image-provider")
        }
        return image
    }
#endif
}
