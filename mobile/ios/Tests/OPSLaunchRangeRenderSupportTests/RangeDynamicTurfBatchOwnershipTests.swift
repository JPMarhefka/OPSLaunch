// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeDynamicTurfBatchOwnershipTests: XCTestCase {
    func testPartitionChildrenWithSameOwnerHaveDistinctPlacementIdentity() {
        let leaf = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "child=model-leaf:partition=leaf",
            instanceIDs: ["owner-17"])
        let trunk = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "child=model-trunk:partition=trunk",
            instanceIDs: ["owner-17"])

        XCTAssertEqual(leaf.count, 1)
        XCTAssertEqual(trunk.count, 1)
        XCTAssertNotEqual(leaf, trunk)
        XCTAssertNotEqual(leaf.first?.diagnosticName, trunk.first?.diagnosticName)

        let ambiguousA = RangeDynamicTurfBatchOwnership.ClonePlacement(
            batchKey: "bc", instanceID: "a")
        let ambiguousB = RangeDynamicTurfBatchOwnership.ClonePlacement(
            batchKey: "c", instanceID: "ab")
        XCTAssertNotEqual(ambiguousA.diagnosticName, ambiguousB.diagnosticName)
    }

    func testNoncompactFallbackOwnsExactlyOneClonePerBatchChildAndOwner() {
        let placements = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "model-leaf:partition=leaf",
            instanceIDs: ["owner-17", "owner-18", "owner-17"])

        XCTAssertEqual(placements.count, 2)
        XCTAssertTrue(placements.allSatisfy { $0.batchKey.contains("partition=leaf") })
    }

    func testChangedTemplateIdentityIsScopedToPlacementAndRollbackDoesNotRetire() {
        let placement = RangeDynamicTurfBatchOwnership.ClonePlacement(
            batchKey: "model-leaf:partition=leaf",
            instanceID: "owner-17")
        let existing = [placement: "template-old"]
        let incoming = [placement: "template-new"]

        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.reusedCloneTemplatePlacements(
                existing: existing,
                incoming: incoming,
                admissionSucceeded: true),
            [placement])
        XCTAssertTrue(
            RangeDynamicTurfBatchOwnership.reusedCloneTemplatePlacements(
                existing: existing,
                incoming: incoming,
                admissionSucceeded: false).isEmpty)
    }

    func testCompactFailureRetainsEveryPriorPlacementAndGPUAdmissionHasNoRetirement() {
        let oldBatch = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "model-leaf:partition=leaf",
            instanceIDs: ["owner-17"])
        let oldOwnership = ["batch-leaf": oldBatch]

        XCTAssertTrue(
            RangeDynamicTurfBatchOwnership.clonePlacementRetirementsAfterAdmission(
                existing: oldOwnership,
                incoming: [:],
                admissionSucceeded: false).isEmpty)
        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.clonePlacementRetirementsAfterAdmission(
                existing: oldOwnership,
                incoming: [:],
                admissionSucceeded: true),
            oldBatch)
        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.committedClonePlacementRetirements(
                accumulated: oldBatch,
                incoming: ["batch-leaf": oldBatch],
                admissionSucceeded: true),
            [])
    }

    func testSuccessfulGPUTransitionRetiresPriorCloneFallbackWhenIncomingOwnsNone() {
        let priorFallback = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "model-leaf:partition=leaf:signature=old",
            instanceIDs: ["owner-17"])

        // This is the production transition that previously leaked the old
        // CPU clones: the same logical batch is admitted with a new signature
        // as GPU MeshInstances, so the incoming generation owns no fallback
        // placements.  The exact prior placement must still be retired.
        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.clonePlacementRetirementsAfterAdmission(
                existing: ["batch-leaf": priorFallback],
                incoming: [:],
                admissionSucceeded: true),
            priorFallback)
        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.committedClonePlacementRetirements(
                accumulated: priorFallback,
                incoming: [:],
                admissionSucceeded: true),
            priorFallback)
    }

    func testGPUAdmissionRetainsNoApplyTimeFallbackClonesAndCompactFailureHasNoFallback() {
        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.fallbackPlacements(
                batchKey: "model-leaf:partition=leaf",
                instanceIDs: ["owner-17"],
                compactStreamID: nil,
                gpuAdmitted: true),
            [])
        XCTAssertNil(
            RangeDynamicTurfBatchOwnership.fallbackPlacements(
                batchKey: "stream:turf",
                instanceIDs: [],
                compactStreamID: "stream:turf",
                gpuAdmitted: false))
        XCTAssertEqual(
            RangeDynamicTurfBatchOwnership.fallbackPlacements(
                batchKey: "model-leaf:partition=leaf",
                instanceIDs: ["owner-17"],
                compactStreamID: nil,
                gpuAdmitted: false)?.count,
            1)
    }

    func testIncompletePreparedTemplateSetCannotPublishAPlacementTransaction() {
        XCTAssertTrue(
            RangeDynamicTurfBatchOwnership.hasCompleteTemplateSet(
                requiredBatchKeys: ["batch-a", "batch-b"],
                preparedBatchKeys: ["batch-a", "batch-b"]))
        XCTAssertFalse(
            RangeDynamicTurfBatchOwnership.hasCompleteTemplateSet(
                requiredBatchKeys: ["batch-a", "batch-b"],
                preparedBatchKeys: ["batch-a"]))
    }

    func testMovingOwnerBetweenBatchesDoesNotRetireIncomingPlacement() {
        let old = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "model-leaf:partition=leaf",
            instanceIDs: ["owner-17"])
        let incoming = RangeDynamicTurfBatchOwnership.clonePlacements(
            batchKey: "model-leaf:partition=leaf:lod=far",
            instanceIDs: ["owner-17"])

        let retired = RangeDynamicTurfBatchOwnership.replacingClonePlacements(
            existing: ["old": old],
            incoming: ["new": incoming])
        XCTAssertEqual(retired, old)
        XCTAssertTrue(retired.isDisjoint(with: incoming))
    }
}
