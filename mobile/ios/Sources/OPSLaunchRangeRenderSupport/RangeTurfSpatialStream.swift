// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation
import OPSLaunchCore

/// Errors raised while opening the producer's compact Native29 turf stream.
/// A stream is an authored distribution result; the phone never evaluates a
/// Geometry Nodes distribution or invents missing records.
public enum RangeTurfSpatialStreamError: Error, Equatable, Sendable {
    case invalidSchema
    /// A bounded decoder-stage reason retained for diagnostic coordinator
    /// propagation.  It deliberately carries a coding-path summary rather
    /// than raw decoder text or package paths.
    case invalidSchemaDetail(String)
    case invalidPath
    case invalidHash
    case invalidBounds
    case invalidBlock
    case invalidRecord
    case truncated
    case streamHashMismatch
    case sourceHashMismatch
    case unsupportedRecordIdentity
    case residentBudgetExceeded
    case invalidTransform
    case invalidOperation
    case operationHashMismatch
    case operationSourceHashMismatch
    case operationPointMismatch
    case selectionBudgetExceeded

    public var diagnosticDescription: String {
        switch self {
        case .invalidSchema: return "invalidSchema"
        case .invalidSchemaDetail(let detail): return "invalidSchemaDetail:\(String(detail.prefix(192)))"
        case .invalidPath: return "invalidPath"
        case .invalidHash: return "invalidHash"
        case .invalidBounds: return "invalidBounds"
        case .invalidBlock: return "invalidBlock"
        case .invalidRecord: return "invalidRecord"
        case .truncated: return "truncated"
        case .streamHashMismatch: return "streamHashMismatch"
        case .sourceHashMismatch: return "sourceHashMismatch"
        case .unsupportedRecordIdentity: return "unsupportedRecordIdentity"
        case .residentBudgetExceeded: return "residentBudgetExceeded"
        case .invalidTransform: return "invalidTransform"
        case .invalidOperation: return "invalidOperation"
        case .operationHashMismatch: return "operationHashMismatch"
        case .operationSourceHashMismatch: return "operationSourceHashMismatch"
        case .operationPointMismatch: return "operationPointMismatch"
        case .selectionBudgetExceeded: return "selectionBudgetExceeded"
        }
    }
}

/// Shared admission math for point blocks and mesh-only sparse rows.  The
/// caller supplies compressed/range bytes, not decoded cache bytes, and must
/// call this before starting the asynchronous read.
public enum RangeTurfReadBudget {
    public static func canReserve(bytes: Int64,
                                  queryBytes: Int64,
                                  streamBytes: Int64,
                                  queryBudget: Int64,
                                  streamBudget: Int64) -> Bool {
        guard bytes > 0, queryBudget > 0, streamBudget > 0,
              bytes <= queryBudget, bytes <= streamBudget,
              queryBytes >= 0, streamBytes >= 0 else { return false }
        return queryBytes <= queryBudget - bytes &&
            streamBytes <= streamBudget - bytes
    }
}

/// Six scalar bounds are encoded by the producer as `[minX, minY, minZ,
/// maxX, maxY, maxZ]`. Keeping this wire type separate from `Vector3D`
/// prevents accidental acceptance of a malformed array or a swapped axis.
public struct RangeTurfBounds: Codable, Equatable, Sendable {
    public let minimum: Vector3D
    public let maximum: Vector3D

    public init(minimum: Vector3D, maximum: Vector3D) throws {
        guard minimum.isFinite, maximum.isFinite,
              minimum.x <= maximum.x, minimum.y <= maximum.y, minimum.z <= maximum.z else {
            throw RangeTurfSpatialStreamError.invalidBounds
        }
        self.minimum = minimum
        self.maximum = maximum
    }

    public var isFinite: Bool { minimum.isFinite && maximum.isFinite }

    public func intersects(_ other: RangeTurfBounds) -> Bool {
        minimum.x <= other.maximum.x && maximum.x >= other.minimum.x &&
        minimum.y <= other.maximum.y && maximum.y >= other.minimum.y &&
        minimum.z <= other.maximum.z && maximum.z >= other.minimum.z
    }

    public func expanded(by meters: Double) throws -> RangeTurfBounds {
        guard meters.isFinite, meters >= 0 else { throw RangeTurfSpatialStreamError.invalidBounds }
        return try RangeTurfBounds(
            minimum: Vector3D(minimum.x - meters, minimum.y - meters, minimum.z - meters),
            maximum: Vector3D(maximum.x + meters, maximum.y + meters, maximum.z + meters))
    }

    public init(from decoder: Decoder) throws {
        if let values = try? decoder.singleValueContainer().decode([Double].self) {
            guard values.count == 6 else { throw RangeTurfSpatialStreamError.invalidBounds }
            try self.init(minimum: Vector3D(values[0], values[1], values[2]),
                          maximum: Vector3D(values[3], values[4], values[5]))
            return
        }
        // The authenticated Native29 package writes bounds as an object with
        // separate min/max arrays. Keep the compact six-value array accepted
        // above for older fixtures, but decode the shipped object contract as
        // the same source bounds without re-encoding or approximating them.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let minimum = try container.decode([Double].self, forKey: .minimum)
        let maximum = try container.decode([Double].self, forKey: .maximum)
        guard minimum.count == 3, maximum.count == 3 else {
            throw RangeTurfSpatialStreamError.invalidBounds
        }
        try self.init(minimum: Vector3D(minimum[0], minimum[1], minimum[2]),
                      maximum: Vector3D(maximum[0], maximum[1], maximum[2]))
    }

    private enum CodingKeys: String, CodingKey {
        case minimum = "min"
        case maximum = "max"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode([minimum.x, minimum.y, minimum.z, maximum.x, maximum.y, maximum.z])
    }
}

public struct RangeTurfStreamDescriptor: Codable, Equatable, Sendable {
    public let path: String
    public let sha256: String
    public let recordBytes: Int
    public let pointCount: Int
    public let headerBytes: Int
    public let pointIdentity: String

    public init(path: String, sha256: String, recordBytes: Int, pointCount: Int,
                headerBytes: Int, pointIdentity: String) throws {
        guard Self.isRelativeStreamPath(path), Self.isSHA256(sha256), recordBytes == 48,
              pointCount >= 0, headerBytes >= 13,
              pointIdentity == "authored sequential full-stream point index" ||
              pointIdentity == "final-instance-index from final RENDER component" else {
            throw RangeTurfSpatialStreamError.invalidSchema
        }
        self.path = path; self.sha256 = sha256; self.recordBytes = recordBytes
        self.pointCount = pointCount; self.headerBytes = headerBytes; self.pointIdentity = pointIdentity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(path: c.decode(String.self, forKey: .path),
                      sha256: c.decode(String.self, forKey: .sha256),
                      recordBytes: c.decode(Int.self, forKey: .recordBytes),
                      pointCount: c.decode(Int.self, forKey: .pointCount),
                      headerBytes: c.decode(Int.self, forKey: .headerBytes),
                      pointIdentity: c.decode(String.self, forKey: .pointIdentity))
    }

    private enum CodingKeys: String, CodingKey { case path, sha256, recordBytes, pointCount, headerBytes, pointIdentity }

    fileprivate static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }

    fileprivate static func isRelativeStreamPath(_ value: String) -> Bool {
        let normalized = value.replacingOccurrences(of: "\\", with: "/")
        return !normalized.isEmpty && !normalized.hasPrefix("/") &&
            !normalized.contains(":") && !normalized.split(separator: "/").contains("..") &&
            normalized.hasSuffix(".p29points")
    }
}

public struct RangeTurfSpatialChunking: Codable, Equatable, Sendable {
    public let blockRecords: Int
    public let cellSizeM: Double
    public let envelopeRadiusM: Double
    public let conformanceEnvelopeM: Double
    public let indexSpace: String

    public init(blockRecords: Int, cellSizeM: Double, envelopeRadiusM: Double,
                conformanceEnvelopeM: Double, indexSpace: String) throws {
        guard (1...65536).contains(blockRecords), cellSizeM.isFinite, cellSizeM > 0,
              envelopeRadiusM.isFinite, envelopeRadiusM >= 0,
              conformanceEnvelopeM.isFinite, conformanceEnvelopeM >= 0,
              indexSpace == "realityKitYUp" else { throw RangeTurfSpatialStreamError.invalidSchema }
        self.blockRecords = blockRecords; self.cellSizeM = cellSizeM
        self.envelopeRadiusM = envelopeRadiusM; self.conformanceEnvelopeM = conformanceEnvelopeM
        self.indexSpace = indexSpace
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Native29 pass29.turf-spatial-index.v1 packages omit this field;
        // their authenticated stream/index contract is already authored in
        // RealityKit Y-up space. Preserve that exact legacy-v1 meaning while
        // continuing to reject an explicitly supplied unknown space.
        try self.init(blockRecords: c.decode(Int.self, forKey: .blockRecords),
                      cellSizeM: c.decode(Double.self, forKey: .cellSizeM),
                      envelopeRadiusM: c.decode(Double.self, forKey: .envelopeRadiusM),
                      conformanceEnvelopeM: c.decode(Double.self, forKey: .conformanceEnvelopeM),
                      indexSpace: c.decodeIfPresent(String.self, forKey: .indexSpace) ?? "realityKitYUp")
    }

    private enum CodingKeys: String, CodingKey { case blockRecords, cellSizeM, envelopeRadiusM, conformanceEnvelopeM, indexSpace }
}

public struct RangeTurfSpatialBlock: Codable, Equatable, Sendable {
    public let blockIndex: Int
    public let recordStart: Int
    public let recordCount: Int
    public let byteOffset: Int
    public let byteLength: Int
    public let rootBoundsRK: RangeTurfBounds
    public let boundsRK: RangeTurfBounds
    public let prototypeEnvelopeM: Double
    public let conformanceEnvelopeM: Double
    public let prototypeVariants: [Int]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blockIndex = try c.decode(Int.self, forKey: .blockIndex)
        recordStart = try c.decode(Int.self, forKey: .recordStart)
        recordCount = try c.decode(Int.self, forKey: .recordCount)
        byteOffset = try c.decode(Int.self, forKey: .byteOffset)
        byteLength = try c.decode(Int.self, forKey: .byteLength)
        rootBoundsRK = try c.decode(RangeTurfBounds.self, forKey: .rootBoundsRK)
        boundsRK = try c.decode(RangeTurfBounds.self, forKey: .boundsRK)
        prototypeEnvelopeM = try c.decode(Double.self, forKey: .prototypeEnvelopeM)
        conformanceEnvelopeM = try c.decode(Double.self, forKey: .conformanceEnvelopeM)
        prototypeVariants = try c.decode([Int].self, forKey: .prototypeVariants)
        guard blockIndex >= 0, recordStart >= 0, recordCount > 0, byteOffset >= 0,
              byteLength == recordCount * 48,
              prototypeEnvelopeM.isFinite, prototypeEnvelopeM >= 0,
              conformanceEnvelopeM.isFinite, conformanceEnvelopeM >= 0,
              !prototypeVariants.isEmpty, prototypeVariants.allSatisfy({ $0 >= 0 }) else {
            throw RangeTurfSpatialStreamError.invalidBlock
        }
    }

    private enum CodingKeys: String, CodingKey { case blockIndex, recordStart, recordCount, byteOffset, byteLength, rootBoundsRK, boundsRK, prototypeEnvelopeM, conformanceEnvelopeM, prototypeVariants }
}

public struct RangeTurfSpatialIndex: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let sourceHash: String
    public let stream: RangeTurfStreamDescriptor
    public let chunking: RangeTurfSpatialChunking
    public let pointCount: Int
    public let blockCount: Int
    public let blocks: [RangeTurfSpatialBlock]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(String.self, forKey: .schemaVersion)
        sourceHash = try c.decode(String.self, forKey: .sourceHash)
        stream = try c.decode(RangeTurfStreamDescriptor.self, forKey: .stream)
        chunking = try c.decode(RangeTurfSpatialChunking.self, forKey: .chunking)
        pointCount = try c.decode(Int.self, forKey: .pointCount)
        blockCount = try c.decode(Int.self, forKey: .blockCount)
        blocks = try c.decode([RangeTurfSpatialBlock].self, forKey: .blocks)
        guard schemaVersion == "pass29.turf-spatial-index.v1", RangeTurfStreamDescriptor.isSHA256(sourceHash),
              pointCount >= 0, blockCount == blocks.count,
              blocks.enumerated().allSatisfy({ offset, block in
                  block.blockIndex == offset && block.recordStart >= 0 && block.recordCount > 0 &&
                  block.byteOffset >= stream.headerBytes && block.byteLength == block.recordCount * stream.recordBytes
              }),
              blocks.reduce(0, { $0 + $1.recordCount }) == pointCount else {
            throw RangeTurfSpatialStreamError.invalidSchema
        }
        var expectedStart = 0
        for block in blocks {
            guard block.recordStart == expectedStart else { throw RangeTurfSpatialStreamError.invalidBlock }
            expectedStart += block.recordCount
        }
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, sourceHash, stream, chunking, pointCount, blockCount, blocks }

    public static func decode(data: Data) throws -> RangeTurfSpatialIndex {
        do { return try JSONDecoder().decode(Self.self, from: data) }
        catch let error as RangeTurfSpatialStreamError { throw error }
        catch let error as DecodingError {
            throw RangeTurfSpatialStreamError.invalidSchemaDetail(decodingFailureDescription(error))
        } catch {
            let detail = String(describing: error).prefix(192)
            throw RangeTurfSpatialStreamError.invalidSchemaDetail("decode:\(detail)")
        }
    }

    private static func decodingFailureDescription(_ error: DecodingError) -> String {
        func path(_ codingPath: [CodingKey]) -> String {
            codingPath.map { key in
                if let index = key.intValue { return "[\(index)]" }
                return key.stringValue
            }.joined(separator: ".")
        }
        switch error {
        case .typeMismatch(_, let context):
            return "typeMismatch:\(path(context.codingPath))"
        case .valueNotFound(_, let context):
            return "valueNotFound:\(path(context.codingPath))"
        case .keyNotFound(let key, let context):
            return "keyNotFound:\(path(context.codingPath + [key]))"
        case .dataCorrupted(let context):
            return "dataCorrupted:\(path(context.codingPath))"
        @unknown default:
            return "decodingError"
        }
    }

    public func selectedBlockIndices(for bounds: RangeTurfBounds) -> [Int] {
        blocks.filter { $0.boundsRK.intersects(bounds) }.map(\.blockIndex)
    }
}

/// One authored distribution point. Rotation and scale intentionally remain in
/// the source Native29 frame; the producer's instance-matrix calibration is
/// applied exactly once when a renderer composes the shared prototype.
public struct RangeTurfRecord: Equatable, Sendable {
    public let sourcePointID: Int64
    public let positionRK: Vector3D
    public let prototypeVariant: Int
    public let rotationNative: Vector3D
    public let scaleNative: Vector3D

    public init(sourcePointID: Int64, positionRK: Vector3D, prototypeVariant: Int,
                rotationNative: Vector3D, scaleNative: Vector3D) {
        self.sourcePointID = sourcePointID; self.positionRK = positionRK
        self.prototypeVariant = prototypeVariant; self.rotationNative = rotationNative; self.scaleNative = scaleNative
    }
}

/// One source-captured downstream operation field.  The producer writes these
/// in RK metres after applying Q exactly once; this keeps the consumer from
/// guessing whether a shoulder lift or compression anchor is Native or RK.
public struct RangeTurfOperationRecord: Equatable, Sendable {
    public let sourcePointID: Int64
    public let prototypeVariant: Int
    public let componentID: Int
    public let anchorRK: Vector3D
    public let compressionScale: Double
    public let shoulderLiftRK: Vector3D
    public let trim: Bool

    public init(sourcePointID: Int64, prototypeVariant: Int, componentID: Int,
                anchorRK: Vector3D, compressionScale: Double,
                shoulderLiftRK: Vector3D, trim: Bool) {
        self.sourcePointID = sourcePointID
        self.prototypeVariant = prototypeVariant
        self.componentID = componentID
        self.anchorRK = anchorRK
        self.compressionScale = compressionScale
        self.shoulderLiftRK = shoulderLiftRK
        self.trim = trim
    }

    public func apply(to record: RangeTurfRecord) throws -> RangeTurfRecord? {
        guard record.sourcePointID == sourcePointID,
              record.prototypeVariant == prototypeVariant,
              componentID >= 0,
              anchorRK.isFinite, shoulderLiftRK.isFinite,
              compressionScale.isFinite, compressionScale >= 0 else {
            throw RangeTurfSpatialStreamError.operationPointMismatch
        }
        if trim { return nil }
        let delta = record.positionRK - anchorRK
        let position = anchorRK + delta * compressionScale + shoulderLiftRK
        guard position.isFinite else { throw RangeTurfSpatialStreamError.invalidOperation }
        return RangeTurfRecord(sourcePointID: record.sourcePointID,
                               positionRK: position,
                               prototypeVariant: record.prototypeVariant,
                               rotationNative: record.rotationNative,
                               scaleNative: record.scaleNative)
    }
}

/// Aligned source-operation payload.  Its records use the same sequential
/// point IDs as the parent `.p29points` stream, so the consumer reads only the
/// operation range for a selected block and never expands a full JSON map.
public struct RangeTurfOperationStream: Sendable {
    public let sourceHash: String
    public let pointCount: Int
    public let headerBytes: Int
    public let operationURL: URL

    public init(operationURL: URL, expectedSourceHash: String,
                expectedPointCount: Int, expectedHeaderBytes: Int) throws {
        guard let handle = try? FileHandle(forReadingFrom: operationURL) else { throw RangeTurfSpatialStreamError.truncated }
        // `P29OPS1\0` is eight bytes; the little-endian header length adds
        // four bytes before the JSON header begins.
        let prefix = try handle.read(upToCount: 12) ?? Data()
        let magic = Data("P29OPS1\0".utf8)
        guard prefix.count == 12, Data(prefix.prefix(magic.count)) == magic else { throw RangeTurfSpatialStreamError.invalidOperation }
        let headerSize = Int(Self.readUInt32LE(prefix, offset: magic.count))
        guard headerSize >= 2, let headerData = try? handle.read(upToCount: headerSize), headerData.count == headerSize,
              expectedHeaderBytes == 12 + headerSize else { throw RangeTurfSpatialStreamError.invalidOperation }
        guard let object = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let source = object["sourceHash"] as? [String: Any],
              let sourceHash = source["sha256"] as? String,
              sourceHash.caseInsensitiveCompare(expectedSourceHash) == .orderedSame,
              let pointCount = object["pointCount"] as? NSNumber,
              pointCount.intValue == expectedPointCount,
              let recordBytes = object["recordBytes"] as? NSNumber,
              recordBytes.intValue == 48 else { throw RangeTurfSpatialStreamError.operationSourceHashMismatch }
        let expectedSize = UInt64(expectedHeaderBytes) + UInt64(expectedPointCount * 48)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: operationURL.path),
              let size = attrs[.size] as? NSNumber, size.uint64Value == expectedSize else {
            throw RangeTurfSpatialStreamError.truncated
        }
        self.sourceHash = sourceHash
        self.pointCount = expectedPointCount
        self.headerBytes = expectedHeaderBytes
        self.operationURL = operationURL
    }

    public func verifyHash(expected: String) throws {
        guard let handle = try? FileHandle(forReadingFrom: operationURL) else { throw RangeTurfSpatialStreamError.truncated }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else { throw RangeTurfSpatialStreamError.operationHashMismatch }
    }

    public func readRecords(start: Int, count: Int) throws -> [RangeTurfOperationRecord] {
        guard start >= 0, count >= 0, start + count <= pointCount else { throw RangeTurfSpatialStreamError.invalidBlock }
        guard let handle = try? FileHandle(forReadingFrom: operationURL) else { throw RangeTurfSpatialStreamError.truncated }
        try handle.seek(toOffset: UInt64(headerBytes + start * 48))
        let data = try handle.read(upToCount: count * 48) ?? Data()
        guard data.count == count * 48 else { throw RangeTurfSpatialStreamError.truncated }
        var records: [RangeTurfOperationRecord] = []; records.reserveCapacity(count)
        for index in 0..<count {
            let offset = index * 48
            let pointID = Int64(bitPattern: Self.readUInt64LE(data, offset: offset))
            let variant = Int(Self.readUInt32LE(data, offset: offset + 8))
            let component = Int(Self.readUInt32LE(data, offset: offset + 12))
            let anchor = Vector3D(Double(Self.readFloatLE(data, offset: offset + 16)), Double(Self.readFloatLE(data, offset: offset + 20)), Double(Self.readFloatLE(data, offset: offset + 24)))
            let compression = Double(Self.readFloatLE(data, offset: offset + 28))
            let lift = Vector3D(Double(Self.readFloatLE(data, offset: offset + 32)), Double(Self.readFloatLE(data, offset: offset + 36)), Double(Self.readFloatLE(data, offset: offset + 40)))
            let trimByte = data[offset + 44]
            let trim = trimByte != 0
            guard pointID == Int64(start + index), component >= 0,
                  trimByte <= 1, data[offset + 45] == 0, data[offset + 46] == 0, data[offset + 47] == 0,
                  anchor.isFinite, lift.isFinite, compression.isFinite, compression >= 0 else {
                throw RangeTurfSpatialStreamError.invalidOperation
            }
            records.append(RangeTurfOperationRecord(sourcePointID: pointID, prototypeVariant: variant,
                                                     componentID: component, anchorRK: anchor,
                                                     compressionScale: compression,
                                                     shoulderLiftRK: lift, trim: trim))
        }
        return records
    }

    private static func readUInt64LE(_ data: Data, offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for byte in 0..<8 { value |= UInt64(data[offset + byte]) << UInt64(byte * 8) }
        return value
    }
    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for byte in 0..<4 { value |= UInt32(data[offset + byte]) << UInt32(byte * 8) }
        return value
    }
    private static func readFloatLE(_ data: Data, offset: Int) -> Float { Float(bitPattern: readUInt32LE(data, offset: offset)) }
}

/// Native29's producer writes positions in RealityKit space but keeps the
/// authored Euler/scale in the source Blender frame.  This helper applies the
/// calibration once for an RK-local prototype point: RK -> native, authored
/// XYZ Euler/scale, then native -> RK.  It returns column-major matrices to
/// match the manifest's `RangeBakedInstance.transformColumnMajor` wire.
public enum RangeTurfTransformMath {
    public static func transformPoint(_ pointRK: Vector3D, record: RangeTurfRecord) -> Vector3D {
        let native = Vector3D(-pointRK.z, -pointRK.x, pointRK.y)
        let scaled = Vector3D(native.x * record.scaleNative.x,
                               native.y * record.scaleNative.y,
                               native.z * record.scaleNative.z)
        let rx = record.rotationNative.x
        let ry = record.rotationNative.y
        let rz = record.rotationNative.z
        let cx = cos(rx), sx = sin(rx), cy = cos(ry), sy = sin(ry), cz = cos(rz), sz = sin(rz)
        // EulerXYZ means Rx first, then Ry, then Rz in the column-vector
        // convention used by the producer's authored transforms.
        let x1 = scaled.x
        let y1 = cx * scaled.y - sx * scaled.z
        let z1 = sx * scaled.y + cx * scaled.z
        let x2 = cy * x1 + sy * z1
        let y2 = y1
        let z2 = -sy * x1 + cy * z1
        let x3 = cz * x2 - sz * y2
        let y3 = sz * x2 + cz * y2
        let z3 = z2
        return record.positionRK + Vector3D(-y3, z3, -x3)
    }

    public static func transformedBounds(_ boundsRK: RangeTurfBounds, record: RangeTurfRecord) throws -> RangeTurfBounds {
        var minimum = Vector3D(.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude)
        var maximum = Vector3D(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
        for x in [boundsRK.minimum.x, boundsRK.maximum.x] {
            for y in [boundsRK.minimum.y, boundsRK.maximum.y] {
                for z in [boundsRK.minimum.z, boundsRK.maximum.z] {
                    let point = transformPoint(Vector3D(x, y, z), record: record)
                    minimum = Vector3D(min(minimum.x, point.x), min(minimum.y, point.y), min(minimum.z, point.z))
                    maximum = Vector3D(max(maximum.x, point.x), max(maximum.y, point.y), max(maximum.z, point.z))
                }
            }
        }
        return try RangeTurfBounds(minimum: minimum, maximum: maximum)
    }

    public static func columnMajorMatrix(record: RangeTurfRecord) -> [Double] {
        let origin = transformPoint(.zero, record: record)
        let x = transformPoint(Vector3D(1, 0, 0), record: record) - origin
        let y = transformPoint(Vector3D(0, 1, 0), record: record) - origin
        let z = transformPoint(Vector3D(0, 0, 1), record: record) - origin
        return [x.x, x.y, x.z, 0,
                y.x, y.y, y.z, 0,
                z.x, z.y, z.z, 0,
                origin.x, origin.y, origin.z, 1]
    }
}

/// Random-access reader for `.p29points` plus its `.p29index.json` sidecar.
/// Each call reads only the selected block's byte range. It never creates an
/// Entity per source point; callers turn returned records into shared GPU
/// instance batches after exact prototype/frustum tests.
public struct RangeTurfSpatialStream: Sendable {
    public let index: RangeTurfSpatialIndex
    public let streamURL: URL

    public init(indexData: Data, streamURL: URL, expectedSourceHash: String? = nil) throws {
        let index = try RangeTurfSpatialIndex.decode(data: indexData)
        guard index.stream.path == streamURL.lastPathComponent else { throw RangeTurfSpatialStreamError.invalidPath }
        if let expectedSourceHash, expectedSourceHash.lowercased() != index.sourceHash.lowercased() {
            throw RangeTurfSpatialStreamError.sourceHashMismatch
        }
        try Self.validateStreamHeader(at: streamURL, index: index)
        self.index = index; self.streamURL = streamURL
    }

    private static func validateStreamHeader(at url: URL, index: RangeTurfSpatialIndex) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw RangeTurfSpatialStreamError.truncated }
        let prefix = try handle.read(upToCount: 13) ?? Data()
        let magic = Data("P29TURF1\0".utf8)
        guard prefix.count == 13, Data(prefix.prefix(magic.count)) == magic else { throw RangeTurfSpatialStreamError.invalidSchema }
        let headerSize = Int(readUInt32LE(prefix, offset: magic.count))
        guard headerSize >= 2, let headerData = try? handle.read(upToCount: headerSize),
              headerData.count == headerSize,
              index.stream.headerBytes == 13 + headerSize else {
            throw RangeTurfSpatialStreamError.invalidSchema
        }
        guard let object = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let source = object["sourceHash"] as? [String: Any],
              let sourceHash = source["sha256"] as? String,
              sourceHash.caseInsensitiveCompare(index.sourceHash) == .orderedSame,
              let pointCount = object["pointCount"] as? NSNumber,
              pointCount.intValue == index.stream.pointCount else {
            throw RangeTurfSpatialStreamError.sourceHashMismatch
        }
        if index.stream.pointIdentity == "final-instance-index from final RENDER component" {
            guard let poseApplied = object["poseApplied"] as? Bool,
                  poseApplied,
                  object["sourceObjectMatrixWorldRKApplied"] is [[Any]] else {
                throw RangeTurfSpatialStreamError.invalidSchema
            }
        }
        let expectedBytes = UInt64(index.stream.headerBytes) + UInt64(index.stream.pointCount * index.stream.recordBytes)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber,
              fileSize.uint64Value == expectedBytes else {
            throw RangeTurfSpatialStreamError.truncated
        }
    }

    public func verifyStreamHash() throws {
        guard let handle = try? FileHandle(forReadingFrom: streamURL) else { throw RangeTurfSpatialStreamError.truncated }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(index.stream.sha256) == .orderedSame else {
            throw RangeTurfSpatialStreamError.streamHashMismatch
        }
    }

    public func records(in bounds: RangeTurfBounds, extraEnvelopeMeters: Double = 0) throws -> [RangeTurfRecord] {
        guard extraEnvelopeMeters.isFinite, extraEnvelopeMeters >= 0 else { throw RangeTurfSpatialStreamError.invalidBounds }
        let envelope = index.chunking.envelopeRadiusM + index.chunking.conformanceEnvelopeM + extraEnvelopeMeters
        let candidateBounds = try bounds.expanded(by: envelope)
        return try index.selectedBlockIndices(for: candidateBounds).flatMap { try readBlock($0).filter {
            candidateBounds.minimum.x <= $0.positionRK.x && $0.positionRK.x <= candidateBounds.maximum.x &&
            candidateBounds.minimum.y <= $0.positionRK.y && $0.positionRK.y <= candidateBounds.maximum.y &&
            candidateBounds.minimum.z <= $0.positionRK.z && $0.positionRK.z <= candidateBounds.maximum.z
        } }
    }

    public func readBlock(_ blockIndex: Int) throws -> [RangeTurfRecord] {
        guard let block = index.blocks.first(where: { $0.blockIndex == blockIndex }) else {
            throw RangeTurfSpatialStreamError.invalidBlock
        }
        guard let handle = try? FileHandle(forReadingFrom: streamURL) else { throw RangeTurfSpatialStreamError.truncated }
        try handle.seek(toOffset: UInt64(block.byteOffset))
        let data = try handle.read(upToCount: block.byteLength) ?? Data()
        guard data.count == block.byteLength else { throw RangeTurfSpatialStreamError.truncated }
        var records: [RangeTurfRecord] = []; records.reserveCapacity(block.recordCount)
        for offset in 0..<block.recordCount {
            let base = offset * index.stream.recordBytes
            let record = try Self.decodeRecord(data, offset: base)
            // Authored streams are sequential and retain their ordinal point
            // identity.  Final RENDER component streams are cell-partitioned
            // at publication time, so their stable finalInstanceIndex is
            // intentionally non-sequential within a byte block.  Requiring
            // ordinal identity here would make the spatial partition
            // unusable and would silently reintroduce render-order I/O.
            let validIdentity = index.stream.pointIdentity == "authored sequential full-stream point index"
                ? record.sourcePointID == Int64(block.recordStart + offset)
                : record.sourcePointID >= 0
            guard validIdentity else {
                throw RangeTurfSpatialStreamError.unsupportedRecordIdentity
            }
            records.append(record)
        }
        return records
    }

    private static func decodeRecord(_ data: Data, offset: Int) throws -> RangeTurfRecord {
        guard data.count >= offset + 48 else { throw RangeTurfSpatialStreamError.truncated }
        let pointID = Int64(bitPattern: readUInt64LE(data, offset: offset))
        let position = Vector3D(Double(readFloatLE(data, offset: offset + 8)),
                                Double(readFloatLE(data, offset: offset + 12)),
                                Double(readFloatLE(data, offset: offset + 16)))
        let variantFloat = readFloatLE(data, offset: offset + 20)
        let rotation = Vector3D(Double(readFloatLE(data, offset: offset + 24)),
                                Double(readFloatLE(data, offset: offset + 28)),
                                Double(readFloatLE(data, offset: offset + 32)))
        let scale = Vector3D(Double(readFloatLE(data, offset: offset + 36)),
                             Double(readFloatLE(data, offset: offset + 40)),
                             Double(readFloatLE(data, offset: offset + 44)))
        guard pointID >= 0, variantFloat.isFinite, variantFloat >= 0, variantFloat <= Float(Int32.max),
              variantFloat.rounded() == variantFloat,
              position.isFinite, rotation.isFinite, scale.isFinite,
              scale.x != 0, scale.y != 0, scale.z != 0 else {
            throw RangeTurfSpatialStreamError.invalidRecord
        }
        return RangeTurfRecord(sourcePointID: pointID, positionRK: position,
                               prototypeVariant: Int(variantFloat), rotationNative: rotation, scaleNative: scale)
    }

    private static func readUInt64LE(_ data: Data, offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for byte in 0..<8 { value |= UInt64(data[offset + byte]) << UInt64(byte * 8) }
        return value
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for byte in 0..<4 { value |= UInt32(data[offset + byte]) << UInt32(byte * 8) }
        return value
    }

    private static func readFloatLE(_ data: Data, offset: Int) -> Float {
        Float(bitPattern: readUInt32LE(data, offset: offset))
    }
}

public struct RangeTurfResidentBlock: Equatable, Sendable {
    public let blockIndex: Int
    public let records: [RangeTurfRecord]
    public let residentBytes: Int64
}

public struct RangeTurfSpatialCacheStats: Equatable, Sendable {
    public let residentBytes: Int64
    public let residentBlockCount: Int
    public let cacheHits: Int
    public let cacheMisses: Int
    public let evictions: Int
}

/// Bounded selected-block cache.  `residentBytes` accounts for the decoded
/// index plus the byte-range payload and both CPU record storage and the
/// caller's GPU instance allocation estimate; raw `.p29points` size alone is
/// never used as a working-set budget.
public final class RangeTurfSpatialBlockCache: @unchecked Sendable {
    private struct Entry {
        let records: [RangeTurfRecord]
        let bytes: Int64
        var lastUse: UInt64
    }

    public let stream: RangeTurfSpatialStream
    public let maxResidentBytes: Int64
    public let gpuBytesPerInstance: Int64
    public let indexDecodedBytes: Int64
    private var entries: [Int: Entry] = [:]
    private var clock: UInt64 = 0
    private var hitCount = 0
    private var missCount = 0
    private var evictionCount = 0
    private let lock = NSLock()

    public init(stream: RangeTurfSpatialStream, indexDecodedBytes: Int64,
                maxResidentBytes: Int64, gpuBytesPerInstance: Int64) throws {
        guard indexDecodedBytes > 0, maxResidentBytes >= indexDecodedBytes,
              gpuBytesPerInstance > 0 else { throw RangeTurfSpatialStreamError.invalidSchema }
        self.stream = stream
        self.indexDecodedBytes = indexDecodedBytes
        self.maxResidentBytes = maxResidentBytes
        self.gpuBytesPerInstance = gpuBytesPerInstance
    }

    public var stats: RangeTurfSpatialCacheStats {
        lock.lock(); defer { lock.unlock() }
        return RangeTurfSpatialCacheStats(residentBytes: unlockedResidentBytes,
                                          residentBlockCount: entries.count,
                                          cacheHits: hitCount,
                                          cacheMisses: missCount,
                                          evictions: evictionCount)
    }

    public var residentBlockIndices: Set<Int> { lock.lock(); defer { lock.unlock() }; return Set(entries.keys) }

    private var unlockedResidentBytes: Int64 {
        indexDecodedBytes + entries.values.reduce(0) { $0 + $1.bytes }
    }

    public var residentBytes: Int64 { lock.lock(); defer { lock.unlock() }; return unlockedResidentBytes }

    /// The exact byte range that a cache miss would read for a block.  This is
    /// intentionally separate from `RangeTurfResidentBlock.residentBytes`,
    /// which also includes decoded CPU records and the caller's GPU estimate.
    /// Callers that enforce a camera I/O budget must query this before asking
    /// `block(in:)` to decode the payload.
    public func estimatedReadBytes(blockIndex: Int) throws -> Int64 {
        guard let block = stream.index.blocks.first(where: { $0.blockIndex == blockIndex }) else {
            throw RangeTurfSpatialStreamError.invalidBlock
        }
        return Int64(block.byteLength)
    }

    public func release(blockIndex: Int) {
        lock.lock(); defer { lock.unlock() }
        entries[blockIndex] = nil
    }

    public func removeAll() { lock.lock(); defer { lock.unlock() }; entries.removeAll(keepingCapacity: true) }

    public func load(blockIndex: Int) throws -> RangeTurfResidentBlock {
        lock.lock(); defer { lock.unlock() }
        guard let block = stream.index.blocks.first(where: { $0.blockIndex == blockIndex }) else {
            throw RangeTurfSpatialStreamError.invalidBlock
        }
        clock &+= 1
        if var entry = entries[blockIndex] {
            hitCount += 1
            entry.lastUse = clock
            entries[blockIndex] = entry
            return RangeTurfResidentBlock(blockIndex: blockIndex, records: entry.records, residentBytes: entry.bytes)
        }
        missCount += 1
        let records = try stream.readBlock(blockIndex)
        let cpuBytes = Int64(records.count * MemoryLayout<RangeTurfRecord>.stride)
        let bytes = Int64(block.byteLength) + cpuBytes + Int64(records.count) * gpuBytesPerInstance
        guard indexDecodedBytes + bytes <= maxResidentBytes else {
            throw RangeTurfSpatialStreamError.residentBudgetExceeded
        }
        while indexDecodedBytes + entries.values.reduce(0, { $0 + $1.bytes }) + bytes > maxResidentBytes,
              let victim = entries.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
            entries[victim] = nil
            evictionCount += 1
        }
        guard indexDecodedBytes + entries.values.reduce(0, { $0 + $1.bytes }) + bytes <= maxResidentBytes else {
            throw RangeTurfSpatialStreamError.residentBudgetExceeded
        }
        entries[blockIndex] = Entry(records: records, bytes: bytes, lastUse: clock)
        return RangeTurfResidentBlock(blockIndex: blockIndex, records: records, residentBytes: bytes)
    }

    public func blocks(in bounds: RangeTurfBounds, extraEnvelopeMeters: Double = 0) throws -> [RangeTurfResidentBlock] {
        let indices = try selectedBlockIndices(in: bounds, extraEnvelopeMeters: extraEnvelopeMeters)
        var outputBytes: Int64 = 0
        var result: [RangeTurfResidentBlock] = []
        result.reserveCapacity(indices.count)
        for index in indices {
            guard let block = try block(in: bounds, blockIndex: index, extraEnvelopeMeters: extraEnvelopeMeters) else { continue }
            outputBytes += Int64(block.records.count * MemoryLayout<RangeTurfRecord>.stride) + Int64(block.records.count) * gpuBytesPerInstance
            guard indexDecodedBytes + outputBytes <= maxResidentBytes else {
                throw RangeTurfSpatialStreamError.selectionBudgetExceeded
            }
            result.append(block)
        }
        return result
    }

    /// Returns only block identities. The caller can then process one block at
    /// a time and release its filtered records before reading the next one.
    public func selectedBlockIndices(in bounds: RangeTurfBounds, extraEnvelopeMeters: Double = 0) throws -> [Int] {
        guard extraEnvelopeMeters.isFinite, extraEnvelopeMeters >= 0 else { throw RangeTurfSpatialStreamError.invalidBounds }
        let envelope = stream.index.chunking.envelopeRadiusM + stream.index.chunking.conformanceEnvelopeM + extraEnvelopeMeters
        let candidateBounds = try bounds.expanded(by: envelope)
        return stream.index.selectedBlockIndices(for: candidateBounds)
    }

    public func block(in bounds: RangeTurfBounds, blockIndex: Int, extraEnvelopeMeters: Double = 0) throws -> RangeTurfResidentBlock? {
        guard extraEnvelopeMeters.isFinite, extraEnvelopeMeters >= 0 else { throw RangeTurfSpatialStreamError.invalidBounds }
        let envelope = stream.index.chunking.envelopeRadiusM + stream.index.chunking.conformanceEnvelopeM + extraEnvelopeMeters
        let candidateBounds = try bounds.expanded(by: envelope)
        let block = try load(blockIndex: blockIndex)
        let filtered = block.records.filter { record in
            candidateBounds.minimum.x <= record.positionRK.x && record.positionRK.x <= candidateBounds.maximum.x &&
            candidateBounds.minimum.y <= record.positionRK.y && record.positionRK.y <= candidateBounds.maximum.y &&
            candidateBounds.minimum.z <= record.positionRK.z && record.positionRK.z <= candidateBounds.maximum.z
        }
        guard !filtered.isEmpty else { return nil }
        return RangeTurfResidentBlock(blockIndex: blockIndex, records: filtered, residentBytes: block.residentBytes)
    }
}

/// Shared, portable preparation boundary for an admitted point stream. The
/// iOS loader and host fixture tests both call this exact contract: index
/// decode, source/descriptor shape checks, and bounded block-cache creation.
/// Hash verification remains a separate explicit step so callers can keep
/// heavy immutable-byte work off the main actor.
public struct RangeTurfSpatialLoadPreparation: @unchecked Sendable {
    public let stream: RangeTurfSpatialStream
    public let blockCache: RangeTurfSpatialBlockCache

    public static func prepare(indexData: Data, streamURL: URL,
                               descriptor: RangeBakedTurfSpatialStreamDescriptor) throws -> Self {
        let stream = try RangeTurfSpatialStream(indexData: indexData,
                                                streamURL: streamURL,
                                                expectedSourceHash: descriptor.sourceHash)
        if let mismatch = descriptorMismatch(stream: stream, indexData: indexData, descriptor: descriptor) {
            throw RangeTurfSpatialStreamError.invalidSchemaDetail("descriptorMismatch:\(mismatch)")
        }
        guard descriptor.indexDecodedBytes > 0 else {
            throw RangeTurfSpatialStreamError.invalidSchemaDetail("descriptor.indexDecodedBytes:expectedPositive")
        }
        guard descriptor.maxResidentBytes >= descriptor.indexDecodedBytes else {
            throw RangeTurfSpatialStreamError.invalidSchemaDetail(
                "descriptor.maxResidentBytes:expectedAtLeast=\(descriptor.indexDecodedBytes):actual=\(descriptor.maxResidentBytes)")
        }
        guard descriptor.gpuBytesPerInstance > 0 else {
            throw RangeTurfSpatialStreamError.invalidSchemaDetail("descriptor.gpuBytesPerInstance:expectedPositive")
        }
        let blockCache: RangeTurfSpatialBlockCache
        do {
            blockCache = try RangeTurfSpatialBlockCache(
                stream: stream,
                indexDecodedBytes: descriptor.indexDecodedBytes,
                maxResidentBytes: descriptor.maxResidentBytes,
                gpuBytesPerInstance: descriptor.gpuBytesPerInstance)
        } catch let error as RangeTurfSpatialStreamError {
            throw RangeTurfSpatialStreamError.invalidSchemaDetail(
                "descriptor.cache:\(error.diagnosticDescription)")
        }
        return Self(stream: stream, blockCache: blockCache)
    }

    private static func descriptorMismatch(
        stream: RangeTurfSpatialStream,
        indexData: Data,
        descriptor: RangeBakedTurfSpatialStreamDescriptor
    ) -> String? {
        if stream.index.pointCount != descriptor.pointCount {
            return "pointCount:expected=\(descriptor.pointCount):actual=\(stream.index.pointCount)"
        }
        if stream.index.blockCount != descriptor.blockCount {
            return "blockCount:expected=\(descriptor.blockCount):actual=\(stream.index.blockCount)"
        }
        if stream.index.stream.recordBytes != descriptor.recordBytes {
            return "recordBytes:expected=\(descriptor.recordBytes):actual=\(stream.index.stream.recordBytes)"
        }
        if stream.index.stream.headerBytes != descriptor.headerBytes {
            return "headerBytes:expected=\(descriptor.headerBytes):actual=\(stream.index.stream.headerBytes)"
        }
        if stream.index.stream.sha256.caseInsensitiveCompare(descriptor.streamSHA256) != .orderedSame {
            return "streamSHA256:mismatch"
        }
        if stream.index.chunking.blockRecords != descriptor.blockRecords {
            return "blockRecords:expected=\(descriptor.blockRecords):actual=\(stream.index.chunking.blockRecords)"
        }
        let tolerance = max(1e-9, descriptor.cellSizeMeters * 1e-7)
        if abs(stream.index.chunking.cellSizeM - descriptor.cellSizeMeters) > tolerance {
            return "cellSizeMeters:expected=\(descriptor.cellSizeMeters):actual=\(stream.index.chunking.cellSizeM)"
        }
        if Int64(indexData.count) > descriptor.indexDecodedBytes {
            return "indexDecodedBytes:expectedAtLeast=\(indexData.count):actual=\(descriptor.indexDecodedBytes)"
        }
        if let block = stream.index.blocks.first(where: { Int64($0.byteLength) > descriptor.maxBlockDecodedBytes }) {
            return "maxBlockDecodedBytes:block=\(block.blockIndex):expectedAtLeast=\(block.byteLength):actual=\(descriptor.maxBlockDecodedBytes)"
        }
        return nil
    }

    private init(stream: RangeTurfSpatialStream, blockCache: RangeTurfSpatialBlockCache) {
        self.stream = stream
        self.blockCache = blockCache
    }
}

/// Stable grouping identity for the MeshInstancesComponent/GPU stream.
/// A block is an I/O/residency unit, while variant/LOD/material define a draw
/// batch; blocks never force one LOD for every record.
public struct RangeTurfBatchKey: Hashable, Sendable {
    public let streamID: String
    public let blockIndex: Int
    public let prototypeVariant: Int
    public let lodID: String
    public let materialBindingID: String

    public init(streamID: String, blockIndex: Int, prototypeVariant: Int, lodID: String,
                materialBindingID: String) {
        self.streamID = streamID; self.blockIndex = blockIndex; self.prototypeVariant = prototypeVariant
        self.lodID = lodID; self.materialBindingID = materialBindingID
    }
}

public struct RangeTurfInstanceBatch: Sendable {
    public let key: RangeTurfBatchKey
    public let records: [RangeTurfRecord]

    public init(key: RangeTurfBatchKey, records: [RangeTurfRecord]) {
        self.key = key; self.records = records
    }
}

public enum RangeTurfInstanceBatcher {
    public static func group(_ records: [RangeTurfRecord], streamID: String, blockIndex: Int,
                             lodID: (RangeTurfRecord) -> String,
                             materialBindingID: (RangeTurfRecord) -> String) -> [RangeTurfInstanceBatch] {
        var grouped: [RangeTurfBatchKey: [RangeTurfRecord]] = [:]
        for record in records {
            let key = RangeTurfBatchKey(streamID: streamID, blockIndex: blockIndex,
                                        prototypeVariant: record.prototypeVariant,
                                        lodID: lodID(record), materialBindingID: materialBindingID(record))
            grouped[key, default: []].append(record)
        }
        return grouped.keys.sorted {
            if $0.prototypeVariant != $1.prototypeVariant { return $0.prototypeVariant < $1.prototypeVariant }
            if $0.lodID != $1.lodID { return $0.lodID < $1.lodID }
            if $0.materialBindingID != $1.materialBindingID { return $0.materialBindingID < $1.materialBindingID }
            return $0.streamID < $1.streamID || ($0.streamID == $1.streamID && $0.blockIndex < $1.blockIndex)
        }.map { RangeTurfInstanceBatch(key: $0, records: grouped[$0] ?? []) }
    }
}
