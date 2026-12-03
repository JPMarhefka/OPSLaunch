// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

private func offsetPolygon(_ polygon: [TerrainPoint2D], distance: Double) -> [TerrainPoint2D] {
    guard polygon.count >= 3 else { return polygon }
    let area = zip(polygon, polygon.dropFirst() + [polygon[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
    let ccw = area >= 0
    func outward(_ a: TerrainPoint2D, _ b: TerrainPoint2D) -> TerrainPoint2D {
        let dx = b.x - a.x, dy = b.y - a.y, length = max(1e-12, hypot(dx, dy))
        return ccw ? TerrainPoint2D(dy / length, -dx / length) : TerrainPoint2D(-dy / length, dx / length)
    }
    func intersection(_ p: TerrainPoint2D, _ d: TerrainPoint2D, _ q: TerrainPoint2D, _ e: TerrainPoint2D) -> TerrainPoint2D {
        let denominator = d.x * e.y - d.y * e.x
        guard abs(denominator) > 1e-12 else { return p }
        let t = ((q.x - p.x) * e.y - (q.y - p.y) * e.x) / denominator
        return TerrainPoint2D(p.x + t * d.x, p.y + t * d.y)
    }
    var shiftedLines: [(point: TerrainPoint2D, direction: TerrainPoint2D)] = []
    for index in polygon.indices {
        let a = polygon[index], b = polygon[(index + 1) % polygon.count], n = outward(a, b)
        shiftedLines.append((TerrainPoint2D(a.x + n.x * distance, a.y + n.y * distance), TerrainPoint2D(b.x - a.x, b.y - a.y)))
    }
    return polygon.indices.map { index in
        let previous = shiftedLines[(index + polygon.count - 1) % polygon.count]
        let current = shiftedLines[index]
        return intersection(previous.point, previous.direction, current.point, current.direction)
    }
}

public extension RangeSceneManifest {
    /// The deterministic, renderer-neutral private-course range used by the
    /// developer scene. Every playable shape is intentionally z=0 under
    /// flatV1; elevation intent remains descriptive until height physics is
    /// reviewed.
    static let privateCourseDrivingRange: RangeSceneManifest = {
        let playable = try! RangeBounds2D(minimum: TerrainPoint2D(-18.288, -91.44), maximum: TerrainPoint2D(365.76, 91.44))
        let scenery = try! RangeBounds2D(minimum: TerrainPoint2D(-73.152, -140), maximum: TerrainPoint2D(420, 140))
        let teeDeck = try! RangeBounds2D(minimum: TerrainPoint2D(-12, -26), maximum: TerrainPoint2D(12, 26))
        let tee = try! RangeTeeComplex(launchOriginMeters: .zero, deckBounds: teeDeck, stallCount: 13, stallSpacingMeters: 3.66, primaryStallIndex: 6, dividerRole: .woodDivider, ballStackRole: .ballStack)
        let elevation = try! RangeElevationIntent(style: .greenCrown, suggestedHeightMeters: 0.45, suggestedHorizontalRadiusMeters: 16)
        let fairway = try! TerrainSurfaceRegion(id: "fairway.private", priority: 10, shape: .rectangle(minimum: TerrainPoint2D(-18.288, -48), maximum: TerrainPoint2D(365.76, 48)), profile: .fairway)
        let targetData: [(String, RangeFlagColor, Int, Double, Double, Double, Double)] = [
            ("red.100", .red, 100, 88.536399, -22.86, 31.0, 21.0),
            ("white.150", .white, 150, 135.241584, 22.86, 32.0, 23.0),
            ("blue.200", .blue, 200, 180.810895, -27.432, 30.0, 24.0),
            ("yellow.250", .yellow, 250, 226.948112, 27.432, 33.0, 20.0),
            ("gold.300", .gold, 300, 274.32, 0, 34.0, 25.0)
        ]
        var regions: [TerrainSurfaceRegion] = [fairway]
        var targets: [RangeTarget] = []
        var cameras: [RangeCameraPreset] = [
            try! RangeCameraPreset(id: "camera.tee", positionMeters: Vector3D(-8, 0, 2.4), lookAtMeters: Vector3D(80, 0, 0)),
            try! RangeCameraPreset(id: "camera.follow", positionMeters: Vector3D(-5, 0, 1.8), lookAtMeters: Vector3D(10, 0, 0)),
            try! RangeCameraPreset(id: "camera.landing", positionMeters: Vector3D(12, 0, 3), lookAtMeters: Vector3D(100, 0, 0)),
            try! RangeCameraPreset(id: "camera.overhead", positionMeters: Vector3D(120, -90, 80), lookAtMeters: Vector3D(140, 0, 0))
        ]
        for (index, item) in targetData.enumerated() {
            let (suffix, color, yards, x, y, length, width) = item
            let center = TerrainPoint2D(x, y)
            // Explicit polygons keep silhouettes stable across platforms and
            // make each target visibly distinct without generated assets.
            let variants: [[(Double, Double)]] = [
                [(-0.50,-0.02),(-0.35,-0.45),(0.08,-0.50),(0.46,-0.28),(0.50,0.12),(0.28,0.46),(-0.10,0.50),(-0.46,0.28)],
                [(-0.50,-0.20),(-0.26,-0.50),(0.18,-0.46),(0.50,-0.04),(0.42,0.40),(0.02,0.50),(-0.44,0.30),(-0.50,-0.12)],
                [(-0.44,-0.50),(0.10,-0.48),(0.50,-0.22),(0.46,0.22),(0.20,0.50),(-0.28,0.46),(-0.50,0.14),(-0.50,-0.28)],
                [(-0.50,-0.20),(-0.16,-0.50),(0.36,-0.42),(0.50,0.10),(0.24,0.50),(-0.24,0.46),(-0.50,0.22),(-0.50,-0.04)],
                [(-0.48,-0.16),(-0.16,-0.50),(0.34,-0.46),(0.50,0.20),(0.14,0.50),(-0.38,0.42),(-0.50,0.02),(-0.50,-0.08)]
            ]
            let greenVertices = variants[index].map { TerrainPoint2D(x + $0.0 * length, y + $0.1 * width) }
            let fringeVertices = offsetPolygon(greenVertices, distance: 1.8)
            let greenID = "green.\(suffix)", fringeID = "fringe.\(suffix)"
            regions.append(try! TerrainSurfaceRegion(id: greenID, priority: 30, shape: .polygon(vertices: greenVertices), profile: .green))
            regions.append(try! TerrainSurfaceRegion(id: fringeID, priority: 20, shape: .polygon(vertices: fringeVertices), profile: .fringe))
            let bunkerA = "bunker.\(suffix).a", bunkerB = "bunker.\(suffix).b"
            let side = index.isMultiple(of: 2) ? -1.0 : 1.0
            let variation = Double(index) * 0.8
            regions.append(try! TerrainSurfaceRegion(id: bunkerA, priority: 40, shape: .polygon(vertices: [TerrainPoint2D(x - 8 - variation, y + side * (width + 3)), TerrainPoint2D(x - 2, y + side * (width + 5 + variation * 0.3)), TerrainPoint2D(x + 5 + variation, y + side * (width + 3)), TerrainPoint2D(x + 1, y + side * (width + 1))]), profile: .sand))
            regions.append(try! TerrainSurfaceRegion(id: bunkerB, priority: 40, shape: .polygon(vertices: [TerrainPoint2D(x + 6, y - side * (width + 4 + variation * 0.2)), TerrainPoint2D(x + 12 + variation, y - side * (width + 2)), TerrainPoint2D(x + 10, y - side * (width + 6 + variation * 0.25)), TerrainPoint2D(x + 3 - variation * 0.4, y - side * (width + 5))]), profile: .sand))
            let cameraID = "camera.hole.target.\(suffix)"
            cameras.append(try! RangeCameraPreset(id: cameraID, positionMeters: Vector3D(x - 9, y - 14, 3.5), lookAtMeters: Vector3D(x, y, 0)))
            targets.append(try! RangeTarget(id: "target.\(suffix)", nominalDistanceYards: yards, flagColor: color, flagPositionMeters: center, greenRegionID: greenID, fringeRegionID: fringeID, bunkerRegionIDs: [bunkerA, bunkerB], visualElevationIntent: elevation, holeCameraPresetID: cameraID))
        }
        return try! RangeSceneManifest(schemaVersion: 1, id: "ops.private-range.v1", deterministicSeed: 0x4F50534C41554E47, coordinateSystem: .targetLineSI, physicsMode: .flatV1, playableBounds: playable, sceneryBounds: scenery, teeComplex: tee, targets: targets, terrainMap: try! TerrainSurfaceMap(defaultProfile: .rough, regions: regions), visualIntent: .standard, cameraPresets: cameras, qualityProfiles: [.performance, .balanced, .quality])
    }()

    /// The flatV1 renderer contract: no playable vertex is displaced.
    var playableSurfaceHeightMeters: Double { physicsMode == .flatV1 ? 0 : .nan }
}
