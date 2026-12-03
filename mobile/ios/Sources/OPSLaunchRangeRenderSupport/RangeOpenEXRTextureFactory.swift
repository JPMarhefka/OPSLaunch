// SPDX-License-Identifier: AGPL-3.0-or-later

#if canImport(RealityKit)
import Foundation
import CoreGraphics
import Metal
import RealityKit

/// Errors from the shared source-preserving EXR-to-RealityKit factory.
public enum RangeOpenEXRTextureFactoryError: Error, Equatable, LocalizedError, Sendable {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(reason): return "OpenEXR texture factory rejected the resource: \(reason)"
        }
    }
}

/// The one production EXR texture factory. Both the app loader and the
/// simulator fidelity probe call this implementation; callers provide the
/// already-authoritative semantic selected by the manifest loader.
@MainActor
@available(iOS 18.0, macOS 15.0, *)
public enum RangeOpenEXRTextureFactory {
    public static func makeTexture(resource: RangeBakedResource,
                                   semantic: TextureResource.Semantic?,
                                   transportPolicy: RangeOpenEXRTextureTransportPolicy = .semanticImportV1,
                                   verifiedData: Data) async throws -> TextureResource {
        try Task.checkCancellation()
        let metadata: RangeOpenEXRMetadata
        do {
            metadata = try RangeOpenEXRRuntime.inspectMetadata(data: verifiedData)
        } catch {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metadata:\(resource.id):\(error)")
        }
        let decoded = try await RangeOpenEXRRuntime.decodeOffMain(data: verifiedData)
        try Task.checkCancellation()
        guard metadata.width == decoded.width,
              metadata.height == decoded.height,
              metadata.dataWindowMinX == decoded.dataWindowMinX,
              metadata.dataWindowMinY == decoded.dataWindowMinY,
              metadata.pixelBytes == decoded.pixelBytes,
              metadata.channelKind == decoded.channelKind,
              metadata.compression == decoded.compression else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metadata-decode-mismatch:\(resource.id)")
        }
        guard decoded.dataWindowMinX == 0, decoded.dataWindowMinY == 0,
              decoded.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes ||
              decoded.pixelBytes == RangeOpenEXRRuntime.floatPixelBytes else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-layout:\(resource.id)")
        }
        if let declaredWidth = resource.width, decoded.width != declaredWidth {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-width:\(resource.id)")
        }
        if let declaredHeight = resource.height, decoded.height != declaredHeight {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-height:\(resource.id)")
        }
        if let declaredChannels = resource.channels {
            // A manifest count of four describes constructed RGBA storage for
            // RGB/Y source bytes. Other declarations are source-native and
            // must match the authenticated Core channel policy.
            guard declaredChannels == 4 || declaredChannels == Int(decoded.channelKind) else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-channels:\(resource.id)")
            }
        }
        let (rowChannels, rowOverflow) = decoded.width.multipliedReportingOverflow(by: 4)
        let (bytesPerRow, byteOverflow) = rowChannels.multipliedReportingOverflow(by: decoded.pixelBytes)
        guard !rowOverflow, !byteOverflow, bytesPerRow == decoded.bytesPerRow else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-row-stride:\(resource.id)")
        }
        let pixelFormat: MTLPixelFormat = decoded.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes
            ? .rgba16Float : .rgba32Float
        try Task.checkCancellation()
        let mipCount = resource.mipLevels ?? 1
        guard mipCount > 0 else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-mip-levels:\(resource.id)")
        }
        var maximumMipCount = 1
        var maximumDimension = max(decoded.width, decoded.height)
        while maximumDimension > 1 {
            maximumDimension >>= 1
            maximumMipCount += 1
        }
        guard mipCount <= maximumMipCount else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-mip-levels-unsupported:\(resource.id)")
        }

        // The raw XYZ route is not a generic replacement for RealityKit's
        // normal semantic.  It is admitted only for a manifest-derived
        // custom-consumer decision. Both HALF and FLOAT normals use the
        // exact native RGBA payload because the proven shader samples only
        // authored XYZ; alpha remains present but is not part of the normal
        // operation. Generic/mixed/unknown normal consumers never receive
        // this policy and therefore remain on the semantic path.
        let useRawXYZCustomNormal: Bool
        let useRawScalar: Bool
        let useRawRedScalar: Bool
        let useManagedLinearRec709Color: Bool
        switch transportPolicy {
        case .semanticImportV1:
            useRawXYZCustomNormal = false
            useRawScalar = false
            useRawRedScalar = false
            useManagedLinearRec709Color = false
        case .rawXYZCustomNormalV1:
            guard semantic == .some(.normal),
                  resource.kind == .texture,
                  URL(fileURLWithPath: resource.path).pathExtension.lowercased() == "exr",
                  resource.semantic.flatMap(RangeTextureDecodeContract.canonicalSemantic) == "normal",
                  RangeOpenEXRTransportPolicyResolver.isNonColor(resource.colorSpace),
                  decoded.channelKind == 3 || decoded.channelKind == 4 else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-raw-xyz-policy:\(resource.id)")
            }
            guard transportPolicy.nativeRGBAFormatName(pixelBytes: decoded.pixelBytes) != nil else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-raw-xyz-format:\(resource.id)")
            }
            useRawXYZCustomNormal = true
            useRawScalar = false
            useRawRedScalar = false
            useManagedLinearRec709Color = false
        case .rawScalarV1:
            guard semantic == .some(.scalar),
                  resource.kind == .texture,
                  URL(fileURLWithPath: resource.path).pathExtension.lowercased() == "exr",
                  RangeOpenEXRTransportPolicyResolver.isNonColor(resource.colorSpace),
                  decoded.channelKind == RangeOpenEXRRuntime.yChannelKind ||
                  decoded.channelKind == RangeOpenEXRRuntime.rgbChannelKind ||
                  decoded.channelKind == RangeOpenEXRRuntime.rgbaChannelKind else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-raw-scalar-policy:\(resource.id)")
            }
            useRawXYZCustomNormal = false
            useRawRedScalar = false
            guard transportPolicy.nativeRGBAFormatName(pixelBytes: decoded.pixelBytes) != nil else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-raw-scalar-format:\(resource.id)")
            }
            useRawScalar = true
            useManagedLinearRec709Color = false
        case .rawRedScalarV1:
            guard semantic == .some(.scalar),
                  resource.kind == .texture,
                  URL(fileURLWithPath: resource.path).pathExtension.lowercased() == "exr",
                  RangeOpenEXRTransportPolicyResolver.isNonColor(resource.colorSpace),
                  decoded.channelKind == RangeOpenEXRRuntime.yChannelKind ||
                  decoded.channelKind == RangeOpenEXRRuntime.rgbChannelKind ||
                  decoded.channelKind == RangeOpenEXRRuntime.rgbaChannelKind else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-raw-red-scalar-policy:\(resource.id)")
            }
            guard transportPolicy.nativeRedFormatName(pixelBytes: decoded.pixelBytes) != nil else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-raw-red-scalar-format:\(resource.id)")
            }
            useRawXYZCustomNormal = false
            useRawScalar = false
            useRawRedScalar = true
            useManagedLinearRec709Color = false
        case .managedLinearRec709ColorV1:
            guard semantic == .some(.color),
                  resource.kind == .texture,
                  URL(fileURLWithPath: resource.path).pathExtension.lowercased() == "exr",
                  resource.colorSpace?.lowercased() == "srgb",
                  metadata.colorInteropID == "lin_rec709_scene",
                  decoded.pixelBytes == RangeOpenEXRRuntime.floatPixelBytes,
                  decoded.channelKind == RangeOpenEXRRuntime.rgbChannelKind ||
                  decoded.channelKind == RangeOpenEXRRuntime.rgbaChannelKind else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-managed-color-policy:\(resource.id)")
            }
            useRawXYZCustomNormal = false
            useRawScalar = false
            useRawRedScalar = false
            useManagedLinearRec709Color = true
        }

        // RealityKit's image initializer is the only public native-data path
        // that accepts the established semantic/compression options. Use it
        // only for source-authorized semantic/profile pairs, and validate its
        // resulting precision and mip contract below. Raw numerical resources
        // stay on the exact raw-contents path because Format.color/normal
        // would invent P3 primaries or reinterpret authored XYZ channels.
        switch semantic {
        case .some(.normal), .some(.scalar), .some(.color), .some(.hdrColor):
            if useRawXYZCustomNormal || useRawScalar || useRawRedScalar {
                break
            }
            if useManagedLinearRec709Color {
                let converted: Data
                do {
                    converted = try await RangeOpenEXRRuntime.makeLinearDisplayP3RGBA32FloatData(
                        from: decoded, colorInteropID: metadata.colorInteropID)
                } catch {
                    throw RangeOpenEXRTextureFactoryError.invalid("exr-managed-color-conversion:\(resource.id):\(error)")
                }
                let mipData: [Data]
                if mipCount == 1 {
                    mipData = [converted]
                } else {
                    mipData = try await RangeOpenEXRMetalMipBuilder.generate(
                        data: converted,
                        width: decoded.width,
                        height: decoded.height,
                        pixelFormat: .rgba32Float,
                        mipCount: mipCount)
                }
                try Task.checkCancellation()
                let mipLevels = mipData.enumerated().map { level, data in
                    let levelWidth = max(1, decoded.width >> level)
                    return TextureResource.Contents.MipmapLevel.mip(
                        data: data, bytesPerRow: levelWidth * 16)
                }
                do {
                    let texture = try await TextureResource(
                        dimensions: .dimensions(width: decoded.width, height: decoded.height),
                        format: .color(.displayP3, pixelFormat: .rgba32Float),
                        contents: TextureResource.Contents(mipmapLevels: mipLevels))
                    try Task.checkCancellation()
                    guard texture.width == decoded.width,
                          texture.height == decoded.height,
                          texture.mipmapLevelCount == mipCount,
                          texture.pixelFormat == .rgba32Float else {
                        throw RangeOpenEXRTextureFactoryError.invalid("exr-managed-color-layout:\(resource.id)")
                    }
                    return texture
                } catch let error as RangeOpenEXRTextureFactoryError {
                    throw error
                } catch {
                    throw RangeOpenEXRTextureFactoryError.invalid("exr-managed-color-create:\(resource.id):\(error)")
                }
            }
            guard let sourceColorSpace = resource.colorSpace else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-semantic-colorspace:\(resource.id)")
            }
            let image: CGImage
            do {
                image = try RangeOpenEXRRuntime.makeFloatImage(
                    from: decoded, sourceColorSpace: sourceColorSpace)
            } catch {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-cgimage:\(resource.id):\(error)")
            }
            let mipmapsMode: TextureResource.MipmapsMode = mipCount > 1
                ? .allocateAndGenerateAll : .none
            let options = TextureResource.CreateOptions(
                semantic: semantic, compression: .none, mipmapsMode: mipmapsMode)
            try Task.checkCancellation()
            let texture = try await TextureResource(
                image: image, withName: resource.id, options: options)
            try Task.checkCancellation()
            guard texture.width == decoded.width,
                  texture.height == decoded.height,
                  texture.mipmapLevelCount == mipCount,
                  texture.pixelFormat == pixelFormat,
                  texture.semantic == semantic else {
                throw RangeOpenEXRTextureFactoryError.invalid(
                    "exr-cgimage-layout:\(resource.id):actual=\(texture.width)x\(texture.height)/mips\(texture.mipmapLevelCount)/format\(texture.pixelFormat)/semantic\(String(describing: texture.semantic));expected=\(decoded.width)x\(decoded.height)/mips\(mipCount)/format\(pixelFormat)/semantic\(String(describing: semantic))")
            }
            return texture
        case nil, .some(.raw):
            break
        @unknown default:
            throw RangeOpenEXRTextureFactoryError.invalid("exr-semantic-unsupported:\(resource.id)")
        }
        let nativePixelFormat: MTLPixelFormat = useRawRedScalar
            ? (decoded.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes ? .r16Float : .r32Float)
            : pixelFormat
        let nativeBytesPerPixel = useRawRedScalar ? decoded.pixelBytes : 4 * decoded.pixelBytes
        let format = TextureResource.Format.raw(pixelFormat: nativePixelFormat)
        let mipData: [Data]
        if useRawRedScalar {
            mipData = try await makeRawRedMipData(
                decoded: decoded, mipCount: mipCount, resourceID: resource.id)
        } else if mipCount == 1 {
            mipData = [decoded.rgbaData]
        } else {
            mipData = try await RangeOpenEXRMetalMipBuilder.generate(
                data: decoded.rgbaData,
                width: decoded.width,
                height: decoded.height,
                pixelFormat: pixelFormat,
                mipCount: mipCount)
        }
        try Task.checkCancellation()
        let mipLevels = mipData.enumerated().map { level, data in
            let levelWidth = max(1, decoded.width >> level)
            return TextureResource.Contents.MipmapLevel.mip(
                data: data, bytesPerRow: levelWidth * nativeBytesPerPixel)
        }
        let texture: TextureResource
        do {
            texture = try await TextureResource(
                dimensions: .dimensions(width: decoded.width, height: decoded.height),
                format: format,
                contents: TextureResource.Contents(mipmapLevels: mipLevels))
        } catch {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-native-create:\(resource.id):\(error)")
        }
        try Task.checkCancellation()
        guard texture.width == decoded.width,
              texture.height == decoded.height,
              texture.mipmapLevelCount == mipCount,
              texture.pixelFormat == nativePixelFormat else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-native-layout:\(resource.id)")
        }
        return texture
    }

    /// Generates the established RGBA mip chain first, then compacts only the
    /// authored red bytes in a short-lived helper. Returning compact levels
    /// rather than the temporary RGBA array keeps the large intermediate out
    /// of the RealityKit upload scope.
    private static func makeRawRedMipData(
        decoded: RangeOpenEXRDecodedImage,
        mipCount: Int,
        resourceID: String
    ) async throws -> [Data] {
        if mipCount == 1 {
            return [try RangeOpenEXRRuntime.compactRedMipData(
                decoded.rgbaData,
                width: decoded.width,
                height: decoded.height,
                pixelBytes: decoded.pixelBytes)]
        }
        let rgbaMips = try await RangeOpenEXRMetalMipBuilder.generate(
            data: decoded.rgbaData,
            width: decoded.width,
            height: decoded.height,
            pixelFormat: decoded.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes
                ? .rgba16Float : .rgba32Float,
            mipCount: mipCount)
        var compactMips: [Data] = []
        compactMips.reserveCapacity(mipCount)
        for (level, rgbaMip) in rgbaMips.enumerated() {
            try Task.checkCancellation()
            let levelWidth = max(1, decoded.width >> level)
            let levelHeight = max(1, decoded.height >> level)
            do {
                compactMips.append(try RangeOpenEXRRuntime.compactRedMipData(
                    rgbaMip,
                    width: levelWidth,
                    height: levelHeight,
                    pixelBytes: decoded.pixelBytes))
            } catch {
                throw RangeOpenEXRTextureFactoryError.invalid(
                    "exr-raw-red-mip:\(resourceID):\(error)")
            }
        }
        return compactMips
    }

}

/// Metal mip generation/readback is deliberately outside the main actor. The
/// public RealityKit resource construction remains on the factory actor, but
/// large FLOAT/half-float levels must not synchronously occupy the UI actor.
// Internal rather than private so the tiny macOS Metal parity tests can call
// the exact production builder. This is not a shipped API.
enum RangeOpenEXRMetalMipBuilder {
    static func generate(data: Data,
                         width: Int,
                         height: Int,
                         pixelFormat: MTLPixelFormat,
                         mipCount: Int) async throws -> [Data] {
        let worker = Task.detached(priority: .userInitiated) {
            try await build(data: data,
                            width: width,
                            height: height,
                            pixelFormat: pixelFormat,
                            mipCount: mipCount)
        }
        return try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: {
            worker.cancel()
        })
    }

    private static func build(data: Data,
                              width: Int,
                              height: Int,
                              pixelFormat: MTLPixelFormat,
                              mipCount: Int) async throws -> [Data] {
        try Task.checkCancellation()
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-device")
        }
        let bytesPerPixel = pixelFormatBytes(pixelFormat)
        guard bytesPerPixel > 0 else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-format")
        }
        let (sourceRowBytes, sourceRowOverflow) = width.multipliedReportingOverflow(by: bytesPerPixel)
        let (sourceBytes, sourceBytesOverflow) = sourceRowBytes.multipliedReportingOverflow(by: height)
        guard !sourceRowOverflow, !sourceBytesOverflow, sourceBytes == data.count else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-source-size")
        }
        try Task.checkCancellation()
        // A shared texture is both the CPU upload/readback surface and the
        // GPU mip-generation surface. The old path retained a private source,
        // a staging buffer, a second shared texture, and a full-chain blit;
        // those copies were temporary and did not change the output contract.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: true)
        descriptor.mipmapLevelCount = mipCount
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let source = device.makeTexture(descriptor: descriptor) else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-source")
        }
        try Task.checkCancellation()
        guard !data.isEmpty else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-upload")
        }
        data.withUnsafeBytes { raw in
            source.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: sourceRowBytes)
        }
        guard let mipmapCommand = queue.makeCommandBuffer(),
              let mipmapEncoder = mipmapCommand.makeBlitCommandEncoder() else {
            throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-mipmap")
        }
        mipmapEncoder.generateMipmaps(for: source)
        mipmapEncoder.endEncoding()
        try await waitForCompletion(mipmapCommand)
        try Task.checkCancellation()

        // The level-zero bytes are the authenticated decoded payload. Keep
        // them directly instead of reading the same bytes back from Metal.
        var result: [Data] = [data]
        result.reserveCapacity(mipCount)
        if mipCount > 1 {
            for level in 1..<mipCount {
            try Task.checkCancellation()
            let levelWidth = max(1, width >> level)
            let levelHeight = max(1, height >> level)
            let (rowBytes, rowOverflow) = levelWidth.multipliedReportingOverflow(by: bytesPerPixel)
            let (levelBytes, levelOverflow) = rowBytes.multipliedReportingOverflow(by: levelHeight)
            guard !rowOverflow, !levelOverflow else {
                throw RangeOpenEXRTextureFactoryError.invalid("exr-metal-level-size")
            }
            var bytes = Data(count: levelBytes)
            bytes.withUnsafeMutableBytes { raw in
                source.getBytes(raw.baseAddress!, bytesPerRow: rowBytes,
                                  from: MTLRegionMake2D(0, 0, levelWidth, levelHeight),
                                  mipmapLevel: level)
            }
            result.append(bytes)
            }
        }
        return result
    }

    private static func pixelFormatBytes(_ format: MTLPixelFormat) -> Int {
        switch format {
        case .rgba16Float: return 8
        case .rgba32Float: return 16
        default: return 0
        }
    }

    private static func waitForCompletion(_ commandBuffer: MTLCommandBuffer) async throws {
        try Task.checkCancellation()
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
        try Task.checkCancellation()
    }
}
#endif
