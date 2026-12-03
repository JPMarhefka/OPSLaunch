// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import simd

/// The complete source attribute arrays consumed by the explicit Water UV1
/// carrier.  The arrays are deliberately kept separate from RealityKit types
/// so the byte ABI can be tested on the package target without importing a
/// renderer framework.
public struct RangeWaterUV1VertexFrame: Sendable {
    public var positions: [SIMD3<Float>]
    public var normals: [SIMD3<Float>]
    public var tangents: [SIMD3<Float>]
    public var bitangents: [SIMD3<Float>]
    public var uv0: [SIMD2<Float>]
    public var uv1: [SIMD2<Float>]

    public init(positions: [SIMD3<Float>], normals: [SIMD3<Float>],
                tangents: [SIMD3<Float>], bitangents: [SIMD3<Float>],
                uv0: [SIMD2<Float>], uv1: [SIMD2<Float>]) {
        self.positions = positions
        self.normals = normals
        self.tangents = tangents
        self.bitangents = bitangents
        self.uv0 = uv0
        self.uv1 = uv1
    }
}

public struct RangeWaterUV1Bounds: Equatable, Sendable {
    public let minimum: SIMD3<Float>
    public let maximum: SIMD3<Float>

    public init(minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        self.minimum = minimum
        self.maximum = maximum
    }
}

public struct RangeWaterUV1PackedData: Sendable {
    public let vertexData: Data
    public let indexData: Data
    public let vertexCount: Int
    public let indexCount: Int

    public init(vertexData: Data, indexData: Data, vertexCount: Int, indexCount: Int) {
        self.vertexData = vertexData
        self.indexData = indexData
        self.vertexCount = vertexCount
        self.indexCount = indexCount
    }
}

public enum RangeWaterUV1PackingError: Error, Equatable, Sendable {
    case emptyInput
    case attributeCardinality
    case nonFiniteAttribute
    case uv1AliasCardinality
    case uv1AliasConflict
    case indexCardinality
    case indexOutOfRange
    case vertexExtent
    case vertexBitPattern
    case vertexPadding
}

/// Source-preserving Water2 UV1 transport ABI.  This is the only place that
/// writes the explicit carrier bytes: 80-byte vertices with canonical zero
/// padding and unchanged UInt32 source indices.
public enum RangeWaterUV1Packing {
    public static let vertexStride = 80

    public static func pack(_ frame: RangeWaterUV1VertexFrame,
                            indices: [UInt32] = []) throws -> RangeWaterUV1PackedData {
        try validate(frame)
        try validateIndices(indices, vertexCount: frame.positions.count)

        var vertexData = Data(count: frame.positions.count * vertexStride)
        vertexData.withUnsafeMutableBytes { raw in
            guard let baseAddress = raw.baseAddress else { return }

            func writeFloat(_ value: Float, at offset: Int) {
                baseAddress.advanced(by: offset).storeBytes(of: value.bitPattern, as: UInt32.self)
            }
            func writeFloat3(_ value: SIMD3<Float>, at offset: Int) {
                writeFloat(value.x, at: offset)
                writeFloat(value.y, at: offset + 4)
                writeFloat(value.z, at: offset + 8)
            }
            func writeFloat2(_ value: SIMD2<Float>, at offset: Int) {
                writeFloat(value.x, at: offset)
                writeFloat(value.y, at: offset + 4)
            }

            for index in frame.positions.indices {
                let offset = index * vertexStride
                // Data(count:) is zero-filled. Only meaningful Float32 lanes
                // are written; the four four-byte gaps stay canonical zero.
                writeFloat3(frame.positions[index], at: offset)
                writeFloat3(frame.normals[index], at: offset + 16)
                writeFloat3(frame.tangents[index], at: offset + 32)
                writeFloat3(frame.bitangents[index], at: offset + 48)
                writeFloat2(frame.uv0[index], at: offset + 64)
                writeFloat2(frame.uv1[index], at: offset + 72)
            }
        }

        return RangeWaterUV1PackedData(vertexData: vertexData,
                                       indexData: indexData(indices),
                                       vertexCount: frame.positions.count,
                                       indexCount: indices.count)
    }

    public static func indexData(_ indices: [UInt32]) -> Data {
        indices.withUnsafeBytes { Data($0) }
    }

    public static func validate(_ frame: RangeWaterUV1VertexFrame) throws {
        guard !frame.positions.isEmpty else { throw RangeWaterUV1PackingError.emptyInput }
        let count = frame.positions.count
        guard [frame.normals.count, frame.tangents.count, frame.bitangents.count,
               frame.uv0.count, frame.uv1.count].allSatisfy({ $0 == count }) else {
            throw RangeWaterUV1PackingError.attributeCardinality
        }
        let finite3: (SIMD3<Float>) -> Bool = { value in
            value.x.isFinite && value.y.isFinite && value.z.isFinite
        }
        let finite2: (SIMD2<Float>) -> Bool = { value in
            value.x.isFinite && value.y.isFinite
        }
        guard frame.positions.allSatisfy(finite3),
              frame.normals.allSatisfy(finite3),
              frame.tangents.allSatisfy(finite3),
              frame.bitangents.allSatisfy(finite3),
              frame.uv0.allSatisfy(finite2),
              frame.uv1.allSatisfy(finite2) else {
            throw RangeWaterUV1PackingError.nonFiniteAttribute
        }
    }

    public static func validateUV1Aliases(_ aliases: [[SIMD2<Float>]]) throws {
        guard aliases.count == 2 else { throw RangeWaterUV1PackingError.uv1AliasCardinality }
        guard let first = aliases.first, !first.isEmpty,
              aliases.allSatisfy({ $0.count == first.count }) else {
            throw RangeWaterUV1PackingError.attributeCardinality
        }
        guard aliases.allSatisfy({ $0.allSatisfy { $0.x.isFinite && $0.y.isFinite } }) else {
            throw RangeWaterUV1PackingError.nonFiniteAttribute
        }
        guard first.elementsEqual(aliases[1], by: {
            $0.x.bitPattern == $1.x.bitPattern && $0.y.bitPattern == $1.y.bitPattern
        }) else {
            throw RangeWaterUV1PackingError.uv1AliasConflict
        }
    }

    public static func validateIndices(_ indices: [UInt32], vertexCount: Int) throws {
        guard vertexCount > 0 else { throw RangeWaterUV1PackingError.emptyInput }
        guard indices.count.isMultiple(of: 3) else { throw RangeWaterUV1PackingError.indexCardinality }
        guard indices.allSatisfy({ $0 < UInt32(vertexCount) }) else {
            throw RangeWaterUV1PackingError.indexOutOfRange
        }
    }

    public static func bounds(for positions: [SIMD3<Float>]) throws -> RangeWaterUV1Bounds {
        guard !positions.isEmpty else { throw RangeWaterUV1PackingError.emptyInput }
        guard positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else {
            throw RangeWaterUV1PackingError.nonFiniteAttribute
        }
        var minimum = positions[0]
        var maximum = positions[0]
        for position in positions.dropFirst() {
            minimum = simd_min(minimum, position)
            maximum = simd_max(maximum, position)
        }
        return RangeWaterUV1Bounds(minimum: minimum, maximum: maximum)
    }

    public static func validateVertexData(_ data: Data,
                                          against frame: RangeWaterUV1VertexFrame) throws -> Bool {
        try validate(frame)
        guard data.count == frame.positions.count * vertexStride else {
            throw RangeWaterUV1PackingError.vertexExtent
        }

        func expectedLanes(_ frame: RangeWaterUV1VertexFrame, _ index: Int) -> [(Int, UInt32)] {
            let offset = index * vertexStride
            return [
                (offset, frame.positions[index].x.bitPattern), (offset + 4, frame.positions[index].y.bitPattern),
                (offset + 8, frame.positions[index].z.bitPattern),
                (offset + 16, frame.normals[index].x.bitPattern), (offset + 20, frame.normals[index].y.bitPattern),
                (offset + 24, frame.normals[index].z.bitPattern),
                (offset + 32, frame.tangents[index].x.bitPattern), (offset + 36, frame.tangents[index].y.bitPattern),
                (offset + 40, frame.tangents[index].z.bitPattern),
                (offset + 48, frame.bitangents[index].x.bitPattern), (offset + 52, frame.bitangents[index].y.bitPattern),
                (offset + 56, frame.bitangents[index].z.bitPattern),
                (offset + 64, frame.uv0[index].x.bitPattern), (offset + 68, frame.uv0[index].y.bitPattern),
                (offset + 72, frame.uv1[index].x.bitPattern), (offset + 76, frame.uv1[index].y.bitPattern)
            ]
        }

        for index in frame.positions.indices {
            for (offset, expected) in expectedLanes(frame, index) {
                guard data.withUnsafeBytes({ raw in
                    raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                }) == expected else {
                    throw RangeWaterUV1PackingError.vertexBitPattern
                }
            }
            let base = index * vertexStride
            for padding in [base + 12..<base + 16, base + 28..<base + 32,
                            base + 44..<base + 48, base + 60..<base + 64] {
                guard data[padding].allSatisfy({ $0 == 0 }) else {
                    throw RangeWaterUV1PackingError.vertexPadding
                }
            }
        }
        return true
    }
}
