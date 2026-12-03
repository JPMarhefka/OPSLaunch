// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

/// Opt-in real-package comparison for the immutable planner indices.  This
/// deliberately composes the same authenticated diagnostic qualification,
/// permit, profile and forest policy inputs as RangeMobileSceneModel before
/// asking the planner for its initial decision.  It is kept separate from the
/// older V72 fixture report, whose failed/null decisions are historical only.
final class Native29PlannerStructuralComparisonTests: XCTestCase {
    private struct CostSnapshot: Codable, Equatable {
        let resourceID: String
        let expectedSHA256: String
        let decoderPolicyVersion: String
        let nativeLogicalBytes: Int64
        let declaredEstimateBytes: Int64
        let sourcePixelBytes: Int
        let sourceChannelKind: Int32
        let width: Int
        let height: Int
        let mipLevels: Int
        let isEnvironmentSourceLowerBound: Bool

        init(_ cost: RangeEffectiveResourceCost) {
            resourceID = cost.resourceID
            expectedSHA256 = cost.expectedSHA256
            decoderPolicyVersion = cost.decoderPolicyVersion
            nativeLogicalBytes = cost.nativeLogicalBytes
            declaredEstimateBytes = cost.declaredEstimateBytes
            sourcePixelBytes = cost.sourcePixelBytes
            sourceChannelKind = cost.sourceChannelKind
            width = cost.width
            height = cost.height
            mipLevels = cost.mipLevels
            isEnvironmentSourceLowerBound = cost.isEnvironmentSourceLowerBound
        }
    }

    private struct BoundsSnapshot: Codable, Equatable {
        let minimum: [Double]
        let maximum: [Double]

        init(_ bounds: RangeTurfBounds) {
            minimum = [bounds.minimum.x, bounds.minimum.y, bounds.minimum.z]
            maximum = [bounds.maximum.x, bounds.maximum.y, bounds.maximum.z]
        }
    }

    /// This is intentionally exhaustive over RangeResidencyDecision's public
    /// stored fields (plus the computed admitted lease). Do not reduce this to
    /// counts: index parity requires comparing the exact closure, selections,
    /// lease, cost and assembly/role projections.
    private struct DecisionSnapshot: Codable, Equatable {
        let visibleCellIDs: [String]
        let requiredResourceIDs: [String]
        let admissionResourceIDs: [String]
        let admittedResourceIDs: [String]
        let preloadResourceIDs: [String]
        let evictableResourceIDs: [String]
        let selectedLODByPrototype: [String: String]
        let selectedLODByInstance: [String: String]
        let selectedFixedFanViewByPrototype: [String: String]
        let selectedFixedFanSecondaryViewByPrototype: [String: String]
        let selectedFixedFanViewByInstance: [String: String]
        let selectedFixedFanSecondaryViewByInstance: [String: String]
        let selectedFixedFanInvariantIdentityByPrototype: [String: String]
        let selectedFixedFanInvariantIdentityByInstance: [String: String]
        let estimatedRequiredBytes: Int64
        let estimatedDecodedBytesByResource: [String: Int64]
        let effectiveResourceCosts: [CostSnapshot]
        let maxConcurrentLoads: Int
        let warmCacheLimitBytes: Int64
        let admittedThroughTimeSeconds: Double
        let movementLeaseReady: Bool
        let visibleInstanceIDs: [String]?
        let selectedInstanceIDs: [String]?
        let selectedStaticResourceIDs: [String]?
        let selectedSunAInstanceIDs: [String]
        let selectedSunAStaticResourceIDs: [String]
        let selectedSunBInstanceIDs: [String]
        let selectedSunBStaticResourceIDs: [String]
        let activeReceiverScopeBounds: [BoundsSnapshot]
        let selectionPolicyIdentity: String?
        let profileQualificationIdentity: String?
        let usesVerifiedChildPartitions: Bool
        let assemblyCellIDs: [String]?
        let assemblyInstanceIDs: [String]?
        let conservativeCasterCellIDs: [String]
        let conservativeCasterBounds: [BoundsSnapshot]

        init(_ decision: RangeResidencyDecision) {
            visibleCellIDs = decision.visibleCellIDs.sorted()
            requiredResourceIDs = decision.requiredResourceIDs.sorted()
            admissionResourceIDs = decision.admissionResourceIDs.sorted()
            admittedResourceIDs = decision.admittedResourceIDs.sorted()
            preloadResourceIDs = decision.preloadResourceIDs.sorted()
            evictableResourceIDs = decision.evictableResourceIDs.sorted()
            selectedLODByPrototype = decision.selectedLODByPrototype
            selectedLODByInstance = decision.selectedLODByInstance
            selectedFixedFanViewByPrototype = decision.selectedFixedFanViewByPrototype
            selectedFixedFanSecondaryViewByPrototype = decision.selectedFixedFanSecondaryViewByPrototype
            selectedFixedFanViewByInstance = decision.selectedFixedFanViewByInstance
            selectedFixedFanSecondaryViewByInstance = decision.selectedFixedFanSecondaryViewByInstance
            selectedFixedFanInvariantIdentityByPrototype = decision.selectedFixedFanInvariantIdentityByPrototype
            selectedFixedFanInvariantIdentityByInstance = decision.selectedFixedFanInvariantIdentityByInstance
            estimatedRequiredBytes = decision.estimatedRequiredBytes
            estimatedDecodedBytesByResource = decision.estimatedDecodedBytesByResource
            effectiveResourceCosts = decision.effectiveResourceCosts.all.values
                .sorted { $0.resourceID < $1.resourceID }
                .map(CostSnapshot.init)
            maxConcurrentLoads = decision.maxConcurrentLoads
            warmCacheLimitBytes = decision.warmCacheLimitBytes
            admittedThroughTimeSeconds = decision.admittedThroughTimeSeconds
            movementLeaseReady = decision.movementLeaseReady
            visibleInstanceIDs = decision.visibleInstanceIDs?.sorted()
            selectedInstanceIDs = decision.selectedInstanceIDs?.sorted()
            selectedStaticResourceIDs = decision.selectedStaticResourceIDs?.sorted()
            selectedSunAInstanceIDs = decision.selectedSunAInstanceIDs.sorted()
            selectedSunAStaticResourceIDs = decision.selectedSunAStaticResourceIDs.sorted()
            selectedSunBInstanceIDs = decision.selectedSunBInstanceIDs.sorted()
            selectedSunBStaticResourceIDs = decision.selectedSunBStaticResourceIDs.sorted()
            activeReceiverScopeBounds = decision.activeReceiverScopeBounds.map(BoundsSnapshot.init)
            selectionPolicyIdentity = decision.selectionPolicyIdentity
            profileQualificationIdentity = decision.profileQualificationIdentity
            usesVerifiedChildPartitions = decision.usesVerifiedChildPartitions
            assemblyCellIDs = decision.assemblyCellIDs?.sorted()
            assemblyInstanceIDs = decision.assemblyInstanceIDs?.sorted()
            conservativeCasterCellIDs = decision.conservativeCasterCellIDs.sorted()
            conservativeCasterBounds = decision.conservativeCasterBounds.map(BoundsSnapshot.init)
        }
    }

    private struct InputSnapshot: Codable, Equatable {
        let camera: String
        let profile: String
        let targetID: String
        let viewportWidthPoints: Double
        let viewportHeightPoints: Double
        let viewportScale: Double
        let sampleCount: Int
        let sampleCellIDs: [String]
        let sourceVisualManifestSHA256: String
        let sourcePhysicsSHA256: String
        let sourceGeometrySHA256: String
        let sourceCameraSHA256: String
        let diagnosticContractSHA256: String
        let runtimeClosureDigest: String
        let profileQualificationIdentity: String
        let forestShadowPolicyIdentity: String
        let roleScopedShadowSelectionIdentity: String?
        let allowCandidateFixedFan: Bool
        let usesVerifiedChildPartitions: Bool
        let residentResourceIDs: [String]

        init(camera: String,
             profile: String,
             targetID: String,
             viewport: RangeViewport,
             samples: [RangeCameraSample],
             context: Native29DiagnosticContext,
             qualification: Native29DiagnosticProfileQualification,
             policy: RangeEffectiveForestShadowMaterialPolicy,
             roleScopedShadowSelection: RangeRoleScopedShadowSelection?) {
            self.camera = camera
            self.profile = profile
            self.targetID = targetID
            viewportWidthPoints = viewport.widthPoints
            viewportHeightPoints = viewport.heightPoints
            viewportScale = viewport.scale
            sampleCount = samples.count
            sampleCellIDs = RangeCanonicalWire.utf8Sorted(Array(Set(samples.flatMap(\.cellIDs))))
            sourceVisualManifestSHA256 = context.source.visualManifestSHA256
            sourcePhysicsSHA256 = context.source.physicsSHA256
            sourceGeometrySHA256 = context.identity.geometrySourceSHA256
            sourceCameraSHA256 = context.identity.cameraSourceSHA256
            diagnosticContractSHA256 = context.diagnosticContractSHA256
            runtimeClosureDigest = Native29DiagnosticPermit.runtimeClosureDigest(context.permit.runtimeResourceIDs)
            profileQualificationIdentity = qualification.identity
            forestShadowPolicyIdentity = policy.identity
            roleScopedShadowSelectionIdentity = roleScopedShadowSelection?.policyIdentity
            allowCandidateFixedFan = false
            usesVerifiedChildPartitions = false
            residentResourceIDs = []
        }
    }

    private struct Outcome: Codable, Equatable {
        let input: InputSnapshot
        let status: String
        let error: String?
        let decision: DecisionSnapshot?
        let elapsedMilliseconds: Double
    }

    func testCurrentAppComposedPlannerDecisionComparison() async throws {
        guard let rootPath = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"],
              let outputPath = ProcessInfo.processInfo.environment["NATIVE29_V72_STRUCTURAL_OUTPUT"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE and NATIVE29_V72_STRUCTURAL_OUTPUT are required")
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let qualification = try Native29DiagnosticProfileQualification.derive(
            manifest: context.source.visualManifest,
            context: context,
            rootURL: root)
        // Match RangeMobileSceneModel.applyLoadedContext ordering: qualify the
        // authenticated source manifest first, then compose Native29 scene
        // rows. Optional raw-sky/forest overlays are disabled in this portable
        // comparison because this package has no corresponding sibling input;
        // both baseline and optimized runs use this exact sealed input.
        let qualifiedBase = try qualification.applying(to: context.source.visualManifest)
        let manifest = try RangeNativeCameraComposition
            .applying(native: context.source.sceneManifest, to: qualifiedBase)
            .validated()
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let target = try XCTUnwrap(context.source.sceneManifest.targets.first)
        let policy = RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        let roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil
        let costs = try await RangeEffectiveResourceCostMap.prepare(
            manifest: manifest,
            rootURL: root,
            diagnosticPermit: context.permit)
        let cameras: [(RangeSimulationCamera, String)] = [(.tee, "tee"), (.overhead, "overhead")]
        let profiles = ["quality", "balanced", "performance"]
        var outcomes: [Outcome] = []

        for (camera, cameraName) in cameras {
            let samples = try RangeCameraPathBuilder.samples(
                playback: nil,
                target: target,
                scene: context.source.sceneManifest,
                assets: manifest,
                camera: camera,
                viewport: viewport)
            for profileID in profiles {
                let input = InputSnapshot(
                    camera: cameraName,
                    profile: profileID,
                    targetID: target.id,
                    viewport: viewport,
                    samples: samples,
                    context: context,
                    qualification: qualification,
                    policy: policy,
                    roleScopedShadowSelection: roleScopedShadowSelection)
                var planner = try RangeResidencyPlanner(
                    assets: manifest,
                    profileQualificationIdentity: qualification.identity,
                    permittedResourceIDs: Set(context.permit.runtimeResourceIDs),
                    effectiveResourceCosts: costs)
                let started = Date().timeIntervalSinceReferenceDate
                do {
                    let decision = try planner.update(
                        samples: samples,
                        currentTimeSeconds: 0,
                        profileID: profileID,
                        residentResourceIDs: [],
                        nowSeconds: 0,
                        allowCandidateFixedFan: false,
                        additionalRequiredResourceIDs: [],
                        forestShadowPolicy: policy,
                        roleScopedShadowSelection: roleScopedShadowSelection,
                        usesVerifiedChildPartitions: false)
                    let elapsed = (Date().timeIntervalSinceReferenceDate - started) * 1_000
                    outcomes.append(Outcome(input: input,
                                            status: "success",
                                            error: nil,
                                            decision: DecisionSnapshot(decision),
                                            elapsedMilliseconds: elapsed))
                    if profileID != "performance" {
                        XCTAssertGreaterThan(decision.requiredResourceIDs.count, 0,
                                             "(cameraName)/(profileID) must produce a real initial closure")
                    }
                } catch {
                    let elapsed = (Date().timeIntervalSinceReferenceDate - started) * 1_000
                    outcomes.append(Outcome(input: input,
                                            status: "failure",
                                            error: String(describing: error),
                                            decision: nil,
                                            elapsedMilliseconds: elapsed))
                    if profileID != "performance" {
                        XCTFail("(cameraName)/(profileID) app-composed qualified planner failed: (error)")
                    }
                }
            }
        }

        XCTAssertEqual(outcomes.count, cameras.count * profiles.count)
        for camera in cameras.map(\.1) {
            for profile in ["quality", "balanced"] {
                let outcome = try XCTUnwrap(outcomes.first {
                    $0.input.camera == camera && $0.input.profile == profile
                })
                XCTAssertEqual(outcome.status, "success", "(camera)/(profile) must be a successful comparable plan")
                XCTAssertNotNil(outcome.decision)
            }
        }
        let report: [String: Any] = [
            "schema": "OPSLaunch.Native29.StructuralPlannerDecisionComparison.v1",
            "sourceOnly": true,
            "runtimeAdmission": false,
            "composition": "Native29DiagnosticContext -> ProfileQualification -> RangeNativeCameraComposition",
            "comparisonPurpose": "full-public-decision-fields-baseline-vs-indexed",
            "sourceVisualManifestSHA256": context.source.visualManifestSHA256,
            "physicsSHA256": context.source.physicsSHA256,
            "geometrySourceSHA256": context.identity.geometrySourceSHA256,
            "cameraSourceSHA256": context.identity.cameraSourceSHA256,
            "diagnosticContractSHA256": context.diagnosticContractSHA256,
            "runtimeClosureDigest": Native29DiagnosticPermit.runtimeClosureDigest(context.permit.runtimeResourceIDs),
            "fixtures": try outcomes.map {
                try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let outputURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: outputURL, options: .atomic)
    }
}
