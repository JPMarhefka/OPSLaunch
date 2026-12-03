// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit
import OPSLaunchCore

/// Builds the one Native29 shot projection shared by the production Range
/// surface and its HUD/playback coordinator.  The accepted ShotRecord remains
/// immutable input: the stored trajectory is never relabelled or rotated onto
/// another target.
public enum Native29RangeShotAnalysis {
    /// Stable digest of every immutable accepted-shot field. The same token
    /// is used by Native and the legacy paired coordinator so durable
    /// republishing cannot resurrect a superseded trajectory cache.
    public static func inputRevision(_ input: LaunchAnalysisInput) -> String {
        guard let encoded = try? JSONEncoder.sorted.encode(input) else {
            return "input:\(input.shotID.uuidString):\(input.capturedAt.timeIntervalSinceReferenceDate):\(input.metrics.count)"
        }
        return SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
    }

    /// A stable identity for one immutable Native29 projection request.  The
    /// scene identity and frozen target/aim are included so a worker result
    /// can never attach after a package, target, or shot context changed.
    public struct JobKey: Equatable, Hashable, Sendable {
        public let shotID: UUID
        public let deviceID: String
        public let deviceSequence: UInt32
        public let deviceCompletedAtUS: UInt64?
        public let transport: ShotTransport
        public let capturedAt: Date
        public let sceneID: String
        public let sceneSchemaVersion: Int
        public let sceneSeed: UInt64
        public let contextIdentity: String
        public let targetID: String
        public let inputRevision: String
        public let generation: UInt64

        public init(input: LaunchAnalysisInput,
                    context: Native29RangeSourceContext,
                    target: RangeTarget,
                    generation: UInt64) {
            shotID = input.shotID
            deviceID = input.deviceID
            deviceSequence = input.deviceSequence
            deviceCompletedAtUS = input.deviceCompletedAtUS
            transport = input.transport
            capturedAt = input.capturedAt
            let scene = context.sceneManifest
            sceneID = scene.id
            sceneSchemaVersion = scene.schemaVersion
            sceneSeed = scene.deterministicSeed
            contextIdentity = context.identity.composite
            targetID = target.id
            inputRevision = Native29RangeShotAnalysis.inputRevision(input)
            self.generation = generation
        }
    }

    /// Complete immutable work item passed to the off-main worker.  `aim` is
    /// frozen at submission and is checked against the scene/target before
    /// calculation, preventing a later retarget from rotating an old path.
    public struct Request: Equatable, @unchecked Sendable {
        public let input: LaunchAnalysisInput
        public let context: Native29RangeSourceContext
        public let scene: RangeSceneManifest
        public let target: RangeTarget
        public let aim: RangeAimSolution
        public let key: JobKey

        public init?(record: ShotRecord,
                     target: RangeTarget,
                     context: Native29RangeSourceContext,
                     generation: UInt64) {
            let input = LaunchAnalysisInput(record: record)
            let scene = context.sceneManifest
            guard let sourceSeat = scene.launchAnchor.sourceLaunchSeatMeters,
                  let aim = try? RangeAimSolution(teeOriginMeters: sourceSeat,
                                                   flagPositionMeters: target.flagPositionMeters) else {
                return nil
            }
            self.init(input: input, target: target, context: context, aim: aim, generation: generation)
        }

        public init?(input: LaunchAnalysisInput,
                     target: RangeTarget,
                     context: Native29RangeSourceContext,
                     aim: RangeAimSolution,
                     generation: UInt64) {
            let scene = context.sceneManifest
            guard scene.targets.first(where: { $0.id == target.id }) == target,
                  aim.flagPositionMeters == target.flagPositionMeters else { return nil }
            self.input = input
            self.context = context
            self.scene = scene
            self.target = target
            self.aim = aim
            self.key = JobKey(input: input, context: context, target: target, generation: generation)
        }
    }

    /// Re-runs the evidence-derived vertical estimate from the immutable
    /// accepted record, then evaluates a fresh height-aware trajectory against
    /// the selected Native29 target. The engine returns world-coordinate
    /// points, so callers must not apply RangeCapturedPlaybackBuilder's target
    /// transform a second time.
    public static func calculate(record: ShotRecord,
                                 target: RangeTarget,
                                 context: Native29RangeSourceContext) -> TrajectoryAnalysis? {
        guard let request = Request(record: record, target: target, context: context, generation: 0) else { return nil }
        return calculate(request: request)
    }

    /// Performs one complete Native29 calculation from a frozen request.
    /// This overload is the only worker entry point; callers must retain the
    /// request key and reject results whose key is no longer current.
    public static func calculate(request: Request) -> TrajectoryAnalysis? {
        let input = request.input
        let target = request.target
        let scene = request.scene
        let aim = request.aim
        guard scene.physicsMode == .heightAwareV2,
              let terrain = scene.terrainContract,
              scene.targets.first(where: { $0.id == target.id }) == target,
              let sourceSeat = scene.launchAnchor.sourceLaunchSeatMeters,
              let sourceBallCenter = scene.launchAnchor.sourceBallCenterMeters,
              scene.launchAnchor.sourceObjectIDs.contains("Shot_Teed_Ball"),
              scene.teeComplex.launchOriginMeters == sourceSeat,
              abs(sourceBallCenter.z - sourceSeat.z - scene.launchAnchor.ballRadiusMeters) <= 1e-9 else { return nil }

        let derived = LaunchMetricsPipeline.analyze(metrics: input.metrics,
                                                    evidence: input.evidence,
                                                    evidenceIssue: input.evidenceIssue,
                                                    club: input.club, profile: input.profile)
        guard let estimate = derived.verticalLaunchEstimate,
              let club = input.club,
              let flatAnalysis = derived.trajectoryAnalysis,
              let ball = input.metrics["metric_1"],
              let ballSpeed = ball.value,
              ball.present,
              ball.validity != .invalid,
              ball.validity != .absent,
              ballSpeed.isFinite,
              ballSpeed > 0 else { return nil }

        // Keep the height-aware Range path on the same firmware wire contract
        // as the core pipeline. In particular, estimated I/Q spin is sensor
        // derived when its Float confidence qualifies; it is not limited to
        // the measured kind label.
        let qualifiedSpin = SensorSpinContract.qualify(input.metrics["metric_5"])
        let spinRPM = qualifiedSpin?.rpm
        let spinConfidence = qualifiedSpin?.confidence

        guard aim.teeOriginMeters == sourceSeat,
              aim.flagPositionMeters == target.flagPositionMeters else { return nil }
        let launch = TrajectoryLaunchConditions(
            ballSpeedMPH: ballSpeed,
            verticalLaunchDegrees: estimate.degrees,
            spinRPM: spinRPM,
            spinConfidence: spinConfidence,
            verticalLaunchEstimate: estimate,
            club: club)
        guard let analysis = try? TrajectoryEngine().calculate(
            launch: launch,
            environment: input.profile.environment,
            terrain: terrain,
            aim: aim,
            // The integrator accepts target-line local coordinates. Preserve
            // the measured source seat's elevation explicitly; the aim
            // origin supplies its world X/Y exactly once and the renderer
            // applies the ball radius exactly once at the contact point.
            launchPositionMeters: Vector3D(0, 0, sourceSeat.z),
            holes: scene.northeastHoles,
            calculatedAt: input.capturedAt),
              analysis.points.count >= 2,
              analysis.points.allSatisfy({ $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite }),
              analysis.modelVersion == "ops-trajectory-v2-height-aware" else { return nil }

        // The pipeline's result is intentionally required above. It proves
        // the same accepted evidence/club snapshot was valid before this
        // terrain-specific projection was generated, while this return value
        // is the only analysis used by the Native29 HUD and world playback.
        _ = flatAnalysis
        return analysis
    }

    /// Runs the immutable request on a detached user-initiated worker.  The
    /// caller's latest-only attachment gate remains authoritative because a
    /// detached computation may finish after its host task is cancelled.
    public static func calculateOffMain(_ request: Request) async -> TrajectoryAnalysis? {
        let worker = Task.detached(priority: .userInitiated) { () -> TrajectoryAnalysis? in
            guard !Task.isCancelled else { return nil }
            return Self.calculate(request: request)
        }
        return await worker.value
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
