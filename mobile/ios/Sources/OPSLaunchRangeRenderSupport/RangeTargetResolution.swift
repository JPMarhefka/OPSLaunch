// SPDX-License-Identifier: AGPL-3.0-or-later

import OPSLaunchCore

public enum RangeTargetResolutionError: Error, Equatable, Sendable {
    case ambiguousID(String)
    case ambiguousSemanticMatch(flagColor: RangeFlagColor, nominalDistanceYards: Int)
}

/// Carries target intent across scene contexts without carrying old geometry
/// or camera bindings. Unknown targets return nil so the caller owns its
/// fallback; ambiguous matches fail rather than choosing an arbitrary target.
public enum RangeTargetResolution {
    public static func resolve(prior: RangeTarget, in destinations: [RangeTarget]) throws -> RangeTarget? {
        let exact = destinations.filter { $0.id == prior.id }
        guard exact.count <= 1 else { throw RangeTargetResolutionError.ambiguousID(prior.id) }
        if let target = exact.first { return target }

        let semantic = destinations.filter {
            $0.flagColor == prior.flagColor && $0.nominalDistanceYards == prior.nominalDistanceYards
        }
        guard semantic.count <= 1 else {
            throw RangeTargetResolutionError.ambiguousSemanticMatch(
                flagColor: prior.flagColor, nominalDistanceYards: prior.nominalDistanceYards)
        }
        return semantic.first
    }
}
