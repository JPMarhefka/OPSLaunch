// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore
import CryptoKit

public struct RangeResidencyDecision: Equatable, Sendable {
    public let visibleCellIDs: Set<String>
    public let requiredResourceIDs: Set<String>
    /// Resources that must be resident for the next bounded camera step (or
    /// swept footprint) to be admitted. These are a protected movement lease,
    /// separate from the opportunistic two-second warm prefetch.
    public let admissionResourceIDs: Set<String>
    public let preloadResourceIDs: Set<String>
    public let evictableResourceIDs: Set<String>
    public let selectedLODByPrototype: [String: String]
    public let selectedLODByInstance: [String: String]
    /// Fixed-fan view selection is part of the same camera decision as LOD
    /// selection.  The renderer must consume this hash-bound choice instead
    /// of rebuilding a camera-facing billboard or selecting an atlas tile
    /// independently after residency has committed.
    public let selectedFixedFanViewByPrototype: [String: String]
    public let selectedFixedFanSecondaryViewByPrototype: [String: String]
    /// Per-instance choices account for the owner's authored yaw/scale.  The
    /// prototype map above is useful for static/shared consumers; an instance
    /// choice wins whenever the same prototype is placed with a different
    /// source transform.
    public let selectedFixedFanViewByInstance: [String: String]
    public let selectedFixedFanSecondaryViewByInstance: [String: String]
    /// Authenticated material-invariant identities carried with fixed-fan
    /// selections. These identities are part of the residency transaction so
    /// a changed/revoked capture proof cannot reuse an existing card batch.
    public let selectedFixedFanInvariantIdentityByPrototype: [String: String]
    public let selectedFixedFanInvariantIdentityByInstance: [String: String]
    public let estimatedRequiredBytes: Int64
    public let estimatedDecodedBytesByResource: [String: Int64]
    /// Authenticated, source-bound logical cost authority used to produce the
    /// byte map above. Environment entries are source lower bounds only; they
    /// do not claim the renderer's derived IBL/cubemap/SH allocation.
    public let effectiveResourceCosts: RangeEffectiveResourceCostMap
    public let maxConcurrentLoads: Int
    public let warmCacheLimitBytes: Int64
    /// Logical timestamp through which the current movement lease is known
    /// resident. This is deliberately separate from the opportunistic
    /// preload horizon so a large warm cache cannot advance the camera into a
    /// hole.
    public let admittedThroughTimeSeconds: Double
    public let movementLeaseReady: Bool
    /// Optional explicit role scope. Nil preserves legacy cell/owner
    /// semantics; a non-nil (including empty) value is an authoritative
    /// selected-row/static-resource set for this decision token.
    public let visibleInstanceIDs: Set<String>?
    public let selectedInstanceIDs: Set<String>?
    public let selectedStaticResourceIDs: Set<String>?
    public let selectedSunAInstanceIDs: Set<String>
    public let selectedSunAStaticResourceIDs: Set<String>
    public let selectedSunBInstanceIDs: Set<String>
    public let selectedSunBStaticResourceIDs: Set<String>
    /// Authenticated receiver-footprint bounds active for this camera
    /// decision. Entries include both local receiverScopes and actual ordinary
    /// receiverGeometryEnvelopes. This private runtime projection state is
    /// carried with the lease so off-screen static casters use the same
    /// captured authority as visible geometry and assembly.
    public let activeReceiverScopeBounds: [RangeTurfBounds]
    public let selectionPolicyIdentity: String?
    /// Source-qualified diagnostic profile proof.  This is deliberately
    /// separate from role-scoped selection identity: callers must not treat a
    /// profile overlay as evidence that a role graph was admitted.
    public let profileQualificationIdentity: String?
    /// Child ModelComponent substitution is authorized only after the current
    /// immutable Source catalog/typed-child proof has been verified.  This
    /// travels with the decision so planner, loader, signatures, and assembly
    /// cannot independently infer a child policy from manifest claims.
    public let usesVerifiedChildPartitions: Bool
    /// Resource/container cells needed to assemble selected offscreen caster
    /// owners. This is intentionally separate from receiver visibility.
    public let assemblyCellIDs: Set<String>?
    /// Optional row filter for assembly containers. The planner supplies this
    /// when an owner lookup cell can contain unrelated instance rows.
    public let assemblyInstanceIDs: Set<String>?
    /// Conservative fallback caster containers admitted from the current
    /// BASE projection's one-hop shadow influence. These are used only when
    /// optimized role proof is unavailable; visible BASE geometry remains
    /// camera-frustum driven, while these bounded containers may retain
    /// off-screen sparse/point casters through the same lease and assembly.
    public let conservativeCasterCellIDs: Set<String>
    public let conservativeCasterBounds: [RangeTurfBounds]

    public init(visibleCellIDs: Set<String>, requiredResourceIDs: Set<String>, admissionResourceIDs: Set<String> = [], preloadResourceIDs: Set<String>, evictableResourceIDs: Set<String>, selectedLODByPrototype: [String: String], estimatedRequiredBytes: Int64, estimatedDecodedBytesByResource: [String: Int64] = [:], effectiveResourceCosts: RangeEffectiveResourceCostMap = .empty, selectedLODByInstance: [String: String] = [:], selectedFixedFanViewByPrototype: [String: String] = [:], selectedFixedFanSecondaryViewByPrototype: [String: String] = [:], selectedFixedFanViewByInstance: [String: String] = [:], selectedFixedFanSecondaryViewByInstance: [String: String] = [:], selectedFixedFanInvariantIdentityByPrototype: [String: String] = [:], selectedFixedFanInvariantIdentityByInstance: [String: String] = [:], maxConcurrentLoads: Int = 3, warmCacheLimitBytes: Int64 = 0, admittedThroughTimeSeconds: Double = 0, movementLeaseReady: Bool = false, visibleInstanceIDs: Set<String>? = nil, selectedInstanceIDs: Set<String>? = nil, selectedStaticResourceIDs: Set<String>? = nil, selectedSunAInstanceIDs: Set<String> = [], selectedSunAStaticResourceIDs: Set<String> = [], selectedSunBInstanceIDs: Set<String> = [], selectedSunBStaticResourceIDs: Set<String> = [], activeReceiverScopeBounds: [RangeTurfBounds] = [], selectionPolicyIdentity: String? = nil, profileQualificationIdentity: String? = nil, usesVerifiedChildPartitions: Bool = false, assemblyCellIDs: Set<String>? = nil, assemblyInstanceIDs: Set<String>? = nil, conservativeCasterCellIDs: Set<String> = [], conservativeCasterBounds: [RangeTurfBounds] = []) {
        self.visibleCellIDs = visibleCellIDs
        self.requiredResourceIDs = requiredResourceIDs
        self.admissionResourceIDs = admissionResourceIDs.subtracting(requiredResourceIDs)
        self.preloadResourceIDs = preloadResourceIDs
        self.evictableResourceIDs = evictableResourceIDs
        self.selectedLODByPrototype = selectedLODByPrototype
        self.selectedLODByInstance = selectedLODByInstance
        self.selectedFixedFanViewByPrototype = selectedFixedFanViewByPrototype
        self.selectedFixedFanSecondaryViewByPrototype = selectedFixedFanSecondaryViewByPrototype
        self.selectedFixedFanViewByInstance = selectedFixedFanViewByInstance
        self.selectedFixedFanSecondaryViewByInstance = selectedFixedFanSecondaryViewByInstance
        self.selectedFixedFanInvariantIdentityByPrototype = selectedFixedFanInvariantIdentityByPrototype
        self.selectedFixedFanInvariantIdentityByInstance = selectedFixedFanInvariantIdentityByInstance
        self.estimatedRequiredBytes = estimatedRequiredBytes
        self.estimatedDecodedBytesByResource = estimatedDecodedBytesByResource
        self.effectiveResourceCosts = effectiveResourceCosts
        self.maxConcurrentLoads = max(1, min(3, maxConcurrentLoads))
        self.warmCacheLimitBytes = warmCacheLimitBytes
        self.admittedThroughTimeSeconds = admittedThroughTimeSeconds
        self.movementLeaseReady = movementLeaseReady
        self.visibleInstanceIDs = visibleInstanceIDs
        self.selectedInstanceIDs = selectedInstanceIDs
        self.selectedStaticResourceIDs = selectedStaticResourceIDs
        self.selectedSunAInstanceIDs = selectedSunAInstanceIDs
        self.selectedSunAStaticResourceIDs = selectedSunAStaticResourceIDs
        self.selectedSunBInstanceIDs = selectedSunBInstanceIDs
        self.selectedSunBStaticResourceIDs = selectedSunBStaticResourceIDs
        self.activeReceiverScopeBounds = activeReceiverScopeBounds
        self.selectionPolicyIdentity = selectionPolicyIdentity
        self.profileQualificationIdentity = profileQualificationIdentity
        self.usesVerifiedChildPartitions = usesVerifiedChildPartitions
        self.assemblyCellIDs = assemblyCellIDs
        self.assemblyInstanceIDs = assemblyInstanceIDs
        self.conservativeCasterCellIDs = conservativeCasterCellIDs
        self.conservativeCasterBounds = conservativeCasterBounds
    }

    /// The lease that the coordinator must make ready before logical replay
    /// may advance. Preloads deliberately stay outside this set.
    public var admittedResourceIDs: Set<String> {
        requiredResourceIDs.union(admissionResourceIDs)
    }
}

public enum RangeResidencyPlannerError: Error, Equatable, Sendable {
    case unknownProfile(String)
    case unknownCell(String)
    case invalidTime
    case invalidTransform(String)
    case invalidEffectiveCost(String)
    case noCompatibleSourceHero(String)
    case resourceOutsidePermit(String)
}

private struct RangeSpatialBinCoordinate: Hashable, Sendable {
    let x: Int
    let y: Int
    let z: Int

    var key: String { "\(x),\(y),\(z)" }
}

/// Runtime-only projection of the manifest role descriptor. This remains in
/// support (rather than the app target) so planner leases and scene admission
/// consume the same explicit selected-row/static scope. An empty set is
/// meaningful; only nil means the legacy whole-cell path.
private struct RangeRoleScopedRuntimeScope: Sendable {
    let visibleInstanceIDs: Set<String>
    let selectedInstanceIDs: Set<String>
    let selectedStaticResourceIDs: Set<String>
    let sunAInstanceIDs: Set<String>
    let sunAStaticResourceIDs: Set<String>
    let sunBInstanceIDs: Set<String>
    let sunBStaticResourceIDs: Set<String>
    let sourceHeroCasterInstanceIDs: Set<String>
    let activeReceiverScopeIDs: Set<String>
    let activeReceiverBounds: [RangeTurfBounds]
    let identity: String

    // Compatibility names used by the public decision projection. Keep the
    // runtime scope's concise sunA/sunB storage authoritative.
    var selectedSunAInstanceIDs: Set<String> { sunAInstanceIDs }
    var selectedSunAStaticResourceIDs: Set<String> { sunAStaticResourceIDs }
    var selectedSunBInstanceIDs: Set<String> { sunBInstanceIDs }
    var selectedSunBStaticResourceIDs: Set<String> { sunBStaticResourceIDs }
}

/// One immutable coverage result for a camera sample. `baseCoverage` is the
/// only receiver visibility input: globals, explicit sample cells, and
/// frustum cells. Owner/role lookup cells are retained as containers and are
/// never allowed to become receiver visibility through shadow links.
private struct RangeResidencySampleCoverage: Sendable {
    let baseCoverage: Set<String>
    let visibleCellIDs: Set<String>
    let lookupOwnerCellIDs: Set<String>
    /// Cells used to close the resource lease. Legacy shadow neighborhoods
    /// are included here only; they never become receiver visibility.
    let resourceCellIDs: Set<String>
}

/// The complete immutable per-sample authority. Every residency phase uses
/// this same projection; no later phase is allowed to reconstruct active
/// receiver cells from BASE after relocated rows have been admitted.
private struct RangeResidencySampleProjection: Sendable {
    let coverage: RangeResidencySampleCoverage
    let roleScope: RangeRoleScopedRuntimeScope?
    let assemblyInstanceIDs: Set<String>?
    /// Fixed-fan rows retained only as conservative one-hop source casters.
    /// They are separate from optimized role scope so fallback admission still
    /// forces a compatible non-card SourceHero.
    let sourceHeroCasterInstanceIDs: Set<String>
    let conservativeCasterCellIDs: Set<String>
    let conservativeCasterBounds: [RangeTurfBounds]
    let optimized: Bool
}

private struct RangeRoleBindingResult: Sendable {
    let valid: Bool
    let validatedGroupIDs: Set<String>
}

private struct RangeRoleBindingCacheKey: Hashable, Sendable {
    // Claims/proofs are wire data and may be copied unchanged onto a new
    // immutable descriptor. The private runtime identity prevents that new
    // graph instance from inheriting a cached result.
    let descriptorRuntimeIdentity: String
    let descriptorPolicyIdentity: String
    let descriptorSourceHash: String
    let descriptorRoleProofSHA256: String
    let descriptorRoleFingerprint: String
    let descriptorFieldProofSHA256: String
    let descriptorLightingProofSHA256: String
    let descriptorProfileProofs: String
    let descriptorQualification: String
    let effectivePolicy: RangeEffectiveForestShadowMaterialPolicy
}

private struct RangeResourceDependencyCacheKey: Hashable, Sendable {
    let resourceID: String
    let fixedFanProfileID: String?
    let forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?
}

private struct RangeResourceDependencyCacheEntry: Sendable {
    let dependencies: Set<String>
    var accessOrdinal: UInt64
}

/// The complete immutable identity of a quality profile used by compact turf
/// candidate expansion. `RangeBakedQualityProfile` intentionally remains a
/// wire value rather than `Hashable`; keeping every field here prevents a
/// seemingly harmless profile edit (for example a turf read budget or texture
/// tier change) from reusing a stale raw candidate set.
private struct RangeCompactTurfProfileIdentity: Hashable, Sendable {
    let id: String
    let preloadHorizonSeconds: Double
    let evictionGraceSeconds: Double
    let warmCacheLimitBytes: Int64
    let maxConcurrentHeavyLoads: Int
    let textureTier: String
    let lodBias: Int
    let maxTurfInstances: Int
    let maxTurfTriangles: Int64
    let maxTurfDrawGroups: Int
    let turfReadBudgetBytes: Int64

    init(_ profile: RangeBakedQualityProfile) {
        id = profile.id
        preloadHorizonSeconds = profile.preloadHorizonSeconds
        evictionGraceSeconds = profile.evictionGraceSeconds
        warmCacheLimitBytes = profile.warmCacheLimitBytes
        maxConcurrentHeavyLoads = profile.maxConcurrentHeavyLoads
        textureTier = profile.textureTier
        lodBias = profile.lodBias
        maxTurfInstances = profile.maxTurfInstances
        maxTurfTriangles = profile.maxTurfTriangles
        maxTurfDrawGroups = profile.maxTurfDrawGroups
        turfReadBudgetBytes = profile.turfReadBudgetBytes
    }
}

private struct RangeCompactTurfCandidateCacheKey: Hashable, Sendable {
    let canonicalStreamID: String
    let profile: RangeCompactTurfProfileIdentity
    let allowCandidateFixedFan: Bool
    let effectiveVerifiedChildMode: Bool
    let forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?
}

private struct RangeCompactTurfCandidateSetKey: Hashable, Sendable {
    let prototypeID: String
    let lodID: String
}

private struct RangeCompactTurfCandidateCacheEntry: Sendable {
    /// Every set is the complete raw result of the original helper for one
    /// prototype/LOD. The caller unions the set into its current result, so no
    /// selected LOD, closure, authority, or camera decision survives here.
    let rawResourceSets: [RangeCompactTurfCandidateSetKey: Set<String>]

    var aggregateIDCount: Int {
        rawResourceSets.values.reduce(0) { $0 + $1.count }
    }
}

private struct RangeCompatibleLODCacheKey: Hashable, Sendable {
    /// The prototype ID is the canonical immutable catalog identity. Resource
    /// IDs are deliberately excluded: one prototype can bind multiple LOD
    /// resources and the chooser's compatibility predicate is profile-owned.
    let canonicalPrototypeID: String
    let profile: RangeCompactTurfProfileIdentity
}

private struct RangeCompatibleLODCacheEntry: Sendable {
    /// Preserve manifest order for first-match and diagnostic observers. The
    /// sorted array is optional and is populated only by a chooser that needs
    /// threshold order.
    let originalOrder: [RangeBakedLODVariant]
    var sortedByMinimumProjectedPixels: [RangeBakedLODVariant]?

    var retainedReferenceCount: Int {
        originalOrder.count + (sortedByMinimumProjectedPixels?.count ?? 0)
    }
}

#if DEBUG
struct RangeResidencyPlannerDependencyMemoStats: Equatable, Sendable {
    let hits: Int
    let misses: Int
    let evictions: Int
    let oversizedFallbacks: Int
    let disabledExpansions: Int
    let entries: Int
    let aggregateIDs: Int
}

struct RangeResidencyPlannerCompactTurfCandidateMemoStats: Equatable, Sendable {
    let hits: Int
    let misses: Int
    let fallbacks: Int
    let entries: Int
    let aggregateIDs: Int
    let geometryExpansionsAvoided: Int
}

struct RangeResidencyPlannerCompatibleLODCacheStats: Equatable, Sendable {
    let hits: Int
    let misses: Int
    let fallbacks: Int
    let sortedHits: Int
    let entries: Int
    let aggregateReferences: Int
    let filterEvaluations: Int
    let sortEvaluations: Int
}

struct RangeResidencyPlannerCompactTurfCandidateMemoTestSet: Sendable {
    let prototypeID: String
    let lodID: String
    let rawResourceIDs: Set<String>

    init(prototypeID: String, lodID: String, rawResourceIDs: Set<String>) {
        self.prototypeID = prototypeID
        self.lodID = lodID
        self.rawResourceIDs = rawResourceIDs
    }
}

struct RangeResidencyPlannerDependencyMemoProbeSnapshot: Equatable, Sendable {
    let entries: Int
    let aggregateIDs: Int
    let hits: Int
    let misses: Int
    let evictions: Int
    let oversizedFallbacks: Int
    let accessOrdinals: [String: UInt64]
}

public struct RangeResidencyPlannerMemoWitness: Codable, Equatable, Sendable {
    public let sampleCount: Int
    public let prefetchSampleCount: Int
    public let currentTimeSeconds: Double
    public let profileID: String
    public let residentResourceCount: Int
    public let forestShadowEnabled: Bool
    public let qualifiedForestMaterialCount: Int
    public let memoEntriesBefore: Int
    public let memoEntriesAfter: Int
    public let memoAggregateIDsBefore: Int
    public let memoAggregateIDsAfter: Int
    public let memoHits: Int
    public let memoMisses: Int
    public let memoEvictions: Int
    public let memoOversizedFallbacks: Int
    public let memoDisabledExpansions: Int
    public let candidateMemoHits: Int
    public let candidateMemoMisses: Int
    public let candidateMemoFallbacks: Int
    public let candidateMemoEntriesBefore: Int
    public let candidateMemoEntriesAfter: Int
    public let candidateMemoAggregateIDsBefore: Int
    public let candidateMemoAggregateIDsAfter: Int
    public let candidateMemoGeometryExpansionsAvoided: Int
    public let compatibleLODCacheHits: Int
    public let compatibleLODCacheMisses: Int
    public let compatibleLODCacheFallbacks: Int
    public let compatibleLODCacheSortedHits: Int
    public let compatibleLODCacheEntriesAfter: Int
    public let compatibleLODCacheAggregateReferencesAfter: Int
    public let compatibleLODCacheFilterEvaluations: Int
    public let compatibleLODCacheSortEvaluations: Int
    public let resourceSelectionCallCount: Int
    public let resourceSeedDurationNanoseconds: UInt64
    public let resourceTurfDurationNanoseconds: UInt64
    public let resourceInstanceDurationNanoseconds: UInt64
    public let chooseLODCallCount: Int
    public let chooseLODDurationNanoseconds: UInt64
    public let geometryExpansionCallCount: Int
    public let geometryExpansionDurationNanoseconds: UInt64
    public let turfPrototypeIterations: Int
    public let turfLODIterations: Int
    public let touchCalls: Int
    public let touchSearchSteps: Int
    public let touchShiftedEntries: Int
    public let touchMaxOrderLength: Int
    public let uncachedExpansionCalls: Int
    public let closureCalls: Int
    public let closureVisitedIDs: Int
    public let closureOutputIDs: Int
    public let authorityCalls: Int
    public let touchDurationNanoseconds: UInt64
    public let uncachedExpansionDurationNanoseconds: UInt64
    /// Inclusive elapsed time spent in `resources(for:)`. This includes any
    /// nested closure and authority work invoked by that call; it is not an
    /// exclusive cost to add to the nested spans.
    public let resourceSelectionDurationNanoseconds: UInt64
    /// Inclusive elapsed time spent in `resourceClosure`. A planner update
    /// may invoke closure directly outside `resources(for:)`, so no global
    /// ordering between these aggregates is implied.
    public let resourceClosureDurationNanoseconds: UInt64
    /// Inclusive elapsed time spent in the grouped permit-authority checks.
    /// The value includes the permit checks themselves and may overlap the
    /// resource/closure spans above.
    public let authorityCheckDurationNanoseconds: UInt64
    public let totalUpdateDurationNanoseconds: UInt64
    public let requiredResourceCount: Int
    public let admissionResourceCount: Int
    public let preloadResourceCount: Int

    public init(sampleCount: Int,
                prefetchSampleCount: Int,
                currentTimeSeconds: Double,
                profileID: String,
                residentResourceCount: Int,
                forestShadowEnabled: Bool,
                qualifiedForestMaterialCount: Int,
                memoEntriesBefore: Int,
                memoEntriesAfter: Int,
                memoAggregateIDsBefore: Int,
                memoAggregateIDsAfter: Int,
                memoHits: Int,
                memoMisses: Int,
                memoEvictions: Int,
                memoOversizedFallbacks: Int,
                memoDisabledExpansions: Int,
                candidateMemoHits: Int,
                candidateMemoMisses: Int,
                candidateMemoFallbacks: Int,
                candidateMemoEntriesBefore: Int,
                candidateMemoEntriesAfter: Int,
                candidateMemoAggregateIDsBefore: Int,
                candidateMemoAggregateIDsAfter: Int,
                candidateMemoGeometryExpansionsAvoided: Int,
                compatibleLODCacheHits: Int,
                compatibleLODCacheMisses: Int,
                compatibleLODCacheFallbacks: Int,
                compatibleLODCacheSortedHits: Int,
                compatibleLODCacheEntriesAfter: Int,
                compatibleLODCacheAggregateReferencesAfter: Int,
                compatibleLODCacheFilterEvaluations: Int,
                compatibleLODCacheSortEvaluations: Int,
                resourceSelectionCallCount: Int,
                resourceSeedDurationNanoseconds: UInt64,
                resourceTurfDurationNanoseconds: UInt64,
                resourceInstanceDurationNanoseconds: UInt64,
                chooseLODCallCount: Int,
                chooseLODDurationNanoseconds: UInt64,
                geometryExpansionCallCount: Int,
                geometryExpansionDurationNanoseconds: UInt64,
                turfPrototypeIterations: Int,
                turfLODIterations: Int,
                touchCalls: Int,
                touchSearchSteps: Int,
                touchShiftedEntries: Int,
                touchMaxOrderLength: Int,
                uncachedExpansionCalls: Int,
                closureCalls: Int,
                closureVisitedIDs: Int,
                closureOutputIDs: Int,
                authorityCalls: Int,
                touchDurationNanoseconds: UInt64,
                uncachedExpansionDurationNanoseconds: UInt64,
                resourceSelectionDurationNanoseconds: UInt64,
                resourceClosureDurationNanoseconds: UInt64,
                authorityCheckDurationNanoseconds: UInt64,
                totalUpdateDurationNanoseconds: UInt64,
                requiredResourceCount: Int,
                admissionResourceCount: Int,
                preloadResourceCount: Int) {
        self.sampleCount = sampleCount
        self.prefetchSampleCount = prefetchSampleCount
        self.currentTimeSeconds = currentTimeSeconds
        self.profileID = profileID
        self.residentResourceCount = residentResourceCount
        self.forestShadowEnabled = forestShadowEnabled
        self.qualifiedForestMaterialCount = qualifiedForestMaterialCount
        self.memoEntriesBefore = memoEntriesBefore
        self.memoEntriesAfter = memoEntriesAfter
        self.memoAggregateIDsBefore = memoAggregateIDsBefore
        self.memoAggregateIDsAfter = memoAggregateIDsAfter
        self.memoHits = memoHits
        self.memoMisses = memoMisses
        self.memoEvictions = memoEvictions
        self.memoOversizedFallbacks = memoOversizedFallbacks
        self.memoDisabledExpansions = memoDisabledExpansions
        self.candidateMemoHits = candidateMemoHits
        self.candidateMemoMisses = candidateMemoMisses
        self.candidateMemoFallbacks = candidateMemoFallbacks
        self.candidateMemoEntriesBefore = candidateMemoEntriesBefore
        self.candidateMemoEntriesAfter = candidateMemoEntriesAfter
        self.candidateMemoAggregateIDsBefore = candidateMemoAggregateIDsBefore
        self.candidateMemoAggregateIDsAfter = candidateMemoAggregateIDsAfter
        self.candidateMemoGeometryExpansionsAvoided = candidateMemoGeometryExpansionsAvoided
        self.compatibleLODCacheHits = compatibleLODCacheHits
        self.compatibleLODCacheMisses = compatibleLODCacheMisses
        self.compatibleLODCacheFallbacks = compatibleLODCacheFallbacks
        self.compatibleLODCacheSortedHits = compatibleLODCacheSortedHits
        self.compatibleLODCacheEntriesAfter = compatibleLODCacheEntriesAfter
        self.compatibleLODCacheAggregateReferencesAfter = compatibleLODCacheAggregateReferencesAfter
        self.compatibleLODCacheFilterEvaluations = compatibleLODCacheFilterEvaluations
        self.compatibleLODCacheSortEvaluations = compatibleLODCacheSortEvaluations
        self.resourceSelectionCallCount = resourceSelectionCallCount
        self.resourceSeedDurationNanoseconds = resourceSeedDurationNanoseconds
        self.resourceTurfDurationNanoseconds = resourceTurfDurationNanoseconds
        self.resourceInstanceDurationNanoseconds = resourceInstanceDurationNanoseconds
        self.chooseLODCallCount = chooseLODCallCount
        self.chooseLODDurationNanoseconds = chooseLODDurationNanoseconds
        self.geometryExpansionCallCount = geometryExpansionCallCount
        self.geometryExpansionDurationNanoseconds = geometryExpansionDurationNanoseconds
        self.turfPrototypeIterations = turfPrototypeIterations
        self.turfLODIterations = turfLODIterations
        self.touchCalls = touchCalls
        self.touchSearchSteps = touchSearchSteps
        self.touchShiftedEntries = touchShiftedEntries
        self.touchMaxOrderLength = touchMaxOrderLength
        self.uncachedExpansionCalls = uncachedExpansionCalls
        self.closureCalls = closureCalls
        self.closureVisitedIDs = closureVisitedIDs
        self.closureOutputIDs = closureOutputIDs
        self.authorityCalls = authorityCalls
        self.touchDurationNanoseconds = touchDurationNanoseconds
        self.uncachedExpansionDurationNanoseconds = uncachedExpansionDurationNanoseconds
        self.resourceSelectionDurationNanoseconds = resourceSelectionDurationNanoseconds
        self.resourceClosureDurationNanoseconds = resourceClosureDurationNanoseconds
        self.authorityCheckDurationNanoseconds = authorityCheckDurationNanoseconds
        self.totalUpdateDurationNanoseconds = totalUpdateDurationNanoseconds
        self.requiredResourceCount = requiredResourceCount
        self.admissionResourceCount = admissionResourceCount
        self.preloadResourceCount = preloadResourceCount
    }
}
#endif

private struct RangeFixedFanViewSelection: Sendable {
    let selectedByPrototype: [String: String]
    let secondaryByPrototype: [String: String]
    let selectedByInstance: [String: String]
    let secondaryByInstance: [String: String]
    let invariantByPrototype: [String: String]
    let invariantByInstance: [String: String]
}

private struct RangeResidencyResourceSeed: Sendable {
    let initialResourceIDs: Set<String>
}

private struct RangeSpecialLODAdmissions: Sendable {
    let ramp: RangeBakedLODVariant?
    let floor: RangeBakedLODVariant?
    let porch: RangeBakedLODVariant?
}

/// Fixed-fan admission is shared by instance LOD selection and compact turf
/// residency.  A candidate fan is never admitted on the ordinary path, while
/// an explicitly admitted fan keeps its existing card-selection behavior.
func rangeFixedFanIsAdmitted(status: String, allowCandidateFixedFan: Bool) -> Bool {
    let normalizedStatus = status.lowercased()
    return normalizedStatus == "admitted" ||
        (allowCandidateFixedFan && normalizedStatus.contains("candidate"))
}

private final class RangeResidencyPlannerStorage: Sendable {
    let assets: RangeBakedAssetManifest
    // These indices are immutable for the lifetime of a planner. Camera
    // interpolation runs every display tick, while residency planning may
    // run at a bounded cadence; rebuilding catalogue dictionaries inside
    // every update made the hot path needlessly proportional to the complete
    // staged package.
    let cellByID: [String: RangeBakedCell]
    let prototypeByID: [String: RangeBakedPrototype]
    let resourceByID: [String: RangeBakedResource]
    let materialByID: [String: RangeBakedMaterial]
    /// Sparse child rows marked candidate-only are immutable manifest facts,
    /// not a per-camera policy result.  Keep the exact resource-ID set once
    /// so every cell seed can subtract it without rebuilding the catalogue.
    let pendingSparseResourceIDs: Set<String>
    /// Preserves the manifest's first-prototype semantics for conservative
    /// child-to-parent fallback without retaining a second copy of each
    /// prototype value.  Indices are assigned by the validated array order.
    let firstPartitionedChildOwnerIndexByResourceID: [String: Int]
    /// Candidate prototype indices for dependency closure.  The index is
    /// structural only: profile, material, forest-shadow, sparse, and Source
    /// authority decisions remain evaluated by resourceDependencies.
    let prototypeIndicesByResourceID: [String: [Int]]
    let sourceRampWeightCohort: RangeResolvedSourceRampWeightCohort?
    let sourceRampWeightAuthority: RangeSourceRampWeightAuthority?
    let sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority?
    let sourceFloorFamily: RangeResolvedSourceFloorFamily?
    let porchAuthority: RangePorchDiagnosticAuthority?
    let porchCohort: RangeResolvedPorchCohort?
    /// Immutable coarse spatial index used to avoid rescanning every cell for
    /// every future camera sample. Exact frustum tests still run on the
    /// returned candidates, so this index only narrows work conservatively.
    let spatialBinSizeMeters: Double
    let cellIDsBySpatialBin: [String: Set<String>]
    let occupiedSpatialBinsByX: [Int: [RangeSpatialBinCoordinate]]
    let unindexedSpatialCellIDs: Set<String>
    /// Maps geometric coverage cells back to the one owner cell that stores
    /// each instance row. Broad terrain and translated support meshes can be
    /// visible from a frustum cell while their owner cell is elsewhere.
    let ownerCellIDsByVisibilityCellID: [String: Set<String>]
    let ownerCellIDByInstanceID: [String: String]
    let instanceIDsByStorageCellID: [String: Set<String>]
    /// Visibility coverage is indexed per row, not only per owner cell. An
    /// owner cell may contain one relocated receiver and unrelated rows; a
    /// BASE cell must not admit those unrelated rows merely because their
    /// bounds happen to intersect the sample.
    let instanceIDsByVisibilityCellID: [String: Set<String>]
    let instanceByID: [String: RangeBakedInstance]
    let ownerCellIDsByStaticResourceID: [String: Set<String>]
    let profileQualificationIdentity: String?
    let effectiveResourceCosts: RangeEffectiveResourceCostMap
    /// Optional authenticated runtime closure used by Native29 diagnostic
    /// planning. Production callers leave this nil.
    let permittedResourceIDs: Set<String>?

    init(assets: RangeBakedAssetManifest,
         sourceImageGradeAuthority: RangeSourceImageGradeAuthority?,
         sourceNormalMapAuthority: RangeSourceNormalMapAuthority?,
         sourceFourImagePBRAuthority: RangeSourceFourImagePBRAuthority?,
         mulchLinearDiagnosticAuthority: RangeMulchLinearDiagnosticAuthority?,
         sourceBunkerAuthority: RangeSourceBunkerAuthority?,
         sourceRampWeightAuthority: RangeSourceRampWeightAuthority?,
         porchAuthority: RangePorchDiagnosticAuthority?,
         sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority?,
         profileQualificationIdentity: String?,
         permittedResourceIDs: Set<String>?,
         effectiveResourceCosts: RangeEffectiveResourceCostMap) throws {
        self.profileQualificationIdentity = profileQualificationIdentity
        self.permittedResourceIDs = permittedResourceIDs
        self.sourceFloorAuthority = sourceFloorAuthority
        self.sourceFloorFamily = try RangeSourceFloorLoadAdmission(manifest: assets, authority: sourceFloorAuthority).prepared.get()
        self.porchAuthority = porchAuthority
        self.porchCohort = try RangePorchLoadAdmission(manifest: assets, authority: porchAuthority).prepared.get()
        self.sourceRampWeightAuthority = sourceRampWeightAuthority
        let validated = try sourceRampWeightAuthority.map { try assets.validated(sourceRampWeightAuthority: $0, sourceFloorAuthority: sourceFloorAuthority) } ?? sourceFloorAuthority.map { try assets.validated(sourceFloorAuthority: $0) } ?? assets.validated()
        if validated.materials.contains(where: { $0.sourceImageGrade != nil }) {
            guard let authority = sourceImageGradeAuthority else { throw RangeSourceImageGradeError.missingAuthority }
            _ = try authority.prepare(manifest: validated)
        }
        if validated.materials.contains(where: { $0.sourceNormalMap != nil }) {
            guard let authority = sourceNormalMapAuthority else { throw RangeSourceNormalMapError.missingAuthority }
            _ = try authority.prepare(manifest: validated)
        }
        if validated.materials.contains(where: { $0.sourceFourImagePBR != nil }) {
            guard let authority = sourceFourImagePBRAuthority else { throw RangeSourceFourImageError.missingAuthority }
            _ = try authority.prepare(manifest: validated)
        }
        if validated.materials.contains(where: { $0.mulchLinearDiagnostic != nil }) {
            guard let authority = mulchLinearDiagnosticAuthority else { throw RangeMulchLinearDiagnosticError.missingAuthority }
            _ = try authority.prepare(manifest: validated)
        }
        if validated.materials.contains(where: { $0.sourceBunker != nil }) {
            guard let authority = sourceBunkerAuthority else { throw RangeSourceBunkerError.missingAuthority }
            _ = try authority.prepare(manifest: validated)
        }
        if validated.materials.contains(where: { $0.sourceRampWeight != nil || $0.shaderRecipeID == RangeSourceRampWeightMaterialContract.recipeID }) {
            guard let authority = sourceRampWeightAuthority else { throw RangeSourceRampWeightError.missingAuthority }
            self.sourceRampWeightCohort = try authority.prepare(manifest: validated)
        } else { self.sourceRampWeightCohort = nil }
        self.assets = validated
        self.effectiveResourceCosts = try effectiveResourceCosts.validated(against: validated.resources)
        self.cellByID = Dictionary(uniqueKeysWithValues: validated.cells.map { ($0.id, $0) })
        self.prototypeByID = Dictionary(uniqueKeysWithValues: validated.prototypes.map { ($0.id, $0) })
        self.resourceByID = Dictionary(uniqueKeysWithValues: validated.resources.map { ($0.id, $0) })
        self.materialByID = Dictionary(uniqueKeysWithValues: validated.materials.map { ($0.id, $0) })

        var pendingSparseResourceIDs = Set<String>()
        var firstPartitionedChildOwnerIndexByResourceID: [String: Int] = [:]
        var resourceIDsByPrototypeID: [String: Set<String>] = [:]
        for (index, prototype) in validated.prototypes.enumerated() {
            for lod in prototype.lods {
                resourceIDsByPrototypeID[prototype.id, default: []].insert(lod.resourceID)
            }
            for child in prototype.partitionedChildren ?? [] {
                resourceIDsByPrototypeID[prototype.id, default: []].insert(child.resourceID)
                if firstPartitionedChildOwnerIndexByResourceID[child.resourceID] == nil {
                    firstPartitionedChildOwnerIndexByResourceID[child.resourceID] = index
                }
            }
        }
        // Turf variants select every LOD of each referenced prototype.  Add
        // the structural relationship once, but retain profile filtering in
        // resourceDependencies so this index never becomes a policy cache.
        for resource in validated.resources {
            guard let turf = resource.turfSpatial else { continue }
            for prototypeID in turf.variantPrototypeIDs.values {
                resourceIDsByPrototypeID[prototypeID, default: []].insert(resource.id)
            }
            for row in turf.sparseLODResources ?? [] where row.candidateOnly == true {
                pendingSparseResourceIDs.insert(row.resourceID)
            }
        }
        var prototypeIndicesByResourceID: [String: [Int]] = [:]
        for (index, prototype) in validated.prototypes.enumerated() {
            for resourceID in resourceIDsByPrototypeID[prototype.id] ?? [] {
                prototypeIndicesByResourceID[resourceID, default: []].append(index)
            }
        }
        self.pendingSparseResourceIDs = pendingSparseResourceIDs
        self.firstPartitionedChildOwnerIndexByResourceID = firstPartitionedChildOwnerIndexByResourceID
        self.prototypeIndicesByResourceID = prototypeIndicesByResourceID
        let spatialBinSize = 64.0
        self.spatialBinSizeMeters = spatialBinSize
        let globalIDs = Set(validated.globalCellIDs)
        var spatialBins: [String: Set<String>] = [:]
        var occupiedByX: [Int: Set<RangeSpatialBinCoordinate>] = [:]
        var unindexed: Set<String> = []
        func binKey(_ x: Int, _ y: Int, _ z: Int) -> String { "\(x),\(y),\(z)" }
        func binCoordinate(_ value: Double) -> Int { Int(floor(value / spatialBinSize)) }
        for cell in validated.cells where !globalIDs.contains(cell.id) {
            let minimum = cell.boundsMinimum
            let maximum = cell.boundsMaximum
            let minX = binCoordinate(minimum.x), maxX = binCoordinate(maximum.x)
            let minY = binCoordinate(minimum.y), maxY = binCoordinate(maximum.y)
            let minZ = binCoordinate(minimum.z), maxZ = binCoordinate(maximum.z)
            let span = (maxX - minX + 1) * (maxY - minY + 1) * (maxZ - minZ + 1)
            // A very large terrain/support cell is cheaper to keep in a small
            // fallback set than to materialize tens of thousands of bin keys.
            if span > 4096 {
                unindexed.insert(cell.id)
                continue
            }
            for x in minX...maxX {
                for y in minY...maxY {
                    for z in minZ...maxZ {
                        let coordinate = RangeSpatialBinCoordinate(x: x, y: y, z: z)
                        spatialBins[binKey(x, y, z), default: []].insert(cell.id)
                        occupiedByX[x, default: []].insert(coordinate)
                    }
                }
            }
        }
        self.cellIDsBySpatialBin = spatialBins
        self.occupiedSpatialBinsByX = Dictionary(uniqueKeysWithValues: occupiedByX.map { x, coordinates in
            (x, coordinates.sorted {
                if $0.y != $1.y { return $0.y < $1.y }
                return $0.z < $1.z
            })
        })
        self.unindexedSpatialCellIDs = unindexed
        var coverage: [String: Set<String>] = [:]
        var ownerByInstance: [String: String] = [:]
        var instanceIDsByStorage: [String: Set<String>] = [:]
        var instanceIDsByVisibility: [String: Set<String>] = [:]
        var instancesByID: [String: RangeBakedInstance] = [:]
        var ownerByStatic: [String: Set<String>] = [:]
        // Include global containers in owner lookup. They are always part of
        // BASE receiver visibility, but a qualified caster/static owner may
        // be reached only through a relocated graph reference.
        for cell in validated.cells {
            for resourceID in cell.staticResourceIDs {
                ownerByStatic[resourceID, default: []].insert(cell.id)
            }
            for instance in cell.instances {
                ownerByInstance[instance.id] = cell.id
                instanceIDsByStorage[cell.id, default: []].insert(instance.id)
                instancesByID[instance.id] = instance
                let cells = instance.visibilityCellIDs ?? [cell.id]
                for coverageCellID in cells {
                    coverage[coverageCellID, default: []].insert(cell.id)
                    instanceIDsByVisibility[coverageCellID, default: []].insert(instance.id)
                }
            }
        }
        self.ownerCellIDsByVisibilityCellID = coverage
        self.ownerCellIDByInstanceID = ownerByInstance
        self.instanceIDsByStorageCellID = instanceIDsByStorage
        self.instanceIDsByVisibilityCellID = instanceIDsByVisibility
        self.instanceByID = instancesByID
        self.ownerCellIDsByStaticResourceID = ownerByStatic
    }
}

/// A value-style planner. State changes happen through an explicit `inout`
/// call, so reconciliation cannot race a UI update.
public struct RangeResidencyPlanner: Sendable {
    private let storage: RangeResidencyPlannerStorage
    private var assets: RangeBakedAssetManifest { storage.assets }
    private var cellByID: [String: RangeBakedCell] { storage.cellByID }
    private var prototypeByID: [String: RangeBakedPrototype] { storage.prototypeByID }
    private var resourceByID: [String: RangeBakedResource] { storage.resourceByID }
    private var materialByID: [String: RangeBakedMaterial] { storage.materialByID }
    private var pendingSparseResourceIDs: Set<String> { storage.pendingSparseResourceIDs }
    private var firstPartitionedChildOwnerIndexByResourceID: [String: Int] { storage.firstPartitionedChildOwnerIndexByResourceID }
    private var prototypeIndicesByResourceID: [String: [Int]] { storage.prototypeIndicesByResourceID }
    private var sourceRampWeightCohort: RangeResolvedSourceRampWeightCohort? { storage.sourceRampWeightCohort }
    private var sourceRampWeightAuthority: RangeSourceRampWeightAuthority? { storage.sourceRampWeightAuthority }
    private var sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority? { storage.sourceFloorAuthority }
    private var sourceFloorFamily: RangeResolvedSourceFloorFamily? { storage.sourceFloorFamily }
    private var porchAuthority: RangePorchDiagnosticAuthority? { storage.porchAuthority }
    private var porchCohort: RangeResolvedPorchCohort? { storage.porchCohort }
    private var spatialBinSizeMeters: Double { storage.spatialBinSizeMeters }
    private var cellIDsBySpatialBin: [String: Set<String>] { storage.cellIDsBySpatialBin }
    private var occupiedSpatialBinsByX: [Int: [RangeSpatialBinCoordinate]] { storage.occupiedSpatialBinsByX }
    private var unindexedSpatialCellIDs: Set<String> { storage.unindexedSpatialCellIDs }
    private var ownerCellIDsByVisibilityCellID: [String: Set<String>] { storage.ownerCellIDsByVisibilityCellID }
    private var ownerCellIDByInstanceID: [String: String] { storage.ownerCellIDByInstanceID }
    private var instanceIDsByStorageCellID: [String: Set<String>] { storage.instanceIDsByStorageCellID }
    private var instanceIDsByVisibilityCellID: [String: Set<String>] { storage.instanceIDsByVisibilityCellID }
    private var instanceByID: [String: RangeBakedInstance] { storage.instanceByID }
    private var profileQualificationIdentity: String? { storage.profileQualificationIdentity }
    private var permittedResourceIDs: Set<String>? { storage.permittedResourceIDs }
    private var ownerCellIDsByStaticResourceID: [String: Set<String>] { storage.ownerCellIDsByStaticResourceID
    }
    private var effectiveResourceCosts: RangeEffectiveResourceCostMap { storage.effectiveResourceCosts }
    /// Binding is immutable for a validated planner asset. Cache the strict
    /// role/graph proof result across camera updates, keyed by compact proof
    /// and effective-policy identities; never re-hash the 18 MB projection on
    /// every future sample or frame.
    private var roleBindingCache: [RangeRoleBindingCacheKey: RangeRoleBindingResult] = [:]
    private static let dependencyMemoEntryLimit = 1_024
    private static let dependencyMemoAggregateIDLimit = 131_072
    private static let dependencyMemoPerEntryIDLimit = 8_192
    private static let compactTurfCandidateMemoEntryLimit = 1_024
    private static let compactTurfCandidateMemoAggregateIDLimit = 131_072
    private static let compactTurfCandidateMemoPerEntryIDLimit = 8_192
    private static let compatibleLODCacheEntryLimit = 1_024
    private static let compatibleLODCacheAggregateReferenceLimit = 131_072
    private static let compatibleLODCachePerEntryReferenceLimit = 8_192
    private var resourceDependencyCache: [RangeResourceDependencyCacheKey: RangeResourceDependencyCacheEntry] = [:]
    private var resourceDependencyCacheAggregateIDs = 0
    private var dependencyMemoNextAccessOrdinal: UInt64 = 1
    private var compactTurfCandidateCache: [RangeCompactTurfCandidateCacheKey: RangeCompactTurfCandidateCacheEntry] = [:]
    private var compactTurfCandidateCacheAggregateIDs = 0
    private var compatibleLODCache: [RangeCompatibleLODCacheKey: RangeCompatibleLODCacheEntry] = [:]
    private var compatibleLODCacheAggregateReferences = 0
#if DEBUG
    private var dependencyMemoHits = 0
    private var dependencyMemoMisses = 0
    private var dependencyMemoEvictions = 0
    private var dependencyMemoOversizedFallbacks = 0
    private var dependencyMemoDisabledExpansions = 0
    var dependencyMemoEnabledForTesting = true
    private var compactTurfCandidateMemoHits = 0
    private var compactTurfCandidateMemoMisses = 0
    private var compactTurfCandidateMemoFallbacks = 0
    private var compactTurfCandidateMemoGeometryExpansionsAvoided = 0
    var compactTurfCandidateMemoEnabledForTesting = true
    private var compatibleLODCacheHits = 0
    private var compatibleLODCacheMisses = 0
    private var compatibleLODCacheFallbacks = 0
    private var compatibleLODCacheSortedHits = 0
    private var compatibleLODCacheFilterEvaluations = 0
    private var compatibleLODCacheSortEvaluations = 0
    var compatibleLODCacheEnabledForTesting = true

    private var memoWitnessEnabled = false
    private var memoWitnessStartedAt: UInt64 = 0
    private var memoWitnessSampleCount = 0
    private var memoWitnessPrefetchSampleCount = 0
    private var memoWitnessCurrentTimeSeconds = 0.0
    private var memoWitnessProfileID = ""
    private var memoWitnessResidentResourceCount = 0
    private var memoWitnessForestShadowEnabled = false
    private var memoWitnessQualifiedForestMaterialCount = 0
    private var memoWitnessMemoEntriesBefore = 0
    private var memoWitnessMemoAggregateIDsBefore = 0
    private var memoWitnessMemoHitsBefore = 0
    private var memoWitnessMemoMissesBefore = 0
    private var memoWitnessMemoEvictionsBefore = 0
    private var memoWitnessMemoOversizedFallbacksBefore = 0
    private var memoWitnessMemoDisabledExpansionsBefore = 0
    private var memoWitnessCandidateMemoEntriesBefore = 0
    private var memoWitnessCandidateMemoAggregateIDsBefore = 0
    private var memoWitnessCandidateMemoHitsBefore = 0
    private var memoWitnessCandidateMemoMissesBefore = 0
    private var memoWitnessCandidateMemoFallbacksBefore = 0
    private var memoWitnessCandidateMemoGeometryExpansionsAvoidedBefore = 0
    private var memoWitnessCompatibleLODCacheHitsBefore = 0
    private var memoWitnessCompatibleLODCacheMissesBefore = 0
    private var memoWitnessCompatibleLODCacheFallbacksBefore = 0
    private var memoWitnessCompatibleLODCacheSortedHitsBefore = 0
    private var memoWitnessCompatibleLODCacheFilterEvaluationsBefore = 0
    private var memoWitnessCompatibleLODCacheSortEvaluationsBefore = 0
    private var memoWitnessResourceSelectionCallCount = 0
    private var memoWitnessResourceSeedDurationNanoseconds: UInt64 = 0
    private var memoWitnessResourceTurfDurationNanoseconds: UInt64 = 0
    private var memoWitnessResourceInstanceDurationNanoseconds: UInt64 = 0
    private var memoWitnessChooseLODCallCount = 0
    private var memoWitnessChooseLODDurationNanoseconds: UInt64 = 0
    private var memoWitnessGeometryExpansionCallCount = 0
    private var memoWitnessGeometryExpansionDurationNanoseconds: UInt64 = 0
    private var memoWitnessTurfPrototypeIterations = 0
    private var memoWitnessTurfLODIterations = 0
    private var memoWitnessTouchCalls = 0
    private var memoWitnessTouchSearchSteps = 0
    private var memoWitnessTouchShiftedEntries = 0
    private var memoWitnessTouchMaxOrderLength = 0
    private var memoWitnessUncachedExpansionCalls = 0
    private var memoWitnessClosureCalls = 0
    private var memoWitnessClosureVisitedIDs = 0
    private var memoWitnessClosureOutputIDs = 0
    private var memoWitnessAuthorityCalls = 0
    private var memoWitnessTouchDurationNanoseconds: UInt64 = 0
    private var memoWitnessUncachedExpansionDurationNanoseconds: UInt64 = 0
    private var memoWitnessResourceSelectionDurationNanoseconds: UInt64 = 0
    private var memoWitnessResourceClosureDurationNanoseconds: UInt64 = 0
    private var memoWitnessAuthorityCheckDurationNanoseconds: UInt64 = 0

    var dependencyMemoStats: RangeResidencyPlannerDependencyMemoStats {
        RangeResidencyPlannerDependencyMemoStats(
            hits: dependencyMemoHits,
            misses: dependencyMemoMisses,
            evictions: dependencyMemoEvictions,
            oversizedFallbacks: dependencyMemoOversizedFallbacks,
            disabledExpansions: dependencyMemoDisabledExpansions,
            entries: resourceDependencyCache.count,
            aggregateIDs: resourceDependencyCacheAggregateIDs)
    }

    var compactTurfCandidateMemoStats: RangeResidencyPlannerCompactTurfCandidateMemoStats {
        RangeResidencyPlannerCompactTurfCandidateMemoStats(
            hits: compactTurfCandidateMemoHits,
            misses: compactTurfCandidateMemoMisses,
            fallbacks: compactTurfCandidateMemoFallbacks,
            entries: compactTurfCandidateCache.count,
            aggregateIDs: compactTurfCandidateCacheAggregateIDs,
            geometryExpansionsAvoided: compactTurfCandidateMemoGeometryExpansionsAvoided)
    }

    var compatibleLODCacheStats: RangeResidencyPlannerCompatibleLODCacheStats {
        RangeResidencyPlannerCompatibleLODCacheStats(
            hits: compatibleLODCacheHits,
            misses: compatibleLODCacheMisses,
            fallbacks: compatibleLODCacheFallbacks,
            sortedHits: compatibleLODCacheSortedHits,
            entries: compatibleLODCache.count,
            aggregateReferences: compatibleLODCacheAggregateReferences,
            filterEvaluations: compatibleLODCacheFilterEvaluations,
            sortEvaluations: compatibleLODCacheSortEvaluations)
    }

    private func dependencyMemoTestKey(resourceID: String,
                                        fixedFanProfileID: String?,
                                        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?) -> RangeResourceDependencyCacheKey {
        RangeResourceDependencyCacheKey(
            resourceID: resourceID,
            fixedFanProfileID: fixedFanProfileID,
            forestShadowPolicy: forestShadowPolicy)
    }

    private func dependencyMemoTestLabel(_ key: RangeResourceDependencyCacheKey) -> String {
        let profile = key.fixedFanProfileID ?? "none"
        let policy = key.forestShadowPolicy?.identity ?? "none"
        return key.resourceID + "|profile=" + profile + "|policy=" + policy
    }

    var dependencyMemoTestSnapshot: RangeResidencyPlannerDependencyMemoProbeSnapshot {
        RangeResidencyPlannerDependencyMemoProbeSnapshot(
            entries: resourceDependencyCache.count,
            aggregateIDs: resourceDependencyCacheAggregateIDs,
            hits: dependencyMemoHits,
            misses: dependencyMemoMisses,
            evictions: dependencyMemoEvictions,
            oversizedFallbacks: dependencyMemoOversizedFallbacks,
            accessOrdinals: Dictionary(uniqueKeysWithValues: resourceDependencyCache.map { key, entry in
                (dependencyMemoTestLabel(key), entry.accessOrdinal)
            }))
    }

    mutating func dependencyMemoTestReset() {
        resourceDependencyCache.removeAll(keepingCapacity: false)
        resourceDependencyCacheAggregateIDs = 0
        dependencyMemoNextAccessOrdinal = 1
        dependencyMemoHits = 0
        dependencyMemoMisses = 0
        dependencyMemoEvictions = 0
        dependencyMemoOversizedFallbacks = 0
        dependencyMemoDisabledExpansions = 0
    }

    mutating func compactTurfCandidateMemoTestReset() {
        compactTurfCandidateCache.removeAll(keepingCapacity: false)
        compactTurfCandidateCacheAggregateIDs = 0
        compactTurfCandidateMemoHits = 0
        compactTurfCandidateMemoMisses = 0
        compactTurfCandidateMemoFallbacks = 0
        compactTurfCandidateMemoGeometryExpansionsAvoided = 0
    }

    mutating func compatibleLODCacheTestReset() {
        compatibleLODCache.removeAll(keepingCapacity: false)
        compatibleLODCacheAggregateReferences = 0
        compatibleLODCacheHits = 0
        compatibleLODCacheMisses = 0
        compatibleLODCacheFallbacks = 0
        compatibleLODCacheSortedHits = 0
        compatibleLODCacheFilterEvaluations = 0
        compatibleLODCacheSortEvaluations = 0
    }

    @discardableResult
    mutating func compatibleLODCacheTestStore(
        prototypeID: String,
        profileID: String,
        originalOrder: [RangeBakedLODVariant],
        sortedByMinimumProjectedPixels: [RangeBakedLODVariant]? = nil
    ) -> Bool {
        guard let profile = assets.profiles.first(where: { $0.id == profileID }) else { return false }
        let key = RangeCompatibleLODCacheKey(
            canonicalPrototypeID: prototypeID,
            profile: RangeCompactTurfProfileIdentity(profile))
        let entry = RangeCompatibleLODCacheEntry(
            originalOrder: originalOrder,
            sortedByMinimumProjectedPixels: sortedByMinimumProjectedPixels)
        return storeCompatibleLODCacheEntry(entry, for: key)
    }

    @discardableResult
    mutating func compatibleLODCacheTestMaterializeSorted(
        prototypeID: String,
        profileID: String
    ) -> Bool {
        guard let profile = assets.profiles.first(where: { $0.id == profileID }),
              let prototype = prototypeByID[prototypeID] else { return false }
        let compatible = compatibleLODs(for: prototype, profile: profile)
        _ = sortedCompatibleLODs(for: prototype, profile: profile, compatible: compatible)
        let key = RangeCompatibleLODCacheKey(
            canonicalPrototypeID: prototypeID,
            profile: RangeCompactTurfProfileIdentity(profile))
        return compatibleLODCache[key]?.sortedByMinimumProjectedPixels != nil
    }

    mutating func compatibleLODCacheTestMaterializeSortedResult(
        prototypeID: String,
        profileID: String
    ) -> [RangeBakedLODVariant]? {
        guard let profile = assets.profiles.first(where: { $0.id == profileID }),
              let prototype = prototypeByID[prototypeID] else { return nil }
        let compatible = compatibleLODs(for: prototype, profile: profile)
        return sortedCompatibleLODs(for: prototype, profile: profile, compatible: compatible)
    }

    @discardableResult
    mutating func compactTurfCandidateMemoTestStore(
        streamID: String,
        profileID: String,
        allowCandidateFixedFan: Bool = false,
        usesVerifiedChildPartitions: Bool = false,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil,
        sets: [RangeResidencyPlannerCompactTurfCandidateMemoTestSet]
    ) -> Bool {
        guard let profile = assets.profiles.first(where: { $0.id == profileID }) else { return false }
        let key = compactTurfCandidateCacheKey(
            streamID: streamID,
            profile: profile,
            allowCandidateFixedFan: allowCandidateFixedFan,
            useVerifiedChildPartitions: usesVerifiedChildPartitions,
            forestShadowPolicy: forestShadowPolicy)
        let rawResourceSets = Dictionary(uniqueKeysWithValues: sets.map {
            (RangeCompactTurfCandidateSetKey(prototypeID: $0.prototypeID, lodID: $0.lodID), $0.rawResourceIDs)
        })
        return storeCompactTurfCandidateCacheEntry(
            RangeCompactTurfCandidateCacheEntry(rawResourceSets: rawResourceSets), for: key)
    }

    @discardableResult
    mutating func dependencyMemoTestStore(resourceID: String,
                                           fixedFanProfileID: String? = nil,
                                           forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil,
                                           dependencies: Set<String>) -> Bool {
        storeResourceDependencyCache(
            dependencies,
            for: dependencyMemoTestKey(
                resourceID: resourceID,
                fixedFanProfileID: fixedFanProfileID,
                forestShadowPolicy: forestShadowPolicy))
    }

    mutating func dependencyMemoTestLookup(resourceID: String,
                                            fixedFanProfileID: String? = nil,
                                            forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil) -> Set<String>? {
        let key = dependencyMemoTestKey(
            resourceID: resourceID,
            fixedFanProfileID: fixedFanProfileID,
            forestShadowPolicy: forestShadowPolicy)
        guard let entry = resourceDependencyCache[key] else {
            dependencyMemoMisses += 1
            return nil
        }
        dependencyMemoHits += 1
        touchResourceDependencyCacheKey(key)
        return entry.dependencies
    }

    mutating func dependencyMemoTestSetNextAccessOrdinal(_ value: UInt64) {
        dependencyMemoNextAccessOrdinal = value
    }

    mutating func beginMemoWitness(sampleCount: Int,
                                   currentTimeSeconds: Double,
                                   profileID: String,
                                   residentResourceCount: Int,
                                   forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?) {
        memoWitnessEnabled = true
        memoWitnessStartedAt = DispatchTime.now().uptimeNanoseconds
        memoWitnessSampleCount = sampleCount
        memoWitnessPrefetchSampleCount = 0
        memoWitnessCurrentTimeSeconds = currentTimeSeconds
        memoWitnessProfileID = profileID
        memoWitnessResidentResourceCount = residentResourceCount
        memoWitnessForestShadowEnabled = forestShadowPolicy?.enabled ?? false
        memoWitnessQualifiedForestMaterialCount = forestShadowPolicy?.qualifiedMaterialIDs.count ?? 0
        memoWitnessMemoEntriesBefore = resourceDependencyCache.count
        memoWitnessMemoAggregateIDsBefore = resourceDependencyCacheAggregateIDs
        memoWitnessMemoHitsBefore = dependencyMemoHits
        memoWitnessMemoMissesBefore = dependencyMemoMisses
        memoWitnessMemoEvictionsBefore = dependencyMemoEvictions
        memoWitnessMemoOversizedFallbacksBefore = dependencyMemoOversizedFallbacks
        memoWitnessMemoDisabledExpansionsBefore = dependencyMemoDisabledExpansions
        memoWitnessCandidateMemoEntriesBefore = compactTurfCandidateCache.count
        memoWitnessCandidateMemoAggregateIDsBefore = compactTurfCandidateCacheAggregateIDs
        memoWitnessCandidateMemoHitsBefore = compactTurfCandidateMemoHits
        memoWitnessCandidateMemoMissesBefore = compactTurfCandidateMemoMisses
        memoWitnessCandidateMemoFallbacksBefore = compactTurfCandidateMemoFallbacks
        memoWitnessCandidateMemoGeometryExpansionsAvoidedBefore = compactTurfCandidateMemoGeometryExpansionsAvoided
        memoWitnessCompatibleLODCacheHitsBefore = compatibleLODCacheHits
        memoWitnessCompatibleLODCacheMissesBefore = compatibleLODCacheMisses
        memoWitnessCompatibleLODCacheFallbacksBefore = compatibleLODCacheFallbacks
        memoWitnessCompatibleLODCacheSortedHitsBefore = compatibleLODCacheSortedHits
        memoWitnessCompatibleLODCacheFilterEvaluationsBefore = compatibleLODCacheFilterEvaluations
        memoWitnessCompatibleLODCacheSortEvaluationsBefore = compatibleLODCacheSortEvaluations
        memoWitnessResourceSelectionCallCount = 0
        memoWitnessResourceSeedDurationNanoseconds = 0
        memoWitnessResourceTurfDurationNanoseconds = 0
        memoWitnessResourceInstanceDurationNanoseconds = 0
        memoWitnessChooseLODCallCount = 0
        memoWitnessChooseLODDurationNanoseconds = 0
        memoWitnessGeometryExpansionCallCount = 0
        memoWitnessGeometryExpansionDurationNanoseconds = 0
        memoWitnessTurfPrototypeIterations = 0
        memoWitnessTurfLODIterations = 0
        memoWitnessTouchCalls = 0
        memoWitnessTouchSearchSteps = 0
        memoWitnessTouchShiftedEntries = 0
        memoWitnessTouchMaxOrderLength = 0
        memoWitnessUncachedExpansionCalls = 0
        memoWitnessClosureCalls = 0
        memoWitnessClosureVisitedIDs = 0
        memoWitnessClosureOutputIDs = 0
        memoWitnessAuthorityCalls = 0
        memoWitnessTouchDurationNanoseconds = 0
        memoWitnessUncachedExpansionDurationNanoseconds = 0
        memoWitnessResourceSelectionDurationNanoseconds = 0
        memoWitnessResourceClosureDurationNanoseconds = 0
        memoWitnessAuthorityCheckDurationNanoseconds = 0
    }

    mutating func finishMemoWitness(_ decision: RangeResidencyDecision) -> RangeResidencyPlannerMemoWitness? {
        guard memoWitnessEnabled else { return nil }
        let witness = RangeResidencyPlannerMemoWitness(
            sampleCount: memoWitnessSampleCount,
            prefetchSampleCount: memoWitnessPrefetchSampleCount,
            currentTimeSeconds: memoWitnessCurrentTimeSeconds,
            profileID: memoWitnessProfileID,
            residentResourceCount: memoWitnessResidentResourceCount,
            forestShadowEnabled: memoWitnessForestShadowEnabled,
            qualifiedForestMaterialCount: memoWitnessQualifiedForestMaterialCount,
            memoEntriesBefore: memoWitnessMemoEntriesBefore,
            memoEntriesAfter: resourceDependencyCache.count,
            memoAggregateIDsBefore: memoWitnessMemoAggregateIDsBefore,
            memoAggregateIDsAfter: resourceDependencyCacheAggregateIDs,
            memoHits: dependencyMemoHits - memoWitnessMemoHitsBefore,
            memoMisses: dependencyMemoMisses - memoWitnessMemoMissesBefore,
            memoEvictions: dependencyMemoEvictions - memoWitnessMemoEvictionsBefore,
            memoOversizedFallbacks: dependencyMemoOversizedFallbacks - memoWitnessMemoOversizedFallbacksBefore,
            memoDisabledExpansions: dependencyMemoDisabledExpansions - memoWitnessMemoDisabledExpansionsBefore,
            candidateMemoHits: compactTurfCandidateMemoHits - memoWitnessCandidateMemoHitsBefore,
            candidateMemoMisses: compactTurfCandidateMemoMisses - memoWitnessCandidateMemoMissesBefore,
            candidateMemoFallbacks: compactTurfCandidateMemoFallbacks - memoWitnessCandidateMemoFallbacksBefore,
            candidateMemoEntriesBefore: memoWitnessCandidateMemoEntriesBefore,
            candidateMemoEntriesAfter: compactTurfCandidateCache.count,
            candidateMemoAggregateIDsBefore: memoWitnessCandidateMemoAggregateIDsBefore,
            candidateMemoAggregateIDsAfter: compactTurfCandidateCacheAggregateIDs,
            candidateMemoGeometryExpansionsAvoided: compactTurfCandidateMemoGeometryExpansionsAvoided - memoWitnessCandidateMemoGeometryExpansionsAvoidedBefore,
            compatibleLODCacheHits: compatibleLODCacheHits - memoWitnessCompatibleLODCacheHitsBefore,
            compatibleLODCacheMisses: compatibleLODCacheMisses - memoWitnessCompatibleLODCacheMissesBefore,
            compatibleLODCacheFallbacks: compatibleLODCacheFallbacks - memoWitnessCompatibleLODCacheFallbacksBefore,
            compatibleLODCacheSortedHits: compatibleLODCacheSortedHits - memoWitnessCompatibleLODCacheSortedHitsBefore,
            compatibleLODCacheEntriesAfter: compatibleLODCache.count,
            compatibleLODCacheAggregateReferencesAfter: compatibleLODCacheAggregateReferences,
            compatibleLODCacheFilterEvaluations: compatibleLODCacheFilterEvaluations - memoWitnessCompatibleLODCacheFilterEvaluationsBefore,
            compatibleLODCacheSortEvaluations: compatibleLODCacheSortEvaluations - memoWitnessCompatibleLODCacheSortEvaluationsBefore,
            resourceSelectionCallCount: memoWitnessResourceSelectionCallCount,
            resourceSeedDurationNanoseconds: memoWitnessResourceSeedDurationNanoseconds,
            resourceTurfDurationNanoseconds: memoWitnessResourceTurfDurationNanoseconds,
            resourceInstanceDurationNanoseconds: memoWitnessResourceInstanceDurationNanoseconds,
            chooseLODCallCount: memoWitnessChooseLODCallCount,
            chooseLODDurationNanoseconds: memoWitnessChooseLODDurationNanoseconds,
            geometryExpansionCallCount: memoWitnessGeometryExpansionCallCount,
            geometryExpansionDurationNanoseconds: memoWitnessGeometryExpansionDurationNanoseconds,
            turfPrototypeIterations: memoWitnessTurfPrototypeIterations,
            turfLODIterations: memoWitnessTurfLODIterations,
            touchCalls: memoWitnessTouchCalls,
            touchSearchSteps: memoWitnessTouchSearchSteps,
            touchShiftedEntries: memoWitnessTouchShiftedEntries,
            touchMaxOrderLength: memoWitnessTouchMaxOrderLength,
            uncachedExpansionCalls: memoWitnessUncachedExpansionCalls,
            closureCalls: memoWitnessClosureCalls,
            closureVisitedIDs: memoWitnessClosureVisitedIDs,
            closureOutputIDs: memoWitnessClosureOutputIDs,
            authorityCalls: memoWitnessAuthorityCalls,
            touchDurationNanoseconds: memoWitnessTouchDurationNanoseconds,
            uncachedExpansionDurationNanoseconds: memoWitnessUncachedExpansionDurationNanoseconds,
            resourceSelectionDurationNanoseconds: memoWitnessResourceSelectionDurationNanoseconds,
            resourceClosureDurationNanoseconds: memoWitnessResourceClosureDurationNanoseconds,
            authorityCheckDurationNanoseconds: memoWitnessAuthorityCheckDurationNanoseconds,
            totalUpdateDurationNanoseconds: DispatchTime.now().uptimeNanoseconds - memoWitnessStartedAt,
            requiredResourceCount: decision.requiredResourceIDs.count,
            admissionResourceCount: decision.admissionResourceIDs.count,
            preloadResourceCount: decision.preloadResourceIDs.count)
        memoWitnessEnabled = false
        return witness
    }

    mutating func setMemoWitnessPrefetchSampleCount(_ count: Int) {
        guard memoWitnessEnabled else { return }
        memoWitnessPrefetchSampleCount = count
    }
#endif
    private var lastRequiredAt: [String: Double] = [:]
#if DEBUG
    // Unset in ordinary operation. Observation cannot supply a selected LOD.
    var lodDiagnosticRequestID = ""
    var lodDiagnosticObserver: (@Sendable (RangeLODDiagnosticObservation) -> Void)?
#endif

    public init(assets: RangeBakedAssetManifest, sourceImageGradeAuthority: RangeSourceImageGradeAuthority? = nil, sourceNormalMapAuthority: RangeSourceNormalMapAuthority? = nil, sourceFourImagePBRAuthority: RangeSourceFourImagePBRAuthority? = nil, mulchLinearDiagnosticAuthority: RangeMulchLinearDiagnosticAuthority? = nil, sourceBunkerAuthority: RangeSourceBunkerAuthority? = nil, sourceRampWeightAuthority: RangeSourceRampWeightAuthority? = nil, porchAuthority: RangePorchDiagnosticAuthority? = nil, sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority? = nil, profileQualificationIdentity: String? = nil, permittedResourceIDs: Set<String>? = nil, effectiveResourceCosts: RangeEffectiveResourceCostMap = .empty) throws {
        self.storage = try RangeResidencyPlannerStorage(
            assets: assets,
            sourceImageGradeAuthority: sourceImageGradeAuthority,
            sourceNormalMapAuthority: sourceNormalMapAuthority,
            sourceFourImagePBRAuthority: sourceFourImagePBRAuthority,
            mulchLinearDiagnosticAuthority: mulchLinearDiagnosticAuthority,
            sourceBunkerAuthority: sourceBunkerAuthority,
            sourceRampWeightAuthority: sourceRampWeightAuthority,
            porchAuthority: porchAuthority,
            sourceFloorAuthority: sourceFloorAuthority,
            profileQualificationIdentity: profileQualificationIdentity,
            permittedResourceIDs: permittedResourceIDs,
            effectiveResourceCosts: effectiveResourceCosts)
    }

    /// Validates the immutable descriptor/catalog binding once per compact
    /// descriptor and effective-policy identity. The full role/graph proof
    /// projection can be many megabytes; camera updates must reuse this
    /// decision rather than canonicalizing and hashing it again.
    private mutating func cachedRoleBinding(
        descriptor: RangeRoleScopedShadowSelection?,
        policy: RangeEffectiveForestShadowMaterialPolicy?,
        profileID: String
    ) -> RangeRoleBindingResult {
        guard let descriptor,
              let policy,
              policy.enabled,
              policy.profileID == profileID else {
            return RangeRoleBindingResult(valid: false, validatedGroupIDs: [])
        }
        let profileProofs = descriptor.fieldProofsByProfile.map { proofs in
            RangeCanonicalWire.utf8Sorted(Array(proofs.keys)).compactMap { key -> String? in
                guard let proof = proofs[key] else { return nil }
                return "\(key)=\(proof.resourceID):\(proof.catalogSHA256):\(proof.sourceQualification):\(proof.format)"
            }.joined(separator: ",")
        } ?? "nil"
        let qualification = descriptor.sourceQualificationProof.map { proof in
            "\(proof.catalogResourceID):\(proof.catalogSHA256):\(proof.sourceQualification):\(proof.expectedGraphFingerprint)"
        } ?? "nil"
        let key = RangeRoleBindingCacheKey(
            descriptorRuntimeIdentity: descriptor.runtimeDescriptorIdentity,
            descriptorPolicyIdentity: descriptor.policyIdentity,
            descriptorSourceHash: descriptor.sourceHash,
            descriptorRoleProofSHA256: descriptor.roleProofSHA256,
            descriptorRoleFingerprint: descriptor.roleProof?.fingerprint ?? "nil",
            descriptorFieldProofSHA256: descriptor.fieldProofSHA256,
            descriptorLightingProofSHA256: descriptor.lightingProofSHA256,
            descriptorProfileProofs: profileProofs,
            descriptorQualification: qualification,
            effectivePolicy: policy)
        if let cached = roleBindingCache[key] { return cached }
        let valid = descriptor.matchesCurrentBinding(in: assets, policy: policy)
        let result = RangeRoleBindingResult(
            valid: valid,
            validatedGroupIDs: valid ? Set((descriptor.receiverGroups ?? []).map(\.groupID)) : [])
        // Descriptor generations and effective policies are bounded by the
        // current scene handoff. Keep a small cap for repeated QA package
        // swaps while retaining all common profile/policy entries.
        if roleBindingCache.count >= 16 {
            roleBindingCache.removeAll(keepingCapacity: true)
        }
        roleBindingCache[key] = result
        return result
    }

    public mutating func update(samples: [RangeCameraSample], currentTimeSeconds: Double, profileID: String, residentResourceIDs: Set<String>, nowSeconds: Double, allowCandidateFixedFan: Bool = false, additionalRequiredResourceIDs: Set<String> = [], forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil, roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil, usesVerifiedChildPartitions: Bool = false, cancellationCheck: @escaping @Sendable () throws -> Void = {}) throws -> RangeResidencyDecision {
        try cancellationCheck()
        guard currentTimeSeconds.isFinite && nowSeconds.isFinite else { throw RangeResidencyPlannerError.invalidTime }
        guard let profile = assets.profiles.first(where: { $0.id == profileID }) else { throw RangeResidencyPlannerError.unknownProfile(profileID) }
        let global = Set(assets.globalCellIDs)
        // The manifest/proof binding is immutable for this update. Cache it
        // once so the bounded future sample set performs only spatial and
        // owner-index lookups, never repeated graph hashing/canonicalization.
        let roleBinding = cachedRoleBinding(descriptor: roleScopedShadowSelection,
                                            policy: forestShadowPolicy,
                                            profileID: profileID)
        let sampleAtTime = samples.min { abs($0.timeSeconds - currentTimeSeconds) < abs($1.timeSeconds - currentTimeSeconds) }
        // Two seconds is the minimum configured look-ahead for
        // a camera-dependent cut. Older manifests may still say 1.5; clamp
        // their effective horizon here so a slow device cannot expose a hole
        // while the producer contract is being upgraded.
        let preloadHorizonSeconds = max(2, profile.preloadHorizonSeconds)
        let candidates = samples.filter { $0.timeSeconds >= currentTimeSeconds - 1e-9 && $0.timeSeconds <= currentTimeSeconds + preloadHorizonSeconds + 1e-9 }
        let movementLeaseWindowSeconds = 0.15
        var visible = global
        var currentResourceCells = global
        let currentProjection = try sampleAtTime.map {
            try sampleProjection(for: $0,
                                 descriptor: roleScopedShadowSelection,
                                 policy: forestShadowPolicy,
                                 binding: roleBinding.valid,
                                 validatedGroupIDs: roleBinding.validatedGroupIDs)
        }
        if let projection = currentProjection {
            visible.formUnion(projection.coverage.visibleCellIDs)
            currentResourceCells.formUnion(projection.coverage.resourceCellIDs)
        }
        let roleScope = currentProjection?.roleScope
        // Keep optional prefetch bounded.  Samples inside the movement lease
        // are handled exactly below; samples beyond that lease are warm-cache
        // hints and must not turn a 120-sample trajectory into a second full
        // residency pass.  The selected representatives preserve the first,
        // last, and evenly spaced poses over the remaining horizon.
        let optionalPrefetchSamples = boundedOptionalPrefetchSamples(
            candidates,
            currentTimeSeconds: currentTimeSeconds,
            movementWindowSeconds: movementLeaseWindowSeconds,
            maximumCount: 24
        )
#if DEBUG
        setMemoWitnessPrefetchSampleCount(optionalPrefetchSamples.count)
#endif
        var preloadCoverageBySample: [(sample: RangeCameraSample, projection: RangeResidencySampleProjection)] = []
        for sample in optionalPrefetchSamples {
            try cancellationCheck()
            let projection = try sampleProjection(for: sample,
                                                  descriptor: roleScopedShadowSelection,
                                                  policy: forestShadowPolicy,
                                                  binding: roleBinding.valid,
                                                  validatedGroupIDs: roleBinding.validatedGroupIDs)
            preloadCoverageBySample.append((sample: sample, projection: projection))
        }
        let neighbors = Set(visible.compactMap { cellByID[$0] }.flatMap(\.neighbors)).subtracting(global)

        var selectedByInstance: [String: String] = [:]
        var selectedByPrototype: [String: String] = [:]
        var required = Set<String>(), admission = Set<String>(), preload = Set<String>()
        if let current = sampleAtTime {
            for id in currentResourceCells { try cancellationCheck(); if let cell = cellByID[id] { required.formUnion(try resources(for: cell, sample: current, profile: profile, profileID: profile.id, selectedByInstance: &selectedByInstance, selectedByPrototype: &selectedByPrototype, allowCandidateFixedFan: allowCandidateFixedFan, forestShadowPolicy: forestShadowPolicy, roleScope: roleScope, usesVerifiedChildPartitions: usesVerifiedChildPartitions, sourceHeroCasterInstanceIDs: currentProjection?.sourceHeroCasterInstanceIDs ?? [], allowedInstanceIDs: currentProjection?.assemblyInstanceIDs, conservativeCasterCellIDs: currentProjection?.conservativeCasterCellIDs ?? [], conservativeCasterBounds: currentProjection?.conservativeCasterBounds ?? [], cancellationCheck: cancellationCheck)) } }
        } else {
            for id in currentResourceCells { try cancellationCheck(); if let cell = cellByID[id] { required.formUnion(try resources(for: cell, sample: nil, profile: profile, profileID: profile.id, selectedByInstance: &selectedByInstance, selectedByPrototype: &selectedByPrototype, allowCandidateFixedFan: allowCandidateFixedFan, forestShadowPolicy: forestShadowPolicy, roleScope: roleScope, usesVerifiedChildPartitions: usesVerifiedChildPartitions, sourceHeroCasterInstanceIDs: currentProjection?.sourceHeroCasterInstanceIDs ?? [], allowedInstanceIDs: currentProjection?.assemblyInstanceIDs, conservativeCasterCellIDs: currentProjection?.conservativeCasterCellIDs ?? [], conservativeCasterBounds: currentProjection?.conservativeCasterBounds ?? [], cancellationCheck: cancellationCheck)) } }
        }
        // Authored lighting is a scene-wide dependency rather than a property
        // of whichever camera cell happens to be visible. Keep the optional
        // camera sky resident alongside the IBL so a late sky load cannot
        // replace the background independently of its validated manifest
        // contract. The two IDs intentionally remain separate resources.
        if let lighting = assets.lighting {
            var lightingRoots: Set<String> = [lighting.environmentResourceID]
            if let skyID = lighting.cameraSkyResourceID { lightingRoots.insert(skyID) }
            required.formUnion(try resourceClosure(lightingRoots, forestShadowPolicy: forestShadowPolicy, fixedFanProfileID: profile.id))
        }
        // The optimized role graph is allowed to lease only after the
        // independent Source qualification catalog is itself in the same
        // closure. A descriptor without that typed resource falls back to
        // the full legacy source path in makeRoleScope.
        if let roleDescriptor = roleScopedShadowSelection,
           roleBinding.valid,
           let qualificationID = roleDescriptor.sourceQualificationProof?.catalogResourceID {
            required.formUnion(try resourceClosure(
                [qualificationID],
                forestShadowPolicy: forestShadowPolicy,
                fixedFanProfileID: profile.id))
        }
        // A quality profile may select a packed receiver field whose bytes are
        // supplied by a sidecar overlay rather than by the authored material
        // record. Treat that selected resource as part of the same required
        // lease so coordinator residency, loader proof, and renderer policy
        // cannot disagree on Q/P ownership.
        required.formUnion(additionalRequiredResourceIDs)
        try requirePermittedResources(required)
        // Only the next bounded camera step is a movement lease.  The rest
        // of the two-second horizon remains opportunistic warm prefetch and
        // may be evicted under the cache budget.  A trajectory's explicit
        // cellIDs are included alongside frustum overlap so a narrow turn or
        // contact/bounce cell cannot be skipped between display samples.
        // A single 60 Hz sample is not a useful movement lease when planning
        // is intentionally throttled to 30 Hz and UIKit may acknowledge the
        // prepared root a few frames later. Protect a bounded swept window so
        // a resident device keeps moving at 1x while the next plan commits.
        // The remainder of the configured two-second horizon stays optional
        // and is represented only by the bounded sample set above.
        var nextMovementTimeSeconds: Double?
        let movementSamples = candidates.filter {
            $0.timeSeconds > currentTimeSeconds + 1e-9 &&
            $0.timeSeconds <= currentTimeSeconds + movementLeaseWindowSeconds + 1e-9
        }
        if !movementSamples.isEmpty {
            nextMovementTimeSeconds = movementSamples.map(\.timeSeconds).max()
            var nextInstances: [String: String] = [:]
            var nextPrototypes: [String: String] = [:]
            for next in movementSamples {
                try cancellationCheck()
                let nextProjection = try sampleProjection(
                    for: next,
                    descriptor: roleScopedShadowSelection,
                    policy: forestShadowPolicy,
                    binding: roleBinding.valid,
                    validatedGroupIDs: roleBinding.validatedGroupIDs)
                let nextCells = nextProjection.coverage.resourceCellIDs
                let nextRoleScope = nextProjection.roleScope
                for id in nextCells {
                    try cancellationCheck()
                    if let cell = cellByID[id] {
                    admission.formUnion(try resources(for: cell, sample: next, profile: profile, profileID: profile.id, selectedByInstance: &nextInstances, selectedByPrototype: &nextPrototypes, allowCandidateFixedFan: allowCandidateFixedFan, forestShadowPolicy: forestShadowPolicy, roleScope: nextRoleScope, usesVerifiedChildPartitions: usesVerifiedChildPartitions, sourceHeroCasterInstanceIDs: nextProjection.sourceHeroCasterInstanceIDs, allowedInstanceIDs: nextProjection.assemblyInstanceIDs, conservativeCasterCellIDs: nextProjection.conservativeCasterCellIDs, conservativeCasterBounds: nextProjection.conservativeCasterBounds, cancellationCheck: cancellationCheck))
                    }
                }
            }
        }
        // A future camera sample may request a higher LOD for a cell that is
        // already visible now.  Keep its future resources in the preload set
        // without allowing those selections to overwrite the renderer's
        // current per-instance choice.
        let optionalCells = neighbors.union(global)
        for (sample, projection) in preloadCoverageBySample {
            try cancellationCheck()
            var futureInstances: [String: String] = [:]
            var futurePrototypes: [String: String] = [:]
            let sampleCells = projection.coverage.resourceCellIDs
            let futureRoleScope = projection.roleScope
            // Query only this sample's coverage plus the small global/neighbor
            // warm set.  Resources are still deduplicated in `preload`, while
            // LOD selection and bounds work scale with the sample's own
            // spatial footprint instead of the union across the whole horizon.
            for id in sampleCells.union(optionalCells) {
                try cancellationCheck()
                if let cell = cellByID[id] {
                    preload.formUnion(try resources(for: cell, sample: sample, profile: profile, profileID: profile.id, selectedByInstance: &futureInstances, selectedByPrototype: &futurePrototypes, allowCandidateFixedFan: allowCandidateFixedFan, forestShadowPolicy: forestShadowPolicy, roleScope: futureRoleScope, usesVerifiedChildPartitions: usesVerifiedChildPartitions, sourceHeroCasterInstanceIDs: projection.sourceHeroCasterInstanceIDs, allowedInstanceIDs: projection.assemblyInstanceIDs, conservativeCasterCellIDs: projection.conservativeCasterCellIDs, conservativeCasterBounds: projection.conservativeCasterBounds, cancellationCheck: cancellationCheck))
                }
            }
        }
        for id in required { lastRequiredAt[id] = nowSeconds }
        admission.subtract(required)
        let keep = required.union(admission).union(preload)
        let evictable = Set(residentResourceIDs.filter { !keep.contains($0) && nowSeconds - (lastRequiredAt[$0] ?? -.infinity) >= profile.evictionGraceSeconds })
        let estimated = try required.union(admission).reduce(into: Int64(0)) { total, id in
            let declared = resourceByID[id]?.estimatedDecodedBytes ?? 0
            let bytes = resourceByID[id].map { effectiveResourceCosts.effectiveBytes(for: $0) } ?? declared
            let (updated, overflow) = total.addingReportingOverflow(bytes)
            guard !overflow else {
                throw RangeResidencyPlannerError.invalidEffectiveCost("sum-overflow")
            }
            total = updated
        }
        let resourceBytes = Dictionary(uniqueKeysWithValues: keep.compactMap { id in
            resourceByID[id].map { (id, effectiveResourceCosts.effectiveBytes(for: $0)) }
        })
        let fixedFanSelection = try fixedFanViewSelection(
            currentSample: sampleAtTime,
            selectedByPrototype: selectedByPrototype,
            selectedByInstance: selectedByInstance,
            visibleCellIDs: visible,
            profile: profile)
        let movementLease = required.union(admission)
        let movementLeaseReady = movementLease.isSubset(of: residentResourceIDs)
        let admittedThrough = movementLeaseReady
            ? max(currentTimeSeconds, nextMovementTimeSeconds ?? currentTimeSeconds)
            : currentTimeSeconds
        return RangeResidencyDecision(visibleCellIDs: visible, requiredResourceIDs: required, admissionResourceIDs: admission, preloadResourceIDs: preload.subtracting(required).subtracting(admission), evictableResourceIDs: evictable, selectedLODByPrototype: selectedByPrototype, estimatedRequiredBytes: estimated, estimatedDecodedBytesByResource: resourceBytes, effectiveResourceCosts: effectiveResourceCosts, selectedLODByInstance: selectedByInstance, selectedFixedFanViewByPrototype: fixedFanSelection.selectedByPrototype, selectedFixedFanSecondaryViewByPrototype: fixedFanSelection.secondaryByPrototype, selectedFixedFanViewByInstance: fixedFanSelection.selectedByInstance, selectedFixedFanSecondaryViewByInstance: fixedFanSelection.secondaryByInstance, selectedFixedFanInvariantIdentityByPrototype: fixedFanSelection.invariantByPrototype, selectedFixedFanInvariantIdentityByInstance: fixedFanSelection.invariantByInstance, maxConcurrentLoads: profile.maxConcurrentHeavyLoads, warmCacheLimitBytes: profile.warmCacheLimitBytes, admittedThroughTimeSeconds: admittedThrough, movementLeaseReady: movementLeaseReady, visibleInstanceIDs: roleScope?.visibleInstanceIDs, selectedInstanceIDs: roleScope?.selectedInstanceIDs, selectedStaticResourceIDs: roleScope?.selectedStaticResourceIDs, selectedSunAInstanceIDs: roleScope?.sunAInstanceIDs ?? [], selectedSunAStaticResourceIDs: roleScope?.sunAStaticResourceIDs ?? [], selectedSunBInstanceIDs: roleScope?.sunBInstanceIDs ?? [], selectedSunBStaticResourceIDs: roleScope?.sunBStaticResourceIDs ?? [], activeReceiverScopeBounds: roleScope?.activeReceiverBounds ?? [], selectionPolicyIdentity: roleScope?.identity, profileQualificationIdentity: profileQualificationIdentity, usesVerifiedChildPartitions: usesVerifiedChildPartitions && roleScope != nil, assemblyCellIDs: currentProjection?.coverage.resourceCellIDs, assemblyInstanceIDs: currentProjection?.assemblyInstanceIDs, conservativeCasterCellIDs: currentProjection?.conservativeCasterCellIDs ?? [], conservativeCasterBounds: currentProjection?.conservativeCasterBounds ?? [])
    }

    /// Fixed-fan selection is deliberately a non-inlined phase boundary. The
    /// update/resource phase can hold large value-style residency closures;
    /// keeping this post-resource selection in its own frame prevents those
    /// temporaries from accumulating on the detached planning worker stack.
    @inline(never)
    private func fixedFanViewSelection(
        currentSample: RangeCameraSample?,
        selectedByPrototype: [String: String],
        selectedByInstance: [String: String],
        visibleCellIDs: Set<String>,
        profile: RangeBakedQualityProfile) throws -> RangeFixedFanViewSelection {
        var selectedByPrototypeResult: [String: String] = [:]
        var secondaryByPrototypeResult: [String: String] = [:]
        var selectedByInstanceResult: [String: String] = [:]
        var secondaryByInstanceResult: [String: String] = [:]
        var invariantByPrototypeResult: [String: String] = [:]
        var invariantByInstanceResult: [String: String] = [:]
        if let current = currentSample,
           let forward = (current.lookAtRealityKit - current.positionRealityKit).normalized() {
            let azimuth = atan2(forward.x, -forward.z) * 180 / .pi
            let elevation = asin(min(1, max(-1, forward.y))) * 180 / .pi
            for prototypeID in selectedByPrototype.keys {
                guard let fan = prototypeByID[prototypeID]?.fixedFan,
                      let selection = RangeFixedFanSelector.choose(contract: fan,
                                                                    azimuthDegrees: azimuth,
                                                                    elevationDegrees: elevation,
                                                                    lightBucketID: current.lightBucketID,
                                                                    cameraRay: forward) else { continue }
                selectedByPrototypeResult[prototypeID] = selection.selected.id
                secondaryByPrototypeResult[prototypeID] = selection.secondary.id
                if let prototype = prototypeByID[prototypeID],
                   let selectedLODID = selectedByPrototype[prototypeID],
                   prototype.lods.first(where: { $0.id == selectedLODID })?.resourceID == fan.cardModelResourceID,
                   let sourceHero = profileCompatibleSourceHero(prototype: prototype, profile: profile),
                   let identity = fixedFanSourceMaterialRandomInvariantIdentity(prototype: prototype, sourceHero: sourceHero, profileID: profile.id) {
                    invariantByPrototypeResult[prototypeID] = identity
                }
            }
            // A source placement can carry a different yaw from its shared
            // prototype. Recover the camera direction in the instance's
            // orthogonal local frame before selecting a canonical card. This
            // keeps a fixed fan source-relative; it never turns into a CPU
            // camera-facing billboard.
            for cellID in visibleCellIDs {
                guard let cell = cellByID[cellID] else { continue }
                for instance in cell.instances {
                    guard let selectedLODID = selectedByInstance[instance.id],
                          let prototype = prototypeByID[instance.prototypeID],
                          let fan = prototype.fixedFan,
                          instance.transformColumnMajor.count == 16 else { continue }
                    let m: [Double]
                    do {
                        // Admission and the selected fan frame must share the
                        // same complete effective world matrix. A present
                        // malformed override is a planner error; silently
                        // switching back to SourceHero here would let a
                        // nonuniform owner pass one half of the contract and
                        // render the other half in a different frame.
                        m = try instance.effectiveTransformColumnMajor(forSelectedLODID: selectedLODID)
                    } catch {
                        throw RangeResidencyPlannerError.invalidTransform("\(instance.id):lod-transform:\(selectedLODID)")
                    }
                    // The source capture orbits the transformed prototype
                    // bounds center.  Using the matrix translation here is
                    // wrong for TreeSmall02 (its local origin is offset from
                    // the canopy center), and can select a card from the
                    // wrong view bucket even when the instance pose is valid.
                    let boundsCorners = transformedBoundsCorners(instance: instance, prototype: prototype)
                    let center = boundsCorners.reduce(Vector3D(0, 0, 0), +) / Double(max(1, boundsCorners.count))
                    let toCamera = current.positionRealityKit - center
                    guard let normalizedWorld = toCamera.normalized() else { continue }
                    let local = Vector3D(
                        normalizedWorld.x * m[0] + normalizedWorld.y * m[1] + normalizedWorld.z * m[2],
                        normalizedWorld.x * m[4] + normalizedWorld.y * m[5] + normalizedWorld.z * m[6],
                        normalizedWorld.x * m[8] + normalizedWorld.y * m[9] + normalizedWorld.z * m[10])
                    guard let normalizedLocal = local.normalized() else { continue }
                    let instanceAzimuth = atan2(normalizedLocal.x, -normalizedLocal.z) * 180 / .pi
                    let instanceElevation = asin(min(1, max(-1, normalizedLocal.y))) * 180 / .pi
                    guard let instanceLightBucket = fixedFanLightBucketID(fan, transformColumnMajor: m) else { continue }
                    if let selection = RangeFixedFanSelector.choose(contract: fan,
                                                                      azimuthDegrees: instanceAzimuth,
                                                                      elevationDegrees: instanceElevation,
                                                                      lightBucketID: instanceLightBucket,
                                                                      cameraRay: normalizedLocal) {
                        selectedByInstanceResult[instance.id] = selection.selected.id
                        secondaryByInstanceResult[instance.id] = selection.secondary.id
                        if prototype.lods.first(where: { $0.id == selectedLODID })?.resourceID == fan.cardModelResourceID,
                           let sourceHero = profileCompatibleSourceHero(prototype: prototype, profile: profile),
                           let identity = fixedFanSourceMaterialRandomInvariantIdentity(prototype: prototype, sourceHero: sourceHero, profileID: profile.id) {
                            invariantByInstanceResult[instance.id] = identity
                        }
                    }
                }
            }
        }
        return RangeFixedFanViewSelection(
            selectedByPrototype: selectedByPrototypeResult,
            secondaryByPrototype: secondaryByPrototypeResult,
            selectedByInstance: selectedByInstanceResult,
            secondaryByInstance: secondaryByInstanceResult,
            invariantByPrototype: invariantByPrototypeResult,
            invariantByInstance: invariantByInstanceResult)
    }

    /// Resolves one complete sample projection. The binding decision and the
    /// conservative/optimized branch are made once, then carried into all
    /// resource and scene consumers for this sample.
    private func sampleProjection(for sample: RangeCameraSample,
                                  descriptor: RangeRoleScopedShadowSelection?,
                                  policy: RangeEffectiveForestShadowMaterialPolicy?,
                                  binding: Bool,
                                  validatedGroupIDs: Set<String>) throws -> RangeResidencySampleProjection {
        let base = try baseCellIDs(for: sample)
        let roleScope = binding
            ? makeRoleScope(descriptor: descriptor,
                            sample: sample,
                            baseCellIDs: base,
                            forestShadowPolicy: policy,
                            validatedGroupIDs: validatedGroupIDs)
            : nil
        let optimized = roleScope != nil
        let oneHopShadowCells = Set(base.compactMap { cellByID[$0] }
            .flatMap(\.shadowInfluenceCellIDs))
        var resourceCells = base
        let directOwnerCells = ownerCells(for: roleScope?.visibleInstanceIDs ?? visibleInstanceIDs(in: base, sample: sample),
                                          staticResourceIDs: roleScope?.selectedStaticResourceIDs ?? directStaticResourceIDs(in: base))
        resourceCells.formUnion(directOwnerCells)
        let conservativeCasterCellIDs: Set<String>
        if roleScope == nil {
            // BASE may contain an actual static Turf/model caster whose cell
            // did not list itself in shadowInfluenceCellIDs. Keep those typed
            // geometry containers in the same bounded fallback authority as
            // the explicit one-hop cells. Scalar/field/operation rows remain
            // bookkeeping and cannot expand fallback into a global union.
            let typedBaseCasterCells = Set(base.filter { cellID in
                guard let cell = cellByID[cellID] else { return false }
                return cell.staticResourceIDs.contains { resourceID in
                    guard let kind = resourceByID[resourceID]?.kind else { return false }
                    return kind == .model || kind == .turfSpatialStream
                }
            })
            conservativeCasterCellIDs = oneHopShadowCells.union(typedBaseCasterCells)
        } else {
            conservativeCasterCellIDs = []
        }
        let conservativeCasterBounds: [RangeTurfBounds] = conservativeCasterCellIDs.compactMap { cellID -> RangeTurfBounds? in
            guard let cell = cellByID[cellID] else { return nil }
            return try? RangeTurfBounds(minimum: cell.boundsMinimum, maximum: cell.boundsMaximum)
        }
        if optimized, let roleScope {
            resourceCells.formUnion(ownerCells(for: roleScope.selectedInstanceIDs,
                                                staticResourceIDs: roleScope.selectedStaticResourceIDs))
        } else {
            resourceCells.formUnion(oneHopShadowCells)
            resourceCells.formUnion(ownerCells(for: visibleInstanceIDs(in: base, sample: sample),
                                                staticResourceIDs: directStaticResourceIDs(in: base)))
            // Shadow cells are containers for conservative caster rows. Keep
            // their own rows assembled while retaining BASE as the only
            // receiver visibility coverage.
        }
        var assemblyInstanceIDs: Set<String>? = roleScope?.selectedInstanceIDs
        var sourceHeroCasterInstanceIDs = roleScope?.sourceHeroCasterInstanceIDs ?? []
        if !optimized {
            assemblyInstanceIDs = visibleInstanceIDs(in: base, sample: sample)
                .union(oneHopShadowCells.compactMap { cellByID[$0] }.flatMap { $0.instances.map(\.id) })
            // The selected fallback containers include both visible BASE
            // rows and the one-hop shadow rows. A BASE caster need not list
            // its own cell in shadowInfluenceCellIDs, so deriving forced
            // SourceHero only from shadow cells silently leaves that caster
            // on a card (which casts no shadow). Keep the caster-owner set
            // independent from receiver visibility while preserving the
            // exact shared assembly selection used by all sample phases.
            sourceHeroCasterInstanceIDs = Set((assemblyInstanceIDs ?? [])
                .compactMap { instanceByID[$0] }
                .filter { prototypeByID[$0.prototypeID]?.fixedFan != nil }
                .map(\.id))
        }
        let coverage = RangeResidencySampleCoverage(
            baseCoverage: base,
            visibleCellIDs: base,
            lookupOwnerCellIDs: resourceCells.subtracting(base),
            resourceCellIDs: resourceCells)
        return RangeResidencySampleProjection(coverage: coverage,
                                              roleScope: roleScope,
                                              assemblyInstanceIDs: assemblyInstanceIDs,
                                              sourceHeroCasterInstanceIDs: sourceHeroCasterInstanceIDs,
                                              conservativeCasterCellIDs: conservativeCasterCellIDs,
                                              conservativeCasterBounds: conservativeCasterBounds,
                                              optimized: optimized)
    }

    private func baseCellIDs(for sample: RangeCameraSample) throws -> Set<String> {
        for id in sample.cellIDs {
            guard cellByID[id] != nil else { throw RangeResidencyPlannerError.unknownCell(id) }
        }
        var base = Set(spatialCandidates(for: sample)
            .filter { frustumIntersects($0, sample: sample) }
            .map(\.id))
        base.formUnion(sample.cellIDs)
        base.formUnion(assets.globalCellIDs)
        return base
    }

    private func visibleInstanceIDs(in baseCellIDs: Set<String>, sample: RangeCameraSample?) -> Set<String> {
        var candidateIDs = Set<String>()
        for cellID in baseCellIDs {
            candidateIDs.formUnion(instanceIDsByStorageCellID[cellID] ?? [])
            // Add only rows that authored this visibility relation. Adding
            // every row in the owner cell would let an unrelated row pass
            // the later Source-bounds test and become a receiver solely
            // because its neighbour named the same coverage cell.
            candidateIDs.formUnion(instanceIDsByVisibilityCellID[cellID] ?? [])
        }
        var result = Set<String>()
        for instanceID in candidateIDs {
            guard let instance = instanceByID[instanceID] else { continue }
            if let sample,
               !instanceBoundsIntersect(instance: instance,
                                        prototype: prototypeByID[instance.prototypeID],
                                        sample: sample) { continue }
            result.insert(instanceID)
        }
        return result
    }

    private func directStaticResourceIDs(in baseCellIDs: Set<String>) -> Set<String> {
        Set(baseCellIDs.compactMap { cellByID[$0] }.flatMap(\.staticResourceIDs))
    }

    /// Parent-stream role membership may be inherited by a sparse row or
    /// point variant only after the manifest's typed stream mapping is
    /// complete. A parent ID by itself is not geometry proof.
    private func verifiedTurfStream(_ streamID: String) -> RangeBakedTurfSpatialStreamDescriptor? {
        guard let resource = resourceByID[streamID],
              resource.kind == .turfSpatialStream,
              let stream = resource.turfSpatial else { return nil }
        if stream.meshOnlySparse == true {
            guard let rows = stream.sparseLODResources, !rows.isEmpty,
                  rows.allSatisfy({ prototypeByID[$0.prototypeID] != nil && resourceByID[$0.resourceID]?.kind == .model }) else { return nil }
        } else {
            guard !stream.variantPrototypeIDs.isEmpty,
                  stream.variantPrototypeIDs.values.allSatisfy({ prototypeByID[$0] != nil && !(prototypeByID[$0]?.lods.isEmpty ?? true) }) else { return nil }
        }
        return stream
    }

    private func canAffectActiveReceiver(_ bounds: RangeTurfBounds,
                                         streamID: String,
                                         roleScope: RangeRoleScopedRuntimeScope?) -> Bool {
        guard let roleScope,
              roleScope.activeReceiverBounds.isEmpty == false,
              roleScope.sunAStaticResourceIDs.contains(streamID) || roleScope.sunBStaticResourceIDs.contains(streamID),
              let sunDirection = assets.lighting?.sunDirectionRealityKit else { return false }
        return RangeTurfShadowCone.canAffect(source: bounds,
                                              receivers: roleScope.activeReceiverBounds,
                                              sunDirection: sunDirection,
                                              sunAngularDiameterDegrees: assets.lighting?.sunAngularDiameterDegrees)
    }

    private func makeRoleScope(descriptor: RangeRoleScopedShadowSelection?,
                               sample: RangeCameraSample?,
                               baseCellIDs: Set<String>,
                               forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
                               validatedGroupIDs: Set<String>) -> RangeRoleScopedRuntimeScope? {
        guard let descriptor,
              forestShadowPolicy?.enabled == true else { return nil }
        // A qualified footprint table requires a camera proof for every
        // optimized projection. Explicit cell requests without a sample may
        // use legacy storage-cell qualification, but they cannot silently
        // omit all local scope casters and remain optimized.
        if (descriptor.receiverScopes != nil || descriptor.receiverGeometryEnvelopes != nil) && sample == nil { return nil }
        if descriptor.receiverScopes != nil || descriptor.receiverGeometryEnvelopes != nil {
            guard let sunAngularDiameterDegrees = assets.lighting?.sunAngularDiameterDegrees,
                  sunAngularDiameterDegrees.isFinite,
                  sunAngularDiameterDegrees > 0,
                  sunAngularDiameterDegrees <= 180 else { return nil }
        }
        let directReceiverInstances = visibleInstanceIDs(in: baseCellIDs, sample: sample)
        let directStatic = directStaticResourceIDs(in: baseCellIDs)
        let storageByInstance = ownerCellIDByInstanceID
        let admittedGraphCellIDs = Set(directReceiverInstances.compactMap { storageByInstance[$0] })
            .union(baseCellIDs.filter { directStaticResourceIDs(in: [$0]).isEmpty == false })
        // An empty receiver projection is still optimizable when the
        // producer supplied a complete entry for every BASE cell. This keeps
        // an intentionally empty receiver from falling back to an unrelated
        // shadow neighborhood.
        let activeGraphCellIDs = admittedGraphCellIDs.isEmpty ? baseCellIDs : admittedGraphCellIDs
        let qualifiedGroups = (descriptor.receiverGroups ?? []).filter { group in
            // `validatedGroupIDs` is produced by the one cold immutable
            // binding proof above. Check it before any per-sample predicate;
            // calling `group.admits` here would re-run structural validation
            // over every caster contract on every current/prefetch sample.
            guard validatedGroupIDs.contains(group.groupID),
                  activeGraphCellIDs.contains(group.receiverCellID),
                  !directReceiverInstances.isDisjoint(with: Set(group.receiverInstanceIDs)),
                  let cameraSample = sample,
                  let lighting = assets.lighting else { return false }
            return group.matchesCameraAndSun(
                sample: cameraSample,
                sunDirectionRealityKit: lighting.sunDirectionRealityKit,
                sunAngularDiameterDegrees: lighting.sunAngularDiameterDegrees)
        }
        var receiverByID = Dictionary(uniqueKeysWithValues: descriptor.receiverCells.map { ($0.receiverCellID, $0) })
        // The ordinary row remains the fallback. A qualified group replaces
        // only its own mixed-cell receiver contribution with the producer's
        // per-receiver remainder; all other cells keep the complete original
        // caster union, including overlapping Headlands demand.
        for group in qualifiedGroups {
            receiverByID[group.receiverCellID] = group.remainder
        }
        guard !activeGraphCellIDs.isEmpty,
              activeGraphCellIDs.allSatisfy({ receiverByID[$0] != nil }) else { return nil }
        var visibleInstances = Set<String>()
        visibleInstances.formUnion(directReceiverInstances)
        let fieldInstances = Set(descriptor.fieldGroundInstanceIDs + descriptor.mixedReceiverInstanceIDs)
        let fieldStatic = Set(descriptor.fieldGroundStaticResourceIDs + descriptor.mixedReceiverStaticResourceIDs)
        // Field coverage is an independent Source geometry authority. It is
        // intentionally separate from matchedForestInstanceIDs, which only
        // describes representation/SourceHero qualification. Legacy
        // descriptors preserve the old matched-forest fallback.
        let fieldCoveredSourceCasterInstances = Set(
            descriptor.fieldCoveredSourceCasterInstanceIDs ?? descriptor.matchedForestInstanceIDs)
        let mixedInstances = Set(descriptor.mixedReceiverInstanceIDs)
        let mixedStatic = Set(descriptor.mixedReceiverStaticResourceIDs)
        var sunAInstances = Set<String>()
        var sunAStatic = Set<String>()
        var sunBInstances = Set<String>()
        var sunBStatic = Set<String>()
        let activeReceiverCells = activeGraphCellIDs.compactMap { receiverByID[$0] }
        // Ocean owners represented by receiverScopes are footprint-scoped
        // receivers. Their global storage row may still be present for
        // compatibility, but it must not be treated as an ordinary receiver
        // envelope: doing so would reactivate the global-background bounds
        // and widen every local Turf projection. Keep a row when it contains
        // any ordinary instance/static receiver as well, because a mixed cell
        // still needs its ordinary geometry envelope.
        let scopedReceiverInstanceIDs = Set((descriptor.receiverScopes ?? []).flatMap(\.receiverInstanceIDs))
        let ordinaryActiveReceiverCells = activeReceiverCells.filter { receiver in
            guard let storageCell = cellByID[receiver.receiverCellID] else { return true }
            let instanceIDs = Set(storageCell.instances.map(\.id))
            // Only typed render geometry is an ordinary static receiver. A
            // scalar/field/operation dependency on a legacy global row is
            // bookkeeping and cannot turn a scope-only Ocean row into a
            // global envelope.
            let hasTypedOrdinaryStatic = storageCell.staticResourceIDs.contains { resourceID in
                guard let kind = resourceByID[resourceID]?.kind else { return false }
                return kind == .model || kind == .turfSpatialStream
            }
            // A nonempty row whose every owner is scope-qualified remains
            // footprint-scoped even if the legacy storage row also carries
            // broad static-resource bookkeeping. Do not let that bookkeeping
            // resurrect the global Ocean union as an ordinary envelope.
            if !instanceIDs.isEmpty,
               instanceIDs.isSubset(of: scopedReceiverInstanceIDs),
               !hasTypedOrdinaryStatic {
                return false
            }
            let hasOrdinaryInstance = !instanceIDs.subtracting(scopedReceiverInstanceIDs).isEmpty
            let hasOrdinaryStatic = hasTypedOrdinaryStatic
            // An empty row with no typed render resource has no actual
            // receiver geometry. Treating it as ordinary would require a
            // fabricated envelope for a bookkeeping/global container and
            // could widen the projection back to the whole world.
            return hasOrdinaryInstance || hasOrdinaryStatic
        }
        // An admitted group owns the exact remainder envelope it was compiled
        // from. Keep the descriptor table for ordinary/fallback cells, then
        // replace only qualified group cells. Invalid groups deliberately do
        // not enter this map and therefore retain the original envelope.
        var actualReceiverEnvelopes = descriptor.receiverGeometryEnvelopes.map {
            Dictionary(uniqueKeysWithValues: $0.map { ($0.receiverCellID, $0) })
        }
        if !qualifiedGroups.isEmpty {
            if actualReceiverEnvelopes == nil { actualReceiverEnvelopes = [:] }
            for group in qualifiedGroups {
                actualReceiverEnvelopes?[group.receiverCellID] = group.remainderEnvelope
            }
        }
        if let actualReceiverEnvelopes {
            // The producer's typed table is an actual geometry projection,
            // not optional decoration. An active ordinary receiver without a
            // matching envelope must decline optimized admission rather than
            // fall back to its storage-cell box.
            guard ordinaryActiveReceiverCells.allSatisfy({ receiver in
                guard let envelope = actualReceiverEnvelopes[receiver.receiverCellID] else { return false }
                return (try? RangeTurfBounds(minimum: envelope.boundsMinimum,
                                             maximum: envelope.boundsMaximum)) != nil
            }) else { return nil }
        } else if descriptor.receiverScopes != nil, !ordinaryActiveReceiverCells.isEmpty {
            // Scoped and ordinary receivers share one optimized descriptor;
            // a missing ordinary table cannot authorize dropping ordinary
            // cast-only coverage. Legacy both-nil descriptors retain their
            // old storage-cell path.
            return nil
        }
        for receiver in ordinaryActiveReceiverCells {
            // The immutable storage index already contains the exact owner
            // membership. Intersect once with the visible set instead of
            // rescanning every visible instance for each receiver row/sample.
            let cellInstances = directReceiverInstances.intersection(
                instanceIDsByStorageCellID[receiver.receiverCellID] ?? [])
            let cellStatic = Set(cellByID[receiver.receiverCellID]?.staticResourceIDs ?? []).intersection(directStatic)
            let hasField = !fieldInstances.isDisjoint(with: cellInstances) ||
                !fieldStatic.isDisjoint(with: cellStatic)
            let hasMixed = !mixedInstances.isDisjoint(with: cellInstances) ||
                !mixedStatic.isDisjoint(with: cellStatic)
            let hasNonField = !cellInstances.subtracting(fieldInstances).subtracting(mixedInstances).isEmpty ||
                !cellStatic.subtracting(fieldStatic).subtracting(mixedStatic).isEmpty
            if hasNonField || hasMixed {
                // A fixed-fan-capable row is still a Source OWNER reference.
                // chooseLOD forces its compatible non-card SourceHero; only a
                // successfully selected card LOD is non-casting at render
                // time. Dropping the owner here loses the required caster.
                sunAInstances.formUnion(receiver.sunA.instanceIDs)
                sunAStatic.formUnion(receiver.sunA.staticResourceIDs)
            }
            if hasField || hasMixed {
                sunBInstances.formUnion(receiver.sunB.instanceIDs.filter {
                    !fieldCoveredSourceCasterInstances.contains($0)
                })
                sunBStatic.formUnion(receiver.sunB.staticResourceIDs)
            }
        }
        // Local receiver footprints are a second, typed projection layered on
        // the existing role rows. A scope is active only when an actual
        // receiver owner is visible in this sample and the published bounds
        // intersect this sample's frustum. The nil sample path intentionally
        // activates no scope because it has no camera proof.
        var activeReceiverScopeIDs = Set<String>()
        var activeReceiverBounds: [RangeTurfBounds] = []
        let qualifiedGroupScopeIDs = Set(qualifiedGroups.flatMap(\.scopeIDs))
        if let receiverScopes = descriptor.receiverScopes, let cameraSample = sample {
            for scope in receiverScopes {
                // A group owns its partition scopes. They must never activate
                // for a different camera sample; legacy Ocean scopes retain
                // their existing behavior.
                if scope.scopeID.hasPrefix("headlands0610-face-partition-") &&
                    !qualifiedGroupScopeIDs.contains(scope.scopeID) { continue }
                guard !directReceiverInstances.isDisjoint(with: Set(scope.receiverInstanceIDs)),
                      let bounds = try? RangeTurfBounds(minimum: scope.boundsMinimum,
                                                        maximum: scope.boundsMaximum),
                      frustumIntersects(bounds, sample: cameraSample) else { continue }
                activeReceiverScopeIDs.insert(scope.scopeID)
                activeReceiverBounds.append(bounds)
                sunAInstances.formUnion(scope.sunA.instanceIDs)
                sunAStatic.formUnion(scope.sunA.staticResourceIDs)
                sunBInstances.formUnion(scope.sunB.instanceIDs.filter {
                    !fieldCoveredSourceCasterInstances.contains($0)
                })
                sunBStatic.formUnion(scope.sunB.staticResourceIDs)
            }
        }
        if let actualReceiverEnvelopes {
            for receiver in ordinaryActiveReceiverCells {
                guard let envelope = actualReceiverEnvelopes[receiver.receiverCellID],
                      let bounds = try? RangeTurfBounds(minimum: envelope.boundsMinimum,
                                                        maximum: envelope.boundsMaximum) else { return nil }
                // Only the actual visible receiver envelopes participate in
                // cast-only broad phase. The cell box remains a lookup/lease
                // container and never substitutes for this geometry proof.
                if let sample, frustumIntersects(bounds, sample: sample) {
                    activeReceiverBounds.append(bounds)
                }
            }
        }
        let selectedInstances = visibleInstances.union(sunAInstances).union(sunBInstances)
        let selectedStatic = directStatic.union(sunAStatic).union(sunBStatic)
        // Both SunA and SunB caster references identify source owners. A
        // matched or unbaked owner with fixedFan must resolve to its
        // profile-compatible non-card hero before admission; no card fallback
        // is permitted when the hero is absent.
        let casterOwners = sunAInstances.union(sunBInstances)
        // Ordinary source casters keep their normal profile-compatible LOD.
        // Only an owner whose prototype can actually select a fixed-fan card
        // needs the explicit non-card SourceHero admission path.
        let sourceHeroCasters = Set(casterOwners.filter { instanceID in
            guard let instance = instanceByID[instanceID] else { return false }
            return prototypeByID[instance.prototypeID]?.fixedFan != nil
        })
        let activeReceiverBoundsCanonical = activeReceiverBounds.map { bounds in
            [bounds.minimum.x, bounds.minimum.y, bounds.minimum.z,
             bounds.maximum.x, bounds.maximum.y, bounds.maximum.z]
                .map { RangeCanonicalWire.lowercaseHex16($0.bitPattern) }
                .joined(separator: ",")
        }.sorted().joined(separator: "|")
        let scopeCanonical = [
            descriptor.policyIdentity,
            forestShadowPolicy?.identity ?? "disabled",
            "visibleI=\(RangeCanonicalWire.utf8Sorted(Array(visibleInstances)).joined(separator: ","))",
            "selectedI=\(RangeCanonicalWire.utf8Sorted(Array(selectedInstances)).joined(separator: ","))",
            "selectedS=\(RangeCanonicalWire.utf8Sorted(Array(selectedStatic)).joined(separator: ","))",
            "sunA=\(RangeCanonicalWire.utf8Sorted(Array(sunAInstances)).joined(separator: ","))|\(RangeCanonicalWire.utf8Sorted(Array(sunAStatic)).joined(separator: ","))",
            "sunB=\(RangeCanonicalWire.utf8Sorted(Array(sunBInstances)).joined(separator: ","))|\(RangeCanonicalWire.utf8Sorted(Array(sunBStatic)).joined(separator: ","))",
            "scopes=\(RangeCanonicalWire.utf8Sorted(Array(activeReceiverScopeIDs)).joined(separator: ","))",
            "groups=\(RangeCanonicalWire.utf8Sorted(qualifiedGroups.map(\.groupID)).joined(separator: ","))",
            "receiverBounds=\(activeReceiverBoundsCanonical)"
        ].joined(separator: "|")
        // Keep the complete selected sets in the typed scope above, but bind
        // batch/cache keys to a compact digest instead of copying every ID
        // into each scene signature.
        let scopeIdentity = SHA256.hash(data: Data(scopeCanonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return RangeRoleScopedRuntimeScope(
            visibleInstanceIDs: visibleInstances,
            selectedInstanceIDs: selectedInstances,
            selectedStaticResourceIDs: selectedStatic,
            sunAInstanceIDs: sunAInstances,
            sunAStaticResourceIDs: sunAStatic,
            sunBInstanceIDs: sunBInstances,
            sunBStaticResourceIDs: sunBStatic,
            sourceHeroCasterInstanceIDs: sourceHeroCasters,
            activeReceiverScopeIDs: activeReceiverScopeIDs,
            activeReceiverBounds: activeReceiverBounds,
            identity: scopeIdentity)
    }

    private func instanceBoundsIntersect(instance: RangeBakedInstance,
                                         prototype: RangeBakedPrototype?,
                                         sample: RangeCameraSample) -> Bool {
        guard let prototype else { return false }
        let corners = transformedBoundsCorners(instance: instance, prototype: prototype)
        guard !corners.isEmpty else { return false }
        let minimum = corners.reduce(Vector3D(.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude)) { partial, point in
            Vector3D(min(partial.x, point.x), min(partial.y, point.y), min(partial.z, point.z))
        }
        let maximum = corners.reduce(Vector3D(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)) { partial, point in
            Vector3D(max(partial.x, point.x), max(partial.y, point.y), max(partial.z, point.z))
        }
        guard let bounds = try? RangeTurfBounds(minimum: minimum, maximum: maximum) else { return false }
        return frustumIntersects(bounds, sample: sample)
    }

    private func ownerCells(for coverageCells: Set<String>) -> Set<String> {
        Set(coverageCells.flatMap { ownerCellIDsByVisibilityCellID[$0] ?? [] })
    }

    private func ownerCells(for instanceIDs: Set<String>,
                            staticResourceIDs: Set<String>) -> Set<String> {
        var result = Set(instanceIDs.compactMap { ownerCellIDByInstanceID[$0] })
        for resourceID in staticResourceIDs {
            result.formUnion(ownerCellIDsByStaticResourceID[resourceID] ?? [])
        }
        return result
    }

    /// Returns only cells whose AABB overlaps the sample's conservative
    /// frustum AABB. The exact sphere/plane test remains the admission gate;
    /// this lookup exists solely to keep a 120-sample horizon from doing a
    /// full 10k-cell scan on every 30 Hz residency update.
    private func spatialCandidates(for sample: RangeCameraSample) -> [RangeBakedCell] {
        guard let frustum = frustumQueryBounds(sample: sample) else {
            return assets.cells.filter { !$0.isGlobal }
        }
        func binCoordinate(_ value: Double) -> Int { Int(floor(value / spatialBinSizeMeters)) }
        func binKey(_ x: Int, _ y: Int, _ z: Int) -> String { "\(x),\(y),\(z)" }
        let minX = binCoordinate(frustum.minimum.x), maxX = binCoordinate(frustum.maximum.x)
        let minY = binCoordinate(frustum.minimum.y), maxY = binCoordinate(frustum.maximum.y)
        let minZ = binCoordinate(frustum.minimum.z), maxZ = binCoordinate(frustum.maximum.z)
        var ids = unindexedSpatialCellIDs
        // Iterate occupied bins only.  A 2 km far plane can span tens of
        // thousands of 64 m bins even when the manifest occupies a sparse
        // handful of them; probing every empty coordinate made the index
        // slower than the old cell scan for wide Overhead views.
        for x in minX...maxX {
            for coordinate in (occupiedSpatialBinsByX[x] ?? [])
                where coordinate.y >= minY && coordinate.y <= maxY && coordinate.z >= minZ && coordinate.z <= maxZ {
                ids.formUnion(cellIDsBySpatialBin[coordinate.key] ?? [])
            }
        }
        return ids.compactMap { cellByID[$0] }
    }

    private func frustumQueryBounds(sample: RangeCameraSample) -> RangeTurfBounds? {
        guard let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized(),
              let up = sample.upRealityKit.normalized(),
              let right = forward.cross(up).normalized(),
              let correctedUp = right.cross(forward).normalized(),
              sample.nearMeters > 0,
              sample.farMeters > sample.nearMeters,
              sample.aspect.isFinite,
              sample.aspect > 0 else { return nil }
        let verticalTan = tan(sample.verticalFOVDegrees * .pi / 360)
        let horizontalTan = verticalTan * sample.aspect
        guard verticalTan.isFinite, horizontalTan.isFinite else { return nil }
        var minimum = Vector3D(.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude)
        var maximum = Vector3D(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
        for depth in [sample.nearMeters, sample.farMeters] {
            let center = sample.positionRealityKit + forward * depth
            let halfVertical = depth * verticalTan
            let halfHorizontal = depth * horizontalTan
            for horizontal in [-halfHorizontal, halfHorizontal] {
                for vertical in [-halfVertical, halfVertical] {
                    let point = center + right * horizontal + correctedUp * vertical
                    minimum = Vector3D(min(minimum.x, point.x), min(minimum.y, point.y), min(minimum.z, point.z))
                    maximum = Vector3D(max(maximum.x, point.x), max(maximum.y, point.y), max(maximum.z, point.z))
                }
            }
        }
        return try? RangeTurfBounds(minimum: minimum, maximum: maximum)
    }

    private func boundedOptionalPrefetchSamples(
        _ candidates: [RangeCameraSample],
        currentTimeSeconds: Double,
        movementWindowSeconds: Double,
        maximumCount: Int
    ) -> [RangeCameraSample] {
        guard maximumCount > 0 else { return [] }
        let optional = candidates
            .filter { $0.timeSeconds > currentTimeSeconds + movementWindowSeconds + 1e-9 }
            .sorted { $0.timeSeconds < $1.timeSeconds }
        guard optional.count > maximumCount else { return optional }
        guard maximumCount > 1 else { return [optional[optional.count - 1]] }
        var indexes = Set<Int>()
        let lastIndex = optional.count - 1
        for step in 0..<maximumCount {
            let fraction = Double(step) / Double(maximumCount - 1)
            indexes.insert(Int((fraction * Double(lastIndex)).rounded()))
        }
        return indexes.sorted().map { optional[$0] }
    }

    private func frustumIntersects(_ cell: RangeBakedCell, sample: RangeCameraSample) -> Bool {
        if cell.isGlobal { return true }
        guard let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized(), let up = sample.upRealityKit.normalized(), let right = forward.cross(up).normalized(), let correctedUp = right.cross(forward).normalized() else { return true }
        let center = (cell.boundsMinimum + cell.boundsMaximum) * 0.5
        let radius = (cell.boundsMaximum - cell.boundsMinimum).magnitude * 0.5
        let offset = center - sample.positionRealityKit
        let depth = offset.dot(forward)
        guard depth + radius >= sample.nearMeters, depth - radius <= sample.farMeters else { return false }
        let verticalTan = tan(sample.verticalFOVDegrees * .pi / 360)
        let horizontalTan = verticalTan * sample.aspect
        let verticalPlaneMargin = radius * sqrt(1 + verticalTan * verticalTan)
        let horizontalPlaneMargin = radius * sqrt(1 + horizontalTan * horizontalTan)
        return abs(offset.dot(correctedUp)) - depth * verticalTan <= verticalPlaneMargin && abs(offset.dot(right)) - depth * horizontalTan <= horizontalPlaneMargin
    }

    /// Child resources are independent model leases. Seed them for an
    /// optimized role projection before the catalog is decoded so the first
    /// verified handoff has the complete closure ready. Child metadata is not
    /// used as admission proof here; that remains the catalog binding gate.
    /// A conservative/disabled projection deliberately renders the original
    /// parent and therefore leaves this set empty.
    private func partitionedChildRoots(
        for prototype: RangeBakedPrototype,
        includeChildren: Bool,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
        profileID: String,
        textureTier: String?
    ) -> Set<String> {
        guard includeChildren else { return [] }
        var roots = Set<String>()
        for child in prototype.partitionedChildren ?? [] {
            roots.insert(child.resourceID)
            let childBindings = child.materialBindingsByImportedKey ??
                child.resolvedMaterialBindings(parentBindings: prototype.materialBindings) ?? [:]
            let materialIDs = Set(childBindings.values)
            for materialID in materialIDs {
                guard let material = materialByID[materialID] else { continue }
                roots.formUnion(consumedResourceIDs(for: material, forestShadowPolicy: forestShadowPolicy))
                if let fieldID = material.grassField?.fieldResourceID { roots.insert(fieldID) }
            }
            let selectedLOD: RangeBakedLODVariant?
            if prototype.fixedFan != nil {
                selectedLOD = rangeProfileCompatibleSourceHero(prototype: prototype,
                                                               profileID: profileID,
                                                               textureTier: textureTier)
            } else {
                selectedLOD = prototype.lods.first
            }
            if let lod = selectedLOD {
                roots.formUnion(fixedFanAliasResourceIDs(
                    prototype: prototype,
                    lod: lod,
                    profileID: profileID,
                    bindings: childBindings))
            }
        }
        return roots
    }

    @inline(never)
    private mutating func addGeometryAndMaterialResources(
        for prototype: RangeBakedPrototype,
        lod: RangeBakedLODVariant,
        useVerifiedChildPartitions: Bool,
        profileID: String,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
        result: inout Set<String>
    ) {
#if DEBUG
        let geometryExpansionStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        if memoWitnessEnabled {
            memoWitnessGeometryExpansionCallCount += 1
        }
        defer {
            if memoWitnessEnabled {
                memoWitnessGeometryExpansionDurationNanoseconds +=
                    DispatchTime.now().uptimeNanoseconds - geometryExpansionStartedAt
            }
        }
#endif
        let children = useVerifiedChildPartitions ? (prototype.partitionedChildren ?? []) : []
        guard !children.isEmpty else {
            result.insert(lod.resourceID)
            let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
            for materialID in bindings.values {
                if let material = materialByID[materialID] {
                    result.formUnion(consumedResourceIDs(for: material, forestShadowPolicy: forestShadowPolicy))
                    if let fieldResourceID = material.grassField?.fieldResourceID { result.insert(fieldResourceID) }
                }
            }
            result.formUnion(fixedFanAliasResourceIDs(prototype: prototype, lod: lod, profileID: profileID))
            return
        }
        for child in children {
            result.insert(child.resourceID)
            let childBindings = child.materialBindingsByImportedKey ??
                child.resolvedMaterialBindings(parentBindings: prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings) ?? [:]
            for materialID in Set(childBindings.values) {
                if let material = materialByID[materialID] {
                    result.formUnion(consumedResourceIDs(for: material, forestShadowPolicy: forestShadowPolicy))
                    if let fieldResourceID = material.grassField?.fieldResourceID { result.insert(fieldResourceID) }
                }
            }
            result.formUnion(fixedFanAliasResourceIDs(prototype: prototype, lod: lod, profileID: profileID, bindings: childBindings))
        }
    }

    @inline(never)
    private mutating func seedResidencyResources(
        for cell: RangeBakedCell,
        profile: RangeBakedQualityProfile,
        profileID: String,
        allowCandidateFixedFan: Bool,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
        roleScope: RangeRoleScopedRuntimeScope?,
        usesVerifiedChildPartitions: Bool,
        cancellationCheck: @escaping @Sendable () throws -> Void
    ) throws -> RangeResidencyResourceSeed {
        let useVerifiedChildPartitions = usesVerifiedChildPartitions && roleScope != nil
        // A mesh-only sparse row is a child range resource, not an eager
        // static dependency. Producer revisions may put both the parent
        // stream and row IDs in a cell, so rows are removed here and re-added
        // only after the bounds/frustum gate in the turf phase.
        var staticResourceIDs = Set(cell.staticResourceIDs)
        // A pending turf stream is optional until the selected route has
        // admitted it. Keep the sealed static/model closure renderable when
        // a stream is not yet a production-admitted resource.
        if !allowCandidateFixedFan {
            staticResourceIDs = staticResourceIDs.filter { resourceID in
                guard let stream = resourceByID[resourceID]?.turfSpatial else { return true }
                return stream.admits(.production)
            }
            // Some sealed cells list a sparse model directly instead of its
            // mesh-only parent stream.  Those rows carry their typed
            // candidate/provenance state on the parent stream descriptor,
            // not on RangeBakedResource, so remove only rows proven to be
            // pending sparse selections here.  Required ordinary models and
            // all recursive dependencies remain in the closure and are
            // rejected later if the diagnostic permit does not contain them.
            staticResourceIDs.subtract(pendingSparseResourceIDs)
        }
        if let roleScope {
            staticResourceIDs.formIntersection(roleScope.selectedStaticResourceIDs)
        } else if !useVerifiedChildPartitions {
            // Conservative/disabled qualification renders the authored parent.
            // Replace a producer child ID with the compatible parent LOD so
            // fallback never depends on a child self-claim.
            for resourceID in cell.staticResourceIDs {
                guard let ownerIndex = firstPartitionedChildOwnerIndexByResourceID[resourceID],
                      let prototype = assets.prototypes[safe: ownerIndex],
                      let parentResourceID = compatibleLODs(for: prototype, profile: profile).first?.resourceID ?? prototype.lods.first?.resourceID else { continue }
                staticResourceIDs.remove(resourceID)
                staticResourceIDs.insert(parentResourceID)
            }
        }
        for streamID in cell.staticResourceIDs {
            guard let stream = resourceByID[streamID]?.turfSpatial,
                  let sparse = stream.sparseLODResources,
                  !sparse.isEmpty else { continue }
            staticResourceIDs.subtract(sparse.map(\.resourceID))
        }
        // A verified role projection may replace the authored parent only
        // after the authenticated child closure has been captured. The first
        // conservative lease otherwise keeps parent geometry in the closure.
        if useVerifiedChildPartitions {
            for prototype in assets.prototypes {
                try cancellationCheck()
                let authenticatedChildren = prototype.partitionedChildren ?? []
                guard !authenticatedChildren.isEmpty else { continue }
                let parentResourceIDs = Set(prototype.lods.map(\.resourceID))
                guard !staticResourceIDs.isDisjoint(with: parentResourceIDs) else { continue }
                staticResourceIDs.subtract(parentResourceIDs)
                staticResourceIDs.formUnion(authenticatedChildren.map(\.resourceID))
            }
        }
        var initialResourceIDs = staticResourceIDs.union(cell.lightingDependencies).union(cell.fallbackResourceIDs)
        if roleScope != nil {
            for prototype in assets.prototypes where staticResourceIDs.contains(where: { resourceID in
                prototype.lods.contains(where: { $0.resourceID == resourceID }) ||
                (prototype.partitionedChildren ?? []).contains(where: { $0.resourceID == resourceID })
            }) {
                try cancellationCheck()
                initialResourceIDs.formUnion(partitionedChildRoots(
                    for: prototype,
                    includeChildren: true,
                    forestShadowPolicy: forestShadowPolicy,
                    profileID: profileID,
                    textureTier: profile.textureTier))
            }
        }
        return RangeResidencyResourceSeed(initialResourceIDs: initialResourceIDs)
    }

    @inline(never)
    private mutating func resources(
        for cell: RangeBakedCell,
        sample: RangeCameraSample?,
        profile: RangeBakedQualityProfile,
        profileID: String,
        selectedByInstance: inout [String: String],
        selectedByPrototype: inout [String: String],
        allowCandidateFixedFan: Bool,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
        roleScope: RangeRoleScopedRuntimeScope? = nil,
        usesVerifiedChildPartitions: Bool = false,
        sourceHeroCasterInstanceIDs: Set<String> = [],
        allowedInstanceIDs: Set<String>? = nil,
        conservativeCasterCellIDs: Set<String> = [],
        conservativeCasterBounds: [RangeTurfBounds] = [],
        cancellationCheck: @escaping @Sendable () throws -> Void = {}
    ) throws -> Set<String> {
#if DEBUG
        let resourceSelectionStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        if memoWitnessEnabled {
            memoWitnessResourceSelectionCallCount += 1
        }
        defer {
            if memoWitnessEnabled {
                memoWitnessResourceSelectionDurationNanoseconds +=
                    DispatchTime.now().uptimeNanoseconds - resourceSelectionStartedAt
            }
        }
#endif
        try cancellationCheck()
#if DEBUG
        let resourceSeedStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
#endif
        let seed = try seedResidencyResources(
            for: cell,
            profile: profile,
            profileID: profileID,
            allowCandidateFixedFan: allowCandidateFixedFan,
            forestShadowPolicy: forestShadowPolicy,
            roleScope: roleScope,
            usesVerifiedChildPartitions: usesVerifiedChildPartitions,
            cancellationCheck: cancellationCheck)
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessResourceSeedDurationNanoseconds +=
                DispatchTime.now().uptimeNanoseconds - resourceSeedStartedAt
        }
#endif
        var result = seed.initialResourceIDs
        var provenShadowOnlyTextureIDs = Set<String>()
        var selectedVisibleTextureIDs = Set<String>()
        let useVerifiedChildPartitions = usesVerifiedChildPartitions && roleScope != nil

#if DEBUG
        let resourceTurfStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
#endif
        try addTurfResidencyResources(
            for: cell,
            sample: sample,
            profile: profile,
            profileID: profileID,
            allowCandidateFixedFan: allowCandidateFixedFan,
            forestShadowPolicy: forestShadowPolicy,
            roleScope: roleScope,
            useVerifiedChildPartitions: useVerifiedChildPartitions,
            conservativeCasterCellIDs: conservativeCasterCellIDs,
            conservativeCasterBounds: conservativeCasterBounds,
            result: &result,
            cancellationCheck: cancellationCheck)
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessResourceTurfDurationNanoseconds +=
                DispatchTime.now().uptimeNanoseconds - resourceTurfStartedAt
        }
#endif
#if DEBUG
        let resourceInstanceStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
#endif
        try addInstanceResidencyResources(
            for: cell,
            sample: sample,
            profile: profile,
            profileID: profileID,
            allowCandidateFixedFan: allowCandidateFixedFan,
            forestShadowPolicy: forestShadowPolicy,
            roleScope: roleScope,
            useVerifiedChildPartitions: useVerifiedChildPartitions,
            sourceHeroCasterInstanceIDs: sourceHeroCasterInstanceIDs,
            allowedInstanceIDs: allowedInstanceIDs,
            result: &result,
            selectedByInstance: &selectedByInstance,
            selectedByPrototype: &selectedByPrototype,
            provenShadowOnlyTextureIDs: &provenShadowOnlyTextureIDs,
            selectedVisibleTextureIDs: &selectedVisibleTextureIDs,
            cancellationCheck: cancellationCheck)
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessResourceInstanceDurationNanoseconds +=
                DispatchTime.now().uptimeNanoseconds - resourceInstanceStartedAt
        }
#endif

        let closed = try resourceClosure(result, forestShadowPolicy: forestShadowPolicy, fixedFanProfileID: profileID)
        // A proved shadow-only caster may omit only the exact authored maps
        // covered by its Source graph proof. Keep any map also needed by a
        // visible owner in this same transaction.
        let effective = closed.subtracting(provenShadowOnlyTextureIDs.subtracting(selectedVisibleTextureIDs))
        try requirePermittedResources(effective)
        return effective
    }

    /// The candidate index is deliberately narrower than generic turf
    /// admission. It is safe only for a regular, source-qualified compact
    /// point stream whose raw prototype/LOD expansion is independent of a
    /// camera, role, sparse row, or operation sidecar. Every other stream
    /// remains on the original path below.
    private func regularCompactTurfCandidateStream(
        _ stream: RangeBakedTurfSpatialStreamDescriptor
    ) -> Bool {
        guard stream.meshOnlySparse != true,
              (stream.sparseLODResources ?? []).isEmpty,
              !stream.variantPrototypeIDs.isEmpty,
              stream.admits(.production),
              let operation = stream.operation,
              operation.admitted,
              operation.stage == "final-instance-stream-v1",
              operation.status == "source-final-instance-stream-qualified",
              operation.representation == "final-instance-stream-v1",
              operation.operationVersion == "pass29.turf-final-instance-stream.v1",
              operation.operationResourceID == nil else {
            return false
        }
        return true
    }

    /// Returns the exact original-order compatible LOD list used by all
    /// chooser/resource callers. The cache stores only this pure predicate's
    /// result; selection, authority, cancellation, and error checks remain
    /// live at every call site.
    private mutating func compatibleLODs(
        for prototype: RangeBakedPrototype,
        profile: RangeBakedQualityProfile
    ) -> [RangeBakedLODVariant] {
        let key = RangeCompatibleLODCacheKey(
            canonicalPrototypeID: prototype.id,
            profile: RangeCompactTurfProfileIdentity(profile))
#if DEBUG
        guard compatibleLODCacheEnabledForTesting else {
            return prototype.lods.filter { lodIsCompatible($0, profile: profile) }
        }
#endif
        if let cached = compatibleLODCache[key] {
#if DEBUG
            compatibleLODCacheHits += 1
#endif
            return cached.originalOrder
        }
#if DEBUG
        compatibleLODCacheMisses += 1
#endif
        let compatible = prototype.lods.filter { lod in
#if DEBUG
            compatibleLODCacheFilterEvaluations += 1
#endif
            return lodIsCompatible(lod, profile: profile)
        }
        _ = storeCompatibleLODCacheEntry(
            RangeCompatibleLODCacheEntry(
                originalOrder: compatible,
                sortedByMinimumProjectedPixels: nil),
            for: key)
        return compatible
    }

    /// Lazily materializes the same threshold ordering used by chooseLOD.
    /// When the second array would exceed the aggregate bound, the sorted
    /// result remains call-local and no partial entry is published.
    private mutating func sortedCompatibleLODs(
        for prototype: RangeBakedPrototype,
        profile: RangeBakedQualityProfile,
        compatible: [RangeBakedLODVariant]
    ) -> [RangeBakedLODVariant] {
#if DEBUG
        guard compatibleLODCacheEnabledForTesting else {
            return compatible.sorted { $0.minProjectedPixels > $1.minProjectedPixels }
        }
#endif
        let key = RangeCompatibleLODCacheKey(
            canonicalPrototypeID: prototype.id,
            profile: RangeCompactTurfProfileIdentity(profile))
        if var cached = compatibleLODCache[key] {
            if let sorted = cached.sortedByMinimumProjectedPixels {
#if DEBUG
                compatibleLODCacheSortedHits += 1
#endif
                return sorted
            }
            let sorted = compatible.sorted { $0.minProjectedPixels > $1.minProjectedPixels }
#if DEBUG
            compatibleLODCacheSortEvaluations += 1
#endif
            guard cached.retainedReferenceCount + sorted.count <= Self.compatibleLODCachePerEntryReferenceLimit,
                  compatibleLODCacheAggregateReferences + sorted.count <= Self.compatibleLODCacheAggregateReferenceLimit else {
#if DEBUG
                compatibleLODCacheFallbacks += 1
#endif
                return sorted
            }
            cached.sortedByMinimumProjectedPixels = sorted
            compatibleLODCache[key] = cached
            compatibleLODCacheAggregateReferences += sorted.count
            return sorted
        }
        let sorted = compatible.sorted { $0.minProjectedPixels > $1.minProjectedPixels }
#if DEBUG
        compatibleLODCacheSortEvaluations += 1
        compatibleLODCacheFallbacks += 1
#endif
        return sorted
    }

    private mutating func storeCompatibleLODCacheEntry(
        _ entry: RangeCompatibleLODCacheEntry,
        for key: RangeCompatibleLODCacheKey
    ) -> Bool {
        let references = entry.retainedReferenceCount
        guard references <= Self.compatibleLODCachePerEntryReferenceLimit,
              compatibleLODCache[key] == nil,
              compatibleLODCache.count < Self.compatibleLODCacheEntryLimit,
              compatibleLODCacheAggregateReferences + references <= Self.compatibleLODCacheAggregateReferenceLimit else {
#if DEBUG
            compatibleLODCacheFallbacks += 1
#endif
            return false
        }
        compatibleLODCache[key] = entry
        compatibleLODCacheAggregateReferences += references
        return true
    }

    private func compactTurfCandidateCacheKey(
        streamID: String,
        profile: RangeBakedQualityProfile,
        allowCandidateFixedFan: Bool,
        useVerifiedChildPartitions: Bool,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?
    ) -> RangeCompactTurfCandidateCacheKey {
        RangeCompactTurfCandidateCacheKey(
            canonicalStreamID: streamID,
            profile: RangeCompactTurfProfileIdentity(profile),
            allowCandidateFixedFan: allowCandidateFixedFan,
            effectiveVerifiedChildMode: useVerifiedChildPartitions,
            forestShadowPolicy: forestShadowPolicy)
    }

    private func compactTurfCandidateSetKey(
        prototype: RangeBakedPrototype,
        lod: RangeBakedLODVariant
    ) -> RangeCompactTurfCandidateSetKey {
        RangeCompactTurfCandidateSetKey(prototypeID: prototype.id, lodID: lod.id)
    }

    /// Store only a complete stream entry. There is intentionally no
    /// eviction/truncation path: if the bounded value cannot fit, the caller
    /// keeps the exact uncached result for this use.
    private mutating func storeCompactTurfCandidateCacheEntry(
        _ entry: RangeCompactTurfCandidateCacheEntry,
        for key: RangeCompactTurfCandidateCacheKey
    ) -> Bool {
        let aggregate = entry.aggregateIDCount
        guard aggregate <= Self.compactTurfCandidateMemoPerEntryIDLimit,
              compactTurfCandidateCache[key] == nil,
              compactTurfCandidateCache.count < Self.compactTurfCandidateMemoEntryLimit,
              compactTurfCandidateCacheAggregateIDs + aggregate <= Self.compactTurfCandidateMemoAggregateIDLimit else {
            return false
        }
        compactTurfCandidateCache[key] = entry
        compactTurfCandidateCacheAggregateIDs += aggregate
        return true
    }

    @inline(never)
    private mutating func addTurfResidencyResources(
        for cell: RangeBakedCell,
        sample: RangeCameraSample?,
        profile: RangeBakedQualityProfile,
        profileID: String,
        allowCandidateFixedFan: Bool,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
        roleScope: RangeRoleScopedRuntimeScope?,
        useVerifiedChildPartitions: Bool,
        conservativeCasterCellIDs: Set<String>,
        conservativeCasterBounds: [RangeTurfBounds],
        result: inout Set<String>,
        cancellationCheck: @escaping @Sendable () throws -> Void
    ) throws {
        // Compact turf streams carry no manifest RangeBakedInstance rows.
        // Select their profile-compatible LOD/material closure from mapped
        // prototypes while the renderer performs exact per-record selection.
        for streamID in cell.staticResourceIDs {
            if let roleScope, !roleScope.selectedStaticResourceIDs.contains(streamID) { continue }
            guard let stream = resourceByID[streamID]?.turfSpatial else { continue }
            let inheritedCaster = roleScope != nil &&
                ((roleScope?.sunAStaticResourceIDs.contains(streamID) ?? false) ||
                 (roleScope?.sunBStaticResourceIDs.contains(streamID) ?? false))
            if inheritedCaster {
                // A parent stream role is trusted only after every typed
                // variant/sparse mapping is present; a child cannot inherit
                // SunA/B without a verified source-to-geometry link.
                guard verifiedTurfStream(streamID) != nil else {
                    throw RangeResidencyPlannerError.noCompatibleSourceHero("unverified-turf-stream:\(streamID)")
                }
            }
            if let sparse = stream.sparseLODResources, !sparse.isEmpty {
                let preferredTier = profile.id.lowercased() == "quality" ? "quality" : "performance"
                let preferred = sparse.filter { $0.tier == preferredTier }
                let selectedSparse = preferred.isEmpty ? sparse : preferred
                for row in selectedSparse {
                    try cancellationCheck()
                    // Sparse exception rows are candidate-only geometry. They
                    // are retained in the sealed manifest for provenance but
                    // are not part of the diagnostic permit/runtime closure.
                    // They may enter only through the explicit candidate QA
                    // switch; never drop them after dependency closure.
                    guard allowCandidateFixedFan || row.candidateOnly != true else { continue }
                    guard row.boundsRK.count == 6,
                          let rowBounds = try? RangeTurfBounds(
                              minimum: Vector3D(row.boundsRK[0], row.boundsRK[1], row.boundsRK[2]),
                              maximum: Vector3D(row.boundsRK[3], row.boundsRK[4], row.boundsRK[5])) else { continue }
                    let cameraVisible = sample.map { frustumIntersects(rowBounds, sample: $0) } ?? true
                    let castOnlyEligible = canAffectActiveReceiver(rowBounds,
                                                                    streamID: streamID,
                                                                    roleScope: roleScope)
                    let fallbackCasterEligible = conservativeCasterCellIDs.contains(cell.id) &&
                        conservativeCasterBounds.contains { $0.intersects(rowBounds) }
                    if !cell.isGlobal,
                       let cellBounds = try? RangeTurfBounds(minimum: cell.boundsMinimum, maximum: cell.boundsMaximum),
                       !rowBounds.intersects(cellBounds),
                       !castOnlyEligible,
                       !fallbackCasterEligible { continue }
                    guard cameraVisible || castOnlyEligible || fallbackCasterEligible else { continue }
                    result.insert(row.resourceID)
                    guard let prototype = prototypeByID[row.prototypeID] else { continue }
#if DEBUG
                    if memoWitnessEnabled {
                        memoWitnessTurfPrototypeIterations += 1
                    }
#endif
                    let selectedLOD: RangeBakedLODVariant?
                    if prototype.fixedFan != nil {
                        selectedLOD = rangeProfileCompatibleSourceHero(prototype: prototype,
                                                                       profileID: profile.id,
                                                                       textureTier: profile.textureTier)
                    } else {
                        selectedLOD = compatibleLODs(for: prototype, profile: profile).first ?? prototype.lods.first
                    }
                    if let lod = selectedLOD {
#if DEBUG
                        if memoWitnessEnabled {
                            memoWitnessTurfLODIterations += 1
                        }
#endif
                        addGeometryAndMaterialResources(
                            for: prototype,
                            lod: lod,
                            useVerifiedChildPartitions: useVerifiedChildPartitions,
                            profileID: profileID,
                            forestShadowPolicy: forestShadowPolicy,
                            result: &result)
                    }
                }
                if stream.meshOnlySparse == true { continue }
            }
            if stream.operation?.isSourceOperationStage == true,
               let operationID = stream.operation?.operationResourceID {
                result.insert(operationID)
            }
            // Keep every profile-compatible variant for global or compact
            // stream coverage. A compact cell may straddle projected-size
            // thresholds, so exact per-record selection must not substitute
            // a lower tier after this lease is formed.
            let useCandidateIndex = roleScope == nil &&
                resourceByID[streamID]?.kind == .turfSpatialStream &&
                regularCompactTurfCandidateStream(stream) &&
                useVerifiedChildPartitions == false
            let candidateKey = useCandidateIndex
                ? compactTurfCandidateCacheKey(
                    streamID: streamID,
                    profile: profile,
                    allowCandidateFixedFan: allowCandidateFixedFan,
                    useVerifiedChildPartitions: useVerifiedChildPartitions,
                    forestShadowPolicy: forestShadowPolicy)
                : nil
#if DEBUG
            let candidateMemoEnabled = compactTurfCandidateMemoEnabledForTesting
#else
            let candidateMemoEnabled = true
#endif
            var cachedCandidateEntry: RangeCompactTurfCandidateCacheEntry?
            var candidateCacheLookupPerformed = false
            var stagedCandidateSets: [RangeCompactTurfCandidateSetKey: Set<String>] = [:]
            for prototypeID in Set(stream.variantPrototypeIDs.values) {
                try cancellationCheck()
                if !candidateCacheLookupPerformed,
                   useCandidateIndex,
                   candidateMemoEnabled,
                   let candidateKey {
                    candidateCacheLookupPerformed = true
                    if let cached = compactTurfCandidateCache[candidateKey] {
#if DEBUG
                        compactTurfCandidateMemoHits += 1
#endif
                        cachedCandidateEntry = cached
                    } else {
#if DEBUG
                        compactTurfCandidateMemoMisses += 1
#endif
                    }
                }
                guard let prototype = prototypeByID[prototypeID], !prototype.lods.isEmpty else { continue }
#if DEBUG
                if memoWitnessEnabled {
                    memoWitnessTurfPrototypeIterations += 1
                }
#endif
                // A compact turf stream has no per-instance camera chooser.
                // Candidate fixed-fan prototypes therefore contribute only
                // their authenticated profile SourceHero unless an explicit
                // candidate QA request is active.  Iterating every compatible
                // LOD here would seed pending card models that are not in the
                // diagnostic permit and would bypass fixed-fan admission.
                let compatible: [RangeBakedLODVariant]
                if let fixedFan = prototype.fixedFan,
                   !rangeFixedFanIsAdmitted(status: fixedFan.status,
                                            allowCandidateFixedFan: allowCandidateFixedFan) {
                    guard let sourceHero = rangeProfileCompatibleSourceHero(
                        prototype: prototype,
                        profileID: profile.id,
                        textureTier: profile.textureTier) else {
                        throw RangeResidencyPlannerError.noCompatibleSourceHero(prototype.id)
                    }
                    compatible = [sourceHero]
                } else {
                    compatible = compatibleLODs(for: prototype, profile: profile)
                }
                for lod in compatible {
                    try cancellationCheck()
#if DEBUG
                    if memoWitnessEnabled {
                        memoWitnessTurfLODIterations += 1
                    }
#endif
                    let setKey = compactTurfCandidateSetKey(prototype: prototype, lod: lod)
                    if let cachedCandidateEntry,
                       let rawResourceSet = cachedCandidateEntry.rawResourceSets[setKey] {
#if DEBUG
                        compactTurfCandidateMemoGeometryExpansionsAvoided += 1
#endif
                        result.formUnion(rawResourceSet)
                    } else {
#if DEBUG
                        if cachedCandidateEntry != nil {
                            compactTurfCandidateMemoFallbacks += 1
                        }
#endif
                        var rawResourceSet = Set<String>()
                        addGeometryAndMaterialResources(
                            for: prototype,
                            lod: lod,
                            useVerifiedChildPartitions: useVerifiedChildPartitions,
                            profileID: profileID,
                            forestShadowPolicy: forestShadowPolicy,
                            result: &rawResourceSet)
                        result.formUnion(rawResourceSet)
                        if useCandidateIndex && candidateMemoEnabled {
                            stagedCandidateSets[setKey] = rawResourceSet
                        }
                    }
                }
            }
            if useCandidateIndex && candidateMemoEnabled,
               cachedCandidateEntry == nil,
               let candidateKey {
                let entry = RangeCompactTurfCandidateCacheEntry(rawResourceSets: stagedCandidateSets)
                if !storeCompactTurfCandidateCacheEntry(entry, for: candidateKey) {
#if DEBUG
                    compactTurfCandidateMemoFallbacks += 1
#endif
                }
            }
        }
    }

    @inline(never)
    private mutating func addInstanceResidencyResources(
        for cell: RangeBakedCell,
        sample: RangeCameraSample?,
        profile: RangeBakedQualityProfile,
        profileID: String,
        allowCandidateFixedFan: Bool,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
        roleScope: RangeRoleScopedRuntimeScope?,
        useVerifiedChildPartitions: Bool,
        sourceHeroCasterInstanceIDs: Set<String>,
        allowedInstanceIDs: Set<String>?,
        result: inout Set<String>,
        selectedByInstance: inout [String: String],
        selectedByPrototype: inout [String: String],
        provenShadowOnlyTextureIDs: inout Set<String>,
        selectedVisibleTextureIDs: inout Set<String>,
        cancellationCheck: @escaping @Sendable () throws -> Void
    ) throws {
        for instance in cell.instances {
            try cancellationCheck()
            if let roleScope, !roleScope.selectedInstanceIDs.contains(instance.id) { continue }
            if roleScope == nil, let allowedInstanceIDs, !allowedInstanceIDs.contains(instance.id) { continue }
            guard let prototype = prototypeByID[instance.prototypeID] else { continue }
            let lod = try chooseLOD(
                instance: instance,
                prototype: prototype,
                sample: sample,
                profile: profile,
                allowCandidateFixedFan: allowCandidateFixedFan,
                forceSourceHero: roleScope?.sourceHeroCasterInstanceIDs.contains(instance.id) == true || sourceHeroCasterInstanceIDs.contains(instance.id))
            retainBestLOD(lod, forInstance: instance.id, prototype: prototype, selectedByInstance: &selectedByInstance)
            retainBestLOD(lod, forInstance: prototype.id, prototype: prototype, selectedByInstance: &selectedByPrototype)
            addGeometryAndMaterialResources(
                for: prototype,
                lod: lod,
                useVerifiedChildPartitions: useVerifiedChildPartitions,
                profileID: profileID,
                forestShadowPolicy: forestShadowPolicy,
                result: &result)
            let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
            let roleIsVisible = roleScope?.visibleInstanceIDs.contains(instance.id) ?? true
            let roleIsShadowOnly = roleScope != nil && !roleIsVisible &&
                (roleScope?.sunAInstanceIDs.contains(instance.id) == true ||
                 roleScope?.sunBInstanceIDs.contains(instance.id) == true)
            for materialID in Set(bindings.values) {
                try cancellationCheck()
                guard let material = materialByID[materialID] else { continue }
                if roleIsVisible {
                    selectedVisibleTextureIDs.formUnion(material.mapResourceIDs.values)
                } else if roleIsShadowOnly, let roleScope {
                    provenShadowOnlyTextureIDs.formUnion(
                        provenFountainShadowTextureIDs(
                            ownerID: instance.id,
                            prototype: prototype,
                            material: material,
                            roleScope: roleScope))
                }
            }
            if roleScope != nil, !useVerifiedChildPartitions {
                // The first role-scoped request remains conservative: retain
                // the compatible parent and every typed child/material/fan
                // prerequisite until catalog-authorized child-only assembly.
                result.formUnion(partitionedChildRoots(
                    for: prototype,
                    includeChildren: true,
                    forestShadowPolicy: forestShadowPolicy,
                    profileID: profileID,
                    textureTier: profile.textureTier))
            }
        }
    }

    /// Returns only the external texture maps that are safe to omit while
    /// this exact Fountain owner is a Source-proved opaque shadow caster.
    /// The USDZ geometry lease remains required; visible promotion must
    /// re-enter the full material closure before the replay clock advances.
    private func provenFountainShadowTextureIDs(ownerID: String,
                                                prototype: RangeBakedPrototype,
                                                material: RangeBakedMaterial,
                                                roleScope: RangeRoleScopedRuntimeScope) -> Set<String> {
        let sourceHash = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
        let prototypeID = "prototype-6adf78ddf09020bd"
        let materialID = "mat-material-0-0049"
        let graphFingerprint = "2d6b06c8e1728ec23874b77d228e97d4c9084de3ca462faf294eb4392a30894a"
        guard ownerID == "obj-zsolnayfountain-mesh-0-4922",
              prototype.id == prototypeID,
              roleScope.selectedInstanceIDs.contains(ownerID),
              !roleScope.visibleInstanceIDs.contains(ownerID),
              roleScope.sunAInstanceIDs.contains(ownerID) || roleScope.sunBInstanceIDs.contains(ownerID),
              assets.source.blendSHA256.caseInsensitiveCompare(sourceHash) == .orderedSame,
              material.id == materialID,
              material.mode == .pbr,
              material.opacityMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "opaque",
              Set(material.mapResourceIDs.keys) == Set(["baseColorResourceID"]),
              material.scalarParameters["Alpha"].map({ $0.isFinite && abs($0 - 1) <= 1.0e-9 }) == true,
              material.scalarParameters["Base Color.a"].map({ $0.isFinite && abs($0 - 1) <= 1.0e-9 }) == true,
              material.shaderProvenance == "Native29:Material_0;sourceSocketCatalog;source-image-copied" else {
            return []
        }
        let proof = RangeTextureOpaqueSourceProof(
            sourceHash: sourceHash,
            ownerID: ownerID,
            prototypeID: prototypeID,
            materialID: materialID,
            graphFingerprint: graphFingerprint,
            alphaInputLinked: false,
            alphaDefault: 1,
            transmissionInputLinked: false,
            transmissionDefault: 0,
            displacementInputLinked: false,
            otherOpacityRoute: false,
            recognizedSurfaceGraph: true,
            materialOpacityMode: material.opacityMode ?? "")
        guard RangeTextureRoleLeaseDecision.admit(
            proof: proof,
            role: .shadowOnly,
            expectedSourceHash: sourceHash,
            expectedOwnerID: ownerID,
            expectedPrototypeID: prototypeID,
            expectedMaterialID: materialID,
            expectedGraphFingerprint: graphFingerprint,
            fullClosure: Set(material.mapResourceIDs.values)) == .minimalOpaqueCasterClosure,
              let baseColorID = material.mapResourceIDs["baseColorResourceID"],
              resourceByID[baseColorID]?.kind == .texture else {
            return []
        }
        // This exact authored base map is not allowed to be omitted when any
        // unrelated material consumes it. A changed/current manifest then
        // falls back conservatively instead of inferring ownership by name.
        let users = materialByID.values.filter { $0.mapResourceIDs.values.contains(baseColorID) }
        guard users.count == 1, users.first?.id == materialID else { return [] }
        return [baseColorID]
    }

    private func frustumIntersects(_ bounds: RangeTurfBounds, sample: RangeCameraSample) -> Bool {
        let center = (bounds.minimum + bounds.maximum) * 0.5
        let radius = (bounds.maximum - bounds.minimum).magnitude * 0.5
        guard let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized(),
              let up = sample.upRealityKit.normalized(),
              let right = forward.cross(up).normalized(),
              let correctedUp = right.cross(forward).normalized() else { return true }
        let offset = center - sample.positionRealityKit
        let depth = offset.dot(forward)
        guard depth + radius >= sample.nearMeters, depth - radius <= sample.farMeters else { return false }
        let verticalTan = tan(sample.verticalFOVDegrees * .pi / 360)
        let horizontalTan = verticalTan * sample.aspect
        let verticalPlaneMargin = radius * sqrt(1 + verticalTan * verticalTan)
        let horizontalPlaneMargin = radius * sqrt(1 + horizontalTan * horizontalTan)
        return abs(offset.dot(correctedUp)) - depth * verticalTan <= verticalPlaneMargin &&
            abs(offset.dot(right)) - depth * horizontalTan <= horizontalPlaneMargin
    }

    /// The portable floor consumer uses one folded macro atlas and live tiled
    /// micro maps. The source WorldPalette/MowingTone resources remain in the
    /// manifest for provenance and the optional mutable comparison path, but
    /// are not residency dependencies for the selected runtime consumer.
    private func consumedResourceIDs(for material: RangeBakedMaterial,
                                     forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?) -> Set<String> {
        rangeConsumedResourceIDs(for: material, forestShadowPolicy: forestShadowPolicy)
    }

    /// Endpoint aliases are logical profile/bucket materials. Their texture
    /// maps must be leased with the exact profile selected by the decision so
    /// a P transaction never depends on an inactive Q alias bank. The scene
    /// admission layer independently checks that the selected alias maps
    /// exactly match the active base material closure.
    private func fixedFanAliasResourceIDs(prototype: RangeBakedPrototype,
                                          lod: RangeBakedLODVariant,
                                          profileID: String,
                                          bindings overrideBindings: [String: String]? = nil) -> Set<String> {
        let bindings = overrideBindings ?? prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
        guard bindings.values.contains(where: { materialID in
            guard let material = materialByID[materialID] else { return false }
            return material.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
                material.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1
        }),
              let coverage = prototype.fixedFan?.sourceRandomCoverage,
              coverage.mode == "endpoint-radiance-affine-v1",
              let aliasIDs = coverage.variantMaterialIDs(forProfileID: profileID) else {
            return []
        }
        var resources = Set<String>()
        for aliasID in aliasIDs {
            guard let material = materialByID[aliasID] else { continue }
            // Reuse the shared material-closure authority so a validated
            // physical endpoint shelf replaces the legacy two-shelf atlas in
            // residency, while metadata and all non-atlas maps remain leased.
            resources.formUnion(consumedResourceIDs(for: material, forestShadowPolicy: nil))
        }
        return resources
    }

#if DEBUG
    /// Replay only the current request's actual instance-owner selection. It
    /// reuses the production role/culling projection and chooser, but records
    /// each owner error instead of assembling or admitting a transaction.
    mutating func diagnosticReplayCurrentOwners(
        samples: [RangeCameraSample], currentTimeSeconds: Double, profileID: String,
        allowCandidateFixedFan: Bool = false,
        forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil,
        roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil,
        cancellationCheck: @escaping @Sendable () throws -> Void = {}
    ) throws -> RangeLODDiagnosticReplay {
        try cancellationCheck()
        guard currentTimeSeconds.isFinite else { throw RangeResidencyPlannerError.invalidTime }
        guard let profile = assets.profiles.first(where: { $0.id == profileID }) else {
            throw RangeResidencyPlannerError.unknownProfile(profileID)
        }
        let binding = cachedRoleBinding(descriptor: roleScopedShadowSelection,
                                        policy: forestShadowPolicy, profileID: profileID)
        let sample = samples.min { abs($0.timeSeconds - currentTimeSeconds) < abs($1.timeSeconds - currentTimeSeconds) }
        let projection = try sample.map {
            try sampleProjection(for: $0, descriptor: roleScopedShadowSelection,
                                 policy: forestShadowPolicy, binding: binding.valid,
                                 validatedGroupIDs: binding.validatedGroupIDs)
        }
        let cells = Set(assets.globalCellIDs).union(projection?.coverage.resourceCellIDs ?? [])
        let role = projection?.roleScope
        var rows: [RangeLODDiagnosticOwner] = []
        var visited = 0, filtered = 0, missing = 0, errors = 0
        for cellID in cells.sorted() {
            try cancellationCheck()
            guard let cell = cellByID[cellID] else { continue }
            for instance in cell.instances.sorted(by: { $0.id < $1.id }) {
                try cancellationCheck()
                // These are the exact instance predicates used by resources(for:).
                let excludedByRole = role.map { !$0.selectedInstanceIDs.contains(instance.id) } ?? false
                let excludedByAssembly = role == nil && (projection?.assemblyInstanceIDs.map { !$0.contains(instance.id) } ?? false)
                let forceSourceHero = role?.sourceHeroCasterInstanceIDs.contains(instance.id) == true ||
                    projection?.sourceHeroCasterInstanceIDs.contains(instance.id) == true
                let status = excludedByRole ? "filteredByRoleScope" :
                    (excludedByAssembly ? "filteredByAssemblyScope" :
                        (prototypeByID[instance.prototypeID] == nil ? "missingPrototype" : "visitedChooser"))
                var row = RangeLODDiagnosticOwner(cellID: cellID, instanceID: instance.id,
                    prototypeID: instance.prototypeID, selectionStatus: status,
                    roleScopeIdentity: role?.identity,
                    visibleInRoleScope: role.map { $0.visibleInstanceIDs.contains(instance.id) },
                    sunAInRoleScope: role.map { $0.sunAInstanceIDs.contains(instance.id) },
                    sunBInRoleScope: role.map { $0.sunBInstanceIDs.contains(instance.id) },
                    forceSourceHero: forceSourceHero)
                if excludedByRole || excludedByAssembly { filtered += 1 }
                else if let prototype = prototypeByID[instance.prototypeID] {
                    visited += 1
                    do {
                        row.selectedLODID = try chooseLOD(instance: instance, prototype: prototype,
                            sample: sample, profile: profile, allowCandidateFixedFan: allowCandidateFixedFan,
                            forceSourceHero: forceSourceHero).id
                    } catch is CancellationError { throw CancellationError() }
                    catch { errors += 1; row.error = String(describing: error) }
                } else { missing += 1 }
                rows.append(row)
            }
        }
        return RangeLODDiagnosticReplay(requestID: lodDiagnosticRequestID, profileID: profileID,
            sampleTimeSeconds: sample?.timeSeconds, resourceCellIDs: cells.sorted(),
            manifestOwnerCount: assets.cells.reduce(0) { $0 + $1.instances.count },
            expectedOwnerCount: rows.count, visitedOwnerCount: visited,
            cullFilteredOwnerCount: filtered, missingPrototypeCount: missing,
            errorCount: errors, owners: rows)
    }
#endif

    @inline(never)
    private func validateSpecialLODAdmissions(
        instance: RangeBakedInstance,
        prototype: RangeBakedPrototype,
        sample: RangeCameraSample?,
        forceSourceHero: Bool,
        compatible: [RangeBakedLODVariant]
    ) throws -> RangeSpecialLODAdmissions {
        let rampLODs = compatible.filter { lod in
            (prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings).values.contains { id in
                materialByID[id]?.sourceRampWeight != nil || materialByID[id]?.shaderRecipeID == RangeSourceRampWeightMaterialContract.recipeID
            }
        }
        if !rampLODs.isEmpty {
            guard rampLODs.count == 1, let cohort = sourceRampWeightCohort,
                  sample != nil, instance.transformColumnMajor.count == 16, !forceSourceHero else {
                throw RangeSourceRampWeightError.invalid("ramp-unqualified-camera-or-role")
            }
            try cohort.requireBindings(prototype.lodMaterialBindings[rampLODs[0].id] ?? prototype.materialBindings,
                                       modelResourceID: rampLODs[0].resourceID)
        }
        let floorLODs = compatible.filter { $0.id == RangeSourceFloorMaterialContract.lodID }
        if !floorLODs.isEmpty {
            guard floorLODs.count == 1, let family = sourceFloorFamily else { throw RangeSourceFloorDiagnosticError.missingAuthority }
            try family.requireSelection(instance: instance, prototype: prototype, lod: floorLODs[0], sample: sample, forceSourceHero: forceSourceHero)
        }
        let porchLODs = compatible.filter { RangePorchDiagnosticContract.isSelectedLOD($0.id) }
        if !porchLODs.isEmpty {
            guard porchLODs.count == 1, let cohort = porchCohort else { throw RangePorchDiagnosticError.missingAuthority }
            try cohort.requireSelection(instance: instance, prototype: prototype, lod: porchLODs[0], sample: sample, forceSourceHero: forceSourceHero)
        }
        return RangeSpecialLODAdmissions(
            ramp: rampLODs.first,
            floor: floorLODs.first,
            porch: porchLODs.first)
    }

    private mutating func chooseLOD(instance: RangeBakedInstance, prototype: RangeBakedPrototype, sample: RangeCameraSample?, profile: RangeBakedQualityProfile, allowCandidateFixedFan: Bool, forceSourceHero: Bool = false) throws -> RangeBakedLODVariant {
#if DEBUG
        let chooseLODStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        if memoWitnessEnabled {
            memoWitnessChooseLODCallCount += 1
        }
        defer {
            if memoWitnessEnabled {
                memoWitnessChooseLODDurationNanoseconds +=
                    DispatchTime.now().uptimeNanoseconds - chooseLODStartedAt
            }
        }
#endif
        let compatible = compatibleLODs(for: prototype, profile: profile)
#if DEBUG
        var trace = lodDiagnosticObserver.map { _ in
            RangeLODDiagnosticObservation(requestID: lodDiagnosticRequestID, instanceID: instance.id,
                prototypeID: prototype.id, profileID: profile.id, forceSourceHero: forceSourceHero,
                sampleTimeSeconds: sample?.timeSeconds, compatibleLODs: compatible)
        }
        defer { if let trace { lodDiagnosticObserver?(trace) } }
#endif
        // A profile mismatch is an admission failure. Falling back to every
        // authored tier could select a Q-only card during a P transaction and
        // would make a missing compatible SourceHero look valid.
        guard !compatible.isEmpty else {
#if DEBUG
            trace?.branchReason = "noCompatibleProfileLOD"
            trace?.error = String(describing: RangeResidencyPlannerError.noCompatibleSourceHero(instance.id))
#endif
            throw RangeResidencyPlannerError.noCompatibleSourceHero(instance.id)
        }
        // Only these recipes have explicitly measured finite diagnostic
        // domains. Keep their admission phase isolated from later LOD
        // geometry/ramp selection so large material proofs do not overlap
        // the actual chooser frame on the detached planning worker.
        let specialAdmissions = try validateSpecialLODAdmissions(
            instance: instance,
            prototype: prototype,
            sample: sample,
            forceSourceHero: forceSourceHero,
            compatible: compatible)
        let fixedFanHero: RangeBakedLODVariant? = {
            guard prototype.fixedFan != nil else { return nil }
            // A profile-qualified source hero wins over an incompatible
            // quality hero. The fixed-fan card itself is never a hero
            // fallback, even when it happens to be first in the manifest.
            return rangeProfileCompatibleSourceHero(prototype: prototype,
                                                    profileID: profile.id,
                                                    textureTier: profile.textureTier)
        }()
        if forceSourceHero {
            // A matched Source forest owner is a live SunA caster. It may be
            // colocated in a cell with a fixed-fan prototype, but a prelit
            // card can never satisfy the caster contract.
            guard let fixedFanHero else {
#if DEBUG
                trace?.branchReason = "forcedSourceHeroMissing"
                trace?.error = String(describing: RangeResidencyPlannerError.noCompatibleSourceHero(instance.id))
#endif
                throw RangeResidencyPlannerError.noCompatibleSourceHero(instance.id)
            }
#if DEBUG
            trace?.branchReason = "forcedSourceHero"
            trace?.selectedLOD = fixedFanHero
#endif
            return fixedFanHero
        }
        guard let sample, instance.transformColumnMajor.count == 16 else {
            // A fixed-fan card is never a default/unknown-camera fallback.
            // Keep the source model until a camera interval and valid frame
            // have explicitly admitted the card.
            if prototype.fixedFan != nil {
                guard let fixedFanHero else {
#if DEBUG
                    trace?.branchReason = "unknownCameraSourceHeroMissing"
                    trace?.error = String(describing: RangeResidencyPlannerError.noCompatibleSourceHero(instance.id))
#endif
                    throw RangeResidencyPlannerError.noCompatibleSourceHero(instance.id)
                }
#if DEBUG
                trace?.branchReason = "unknownCameraOrTransformSourceHero"
                trace?.selectedLOD = fixedFanHero
#endif
                return fixedFanHero
            }
            let selected = compatible.first(where: { $0.id == instance.lodID }) ??
                sortedCompatibleLODs(for: prototype, profile: profile, compatible: compatible).last
            guard let selected else {
#if DEBUG
                trace?.branchReason = "unknownCameraNoLOD"
                trace?.error = String(describing: RangeResidencyPlannerError.invalidTransform("\(instance.id):no-lod"))
#endif
                throw RangeResidencyPlannerError.invalidTransform("\(instance.id):no-lod")
            }
#if DEBUG
            trace?.branchReason = "unknownCameraOrTransformAuthoredLOD"
            trace?.selectedLOD = selected
#endif
            return selected
        }
        let corners = transformedBoundsCorners(instance: instance, prototype: prototype)
        let center = corners.reduce(Vector3D(0, 0, 0), +) / Double(max(1, corners.count))
        let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized() ?? Vector3D(0, 0, -1)
        let radius = max(1.0e-6, corners.map { ($0 - center).magnitude }.max() ?? 0)
        let forwardDepth = (center - sample.positionRealityKit).dot(forward)
        // Shadow-only/owner-resolved casters may be behind the camera.  The
        // camera near clip is not a valid LOD depth for those rows: clamping
        // to .05m promotes a distant caster to hero geometry.  Keep the
        // forward projection for ordinary visible rows and use radial depth
        // when the center is outside the forward half-space.
        let depth = forwardDepth > sample.nearMeters
            ? forwardDepth
            : max(1.0e-6, (center - sample.positionRealityKit).magnitude - radius)
        let diameter = max(1e-6, 2 * (corners.map { ($0 - center).magnitude }.max() ?? 0))
        var projected = diameter * sample.viewportHeightPixels / (2 * tan(sample.verticalFOVDegrees * .pi / 360) * max(depth, 1e-6))
#if DEBUG
        trace?.projectionState = projected.isFinite ? "computed" : "computedNonfinite"
        trace?.rawProjectedPixels = projected.isFinite ? projected : nil
#endif
        // A kilometre-scale ocean/terrain AABB is a conservative culling
        // bound, not a screen-sized object.  Letting that sphere drive LOD
        // selects hero geometry for every distant vertex.  Producers can add
        // explicit projected-error tiers; until then, background surfaces are
        // capped to the smallest authored tier while their full bounds remain
        // available for culling and ownership.
        let extent = prototype.boundsMaximum - prototype.boundsMinimum
        let isBackgroundSurface = prototype.category.localizedCaseInsensitiveContains("ocean") || prototype.category.localizedCaseInsensitiveContains("terrain") || prototype.category.localizedCaseInsensitiveContains("background") || max(extent.x, max(extent.y, extent.z)) > 512
        if isBackgroundSurface && compatible.count > 1 {
            let sorted = sortedCompatibleLODs(for: prototype, profile: profile, compatible: compatible)
            projected = min(projected, sorted.last?.minProjectedPixels ?? projected)
        }
#if DEBUG
        trace?.cappedProjectedPixels = projected.isFinite ? projected : nil
#endif
        if let floorLOD = specialAdmissions.floor {
            try RangeSourceFloorMaterialContract.requireDomain(projectedPixels: projected, lod: floorLOD, profileID: profile.id)
#if DEBUG
            trace?.branchReason = "sourceFloorFiniteDiagnosticDomain"
            trace?.selectedLOD = floorLOD
#endif
            return floorLOD
        }
        if let porchLOD = specialAdmissions.porch {
            try RangePorchDiagnosticContract.requireDomain(projectedPixels: projected, lod: porchLOD, profileID: profile.id)
#if DEBUG
            trace?.branchReason = "porchFiniteReceiverDiagnosticDomain"
            trace?.selectedLOD = porchLOD
#endif
            return porchLOD
        }
        if let rampLOD = specialAdmissions.ramp {
            try RangeSourceRampWeightDomain.require(projectedPixels: projected, lod: rampLOD, profileID: profile.id)
#if DEBUG
            trace?.branchReason = "sourceRampWeightFiniteDiagnosticDomain"
            trace?.selectedLOD = rampLOD
#endif
            return rampLOD
        }
        // A qualified fixed-fan card is a real LOD choice, not a post-load
        // billboard substitution. Keep the original source hero above its
        // authored footprint and select the card only inside the contract's
        // interval. The card resource still travels through the same
        // residency/material binding closure as every other LOD.
        if let fixedFan = prototype.fixedFan {
            guard let hero = fixedFanHero else {
#if DEBUG
                trace?.branchReason = "fixedFanSourceHeroMissing"
                trace?.error = String(describing: RangeResidencyPlannerError.noCompatibleSourceHero(instance.id))
#endif
                throw RangeResidencyPlannerError.noCompatibleSourceHero(instance.id)
            }
            let fanAdmitted = rangeFixedFanIsAdmitted(
                status: fixedFan.status,
                allowCandidateFixedFan: allowCandidateFixedFan)
            guard fanAdmitted else {
#if DEBUG
                trace?.branchReason = "fixedFanNotAdmitted"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            // Fixed-fan radiance bypasses the live leaf closure.  Without an
            // explicit sourceRandom response payload, selecting this card
            // collapses all authored ObjectInfo.Random palettes to the one
            // capture object's leaf grade. Keep the source hero fail-closed.
            guard fixedFanSourceRandomIsCovered(fixedFan,
                                                prototype: prototype,
                                                sourceHero: hero,
                                                profileID: profile.id,
                                                sourceRandom: instance.sourceRandom) else {
#if DEBUG
                trace?.branchReason = "fixedFanSourceRandomNotCovered"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            // The selected card's optional matrix is the complete effective
            // RK world transform for fan admission. The original SourceHero
            // matrix remains authoritative for projected footprint and LOD
            // thresholds above. A malformed present override is a planner
            // failure, never a silent hero fallback.
            guard let card = compatible.first(where: { $0.resourceID == fixedFan.cardModelResourceID }) else {
#if DEBUG
                trace?.branchReason = "fixedFanCardIncompatible"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            let effectiveFanTransform: [Double]
            do {
                effectiveFanTransform = try instance.effectiveTransformColumnMajor(forSelectedLODID: card.id)
            } catch {
#if DEBUG
                trace?.branchReason = "fixedFanInvalidTransform"
                trace?.error = String(describing: RangeResidencyPlannerError.invalidTransform("\(instance.id):lod-transform:\(card.id)"))
#endif
                throw RangeResidencyPlannerError.invalidTransform("\(instance.id):lod-transform:\(card.id)")
            }
            // Prelit cards are tied to the absolute owner yaw(s) captured
            // under the fixed world light. A local card basis does not make
            // that radiance invariant under an arbitrary owner yaw.
            guard fixedFanInstanceYawIsCovered(fixedFan, transformColumnMajor: effectiveFanTransform) else {
#if DEBUG
                trace?.branchReason = "fixedFanYawNotCovered"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            // Fixed-world prelit tiles are keyed by the owner's absolute RK
            // yaw as well as by camera direction.  A camera-wide light bucket
            // is insufficient when two visible instances have different
            // rotations.  Recover the same bucket that the Metal surface
            // derives from model_to_world().z; an unparseable/ambiguous
            // bucket fails closed to the source hero.
            guard let instanceLightBucket = fixedFanLightBucketID(fixedFan, transformColumnMajor: effectiveFanTransform) else {
#if DEBUG
                trace?.branchReason = "fixedFanLightBucketMissing"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            // A finite candidate fan is only qualified over the angular
            // domain declared by its source capture.  Do not let the nearest
            // card become a generic billboard for an uncovered view; keep the
            // source hero until a matching light/view bucket is available.
            guard let maximum = fixedFan.maxAngularErrorDegrees else {
                // A candidate with no explicit angular coverage is a
                // diagnostic record only.  It must never leak into the
                // ordinary renderer as a generic nearest-card billboard.
#if DEBUG
                trace?.branchReason = "fixedFanAngularLimitMissing"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            do {
                // The fixed-fan capture orbits the source bounds center, not
                // necessarily the prototype/model origin. Reuse the same
                // transformed-corner center that drove the projected
                // footprint above so planner admission and runtime view
                // selection have one frame of reference.
                let toCamera = sample.positionRealityKit - center
                guard let normalizedWorld = toCamera.normalized() else {
#if DEBUG
                    trace?.branchReason = "fixedFanWorldDirectionInvalid"
                    trace?.selectedLOD = hero
#endif
                    return hero
                }
                let m = effectiveFanTransform
                let local = Vector3D(
                    normalizedWorld.x * m[0] + normalizedWorld.y * m[1] + normalizedWorld.z * m[2],
                    normalizedWorld.x * m[4] + normalizedWorld.y * m[5] + normalizedWorld.z * m[6],
                    normalizedWorld.x * m[8] + normalizedWorld.y * m[9] + normalizedWorld.z * m[10])
                guard let normalizedLocal = local.normalized() else {
#if DEBUG
                    trace?.branchReason = "fixedFanLocalDirectionInvalid"
                    trace?.selectedLOD = hero
#endif
                    return hero
                }
                let localAzimuth = atan2(normalizedLocal.x, -normalizedLocal.z) * 180 / .pi
                let localElevation = asin(min(1, max(-1, normalizedLocal.y))) * 180 / .pi
                // Admission must use the same pair selector as the renderer.
                // A minimum-distance check alone can admit a one-card or
                // ambiguous-light bucket that the complementary shader cannot
                // render.  Use the local view direction as the deterministic
                // CPU ray key; the fragment shader uses its documented pixel
                // hash for the per-pixel ownership decision.
                guard let selection = RangeFixedFanSelector.choose(contract: fixedFan,
                                                                    azimuthDegrees: localAzimuth,
                                                                    elevationDegrees: localElevation,
                                                                    lightBucketID: instanceLightBucket,
                                                                    cameraRay: normalizedLocal),
                      selection.primaryWeight.isFinite,
                      selection.secondaryWeight.isFinite else {
#if DEBUG
                    trace?.branchReason = "fixedFanSelectorUnavailable"
                    trace?.selectedLOD = hero
#endif
                    return hero
                }
                if let nearest = RangeFixedFanSelector.minimumAngularDistance(contract: fixedFan,
                                                                                azimuthDegrees: localAzimuth,
                                                                                elevationDegrees: localElevation,
                                                                                lightBucketID: instanceLightBucket),
                   nearest > maximum * .pi / 180 + 1.0e-9 {
#if DEBUG
                    trace?.branchReason = "fixedFanAngularCoverageExceeded"
                    trace?.selectedLOD = hero
#endif
                    return hero
                }
            }
            // Fixed-fan resources are an explicit interval between the source
            // hero and the below-minimum fallback. Never let generic LOD
            // ordering leak a card into either side of that interval.
            if projected >= fixedFan.sourceHeroMinProjectedPixels {
#if DEBUG
                trace?.branchReason = "aboveFixedFanHeroFootprint"
                trace?.selectedLOD = hero
#endif
                return hero
            }
            guard projected >= fixedFan.minimumProjectedPixels,
                  supportsFixedFanTransform(effectiveFanTransform) else {
#if DEBUG
                trace?.branchReason = projected < fixedFan.minimumProjectedPixels ? "belowFixedFanMinimumFootprint" : "fixedFanTransformUnsupported"
                trace?.selectedLOD = hero
#endif
                return hero
            }
#if DEBUG
            trace?.branchReason = "fixedFanCardAdmitted"
            trace?.selectedLOD = card
#endif
            return card
        }
        let sorted = sortedCompatibleLODs(for: prototype, profile: profile, compatible: compatible)
        let index = sorted.firstIndex { projected >= $0.minProjectedPixels && ($0.maxProjectedPixels == nil || projected <= $0.maxProjectedPixels!) } ?? (projected < (sorted.last?.minProjectedPixels ?? 0) ? sorted.count - 1 : 0)
#if DEBUG
        trace?.baseBandIndex = index
        trace?.selectedBandIndex = min(sorted.count - 1, max(0, index + profile.lodBias))
        trace?.selectedLOD = sorted[min(sorted.count - 1, max(0, index + profile.lodBias))]
        trace?.branchReason = sorted.contains { projected >= $0.minProjectedPixels && ($0.maxProjectedPixels == nil || projected <= $0.maxProjectedPixels!) }
            ? "projectedBand" : (projected < (sorted.last?.minProjectedPixels ?? 0) ? "belowAllBands" : "outsideBandsDefaultHighest")
#endif
        return sorted[min(sorted.count - 1, max(0, index + profile.lodBias))]
    }

    private func supportsFixedFanTransform(_ m: [Double]) -> Bool {
        guard m.count == 16 else { return false }
        let x = Vector3D(m[0], m[1], m[2])
        let y = Vector3D(m[4], m[5], m[6])
        let z = Vector3D(m[8], m[9], m[10])
        let sx = x.magnitude, sy = y.magnitude, sz = z.magnitude
        guard sx.isFinite, sy.isFinite, sz.isFinite, sx > 1e-8, sy > 1e-8, sz > 1e-8 else { return false }
        let tolerance = max(sx, max(sy, sz)) * 1e-4
        guard abs(sx - sy) <= tolerance, abs(sx - sz) <= tolerance,
              abs(x.dot(y)) <= tolerance * sx, abs(x.dot(z)) <= tolerance * sx,
              abs(y.dot(z)) <= tolerance * sy else { return false }
        return x.cross(y).dot(z) > 0
    }

    private func fixedFanSourceRandomIsCovered(_ fan: RangeBakedFixedFanContract,
                                               prototype: RangeBakedPrototype,
                                               sourceHero: RangeBakedLODVariant,
                                               profileID: String,
                                               sourceRandom: Double?) -> Bool {
        if let coverage = fan.sourceRandomCoverage {
            // A present endpoint/response proof is always decoded and
            // authenticated before either the finite or missing Random path.
            // Missing Random may use the material invariant, but it may not
            // bypass a malformed proof that is present beside it.
            guard coverage.schema == "pass29.fixed-fan-source-random.v1",
                  coverage.bucketCount == 32,
                  coverage.sourceRandomField == "instance.sourceRandom",
                  coverage.leafOnlyResponse,
                  coverage.branchTrunkInvariant,
                  coverage.proofSHA256.count == 64,
                  coverage.proofSHA256.allSatisfy(\.isHexDigit) else { return false }
            switch coverage.mode {
            case "leaf-response-mask-v1":
                guard let responseID = coverage.responseResourceID,
                      let response = resourceByID[responseID],
                      response.kind == .texture,
                      response.semantic?.lowercased() == "fixedfanleafrandomresponse",
                      response.colorSpace?.lowercased() == "non-color",
                      response.channels == 4,
                      (response.width ?? 0) > 0,
                      (response.height ?? 0) > 0 else { return false }
            case "endpoint-radiance-affine-v1":
                guard let endpointIDs = coverage.endpointAtlasResourceIDs,
                      endpointIDs.count == 2,
                      Set(endpointIDs).count == 2,
                      endpointIDs.allSatisfy({ id in
                          guard let resource = resourceByID[id] else { return false }
                          return resource.kind == .texture &&
                              resource.semantic?.lowercased() == "fixedfanradiance" &&
                              resource.colorSpace?.lowercased() == "non-color" &&
                              resource.channels == 4
                      }),
                      let combinedID = coverage.combinedAtlasResourceID,
                      let combined = resourceByID[combinedID],
                      combined.kind == .texture,
                      combined.semantic?.lowercased() == "fixedfanradiance",
                      combined.colorSpace?.lowercased() == "non-color",
                      combined.channels == 4,
                      let aliases = coverage.variantMaterialIDs(forProfileID: profileID),
                      aliases.count == coverage.bucketCount,
                      Set(aliases).count == aliases.count,
                      aliases.allSatisfy({ materialByID[$0] != nil }) else { return false }
            default:
                return false
            }
        }
        if let coverage = fan.sourceRandomCoverage, let sourceRandom {
            // Preserve the existing endpoint/response contract byte-for-byte
            // for placements that carry an authenticated SourceRandom value.
            guard sourceRandom.isFinite,
                  (0...1).contains(sourceRandom),
                  coverage.mode == "leaf-response-mask-v1" || coverage.mode == "endpoint-radiance-affine-v1" else { return false }
            let bindings = prototype.lodMaterialBindings[sourceHero.id] ?? prototype.materialBindings
            // Existing endpoint families retain their endpoint-only contract.
            // When a candidate also claims the new material invariant, the
            // finite SourceRandom path must authenticate that claim as well;
            // it cannot bypass the closure/bank proof merely because a value
            // happens to be present.
            if !bindings.values.contains(where: { materialByID[$0]?.sourceMaterialRandomInvariant != nil }) {
                return true
            }
        }

        // A missing instance random is admitted only by the narrow material
        // closure proof.  The source hero remains responsible for GN scale,
        // yaw, normals, visibility, and lighting; no geometry/radiance
        // invariant is inferred from this material-only mode.
        if let sourceRandom {
            guard sourceRandom.isFinite, (0...1).contains(sourceRandom) else { return false }
        }
        guard rangeSourceHeroContextMatches(fan: fan,
                                            prototype: prototype,
                                            profileID: profileID,
                                            sourceHero: sourceHero,
                                            materialByID: materialByID,
                                            resourceByID: resourceByID) else { return false }
        let bindings = prototype.lodMaterialBindings[sourceHero.id] ?? prototype.materialBindings
        guard !bindings.isEmpty else { return false }
        var invariantIDs = Set<String>()
        for materialID in bindings.values {
            guard let material = materialByID[materialID] else { return false }
            guard material.shaderRecipeID == RangeBakedTreeLeafRecipe.nestedFoliageV1,
                  let invariant = material.sourceMaterialRandomInvariant,
                  material.isQualifiedForSourceMaterialRandomInvariant(invariant),
                  let bankHashes = invariant.captureBankResourceSHA256ByID,
                  bankHashes.allSatisfy({ entry in
                      resourceByID[entry.key]?.sha256.caseInsensitiveCompare(entry.value) == .orderedSame
                  }),
                  let closureDigest = invariant.materialClosureDigestSHA256,
                  let qualifiedClosureDigest = invariant.qualifiedMaterialClosureDigestSHA256,
                  invariant.qualifiedMaterialID == material.id,
                  closureDigest.caseInsensitiveCompare(material.sourceMaterialClosureDigest(resourcesByID: resourceByID)) == .orderedSame,
                  qualifiedClosureDigest.caseInsensitiveCompare(material.sourceMaterialClosureDigest(resourcesByID: resourceByID)) == .orderedSame,
                  invariant.mode == "source-material-random-invariant-v1",
                  invariant.capturePrototypeID == prototype.id,
                  invariant.sourceMaterialName == "shrub_02" || invariant.sourceMaterialName == "shrub_04" else { return false }
            invariantIDs.formUnion(invariant.captureAtlasResourceIDs)
        }
        guard !invariantIDs.isEmpty else { return false }
        let fanAtlasIDs = Set(fan.atlasResourceIDs).union(fan.profileAtlasResourceIDs.map { Set($0.values) } ?? [])
        guard invariantIDs == fanAtlasIDs else { return false }
        let selectedAtlas = fan.profileAtlasResourceIDs?[profileID] ?? fan.atlasResourceIDs.first
        return selectedAtlas.map(invariantIDs.contains) ?? false
    }

    private func profileCompatibleSourceHero(prototype: RangeBakedPrototype,
                                             profile: RangeBakedQualityProfile) -> RangeBakedLODVariant? {
        return rangeProfileCompatibleSourceHero(prototype: prototype,
                                                profileID: profile.id,
                                                textureTier: profile.textureTier)
    }

    private func fixedFanSourceMaterialRandomInvariantIdentity(prototype: RangeBakedPrototype,
                                                                sourceHero: RangeBakedLODVariant,
                                                                profileID: String) -> String? {
        let bindings = prototype.lodMaterialBindings[sourceHero.id] ?? prototype.materialBindings
        guard let fan = prototype.fixedFan,
              rangeSourceHeroContextMatches(fan: fan,
                                            prototype: prototype,
                                            profileID: profileID,
                                            sourceHero: sourceHero,
                                            materialByID: materialByID,
                                            resourceByID: resourceByID) else { return nil }
        let invariants = bindings.values.compactMap { materialByID[$0]?.sourceMaterialRandomInvariant }
        guard !invariants.isEmpty,
              invariants.allSatisfy({ $0.isAuthenticated && $0.capturePrototypeID == prototype.id }) else {
            return nil
        }
        guard bindings.values.allSatisfy({ materialID in
            guard let material = materialByID[materialID], let invariant = material.sourceMaterialRandomInvariant,
                  let bankHashes = invariant.captureBankResourceSHA256ByID,
                  let digest = invariant.materialClosureDigestSHA256,
                  let qualifiedDigest = invariant.qualifiedMaterialClosureDigestSHA256,
                  material.isQualifiedForSourceMaterialRandomInvariant(invariant) else { return false }
            guard bankHashes.allSatisfy({ entry in
                resourceByID[entry.key]?.sha256.caseInsensitiveCompare(entry.value) == .orderedSame
            }) else { return false }
            let computedDigest = material.sourceMaterialClosureDigest(resourcesByID: resourceByID)
            return digest.caseInsensitiveCompare(computedDigest) == .orderedSame &&
                qualifiedDigest.caseInsensitiveCompare(computedDigest) == .orderedSame
        }) else { return nil }
        let fanAtlasIDs = Set(prototype.fixedFan?.atlasResourceIDs ?? [])
            .union(prototype.fixedFan?.profileAtlasResourceIDs.map { Set($0.values) } ?? [])
        guard Set(invariants.flatMap(\.captureAtlasResourceIDs)) == fanAtlasIDs,
              let selectedAtlas = prototype.fixedFan?.profileAtlasResourceIDs?[profileID] ?? prototype.fixedFan?.atlasResourceIDs.first,
              fanAtlasIDs.contains(selectedAtlas) else { return nil }
        guard let cardResourceID = prototype.fixedFan?.cardModelResourceID else { return nil }
        let sharedShelfIdentity = prototype.fixedFan?.sharedPhysicalStorage.map {
            "|sharedShelf=\($0.schema):\($0.physicalResourceID):\($0.physicalResourceSHA256):\($0.physicalWidth)x\($0.physicalHeight):\($0.identityProofSHA256)"
        } ?? ""
        return "card=\(cardResourceID)|profile=\(profileID)|atlas=\(selectedAtlas)\(sharedShelfIdentity)|proof=" +
            RangeCanonicalWire.utf8Sorted(invariants.map(\.identity)).joined(separator: ",")
    }

    private func fixedFanInstanceYawIsCovered(_ fan: RangeBakedFixedFanContract, transformColumnMajor m: [Double]) -> Bool {
        guard let capturedYaws = fan.captureInstanceYawDegrees else { return true }
        guard !capturedYaws.isEmpty,
              let tolerance = fan.maxInstanceYawErrorDegrees,
              tolerance.isFinite, tolerance >= 0, tolerance <= 180,
              supportsFixedFanTransform(m) else { return false }
        let z = Vector3D(m[8], m[9], m[10])
        let horizontalLength = hypot(z.x, z.z)
        guard horizontalLength.isFinite, horizontalLength > 1e-8,
              abs(z.y) <= horizontalLength * 1e-4 else { return false }
        // The mode is part of the capture contract.  The current source grid
        // rotates the authored Sun relative to the unchanged world, so its
        // sun90 label is a relative compensation bucket and a rotated owner
        // needs the inverse yaw.  A future capture that proves absolute
        // fixed-world light directions uses the owner yaw directly.  Never
        // silently pair an unknown mode with sun0.
        let rawYaw = atan2(z.x, z.z) * 180 / .pi
        let mode = fan.lightBucketMode ?? "relative-authored-sun"
        let actual: Double
        switch mode {
        case "relative-authored-sun": actual = -rawYaw
        case "absolute-instance-yaw": actual = rawYaw
        default: return false
        }
        func circularDistance(_ lhs: Double, _ rhs: Double) -> Double {
            let delta = (lhs - rhs).truncatingRemainder(dividingBy: 360)
            return abs(delta > 180 ? delta - 360 : (delta < -180 ? delta + 360 : delta))
        }
        return capturedYaws.contains { yaw in circularDistance(actual, yaw) <= tolerance + 1e-9 }
    }

    private func fixedFanLightBucketID(_ fan: RangeBakedFixedFanContract,
                                       transformColumnMajor m: [Double]) -> String? {
        guard let grid = fan.grid, grid.lightBucketIDs.count > 1,
              supportsFixedFanTransform(m) else { return fan.grid?.lightBucketIDs.first }
        let z = Vector3D(m[8], m[9], m[10])
        let horizontalLength = hypot(z.x, z.z)
        guard horizontalLength.isFinite, horizontalLength > 1.0e-8,
              abs(z.y) <= horizontalLength * 1.0e-4 else { return nil }
        let rawYaw = atan2(z.x, z.z) * 180 / .pi
        // The capture contract determines whether the atlas buckets encode
        // compensation for the authored Sun or absolute owner yaw.  Keep
        // this exact mode switch in the planner in lockstep with
        // RangeFixedFan.swift's coverage check, the JS portable mirror, and
        // the Metal surface.  Falling back to the authored-sun mode is safe
        // for the current candidate (which is explicitly unqualified); an
        // unknown mode must fail closed rather than silently binding sun0.
        let mode = fan.lightBucketMode ?? "relative-authored-sun"
        let actual: Double
        switch mode {
        case "relative-authored-sun": actual = -rawYaw
        case "absolute-instance-yaw": actual = rawYaw
        default: return nil
        }
        // atan2 of a matrix-built quarter turn can be one ulp above a
        // declared half-step (for example 315.00000000000006). Preserve
        // explicit +/-epsilon inputs while making the exact tie deterministic
        // across Swift, portable JS, and the Metal selector.
        let nearestInteger = actual.rounded()
        let stableActual = abs(actual - nearestInteger) < 1.0e-9 ? nearestInteger : actual
        func circularDistance(_ lhs: Double, _ rhs: Double) -> Double {
            let delta = (lhs - rhs).truncatingRemainder(dividingBy: 360)
            return abs(delta > 180 ? delta - 360 : (delta < -180 ? delta + 360 : delta))
        }
        let candidates = grid.lightBucketIDs.compactMap { id -> (String, Double)? in
            let lower = id.lowercased()
            guard lower.hasPrefix("sun"), let yaw = Double(id.dropFirst(3)), yaw.isFinite else { return nil }
            return (id, yaw)
        }
        guard candidates.count == grid.lightBucketIDs.count, !candidates.isEmpty else { return nil }
        // Residency uses the nearest member of the same adjacent-light
        // equation consumed by Metal. The interpolation helper deliberately
        // keeps the floor/upper pair and seam weight; nearest admission picks
        // the upper member only at/after the half-step, including negative
        // relative-authored-sun yaws after normalization.
        guard let pair = RangeFixedFanSelector.lightInterpolation(
            yawDegrees: stableActual,
            lightBucketCount: candidates.count) else { return nil }
        let index = pair.weight < 0.5 ? pair.lowerIndex : pair.upperIndex
        let selected = candidates[index]
        let spacing = 360.0 / Double(candidates.count)
        return circularDistance(stableActual, selected.1) <= max(1.0, spacing * 0.5) + 1.0e-9 ? selected.0 : nil
    }

    private func lodIsCompatible(_ lod: RangeBakedLODVariant, profile: RangeBakedQualityProfile) -> Bool {
        if let profileIDs = lod.profileIDs, !profileIDs.isEmpty {
            return profileIDs.contains(profile.id)
        }
        return lod.textureTier == nil || lod.textureTier == profile.textureTier
    }

    private func transformedBoundsCorners(instance: RangeBakedInstance, prototype: RangeBakedPrototype) -> [Vector3D] {
        let m = instance.transformColumnMajor
        return [prototype.boundsMinimum.x, prototype.boundsMaximum.x].flatMap { x in
            [prototype.boundsMinimum.y, prototype.boundsMaximum.y].flatMap { y in
                [prototype.boundsMinimum.z, prototype.boundsMaximum.z].compactMap { z in
                    guard m.count == 16 else { return nil }
                    return Vector3D(m[0] * x + m[4] * y + m[8] * z + m[12], m[1] * x + m[5] * y + m[9] * z + m[13], m[2] * x + m[6] * y + m[10] * z + m[14])
                }
            }
        }
    }

    private func transformedBoundsCenter(instance: RangeBakedInstance, prototype: RangeBakedPrototype) -> Vector3D {
        let corners = transformedBoundsCorners(instance: instance, prototype: prototype)
        guard !corners.isEmpty else { return Vector3D(0, 0, 0) }
        return corners.reduce(Vector3D(0, 0, 0), +) / Double(corners.count)
    }

    private func retainBestLOD(_ lod: RangeBakedLODVariant, forInstance id: String, prototype: RangeBakedPrototype, selectedByInstance: inout [String: String]) {
        guard let oldID = selectedByInstance[id], let old = prototype.lods.first(where: { $0.id == oldID }) else { selectedByInstance[id] = lod.id; return }
        if lod.minProjectedPixels > old.minProjectedPixels { selectedByInstance[id] = lod.id }
    }

    /// Applies the same effective material closure while following manifest
    /// resource dependencies.  Model/turf descriptors often retain authored
    /// Q aliases in `dependencies` for provenance; when an explicit token
    /// policy selects P (or disables the field), those aliases must be
    /// replaced before the lease is expanded.  The material rows are the
    /// source of truth for which dependencies are actually consumed by the
    /// selected constructor.
    private mutating func resourceDependencies(_ resourceID: String,
                                               forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
                                               fixedFanProfileID: String?) -> Set<String> {
        guard resourceByID[resourceID] != nil else { return [] }
        let key = RangeResourceDependencyCacheKey(
            resourceID: resourceID,
            fixedFanProfileID: fixedFanProfileID,
            forestShadowPolicy: forestShadowPolicy)
#if DEBUG
        guard dependencyMemoEnabledForTesting else {
            dependencyMemoDisabledExpansions += 1
            return uncachedResourceDependencies(
                resourceID,
                forestShadowPolicy: forestShadowPolicy,
                fixedFanProfileID: fixedFanProfileID)
        }
#endif
        if let cached = resourceDependencyCache[key] {
#if DEBUG
            dependencyMemoHits += 1
#endif
            touchResourceDependencyCacheKey(key)
            return cached.dependencies
        }
#if DEBUG
        dependencyMemoMisses += 1
#endif
#if DEBUG
        let expansionStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
#endif
        let dependencies = uncachedResourceDependencies(
            resourceID,
            forestShadowPolicy: forestShadowPolicy,
            fixedFanProfileID: fixedFanProfileID)
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessUncachedExpansionCalls += 1
            memoWitnessUncachedExpansionDurationNanoseconds +=
                DispatchTime.now().uptimeNanoseconds - expansionStartedAt
        }
#endif
        guard dependencies.count <= Self.dependencyMemoPerEntryIDLimit else {
#if DEBUG
            dependencyMemoOversizedFallbacks += 1
#endif
            return dependencies
        }
        guard storeResourceDependencyCache(dependencies, for: key) else {
            return dependencies
        }
        return dependencies
    }

    private func uncachedResourceDependencies(_ resourceID: String,
                                               forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
                                               fixedFanProfileID: String?) -> Set<String> {
        guard let resource = resourceByID[resourceID] else { return [] }
        var dependencies = Set(resource.dependencies)
        // Sparse mesh rows are spatial children, not generic parent
        // dependencies. Removing them here prevents a parent stream closure
        // from leasing every chunk and both profile tiers before the explicit
        // row bounds/profile admission below chooses the bounded subset.
        if let sparseRows = resource.turfSpatial?.sparseLODResources {
            dependencies.subtract(sparseRows.map(\.resourceID))
        }

        var authoredMaterialDependencies = Set<String>()
        var effectiveMaterialDependencies = Set<String>()
        let turfPrototypeIDs = resource.turfSpatial.map {
            Set($0.variantPrototypeIDs.values)
        } ?? []
        for prototypeIndex in prototypeIndicesByResourceID[resourceID] ?? [] {
            guard let prototype = assets.prototypes[safe: prototypeIndex] else { continue }
            let matchingLODs: [RangeBakedLODVariant]
            if turfPrototypeIDs.contains(prototype.id) {
                matchingLODs = prototype.lods
            } else {
                matchingLODs = prototype.lods.filter { $0.resourceID == resourceID }
            }
            let matchingChildren = (prototype.partitionedChildren ?? []).filter { $0.resourceID == resourceID }
            guard !matchingLODs.isEmpty || !matchingChildren.isEmpty else { continue }

            let compatibleProfileLODs = matchingLODs.filter { lod in
                guard let profileIDs = lod.profileIDs, !profileIDs.isEmpty else { return true }
                return fixedFanProfileID.map { profileIDs.contains($0) } ?? true
            }
            // A profile declaration with no compatible row is a closed
            // admission failure. Never expand all authored Q/P dependencies
            // merely because the active profile has no matching tier.
            let profileLODs = compatibleProfileLODs
            let bindingsByLOD = profileLODs.map { prototype.lodMaterialBindings[$0.id] ?? prototype.materialBindings }
            // A child-only resource has no matching parent LOD. Its exact
            // typed imported-key map is the only material closure to lease;
            // never substitute the parent's complete authored table.
            let childBindingSets: [[String: String]] = matchingChildren.compactMap {
                $0.materialBindingsByImportedKey ?? $0.resolvedMaterialBindings(parentBindings: prototype.materialBindings)
            }
            let bindingSets = bindingsByLOD + childBindingSets
            guard !bindingSets.isEmpty else { continue }
            for bindings in bindingSets {
                for materialID in Set(bindings.values) {
                    guard let material = materialByID[materialID] else { continue }
                    authoredMaterialDependencies.formUnion(
                        rangeConsumedResourceIDs(for: material))
                    authoredMaterialDependencies.formUnion(
                        rangeAuthoredForestShadowResourceIDs(for: material))
                    effectiveMaterialDependencies.formUnion(
                        rangeConsumedResourceIDs(for: material,
                                                 forestShadowPolicy: forestShadowPolicy))
                }
            }
        }
        // Keep unrelated descriptor dependencies intact, but replace every
        // material dependency that the effective constructor resolves.  This
        // removes stale Q aliases and adds the selected P/macro closure without
        // requiring the caller to union both aliases into one lease.
        dependencies.subtract(authoredMaterialDependencies)
        dependencies.formUnion(effectiveMaterialDependencies)
        return dependencies
    }

    private mutating func nextDependencyMemoAccessOrdinal() -> UInt64 {
        if dependencyMemoNextAccessOrdinal == UInt64.max {
            let orderedKeys = resourceDependencyCache.sorted { lhs, rhs in
                lhs.value.accessOrdinal < rhs.value.accessOrdinal
            }.map(\.key)
            for (index, key) in orderedKeys.enumerated() {
                guard var entry = resourceDependencyCache[key] else { continue }
                entry.accessOrdinal = UInt64(index + 1)
                resourceDependencyCache[key] = entry
            }
            dependencyMemoNextAccessOrdinal = UInt64(orderedKeys.count + 1)
        }
        let ordinal = dependencyMemoNextAccessOrdinal
        dependencyMemoNextAccessOrdinal += 1
        return ordinal
    }

    private mutating func touchResourceDependencyCacheKey(_ key: RangeResourceDependencyCacheKey) {
#if DEBUG
        let startedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
#endif
        let orderCount = resourceDependencyCache.count
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessTouchCalls += 1
            memoWitnessTouchMaxOrderLength = max(memoWitnessTouchMaxOrderLength, orderCount)
        }
#endif
        guard var entry = resourceDependencyCache[key] else {
#if DEBUG
            if memoWitnessEnabled {
                memoWitnessTouchDurationNanoseconds += DispatchTime.now().uptimeNanoseconds - startedAt
            }
#endif
            return
        }
        entry.accessOrdinal = nextDependencyMemoAccessOrdinal()
        resourceDependencyCache[key] = entry
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessTouchDurationNanoseconds += DispatchTime.now().uptimeNanoseconds - startedAt
        }
#endif
    }

    private mutating func storeResourceDependencyCache(
        _ dependencies: Set<String>,
        for key: RangeResourceDependencyCacheKey) -> Bool {
        guard dependencies.count <= Self.dependencyMemoPerEntryIDLimit else { return false }
        if let old = resourceDependencyCache.removeValue(forKey: key) {
            resourceDependencyCacheAggregateIDs -= old.dependencies.count
        }
        while resourceDependencyCache.count >= Self.dependencyMemoEntryLimit ||
              resourceDependencyCacheAggregateIDs + dependencies.count > Self.dependencyMemoAggregateIDLimit {
            guard let oldest = resourceDependencyCache.min(by: { lhs, rhs in
                lhs.value.accessOrdinal < rhs.value.accessOrdinal
            })?.key else { break }
            guard let evicted = resourceDependencyCache.removeValue(forKey: oldest) else { continue }
            resourceDependencyCacheAggregateIDs -= evicted.dependencies.count
#if DEBUG
            dependencyMemoEvictions += 1
#endif
        }
        guard resourceDependencyCache.count < Self.dependencyMemoEntryLimit,
              resourceDependencyCacheAggregateIDs + dependencies.count <= Self.dependencyMemoAggregateIDLimit else {
            return false
        }
        resourceDependencyCache[key] = RangeResourceDependencyCacheEntry(
            dependencies: dependencies,
            accessOrdinal: nextDependencyMemoAccessOrdinal())
        resourceDependencyCacheAggregateIDs += dependencies.count
        return true
    }

    private mutating func resourceClosure(_ roots: Set<String>,
                                          forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil,
                                          fixedFanProfileID: String? = nil) throws -> Set<String> {
#if DEBUG
        let resourceClosureStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        defer {
            if memoWitnessEnabled {
                memoWitnessResourceClosureDurationNanoseconds +=
                    DispatchTime.now().uptimeNanoseconds - resourceClosureStartedAt
            }
        }
#endif
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessClosureCalls += 1
        }
#endif
        var output = Set<String>(), pending = Array(roots)
        while let id = pending.popLast() {
            guard output.insert(id).inserted else { continue }
            pending.append(contentsOf: resourceDependencies(id,
                                                             forestShadowPolicy: forestShadowPolicy,
                                                             fixedFanProfileID: fixedFanProfileID))
        }
#if DEBUG
        if memoWitnessEnabled {
            memoWitnessClosureVisitedIDs += output.count
            memoWitnessClosureOutputIDs += output.count
            if sourceRampWeightAuthority != nil { memoWitnessAuthorityCalls += 1 }
            if porchAuthority != nil { memoWitnessAuthorityCalls += 1 }
            if sourceFloorAuthority != nil { memoWitnessAuthorityCalls += 1 }
        }
#endif
#if DEBUG
        let authorityStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        defer {
            if memoWitnessEnabled {
                memoWitnessAuthorityCheckDurationNanoseconds +=
                    DispatchTime.now().uptimeNanoseconds - authorityStartedAt
            }
        }
#endif
        try sourceRampWeightAuthority?.requirePermittedResources(output)
        try porchAuthority?.requirePermittedResources(output)
        try sourceFloorAuthority?.requirePermittedResources(output)
        return output
    }

    /// A diagnostic permit is an authority boundary, not a post-plan filter.
    /// Any resource that survives the actual constructor/dependency closure
    /// must be present in that permit; callers receive a deterministic failure
    /// instead of silently leasing a smaller, incomplete scene.
    private mutating func requirePermittedResources(_ resourceIDs: Set<String>) throws {
#if DEBUG
        if memoWitnessEnabled, permittedResourceIDs != nil {
            memoWitnessAuthorityCalls += 1
        }
#endif
        guard let permittedResourceIDs else { return }
#if DEBUG
        let authorityStartedAt = memoWitnessEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        defer {
            if memoWitnessEnabled {
                memoWitnessAuthorityCheckDurationNanoseconds +=
                    DispatchTime.now().uptimeNanoseconds - authorityStartedAt
            }
        }
#endif
        try rangeRequirePermittedResourceIDs(resourceIDs, permittedResourceIDs: permittedResourceIDs)
    }
}

/// Shared authority gate used by the planner and focused permit regression
/// tests. This deliberately reports a missing required ID rather than
/// shrinking the closure to the permit.
func rangeRequirePermittedResourceIDs(_ resourceIDs: Set<String>,
                                      permittedResourceIDs: Set<String>) throws {
    var firstMissing: String?
    for resourceID in resourceIDs where !permittedResourceIDs.contains(resourceID) {
        if firstMissing == nil || resourceID < firstMissing! {
            firstMissing = resourceID
        }
    }
    guard let firstMissing else { return }
    throw RangeResidencyPlannerError.resourceOutsidePermit(firstMissing)
}

private extension Array {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}

@MainActor
public protocol RangeAssetLoading: AnyObject {
    func load(resourceID: String) async throws
    /// Loads a resource under an explicit admission policy.  The default
    /// implementation preserves the production-only behavior of existing
    /// loaders; candidate QA loaders override it to opt into pending turf
    /// rows deliberately instead of weakening the shipping path.
    func load(resourceID: String, admissionMode: RangeBakedTurfAdmissionMode) async throws
    func release(resourceID: String)
    /// Cancels an in-flight request when a newer required transaction makes
    /// the old preload obsolete. Implementations may keep this a no-op when
    /// their underlying resource API cannot cancel, but must still make the
    /// request's async continuation complete.
    func cancel(resourceID: String)
    /// Installs the exact, separately typed diagnostic permit. Production
    /// loaders leave this nil; a bare diagnostic admission enum is never
    /// enough to relax a turf row.
    func setNative29DiagnosticPermit(_ permit: Native29DiagnosticPermit?)
    /// Reads and hash-verifies the immutable Source role qualification
    /// projection. Implementations that cannot decode this optional
    /// optimization must throw so callers take the conservative path.
    func verifySourceRoleQualificationCatalog(resourceID: String,
                                               expectedSHA256: String,
                                               expectedGraphFingerprint: String,
                                               expectedSourceHash: String,
                                               expectedPolicyIdentity: String) async throws -> RangeSourceRoleQualificationCatalog
}

public extension RangeAssetLoading {
    func load(resourceID: String, admissionMode: RangeBakedTurfAdmissionMode) async throws {
        guard admissionMode == .production else {
            throw RangeResidencyCoordinatorError.loadFailed("candidate-admission-unsupported:\(resourceID)")
        }
        try await load(resourceID: resourceID)
    }
    func cancel(resourceID: String) {}
    func setNative29DiagnosticPermit(_ permit: Native29DiagnosticPermit?) {}
    func verifySourceRoleQualificationCatalog(resourceID: String,
                                              expectedSHA256: String,
                                              expectedGraphFingerprint: String,
                                              expectedSourceHash: String,
                                              expectedPolicyIdentity: String) async throws -> RangeSourceRoleQualificationCatalog {
        throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-unsupported:\(resourceID)")
    }
}

public enum RangeResidencyCoordinatorError: Error, Equatable, Sendable { case staleGeneration, loadFailed(String) }

/// Converts an unexpected loader error into bounded diagnostic context without
/// leaking private package paths or arbitrary payloads into the render banner.
/// Known coordinator and turf errors are handled before this helper.
private func rangeBoundedLoaderErrorDescription(_ error: Error) -> String {
    if error is CancellationError { return "cancelled" }
    let typeName = String(reflecting: type(of: error)).prefix(96)
    if let nsError = (error as Any) as? NSError {
        let domain = String(nsError.domain.prefix(96)).replacingOccurrences(of: "/", with: "_")
        let summary = String(describing: nsError.localizedDescription)
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .first.map(String.init) ?? "error"
        return "type=\(typeName):domain=\(domain):code=\(nsError.code):description=\(rangeSanitizeLoaderSummary(summary))"
    }
    let summary = String(describing: error)
        .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        .first.map(String.init) ?? "error"
    return "type=\(typeName):description=\(rangeSanitizeLoaderSummary(summary))"
}

private func rangeSanitizeLoaderSummary(_ summary: String) -> String {
    let tokens = summary.split(separator: " ").map { token in
        token.contains("/") ? "<path>" : String(token)
    }
    return String(tokens.joined(separator: " ").prefix(160))
}

public struct RangeResidencySnapshot: Equatable, Sendable {
    public let generation: UInt64
    public let requiredResourceIDs: Set<String>
    public let loadingResourceIDs: Set<String>
    public let residentResourceIDs: Set<String>
    public let cachedResourceIDs: Set<String>
    public let cachedBytes: Int64
    public let evictedResourceIDs: Set<String>
    public let ready: Bool
    public init(generation: UInt64, requiredResourceIDs: Set<String>, loadingResourceIDs: Set<String>, residentResourceIDs: Set<String>, cachedResourceIDs: Set<String>, cachedBytes: Int64 = 0, evictedResourceIDs: Set<String>, ready: Bool) {
        self.generation=generation; self.requiredResourceIDs=requiredResourceIDs; self.loadingResourceIDs=loadingResourceIDs; self.residentResourceIDs=residentResourceIDs; self.cachedResourceIDs=cachedResourceIDs; self.cachedBytes=cachedBytes; self.evictedResourceIDs=evictedResourceIDs; self.ready=ready
    }
}

@MainActor
public final class RangeResidencyCoordinator {
    private let loader: any RangeAssetLoading
    private let admissionMode: RangeBakedTurfAdmissionMode
    private var generation: UInt64 = 0
    private var resident = Set<String>()
    private var cached = Set<String>()
    private var inFlight: [String: Task<Void, Never>] = [:]
    private var latestKeep = Set<String>()
    private var latestRequired = Set<String>()
    private var resourceBytes: [String: Int64] = [:]
    private var cachedGeneration: [String: UInt64] = [:]
    /// Resources owned by the currently rendered scene.  A prepared
    /// transaction may finish loading before the renderer has attached its
    /// entities and switched cameras, so these leases intentionally survive
    /// reconciliation until `commitRendered` is called.
    private var renderedKeep = Set<String>()
    private var pendingEvictions = Set<String>()
    private var latestWarmCacheLimit: Int64 = 0
    private var activeLoads = 0
    private var pendingRequired = Set<String>()
    private var pendingPreload = Set<String>()
    private var loadErrors: [String: RangeResidencyCoordinatorError] = [:]
    private var schedulerTask: Task<Void, Never>?
    private var signalWaiters: [CheckedContinuation<Void, Never>] = []
    private var configuredLoadLimit = 3
#if DEBUG
    /// App-owned bounded phase markers used to distinguish scheduler dispatch
    /// from payload work when simulator log collection is unavailable.
    public var debugPhaseObserver: (@MainActor (String) -> Void)?
#endif

    public init(loader: any RangeAssetLoading,
                admissionMode: RangeBakedTurfAdmissionMode = .production) {
        self.loader = loader
        self.admissionMode = admissionMode
    }

    /// Cancels every lease owned by this coordinator.  A Range presentation
    /// can disappear while a resource read is suspended; dropping the model
    /// reference alone would leave those reads and their continuations alive
    /// until the next residency signal.  Invalidate the coordinator's
    /// generation first so every waiter and late completion becomes stale,
    /// then cancel the loader work and release the coordinator's leases.
    public func cancel() {
        generation &+= 1
        latestKeep.removeAll(keepingCapacity: false)
        latestRequired.removeAll(keepingCapacity: false)
        pendingRequired.removeAll(keepingCapacity: false)
        pendingPreload.removeAll(keepingCapacity: false)
        pendingEvictions.removeAll(keepingCapacity: false)
        loadErrors.removeAll(keepingCapacity: false)
        renderedKeep.removeAll(keepingCapacity: false)
        for (resourceID, task) in inFlight {
            task.cancel()
            loader.cancel(resourceID: resourceID)
        }
        for resourceID in resident {
            loader.release(resourceID: resourceID)
        }
        resident.removeAll(keepingCapacity: false)
        cached.removeAll(keepingCapacity: false)
        cachedGeneration.removeAll(keepingCapacity: false)
        resourceBytes.removeAll(keepingCapacity: false)
        schedulerTask?.cancel()
        schedulerTask = nil
        signal()
    }

    public func reconcile(_ decision: RangeResidencyDecision) async throws -> RangeResidencySnapshot {
#if DEBUG
        debugPhaseObserver?("coordinator-reconcile-enter")
#endif
        generation &+= 1
        let token = generation
        let admitted = decision.admittedResourceIDs
        let keep = admitted.union(decision.preloadResourceIDs)
        latestKeep = keep
        latestRequired = admitted
        configuredLoadLimit = max(1, min(3, decision.maxConcurrentLoads))
        latestWarmCacheLimit = decision.warmCacheLimitBytes
        pendingEvictions = decision.evictableResourceIDs.subtracting(keep)
        resourceBytes.merge(decision.estimatedDecodedBytesByResource) { _, new in new }
        // Free permits held by obsolete preloads so a newly required camera
        // cut does not sit behind work from an older generation. Committed
        // outgoing resources remain leased until an explicit eviction.
        for (id, task) in inFlight where !keep.contains(id) && !renderedKeep.contains(id) {
            task.cancel()
            loader.cancel(resourceID: id)
        }
        // Replace the queue for the newest decision. In-flight work is shared
        // by all generations; queued preloads that are no longer useful never
        // acquire a permit. The scheduler always drains required IDs first.
        pendingRequired = admitted.subtracting(resident)
        pendingPreload = decision.preloadResourceIDs.subtracting(admitted).subtracting(resident)
        loadErrors = loadErrors.filter { keep.contains($0.key) }
        for id in pendingRequired.union(pendingPreload) { loadErrors[id] = nil }
        startScheduler()

        try await waitUntilRequiredReady(token: token)
        // A resource that is currently required is resident, but it is not a
        // warm-cache entry.  This keeps cachedBytes and eviction reports true
        // to the render lease instead of counting visible assets twice.
        cached.subtract(admitted)
        let preloadOnly = decision.preloadResourceIDs.subtracting(admitted).intersection(resident)
        cached.formUnion(preloadOnly)
        for id in preloadOnly { cachedGeneration[id] = token }
        // Eviction is explicit. A new decision must not release a resource
        // merely because it is absent from this frame's keep set.
        var evicted = Set<String>()
        for id in pendingEvictions where !renderedKeep.contains(id) {
            if release(id) { evicted.insert(id) }
        }
        pendingEvictions.subtract(evicted)
        // Warm-cache budget is enforced after required resources are committed.
        // Oldest cached resources leave first; a current required lease is never
        // evicted even when a single resource exceeds the configured budget.
        var cachedBytes = checkedCachedBytes() ?? Int64.max
        if cachedBytes == Int64.max {
            // An aggregate overflow is not a permission to undercount. Drop
            // every unprotected warm entry and retain Int64.max only if a
            // rendered lease still prevents a safe eviction.
            let overflowCandidates = cached.subtracting(admitted).subtracting(renderedKeep)
            for id in overflowCandidates {
                if release(id) { evicted.insert(id) }
            }
            cachedBytes = checkedCachedBytes() ?? Int64.max
        }
        if decision.warmCacheLimitBytes > 0 && cachedBytes > decision.warmCacheLimitBytes {
            let candidates = cached.subtracting(admitted).subtracting(renderedKeep).sorted { (cachedGeneration[$0] ?? 0) < (cachedGeneration[$1] ?? 0) }
            for id in candidates where cachedBytes > decision.warmCacheLimitBytes {
                let bytes = resourceBytes[id] ?? 0
                guard bytes >= 0 else { continue }
                cachedBytes = max(0, cachedBytes - bytes)
                if release(id) { evicted.insert(id) }
            }
        }
        let loading = Set(inFlight.keys).union(pendingRequired).union(pendingPreload)
        return RangeResidencySnapshot(generation: token, requiredResourceIDs: admitted, loadingResourceIDs: loading, residentResourceIDs: resident, cachedResourceIDs: cached, cachedBytes: cachedBytes, evictedResourceIDs: evicted, ready: admitted.isSubset(of: resident))
    }

    /// Commits the prepared scene after its entities have been attached and
    /// the destination camera is visible.  Calling this with a stale
    /// generation is harmless: a newer transaction already owns the render
    /// handoff.  Outgoing rendered resources remain leased until this method
    /// is called, which lets a camera cut retain a valid frame while the
    /// incoming transaction is prepared.
    @discardableResult
    public func commitRendered(generation: UInt64, resourceIDs: Set<String>) -> Bool {
        guard generation == self.generation else { return false }
        return commitPresentedResources(resourceIDs)
    }

    /// Protects the resources for a UIKit handoff that has physically
    /// completed while its asynchronous lease callback is still queued. The
    /// set is unioned with the old rendered lease so a newer residency
    /// generation cannot evict the frame that is currently on screen.
    @discardableResult
    public func protectPresented(resourceIDs: Set<String>) -> Bool {
        guard resourceIDs.isSubset(of: resident) else { return false }
        renderedKeep.formUnion(resourceIDs)
        signal()
        return true
    }

    /// Finalizes a physically presented token when its original coordinator
    /// generation has already been superseded. This is only callable by the
    /// root/attempt keyed UIKit presentation ledger; stale callbacks must be
    /// rejected before reaching this method.
    @discardableResult
    public func commitPresented(resourceIDs: Set<String>) -> Bool {
        guard resourceIDs.isSubset(of: resident) else { return false }
        return commitPresentedResources(resourceIDs)
    }

    @discardableResult
    private func commitPresentedResources(_ resourceIDs: Set<String>) -> Bool {
        let outgoing = renderedKeep.subtracting(resourceIDs)
        renderedKeep = resourceIDs
        // A pre-render transaction may have been over budget while the old
        // camera lease was protected. Re-run explicit eviction after the
        // renderer confirms the handoff so the old lease cannot remain pinned
        // indefinitely waiting for a later camera decision.
        for id in outgoing.union(pendingEvictions) where !renderedKeep.contains(id) {
            _ = release(id)
        }
        pendingEvictions.subtract(outgoing)
        pendingEvictions.subtract(resourceIDs)
        enforceWarmCacheBudget()
        signal()
        return true
    }

    private func enforceWarmCacheBudget() {
        guard latestWarmCacheLimit > 0 else { return }
        var bytes = checkedCachedBytes() ?? Int64.max
        let candidates = cached.subtracting(latestRequired).subtracting(renderedKeep).sorted { (cachedGeneration[$0] ?? 0) < (cachedGeneration[$1] ?? 0) }
        for id in candidates where bytes > latestWarmCacheLimit {
            let resourceByteCount = resourceBytes[id] ?? 0
            guard resourceByteCount >= 0 else { continue }
            bytes = max(0, bytes - resourceByteCount)
            _ = release(id)
        }
    }

    /// Aggregates cache bytes without ever wrapping Int64. `nil` is retained
    /// as an explicit overflow/invalid signal so callers evict conservatively
    /// instead of reporting an undercount to the warm-cache budget.
    private func checkedCachedBytes() -> Int64? {
        var total: Int64 = 0
        for id in cached {
            let value = resourceBytes[id] ?? 0
            guard value >= 0 else { return nil }
            let (updated, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = updated
        }
        return total
    }

    private func startScheduler() {
        guard schedulerTask == nil else { return }
#if DEBUG
        debugPhaseObserver?("coordinator-scheduler-start")
#endif
        schedulerTask = Task { @MainActor [weak self] in
            await self?.runScheduler()
        }
    }

    private func runScheduler() async {
        defer { schedulerTask = nil; signal() }
        while true {
            var started = false
            while activeLoads < configuredLoadLimit {
                let id: String?
                if let required = pendingRequired.first {
                    pendingRequired.remove(required)
                    id = required
                } else if let preload = pendingPreload.first {
                    pendingPreload.remove(preload)
                    id = preload
                } else {
                    id = nil
                }
                guard let id else { break }
                guard !resident.contains(id), inFlight[id] == nil, latestKeep.contains(id) else { continue }
#if DEBUG
                debugPhaseObserver?("coordinator-scheduler-dispatch")
#endif
                activeLoads += 1
                started = true
                let task = Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.performLoad(id)
                }
                inFlight[id] = task
            }
            if pendingRequired.isEmpty && pendingPreload.isEmpty && activeLoads == 0 { return }
            if !started { await waitForSignal() }
        }
    }

    private func performLoad(_ resourceID: String) async {
#if DEBUG
        debugPhaseObserver?("coordinator-perform-load-enter")
#endif
        defer {
            inFlight[resourceID] = nil
            activeLoads = max(0, activeLoads - 1)
            signal()
            startScheduler()
        }
        do {
            try Task.checkCancellation()
            guard latestKeep.contains(resourceID) || renderedKeep.contains(resourceID) else {
                return
            }
#if DEBUG
            debugPhaseObserver?("coordinator-before-loader")
#endif
            try await loader.load(resourceID: resourceID, admissionMode: admissionMode)
#if DEBUG
            debugPhaseObserver?("coordinator-after-loader")
#endif
            if latestKeep.contains(resourceID) || renderedKeep.contains(resourceID) {
                resident.insert(resourceID)
                // Preloads can finish after the reconcile that scheduled
                // them. Classify them at completion so a later decision can
                // enforce the warm-cache byte budget instead of treating a
                // late preload as an unbounded invisible resident lease.
                if !latestRequired.contains(resourceID) {
                    cached.insert(resourceID)
                    cachedGeneration[resourceID] = generation
                    // A late optional completion must obey the current warm
                    // budget immediately. Waiting for an unrelated future
                    // reconcile allowed static Tee/Hole/Overhead resources
                    // to accumulate beyond the declared cache limit.
                    enforceWarmCacheBudget()
                }
            } else {
                loader.release(resourceID: resourceID)
            }
        } catch let error as RangeResidencyCoordinatorError {
            // Preserve a loader's bounded stage/reason instead of replacing
            // it with only the logical resource ID. This keeps the ordinary
            // UI message stable while diagnostic evidence can identify the
            // actual portable decoder or admission contract that failed.
            loadErrors[resourceID] = error
        } catch let error as RangeTurfSpatialStreamError {
            loadErrors[resourceID] = .loadFailed(
                "turf-stream-load:\(resourceID):\(error.diagnosticDescription)")
        } catch {
            loadErrors[resourceID] = .loadFailed(
                "load:\(resourceID):\(rangeBoundedLoaderErrorDescription(error))")
        }
    }

    private func waitUntilRequiredReady(token: UInt64) async throws {
        while true {
            guard token == generation else { throw RangeResidencyCoordinatorError.staleGeneration }
            if let failed = latestRequired.first(where: { loadErrors[$0] != nil }) {
                throw loadErrors[failed] ?? .loadFailed(failed)
            }
            if latestRequired.isSubset(of: resident) { return }
            await waitForSignal()
        }
    }

    private func waitForSignal() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            signalWaiters.append(continuation)
        }
    }

    private func signal() {
        let waiters = signalWaiters
        signalWaiters.removeAll(keepingCapacity: true)
        waiters.forEach { $0.resume() }
    }

    @discardableResult
    private func release(_ resourceID: String) -> Bool {
        guard !renderedKeep.contains(resourceID) else { return false }
        guard resident.remove(resourceID) != nil else { cached.remove(resourceID); return false }
        cached.remove(resourceID)
        cachedGeneration[resourceID] = nil
        loader.release(resourceID: resourceID)
        return true
    }
}
