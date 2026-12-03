import XCTest
@testable import OPSLaunchCore

final class MultiSurfaceGroundInteractionTests: XCTestCase {
    private func landing() -> TrajectoryPoint {
        TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                        velocityMetersPerSecond: Vector3D(28, 0, -18), spinRPM: 5000, phase: .flight)
    }

    func testUniformTerrainMapMatchesUniformSurfaceAndAddsMetadata() throws {
        let engine = GroundInteractionEngine()
        let surface = try engine.simulate(landingPoint: landing(), surface: .fairway)
        let map = try TerrainSurfaceMap.uniform(.fairway)
        let terrain = try engine.simulate(landingPoint: landing(), terrainMap: map)
        XCTAssertEqual(surface.rolloutMeters, terrain.rolloutMeters, accuracy: 1e-12)
        XCTAssertEqual(surface.points.map { $0.phase }, terrain.points.map { $0.phase })
        XCTAssertTrue(terrain.points.allSatisfy { $0.surfaceKind == .fairway && $0.terrainRegionID == nil })
    }

    func testHigherResistanceRegionStopsEarlierWithContinuousBoundarySpeed() throws {
        let region = try TerrainSurfaceRegion(id: "rough", priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(24, -2), maximum: TerrainPoint2D(200, 2)), profile: .rough)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [region])
        let engine = GroundInteractionEngine()
        let uniform = try engine.simulate(landingPoint: landing(), surface: .fairway)
        let mixed = try engine.simulate(landingPoint: landing(), terrainMap: map)
        let changed = try XCTUnwrap(mixed.points.first { $0.terrainRegionID == "rough" })
        let prior = try XCTUnwrap(mixed.points.last { $0.timeSeconds < changed.timeSeconds })
        XCTAssertEqual(changed.positionMeters.z, 0, accuracy: 1e-12)
        XCTAssertEqual(changed.velocityMetersPerSecond.horizontalMagnitude, prior.velocityMetersPerSecond.horizontalMagnitude, accuracy: 0.2)
        XCTAssertLessThan(mixed.rolloutMeters, uniform.rolloutMeters)
    }

    func testLowerResistanceRegionExtendsNaturallyWithoutResettingSpeed() throws {
        let lowResistance = GroundSurfaceProfile(kind: .fairway, normalRestitution: 0.28, impactFriction: 0.18, rollingResistance: 0.02, minimumBounceSpeedMetersPerSecond: 0.50)
        let region = try TerrainSurfaceRegion(id: "fast-turf", priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(24, -2), maximum: TerrainPoint2D(200, 2)), profile: lowResistance)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [region])
        let uniform = try GroundInteractionEngine().simulate(landingPoint: landing(), surface: .fairway)
        let mixed = try GroundInteractionEngine().simulate(landingPoint: landing(), terrainMap: map)
        let changed = try XCTUnwrap(mixed.points.first { $0.terrainRegionID == "fast-turf" })
        let prior = try XCTUnwrap(mixed.points.last { $0.timeSeconds < changed.timeSeconds })
        XCTAssertEqual(changed.velocityMetersPerSecond.horizontalMagnitude, prior.velocityMetersPerSecond.horizontalMagnitude, accuracy: 0.2)
        XCTAssertGreaterThan(mixed.rolloutMeters, uniform.rolloutMeters)
    }

    func testGroundMetadataIsBackwardCodableAndBunkerContactUsesSand() throws {
        let bunker = try TerrainSurfaceRegion(id: "bunker", priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(0, -100), maximum: TerrainPoint2D(100, 100)), profile: .sand)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [bunker])
        let result = try GroundInteractionEngine().simulate(landingPoint: landing(), terrainMap: map)
        XCTAssertTrue(result.points.contains { $0.surfaceKind == .sand && $0.terrainRegionID == "bunker" })
        let old = #"{"timeSeconds":1,"positionMeters":{"x":1,"y":0,"z":0},"velocityMetersPerSecond":{"x":2,"y":0,"z":-1},"spinRPM":1800,"phase":"bounce"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(TrajectoryPoint.self, from: old)
        XCTAssertNil(decoded.surfaceKind)
        XCTAssertNil(decoded.terrainRegionID)
    }

    func testTrajectoryEngineTerrainOverloadKeepsInitialSurfaceCompatibility() throws {
        let region = try TerrainSurfaceRegion(id: "rough", priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(24, -2), maximum: TerrainPoint2D(200, 2)), profile: .rough)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [region])
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.displayName == "Pitching Wedge" })
        let analysis = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 95, verticalLaunchDegrees: 24, spinRPM: 6500, spinConfidence: 1, club: club), terrainMap: map, calculatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(analysis.surface, .rough)
        XCTAssertTrue(analysis.points.contains { $0.terrainRegionID == "rough" })
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        let changes = playback.events.filter { $0.kind == .surfaceChanged }
        XCTAssertFalse(changes.isEmpty)
        XCTAssertEqual(try XCTUnwrap(changes.first).toSurfaceKind, .rough)
    }

    func testTerrainCalculationDoesNotRunUnusedDefaultGroundPass() throws {
        let verySlowDefault = GroundSurfaceProfile(kind: .fairway, normalRestitution: 0.28, impactFriction: 0.18, rollingResistance: 0.00001, minimumBounceSpeedMetersPerSecond: 0.50)
        let coveringSand = try TerrainSurfaceRegion(id: "landing-sand", priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(-1000, -1000), maximum: TerrainPoint2D(1000, 1000)), profile: .sand)
        let map = try TerrainSurfaceMap(defaultProfile: verySlowDefault, regions: [coveringSand])
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.displayName == "Pitching Wedge" })
        let analysis = try TrajectoryEngine().calculate(launch: TrajectoryLaunchConditions(ballSpeedMPH: 95, verticalLaunchDegrees: 24, spinRPM: 6500, spinConfidence: 1, club: club), terrainMap: map, calculatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(analysis.surface, .sand)
        XCTAssertEqual(analysis.points.last?.phase, .stopped)
    }

}
