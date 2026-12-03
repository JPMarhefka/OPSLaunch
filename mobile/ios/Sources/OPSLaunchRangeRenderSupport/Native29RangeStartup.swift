// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// The diagnostic startup stages shown by the Native29 surface.  This is a
/// value type so one request owns one immutable state transition and a stale
/// request cannot overwrite a newer stage.
public enum Native29RangeStartupStage: String, Equatable, Sendable {
    case sourceVerification
    case planning
    case resourceLoading
    case scenePreparation
    case awaitingPresentation
    case ready
}

public enum Native29RangeStartupState: Equatable, Sendable {
    case sourceVerified
    case planning(profileID: String, requestSerial: UInt64)
    case resourceLoading(requestSerial: UInt64)
    case scenePreparation(requestSerial: UInt64)
    case awaitingPresentation(requestSerial: UInt64)
    case ready
    case failed(stage: Native29RangeStartupStage, message: String)

    public var isActive: Bool {
        switch self {
        case .sourceVerified, .planning, .resourceLoading, .scenePreparation, .awaitingPresentation:
            return true
        case .ready, .failed:
            return false
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .ready, .failed:
            return true
        case .sourceVerified, .planning, .resourceLoading, .scenePreparation, .awaitingPresentation:
            return false
        }
    }

    public var statusMessage: String {
        switch self {
        case .sourceVerified:
            return "Source closure verified · preparing Native29 scene"
        case let .planning(profileID, _):
            return "Planning Native29 \(profileID) scene…"
        case .resourceLoading:
            return "Loading Native29 resources…"
        case .scenePreparation:
            return "Preparing Native29 scene…"
        case .awaitingPresentation:
            return "Awaiting Native29 renderer presentation…"
        case .ready:
            return "Native29 scene ready"
        case let .failed(stage, message):
            return "Native29 \(stage.rawValue) failed · \(message)"
        }
    }
}

public struct RangeResidencyPlanningRequest: Sendable {
    public let planner: RangeResidencyPlanner
    public let samples: [RangeCameraSample]
    public let currentTimeSeconds: Double
    public let profileID: String
    public let residentResourceIDs: Set<String>
    public let nowSeconds: Double
    public let allowCandidateFixedFan: Bool
    public let additionalRequiredResourceIDs: Set<String>
    public let forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?
    public let roleScopedShadowSelection: RangeRoleScopedShadowSelection?
    public let usesVerifiedChildPartitions: Bool
#if DEBUG
    public var plannerMemoWitnessEnabled = false
#endif

    public init(planner: RangeResidencyPlanner,
                samples: [RangeCameraSample],
                currentTimeSeconds: Double,
                profileID: String,
                residentResourceIDs: Set<String>,
                nowSeconds: Double,
                allowCandidateFixedFan: Bool = false,
                additionalRequiredResourceIDs: Set<String> = [],
                forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil,
                roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil,
                usesVerifiedChildPartitions: Bool = false) {
        self.planner = planner
        self.samples = samples
        self.currentTimeSeconds = currentTimeSeconds
        self.profileID = profileID
        self.residentResourceIDs = residentResourceIDs
        self.nowSeconds = nowSeconds
        self.allowCandidateFixedFan = allowCandidateFixedFan
        self.additionalRequiredResourceIDs = additionalRequiredResourceIDs
        self.forestShadowPolicy = forestShadowPolicy
        self.roleScopedShadowSelection = roleScopedShadowSelection
        self.usesVerifiedChildPartitions = usesVerifiedChildPartitions
    }
}

#if DEBUG
public extension RangeResidencyPlanningRequest {
    init(planner: RangeResidencyPlanner,
         samples: [RangeCameraSample],
         currentTimeSeconds: Double,
         profileID: String,
         residentResourceIDs: Set<String>,
         nowSeconds: Double,
         allowCandidateFixedFan: Bool = false,
         additionalRequiredResourceIDs: Set<String> = [],
         forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil,
         roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil,
         usesVerifiedChildPartitions: Bool = false,
         plannerMemoWitnessEnabled: Bool) {
        self.init(
            planner: planner,
            samples: samples,
            currentTimeSeconds: currentTimeSeconds,
            profileID: profileID,
            residentResourceIDs: residentResourceIDs,
            nowSeconds: nowSeconds,
            allowCandidateFixedFan: allowCandidateFixedFan,
            additionalRequiredResourceIDs: additionalRequiredResourceIDs,
            forestShadowPolicy: forestShadowPolicy,
            roleScopedShadowSelection: roleScopedShadowSelection,
            usesVerifiedChildPartitions: usesVerifiedChildPartitions)
        self.plannerMemoWitnessEnabled = plannerMemoWitnessEnabled
    }
}
#endif

public struct RangeResidencyPlanningResult: Sendable {
    public let planner: RangeResidencyPlanner
    public let decision: RangeResidencyDecision
#if DEBUG
    public let plannerMemoWitness: RangeResidencyPlannerMemoWitness?
#endif

    public init(planner: RangeResidencyPlanner, decision: RangeResidencyDecision) {
        self.planner = planner
        self.decision = decision
#if DEBUG
        self.plannerMemoWitness = nil
#endif
    }
#if DEBUG
    init(planner: RangeResidencyPlanner,
         decision: RangeResidencyDecision,
         plannerMemoWitness: RangeResidencyPlannerMemoWitness?) {
        self.planner = planner
        self.decision = decision
        self.plannerMemoWitness = plannerMemoWitness
    }
#endif
}

public enum RangeResidencyPlanningWorker {
    public static func plan(_ request: RangeResidencyPlanningRequest,
                            cancellationCheck: @escaping @Sendable () throws -> Void = {}) throws -> RangeResidencyPlanningResult {
        try cancellationCheck()
        var planner = request.planner
#if DEBUG
        if request.plannerMemoWitnessEnabled {
            planner.beginMemoWitness(
                sampleCount: request.samples.count,
                currentTimeSeconds: request.currentTimeSeconds,
                profileID: request.profileID,
                residentResourceCount: request.residentResourceIDs.count,
                forestShadowPolicy: request.forestShadowPolicy)
        }
#endif
        let decision = try planner.update(
            samples: request.samples,
            currentTimeSeconds: request.currentTimeSeconds,
            profileID: request.profileID,
            residentResourceIDs: request.residentResourceIDs,
            nowSeconds: request.nowSeconds,
            allowCandidateFixedFan: request.allowCandidateFixedFan,
            additionalRequiredResourceIDs: request.additionalRequiredResourceIDs,
            forestShadowPolicy: request.forestShadowPolicy,
            roleScopedShadowSelection: request.roleScopedShadowSelection,
            usesVerifiedChildPartitions: request.usesVerifiedChildPartitions,
            cancellationCheck: cancellationCheck)
        try cancellationCheck()
#if DEBUG
        let plannerMemoWitness = request.plannerMemoWitnessEnabled
            ? planner.finishMemoWitness(decision)
            : nil
        return RangeResidencyPlanningResult(
            planner: planner,
            decision: decision,
            plannerMemoWitness: plannerMemoWitness)
#else
        return RangeResidencyPlanningResult(planner: planner, decision: decision)
#endif
    }

    public static func planOffMain(
        _ request: RangeResidencyPlanningRequest,
        cancellationCheck: @escaping @Sendable () throws -> Void = {}) async throws -> RangeResidencyPlanningResult {
        let worker = Task.detached(priority: .userInitiated) {
            try plan(request, cancellationCheck: {
                try Task.checkCancellation()
                try cancellationCheck()
            })
        }
        return try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: {
            worker.cancel()
        })
    }
}

/// Immutable identity carried across the cache-miss sample worker boundary.
/// The model remains the authority for deciding whether a result is current;
/// this value makes that comparison explicit and testable without capturing
/// the model, loader, Entity graph, or other MainActor state.
public struct RangeCameraSamplePreparationIdentity: Equatable, Sendable {
    public let cacheKey: String
    public let contextLoadGeneration: UInt64
    public let manifestGeneration: UInt64
    public let trajectoryEpoch: UInt64
    public let residencySerial: UInt64
    public let teeViewpoint: RangeTeeViewpoint

    public init(cacheKey: String,
                contextLoadGeneration: UInt64,
                manifestGeneration: UInt64,
                trajectoryEpoch: UInt64,
                residencySerial: UInt64,
                teeViewpoint: RangeTeeViewpoint = .authored) {
        self.cacheKey = cacheKey
        self.contextLoadGeneration = contextLoadGeneration
        self.manifestGeneration = manifestGeneration
        self.trajectoryEpoch = trajectoryEpoch
        self.residencySerial = residencySerial
        self.teeViewpoint = teeViewpoint
    }
}

/// All values needed to construct one authenticated camera sample cache entry.
/// This request deliberately contains no model, loader, UI, or mutable shared
/// payload. The admitted scene/asset values are copied by value and retain
/// their existing Source identity and camera math.
public struct RangeCameraSamplePreparationRequest: Sendable {
    public let playback: TrajectoryPlayback?
    public let target: RangeTarget
    public let scene: RangeSceneManifest
    public let assets: RangeBakedAssetManifest
    public let camera: RangeSimulationCamera
    public let viewport: RangeViewport
    public let requestElapsedSeconds: Double
    public let teeViewpoint: RangeTeeViewpoint
    public let identity: RangeCameraSamplePreparationIdentity

    public var cacheKey: String { identity.cacheKey }
    public var contextLoadGeneration: UInt64 { identity.contextLoadGeneration }
    public var manifestGeneration: UInt64 { identity.manifestGeneration }
    public var trajectoryEpoch: UInt64 { identity.trajectoryEpoch }
    public var residencySerial: UInt64 { identity.residencySerial }

    public init(playback: TrajectoryPlayback?,
                target: RangeTarget,
                scene: RangeSceneManifest,
                assets: RangeBakedAssetManifest,
                camera: RangeSimulationCamera,
                viewport: RangeViewport,
                cacheKey: String,
                contextLoadGeneration: UInt64,
                manifestGeneration: UInt64,
                trajectoryEpoch: UInt64,
                residencySerial: UInt64,
                requestElapsedSeconds: Double,
                teeViewpoint: RangeTeeViewpoint = .authored) {
        self.playback = playback
        self.target = target
        self.scene = scene
        self.assets = assets
        self.camera = camera
        self.viewport = viewport
        self.requestElapsedSeconds = requestElapsedSeconds
        self.teeViewpoint = teeViewpoint
        self.identity = RangeCameraSamplePreparationIdentity(
            cacheKey: cacheKey,
            contextLoadGeneration: contextLoadGeneration,
            manifestGeneration: manifestGeneration,
            trajectoryEpoch: trajectoryEpoch,
            residencySerial: residencySerial,
            teeViewpoint: teeViewpoint)
    }
}

public struct RangeCameraSamplePreparationResult: Sendable {
    public let identity: RangeCameraSamplePreparationIdentity
    public let samples: [RangeCameraSample]

    public init(identity: RangeCameraSamplePreparationIdentity,
                samples: [RangeCameraSample]) {
        self.identity = identity
        self.samples = samples
    }
}

/// Authenticated admission for one cache-miss result. The model reconstructs
/// `currentIdentity` from its live context/trajectory state after the worker
/// returns; equality with the captured request is therefore not enough. This
/// helper is the only place a prepared result may write the sample dictionary.
public enum RangeCameraSamplePreparationAdmission {
    @discardableResult
    public static func commit(
        _ prepared: RangeCameraSamplePreparationResult,
        into cache: inout [String: [RangeCameraSample]],
        key: String,
        currentIdentity: RangeCameraSamplePreparationIdentity,
        gate: RangeResidencyRequestGate,
        ticket: RangeResidencyRequestGate.Ticket) -> Bool {
        guard gate.isCurrent(ticket),
              currentIdentity.cacheKey == key,
              prepared.identity == currentIdentity,
              cache[key] == nil else { return false }
        cache[key] = prepared.samples
        return true
    }
}

/// The one bounded worker for cache-miss camera paths.  The synchronous entry
/// point preserves the builder's exact result and is also useful for focused
/// cancellation tests; the async entry point owns one detached task and
/// propagates cancellation to it rather than leaving an unbounded job behind.
public enum RangeCameraSamplePreparationWorker {
    public static func prepare(
        _ request: RangeCameraSamplePreparationRequest,
        cancellationCheck: @escaping @Sendable () throws -> Void = {}) throws -> RangeCameraSamplePreparationResult {
        try cancellationCheck()
        let samples = try RangeCameraPathBuilder.samples(
            playback: request.playback,
            target: request.target,
            scene: request.scene,
            assets: request.assets,
            camera: request.camera,
            viewport: request.viewport,
            teeViewpoint: request.teeViewpoint,
            cancellationCheck: cancellationCheck)
        try cancellationCheck()
        return RangeCameraSamplePreparationResult(identity: request.identity, samples: samples)
    }

    public static func prepareOffMain(
        _ request: RangeCameraSamplePreparationRequest,
        cancellationCheck: @escaping @Sendable () throws -> Void = {}) async throws -> RangeCameraSamplePreparationResult {
        let worker = Task.detached(priority: .userInitiated) {
            try prepare(request, cancellationCheck: {
                try Task.checkCancellation()
                try cancellationCheck()
            })
        }
        return try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: {
            worker.cancel()
        })
    }
}

