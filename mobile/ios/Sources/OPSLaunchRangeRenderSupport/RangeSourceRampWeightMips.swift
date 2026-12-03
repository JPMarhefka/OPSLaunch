// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceRampWeightError: Error, Equatable, Sendable {
    case invalid(String)
    case unsupportedPlatform(requiredIOS: Int)
    case missingAuthority
}

public struct RangeSourceRampWeightMips: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let storage: String
    public let rowOrder: String
    public let interpretation: String
    public let mipRule: String
    public let quantization: String
    public let payloadByteCount: UInt32
    public let descriptorSHA256: String
    public let sourceBindingSHA256: String
    public let sourceContractSHA256: String
    public let levels: [RangeSuppliedMipLevel]
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, storage, rowOrder, interpretation, mipRule, quantization, payloadByteCount, descriptorSHA256, sourceBindingSHA256, sourceContractSHA256, levels }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        storage = try c.decode(String.self, forKey: .storage)
        rowOrder = try c.decode(String.self, forKey: .rowOrder)
        interpretation = try c.decode(String.self, forKey: .interpretation)
        mipRule = try c.decode(String.self, forKey: .mipRule)
        quantization = try c.decode(String.self, forKey: .quantization)
        payloadByteCount = try c.decode(UInt32.self, forKey: .payloadByteCount)
        descriptorSHA256 = try c.decode(String.self, forKey: .descriptorSHA256)
        sourceBindingSHA256 = try c.decode(String.self, forKey: .sourceBindingSHA256)
        sourceContractSHA256 = try c.decode(String.self, forKey: .sourceContractSHA256)
        levels = try c.decode([RangeSuppliedMipLevel].self, forKey: .levels)
    }
}

/// Separate scalar storage contract. Shape validation never grants source admission.
public enum RangeSourceRampWeightContract {
    public static let format = "application/x-native29-ramp-weight-r16f-mips"
    public static let payloadBytes: UInt32 = 11_184_810
    public static let descriptorLimit = 65_536
    static func require(_ value: Bool, _ reason: String) throws {
        if !value { throw RangeSourceRampWeightError.invalid(reason) }
    }
    static func hash(_ value: String) -> Bool { RangeSuppliedTextureContract.hash(value) }
    static func requirePlatform() throws {
#if os(iOS) || os(macOS)
        guard #available(iOS 18, macOS 15, *) else {
            throw RangeSourceRampWeightError.unsupportedPlatform(requiredIOS:18)
        }
#else
        throw RangeSourceRampWeightError.unsupportedPlatform(requiredIOS:18)
#endif
    }
    public static func validate(_ p: RangeSourceRampWeightMips) throws {
        try require(p.schemaVersion == 1 && p.storage == "r16FloatLE" && p.rowOrder == "bottomLeft" &&
            p.interpretation == "effectiveRampWeight" && p.mipRule == "boxUnquantizedFloat32IndependentHalfV1" &&
            p.quantization == "float32ToHalfRNTEV1" && p.payloadByteCount == payloadBytes &&
            [p.descriptorSHA256,p.sourceBindingSHA256,p.sourceContractSHA256].allSatisfy(hash), "scalar-policy")
        try require(p.levels.count == 12, "scalar-level-count")
        var offset: UInt64 = 0, width: UInt64 = 2048
        for (i,l) in p.levels.enumerated() {
            let (row,rowOverflow) = width.multipliedReportingOverflow(by:2)
            let (count,countOverflow) = row.multipliedReportingOverflow(by:width)
            let (end,endOverflow) = offset.addingReportingOverflow(count)
            try require(!rowOverflow && !countOverflow && !endOverflow && end <= UInt64(payloadBytes), "scalar-overflow")
            try require(l.level == UInt32(i) && UInt64(l.width) == width && UInt64(l.height) == width &&
                UInt64(l.offsetBytes) == offset && UInt64(l.bytesPerRow) == row && UInt64(l.byteCount) == count && hash(l.sha256), "scalar-level:\(i)")
            offset=end; width=max(1,width/2)
        }
        try require(offset == UInt64(payloadBytes), "scalar-total")
    }
    public static func validate(resource r: RangeBakedResource) throws {
        guard let p=r.sourceRampWeightMips else { throw RangeSourceRampWeightError.invalid("missing-scalar-policy") }
        try validate(p); _ = try relativeComponents(r.path)
        try require(!r.id.isEmpty && !r.residencyGroup.isEmpty && r.kind == .texture && hash(r.sha256) &&
            r.format == format && r.semantic == "effectiveRampWeight" && r.colorSpace == "Non-Color" &&
            r.width == 2048 && r.height == 2048 && r.mipLevels == 12 && r.channels == 1 &&
            r.estimatedDecodedBytes == Int64(payloadBytes) && r.triangleCount == 0 && r.submissionCount == 1 &&
            r.path.hasSuffix(".r16f") && r.dependencies.isEmpty && r.uvScale == nil &&
            r.textureDecode == nil && r.suppliedTextureMips == nil && r.scalarField == nil && r.turfSpatial == nil &&
            r.turfOperationFields == nil && r.auxiliaryUV0 == nil && r.roofFrame == nil && r.uvNames == nil && r.attributeContract == nil,
            "scalar-resource")
    }
    /// Capped, duplicate-aware and integer-lexical strict. Legacy whole-manifest
    /// decoding is deliberately not retroactively described by this guarantee.
    public static func decodeDescriptor(_ data: Data) throws -> RangeBakedResource {
        try require(data.count <= descriptorLimit, "descriptor-cap")
        var scanner=RangeRampIntegerJSON(data)
        let keys=try scanner.validate()
        let required:Set<String>=["id","kind","path","sha256","dependencies","residencyGroup","estimatedDecodedBytes",
            "triangleCount","submissionCount","width","height","mipLevels","channels","semantic","colorSpace","format","sourceRampWeightMips"]
        try require(keys == required, "descriptor-keys")
        let r=try JSONDecoder().decode(RangeBakedResource.self,from:data)
        try validate(resource:r);return r
    }
    static func relativeComponents(_ path: String) throws -> [String] {
        let parts=path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        try require(!path.isEmpty && path.utf8.count <= 4096 && !path.contains("\\") && !path.utf8.contains(0) &&
            parts.count <= 32 && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }, "relative-path")
        return parts
    }
    static func validateSamples(_ data: Data) throws {
        try require(data.count % 2 == 0, "scalar-half-length")
        try data.withUnsafeBytes { (raw:UnsafeRawBufferPointer) in
            for i in stride(from:0,to:raw.count,by:2) {
                let bits=UInt16(raw[i]) | (UInt16(raw[i+1]) << 8)
                let value=Float(Float16(bitPattern:bits))
                try require(value.isFinite && value >= -2e-5 && value <= 1.00002, "scalar-sample")
            }
        }
    }
    public static func validatePayload(_ data: Data, resource r: RangeBakedResource) throws {
        try validate(resource:r)
        try require(data.count == Int(payloadBytes) && RangeCanonicalWire.sha256Hex(data) == r.sha256, "scalar-payload")
        for l in r.sourceRampWeightMips!.levels {
            let bytes=data.subdata(in:Int(l.offsetBytes)..<Int(l.offsetBytes+l.byteCount))
            try require(RangeCanonicalWire.sha256Hex(bytes) == l.sha256, "scalar-mip-hash:\(l.level)")
            try validateSamples(bytes)
        }
    }
    public static func canonicalBytes(_ p: RangeSourceRampWeightMips?) throws -> Data {
        guard let p else { return Data() };try validate(p)
        var w=RangeFourImageWriter();try w.string("Native29SourceRampWeightMipsCanonicalV1");w.uint(p.schemaVersion)
        for s in [p.storage,p.rowOrder,p.interpretation,p.mipRule,p.quantization] { try w.string(s) }
        w.uint(p.payloadByteCount)
        for s in [p.descriptorSHA256,p.sourceBindingSHA256,p.sourceContractSHA256] { try w.string(s) }
        w.uint(UInt32(p.levels.count))
        for l in p.levels { for n in [l.level,l.width,l.height,l.offsetBytes,l.bytesPerRow,l.byteCount] { w.uint(n) };try w.string(l.sha256) }
        return w.data
    }
    public static func contentKey(for r: RangeBakedResource) throws -> RangeTextureContentKey {
        try validate(resource:r)
        let digest=RangeCanonicalWire.sha256Hex(try canonicalBytes(r.sourceRampWeightMips))
        return .init(imageSHA256:r.sha256,semantic:"effectiveRampWeight",decodeSemantic:"raw",pixelFormat:"r16Float",
            width:2048,height:2048,mipLevels:12,channels:1,usage:"sampled",
            decodeOptions:"sourceRampWeightMips=1;policySHA256=\(digest);format=\(format);container=r16f;colorSpace=Non-Color;rowOrder=bottomLeft;mipmaps=supplied;compression=none")
    }
}

/// Deliberately restricted JSON grammar for scalar descriptors and unsigned-bit
/// binding fixtures: objects, arrays, strings and UInt64 integer tokens only.
/// Limits apply before Foundation's typed decode; escaped duplicate keys collide.
struct RangeRampIntegerJSON {
    private let bytes:[UInt8]
    private var index=0
    init(_ data:Data) { bytes=Array(data) }
    mutating func validate() throws -> Set<String> {
        whitespace();let keys=try object(depth:0);whitespace()
        try need(index == bytes.count,"trailing-json");return keys
    }
    private func need(_ b:Bool,_ reason:String) throws { try RangeSourceRampWeightContract.require(b,reason) }
    private mutating func whitespace() { while index<bytes.count && [9,10,13,32].contains(bytes[index]) { index += 1 } }
    private mutating func take(_ c:UInt8) throws {
        whitespace();try need(index<bytes.count && bytes[index] == c,"json-token");index += 1
    }
    private mutating func string() throws -> String {
        whitespace();let start=index;try take(34)
        var closed=false
        while index<bytes.count {
            let c=bytes[index];index += 1
            if c == 34 { closed=true;break }
            if c == 92 { try need(index<bytes.count,"json-escape");index += 1 }
            else { try need(c>=32,"json-control") }
        }
        try need(closed,"json-string")
        return try JSONDecoder().decode(String.self,from:Data(bytes[start..<index]))
    }
    private mutating func object(depth:Int) throws -> Set<String> {
        try need(depth<=8,"json-depth");try take(123);whitespace();var keys=Set<String>()
        if index<bytes.count && bytes[index] == 125 { index += 1;return keys }
        while true {
            let key=try string();try need(keys.insert(key).inserted && keys.count<=64,"duplicate-or-key-cap")
            try take(58);try value(depth:depth+1);whitespace()
            if index<bytes.count && bytes[index] == 125 { index += 1;return keys }
            try take(44)
        }
    }
    private mutating func value(depth:Int) throws {
        whitespace();try need(depth<=8 && index<bytes.count,"json-value")
        switch bytes[index] {
        case 123: _=try object(depth:depth)
        case 91:
            index += 1;whitespace();var count=0
            if index<bytes.count && bytes[index] == 93 { index += 1;return }
            while true {
                count += 1;try need(count<=128,"json-array-cap");try value(depth:depth+1);whitespace()
                if index<bytes.count && bytes[index] == 93 { index += 1;break };try take(44)
            }
        case 34: _=try string()
        case 48...57:
            let start=index;var n:UInt64=0
            while index<bytes.count && (48...57).contains(bytes[index]) {
                let (a,o1)=n.multipliedReportingOverflow(by:10), (b,o2)=a.addingReportingOverflow(UInt64(bytes[index]-48))
                try need(!o1 && !o2,"json-integer-overflow");n=b;index += 1
            }
            try need(index-start==1 || bytes[start] != 48,"json-leading-zero")
            try need(index == bytes.count || [9,10,13,32,44,93,125].contains(bytes[index]),"json-integer-lexeme")
        default: throw RangeSourceRampWeightError.invalid("json-value-type")
        }
    }
}
