// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The immutable inputs captured by one asset loader for material-binding
/// signature formatting.  The formatter deliberately returns only the BASE
/// identity; authority, forest, shader, permit and residency suffixes remain
/// outside this context and are evaluated by the current loader state.
public struct Native29MaterialBindingSignatureContext: Sendable {
    public let materialsByID: [String: RangeBakedMaterial]
    public let resourcesByID: [String: RangeBakedResource]
    public let preparedSourceImageGrade: [String: RangeResolvedSourceImageGrade]
    public let preparedSourceNormalMap: [String: RangeResolvedSourceNormalMap]
    public let preparedSourceFourImagePBR: [String: RangeResolvedSourceFourImagePBR]
    public let preparedMulchLinearDiagnostic: [String: RangeResolvedMulchLinearDiagnostic]
    public let preparedSourceBunker: [String: RangeResolvedSourceBunkerMaterial]
    public let preparedSourceFloor: [String: RangeResolvedSourceFloorVariant]

    public init(
        materialsByID: [String: RangeBakedMaterial],
        resourcesByID: [String: RangeBakedResource],
        preparedSourceImageGrade: [String: RangeResolvedSourceImageGrade],
        preparedSourceNormalMap: [String: RangeResolvedSourceNormalMap],
        preparedSourceFourImagePBR: [String: RangeResolvedSourceFourImagePBR],
        preparedMulchLinearDiagnostic: [String: RangeResolvedMulchLinearDiagnostic],
        preparedSourceBunker: [String: RangeResolvedSourceBunkerMaterial],
        preparedSourceFloor: [String: RangeResolvedSourceFloorVariant]) {
        self.materialsByID = materialsByID
        self.resourcesByID = resourcesByID
        self.preparedSourceImageGrade = preparedSourceImageGrade
        self.preparedSourceNormalMap = preparedSourceNormalMap
        self.preparedSourceFourImagePBR = preparedSourceFourImagePBR
        self.preparedMulchLinearDiagnostic = preparedMulchLinearDiagnostic
        self.preparedSourceBunker = preparedSourceBunker
        self.preparedSourceFloor = preparedSourceFloor
    }

    /// Exact pre-fence formatter moved from the loader without changing its
    /// output grammar.  Do not append current authority or variant identity
    /// here: those values are mutable and must be fresh on every call.
    public func uncachedBaseSignature(bindings: [String: String], modelResourceID: String) -> String {
        RangeCanonicalWire.utf8Sorted(Array(bindings.keys)).map { slot in
            guard let materialID = bindings[slot], let material = materialsByID[materialID] else {
                return "\(slot)=missing"
            }
            let maps = RangeCanonicalWire.utf8Sorted(Array(material.mapResourceIDs.keys)).map { key in
                let resourceID = material.mapResourceIDs[key] ?? "missing"
                let resource = resourcesByID[resourceID]
                return "\(key)=\(resourceID):\(resource?.sha256 ?? "missing"):\(resource?.semantic ?? ""):\(resource?.colorSpace ?? ""):\(resource?.format ?? "")"
            }.joined(separator: ",")
            let coordinates = RangeCanonicalWire.utf8Sorted(Array((material.textureCoordinates ?? [:]).keys)).map { key in
                "\(key)=\(material.textureCoordinates?[key].map { "\($0.uvIndex):\($0.uvName ?? ""):\($0.scale):\($0.offset):\($0.rotationRadians):\($0.tangentUVIndex.map(String.init) ?? "nil")" } ?? "missing")"
            }.joined(separator: ",")
            let floor = material.floorField.map {
                let forestField = $0.forestShadowFieldResourceID ?? ""
                let forestMask = $0.forestShadowMaskResourceID ?? ""
                let forestPacked = $0.forestShadowPackedResourceID ?? ""
                return "floor=\($0.microColorResourceID):\($0.microAOResourceID):\($0.heightResourceID):forest=\(forestField):\(forestMask):\(forestPacked):\($0.forestShadowBoundsNativeXY ?? [])"
            } ?? ""
            let liveFloor = material.floorLive.map { floorLiveBinding in
                let imageIDs = RangeCanonicalWire.utf8Sorted(Array(floorLiveBinding.imageResourceIDs.keys)).map { imageKey in
                    "\(imageKey)=\(floorLiveBinding.imageResourceIDs[imageKey] ?? "missing")"
                }.joined(separator: ",")
                let forest = "\(floorLiveBinding.forestShadowFieldResourceID ?? "nil"),\(floorLiveBinding.forestShadowMaskResourceID ?? "nil"),\(floorLiveBinding.forestShadowPackedResourceID ?? "nil"),\(floorLiveBinding.forestShadowBoundsNativeXY ?? []),\(floorLiveBinding.forestShadowEncoding ?? "nil")"
                return "live=\(floorLiveBinding.sourceMaterialName):\(floorLiveBinding.sourceHash):\(imageIDs):forest=\(forest)"
            } ?? ""
            let grass = material.grassField.map { "grass=\($0.fieldResourceID)" } ?? ""
            // The fixed-fan material-only invariant changes the admission/cache
            // contract even though its captured atlas is shared. Carry its
            // authenticated proof identity through the binding signature so a
            // revoked bank, closure digest, or receipt cannot reuse an older
            // selected-card template. Nil keeps the legacy signature unchanged.
            let randomInvariant = material.sourceMaterialRandomInvariant.map {
                ":sourceMaterialRandomInvariant=\($0.identity)"
            } ?? ""
            var typed = ""
            if material.sourceImageGrade != nil {
                let resolved = preparedSourceImageGrade[material.id]
                typed = ":sourceImageGrade=\((try? resolved?.variantIdentity(modelResourceID: modelResourceID)) ?? "invalid")"
            }
            if material.sourceGeneratedConstantBump != nil {
                let resolved = try? RangeSourceGeneratedConstantBumpResolver.resolve(
                    material: material, resourcesByID: resourcesByID)
                typed += ":sourceGeneratedConstantBump=\(resolved?.variantIdentity ?? "invalid")"
            }
            if material.sourceNormalMap != nil {
                let resolved = preparedSourceNormalMap[material.id]
                typed += ":sourceNormalMap=\((try? resolved?.variantIdentity(modelResourceID: modelResourceID)) ?? "invalid")"
            }
            if material.mulchLinearDiagnostic != nil {
                let resolved = preparedMulchLinearDiagnostic[material.id]
                typed += ":mulchLinearDiagnostic=\((try? resolved?.variantIdentity(modelResourceID: modelResourceID)) ?? "invalid")"
            }
            if material.sourceBunker != nil {
                let resolved = preparedSourceBunker[material.id]
                typed += ":sourceBunker=\((try? resolved?.preparationIdentity(modelResourceID: modelResourceID)) ?? "invalid")"
            }
            if material.sourceFloor != nil {
                let identity: String?
                if let resolved = preparedSourceFloor[modelResourceID], resolved.material == material {
                    identity = try? resolved.detachedCacheIdentity(bindings: bindings, modelResourceID: modelResourceID)
                } else { identity = nil }
                typed += ":sourceFloor=\(identity ?? "invalid")"
            }
            if material.sourceRampWeight != nil {
                // Producer canonical bytes remain unchanged; this is an internal
                // model binding signature. Actual publication also binds context
                // and generation in the resolved cohort's preparation ticket.
                typed += ":sourceRampWeight=\(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID)):model=\(modelResourceID)"
            }
            if material.sourceFourImagePBR != nil {
                let resolved = preparedSourceFourImagePBR[material.id]
                typed += ":sourceFourImagePBR=\((try? resolved?.variantIdentity(modelResourceID: modelResourceID)) ?? "invalid")"
            }
            if material.id == RangeGrassTeeLiveAuthority.materialID {
                let join = RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics.map {
                    "\($0.interpolation.rawValue):clamp=\($0.clamp):steps=\($0.steps)"
                } ?? "pending"
                typed += ":grassTeeLive=source=\(RangeGrassTeeLiveAuthority.sourceMasterSHA256):capture=\(RangeGrassTeeLiveAuthority.sourceCaptureSHA256):mesh=\(RangeGrassTeeLiveAuthority.meshbinSHA256):owner=\(RangeGrassTeeLiveAuthority.ownerInstanceID):frame=native-q-inverse-v1:join=\(join)"
            }
            for key in RangeCanonicalWire.utf8Sorted(Array(material.mapResourceIDs.keys)) {
                if let id = material.mapResourceIDs[key], let resource = resourcesByID[id], resource.textureDecode != nil || resource.suppliedTextureMips != nil || resource.sourceRampWeightMips != nil {
                    typed += ":\(key):decode=\((try? RangeTextureDecodeContract.contentKey(for: resource).canonicalDigest) ?? "invalid")"
                }
            }
            return "\(slot)=\(materialID):mode=\(material.mode.rawValue):recipe=\(material.shaderRecipeID ?? ""):\(material.shaderContractID ?? ""):maps=\(maps):coords=\(coordinates):scalar=\(material.scalarParameters):slots=\(material.slotBindings):\(floor):\(liveFloor):\(grass)\(randomInvariant)\(typed)"
        }.joined(separator: "|")
    }
}

/// Shared production composition point: a memo hit supplies only the pure
/// base and this method applies the current source-default authority fence.
/// Dynamic forest/normal/prelight suffixes remain in the loader after this
/// boundary, exactly as they were before memoization.
public enum Native29MaterialBindingSignatureComposition {
    public static func applyCurrentAuthorityFence(
        baseSignature: String,
        bindings: [String: String],
        preparedAuthorityIdentity: String?) -> String {
#if DEBUG
        return Native29SourceDefaultDiagnosticSignatureFence.apply(
            baseSignature: baseSignature,
            bindingsAreEmpty: bindings.isEmpty,
            preparedAuthorityIdentity: preparedAuthorityIdentity)
#else
        return baseSignature
#endif
    }
}

/// Bounded memo for one loader's immutable base signatures. Keys encode the
/// complete model ID and binding dictionary as length-prefixed UTF-8 bytes;
/// no digest-only or partial key can alias a distinct tuple.
public struct Native29MaterialBindingSignatureMemo {
    public static let maximumEntries = 4_096
    public static let maximumEntryBytes = 128 * 1_024
    public static let maximumAggregateBytes = 8 * 1_024 * 1_024

    public struct Stats: Equatable, Sendable {
        public let hits: Int
        public let misses: Int
        public let bypasses: Int
        public let entryCount: Int
        public let retainedBytes: Int
    }

    private let context: Native29MaterialBindingSignatureContext
    private var entries: [Data: String] = [:]
    private var retainedBytes = 0
    private var hitCount = 0
    private var missCount = 0
    private var bypassCount = 0

    public init(context: Native29MaterialBindingSignatureContext) {
        self.context = context
    }

    public var stats: Stats {
        Stats(hits: hitCount,
              misses: missCount,
              bypasses: bypassCount,
              entryCount: entries.count,
              retainedBytes: retainedBytes)
    }

    public mutating func baseSignature(bindings: [String: String], modelResourceID: String) -> String {
        let key = Self.keyBytes(bindings: bindings, modelResourceID: modelResourceID)
        if let cached = entries[key] {
            hitCount += 1
            return cached
        }

        let signature = context.uncachedBaseSignature(bindings: bindings, modelResourceID: modelResourceID)
        missCount += 1
        let retained = key.count + signature.utf8.count
        guard retained <= Self.maximumEntryBytes,
              entries.count < Self.maximumEntries,
              retainedBytes <= Self.maximumAggregateBytes - retained else {
            bypassCount += 1
            return signature
        }
        entries[key] = signature
        retainedBytes += retained
        return signature
    }

    private static func keyBytes(bindings: [String: String], modelResourceID: String) -> Data {
        var data = Data()
        appendLengthPrefixed(modelResourceID, to: &data)
        let keys = RangeCanonicalWire.utf8Sorted(Array(bindings.keys))
        appendUInt64(UInt64(keys.count), to: &data)
        for key in keys {
            appendLengthPrefixed(key, to: &data)
            appendLengthPrefixed(bindings[key] ?? "", to: &data)
        }
        return data
    }

    private static func appendLengthPrefixed(_ value: String, to data: inout Data) {
        let bytes = Array(value.utf8)
        appendUInt64(UInt64(bytes.count), to: &data)
        data.append(contentsOf: bytes)
    }

    private static func appendUInt64(_ value: UInt64, to data: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }
}
