// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

/// Focused coverage for the diagnostic-only source identity qualification
/// seam.  The test reads the sealed external package only when the caller
/// explicitly supplies it; it never modifies that package or promotes its
/// source admission state.
final class Native29DiagnosticProfileQualificationTests: XCTestCase {
    func testSealedNativeRowsRemainUnqualifiedUntilSourceProofIsApplied() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let sealed = context.source.visualManifest
        let ridgePrototypeID = "prototype-096c2eddc8f49972"
        let sealedRidge = try XCTUnwrap(sealed.prototypes.first(where: { $0.id == ridgePrototypeID }))
        XCTAssertTrue(sealedRidge.lods.allSatisfy { $0.profileIDs?.isEmpty != false })

        let qualification = try Native29DiagnosticProfileQualification.derive(
            manifest: sealed,
            context: context,
            rootURL: root)

        XCTAssertEqual(qualification.baseManifestSHA256, context.source.visualManifestSHA256)
        XCTAssertEqual(qualification.profileIDs, ["balanced", "performance"])
        XCTAssertTrue(qualification.qualifiedPrototypeIDs.contains(ridgePrototypeID))
        XCTAssertFalse(qualification.identity.isEmpty)
        print("diagnostic qualification rows: qualified=\(qualification.qualifiedPrototypeIDs.count), rejected=\(qualification.rejectedPrototypeIDs.count), reasons=\(qualification.rejectedPrototypeIDs)")

        let derived = try qualification.applying(to: sealed)
        let derivedRidge = try XCTUnwrap(derived.prototypes.first(where: { $0.id == ridgePrototypeID }))
        let native = try XCTUnwrap(derivedRidge.lods.first(where: { $0.id == "native" }))
        XCTAssertEqual(native.profileIDs ?? [], ["quality", "balanced", "performance"])
        XCTAssertEqual(derived.source, sealed.source)
        XCTAssertEqual(derived.physicsScenePath, sealed.physicsScenePath)
        XCTAssertFalse(derived.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted == true)
    }

    func testQualificationDoesNotRelabelWrongSizedTexture() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let manifest = context.source.visualManifest
        let ridgePrototypeID = "prototype-096c2eddc8f49972"
        let ridge = try XCTUnwrap(manifest.prototypes.first(where: { $0.id == ridgePrototypeID }))
        let binding = ridge.lodMaterialBindings["native"] ?? ridge.materialBindings
        let textureID = try XCTUnwrap(binding.values.compactMap { materialID in
            manifest.materials.first(where: { $0.id == materialID })?.mapResourceIDs.values.first
        }.first)
        let originalTexture = try XCTUnwrap(manifest.resources.first(where: { $0.id == textureID }))
        let wrongTexture = RangeBakedResource(
            id: originalTexture.id, kind: originalTexture.kind, path: originalTexture.path,
            sha256: originalTexture.sha256, dependencies: originalTexture.dependencies,
            residencyGroup: originalTexture.residencyGroup,
            estimatedDecodedBytes: originalTexture.estimatedDecodedBytes,
            triangleCount: originalTexture.triangleCount,
            submissionCount: originalTexture.submissionCount,
            width: 2048, height: originalTexture.height, mipLevels: originalTexture.mipLevels,
            uvScale: originalTexture.uvScale, colorSpace: originalTexture.colorSpace,
            semantic: originalTexture.semantic, channels: originalTexture.channels,
            format: originalTexture.format, textureDecode: originalTexture.textureDecode,
            suppliedTextureMips: originalTexture.suppliedTextureMips,
            sourceRampWeightMips: originalTexture.sourceRampWeightMips,
            scalarField: originalTexture.scalarField, turfSpatial: originalTexture.turfSpatial,
            turfOperationFields: originalTexture.turfOperationFields,
            auxiliaryUV0: originalTexture.auxiliaryUV0, roofFrame: originalTexture.roofFrame,
            uvNames: originalTexture.uvNames, attributeContract: originalTexture.attributeContract)
        let mutatedResources = manifest.resources.map { $0.id == textureID ? wrongTexture : $0 }
        let mutated = try RangeBakedAssetManifest(
            schemaVersion: manifest.schemaVersion, sceneID: manifest.sceneID,
            source: manifest.source, nativeToOPSCalibration: manifest.nativeToOPSCalibration,
            visualCoordinateSystem: manifest.visualCoordinateSystem,
            metersPerUnit: manifest.metersPerUnit,
            axisTransformApplied: manifest.axisTransformApplied, resources: mutatedResources,
            materials: manifest.materials, prototypes: manifest.prototypes, cells: manifest.cells,
            globalCellIDs: manifest.globalCellIDs, profiles: manifest.profiles,
            cameraPresets: manifest.cameraPresets, anchorsOPS: manifest.anchorsOPS,
            physicsScenePath: manifest.physicsScenePath, attribution: manifest.attribution,
            lighting: manifest.lighting,
            roleScopedShadowSelection: manifest.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28).validated()

        XCTAssertThrowsError(try Native29DiagnosticProfileQualification.derive(
            manifest: mutated, context: context, rootURL: root))
        let qualification = try Native29DiagnosticProfileQualification.derive(
            manifest: context.source.visualManifest, context: context, rootURL: root)
        XCTAssertThrowsError(try qualification.applying(to: mutated))
    }

    func testForestAliasClosureFollowsFloorPolicyOnly() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let manifest = context.source.visualManifest
        let material = try XCTUnwrap(manifest.materials.first {
            $0.floorField != nil && $0.mapResourceIDs["forestShadowPackedResourceID"] != nil
        })
        let authoredID = try XCTUnwrap(material.mapResourceIDs["forestShadowPackedResourceID"])
        let performanceID = "forest-receiver-shadow-performance-packed-v3"

        XCTAssertTrue(rangeConsumedResourceIDs(for: material).contains(authoredID),
                      "legacy no-policy closure retains authored provenance")
        XCTAssertFalse(rangeConsumedResourceIDs(
            for: material,
            forestShadowPolicy: .init(enabled: false)).contains(authoredID),
                     "disabled optional field must not block conservative rendering")
        XCTAssertTrue(rangeConsumedResourceIDs(
            for: material,
            forestShadowPolicy: .init(enabled: true,
                                      profileID: "performance",
                                      selectedPackedResourceID: performanceID,
                                      qualifiedMaterialIDs: [])).contains(authoredID),
                      "enabled but unqualified receiver retains its authored handle")
        let qualified = rangeConsumedResourceIDs(
            for: material,
            forestShadowPolicy: .init(enabled: true,
                                      profileID: "performance",
                                      selectedPackedResourceID: performanceID,
                                      qualifiedMaterialIDs: [material.id]))
        XCTAssertFalse(qualified.contains(authoredID))
        XCTAssertTrue(qualified.contains(performanceID))

        let unrelatedID = "unrelated-forest-key-payload"
        let unrelated = RangeBakedMaterial(
            id: "unrelated-pbr",
            mode: .pbr,
            mapResourceIDs: ["forestShadowPackedResourceID": unrelatedID])
        XCTAssertTrue(rangeConsumedResourceIDs(
            for: unrelated,
            forestShadowPolicy: .init(enabled: false)).contains(unrelatedID),
                      "reserved key spelling alone must not classify unrelated materials")

        let liveMaterial = try XCTUnwrap(manifest.materials.first {
            $0.floorLive != nil && $0.mapResourceIDs["forestShadowPackedResourceID"] != nil
        })
        let liveAuthoredID = try XCTUnwrap(liveMaterial.mapResourceIDs["forestShadowPackedResourceID"])
        XCTAssertFalse(rangeConsumedResourceIDs(
            for: liveMaterial,
            forestShadowPolicy: .init(enabled: false)).contains(liveAuthoredID),
                      "disabled policy removes the optional packed alias from a live turf receiver")
        let preserved = RangeBakedMaterial(
            id: liveMaterial.id,
            mode: liveMaterial.mode,
            mapResourceIDs: liveMaterial.mapResourceIDs.merging(["activeOtherRole": liveAuthoredID]) { _, new in new },
            floorLive: liveMaterial.floorLive)
        XCTAssertTrue(rangeConsumedResourceIDs(
            for: preserved,
            forestShadowPolicy: .init(enabled: false)).contains(liveAuthoredID),
                      "an ID shared by an active non-forest role must not be dropped")
    }

    func testSharedResourceVerificationFailureRejectsEveryOwner() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let manifest = context.source.visualManifest
        var ownersByResourceID: [String: Set<String>] = [:]
        for prototype in manifest.prototypes {
            guard let lod = prototype.lods.first(where: {
                $0.id == "native" && $0.textureTier == "hero4k" && ($0.profileIDs?.isEmpty ?? true)
            }) else { continue }
            let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
            for materialID in bindings.values {
                guard let material = manifest.materials.first(where: { $0.id == materialID }) else { continue }
                for resourceID in material.mapResourceIDs.values {
                    ownersByResourceID[resourceID, default: []].insert(prototype.id)
                }
            }
        }
        let (sharedResourceID, owners) = try XCTUnwrap(
            ownersByResourceID
                .filter { $0.value.count >= 2 }
                .sorted { lhs, rhs in
                    if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
                    return lhs.key < rhs.key
                }
                .first,
            "fixture must contain a shared material resource")

        var verificationCalls = 0
        let qualification = try Native29DiagnosticProfileQualification.deriveForTesting(
            manifest: manifest,
            context: context,
            rootURL: root,
            verifyResource: { resource, _ in
                if resource.id == sharedResourceID {
                    verificationCalls += 1
                    throw Native29DiagnosticProfileQualification.Error.sourceHashMismatch(resource.id)
                }
            })

        XCTAssertGreaterThanOrEqual(verificationCalls, owners.count,
                                    "a failed shared resource must be retried for each owner")
        for prototypeID in owners {
            XCTAssertTrue(
                qualification.rejectedPrototypeIDs[prototypeID]?.contains(sharedResourceID) == true,
                "shared resource failure must reject owner \(prototypeID), not become a cache hit")
        }
    }

    func testPermitRejectsMissingRequiredModelMapAndRecursiveDependency() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let manifest = context.source.visualManifest
        let permit = Set(context.permit.runtimeResourceIDs)
        let ridge = try XCTUnwrap(manifest.prototypes.first(where: { $0.id == "prototype-096c2eddc8f49972" }))
        let ridgeNative = try XCTUnwrap(ridge.lods.first(where: { $0.id == "native" }))
        let modelID = ridgeNative.resourceID
        let bindings = ridge.lodMaterialBindings[ridgeNative.id] ?? ridge.materialBindings
        let materialIDs = Set(bindings.values)
        let materials = manifest.materials.filter { materialIDs.contains($0.id) }
        let consumed = Set(materials.flatMap { rangeConsumedResourceIDs(for: $0) })
        let mapID = try XCTUnwrap(consumed.first(where: { resourceID in
            manifest.resources.first(where: { $0.id == resourceID })?.kind == .texture
        }))
        let recursiveResource = try XCTUnwrap(manifest.resources.first(where: {
            !$0.dependencies.isEmpty && permit.contains($0.id) && $0.dependencies.allSatisfy(permit.contains)
        }))
        let recursiveDependencyID = try XCTUnwrap(recursiveResource.dependencies.first)

        for missingID in [modelID, mapID, recursiveDependencyID] {
            XCTAssertTrue(permit.contains(missingID), "fixture must permit the required test resource")
            XCTAssertThrowsError(try rangeRequirePermittedResourceIDs(
                Set([missingID]), permittedResourceIDs: permit.subtracting([missingID]))) { error in
                XCTAssertEqual(error as? RangeResidencyPlannerError,
                               .resourceOutsidePermit(missingID))
            }
        }

        let optionalCandidateRow = try XCTUnwrap(manifest.resources
            .compactMap { $0.turfSpatial?.sparseLODResources }
            .flatMap { $0 }
            .first(where: { $0.candidateOnly == true && !permit.contains($0.resourceID) }))
        XCTAssertFalse(context.permit.admits(row: optionalCandidateRow),
                       "candidate-only sparse rows remain provenance-only and are excluded before closure")
        let candidateFixedFans = manifest.prototypes.compactMap { prototype -> (String, String, String)? in
            guard let fan = prototype.fixedFan, fan.status == "candidate",
                  let sourceHero = rangeProfileCompatibleSourceHero(
                      prototype: prototype, profileID: "balanced", textureTier: "hero4k") else {
                return nil
            }
            return (prototype.id, fan.cardModelResourceID, sourceHero.resourceID)
        }
        XCTAssertFalse(candidateFixedFans.isEmpty,
                       "fixture must retain candidate fixed-fan provenance rows")
        for (prototypeID, cardResourceID, sourceHeroResourceID) in candidateFixedFans {
            XCTAssertFalse(permit.contains(cardResourceID),
                           "candidate fixed-fan card for \(prototypeID) is optional provenance, not a permit member")
            XCTAssertTrue(permit.contains(sourceHeroResourceID),
                          "candidate fixed-fan \(prototypeID) must have a permitted profile SourceHero")
        }
        XCTAssertNoThrow(try rangeRequirePermittedResourceIDs([], permittedResourceIDs: permit))
    }

    func testPermitScanPreservesEmptySubsetAndDeterministicMissingIDSemantics() throws {
        XCTAssertNoThrow(try rangeRequirePermittedResourceIDs([], permittedResourceIDs: []))
        XCTAssertNoThrow(try rangeRequirePermittedResourceIDs(
            ["ground", "sky"], permittedResourceIDs: ["ground", "sky", "trees"]))
        XCTAssertThrowsError(try rangeRequirePermittedResourceIDs(
            ["ground"], permittedResourceIDs: [])) { error in
            XCTAssertEqual(error as? RangeResidencyPlannerError,
                           .resourceOutsidePermit("ground"))
        }

        let required: Set<String> = ["zeta", "éclair", "Ωmega", "βeta"]
        let permit: Set<String> = ["zeta"]
        let expected = required.subtracting(permit).sorted().first
        XCTAssertNotNil(expected)
        XCTAssertThrowsError(try rangeRequirePermittedResourceIDs(
            required, permittedResourceIDs: permit)) { error in
            XCTAssertEqual(error as? RangeResidencyPlannerError,
                           .resourceOutsidePermit(try! XCTUnwrap(expected)))
        }

        let largePermit = Set((0..<4096).map { "permitted-\($0)" })
        let asymmetricRequired: Set<String> = ["permitted-2048", "required-z", "required-a"]
        XCTAssertThrowsError(try rangeRequirePermittedResourceIDs(
            asymmetricRequired, permittedResourceIDs: largePermit)) { error in
            XCTAssertEqual(error as? RangeResidencyPlannerError,
                           .resourceOutsidePermit("required-a"))
        }
    }

    func testFixedFanAdmissionPredicatePreservesAdmittedFansAndDeniesPendingCandidates() throws {
        XCTAssertTrue(rangeFixedFanIsAdmitted(status: "admitted", allowCandidateFixedFan: false))
        XCTAssertTrue(rangeFixedFanIsAdmitted(status: "ADMITTED", allowCandidateFixedFan: false))
        XCTAssertFalse(rangeFixedFanIsAdmitted(status: "candidate", allowCandidateFixedFan: false))
        XCTAssertTrue(rangeFixedFanIsAdmitted(status: "candidate", allowCandidateFixedFan: true))
        XCTAssertFalse(rangeFixedFanIsAdmitted(status: "pending", allowCandidateFixedFan: true))

        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let context = try Native29DiagnosticContext.load(rootURL: URL(fileURLWithPath: package, isDirectory: true))
        let sealedFanStatuses = context.source.visualManifest.prototypes.compactMap { $0.fixedFan?.status }.sorted()
        XCTAssertEqual(sealedFanStatuses, ["candidate", "candidate"],
                       "sealed package fan rows must remain candidate-only provenance")
        XCTAssertTrue(sealedFanStatuses.allSatisfy {
            !rangeFixedFanIsAdmitted(status: $0, allowCandidateFixedFan: false)
        })
    }

    func testQualifiedManifestRunsActualPerformanceAndBalancedPlanner() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        XCTAssertEqual(context.source.visualManifestSHA256, "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b")
        XCTAssertEqual(context.source.physicsSHA256, "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df")
        XCTAssertTrue(context.permit.diagnosticOnly)
        XCTAssertEqual(context.permit.productionAdmission, "BLOCKED")
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 918)
        let composed = try RangeNativeCameraComposition.applying(
            native: context.source.sceneManifest, to: context.source.visualManifest).validated()
        let qualification = try Native29DiagnosticProfileQualification.derive(
            manifest: context.source.visualManifest, context: context, rootURL: root)
        let manifest = try qualification.applying(to: composed)
        let ridgePrototypeID = "prototype-096c2eddc8f49972"
        let ridgePrototype = try XCTUnwrap(manifest.prototypes.first(where: { $0.id == ridgePrototypeID }))
        let ridgeNative = try XCTUnwrap(ridgePrototype.lods.first(where: { $0.id == "native" }))
        XCTAssertEqual(ridgeNative.profileIDs ?? [], ["quality", "balanced", "performance"],
                       "diagnostic P/B IDs must add to, not replace, Quality")
        let golfPrototype = try XCTUnwrap(manifest.prototypes.first(where: { $0.id == "prototype-b837b360a7eccbfe" }))
        let golfNative = try XCTUnwrap(golfPrototype.lods.first(where: { $0.id == "native" }))
        XCTAssertEqual(golfNative.profileIDs ?? [], ["quality", "balanced"],
                       "the unchanged 2K golf-club source envelope must not be relabeled Performance")
        let target = try XCTUnwrap(context.source.sceneManifest.targets.first)
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let manifestResourceIDs = Set(manifest.resources.map(\.id))
        let permitResourceIDs = Set(context.permit.runtimeResourceIDs)

        for (camera, cameraName) in [(RangeSimulationCamera.tee, "tee"), (.overhead, "overhead")] {
            let samples = try RangeCameraPathBuilder.samples(
                playback: nil, target: target, scene: context.source.sceneManifest,
                assets: manifest, camera: camera, viewport: viewport)
            for profileID in Native29DiagnosticProfileQualification.profileIDs {
                var planner = try RangeResidencyPlanner(
                    assets: manifest,
                    profileQualificationIdentity: qualification.identity,
                    permittedResourceIDs: permitResourceIDs)
                let planningStart = Date().timeIntervalSinceReferenceDate
                do {
                    let decision = try planner.update(
                        samples: samples, currentTimeSeconds: 0, profileID: profileID,
                        residentResourceIDs: [], nowSeconds: 0,
                        allowCandidateFixedFan: false,
                        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy(enabled: false),
                        roleScopedShadowSelection: manifest.roleScopedShadowSelection,
                        usesVerifiedChildPartitions: false)
                    let planningElapsedMilliseconds =
                        (Date().timeIntervalSinceReferenceDate - planningStart) * 1_000
                    if profileID == "performance" {
                        XCTFail("\(cameraName)/performance must remain unavailable when an unchanged source row only proves Balanced")
                        continue
                    }
                    XCTAssertEqual(decision.profileQualificationIdentity, qualification.identity)
                    XCTAssertGreaterThan(decision.requiredResourceIDs.count, 0,
                                         "\(cameraName)/\(profileID) must select a real closure")
                    XCTAssertTrue(decision.requiredResourceIDs.isSubset(of: manifestResourceIDs))
                    XCTAssertTrue(decision.admissionResourceIDs.isSubset(of: manifestResourceIDs))
                    let outsidePermit = decision.requiredResourceIDs.union(decision.admissionResourceIDs).subtracting(permitResourceIDs)
                    if !outsidePermit.isEmpty {
                        print("\(cameraName)/\(profileID) outside-permit=\(outsidePermit.sorted())")
                    }
                    XCTAssertTrue(decision.requiredResourceIDs.isSubset(of: permitResourceIDs),
                                  "\(cameraName)/\(profileID) required closure must stay inside the permit")
                    XCTAssertTrue(decision.admissionResourceIDs.isSubset(of: permitResourceIDs),
                                  "\(cameraName)/\(profileID) admission closure must stay inside the permit")
                    XCTAssertTrue(decision.admittedResourceIDs.contains(ridgeNative.resourceID),
                                  "\(cameraName)/\(profileID) must lease the original grove native model")
                    XCTAssertEqual(decision.selectedLODByPrototype[ridgePrototypeID], "native",
                                   "\(cameraName)/\(profileID) must select the original grove native LOD")
                    let selectedGeometry = decision.selectedLODByPrototype.compactMap { prototypeID, lodID -> (Int, Int)? in
                        guard let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }),
                              let lod = prototype.lods.first(where: { $0.id == lodID }),
                              let resource = manifest.resources.first(where: { $0.id == lod.resourceID }) else { return nil }
                        return (lod.triangleCount, resource.submissionCount)
                    }
                    let decodedBytes = decision.estimatedDecodedBytesByResource.values.reduce(0, +)
                    let selectedTriangles = selectedGeometry.reduce(0) { $0 + $1.0 }
                    let selectedSubmissions = selectedGeometry.reduce(0) { $0 + $1.1 }
                    print("\(cameraName)/\(profileID) plan: elapsedMs=\(String(format: "%.1f", planningElapsedMilliseconds)), required=\(decision.requiredResourceIDs.count), admission=\(decision.admissionResourceIDs.count), decodedBytes=\(decodedBytes), estimatedRequiredBytes=\(decision.estimatedRequiredBytes), selectedLODs=\(decision.selectedLODByPrototype.count), triangles=\(selectedTriangles), submissions=\(selectedSubmissions), maxLoads=\(decision.maxConcurrentLoads), warmCache=\(decision.warmCacheLimitBytes)")
                    XCTAssertGreaterThan(selectedGeometry.reduce(0) { $0 + $1.0 }, 0,
                                         "\(cameraName)/\(profileID) must forecast selected triangles")
                    XCTAssertGreaterThan(selectedGeometry.reduce(0) { $0 + $1.1 }, 0,
                                         "\(cameraName)/\(profileID) must forecast selected draw submissions")
                    XCTAssertGreaterThan(decision.estimatedRequiredBytes, 0,
                                         "\(cameraName)/\(profileID) must report a positive required cost")
                    XCTAssertGreaterThan(decision.estimatedDecodedBytesByResource.values.reduce(0, +), 0,
                                         "\(cameraName)/\(profileID) must report decoded resource cost")
                    let profile = try XCTUnwrap(manifest.profiles.first(where: { $0.id == profileID }))
                    XCTAssertGreaterThan(profile.maxConcurrentHeavyLoads, 0)
                    XCTAssertGreaterThan(profile.warmCacheLimitBytes, 0)
                } catch {
                    let planningElapsedMilliseconds =
                        (Date().timeIntervalSinceReferenceDate - planningStart) * 1_000
                    if profileID == "performance" {
                        guard case RangeResidencyPlannerError.noCompatibleSourceHero("obj-golfbag-user-golf-clubs-2163") = error else {
                            XCTFail("\(cameraName)/performance failed with unexpected error: \(error)")
                            continue
                        }
                        print("\(cameraName)/performance unavailable: elapsedMs=\(String(format: "%.1f", planningElapsedMilliseconds)), exact unchanged 2K source row \(error)")
                    } else {
                        XCTFail("\(cameraName)/\(profileID) qualified planner failed: \(error); rejected=\(qualification.rejectedPrototypeIDs.count)")
                    }
                }
            }
        }
    }

    func testQualityPlannerProvidesExplicitFallbackCostWhenPBIsBlocked() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("NATIVE29_V72_PACKAGE not supplied")
        }
        let root = URL(fileURLWithPath: package, isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: root)
        let composed = try RangeNativeCameraComposition.applying(
            native: context.source.sceneManifest, to: context.source.visualManifest).validated()
        let qualification = try Native29DiagnosticProfileQualification.derive(
            manifest: context.source.visualManifest, context: context, rootURL: root)
        let manifest = try qualification.applying(to: composed)
        let target = try XCTUnwrap(context.source.sceneManifest.targets.first)
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let samples = try RangeCameraPathBuilder.samples(
            playback: nil, target: target, scene: context.source.sceneManifest,
            assets: manifest, camera: .tee, viewport: viewport)
        var planner = try RangeResidencyPlanner(
            assets: manifest, profileQualificationIdentity: qualification.identity)
        let decision = try planner.update(
            samples: samples, currentTimeSeconds: 0, profileID: "quality",
            residentResourceIDs: [], nowSeconds: 0,
            allowCandidateFixedFan: false,
            forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy(enabled: false),
            roleScopedShadowSelection: manifest.roleScopedShadowSelection,
            usesVerifiedChildPartitions: false)
        let decodedBytes = decision.estimatedDecodedBytesByResource.values.reduce(0, +)
        let triangles = decision.selectedLODByPrototype.compactMap { prototypeID, lodID -> Int? in
            guard let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }),
                  let lod = prototype.lods.first(where: { $0.id == lodID }) else { return nil }
            return lod.triangleCount
        }.reduce(0, +)
        print("quality fallback planner: resources=\(decision.requiredResourceIDs.count), admission=\(decision.admissionResourceIDs.count), decodedBytes=\(decodedBytes), selectedTriangles=\(triangles), selectedLODs=\(decision.selectedLODByPrototype.count), maxLoads=\(decision.maxConcurrentLoads), warmCache=\(decision.warmCacheLimitBytes)")
        XCTAssertGreaterThan(decision.requiredResourceIDs.count, 0)
        XCTAssertGreaterThan(decodedBytes, 0)
        XCTAssertGreaterThanOrEqual(triangles, 0)
    }
}
#endif
