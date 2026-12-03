// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public extension RangeTextureContentKey {
    var canonicalDigest: String {
        // This supplements only new optional-policy identities. Legacy keys
        // and their historical serialized fields remain unchanged.
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return RangeCanonicalWire.sha256Hex(try! encoder.encode(self))
    }
}

/// Explicit image import policy. Absence retains the original loader and key.
public struct RangeTextureDecodePolicy: Codable, Equatable, Hashable, Sendable {
    public enum Compression: String, Codable, Sendable { case none }
    public enum Mipmaps: String, Codable, Sendable { case allocateAndGenerateAll }
    public let schemaVersion: UInt32
    public let compression: Compression
    public let mipmaps: Mipmaps
    public init() { schemaVersion = 1; compression = .none; mipmaps = .allocateAndGenerateAll }
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, compression, mipmaps }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        compression = try c.decode(Compression.self, forKey: .compression)
        mipmaps = try c.decode(Mipmaps.self, forKey: .mipmaps)
        guard schemaVersion == 1 else { throw RangeSourceImageGradeError.invalid("texture-decode-version") }
    }
    public var identity: String { "textureDecode=1;compression=none;mipmaps=allocateAndGenerateAll" }
}

public extension RangeTextureDecodeContract {
    static func containerExtension(for resource: RangeBakedResource) -> String {
        resource.path.split(separator: ".").last.map(String.init)?.lowercased() ?? "unknown"
    }
    static func resolvedFormat(for resource: RangeBakedResource) -> String {
        resource.format?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            ?? "image/\(containerExtension(for: resource))"
    }
    /// Shared production identity. Optional overrides are only for the existing
    /// separately pinned DEBUG texture pilot, never supplied by a manifest.
    static func contentKey(for resource: RangeBakedResource,
                           imageSHA256Override: String? = nil,
                           compiledDecodeSuffix: String = "") throws -> RangeTextureContentKey {
        if resource.sourceRampWeightMips != nil {
            guard imageSHA256Override == nil, compiledDecodeSuffix.isEmpty else {
                throw RangeSourceRampWeightError.invalid("scalar-key-override")
            }
            return try RangeSourceRampWeightContract.contentKey(for:resource)
        }
        if resource.suppliedTextureMips != nil {
            // Supplied numerical payloads never use encoded-image options or
            // the existing DEBUG encoded-image override namespace.
            guard imageSHA256Override == nil, compiledDecodeSuffix.isEmpty else {
                throw RangeSuppliedTextureError.invalid("supplied-key-override")
            }
            return try RangeSuppliedTextureContract.contentKey(for: resource)
        }
        guard resource.kind == .texture,
              let semantic = resource.semantic.flatMap(canonicalSemantic),
              let decodeSemantic = runtimeDecodeSemantic(for: semantic, colorSpace: resource.colorSpace) else {
            throw RangeSourceImageGradeError.invalid("texture-semantic:\(resource.id)")
        }
        try validateExplicitPolicy(resource)
        let mips = resource.mipLevels ?? 1
        var options = "mipmaps=\(mips > 1 ? "allocateAndGenerateAll" : "none");colorSpace=\(resource.colorSpace?.lowercased() ?? "unknown");container=\(containerExtension(for: resource))"
        options += compiledDecodeSuffix
        if resource.width == nil || resource.height == nil { options += ";logical=\(resource.id)" }
        if let policy = resource.textureDecode { options += ";\(policy.identity)" }
        return RangeTextureContentKey(imageSHA256: imageSHA256Override ?? resource.sha256,
            semantic: semantic, decodeSemantic: decodeSemantic, pixelFormat: resolvedFormat(for: resource),
            width: resource.width ?? 0, height: resource.height ?? 0, mipLevels: mips,
            channels: resource.channels ?? 4, usage: "sampled", decodeOptions: options)
    }

    static func fullMipCount(width: Int, height: Int) throws -> Int {
        guard width > 0, height > 0 else { throw RangeSourceImageGradeError.invalid("texture-dimensions") }
        return Int.bitWidth - max(width, height).leadingZeroBitCount
    }

    /// Logical RGBA8 texel payload only; not an Apple/GPU allocation measurement.
    static func logicalRGBA8MipPayload(width: Int, height: Int) throws -> Int64 {
        _ = try fullMipCount(width: width, height: height)
        var w = Int64(width), h = Int64(height), total: Int64 = 0
        while true {
            let (pixels, a) = w.multipliedReportingOverflow(by: h)
            let (bytes, b) = pixels.multipliedReportingOverflow(by: 4)
            let (next, c) = total.addingReportingOverflow(bytes)
            guard !a, !b, !c else { throw RangeSourceImageGradeError.invalid("texture-payload-overflow") }
            total = next
            if w == 1 && h == 1 { return total }
            w = max(1, w / 2); h = max(1, h / 2)
        }
    }

    static func validateExplicitPolicy(_ resource: RangeBakedResource) throws {
        guard let policy = resource.textureDecode else { return }
        let ext = containerExtension(for: resource), format = resolvedFormat(for: resource)
        // V1's measured full-RGB path covers Non-Color PNG/JPEG normal/raw
        // images. Numerical payloads and scalar or color imports keep their
        // existing routes until their own explicit policy is supported.
        guard policy.schemaVersion == 1, resource.kind == .texture,
              ["normal", "raw"].contains(resource.semantic.flatMap(canonicalSemantic) ?? ""),
              resource.colorSpace == "Non-Color", ["png", "jpg", "jpeg"].contains(ext),
              (ext == "png" ? format == "image/png" : ["image/jpg", "image/jpeg"].contains(format)),
              let width = resource.width, let height = resource.height,
              let channels = resource.channels, (3...4).contains(channels),
              resource.mipLevels == (try fullMipCount(width: width, height: height)),
              resource.estimatedDecodedBytes >= (try logicalRGBA8MipPayload(width: width, height: height)) else {
            throw RangeSourceImageGradeError.invalid("texture-decode-policy:\(resource.id)")
        }
    }

    /// Called on the actual native handle before it can enter the lease cache.
    /// PNG/JPEG source channel declarations need not equal native RGBA storage.
    static func validateImportedTexture(_ resource: RangeBakedResource,
                                       width: Int, height: Int, mipLevels: Int, pixelFormat: String) throws {
        guard resource.textureDecode != nil else { return }
        try validateExplicitPolicy(resource)
        guard resource.width == width, resource.height == height, resource.mipLevels == mipLevels,
              pixelFormat == "rgba8Unorm" else {
            throw RangeSourceImageGradeError.invalid("texture-native-layout:\(resource.id)")
        }
    }
}
