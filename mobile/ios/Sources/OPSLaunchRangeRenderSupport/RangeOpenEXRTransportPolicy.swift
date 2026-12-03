// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The transport selected for an authenticated EXR texture.  The semantic
/// importer remains the default.  Raw XYZ is deliberately a narrow contract:
/// it is only valid when every manifest normal consumer is one of the
/// source-qualified custom shaders whose normal slot is sampled as authored
/// XYZ and passed through `unpack_normal`.
public enum RangeOpenEXRTextureTransportPolicy: String, Codable, Equatable, Hashable, Sendable {
    case semanticImportV1 = "semantic-import-v1"
    case rawXYZCustomNormalV1 = "raw-xyz-custom-normal-v1"
    case rawScalarV1 = "raw-scalar-v1"
    /// Source-preserving scalar transport whose native texture has only the
    /// authored red element per pixel. This is deliberately distinct from the
    /// older RGBA scalar transport so cache/content identities cannot alias.
    case rawRedScalarV1 = "raw-red-scalar-v1"
    case managedLinearRec709ColorV1 = "managed-linear-rec709-color-v1"

    /// Versioned separately from the enum case so cache/content identities
    /// cannot reuse the earlier FLOAT-only custom-normal transport after HALF
    /// normals join the source-preserving native path.
    public static let policyVersion = "openexr-transport-policy-v2"

    public var identity: String {
        "\(Self.policyVersion):\(rawValue)"
    }

    /// Returns the exact native RGBA storage family used by source-preserving
    /// numerical transports. Semantic image import deliberately returns nil.
    /// The factory validates the decoded EXR before selecting this format.
    public func nativeRGBAFormatName(pixelBytes: Int) -> String? {
        guard pixelBytes == 2 || pixelBytes == 4 else { return nil }
        switch self {
        case .rawXYZCustomNormalV1, .rawScalarV1:
            return pixelBytes == 2 ? "rgba16Float" : "rgba32Float"
        case .semanticImportV1, .managedLinearRec709ColorV1:
            return nil
        case .rawRedScalarV1:
            return nil
        }
    }

    /// Returns the native single-channel storage family for the authenticated
    /// red-scalar route. The source element width is retained exactly.
    public func nativeRedFormatName(pixelBytes: Int) -> String? {
        guard pixelBytes == 2 || pixelBytes == 4 else { return nil }
        guard self == .rawRedScalarV1 else { return nil }
        return pixelBytes == 2 ? "r16Float" : "r32Float"
    }

    /// Stable key/cost identity for native channel layout. Semantic import and
    /// all pre-existing policies intentionally retain their prior identity.
    public var nativeStorageIdentity: String {
        switch self {
        case .rawRedScalarV1: return "raw-red-scalar-r-only-v1"
        default: return "rgba-native-v1"
        }
    }
}

/// A manifest-derived decision with enough evidence for diagnostics and
/// focused contract tests.  The material IDs are source identities, not an
/// allowlist of texture hashes; aliases that share the same resource are
/// evaluated together.
public struct RangeOpenEXRTransportPolicyResolution: Equatable, Sendable {
    public let policy: RangeOpenEXRTextureTransportPolicy
    public let normalConsumerMaterialIDs: [String]
    public let scalarConsumerMaterialIDs: [String]
    public let unsupportedNormalConsumerMaterialIDs: [String]

    public var identity: String { policy.identity }

    public init(policy: RangeOpenEXRTextureTransportPolicy,
                normalConsumerMaterialIDs: [String] = [],
                scalarConsumerMaterialIDs: [String] = [],
                unsupportedNormalConsumerMaterialIDs: [String] = []) {
        self.policy = policy
        self.normalConsumerMaterialIDs = normalConsumerMaterialIDs
        self.scalarConsumerMaterialIDs = scalarConsumerMaterialIDs
        self.unsupportedNormalConsumerMaterialIDs = unsupportedNormalConsumerMaterialIDs
    }
}

/// Resolves the exact transport contract from the signed material table and
/// the same recipe/contract pairs used by the runtime material router.  This
/// intentionally has no resource-SHA cases: a future alias is safe only when
/// its complete set of consumers is still proven by the manifest contract.
public enum RangeOpenEXRTransportPolicyResolver {
    private enum ResourceReferenceRole: Hashable {
        case normal
        case scalar
        case color
        case other
    }

    private static let normalAliases: Set<String> = ["normal", "normalresourceid"]
    private static let scalarAliases: Set<String> = [
        "scalar", "scalarresourceid", "roughness", "roughnessresourceid",
        "metallic", "metallicresourceid", "opacity", "opacityresourceid",
        "emission", "emissive", "emissionresourceid", "ambientocclusion",
        "ambientocclusionresourceid", "height", "heightresourceid",
        "floormicroao", "floorheight"
    ]
    /// Only these ordinary PBR slots are proven to consume the red component
    /// as a scalar. Emission and all typed/custom routes remain on the old
    /// RGBA transport even when their manifest role is numerically labelled.
    private static let redScalarAliases: Set<String> = [
        "roughness", "roughnessresourceid"
    ]
    private static let colorAliases: Set<String> = [
        "basecolor", "basecolorresourceid", "color", "colorresourceid",
        "floormicrocolor"
    ]

    /// Manifest EXR rows use `linear-non-color` for scene-linear numerical
    /// payloads, while older encoded-image rows use `Non-Color`.  Both are
    /// explicit no-transfer contracts; treating only the legacy spelling as
    /// numerical would route authenticated EXR scalar/normal data through the
    /// image importer and can change its native channel layout.
    public static func isNonColor(_ colorSpace: String?) -> Bool {
        guard let colorSpace else { return false }
        let normalized = colorSpace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "non-color" || normalized == "linear-non-color"
    }

    public static func resolve(
        resource: RangeBakedResource,
        materials: [RangeBakedMaterial]
    ) -> RangeOpenEXRTransportPolicyResolution {
        guard resource.kind == .texture,
              URL(fileURLWithPath: resource.path).pathExtension.lowercased() == "exr" else {
            return RangeOpenEXRTransportPolicyResolution(policy: .semanticImportV1)
        }

        // Build the complete signed consumer closure first. A resource may be
        // aliased by different roles in one material or across materials; a
        // same-role subset is not sufficient evidence for a lossless special
        // transport. Unknown keys are retained as `.other` and force the
        // semantic importer/fail-closed path.
        let consumers = materials.compactMap { material -> (RangeBakedMaterial, Set<ResourceReferenceRole>)? in
            let roles = referenceRoles(material: material, resourceID: resource.id)
            return roles.isEmpty ? nil : (material, roles)
        }
        let scalarConsumers = consumers.filter { $0.1 == [.scalar] }.map(\.0)
        let colorConsumers = consumers.filter { $0.1 == [.color] }.map(\.0)

        let semantic = RangeTextureDecodeContract.canonicalSemantic(resource.semantic ?? "")
        let colorSpace = resource.colorSpace?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if semantic == "normal" && Self.isNonColor(colorSpace) {
            return resolveNormal(resource: resource,
                                 consumers: consumers.map { $0.0 },
                                 rolesByMaterial: Dictionary(uniqueKeysWithValues: consumers.map { ($0.0.id, $0.1) }))
        }
        if Self.isNonColor(colorSpace),
           ["scalar", "roughness", "metallic", "opacity", "emission", "ambientOcclusion", "height"].contains(semantic),
           !consumers.isEmpty,
           scalarConsumers.count == consumers.count,
           scalarConsumers.allSatisfy(isValidatedScalarConsumer),
           scalarConsumers.allSatisfy({ isValidatedRedScalarConsumer($0, resourceID: resource.id) }) {
            return RangeOpenEXRTransportPolicyResolution(
                policy: .rawRedScalarV1,
                scalarConsumerMaterialIDs: consumers.map { $0.0.id }.sorted())
        }
        if Self.isNonColor(colorSpace),
           ["scalar", "roughness", "metallic", "opacity", "emission", "ambientOcclusion", "height"].contains(semantic),
           !consumers.isEmpty,
           scalarConsumers.count == consumers.count,
           scalarConsumers.allSatisfy(isValidatedScalarConsumer) {
            return RangeOpenEXRTransportPolicyResolution(
                policy: .rawScalarV1,
                scalarConsumerMaterialIDs: consumers.map { $0.0.id }.sorted())
        }
        if ["baseColor", "color"].contains(semantic),
           colorSpace == "srgb",
           !consumers.isEmpty,
           colorConsumers.count == consumers.count,
           colorConsumers.allSatisfy(isValidatedColorConsumer) {
            return RangeOpenEXRTransportPolicyResolution(
                policy: .managedLinearRec709ColorV1,
                normalConsumerMaterialIDs: consumers.map { $0.0.id }.sorted())
        }
        return RangeOpenEXRTransportPolicyResolution(policy: .semanticImportV1)
    }

    private static func resolveNormal(
        resource: RangeBakedResource,
        consumers: [RangeBakedMaterial],
        rolesByMaterial: [String: Set<ResourceReferenceRole>]
    ) -> RangeOpenEXRTransportPolicyResolution {
        let consumerIDs = consumers.map(\.id).sorted()
        guard !consumers.isEmpty else {
            return RangeOpenEXRTransportPolicyResolution(
                policy: .semanticImportV1,
                normalConsumerMaterialIDs: [])
        }

        let unsupported = consumers
            .filter {
                let roles = rolesByMaterial[$0.id] ?? [.other]
                return roles != [.normal] || !isValidatedCustomNormalConsumer($0)
            }
            .map(\.id)
            .sorted()
        guard unsupported.isEmpty else {
            // Mixed, ordinary-PBR, absent, or unknown routing remains on the
            // normal semantic path.  The factory will fail closed if that
            // path cannot preserve the decoded FLOAT contract.
            return RangeOpenEXRTransportPolicyResolution(
                policy: .semanticImportV1,
                normalConsumerMaterialIDs: consumerIDs,
                unsupportedNormalConsumerMaterialIDs: unsupported)
        }

        return RangeOpenEXRTransportPolicyResolution(
            policy: .rawXYZCustomNormalV1,
            normalConsumerMaterialIDs: consumerIDs)
    }

    private static func referenceRoles(
        material: RangeBakedMaterial,
        resourceID: String
    ) -> Set<ResourceReferenceRole> {
        var roles = Set<ResourceReferenceRole>()
        for (key, value) in material.mapResourceIDs where value == resourceID {
            roles.insert(role(for: key))
        }
        if let liveFloor = material.floorLive {
            for (key, value) in liveFloor.imageResourceIDs where value == resourceID {
                roles.insert(role(for: key))
            }
            for id in [liveFloor.forestShadowFieldResourceID,
                       liveFloor.forestShadowMaskResourceID,
                       liveFloor.forestShadowPackedResourceID].compactMap({ $0 }) where id == resourceID {
                roles.insert(.other)
            }
        }
        if let floor = material.floorField {
            let typedRoles: [(String, ResourceReferenceRole)] = [
                (floor.microColorResourceID, .color),
                (floor.microAOResourceID, .scalar),
                (floor.heightResourceID, .scalar),
                (floor.macroWorldPaletteResourceID, .other),
                (floor.macroMowingToneResourceID, .other),
                (floor.compatibilityTextureResourceID ?? "", .other),
                (floor.forestShadowFieldResourceID ?? "", .other),
                (floor.forestShadowMaskResourceID ?? "", .other),
                (floor.forestShadowPackedResourceID ?? "", .other)
            ]
            for (id, typedRole) in typedRoles where !id.isEmpty && id == resourceID {
                roles.insert(typedRole)
            }
        }
        if let grass = material.grassField, grass.fieldResourceID == resourceID {
            roles.insert(.other)
        }
        // Slot bindings are part of the signed material/router closure just
        // like mapResourceIDs.  In particular, a typed color/normal alias for
        // the same resource must prevent a one-channel scalar transport.
        for (key, value) in material.slotBindings where value == resourceID {
            roles.insert(role(for: key))
        }
        // Keep the policy closure aligned with the residency/material
        // constructor helper. This catches effective forest IDs and future
        // typed fields that are not represented by a map alias above; such a
        // reference is deliberately unknown rather than silently specialized.
        if rangeConsumedResourceIDs(for: material).contains(resourceID), roles.isEmpty {
            roles.insert(.other)
        }
        return roles
    }

    private static func role(for key: String) -> ResourceReferenceRole {
        let normalized = key.lowercased()
        if normalAliases.contains(normalized) { return .normal }
        if scalarAliases.contains(normalized) { return .scalar }
        if colorAliases.contains(normalized) { return .color }
        return .other
    }

    public static func isValidatedScalarConsumer(_ material: RangeBakedMaterial) -> Bool {
        guard material.mode == .pbr || material.mode == .unlit else { return false }
        // Numeric R-only consumers are source-qualified by their explicit
        // texture role. The runtime shader samples the red channel and does
        // not rely on an image color transfer.
        let scalarKeys = Set(material.mapResourceIDs.keys).intersection([
            "scalar", "scalarResourceID", "roughness", "roughnessResourceID",
            "metallic", "metallicResourceID", "opacity", "opacityResourceID",
            "emission", "emissive", "emissionResourceID", "ambientOcclusion",
            "ambientOcclusionResourceID", "height", "heightResourceID"
        ])
        // Keep the legacy validator's map-only behavior unchanged. The new
        // slotBindings closure is consulted by isValidatedRedScalarConsumer
        // to reject mixed/typed red routes, but a slot-only legacy material
        // must not be promoted from semantic import to raw RGBA transport.
        return !scalarKeys.isEmpty || material.floorLive != nil
    }

    private static func isValidatedRedScalarConsumer(
        _ material: RangeBakedMaterial,
        resourceID: String
    ) -> Bool {
        guard material.mode == .pbr || material.mode == .unlit,
              isValidatedRedScalarRecipe(material),
              material.floorLive == nil,
              material.floorField == nil,
              material.grassField == nil,
              material.sourceRoleContract == nil,
              material.sourceImageGrade == nil,
              material.sourceGeneratedConstantBump == nil,
              material.sourceNormalMap == nil,
              material.sourceFourImagePBR == nil,
              material.mulchLinearDiagnostic == nil,
              material.sourceBunker == nil,
              material.sourceRampWeight == nil,
              material.sourceFloor == nil else { return false }

        let referencedKeys = material.mapResourceIDs.compactMap { key, value in
            value == resourceID ? key.lowercased() : nil
        }
        guard !referencedKeys.isEmpty,
              referencedKeys.allSatisfy(redScalarAliases.contains) else { return false }

        // SlotBindings are an additional router input. If the same texture is
        // reachable through one, its consumer must be a proven R-only slot as
        // well; unknown aliases fail closed instead of relying on the map.
        let routedKeys = material.slotBindings.compactMap { key, value in
            value == resourceID ? key.lowercased() : nil
        }
        return routedKeys.allSatisfy(redScalarAliases.contains)
    }

    private static func isValidatedRedScalarRecipe(_ material: RangeBakedMaterial) -> Bool {
        guard let recipe = material.shaderRecipeID,
              let contract = material.shaderContractID else { return false }
        switch (recipe, contract) {
        case (RangeBakedTreeLeafRecipe.nestedFoliageV1,
              RangeBakedTreeLeafRecipe.nestedFoliageContractV1),
             (RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              RangeBakedTreeLeafRecipe.coastalRockGradeContractV1),
             (RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1),
             (RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              RangeBakedTreeLeafRecipe.coastalWeatheredRockContactContractV1):
            return true
        default:
            return false
        }
    }

    public static func isValidatedColorConsumer(_ material: RangeBakedMaterial) -> Bool {
        guard material.mode == .pbr else { return false }
        return material.mapResourceIDs.contains { key, _ in
            ["baseColor", "baseColorResourceID", "color", "colorResourceID"].contains(key)
        } || material.floorLive?.imageResourceIDs["baseColor"] != nil
    }

    /// These are exactly the source-qualified material routes whose Metal
    /// surface shaders sample `textures.normal().rgb`, call
    /// `realitykit::unpack_normal`, and write the resulting XYZ through
    /// `set_normal`. Other recipes may bind a normal slot, but are not proven
    /// to consume raw authored XYZ and therefore cannot opt in.
    public static func isValidatedCustomNormalConsumer(_ material: RangeBakedMaterial) -> Bool {
        guard material.mode == .pbr else { return false }
        guard let recipe = material.shaderRecipeID,
              let contract = material.shaderContractID else { return false }
        switch (recipe, contract) {
        case (RangeBakedTreeLeafRecipe.nestedFoliageV1,
              RangeBakedTreeLeafRecipe.nestedFoliageContractV1):
            return true
        case (RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              RangeBakedTreeLeafRecipe.coastalRockGradeContractV1),
             (RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1),
             (RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              RangeBakedTreeLeafRecipe.coastalWeatheredRockContactContractV1):
            return true
        default:
            return false
        }
    }
}
