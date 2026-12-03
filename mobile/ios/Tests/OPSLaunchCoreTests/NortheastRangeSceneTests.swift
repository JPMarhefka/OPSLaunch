import XCTest
@testable import OPSLaunchCore

final class NortheastRangeSceneTests: XCTestCase {
    func testFlatPracticeUsesExactNortheastTargetsAndFlatContract() {
        let manifest = NortheastRangeSceneLoader.flatPracticeManifest()
        XCTAssertEqual(NortheastRangeSceneLoader.assetContract.golfBallRelativePath,
                       "RangeAssets/Northeast/GolfBall.usdz")
        XCTAssertEqual(manifest.id, "ops.northeast.flat.v1")
        XCTAssertEqual(manifest.physicsMode, .flatV1)
        XCTAssertEqual(manifest.teeComplex.launchOriginMeters, .zero)
        XCTAssertEqual(manifest.targets.map(\.id), ["red", "white", "blue", "yellow", "gold"])
        XCTAssertEqual(manifest.targets.map(\.nominalDistanceYards), [100, 150, 200, 250, 300])
        XCTAssertEqual(manifest.targets.map(\.flagPositionMeters), [
            TerrainPoint2D(88.536399, 22.86),
            TerrainPoint2D(135.241584, -22.86),
            TerrainPoint2D(180.810895, 27.432),
            TerrainPoint2D(226.948112, -27.432),
            TerrainPoint2D(274.32, 0)
        ])
        XCTAssertNil(manifest.terrainMesh)
        XCTAssertEqual(manifest.terrainMap.defaultProfile.kind, .fairway)
    }

    func testGeometryDocumentRoundTripsAndFullManifestJoinsMesh() throws {
        let document = try makeDocument()
        let data = try JSONEncoder().encode(document)
        let manifest = try NortheastRangeSceneLoader.loadGeometry(data, scene: .challengeRange)
        XCTAssertEqual(manifest.id, "ops.northeast.challenge.v1")
        XCTAssertEqual(manifest.physicsMode, .heightAwareV2)
        XCTAssertEqual(manifest.terrainMesh?.triangleCount, 2)
        XCTAssertEqual(manifest.targets.map(\.id), ["red", "white", "blue", "yellow", "gold"])
        XCTAssertEqual(manifest.terrainMap.sample(at: TerrainPoint2D(4, 1)).kind, .water)
        XCTAssertEqual(manifest.terrainMap.sample(at: TerrainPoint2D(-1, -1)).kind, .fairway)
    }

    func testTargetAndChallengeGeometrySurfaceRules() throws {
        let challenge = try makeDocument()
        let challengeManifest = try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(challenge), scene: .challengeRange)
        XCTAssertEqual(challengeManifest.id, "ops.northeast.challenge.v1")

        let targetRegions = challenge.regions.filter { $0.kind != .water }
        let targetDocument = NortheastRangeGeometryDocument(floor: challenge.floor,
                                                             regions: targetRegions,
                                                             targets: challenge.targets)
        let targetManifest = try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(targetDocument), scene: .targetRange)
        XCTAssertEqual(targetManifest.id, "ops.northeast.target.v1")
        XCTAssertFalse(targetManifest.terrainMap.regions.contains { $0.profile.kind == .water })

        XCTAssertThrowsError(try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(targetDocument), scene: .challengeRange)) { error in
            XCTAssertEqual(error as? NortheastRangeGeometryError, .missingRequiredSurface(.water))
        }
        XCTAssertThrowsError(try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(challenge), scene: .targetRange)) { error in
            XCTAssertEqual(error as? NortheastRangeGeometryError, .forbiddenSurface(.water))
        }
    }

    func testGeometryRejectsTargetOutsideCentimetreTolerance() throws {
        var document = try makeDocument()
        let original = document.targets[0]
        let moved = NortheastRangeGeometryDocument.Target(id: original.id,
                                                            yards: original.yards,
                                                            flag: .init(x: original.flag.x + 0.02, y: original.flag.y),
                                                            greenRegionID: original.greenRegionID,
                                                            fringeRegionID: original.fringeRegionID,
                                                            bunkerRegionIDs: original.bunkerRegionIDs)
        document = .init(floor: document.floor, regions: document.regions, targets: [moved] + document.targets.dropFirst())
        XCTAssertThrowsError(try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(document), scene: .challengeRange)) { error in
            XCTAssertEqual(error as? NortheastRangeGeometryError, .targetRadialError("red"))
        }
    }

    func testGeometryRequiresTeeAtZeroAndHighestPriorityGreenAtEveryFlag() throws {
        var document = try makeDocument()
        let teeRaised = [Vector3D(-73.152, -140, 0), Vector3D(420, -140, 0),
                         Vector3D(420, 140, 0), Vector3D(-73.152, 140, 0.1)]
        document = .init(floor: .init(vertices: teeRaised, indices: document.floor.indices),
                         regions: document.regions, targets: document.targets)
        XCTAssertThrowsError(try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(document), scene: .challengeRange)) { error in
            XCTAssertEqual(error as? NortheastRangeGeometryError, .invalidTeeElevation)
        }

        var regions = document.regions
        let red = try XCTUnwrap(regions.first(where: { $0.id == "green.red" }))
        regions.append(.init(id: "higher-red-water", kind: .water, priority: 50, points: red.points))
        let validFloor = NortheastRangeGeometryDocument.Floor(vertices: [
            Vector3D(-73.152, -140, 0), Vector3D(420, -140, 0), Vector3D(420, 140, 0), Vector3D(-73.152, 140, 0)
        ], indices: document.floor.indices)
        let mismatched = NortheastRangeGeometryDocument(floor: validFloor, regions: regions, targets: document.targets)
        XCTAssertThrowsError(try NortheastRangeSceneLoader.loadGeometry(JSONEncoder().encode(mismatched), scene: .challengeRange)) { error in
            XCTAssertEqual(error as? NortheastRangeGeometryError, .targetSurfaceMismatch("red"))
        }
    }

    func testStagedFullGeometryContractWhenAssetPackageIsPresent() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("OPSLaunchApp/RangeAssets/Northeast/challenge-range-geometry.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: source.path), "Windows asset package not staged")
        let manifest = try NortheastRangeSceneLoader.loadGeometry(from: source, scene: .challengeRange)
        XCTAssertEqual(manifest.targets.map(\.id), ["red", "white", "blue", "yellow", "gold"])
        XCTAssertGreaterThan(manifest.terrainMesh?.vertices.count ?? 0, 0)
        XCTAssertGreaterThan(manifest.terrainMesh?.triangleCount ?? 0, 0)
        XCTAssertLessThanOrEqual(manifest.terrainMesh?.vertices.count ?? .max, 65_536)
        XCTAssertLessThanOrEqual(manifest.terrainMesh?.triangleCount ?? .max, 16_384)
        XCTAssertGreaterThan(manifest.terrainMap.regions.count, 0)
        XCTAssertEqual(manifest.terrainMap.regions.first(where: { $0.profile.kind == .water })?.profile.kind, .water)
    }

    func testStagedTargetAndChallengeGeometryRunHeightAwareShot() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("OPSLaunchApp/RangeAssets/Northeast")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("target-range-geometry.json").path),
                          "Private Northeast geometry package is not staged")
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.displayName == "Pitching Wedge" })
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 80,
                                                 verticalLaunchDegrees: 30,
                                                 horizontalLaunchDegrees: nil,
                                                 spinRPM: 7000,
                                                 spinConfidence: 1,
                                                 spinAxisDegrees: nil,
                                                 club: club)
        for scene in [NortheastRangeSceneID.targetRange, .challengeRange] {
            guard let geometryPath = NortheastRangeSceneLoader.assetContract.geometryRelativePath(for: scene) else {
                XCTFail("missing geometry path for \(scene)")
                continue
            }
            let manifest = try NortheastRangeSceneLoader.loadGeometry(from: root.deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent(geometryPath), scene: scene)
            let target = try XCTUnwrap(manifest.targets.first)
            let terrain = try XCTUnwrap(manifest.terrainContract)
            let analysis = try TrajectoryEngine().calculate(launch: launch,
                                                            terrain: terrain,
                                                            aim: try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                                                                       flagPositionMeters: target.flagPositionMeters),
                                                            calculatedAt: Date(timeIntervalSince1970: 0))
            XCTAssertGreaterThan(analysis.points.count, 2)
            XCTAssertTrue(analysis.points.allSatisfy { $0.positionMeters.isFinite && $0.timeSeconds.isFinite })
            XCTAssertEqual(analysis.points.first?.positionMeters.z ?? .nan, 0, accuracy: 1e-8)
        }
    }

    func testStagedChallengeBlueDeterministicShotBuildsFinitePlayback() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("OPSLaunchApp/RangeAssets/Northeast")
        let geometryPath = root.appendingPathComponent("challenge-range-geometry.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: geometryPath.path), "Windows asset package not staged")
        let manifest = try NortheastRangeSceneLoader.loadGeometry(from: geometryPath, scene: .challengeRange)
        let target = try XCTUnwrap(manifest.targets.first { $0.id == "blue" })
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.displayName == "Pitching Wedge" })
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 80,
                                                 verticalLaunchDegrees: 30,
                                                 horizontalLaunchDegrees: nil,
                                                 spinRPM: 7000,
                                                 spinConfidence: 1,
                                                 spinAxisDegrees: nil,
                                                 club: club)
        let analysis = try TrajectoryEngine().calculate(
            launch: launch,
            terrain: try XCTUnwrap(manifest.terrainContract),
            aim: try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                       flagPositionMeters: target.flagPositionMeters),
            calculatedAt: Date(timeIntervalSince1970: 0))
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        XCTAssertGreaterThan(playback.frames.count, 2)
        XCTAssertEqual(playback.frames.last?.phase, .stopped)
        XCTAssertTrue(playback.frames.allSatisfy { $0.positionMeters.isFinite && $0.timeSeconds.isFinite })
        // The terrain-aware continuation now resolves the full dry-floor
        // crossing instead of snapping to the nominal fairway endpoint. This
        // deterministic shot carries onto the green in the imported mesh.
        XCTAssertEqual(playback.frames.last?.surfaceKind, .green)
    }

    func testStagedChallengeRedGradePolicyBoundsExactReferenceShot() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("OPSLaunchApp/RangeAssets/Northeast")
        let geometryPath = root.appendingPathComponent("challenge-range-geometry.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: geometryPath.path), "Windows asset package not staged")
        let manifest = try NortheastRangeSceneLoader.loadGeometry(from: geometryPath, scene: .challengeRange)
        let target = try XCTUnwrap(manifest.targets.first { $0.id == "red" })
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.category == .wedge && $0.loftDegrees == 56 })
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 80.0348816,
                                                 verticalLaunchDegrees: 29.9,
                                                 club: club)
        let result = try TrajectoryEngine().calculate(
            launch: launch,
            terrain: try XCTUnwrap(manifest.terrainContract),
            aim: try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                       flagPositionMeters: target.flagPositionMeters),
            launchPositionMeters: manifest.teeComplex.launchOriginMeters,
            holes: manifest.northeastHoles,
            calculatedAt: Date(timeIntervalSince1970: 0))
        let groundDuration = (result.points.last?.timeSeconds ?? .nan) - result.flightTimeSeconds
        let maximumRollSpeed = result.points
            .filter { $0.phase == .roll }
            .map(\.velocityMetersPerSecond.magnitude)
            .max() ?? 0

        XCTAssertEqual(result.carryYards, 94.7432, accuracy: 0.02)
        XCTAssertLessThan(groundDuration, 10)
        XCTAssertLessThan(maximumRollSpeed, 2)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertTrue(result.totalYards?.isFinite == true)
    }

    func testDirectWaterLandingStopsWithoutRollout() throws {
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [
            try TerrainSurfaceRegion(id: "water", priority: 50,
                                     shape: .rectangle(minimum: TerrainPoint2D(10, -2), maximum: TerrainPoint2D(20, 2)),
                                     profile: .water)
        ])
        let landing = TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(12, 0, 0),
                                      velocityMetersPerSecond: Vector3D(20, 0, -8), spinRPM: 3_000,
                                      phase: .flight)
        let result = try GroundInteractionEngine().simulate(landingPoint: landing, terrainMap: map)
        XCTAssertEqual(result.rolloutMeters, 0, accuracy: 1e-12)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertEqual(result.points.last?.surfaceKind, .water)
        XCTAssertGreaterThan(result.points.last!.timeSeconds, landing.timeSeconds)
    }

    func testRollCrossesThinWaterRegionBetweenSamplesAndClearsAtTerminal() throws {
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [
            try TerrainSurfaceRegion(id: "thin-water", priority: 50,
                                     shape: .rectangle(minimum: TerrainPoint2D(5, -2), maximum: TerrainPoint2D(5.1, 2)),
                                     profile: .water),
            try TerrainSurfaceRegion(id: "cleared-turf", priority: 60,
                                     shape: .rectangle(minimum: TerrainPoint2D(5.1, -2), maximum: TerrainPoint2D(20, 2)),
                                     profile: .fairway)
        ])
        XCTAssertEqual(map.sample(at: TerrainPoint2D(5.05, 0)).kind, .water)
        XCTAssertEqual(map.sample(at: TerrainPoint2D(5.2, 0)).kind, .fairway)
        let transition = try map.firstSurfaceTransition(from: TerrainPoint2D(0, 0), to: TerrainPoint2D(10, 0))
        XCTAssertEqual(transition?.to.kind, .water)
        let landing = TrajectoryPoint(timeSeconds: 0, positionMeters: Vector3D(0, 0, 0),
                                      velocityMetersPerSecond: Vector3D(28, 0, -1), spinRPM: 2_500,
                                      phase: .flight)
        let result = try GroundInteractionEngine().simulate(landingPoint: landing, terrainMap: map)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertEqual(result.points.last?.surfaceKind, .water)
        XCTAssertLessThan(result.points.last!.positionMeters.x, 5.11)
    }

    func testDestinationFilteredTransitionFindsWaterAfterOtherSurfaceBoundary() throws {
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [
            try TerrainSurfaceRegion(id: "rough", priority: 10,
                                     shape: .rectangle(minimum: TerrainPoint2D(1, -2), maximum: TerrainPoint2D(3, 2)),
                                     profile: .rough),
            try TerrainSurfaceRegion(id: "water", priority: 50,
                                     shape: .rectangle(minimum: TerrainPoint2D(3, -2), maximum: TerrainPoint2D(3.2, 2)),
                                     profile: .water)
        ])
        let transition = try map.firstSurfaceTransition(from: TerrainPoint2D(0, 0), to: TerrainPoint2D(6, 0), destinationKind: .water)
        XCTAssertEqual(transition?.to.kind, .water)
        XCTAssertEqual(transition?.to.regionID, "water")
    }

    func testBounceWaterStopsOnlyWhenArcReachesWetFloor() throws {
        let broadWater = try TerrainSurfaceRegion(id: "water", priority: 50,
                                                   shape: .rectangle(minimum: TerrainPoint2D(1, -2), maximum: TerrainPoint2D(20, 2)),
                                                   profile: .water)
        let broadMap = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [broadWater])
        let landing = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(28, 0, -4), spinRPM: 2500,
                                      phase: .flight)
        let contact = try GroundInteractionEngine().simulate(landingPoint: landing, terrainMap: broadMap)
        XCTAssertEqual(contact.points.last?.phase, .stopped)
        XCTAssertEqual(contact.points.last?.surfaceKind, .water)
        XCTAssertEqual(try XCTUnwrap(contact.points.last).positionMeters.z, 0, accuracy: 1e-8)

        let thinWater = try TerrainSurfaceRegion(id: "thin-water", priority: 50,
                                                  shape: .rectangle(minimum: TerrainPoint2D(1, -2), maximum: TerrainPoint2D(1.1, 2)),
                                                  profile: .water)
        let clear = try GroundInteractionEngine().simulate(landingPoint: landing,
                                                            terrainMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [thinWater]))
        XCTAssertNotEqual(clear.points.last?.surfaceKind, .water)
        XCTAssertGreaterThan(clear.points.last?.positionMeters.x ?? 0, 1.1)
    }

    func testHeightAwareNegativeFloorPlaybackKeepsSignedWaterTerminal() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-100, -100, -1.05), Vector3D(500, -100, -1.05),
            Vector3D(-100, 100, -1.05), Vector3D(500, 100, -1.05)
        ], indices: [0, 1, 2, 1, 3, 2])
        let water = try TerrainSurfaceRegion(id: "pond", priority: 50,
                                             shape: .rectangle(minimum: TerrainPoint2D(40, -40), maximum: TerrainPoint2D(500, 40)),
                                             profile: .water)
        let terrain = TerrainContract(surfaceMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [water]), floorMesh: floor)
        let club = try XCTUnwrap(ClubCatalog.defaults.first { $0.displayName == "Pitching Wedge" })
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 80, verticalLaunchDegrees: 30,
                                                horizontalLaunchDegrees: nil, spinRPM: 7000,
                                                spinConfidence: 1, spinAxisDegrees: nil, club: club)
        let analysis = try TrajectoryEngine().calculate(launch: launch, terrain: terrain,
                                                        aim: try RangeAimSolution(teeOriginMeters: .zero, flagPositionMeters: TerrainPoint2D(100, 0)),
                                                        calculatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(analysis.points.contains { $0.positionMeters.z < -1 })
        XCTAssertEqual(analysis.points.last?.surfaceKind, .water)
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        XCTAssertTrue(playback.frames.contains { $0.positionMeters.z < -1 })
        XCTAssertEqual(playback.frames.last?.surfaceKind, .water)
        XCTAssertEqual(playback.events.last?.kind, .stopped)
        XCTAssertEqual(playback.events.last?.positionMeters.z ?? 0, -1.05, accuracy: 1e-6)
    }

    func testHeightAwareBounceCrossesShorelineAboveFloorThenStopsOnWaterFloor() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-10, -10, 0), Vector3D(1, -10, 0), Vector3D(100, -10, -1.05),
            Vector3D(-10, 10, 0), Vector3D(1, 10, 0), Vector3D(100, 10, -1.05)
        ], indices: [0, 1, 3, 1, 4, 3, 1, 2, 4, 2, 5, 4])
        let water = try TerrainSurfaceRegion(id: "pond", priority: 50,
                                             shape: .rectangle(minimum: TerrainPoint2D(1, -5), maximum: TerrainPoint2D(100, 5)),
                                             profile: .water)
        let terrain = TerrainContract(surfaceMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [water]), floorMesh: floor)
        let landing = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(28, 0, -4), spinRPM: 2500,
                                      phase: .flight)
        let result = try GroundInteractionEngine().simulate(landingPoint: landing, terrain: terrain)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertEqual(result.points.last?.surfaceKind, .water)
        let terminal = try XCTUnwrap(result.points.last)
        XCTAssertLessThan(terminal.positionMeters.z, -0.02)
        XCTAssertEqual(terminal.positionMeters.z,
                       try XCTUnwrap(floor.height(at: TerrainPoint2D(terminal.positionMeters.x, terminal.positionMeters.y))),
                       accuracy: 1e-7)
        XCTAssertTrue(result.points.dropLast().contains { $0.phase == .bounce && $0.positionMeters.z > -0.5 })

        let thinWater = try TerrainSurfaceRegion(id: "thin-pond", priority: 50,
                                                  shape: .rectangle(minimum: TerrainPoint2D(1, -5), maximum: TerrainPoint2D(1.1, 5)),
                                                  profile: .water)
        let clears = try GroundInteractionEngine().simulate(landingPoint: landing,
                                                              terrain: TerrainContract(surfaceMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [thinWater]), floorMesh: floor))
        XCTAssertNotEqual(clears.points.last?.surfaceKind, .water)
    }

    func testDepressedPondTerminalUsesExactWetContactNotSamplingTick() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-10, -10, 0), Vector3D(0, -10, 0), Vector3D(1, -10, -1.05), Vector3D(100, -10, -1.05),
            Vector3D(-10, 10, 0), Vector3D(0, 10, 0), Vector3D(1, 10, -1.05), Vector3D(100, 10, -1.05)
        ], indices: [0, 1, 4, 1, 5, 4, 1, 2, 5, 2, 6, 5, 2, 3, 6, 3, 7, 6])
        let pond = try TerrainSurfaceRegion(id: "pond", priority: 50,
                                            shape: .rectangle(minimum: TerrainPoint2D(1, -5), maximum: TerrainPoint2D(100, 5)),
                                            profile: .water)
        let terrain = TerrainContract(surfaceMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [pond]), floorMesh: floor)
        let landing = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(28, 0, -4), spinRPM: 2500,
                                      phase: .flight)
        let result = try GroundInteractionEngine(sampleIntervalSeconds: 0.2).simulate(landingPoint: landing, terrain: terrain)
        let terminal = try XCTUnwrap(result.points.last)
        let priorBounce = try XCTUnwrap(result.points.dropLast().last(where: { $0.phase == .bounce }))
        XCTAssertEqual(terminal.phase, .stopped)
        XCTAssertEqual(terminal.surfaceKind, .water)
        XCTAssertEqual(terminal.positionMeters.z, -1.05, accuracy: 1e-7)
        // XY follows the ballistic path at the exact terminal time. A
        // sample-tick implementation would be one cadence ahead here.
        XCTAssertEqual(terminal.positionMeters.x,
                       priorBounce.positionMeters.x + priorBounce.velocityMetersPerSecond.x * (terminal.timeSeconds - priorBounce.timeSeconds),
                       accuracy: 1e-6)
    }

    func testHeightAwareThinPondClearedBeforeBounceEndpointContinues() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-10, -10, 0), Vector3D(100, -10, 0),
            Vector3D(-10, 10, 0), Vector3D(100, 10, 0)
        ], indices: [0, 1, 2, 1, 3, 2])
        let pond = try TerrainSurfaceRegion(id: "thin-pond", priority: 50,
                                            shape: .rectangle(minimum: TerrainPoint2D(1, -5), maximum: TerrainPoint2D(2, 5)),
                                            profile: .water)
        let terrain = TerrainContract(surfaceMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [pond]), floorMesh: floor)
        let landing = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(28, 0, -4), spinRPM: 2500,
                                      phase: .flight)

        let result = try GroundInteractionEngine().simulate(landingPoint: landing, terrain: terrain)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertNotEqual(result.points.last?.surfaceKind, .water)
        XCTAssertGreaterThan(result.points.last?.positionMeters.x ?? 0, 2)
        XCTAssertTrue(result.points.contains { $0.phase == .bounce && $0.positionMeters.z > -0.5 })
    }

    func testHeightAwareLevelWetEndpointCountsAsWaterContact() throws {
        let floor = try TerrainTriangleMesh(vertices: [
            Vector3D(-10, -10, 0), Vector3D(100, -10, 0),
            Vector3D(-10, 10, 0), Vector3D(100, 10, 0)
        ], indices: [0, 1, 2, 1, 3, 2])
        let pond = try TerrainSurfaceRegion(id: "level-pond", priority: 50,
                                            shape: .rectangle(minimum: TerrainPoint2D(1, -5), maximum: TerrainPoint2D(100, 5)),
                                            profile: .water)
        let terrain = TerrainContract(surfaceMap: try TerrainSurfaceMap(defaultProfile: .fairway, regions: [pond]), floorMesh: floor)
        let landing = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(28, 0, -4), spinRPM: 2500,
                                      phase: .flight)

        let result = try GroundInteractionEngine().simulate(landingPoint: landing, terrain: terrain)
        XCTAssertEqual(result.points.last?.phase, .stopped)
        XCTAssertEqual(result.points.last?.surfaceKind, .water)
        XCTAssertEqual(result.points.last?.positionMeters.z ?? .nan, 0, accuracy: 1e-8)
    }

    private func makeDocument() throws -> NortheastRangeGeometryDocument {
        let vertices = [
            Vector3D(-73.152, -140, 0), Vector3D(420, -140, 0),
            Vector3D(420, 140, 0), Vector3D(-73.152, 140, 0)
        ]
        let floor = NortheastRangeGeometryDocument.Floor(vertices: vertices,
                                                           indices: [0, 1, 2, 0, 2, 3])
        let fairwayPoints = [TerrainPoint2D(-70, -50), TerrainPoint2D(360, -50), TerrainPoint2D(360, 50), TerrainPoint2D(-70, 50)]
        let waterPoints = [TerrainPoint2D(2, -8), TerrainPoint2D(8, -8), TerrainPoint2D(8, 8), TerrainPoint2D(2, 8)]
        var regions = [NortheastRangeGeometryDocument.Region(id: "fairway", kind: .fairway, priority: 10, points: fairwayPoints),
                       NortheastRangeGeometryDocument.Region(id: "water", kind: .water, priority: 50, points: waterPoints)]
        let expected = NortheastRangeGeometryValidator.expectedFlags
        let ids = ["red", "white", "blue", "yellow", "gold"]
        var targets: [NortheastRangeGeometryDocument.Target] = []
        for id in ids {
            guard let flag = expected[id] else { throw XCTSkip("missing fixture target") }
            let green = "green.\(id)", fringe = "fringe.\(id)", bunker = "bunker.\(id)", bunkerB = "bunker.\(id).b"
            regions += [
                .init(id: green, kind: .green, priority: 30, points: [TerrainPoint2D(flag.x - 2, flag.y - 2), TerrainPoint2D(flag.x + 2, flag.y - 2), TerrainPoint2D(flag.x + 2, flag.y + 2), TerrainPoint2D(flag.x - 2, flag.y + 2)]),
                .init(id: fringe, kind: .fringe, priority: 20, points: [TerrainPoint2D(flag.x - 3, flag.y - 3), TerrainPoint2D(flag.x + 3, flag.y - 3), TerrainPoint2D(flag.x + 3, flag.y + 3), TerrainPoint2D(flag.x - 3, flag.y + 3)]),
                .init(id: bunker, kind: .sand, priority: 40, points: [TerrainPoint2D(flag.x - 5, flag.y - 1), TerrainPoint2D(flag.x - 4, flag.y - 1), TerrainPoint2D(flag.x - 4, flag.y + 1), TerrainPoint2D(flag.x - 5, flag.y + 1)]),
                .init(id: bunkerB, kind: .sand, priority: 40, points: [TerrainPoint2D(flag.x + 4, flag.y - 1), TerrainPoint2D(flag.x + 5, flag.y - 1), TerrainPoint2D(flag.x + 5, flag.y + 1), TerrainPoint2D(flag.x + 4, flag.y + 1)])
            ]
            let yards = [100, 150, 200, 250, 300][ids.firstIndex(of: id)!]
            targets.append(.init(id: id, yards: yards, flag: .init(x: flag.x, y: flag.y), greenRegionID: green, fringeRegionID: fringe, bunkerRegionIDs: [bunker, bunkerB]))
        }
        return NortheastRangeGeometryDocument(floor: floor, regions: regions, targets: targets)
    }
}
