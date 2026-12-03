// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// A flat, renderer-neutral patch. Coordinates remain in the manifest's OPS
/// frame so the RealityKit adapter is the only place that knows about axes.
public struct RangeFlatTerrainPatch: Equatable, Sendable {
    public let id: String
    public let surfaceKind: GroundSurfaceKind
    public let vertices: [Vector3D]
    public let indices: [UInt32]
    public let samplePoint: TerrainPoint2D
    public let xRange: ClosedRange<Double>

    public init(id: String, surfaceKind: GroundSurfaceKind, vertices: [Vector3D], indices: [UInt32], samplePoint: TerrainPoint2D, xRange: ClosedRange<Double>) {
        self.id = id
        self.surfaceKind = surfaceKind
        self.vertices = vertices
        self.indices = indices
        self.samplePoint = samplePoint
        self.xRange = xRange
    }
}

public enum RangeFlatTerrainMeshError: Error, Equatable, Sendable {
    case unsupportedCircleRegion(String)
    case complexityExceeded
    case invalidGeometry
    case indexOverflow
    case heightAwareTerrainRequiresDirectMesh
}

public struct RangeFlatTerrainMesh: Equatable, Sendable {
    public let patches: [RangeFlatTerrainPatch]

    public init(patches: [RangeFlatTerrainPatch]) { self.patches = patches }
    public var vertices: [Vector3D] { patches.flatMap(\.vertices) }
    public var indices: [UInt32] {
        var result: [UInt32] = []
        var offset: UInt32 = 0
        for patch in patches {
            result.append(contentsOf: patch.indices.map { $0 + offset })
            offset += UInt32(patch.vertices.count)
        }
        return result
    }
    public var materialSurfaceKinds: [GroundSurfaceKind] { patches.map(\.surfaceKind) }
}

/// Partitions the scenery rectangle using vertical slabs. Every slab boundary
/// is at a manifest shape vertex; within a slab each polygon edge is a line,
/// so adjacent trapezoids share an edge and never require a z offset.
public enum RangeFlatTerrainMeshBuilder {
    private static let maximumEdges = 4096
    private static let maximumCuts = 8192
    private static let maximumPatches = 200_000
    private struct Segment {
        let a: TerrainPoint2D
        let b: TerrainPoint2D
    }
    private struct Boundary {
        let y0: Double
        let y1: Double
        let ym: Double
    }

    public static func build(manifest: RangeSceneManifest, additionalBoundaries: [TerrainRegionShape] = []) throws -> RangeFlatTerrainMesh {
        guard manifest.physicsMode == .flatV1 else { throw RangeFlatTerrainMeshError.heightAwareTerrainRequiresDirectMesh }
        let minX = manifest.sceneryBounds.minimum.x
        let maxX = manifest.sceneryBounds.maximum.x
        let allSegments = try segments(for: manifest.terrainMap.regions) + segments(for: additionalBoundaries)
        guard allSegments.count <= maximumEdges else { throw RangeFlatTerrainMeshError.complexityExceeded }
        var xCuts = [minX, maxX]
        for segment in allSegments {
            xCuts.append(segment.a.x)
            xCuts.append(segment.b.x)
        }
        for i in allSegments.indices {
            for j in allSegments.indices.dropFirst(i + 1) {
                if let x = intersectionX(allSegments[i], allSegments[j]) { xCuts.append(x) }
            }
        }
        xCuts = uniqueSorted(xCuts)
        guard xCuts.count <= maximumCuts else { throw RangeFlatTerrainMeshError.complexityExceeded }

        var patches: [RangeFlatTerrainPatch] = []
        for slab in 0..<(xCuts.count - 1) {
            let x0 = xCuts[slab]
            let x1 = xCuts[slab + 1]
            guard x1 - x0 > 1e-8 else { continue }
            let xm = (x0 + x1) * 0.5
            var boundaries = [Boundary(y0: manifest.sceneryBounds.minimum.y, y1: manifest.sceneryBounds.minimum.y, ym: manifest.sceneryBounds.minimum.y), Boundary(y0: manifest.sceneryBounds.maximum.y, y1: manifest.sceneryBounds.maximum.y, ym: manifest.sceneryBounds.maximum.y)]
            for segment in allSegments {
                let dx = segment.b.x - segment.a.x
                guard abs(dx) > 1e-10 else { continue }
                let t = (xm - segment.a.x) / dx
                guard t > -1e-10 && t < 1 + 1e-10 else { continue }
                let ym = segment.a.y + t * (segment.b.y - segment.a.y)
                let y0 = segment.a.y + ((x0 - segment.a.x) / dx) * (segment.b.y - segment.a.y)
                let y1 = segment.a.y + ((x1 - segment.a.x) / dx) * (segment.b.y - segment.a.y)
                guard ym.isFinite && y0.isFinite && y1.isFinite else { continue }
                boundaries.append(Boundary(y0: y0, y1: y1, ym: ym))
            }
            boundaries.sort { $0.ym < $1.ym }
            var unique: [Boundary] = []
            for boundary in boundaries where unique.last.map({ abs($0.ym - boundary.ym) > 1e-8 }) ?? true {
                unique.append(boundary)
            }
            guard unique.count > 1 else { continue }
            for interval in 0..<(unique.count - 1) {
                let lower = unique[interval]
                let upper = unique[interval + 1]
                let sample = TerrainPoint2D(xm, (lower.ym + upper.ym) * 0.5)
                let surface = manifest.terrainMap.sample(at: sample)
                let lowerY0 = min(lower.y0, upper.y0)
                let upperY0 = max(lower.y0, upper.y0)
                let lowerY1 = min(lower.y1, upper.y1)
                let upperY1 = max(lower.y1, upper.y1)
                guard upperY0 - lowerY0 > 1e-8 || upperY1 - lowerY1 > 1e-8 else { continue }
                let vertices = [
                    Vector3D(x0, lowerY0, 0), Vector3D(x1, lowerY1, 0),
                    Vector3D(x1, upperY1, 0), Vector3D(x0, upperY0, 0)
                ]
                guard patches.count < maximumPatches else { throw RangeFlatTerrainMeshError.complexityExceeded }
                patches.append(RangeFlatTerrainPatch(id: "flat.\(slab).\(interval)", surfaceKind: surface.kind, vertices: vertices, indices: [0, 2, 1, 0, 3, 2], samplePoint: sample, xRange: x0...x1))
            }
        }
        return RangeFlatTerrainMesh(patches: patches)
    }

    private static func uniqueSorted(_ values: [Double]) -> [Double] {
        values.filter(\.isFinite).sorted().reduce(into: [Double]()) { result, value in
            if result.last.map({ abs($0 - value) > 1e-8 }) ?? true { result.append(value) }
        }
    }

    private static func segments(for regions: [TerrainSurfaceRegion]) throws -> [Segment] {
        var result: [Segment] = []
        for region in regions {
            result.append(contentsOf: try segments(for: [region.shape], circleName: region.id))
        }
        return result
    }

    private static func segments(for shapes: [TerrainRegionShape]) throws -> [Segment] {
        var result: [Segment] = []
        for shape in shapes {
            result.append(contentsOf: try segments(for: [shape], circleName: "additional"))
        }
        return result
    }

    private static func segments(for shapes: [TerrainRegionShape], circleName: String) throws -> [Segment] {
        var result: [Segment] = []
        for shape in shapes {
            switch shape {
            case let .rectangle(minimum, maximum):
                let points = [TerrainPoint2D(minimum.x, minimum.y), TerrainPoint2D(maximum.x, minimum.y), TerrainPoint2D(maximum.x, maximum.y), TerrainPoint2D(minimum.x, maximum.y)]
                result.append(contentsOf: zip(points, points.dropFirst() + [points[0]]).map(Segment.init))
            case let .polygon(vertices):
                guard vertices.count <= maximumEdges else { throw RangeFlatTerrainMeshError.complexityExceeded }
                result.append(contentsOf: zip(vertices, vertices.dropFirst() + [vertices[0]]).map(Segment.init))
            case let .circle(center, radius):
                _ = center; _ = radius
                throw RangeFlatTerrainMeshError.unsupportedCircleRegion(circleName)
            }
        }
        return result
    }

    private static func intersectionX(_ lhs: Segment, _ rhs: Segment) -> Double? {
        let r = TerrainPoint2D(lhs.b.x - lhs.a.x, lhs.b.y - lhs.a.y)
        let s = TerrainPoint2D(rhs.b.x - rhs.a.x, rhs.b.y - rhs.a.y)
        let denominator = r.x * s.y - r.y * s.x
        guard abs(denominator) > 1e-12 else { return nil }
        let qmp = TerrainPoint2D(rhs.a.x - lhs.a.x, rhs.a.y - lhs.a.y)
        let t = (qmp.x * s.y - qmp.y * s.x) / denominator
        let u = (qmp.x * r.y - qmp.y * r.x) / denominator
        guard t >= -1e-10 && t <= 1 + 1e-10 && u >= -1e-10 && u <= 1 + 1e-10 else { return nil }
        let x = lhs.a.x + t * r.x
        return x.isFinite ? x : nil
    }
}
