// SPDX-License-Identifier: AGPL-3.0-or-later

/// Owns the replacement boundary for camera-selected turf batches.
///
/// Compact point streams and mesh-only sparse chunks are both dynamic turf,
/// even though the latter intentionally has no compactStreamID.  Keeping the
/// operation here makes that distinction testable without constructing
/// RealityKit entities and prevents stale generations from accumulating in a
/// render transaction.
public enum RangeDynamicTurfBatchOwnership {
    /// Identity of one renderer-owned placement fallback.  An authored owner
    /// may have several partition children (and a stream may reuse an owner
    /// ID across batches), so the owner ID alone is not a safe entity key.
    /// `batchKey` is the already-authenticated batch/child/material identity;
    /// it is never inferred from an Entity display name.
    public struct ClonePlacement: Hashable, Sendable {
        public let batchKey: String
        public let instanceID: String

        public init(batchKey: String, instanceID: String) {
            self.batchKey = batchKey
            self.instanceID = instanceID
        }

        /// Readable and exact renderer-local name.  Callers use this only for
        /// an equality lookup; prefix matching is deliberately not valid.
        public var diagnosticName: String {
            // Length-frame both tuple members so arbitrary IDs cannot collide
            // through delimiter placement (the name is a diagnostic index,
            // never an authority or a parsed prefix).
            "native29.clone.i\(instanceID.utf8.count):\(instanceID).b\(batchKey.utf8.count):\(batchKey)"
        }
    }

    public static func clonePlacements(batchKey: String,
                                       instanceIDs: [String]) -> Set<ClonePlacement> {
        Set(instanceIDs.map { ClonePlacement(batchKey: batchKey, instanceID: $0) })
    }

    /// Returns the only safe representation transition for one batch:
    /// admitted GPU groups retain no placement clones; a noncompact GPU
    /// failure gets one exact fallback per placement; compact turf has no
    /// clone fallback and therefore returns `nil` so the caller rolls back.
    public static func fallbackPlacements(
        batchKey: String,
        instanceIDs: [String],
        compactStreamID: String?,
        gpuAdmitted: Bool
    ) -> Set<ClonePlacement>? {
        if gpuAdmitted { return [] }
        guard compactStreamID == nil else { return nil }
        return clonePlacements(batchKey: batchKey, instanceIDs: instanceIDs)
    }

    public static func hasCompleteTemplateSet(
        requiredBatchKeys: Set<String>,
        preparedBatchKeys: Set<String>
    ) -> Bool {
        requiredBatchKeys == preparedBatchKeys
    }

    public static func replacingClonePlacements(
        existing: [String: Set<ClonePlacement>],
        incoming: [String: Set<ClonePlacement>]
    ) -> Set<ClonePlacement> {
        let incomingPlacements = incoming.values.reduce(into: Set<ClonePlacement>()) { result, placements in
            result.formUnion(placements)
        }
        var retired = Set<ClonePlacement>()
        for (key, oldPlacements) in existing {
            guard let newPlacements = incoming[key] else {
                retired.formUnion(oldPlacements.subtracting(incomingPlacements))
                continue
            }
            retired.formUnion(oldPlacements.subtracting(newPlacements).subtracting(incomingPlacements))
        }
        return retired
    }

    public static func clonePlacementRetirementsAfterAdmission(
        existing: [String: Set<ClonePlacement>],
        incoming: [String: Set<ClonePlacement>],
        admissionSucceeded: Bool
    ) -> Set<ClonePlacement> {
        guard admissionSucceeded else { return [] }
        return replacingClonePlacements(existing: existing, incoming: incoming)
    }

    public static func committedClonePlacementRetirements(
        accumulated: Set<ClonePlacement>,
        incoming: [String: Set<ClonePlacement>],
        admissionSucceeded: Bool
    ) -> Set<ClonePlacement> {
        guard admissionSucceeded else { return [] }
        let incomingPlacements = incoming.values.reduce(into: Set<ClonePlacement>()) { result, placements in
            result.formUnion(placements)
        }
        return accumulated.subtracting(incomingPlacements)
    }

    public static func reusedCloneTemplatePlacements(
        existing: [ClonePlacement: String],
        incoming: [ClonePlacement: String],
        admissionSucceeded: Bool
    ) -> Set<ClonePlacement> {
        guard admissionSucceeded else { return [] }
        return Set(incoming.compactMap { placement, template in
            guard let oldTemplate = existing[placement], oldTemplate != template else { return nil }
            return placement
        })
    }

    /// Computes clone instances that must be retired when a dynamic turf
    /// generation is replaced on the same scene root.  GPU batches have a
    /// separate entity lifetime, but clone fallbacks are children of the
    /// root and otherwise survive a same-root A→B selection change.
    public static func replacingCloneInstanceIDs(
        existing: [String: Set<String>],
        incoming: [String: Set<String>]
    ) -> Set<String> {
        // Instance IDs are normally globally unique, but a streamed
        // replacement can legitimately reuse one while its batch key changes
        // (for example when a cell changes LOD).  Retiring by batch key alone
        // would remove the reused entity after the new batch was admitted.
        let incomingIDs = incoming.values.reduce(into: Set<String>()) { result, ids in
            result.formUnion(ids)
        }
        var retired = Set<String>()
        for (key, oldIDs) in existing {
            guard let newIDs = incoming[key] else {
                retired.formUnion(oldIDs.subtracting(incomingIDs))
                continue
            }
            retired.formUnion(oldIDs.subtracting(newIDs).subtracting(incomingIDs))
        }
        return retired
    }

    /// Clone entities are retired only after the complete incoming GPU
    /// transaction succeeds. A failed transaction returns an empty set so the
    /// caller can keep the exact old fallback entities alongside its restored
    /// GPU maps; recreating them from incoming templates is not equivalent.
    public static func cloneRetirementsAfterAdmission(
        existing: [String: Set<String>],
        incoming: [String: Set<String>],
        admissionSucceeded: Bool
    ) -> Set<String> {
        guard admissionSucceeded else { return [] }
        return replacingCloneInstanceIDs(existing: existing, incoming: incoming)
    }

    /// Filters the IDs accumulated while staging removed/replaced GPU batches
    /// at the commit boundary.  A reused ID can move to another batch key, so
    /// the final caller-side retirement set must subtract the complete
    /// incoming generation rather than relying only on per-key ownership.
    public static func committedCloneRetirementIDs(
        accumulated: Set<String>,
        incoming: [String: Set<String>],
        admissionSucceeded: Bool
    ) -> Set<String> {
        guard admissionSucceeded else { return [] }
        let incomingIDs = incoming.values.reduce(into: Set<String>()) { result, ids in
            result.formUnion(ids)
        }
        return accumulated.subtracting(incomingIDs)
    }

    /// Reused IDs whose source template changed during a staged generation.
    /// The RealityKit caller keeps the old entity until admission succeeds,
    /// then atomically swaps the staged clone.  This pure model keeps the
    /// template-identity part of that transaction testable without requiring
    /// an Entity or GPU device.
    public static func reusedCloneTemplateIDs(
        existing: [String: String],
        incoming: [String: String],
        admissionSucceeded: Bool
    ) -> Set<String> {
        guard admissionSucceeded else { return [] }
        return Set(incoming.compactMap { id, template in
            guard let oldTemplate = existing[id], oldTemplate != template else { return nil }
            return id
        })
    }

    /// Retain static batches, remove every prior dynamic batch, and append the
    /// incoming generation exactly once.  A static batch with an incoming key
    /// is also replaced so the caller cannot publish duplicate dictionary
    /// keys after a resource changes classification.
    public static func replacing<T>(
        existing: [T],
        incoming: [T],
        isDynamic: (T) -> Bool,
        key: (T) -> String
    ) -> [T] {
        let incomingKeys = Set(incoming.map(key))
        var result = existing.filter { !isDynamic($0) && !incomingKeys.contains(key($0)) }
        result.reserveCapacity(result.count + incoming.count)
        result.append(contentsOf: incoming)
        return result
    }
}
