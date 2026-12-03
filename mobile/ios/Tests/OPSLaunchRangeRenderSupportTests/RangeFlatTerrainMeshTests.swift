import XCTest
@testable import OPSLaunchRangeRenderSupport
import OPSLaunchCore

final class RangeFlatTerrainMeshTests: XCTestCase {
    func testManifestIsPartitionedIntoFlatNonOverlappingPatches() throws {
        let mesh = try RangeFlatTerrainMeshBuilder.build(manifest: .privateCourseDrivingRange)

        XCTAssertGreaterThan(mesh.patches.count, 20)
        XCTAssertTrue(mesh.patches.allSatisfy { patch in
            patch.vertices.allSatisfy { $0.z == 0 } && patch.indices.count.isMultiple(of: 3)
        })
        let kinds = Set(mesh.patches.map(\.surfaceKind))
        XCTAssertTrue(kinds.contains(.fairway))
        XCTAssertTrue(kinds.contains(.green))
        XCTAssertTrue(kinds.contains(.fringe))
        XCTAssertTrue(kinds.contains(.sand))
    }

    func testPatchInteriorSamplesItsManifestSurfaceAndEdgesDoNotOverlap() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let mesh = try RangeFlatTerrainMeshBuilder.build(manifest: manifest)
        for patch in mesh.patches {
            XCTAssertEqual(manifest.terrainMap.sample(at: patch.samplePoint).kind, patch.surfaceKind)
        }
        XCTAssertEqual(Set(mesh.patches.map(\.id)).count, mesh.patches.count)
        XCTAssertEqual(mesh.indices.count, mesh.patches.count * 6)
        for i in mesh.patches.indices {
            for j in mesh.patches.indices.dropFirst(i + 1) where mesh.patches[i].xRange == mesh.patches[j].xRange {
                XCTAssertFalse(containsStrict(mesh.patches[i].vertices, mesh.patches[j].samplePoint))
                XCTAssertFalse(containsStrict(mesh.patches[j].vertices, mesh.patches[i].samplePoint))
            }
        }
    }

    func testSplitsKnownBunkerFairwayCrossingsAndKeepsRealityKitWinding() throws {
        let mesh = try RangeFlatTerrainMeshBuilder.build(manifest: .privateCourseDrivingRange)
        XCTAssertTrue(mesh.patches.contains { abs($0.xRange.lowerBound - 83.956399) < 1e-5 || abs($0.xRange.upperBound - 83.956399) < 1e-5 })
        XCTAssertTrue(mesh.patches.contains { abs($0.xRange.lowerBound - 89.546399) < 1e-5 || abs($0.xRange.upperBound - 89.546399) < 1e-5 })
        for patch in mesh.patches {
            let a = RangeRealityCoordinateAdapter.realityKitPosition(from: patch.vertices[0])
            let b = RangeRealityCoordinateAdapter.realityKitPosition(from: patch.vertices[2])
            let c = RangeRealityCoordinateAdapter.realityKitPosition(from: patch.vertices[1])
            let ab = b - a, ac = c - a
            let normalY = ab.z * ac.x - ab.x * ac.z
            XCTAssertGreaterThanOrEqual(normalY, 0, "reversed patch \(patch.id)")
        }
    }

    func testPatchAreasCoverSceneryAndEachTriangleHasOneSurface() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let mesh = try RangeFlatTerrainMeshBuilder.build(manifest: manifest)
        var area = 0.0
        for patch in mesh.patches {
            let v = patch.vertices
            let first = abs((v[1].x - v[0].x) * (v[2].y - v[0].y) - (v[1].y - v[0].y) * (v[2].x - v[0].x)) * 0.5
            let second = abs((v[2].x - v[0].x) * (v[3].y - v[0].y) - (v[2].y - v[0].y) * (v[3].x - v[0].x)) * 0.5
            area += first + second
            XCTAssertEqual(manifest.terrainMap.sample(at: patch.samplePoint).kind, patch.surfaceKind, patch.id)
        }
        let width = manifest.sceneryBounds.maximum.x - manifest.sceneryBounds.minimum.x
        let height = manifest.sceneryBounds.maximum.y - manifest.sceneryBounds.minimum.y
        XCTAssertEqual(area, width * height, accuracy: 1e-5)
        XCTAssertTrue(mesh.materialSurfaceKinds.contains(.rough))
    }

    func testCircularTerrainIsRejectedBeforeApproximateMeshing() throws {
        let base = RangeSceneManifest.privateCourseDrivingRange
        let circle = try TerrainSurfaceRegion(id: "circle.test", priority: 50, shape: .circle(center: TerrainPoint2D(20, 0), radius: 4), profile: .green)
        let map = try TerrainSurfaceMap(defaultProfile: base.terrainMap.defaultProfile, regions: base.terrainMap.regions + [circle])
        let manifest = try RangeSceneManifest(schemaVersion: base.schemaVersion, id: base.id, deterministicSeed: base.deterministicSeed, coordinateSystem: base.coordinateSystem, physicsMode: base.physicsMode, playableBounds: base.playableBounds, sceneryBounds: base.sceneryBounds, teeComplex: base.teeComplex, targets: base.targets, terrainMap: map, visualIntent: base.visualIntent, cameraPresets: base.cameraPresets, qualityProfiles: base.qualityProfiles)
        XCTAssertThrowsError(try RangeFlatTerrainMeshBuilder.build(manifest: manifest)) { error in
            XCTAssertEqual(error as? RangeFlatTerrainMeshError, .unsupportedCircleRegion("circle.test"))
        }
    }

    private func containsStrict(_ vertices: [Vector3D], _ point: TerrainPoint2D) -> Bool {
        var inside = false
        for index in vertices.indices {
            let a = vertices[index], b = vertices[(index + 1) % vertices.count]
            if (a.y > point.y) != (b.y > point.y) {
                let crossing = (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x
                if point.x < crossing { inside.toggle() }
            }
        }
        return inside
    }

    func testAdditionalVisualBoundariesSplitTheFlatPartition() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let deck = TerrainRegionShape.rectangle(minimum: manifest.teeComplex.deckBounds.minimum, maximum: manifest.teeComplex.deckBounds.maximum)
        let aim = try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters, flagPositionMeters: manifest.targets[0].flagPositionMeters)
        let width = 1.1
        func p(_ x: Double, _ y: Double) -> TerrainPoint2D {
            let world = aim.worldPosition(for: Vector3D(x, y, 0)); return TerrainPoint2D(world.x, world.y)
        }
        let corridor = TerrainRegionShape.polygon(vertices: [p(0, -width), p(aim.distanceMeters, -width), p(aim.distanceMeters, width), p(0, width)])
        let mesh = try RangeFlatTerrainMeshBuilder.build(manifest: manifest, additionalBoundaries: [deck, corridor])
        XCTAssertTrue(mesh.patches.contains { abs($0.xRange.lowerBound + 12) < 1e-8 || abs($0.xRange.upperBound + 12) < 1e-8 })
        XCTAssertTrue(mesh.patches.contains { abs($0.xRange.lowerBound - 12) < 1e-8 || abs($0.xRange.upperBound - 12) < 1e-8 })
        XCTAssertTrue(mesh.patches.filter { deck.contains($0.samplePoint) || corridor.contains($0.samplePoint) }.allSatisfy { patch in
            let inDeck = deck.contains(patch.samplePoint)
            let inCorridor = corridor.contains(patch.samplePoint)
            return patch.vertices.allSatisfy { deck.contains(TerrainPoint2D($0.x, $0.y)) == inDeck || corridor.contains(TerrainPoint2D($0.x, $0.y)) == inCorridor }
        })
        let deckArea = (manifest.teeComplex.deckBounds.maximum.x - manifest.teeComplex.deckBounds.minimum.x) * (manifest.teeComplex.deckBounds.maximum.y - manifest.teeComplex.deckBounds.minimum.y)
        let coveredDeckArea = mesh.patches.filter { deck.contains($0.samplePoint) }.reduce(0) { $0 + area(of: $1) }
        XCTAssertEqual(coveredDeckArea, deckArea, accuracy: 1e-7)
    }

    func testMaterialTintAtZeroPreservesOpaqueBaseColor() {
        let base = RangeRGBColor(red: 0.2, green: 0.4, blue: 0.6)
        let tint = RangeRGBColor(red: 1, green: 0.8, blue: 0)
        XCTAssertEqual(RangeFlatMaterialComposer.blend(base: base, tint: tint, alpha: 0), base)
        XCTAssertEqual(RangeFlatMaterialComposer.blend(base: base, tint: tint, alpha: 1), tint)
        let halfway = RangeFlatMaterialComposer.blend(base: base, tint: tint, alpha: 0.5)
        XCTAssertEqual(halfway.red, 0.6, accuracy: 1e-12)
        XCTAssertEqual(halfway.green, 0.6, accuracy: 1e-12)
        XCTAssertEqual(halfway.blue, 0.3, accuracy: 1e-12)
    }

    private func area(of patch: RangeFlatTerrainPatch) -> Double {
        let v = patch.vertices
        return abs((v[1].x - v[0].x) * (v[2].y - v[0].y) - (v[1].y - v[0].y) * (v[2].x - v[0].x)) * 0.5
            + abs((v[2].x - v[0].x) * (v[3].y - v[0].y) - (v[2].y - v[0].y) * (v[3].x - v[0].x)) * 0.5
    }
}
