import XCTest
@testable import OPSLaunchCore

final class RangeSceneManifestTests: XCTestCase {
    func testManifestRoundTripsAndRejectsUnsupportedSchema() throws {
        let manifest = try RangeSceneManifest(
            schemaVersion: 1, id: "test.range", deterministicSeed: 42,
            coordinateSystem: .targetLineSI, physicsMode: .flatV1,
            playableBounds: RangeBounds2D(minimum: TerrainPoint2D(-1, -1), maximum: TerrainPoint2D(10, 10)),
            sceneryBounds: RangeBounds2D(minimum: TerrainPoint2D(-2, -2), maximum: TerrainPoint2D(12, 12)),
            teeComplex: RangeTeeComplex(launchOriginMeters: Vector3D.zero, deckBounds: RangeBounds2D(minimum: TerrainPoint2D(0, -1), maximum: TerrainPoint2D(2, 1)), stallCount: 1, stallSpacingMeters: 3.66, primaryStallIndex: 0, dividerRole: .woodDivider, ballStackRole: .ballStack),
            targets: [], terrainMap: try TerrainSurfaceMap.uniform(.rough), visualIntent: .standard,
            cameraPresets: [], qualityProfiles: [.performance, .balanced, .quality])
        XCTAssertEqual(try JSONDecoder().decode(RangeSceneManifest.self, from: JSONEncoder().encode(manifest)), manifest)
        XCTAssertThrowsError(try RangeSceneManifest(schemaVersion: 3, id: "x", deterministicSeed: 1, coordinateSystem: .targetLineSI, physicsMode: .flatV1, playableBounds: manifest.playableBounds, sceneryBounds: manifest.sceneryBounds, teeComplex: manifest.teeComplex, targets: [], terrainMap: manifest.terrainMap, visualIntent: .standard, cameraPresets: [], qualityProfiles: [.performance, .balanced, .quality])) { XCTAssertEqual($0 as? RangeSceneManifestError, .unsupportedSchemaVersion(3)) }
        XCTAssertThrowsError(try RangeSceneManifest(schemaVersion: 2, id: "x", deterministicSeed: 1, coordinateSystem: .targetLineSI, physicsMode: .flatV1, playableBounds: manifest.playableBounds, sceneryBounds: manifest.sceneryBounds, teeComplex: manifest.teeComplex, targets: [], terrainMap: manifest.terrainMap, visualIntent: .standard, cameraPresets: [], qualityProfiles: [.performance, .balanced, .quality])) { XCTAssertEqual($0 as? RangeSceneManifestError, .invalidPhysicsContract) }
    }

    func testHeightAwareManifestRequiresAndRoundTripsImportedMesh() throws {
        let base = try RangeSceneManifest(schemaVersion: 1, id: "test.range", deterministicSeed: 42, coordinateSystem: .targetLineSI, physicsMode: .flatV1,
                                           playableBounds: RangeBounds2D(minimum: TerrainPoint2D(-1, -1), maximum: TerrainPoint2D(10, 10)), sceneryBounds: RangeBounds2D(minimum: TerrainPoint2D(-2, -2), maximum: TerrainPoint2D(12, 12)),
                                           teeComplex: RangeTeeComplex(launchOriginMeters: .zero, deckBounds: RangeBounds2D(minimum: TerrainPoint2D(0, -1), maximum: TerrainPoint2D(2, 1)), stallCount: 1, stallSpacingMeters: 3.66, primaryStallIndex: 0, dividerRole: .woodDivider, ballStackRole: .ballStack),
                                           targets: [], terrainMap: try TerrainSurfaceMap.uniform(.rough), visualIntent: .standard, cameraPresets: [], qualityProfiles: [.performance, .balanced, .quality])
        let mesh = try TerrainTriangleMesh(vertices: [Vector3D(-2, -2, 0), Vector3D(12, -2, 1), Vector3D(-2, 12, 0), Vector3D(12, 12, 1)], indices: [0, 1, 2, 1, 3, 2])
        let heightAware = try RangeSceneManifest(schemaVersion: 2, id: base.id, deterministicSeed: base.deterministicSeed, coordinateSystem: base.coordinateSystem, physicsMode: .heightAwareV2, playableBounds: base.playableBounds, sceneryBounds: base.sceneryBounds, teeComplex: base.teeComplex, targets: [], terrainMap: base.terrainMap, terrainMesh: mesh, visualIntent: base.visualIntent, cameraPresets: [], qualityProfiles: base.qualityProfiles)
        XCTAssertEqual(try JSONDecoder().decode(RangeSceneManifest.self, from: JSONEncoder().encode(heightAware)), heightAware)
        XCTAssertThrowsError(try RangeSceneManifest(schemaVersion: 2, id: base.id, deterministicSeed: base.deterministicSeed, coordinateSystem: base.coordinateSystem, physicsMode: .heightAwareV2, playableBounds: base.playableBounds, sceneryBounds: base.sceneryBounds, teeComplex: base.teeComplex, targets: [], terrainMap: base.terrainMap, visualIntent: base.visualIntent, cameraPresets: [], qualityProfiles: base.qualityProfiles)) { XCTAssertEqual($0 as? RangeManifestError, .invalidPhysicsContract) }
    }

    func testRejectsInvalidBoundsAndTee() throws {
        XCTAssertThrowsError(try RangeBounds2D(minimum: TerrainPoint2D(1, 0), maximum: TerrainPoint2D(1, 2)))
        XCTAssertThrowsError(try RangeTeeComplex(launchOriginMeters: .zero, deckBounds: RangeBounds2D(minimum: TerrainPoint2D(0, 0), maximum: TerrainPoint2D(1, 1)), stallCount: 0, stallSpacingMeters: 3.66, primaryStallIndex: 0, dividerRole: .woodDivider, ballStackRole: .ballStack))
    }

    func testNestedCodableDecodingUsesValidation() throws {
        let bounds = Data(#"{"minimum":{"x":1,"y":1},"maximum":{"x":0,"y":2}}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBounds2D.self, from: bounds))
        let quality = Data(#"{"id":"balanced","vegetationDensity":2,"shadowDistanceMeters":1,"requestedFrameRate":60,"environmentLighting":true}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeQualityProfile.self, from: quality))
        let target = Data(#"{"id":"","nominalDistanceYards":100,"flagColor":"red","flagPositionMeters":{"x":1,"y":1},"greenRegionID":"g","fringeRegionID":"f","bunkerRegionIDs":["a","b"],"visualElevationIntent":{"style":"greenCrown","suggestedHeightMeters":0.4,"suggestedHorizontalRadiusMeters":10},"holeCameraPresetID":"c"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeTarget.self, from: target))
    }

    func testManifestRejectsEveryReferencedConfigurationError() throws {
        XCTAssertThrowsError(try RangeBounds2D(minimum: TerrainPoint2D(.nan, 0), maximum: TerrainPoint2D(2, 2)))
        let bounds = try RangeBounds2D(minimum: TerrainPoint2D(0, -10), maximum: TerrainPoint2D(100, 10))
        let deck = try RangeBounds2D(minimum: TerrainPoint2D(0, -1), maximum: TerrainPoint2D(2, 1))
        XCTAssertThrowsError(try RangeTeeComplex(launchOriginMeters: .zero, deckBounds: deck, stallCount: 2, stallSpacingMeters: 0, primaryStallIndex: 0, dividerRole: .woodDivider, ballStackRole: .ballStack))
        XCTAssertThrowsError(try RangeTeeComplex(launchOriginMeters: .zero, deckBounds: deck, stallCount: 2, stallSpacingMeters: 3.66, primaryStallIndex: 2, dividerRole: .woodDivider, ballStackRole: .ballStack))
        let elevation = try RangeElevationIntent(style: .greenCrown, suggestedHeightMeters: 0.4, suggestedHorizontalRadiusMeters: 10)
        let target = try RangeTarget(id: "target", nominalDistanceYards: 100, flagColor: .red, flagPositionMeters: TerrainPoint2D(20, 0), greenRegionID: "green", fringeRegionID: "fringe", bunkerRegionIDs: ["bunker.a", "bunker.b"], visualElevationIntent: elevation, holeCameraPresetID: "camera.hole")
        let regions = try [
            TerrainSurfaceRegion(id: "fairway", priority: 10, shape: .rectangle(minimum: TerrainPoint2D(0, -10), maximum: TerrainPoint2D(100, 10)), profile: .fairway),
            TerrainSurfaceRegion(id: "green", priority: 30, shape: .circle(center: TerrainPoint2D(20, 0), radius: 3), profile: .green),
            TerrainSurfaceRegion(id: "fringe", priority: 20, shape: .circle(center: TerrainPoint2D(20, 0), radius: 5), profile: .fringe),
            TerrainSurfaceRegion(id: "bunker.a", priority: 40, shape: .circle(center: TerrainPoint2D(20, 6), radius: 1), profile: .sand),
            TerrainSurfaceRegion(id: "bunker.b", priority: 40, shape: .circle(center: TerrainPoint2D(20, -6), radius: 1), profile: .sand)
        ]
        let map = try TerrainSurfaceMap(defaultProfile: .rough, regions: regions)
        let camera = try RangeCameraPreset(id: "camera.hole", positionMeters: Vector3D(-2, 0, 2), lookAtMeters: Vector3D(20, 0, 0))
        let quality = [RangeQualityProfile.performance, .balanced, .quality]
        let make: ([RangeTarget], [RangeCameraPreset], [RangeQualityProfile], Vector3D) throws -> RangeSceneManifest = { targets, cameras, profiles, origin in
            try RangeSceneManifest(schemaVersion: 1, id: "valid", deterministicSeed: 1, coordinateSystem: .targetLineSI, physicsMode: .flatV1, playableBounds: bounds, sceneryBounds: try RangeBounds2D(minimum: TerrainPoint2D(-1, -11), maximum: TerrainPoint2D(101, 11)), teeComplex: try RangeTeeComplex(launchOriginMeters: origin, deckBounds: deck, stallCount: 1, stallSpacingMeters: 3.66, primaryStallIndex: 0, dividerRole: .woodDivider, ballStackRole: .ballStack), targets: targets, terrainMap: map, visualIntent: .standard, cameraPresets: cameras, qualityProfiles: profiles)
        }
        XCTAssertNoThrow(try make([target], [camera], quality, .zero))
        XCTAssertThrowsError(try make([target, target], [camera], quality, .zero))
        XCTAssertThrowsError(try make([try RangeTarget(id: "outside", nominalDistanceYards: 100, flagColor: .red, flagPositionMeters: TerrainPoint2D(110, 0), greenRegionID: "green", fringeRegionID: "fringe", bunkerRegionIDs: ["bunker.a", "bunker.b"], visualElevationIntent: elevation, holeCameraPresetID: "camera.hole")], [camera], quality, .zero))
        XCTAssertThrowsError(try make([try RangeTarget(id: "bad-region", nominalDistanceYards: 100, flagColor: .red, flagPositionMeters: TerrainPoint2D(20, 0), greenRegionID: "missing", fringeRegionID: "fringe", bunkerRegionIDs: ["bunker.a", "bunker.b"], visualElevationIntent: elevation, holeCameraPresetID: "camera.hole")], [camera], quality, .zero))
        XCTAssertThrowsError(try make([target], [], quality, .zero))
        XCTAssertThrowsError(try make([target], [camera], [RangeQualityProfile.performance, .balanced], .zero))
        XCTAssertThrowsError(try make([target], [camera], quality, Vector3D(0, 0, 1)))
        let wrongGreen = try RangeTarget(id: "wrong-green", nominalDistanceYards: 100, flagColor: .red, flagPositionMeters: TerrainPoint2D(20, 0), greenRegionID: "fairway", fringeRegionID: "fringe", bunkerRegionIDs: ["bunker.a", "bunker.b"], visualElevationIntent: elevation, holeCameraPresetID: "camera.hole")
        XCTAssertThrowsError(try make([wrongGreen], [camera], quality, .zero))
        let duplicateBunkers = try RangeTarget(id: "duplicate-bunker", nominalDistanceYards: 100, flagColor: .red, flagPositionMeters: TerrainPoint2D(20, 0), greenRegionID: "green", fringeRegionID: "fringe", bunkerRegionIDs: ["bunker.a", "bunker.a"], visualElevationIntent: elevation, holeCameraPresetID: "camera.hole")
        XCTAssertThrowsError(try make([duplicateBunkers], [camera], quality, .zero))
    }
}
