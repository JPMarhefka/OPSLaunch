import XCTest
@testable import OPSLaunchRangeRenderSupport
import OPSLaunchCore

final class RangeDemoPlaybackTests: XCTestCase {
    func testEveryPresetTargetBuildsFiniteOrderedPlayback() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        for target in manifest.targets {
            let playback = try RangeDemoPlaybackBuilder.build(target: target, manifest: manifest)
            XCTAssertGreaterThanOrEqual(playback.frames.count, 2)
            XCTAssertTrue(playback.frames.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite })
            XCTAssertTrue(zip(playback.frames, playback.frames.dropFirst()).allSatisfy { $0.timeSeconds < $1.timeSeconds })
            XCTAssertEqual(playback.frames.last?.phase, .stopped)
            XCTAssertEqual(playback.frames.last?.positionMeters.z ?? -1, 0, accuracy: 1e-12)
            XCTAssertTrue(manifest.terrainMap.sample(at: TerrainPoint2D(playback.frames.last!.positionMeters.x, playback.frames.last!.positionMeters.y)).profile.kind != .sand)
        }
    }

    func testChangingTargetChangesOnlyWorldAimTransform() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let a = try RangeDemoPlaybackBuilder.build(target: manifest.targets[0], manifest: manifest)
        let b = try RangeDemoPlaybackBuilder.build(target: manifest.targets[1], manifest: manifest)
        XCTAssertEqual(a.frames.count, b.frames.count)
        XCTAssertEqual(a.frames.map(\.timeSeconds), b.frames.map(\.timeSeconds))
        XCTAssertNotEqual(a.frames.last?.positionMeters, b.frames.last?.positionMeters)
    }

    func testStoppedBallUsesRendererClearance() throws {
        let manifest = RangeSceneManifest.privateCourseDrivingRange
        let playback = try RangeDemoPlaybackBuilder.build(target: manifest.targets[0], manifest: manifest)
        let ball = RangeRealityCoordinateAdapter.realityKitBallCenter(from: playback.frames.last!.positionMeters)
        XCTAssertEqual(ball.y, RangeRealityCoordinateAdapter.ballRadiusMeters, accuracy: 1e-12)
    }
}
