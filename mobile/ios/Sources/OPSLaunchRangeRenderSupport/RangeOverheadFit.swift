// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// Renderer-neutral Overhead camera fit. The computed footprint is contained
/// by the playable bounds, so the camera never reveals a terrain/void strip at
/// the edge of a Northeast scene. A small safety factor absorbs projection
/// rounding while preserving the authored playable rectangle.
public struct RangeOverheadFit: Equatable, Sendable {
    public let center: Vector3D
    public let eyeHeight: Double
    public let footprintWidth: Double
    public let footprintHeight: Double
    public let aspect: Double

    public init(bounds: RangeBounds2D,
                viewport: RangeMapViewport,
                verticalFOVDegrees: Double = 45,
                lowestTerrainHeight: Double = 0,
                safetyFactor: Double = 0.96) {
        let safeAspect = viewport.isValid ? max(0.01, viewport.width / viewport.height) : 1
        let safeFOV = verticalFOVDegrees.isFinite ? min(170, max(1, verticalFOVDegrees)) : 45
        let verticalRadians = safeFOV * .pi / 180
        let horizontalRadians = 2 * atan(tan(verticalRadians * 0.5) * safeAspect)
        let worldWidth = max(0.001, bounds.maximum.x - bounds.minimum.x)
        let worldHeight = max(0.001, bounds.maximum.y - bounds.minimum.y)
        let safeFactor = safetyFactor.isFinite ? min(1, max(0.1, safetyFactor)) : 0.96
        let distanceToFitWidth = worldWidth / (2 * tan(max(0.001, horizontalRadians * 0.5)))
        let distanceToFitHeight = worldHeight / (2 * tan(max(0.001, verticalRadians * 0.5)))
        let distance = min(distanceToFitWidth, distanceToFitHeight) * safeFactor
        self.center = Vector3D((bounds.minimum.x + bounds.maximum.x) * 0.5,
                               (bounds.minimum.y + bounds.maximum.y) * 0.5,
                               lowestTerrainHeight)
        self.eyeHeight = lowestTerrainHeight + max(0.01, distance)
        self.footprintWidth = 2 * (self.eyeHeight - lowestTerrainHeight) * tan(max(0.001, horizontalRadians * 0.5))
        self.footprintHeight = 2 * (self.eyeHeight - lowestTerrainHeight) * tan(max(0.001, verticalRadians * 0.5))
        self.aspect = safeAspect
    }
}
