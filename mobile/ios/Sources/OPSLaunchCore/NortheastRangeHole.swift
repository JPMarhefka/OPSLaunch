// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A physical cup in the authored Northeast range.  The centre is the
/// sampled green surface, while the terminal ball pose is lowered by the
/// authored cup depth so a successful shot is visibly received by the cup.
public struct NortheastRangeHole: Codable, Equatable, Sendable {
    public let id: String
    public let targetID: String
    public let centerMeters: Vector3D
    public let radiusMeters: Double
    public let depthMeters: Double

    public init(id: String, targetID: String, centerMeters: Vector3D,
                radiusMeters: Double = 0.054, depthMeters: Double = 0.115) {
        self.id = id
        self.targetID = targetID
        self.centerMeters = centerMeters
        self.radiusMeters = radiusMeters
        self.depthMeters = depthMeters
    }

    public var isValid: Bool {
        !id.isEmpty && !targetID.isEmpty && centerMeters.isFinite &&
            radiusMeters.isFinite && radiusMeters > 0 && radiusMeters < 0.25 &&
            depthMeters.isFinite && depthMeters > 0 && depthMeters < 0.5
    }
}

