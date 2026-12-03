// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// Coordinates accepted-shot playback independently from the render timer.
/// It stores only the newest queued shot while controls are open and rejects
/// duplicate identities, including repeated delayed-analysis publications.
public struct RangePlaybackCoordinator: Equatable {
    private struct PlaybackKey: Hashable {
        let identity: RangeShotIdentity
        let contextIdentity: String?
        let inputRevision: String?
    }

    public private(set) var latestSnapshot: RangeHUDSnapshot?
    public private(set) var activeSnapshot: RangeHUDSnapshot?
    public private(set) var activePlayback: TrajectoryPlayback?
    public private(set) var activeIdentity: RangeShotIdentity?
    public private(set) var queuedIdentity: RangeShotIdentity?
    public private(set) var controlsPresented = false
    /// Automatic playback is a shot lifecycle decision. It must survive a
    /// target alignment reset so re-publishing the same accepted shot cannot
    /// restart it merely because the visual was rebuilt for another target.
    private var automaticPlaybackKey: PlaybackKey?
    private var activeContextIdentity: String?
    private var queuedContextIdentity: String?
    private var playbackCache: [PlaybackKey: TrajectoryPlayback] = [:]

    public init() {}

    public var latestHasUsableTrajectory: Bool {
        guard let latestSnapshot else { return false }
        return playbackCache[key(for: latestSnapshot)] != nil
    }

    @discardableResult
    public mutating func accept(_ snapshot: RangeHUDSnapshot, autoStart: Bool = true) -> Bool {
        let snapshotKey = key(for: snapshot)
        if (activeIdentity == snapshot.identity && activeContextIdentity == snapshot.contextIdentity && activeSnapshot.map({ key(for: $0) }) == snapshotKey) ||
            (queuedIdentity == snapshot.identity && queuedContextIdentity == snapshot.contextIdentity && latestSnapshot.map({ key(for: $0) }) == snapshotKey) {
            latestSnapshot = snapshot
            return false
        }
        latestSnapshot = snapshot
        if let previous = activeSnapshot,
           previous.identity == snapshot.identity,
           previous.contextIdentity == snapshot.contextIdentity,
           key(for: previous) != snapshotKey {
            // A corrected durable publication has the same transport identity
            // but a different immutable input. Retaining the old cache would
            // make replay display stale evidence after the correction fails.
            playbackCache = playbackCache.filter { key, _ in
                key.identity != snapshot.identity || key.contextIdentity != snapshot.contextIdentity
            }
        }
        if activeIdentity != snapshot.identity || activeContextIdentity != snapshot.contextIdentity || activeSnapshot.map({ key(for: $0) }) != snapshotKey {
            activeSnapshot = nil
            activeIdentity = nil
            activePlayback = nil
            activeContextIdentity = nil
            queuedIdentity = nil
            queuedContextIdentity = nil
        }
        // A target reset clears only visual playback. If this identity has
        // already auto-played, a republished snapshot must not re-enter the
        // controls-open queue and restart it on dismissal. Explicit replay
        // remains available through replayLastShot().
        guard automaticPlaybackKey != snapshotKey else { return false }
        guard preparePlayback(for: snapshot) != nil else {
            queuedIdentity = nil
            queuedContextIdentity = nil
            return false
        }
        guard autoStart else { return false }
        if controlsPresented {
            queuedIdentity = snapshot.identity
            queuedContextIdentity = snapshot.contextIdentity
            return false
        }
        guard activeIdentity != snapshot.identity else { return false }
        activate(snapshot)
        automaticPlaybackKey = snapshotKey
        return true
    }

    /// Returns true when dismissing controls starts the queued latest shot.
    @discardableResult
    public mutating func setControlsPresented(_ presented: Bool) -> Bool {
        controlsPresented = presented
        guard !presented, let queuedIdentity,
              let snapshot = latestSnapshot,
              snapshot.identity == queuedIdentity,
              snapshot.contextIdentity == queuedContextIdentity,
              preparePlayback(for: snapshot) != nil else {
            if !presented { self.queuedIdentity = nil }
            return false
        }
        self.queuedIdentity = nil
        self.queuedContextIdentity = nil
        activate(snapshot)
        automaticPlaybackKey = key(for: snapshot)
        return true
    }

    /// Target changes affect only the visual playback. The latest HUD remains
    /// untouched and can be rebuilt against the new target line by the host.
    public mutating func targetChanged() {
        activeSnapshot = nil
        activeIdentity = nil
        activePlayback = nil
        queuedIdentity = nil
        activeContextIdentity = nil
        queuedContextIdentity = nil
    }

    @discardableResult
    public mutating func replayLastShot() -> Bool {
        guard let snapshot = latestSnapshot, preparePlayback(for: snapshot) != nil else { return false }
        guard !controlsPresented else {
            queuedIdentity = snapshot.identity
            queuedContextIdentity = snapshot.contextIdentity
            return false
        }
        activate(snapshot)
        return true
    }

    private mutating func activate(_ snapshot: RangeHUDSnapshot) {
        activeSnapshot = snapshot
        activePlayback = playbackCache[key(for: snapshot)]
        activeIdentity = snapshot.identity
        activeContextIdentity = snapshot.contextIdentity
    }

    @discardableResult
    private mutating func preparePlayback(for snapshot: RangeHUDSnapshot) -> TrajectoryPlayback? {
        let cacheKey = key(for: snapshot)
        if let cached = playbackCache[cacheKey] { return cached }
        guard let playback = snapshot.validatedPlayback() else { return nil }
        playbackCache[cacheKey] = playback
        return playback
    }

    private func key(for snapshot: RangeHUDSnapshot) -> PlaybackKey {
        PlaybackKey(identity: snapshot.identity,
                    contextIdentity: snapshot.contextIdentity,
                    inputRevision: snapshot.inputRevision)
    }
}
