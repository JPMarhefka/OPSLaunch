// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct TerrainPoint2D: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public init(x: Double, y: Double) { self.init(x, y) }
    public var isFinite: Bool { x.isFinite && y.isFinite }
    public var isValid: Bool { isFinite }
}

public enum TerrainSurfaceMapError: Error, Equatable, Sendable {
    case invalidPoint, invalidShape, emptyRegionID, duplicateRegionID, tooManyRegions, invalidDefaultProfile
    case invalidSegment
}

public enum TerrainRegionShape: Codable, Equatable, Sendable {
    case circle(center: TerrainPoint2D, radius: Double)
    case rectangle(minimum: TerrainPoint2D, maximum: TerrainPoint2D)
    case polygon(vertices: [TerrainPoint2D])

    public func contains(_ point: TerrainPoint2D) -> Bool {
        switch self {
        case let .circle(center, radius):
            return hypot(point.x - center.x, point.y - center.y) <= radius + 1e-12
        case let .rectangle(minimum, maximum):
            return point.x >= minimum.x - 1e-12 && point.x <= maximum.x + 1e-12 && point.y >= minimum.y - 1e-12 && point.y <= maximum.y + 1e-12
        case let .polygon(vertices):
            var inside = false
            for index in vertices.indices {
                let a = vertices[index], b = vertices[(index + 1) % vertices.count]
                if TerrainRegionShape.onSegment(point, a, b) { return true }
                if (a.y > point.y) != (b.y > point.y) {
                    let crossingX = (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x
                    if point.x < crossingX { inside.toggle() }
                }
            }
            return inside
        }
    }

    fileprivate var isValid: Bool {
        switch self {
        case let .circle(center, radius):
            return center.isFinite && radius.isFinite && radius > 0
        case let .rectangle(minimum, maximum):
            return minimum.isFinite && maximum.isFinite && maximum.x > minimum.x && maximum.y > minimum.y
        case let .polygon(vertices):
            guard vertices.count >= 3 && vertices.allSatisfy(\.isFinite) else { return false }
            let area = zip(vertices, vertices.dropFirst() + [vertices[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
            return abs(area) > 1e-12
        }
    }

    private static func onSegment(_ p: TerrainPoint2D, _ a: TerrainPoint2D, _ b: TerrainPoint2D) -> Bool {
        let cross = (p.x - a.x) * (b.y - a.y) - (p.y - a.y) * (b.x - a.x)
        return abs(cross) <= 1e-12 && p.x >= min(a.x, b.x) - 1e-12 && p.x <= max(a.x, b.x) + 1e-12 && p.y >= min(a.y, b.y) - 1e-12 && p.y <= max(a.y, b.y) + 1e-12
    }

    private enum CodingKeys: String, CodingKey { case kind, center, radius, minimum, maximum, vertices }
    private enum Kind: String, Codable { case circle, rectangle, polygon }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .circle: self = .circle(center: try c.decode(TerrainPoint2D.self, forKey: .center), radius: try c.decode(Double.self, forKey: .radius))
        case .rectangle: self = .rectangle(minimum: try c.decode(TerrainPoint2D.self, forKey: .minimum), maximum: try c.decode(TerrainPoint2D.self, forKey: .maximum))
        case .polygon: self = .polygon(vertices: try c.decode([TerrainPoint2D].self, forKey: .vertices))
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .circle(center, radius): try c.encode(Kind.circle, forKey: .kind); try c.encode(center, forKey: .center); try c.encode(radius, forKey: .radius)
        case let .rectangle(minimum, maximum): try c.encode(Kind.rectangle, forKey: .kind); try c.encode(minimum, forKey: .minimum); try c.encode(maximum, forKey: .maximum)
        case let .polygon(vertices): try c.encode(Kind.polygon, forKey: .kind); try c.encode(vertices, forKey: .vertices)
        }
    }
}

public struct TerrainSurfaceRegion: Codable, Equatable, Sendable {
    public let id: String
    public let priority: Int
    public let shape: TerrainRegionShape
    public let profile: GroundSurfaceProfile
    public init(id: String, priority: Int, shape: TerrainRegionShape, profile: GroundSurfaceProfile) throws {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TerrainSurfaceMapError.emptyRegionID }
        guard shape.isValid else { throw TerrainSurfaceMapError.invalidShape }
        guard profile.isValid else { throw TerrainSurfaceMapError.invalidDefaultProfile }
        self.id = id; self.priority = priority; self.shape = shape; self.profile = profile
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: c.decode(String.self, forKey: .id), priority: c.decode(Int.self, forKey: .priority), shape: c.decode(TerrainRegionShape.self, forKey: .shape), profile: c.decode(GroundSurfaceProfile.self, forKey: .profile))
    }
    private enum CodingKeys: String, CodingKey { case id, priority, shape, profile }
}

public struct TerrainSurfaceSample: Codable, Equatable, Sendable {
    public let regionID: String?
    public let profile: GroundSurfaceProfile
    public init(regionID: String? = nil, profile: GroundSurfaceProfile) { self.regionID = regionID; self.profile = profile }
    public var kind: GroundSurfaceKind { profile.kind }
    public var surfaceKind: GroundSurfaceKind { profile.kind }
}

public struct TerrainSurfaceTransition: Codable, Equatable, Sendable {
    public let fraction: Double
    public let position: TerrainPoint2D
    public let from: TerrainSurfaceSample
    public let to: TerrainSurfaceSample
}

/// A normalized segment of a straight XY path with one resolved surface.
/// Fractions are measured from the path start, making this suitable for
/// sampling a ballistic arc at the exact interval boundaries rather than
/// deciding contact from an arbitrary simulation sample.
public struct TerrainSurfaceInterval: Equatable, Sendable {
    public let startFraction: Double
    public let endFraction: Double
    public let from: TerrainSurfaceSample
    public let to: TerrainSurfaceSample

    public init(startFraction: Double, endFraction: Double,
                from: TerrainSurfaceSample, to: TerrainSurfaceSample) {
        self.startFraction = startFraction
        self.endFraction = endFraction
        self.from = from
        self.to = to
    }
}

public struct TerrainSurfaceMap: Codable, Equatable, Sendable {
    public let defaultProfile: GroundSurfaceProfile
    public let regions: [TerrainSurfaceRegion]
    public var isValid: Bool { defaultProfile.isValid && regions.count <= 1024 && Set(regions.map(\.id)).count == regions.count }
    public init(defaultProfile: GroundSurfaceProfile, regions: [TerrainSurfaceRegion] = []) throws {
        guard defaultProfile.isValid else { throw TerrainSurfaceMapError.invalidDefaultProfile }
        guard regions.count <= 1024 else { throw TerrainSurfaceMapError.tooManyRegions }
        var ids = Set<String>()
        for region in regions {
            guard !region.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TerrainSurfaceMapError.emptyRegionID }
            guard ids.insert(region.id).inserted else { throw TerrainSurfaceMapError.duplicateRegionID }
        }
        self.defaultProfile = defaultProfile; self.regions = regions
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(defaultProfile: c.decode(GroundSurfaceProfile.self, forKey: .defaultProfile), regions: c.decode([TerrainSurfaceRegion].self, forKey: .regions))
    }
    private enum CodingKeys: String, CodingKey { case defaultProfile, regions }
    public static func uniform(_ surface: GroundSurfaceProfile) throws -> TerrainSurfaceMap {
        try TerrainSurfaceMap(defaultProfile: surface)
    }
    public func sample(at point: TerrainPoint2D) -> TerrainSurfaceSample {
        let selected = regions.enumerated().filter { $0.element.shape.contains(point) }.max { lhs, rhs in
            lhs.element.priority < rhs.element.priority || (lhs.element.priority == rhs.element.priority && lhs.offset > rhs.offset)
        }
        if let selected { return TerrainSurfaceSample(regionID: selected.element.id, profile: selected.element.profile) }
        return TerrainSurfaceSample(profile: defaultProfile)
    }
    public func sample(x: Double, y: Double) -> TerrainSurfaceSample { sample(at: TerrainPoint2D(x, y)) }
    public func sample(at position: Vector3D) -> TerrainSurfaceSample { sample(at: TerrainPoint2D(position.x, position.y)) }
    public func validatedSample(at point: TerrainPoint2D) throws -> TerrainSurfaceSample {
        guard point.isFinite else { throw TerrainSurfaceMapError.invalidPoint }
        return sample(at: point)
    }

    public func firstTransition(from start: TerrainPoint2D, to end: TerrainPoint2D) throws -> TerrainSurfaceTransition? {
        guard start.isFinite && end.isFinite else { throw TerrainSurfaceMapError.invalidSegment }
        let delta = TerrainPoint2D(end.x - start.x, end.y - start.y)
        guard delta.isFinite else { throw TerrainSurfaceMapError.invalidSegment }
        let candidates = regions.flatMap { boundaryFractions(for: $0.shape, start: start, delta: delta) }.filter { $0 > 1e-10 && $0 < 1 - 1e-10 }.sorted()
        var unique: [Double] = []
        for value in candidates where unique.last.map({ abs($0 - value) > 1e-10 }) ?? true { unique.append(value) }
        let all = [0] + unique + [1]
        for index in 0..<(all.count - 1) {
            let candidate = all[index + 1]
            let beforeFraction = (all[index] + candidate) / 2
            let afterFraction = index + 2 < all.count ? (candidate + all[index + 2]) / 2 : (candidate + 1) / 2
            let before = try validatedSample(at: point(start, fraction: beforeFraction, delta: delta))
            let after = try validatedSample(at: point(start, fraction: afterFraction, delta: delta))
            if before != after {
                let p = point(start, fraction: candidate, delta: delta)
                return TerrainSurfaceTransition(fraction: candidate, position: p, from: before, to: after)
            }
        }
        return nil
    }
    /// Returns the first transition, optionally restricted to a destination
    /// surface kind. Filtering is important for a long step that crosses
    /// rough/sand before entering a thin water polygon.
    public func firstSurfaceTransition(from start: TerrainPoint2D, to end: TerrainPoint2D,
                                       destinationKind: GroundSurfaceKind? = nil) throws -> TerrainSurfaceTransition? {
        let transitions = try allSurfaceTransitions(from: start, to: end)
        return transitions.first(where: { destinationKind == nil || $0.to.kind == destinationKind })
    }

    public func allSurfaceTransitions(from start: TerrainPoint2D, to end: TerrainPoint2D) throws -> [TerrainSurfaceTransition] {
        guard start.isFinite && end.isFinite else { throw TerrainSurfaceMapError.invalidSegment }
        let delta = TerrainPoint2D(end.x - start.x, end.y - start.y)
        guard delta.isFinite else { throw TerrainSurfaceMapError.invalidSegment }
        let candidates = regions.flatMap { boundaryFractions(for: $0.shape, start: start, delta: delta) }.filter { $0 > 1e-10 && $0 < 1 - 1e-10 }.sorted()
        var unique: [Double] = []
        for value in candidates where unique.last.map({ abs($0 - value) > 1e-10 }) ?? true { unique.append(value) }
        let all = [0] + unique + [1]
        var transitions: [TerrainSurfaceTransition] = []
        for index in 0..<(all.count - 1) {
            let candidate = all[index + 1]
            let beforeFraction = (all[index] + candidate) / 2
            let afterFraction = index + 2 < all.count ? (candidate + all[index + 2]) / 2 : (candidate + 1) / 2
            let before = try validatedSample(at: point(start, fraction: beforeFraction, delta: delta))
            let after = try validatedSample(at: point(start, fraction: afterFraction, delta: delta))
            if before != after {
                transitions.append(TerrainSurfaceTransition(fraction: candidate,
                                                             position: point(start, fraction: candidate, delta: delta),
                                                             from: before,
                                                             to: after))
            }
        }
        return transitions
    }

    /// Resolves every surface interval along a straight XY segment. Unlike a
    /// transition-only query this preserves the wet interval's start and end
    /// fractions, which height-aware bounce code uses to bracket actual floor
    /// contact. Shared-edge samples are intentionally taken at interval
    /// midpoints so a boundary does not choose the wrong priority region.
    public func surfaceIntervals(from start: TerrainPoint2D, to end: TerrainPoint2D) throws -> [TerrainSurfaceInterval] {
        guard start.isFinite && end.isFinite else { throw TerrainSurfaceMapError.invalidSegment }
        let delta = TerrainPoint2D(end.x - start.x, end.y - start.y)
        guard delta.isFinite else { throw TerrainSurfaceMapError.invalidSegment }
        let candidates = regions.flatMap { boundaryFractions(for: $0.shape, start: start, delta: delta) }
            .filter { $0 > 1e-10 && $0 < 1 - 1e-10 }
            .sorted()
        var unique: [Double] = []
        for value in candidates where unique.last.map({ abs($0 - value) > 1e-10 }) ?? true {
            unique.append(value)
        }
        let boundaries = [0.0] + unique + [1.0]
        var intervals: [TerrainSurfaceInterval] = []
        intervals.reserveCapacity(boundaries.count - 1)
        for index in 0..<(boundaries.count - 1) {
            let lower = boundaries[index]
            let upper = boundaries[index + 1]
            guard upper > lower else { continue }
            let midpoint = (lower + upper) * 0.5
            let sample = try validatedSample(at: point(start, fraction: midpoint, delta: delta))
            intervals.append(TerrainSurfaceInterval(startFraction: lower,
                                                     endFraction: upper,
                                                     from: sample,
                                                     to: sample))
        }
        return intervals
    }

    private func point(_ start: TerrainPoint2D, fraction: Double, delta: TerrainPoint2D) -> TerrainPoint2D { TerrainPoint2D(start.x + fraction * delta.x, start.y + fraction * delta.y) }
    private func boundaryFractions(for shape: TerrainRegionShape, start: TerrainPoint2D, delta: TerrainPoint2D) -> [Double] {
        switch shape {
        case let .circle(center, radius):
            let a = delta.x * delta.x + delta.y * delta.y
            guard a > 0 else { return [] }
            let fx = start.x - center.x, fy = start.y - center.y
            let b = 2 * (fx * delta.x + fy * delta.y), c = fx * fx + fy * fy - radius * radius
            let discriminant = b * b - 4 * a * c
            guard discriminant >= 0 && discriminant.isFinite else { return [] }
            let root = discriminant.squareRoot()
            return [( -b - root) / (2 * a), ( -b + root) / (2 * a)].filter { $0.isFinite && $0 >= 0 && $0 <= 1 }
        case let .rectangle(minimum, maximum):
            let corners = [TerrainPoint2D(minimum.x, minimum.y), TerrainPoint2D(maximum.x, minimum.y), TerrainPoint2D(maximum.x, maximum.y), TerrainPoint2D(minimum.x, maximum.y)]
            return corners.indices.flatMap { edgeFractions(start, delta, corners[$0], corners[($0 + 1) % corners.count]) }
        case let .polygon(vertices):
            return vertices.indices.flatMap { edgeFractions(start, delta, vertices[$0], vertices[($0 + 1) % vertices.count]) }
        }
    }
    private func edgeFractions(_ p: TerrainPoint2D, _ r: TerrainPoint2D, _ q: TerrainPoint2D, _ sEnd: TerrainPoint2D) -> [Double] {
        let s = TerrainPoint2D(sEnd.x - q.x, sEnd.y - q.y)
        let denominator = r.x * s.y - r.y * s.x
        guard abs(denominator) > 1e-12 else { return [] }
        let qp = TerrainPoint2D(q.x - p.x, q.y - p.y)
        let t = (qp.x * s.y - qp.y * s.x) / denominator
        let u = (qp.x * r.y - qp.y * r.x) / denominator
        return (t >= 0 && t <= 1 && u >= 0 && u <= 1 && t.isFinite) ? [t] : []
    }
}
