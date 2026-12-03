// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

/// Isolated exact-R3 diagnostic recipe, never installed in the runtime catalog.
final class Native29GrassCandidateTests: XCTestCase {
    private let prototypeID = "prototype-c5511c5ec40bd8fc"
    private let ownerID = "obj-coastalbunchgrass-010-0586"
    private func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return try encoder.encode(value)
    }
    private func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoded(value)) }
    private func expectedPrototype() -> RangeBakedPrototype {
        RangeBakedPrototype(id: prototypeID, category: "static",
            lods: [.init(id: "native", resourceID: "model-prototype-c5511c5ec40bd8fc", triangleCount: 22, textureTier: "hero4k")],
            materialBindings: ["slot0": "mat-coastal-bunchgrass-0027"],
            lodMaterialBindings: ["native": ["slot0": "mat-coastal-bunchgrass-0027"]],
            boundsMinimum: .init(x: -0.41139984130859375, y: 0.017999999225139618, z: -0.313385009765625),
            boundsMaximum: .init(x: 0.44382476806640625, y: 0.8977862596511841, z: 0.377532958984375))
    }
    private func candidatePrototype(_ original: RangeBakedPrototype) throws -> RangeBakedPrototype {
        guard original == expectedPrototype() else { throw NSError(domain: "R3ExactPrototypeMismatch", code: 1) }
        var json = try XCTUnwrap(try object(original) as? [String: Any])
        var lods = try XCTUnwrap(json["lods"] as? [[String: Any]])
        lods[0]["profileIDs"] = ["balanced", "performance", "quality"]
        json["lods"] = lods
        return try JSONDecoder().decode(RangeBakedPrototype.self, from: JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }
    private func replacing(_ m: RangeBakedAssetManifest, prototypes: [RangeBakedPrototype]) -> RangeBakedAssetManifest {
        RangeBakedAssetManifest(schemaVersion: m.schemaVersion, sceneID: m.sceneID, source: m.source,
            nativeToOPSCalibration: m.nativeToOPSCalibration, visualCoordinateSystem: m.visualCoordinateSystem,
            metersPerUnit: m.metersPerUnit, axisTransformApplied: m.axisTransformApplied, resources: m.resources,
            materials: m.materials, prototypes: prototypes, cells: m.cells, globalCellIDs: m.globalCellIDs,
            profiles: m.profiles, cameraPresets: m.cameraPresets, anchorsOPS: m.anchorsOPS, physicsScenePath: m.physicsScenePath,
            attribution: m.attribution, lighting: m.lighting, roleScopedShadowSelection: m.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: m.wholeCandidateReconciliationV28)
    }
    func testExactCandidateRecipeRejectsModifiedPrototypeAndPreservesQuality() throws {
        let baseline = expectedPrototype(), candidate = try candidatePrototype(baseline)
        XCTAssertNil(baseline.lods[0].profileIDs)
        XCTAssertEqual(candidate.lods[0].profileIDs, ["balanced", "performance", "quality"])
        XCTAssertThrowsError(try candidatePrototype(candidate), "Already modified input is not the pinned sealed prototype")
        for (key, value) in [("id", "wrong" as Any), ("category", "wrong" as Any), ("materialBindings", ["slot0": "wrong"] as Any)] {
            var json = try XCTUnwrap(try object(baseline) as? [String: Any]); json[key] = value
            let modified = try JSONDecoder().decode(RangeBakedPrototype.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertThrowsError(try candidatePrototype(modified))
        }
    }
    func testSealedR3CompatibilityUsingActualChooser() throws {
        let env = ProcessInfo.processInfo.environment
        guard let package = env["NATIVE29_V72_PACKAGE"], let intake = env["NATIVE29_GRASS_R3_ROOT"],
              let output = env["NATIVE29_GRASS_R3_OUTPUT"] else { throw XCTSkip("Exact R3 diagnostic inputs/output not supplied") }
        let contextURL = URL(fileURLWithPath: intake).appendingPathComponent("GRASS_DIAGNOSTIC_PROPOSAL_CONTEXT_R3.json")
        let bytes = try Data(contentsOf: contextURL)
        XCTAssertEqual(hash(bytes), "51c457d90302129b62675e16fca65256646ff53eafc98dda68748a6eeab54a3a")
        guard hash(bytes) == "51c457d90302129b62675e16fca65256646ff53eafc98dda68748a6eeab54a3a" else { return XCTFail("Unverified R3 context") }
        let source = try Native29RangeSourceContext.load(rootURL: URL(fileURLWithPath: package))
        guard source.visualManifestSHA256 == "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b" else { return XCTFail("Unverified base manifest") }
        let manifest = try RangeNativeCameraComposition.applying(native: source.sceneManifest, to: source.visualManifest).validated()
        let index = try XCTUnwrap(manifest.prototypes.firstIndex { $0.id == prototypeID }); XCTAssertEqual(index, 236)
        let baselinePrototype = manifest.prototypes[index], proposedPrototype = try candidatePrototype(baselinePrototype)
        let model = try XCTUnwrap(manifest.resources.first { $0.id == baselinePrototype.lods[0].resourceID })
        XCTAssertEqual(model.sha256, "198ea4c2b398d82252e80587408f0b910c995a5fa47a939a5d0ad18447e8eec9")
        let contextObject = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let slot = try XCTUnwrap(contextObject["expectedMaterialSlot"] as? [String: Any])
        let expectedMaterial = try JSONDecoder().decode(RangeBakedMaterial.self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(slot["material"])))
        XCTAssertEqual(manifest.materials.first { $0.id == expectedMaterial.id }, expectedMaterial)
        XCTAssertNil(expectedMaterial.doubleSided)
        let owner = try XCTUnwrap(manifest.cells[807].instances.first); XCTAssertEqual(owner.id, ownerID)
        XCTAssertEqual(Array(owner.transformColumnMajor[12...14]), [123.58684539794922, 1.2707420587539673, -263.25341796875])
        let descriptor = try XCTUnwrap(manifest.roleScopedShadowSelection)
        XCTAssertFalse(descriptor.matchedForestInstanceIDs.contains(ownerID)); XCTAssertFalse(descriptor.fieldGroundInstanceIDs.contains(ownerID))
        XCTAssertFalse(descriptor.fieldCoveredSourceCasterInstanceIDs?.contains(ownerID) ?? false)
        var prototypes = manifest.prototypes; prototypes[index] = proposedPrototype
        let candidate = try replacing(manifest, prototypes: prototypes).validated()
        XCTAssertEqual(replacing(candidate, prototypes: manifest.prototypes), manifest, "All decoded fields other than exact prototype must be equal")
        let originalJSON = try XCTUnwrap(try object(baselinePrototype) as? [String: Any])
        var candidateJSON = try XCTUnwrap(try object(proposedPrototype) as? [String: Any])
        var candidateLODs = try XCTUnwrap(candidateJSON["lods"] as? [[String: Any]])
        candidateLODs[0].removeValue(forKey: "profileIDs"); candidateJSON["lods"] = candidateLODs
        XCTAssertTrue(NSDictionary(dictionary: originalJSON).isEqual(to: candidateJSON))
        let recipe: [String: Any] = ["baseManifestSHA256": source.visualManifestSHA256,
            "R3ContextSHA256": hash(bytes), "path": "/prototypes/236/lods/0/profileIDs", "value": ["balanced", "performance", "quality"],
            "candidatePrototype": try object(proposedPrototype)]
        let recipeData = try JSONSerialization.data(withJSONObject: recipe, options: [.sortedKeys])
        let target = try XCTUnwrap(source.sceneManifest.targets.first { $0.flagColor == .red })
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let policy = RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        var cases: [[String: Any]] = []
        for (camera, cameraName) in [(RangeSimulationCamera.tee, "tee"), (.overhead, "overhead")] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: source.sceneManifest, assets: manifest, camera: camera, viewport: viewport)
            XCTAssertEqual(samples.count, 1)
            for profile in ["performance", "balanced", "quality"] {
                let request = "R3|\(cameraName)|\(profile)|red|874x402@3|time0"
                func replay(_ assets: RangeBakedAssetManifest) throws -> (RangeLODDiagnosticReplay, [RangeLODDiagnosticObservation]) {
                    var planner = try RangeResidencyPlanner(assets: assets); let rows = RangeLODObservationTests.Recorder()
                    planner.lodDiagnosticRequestID = request; planner.lodDiagnosticObserver = { rows.append($0) }
                    let coverage = try planner.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0,
                        profileID: profile, allowCandidateFixedFan: false, forestShadowPolicy: policy, roleScopedShadowSelection: descriptor)
                    return (coverage, rows.rows)
                }
                let (before, beforeRows) = try replay(manifest), (after, afterRows) = try replay(candidate)
                XCTAssertEqual(before.expectedOwnerCount, after.expectedOwnerCount); XCTAssertEqual(before.resourceCellIDs, after.resourceCellIDs)
                XCTAssertEqual(before.visitedOwnerCount, after.visitedOwnerCount); XCTAssertEqual(before.cullFilteredOwnerCount, after.cullFilteredOwnerCount)
                let unaffectedBefore = beforeRows.filter { $0.prototypeID != prototypeID }.sorted { $0.instanceID < $1.instanceID }
                let unaffectedAfter = afterRows.filter { $0.prototypeID != prototypeID }.sorted { $0.instanceID < $1.instanceID }
                XCTAssertEqual(unaffectedBefore, unaffectedAfter, "All unrelated real chooser fields and errors must be identical")
                let affectedBefore = beforeRows.filter { $0.prototypeID == prototypeID }.sorted { $0.instanceID < $1.instanceID }
                let affectedAfter = afterRows.filter { $0.prototypeID == prototypeID }.sorted { $0.instanceID < $1.instanceID }
                XCTAssertFalse(affectedBefore.isEmpty); XCTAssertEqual(affectedBefore.map(\.instanceID), affectedAfter.map(\.instanceID))
                for row in affectedBefore {
                    if profile == "quality" { XCTAssertEqual(row.selectedLOD?.resourceID, model.id); XCTAssertNil(row.error) }
                    else { XCTAssertEqual(row.error, "noCompatibleSourceHero(\"\(row.instanceID)\")") }
                }
                for row in affectedAfter { XCTAssertEqual(row.selectedLOD?.resourceID, model.id); XCTAssertEqual(row.selectedLOD?.triangleCount, 22); XCTAssertNil(row.error); XCTAssertFalse(row.forceSourceHero, "Exact grass uses ordinary projected selection in this request") }
                XCTAssertEqual(after.errorCount, before.errorCount - (profile == "quality" ? 0 : affectedBefore.count))
                if profile != "quality" { XCTAssertGreaterThan(after.errorCount, 0, "Independent P/B geometry failures remain") }
                else { XCTAssertEqual(after.errorCount, before.errorCount, "Quality replay keeps its observed baseline result; no full-plan claim") }
                let ownerBefore = try XCTUnwrap(beforeRows.first { $0.instanceID == ownerID }), ownerAfter = try XCTUnwrap(afterRows.first { $0.instanceID == ownerID })
                cases.append(["requestID": request, "camera": cameraName, "profileID": profile,
                    "expectedCurrentOwnerCount": before.expectedOwnerCount, "visitedCount": before.visitedOwnerCount,
                    "outsideRequestNotVisitedCount": before.manifestOwnerCount-before.expectedOwnerCount,
                    "cullFilteredCount": before.cullFilteredOwnerCount, "baselineErrorCount": before.errorCount, "candidateErrorCount": after.errorCount,
                    "exactOwnerBaseline": try object(ownerBefore), "exactOwnerCandidate": try object(ownerAfter),
                    "affectedPrototypeBaseline": try object(affectedBefore), "affectedPrototypeCandidate": try object(affectedAfter),
                    "unaffectedObservationCount": unaffectedBefore.count, "unaffectedObservationsExactEqual": true,
                    "unaffectedObservationSHA256": hash(try encoded(unaffectedBefore)),
                    "exactOwnerRole": try object(XCTUnwrap(after.owners.first { $0.instanceID == ownerID }))])
            }
        }
        let report: [String: Any] = ["schema": "Native29.R3IsolatedCompatibility.v1", "candidateRecipe": recipe,
            "candidateRecipeSHA256": hash(recipeData), "candidateHashScope": "Canonical JSON diagnostic overlay recipe plus exact candidate prototype; not a rewritten full manifest",
            "physicsSHA256": source.physicsSHA256, "geometrySourceSHA256": source.identity.geometrySourceSHA256, "cameraSourceSHA256": source.identity.cameraSourceSHA256,
            "targetID": target.id, "forestShadowEnabled": false, "optimizedRoleScopePresent": false,
            "scope": "Static current resource-cell request replay only. No movement/prefetch transaction; ordinary conservative role policy with actual forceSourceHero=false for grass, no visible/SunA/SunB membership proof. All other chooser observations preserved exactly.",
            "sourceOwner": try object(owner), "sourceMaterial": try object(expectedMaterial), "cases": cases,
            "sealedBytesModified": false, "productionAdmission": false, "profileAppearanceQualified": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}

extension Native29GrassCandidateTests {
    private func exactDiagnosticTarget(_ id: String, in targets: [RangeTarget]) throws -> RangeTarget {
        let matches = targets.filter { $0.id == id }
        guard matches.count == 1 else { throw NSError(domain: "ExactDiagnosticTargetID", code: 1) }
        return matches[0]
    }

    func testExplicitDiagnosticTargetRejectsUnknownAndAmbiguousIDs() throws {
        let targets = RangeSceneManifest.privateCourseDrivingRange.targets
        let target = try exactDiagnosticTarget("target.blue.200", in: targets)
        XCTAssertEqual(target.flagColor, .blue); XCTAssertEqual(target.nominalDistanceYards, 200)
        XCTAssertThrowsError(try exactDiagnosticTarget("blue", in: targets))
        XCTAssertThrowsError(try exactDiagnosticTarget("unknown", in: targets))
        XCTAssertThrowsError(try exactDiagnosticTarget(target.id, in: [target, target]))
    }

    func testSealedBlue200StaticChooserObservations() throws {
        let env = ProcessInfo.processInfo.environment
        guard let package = env["NATIVE29_V72_PACKAGE"], let intake = env["NATIVE29_GRASS_R3_ROOT"],
              let output = env["NATIVE29_BLUE200_OUTPUT"] else { throw XCTSkip("Explicit sealed blue diagnostic inputs/output not supplied") }
        let contextData = try Data(contentsOf: URL(fileURLWithPath: intake).appendingPathComponent("GRASS_DIAGNOSTIC_PROPOSAL_CONTEXT_R3.json"))
        guard hash(contextData) == "51c457d90302129b62675e16fca65256646ff53eafc98dda68748a6eeab54a3a" else { return XCTFail("R3 identity mismatch") }
        let source = try Native29RangeSourceContext.load(rootURL: URL(fileURLWithPath: package))
        guard source.visualManifestSHA256 == "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b" else { return XCTFail("Base manifest identity mismatch") }
        let target = try exactDiagnosticTarget("blue", in: source.sceneManifest.targets)
        XCTAssertEqual(target.flagColor, .blue); XCTAssertEqual(target.nominalDistanceYards, 200)
        XCTAssertEqual(target.flagPositionMeters.x, 180.81089782714844); XCTAssertEqual(target.flagPositionMeters.y, 27.43199920654297)
        XCTAssertThrowsError(try exactDiagnosticTarget("target.blue.200", in: source.sceneManifest.targets))
        XCTAssertThrowsError(try exactDiagnosticTarget("unknown", in: source.sceneManifest.targets))
        let proceduralTarget = try exactDiagnosticTarget("target.blue.200", in: RangeSceneManifest.privateCourseDrivingRange.targets)
        // Retain the historical pre-fix replacement expression used by the
        // immutable blue checkpoint. This is not the current model policy or
        // an observed phone lifecycle; outer UI also has migration paths.
        let currentReplacement = source.sceneManifest.targets.first { $0.id == proceduralTarget.id } ?? source.sceneManifest.targets.first
        XCTAssertEqual(currentReplacement?.id, "red")
        let manifest = try RangeNativeCameraComposition.applying(native: source.sceneManifest, to: source.visualManifest).validated()
        let index = try XCTUnwrap(manifest.prototypes.firstIndex { $0.id == prototypeID }); XCTAssertEqual(index, 236)
        let proposed = try candidatePrototype(manifest.prototypes[index]); var prototypes = manifest.prototypes; prototypes[index] = proposed
        let candidate = try replacing(manifest, prototypes: prototypes).validated()
        XCTAssertEqual(replacing(candidate, prototypes: manifest.prototypes), manifest)
        let recipe: [String: Any] = ["baseManifestSHA256": source.visualManifestSHA256, "R3ContextSHA256": hash(contextData),
            "path": "/prototypes/236/lods/0/profileIDs", "value": ["balanced", "performance", "quality"], "candidatePrototype": try object(proposed)]
        let recipeHash = hash(try JSONSerialization.data(withJSONObject: recipe, options: [.sortedKeys]))
        XCTAssertEqual(recipeHash, "ede95c8007a7b35e0e8ef573079ca0f38424426d504e41b8d726a47e293b64f4")
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        let policy = RangeEffectiveForestShadowMaterialPolicy(enabled: false), descriptor = manifest.roleScopedShadowSelection
        let namedFamilies: Set<String> = [prototypeID, "gn-prototype-234f12cdf0ad0fee"]
        var compatibleCatalog: [String: Any] = [:], selectedCatalog: [String: Any] = [:]
        let columns = ["instanceID", "prototypeID", "forceSourceHero", "sampleTimeSeconds", "compatibleLODsSHA256", "branchReason", "projectionState", "rawProjectedPixels", "cappedProjectedPixels", "baseBandIndex", "selectedBandIndex", "selectedLODSHA256", "error"]
        func compactRows(_ rows: [RangeLODDiagnosticObservation]) throws -> [[Any]] {
            try rows.sorted { $0.instanceID < $1.instanceID }.map { row in
                var dictionary = try XCTUnwrap(try object(row) as? [String: Any])
                let compatibleHash = hash(try encoded(row.compatibleLODs)); compatibleCatalog[compatibleHash] = try object(row.compatibleLODs)
                dictionary["compatibleLODsSHA256"] = compatibleHash
                if let selected = row.selectedLOD {
                    let selectedHash = hash(try encoded(selected)); selectedCatalog[selectedHash] = try object(selected); dictionary["selectedLODSHA256"] = selectedHash
                } else { dictionary["selectedLODSHA256"] = NSNull() }
                return columns.map { dictionary[$0] ?? NSNull() }
            }
        }
        var cases: [[String: Any]] = []
        for (camera, cameraName) in [(RangeSimulationCamera.tee, "tee"), (.overhead, "overhead")] {
            // Explicit native blue feeds the real request builder, not a label
            // applied to a cached red sample.
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: target, scene: source.sceneManifest, assets: manifest, camera: camera, viewport: viewport)
            XCTAssertEqual(samples.count, 1)
            let sample = try XCTUnwrap(samples.first)
            let cameraRecord: [String: Any] = ["timeSeconds": sample.timeSeconds,
                "positionRealityKit": [sample.positionRealityKit.x, sample.positionRealityKit.y, sample.positionRealityKit.z],
                "lookAtRealityKit": [sample.lookAtRealityKit.x, sample.lookAtRealityKit.y, sample.lookAtRealityKit.z],
                "upRealityKit": [sample.upRealityKit.x, sample.upRealityKit.y, sample.upRealityKit.z],
                "verticalFOVDegrees": sample.verticalFOVDegrees, "aspect": sample.aspect, "nearMeters": sample.nearMeters,
                "farMeters": sample.farMeters, "viewportHeightPixels": sample.viewportHeightPixels,
                "cellIDs": sample.cellIDs.sorted(), "lightBucketID": sample.lightBucketID as Any? ?? NSNull(),
                "contextAuthority": sample.contextAuthority?.rawValue as Any? ?? NSNull()]
            for profile in ["performance", "balanced"] {
                let request = "explicit-native-blue200|\(cameraName)|\(profile)|target=\(target.id)|874x402@3|time0"
                func replay(_ assets: RangeBakedAssetManifest) throws -> (RangeLODDiagnosticReplay, [RangeLODDiagnosticObservation]) {
                    var planner = try RangeResidencyPlanner(assets: assets); let rows = RangeLODObservationTests.Recorder()
                    planner.lodDiagnosticRequestID = request; planner.lodDiagnosticObserver = { rows.append($0) }
                    let result = try planner.diagnosticReplayCurrentOwners(samples: samples, currentTimeSeconds: 0,
                        profileID: profile, allowCandidateFixedFan: false, forestShadowPolicy: policy, roleScopedShadowSelection: descriptor)
                    XCTAssertEqual(result.expectedOwnerCount, result.visitedOwnerCount + result.cullFilteredOwnerCount + result.missingPrototypeCount)
                    XCTAssertEqual(result.visitedOwnerCount, rows.rows.count); XCTAssertEqual(result.errorCount, rows.rows.filter { $0.error != nil }.count)
                    XCTAssertTrue(result.owners.allSatisfy { $0.roleScopeIdentity == nil && $0.visibleInRoleScope == nil && $0.sunAInRoleScope == nil && $0.sunBInRoleScope == nil })
                    return (result, rows.rows)
                }
                let (before, beforeRows) = try replay(manifest), (after, afterRows) = try replay(candidate)
                let unaffectedBefore = beforeRows.filter { $0.prototypeID != prototypeID }.sorted { $0.instanceID < $1.instanceID }
                let unaffectedAfter = afterRows.filter { $0.prototypeID != prototypeID }.sorted { $0.instanceID < $1.instanceID }
                XCTAssertEqual(unaffectedBefore, unaffectedAfter)
                XCTAssertEqual(before.resourceCellIDs, after.resourceCellIDs); XCTAssertEqual(before.visitedOwnerCount, after.visitedOwnerCount)
                let grassBefore = try XCTUnwrap(beforeRows.first { $0.instanceID == ownerID }), grassAfter = try XCTUnwrap(afterRows.first { $0.instanceID == ownerID })
                XCTAssertEqual(grassBefore.error, "noCompatibleSourceHero(\"\(ownerID)\")")
                XCTAssertNil(grassAfter.error); XCTAssertEqual(grassAfter.selectedLOD?.resourceID, "model-prototype-c5511c5ec40bd8fc")
                XCTAssertFalse(grassBefore.forceSourceHero); XCTAssertFalse(grassAfter.forceSourceHero)
                XCTAssertEqual(before.errorCount-after.errorCount, 1)
                func observation(_ assets: RangeBakedAssetManifest, coverage: RangeLODDiagnosticReplay, rows: [RangeLODDiagnosticObservation]) throws -> [String: Any] {
                    var ordinary = try RangeResidencyPlanner(assets: assets); let prefix = RangeLODObservationTests.Recorder()
                    ordinary.lodDiagnosticRequestID = request; ordinary.lodDiagnosticObserver = { prefix.append($0) }
                    var productionError: String?
                    do {
                        _ = try ordinary.update(samples: samples, currentTimeSeconds: 0, profileID: profile, residentResourceIDs: [], nowSeconds: 0,
                            allowCandidateFixedFan: false, additionalRequiredResourceIDs: [], forestShadowPolicy: policy,
                            roleScopedShadowSelection: descriptor, usesVerifiedChildPartitions: false)
                        XCTFail("Incomplete P/B production plan must retain failure")
                    } catch { productionError = String(describing: error) }
                    XCTAssertTrue(productionError?.hasPrefix("noCompatibleSourceHero(") == true)
                    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.instanceID, $0) })
                    for item in prefix.rows { XCTAssertEqual(byID[item.instanceID], item, "Every production-prefix field must match actual diagnostic replay") }
                    var familyCounts: [String: Int] = [:]
                    let errors = rows.filter { $0.error != nil }.sorted { $0.instanceID < $1.instanceID }
                    for item in errors { familyCounts[item.prototypeID, default: 0] += 1 }
                    let failureRows: [[Any]] = errors.map { [$0.instanceID, $0.prototypeID, $0.error!, $0.forceSourceHero, $0.branchReason] }
                    var namedCoverage: [String: Any] = [:]
                    for family in namedFamilies {
                        let manifestOwners = manifest.cells.flatMap(\.instances).filter { $0.prototypeID == family }.count
                        let ownerRows = coverage.owners.filter { $0.prototypeID == family }
                        let visited = rows.filter { $0.prototypeID == family }.count
                        namedCoverage[family] = ["manifestOwners": manifestOwners, "ownersInsideRequest": ownerRows.count,
                            "visitedOwners": visited, "outsideRequestNotVisited": manifestOwners-ownerRows.count,
                            "statuses": Dictionary(grouping: ownerRows, by: \.selectionStatus).mapValues(\.count)]
                    }
                    return ["productionPrefix": ["complete": false, "status": "failure", "error": productionError as Any? ?? NSNull(),
                            "ordering": "Unordered Set iteration prefix, not whole-request coverage", "allFieldsEqualMatchingReplay": true,
                            "observations": try object(prefix.rows)],
                        "replay": ["manifestOwnerCount": coverage.manifestOwnerCount, "expectedCurrentOwnerCount": coverage.expectedOwnerCount,
                            "visitedOwnerCount": coverage.visitedOwnerCount, "cullFilteredOwnerCount": coverage.cullFilteredOwnerCount,
                            "missingPrototypeCount": coverage.missingPrototypeCount, "outsideRequestNotVisitedCount": coverage.manifestOwnerCount-coverage.expectedOwnerCount,
                            "resourceCellCount": coverage.resourceCellIDs.count, "resourceCellIDsSHA256": hash(try encoded(coverage.resourceCellIDs)),
                            "errorCount": coverage.errorCount, "failureCountByPrototype": familyCounts,
                            "failureColumns": ["instanceID", "prototypeID", "error", "forceSourceHero", "branchReason"], "failureRows": failureRows,
                            "namedFamilyCoverage": namedCoverage, "namedObservationRows": try compactRows(rows.filter { namedFamilies.contains($0.prototypeID) })]]
                }
                cases.append(["requestID": request, "camera": cameraName, "profileID": profile, "nativeTargetID": target.id,
                    "cameraSample": cameraRecord, "profile": try object(XCTUnwrap(manifest.profiles.first { $0.id == profile })),
                    "baseline": try observation(manifest, coverage: before, rows: beforeRows),
                    "grassProfileOnlyCandidate": try observation(candidate, coverage: after, rows: afterRows),
                    "unaffectedObservationCount": unaffectedBefore.count, "unaffectedObservationsExactEqual": true,
                    "unaffectedObservationsSHA256": hash(try encoded(unaffectedBefore))])
            }
        }
        let report: [String: Any] = ["schema": "Native29.ExplicitBlue200StaticChooser.v1", "visualManifestSHA256": source.visualManifestSHA256,
            "physicsSHA256": source.physicsSHA256, "geometrySourceSHA256": source.identity.geometrySourceSHA256, "cameraSourceSHA256": source.identity.cameraSourceSHA256,
            "explicitTarget": try object(target), "targetInputPolicy": "Exact sealed native target ID blue; unknown/ambiguous IDs throw. No target fallback in this fixture.",
            "intendedPersistedSelection": "target.blue.200", "earlierPhoneEffectiveTargetObserved": false,
            "historicalPreFixModelReplacementExpressionReproduction": ["priorID": proceduralTarget.id, "exactIDMatch": false, "firstTargetFallbackID": currentReplacement?.id as Any? ?? NSNull(), "scope": "Historical pre-fix expression retained for correlation with the immutable blue checkpoint; not the current model policy or an observed phone lifecycle."],
            "candidateRecipe": recipe, "candidateRecipeSHA256": recipeHash, "namedObservationColumns": columns,
            "compatibleLODsCatalogBySHA256": compatibleCatalog, "selectedLODCatalogBySHA256": selectedCatalog,
            "forestShadowEnabled": false, "optimizedRoleScopePresent": false, "cases": cases,
            "scope": "Static current time0 Tee/Overhead only; no Hole, Follow, moving Landing, wide miss, movement lease or prefetch transaction. Named distributions exclude all outside-request/unvisited owners. Visible/SunA/SunB membership unknown. No surrogate projected pixels for early errors or forced branches.",
            "autoPreferenceScope": "Performance and Balanced are explicit resolved profiles. No inference about earlier phone thermal/low-power inputs or Auto decision is made.",
            "productionAdmission": false, "sealedBytesModified": false, "appearanceOrMobileReadinessClaim": false]
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}

#endif
