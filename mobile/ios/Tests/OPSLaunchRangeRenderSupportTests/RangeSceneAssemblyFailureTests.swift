// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSceneAssemblyFailureTests: XCTestCase {
    func testDiagnosticMessagePreservesTypedBoundaryAndAuthoredContext() {
        let failure = RangeSceneAssemblyFailure(
            kind: .instanceTemplateUnavailable,
            cellID: "cell-7",
            instanceID: "instance-3",
            prototypeID: "prototype-2",
            resourceID: "model-2",
            detail: "binding=signature")

        XCTAssertEqual(
            failure.diagnosticMessage,
            "scene assembly rejected · instance-template-unavailable · cell=cell-7 · instance=instance-3 · prototype=prototype-2 · resource=model-2 · binding=signature")
        XCTAssertEqual(String(describing: failure), failure.diagnosticMessage)
    }

    func testFailureKindsRemainDistinctForFieldCoverageAndResourceAdmission() {
        let field = RangeSceneAssemblyFailure(kind: .grassFieldCoverage, resourceID: "field")
        let resource = RangeSceneAssemblyFailure(kind: .instanceResourceUnavailable, resourceID: "model")

        XCTAssertNotEqual(field, resource)
        XCTAssertTrue(field.diagnosticMessage.contains("grass-field-coverage"))
        XCTAssertTrue(resource.diagnosticMessage.contains("instance-resource-unavailable"))
    }

    func testCanonicalMaterialIdentityUsesAuthenticatedSlotsWhenImportedNamesAreAbsent() throws {
        let table = try RangeCanonicalMaterialSlotIdentityTable(
            resourceID: "model-gn",
            bindingSignature: "slot0=trunk|slot1=branches|slot2=leaves",
            sourceKeys: ["slot0", "slot1", "slot2"],
            bindings: [
                "slot0": "mat-trunk",
                "slot1": "mat-branches",
                "slot2": "mat-leaves"
            ],
            usedSlotIndices: [0, 1, 2],
            variantMaterialIDs: ["mat-leaves"])

        XCTAssertEqual(table.resourceID, "model-gn")
        XCTAssertEqual(table.materialID(at: 0), "mat-trunk")
        XCTAssertEqual(table.materialID(at: 2), "mat-leaves")
        XCTAssertTrue(table.isUsed(at: 2))
        XCTAssertEqual(table.variantMaterialIDs, ["mat-leaves"])
    }

    func testCanonicalMaterialIdentityRetainsUnknownUnusedSlotsButRejectsUsedUnknowns() throws {
        let table = try RangeCanonicalMaterialSlotIdentityTable(
            resourceID: "model-mixed",
            bindingSignature: "slot0=trunk|slot1=leaf",
            sourceKeys: ["slot0", "slot1", "slot2"],
            bindings: ["slot0": "mat-trunk", "slot1": "mat-leaf"],
            usedSlotIndices: [0, 1],
            variantMaterialIDs: ["mat-leaf"])

        XCTAssertNil(table.materialID(at: 2))
        XCTAssertFalse(table.isUsed(at: 2))

        XCTAssertThrowsError(try RangeCanonicalMaterialSlotIdentityTable(
            resourceID: "model-mixed",
            bindingSignature: "slot0=trunk|slot1=leaf",
            sourceKeys: ["slot0", "slot1", "slot2"],
            bindings: ["slot0": "mat-trunk", "slot1": "mat-leaf"],
            usedSlotIndices: [0, 1, 2],
            variantMaterialIDs: ["mat-leaf"])) { error in
            XCTAssertEqual(error as? RangeCanonicalMaterialSlotIdentityError,
                           .missingMaterialID(index: 2, sourceKey: "slot2"))
        }
    }

    func testCanonicalMaterialIdentityRejectsVariantOutsideUsedAuthenticatedSlots() {
        XCTAssertThrowsError(try RangeCanonicalMaterialSlotIdentityTable(
            resourceID: "model-mixed",
            bindingSignature: "slot0=trunk|slot1=leaf",
            sourceKeys: ["slot0", "slot1"],
            bindings: ["slot0": "mat-trunk", "slot1": "mat-leaf"],
            usedSlotIndices: [0],
            variantMaterialIDs: ["mat-leaf"])) { error in
            XCTAssertEqual(error as? RangeCanonicalMaterialSlotIdentityError,
                           .variantMaterialNotUsed(materialID: "mat-leaf"))
        }
    }

    func testPinnedCanonicalManifestBuildsLeafIdentityFromItsAuthoredBinding() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_MANIFEST"],
              !path.isEmpty else {
            throw XCTSkip("set OPSLAUNCH_NATIVE29_MANIFEST for the pinned identity census")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let manifest = try JSONDecoder().decode(RangeBakedAssetManifest.self, from: data)
        let prototype = try XCTUnwrap(manifest.prototypes.first {
            $0.id == "gn-prototype-234f12cdf0ad0fee"
        })
        let resourceID = "model-gn-source-full-v1-gn-prototype-234f12cdf0ad0fee-near-quality"
        let lod = try XCTUnwrap(prototype.lods.first { $0.resourceID == resourceID })
        let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
        let sourceKeys = bindings.keys.sorted()
        let materialByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let leafIDs = Set(bindings.values.filter { materialID in
            guard let material = materialByID[materialID] else { return false }
            return material.shaderRecipeID == RangeBakedTreeLeafRecipe.liveColorV1 &&
                material.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1
        })
        let table = try RangeCanonicalMaterialSlotIdentityTable(
            resourceID: resourceID,
            bindingSignature: "pinned-canonical",
            sourceKeys: sourceKeys,
            bindings: bindings,
            usedSlotIndices: Set(sourceKeys.indices),
            variantMaterialIDs: leafIDs)

        XCTAssertEqual(table.resourceID, resourceID)
        XCTAssertEqual(table.slots.count, bindings.count)
        XCTAssertEqual(table.variantMaterialIDs, leafIDs)
        XCTAssertTrue(leafIDs.contains("mat-tree-small-02-leaves-0191"))
        XCTAssertTrue(table.slots.contains {
            $0.materialID == "mat-tree-small-02-leaves-0191" && $0.isUsed
        })
    }
}
