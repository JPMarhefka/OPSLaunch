// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public enum RangeDemoPlaybackError: Error, Equatable, Sendable { case targetNotInManifest }

/// Builds one deterministic compatibility-path pitching-wedge playback and
/// applies only the selected target's world transform. The trajectory engine
/// remains authoritative in target-line coordinates; the manifest terrain is
/// queried separately by the renderer for diagnostics.
public enum RangeDemoPlaybackBuilder {
    private static let compatibilityPlayback: TrajectoryPlayback = {
        let club = ClubProfile(displayName: "Pitching Wedge", category: .wedge, loftDegrees: 46)
        let launch = TrajectoryLaunchConditions(ballSpeedMPH: 80, verticalLaunchDegrees: 30, horizontalLaunchDegrees: nil, spinRPM: 7000, spinConfidence: 1, spinAxisDegrees: 0, club: club)
        let analysis = try! TrajectoryEngine().calculate(launch: launch, environment: .standard, landingSurface: .fairway, calculatedAt: Date(timeIntervalSince1970: 0))
        return try! TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
    }()
    public static func build(target: RangeTarget, manifest: RangeSceneManifest) throws -> TrajectoryPlayback {
        guard let canonical = manifest.targets.first(where: { $0.id == target.id }), canonical == target else { throw RangeDemoPlaybackError.targetNotInManifest }
        let aim = try RangeAimSolution(teeOriginMeters: manifest.teeComplex.launchOriginMeters,
                                       flagPositionMeters: manifest.id == "ops.northeast.flat.v1"
                                       ? TerrainPoint2D(canonical.flagPositionMeters.x, manifest.teeComplex.launchOriginMeters.y)
                                       : canonical.flagPositionMeters)
        if let terrain = manifest.terrainContract, manifest.physicsMode == .heightAwareV2 {
            let club = ClubProfile(displayName: "Pitching Wedge", category: .wedge, loftDegrees: 46)
            let launch = TrajectoryLaunchConditions(ballSpeedMPH: 80, verticalLaunchDegrees: 30, horizontalLaunchDegrees: nil, spinRPM: 7000, spinConfidence: 1, spinAxisDegrees: 0, club: club)
            let analysis = try TrajectoryEngine().calculate(launch: launch, terrain: terrain, aim: aim, holes: manifest.northeastHoles, calculatedAt: Date(timeIntervalSince1970: 0))
            return try TrajectoryPlaybackBuilder(frameRateHz: 60).build(analysis)
        }
        let frames = compatibilityPlayback.frames.map { frame in
            TrajectoryPlaybackFrame(timeSeconds: frame.timeSeconds, normalizedProgress: frame.normalizedProgress, positionMeters: aim.worldPosition(for: frame.positionMeters), velocityMetersPerSecond: aim.worldVector(for: frame.velocityMetersPerSecond), angularVelocityRadiansPerSecond: frame.angularVelocityRadiansPerSecond.map(aim.worldVector), phase: frame.phase, surfaceKind: frame.surfaceKind, terrainRegionID: frame.terrainRegionID, interaction: frame.interaction)
        }
        let events = compatibilityPlayback.events.map { event in
            TrajectoryPlaybackEvent(kind: event.kind, timeSeconds: event.timeSeconds, positionMeters: aim.worldPosition(for: event.positionMeters), fromSurfaceKind: event.fromSurfaceKind, toSurfaceKind: event.toSurfaceKind, terrainRegionID: event.terrainRegionID, interaction: event.interaction)
        }
        return TrajectoryPlayback(frames: frames, events: events, durationSeconds: compatibilityPlayback.durationSeconds, frameRateHz: compatibilityPlayback.frameRateHz, coordinateSystem: compatibilityPlayback.coordinateSystem)
    }
}
