// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Pure admission policy for imported texture aliases on frame-only UV0
/// carriers.  The implementation is intentionally small so the production
/// guard and its focused tests share exactly one decision seam.
public enum RangeAuxiliaryUVTextureLookupPolicy {
    public static let floorLiveRecipeID = "range.floor.source-live-3d-v1"
    public static let floorLiveSourceCoordinateEncoding = "native-world-xyz-from-world-position-v1"
    public static let floorLiveProgramCoordinateSource = "native-world-xyz-from-world-position"
    public static let floorLiveProgramTextureSource = "source-object-point-mapping"
    public static let floorLiveProgramNormalSource = "active-FineRelief-height-bump"
    public static let bunkerSourceMaterialName = "Bunker_Sand"
    public static let bunkerProgram = [
        "familyKind": "bunker",
        "coordinateSource": "native-world-xyz-from-world-position",
        "textureSource": "source-object-point-mapping",
        "normalSource": "active-Bunker_Bump-normalgl-heightmix-v1",
        "heightTransport": "standard-emissive-texture-slot-cleared-after-sampling-v1"
    ]
    public static let pocketBeachSourceMaterialName = "Coast_PocketBeach_PBR"
    public static let pocketBeachProgram = [
        "familyKind": "pocketBeach",
        "coordinateSource": "native-world-xyz-from-world-position",
        "textureSource": "source-object-point-mapping",
        "normalSource": "active-Bunker_Bump-normalgl-heightmix-v1",
        "heightTransport": "standard-emissive-texture-slot-cleared-after-sampling-v1"
    ]
    public static let bunkerUVContract = [
        "activeUVPerOwner": "preserve-captured-owner-UV",
        "generatedFrameByResource": "captured-owner-native-bounds-v1",
        "generatedBoundsEncoding": "[minX,minY,minZ,maxX,maxY,maxZ] Native object data bounds; normalize Generated then mapping.scale",
        "imageOrigin": "source-image-native",
        "normalTransport": "active-NormalGL-through-imported-UV0-TBN-plus-Displacement-Rake-HeightMix-Bump-v1;emissive-texture-height-transport;mac-metal-pending",
        "tangentUV": "active-source-tangent-frame",
        "textureSpace": "source-object-point"
    ]
    public static let floorLiveUVContract = [
        "activeUVPerOwner": "preserve-captured-owner-UV",
        "imageOrigin": "source-image-native",
        "tangentUV": "active-source-tangent-frame",
        "textureSpace": "source-object-point"
    ]

    /// Connected coastal rock keeps the ordinary rock image roles but changes
    /// the coordinate consumer to the typed native-world source-position
    /// closure.  The normal slot carries the height signal for this shader;
    /// there is no independent imported normal consumer.
    public static let floorFieldSourceMaterialName = "Grass_Tee"
    public static let floorFieldSourceCoordinateEncoding = "native-object-xy-from-model-position-v1"
    public static let floorFieldFormula = "micro=scanRange(luma(microColor))*((1-aoStrength)+aoStrength*microAO);macro=worldPalette*((1-mowingStrength)+mowingStrength*mowingTone);baseColor=micro*macro"

    private static let connectedRockMapAliases: Set<String> = [
        "baseColorResourceID", "roughnessResourceID", "normalResourceID", "heightResourceID"
    ]
    private static let floorFieldMapAliases: Set<String> = [
        "baseColorResourceID", "roughness", "roughnessResourceID",
        "floorMicroColor", "floorMicroAO", "floorHeight", "floorWorldPalette", "floorMowingTone",
        "forestShadowField", "forestShadowFieldResourceID", "forestShadowMask", "forestShadowMaskResourceID",
        "forestShadowPacked", "forestShadowPackedResourceID"
    ]

    public static let importedTextureAliases: Set<String> = [
        "baseColor", "baseColorResourceID", "normal", "normalResourceID",
        "metallic", "metallicResourceID", "Metallic", "roughness",
        "roughnessResourceID", "opacity", "opacityResourceID", "emission",
        "emissive", "emissionResourceID", "specular", "specularResourceID"
    ]

    /// These are the only aliases that the source-coordinate floor factory can
    /// own. Each alias still has to resolve to the exact typed image role
    /// below; a name or family string alone never grants access. Bunker and
    /// pocketBeach manifests retain the generic resource-ID aliases emitted
    /// by the imported PBR record in addition to the typed floorLive aliases.
    private static let floorLiveRoleByAlias: [String: String] = [
        "baseColor": "baseColor",
        "baseColorResourceID": "baseColor",
        "floorLiveBaseColor": "baseColor",
        "normal": "normal",
        "normalResourceID": "normal",
        "floorLiveNormal": "normal",
        "roughness": "roughness",
        "roughnessResourceID": "roughness",
        "floorLiveRoughness": "roughness",
        "floorLiveHeight": "height",
        "floorLiveAmbientOcclusion": "ambientOcclusion"
    ]

    /// The production dispatcher has several typed constructors ahead of
    /// floorLive (and a floorField fallback after it). A valid floorLive
    /// binding is not sufficient when one of those selectors is also present:
    /// the guard would authorize aliases for a different constructor.
    /// `sourceMaterialRandomInvariant`, shader provenance and slot metadata
    /// are identity/provenance fields and intentionally do not select a
    /// competing material constructor.
    private static func hasConflictingTypedConsumer(_ material: RangeBakedMaterial) -> Bool {
        material.grassField != nil ||
        material.floorField != nil ||
        material.sourceFloor != nil ||
        material.sourceRampWeight != nil ||
        material.sourceBunker != nil ||
        material.mulchLinearDiagnostic != nil ||
        material.sourceFourImagePBR != nil ||
        material.sourceNormalMap != nil ||
        material.sourceImageGrade != nil ||
        material.sourceCoordinateContract != nil
        || material.sourceGeneratedConstantBump != nil
    }

    private static func allowsConnectedRock(_ material: RangeBakedMaterial) -> Bool {
        guard material.mode == .pbr,
              material.shaderRecipeID == RangeBakedTreeLeafRecipe.coastalRockGradeV1,
              material.shaderContractID == RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1,
              material.floorLive == nil,
              !hasConflictingTypedConsumer(material),
              Set(material.mapResourceIDs.keys) == connectedRockMapAliases,
              let base = material.mapResourceIDs["baseColorResourceID"], !base.isEmpty,
              let roughness = material.mapResourceIDs["roughnessResourceID"], !roughness.isEmpty,
              let normal = material.mapResourceIDs["normalResourceID"], !normal.isEmpty,
              let height = material.mapResourceIDs["heightResourceID"], !height.isEmpty else {
            return false
        }
        // The connected-rock constructor binds the normal slot as its typed
        // scalar bump carrier. Requiring identity prevents an unproved second
        // image consumer from being silently ignored by that constructor.
        return normal == height
    }

    private static func allowsFloorField(_ material: RangeBakedMaterial,
                                         binding: RangeBakedFloorMaterialBinding) -> Bool {
        guard material.mode == .pbr,
              material.shaderRecipeID == nil,
              material.shaderContractID == nil,
              material.floorLive == nil,
              material.grassField == nil,
              material.sourceFloor == nil,
              material.sourceRampWeight == nil,
              material.sourceBunker == nil,
              material.mulchLinearDiagnostic == nil,
              material.sourceFourImagePBR == nil,
              material.sourceNormalMap == nil,
              material.sourceImageGrade == nil,
              material.sourceCoordinateContract == nil,
              material.sourceGeneratedConstantBump == nil,
              binding.isValid,
              binding.sourceMaterialName == floorFieldSourceMaterialName,
              binding.sourceCoordinateEncoding == floorFieldSourceCoordinateEncoding,
              binding.formula == floorFieldFormula,
              Set(material.mapResourceIDs.keys).isSubset(of: floorFieldMapAliases),
              let baseColor = material.mapResourceIDs["baseColorResourceID"], !baseColor.isEmpty,
              let roughness = material.mapResourceIDs["roughnessResourceID"], !roughness.isEmpty,
              material.mapResourceIDs["roughness"] == nil,
              material.mapResourceIDs["floorMicroColor"] == binding.microColorResourceID,
              material.mapResourceIDs["floorMicroAO"] == binding.microAOResourceID,
              material.mapResourceIDs["floorHeight"] == binding.heightResourceID,
              material.mapResourceIDs["floorWorldPalette"] == binding.macroWorldPaletteResourceID,
              material.mapResourceIDs["floorMowingTone"] == binding.macroMowingToneResourceID else {
            return false
        }
        // The generic base-color alias is overwritten by the typed floor
        // constructor before sampling, so it is intentionally not required to
        // equal microColor. Roughness is sampled by the same object-position
        // source coordinate and is the only generic scalar image permitted.
        let forestAliasGroups = [
            ["forestShadowField", "forestShadowFieldResourceID"],
            ["forestShadowMask", "forestShadowMaskResourceID"],
            ["forestShadowPacked", "forestShadowPackedResourceID"]
        ]
        return forestAliasGroups.allSatisfy { aliases in
            let values = aliases.compactMap { material.mapResourceIDs[$0] }
            return values.count <= 1 && values.allSatisfy { !$0.isEmpty }
        }
    }

    public static func allows(textureLookupAllowed: Bool,
                              material: RangeBakedMaterial,
                              modelResourceID: String? = nil,
                              manifest: RangeBakedAssetManifest? = nil,
                              teeJoinSemantics: RangeGrassTeeJoinSemantics? = RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics) -> Bool {
        // Grass_Tee has a dedicated source-coordinate consumer. Validate its
        // complete source/frame/resource closure before the ordinary imported
        // alias policy, even when a caller reports texture lookup as allowed.
        // This prevents a cache or permissive UV path from substituting a
        // generic PBR material for the selected source route.
        if material.id == RangeGrassTeeLiveAuthority.materialID {
            guard let manifest, let modelResourceID else { return false }
            return RangeGrassTeeLiveAuthority.isAdmissible(
                material: material,
                modelResourceID: modelResourceID,
                manifest: manifest,
                teeJoinSemantics: teeJoinSemantics)
        }
        if textureLookupAllowed { return true }
        let importedAliases = material.mapResourceIDs.keys.filter { importedTextureAliases.contains($0) }
        // Preserve the legacy decision for custom-only records. Typed
        // floorField records are excluded so malformed typed rows cannot
        // bypass their role/coordinate checks merely by omitting generic
        // imported aliases.
        if importedAliases.isEmpty,
           material.floorField == nil,
           material.floorLive?.program["familyKind"] != "bunker",
           material.floorLive?.program["familyKind"] != "pocketBeach" {
            return true
        }

        // These typed source-position consumers are independent of floorLive.
        // Select them before the generic floorLive validation so ordinary rock
        // and unproved floor records remain fail-closed.
        if material.shaderRecipeID == RangeBakedTreeLeafRecipe.coastalRockGradeV1 ||
            material.shaderContractID == RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1 {
            return allowsConnectedRock(material)
        }
        if let floorField = material.floorField {
            return allowsFloorField(material, binding: floorField)
        }

        guard material.mode == .pbr,
              let binding = material.floorLive,
              binding.isValid,
              !hasConflictingTypedConsumer(material),
              // floorLive's recipe is carried by the typed binding. The
              // app's top-level recipe dispatcher has no floorLive recipe
              // branch, so any top-level recipe would bypass this factory.
              material.shaderRecipeID == nil,
              material.shaderContractID == nil,
              binding.recipeID == floorLiveRecipeID,
              binding.sourceCoordinateEncoding == floorLiveSourceCoordinateEncoding,
              binding.program["coordinateSource"] == floorLiveProgramCoordinateSource,
              binding.program["textureSource"] == floorLiveProgramTextureSource,
              (try? RangeLiveFloorMaterialPreparation(
                  binding: binding,
                  generatedBoundsNative: modelResourceID.flatMap { binding.generatedBoundsNativeByResourceID?[$0] })) != nil else {
            return false
        }

        if binding.program["familyKind"] == "turf" {
            return binding.program["normalSource"] == floorLiveProgramNormalSource &&
                binding.uvContract == floorLiveUVContract &&
                material.mapResourceIDs.allSatisfy { alias, resourceID in
                    guard let role = floorLiveRoleByAlias[alias] else {
                        // Preserve the existing turf receiver aliases (for
                        // example forestShadowPackedResourceID), which are
                        // validated by their own typed consumer. Only the
                        // ordinary imported image aliases are owned here.
                        return !importedTextureAliases.contains(alias)
                    }
                    return binding.imageResourceIDs[role] == resourceID
                }
        }
        let expectedProgram: [String: String]
        let expectedSourceMaterialName: String
        switch binding.program["familyKind"] {
        case "bunker":
            expectedProgram = bunkerProgram
            expectedSourceMaterialName = bunkerSourceMaterialName
        case "pocketBeach":
            expectedProgram = pocketBeachProgram
            expectedSourceMaterialName = pocketBeachSourceMaterialName
        default:
            return false
        }
        guard binding.program == expectedProgram,
              binding.sourceMaterialName == expectedSourceMaterialName,
              binding.uvContract == bunkerUVContract,
              let modelResourceID,
              binding.generatedBoundsNativeByResourceID?[modelResourceID] != nil else {
            return false
        }
        let requiredTypedAliases = [
            "floorLiveBaseColor", "floorLiveNormal", "floorLiveRoughness",
            "floorLiveHeight", "floorLiveAmbientOcclusion"
        ]
        guard requiredTypedAliases.allSatisfy({ alias in
            guard let role = floorLiveRoleByAlias[alias],
                  let resourceID = material.mapResourceIDs[alias] else { return false }
            return binding.imageResourceIDs[role] == resourceID
        }) else { return false }
        guard material.mapResourceIDs.allSatisfy({ alias, resourceID in
            guard let role = floorLiveRoleByAlias[alias] else { return false }
            return binding.imageResourceIDs[role] == resourceID
        }) else { return false }
        return true
    }
}
