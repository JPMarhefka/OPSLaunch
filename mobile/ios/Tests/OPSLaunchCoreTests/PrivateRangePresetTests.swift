import XCTest
@testable import OPSLaunchCore

final class PrivateRangePresetTests: XCTestCase {
    func testBuiltInPresetHasApprovedTargetsAndStalls() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        XCTAssertEqual(manifest.id, "ops.private-range.v1")
        XCTAssertEqual(manifest.teeComplex.stallCount, 13)
        XCTAssertEqual(manifest.teeComplex.stallSpacingMeters, 3.66, accuracy: 1e-12)
        XCTAssertEqual(manifest.teeComplex.primaryStallIndex, 6)
        let expected: [(String, RangeFlagColor, Int, Double, Double)] = [
            ("target.red.100", .red, 100, 88.536399, -22.86),
            ("target.white.150", .white, 150, 135.241584, 22.86),
            ("target.blue.200", .blue, 200, 180.810895, -27.432),
            ("target.yellow.250", .yellow, 250, 226.948112, 27.432),
            ("target.gold.300", .gold, 300, 274.32, 0)
        ]
        XCTAssertEqual(manifest.targets.map(\.id), expected.map(\.0))
        for (target, item) in zip(manifest.targets, expected) {
            XCTAssertEqual(target.flagColor, item.1); XCTAssertEqual(target.nominalDistanceYards, item.2)
            XCTAssertEqual(target.flagPositionMeters.x, item.3, accuracy: 1e-12); XCTAssertEqual(target.flagPositionMeters.y, item.4, accuracy: 1e-12)
            XCTAssertEqual(hypot(target.flagPositionMeters.x, target.flagPositionMeters.y), Double(item.2) * 0.9144, accuracy: 1e-6)
        }
    }

    func testPresetRegionHierarchyIsUniqueAndFlat() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        XCTAssertEqual(manifest.terrainMap.defaultProfile.kind, .rough)
        XCTAssertEqual(manifest.terrainMap.regions.first(where: { $0.profile.kind == .fairway })?.priority, 10)
        XCTAssertEqual(manifest.terrainMap.regions.first(where: { $0.profile.kind == .fringe })?.priority, 20)
        XCTAssertEqual(manifest.terrainMap.regions.first(where: { $0.profile.kind == .green })?.priority, 30)
        XCTAssertEqual(manifest.terrainMap.regions.first(where: { $0.profile.kind == .sand })?.priority, 40)
        XCTAssertEqual(Set(manifest.targets.map { $0.greenRegionID }).count, 5)
        XCTAssertEqual(Set(manifest.targets.map { $0.fringeRegionID }).count, 5)
        XCTAssertEqual(Set(manifest.targets.flatMap { $0.bunkerRegionIDs }).count, 10)
        XCTAssertTrue(manifest.targets.allSatisfy { $0.visualElevationIntent.suggestedHeightMeters > 0 })
        XCTAssertEqual(manifest.playableSurfaceHeightMeters, 0)
        XCTAssertEqual(manifest, try JSONDecoder().decode(RangeSceneManifest.self, from: JSONEncoder().encode(manifest)))
    }

    func testTargetGeometryHasRequiredScaleAndDistinctSilhouettes() {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        XCTAssertGreaterThanOrEqual(manifest.visualIntent.vegetationZones.count, 3)
        XCTAssertTrue(manifest.visualIntent.elevationIntents.contains { $0.style == .fieldSwells })
        let greens = manifest.targets.compactMap { target in manifest.terrainMap.regions.first { $0.id == target.greenRegionID } }
        var signatures = Set<String>()
        for region in greens {
            guard case let .polygon(vertices) = region.shape else { return XCTFail("green must be polygon") }
            let xs = vertices.map(\.x), ys = vertices.map(\.y)
            XCTAssertTrue((xs.max()! - xs.min()!) >= 30 && (xs.max()! - xs.min()!) <= 36)
            XCTAssertTrue((ys.max()! - ys.min()!) >= 20 && (ys.max()! - ys.min()!) <= 28)
            signatures.insert(vertices.map { String(format: "%.3f,%.3f", $0.x - xs.min()!, $0.y - ys.min()!) }.joined(separator: ";"))
        }
        XCTAssertEqual(signatures.count, 5)
    }

    func testFringeIsAConsistentOnePointEightMetreEdgeCollar() {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        for target in manifest.targets {
            guard case let .polygon(green) = manifest.terrainMap.regions.first(where: { $0.id == target.greenRegionID })!.shape,
                  case .polygon = manifest.terrainMap.regions.first(where: { $0.id == target.fringeRegionID })!.shape else { return XCTFail("target regions must be polygons") }
            let area = zip(green, green.dropFirst() + [green[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
            for pair in zip(green, green.dropFirst() + [green[0]]) {
                let midpoint = TerrainPoint2D((pair.0.x + pair.1.x) / 2, (pair.0.y + pair.1.y) / 2)
                let dx = pair.1.x - pair.0.x, dy = pair.1.y - pair.0.y, length = hypot(dx, dy)
                var outward = area > 0 ? TerrainPoint2D(dy / length, -dx / length) : TerrainPoint2D(-dy / length, dx / length)
                let probe = TerrainPoint2D(midpoint.x + outward.x * 0.1, midpoint.y + outward.y * 0.1)
                if manifest.terrainMap.sample(at: probe).kind == .green { outward = TerrainPoint2D(-outward.x, -outward.y) }
                let near = TerrainPoint2D(midpoint.x + outward.x * 0.9, midpoint.y + outward.y * 0.9)
                let far = TerrainPoint2D(midpoint.x + outward.x * 4.0, midpoint.y + outward.y * 4.0)
                XCTAssertEqual(manifest.terrainMap.sample(at: near).kind, .fringe, "\(target.id) edge midpoint \(midpoint) near \(near)")
                XCTAssertNotEqual(manifest.terrainMap.sample(at: far).kind, .fringe, "\(target.id) far \(far)")
            }
        }
    }

    func testAimRotatesPositionsAndVectorsWithoutTranslation() throws {
        let aim = try RangeAimSolution(teeOriginMeters: Vector3D.zero, flagPositionMeters: TerrainPoint2D(0, 100))
        XCTAssertEqual(aim.yawRadians, .pi / 2, accuracy: 1e-12)
        let rotatedPosition = aim.worldPosition(for: Vector3D(2, 0, 1)); XCTAssertEqual(rotatedPosition.x, 0, accuracy: 1e-12); XCTAssertEqual(rotatedPosition.y, 2, accuracy: 1e-12); XCTAssertEqual(rotatedPosition.z, 1, accuracy: 1e-12)
        let rotatedVelocity = aim.worldVelocity(for: Vector3D(3, 4, 5)); XCTAssertEqual(rotatedVelocity.x, -4, accuracy: 1e-12); XCTAssertEqual(rotatedVelocity.y, 3, accuracy: 1e-12); XCTAssertEqual(rotatedVelocity.z, 5, accuracy: 1e-12)
        let translated = try RangeAimSolution(teeOriginMeters: Vector3D(10, 20, 3), flagPositionMeters: TerrainPoint2D(10, 120))
        XCTAssertEqual(translated.worldPosition(for: .zero), Vector3D(10, 20, 0))
        let angular = translated.worldAngularVelocity(for: Vector3D(1, 0, 0)); XCTAssertEqual(angular.x, 0, accuracy: 1e-12); XCTAssertEqual(angular.y, 1, accuracy: 1e-12); XCTAssertEqual(angular.z, 0, accuracy: 1e-12)
    }
}
