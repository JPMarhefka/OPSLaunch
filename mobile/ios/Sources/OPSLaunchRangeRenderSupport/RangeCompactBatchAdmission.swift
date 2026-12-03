// SPDX-License-Identifier: AGPL-3.0-or-later

import simd

/// Admission predicate shared by the compact stream decoder and its UIKit
/// consumer. Compact batches deliberately have no per-point String IDs; their
/// transform vector is the complete instance payload.
public enum RangeCompactBatchAdmission {
    public static func hasRenderableTransforms(_ transforms: [simd_float4x4]) -> Bool {
        guard !transforms.isEmpty else { return false }
        return transforms.allSatisfy { matrix in
            let values = [
                matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z, matrix.columns.0.w,
                matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z, matrix.columns.1.w,
                matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z, matrix.columns.2.w,
                matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z, matrix.columns.3.w
            ]
            return values.allSatisfy(\.isFinite)
        }
    }
}

/// Deterministic, bounded thinning for an authored turf stream.  Blender's
/// Distribute Points on Faces uses a per-triangle random draw, so this helper
/// is deliberately named an approximation and is only valid after the source
/// envelope has been applied.  It keeps the source point identity stable
/// across camera ticks and does not mutate the retained full stream.
public enum RangeTurfDensitySelection {
    public static func envelopeFraction(distance: Double,
                                         envelope: RangeBakedTurfDensityEnvelope) -> Double {
        guard distance.isFinite else { return 0 }
        let first: Double
        if distance <= envelope.nearMeters {
            first = 1
        } else if distance >= envelope.farMeters {
            first = 0.03
        } else {
            let t = (distance - envelope.nearMeters) / (envelope.farMeters - envelope.nearMeters)
            first = 1 + (0.03 - 1) * min(1, max(0, t))
        }
        let second: Double
        if distance <= envelope.farMeters {
            second = 1
        } else if distance >= envelope.outerFarMeters {
            second = 0
        } else {
            let t = (distance - envelope.farMeters) / (envelope.outerFarMeters - envelope.farMeters)
            second = 1 - min(1, max(0, t))
        }
        return min(1, max(0, first * second * envelope.renderDensity))
    }

    public static func stableFraction(sourcePointID: Int64) -> Double {
        var value = UInt64(bitPattern: sourcePointID)
        value &+= 0x9E3779B97F4A7C15
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        value ^= value >> 31
        return Double(value) / Double(UInt64.max)
    }

    public static func keeps(sourcePointID: Int64, distance: Double,
                             envelope: RangeBakedTurfDensityEnvelope) -> Bool {
        let fraction = envelopeFraction(distance: distance, envelope: envelope)
        return fraction >= 1 || stableFraction(sourcePointID: sourcePointID) < fraction
    }
}
