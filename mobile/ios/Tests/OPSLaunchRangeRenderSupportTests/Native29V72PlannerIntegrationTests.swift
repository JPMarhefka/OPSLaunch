// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

/// Real source-composed planner fixtures for the V72 handoff.  This test is
/// opt-in because it reads the large sealed package from an external path;
/// it never changes the package or treats source-only meshbins as admitted
/// runtime resources.
final class Native29V72PlannerIntegrationTests: XCTestCase {
    private struct ResourceCoverage: Codable {
        let prototypeID: String
        let lodID: String
        let resourceID: String
        let compatible: Bool
        let estimatedDecodedBytes: Int64
        let textureTier: String?
        let profileIDs: [String]
    }

    private struct FixtureResult: Codable {
        let camera: String
        let profile: String
        let targetID: String
        let viewportWidthPoints: Double
        let viewportHeightPoints: Double
        let viewportScale: Double
        let sampleCount: Int
        let sampleCellIDCount: Int
        let sampleCellIDs: [String]
        let contextAuthority: String?
        let roleDescriptorPresent: Bool
        let forestShadowPolicyIdentity: String
        let allowCandidateFixedFan: Bool
        let usesVerifiedChildPartitions: Bool
        let status: String
        let error: String?
        let selectedLODCount: Int
        let selectedResourceCount: Int
        let requiredResourceCount: Int
        let admissionResourceCount: Int
        let preloadResourceCount: Int
        let estimatedRequiredBytes: Int64?
        let estimatedDecodedBytesByResource: [String: Int64]
        let incompatiblePrototypeIDs: [String]
        let incompatibleResources: [ResourceCoverage]
    }

    func testV72RealProductionComposedPlannerFixtures() throws {
        guard let rootPath = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        guard let outputPath = ProcessInfo.processInfo.environment["NATIVE29_V72_PLANNER_OUTPUT"] else {
            throw XCTSkip("NATIVE29_V72_PLANNER_OUTPUT not supplied")
        }

        let context = try Native29RangeSourceContext.load(
            rootURL: URL(fileURLWithPath: rootPath, isDirectory: true))
        let manifest = try RangeNativeCameraComposition.applying(
            native: context.sceneManifest,
            to: context.visualManifest).validated()
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let target = try XCTUnwrap(
            context.sceneManifest.targets.first(where: { $0.flagColor == .red })
                ?? context.sceneManifest.targets.first)
        let policy = RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        let descriptor = manifest.roleScopedShadowSelection
        let profileIDs = ["performance", "balanced"]
        let cameras: [(RangeSimulationCamera, String)] = [(.tee, "tee"), (.overhead, "overhead")]

        var results: [FixtureResult] = []
        for (camera, cameraName) in cameras {
            let samples = try RangeCameraPathBuilder.samples(
                playback: nil,
                target: target,
                scene: context.sceneManifest,
                assets: manifest,
                camera: camera,
                viewport: viewport)
            let sample = try XCTUnwrap(samples.first)
            for profileID in profileIDs {
                let compatibleByPrototype = manifest.prototypes.map { prototype in
                    let compatible = prototype.lods.filter { lod in
                        if let profileIDs = lod.profileIDs, !profileIDs.isEmpty {
                            return profileIDs.contains(profileID)
                        }
                        let textureTier = manifest.profiles.first(where: { $0.id == profileID })?.textureTier
                        return lod.textureTier == nil || lod.textureTier == textureTier
                    }
                    return (prototype, compatible)
                }
                let incompatiblePrototypeIDs = compatibleByPrototype
                    .filter { $0.1.isEmpty }
                    .map { $0.0.id }
                    .sorted()
                let incompatibleResources = compatibleByPrototype.flatMap { prototype, compatible in
                    prototype.lods.filter { lod in
                        !compatible.contains(where: { $0.id == lod.id })
                    }.map { lod in
                        ResourceCoverage(
                            prototypeID: prototype.id,
                            lodID: lod.id,
                            resourceID: lod.resourceID,
                            compatible: false,
                            estimatedDecodedBytes: manifest.resources.first(where: { $0.id == lod.resourceID })?.estimatedDecodedBytes ?? 0,
                            textureTier: lod.textureTier,
                            profileIDs: lod.profileIDs ?? [])
                    }
                }.sorted { ($0.prototypeID, $0.lodID) < ($1.prototypeID, $1.lodID) }

                var planner = try RangeResidencyPlanner(assets: manifest)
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
                        roleScopedShadowSelection: descriptor,
                        usesVerifiedChildPartitions: false)
                    results.append(FixtureResult(
                        camera: cameraName,
                        profile: profileID,
                        targetID: target.id,
                        viewportWidthPoints: viewport.widthPoints,
                        viewportHeightPoints: viewport.heightPoints,
                        viewportScale: viewport.scale,
                        sampleCount: samples.count,
                        sampleCellIDCount: Set(sample.cellIDs).count,
                        sampleCellIDs: sample.cellIDs.sorted(),
                        contextAuthority: sample.contextAuthority?.rawValue,
                        roleDescriptorPresent: descriptor != nil,
                        forestShadowPolicyIdentity: policy.identity,
                        allowCandidateFixedFan: false,
                        usesVerifiedChildPartitions: false,
                        status: "success",
                        error: nil,
                        selectedLODCount: decision.selectedLODByInstance.count,
                        selectedResourceCount: decision.requiredResourceIDs.count + decision.admissionResourceIDs.count + decision.preloadResourceIDs.count,
                        requiredResourceCount: decision.requiredResourceIDs.count,
                        admissionResourceCount: decision.admissionResourceIDs.count,
                        preloadResourceCount: decision.preloadResourceIDs.count,
                        estimatedRequiredBytes: decision.estimatedRequiredBytes,
                        estimatedDecodedBytesByResource: decision.estimatedDecodedBytesByResource,
                        incompatiblePrototypeIDs: incompatiblePrototypeIDs,
                        incompatibleResources: incompatibleResources))
                } catch {
                    results.append(FixtureResult(
                        camera: cameraName,
                        profile: profileID,
                        targetID: target.id,
                        viewportWidthPoints: viewport.widthPoints,
                        viewportHeightPoints: viewport.heightPoints,
                        viewportScale: viewport.scale,
                        sampleCount: samples.count,
                        sampleCellIDCount: Set(sample.cellIDs).count,
                        sampleCellIDs: sample.cellIDs.sorted(),
                        contextAuthority: sample.contextAuthority?.rawValue,
                        roleDescriptorPresent: descriptor != nil,
                        forestShadowPolicyIdentity: policy.identity,
                        allowCandidateFixedFan: false,
                        usesVerifiedChildPartitions: false,
                        status: "failure",
                        error: String(describing: error),
                        selectedLODCount: 0,
                        selectedResourceCount: 0,
                        requiredResourceCount: 0,
                        admissionResourceCount: 0,
                        preloadResourceCount: 0,
                        estimatedRequiredBytes: nil,
                        estimatedDecodedBytesByResource: [:],
                        incompatiblePrototypeIDs: incompatiblePrototypeIDs,
                        incompatibleResources: incompatibleResources))
                }
            }
        }

        XCTAssertEqual(results.count, 4)
        let expectedCases: Set<String> = [
            "tee|performance",
            "tee|balanced",
            "overhead|performance",
            "overhead|balanced"
        ]
        XCTAssertEqual(
            Set(results.map { "\($0.camera)|\($0.profile)" }),
            expectedCases,
            "all production camera/profile requests must be represented")
        for result in results {
            XCTAssertEqual(result.targetID, "red")
            XCTAssertEqual(result.viewportWidthPoints, 874)
            XCTAssertEqual(result.viewportHeightPoints, 402)
            XCTAssertEqual(result.viewportScale, 3)
            XCTAssertGreaterThan(result.sampleCount, 0)
            XCTAssertGreaterThan(result.sampleCellIDCount, 0)
            XCTAssertTrue(result.roleDescriptorPresent)
            XCTAssertFalse(result.allowCandidateFixedFan)
            XCTAssertFalse(result.usesVerifiedChildPartitions)
            XCTAssertEqual(result.status, "failure")
            XCTAssertTrue(
                result.error?.hasPrefix("noCompatibleSourceHero(") == true,
                "pinned V72 baseline must fail at the typed source-hero gate, got: \(result.error ?? "nil")")
            XCTAssertEqual(result.selectedLODCount, 0)
            XCTAssertEqual(result.selectedResourceCount, 0)
            XCTAssertEqual(result.requiredResourceCount, 0)
            XCTAssertEqual(result.admissionResourceCount, 0)
            XCTAssertEqual(result.preloadResourceCount, 0)
            XCTAssertNil(result.estimatedRequiredBytes)
            XCTAssertTrue(result.estimatedDecodedBytesByResource.isEmpty)
        }
        let report: [String: Any] = [
            "schema": "OPSLaunch.Native29.V72.RealPlannerFixtures.v1",
            "sourceOnly": true,
            "runtimeAdmission": false,
            "visualManifestSHA256": context.visualManifestSHA256,
            "physicsSHA256": context.physicsSHA256,
            "geometrySourceSHA256": context.identity.geometrySourceSHA256,
            "cameraSourceSHA256": context.identity.cameraSourceSHA256,
            "targetID": target.id,
            "viewport": ["widthPoints": viewport.widthPoints, "heightPoints": viewport.heightPoints, "scale": viewport.scale],
            "policy": [
                "forestShadow": policy.identity,
                "roleDescriptorPresent": descriptor != nil,
                "allowCandidateFixedFan": false,
                "usesVerifiedChildPartitions": false
            ],
            "fixtures": try results.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        ]
        let reportData = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: outputPath).deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try reportData.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
    }
}
