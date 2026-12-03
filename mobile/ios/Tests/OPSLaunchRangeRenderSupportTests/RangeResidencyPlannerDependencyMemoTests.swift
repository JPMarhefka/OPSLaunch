// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeResidencyPlannerDependencyMemoTests: XCTestCase {
    func testWorkerReturnsBoundedMemoWitnessForCompletedWarmAndColdPlans() throws {
        let seed = try Self.planner(extraHeroDependencies: 24)
        let coldRequest = RangeResidencyPlanningRequest(
            planner: seed, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0,
            plannerMemoWitnessEnabled: true)

        let cold = try RangeResidencyPlanningWorker.plan(coldRequest)
        let warmRequest = RangeResidencyPlanningRequest(
            planner: cold.planner, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 1,
            plannerMemoWitnessEnabled: true)
        let warm = try RangeResidencyPlanningWorker.plan(warmRequest)

        XCTAssertEqual(cold.decision, warm.decision)
        let coldWitness = try XCTUnwrap(cold.plannerMemoWitness)
        let warmWitness = try XCTUnwrap(warm.plannerMemoWitness)
        XCTAssertGreaterThan(coldWitness.memoMisses, 0)
        XCTAssertGreaterThan(warmWitness.memoHits, 0)
        XCTAssertGreaterThan(warmWitness.touchCalls, 0)
        XCTAssertEqual(warmWitness.touchSearchSteps, 0)
        XCTAssertEqual(warmWitness.touchShiftedEntries, 0)
        XCTAssertGreaterThan(warmWitness.resourceSelectionDurationNanoseconds, 0)
        XCTAssertGreaterThan(warmWitness.resourceSelectionCallCount, 0)
        XCTAssertGreaterThan(warmWitness.resourceSeedDurationNanoseconds, 0)
        XCTAssertGreaterThan(warmWitness.resourceTurfDurationNanoseconds, 0)
        XCTAssertGreaterThan(warmWitness.resourceInstanceDurationNanoseconds, 0)
        XCTAssertGreaterThan(warmWitness.chooseLODCallCount, 0)
        // A very small chooseLOD call can legitimately measure as zero on the
        // platform clock; the call count is the completion witness.
        XCTAssertGreaterThanOrEqual(warmWitness.chooseLODDurationNanoseconds, 0)
        XCTAssertGreaterThan(warmWitness.geometryExpansionCallCount, 0)
        XCTAssertGreaterThan(warmWitness.geometryExpansionDurationNanoseconds, 0)
        XCTAssertGreaterThanOrEqual(warmWitness.turfPrototypeIterations, 0)
        XCTAssertGreaterThanOrEqual(warmWitness.turfLODIterations, 0)
        XCTAssertGreaterThan(warmWitness.resourceClosureDurationNanoseconds, 0)
        XCTAssertGreaterThanOrEqual(warmWitness.authorityCheckDurationNanoseconds, 0)
        XCTAssertGreaterThanOrEqual(warmWitness.totalUpdateDurationNanoseconds, 0)
        XCTAssertEqual(warmWitness.sampleCount, 1)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(warmWitness).count, 4_096)
    }

    func testWorkerMemoWitnessIsOptInAndPreservesDisabledParity() throws {
        let seed = try Self.planner()
        let request = RangeResidencyPlanningRequest(
            planner: seed, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0)
        let defaultResult = try RangeResidencyPlanningWorker.plan(request)
        XCTAssertNil(defaultResult.plannerMemoWitness)

        var disabled = seed
        disabled.dependencyMemoEnabledForTesting = false
        let disabledRequest = RangeResidencyPlanningRequest(
            planner: disabled, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0,
            plannerMemoWitnessEnabled: true)
        let disabledResult = try RangeResidencyPlanningWorker.plan(disabledRequest)
        XCTAssertGreaterThan(
            try XCTUnwrap(disabledResult.plannerMemoWitness).memoDisabledExpansions, 0)
        XCTAssertEqual(defaultResult.decision, disabledResult.decision)
        XCTAssertGreaterThan(
            try XCTUnwrap(disabledResult.plannerMemoWitness).resourceSelectionDurationNanoseconds, 0)
    }

    func testWorkerMemoWitnessOverheadUsesTheSamePriorPlannerState() throws {
        var seeded = try Self.planner(extraHeroDependencies: 24)
        _ = try seeded.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        let witnessPlanner = seeded
        let ordinaryPlanner = seeded
        let ordinaryStart = DispatchTime.now().uptimeNanoseconds
        let ordinary = try RangeResidencyPlanningWorker.plan(RangeResidencyPlanningRequest(
            planner: ordinaryPlanner, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 1))
        let ordinaryNanoseconds = DispatchTime.now().uptimeNanoseconds - ordinaryStart

        let witnessStart = DispatchTime.now().uptimeNanoseconds
        let witnessed = try RangeResidencyPlanningWorker.plan(RangeResidencyPlanningRequest(
            planner: witnessPlanner, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 1,
            plannerMemoWitnessEnabled: true))
        let witnessNanoseconds = DispatchTime.now().uptimeNanoseconds - witnessStart

        XCTAssertEqual(ordinary.decision, witnessed.decision)
        XCTAssertNotNil(witnessed.plannerMemoWitness)
        print("dependency-memo-witness-overhead ordinary_ns=\(ordinaryNanoseconds) "
              + "witness_ns=\(witnessNanoseconds) "
              + "decision_sha256=\(Self.decisionChecksum(witnessed.decision))")
    }

    func testWorkerWitnessRepresentativeInstanceAndTurfParity() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        let requestSamples = (0..<10).map { Self.sample(at: Double($0) * 0.05) }
        let ordinary = try RangeResidencyPlanningWorker.plan(RangeResidencyPlanningRequest(
            planner: seed, samples: requestSamples, currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0))
        let witnessed = try RangeResidencyPlanningWorker.plan(RangeResidencyPlanningRequest(
            planner: seed, samples: requestSamples, currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0,
            plannerMemoWitnessEnabled: true))
        let witness = try XCTUnwrap(witnessed.plannerMemoWitness)

        XCTAssertEqual(ordinary.decision, witnessed.decision)
        XCTAssertGreaterThan(witness.resourceSelectionCallCount, 0)
        XCTAssertGreaterThan(witness.resourceSeedDurationNanoseconds, 0)
        XCTAssertGreaterThan(witness.resourceTurfDurationNanoseconds, 0)
        XCTAssertGreaterThan(witness.resourceInstanceDurationNanoseconds, 0)
        XCTAssertGreaterThan(witness.chooseLODCallCount, 0)
        XCTAssertGreaterThan(witness.geometryExpansionCallCount, 0)
        XCTAssertGreaterThan(witness.turfPrototypeIterations, 0)
        XCTAssertGreaterThan(witness.turfLODIterations, 0)
        print("planner-witness-representative ordinary_decision_sha256=\(Self.decisionChecksum(ordinary.decision)) "
              + "witness_decision_sha256=\(Self.decisionChecksum(witnessed.decision)) "
              + "resource_calls=\(witness.resourceSelectionCallCount) "
              + "seed_ns=\(witness.resourceSeedDurationNanoseconds) "
              + "turf_ns=\(witness.resourceTurfDurationNanoseconds) "
              + "instance_ns=\(witness.resourceInstanceDurationNanoseconds) "
              + "choose_lod_calls=\(witness.chooseLODCallCount) "
              + "geometry_calls=\(witness.geometryExpansionCallCount) "
              + "turf_prototypes=\(witness.turfPrototypeIterations) "
              + "turf_lods=\(witness.turfLODIterations)")
    }

    func testCompactTurfCandidateIndexWarmsWithExactDecisionParity() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        var planner = seed
        let cold = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let coldStats = planner.compactTurfCandidateMemoStats
        let warm = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        let warmStats = planner.compactTurfCandidateMemoStats

        XCTAssertEqual(cold, warm)
        XCTAssertEqual(coldStats.misses, 1)
        XCTAssertEqual(coldStats.entries, 1)
        XCTAssertGreaterThan(coldStats.aggregateIDs, 0)
        XCTAssertGreaterThan(warmStats.hits, coldStats.hits)
        XCTAssertGreaterThan(warmStats.geometryExpansionsAvoided, 0)
        XCTAssertEqual(warmStats.entries, coldStats.entries)
        XCTAssertEqual(warmStats.aggregateIDs, coldStats.aggregateIDs)
    }

    func testCompactTurfCandidateMetricsStayBoundedInOptInWitness() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        let cold = try RangeResidencyPlanningWorker.plan(RangeResidencyPlanningRequest(
            planner: seed, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0,
            plannerMemoWitnessEnabled: true))
        let warm = try RangeResidencyPlanningWorker.plan(RangeResidencyPlanningRequest(
            planner: cold.planner, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 1,
            plannerMemoWitnessEnabled: true))

        let coldWitness = try XCTUnwrap(cold.plannerMemoWitness)
        let warmWitness = try XCTUnwrap(warm.plannerMemoWitness)
        XCTAssertEqual(cold.decision, warm.decision)
        XCTAssertEqual(coldWitness.candidateMemoMisses, 1)
        XCTAssertEqual(coldWitness.candidateMemoHits, 0)
        XCTAssertEqual(coldWitness.candidateMemoEntriesAfter, 1)
        XCTAssertGreaterThan(warmWitness.candidateMemoHits, 0)
        XCTAssertGreaterThan(warmWitness.candidateMemoGeometryExpansionsAvoided, 0)
        XCTAssertEqual(warmWitness.candidateMemoEntriesAfter, 1)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(warmWitness).count, 4_096)
    }

    func testCompactTurfCandidateIndexDisabledUsesOriginalHelperPath() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        var enabled = seed
        let enabledDecision = try enabled.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        var disabled = seed
        disabled.compactTurfCandidateMemoEnabledForTesting = false
        let disabledDecision = try disabled.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        XCTAssertEqual(enabledDecision, disabledDecision)
        XCTAssertEqual(disabled.compactTurfCandidateMemoStats.entries, 0)
        XCTAssertEqual(disabled.compactTurfCandidateMemoStats.hits, 0)
        XCTAssertEqual(disabled.compactTurfCandidateMemoStats.misses, 0)
    }

    func testCompactTurfCandidateIndexSeparatesFullProfileAndPolicyInputs() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        var planner = seed
        _ = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        _ = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "balanced",
            residentResourceIDs: [], nowSeconds: 1)
        _ = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 2,
            forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy(enabled: false))

        let stats = planner.compactTurfCandidateMemoStats
        XCTAssertEqual(stats.entries, 3)
        XCTAssertEqual(stats.misses, 3)
        XCTAssertGreaterThanOrEqual(stats.aggregateIDs, 3)
    }

    func testCompactTurfCandidateIndexDeclinesOversizedEntriesWithoutTruncation() throws {
        var planner = try RangeResidencyPlanner(assets: Self.representativeAssets())
        let oversized = RangeResidencyPlannerCompactTurfCandidateMemoTestSet(
            prototypeID: "prototype", lodID: "lod",
            rawResourceIDs: Set((0..<8_193).map { "raw-\($0)" }))

        XCTAssertFalse(planner.compactTurfCandidateMemoTestStore(
            streamID: "oversized", profileID: "performance", sets: [oversized]))
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.entries, 0)
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.aggregateIDs, 0)

        _ = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        let warmedStats = planner.compactTurfCandidateMemoStats
        XCTAssertThrowsError(try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 2,
            cancellationCheck: { throw CancellationError() })) { error in
                XCTAssertTrue(error is CancellationError)
            }
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.entries, warmedStats.entries)
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.aggregateIDs, warmedStats.aggregateIDs)
    }

    func testCompactTurfCandidateIndexDeclinesAggregateOverflowWithoutEviction() throws {
        var planner = try RangeResidencyPlanner(assets: Self.representativeAssets())
        let sets = (0..<16).map { index in
            RangeResidencyPlannerCompactTurfCandidateMemoTestSet(
                prototypeID: "prototype-\(index)", lodID: "lod",
                rawResourceIDs: Set((0..<8_000).map { "raw-\(index)-\($0)" }))
        }
        for index in 0..<16 {
            XCTAssertTrue(planner.compactTurfCandidateMemoTestStore(
                streamID: "stream-\(index)", profileID: "performance", sets: [sets[index]]))
        }
        XCTAssertFalse(planner.compactTurfCandidateMemoTestStore(
            streamID: "stream-overflow", profileID: "performance", sets: [
                RangeResidencyPlannerCompactTurfCandidateMemoTestSet(
                    prototypeID: "overflow", lodID: "lod",
                    rawResourceIDs: Set((0..<5_000).map { "overflow-\($0)" }))
            ]))

        let stats = planner.compactTurfCandidateMemoStats
        XCTAssertEqual(stats.entries, 16)
        XCTAssertEqual(stats.aggregateIDs, 128_000)
    }

    func testCompactTurfCandidateIndexPublishesNoPartialEntryOnCancellation() throws {
        var planner = try RangeResidencyPlanner(assets: Self.representativeAssets())
        XCTAssertThrowsError(try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0,
            cancellationCheck: { throw CancellationError() })) { error in
                XCTAssertTrue(error is CancellationError)
            }
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.entries, 0)
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.aggregateIDs, 0)
    }

    func testCompactTurfCandidateIndexRepresentative990SamplePair() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        let samples = (0..<990).map { Self.sample(at: Double($0) * 0.05) }

        var enabled = seed
        let enabledStart = DispatchTime.now().uptimeNanoseconds
        let enabledDecision = try enabled.update(
            samples: samples, currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let enabledNanoseconds = DispatchTime.now().uptimeNanoseconds - enabledStart
        let enabledStats = enabled.compactTurfCandidateMemoStats

        var disabled = seed
        disabled.compactTurfCandidateMemoEnabledForTesting = false
        let disabledStart = DispatchTime.now().uptimeNanoseconds
        let disabledDecision = try disabled.update(
            samples: samples, currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let disabledNanoseconds = DispatchTime.now().uptimeNanoseconds - disabledStart

        XCTAssertEqual(enabledDecision, disabledDecision)
        XCTAssertEqual(enabledStats.misses, 1)
        XCTAssertGreaterThan(enabledStats.hits, 0)
        XCTAssertGreaterThan(enabledStats.geometryExpansionsAvoided, 0)
        XCTAssertEqual(disabled.compactTurfCandidateMemoStats.entries, 0)
        print("compact-turf-candidate-benchmark input=representative samples=990 "
              + "enabled_ns=\(enabledNanoseconds) disabled_ns=\(disabledNanoseconds) "
              + "hits=\(enabledStats.hits) misses=\(enabledStats.misses) "
              + "expansions_avoided=\(enabledStats.geometryExpansionsAvoided) "
              + "aggregate_ids=\(enabledStats.aggregateIDs) "
              + "decision_sha256=\(Self.decisionChecksum(enabledDecision))")
    }

    func testCompactTurfCandidateIndexActualR65Manifest990SamplePair() throws {
        let workload = try Self.actualR65CandidateWorkload()
        let seed = try RangeResidencyPlanner(assets: workload.context.visualManifest)

        var enabled = seed
        let enabledStart = DispatchTime.now().uptimeNanoseconds
        let enabledDecision = try enabled.update(
            samples: workload.samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let enabledNanoseconds = DispatchTime.now().uptimeNanoseconds - enabledStart
        let enabledStats = enabled.compactTurfCandidateMemoStats

        var uncached = seed
        uncached.compactTurfCandidateMemoEnabledForTesting = false
        let uncachedStart = DispatchTime.now().uptimeNanoseconds
        let uncachedDecision = try uncached.update(
            samples: workload.samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let uncachedNanoseconds = DispatchTime.now().uptimeNanoseconds - uncachedStart
        let uncachedStats = uncached.compactTurfCandidateMemoStats

        let decisionDifferences = Self.decisionDifferenceSummary(enabledDecision, uncachedDecision)
        XCTAssertTrue(
            decisionDifferences.isEmpty || decisionDifferences == "conservativeCasterBounds",
            "Only unordered conservative caster bounds may differ: \(decisionDifferences)")
        XCTAssertEqual(
            enabledDecision.conservativeCasterBounds.map { String(describing: $0) }.sorted(),
            uncachedDecision.conservativeCasterBounds.map { String(describing: $0) }.sorted())
        XCTAssertEqual(
            Self.decisionChecksum(enabledDecision),
            Self.decisionChecksum(uncachedDecision))
        XCTAssertEqual(enabledStats.misses, workload.regularStreamIDs.count)
        XCTAssertGreaterThan(enabledStats.hits, 0)
        XCTAssertGreaterThan(enabledStats.geometryExpansionsAvoided, 0)
        XCTAssertEqual(uncachedStats.entries, 0)
        XCTAssertEqual(uncachedStats.hits, 0)
        XCTAssertEqual(uncachedStats.misses, 0)
        XCTAssertEqual(
            Self.decisionChecksum(enabledDecision),
            Self.decisionChecksum(uncachedDecision))

        let decisionChecksum = Self.decisionChecksum(enabledDecision)
        print("compact-turf-candidate-actual-r65 "
              + "construction=Native29RangeSourceContext.load+RangeResidencyPlanner.update "
              + "source_manifest_sha256=\(workload.context.visualManifestSHA256) "
              + "physics_sha256=\(workload.context.physicsSHA256) "
              + "profile=quality roles=nil sidecar=false unqualified=false "
              + "streams=\(workload.regularStreamIDs.count) "
              + "cell_refs=\(workload.regularCellReferenceCount) "
              + "cells=\(workload.regularCellIDs.count) samples=\(workload.samples.count) "
              + "resource_pass_estimate=\(workload.resourcePassEstimate) "
              + "eligible_lookup_estimate=\(workload.eligibleLookupEstimate) "
              + "raw_geometry_expansion_estimate=\(workload.rawGeometryExpansionEstimate) "
              + "enabled_ns=\(enabledNanoseconds) uncached_ns=\(uncachedNanoseconds) "
              + "hits=\(enabledStats.hits) misses=\(enabledStats.misses) "
              + "fallbacks=\(enabledStats.fallbacks) entries=\(enabledStats.entries) "
              + "aggregate_ids=\(enabledStats.aggregateIDs) "
              + "expansions_avoided=\(enabledStats.geometryExpansionsAvoided) "
              + "decision_sha256=\(decisionChecksum) parity=true")
    }

    func testCompatibleLODCacheActualR65Manifest990SamplePair() throws {
        let workload = try Self.actualR65CandidateWorkload()
        let seed = try RangeResidencyPlanner(assets: workload.context.visualManifest)

        var enabled = seed
        let enabledStart = DispatchTime.now().uptimeNanoseconds
        let enabledDecision = try enabled.update(
            samples: workload.samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let enabledNanoseconds = DispatchTime.now().uptimeNanoseconds - enabledStart
        let enabledStats = enabled.compatibleLODCacheStats

        var uncached = seed
        uncached.compatibleLODCacheEnabledForTesting = false
        let uncachedStart = DispatchTime.now().uptimeNanoseconds
        let uncachedDecision = try uncached.update(
            samples: workload.samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let uncachedNanoseconds = DispatchTime.now().uptimeNanoseconds - uncachedStart
        let uncachedStats = uncached.compatibleLODCacheStats

        let decisionDifferences = Self.decisionDifferenceSummary(enabledDecision, uncachedDecision)
        XCTAssertTrue(
            decisionDifferences.isEmpty || decisionDifferences == "conservativeCasterBounds",
            "Only unordered conservative caster bounds may differ: \(decisionDifferences)")
        let canonicalEnabledBounds = Self.canonicalBounds(enabledDecision.conservativeCasterBounds)
        let canonicalUncachedBounds = Self.canonicalBounds(uncachedDecision.conservativeCasterBounds)
        XCTAssertEqual(canonicalEnabledBounds, canonicalUncachedBounds)
        let typedParity = Self.typedDecisionParity(enabledDecision, uncachedDecision)
        XCTAssertTrue(typedParity, "Typed decision fields differ: \(decisionDifferences)")
        let decisionParity = typedParity && canonicalEnabledBounds == canonicalUncachedBounds
        let enabledChecksum = Self.decisionChecksum(enabledDecision)
        let uncachedChecksum = Self.decisionChecksum(uncachedDecision)
        XCTAssertGreaterThan(enabledStats.misses, 0)
        XCTAssertGreaterThan(enabledStats.hits, 0)
        XCTAssertGreaterThan(enabledStats.filterEvaluations, 0)
        XCTAssertGreaterThan(enabledStats.sortEvaluations, 0)
        XCTAssertGreaterThan(enabledStats.entries, 0)
        XCTAssertGreaterThan(enabledStats.aggregateReferences, 0)
        XCTAssertEqual(uncachedStats.entries, 0)
        XCTAssertEqual(uncachedStats.hits, 0)
        XCTAssertEqual(uncachedStats.misses, 0)
        XCTAssertEqual(uncachedStats.filterEvaluations, 0)
        XCTAssertEqual(uncachedStats.sortEvaluations, 0)

        let differenceLabel = decisionDifferences.isEmpty ? "none" : decisionDifferences
        print("compatible-lod-cache-actual-r65 "
              + "construction=Native29RangeSourceContext.load+RangeResidencyPlanner.update "
              + "source_manifest_sha256=\(workload.context.visualManifestSHA256) "
              + "physics_sha256=\(workload.context.physicsSHA256) "
              + "profile=quality samples=\(workload.samples.count) "
              + "streams=\(workload.regularStreamIDs.count) "
              + "cell_refs=\(workload.regularCellReferenceCount) "
              + "enabled_ns=\(enabledNanoseconds) uncached_ns=\(uncachedNanoseconds) "
              + "hits=\(enabledStats.hits) misses=\(enabledStats.misses) "
              + "sorted_hits=\(enabledStats.sortedHits) fallbacks=\(enabledStats.fallbacks) "
              + "entries=\(enabledStats.entries) aggregate_references=\(enabledStats.aggregateReferences) "
              + "filter_evaluations=\(enabledStats.filterEvaluations) sort_evaluations=\(enabledStats.sortEvaluations) "
              + "decision_sha256=\(enabledChecksum) "
              + "uncached_decision_sha256=\(uncachedChecksum) "
              + "decision_differences=\(differenceLabel) parity=\(decisionParity)")
    }

    func testCompatibleLODCacheActualR65Manifest990SamplePairReversedOrder() throws {
        let workload = try Self.actualR65CandidateWorkload()
        let seed = try RangeResidencyPlanner(assets: workload.context.visualManifest)

        var uncached = seed
        uncached.compatibleLODCacheEnabledForTesting = false
        let uncachedStart = DispatchTime.now().uptimeNanoseconds
        let uncachedDecision = try uncached.update(
            samples: workload.samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let uncachedNanoseconds = DispatchTime.now().uptimeNanoseconds - uncachedStart
        let uncachedStats = uncached.compatibleLODCacheStats

        var enabled = seed
        let enabledStart = DispatchTime.now().uptimeNanoseconds
        let enabledDecision = try enabled.update(
            samples: workload.samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let enabledNanoseconds = DispatchTime.now().uptimeNanoseconds - enabledStart
        let enabledStats = enabled.compatibleLODCacheStats

        let decisionDifferences = Self.decisionDifferenceSummary(enabledDecision, uncachedDecision)
        XCTAssertTrue(
            decisionDifferences.isEmpty || decisionDifferences == "conservativeCasterBounds",
            "Only unordered conservative caster bounds may differ: \(decisionDifferences)")
        let canonicalEnabledBounds = Self.canonicalBounds(enabledDecision.conservativeCasterBounds)
        let canonicalUncachedBounds = Self.canonicalBounds(uncachedDecision.conservativeCasterBounds)
        XCTAssertEqual(canonicalEnabledBounds, canonicalUncachedBounds)
        let enabledChecksum = Self.decisionChecksum(enabledDecision)
        let uncachedChecksum = Self.decisionChecksum(uncachedDecision)
        let typedParity = Self.typedDecisionParity(enabledDecision, uncachedDecision)
        XCTAssertTrue(typedParity, "Typed decision fields differ: \(decisionDifferences)")
        let decisionParity = typedParity && canonicalEnabledBounds == canonicalUncachedBounds
        XCTAssertGreaterThan(enabledStats.misses, 0)
        XCTAssertGreaterThan(enabledStats.hits, 0)
        XCTAssertGreaterThan(enabledStats.filterEvaluations, 0)
        XCTAssertGreaterThan(enabledStats.sortEvaluations, 0)
        XCTAssertGreaterThan(enabledStats.entries, 0)
        XCTAssertGreaterThan(enabledStats.aggregateReferences, 0)
        XCTAssertEqual(uncachedStats.entries, 0)
        XCTAssertEqual(uncachedStats.hits, 0)
        XCTAssertEqual(uncachedStats.misses, 0)
        XCTAssertEqual(uncachedStats.filterEvaluations, 0)
        XCTAssertEqual(uncachedStats.sortEvaluations, 0)

        let differenceLabel = decisionDifferences.isEmpty ? "none" : decisionDifferences
        print("compatible-lod-cache-actual-r65-reversed "
              + "construction=Native29RangeSourceContext.load+RangeResidencyPlanner.update "
              + "source_manifest_sha256=\(workload.context.visualManifestSHA256) "
              + "physics_sha256=\(workload.context.physicsSHA256) "
              + "profile=quality samples=\(workload.samples.count) "
              + "streams=\(workload.regularStreamIDs.count) "
              + "cell_refs=\(workload.regularCellReferenceCount) "
              + "enabled_ns=\(enabledNanoseconds) uncached_ns=\(uncachedNanoseconds) "
              + "hits=\(enabledStats.hits) misses=\(enabledStats.misses) "
              + "sorted_hits=\(enabledStats.sortedHits) fallbacks=\(enabledStats.fallbacks) "
              + "entries=\(enabledStats.entries) aggregate_references=\(enabledStats.aggregateReferences) "
              + "filter_evaluations=\(enabledStats.filterEvaluations) sort_evaluations=\(enabledStats.sortEvaluations) "
              + "decision_sha256=\(enabledChecksum) "
              + "uncached_decision_sha256=\(uncachedChecksum) "
              + "decision_differences=\(differenceLabel) parity=\(decisionParity)")
    }

    func testCompatibleLODCacheWarmsWithExactDecisionParityAndAvoidsRepeatedFilterSort() throws {
        let seed = Self.multiLODRepresentativeAssets()
        var planner = try RangeResidencyPlanner(assets: seed)

        let cold = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let coldStats = planner.compatibleLODCacheStats
        let warm = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        let warmStats = planner.compatibleLODCacheStats

        XCTAssertEqual(cold, warm)
        XCTAssertGreaterThan(coldStats.misses, 0)
        XCTAssertGreaterThan(coldStats.filterEvaluations, 0)
        XCTAssertGreaterThan(coldStats.sortEvaluations, 0)
        XCTAssertGreaterThan(coldStats.entries, 0)
        XCTAssertGreaterThan(coldStats.aggregateReferences, 0)
        XCTAssertGreaterThan(warmStats.hits, coldStats.hits)
        XCTAssertGreaterThan(warmStats.sortedHits, coldStats.sortedHits)
        XCTAssertEqual(warmStats.filterEvaluations, coldStats.filterEvaluations)
        XCTAssertEqual(warmStats.sortEvaluations, coldStats.sortEvaluations)
    }

    func testCompatibleLODCacheDisabledUsesOriginalPathAndPreservesDecisionParity() throws {
        let seed = Self.multiLODRepresentativeAssets()
        var enabled = try RangeResidencyPlanner(assets: seed)
        let enabledDecision = try enabled.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        var disabled = try RangeResidencyPlanner(assets: seed)
        disabled.compatibleLODCacheEnabledForTesting = false
        let disabledDecision = try disabled.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        XCTAssertEqual(enabledDecision, disabledDecision)
        XCTAssertEqual(disabled.compatibleLODCacheStats.entries, 0)
        XCTAssertEqual(disabled.compatibleLODCacheStats.hits, 0)
        XCTAssertEqual(disabled.compatibleLODCacheStats.misses, 0)
        XCTAssertEqual(disabled.compatibleLODCacheStats.filterEvaluations, 0)
        XCTAssertEqual(disabled.compatibleLODCacheStats.sortEvaluations, 0)
    }

    func testCompatibleLODCacheCopiesAndNewPlannersStartEmpty() throws {
        let seed = try RangeResidencyPlanner(assets: Self.multiLODRepresentativeAssets())
        var warmed = seed
        _ = try warmed.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        XCTAssertGreaterThan(warmed.compatibleLODCacheStats.entries, 0)
        XCTAssertEqual(seed.compatibleLODCacheStats.entries, 0)

        let fresh = try RangeResidencyPlanner(assets: Self.multiLODRepresentativeAssets())
        XCTAssertEqual(fresh.compatibleLODCacheStats.entries, 0)
        XCTAssertEqual(fresh.compatibleLODCacheStats.aggregateReferences, 0)
    }

    func testCompatibleLODCachePublishesNoPartialEntryWhenCancelled() throws {
        var planner = try RangeResidencyPlanner(assets: Self.multiLODRepresentativeAssets())
        XCTAssertThrowsError(try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0,
            cancellationCheck: { throw CancellationError() })) { error in
                XCTAssertTrue(error is CancellationError)
            }
        XCTAssertEqual(planner.compatibleLODCacheStats.entries, 0)
        XCTAssertEqual(planner.compatibleLODCacheStats.aggregateReferences, 0)
    }

    func testCompatibleLODCacheSeparatesFullProfileIdentity() throws {
        var planner = try RangeResidencyPlanner(assets: Self.multiLODRepresentativeAssets())
        _ = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        _ = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "balanced",
            residentResourceIDs: [], nowSeconds: 1)
        let stats = planner.compatibleLODCacheStats
        XCTAssertEqual(stats.entries, 2)
        XCTAssertEqual(stats.misses, 2)
        XCTAssertGreaterThanOrEqual(stats.aggregateReferences, 6)
    }

    func testCompatibleLODCacheBoundsRejectOversizedAndAggregateEntriesWithoutTruncation() throws {
        var planner = try RangeResidencyPlanner(assets: Self.multiLODRepresentativeAssets())
        let oversized = (0..<8_193).map {
            RangeBakedLODVariant(id: "oversized-\($0)", resourceID: "resource-\($0)", triangleCount: 1)
        }
        XCTAssertFalse(planner.compatibleLODCacheTestStore(
            prototypeID: "oversized", profileID: "performance", originalOrder: oversized))
        XCTAssertEqual(planner.compatibleLODCacheStats.entries, 0)
        XCTAssertEqual(planner.compatibleLODCacheStats.aggregateReferences, 0)

        var perEntryOverflowPlanner = try RangeResidencyPlanner(assets: Self.multiLODRepresentativeAssets())
        let boundedForOverflow = (0..<8_000).map {
            RangeBakedLODVariant(id: "per-entry-\($0)", resourceID: "resource-\($0)", triangleCount: 1)
        }
        XCTAssertFalse(perEntryOverflowPlanner.compatibleLODCacheTestStore(
            prototypeID: "per-entry-overflow", profileID: "performance",
            originalOrder: boundedForOverflow,
            sortedByMinimumProjectedPixels: boundedForOverflow))
        XCTAssertEqual(perEntryOverflowPlanner.compatibleLODCacheStats.entries, 0)
        XCTAssertEqual(perEntryOverflowPlanner.compatibleLODCacheStats.aggregateReferences, 0)

        var lazyOverflowPlanner = try RangeResidencyPlanner(
            assets: Self.multiLODRepresentativeAssets(lodCount: 8_000))
        let lazySorted = try XCTUnwrap(lazyOverflowPlanner.compatibleLODCacheTestMaterializeSortedResult(
            prototypeID: "hero", profileID: "performance"))
        XCTAssertEqual(lazySorted.count, 8_000)
        XCTAssertEqual(lazySorted.map(\.id), (0..<8_000).map { "native-\($0)" })
        XCTAssertEqual(lazyOverflowPlanner.compatibleLODCacheStats.entries, 1)
        XCTAssertEqual(lazyOverflowPlanner.compatibleLODCacheStats.aggregateReferences, 8_000)
        XCTAssertEqual(lazyOverflowPlanner.compatibleLODCacheStats.sortEvaluations, 1)
        XCTAssertEqual(lazyOverflowPlanner.compatibleLODCacheStats.sortedHits, 0)
        XCTAssertGreaterThan(lazyOverflowPlanner.compatibleLODCacheStats.fallbacks, 0)

        let bounded = (0..<8_000).map {
            RangeBakedLODVariant(id: "bounded-\($0)", resourceID: "resource-\($0)", triangleCount: 1)
        }
        for index in 0..<16 {
            XCTAssertTrue(planner.compatibleLODCacheTestStore(
                prototypeID: "bounded-\(index)", profileID: "performance", originalOrder: bounded))
        }
        XCTAssertFalse(planner.compatibleLODCacheTestStore(
            prototypeID: "aggregate-overflow", profileID: "performance", originalOrder: oversized.dropLast(3).map { $0 }))
        XCTAssertEqual(planner.compatibleLODCacheStats.entries, 16)
        XCTAssertEqual(planner.compatibleLODCacheStats.aggregateReferences, 128_000)
    }

    func testCompactTurfCandidateIndexProductionAdmissionGatesBypassNonRegularStreams() throws {
        let workload = try Self.actualR65CandidateWorkload()
        let assets = workload.context.visualManifest
        let preset = try XCTUnwrap(assets.cameraPresets.first(where: { $0.id == "camera.follow" }))
        let regularStreamID = try XCTUnwrap(workload.regularStreamIDs.first)
        let sparseStreamID = try XCTUnwrap(assets.resources.first {
            $0.kind == .turfSpatialStream &&
            ($0.turfSpatial?.sparseLODResources?.isEmpty == false)
        }?.id)
        let meshOnlyStreamID = try XCTUnwrap(assets.resources.first {
            $0.kind == .turfSpatialStream && $0.turfSpatial?.meshOnlySparse == true
        }?.id)

        struct GateCase {
            let label: String
            let assets: RangeBakedAssetManifest
            let streamID: String
            let roleScopedShadowSelection: RangeRoleScopedShadowSelection?
            let forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?
            let expectsRoleScope: Bool
        }

        let qualityForestPolicy = RangeEffectiveForestShadowMaterialPolicy(
            enabled: true,
            profileID: "quality",
            selectedPackedResourceID: "forest-receiver-shadow-quality-packed-v3")
        let cases = [
            GateCase(label: "sparse", assets: assets, streamID: sparseStreamID,
                     roleScopedShadowSelection: nil, forestShadowPolicy: nil,
                     expectsRoleScope: false),
            GateCase(label: "mesh-only", assets: assets, streamID: meshOnlyStreamID,
                     roleScopedShadowSelection: nil, forestShadowPolicy: nil,
                     expectsRoleScope: false),
            GateCase(label: "operation-sidecar",
                     assets: try Self.actualR65ManifestReplacingTurfOperation(
                        in: assets, streamID: regularStreamID, mode: .pointDiagnosticSidecar),
                     streamID: regularStreamID, roleScopedShadowSelection: nil,
                     forestShadowPolicy: nil, expectsRoleScope: false),
            GateCase(label: "unqualified-operation",
                     assets: try Self.actualR65ManifestReplacingTurfOperation(
                        in: assets, streamID: regularStreamID, mode: .unqualified),
                     streamID: regularStreamID, roleScopedShadowSelection: nil,
                     forestShadowPolicy: nil, expectsRoleScope: false),
            GateCase(label: "role-scoped-regular", assets: assets,
                     streamID: regularStreamID,
                     roleScopedShadowSelection: assets.roleScopedShadowSelection,
                     forestShadowPolicy: qualityForestPolicy,
                     expectsRoleScope: true)
        ]

        for gateCase in cases {
            let cellID = try XCTUnwrap(gateCase.assets.cells.first {
                $0.staticResourceIDs.contains(gateCase.streamID)
            }?.id, gateCase.label)
            let sample = Self.actualR65Sample(
                preset: preset,
                // The role projection is authored over the ordinary cell
                // grid, while this probe's turf stream lives in its own
                // compact cell. A role projection is tested on its authored
                // receiver cell; mixing the compact turf cell would make the
                // role's complete receiver table fail closed by design.
                cellIDs: gateCase.expectsRoleScope
                    ? ["cell-x-001-z-001"]
                    : [cellID])

            var enabled = try RangeResidencyPlanner(assets: gateCase.assets)
            var enabledDecision: RangeResidencyDecision?
            var enabledError: String?
            do {
                enabledDecision = try enabled.update(
                    samples: [sample], currentTimeSeconds: 0,
                    profileID: "quality", residentResourceIDs: [], nowSeconds: 0,
                    forestShadowPolicy: gateCase.forestShadowPolicy,
                    roleScopedShadowSelection: gateCase.roleScopedShadowSelection)
            } catch {
                enabledError = String(describing: error)
            }

            var uncached = try RangeResidencyPlanner(assets: gateCase.assets)
            uncached.compactTurfCandidateMemoEnabledForTesting = false
            var uncachedDecision: RangeResidencyDecision?
            var uncachedError: String?
            do {
                uncachedDecision = try uncached.update(
                    samples: [sample], currentTimeSeconds: 0,
                    profileID: "quality", residentResourceIDs: [], nowSeconds: 0,
                    forestShadowPolicy: gateCase.forestShadowPolicy,
                    roleScopedShadowSelection: gateCase.roleScopedShadowSelection)
            } catch {
                uncachedError = String(describing: error)
            }

            let decisionDifferences: String
            if let enabledDecision, let uncachedDecision {
                decisionDifferences = Self.decisionDifferenceSummary(enabledDecision, uncachedDecision)
                XCTAssertTrue(
                    decisionDifferences.isEmpty || decisionDifferences == "conservativeCasterBounds",
                    "Only unordered conservative caster bounds may differ for \(gateCase.label): \(decisionDifferences)")
            } else {
                decisionDifferences = "nil"
                XCTAssertNil(enabledDecision, gateCase.label)
                XCTAssertNil(uncachedDecision, gateCase.label)
            }
            XCTAssertEqual(enabledError, uncachedError, gateCase.label)
            XCTAssertEqual(enabled.compactTurfCandidateMemoStats.entries, 0, gateCase.label)
            XCTAssertEqual(enabled.compactTurfCandidateMemoStats.hits, 0, gateCase.label)
            XCTAssertEqual(enabled.compactTurfCandidateMemoStats.misses, 0, gateCase.label)
            XCTAssertEqual(enabled.compactTurfCandidateMemoStats.fallbacks, 0, gateCase.label)
            print("compact-turf-candidate-production-gate label=\(gateCase.label) "
                  + "stream=\(gateCase.streamID) "
                  + "outcome=\(enabledError ?? "success") entries=\(enabled.compactTurfCandidateMemoStats.entries) "
                  + "hits=\(enabled.compactTurfCandidateMemoStats.hits) "
                  + "selection_policy=\(enabledDecision?.selectionPolicyIdentity != nil) "
                  + "decision_differences=\(decisionDifferences) "
                  + "parity=\((decisionDifferences.isEmpty || decisionDifferences == "conservativeCasterBounds") && enabledError == uncachedError)")
        }
    }

    func testCompactTurfCandidateIndexRechecksPermitAfterWarmUse() throws {
        var planner = try RangeResidencyPlanner(
            assets: Self.representativeAssets(), permittedResourceIDs: ["hero-model"])
        var errors: [String] = []
        for nowSeconds in [0.0, 1.0] {
            XCTAssertThrowsError(try planner.update(
                samples: [Self.sample], currentTimeSeconds: 0,
                profileID: "performance", residentResourceIDs: [], nowSeconds: nowSeconds)) { error in
                    errors.append(String(describing: error))
                }
        }
        XCTAssertEqual(errors, [
            "resourceOutsidePermit(\"base-color\")",
            "resourceOutsidePermit(\"base-color\")"
        ])
        XCTAssertGreaterThan(planner.compactTurfCandidateMemoStats.hits, 0)
        XCTAssertEqual(planner.compactTurfCandidateMemoStats.entries, 1)
    }

    func testCompactTurfCandidateIndexValueCopiesAndNewPlannersStartEmpty() throws {
        let seed = try RangeResidencyPlanner(assets: Self.representativeAssets())
        var updated = seed
        _ = try updated.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        XCTAssertEqual(seed.compactTurfCandidateMemoStats.entries, 0)
        XCTAssertEqual(updated.compactTurfCandidateMemoStats.entries, 1)

        var copied = updated
        _ = try copied.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        XCTAssertGreaterThan(copied.compactTurfCandidateMemoStats.hits, 0)
        XCTAssertEqual(updated.compactTurfCandidateMemoStats.hits, 0)

        var newPlanner = try RangeResidencyPlanner(assets: Self.representativeAssets())
        _ = try newPlanner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        XCTAssertEqual(newPlanner.compactTurfCandidateMemoStats.hits, 0)
        XCTAssertEqual(newPlanner.compactTurfCandidateMemoStats.misses, 1)
    }

    func testWarmMemoPreservesDecisionAndReportsHits() throws {
        var planner = try Self.planner()
        let first = try planner.update(
            samples: [Self.sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 0)
        let cold = planner.dependencyMemoStats

        let second = try planner.update(
            samples: [Self.sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 1)
        let warm = planner.dependencyMemoStats

        XCTAssertEqual(first, second)
        XCTAssertGreaterThan(cold.misses, 0)
        XCTAssertGreaterThan(warm.hits, cold.hits)
        XCTAssertEqual(warm.evictions, 0)
        XCTAssertGreaterThan(warm.entries, 0)
    }

    func testDisabledMemoUsesTheSameUncachedDecision() throws {
        let seed = try Self.planner()
        var memoPlanner = seed
        let memoDecision = try memoPlanner.update(
            samples: [Self.sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 0)

        var uncachedPlanner = seed
        uncachedPlanner.dependencyMemoEnabledForTesting = false
        let uncachedDecision = try uncachedPlanner.update(
            samples: [Self.sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 0)

        XCTAssertEqual(memoDecision, uncachedDecision)
        XCTAssertEqual(uncachedPlanner.dependencyMemoStats.entries, 0)
        XCTAssertGreaterThan(uncachedPlanner.dependencyMemoStats.disabledExpansions, 0)
    }

    func testWarmAndDisabledCopiesMatchFromTheSamePriorPlannerState() throws {
        var seeded = try Self.planner()
        _ = try seeded.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        var warm = seeded
        var uncached = seeded
        uncached.dependencyMemoEnabledForTesting = false
        let warmDecision = try warm.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        let uncachedDecision = try uncached.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)

        XCTAssertEqual(warmDecision, uncachedDecision)
        XCTAssertGreaterThan(warm.dependencyMemoStats.hits, seeded.dependencyMemoStats.hits)
        XCTAssertGreaterThan(uncached.dependencyMemoStats.disabledExpansions, 0)
    }

    func testPermitAuthorityIsRecheckedOnWarmPath() throws {
        var planner = try RangeResidencyPlanner(
            assets: Self.assets(), permittedResourceIDs: Set(["hero-model"]))

        var observedErrors: [String] = []
        for _ in 0..<2 {
            XCTAssertThrowsError(try planner.update(
                samples: [Self.sample], currentTimeSeconds: 0,
                profileID: "performance", residentResourceIDs: [], nowSeconds: 0)) { error in
                observedErrors.append(String(describing: error))
                XCTAssertEqual(error as? RangeResidencyPlannerError,
                               .resourceOutsidePermit("base-color"))
            }
        }
        XCTAssertGreaterThan(planner.dependencyMemoStats.hits, 0)
        XCTAssertEqual(observedErrors, [
            "resourceOutsidePermit(\"base-color\")",
            "resourceOutsidePermit(\"base-color\")"
        ])
        print("dependency-memo-error-sha256=\(Self.sha256(observedErrors.joined(separator: "\\n")))")
    }

    func testMeasuredWorkingSetWarmsWithoutEviction() throws {
        var planner = try Self.planner(extraHeroDependencies: 900)
        let coldStart = DispatchTime.now().uptimeNanoseconds
        let first = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let coldMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - coldStart) / 1_000_000
        let cold = planner.dependencyMemoStats
        let warmStart = DispatchTime.now().uptimeNanoseconds
        let second = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        let warmMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - warmStart) / 1_000_000
        let warm = planner.dependencyMemoStats

        XCTAssertEqual(first, second)
        XCTAssertGreaterThanOrEqual(first.requiredResourceIDs.count, 902)
        XCTAssertEqual(warm.evictions, cold.evictions)
        XCTAssertEqual(warm.evictions, 0)
        XCTAssertGreaterThan(warm.hits, cold.hits)
        XCTAssertLessThanOrEqual(warm.entries, 1_024)
        print("dependency-memo-benchmark cold_ms=\(coldMilliseconds) warm_ms=\(warmMilliseconds) "
              + "cold_hits=\(cold.hits) cold_misses=\(cold.misses) warm_hits=\(warm.hits) "
              + "warm_misses=\(warm.misses) evictions=\(warm.evictions) aggregate_ids=\(warm.aggregateIDs) "
              + "cold_decision_sha256=\(Self.decisionChecksum(first)) warm_decision_sha256=\(Self.decisionChecksum(second))")
    }

    func testRealisticPrototypeMaterialExpansionWarmsWithParity() throws {
        let seed = try RangeResidencyPlanner(assets: Self.realisticAssets(entryCount: 450))
        var uncached = seed
        uncached.dependencyMemoEnabledForTesting = false
        let uncachedStart = DispatchTime.now().uptimeNanoseconds
        let uncachedDecision = try uncached.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let uncachedMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - uncachedStart) / 1_000_000

        var memo = seed
        let coldStart = DispatchTime.now().uptimeNanoseconds
        let coldDecision = try memo.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let coldMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - coldStart) / 1_000_000
        let cold = memo.dependencyMemoStats
        let warmStart = DispatchTime.now().uptimeNanoseconds
        let warmDecision = try memo.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 1)
        let warmMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - warmStart) / 1_000_000
        let warm = memo.dependencyMemoStats

        XCTAssertEqual(uncachedDecision, coldDecision)
        XCTAssertEqual(coldDecision, warmDecision)
        XCTAssertGreaterThan(cold.entries, 400)
        XCTAssertLessThanOrEqual(cold.entries, 918)
        XCTAssertLessThanOrEqual(cold.aggregateIDs, 131_072)
        XCTAssertEqual(cold.evictions, 0)
        XCTAssertGreaterThan(warm.hits, cold.hits)
        print("dependency-memo-realistic-benchmark uncached_ms=\(uncachedMilliseconds) "
              + "cold_ms=\(coldMilliseconds) warm_ms=\(warmMilliseconds) "
              + "cold_entries=\(cold.entries) cold_misses=\(cold.misses) warm_hits=\(warm.hits) "
              + "aggregate_ids=\(warm.aggregateIDs) cold_decision_sha256=\(Self.decisionChecksum(coldDecision)) "
              + "uncached_decision_sha256=\(Self.decisionChecksum(uncachedDecision))")
    }

    func testPolicyAndProfileInputsDoNotReuseDifferentDependencyKeys() throws {
        let seed = try RangeResidencyPlanner(assets: Self.forestAssets())
        let cases: [(String, RangeEffectiveForestShadowMaterialPolicy, Set<String>, Set<String>)] = [
            ("disabled",
             RangeEffectiveForestShadowMaterialPolicy(enabled: false),
             ["forest-authored", "forest-packed-a", "forest-packed-b"], []),
            ("qualified-a",
             RangeEffectiveForestShadowMaterialPolicy(
                enabled: true, profileID: "performance",
                selectedPackedResourceID: "forest-packed-a",
                qualifiedMaterialIDs: ["hero-forest-material"]),
             ["forest-authored", "forest-packed-b"], ["forest-packed-a"]),
            ("qualified-b",
             RangeEffectiveForestShadowMaterialPolicy(
                enabled: true, profileID: "performance",
                selectedPackedResourceID: "forest-packed-b",
                qualifiedMaterialIDs: ["hero-forest-material"]),
             ["forest-authored", "forest-packed-a"], ["forest-packed-b"]),
            ("unqualified-material",
             RangeEffectiveForestShadowMaterialPolicy(
                enabled: true, profileID: "performance",
                selectedPackedResourceID: "forest-packed-a",
                qualifiedMaterialIDs: ["other-material"]),
             ["forest-packed-a", "forest-packed-b"], ["forest-authored"])
        ]

        for (label, policy, absentIDs, presentIDs) in cases {
            var memoPlanner = seed
            var uncachedPlanner = seed
            uncachedPlanner.dependencyMemoEnabledForTesting = false
            let memoDecision = try memoPlanner.update(
                samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
                residentResourceIDs: [], nowSeconds: 0, forestShadowPolicy: policy)
            let uncachedDecision = try uncachedPlanner.update(
                samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
                residentResourceIDs: [], nowSeconds: 0, forestShadowPolicy: policy)
            XCTAssertEqual(memoDecision, uncachedDecision, label)
            for id in absentIDs {
                XCTAssertFalse(memoDecision.requiredResourceIDs.contains(id), label)
            }
            for id in presentIDs {
                XCTAssertTrue(memoDecision.requiredResourceIDs.contains(id), label)
            }
            if label.hasPrefix("qualified") {
                XCTAssertFalse(memoDecision.requiredResourceIDs.contains("forest-authored"), label)
            }
        }
    }

    func testOversizedDependencyEntryFallsBackWithoutDroppingIDs() throws {
        let seed = try Self.planner(extraHeroDependencies: 9_000)
        var planner = seed
        var uncachedPlanner = seed
        uncachedPlanner.dependencyMemoEnabledForTesting = false
        let decision = try planner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)
        let uncachedDecision = try uncachedPlanner.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        XCTAssertEqual(decision, uncachedDecision)
        XCTAssertGreaterThanOrEqual(decision.requiredResourceIDs.count, 9_002)
        XCTAssertGreaterThan(planner.dependencyMemoStats.oversizedFallbacks, 0)
        XCTAssertLessThanOrEqual(planner.dependencyMemoStats.entries, 1_024)
        XCTAssertGreaterThan(planner.dependencyMemoStats.evictions, 0)
        XCTAssertEqual(try Self.planner().dependencyMemoStats.entries, 0)
    }

    func testPlannerValueCopyDoesNotShareMemoState() throws {
        let original = try Self.planner()
        var updated = original
        _ = try updated.update(
            samples: [Self.sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0)

        XCTAssertGreaterThan(updated.dependencyMemoStats.entries, 0)
        XCTAssertEqual(original.dependencyMemoStats.entries, 0)
        XCTAssertEqual(original.dependencyMemoStats.hits, 0)
    }

    func testMemoTouchUpdatesActualLRUAndEvictsLeastRecentlyUsedEntry() throws {
        var planner = try Self.planner()
        for index in 0..<1_024 {
            XCTAssertTrue(planner.dependencyMemoTestStore(
                resourceID: "key-\(index)", dependencies: ["dependency-\(index)"]))
        }

        let untouchedCopyState = planner.dependencyMemoTestSnapshot
        var copy = planner
        XCTAssertEqual(copy.dependencyMemoTestLookup(resourceID: "key-1"), ["dependency-1"])
        XCTAssertEqual(planner.dependencyMemoTestSnapshot, untouchedCopyState)

        XCTAssertEqual(planner.dependencyMemoTestLookup(resourceID: "key-0"), ["dependency-0"])
        XCTAssertTrue(planner.dependencyMemoTestStore(
            resourceID: "key-new", dependencies: ["dependency-new"]))

        let snapshot = planner.dependencyMemoTestSnapshot
        XCTAssertEqual(snapshot.entries, 1_024)
        XCTAssertEqual(snapshot.aggregateIDs, 1_024)
        XCTAssertNil(snapshot.accessOrdinals[Self.memoLabel("key-1")])
        XCTAssertNotNil(snapshot.accessOrdinals[Self.memoLabel("key-0")])
        XCTAssertNotNil(snapshot.accessOrdinals[Self.memoLabel("key-new")])
        XCTAssertEqual(planner.dependencyMemoTestLookup(resourceID: "key-1"), nil)
        XCTAssertEqual(planner.dependencyMemoTestSnapshot.evictions, 1)
    }

    func testMemoKeyRetainsFullProfileAndForestPolicyIdentity() throws {
        var planner = try Self.planner()
        let policyA = RangeEffectiveForestShadowMaterialPolicy(
            enabled: true, profileID: "performance",
            selectedPackedResourceID: "packed-a", qualifiedMaterialIDs: ["material-a"])
        let policyB = RangeEffectiveForestShadowMaterialPolicy(
            enabled: true, profileID: "performance",
            selectedPackedResourceID: "packed-b", qualifiedMaterialIDs: ["material-b"])

        XCTAssertTrue(planner.dependencyMemoTestStore(
            resourceID: "same-resource", fixedFanProfileID: "profile-a",
            forestShadowPolicy: policyA, dependencies: ["a"]))
        XCTAssertTrue(planner.dependencyMemoTestStore(
            resourceID: "same-resource", fixedFanProfileID: "profile-b",
            forestShadowPolicy: policyA, dependencies: ["b"]))
        XCTAssertTrue(planner.dependencyMemoTestStore(
            resourceID: "same-resource", fixedFanProfileID: "profile-a",
            forestShadowPolicy: policyB, dependencies: ["c"]))

        XCTAssertEqual(planner.dependencyMemoTestLookup(
            resourceID: "same-resource", fixedFanProfileID: "profile-a",
            forestShadowPolicy: policyA), ["a"])
        XCTAssertEqual(planner.dependencyMemoTestLookup(
            resourceID: "same-resource", fixedFanProfileID: "profile-b",
            forestShadowPolicy: policyA), ["b"])
        XCTAssertEqual(planner.dependencyMemoTestLookup(
            resourceID: "same-resource", fixedFanProfileID: "profile-a",
            forestShadowPolicy: policyB), ["c"])
        XCTAssertEqual(planner.dependencyMemoTestSnapshot.entries, 3)
    }

    func testMemoAggregateEvictsCompleteEntriesAndPreservesSets() throws {
        var planner = try Self.planner()
        let largeDependencies: (Int) -> Set<String> = { index in
            Set((0..<8_000).map { "dependency-\(index)-\($0)" })
        }
        for index in 0..<16 {
            XCTAssertTrue(planner.dependencyMemoTestStore(
                resourceID: "aggregate-\(index)", dependencies: largeDependencies(index)))
        }
        XCTAssertEqual(planner.dependencyMemoTestSnapshot.aggregateIDs, 128_000)

        let finalDependencies = Set((0..<5_000).map { "final-\($0)" })
        XCTAssertTrue(planner.dependencyMemoTestStore(
            resourceID: "aggregate-final", dependencies: finalDependencies))
        XCTAssertNil(planner.dependencyMemoTestLookup(resourceID: "aggregate-0"))
        XCTAssertEqual(
            planner.dependencyMemoTestLookup(resourceID: "aggregate-1"), largeDependencies(1))
        XCTAssertEqual(
            planner.dependencyMemoTestLookup(resourceID: "aggregate-final"), finalDependencies)
        XCTAssertEqual(planner.dependencyMemoTestSnapshot.evictions, 1)
        XCTAssertEqual(planner.dependencyMemoTestSnapshot.aggregateIDs, 125_000)
    }

    func testMemoOrdinalRebasePreservesExactLRUOrder() throws {
        var planner = try Self.planner()
        for key in ["a", "b", "c"] {
            XCTAssertTrue(planner.dependencyMemoTestStore(
                resourceID: key, dependencies: ["dependency-\(key)"]))
        }
        XCTAssertEqual(planner.dependencyMemoTestLookup(resourceID: "a"), ["dependency-a"])
        planner.dependencyMemoTestSetNextAccessOrdinal(UInt64.max)
        XCTAssertEqual(planner.dependencyMemoTestLookup(resourceID: "c"), ["dependency-c"])

        let ordinals = planner.dependencyMemoTestSnapshot.accessOrdinals
        XCTAssertLessThan(ordinals[Self.memoLabel("b")]!, ordinals[Self.memoLabel("a")]!)
        XCTAssertLessThan(ordinals[Self.memoLabel("a")]!, ordinals[Self.memoLabel("c")]!)
        XCTAssertEqual(planner.dependencyMemoTestLookup(resourceID: "b"), ["dependency-b"])
    }

    func testWorkerPublishesMemoOnlyOnAcceptedVerifiedChildPlan() throws {
        let original = try Self.planner()
        let request = RangeResidencyPlanningRequest(
            planner: original, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 0,
            usesVerifiedChildPartitions: true)
        let first = try RangeResidencyPlanningWorker.plan(request)
        XCTAssertGreaterThan(first.planner.dependencyMemoStats.entries, 0)

        let warmRequest = RangeResidencyPlanningRequest(
            planner: first.planner, samples: [Self.sample], currentTimeSeconds: 0,
            profileID: "performance", residentResourceIDs: [], nowSeconds: 1,
            usesVerifiedChildPartitions: true)
        let warm = try RangeResidencyPlanningWorker.plan(warmRequest)
        XCTAssertGreaterThan(warm.planner.dependencyMemoStats.hits, 0)
        XCTAssertEqual(first.decision, warm.decision)

        XCTAssertThrowsError(try RangeResidencyPlanningWorker.plan(request) {
            throw CancellationError()
        }) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(original.dependencyMemoStats.entries, 0)
    }

    private static let sample = RangeCameraSample(
        timeSeconds: 0,
        positionRealityKit: Vector3D(0, 0, 5),
        lookAtRealityKit: Vector3D(0, 0, 0),
        upRealityKit: Vector3D(0, 1, 0),
        verticalFOVDegrees: 60,
        aspect: 1,
        nearMeters: 0.05,
        farMeters: 100,
        viewportHeightPixels: 1000,
        cellIDs: ["cell"])

    private static func sample(at timeSeconds: Double) -> RangeCameraSample {
        RangeCameraSample(
            timeSeconds: timeSeconds,
            positionRealityKit: sample.positionRealityKit,
            lookAtRealityKit: sample.lookAtRealityKit,
            upRealityKit: sample.upRealityKit,
            verticalFOVDegrees: sample.verticalFOVDegrees,
            aspect: sample.aspect,
            nearMeters: sample.nearMeters,
            farMeters: sample.farMeters,
            viewportHeightPixels: sample.viewportHeightPixels,
            cellIDs: sample.cellIDs,
            lightBucketID: sample.lightBucketID,
            contextAuthority: sample.contextAuthority)
    }

    private static func decisionChecksum(_ decision: RangeResidencyDecision) -> String {
        let canonicalCasterBounds = decision.conservativeCasterBounds
            .map { String(describing: $0) }
            .sorted()
            .joined(separator: "|")
        let parts = [
            "visibleCellIDs=\(sorted(decision.visibleCellIDs))",
            "requiredResourceIDs=\(sorted(decision.requiredResourceIDs))",
            "admissionResourceIDs=\(sorted(decision.admissionResourceIDs))",
            "preloadResourceIDs=\(sorted(decision.preloadResourceIDs))",
            "evictableResourceIDs=\(sorted(decision.evictableResourceIDs))",
            "selectedLODByPrototype=\(sorted(decision.selectedLODByPrototype))",
            "selectedLODByInstance=\(sorted(decision.selectedLODByInstance))",
            "selectedFixedFanViewByPrototype=\(sorted(decision.selectedFixedFanViewByPrototype))",
            "selectedFixedFanSecondaryViewByPrototype=\(sorted(decision.selectedFixedFanSecondaryViewByPrototype))",
            "selectedFixedFanViewByInstance=\(sorted(decision.selectedFixedFanViewByInstance))",
            "selectedFixedFanSecondaryViewByInstance=\(sorted(decision.selectedFixedFanSecondaryViewByInstance))",
            "selectedFixedFanInvariantIdentityByPrototype=\(sorted(decision.selectedFixedFanInvariantIdentityByPrototype))",
            "selectedFixedFanInvariantIdentityByInstance=\(sorted(decision.selectedFixedFanInvariantIdentityByInstance))",
            "estimatedRequiredBytes=\(decision.estimatedRequiredBytes)",
            "estimatedDecodedBytesByResource=\(sorted(decision.estimatedDecodedBytesByResource))",
            "effectiveResourceCosts=\(String(describing: decision.effectiveResourceCosts))",
            "maxConcurrentLoads=\(decision.maxConcurrentLoads)",
            "warmCacheLimitBytes=\(decision.warmCacheLimitBytes)",
            "admittedThroughTimeSeconds=\(decision.admittedThroughTimeSeconds)",
            "movementLeaseReady=\(decision.movementLeaseReady)",
            "visibleInstanceIDs=\(sorted(decision.visibleInstanceIDs))",
            "selectedInstanceIDs=\(sorted(decision.selectedInstanceIDs))",
            "selectedStaticResourceIDs=\(sorted(decision.selectedStaticResourceIDs))",
            "selectedSunAInstanceIDs=\(sorted(decision.selectedSunAInstanceIDs))",
            "selectedSunAStaticResourceIDs=\(sorted(decision.selectedSunAStaticResourceIDs))",
            "selectedSunBInstanceIDs=\(sorted(decision.selectedSunBInstanceIDs))",
            "selectedSunBStaticResourceIDs=\(sorted(decision.selectedSunBStaticResourceIDs))",
            "activeReceiverScopeBounds=\(String(describing: decision.activeReceiverScopeBounds))",
            "selectionPolicyIdentity=\(decision.selectionPolicyIdentity ?? "<nil>")",
            "profileQualificationIdentity=\(decision.profileQualificationIdentity ?? "<nil>")",
            "usesVerifiedChildPartitions=\(decision.usesVerifiedChildPartitions)",
            "assemblyCellIDs=\(sorted(decision.assemblyCellIDs))",
            "assemblyInstanceIDs=\(sorted(decision.assemblyInstanceIDs))",
            "conservativeCasterCellIDs=\(sorted(decision.conservativeCasterCellIDs))",
            "conservativeCasterBounds=\(canonicalCasterBounds)"
        ].joined(separator: "\n")
        return sha256(parts)
    }

    private static func canonicalBounds(_ bounds: [RangeTurfBounds]) -> [[Double]] {
        bounds.map { bound in
            [bound.minimum.x, bound.minimum.y, bound.minimum.z,
             bound.maximum.x, bound.maximum.y, bound.maximum.z]
        }.sorted { lhs, rhs in
            for index in lhs.indices where lhs[index] != rhs[index] {
                return lhs[index] < rhs[index]
            }
            return false
        }
    }

    private static func typedDecisionParity(
        _ lhs: RangeResidencyDecision,
        _ rhs: RangeResidencyDecision
    ) -> Bool {
        lhs.visibleCellIDs == rhs.visibleCellIDs &&
        lhs.requiredResourceIDs == rhs.requiredResourceIDs &&
        lhs.admissionResourceIDs == rhs.admissionResourceIDs &&
        lhs.preloadResourceIDs == rhs.preloadResourceIDs &&
        lhs.evictableResourceIDs == rhs.evictableResourceIDs &&
        lhs.selectedLODByPrototype == rhs.selectedLODByPrototype &&
        lhs.selectedLODByInstance == rhs.selectedLODByInstance &&
        lhs.selectedFixedFanViewByPrototype == rhs.selectedFixedFanViewByPrototype &&
        lhs.selectedFixedFanSecondaryViewByPrototype == rhs.selectedFixedFanSecondaryViewByPrototype &&
        lhs.selectedFixedFanViewByInstance == rhs.selectedFixedFanViewByInstance &&
        lhs.selectedFixedFanSecondaryViewByInstance == rhs.selectedFixedFanSecondaryViewByInstance &&
        lhs.selectedFixedFanInvariantIdentityByPrototype == rhs.selectedFixedFanInvariantIdentityByPrototype &&
        lhs.selectedFixedFanInvariantIdentityByInstance == rhs.selectedFixedFanInvariantIdentityByInstance &&
        lhs.estimatedRequiredBytes == rhs.estimatedRequiredBytes &&
        lhs.estimatedDecodedBytesByResource == rhs.estimatedDecodedBytesByResource &&
        lhs.effectiveResourceCosts == rhs.effectiveResourceCosts &&
        lhs.maxConcurrentLoads == rhs.maxConcurrentLoads &&
        lhs.warmCacheLimitBytes == rhs.warmCacheLimitBytes &&
        lhs.admittedThroughTimeSeconds == rhs.admittedThroughTimeSeconds &&
        lhs.movementLeaseReady == rhs.movementLeaseReady &&
        lhs.visibleInstanceIDs == rhs.visibleInstanceIDs &&
        lhs.selectedInstanceIDs == rhs.selectedInstanceIDs &&
        lhs.selectedStaticResourceIDs == rhs.selectedStaticResourceIDs &&
        lhs.selectedSunAInstanceIDs == rhs.selectedSunAInstanceIDs &&
        lhs.selectedSunAStaticResourceIDs == rhs.selectedSunAStaticResourceIDs &&
        lhs.selectedSunBInstanceIDs == rhs.selectedSunBInstanceIDs &&
        lhs.selectedSunBStaticResourceIDs == rhs.selectedSunBStaticResourceIDs &&
        lhs.activeReceiverScopeBounds == rhs.activeReceiverScopeBounds &&
        lhs.selectionPolicyIdentity == rhs.selectionPolicyIdentity &&
        lhs.profileQualificationIdentity == rhs.profileQualificationIdentity &&
        lhs.usesVerifiedChildPartitions == rhs.usesVerifiedChildPartitions &&
        lhs.assemblyCellIDs == rhs.assemblyCellIDs &&
        lhs.assemblyInstanceIDs == rhs.assemblyInstanceIDs &&
        lhs.conservativeCasterCellIDs == rhs.conservativeCasterCellIDs
    }

    private static func decisionDifferenceSummary(
        _ lhs: RangeResidencyDecision,
        _ rhs: RangeResidencyDecision
    ) -> String {
        var differences: [String] = []
        if lhs.visibleCellIDs != rhs.visibleCellIDs { differences.append("visibleCellIDs") }
        if lhs.requiredResourceIDs != rhs.requiredResourceIDs { differences.append("requiredResourceIDs") }
        if lhs.admissionResourceIDs != rhs.admissionResourceIDs { differences.append("admissionResourceIDs") }
        if lhs.preloadResourceIDs != rhs.preloadResourceIDs { differences.append("preloadResourceIDs") }
        if lhs.evictableResourceIDs != rhs.evictableResourceIDs { differences.append("evictableResourceIDs") }
        if lhs.selectedLODByPrototype != rhs.selectedLODByPrototype { differences.append("selectedLODByPrototype") }
        if lhs.selectedLODByInstance != rhs.selectedLODByInstance { differences.append("selectedLODByInstance") }
        if lhs.selectedFixedFanViewByPrototype != rhs.selectedFixedFanViewByPrototype { differences.append("selectedFixedFanViewByPrototype") }
        if lhs.selectedFixedFanSecondaryViewByPrototype != rhs.selectedFixedFanSecondaryViewByPrototype { differences.append("selectedFixedFanSecondaryViewByPrototype") }
        if lhs.selectedFixedFanViewByInstance != rhs.selectedFixedFanViewByInstance { differences.append("selectedFixedFanViewByInstance") }
        if lhs.selectedFixedFanSecondaryViewByInstance != rhs.selectedFixedFanSecondaryViewByInstance { differences.append("selectedFixedFanSecondaryViewByInstance") }
        if lhs.selectedFixedFanInvariantIdentityByPrototype != rhs.selectedFixedFanInvariantIdentityByPrototype { differences.append("selectedFixedFanInvariantIdentityByPrototype") }
        if lhs.selectedFixedFanInvariantIdentityByInstance != rhs.selectedFixedFanInvariantIdentityByInstance { differences.append("selectedFixedFanInvariantIdentityByInstance") }
        if lhs.estimatedRequiredBytes != rhs.estimatedRequiredBytes { differences.append("estimatedRequiredBytes") }
        if lhs.estimatedDecodedBytesByResource != rhs.estimatedDecodedBytesByResource { differences.append("estimatedDecodedBytesByResource") }
        if lhs.effectiveResourceCosts != rhs.effectiveResourceCosts { differences.append("effectiveResourceCosts") }
        if lhs.maxConcurrentLoads != rhs.maxConcurrentLoads { differences.append("maxConcurrentLoads") }
        if lhs.warmCacheLimitBytes != rhs.warmCacheLimitBytes { differences.append("warmCacheLimitBytes") }
        if lhs.admittedThroughTimeSeconds != rhs.admittedThroughTimeSeconds { differences.append("admittedThroughTimeSeconds") }
        if lhs.movementLeaseReady != rhs.movementLeaseReady { differences.append("movementLeaseReady") }
        if lhs.visibleInstanceIDs != rhs.visibleInstanceIDs { differences.append("visibleInstanceIDs") }
        if lhs.selectedInstanceIDs != rhs.selectedInstanceIDs { differences.append("selectedInstanceIDs") }
        if lhs.selectedStaticResourceIDs != rhs.selectedStaticResourceIDs { differences.append("selectedStaticResourceIDs") }
        if lhs.selectedSunAInstanceIDs != rhs.selectedSunAInstanceIDs { differences.append("selectedSunAInstanceIDs") }
        if lhs.selectedSunAStaticResourceIDs != rhs.selectedSunAStaticResourceIDs { differences.append("selectedSunAStaticResourceIDs") }
        if lhs.selectedSunBInstanceIDs != rhs.selectedSunBInstanceIDs { differences.append("selectedSunBInstanceIDs") }
        if lhs.selectedSunBStaticResourceIDs != rhs.selectedSunBStaticResourceIDs { differences.append("selectedSunBStaticResourceIDs") }
        if lhs.activeReceiverScopeBounds != rhs.activeReceiverScopeBounds { differences.append("activeReceiverScopeBounds") }
        if lhs.selectionPolicyIdentity != rhs.selectionPolicyIdentity { differences.append("selectionPolicyIdentity") }
        if lhs.profileQualificationIdentity != rhs.profileQualificationIdentity { differences.append("profileQualificationIdentity") }
        if lhs.assemblyCellIDs != rhs.assemblyCellIDs { differences.append("assemblyCellIDs") }
        if lhs.assemblyInstanceIDs != rhs.assemblyInstanceIDs { differences.append("assemblyInstanceIDs") }
        if lhs.conservativeCasterCellIDs != rhs.conservativeCasterCellIDs { differences.append("conservativeCasterCellIDs") }
        if lhs.conservativeCasterBounds != rhs.conservativeCasterBounds { differences.append("conservativeCasterBounds") }
        return differences.joined(separator: ",")
    }

    private static func memoLabel(_ resourceID: String) -> String {
        "\(resourceID)|profile=none|policy=none"
    }

    private static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func sorted(_ values: Set<String>) -> String {
        values.sorted().joined(separator: ",")
    }

    private static func sorted(_ values: Set<String>?) -> String {
        values.map(sorted) ?? "<nil>"
    }

    private static func sorted(_ values: [String: String]) -> String {
        values.keys.sorted().map { "\($0)=\(values[$0]!)" }.joined(separator: ",")
    }

    private static func sorted(_ values: [String: Int64]) -> String {
        values.keys.sorted().map { "\($0)=\(values[$0]!)" }.joined(separator: ",")
    }

    private static func planner(extraHeroDependencies: Int = 0) throws -> RangeResidencyPlanner {
        try RangeResidencyPlanner(assets: assets(extraHeroDependencies: extraHeroDependencies))
    }

    private struct ActualR65CandidateWorkload {
        let context: Native29RangeSourceContext
        let regularStreamIDs: [String]
        let regularCellIDs: [String]
        let regularCellReferenceCount: Int
        let samples: [RangeCameraSample]
        let resourcePassEstimate: Int
        let eligibleLookupEstimate: Int
        let rawGeometryExpansionEstimate: Int
    }

    private enum ActualR65CandidateWorkloadError: Error, CustomStringConvertible {
        case unexpectedSourceShape(streamIDs: [String], cellReferences: Int)
        case missingCameraPreset

        var description: String {
            switch self {
            case let .unexpectedSourceShape(streamIDs, cellReferences):
                return "unexpected Native29 R65 regular source shape: streams=\(streamIDs) refs=\(cellReferences)"
            case .missingCameraPreset:
                return "Native29 R65 manifest has no camera.follow preset"
            }
        }
    }

    private enum ActualR65TurfOperationMutation {
        case pointDiagnosticSidecar
        case unqualified
    }

    private static let actualR65PackageRoot =
        ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_R65_PACKAGE_ROOT"]
        ?? "/private/var/empty/OPSLaunch/native29-r65-package"

    private static let actualR65RegularStreamIDs: Set<String> = [
        "turf-stream-TurfPoints_backdrop_rough",
        "turf-stream-TurfPoints_fringe",
        "turf-stream-TurfPoints_green",
        "turf-stream-TurfPoints_Pass24_fringe",
        "turf-stream-TurfPoints_Pass24_green"
    ]

    private static func actualR65CandidateWorkload() throws -> ActualR65CandidateWorkload {
        let rootURL = URL(fileURLWithPath: actualR65PackageRoot, isDirectory: true)
        guard FileManager.default.fileExists(atPath: rootURL.path) else {
            throw XCTSkip("Native29 R65 accepted package is unavailable at \(rootURL.path)")
        }
        let context = try Native29RangeSourceContext.load(rootURL: rootURL)
        let assets = context.visualManifest
        let regularStreams = assets.resources.filter { resource in
            guard resource.kind == .turfSpatialStream,
                  let stream = resource.turfSpatial,
                  stream.meshOnlySparse != true,
                  !stream.variantPrototypeIDs.isEmpty,
                  let operation = stream.operation else { return false }
            return actualR65RegularStreamIDs.contains(resource.id)
                && stream.admits(.production)
                && operation.stage == "final-instance-stream-v1"
                && operation.status == "source-final-instance-stream-qualified"
                && operation.representation == "final-instance-stream-v1"
                && operation.operationVersion == "pass29.turf-final-instance-stream.v1"
                && operation.admitted
                && operation.operationResourceID == nil
        }.sorted { $0.id < $1.id }
        let regularStreamIDs = regularStreams.map(\.id)

        var regularCellIDs: [String] = []
        var regularCellReferenceCount = 0
        for cell in assets.cells {
            let references = cell.staticResourceIDs.filter { regularStreamIDs.contains($0) }
            regularCellReferenceCount += references.count
            if !references.isEmpty {
                regularCellIDs.append(cell.id)
            }
        }
        regularCellIDs.sort()
        guard Set(regularStreamIDs) == actualR65RegularStreamIDs,
              regularCellReferenceCount == 6_314 else {
            throw ActualR65CandidateWorkloadError.unexpectedSourceShape(
                streamIDs: regularStreamIDs,
                cellReferences: regularCellReferenceCount)
        }

        guard let preset = assets.cameraPresets.first(where: { $0.id == "camera.follow" }) else {
            throw ActualR65CandidateWorkloadError.missingCameraPreset
        }
        let samples = (0..<990).map { index in
            RangeCameraSample(
                timeSeconds: Double(index) * 0.05,
                positionRealityKit: preset.positionRealityKit,
                lookAtRealityKit: preset.lookAtRealityKit,
                upRealityKit: preset.upRealityKit,
                verticalFOVDegrees: preset.verticalFOVDegrees,
                aspect: 390.0 / 844.0,
                nearMeters: preset.nearMeters,
                // The explicit source cell list is the workload authority.
                // Keep the authored camera pose/FOV while constraining the
                // frustum so unrelated global instance rows cannot turn this
                // raw-stream probe into a whole-scene LOD admission.
                farMeters: max(preset.nearMeters, 0.1),
                viewportHeightPixels: 844,
                cellIDs: regularCellIDs,
                lightBucketID: nil,
                contextAuthority: .follow)
        }

        let perReferencePrototypeLODExpansions = regularStreams.reduce(0) { total, resource in
            guard let stream = resource.turfSpatial else { return total }
            let variantExpansions = stream.variantPrototypeIDs.values.reduce(0) { subtotal, prototypeID in
                subtotal + (assets.prototypes.first(where: { $0.id == prototypeID })?.lods.count ?? 0)
            }
            return total + variantExpansions
        }
        let movementPassEstimate = samples.filter {
            $0.timeSeconds > 0 && $0.timeSeconds <= 0.15 + 1e-9
        }.count
        let prefetchPassEstimate = samples.filter {
            $0.timeSeconds > 0.15 + 1e-9
        }.count
        let resourcePassEstimate = 1 + min(3, movementPassEstimate) + min(24, prefetchPassEstimate)
        return ActualR65CandidateWorkload(
            context: context,
            regularStreamIDs: regularStreamIDs,
            regularCellIDs: regularCellIDs,
            regularCellReferenceCount: regularCellReferenceCount,
            samples: samples,
            resourcePassEstimate: resourcePassEstimate,
            eligibleLookupEstimate: regularCellReferenceCount * resourcePassEstimate,
            rawGeometryExpansionEstimate: regularCellReferenceCount
                * resourcePassEstimate * perReferencePrototypeLODExpansions)
    }

    private static func actualR65Sample(
        preset: RangeBakedCameraPreset,
        cellIDs: [String]
    ) -> RangeCameraSample {
        RangeCameraSample(
            timeSeconds: 0,
            positionRealityKit: preset.positionRealityKit,
            lookAtRealityKit: preset.lookAtRealityKit,
            upRealityKit: preset.upRealityKit,
            verticalFOVDegrees: preset.verticalFOVDegrees,
            aspect: 390.0 / 844.0,
            nearMeters: preset.nearMeters,
            farMeters: max(preset.nearMeters, 0.1),
            viewportHeightPixels: 844,
            cellIDs: cellIDs,
            lightBucketID: nil,
            contextAuthority: .follow)
    }

    private static func actualR65ManifestReplacingTurfOperation(
        in manifest: RangeBakedAssetManifest,
        streamID: String,
        mode: ActualR65TurfOperationMutation
    ) throws -> RangeBakedAssetManifest {
        let encoded = try JSONEncoder().encode(manifest)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var resources = try XCTUnwrap(object["resources"] as? [[String: Any]])
        guard let resourceIndex = resources.firstIndex(where: {
            ($0["id"] as? String) == streamID
        }) else {
            throw ActualR65CandidateWorkloadError.unexpectedSourceShape(
                streamIDs: [], cellReferences: 0)
        }
        var resource = resources[resourceIndex]
        var turfSpatial = try XCTUnwrap(resource["turfSpatial"] as? [String: Any])
        switch mode {
        case .pointDiagnosticSidecar:
            var operation = try XCTUnwrap(turfSpatial["operation"] as? [String: Any])
            let sidecarID = "turf-operation-sidecar-fixture"
            operation["stage"] = "point-diagnostic-operation-v1"
            operation["status"] = "point-diagnostic-only"
            operation["representation"] = "point-diagnostic-v1"
            operation["operationResourceID"] = sidecarID
            operation["operationVersion"] = "pass29.turf-point-operation.v1"
            operation["admitted"] = false
            turfSpatial["operation"] = operation
            var dependencies = (resource["dependencies"] as? [String]) ?? []
            dependencies.append(sidecarID)
            resource["dependencies"] = dependencies
            let sidecarDescriptor: [String: Any] = [
                "schemaVersion": "pass29.turf-point-operation.v1",
                "operationPath": "turf-operation-sidecar-fixture.p29ops",
                "operationSHA256": String(repeating: "e", count: 64),
                "sourceHash": try XCTUnwrap(turfSpatial["sourceHash"] as? String),
                "recordBytes": try XCTUnwrap(turfSpatial["recordBytes"] as? Int),
                "headerBytes": try XCTUnwrap(turfSpatial["headerBytes"] as? Int),
                "pointCount": try XCTUnwrap(turfSpatial["pointCount"] as? Int),
                "blockRecords": try XCTUnwrap(turfSpatial["blockRecords"] as? Int),
                "coordinateSystem": "realityKitYUp",
                "fieldEncoding": "point-anchor-compression-lift-trim-v1",
                "indexDecodedBytes": try XCTUnwrap(turfSpatial["indexDecodedBytes"] as? Int),
                "maxBlockDecodedBytes": try XCTUnwrap(turfSpatial["maxBlockDecodedBytes"] as? Int),
                "maxResidentBytes": try XCTUnwrap(turfSpatial["maxResidentBytes"] as? Int),
                "sourceOperationReceiptSHA256": try XCTUnwrap(operation["sourceOperationReceiptSHA256"] as? String),
                "prototypeBindingSHA256": try XCTUnwrap(operation["prototypeBindingSHA256"] as? String),
                "materialBindingSHA256": try XCTUnwrap(operation["materialBindingSHA256"] as? String),
                "lodBindingSHA256": try XCTUnwrap(operation["lodBindingSHA256"] as? String)
            ]
            let sidecarResource: [String: Any] = [
                "id": sidecarID,
                "kind": "turfOperationFields",
                // Manifest resources are JSON descriptors; operationPath above
                // identifies the byte-range sidecar payload itself.
                "path": "turf-operation-sidecar-fixture.json",
                "sha256": String(repeating: "f", count: 64),
                "dependencies": [],
                "residencyGroup": "fixture",
                "estimatedDecodedBytes": try XCTUnwrap(turfSpatial["indexDecodedBytes"] as? Int),
                "triangleCount": 0,
                "submissionCount": 1,
                "turfOperationFields": sidecarDescriptor
            ]
            resources.append(sidecarResource)
        case .unqualified:
            turfSpatial.removeValue(forKey: "operation")
        }
        resource["turfSpatial"] = turfSpatial
        resources[resourceIndex] = resource
        object["resources"] = resources
        let mutated = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try JSONDecoder().decode(RangeBakedAssetManifest.self, from: mutated).validated()
    }

    private static func assets(extraHeroDependencies: Int = 0) -> RangeBakedAssetManifest {
        let source = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        let heroSHA = String(repeating: "a", count: 64)
        var resources = [
            RangeBakedResource(
                id: "hero-model", kind: .model, path: "hero.usdz", sha256: heroSHA,
                dependencies: (0..<extraHeroDependencies).map { "extra-\($0)" },
                residencyGroup: "fixture", estimatedDecodedBytes: 64, triangleCount: 1),
            RangeBakedResource(
                id: "base-color", kind: .texture, path: "base.png",
                sha256: String(repeating: "b", count: 64), residencyGroup: "fixture",
                estimatedDecodedBytes: 64, width: 1, height: 1, mipLevels: 1,
                colorSpace: "sRGB", semantic: "baseColor", channels: 4)
        ]
        resources.append(contentsOf: (0..<extraHeroDependencies).map {
            RangeBakedResource(
                id: "extra-\($0)", kind: .texture, path: "extra-\($0).bin",
                sha256: String(repeating: "c", count: 64), residencyGroup: "fixture",
                estimatedDecodedBytes: 1)
        })
        let material = RangeBakedMaterial(
            id: "hero-material", mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": "base-color"])
        let prototype = RangeBakedPrototype(
            id: "hero", category: "tree",
            lods: [RangeBakedLODVariant(id: "native", resourceID: "hero-model", minProjectedPixels: 0, triangleCount: 1, textureTier: "fixture")],
            materialBindings: ["slot0": "hero-material"],
            boundsMinimum: Vector3D(-1, -1, -1), boundsMaximum: Vector3D(1, 1, 1))
        let instance = RangeBakedInstance(
            id: "hero-owner", prototypeID: "hero",
            transformColumnMajor: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
            lodID: "native")
        let cell = RangeBakedCell(
            id: "cell", boundsMinimum: Vector3D(-2, -2, -2),
            boundsMaximum: Vector3D(2, 2, 2), instances: [instance], isGlobal: true)
        let assets = RangeBakedAssetManifest(
            sceneID: "dependency-memo-fixture", source: source.source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: resources, materials: [material],
            prototypes: [prototype], cells: [cell], globalCellIDs: ["cell"],
            profiles: source.profiles, cameraPresets: source.cameraPresets,
            anchorsOPS: source.anchorsOPS, physicsScenePath: source.physicsScenePath)
        return assets
    }

    private static func representativeAssets() -> RangeBakedAssetManifest {
        let base = assets()
        let source = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        let hash = String(repeating: "e", count: 64)
        let sourceHash = source.source.blendSHA256
        let operation = RangeBakedTurfOperationAdmission(
            stage: "final-instance-stream-v1",
            status: "source-final-instance-stream-qualified",
            sourceHash: sourceHash,
            representation: "final-instance-stream-v1",
            operationVersion: "pass29.turf-final-instance-stream.v1",
            conformanceEnvelopeM: 1,
            admitted: true,
            sourceOperationReceiptSHA256: hash,
            prototypeBindingSHA256: hash,
            materialBindingSHA256: hash,
            lodBindingSHA256: hash)
        let stream = RangeBakedTurfSpatialStreamDescriptor(
            streamPath: "representative.p29points", streamSHA256: hash, sourceHash: sourceHash,
            headerBytes: 13, recordBytes: 48, pointCount: 32, blockCount: 1,
            blockRecords: 32, cellSizeMeters: 2, indexDecodedBytes: 64,
            maxBlockDecodedBytes: 1_536, maxResidentBytes: 2_048,
            gpuBytesPerInstance: 16, variantPrototypeIDs: ["0": "hero", "1": "hero"],
            operation: operation)
        let streamResource = RangeBakedResource(
            id: "representative-turf", kind: .turfSpatialStream,
            path: "representative.p29.json", sha256: hash,
            residencyGroup: "fixture", estimatedDecodedBytes: 2_048,
            turfSpatial: stream)
        let instances = (0..<32).map { index in
            RangeBakedInstance(
                id: "hero-owner-\(index)", prototypeID: "hero",
                transformColumnMajor: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0,
                                        Double(index) * 0.1, 0, 0, 1],
                lodID: "native")
        }
        let cell = RangeBakedCell(
            id: "cell", boundsMinimum: Vector3D(-2, -2, -2),
            boundsMaximum: Vector3D(20, 2, 2), staticResourceIDs: ["representative-turf"],
            instances: instances, isGlobal: true)
        return RangeBakedAssetManifest(
            sceneID: "dependency-memo-representative-fixture", source: source.source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: base.resources + [streamResource],
            materials: base.materials, prototypes: base.prototypes, cells: [cell],
            globalCellIDs: ["cell"], profiles: source.profiles,
            cameraPresets: source.cameraPresets, anchorsOPS: source.anchorsOPS,
            physicsScenePath: source.physicsScenePath)
    }

    private static func multiLODRepresentativeAssets(lodCount: Int = 3) -> RangeBakedAssetManifest {
        let base = representativeAssets()
        let original = base.prototypes[0]
        let lods: [RangeBakedLODVariant]
        if lodCount == 3 {
            lods = [
                RangeBakedLODVariant(id: "native-high", resourceID: "hero-model", minProjectedPixels: 120, triangleCount: 1, textureTier: "fixture"),
                RangeBakedLODVariant(id: "native-mid", resourceID: "hero-model", minProjectedPixels: 48, triangleCount: 1, textureTier: "fixture"),
                RangeBakedLODVariant(id: "native-low", resourceID: "hero-model", minProjectedPixels: 0, triangleCount: 1, textureTier: "fixture")
            ]
        } else {
            lods = (0..<lodCount).map { index in
                RangeBakedLODVariant(
                    id: "native-\(index)", resourceID: "hero-model",
                    minProjectedPixels: Double(max(0, lodCount - index - 1)),
                    triangleCount: 1, textureTier: "fixture")
            }
        }
        let prototype = RangeBakedPrototype(
            id: original.id, category: original.category, lods: lods,
            materialBindings: original.materialBindings,
            lodMaterialBindings: Dictionary(uniqueKeysWithValues: lods.map { ($0.id, original.materialBindings) }),
            boundsMinimum: original.boundsMinimum, boundsMaximum: original.boundsMaximum,
            sourceMeshbinSHA256: original.sourceMeshbinSHA256,
            fixedFan: original.fixedFan, partitionedChildren: original.partitionedChildren)
        var prototypes = base.prototypes
        prototypes[0] = prototype
        let cells = base.cells.map { cell in
            RangeBakedCell(
                id: cell.id, boundsMinimum: cell.boundsMinimum, boundsMaximum: cell.boundsMaximum,
                staticResourceIDs: cell.staticResourceIDs,
                instances: cell.instances.map {
                    RangeBakedInstance(
                        id: $0.id, prototypeID: $0.prototypeID,
                        transformColumnMajor: $0.transformColumnMajor,
                        lodID: $0.prototypeID == original.id ? lods[0].id : $0.lodID,
                        sourceRandom: $0.sourceRandom,
                        visibilityCellIDs: $0.visibilityCellIDs,
                        lodTransformColumnMajorOverrides: $0.lodTransformColumnMajorOverrides)
                }, neighbors: cell.neighbors, shadowInfluenceCellIDs: cell.shadowInfluenceCellIDs,
                lightingDependencies: cell.lightingDependencies,
                fallbackResourceIDs: cell.fallbackResourceIDs, isGlobal: cell.isGlobal)
        }
        return RangeBakedAssetManifest(
            sceneID: base.sceneID, source: base.source,
            nativeToOPSCalibration: base.nativeToOPSCalibration,
            visualCoordinateSystem: base.visualCoordinateSystem, metersPerUnit: base.metersPerUnit,
            axisTransformApplied: base.axisTransformApplied, resources: base.resources,
            materials: base.materials, prototypes: prototypes, cells: cells,
            globalCellIDs: base.globalCellIDs, profiles: base.profiles,
            cameraPresets: base.cameraPresets, anchorsOPS: base.anchorsOPS,
            physicsScenePath: base.physicsScenePath, attribution: base.attribution,
            lighting: base.lighting, roleScopedShadowSelection: base.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: base.wholeCandidateReconciliationV28)
    }

    private static func forestAssets() -> RangeBakedAssetManifest {
        let base = assets()
        let floor = RangeBakedFloorMaterialBinding(
            sourceMaterialName: "HeroForestFloor",
            microColorResourceID: "forest-micro-color",
            microAOResourceID: "forest-micro-ao",
            heightResourceID: "forest-height",
            macroWorldPaletteResourceID: "forest-palette",
            macroMowingToneResourceID: "forest-mowing",
            sourceCoordinateEncoding: "native-object-xy-from-model-position-v1",
            microMappingScale: TerrainPoint2D(1, 1), microRotationRadians: 0,
            fineScanScale: 1,
            macroMinimumSourceXY: TerrainPoint2D(0, 0),
            macroMaximumSourceXY: TerrainPoint2D(1, 1),
            scanFromMinimum: 0, scanFromMaximum: 1, scanToMinimum: 0, scanToMaximum: 1,
            scanInputClamp: true, roughnessFromMinimum: 0, roughnessFromMaximum: 1,
            roughnessToMinimum: 0, roughnessToMaximum: 1, roughnessInputClamp: true,
            heightFromMinimum: 0, heightFromMaximum: 1, heightToMinimum: 0, heightToMaximum: 1,
            heightInputClamp: true, mowingStrength: 0, ambientOcclusionStrength: 0,
            normalStrength: 1, bumpDistanceMeters: 0.1, sourceZCoverageMeters: 1,
            forestShadowPackedResourceID: "forest-authored",
            forestShadowBoundsNativeXY: [0, 0, 1, 1],
            forestShadowEncoding: "forest-shadow-packed-rgba16float-native-xy-v1")
        let material = RangeBakedMaterial(
            id: "hero-forest-material", mode: .pbr,
            mapResourceIDs: [
                "baseColorResourceID": "base-color",
                "floorMicroColor": "forest-micro-color",
                "floorMicroAO": "forest-micro-ao",
                "floorHeight": "forest-height",
                "floorWorldPalette": "forest-palette",
                "floorMowingTone": "forest-mowing",
                "forestShadowPacked": "forest-authored"
            ], floorField: floor)
        func texture(_ id: String, semantic: String, colorSpace: String,
                     format: String? = nil, estimatedBytes: Int64 = 4) -> RangeBakedResource {
            RangeBakedResource(
                id: id, kind: .texture, path: "\(id).bin",
                sha256: String(repeating: "d", count: 64), residencyGroup: "fixture",
                estimatedDecodedBytes: estimatedBytes, width: 2, height: 2, mipLevels: 1,
                colorSpace: colorSpace, semantic: semantic, channels: 4, format: format)
        }
        let extraResources = [
            texture("forest-authored", semantic: "forest-shadow-packed-rgba16float",
                    colorSpace: "scene-linear", format: "RGBA16Float", estimatedBytes: 32),
            texture("forest-packed-a", semantic: "forest-shadow-packed-rgba16float",
                    colorSpace: "scene-linear", format: "RGBA16Float", estimatedBytes: 32),
            texture("forest-packed-b", semantic: "forest-shadow-packed-rgba16float",
                    colorSpace: "scene-linear", format: "RGBA16Float", estimatedBytes: 32),
            texture("forest-micro-color", semantic: "color", colorSpace: "sRGB"),
            texture("forest-micro-ao", semantic: "scalar", colorSpace: "Non-Color"),
            texture("forest-height", semantic: "height", colorSpace: "Non-Color"),
            texture("forest-palette", semantic: "raw", colorSpace: "scene-linear-HDR"),
            texture("forest-mowing", semantic: "raw", colorSpace: "scene-linear-HDR")
        ]
        let basePrototype = base.prototypes[0]
        let prototype = RangeBakedPrototype(
            id: basePrototype.id, category: basePrototype.category, lods: basePrototype.lods,
            materialBindings: ["slot0": material.id],
            lodMaterialBindings: ["native": ["slot0": material.id]],
            boundsMinimum: basePrototype.boundsMinimum, boundsMaximum: basePrototype.boundsMaximum,
            sourceMeshbinSHA256: basePrototype.sourceMeshbinSHA256,
            fixedFan: basePrototype.fixedFan, partitionedChildren: basePrototype.partitionedChildren)
        return RangeBakedAssetManifest(
            sceneID: base.sceneID, source: base.source,
            nativeToOPSCalibration: base.nativeToOPSCalibration,
            visualCoordinateSystem: base.visualCoordinateSystem, metersPerUnit: base.metersPerUnit,
            axisTransformApplied: base.axisTransformApplied,
            resources: base.resources + extraResources,
            materials: [material], prototypes: [prototype], cells: base.cells,
            globalCellIDs: base.globalCellIDs, profiles: base.profiles,
            cameraPresets: base.cameraPresets, anchorsOPS: base.anchorsOPS,
            physicsScenePath: base.physicsScenePath, attribution: base.attribution,
            lighting: base.lighting, roleScopedShadowSelection: base.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: base.wholeCandidateReconciliationV28)
    }

    private static func realisticAssets(entryCount: Int) -> RangeBakedAssetManifest {
        let base = assets()
        let modelIDs = (0..<entryCount).map { "realistic-model-\($0)" }
        let hero = base.resources[0]
        let heroModel = RangeBakedResource(
            id: hero.id, kind: hero.kind, path: hero.path, sha256: hero.sha256,
            dependencies: modelIDs, residencyGroup: hero.residencyGroup,
            estimatedDecodedBytes: hero.estimatedDecodedBytes, triangleCount: hero.triangleCount)
        var resources = [heroModel, base.resources[1]]
        var materials = base.materials
        var prototypes = base.prototypes
        for index in 0..<entryCount {
            let modelID = modelIDs[index]
            let textureID = "realistic-texture-\(index)"
            let materialID = "realistic-material-\(index)"
            resources.append(RangeBakedResource(
                id: modelID, kind: .model, path: "\(modelID).usdz",
                sha256: String(format: "%064x", index + 10),
                dependencies: [textureID], residencyGroup: "fixture",
                estimatedDecodedBytes: 64, triangleCount: 12))
            resources.append(RangeBakedResource(
                id: textureID, kind: .texture, path: "\(textureID).png",
                sha256: String(format: "%064x", index + 1000), residencyGroup: "fixture",
                estimatedDecodedBytes: 4, width: 2, height: 2, mipLevels: 1,
                colorSpace: "sRGB", semantic: "baseColor", channels: 4))
            materials.append(RangeBakedMaterial(
                id: materialID, mode: .pbr,
                mapResourceIDs: ["baseColorResourceID": textureID]))
            prototypes.append(RangeBakedPrototype(
                id: "realistic-prototype-\(index)", category: "tree",
                lods: [RangeBakedLODVariant(
                    id: "native", resourceID: modelID, minProjectedPixels: 0,
                    triangleCount: 12, textureTier: "fixture")],
                materialBindings: ["slot0": materialID],
                boundsMinimum: Vector3D(-1, -1, -1), boundsMaximum: Vector3D(1, 1, 1)))
        }
        return RangeBakedAssetManifest(
            sceneID: base.sceneID, source: base.source,
            nativeToOPSCalibration: base.nativeToOPSCalibration,
            visualCoordinateSystem: base.visualCoordinateSystem, metersPerUnit: base.metersPerUnit,
            axisTransformApplied: base.axisTransformApplied, resources: resources,
            materials: materials, prototypes: prototypes, cells: base.cells,
            globalCellIDs: base.globalCellIDs, profiles: base.profiles,
            cameraPresets: base.cameraPresets, anchorsOPS: base.anchorsOPS,
            physicsScenePath: base.physicsScenePath, attribution: base.attribution,
            lighting: base.lighting, roleScopedShadowSelection: base.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: base.wholeCandidateReconciliationV28)
    }
}
#endif
