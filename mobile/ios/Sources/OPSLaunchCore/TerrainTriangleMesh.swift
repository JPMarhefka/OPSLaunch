// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Defines what a physics query does when a ball leaves the imported floor.
/// `reject` is the production policy: Blender floors must cover every playable
/// and plausible ball path. Clamping is available only for explicitly bounded
/// previews and never silently changes the default contract.
public enum TerrainMeshOutsideBehavior: String, Codable, Equatable, Sendable {
    case reject
    case clampToNearestTriangle
}

public enum TerrainTriangleMeshError: Error, Equatable, Sendable {
    case emptyMesh
    case invalidVertex
    case invalidIndex
    case invalidTriangle
    case duplicateTriangle
    case discontinuousSeam
    case tooManyVertices
    case tooManyTriangles
    case ambiguousXYCoverage
    case outsideCoverage
}

public struct TerrainMeshSample: Codable, Equatable, Sendable {
    public let position: Vector3D
    public let heightMeters: Double
    public let normal: Vector3D
    public let triangleIndex: Int

    public init(position: Vector3D, normal: Vector3D, triangleIndex: Int) {
        self.position = position
        self.heightMeters = position.z
        self.normal = normal
        self.triangleIndex = triangleIndex
    }
}

/// An indexed, low-poly floor imported in OPS world metres (`x` downrange,
/// `y` right, `z` up). The XY projection must be a height field: triangle
/// interiors may not overlap. Queries use the first matching triangle in
/// encoded index order, making shared-edge seams deterministic.
public struct TerrainTriangleMesh: Codable, Equatable, Sendable {
    public let vertices: [Vector3D]
    public let indices: [UInt32]
    public let outsideBehavior: TerrainMeshOutsideBehavior

    private let boundsMinimum: TerrainPoint2D
    private let boundsMaximum: TerrainPoint2D
    private let bucketColumns: Int
    private let bucketRows: Int
    private let buckets: [Int: [Int]]

    private static let maximumVertices = 65_536
    private static let maximumTriangles = 16_384
    // Keep import coordinates in a range where bucket arithmetic and the
    // geometric predicates remain bounded.  OPS world coordinates are metres;
    // this is far beyond any playable range while preventing malformed finite
    // JSON values from reaching integer bucket conversion.
    private static let maximumCoordinateMagnitude = 1e7
    private static let barycentricTolerance = 1e-10

    public init(vertices: [Vector3D], indices: [UInt32], outsideBehavior: TerrainMeshOutsideBehavior = .reject) throws {
        guard !vertices.isEmpty, !indices.isEmpty, indices.count.isMultiple(of: 3) else { throw TerrainTriangleMeshError.emptyMesh }
        guard vertices.count <= Self.maximumVertices else { throw TerrainTriangleMeshError.tooManyVertices }
        guard indices.count / 3 <= Self.maximumTriangles else { throw TerrainTriangleMeshError.tooManyTriangles }
        guard vertices.allSatisfy({
            $0.isFinite && abs($0.x) <= Self.maximumCoordinateMagnitude &&
            abs($0.y) <= Self.maximumCoordinateMagnitude && abs($0.z) <= Self.maximumCoordinateMagnitude
        }) else { throw TerrainTriangleMeshError.invalidVertex }
        var seen = Set<String>()
        var seamHeights: [String: Double] = [:]
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for vertex in vertices {
            minX = min(minX, vertex.x); minY = min(minY, vertex.y)
            maxX = max(maxX, vertex.x); maxY = max(maxY, vertex.y)
            // Use exact coordinate bit patterns for seam identity. This avoids
            // integer conversion traps for very large finite import values;
            // near-coincident vertices are handled by the overlap validator.
            let seamKey = "\(vertex.x.bitPattern):\(vertex.y.bitPattern)"
            if let height = seamHeights[seamKey], abs(height - vertex.z) > 1e-8 { throw TerrainTriangleMeshError.discontinuousSeam }
            seamHeights[seamKey] = vertex.z
        }
        var triangleBounds: [(minX: Double, minY: Double, maxX: Double, maxY: Double)] = []
        for triangle in 0..<(indices.count / 3) {
            let aIndex = Int(indices[triangle * 3]), bIndex = Int(indices[triangle * 3 + 1]), cIndex = Int(indices[triangle * 3 + 2])
            guard aIndex < vertices.count && bIndex < vertices.count && cIndex < vertices.count else { throw TerrainTriangleMeshError.invalidIndex }
            guard aIndex != bIndex && bIndex != cIndex && aIndex != cIndex else { throw TerrainTriangleMeshError.invalidTriangle }
            let a = vertices[aIndex], b = vertices[bIndex], c = vertices[cIndex]
            let ab = b - a, ac = c - a
            let cross = ab.cross(ac)
            guard cross.magnitude > 1e-12 && cross.isFinite, cross.z > 1e-12 else { throw TerrainTriangleMeshError.invalidTriangle }
            let key = [aIndex, bIndex, cIndex].sorted().map(String.init).joined(separator: ",")
            guard seen.insert(key).inserted else { throw TerrainTriangleMeshError.duplicateTriangle }
            triangleBounds.append((min(a.x, min(b.x, c.x)), min(a.y, min(b.y, c.y)), max(a.x, max(b.x, c.x)), max(a.y, max(b.y, c.y))))
        }
        let columns = max(1, min(64, Int(Double(indices.count / 3).squareRoot().rounded(.up))))
        let rows = columns
        self.vertices = vertices
        self.indices = indices
        self.outsideBehavior = outsideBehavior
        self.boundsMinimum = TerrainPoint2D(minX, minY)
        self.boundsMaximum = TerrainPoint2D(maxX, maxY)
        self.bucketColumns = columns
        self.bucketRows = rows
        self.buckets = Self.makeBuckets(boundsMinimum: self.boundsMinimum, boundsMaximum: self.boundsMaximum, columns: columns, rows: rows, triangleBounds: triangleBounds)

        // Reject true XY interior overlaps. Candidate pairs come from the
        // bounded spatial buckets, so import cost stays close to local mesh
        // density instead of O(n²) for a large Blender floor.
        var checkedPairs = Set<Int64>()
        for candidates in self.buckets.values {
            for i in candidates {
                for j in candidates where j > i {
                    let pair = (Int64(i) << 32) | Int64(j)
                    guard checkedPairs.insert(pair).inserted else { continue }
                let lhs = triangleBounds[i], rhs = triangleBounds[j]
                guard lhs.maxX > rhs.minX + 1e-10 && rhs.maxX > lhs.minX + 1e-10 && lhs.maxY > rhs.minY + 1e-10 && rhs.maxY > lhs.minY + 1e-10 else { continue }
                let ia = Int(indices[i * 3]), ib = Int(indices[i * 3 + 1]), ic = Int(indices[i * 3 + 2])
                let ja = Int(indices[j * 3]), jb = Int(indices[j * 3 + 1]), jc = Int(indices[j * 3 + 2])
                let ci = TerrainPoint2D((vertices[ia].x + vertices[ib].x + vertices[ic].x) / 3, (vertices[ia].y + vertices[ib].y + vertices[ic].y) / 3)
                let cj = TerrainPoint2D((vertices[ja].x + vertices[jb].x + vertices[jc].x) / 3, (vertices[ja].y + vertices[jb].y + vertices[jc].y) / 3)
                let lhsPoints = [TerrainPoint2D(vertices[ia].x, vertices[ia].y), TerrainPoint2D(vertices[ib].x, vertices[ib].y), TerrainPoint2D(vertices[ic].x, vertices[ic].y)]
                let rhsPoints = [TerrainPoint2D(vertices[ja].x, vertices[ja].y), TerrainPoint2D(vertices[jb].x, vertices[jb].y), TerrainPoint2D(vertices[jc].x, vertices[jc].y)]
                if Self.containsStrict(ci, points: rhsPoints) || Self.containsStrict(cj, points: lhsPoints) || Self.edgesCross(lhsPoints, rhsPoints) {
                    throw TerrainTriangleMeshError.ambiguousXYCoverage
                }
            }
            }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(vertices: c.decode([Vector3D].self, forKey: .vertices), indices: c.decode([UInt32].self, forKey: .indices), outsideBehavior: c.decodeIfPresent(TerrainMeshOutsideBehavior.self, forKey: .outsideBehavior) ?? .reject)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(vertices, forKey: .vertices); try c.encode(indices, forKey: .indices); try c.encode(outsideBehavior, forKey: .outsideBehavior)
    }

    private enum CodingKeys: String, CodingKey { case vertices, indices, outsideBehavior }

    public var triangleCount: Int { indices.count / 3 }
    public var xyBounds: (minimum: TerrainPoint2D, maximum: TerrainPoint2D) { (boundsMinimum, boundsMaximum) }

    public func validatedSample(at point: TerrainPoint2D) throws -> TerrainMeshSample {
        guard point.isFinite else { throw TerrainTriangleMeshError.outsideCoverage }
        if let value = sample(at: point) { return value }
        throw TerrainTriangleMeshError.outsideCoverage
    }

    public func height(at point: TerrainPoint2D) -> Double? { sample(at: point)?.heightMeters }
    public func normal(at point: TerrainPoint2D) -> Vector3D? { sample(at: point)?.normal }

    public func sample(at point: TerrainPoint2D) -> TerrainMeshSample? {
        guard point.isFinite else { return nil }
        let candidates = candidateTriangles(for: point)
        for triangle in candidates {
            if let value = sample(point: point, triangleIndex: triangle) { return value }
        }
        guard outsideBehavior == .clampToNearestTriangle else { return nil }
        var best: (distance: Double, sample: TerrainMeshSample)?
        for triangle in 0..<triangleCount {
            let projection = closestPoint(to: point, triangleIndex: triangle)
            let distance = hypot(projection.x - point.x, projection.y - point.y)
            if best == nil || distance < best!.distance - 1e-12 || (abs(distance - best!.distance) <= 1e-12 && triangle < best!.sample.triangleIndex) {
                best = (distance, sample(point: projection, triangleIndex: triangle)!)
            }
        }
        return best?.sample
    }

    private func candidateTriangles(for point: TerrainPoint2D) -> [Int] {
        // Out-of-bounds points use the explicit outside policy below.  Do not
        // feed arbitrary finite coordinates into Int conversion here.
        guard point.x >= boundsMinimum.x, point.x <= boundsMaximum.x,
              point.y >= boundsMinimum.y, point.y <= boundsMaximum.y else { return [] }
        let width = max(1e-12, boundsMaximum.x - boundsMinimum.x), height = max(1e-12, boundsMaximum.y - boundsMinimum.y)
        let column = min(bucketColumns - 1, max(0, Int(((point.x - boundsMinimum.x) / width) * Double(bucketColumns))))
        let row = min(bucketRows - 1, max(0, Int(((point.y - boundsMinimum.y) / height) * Double(bucketRows))))
        return buckets[row * bucketColumns + column] ?? Array(0..<triangleCount)
    }

    private func sample(point: TerrainPoint2D, triangleIndex: Int) -> TerrainMeshSample? {
        let ia = Int(indices[triangleIndex * 3]), ib = Int(indices[triangleIndex * 3 + 1]), ic = Int(indices[triangleIndex * 3 + 2])
        let a = vertices[ia], b = vertices[ib], c = vertices[ic]
        let denominator = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
        guard abs(denominator) > 1e-15 else { return nil }
        let wa = ((b.y - c.y) * (point.x - c.x) + (c.x - b.x) * (point.y - c.y)) / denominator
        let wb = ((c.y - a.y) * (point.x - c.x) + (a.x - c.x) * (point.y - c.y)) / denominator
        let wc = 1 - wa - wb
        guard wa >= -Self.barycentricTolerance && wb >= -Self.barycentricTolerance && wc >= -Self.barycentricTolerance else { return nil }
        let z = wa * a.z + wb * b.z + wc * c.z
        let n = (b - a).cross(c - a).normalized()!
        return TerrainMeshSample(position: Vector3D(point.x, point.y, z), normal: n, triangleIndex: triangleIndex)
    }

    private func closestPoint(to point: TerrainPoint2D, triangleIndex: Int) -> TerrainPoint2D {
        let ia = Int(indices[triangleIndex * 3]), ib = Int(indices[triangleIndex * 3 + 1]), ic = Int(indices[triangleIndex * 3 + 2])
        let vertices2D = [TerrainPoint2D(vertices[ia].x, vertices[ia].y), TerrainPoint2D(vertices[ib].x, vertices[ib].y), TerrainPoint2D(vertices[ic].x, vertices[ic].y)]
        var best = vertices2D[0], bestDistance = hypot(best.x - point.x, best.y - point.y)
        for i in 0..<3 {
            let a = vertices2D[i], b = vertices2D[(i + 1) % 3], dx = b.x - a.x, dy = b.y - a.y
            let denominator = dx * dx + dy * dy
            let t = denominator > 0 ? min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / denominator)) : 0
            let candidate = TerrainPoint2D(a.x + t * dx, a.y + t * dy), distance = hypot(candidate.x - point.x, candidate.y - point.y)
            if distance < bestDistance { best = candidate; bestDistance = distance }
        }
        return best
    }

    private static func containsStrict(_ p: TerrainPoint2D, points: [TerrainPoint2D]) -> Bool {
        let a = points[0], b = points[1], c = points[2]
        let denominator = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
        guard abs(denominator) > 1e-15 else { return false }
        let wa = ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / denominator
        let wb = ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / denominator
        let wc = 1 - wa - wb
        return wa > 1e-8 && wb > 1e-8 && wc > 1e-8
    }

    private static func edgesCross(_ lhs: [TerrainPoint2D], _ rhs: [TerrainPoint2D]) -> Bool {
        func orientation(_ a: TerrainPoint2D, _ b: TerrainPoint2D, _ c: TerrainPoint2D) -> Double { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        func proper(_ a: TerrainPoint2D, _ b: TerrainPoint2D, _ c: TerrainPoint2D, _ d: TerrainPoint2D) -> Bool {
            let abC = orientation(a, b, c), abD = orientation(a, b, d), cdA = orientation(c, d, a), cdB = orientation(c, d, b)
            return (abC > 1e-10 && abD < -1e-10 || abC < -1e-10 && abD > 1e-10) && (cdA > 1e-10 && cdB < -1e-10 || cdA < -1e-10 && cdB > 1e-10)
        }
        for i in 0..<3 { for j in 0..<3 where proper(lhs[i], lhs[(i + 1) % 3], rhs[j], rhs[(j + 1) % 3]) { return true } }
        return false
    }

    private static func makeBuckets(boundsMinimum: TerrainPoint2D, boundsMaximum: TerrainPoint2D, columns: Int, rows: Int, triangleBounds: [(minX: Double, minY: Double, maxX: Double, maxY: Double)]) -> [Int: [Int]] {
        let width = max(1e-12, boundsMaximum.x - boundsMinimum.x), height = max(1e-12, boundsMaximum.y - boundsMinimum.y)
        var result: [Int: [Int]] = [:]
        for (triangle, bounds) in triangleBounds.enumerated() {
            let x0 = min(columns - 1, max(0, Int(((bounds.minX - boundsMinimum.x) / width) * Double(columns))))
            let x1 = min(columns - 1, max(0, Int(((bounds.maxX - boundsMinimum.x) / width) * Double(columns))))
            let y0 = min(rows - 1, max(0, Int(((bounds.minY - boundsMinimum.y) / height) * Double(rows))))
            let y1 = min(rows - 1, max(0, Int(((bounds.maxY - boundsMinimum.y) / height) * Double(rows))))
            for y in y0...y1 { for x in x0...x1 { result[y * columns + x, default: []].append(triangle) } }
        }
        return result
    }
}

public enum TerrainRollPolicy: String, Codable, Equatable, Sendable {
    case standard
    case challengeGradeAware
}

public struct TerrainContract: Codable, Equatable, Sendable {
    public let surfaceMap: TerrainSurfaceMap
    public let floorMesh: TerrainTriangleMesh
    public let rollPolicy: TerrainRollPolicy

    public init(surfaceMap: TerrainSurfaceMap, floorMesh: TerrainTriangleMesh,
                rollPolicy: TerrainRollPolicy = .standard) {
        self.surfaceMap = surfaceMap
        self.floorMesh = floorMesh
        self.rollPolicy = rollPolicy
    }

    public func sample(at point: TerrainPoint2D) -> (height: Double, normal: Vector3D, surface: TerrainSurfaceSample, triangleIndex: Int)? {
        guard let terrain = floorMesh.sample(at: point) else { return nil }
        return (terrain.heightMeters, terrain.normal, surfaceMap.sample(at: point), terrain.triangleIndex)
    }

    public func validatedSample(at point: TerrainPoint2D) throws -> (height: Double, normal: Vector3D, surface: TerrainSurfaceSample, triangleIndex: Int) {
        guard let value = sample(at: point) else { throw TerrainTriangleMeshError.outsideCoverage }
        return value
    }

    // Keep the on-disk terrain contract byte-compatible with existing
    // manifests. The roll policy is selected by the owning scene manifest and
    // is runtime behavior, not imported geometry data.
    private enum CodingKeys: String, CodingKey { case surfaceMap, floorMesh, rollPolicy }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(surfaceMap: try container.decode(TerrainSurfaceMap.self, forKey: .surfaceMap),
                  floorMesh: try container.decode(TerrainTriangleMesh.self, forKey: .floorMesh),
                  rollPolicy: try container.decodeIfPresent(TerrainRollPolicy.self, forKey: .rollPolicy) ?? .standard)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(surfaceMap, forKey: .surfaceMap)
        try container.encode(floorMesh, forKey: .floorMesh)
        if rollPolicy != .standard {
            try container.encode(rollPolicy, forKey: .rollPolicy)
        }
    }
}

/// Import-facing aliases used by scene loaders that call the same data a
/// height mesh or floor mesh.
public typealias TerrainHeightMesh = TerrainTriangleMesh
public typealias TerrainFloorMesh = TerrainTriangleMesh
