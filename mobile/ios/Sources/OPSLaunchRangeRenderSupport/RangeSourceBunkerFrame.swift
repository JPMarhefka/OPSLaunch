// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceBunkerError: Error, Equatable, Sendable {
    case invalid(String)
    case missingAuthority
    case authorityMismatch(String)
    case missingLease(String)
}

/// These source identities are correspondence metadata, not an admission token.
public struct RangeSourceBunkerFrameIdentity: Codable, Equatable, Sendable {
    public let sourceJoinSHA256, sourceFrameSHA256, generatedSHA256: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case sourceJoinSHA256, sourceFrameSHA256, generatedSHA256 }
    public init(sourceJoinSHA256: String, sourceFrameSHA256: String, generatedSHA256: String) {
        self.sourceJoinSHA256=sourceJoinSHA256; self.sourceFrameSHA256=sourceFrameSHA256; self.generatedSHA256=generatedSHA256
    }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        self.init(sourceJoinSHA256:try c.decode(String.self,forKey:.sourceJoinSHA256),
            sourceFrameSHA256:try c.decode(String.self,forKey:.sourceFrameSHA256),generatedSHA256:try c.decode(String.self,forKey:.generatedSHA256))
    }
}

public struct RangeSourceBunkerFrame: Equatable, Sendable {
    public static let format = "application/x-native29-source-bunker-frame-v1"
    public static let headerBytes = 160
    public static let vertexStride = 112
    public let identity: RangeSourceBunkerFrameIdentity
    public let cornerCount: Int
    public let vertexData, indexData: Data
    public let payloadSHA256: String
    public let minimum, maximum: SIMD3<Float>
    public var logicalBytes: Int { vertexData.count + indexData.count }
    public init(data: Data, sha256: String, identity: RangeSourceBunkerFrameIdentity, cornerCount: Int) throws {
        func require(_ condition: Bool, _ why: String) throws {
            if !condition { throw RangeSourceBunkerError.invalid(why) }
        }
        try require(RangeSuppliedTextureContract.hash(sha256) &&
            [identity.sourceJoinSHA256,identity.sourceFrameSHA256,identity.generatedSHA256].allSatisfy(RangeSuppliedTextureContract.hash), "frame-identity")
        // Bound arithmetic and memory before examining untrusted header counts.
        try require(cornerCount > 0 && cornerCount <= 1_000_000 && cornerCount % 3 == 0, "frame-corner-count")
        let vb = cornerCount * Self.vertexStride, ib = cornerCount * 4
        try require(data.count == Self.headerBytes + vb + ib && RangeCanonicalWire.sha256Hex(data) == sha256, "frame-payload")
        let bytes = [UInt8](data)
        func word(_ i: Int) -> UInt32 {
            UInt32(bytes[i]) | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i+2]) << 16 | UInt32(bytes[i+3]) << 24
        }
        func wide(_ i: Int) -> UInt64 { UInt64(word(i)) | UInt64(word(i+4)) << 32 }
        func value(_ i: Int) -> Float { Float(bitPattern: word(i)) }
        func vector(_ i: Int) -> SIMD3<Double> {
            SIMD3(Double(value(i)),Double(value(i+4)),Double(value(i+8)))
        }
        func cross(_ a: SIMD3<Double>,_ b: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
        }
        func unit(_ a: SIMD3<Double>) throws -> SIMD3<Double> {
            let length = ((a.x*a.x+a.y*a.y)+a.z*a.z).squareRoot()
            try require(length.isFinite && length > 0,"frame-degenerate-carrier")
            return a / length
        }
        func close(_ a: SIMD3<Double>,_ b: SIMD3<Double>) -> Bool {
            (0..<3).allSatisfy { abs(a[$0]-b[$0]) <= 2e-6 }
        }
        try require(Array(bytes[0..<8]) == Array("N29BFRM1".utf8) && word(8) == 1 && word(12) == 112 &&
            word(16) == UInt32(cornerCount) && word(20) == UInt32(cornerCount) && word(24) == 1 && word(28) == 1 &&
            wide(32) == UInt64(vb) && wide(40) == UInt64(ib) && bytes[144..<160].allSatisfy { $0 == 0 }, "frame-header")
        for (offset,expected) in zip([48,80,112],[identity.sourceJoinSHA256,identity.sourceFrameSHA256,identity.generatedSHA256]) {
            let actual = bytes[offset..<offset+32].map { String(format:"%02x",$0) }.joined()
            try require(actual == expected,"frame-source-identity")
        }
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        for triangle in stride(from: 0,to: cornerCount,by: 3) {
            let start = Self.headerBytes + triangle * Self.vertexStride
            for corner in 0..<3 {
                let offset = start + corner * Self.vertexStride
                try require((0..<28).allSatisfy { value(offset+$0*4).isFinite },"frame-nonfinite")
                try require([12,28,44,60].allSatisfy { word(offset+$0) == 0 },"frame-padding")
                let uv: [Float] = corner == 0 ? [0,0] : (corner == 1 ? [1,0] : [0,1])
                try require(value(offset+64) == uv[0] && value(offset+68) == uv[1],"frame-carrier-uv")
                for j in 0..<3 { lo[j] = min(lo[j],value(offset+j*4)); hi[j] = max(hi[j],value(offset+j*4)) }
                try require(word(Self.headerBytes+vb+(triangle+corner)*4) == UInt32(triangle+corner),"frame-ordered-index")
            }
            let edge1 = vector(start+112)-vector(start), edge2 = vector(start+224)-vector(start)
            let n = try unit(cross(edge1,edge2)), t = try unit(edge1), b = cross(n,t)
            for corner in 0..<3 {
                let offset = start + corner * Self.vertexStride
                try require(close(vector(offset+16),n) && close(vector(offset+32),t) && close(vector(offset+48),b),"frame-native-carrier")
            }
        }
        self.identity = identity; self.cornerCount = cornerCount; self.payloadSHA256 = sha256
        self.vertexData = data.subdata(in: Self.headerBytes..<Self.headerBytes+vb)
        self.indexData = data.subdata(in: Self.headerBytes+vb..<data.count)
        self.minimum = lo; self.maximum = hi
    }
}
