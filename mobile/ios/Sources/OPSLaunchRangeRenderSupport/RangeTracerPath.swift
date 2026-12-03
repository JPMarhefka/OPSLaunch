// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public struct RangeTracerSegment: Equatable, Sendable {
    public let start: Vector3D
    public let end: Vector3D
    public let normalizedProgress: Double
    public init(start: Vector3D, end: Vector3D, normalizedProgress: Double) {
        self.start = start; self.end = end; self.normalizedProgress = normalizedProgress
    }
}

public enum RangeTracerPathBuilder {
    public static func build(frames: [TrajectoryPlaybackFrame]) -> [RangeTracerSegment] {
        guard frames.count >= 2 else { return [] }
        return zip(frames, frames.dropFirst()).compactMap { lower, upper in
            guard lower.positionMeters != upper.positionMeters else { return nil }
            return RangeTracerSegment(start: lower.positionMeters, end: upper.positionMeters,
                                      normalizedProgress: min(1, max(0, upper.normalizedProgress)))
        }
    }

    /// Caps renderer work on phone while retaining the complete path shape.
    /// Samples authoritative playback points by source order rather than
    /// decimating already-built segments. Phase changes and contact samples
    /// are always retained, so a bounce cannot be smoothed across the turf or
    /// disappear from the reveal path. The resulting segments remain joined,
    /// monotonic, and bounded for the RealityKit renderer.
    public static func build(frames: [TrajectoryPlaybackFrame], maxSegments: Int) -> [RangeTracerSegment] {
        guard frames.count >= 2 else { return [] }
        // Keep the historical <=0 meaning of "uncapped" and avoid adding one
        // to Int.max when a caller uses the largest representable cap.
        guard maxSegments > 0, maxSegments < frames.count - 1 else {
            return build(frames: frames)
        }
        let maximumPoints = maxSegments + 1

        var required = Set<Int>([0, frames.count - 1])
        for index in 1..<frames.count {
            let lower = frames[index - 1]
            let upper = frames[index]
            let phaseChanged = lower.phase != upper.phase || lower.surfaceKind != upper.surfaceKind
            let contact = lower.interaction != nil || upper.interaction != nil
            if phaseChanged || contact {
                required.insert(index - 1)
                required.insert(index)
            }
        }

        // A valid playback normally has far fewer phase/contact boundaries
        // than the cap. In a pathological stream, preserve the earliest and
        // latest boundaries and let the regular sampler fill the remainder.
        let mandatory = required.sorted()
        var selected = Set<Int>()
        if mandatory.count <= maximumPoints {
            selected = Set(mandatory)
        } else {
            // Keep both endpoints even if many contacts exceed the cap. The
            // internal mandatory points are then distributed across the full
            // source range instead of prefix-truncating the final endpoint.
            selected.insert(mandatory[0])
            selected.insert(mandatory[mandatory.count - 1])
            let internalCount = maximumPoints - 2
            if internalCount > 0 {
                for slot in 0..<internalCount {
                    let scale = Double(slot) / Double(max(1, internalCount - 1))
                    let offset = Int((scale * Double(mandatory.count - 3)).rounded()) + 1
                    selected.insert(mandatory[min(mandatory.count - 2, offset)])
                }
            }
        }
        let remaining = maximumPoints - selected.count
        if remaining > 0 {
            let stride = Double(frames.count - 1) / Double(remaining + 1)
            for bucket in 1...remaining {
                selected.insert(min(frames.count - 1,
                                    max(0, Int((Double(bucket) * stride).rounded()))))
            }
        }
        let indices = selected.sorted()
        guard indices.count >= 2 else { return [] }
        return zip(indices, indices.dropFirst()).compactMap { lowerIndex, upperIndex in
            let lower = frames[lowerIndex]
            let upper = frames[upperIndex]
            guard lower.positionMeters != upper.positionMeters else { return nil }
            return RangeTracerSegment(start: lower.positionMeters,
                                      end: upper.positionMeters,
                                      normalizedProgress: min(1, max(0, upper.normalizedProgress)))
        }
    }
}
