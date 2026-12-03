// SPDX-License-Identifier: AGPL-3.0-or-later

/// The authenticated material identity of one imported ModelComponent.
///
/// RealityKit may omit the imported Material.name value, and a later
/// ModelComponent rebind may replace the material object entirely.  This
/// value-semantic table therefore carries the producer's slot key, resolved
/// manifest material ID, and used/unused decision independently of any
/// renderer display name.  `nil` material IDs are retained for explicitly
/// unused or unresolved slots; an unresolved used slot is rejected at
/// construction.
public struct RangeCanonicalMaterialSlotIdentity: Equatable, Sendable {
    public let sourceKey: String
    public let materialID: String?
    public let isUsed: Bool

    public init(sourceKey: String, materialID: String?, isUsed: Bool) {
        self.sourceKey = sourceKey
        self.materialID = materialID
        self.isUsed = isUsed
    }
}

public enum RangeCanonicalMaterialSlotIdentityError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyResourceID
    case emptySourceKey(index: Int)
    case invalidUsedSlot(index: Int)
    case missingMaterialID(index: Int, sourceKey: String)
    case variantMaterialNotUsed(materialID: String)

    public var description: String {
        switch self {
        case .emptyResourceID:
            return "material-slot-identity-resource-empty"
        case .emptySourceKey(let index):
            return "material-slot-identity-source-key-empty:\(index)"
        case .invalidUsedSlot(let index):
            return "material-slot-identity-used-slot-invalid:\(index)"
        case .missingMaterialID(let index, let sourceKey):
            return "material-slot-identity-used-slot-missing:\(index):\(sourceKey)"
        case .variantMaterialNotUsed(let materialID):
            return "material-slot-identity-variant-not-used:\(materialID)"
        }
    }
}

/// Immutable, clone-safe identity for a rebound imported ModelComponent.
///
/// The table is constructed only from the already-authenticated manifest
/// binding map and the actual imported slot keys.  It is not a new manifest
/// or source authority and is never inferred from a material's display name.
public struct RangeCanonicalMaterialSlotIdentityTable: Equatable, Sendable {
    public let resourceID: String
    public let bindingSignature: String
    public let slots: [RangeCanonicalMaterialSlotIdentity]
    public let variantMaterialIDs: Set<String>

    public init(resourceID: String,
                bindingSignature: String,
                sourceKeys: [String],
                bindings: [String: String],
                usedSlotIndices: Set<Int>,
                variantMaterialIDs: Set<String> = []) throws {
        guard !resourceID.isEmpty else {
            throw RangeCanonicalMaterialSlotIdentityError.emptyResourceID
        }
        for index in usedSlotIndices where index < 0 || index >= sourceKeys.count {
            throw RangeCanonicalMaterialSlotIdentityError.invalidUsedSlot(index: index)
        }
        var slots: [RangeCanonicalMaterialSlotIdentity] = []
        slots.reserveCapacity(sourceKeys.count)
        for (index, sourceKey) in sourceKeys.enumerated() {
            guard !sourceKey.isEmpty else {
                throw RangeCanonicalMaterialSlotIdentityError.emptySourceKey(index: index)
            }
            let materialID = bindings[sourceKey] ??
                bindings[String(index)] ??
                bindings["slot\(index)"]
            let isUsed = usedSlotIndices.contains(index)
            if isUsed, materialID == nil {
                throw RangeCanonicalMaterialSlotIdentityError.missingMaterialID(
                    index: index,
                    sourceKey: sourceKey)
            }
            slots.append(.init(sourceKey: sourceKey, materialID: materialID, isUsed: isUsed))
        }
        let usedMaterialIDs = Set(slots.compactMap { $0.isUsed ? $0.materialID : nil })
        for materialID in variantMaterialIDs where !usedMaterialIDs.contains(materialID) {
            throw RangeCanonicalMaterialSlotIdentityError.variantMaterialNotUsed(materialID: materialID)
        }
        self.resourceID = resourceID
        self.bindingSignature = bindingSignature
        self.slots = slots
        self.variantMaterialIDs = variantMaterialIDs
    }

    public func materialID(at index: Int) -> String? {
        guard slots.indices.contains(index) else { return nil }
        return slots[index].materialID
    }

    public func isUsed(at index: Int) -> Bool {
        guard slots.indices.contains(index) else { return false }
        return slots[index].isUsed
    }
}
