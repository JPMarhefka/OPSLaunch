// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Pure selection policy for the shipped live-floor numeric transport.
///
/// The constants shader is the ordinary route only when a floor material has
/// no forest receiver request. A requested field/profile remains on the
/// existing typed/resource ABI, including the not-ready state. Grass_Tee is a
/// separately authenticated consumer and always uses the constants route
/// after its source/frame/resource admission.
public enum Native29FloorNumericTransportPolicy {
    public static let constantsShaderIdentity = "opsLaunchRangeFloorLive3DConstants"
    public static let typedShaderIdentity = "opsLaunchRangeFloorLive3D"

    /// Uses the same request predicate as the runtime constructor. Presence of
    /// any authored field handle is a request even when the resource is not
    /// resident yet; a profile override is likewise a request by itself.
    public static func forestShadowRequested(
        profileOverride: Bool,
        fieldResourceID: String?,
        maskResourceID: String?,
        packedResourceID: String?
    ) -> Bool {
        profileOverride || fieldResourceID != nil || maskResourceID != nil || packedResourceID != nil
    }

    public static func shaderIdentity(
        isGrassTee: Bool = false,
        forestShadowProfileOverride: Bool = false,
        forestShadowFieldResourceID: String? = nil,
        forestShadowMaskResourceID: String? = nil,
        forestShadowPackedResourceID: String? = nil
    ) -> String {
        if isGrassTee {
            return constantsShaderIdentity
        }
        return forestShadowRequested(
            profileOverride: forestShadowProfileOverride,
            fieldResourceID: forestShadowFieldResourceID,
            maskResourceID: forestShadowMaskResourceID,
            packedResourceID: forestShadowPackedResourceID)
            ? typedShaderIdentity
            : constantsShaderIdentity
    }

    /// Retains only geometry-proven material slots. A nil proof deliberately
    /// preserves the complete authored binding so unknown resources are not
    /// silently filtered from legacy paths.
    public static func usedBindings(
        _ bindings: [String: String],
        usedSlots: Set<String>?
    ) -> [String: String] {
        guard let usedSlots else { return bindings }
        return bindings.filter { usedSlots.contains($0.key) }
    }

    /// Resolves the actual normal transport identity for each proven-used
    /// floor/Tee slot. This is shared by the loader's variant store and the
    /// detached lookup resolver; callers supply the exact per-call profile
    /// override set used by the material factory.
    public static func shaderIdentities(
        bindings: [String: String],
        materialsByID: [String: RangeBakedMaterial],
        usedSlots: Set<String>?,
        forestShadowProfileOverrideMaterialIDs: Set<String> = []
    ) -> [String: String] {
        let used = usedBindings(bindings, usedSlots: usedSlots)
        var result: [String: String] = [:]
        for slot in used.keys.sorted() {
            guard let materialID = used[slot], let material = materialsByID[materialID] else { continue }
            if let floorLive = material.floorLive {
                result[slot] = shaderIdentity(
                    forestShadowProfileOverride: forestShadowProfileOverrideMaterialIDs.contains(material.id),
                    forestShadowFieldResourceID: floorLive.forestShadowFieldResourceID,
                    forestShadowMaskResourceID: floorLive.forestShadowMaskResourceID,
                    forestShadowPackedResourceID: floorLive.forestShadowPackedResourceID)
            } else if material.id == RangeGrassTeeLiveAuthority.materialID {
                result[slot] = shaderIdentity(isGrassTee: true)
            }
        }
        return result
    }

    /// Adds the actual shader chosen for each used floor/Tee slot to a cache
    /// signature. The slot prefix keeps normal constants, typed forest, and
    /// diagnostic variants distinct without changing other material families.
    public static func variantKey(
        baseSignature: String,
        shaderIdentityBySlot: [String: String]
    ) -> String {
        guard !shaderIdentityBySlot.isEmpty else { return baseSignature }
        let components = shaderIdentityBySlot.keys.sorted().map { slot in
            "\(slot)=\(shaderIdentityBySlot[slot] ?? "unknown")"
        }.joined(separator: ",")
        return "\(baseSignature)|floorNormalShader=\(components)"
    }
}
