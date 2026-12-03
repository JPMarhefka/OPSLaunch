import XCTest
@testable import OPSLaunchCore

final class TrajectoryPlaybackTests: XCTestCase {
    private func points() -> [TrajectoryPoint] {
        [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(10, 0, 6), spinRPM: 2400, phase: .flight, angularVelocityRadiansPerSecond: Vector3D(0, -200, 0)),
            TrajectoryPoint(timeSeconds: 0.5, positionMeters: Vector3D(5, 0, 1), velocityMetersPerSecond: Vector3D(10, 0, -2), spinRPM: 2300, phase: .flight, angularVelocityRadiansPerSecond: Vector3D(0, -190, 0)),
            TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(10, 0, 0), velocityMetersPerSecond: Vector3D(8, 0, -4), spinRPM: 2200, phase: .flight, angularVelocityRadiansPerSecond: Vector3D(0, -180, 0)),
            TrajectoryPoint(timeSeconds: 1.1, positionMeters: Vector3D(10.5, 0, 0.2), velocityMetersPerSecond: Vector3D(6, 0, 2), spinRPM: 1800, phase: .bounce, angularVelocityRadiansPerSecond: Vector3D(0, -150, 0)),
            TrajectoryPoint(timeSeconds: 1.3, positionMeters: Vector3D(11.5, 0, 0), velocityMetersPerSecond: Vector3D(5, 0, -2), spinRPM: 1500, phase: .bounce, angularVelocityRadiansPerSecond: Vector3D(0, -120, 0)),
            TrajectoryPoint(timeSeconds: 1.5, positionMeters: Vector3D(12, 0, 0), velocityMetersPerSecond: Vector3D(4, 0, 0), spinRPM: 1200, phase: .roll),
            TrajectoryPoint(timeSeconds: 2, positionMeters: Vector3D(13, 0, 0), velocityMetersPerSecond: .zero, spinRPM: 0, phase: .stopped, angularVelocityRadiansPerSecond: .zero)
        ]
    }

    func testPlaybackSamplesEventsAndExactBoundariesAtMultipleRates() throws {
        let sixty = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(points())
        let oneTwenty = try TrajectoryPlaybackBuilder(frameRateHz: 120).build(points())
        XCTAssertEqual(try XCTUnwrap(sixty.frames.first).timeSeconds, 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(sixty.frames.last).timeSeconds, 2, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(sixty.frames.last).normalizedProgress, 1, accuracy: 1e-12)
        XCTAssertEqual(sixty.durationSeconds, 2, accuracy: 1e-12)
        XCTAssertEqual(sixty.coordinateSystem, .targetLineSI)
        XCTAssertEqual(sixty.coordinateSystem.rawValue, "xDownrangeYRightZUp")
        XCTAssertEqual(sixty.events.map(\.kind), [.launch, .landing, .bounceContact, .rollStarted, .stopped])
        XCTAssertEqual(sixty.events.map(\.timeSeconds), [0, 1, 1.3, 1.5, 2])
        XCTAssertEqual(oneTwenty.events, sixty.events)
        // The two contact/phase boundary times (1.3 and 1.5) already fall
        // exactly on the 60 Hz cadence, so they are deduplicated.
        XCTAssertEqual(sixty.frames.count, 121)
        XCTAssertTrue(sixty.frames.allSatisfy { $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite && ($0.angularVelocityRadiansPerSecond?.isFinite ?? true) && $0.normalizedProgress.isFinite && $0.positionMeters.z >= 0 })
        XCTAssertTrue(zip(sixty.frames, sixty.frames.dropFirst()).allSatisfy { $0.timeSeconds < $1.timeSeconds })
        XCTAssertEqual(sixty.frames.last?.phase, .stopped)
        XCTAssertEqual(sixty.frames.last?.angularVelocityRadiansPerSecond, .zero)
    }

    func testPlaybackRejectsInvalidRateAndDuplicateSourceTime() throws {
        XCTAssertThrowsError(try TrajectoryPlaybackBuilder(frameRateHz: 0)) { XCTAssertEqual($0 as? TrajectoryPlaybackError, .invalidFrameRate) }
        var duplicate = points(); duplicate[1] = TrajectoryPoint(timeSeconds: 0, positionMeters: duplicate[1].positionMeters, velocityMetersPerSecond: duplicate[1].velocityMetersPerSecond, spinRPM: duplicate[1].spinRPM, phase: duplicate[1].phase)
        XCTAssertThrowsError(try TrajectoryPlaybackBuilder().build(duplicate)) { XCTAssertEqual($0 as? TrajectoryPlaybackError, .invalidInput) }
    }

    func testPlaybackLeavesAngularVelocityUnavailableWhenSourceIsLegacy() throws {
        let legacy = points().map { TrajectoryPoint(timeSeconds: $0.timeSeconds, positionMeters: $0.positionMeters, velocityMetersPerSecond: $0.velocityMetersPerSecond, spinRPM: $0.spinRPM, phase: $0.phase) }
        let playback = try TrajectoryPlaybackBuilder().build(legacy)
        XCTAssertTrue(playback.frames.allSatisfy { $0.angularVelocityRadiansPerSecond == nil })
    }

    func testBounceContactToReboundUsesLinearBoundaryInterpolation() throws {
        let contact = TrajectoryPoint(timeSeconds: 0, positionMeters: .zero,
                                      velocityMetersPerSecond: Vector3D(5, 0, -4), spinRPM: 1200,
                                      phase: .bounce)
        let rebound = TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(5, 0, 1),
                                      velocityMetersPerSecond: Vector3D(5, 0, 4), spinRPM: 1100,
                                      phase: .bounce)
        let stopped = TrajectoryPoint(timeSeconds: 2, positionMeters: Vector3D(10, 0, 0),
                                      velocityMetersPerSecond: .zero, spinRPM: 0, phase: .stopped)
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 2).build([contact, rebound, stopped])
        let midpoint = try XCTUnwrap(playback.frames.first { abs($0.timeSeconds - 0.5) < 1e-12 })
        // Hermite interpolation would produce -0.5 m here from the
        // discontinuous contact/rebound velocities; guarded linear sampling
        // must preserve the positive 0.5 m rebound arc instead.
        XCTAssertEqual(midpoint.positionMeters.z, 0.5, accuracy: 1e-12)
        XCTAssertGreaterThan(midpoint.positionMeters.z, 0)
    }

    func testRaisedBounceMetadataDrivesExactPlaybackEvent() throws {
        let contact = TrajectoryPoint(timeSeconds: 1.25,
                                      positionMeters: Vector3D(10, 2, 0.37),
                                      velocityMetersPerSecond: Vector3D(4, 0, -2),
                                      spinRPM: 1200, phase: .bounce,
                                      surfaceKind: .fairway,
                                      terrainRegionID: "fairway.raised",
                                      interaction: .bounceContact)
        let rebound = TrajectoryPoint(timeSeconds: 1.5,
                                       positionMeters: Vector3D(11, 2, 0.7),
                                       velocityMetersPerSecond: Vector3D(4, 0, 1),
                                       spinRPM: 1100, phase: .bounce,
                                       surfaceKind: .fairway,
                                       terrainRegionID: "fairway.raised")
        let stopped = TrajectoryPoint(timeSeconds: 2,
                                      positionMeters: Vector3D(13, 2, 0.37),
                                      velocityMetersPerSecond: .zero, spinRPM: 0,
                                      phase: .stopped, surfaceKind: .fairway,
                                      terrainRegionID: "fairway.raised")
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 60).build([contact, rebound, stopped])
        let event = try XCTUnwrap(playback.events.first { $0.kind == .bounceContact })
        XCTAssertEqual(event.timeSeconds, contact.timeSeconds, accuracy: 1e-12)
        XCTAssertEqual(event.positionMeters, contact.positionMeters)
        XCTAssertEqual(playback.frames.first { abs($0.timeSeconds - contact.timeSeconds) < 1e-12 }?.interaction, .bounceContact)
    }

    func testAnalysisConvenienceMatchesPointBuildAndRejectsDegenerateInput() throws {
        let analysis = TrajectoryAnalysis(modelVersion: "test", carryYards: 1, apexYards: 1,
                                           flightTimeSeconds: 1, landingSpeedMPH: 1,
                                           landingAngleDegrees: 1, confidence: 0.5, points: points())
        let builder = try TrajectoryPlaybackBuilder(frameRateHz: 60)
        XCTAssertEqual(try builder.build(analysis), try builder.build(analysis.points))
        XCTAssertThrowsError(try builder.build([points()[0]])) {
            XCTAssertEqual($0 as? TrajectoryPlaybackError, .invalidInput)
        }
        let zeroDuration = points().map { TrajectoryPoint(timeSeconds: 0, positionMeters: $0.positionMeters,
                                                           velocityMetersPerSecond: $0.velocityMetersPerSecond,
                                                           spinRPM: $0.spinRPM, phase: $0.phase,
                                                           angularVelocityRadiansPerSecond: $0.angularVelocityRadiansPerSecond) }
        XCTAssertThrowsError(try builder.build(zeroDuration)) {
            XCTAssertEqual($0 as? TrajectoryPlaybackError, .invalidInput)
        }
    }

    func testSurfaceMetadataAndChangeEventsRemainExactAcrossPlaybackRates() throws {
        let source = points().enumerated().map { index, point in
            TrajectoryPoint(timeSeconds: point.timeSeconds, positionMeters: point.positionMeters,
                            velocityMetersPerSecond: point.velocityMetersPerSecond, spinRPM: point.spinRPM,
                            phase: point.phase, angularVelocityRadiansPerSecond: point.angularVelocityRadiansPerSecond,
                            surfaceKind: index < 3 ? nil : (index < 5 ? .fairway : .rough),
                            terrainRegionID: index < 3 ? nil : (index < 5 ? "fairway" : "rough"))
        }
        let sixty = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(source)
        let oneTwenty = try TrajectoryPlaybackBuilder(frameRateHz: 120).build(source)
        let changes = sixty.events.filter { $0.kind == .surfaceChanged }
        XCTAssertEqual(changes.count, 2)
        XCTAssertNil(changes[0].fromSurfaceKind); XCTAssertEqual(changes[0].toSurfaceKind, .fairway); XCTAssertEqual(changes[0].terrainRegionID, "fairway")
        XCTAssertEqual(changes[1].fromSurfaceKind, .fairway); XCTAssertEqual(changes[1].toSurfaceKind, .rough); XCTAssertEqual(changes[1].terrainRegionID, "rough")
        XCTAssertEqual(oneTwenty.events, sixty.events)
        XCTAssertEqual(sixty.frames.first { $0.timeSeconds == 1.1 }?.surfaceKind, .fairway)
        XCTAssertEqual(sixty.frames.first { $0.timeSeconds == 1.5 }?.terrainRegionID, "rough")
    }

    func testSurfaceBoundaryFramesStayLowerBeforeExactBoundary() throws {
        let source = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, 1), spinRPM: 1, phase: .flight, surfaceKind: nil),
            TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(1, 0, 0), velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 1, phase: .flight, surfaceKind: .fairway),
            TrajectoryPoint(timeSeconds: 2, positionMeters: Vector3D(2, 0, 0), velocityMetersPerSecond: .zero, spinRPM: 0, phase: .stopped, surfaceKind: .rough)
        ]
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 2).build(source)
        XCTAssertEqual(playback.frames.first { $0.timeSeconds == 0.5 }?.surfaceKind, nil)
        XCTAssertEqual(playback.frames.first { $0.timeSeconds == 1 }?.surfaceKind, .fairway)
        XCTAssertEqual(playback.frames.first { $0.timeSeconds == 1.5 }?.surfaceKind, .rough)
    }

    func testLandingSurfaceEntryEventUsesExactLandingTimeWithoutDelayedDuplicate() throws {
        let source = [
            TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: Vector3D(1, 0, 1), spinRPM: 1, phase: .flight),
            TrajectoryPoint(timeSeconds: 1, positionMeters: Vector3D(1, 0, 0), velocityMetersPerSecond: Vector3D(1, 0, -1), spinRPM: 1, phase: .flight),
            TrajectoryPoint(timeSeconds: 1.1, positionMeters: Vector3D(1.1, 0, 0), velocityMetersPerSecond: Vector3D(1, 0, 0), spinRPM: 1, phase: .roll, surfaceKind: .fairway),
            TrajectoryPoint(timeSeconds: 2, positionMeters: Vector3D(2, 0, 0), velocityMetersPerSecond: .zero, spinRPM: 0, phase: .stopped, surfaceKind: .fairway)
        ]
        let playback = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(source)
        let entries = playback.events.filter { $0.kind == .surfaceChanged }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].timeSeconds, 1, accuracy: 1e-12)
        XCTAssertEqual(entries[0].toSurfaceKind, .fairway)
        XCTAssertEqual(entries[0].positionMeters, source[1].positionMeters)
    }
}
