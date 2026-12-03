// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Sweeps the simulated golf ball against the authored stick, cloth and cup.
/// Positions use the same OPS metres as the terrain and replay.
public enum NortheastRangeInteractionResolver {
    private static let ballRadius = 0.02135
    private static let poleHeight = 2.29
    private static let flagWidth = 0.60

    public struct FlightHit: Equatable, Sendable {
        public let fraction: Double
        public let kind: TrajectoryInteractionKind
        public let normal: Vector3D

        public init(fraction: Double, kind: TrajectoryInteractionKind, normal: Vector3D) {
            self.fraction = fraction
            self.kind = kind
            self.normal = normal
        }
    }

    /// The input positions track the ball's contact point. Raise the sphere
    /// centre for just this contact query, as the viewport does when drawing it.
    public static func firstFlightHit(from lower: Vector3D, to upper: Vector3D,
                                      holes: [NortheastRangeHole]) -> FlightHit? {
        guard lower.isFinite, upper.isFinite, !holes.isEmpty else { return nil }
        let delta = upper - lower
        guard delta.isFinite else { return nil }
        let center = lower + Vector3D(0, 0, ballRadius)
        var first: FlightHit?

        for hole in holes where hole.isValid {
            let start = center - hole.centerMeters
            let end = start + delta
            let padding = ballRadius + 0.035
            guard min(start.x, end.x) <= padding, max(start.x, end.x) >= -padding,
                  min(start.y, end.y) <= flagWidth + ballRadius, max(start.y, end.y) >= -padding,
                  min(start.z, end.z) <= poleHeight + ballRadius, max(start.z, end.z) >= -ballRadius else { continue }

            if let hit = poleHit(from: start, delta: delta), hit.fraction < (first?.fraction ?? .infinity) {
                first = hit
            }
            if let hit = flagHit(from: start, delta: delta), hit.fraction < (first?.fraction ?? .infinity) {
                first = hit
            }
        }
        return first
    }

    /// Accept a slow inward roll across the part of the opening where the
    /// centre can pass with clearance. Contact with the lip at speed continues.
    public static func cupCapture(from start: Vector3D, to end: Vector3D,
                                  velocity: Vector3D, holes: [NortheastRangeHole],
                                  ballRadiusMeters: Double = 0.02135,
                                  maximumEntrySpeedMetersPerSecond: Double = 1.25) -> (hole: NortheastRangeHole, fraction: Double)? {
        guard start.isFinite, end.isFinite, velocity.isFinite else { return nil }
        let speed = velocity.horizontalMagnitude
        guard speed > 0.02, speed <= maximumEntrySpeedMetersPerSecond else { return nil }
        let delta = end - start
        var first: (hole: NortheastRangeHole, fraction: Double)?
        for hole in holes where hole.isValid {
            let clearRadius = hole.radiusMeters - ballRadiusMeters
            let offset = start - hole.centerMeters
            guard clearRadius > 0,
                  let fraction = entryFraction(from: offset, delta: delta, radius: clearRadius),
                  fraction < (first?.fraction ?? .infinity) else { continue }
            let entry = offset + delta * fraction
            let inwardSpeed = -(entry.x * velocity.x + entry.y * velocity.y)
            guard inwardSpeed > 0 || entry.horizontalMagnitude < 1e-8 else { continue }
            first = (hole, fraction)
        }
        return first
    }

    private static func poleHit(from start: Vector3D, delta: Vector3D) -> FlightHit? {
        let planarDelta = Vector3D(delta.x, delta.y, 0)
        let planarStart = Vector3D(start.x, start.y, 0)
        let planarStepSquared = planarDelta.dot(planarDelta)
        let closest = planarStepSquared > 1e-16
            ? min(1, max(0, -planarStart.dot(planarDelta) / planarStepSquared)) : 0
        let height = start.z + delta.z * closest
        let radius: Double
        if height < 1.18 {
            radius = 0.0065 + 0.006 * min(1, max(0, (height - 0.08) / 1.10))
        } else {
            radius = 0.0125 - 0.006 * min(1, max(0, (height - 1.32) / 0.97))
        }

        if let fraction = entryFraction(from: start, delta: delta, radius: radius + ballRadius) {
            let hit = start + delta * fraction
            if hit.z >= -ballRadius, hit.z <= poleHeight + ballRadius,
               let normal = Vector3D(hit.x, hit.y, 0).normalized(),
               delta.dot(normal) < 0 {
                return FlightHit(fraction: fraction, kind: .poleContact, normal: normal)
            }
        }

        // A descending shot can also meet the end of the shaft.
        let capHeight = poleHeight + ballRadius
        guard delta.z < 0, start.z > capHeight, start.z + delta.z <= capHeight else { return nil }
        let fraction = (capHeight - start.z) / delta.z
        let hit = start + delta * fraction
        guard hit.horizontalMagnitude <= 0.0065 + ballRadius else { return nil }
        return FlightHit(fraction: fraction, kind: .poleContact, normal: Vector3D(0, 0, 1))
    }

    private static func flagHit(from start: Vector3D, delta: Vector3D) -> FlightHit? {
        guard min(start.z, start.z + delta.z) <= 2.27 + ballRadius,
              max(start.z, start.z + delta.z) >= 1.86 - ballRadius else { return nil }
        var first: FlightHit?
        // The asset has eight mesh columns across the shallow cloth curve.
        for column in 0..<7 {
            let a = Double(column) / 7
            let b = Double(column + 1) / 7
            let edge = Vector3D(0.035 * sin(.pi * a), flagWidth * a, 0)
            let next = Vector3D(0.035 * sin(.pi * b), flagWidth * b, 0)
            let tangent = next - edge
            guard let planeNormal = Vector3D(tangent.y, -tangent.x, 0).normalized() else { continue }
            let initialDistance = (start - edge).dot(planeNormal)
            let normal = initialDistance >= 0 ? planeNormal : -planeNormal
            let speed = delta.dot(normal)
            guard speed < -1e-10 else { continue }
            let fraction = max(0, (ballRadius - abs(initialDistance)) / speed)
            guard fraction <= 1, fraction < (first?.fraction ?? .infinity) else { continue }

            let hit = start + delta * fraction
            let along = (hit - edge).dot(tangent) / tangent.dot(tangent)
            let tolerance = ballRadius / tangent.magnitude
            guard along >= -tolerance, along <= 1 + tolerance else { continue }
            let u = a + (b - a) * min(1, max(0, along))
            let sag = 0.03 * sin(.pi * u)
            guard hit.z >= 1.89 - sag - ballRadius,
                  hit.z <= 2.27 - 0.25 * sag + ballRadius else { continue }
            first = FlightHit(fraction: fraction, kind: .clothContact, normal: normal)
        }
        return first
    }

    /// First crossing of a horizontal cylinder. Using the entry instead of
    /// the closest point supplies a well-defined normal on centre-line shots.
    private static func entryFraction(from start: Vector3D, delta: Vector3D,
                                      radius: Double) -> Double? {
        let a = delta.x * delta.x + delta.y * delta.y
        let halfB = start.x * delta.x + start.y * delta.y
        let c = start.x * start.x + start.y * start.y - radius * radius
        guard a > 1e-16, halfB <= 0 else { return nil }
        if c <= 0 { return 0 }
        let discriminant = halfB * halfB - a * c
        guard discriminant >= 0 else { return nil }
        let fraction = (-halfB - discriminant.squareRoot()) / a
        return (0...1).contains(fraction) ? fraction : nil
    }
}

