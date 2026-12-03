import XCTest
@testable import OPSLaunchCore

final class TerrainTriangleMeshTests: XCTestCase {
    private func makeMesh(outside: TerrainMeshOutsideBehavior = .reject) throws -> TerrainTriangleMesh {
        try TerrainTriangleMesh(
            vertices: [Vector3D(0, 0, 0), Vector3D(10, 0, 1), Vector3D(0, 10, 2),
                       Vector3D(10, 10, 3)],
            indices: [0, 1, 2, 1, 3, 2], outsideBehavior: outside)
    }

    func testBarycentricHeightAndUpwardNormalAreDeterministic() throws {
        let mesh = try makeMesh()
        let sample = try XCTUnwrap(mesh.sample(at: TerrainPoint2D(2.5, 2.5)))
        XCTAssertEqual(sample.heightMeters, 0.75, accuracy: 1e-12)
        XCTAssertEqual(sample.normal.z, 1 / sqrt(1 + 0.1 * 0.1 + 0.2 * 0.2), accuracy: 1e-12)
        XCTAssertEqual(sample.triangleIndex, 0)
        XCTAssertEqual(mesh.sample(at: TerrainPoint2D(5, 5))?.triangleIndex, 0)
    }

    func testOutsideCoverageIsRejectedOrClampedByExplicitPolicy() throws {
        let mesh = try makeMesh()
        XCTAssertNil(mesh.sample(at: TerrainPoint2D(20, 20)))
        let clamped = try XCTUnwrap(makeMesh(outside: .clampToNearestTriangle).sample(at: TerrainPoint2D(20, 20)))
        XCTAssertTrue(clamped.heightMeters.isFinite)
        XCTAssertEqual(clamped.position.x, 10, accuracy: 1e-9)
        XCTAssertEqual(clamped.position.y, 10, accuracy: 1e-9)
    }

    func testRejectsMalformedOrAmbiguousFloorMesh() throws {
        XCTAssertThrowsError(try TerrainTriangleMesh(vertices: [Vector3D(0, 0, 0)], indices: [0, 0, 0]))
        XCTAssertThrowsError(try TerrainTriangleMesh(vertices: [Vector3D(0, 0, 0), Vector3D(1, 0, 0), Vector3D(0, 1, 0), Vector3D(1, 1, 0)], indices: [0, 1, 2, 0, 1, 2]))
        XCTAssertThrowsError(try TerrainTriangleMesh(vertices: [Vector3D(0, 0, 0), Vector3D(1, 0, 0), Vector3D(0, 1, 0)], indices: [0, 1, 7]))
        XCTAssertThrowsError(try TerrainTriangleMesh(vertices: [Vector3D(0, 0, 0), Vector3D(1, 0, 0), Vector3D(0, 1, 0), Vector3D(1, 0, 0.5), Vector3D(1, 1, 0), Vector3D(0, 1, 0)], indices: [0, 1, 2, 3, 4, 5])) { XCTAssertEqual($0 as? TerrainTriangleMeshError, .discontinuousSeam) }
        XCTAssertThrowsError(try TerrainTriangleMesh(vertices: [Vector3D(Double.greatestFiniteMagnitude, 0, 0), Vector3D(0, 1, 0), Vector3D(0, 0, 1)], indices: [0, 1, 2])) { XCTAssertEqual($0 as? TerrainTriangleMeshError, .invalidVertex) }
    }

    func testCodableRoundTripPreservesImportedFloor() throws {
        let value = try makeMesh()
        XCTAssertEqual(try JSONDecoder().decode(TerrainTriangleMesh.self, from: JSONEncoder().encode(value)), value)
    }
}
