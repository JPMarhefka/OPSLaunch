// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSuppliedTextureError: Error, Equatable, Sendable {
    case invalid(String)
    case unsupportedPlatform(requiredIOS: Int)
}

public struct RangeSuppliedMipLevel: Codable, Equatable, Sendable {
    public let level, width, height, offsetBytes, bytesPerRow, byteCount: UInt32
    public let sha256: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case level, width, height, offsetBytes, bytesPerRow, byteCount, sha256 }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        level = try c.decode(UInt32.self, forKey: .level); width = try c.decode(UInt32.self, forKey: .width)
        height = try c.decode(UInt32.self, forKey: .height); offsetBytes = try c.decode(UInt32.self, forKey: .offsetBytes)
        bytesPerRow = try c.decode(UInt32.self, forKey: .bytesPerRow); byteCount = try c.decode(UInt32.self, forKey: .byteCount)
        sha256 = try c.decode(String.self, forKey: .sha256)
    }
}

public struct RangeSuppliedMipPreparation: Codable, Equatable, Sendable {
    public let sourceArraySHA256, sourceConfigSHA256, transform, rowConversion, quantization: String
    public let matrixBits: [UInt32]
    private enum CodingKeys: String, CodingKey, CaseIterable { case sourceArraySHA256, sourceConfigSHA256, transform, rowConversion, quantization, matrixBits }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        sourceArraySHA256 = try c.decode(String.self, forKey: .sourceArraySHA256)
        sourceConfigSHA256 = try c.decode(String.self, forKey: .sourceConfigSHA256)
        transform = try c.decode(String.self, forKey: .transform); rowConversion = try c.decode(String.self, forKey: .rowConversion)
        quantization = try c.decode(String.self, forKey: .quantization); matrixBits = try c.decode([UInt32].self, forKey: .matrixBits)
    }
}

/// Supplied numerical payloads have no encoded-image decoder or generated-mip policy.
/// This record describes bytes, not source/pair admission.
public struct RangeSuppliedTextureMips: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let storage, rowOrder, alphaMode, interpretation, mipRule: String
    public let preparation: RangeSuppliedMipPreparation
    public let levels: [RangeSuppliedMipLevel]
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, storage, rowOrder, alphaMode, interpretation, mipRule, preparation, levels }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        storage = try c.decode(String.self, forKey: .storage); rowOrder = try c.decode(String.self, forKey: .rowOrder)
        alphaMode = try c.decode(String.self, forKey: .alphaMode); interpretation = try c.decode(String.self, forKey: .interpretation)
        mipRule = try c.decode(String.self, forKey: .mipRule); preparation = try c.decode(RangeSuppliedMipPreparation.self, forKey: .preparation)
        levels = try c.decode([RangeSuppliedMipLevel].self, forKey: .levels)
    }
}

struct RangeFourImageWriter {
    var data = Data()
    mutating func uint(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    mutating func string(_ s: String) throws {
        guard let n = UInt32(exactly: s.utf8.count) else { throw RangeSuppliedTextureError.invalid("canonical-length") }
        uint(n); data.append(contentsOf: s.utf8)
    }
    mutating func bytes(_ bytes: Data) throws {
        guard let n = UInt32(exactly: bytes.count) else { throw RangeSuppliedTextureError.invalid("canonical-bytes-length") }
        uint(n); data.append(bytes)
    }
}

public enum RangeSuppliedTextureContract {
    public static let format = "application/x-native29-rgba16f-mips"
    public static let p3MatrixBits: [UInt32] = [1062374622,1043713162,846934414,1023932063,1064796310,3004016349,1015804119,1033127196,1063851989]
    static func require(_ b: Bool, _ why: String) throws { if !b { throw RangeSuppliedTextureError.invalid(why) } }
    static func hash(_ s: String) -> Bool { s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    public static func requirePlatform(iOSMajorVersion: Int) throws {
        guard iOSMajorVersion >= 18 else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
    }
    @discardableResult public static func validate(_ p: RangeSuppliedTextureMips) throws -> UInt32 {
        try require(p.schemaVersion == 1 && p.storage == "rgba16FloatLE" && p.rowOrder == "topDown" && p.alphaMode == "one" && p.mipRule == "boxFloat32HalfV1", "supplied-policy")
        let c = p.preparation, color = p.interpretation == "linearDisplayP3D65"
        try require(color || p.interpretation == "sourceNonColorRGB", "supplied-interpretation")
        try require(hash(c.sourceArraySHA256) && hash(c.sourceConfigSHA256) && c.rowConversion == "bottomUpToTopDownV1" && c.quantization == "float32ToHalfRNTEV1", "supplied-preparation")
        try require(c.transform == (color ? "linearRec709ToDisplayP3SourceConfigV1" : "identityRGBV1") && c.matrixBits == (color ? p3MatrixBits : []), "supplied-transform")
        guard let first = p.levels.first else { throw RangeSuppliedTextureError.invalid("supplied-empty-levels") }
        try require(first.width > 0 && first.height > 0 && first.width <= 8192 && first.height <= 8192, "supplied-dimensions")
        let count = try RangeTextureDecodeContract.fullMipCount(width: Int(first.width), height: Int(first.height))
        try require(p.levels.count == count, "supplied-level-count")
        var offset: UInt64 = 0, w = UInt64(first.width), h = UInt64(first.height)
        for (i,l) in p.levels.enumerated() {
            let row = w*8, bytes = row*h
            try require(l.level == UInt32(i) && UInt64(l.width) == w && UInt64(l.height) == h && UInt64(l.offsetBytes) == offset && UInt64(l.bytesPerRow) == row && UInt64(l.byteCount) == bytes && hash(l.sha256), "supplied-level-layout:\(i)")
            offset += bytes; try require(offset <= UInt64(UInt32.max), "supplied-length-overflow")
            w = max(1,w/2); h = max(1,h/2)
        }
        return UInt32(offset)
    }
    public static func validate(resource r: RangeBakedResource) throws {
        guard let p = r.suppliedTextureMips else { return }
        let bytes = try validate(p), first = p.levels[0], color = p.interpretation == "linearDisplayP3D65"
        try require(r.textureDecode == nil && r.kind == .texture && hash(r.sha256) && r.format == format && r.path.hasSuffix(".rgba16f") && r.channels == 4 && r.width == Int(first.width) && r.height == Int(first.height) && r.mipLevels == p.levels.count && r.estimatedDecodedBytes >= Int64(bytes) && r.dependencies.isEmpty && r.uvScale == nil, "supplied-resource")
        try require(r.semantic == (color ? "baseColor" : "raw") && r.colorSpace == (color ? "Linear Display P3 D65" : "Non-Color"), "supplied-resource-interpretation")
    }
    public static func validatePayload(_ data: Data, resource: RangeBakedResource) throws {
        try validate(resource: resource)
        guard let p = resource.suppliedTextureMips else { throw RangeSuppliedTextureError.invalid("missing-supplied-policy") }
        try require(data.count == Int(try validate(p)) && RangeCanonicalWire.sha256Hex(data) == resource.sha256, "supplied-payload")
        for l in p.levels {
            let bytes = data.subdata(in: Int(l.offsetBytes)..<Int(l.offsetBytes+l.byteCount))
            try require(RangeCanonicalWire.sha256Hex(bytes) == l.sha256, "supplied-mip-hash:\(l.level)")
            try bytes.withUnsafeBytes { raw in
                for i in stride(from: 0, to: raw.count, by: 2) {
                    let bits = UInt16(raw[i]) | (UInt16(raw[i+1]) << 8)
                    try require((bits & 0x7c00) != 0x7c00, "supplied-nonfinite")
                    if i%8 == 6 { try require(bits == 0x3c00, "supplied-alpha") }
                }
            }
        }
    }
    /// The same guard precedes the actual app file-read closure on iOS17.
    public static func readPayload(resource: RangeBakedResource, iOSMajorVersion: Int,
                                   readBytes: () throws -> Data) throws -> Data {
        try requirePlatform(iOSMajorVersion: iOSMajorVersion)
        try validate(resource: resource)
        let data = try readBytes()
        try validatePayload(data, resource: resource)
        return data
    }
    public static func validateImportedTexture(_ resource: RangeBakedResource, width: Int, height: Int,
                                              mipLevels: Int, pixelFormat: String, semantic: String) throws {
        try validate(resource: resource)
        guard let p = resource.suppliedTextureMips else { throw RangeSuppliedTextureError.invalid("missing-supplied-policy") }
        let color = p.interpretation == "linearDisplayP3D65"
        try require(resource.width == width && resource.height == height && resource.mipLevels == mipLevels &&
            pixelFormat == "rgba16Float" && (color ? ["color", "hdrColor"].contains(semantic) : semantic == "raw"), "supplied-native-layout")
    }
    public static func contentKey(for r: RangeBakedResource) throws -> RangeTextureContentKey {
        try validate(resource: r)
        guard let p = r.suppliedTextureMips else { throw RangeSuppliedTextureError.invalid("missing-supplied-policy") }
        let color = p.interpretation == "linearDisplayP3D65"
        let digest = RangeCanonicalWire.sha256Hex(try canonicalBytes(p))
        return RangeTextureContentKey(imageSHA256: r.sha256, semantic: r.semantic!,
            decodeSemantic: color ? "color" : "raw", pixelFormat: "rgba16Float",
            width: r.width!, height: r.height!, mipLevels: r.mipLevels!, channels: 4,
            usage: "sampled", decodeOptions: "suppliedTextureMips=1;policySHA256=\(digest);format=\(r.format!);container=rgba16f;colorSpace=\(r.colorSpace!);mipmaps=supplied;compression=none")
    }
    /// Nil adds zero bytes. All fields are encoded in documented order, never JSON order.
    public static func canonicalBytes(_ p: RangeSuppliedTextureMips?) throws -> Data {
        guard let p else { return Data() }; _ = try validate(p)
        var w = RangeFourImageWriter(); try w.string("Native29SuppliedTextureMipsCanonicalV1"); w.uint(p.schemaVersion)
        for s in [p.storage,p.rowOrder,p.alphaMode,p.interpretation,p.mipRule] { try w.string(s) }
        let c = p.preparation
        for s in [c.sourceArraySHA256,c.sourceConfigSHA256,c.transform,c.rowConversion,c.quantization] { try w.string(s) }
        w.uint(UInt32(c.matrixBits.count)); c.matrixBits.forEach { w.uint($0) }; w.uint(UInt32(p.levels.count))
        for l in p.levels { for v in [l.level,l.width,l.height,l.offsetBytes,l.bytesPerRow,l.byteCount] { w.uint(v) }; try w.string(l.sha256) }
        return w.data
    }
}
