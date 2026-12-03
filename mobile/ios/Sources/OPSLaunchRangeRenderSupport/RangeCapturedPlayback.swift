// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public enum RangeCapturedPlaybackError: Error, Equatable, Sendable {
    case targetNotInManifest
}

public enum RangeCapturedPlaybackBuilder {
    /// Builds and world-aligns one captured trajectory. The target-line to
    /// world transform is applied once here; renderer timer ticks consume the
    /// resulting immutable frames.
    public static func build(analysis: TrajectoryAnalysis, target: RangeTarget, manifest: RangeSceneManifest) throws -> TrajectoryPlayback {
        let local = try TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        return try build(playback: local, target: target, manifest: manifest)
    }

    /// Applies the selected target alignment to an already validated local
    /// playback. The core 60 Hz trajectory is therefore built once per shot.
    public static func build(playback local: TrajectoryPlayback, target: RangeTarget, manifest: RangeSceneManifest) throws -> TrajectoryPlayback {
        guard manifest.targets.first(where: { $0.id == target.id }) == target else {
            throw RangeCapturedPlaybackError.targetNotInManifest
        }
        let aim = try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                       flagPositionMeters: manifest.id == "ops.northeast.flat.v1"
                                       ? TerrainPoint2D(target.flagPositionMeters.x, manifest.teeComplex.launchOriginMeters.y)
                                       : target.flagPositionMeters)
        let frames = local.frames.map { frame in
            TrajectoryPlaybackFrame(timeSeconds: frame.timeSeconds,
                                    normalizedProgress: frame.normalizedProgress,
                                    positionMeters: aim.worldPosition(for: frame.positionMeters),
                                    velocityMetersPerSecond: aim.worldVector(for: frame.velocityMetersPerSecond),
                                    angularVelocityRadiansPerSecond: frame.angularVelocityRadiansPerSecond.map(aim.worldVector),
                                    phase: frame.phase,
                                    surfaceKind: frame.surfaceKind,
                                    terrainRegionID: frame.terrainRegionID,
                                    interaction: frame.interaction)
        }
        let events = local.events.map { event in
            TrajectoryPlaybackEvent(kind: event.kind,
                                    timeSeconds: event.timeSeconds,
                                    positionMeters: aim.worldPosition(for: event.positionMeters),
                                    fromSurfaceKind: event.fromSurfaceKind,
                                    toSurfaceKind: event.toSurfaceKind,
                                    terrainRegionID: event.terrainRegionID,
                                    interaction: event.interaction)
        }
        return TrajectoryPlayback(frames: frames, events: events, durationSeconds: local.durationSeconds, frameRateHz: local.frameRateHz, coordinateSystem: local.coordinateSystem)
    }
}
