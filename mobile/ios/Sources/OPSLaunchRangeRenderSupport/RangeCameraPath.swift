// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// Runtime camera modes. `green` is retained as a wire-compatible alias for
/// manifests emitted before the selected-green Hole mode was named explicitly.
public enum RangeSimulationCamera: String, Codable, Equatable, Sendable {
    case tee
    case hole
    case overhead
    case followBall
    case landing
    case green
}

/// Pure, authored camera viewpoint choices. The elevated option is a
/// diagnostic-only request layered on the sealed Tee preset; all other
/// camera families intentionally ignore it.
public enum RangeTeeViewpoint: String, Equatable, Sendable {
    case authored
    case elevatedBehindBall
}

/// Commands crossing the Range host/native seam. Native playback owns its
/// logical clock; the parent supplies lifecycle intent rather than a sampled
/// elapsed value on every display tick.
public enum Native29PlaybackCommand: Equatable, Sendable {
    case start
    case resume
    case pause
    case replay
    case reset
    case clear
}

/// A serialised host intent. Repeating the same command (especially Replay)
/// must cross the SwiftUI bridge even when the playback token is unchanged.
public struct Native29PlaybackIntent: Equatable, Sendable {
    public let command: Native29PlaybackCommand
    public let serial: UInt64

    public init(command: Native29PlaybackCommand, serial: UInt64) {
        self.command = command
        self.serial = serial
    }
}

/// Result of reconciling a host playback transition with the static Native29
/// scene. A clear emitted while no world playback is active is an idempotent
/// presentation notification; it must not invalidate an unrelated static
/// residency request. A real playback-to-nil transition retires the old path
/// exactly once and asks the owner for one replacement static request.
public enum Native29PlaybackClearAction: Equatable, Sendable {
    case none
    /// A changed, non-nil world path replaces the trajectory but keeps
    /// external playback active. The owner must invalidate its old lease and
    /// request the new path exactly once.
    case replaceExternalPlayback
    case replaceStaticResidency
}

/// Shared lifecycle authority for the Range host/model bridge. RangeView may
/// publish the same nil-shot status more than once (including its raw-only
/// diagnostic branch), and the model may receive the callbacks in either
/// order. Keeping this state in the production support target makes the
/// idempotence rule testable without copying the model algorithm into tests.
public struct Native29PlaybackClearAuthority: Equatable, Sendable {
    public private(set) var hasActiveExternalPlayback = false

    public init() {}

    @discardableResult
    public mutating func updateExternalPlayback(isActive: Bool,
                                                changed: Bool) -> Native29PlaybackClearAction {
        let hadActiveExternalPlayback = hasActiveExternalPlayback
        hasActiveExternalPlayback = isActive
        guard changed else { return .none }
        if isActive {
            return .replaceExternalPlayback
        }
        return hadActiveExternalPlayback ? .replaceStaticResidency : .none
    }

    @discardableResult
    public mutating func clearCommand() -> Native29PlaybackClearAction {
        let hadActiveExternalPlayback = hasActiveExternalPlayback
        hasActiveExternalPlayback = false
        return hadActiveExternalPlayback ? .replaceStaticResidency : .none
    }
}

public struct RangeViewport: Equatable, Sendable {
    public let widthPoints: Double
    public let heightPoints: Double
    public let scale: Double
    public var aspect: Double { widthPoints / heightPoints }
    public var widthPixels: Double { widthPoints * scale }
    public var heightPixels: Double { heightPoints * scale }

    public init(widthPoints: Double, heightPoints: Double, scale: Double = 1) throws {
        guard widthPoints.isFinite && heightPoints.isFinite && scale.isFinite && widthPoints > 0 && heightPoints > 0 && scale > 0 else { throw RangeCameraPathError.invalidViewport }
        self.widthPoints = widthPoints; self.heightPoints = heightPoints; self.scale = scale
    }
}

/// Provenance carried by a camera sample.  Pose equality alone is not enough
/// for receiver-group admission: Landing can intentionally hold the exact Tee
/// pose before playback exists, but that sample is still a Landing sample.
/// Unknown/legacy samples remain conservative and cannot activate a static
/// Tee-only receiver override.
public enum RangeCameraContextAuthority: String, Codable, Equatable, Sendable {
    case staticTee
    case hole
    case overhead
    case follow
    case landing
    case unknown
}

public struct RangeCameraSample: Equatable, Sendable {
    public let timeSeconds: Double
    public let positionRealityKit: Vector3D
    public let lookAtRealityKit: Vector3D
    public let upRealityKit: Vector3D
    public let verticalFOVDegrees: Double
    public let aspect: Double
    public let nearMeters: Double
    public let farMeters: Double
    public let viewportHeightPixels: Double
    public let cellIDs: [String]
    /// Fixed-fan captures are prelit against an explicit world-light bucket.
    /// Keep the mapping on the composed camera sample so a multi-bucket fan
    /// cannot silently pair a camera angle with the wrong lighting capture.
    public let lightBucketID: String?
    public let contextAuthority: RangeCameraContextAuthority?

    public init(timeSeconds: Double, positionRealityKit: Vector3D, lookAtRealityKit: Vector3D, upRealityKit: Vector3D, verticalFOVDegrees: Double, aspect: Double, nearMeters: Double, farMeters: Double, viewportHeightPixels: Double = 1, cellIDs: [String], lightBucketID: String? = nil, contextAuthority: RangeCameraContextAuthority? = nil) {
        self.timeSeconds=timeSeconds; self.positionRealityKit=positionRealityKit; self.lookAtRealityKit=lookAtRealityKit; self.upRealityKit=upRealityKit; self.verticalFOVDegrees=verticalFOVDegrees; self.aspect=aspect; self.nearMeters=nearMeters; self.farMeters=farMeters; self.viewportHeightPixels=max(1, viewportHeightPixels); self.cellIDs=cellIDs; self.lightBucketID=lightBucketID; self.contextAuthority=contextAuthority
    }

    /// Interpolate every authored frustum field together with the camera pose.
    public static func interpolated(_ lower: Self, _ upper: Self, timeSeconds: Double) -> Self {
        let span = max(1e-9, upper.timeSeconds - lower.timeSeconds)
        let t = min(1, max(0, (timeSeconds - lower.timeSeconds) / span))
        func mix(_ a: Vector3D, _ b: Vector3D) -> Vector3D { a * (1 - t) + b * t }
        return Self(timeSeconds: timeSeconds,
                    positionRealityKit: mix(lower.positionRealityKit, upper.positionRealityKit),
                    lookAtRealityKit: mix(lower.lookAtRealityKit, upper.lookAtRealityKit),
                    upRealityKit: mix(lower.upRealityKit, upper.upRealityKit),
                    verticalFOVDegrees: lower.verticalFOVDegrees * (1 - t) + upper.verticalFOVDegrees * t,
                    aspect: lower.aspect * (1 - t) + upper.aspect * t,
                    nearMeters: lower.nearMeters * (1 - t) + upper.nearMeters * t,
                    farMeters: lower.farMeters * (1 - t) + upper.farMeters * t,
                    viewportHeightPixels: lower.viewportHeightPixels * (1 - t) + upper.viewportHeightPixels * t,
                    cellIDs: t < 0.5 ? lower.cellIDs : upper.cellIDs,
                    lightBucketID: t < 0.5 ? lower.lightBucketID : upper.lightBucketID,
                    contextAuthority: lower.contextAuthority == upper.contextAuthority ? lower.contextAuthority : nil)
    }
}

public enum RangeCameraPathError: Error, Equatable, Sendable { case invalidViewport, missingPreset(String), missingPlayback, invalidSample }

/// Monotonic replay time for camera playback. Wall time continues to advance
/// while Landing waits for a slow residency transaction, but logical replay
/// time can be paused at the safe Tee sample and resumed without catching up
/// through the entire I/O wait. Request cadence is tracked on the same wall
/// clock independently of logical time.
public struct RangeReplayClock: Equatable, Sendable {
    public private(set) var logicalSeconds: Double = 0
    public private(set) var isRunning = false
    public private(set) var isPaused = false
    private var lastWallSeconds: Double?
    private var lastRequestWallSeconds: Double?

    public init() {}

    public mutating func reset() {
        logicalSeconds = 0
        isRunning = false
        isPaused = false
        lastWallSeconds = nil
        lastRequestWallSeconds = nil
    }

    public mutating func start(at wallSeconds: Double) {
        reset()
        guard wallSeconds.isFinite else { return }
        isRunning = true
        lastWallSeconds = wallSeconds
    }

    /// Resume a held clock without catching up over the wall-time interval
    /// spent behind controls or residency I/O.
    public mutating func resume(at wallSeconds: Double) {
        guard wallSeconds.isFinite else { return }
        isRunning = true
        isPaused = false
        lastWallSeconds = wallSeconds
    }

    @discardableResult
    public mutating func advance(to wallSeconds: Double) -> Double {
        guard isRunning, wallSeconds.isFinite else { return logicalSeconds }
        if let lastWallSeconds {
            let delta = max(0, wallSeconds - lastWallSeconds)
            if !isPaused { logicalSeconds += delta }
        }
        lastWallSeconds = wallSeconds
        return logicalSeconds
    }

    public mutating func pause(at logicalSeconds: Double) {
        guard logicalSeconds.isFinite else { return }
        self.logicalSeconds = max(0, logicalSeconds)
        isPaused = true
    }

    public mutating func resume() {
        isPaused = false
    }

    public func shouldRequest(at wallSeconds: Double, minimumInterval: Double) -> Bool {
        guard wallSeconds.isFinite, minimumInterval.isFinite, minimumInterval >= 0 else { return false }
        guard let lastRequestWallSeconds else { return true }
        return wallSeconds - lastRequestWallSeconds >= minimumInterval
    }

    public mutating func markRequest(at wallSeconds: Double) {
        guard wallSeconds.isFinite else { return }
        lastRequestWallSeconds = wallSeconds
    }
}

/// Landing playback may begin at the Tee while its destination cells are
/// still loading.  Keep the predicate pure so the residency transaction can
/// use it without coupling camera construction to the coordinator's actor
/// state, and so a slow-loader test can prove the handoff cannot advance into
/// an unready Hole/miss view.
public enum RangeLandingResidencyGate {
    /// Select the timestamp that may be staged when a Landing transaction is
    /// not ready. The first wait is held at the authored Tee boundary; once
    /// movement has started, retain the last admitted timestamp instead of
    /// rewinding the visible camera to Tee.
    public static func admittedTime(currentTime: Double,
                                    transitionStart: Double,
                                    lastAdmittedTime: Double?,
                                    admittedThroughTime: Double = .infinity,
                                    movementLeaseReady: Bool = true) -> Double {
        guard currentTime.isFinite, transitionStart.isFinite else { return 0 }
        let start = max(0, transitionStart)
        let leaseCapped = movementLeaseReady && admittedThroughTime.isFinite
            ? min(currentTime, admittedThroughTime)
            : currentTime
        guard leaseCapped > start + 1e-9 else { return max(0, leaseCapped) }
        if movementLeaseReady { return max(start, leaseCapped) }
        guard let lastAdmittedTime, lastAdmittedTime.isFinite else { return start }
        return min(leaseCapped, max(start, lastAdmittedTime))
    }

    public static func allowsAdvance(cameraID: String,
                                     elapsedSeconds: Double,
                                     teeHoldUntilSeconds: Double,
                                     requiredResourceIDs: Set<String>,
                                     preloadResourceIDs: Set<String>,
                                     residentResourceIDs: Set<String>,
                                     admissionResourceIDs: Set<String> = []) -> Bool {
        guard cameraID == "camera.landing" else { return true }
        guard elapsedSeconds.isFinite, teeHoldUntilSeconds.isFinite else { return false }
        if elapsedSeconds <= teeHoldUntilSeconds + 1e-9 { return true }
        // Preload IDs are an opportunistic warm cache and may be evicted when
        // their aggregate decoded size exceeds the profile budget. Only the
        // current visible lease plus the planner's next bounded movement
        // footprint may release the camera transition.
        return requiredResourceIDs.union(admissionResourceIDs).isSubset(of: residentResourceIDs)
    }
}

/// Follow has no Tee-to-Hole destination cut, but its committed sample path
/// can still move into a future trajectory cell while a slow loader is
/// completing.  Keep this predicate alongside Landing so the app can pause
/// logical replay at the last admitted timestamp while wall-time request
/// cadence and the coordinator continue making progress.
public enum RangeFollowResidencyGate {
    /// Clamp Follow to the last committed movement lease. A ready bounded
    /// lease may advance only through the planner's admitted timestamp;
    /// preload-only resources never extend this value.
    public static func admittedTime(currentTime: Double,
                                    admittedThroughTime: Double,
                                    movementLeaseReady: Bool,
                                    lastAdmittedTime: Double?) -> Double {
        guard currentTime.isFinite, admittedThroughTime.isFinite else {
            return lastAdmittedTime ?? 0
        }
        guard movementLeaseReady else {
            return lastAdmittedTime ?? 0
        }
        let candidate = min(currentTime, admittedThroughTime)
        return max(lastAdmittedTime ?? 0, candidate)
    }

    public static func allowsAdvance(cameraID: String,
                                     requiredResourceIDs: Set<String>,
                                     preloadResourceIDs: Set<String>,
                                     residentResourceIDs: Set<String>,
                                     admissionResourceIDs: Set<String> = []) -> Bool {
        guard cameraID == "camera.follow" else { return true }
        // The two-second prefetch is deliberately excluded from admission;
        // only the planner's bounded next-step lease is required.
        return requiredResourceIDs.union(admissionResourceIDs).isSubset(of: residentResourceIDs)
    }
}

/// Chooses the effective renderer posture for the selected Follow camera.
///
/// The trajectory frame is intentionally still sampled at the physics
/// terminal time; only the unbounded render clock decides how long the camera
/// may continue to look at the resting ball.  A missing clock means this is a
/// static/legacy presentation, which returns to the authored Tee immediately.
public enum RangeFollowPresentationPolicy {
    public static let postStopHoldSeconds = 1.0

    public static func effectiveCameraID(selectedCameraID: String,
                                          frame: TrajectoryPlaybackFrame?,
                                          renderElapsed: Double?) -> String {
        guard selectedCameraID == "camera.follow" else { return selectedCameraID }
        guard let frame else { return "camera.tee" }
        guard frame.phase == .stopped else { return "camera.follow" }
        guard let renderElapsed,
              renderElapsed.isFinite,
              frame.timeSeconds.isFinite else { return "camera.tee" }
        return renderElapsed < frame.timeSeconds + postStopHoldSeconds
            ? "camera.follow"
            : "camera.tee"
    }
}

/// Small pure clock rule shared by camera mode/viewport transitions. A new
/// camera request inherits the visible logical sample; only an explicit shot
/// rebuild is allowed to reset that clock to zero.
public enum RangeCameraAdmissionClock {
    public static func preserveVisibleTime(currentTime: Double,
                                           previousAdmittedTime: Double?) -> Double {
        guard currentTime.isFinite else { return previousAdmittedTime ?? 0 }
        guard let previousAdmittedTime, previousAdmittedTime.isFinite else {
            return max(0, currentTime)
        }
        return max(0, max(currentTime, previousAdmittedTime))
    }
}

/// Camera-space proof used by Follow to keep the actual ball inside the
/// frustum on narrow phone viewports.  This works in RealityKit coordinates
/// and includes the source ball radius so the test is about visible geometry,
/// rather than only the center point.
public enum RangeFollowFrustum {
    public static func sphereVisible(center: Vector3D,
                                    radius: Double,
                                    cameraPosition: Vector3D,
                                    lookAt: Vector3D,
                                    up: Vector3D,
                                    verticalFOVDegrees: Double,
                                    aspect: Double,
                                    nearMeters: Double,
                                    farMeters: Double) -> Bool {
        guard center.isFinite, radius.isFinite, radius > 0,
              cameraPosition.isFinite, lookAt.isFinite, up.isFinite,
              verticalFOVDegrees.isFinite, verticalFOVDegrees > 0,
              aspect.isFinite, aspect > 0,
              nearMeters.isFinite, farMeters.isFinite, nearMeters > 0, farMeters > nearMeters,
              let forward = (lookAt - cameraPosition).normalized(),
              let normalizedUp = up.normalized(),
              let right = forward.cross(normalizedUp).normalized(),
              let correctedUp = right.cross(forward).normalized() else { return false }
        let offset = center - cameraPosition
        let depth = offset.dot(forward)
        // Containment is stricter than intersection: the complete ball must
        // remain between the near/far planes.  This matters on portrait
        // phones where a center-only check can leave the visible sphere
        // clipped even though its center is in frame.
        guard depth - radius >= nearMeters, depth + radius <= farMeters else { return false }
        let verticalTan = tan(verticalFOVDegrees * .pi / 360)
        let horizontalTan = verticalTan * aspect
        let verticalMargin = radius * (1 + verticalTan * verticalTan).squareRoot()
        let horizontalMargin = radius * (1 + horizontalTan * horizontalTan).squareRoot()
        return abs(offset.dot(correctedUp)) + verticalMargin <= depth * verticalTan &&
            abs(offset.dot(right)) + horizontalMargin <= depth * horizontalTan
    }

    /// Clamp a proposed lead to the largest value that still keeps the ball
    /// visible.  The decrement search is deliberate: turning shots can make
    /// visibility non-monotonic for a few samples while the filtered chase
    /// offset catches up, so a one-shot binary search is not a safe proof.
    public static func boundedLookahead(center: Vector3D,
                                        heading: Vector3D,
                                        maximum: Double,
                                        radius: Double,
                                        cameraPosition: Vector3D,
                                        up: Vector3D,
                                        verticalFOVDegrees: Double,
                                        aspect: Double,
                                        nearMeters: Double,
                                        farMeters: Double) -> Double {
        guard maximum.isFinite, maximum > 0 else { return 0 }
        let candidateHeading = heading.normalized() ?? .zero
        guard candidateHeading.magnitude > 0 else { return 0 }
        var lead = maximum
        let step = 0.85
        for _ in 0..<48 {
            let lookAt = center + candidateHeading * lead
            if sphereVisible(center: center,
                             radius: radius,
                             cameraPosition: cameraPosition,
                             lookAt: lookAt,
                             up: up,
                             verticalFOVDegrees: verticalFOVDegrees,
                             aspect: aspect,
                             nearMeters: nearMeters,
                             farMeters: farMeters) {
                return lead
            }
            lead *= step
            if lead <= 1e-6 { break }
        }
        return sphereVisible(center: center,
                             radius: radius,
                             cameraPosition: cameraPosition,
                             lookAt: center,
                             up: up,
                             verticalFOVDegrees: verticalFOVDegrees,
                             aspect: aspect,
                             nearMeters: nearMeters,
                             farMeters: farMeters) ? 0 : -1
    }
}

public enum RangeCameraPathBuilder {
    // Internal seam shared by camera construction and deterministic light tests.
    // The caller supplies the unique authored bucket IDs; one bucket preserves
    // the legacy unambiguous behavior even without a lighting contract.
    static func composedFixedFanLightBucket(lightBucketIDs: [String], lightBucketModes: Set<String>, sunDirection: Vector3D?) -> String? {
        guard !lightBucketIDs.isEmpty else { return nil }
        if lightBucketIDs.count == 1 { return lightBucketIDs.first }
        // A relative authored-Sun fan is resolved per instance from its
        // model yaw in the residency planner. A camera-wide bucket here
        // cannot identify differently rotated owners, so returning one
        // would bind the wrong prelit tile. Only an explicitly proven
        // absolute-instance-yaw capture can use a camera-wide hint.
        guard lightBucketModes.count == 1,
              lightBucketModes.first == "absolute-instance-yaw" else { return nil }
        guard let direction = sunDirection?.normalized(),
              hypot(direction.x, direction.z) > 1.0e-8 else { return nil }
        let yaw = atan2(direction.x, -direction.z) * 180 / .pi
        func bucketYaw(_ id: String) -> Double? {
            guard id.lowercased().hasPrefix("sun"),
                  let degrees = Double(String(id.dropFirst(3))), degrees.isFinite else { return nil }
            let remainder = degrees.truncatingRemainder(dividingBy: 360)
            return remainder < 0 ? remainder + 360 : remainder
        }
        // The angular index below requires numeric circular order, never Set
        // iteration or lexical ID order. Aliases of one direction are ambiguous.
        let candidates = lightBucketIDs.compactMap { id -> (String, Double)? in bucketYaw(id).map { (id, $0) } }
            .sorted { $0.1 < $1.1 }
        guard candidates.count == lightBucketIDs.count, !candidates.isEmpty,
              Set(candidates.map { $0.1 }).count == candidates.count else { return nil }
        func circularDistance(_ lhs: Double, _ rhs: Double) -> Double {
            let delta = (lhs - rhs).truncatingRemainder(dividingBy: 360)
            return abs(delta > 180 ? delta - 360 : (delta < -180 ? delta + 360 : delta))
        }
        let spacing = 360.0 / Double(candidates.count)
        let normalized = yaw.truncatingRemainder(dividingBy: 360) < 0
            ? yaw.truncatingRemainder(dividingBy: 360) + 360
            : yaw.truncatingRemainder(dividingBy: 360)
        let index = Int(floor(normalized / spacing + 0.5)) % candidates.count
        let selected = candidates[index]
        guard circularDistance(yaw, selected.1) <= max(1.0, spacing * 0.5) + 1.0e-9 else { return nil }
        return selected.0
    }

    public static func samples(playback: TrajectoryPlayback?, target: RangeTarget, scene: RangeSceneManifest, assets: RangeBakedAssetManifest, camera: RangeSimulationCamera, viewport: RangeViewport, teeViewpoint: RangeTeeViewpoint = .authored, cancellationCheck: @escaping @Sendable () throws -> Void = {}) throws -> [RangeCameraSample] {
        try cancellationCheck()
        guard scene.targets.contains(where: { $0.id == target.id }) else { throw RangeCameraPathError.missingPreset(target.id) }
        // Resolve the prelit fan's absolute RK light bucket from the authored
        // lighting direction.  Pairing a camera angle with an arbitrary
        // bucket silently changes the fixed-world radiance, so an ambiguous
        // or more-than-half-step direction remains nil and forces the source
        // hero.  A single bucket is always unambiguous.
        let fixedFanLightBuckets = Set(assets.prototypes.flatMap { prototype in
            prototype.fixedFan?.views.map(\.lightBucketID) ?? []
        })
        let fixedFanLightModes = Set(assets.prototypes.compactMap { prototype -> String? in
            guard let fixedFan = prototype.fixedFan else { return nil }
            return fixedFan.lightBucketMode ?? "relative-authored-sun"
        })
        let composedLightBucketID = composedFixedFanLightBucket(
            lightBucketIDs: Array(fixedFanLightBuckets), lightBucketModes: fixedFanLightModes,
            sunDirection: assets.lighting?.sunDirectionRealityKit)
        try cancellationCheck()

        func sample(time: Double, position: Vector3D, lookAt: Vector3D, preset: RangeBakedCameraPreset, cells: Set<String>, up: Vector3D? = nil) throws -> RangeCameraSample {
            try cancellationCheck()
            let authority: RangeCameraContextAuthority
            switch preset.family {
            case "tee": authority = .staticTee
            case "hole", "green", "greenLanding": authority = .hole
            case "overhead": authority = .overhead
            case "followBall", "follow": authority = .follow
            case "landing": authority = .landing
            default: authority = .unknown
            }
            let value = RangeCameraSample(timeSeconds: time, positionRealityKit: position, lookAtRealityKit: lookAt, upRealityKit: up ?? preset.upRealityKit, verticalFOVDegrees: preset.verticalFOVDegrees, aspect: viewport.aspect, nearMeters: preset.nearMeters, farMeters: preset.farMeters, viewportHeightPixels: viewport.heightPixels, cellIDs: Array(cells).sorted(), lightBucketID: composedLightBucketID, contextAuthority: authority)
            guard value.timeSeconds.isFinite, value.positionRealityKit.isFinite, value.lookAtRealityKit.isFinite, value.upRealityKit.isFinite, value.aspect.isFinite, value.upRealityKit.magnitude > 1e-9 else { throw RangeCameraPathError.invalidSample }
            let forward = value.lookAtRealityKit - value.positionRealityKit
            guard forward.magnitude > 1e-9, abs((forward.normalized()?.dot(value.upRealityKit.normalized() ?? .zero)) ?? 1) < 0.999 else { throw RangeCameraPathError.invalidSample }
            return value
        }

        switch camera {
        case .tee:
            try cancellationCheck()
            let preset = try findPreset(camera: .tee, target: target, assets: assets)
            let viewpointPreset = elevatedTeePresetIfValid(preset: preset,
                                                           scene: scene,
                                                           viewpoint: teeViewpoint)
            return [try sample(time: 0, position: viewpointPreset.positionRealityKit, lookAt: viewpointPreset.lookAtRealityKit, preset: viewpointPreset, cells: Set(viewpointPreset.cellIDs + assets.globalCellIDs))]
        case .hole, .green:
            try cancellationCheck()
            let preset = try findPreset(camera: .hole, target: target, assets: assets)
            return [try sample(time: 0, position: preset.positionRealityKit, lookAt: preset.lookAtRealityKit, preset: preset, cells: Set(preset.cellIDs + assets.globalCellIDs))]
        case .overhead:
            try cancellationCheck()
            let preset = try findPreset(camera: .overhead, target: target, assets: assets)
            return [try overheadSample(preset: preset, scene: scene, assets: assets, viewport: viewport, sample: sample, cancellationCheck: cancellationCheck)]
        case .followBall:
            try cancellationCheck()
            let preset = try findPreset(camera: .followBall, target: target, assets: assets)
            let baseCells = Set(preset.cellIDs + assets.globalCellIDs)
            // The historical follow preset was authored as a world overview
            // and is tens of metres from the launch. Active Follow uses the
            // bounded chase rig below; idle Follow intentionally resolves to
            // authored Tee until a trajectory frame is available. OPS +X
            // (downrange) maps to RK -Z for the no-velocity chase fallback.
            let defaultHeading = Vector3D(0, 0, -1)
            let followDistance = 6.0
            let followHeight = 2.0
            guard let playback, !playback.frames.isEmpty else {
                // Follow can be selected before a shot exists. Keep the
                // authored tee composition exactly, so selecting Follow does
                // not jump to a synthetic chase pose before the next replay
                // becomes available. The trajectory path takes over once a
                // frame is present.
                let tee = try findPreset(camera: .tee, target: target, assets: assets)
                return [try sample(time: 0,
                                   position: tee.positionRealityKit,
                                   lookAt: tee.lookAtRealityKit,
                                   preset: tee,
                                   cells: Set(tee.cellIDs + assets.globalCellIDs))]
            }
            return try followSamples(
                playback: playback,
                preset: preset,
                scene: scene,
                assets: assets,
                viewport: viewport,
                baseCells: baseCells,
                defaultHeading: defaultHeading,
                followDistance: followDistance,
                followHeight: followHeight,
                sample: sample,
                cancellationCheck: cancellationCheck)
        case .landing:
            return try landingSamples(playback: playback, target: target, scene: scene, assets: assets, sample: sample, cancellationCheck: cancellationCheck)
        }
    }

    private static func elevatedTeePresetIfValid(preset: RangeBakedCameraPreset,
                                                  scene: RangeSceneManifest,
                                                  viewpoint: RangeTeeViewpoint) -> RangeBakedCameraPreset {
        guard viewpoint == .elevatedBehindBall else { return preset }

        let authoredForward = preset.lookAtRealityKit - preset.positionRealityKit
        let horizontalForward = Vector3D(authoredForward.x, 0, authoredForward.z).normalized()
        guard let horizontalForward else { return preset }

        let launchGround = RangeRealityCoordinateAdapter.realityKitPosition(
            from: scene.launchAnchor.groundPositionMeters)
        let launchBall = RangeRealityCoordinateAdapter.realityKitBallCenter(
            from: scene.launchAnchor.groundPositionMeters,
            radiusMeters: scene.launchAnchor.ballRadiusMeters)
        let position = Vector3D(
            launchBall.x - horizontalForward.x * 20,
            launchGround.y + 4,
            launchBall.z - horizontalForward.z * 20)
        guard position.isFinite else { return preset }

        return RangeBakedCameraPreset(
            id: preset.id,
            family: preset.family,
            targetID: preset.targetID,
            positionRealityKit: position,
            lookAtRealityKit: preset.lookAtRealityKit,
            upRealityKit: preset.upRealityKit,
            verticalFOVDegrees: preset.verticalFOVDegrees,
            nearMeters: preset.nearMeters,
            farMeters: preset.farMeters,
            cellIDs: preset.cellIDs,
            lightingDependencies: preset.lightingDependencies)
    }

    private static func landingSamples(playback: TrajectoryPlayback?, target: RangeTarget, scene: RangeSceneManifest, assets: RangeBakedAssetManifest, sample: (Double, Vector3D, Vector3D, RangeBakedCameraPreset, Set<String>, Vector3D?) throws -> RangeCameraSample, cancellationCheck: @escaping @Sendable () throws -> Void) throws -> [RangeCameraSample] {
        try cancellationCheck()
        let tee = try findPreset(camera: .tee, target: target, assets: assets)
        guard let playback, !playback.frames.isEmpty else {
            let landingTee = RangeBakedCameraPreset(
                id: "camera.landing.tee-hold",
                family: "landing",
                targetID: target.id,
                positionRealityKit: tee.positionRealityKit,
                lookAtRealityKit: tee.lookAtRealityKit,
                upRealityKit: tee.upRealityKit,
                verticalFOVDegrees: tee.verticalFOVDegrees,
                nearMeters: tee.nearMeters,
                farMeters: tee.farMeters,
                cellIDs: Array(Set(tee.cellIDs + assets.globalCellIDs)).sorted())
            return [try sample(0, landingTee.positionRealityKit, landingTee.lookAtRealityKit, landingTee, Set(tee.cellIDs + assets.globalCellIDs), nil)]
        }
        let hole = try findPreset(camera: .hole, target: target, assets: assets)
        let duration = max(playback.durationSeconds, playback.frames.last?.timeSeconds ?? 0)
        let contact = playback.events.first(where: { $0.kind == .landing })?.timeSeconds ?? duration
        var transitionEnd = min(duration, max(0, contact - 0.08))
        var transitionStart = max(0, transitionEnd - min(1.1, max(0.25, contact * 0.45)))
        if transitionEnd <= transitionStart {
            transitionStart = 0
            transitionEnd = min(duration, max(0.01, contact))
        }

        // The destination is classified from first contact, not the final
        // stopped frame.  Bounce/roll can carry the ball onto or away from
        // the selected green after the landing event; using the final frame
        // would silently turn a wide miss into a selected-green Hole pose.
        let landingEvent = playback.events.first(where: { $0.kind == .landing })
        let contactFrame = landingEvent.flatMap { event in
            playback.frames.min { abs($0.timeSeconds - event.timeSeconds) < abs($1.timeSeconds - event.timeSeconds) }
        } ?? playback.frames.last!
        let contactPositionOPS = landingEvent?.positionMeters ?? contactFrame.positionMeters
        let contactBall = RangeRealityCoordinateAdapter.realityKitBallCenter(from: contactPositionOPS)
        let contactSurface = landingEvent?.terrainRegionID
            ?? contactFrame.terrainRegionID
            ?? scene.terrainMap.sample(at: TerrainPoint2D(contactPositionOPS.x, contactPositionOPS.y)).regionID
        let flag = target.flagPositionMeters
        let contactDistanceToFlag = hypot(contactPositionOPS.x - flag.x, contactPositionOPS.y - flag.y)
        // A fringe contact close to the selected green still fits the
        // authored Hole framing.  A contact outside that conservative margin
        // finishes at the actual contact spot with the same camera offset.
        let ordinaryLanding = contactSurface == target.greenRegionID
            || (contactSurface == target.fringeRegionID && contactDistanceToFlag <= 18)
        let destinationLook = ordinaryLanding ? hole.lookAtRealityKit : contactBall
        let destinationPosition = ordinaryLanding ? hole.positionRealityKit : destinationLook + (hole.positionRealityKit - hole.lookAtRealityKit)
        let postContactOffset = destinationPosition - destinationLook
        let postContactFollowDuration = min(0.18, max(0.05, duration - contact))
        let orderedFrames = playback.frames.sorted { $0.timeSeconds < $1.timeSeconds }
        var frameIndex = 0
        func ball(at time: Double) -> Vector3D {
            while frameIndex + 1 < orderedFrames.count,
                  orderedFrames[frameIndex + 1].timeSeconds <= time {
                frameIndex += 1
            }
            let frame = orderedFrames.isEmpty ? contactFrame : orderedFrames[frameIndex]
            return RangeRealityCoordinateAdapter.realityKitBallCenter(from: frame.positionMeters)
        }
        // Keep the actual contact and stopped positions in the landing lease
        // from the first frame.  A wide miss can be outside the selected Hole
        // cell, and waiting until amount == 1 would let the camera arrive
        // before that cell has been admitted by the planner.
        let contactCells = cells(containing: contactBall, assets: assets, seed: [])
        let finalBall = RangeRealityCoordinateAdapter.realityKitBallCenter(from: playback.frames.last!.positionMeters)
        let postContactCells = cells(containing: finalBall, assets: assets, seed: [])
        let sharedCells = Set(tee.cellIDs + hole.cellIDs + assets.globalCellIDs)
            .union(contactCells)
            .union(postContactCells)
        var times = Set(playback.frames.map { $0.timeSeconds })
        times.insert(0); times.insert(duration); times.insert(transitionStart); times.insert(transitionEnd)
        var results: [RangeCameraSample] = []
        results.reserveCapacity(times.count)
        for time in times.sorted() {
            try cancellationCheck()
            let amount: Double
            if time <= transitionStart { amount = 0 }
            else if time >= transitionEnd { amount = 1 }
            else {
                let u = (time - transitionStart) / max(1e-9, transitionEnd - transitionStart)
                amount = u * u * (3 - 2 * u)
            }
            let staticPosition = terrainSafeCameraPosition(
                tee.positionRealityKit * (1 - amount) + destinationPosition * amount,
                scene: scene)
            let staticLookAt = tee.lookAtRealityKit * (1 - amount) + destinationLook * amount
            // Hold the tee-to-contact approach through first contact. Once
            // the ball is on the ground, hand the camera to a short, smooth
            // local chase around the actual ball rather than leaving it aimed
            // at a stale contact/final-hole point. This is important for
            // bounce and roll, including misses that remain in rough.
            let trackingAmount: Double
            if time <= contact {
                trackingAmount = 0
            } else {
                let u = min(1, max(0, (time - contact) / postContactFollowDuration))
                trackingAmount = u * u * (3 - 2 * u)
            }
            let trackedBall = ball(at: time)
            let trackedPosition = terrainSafeCameraPosition(
                safeEye(trackedBall + postContactOffset, lookAt: trackedBall),
                scene: scene)
            let position = staticPosition * (1 - trackingAmount) + trackedPosition * trackingAmount
            let lookAt = staticLookAt * (1 - trackingAmount) + trackedBall * trackingAmount
            let transitionPreset = RangeBakedCameraPreset(
                id: "camera.landing.dynamic",
                family: "landing",
                targetID: target.id,
                positionRealityKit: position,
                lookAtRealityKit: lookAt,
                upRealityKit: tee.upRealityKit * (1 - amount) + hole.upRealityKit * amount,
                verticalFOVDegrees: tee.verticalFOVDegrees * (1 - amount) + hole.verticalFOVDegrees * amount,
                nearMeters: tee.nearMeters * (1 - amount) + hole.nearMeters * amount,
                farMeters: tee.farMeters * (1 - amount) + hole.farMeters * amount,
                cellIDs: Array(sharedCells).sorted())
            var pointCells = cells(containing: trackingAmount > 0 ? trackedBall : (amount < 1 ? nil : contactBall), assets: assets, seed: sharedCells)
            pointCells = cells(containing: position, assets: assets, seed: pointCells)
            pointCells = cells(containing: lookAt, assets: assets, seed: pointCells)
            results.append(try sample(time, position, lookAt, transitionPreset, pointCells, nil))
        }
        return results
    }

    /// Build the Follow chase from the authored trajectory timestamps.  The
    /// stateful heading/position filters use exponential time constants, so a
    /// 30 Hz replay and a 60 Hz replay converge to the same pose at the same
    /// timestamps instead of depending on frame count.  The ball remains the
    /// primary look target; lead is deliberately capped so a fast miss cannot
    /// look metres ahead and leave the ball outside a phone frustum.
    private static func followSamples(playback: TrajectoryPlayback,
                                      preset: RangeBakedCameraPreset,
                                      scene: RangeSceneManifest,
                                      assets: RangeBakedAssetManifest,
                                      viewport: RangeViewport,
                                      baseCells: Set<String>,
                                      defaultHeading: Vector3D,
                                      followDistance: Double,
                                      followHeight: Double,
                                      sample: (Double, Vector3D, Vector3D, RangeBakedCameraPreset, Set<String>, Vector3D?) throws -> RangeCameraSample,
                                      cancellationCheck: @escaping @Sendable () throws -> Void) throws -> [RangeCameraSample] {
        guard !playback.frames.isEmpty else { return [] }
        let headingTimeConstant = 0.18
        let positionTimeConstant = 0.22
        let maximumLookahead = 0.8
        var heading = defaultHeading
        var cameraOffset: Vector3D?
        var previousTime: Double?

        var results: [RangeCameraSample] = []
        results.reserveCapacity(playback.frames.count)
        for frame in playback.frames {
            try cancellationCheck()
            let ball = RangeRealityCoordinateAdapter.realityKitBallCenter(from: frame.positionMeters)
            let velocity = RangeRealityCoordinateAdapter.realityKitVector(from: frame.velocityMetersPerSecond)
            let horizontalVelocity = Vector3D(velocity.x, 0, velocity.z)
            let rawHeading = horizontalVelocity.magnitude > 0.05
                ? (horizontalVelocity.normalized() ?? heading)
                : heading
            let isFirstFrame = previousTime == nil
            let delta = max(0, frame.timeSeconds - (previousTime ?? frame.timeSeconds))
            if !isFirstFrame {
                // Blend an off-axis launch over real trajectory time.  The
                // first chase pose remains exactly the same downrange idle
                // rig shown when Follow was selected before Play.
                let amount = 1 - exp(-delta / headingTimeConstant)
                // A bounce or roll can briefly reverse the measured velocity.
                // Keep the last stable chase bearing through those events and
                // through an opposite-vector flight sample; blending opposite
                // headings would cancel the offset and cause an overhead/180°
                // swivel.  Real flight turns with a forward-facing heading
                // remain time-filtered and deterministic.
                let canTurn = frame.phase == .flight && heading.dot(rawHeading) >= 0
                let targetHeading = canTurn ? rawHeading : heading
                heading = ((heading * (1 - amount)) + (targetHeading * amount)).normalized() ?? heading
            }
            previousTime = frame.timeSeconds

            let speed = horizontalVelocity.magnitude
            // Keep the launch sample centered on the ball.  Bounded lead is
            // introduced only after the first timestamp, avoiding a visible
            // idle-to-chase jump when Follow is selected before Play.
            let proposedLookahead = !isFirstFrame && speed > 0.05
                ? min(maximumLookahead, speed * 0.06)
                : 0
            let desiredOffset = -heading * followDistance + Vector3D(0, followHeight, 0)
            if cameraOffset == nil {
                cameraOffset = desiredOffset
            } else {
                // Filter the offset around the moving ball rather than an
                // absolute world position.  The camera therefore tracks a
                // fast flight without metres of positional lag, and the
                // stopped/roll samples settle continuously instead of snapping
                // back to a final chase point.
                let offsetAmount = 1 - exp(-delta / positionTimeConstant)
                cameraOffset = cameraOffset! + (desiredOffset - cameraOffset!) * offsetAmount
            }
            let position = terrainSafeCameraPosition(
                safeEye(ball + cameraOffset!, lookAt: ball),
                scene: scene)
            let frustumLookahead = RangeFollowFrustum.boundedLookahead(
                center: ball,
                heading: heading,
                maximum: max(proposedLookahead, 1e-6),
                radius: scene.launchAnchor.ballRadiusMeters,
                cameraPosition: position,
                up: preset.upRealityKit,
                verticalFOVDegrees: preset.verticalFOVDegrees,
                aspect: viewport.aspect,
                nearMeters: preset.nearMeters,
                farMeters: preset.farMeters)
            guard frustumLookahead >= 0 else { throw RangeCameraPathError.invalidSample }
            let lookahead = min(proposedLookahead, frustumLookahead)
            let lookAt = ball + heading * lookahead
            guard RangeFollowFrustum.sphereVisible(
                center: ball,
                radius: scene.launchAnchor.ballRadiusMeters,
                cameraPosition: position,
                lookAt: lookAt,
                up: preset.upRealityKit,
                verticalFOVDegrees: preset.verticalFOVDegrees,
                aspect: viewport.aspect,
                nearMeters: preset.nearMeters,
                farMeters: preset.farMeters) else { throw RangeCameraPathError.invalidSample }
            let cellsForSample = Set([ball, lookAt, position].flatMap { point in
                // Baked cell bounds are in RealityKit coordinates, matching
                // camera samples and the planner's frustum queries.
                baseCells.union(cells(containing: point, assets: assets, seed: []))
            })
            let dynamicPreset = RangeBakedCameraPreset(
                id: "camera.follow.dynamic",
                family: "followBall",
                positionRealityKit: position,
                lookAtRealityKit: lookAt,
                upRealityKit: preset.upRealityKit,
                verticalFOVDegrees: preset.verticalFOVDegrees,
                nearMeters: preset.nearMeters,
                farMeters: preset.farMeters,
                cellIDs: Array(cellsForSample).sorted())
            results.append(try sample(frame.timeSeconds, position, lookAt, dynamicPreset, cellsForSample, nil))
        }
        return results
    }

    private static func overheadSample(preset: RangeBakedCameraPreset, scene: RangeSceneManifest, assets: RangeBakedAssetManifest, viewport: RangeViewport, sample: (Double, Vector3D, Vector3D, RangeBakedCameraPreset, Set<String>, Vector3D?) throws -> RangeCameraSample, cancellationCheck: @escaping @Sendable () throws -> Void) throws -> RangeCameraSample {
        try cancellationCheck()
        var minX = min(scene.playableBounds.minimum.x, scene.teeComplex.launchOriginMeters.x)
        var maxX = max(scene.playableBounds.maximum.x, scene.teeComplex.launchOriginMeters.x)
        var minY = min(scene.playableBounds.minimum.y, scene.teeComplex.launchOriginMeters.y)
        var maxY = max(scene.playableBounds.maximum.y, scene.teeComplex.launchOriginMeters.y)
        for item in scene.targets {
            try cancellationCheck()
            minX = min(minX, item.flagPositionMeters.x); maxX = max(maxX, item.flagPositionMeters.x)
            minY = min(minY, item.flagPositionMeters.y); maxY = max(maxY, item.flagPositionMeters.y)
        }
        let padding = 8.0
        let width = maxX - minX + 2 * padding
        let height = maxY - minY + 2 * padding
        let vfov = preset.verticalFOVDegrees * .pi / 180
        let hfov = 2 * atan(tan(vfov / 2) * viewport.aspect)
        let distance = max(height / (2 * tan(vfov / 2)), width / (2 * tan(hfov / 2))) + padding
        let centerOPS = Vector3D((minX + maxX) / 2, (minY + maxY) / 2, 0)
        let lookAt = RangeRealityCoordinateAdapter.realityKitPosition(from: centerOPS)
        let position = RangeRealityCoordinateAdapter.realityKitPosition(from: centerOPS + Vector3D(0, 0, distance))
        // With OPS -> RealityKit (+y, +z, -x), this roll keeps OPS +X on
        // screen-right and OPS +Y on screen-vertical.  The fitting dimensions
        // below therefore match the actual camera basis in landscape and
        // portrait rather than treating downrange X as vertical.
        return try sample(0, position, lookAt, preset, Set(assets.cells.map { $0.id } + assets.globalCellIDs), Vector3D(-1, 0, 0))
    }

    private static func findPreset(camera: RangeSimulationCamera, target: RangeTarget, assets: RangeBakedAssetManifest) throws -> RangeBakedCameraPreset {
        switch camera {
        case .tee:
            if let idPreset = assets.cameraPresets.first(where: { $0.id == "camera.tee" }) { return idPreset }
            if let preset = assets.cameraPresets.first(where: { $0.family == "tee" && $0.targetID == nil }) { return preset }
        case .hole, .green:
            if let idPreset = assets.cameraPresets.first(where: { $0.id == target.holeCameraPresetID }) { return idPreset }
            if let preset = assets.cameraPresets.first(where: { ($0.family == "hole" || $0.family == "green" || $0.family == "greenLanding") && $0.targetID == target.id }) { return preset }
        case .overhead:
            if let preset = assets.cameraPresets.first(where: { $0.family == "overhead" && $0.targetID == nil }) { return preset }
            if let preset = assets.cameraPresets.first(where: { $0.id == "camera.overhead" }) { return preset }
        case .followBall:
            if let preset = assets.cameraPresets.first(where: { ($0.family == "followBall" || $0.family == "follow") && $0.targetID == nil }) { return preset }
        case .landing:
            break
        }
        throw RangeCameraPathError.missingPreset(camera.rawValue)
    }

    private static func cells(containing point: Vector3D?, assets: RangeBakedAssetManifest, seed: Set<String>) -> Set<String> {
        guard let point else { return seed }
        var result = seed
        for cell in assets.cells where cell.contains(point) { result.insert(cell.id) }
        return result
    }

    private static func safeEye(_ desired: Vector3D, lookAt: Vector3D) -> Vector3D {
        Vector3D(desired.x, max(desired.y, lookAt.y + 0.45), desired.z)
    }

    /// Keep interpolated/follow camera positions above the imported OPS floor
    /// when a raised terrain triangle lies at the camera XY.  Playback z is
    /// already the absolute ball/ground height; this query only changes the
    /// camera's RealityKit Y when the authored eye would penetrate terrain and
    /// never feeds a corrected value back into physics or ball playback.
    private static func terrainSafeCameraPosition(_ desired: Vector3D, scene: RangeSceneManifest, clearanceMeters: Double = 0.35) -> Vector3D {
        guard let terrainMesh = scene.terrainMesh else { return desired }
        let ops = Vector3D(x: -desired.z, y: desired.x, z: desired.y)
        guard let terrain = terrainMesh.sample(at: TerrainPoint2D(ops.x, ops.y)) else { return desired }
        let minimumZ = terrain.heightMeters + max(0.05, clearanceMeters)
        guard ops.z < minimumZ else { return desired }
        return RangeRealityCoordinateAdapter.realityKitPosition(from: Vector3D(ops.x, ops.y, minimumZ))
    }
}

private extension Vector3D {
    func horizontalNormalized() -> Vector3D? { Vector3D(x, 0, z).normalized() }
}

/// Production trajectory lease authority shared by the Native29 model and
/// portable bridge tests.  Every trajectory replacement and same-shot Replay
/// advances the epoch, clears camera/residency horizons, and invalidates
/// callbacks that belong to the previous world path.
public struct Native29TrajectoryLeaseToken: Equatable, Sendable {
    public let epoch: UInt64
    public let residencySerial: UInt64

    public init(epoch: UInt64, residencySerial: UInt64) {
        self.epoch = epoch
        self.residencySerial = residencySerial
    }
}

public struct Native29TrajectoryLeaseState: Equatable, Sendable {
    public private(set) var epoch: UInt64 = 0
    public private(set) var residencySerial: UInt64 = 0
    public private(set) var lastAdmittedFollowTime: Double?
    public private(set) var lastAdmittedLandingTime: Double?
    public private(set) var committedFollowThroughTime: Double?
    public private(set) var committedLandingThroughTime: Double?
    /// The static root can survive a trajectory replacement, but its
    /// decision and logical time cannot. Keep the committed trajectory epoch
    /// here so model rollback never restores an older shot into the new clock.
    public private(set) var committedTrajectoryEpoch: UInt64?
    public private(set) var committedElapsedSeconds: Double?
    public private(set) var committedDecisionIdentity: String?

    public init() {}

    @discardableResult
    public mutating func invalidateForTrajectory() -> Native29TrajectoryLeaseToken {
        epoch &+= 1
        residencySerial &+= 1
        lastAdmittedFollowTime = nil
        lastAdmittedLandingTime = nil
        committedFollowThroughTime = nil
        committedLandingThroughTime = nil
        committedTrajectoryEpoch = nil
        committedElapsedSeconds = nil
        committedDecisionIdentity = nil
        return token
    }

    @discardableResult
    public mutating func beginResidencyRequest() -> Native29TrajectoryLeaseToken {
        residencySerial &+= 1
        return token
    }

    public var token: Native29TrajectoryLeaseToken {
        Native29TrajectoryLeaseToken(epoch: epoch, residencySerial: residencySerial)
    }

    public func accepts(_ candidate: Native29TrajectoryLeaseToken) -> Bool {
        candidate == token
    }

    /// Preserve the currently visible camera sample while selecting a new
    /// camera family. This is deliberately separate from admitting a bounded
    /// residency horizon: a camera switch may retain a pose without granting
    /// a new movement lease.
    public mutating func preserveFollow(time: Double) {
        guard time.isFinite else { return }
        lastAdmittedFollowTime = max(lastAdmittedFollowTime ?? 0, time)
    }

    public mutating func preserveLanding(time: Double) {
        guard time.isFinite else { return }
        lastAdmittedLandingTime = time
    }

    public mutating func recordFollowSample(time: Double) {
        guard time.isFinite else { return }
        lastAdmittedFollowTime = max(lastAdmittedFollowTime ?? 0, time)
    }

    public mutating func recordLandingSample(time: Double) {
        guard time.isFinite else { return }
        lastAdmittedLandingTime = time
    }

    /// Record the trajectory and clock acknowledged together with a UIKit
    /// root. The model keeps the decision object itself (it belongs to the
    /// app target), while this production authority owns the epoch/time
    /// validity used to restore it.
    public mutating func commitPresented(elapsedSeconds: Double,
                                         decisionIdentity: String?) {
        guard elapsedSeconds.isFinite else { return }
        committedTrajectoryEpoch = epoch
        self.committedElapsedSeconds = elapsedSeconds
        committedDecisionIdentity = decisionIdentity
    }

    public func canRestoreCommitted(decisionIdentity: String?) -> Bool {
        guard committedTrajectoryEpoch == epoch,
              let committedElapsedSeconds,
              committedElapsedSeconds.isFinite else { return false }
        return committedDecisionIdentity == decisionIdentity
    }

    public mutating func admitFollow(time: Double, through: Double) {
        guard time.isFinite, through.isFinite else { return }
        lastAdmittedFollowTime = max(lastAdmittedFollowTime ?? 0, time)
        committedFollowThroughTime = max(committedFollowThroughTime ?? time, through)
    }

    public mutating func admitLanding(time: Double, through: Double) {
        guard time.isFinite, through.isFinite else { return }
        lastAdmittedLandingTime = time
        committedLandingThroughTime = max(committedLandingThroughTime ?? time, through)
    }
}
