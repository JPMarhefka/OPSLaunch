// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// The persistent right-hand status slot in the landscape Range header.
/// Search actions are deliberately separate from the left Device destination;
/// this value only describes the visible Range status and intended action.
public enum RangeHeaderStatusAction: Equatable, Sendable {
    case search
    case stopSearch
    case cancelSearch
    case connectingDisabled
    case workflow
}

public struct RangeHeaderStatusPolicy: Equatable, Sendable {
    public let action: RangeHeaderStatusAction

    public init(action: RangeHeaderStatusAction) {
        self.action = action
    }

    public var isPersistent: Bool { true }

    public var isInteractive: Bool {
        switch action {
        case .search, .stopSearch, .cancelSearch:
            return true
        case .connectingDisabled, .workflow:
            return false
        }
    }

    public static func resolve(presentation: RangePresentationState,
                               connected: Bool,
                               mockMode: Bool,
                               scanning: Bool,
                               scanPending: Bool) -> Self {
        guard !mockMode, !connected else { return Self(action: .workflow) }
        if presentation == .connecting { return Self(action: .connectingDisabled) }
        if scanning { return Self(action: .stopSearch) }
        if scanPending { return Self(action: .cancelSearch) }
        return Self(action: .search)
    }
}

/// Width accounting for the four persistent Range header capsules: Device,
/// selected club, Search/workflow, and Replay.
public enum RangeHeaderWidthPolicy {
    public static let capsuleCount = 4

    /// Width shared by the three central Range capsules. Keeping one width
    /// prevents transport, club, and status states from shifting as labels
    /// change between Offline, Search, and workflow states.
    public static func sharedCapsuleWidth(transport: Double,
                                          club: Double,
                                          status: Double) -> Double {
        max(transport, max(club, status))
    }

    /// Width of a Range header row when its central capsules share one width.
    /// Replay is optional, so hidden replay does not consume a phantom gap.
    public static func sharedCapsuleRowWidth(transport: Double,
                                             club: Double,
                                             status: Double,
                                             replay: Double,
                                             rowSpacing: Double,
                                             includeReplay: Bool) -> Double {
        let centralWidth = sharedCapsuleWidth(transport: transport, club: club, status: status)
        let itemCount = includeReplay ? 4 : 3
        let replayWidth = includeReplay ? max(0, replay) : 0
        return centralWidth * 3 + replayWidth + rowSpacing * Double(itemCount - 1)
    }

    public static func requiredWidth(transport: Double,
                                     club: Double,
                                     status: Double,
                                     replay: Double,
                                     rowSpacing: Double) -> Double {
        transport + club + status + replay + rowSpacing * Double(capsuleCount - 1)
    }

    public static func fits(availableWidth: Double,
                            transport: Double,
                            club: Double,
                            status: Double,
                            replay: Double,
                            rowSpacing: Double) -> Bool {
        guard availableWidth.isFinite, availableWidth >= 0 else { return false }
        return requiredWidth(transport: transport, club: club, status: status,
                             replay: replay, rowSpacing: rowSpacing) <= availableWidth
    }
}
