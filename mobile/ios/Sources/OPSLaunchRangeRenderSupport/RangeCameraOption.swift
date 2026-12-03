// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum RangeCameraOption: String, CaseIterable, Equatable, Hashable, Identifiable, Sendable {
    case tee = "camera.tee"
    case follow = "camera.follow"
    case landing = "camera.landing"
    case overhead = "camera.overhead"
    case hole = "camera.hole"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tee: return "TEE"
        case .follow: return "FOLLOW"
        case .landing: return "LANDING"
        case .overhead: return "OVERHEAD"
        case .hole: return "HOLE"
        }
    }

    public var accessibilityTitle: String { title.capitalized }

    public init?(id: String) { self.init(rawValue: id) }
}
