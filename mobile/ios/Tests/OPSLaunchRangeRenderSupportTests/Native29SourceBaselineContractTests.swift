// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29SourceBaselineContractTests: XCTestCase {
    func testDebugBaselineLaunchRouteRequiresExplicitBaseFlagAndRejectsMalformedArguments() {
        XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch"]), .ordinary)
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-source-baseline"]),
            .baseline(autoCapture: false)
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-source-baseline", "--opslaunch-source-baseline-capture"]),
            .baseline(autoCapture: true)
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-source-baseline-capture"]),
            .malformedArguments
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-source-baseline=tee"]),
            .malformedArguments
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-source-baseline", "--opslaunch-source-baseline"]),
            .malformedArguments
        )
#if DEBUG
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-water-uv-probe"]),
            .waterUVProbe(autoCapture: false)
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-water-uv-probe", "--opslaunch-water-uv-probe-capture"]),
            .waterUVProbe(autoCapture: true)
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-water-uv-probe-capture"]),
            .malformedArguments
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-water-uv-probe", "--opslaunch-source-baseline"]),
            .malformedArguments
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-water-uv-probe", "--opslaunch-water-uv-probe"]),
            .malformedArguments
        )
        XCTAssertEqual(
            Native29SourceBaselineLaunchRoute.resolve(arguments: ["OPSLaunch", "--opslaunch-water-uv-probe-capture", "--opslaunch-water-uv-probe-capture"]),
            .malformedArguments
        )
#endif
    }

    func testWaterUVProbeMathInterpolatesDistinctAttributesAndRejectsBoundaries() throws {
        let barycentric = SIMD3<Float>(0.2, 0.3, 0.5)
        let uv0 = [SIMD2<Float>(10, 0), SIMD2<Float>(15, 0), SIMD2<Float>(25, 0)]
        let uv1 = [SIMD2<Float>(0.75, 0), SIMD2<Float>(0.75, 0), SIMD2<Float>(0.25, 0)]
        let uv1Value = try Native29WaterUVProbeMath.interpolate(mode: .uv1X, uv0: uv0, uv1: uv1, barycentric: barycentric)
        let uv0Value = try Native29WaterUVProbeMath.interpolate(mode: .normalizedUV0X, uv0: uv0, uv1: uv1, barycentric: barycentric, uv0Minimum: 10, uv0Maximum: 30)
        XCTAssertEqual(uv1Value, 0.5, accuracy: 0.000001)
        XCTAssertEqual(uv0Value, 0.45, accuracy: 0.000001)
        let uv1Category = try Native29WaterUVProbeMath.category(for: uv1Value)
        let uv0Category = try Native29WaterUVProbeMath.category(for: uv0Value)
        XCTAssertEqual(uv1Category, 2)
        XCTAssertEqual(uv0Category, 1)
        XCTAssertNotEqual(uv1Category, uv0Category)
        XCTAssertThrowsError(try Native29WaterUVProbeMath.witnessCategory(for: 0.25))
        XCTAssertEqual(try Native29WaterUVProbeMath.category(for: 0.375), 1)
        XCTAssertEqual(try Native29WaterUVProbeMath.category(for: 0), 0)
        XCTAssertEqual(try Native29WaterUVProbeMath.category(for: 0.25), 1)
        XCTAssertEqual(try Native29WaterUVProbeMath.category(for: 0.5), 2)
        XCTAssertEqual(try Native29WaterUVProbeMath.category(for: 0.75), 3)
        XCTAssertEqual(try Native29WaterUVProbeMath.category(for: 1), 3)
        XCTAssertEqual(try Native29WaterUVProbeMath.normalizedUV0X(15, minimum: 10, maximum: 30), 0.25, accuracy: 0.000001)
        XCTAssertThrowsError(try Native29WaterUVProbeMath.interpolate(
            mode: .uv1X, uv0: uv0, uv1: uv1, barycentric: SIMD3<Float>(0.2, 0.3, 0.6)))
        XCTAssertThrowsError(try Native29WaterUVProbeMath.interpolate(
            mode: .uv1X, uv0: uv0, uv1: nil, barycentric: barycentric))
    }

    func testWaterUVProbeRayChoosesNearestInteriorHitAndRejectsBehindOrDegenerate() throws {
        let near = Native29WaterUVProbeTriangle(
            positions: [SIMD3(-1, -1, 2), SIMD3(1, -1, 2), SIMD3(0, 1, 2)],
            uv0: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0.5, 1)],
            uv1: [SIMD2(0.125, 0), SIMD2(0.125, 0), SIMD2(0.125, 0)])
        let far = Native29WaterUVProbeTriangle(
            positions: [SIMD3(-1, -1, 5), SIMD3(1, -1, 5), SIMD3(0, 1, 5)],
            uv0: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0.5, 1)],
            uv1: [SIMD2(0.875, 0), SIMD2(0.875, 0), SIMD2(0.875, 0)])
        let ray = Native29WaterUVProbeRay(origin: SIMD3(0, 0, 0), direction: SIMD3(0, 0, 1))
        let hit = try Native29WaterUVProbeMath.nearestHit(ray: ray, triangles: [far, near])
        XCTAssertEqual(hit.triangleIndex, 1)
        XCTAssertEqual(hit.distance, 2, accuracy: 0.000001)
        XCTAssertEqual(hit.barycentric.x + hit.barycentric.y + hit.barycentric.z, 1, accuracy: 0.000001)

        let behind = Native29WaterUVProbeTriangle(
            positions: [SIMD3(-1, -1, -2), SIMD3(1, -1, -2), SIMD3(0, 1, -2)],
            uv0: near.uv0, uv1: near.uv1)
        XCTAssertThrowsError(try Native29WaterUVProbeMath.nearestHit(ray: ray, triangles: [behind]))
        let degenerate = Native29WaterUVProbeTriangle(
            positions: [SIMD3(0, 0, 2), SIMD3(1, 0, 2), SIMD3(2, 0, 2)],
            uv0: near.uv0, uv1: near.uv1)
        XCTAssertThrowsError(try Native29WaterUVProbeMath.nearestHit(ray: ray, triangles: [degenerate]))
    }

    func testWaterUVProbeRayUsesCanonicalMollerTrumboreBarycentrics() throws {
        let triangle = Native29WaterUVProbeTriangle(
            positions: [SIMD3<Float>(0, 0, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0)],
            uv0: [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(0, 1)],
            uv1: [SIMD2<Float>(0.125, 0), SIMD2<Float>(0.375, 0), SIMD2<Float>(0.625, 0)])
        let ray = Native29WaterUVProbeRay(origin: SIMD3<Float>(0.2, 0.3, 1),
                                           direction: SIMD3<Float>(0, 0, -1))
        let hit = try Native29WaterUVProbeMath.nearestHit(ray: ray, triangles: [triangle])
        XCTAssertEqual(hit.distance, 1, accuracy: 0.000001)
        XCTAssertEqual(hit.barycentric.x, 0.5, accuracy: 0.000001)
        XCTAssertEqual(hit.barycentric.y, 0.2, accuracy: 0.000001)
        XCTAssertEqual(hit.barycentric.z, 0.3, accuracy: 0.000001)
    }

    func testWaterUVProbeRayDoesNotSkipForegroundEdgeForFarInteriorHit() throws {
        let farInterior = Native29WaterUVProbeTriangle(
            positions: [SIMD3<Float>(-1, -1, 1), SIMD3<Float>(1, -1, 1), SIMD3<Float>(0, 2, 1)],
            uv0: [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(0.5, 1)],
            uv1: [SIMD2<Float>(0.125, 0), SIMD2<Float>(0.125, 0), SIMD2<Float>(0.125, 0)])
        let foregroundEdge = Native29WaterUVProbeTriangle(
            positions: [SIMD3<Float>(0, 0, 2), SIMD3<Float>(1, 0, 2), SIMD3<Float>(0, 1, 2)],
            uv0: farInterior.uv0, uv1: farInterior.uv1)
        let ray = Native29WaterUVProbeRay(origin: SIMD3<Float>(0, 0, 3),
                                           direction: SIMD3<Float>(0, 0, -1))
        // The foreground surface is the nearest geometric hit at a vertex;
        // its unstable barycentrics must prevent the farther interior surface
        // from being selected as a witness.
        XCTAssertThrowsError(try Native29WaterUVProbeMath.nearestHit(
            ray: ray, triangles: [farInterior, foregroundEdge])) { error in
            XCTAssertEqual(error as? Native29WaterUVProbeMathError, .noVisibleHit)
        }
    }

    func testWaterUVProbePerspectiveRayAndTransformedChildUseInteriorBarycentrics() throws {
        let triangle = Native29WaterUVProbeTriangle(
            positions: [SIMD3<Float>(-1, -1, 4), SIMD3<Float>(1, -1, 4), SIMD3<Float>(0, 1, 4)],
            uv0: [SIMD2<Float>(10, 0), SIMD2<Float>(20, 0), SIMD2<Float>(30, 0)],
            uv1: [SIMD2<Float>(0.125, 0), SIMD2<Float>(0.625, 0), SIMD2<Float>(0.875, 0)])
        // A translated child/instance is already represented in the retained
        // world-space triangle. The oblique ray exercises perspective t and
        // barycentric interpolation rather than an assumed orthographic hit.
        let transformed = Native29WaterUVProbeTriangle(
            positions: triangle.positions.map { $0 + SIMD3<Float>(2, 0.5, 0) }, uv0: triangle.uv0, uv1: triangle.uv1)
        // Keep the perspective ray a strict interior hit. The former .05 y
        // slope landed exactly on the translated triangle's slanted edge,
        // which the nearest-visible witness rule must reject.
        let ray = Native29WaterUVProbeRay(origin: SIMD3<Float>(2, 0.5, 0), direction: SIMD3<Float>(0.1, 0, 1))
        let hit = try Native29WaterUVProbeMath.nearestHit(ray: ray, triangles: [transformed])
        XCTAssertEqual(hit.triangleIndex, 0)
        XCTAssertGreaterThan(hit.distance, Native29WaterUVProbeMath.rayEpsilon)
        XCTAssertGreaterThanOrEqual(hit.barycentric.x, Native29WaterUVProbeMath.barycentricInteriorMargin)
        XCTAssertGreaterThanOrEqual(hit.barycentric.y, Native29WaterUVProbeMath.barycentricInteriorMargin)
        XCTAssertGreaterThanOrEqual(hit.barycentric.z, Native29WaterUVProbeMath.barycentricInteriorMargin)
        let value = try Native29WaterUVProbeMath.interpolate(mode: .uv1X,
                                                             uv0: transformed.uv0, uv1: transformed.uv1,
                                                             barycentric: hit.barycentric)
        let category = try Native29WaterUVProbeMath.category(for: value)
        XCTAssertTrue((0..<Native29WaterUVProbeMath.categoryCount).contains(category))
    }

    func testWaterUVProbeComparisonUsesSameFrameReferencesAndRunnerUpGap() throws {
        let refs = (0..<4).map { index in
            Native29WaterUVProbeReference(category: index,
                                           pixels: [SIMD4<Float>(Native29WaterUVProbeMath.categoryRepresentatives[index],
                                                                Native29WaterUVProbeMath.categoryRepresentatives[index],
                                                                Native29WaterUVProbeMath.categoryRepresentatives[index], 1)])
        }
        XCTAssertNoThrow(try Native29WaterUVProbeMath.validateReferences(refs))
        let pass = try Native29WaterUVProbeMath.compare(
            measured: [SIMD4<Float>(0.626, 0.624, 0.625, 1)], references: refs, expectedCategory: 2)
        XCTAssertEqual(pass.status, .pass)
        XCTAssertEqual(pass.observedCategory, 2)
        XCTAssertGreaterThanOrEqual(pass.runnerUpGap, Native29WaterUVProbeMath.runnerUpGapRequirement)

        let invalidControls = refs.dropLast().map { $0 } + [Native29WaterUVProbeReference(category: 3, pixels: [], inFrame: true, unoccluded: true)]
        XCTAssertThrowsError(try Native29WaterUVProbeMath.compare(measured: [SIMD4<Float>(0.625, 0.625, 0.625, 1)], references: invalidControls, expectedCategory: 2))
        let duplicateControls = [refs[0], refs[1], refs[2], Native29WaterUVProbeReference(category: 2, pixels: refs[2].pixels)]
        XCTAssertThrowsError(try Native29WaterUVProbeMath.compare(measured: [SIMD4<Float>(0.625, 0.625, 0.625, 1)], references: duplicateControls, expectedCategory: 2))
        let mismatch = try Native29WaterUVProbeMath.compare(
            measured: [SIMD4<Float>(0.875, 0.875, 0.875, 1)], references: refs, expectedCategory: 2)
        XCTAssertEqual(mismatch.status, .mismatch)
        XCTAssertEqual(mismatch.observedCategory, 3)
    }

    func testWaterUVProbeReferenceControlsRequireNeutralOpaqueStableMonotonicPixels() throws {
        let invalidAlpha = (0..<4).map { index in
            let value = Native29WaterUVProbeMath.categoryRepresentatives[index]
            return Native29WaterUVProbeReference(category: index,
                                                  pixels: [SIMD4<Float>(value, value, value, value),
                                                           SIMD4<Float>(value, value, value, 1)])
        }
        // The first pixel above intentionally has alpha equal to its RGB value;
        // it proves the opaque-alpha guard rejects a superficially monotonic
        // set before any shader mismatch classification.
        XCTAssertThrowsError(try Native29WaterUVProbeMath.validateReferences(invalidAlpha))
        let neutralOpaque = (0..<4).map { index in
            let value = Native29WaterUVProbeMath.categoryRepresentatives[index]
            return Native29WaterUVProbeReference(category: index,
                                                  pixels: [SIMD4<Float>(value, value, value, 1)])
        }
        XCTAssertNoThrow(try Native29WaterUVProbeMath.validateReferences(neutralOpaque))
        let nonNeutral = neutralOpaque.map { ref in
            ref.category == 1 ? Native29WaterUVProbeReference(category: 1, pixels: [SIMD4<Float>(0.5, 0.35, 0.5, 1)]) : ref
        }
        XCTAssertThrowsError(try Native29WaterUVProbeMath.validateReferences(nonNeutral))
        let nonMonotonic = [neutralOpaque[0],
                            Native29WaterUVProbeReference(category: 1, pixels: [SIMD4<Float>(0.625, 0.625, 0.625, 1)]),
                            Native29WaterUVProbeReference(category: 2, pixels: [SIMD4<Float>(0.375, 0.375, 0.375, 1)]),
                            neutralOpaque[3]]
        XCTAssertThrowsError(try Native29WaterUVProbeMath.validateReferences(nonMonotonic))
    }

    func testBundledV75ContractLoadsAndValidatesCanonicalSource() throws {
        let contract = try Native29SourceBaselineContract.loadBundled()

        XCTAssertEqual(contract.schema, "Native29.GN234ReadOnlyPreflight.v75")
        XCTAssertTrue(contract.readOnly)
        XCTAssertFalse(contract.productionAdmission)
        XCTAssertEqual(contract.prototypeID, "gn-prototype-234f12cdf0ad0fee")
        XCTAssertEqual(contract.canonicalUSDZSHA256,
                       "e7810a8705922efb192712396d8bad71a30b9345210e6a9835d7bfdcb15ecef2")
        XCTAssertEqual(contract.materials.count, 3)
        XCTAssertEqual(contract.textures.count, 10)
        XCTAssertEqual(contract.owners.count, 3)
        XCTAssertEqual(contract.sourceProof.triangleCount, 339_819)
        XCTAssertEqual(contract.sourceProof.uvNames, ["UVMap", "UV_map_01"])
        let branchBase = try XCTUnwrap(contract.materials[1].baseColor)
        XCTAssertEqual(branchBase.uvIndex, 1)
        XCTAssertEqual(branchBase.scale, [3, 0.5999999046325684])
        XCTAssertEqual(branchBase.tangentUVIndex, 0)
        XCTAssertEqual(contract.materials[2].shaderRecipeID, "treeSmall02LiveV1")
        XCTAssertEqual(contract.materials[2].opacityChannel, "red")
        XCTAssertEqual(contract.materials[2].opacityMode, "blend")
        XCTAssertEqual(contract.materials[0].scalarParameters["Roughness"], 0.5)
        XCTAssertEqual(contract.materials[1].slotBindings["tree_small_02_branches"], contract.materials[1].id)
        XCTAssertEqual(contract.randomEndpoints.authoredOwnerIDs.count, 3)
        XCTAssertEqual(contract.randomEndpoints.diagnostic(0), 0.015625)
        XCTAssertEqual(contract.randomEndpoints.diagnostic(1), 0.984375)
        XCTAssertEqual(contract.validate(), [])
    }

    func testV75DiagnosticContractPinRejectsTamperWithoutChangingGenericContextRules() throws {
        let contract = try Native29SourceBaselineContract.loadBundled()
        XCTAssertNil(contract.validateDiagnosticContract(byteCount: Native29SourceBaselineContract.expectedDiagnosticContractBytes,
                                                         sha256: Native29SourceBaselineContract.expectedDiagnosticContractSHA256))
        XCTAssertEqual(contract.validateDiagnosticContract(byteCount: Native29SourceBaselineContract.expectedDiagnosticContractBytes - 1,
                                                           sha256: Native29SourceBaselineContract.expectedDiagnosticContractSHA256),
                       .diagnosticContractPinMismatch)
        XCTAssertEqual(contract.validateDiagnosticContract(byteCount: Native29SourceBaselineContract.expectedDiagnosticContractBytes,
                                                           sha256: String(repeating: "0", count: 64)),
                       .diagnosticContractPinMismatch)
    }

    func testContractRejectsChangedPinOwnerTransformAndMaterialLineage() throws {
        let data = try Native29SourceBaselineContract.bundledData()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        var changedManifest = json
        var manifest = try XCTUnwrap(changedManifest["manifest"] as? [String: Any])
        manifest["sha256"] = String(repeating: "0", count: 64)
        changedManifest["manifest"] = manifest
        let manifestResult = try Native29SourceBaselineContract.decode(
            data: try JSONSerialization.data(withJSONObject: changedManifest))
        XCTAssertTrue(manifestResult.validate().contains { $0 == .manifestPinMismatch })

        var changedOwner = json
        var sourceContract = try XCTUnwrap(changedOwner["sourceContract"] as? [String: Any])
        var framing = try XCTUnwrap(sourceContract["macBaselineFraming"] as? [String: Any])
        var owners = try XCTUnwrap(framing["representativeOwners"] as? [[String: Any]])
        owners[0]["sourceRandom"] = 0.5
        framing["representativeOwners"] = owners
        sourceContract["macBaselineFraming"] = framing
        changedOwner["sourceContract"] = sourceContract
        let ownerResult = try Native29SourceBaselineContract.decode(
            data: try JSONSerialization.data(withJSONObject: changedOwner))
        XCTAssertTrue(ownerResult.validate().contains { $0 == .ownerMismatch })

        var changedMaterial = json
        var materials = try XCTUnwrap(changedMaterial["materials"] as? [String: Any])
        var slot1 = try XCTUnwrap(materials["slot1"] as? [String: Any])
        var coordinates = try XCTUnwrap(slot1["textureCoordinates"] as? [String: Any])
        var base = try XCTUnwrap(coordinates["baseColorResourceID"] as? [String: Any])
        base["uvIndex"] = 0
        coordinates["baseColorResourceID"] = base
        slot1["textureCoordinates"] = coordinates
        materials["slot1"] = slot1
        changedMaterial["materials"] = materials
        let materialResult = try Native29SourceBaselineContract.decode(
            data: try JSONSerialization.data(withJSONObject: changedMaterial))
        XCTAssertTrue(materialResult.validate().contains { $0 == .materialLineageMismatch })
    }

    func testInvalidAffineAndRandomValuesAreRejected() throws {
        let data = try Native29SourceBaselineContract.bundledData()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var changed = json
        var sourceContract = try XCTUnwrap(changed["sourceContract"] as? [String: Any])
        var framing = try XCTUnwrap(sourceContract["macBaselineFraming"] as? [String: Any])
        var owners = try XCTUnwrap(framing["representativeOwners"] as? [[String: Any]])
        owners[1]["sourceRandom"] = 2.0
        owners[1]["transformColumnMajor"] = Array(repeating: 0.0, count: 16)
        framing["representativeOwners"] = owners
        sourceContract["macBaselineFraming"] = framing
        changed["sourceContract"] = sourceContract
        let result = try Native29SourceBaselineContract.decode(
            data: try JSONSerialization.data(withJSONObject: changed))
        let failures = result.validate()
        XCTAssertTrue(failures.contains { $0 == .ownerMismatch })
        XCTAssertTrue(failures.contains { $0 == .nonFiniteOrInvalidTransform })
    }

    func testSessionRejectsStaleCompletionAndCancellation() {
        var session = Native29SourceBaselineSession()
        let first = session.begin(ownerID: "owner-a", cameraID: "tee")
        XCTAssertTrue(session.accepts(generation: first))
        let second = session.begin(ownerID: "owner-b", cameraID: "overhead")
        XCTAssertFalse(session.accepts(generation: first))
        XCTAssertTrue(session.accepts(generation: second))
        session.cancel()
        XCTAssertFalse(session.accepts(generation: second))
        XCTAssertEqual(session.state, .cancelled)
    }

    func testCameraFitKeepsAllEightCornersInsideProjectedFrustum() throws {
        let contract = try Native29SourceBaselineContract.loadBundled()
        let bounds: [Double] = [-9.28, 7.99, -387.44, -3.40, 14.94, -380.02]
        for owner in contract.owners {
            for cameraID in ["tee", "overhead"] {
                let fit = try contract.fittedCamera(for: owner.id,
                                                    cameraID: cameraID,
                                                    boundsRK: bounds)
                XCTAssertEqual(fit.paddingFraction, 0.10)
                XCTAssertEqual(fit.viewportPixels, SIMD2<Int>(96, 96))
                XCTAssertTrue(fit.allEightCornersFit)
                XCTAssertTrue([fit.position.x, fit.position.y, fit.position.z].allSatisfy(\.isFinite))
                XCTAssertTrue([fit.lookAt.x, fit.lookAt.y, fit.lookAt.z].allSatisfy(\.isFinite))
            }
        }
    }

    func testSceneWitnessUsesSelectedSourceCameraWithoutClaimingFit() throws {
        let contract = try Native29SourceBaselineContract.loadBundled()
        for owner in contract.owners {
            let tee = try contract.sourceCamera(for: owner.id, cameraID: "tee")
            let overhead = try contract.sourceCamera(for: owner.id, cameraID: "overhead")
            XCTAssertEqual(tee.position, contract.cameras["tee"]?.position)
            XCTAssertEqual(overhead.position, contract.cameras["overhead"]?.position)
            XCTAssertEqual(tee.viewportPixels, SIMD2(2622, 1206))
            XCTAssertEqual(overhead.viewportPixels, SIMD2(2622, 1206))
            XCTAssertFalse(tee.allEightCornersFit)
            XCTAssertFalse(overhead.allEightCornersFit)
            XCTAssertEqual(tee.paddingFraction, 0)
        }
    }

    func testMalformedMaterialAndFitInputsRejectWithoutTrap() throws {
        let data = try Native29SourceBaselineContract.bundledData()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var materials = try XCTUnwrap(json["materials"] as? [String: Any])
        var slot0 = try XCTUnwrap(materials["slot0"] as? [String: Any])
        slot0["textureCoordinates"] = ["baseColorResourceID": "not-a-dictionary"]
        materials["slot0"] = slot0
        json["materials"] = materials
        XCTAssertThrowsError(try Native29SourceBaselineContract.decode(
            data: try JSONSerialization.data(withJSONObject: json)))

        var shortCamera = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var source = try XCTUnwrap(shortCamera["sourceContract"] as? [String: Any])
        var framing = try XCTUnwrap(source["macBaselineFraming"] as? [String: Any])
        var cameras = try XCTUnwrap(framing["cameras"] as? [String: Any])
        var tee = try XCTUnwrap(cameras["tee"] as? [String: Any])
        tee["position"] = [0.0, 1.0]
        cameras["tee"] = tee
        framing["cameras"] = cameras
        source["macBaselineFraming"] = framing
        shortCamera["sourceContract"] = source
        XCTAssertThrowsError(try Native29SourceBaselineContract.decode(
            data: try JSONSerialization.data(withJSONObject: shortCamera)))

        let contract = try Native29SourceBaselineContract.loadBundled()
        XCTAssertThrowsError(try contract.fittedCamera(for: contract.owners[0].id,
                                                       cameraID: "missing",
                                                       boundsRK: [0, 1, 2]))
    }

    func testExternalSealedManifestResolvesActualBoundsLODsAndDependencies() throws {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE"] else {
            if ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_REQUIRE"] == "1" {
                XCTFail("NATIVE29_DIAGNOSTIC_PACKAGE is required for the source baseline manifest join")
            }
            return
        }
        let contract = try Native29SourceBaselineContract.loadBundled()
        let context = try Native29DiagnosticContext.load(rootURL: URL(fileURLWithPath: packagePath, isDirectory: true))
        XCTAssertEqual(contract.validate(manifest: context.source.visualManifest), [])
        XCTAssertEqual(context.diagnosticContractByteCount, Native29SourceBaselineContract.expectedDiagnosticContractBytes)
        XCTAssertEqual(context.diagnosticContractSHA256, Native29SourceBaselineContract.expectedDiagnosticContractSHA256)
        let manifest = context.source.visualManifest
        for profile in ["performance", "balanced", "quality"] {
            let lod = try XCTUnwrap(contract.resolvedLOD(in: manifest, profileID: profile))
            XCTAssertEqual(lod.triangleCount, contract.sourceProof.triangleCount)
            XCTAssertEqual(lod.resourceID,
                           manifest.prototypes.first(where: { $0.id == contract.prototypeID })?.lods.first(where: { $0.id == lod.id })?.resourceID)
        }
        let prototype = try XCTUnwrap(contract.resolvedPrototype(in: manifest))
        XCTAssertTrue(prototype.boundsMinimum.isFinite)
        XCTAssertTrue(prototype.boundsMaximum.isFinite)
    }
}
