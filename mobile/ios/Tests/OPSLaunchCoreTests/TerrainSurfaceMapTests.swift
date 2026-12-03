import XCTest
@testable import OPSLaunchCore

final class TerrainSurfaceMapTests: XCTestCase {
    private let rough = GroundSurfaceProfile.rough

    func testShapesContainBoundariesAndPriorityUsesFirstDeclarationOnTies() throws {
        let circle = TerrainRegionShape.circle(center: TerrainPoint2D(2, 2), radius: 2)
        let rectangle = TerrainRegionShape.rectangle(minimum: TerrainPoint2D(0, 0), maximum: TerrainPoint2D(4, 4))
        let polygon = TerrainRegionShape.polygon(vertices: [TerrainPoint2D(0, 0), TerrainPoint2D(4, 0), TerrainPoint2D(2, 3)])
        XCTAssertTrue(circle.contains(TerrainPoint2D(4, 2)))
        XCTAssertTrue(rectangle.contains(TerrainPoint2D(0, 0)))
        XCTAssertTrue(polygon.contains(TerrainPoint2D(2, 0)))

        let first = try TerrainSurfaceRegion(id: "first", priority: 5, shape: rectangle, profile: .green)
        let second = try TerrainSurfaceRegion(id: "second", priority: 5, shape: rectangle, profile: rough)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [first, second])
        XCTAssertEqual(map.sample(at: TerrainPoint2D(2, 2)).regionID, "first")
        XCTAssertEqual(map.sample(x: 2, y: 2).regionID, "first")
        XCTAssertEqual(map.sample(at: TerrainPoint2D(-1, 2)).profile.kind, .fairway)
    }

    func testInvalidGeometryIDsAndDuplicateRegionsAreRejected() {
        XCTAssertThrowsError(try TerrainSurfaceRegion(id: "", priority: 0, shape: .circle(center: TerrainPoint2D(0, 0), radius: 1), profile: rough))
        XCTAssertThrowsError(try TerrainSurfaceRegion(id: "bad", priority: 0, shape: .circle(center: TerrainPoint2D(0, 0), radius: 0), profile: rough))
        XCTAssertThrowsError(try TerrainSurfaceRegion(id: "poly", priority: 0, shape: .polygon(vertices: [TerrainPoint2D(0, 0), TerrainPoint2D(1, 0)]), profile: rough))
        let one = try! TerrainSurfaceRegion(id: "dup", priority: 0, shape: .circle(center: TerrainPoint2D(0, 0), radius: 1), profile: rough)
        XCTAssertThrowsError(try TerrainSurfaceMap(defaultProfile: .fairway, regions: [one, one]))
    }

    func testNarrowRegionTransitionIsFoundWhenEndpointsHaveSameDefaultSurface() throws {
        let bunker = try TerrainSurfaceRegion(id: "bunker", priority: 10,
            shape: .rectangle(minimum: TerrainPoint2D(5, -1), maximum: TerrainPoint2D(5.25, 1)), profile: .sand)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [bunker])
        let transition = try XCTUnwrap(map.firstTransition(from: TerrainPoint2D(0, 0), to: TerrainPoint2D(10, 0)))
        XCTAssertEqual(transition.fraction, 0.5, accuracy: 1e-12)
        XCTAssertEqual(transition.position.x, 5, accuracy: 1e-12)
        XCTAssertEqual(transition.from.profile.kind, .fairway)
        XCTAssertEqual(transition.to.profile.kind, .sand)
        let exit = try XCTUnwrap(map.firstTransition(from: TerrainPoint2D(5.1, 0), to: TerrainPoint2D(10, 0)))
        XCTAssertEqual(exit.to.profile.kind, .fairway)
    }

    func testMapAndSamplesAreCodableAndUniformIsEquivalent() throws {
        let region = try TerrainSurfaceRegion(id: "green", priority: 2,
            shape: .circle(center: TerrainPoint2D(4, 0), radius: 2), profile: .green)
        let map = try TerrainSurfaceMap(defaultProfile: .fairway, regions: [region])
        XCTAssertEqual(try JSONDecoder().decode(TerrainSurfaceMap.self, from: JSONEncoder().encode(map)), map)
        let uniform = try TerrainSurfaceMap.uniform(.fairway)
        XCTAssertEqual(uniform.sample(at: TerrainPoint2D(0, 0)).profile, .fairway)
        XCTAssertNil(uniform.sample(at: TerrainPoint2D(0, 0)).regionID)
    }

    func testValidatedSamplingRejectsNonfiniteCoordinates() throws {
        let map = try TerrainSurfaceMap(defaultProfile: .fairway)
        XCTAssertThrowsError(try map.validatedSample(at: TerrainPoint2D(.nan, 0))) {
            XCTAssertEqual($0 as? TerrainSurfaceMapError, .invalidPoint)
        }
        XCTAssertThrowsError(try map.firstTransition(from: TerrainPoint2D(0, 0), to: TerrainPoint2D(.infinity, 0))) {
            XCTAssertEqual($0 as? TerrainSurfaceMapError, .invalidSegment)
        }
    }
}
