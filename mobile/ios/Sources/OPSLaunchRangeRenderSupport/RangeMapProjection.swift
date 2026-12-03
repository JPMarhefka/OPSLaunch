// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// A renderer-neutral point in a map viewport. Keeping this type independent
/// of SwiftUI makes the map's coordinate contract testable on macOS as well as
/// in the iOS app.
public struct RangeMapPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var isFinite: Bool { x.isFinite && y.isFinite }
}
public struct RangeMapViewport: Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public var isValid: Bool { width.isFinite && height.isFinite && width > 0 && height > 0 }
}

public struct RangeMapPolygon: Equatable, Sendable {
    public let id: String
    public let priority: Int
    public let surface: GroundSurfaceKind
    public let points: [RangeMapPoint]

    public init(id: String, priority: Int, surface: GroundSurfaceKind, points: [RangeMapPoint]) {
        self.id = id
        self.priority = priority
        self.surface = surface
        self.points = points
    }
}

/// The map texture is authored with the low world-y edge at the top of the
/// image, matching the live Overhead camera's forward-facing orientation.
/// The historical/default projection remains world-y-up for existing callers.
public enum RangeMapProjectionOrientation: String, Equatable, Sendable {
    case worldYUp
    case worldYDown
}

/// Projects the actual playable scene bounds into a compact, aspect-fit map.
/// World +x travels from the tee to the targets and world +y is rendered up on
/// screen. Invalid viewports intentionally produce no points so callers can
/// show a stable fallback instead of inventing marker positions.
public struct RangeMapProjection: Equatable, Sendable {
    public let bounds: RangeBounds2D
    public let viewport: RangeMapViewport
    public let edgePadding: Double
    public let orientation: RangeMapProjectionOrientation
    public let contentRectOrigin: RangeMapPoint
    public let contentSize: RangeMapViewport

    public init(bounds: RangeBounds2D,
                viewport: RangeMapViewport,
                edgePadding: Double = 12,
                orientation: RangeMapProjectionOrientation = .worldYUp) {
        self.bounds = bounds
        self.viewport = viewport
        self.edgePadding = max(0, edgePadding.isFinite ? edgePadding : 0)
        self.orientation = orientation

        guard viewport.isValid else {
            self.contentRectOrigin = RangeMapPoint(x: 0, y: 0)
            self.contentSize = RangeMapViewport(width: 0, height: 0)
            return
        }

        let width = max(0, viewport.width - self.edgePadding * 2)
        let height = max(0, viewport.height - self.edgePadding * 2)
        let worldWidth = bounds.maximum.x - bounds.minimum.x
        let worldHeight = bounds.maximum.y - bounds.minimum.y
        guard worldWidth.isFinite && worldHeight.isFinite && worldWidth > 0 && worldHeight > 0 else {
            self.contentRectOrigin = RangeMapPoint(x: 0, y: 0)
            self.contentSize = RangeMapViewport(width: 0, height: 0)
            return
        }
        let scale = min(width / worldWidth, height / worldHeight)
        guard scale.isFinite && scale > 0 else {
            self.contentRectOrigin = RangeMapPoint(x: 0, y: 0)
            self.contentSize = RangeMapViewport(width: 0, height: 0)
            return
        }
        let fittedWidth = worldWidth * scale
        let fittedHeight = worldHeight * scale
        self.contentSize = RangeMapViewport(width: fittedWidth, height: fittedHeight)
        self.contentRectOrigin = RangeMapPoint(x: (viewport.width - fittedWidth) / 2, y: (viewport.height - fittedHeight) / 2)
    }

    public var isValid: Bool {
        viewport.isValid && contentSize.isValid && bounds.minimum.isFinite && bounds.maximum.isFinite
    }

    /// Projects world coordinates while preserving aspect fit and inverting
    /// screen y so world +y remains visually upward.
    public func project(_ point: TerrainPoint2D) -> RangeMapPoint? {
        guard isValid, point.isFinite else { return nil }
        let worldWidth = bounds.maximum.x - bounds.minimum.x
        let worldHeight = bounds.maximum.y - bounds.minimum.y
        let x = contentRectOrigin.x + ((point.x - bounds.minimum.x) / worldWidth) * contentSize.width
        let normalizedY = (point.y - bounds.minimum.y) / worldHeight
        let projectedY = orientation == .worldYUp ? 1 - normalizedY : normalizedY
        let y = contentRectOrigin.y + projectedY * contentSize.height
        let result = RangeMapPoint(x: x, y: y)
        return result.isFinite ? result : nil
    }

    public func polygon(for shape: TerrainRegionShape, circleSegments: Int = 32) -> [RangeMapPoint] {
        let worldPoints: [TerrainPoint2D]
        switch shape {
        case let .circle(center, radius):
            guard center.isFinite, radius.isFinite, radius > 0 else { return [] }
            let count = max(12, circleSegments)
            worldPoints = (0..<count).map { index in
                let angle = (Double(index) / Double(count)) * 2 * .pi
                return TerrainPoint2D(center.x + cos(angle) * radius, center.y + sin(angle) * radius)
            }
        case let .rectangle(minimum, maximum):
            worldPoints = [TerrainPoint2D(minimum.x, minimum.y), TerrainPoint2D(maximum.x, minimum.y), TerrainPoint2D(maximum.x, maximum.y), TerrainPoint2D(minimum.x, maximum.y)]
        case let .polygon(vertices):
            worldPoints = vertices
        }
        return worldPoints.compactMap(project)
    }

    public func regions(for manifest: RangeSceneManifest) -> [RangeMapPolygon] {
        manifest.terrainMap.regions
            .sorted { lhs, rhs in lhs.priority == rhs.priority ? lhs.id < rhs.id : lhs.priority < rhs.priority }
            .compactMap { region in
                let points = polygon(for: region.shape)
                guard points.count >= 3 else { return nil }
                return RangeMapPolygon(id: region.id, priority: region.priority, surface: region.profile.kind, points: points)
            }
    }

    public func nearestTarget(at point: RangeMapPoint,
                              targets: [RangeTarget],
                              hitRadius: Double = 22) -> RangeTarget? {
        guard isValid, point.isFinite, hitRadius.isFinite, hitRadius >= 22 else { return nil }
        return targets.compactMap { target -> (target: RangeTarget, distance: Double)? in
            guard let projected = project(target.flagPositionMeters) else { return nil }
            let distance = hypot(projected.x - point.x, projected.y - point.y)
            guard distance <= hitRadius else { return nil }
            return (target, distance)
        }
        .sorted { lhs, rhs in
            if abs(lhs.distance - rhs.distance) > 1e-9 { return lhs.distance < rhs.distance }
            return lhs.target.id < rhs.target.id
        }
        .first?.target
    }
}
