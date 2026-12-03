// SPDX-License-Identifier: AGPL-3.0-or-later

/// Small value state for pausing a captured playback while the controls
/// overlay is visible. It keeps the UI's resume intent separate from the
/// coordinator's shot identity and target alignment state.
public struct RangeOverlayPlaybackState: Equatable, Sendable {
    public private(set) var shouldResume = false

    public init() {}

    public mutating func controlsOpened(isPlaying: Bool) {
        shouldResume = isPlaying
    }

    @discardableResult
    public mutating func controlsClosed(startedQueuedShot: Bool) -> Bool {
        let resume = !startedQueuedShot && shouldResume
        shouldResume = false
        return resume
    }

    public mutating func targetChanged() {
        shouldResume = false
    }
}
