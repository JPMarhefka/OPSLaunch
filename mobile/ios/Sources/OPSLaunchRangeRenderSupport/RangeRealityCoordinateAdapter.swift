// SPDX-License-Identifier: AGPL-3.0-or-later

import OPSLaunchCore

public extension ClubProfile {
    /// Woods and explicit driver records launch from a visible physical tee;
    /// irons/wedges and other clubs remain on the turf surface.
    var usesVisibleTeePeg: Bool {
        category == .wood || displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "driver"
    }
}

public enum RangeLaunchPresentation {
    public static let raisedTeeOffsetMeters = 0.038
    public static let launchBlendDurationSeconds = 0.12

    /// The wood/driver tee offset fades into the measured trajectory over the
    /// first short airborne interval. Landing and all ground phases use the
    /// immutable trajectory position without a presentation offset.
    public static func opsPosition(frame: TrajectoryPlaybackFrame?,
                                   launchAnchor: Vector3D,
                                   club: ClubProfile?) -> Vector3D {
        let base = frame?.positionMeters ?? launchAnchor
        guard club?.usesVisibleTeePeg == true,
              frame?.phase == .flight || frame == nil else { return base }
        let elapsed = max(0, frame?.timeSeconds ?? 0)
        guard elapsed < launchBlendDurationSeconds else { return base }
        let fraction = 1 - elapsed / launchBlendDurationSeconds
        return base + Vector3D(0, 0, raisedTeeOffsetMeters * fraction)
    }
}

/// Numeric boundary between OPS target-line coordinates and RealityKit.
/// RealityKit values are intentionally represented by core Vector3D here so
/// this target remains testable on macOS without importing RealityKit.
public enum RangeRealityCoordinateAdapter {
    public static let ballRadiusMeters = 0.02135

    /// OPS (x downrange, y right, z up) -> RealityKit (x right, y up,
    /// z toward viewer).
    public static func realityKitPosition(from ops: Vector3D) -> Vector3D {
        Vector3D(ops.y, ops.z, -ops.x)
    }

    public static func realityKitVector(from ops: Vector3D) -> Vector3D {
        realityKitPosition(from: ops)
    }

    public static func realityKitBallCenter(from ops: Vector3D) -> Vector3D {
        realityKitBallCenter(from: ops, radiusMeters: ballRadiusMeters)
    }

    /// Converts a physics contact point to the visible sphere center.  The
    /// imported Native29 anchor owns the measured radius; callers that carry
    /// that contract pass it here so the offset is applied exactly once.
    public static func realityKitBallCenter(from ops: Vector3D, radiusMeters: Double) -> Vector3D {
        guard radiusMeters.isFinite, radiusMeters > 0 else { return realityKitPosition(from: ops) }
        return realityKitPosition(from: Vector3D(ops.x, ops.y, ops.z + radiusMeters))
    }
}
