import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeAuxiliaryUVTextureLookupPolicyTests: XCTestCase {
    private let imageIDs = [
        "baseColor": "floor-live-shared-98e09cd022a0c78f-baseColor",
        "normal": "floor-live-shared-29651c402551333d-normal",
        "roughness": "floor-live-shared-0b62cac2a0f003dc-roughness",
        "height": "floor-live-shared-dccbba3299a9b450-height",
        "ambientOcclusion": "floor-live-shared-d63940666ef3117a-ambientOcclusion"
    ]

    private func fixture(_ family: String) throws -> RangeBakedLiveFloorMaterialBinding {
        let url = try XCTUnwrap(Bundle.module.url(forResource: family, withExtension: "json", subdirectory: "LiveFloorFixtures"))
        return try JSONDecoder().decode(RangeBakedLiveFloorMaterialBinding.self, from: Data(contentsOf: url))
    }

    private func mutated(_ family: String,
                         _ change: (inout [String: Any]) -> Void) throws -> RangeBakedLiveFloorMaterialBinding {
        let data = try JSONEncoder().encode(fixture(family))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        change(&object)
        return try JSONDecoder().decode(
            RangeBakedLiveFloorMaterialBinding.self,
            from: JSONSerialization.data(withJSONObject: object))
    }

    private func aliases() -> [String: String] {
        [
            "baseColorResourceID": imageIDs["baseColor"]!,
            "floorLiveBaseColor": imageIDs["baseColor"]!,
            "floorLiveNormal": imageIDs["normal"]!,
            "floorLiveRoughness": imageIDs["roughness"]!,
            "floorLiveHeight": imageIDs["height"]!,
            "floorLiveAmbientOcclusion": imageIDs["ambientOcclusion"]!
        ]
    }

    private func bunkerAliases(_ binding: RangeBakedLiveFloorMaterialBinding) throws -> [String: String] {
        func id(_ role: String) throws -> String { try XCTUnwrap(binding.imageResourceIDs[role]) }
        return [
            "baseColorResourceID": try id("baseColor"),
            "floorLiveBaseColor": try id("baseColor"),
            "floorLiveNormal": try id("normal"),
            "floorLiveRoughness": try id("roughness"),
            "floorLiveHeight": try id("height"),
            "floorLiveAmbientOcclusion": try id("ambientOcclusion"),
            "roughnessResourceID": try id("roughness"),
            "normalResourceID": try id("normal")
        ]
    }

    private func material(family: String,
                          mapResourceIDs: [String: String]? = nil,
                          binding: RangeBakedLiveFloorMaterialBinding? = nil,
                          mode: RangeBakedMaterialMode = .pbr,
                          shaderRecipeID: String? = nil,
                          grassField: RangeBakedGrassMaterialBinding? = nil,
                          floorField: RangeBakedFloorMaterialBinding? = nil,
                          sourceCoordinateContract: String? = nil) throws -> RangeBakedMaterial {
        RangeBakedMaterial(
            id: "mat-grass-\(family)-test",
            mode: mode,
            mapResourceIDs: mapResourceIDs ?? aliases(),
            shaderRecipeID: shaderRecipeID,
            grassField: grassField,
            floorField: floorField,
            floorLive: try binding ?? fixture(family),
            sourceCoordinateContract: sourceCoordinateContract)
    }

    private func competingGrassField() -> RangeBakedGrassMaterialBinding {
        RangeBakedGrassMaterialBinding(
            fieldResourceID: "competing-grass-field",
            sourceMaterialName: "CompetingGrass",
            baseColorLinear: .zero,
            broadTone: [],
            rootToCut: [],
            daylightReflectanceLinear: .zero,
            leafNormalWeight: 0,
            rootNormalWeight: 0,
            sourceRootNormal: Vector3D(0, 1, 0),
            roughness: 0,
            specularIORLevel: 0,
            translucentMix: 0)
    }

    private func competingFloorField() -> RangeBakedFloorMaterialBinding {
        RangeBakedFloorMaterialBinding(
            sourceMaterialName: "CompetingFloor",
            microColorResourceID: "competing-micro-color",
            microAOResourceID: "competing-micro-ao",
            heightResourceID: "competing-height",
            macroWorldPaletteResourceID: "competing-palette",
            macroMowingToneResourceID: "competing-mowing",
            sourceCoordinateEncoding: "native-object-xy-from-model-position-v1",
            microMappingScale: TerrainPoint2D(1, 1),
            microRotationRadians: 0,
            fineScanScale: 1,
            macroMinimumSourceXY: TerrainPoint2D(0, 0),
            macroMaximumSourceXY: TerrainPoint2D(1, 1),
            scanFromMinimum: 0,
            scanFromMaximum: 1,
            scanToMinimum: 0,
            scanToMaximum: 1,
            scanInputClamp: true,
            roughnessFromMinimum: 0,
            roughnessFromMaximum: 1,
            roughnessToMinimum: 0,
            roughnessToMaximum: 1,
            roughnessInputClamp: true,
            heightFromMinimum: 0,
            heightFromMaximum: 1,
            heightToMinimum: 0,
            heightToMaximum: 1,
            heightInputClamp: true,
            mowingStrength: 0,
            ambientOcclusionStrength: 0,
            normalStrength: 1,
            bumpDistanceMeters: 0.1,
            sourceZCoverageMeters: 1)
    }

    private func connectedRockMaterial(
        mapResourceIDs: [String: String]? = nil,
        shaderContractID: String = RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1,
        floorField: RangeBakedFloorMaterialBinding? = nil) -> RangeBakedMaterial {
        RangeBakedMaterial(
            id: "mat-coast-connectedrock-test",
            mode: .pbr,
            mapResourceIDs: mapResourceIDs ?? [
                "baseColorResourceID": "rock-base",
                "roughnessResourceID": "rock-roughness",
                "normalResourceID": "rock-height",
                "heightResourceID": "rock-height"
            ],
            shaderRecipeID: RangeBakedTreeLeafRecipe.coastalRockGradeV1,
            shaderContractID: shaderContractID,
            floorField: floorField)
    }

    private func floorFieldBinding(
        schemaVersion: String = "pass29.floor-material.v1",
        sourceMaterialName: String = "Grass_Tee",
        sourceCoordinateEncoding: String = "native-object-xy-from-model-position-v1",
        formula: String = "micro=scanRange(luma(microColor))*((1-aoStrength)+aoStrength*microAO);macro=worldPalette*((1-mowingStrength)+mowingStrength*mowingTone);baseColor=micro*macro") -> RangeBakedFloorMaterialBinding {
        RangeBakedFloorMaterialBinding(
            schemaVersion: schemaVersion,
            sourceMaterialName: sourceMaterialName,
            microColorResourceID: "tee-micro",
            microAOResourceID: "tee-ao",
            heightResourceID: "tee-height",
            macroWorldPaletteResourceID: "tee-palette",
            macroMowingToneResourceID: "tee-mowing",
            sourceCoordinateEncoding: sourceCoordinateEncoding,
            microMappingScale: TerrainPoint2D(0.48, 0.48),
            microRotationRadians: 0.052359879,
            fineScanScale: 4,
            macroMinimumSourceXY: TerrainPoint2D(-28, -28),
            macroMaximumSourceXY: TerrainPoint2D(28, 28),
            scanFromMinimum: 0.11,
            scanFromMaximum: 0.30,
            scanToMinimum: 0.46,
            scanToMaximum: 1.34,
            scanInputClamp: true,
            roughnessFromMinimum: 0,
            roughnessFromMaximum: 1,
            roughnessToMinimum: 0.58,
            roughnessToMaximum: 0.75,
            roughnessInputClamp: true,
            heightFromMinimum: 0.1,
            heightFromMaximum: 0.45,
            heightToMinimum: 0,
            heightToMaximum: 1,
            heightInputClamp: true,
            mowingStrength: 0.1,
            ambientOcclusionStrength: 0.42,
            normalStrength: 0.55,
            bumpDistanceMeters: 0.0045,
            sourceZCoverageMeters: 0.0013,
            formula: formula)
    }

    private func floorFieldMaterial(
        mapResourceIDs: [String: String]? = nil,
        binding: RangeBakedFloorMaterialBinding? = nil) -> RangeBakedMaterial {
        let binding = binding ?? floorFieldBinding()
        return RangeBakedMaterial(
            id: "mat-grass-tee-test",
            mode: .pbr,
            mapResourceIDs: mapResourceIDs ?? [
                // The production factory overwrites this generic imported
                // base-color slot with the typed micro-color resource.
                "baseColorResourceID": "imported-base",
                "floorHeight": binding.heightResourceID,
                "floorMicroAO": binding.microAOResourceID,
                "floorMicroColor": binding.microColorResourceID,
                "floorMowingTone": binding.macroMowingToneResourceID,
                "floorWorldPalette": binding.macroWorldPaletteResourceID,
                "roughnessResourceID": "tee-roughness",
                // This receiver alias is consumed by its separately validated
                // forest path and is not a generic UV0 image alias.
                "forestShadowPackedResourceID": "forest-packed"
            ],
            floorField: binding)
    }

    func testGenuineRoughAndFairwayBindingsAllowTypedAliases() throws {
        for family in ["rough", "turf"] {
            let binding = try fixture(family)
            XCTAssertTrue(binding.isValid, family)
            XCTAssertTrue(
                RangeAuxiliaryUVTextureLookupPolicy.allows(
                    textureLookupAllowed: false,
                    material: try material(family: family)),
                family)
        }
    }

    func testCanonicalTurfReceiverAliasKeepsExistingAdmission() throws {
        var map = aliases()
        map["forestShadowPackedResourceID"] = "forest-shadow-packed-resource"
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", mapResourceIDs: map)))
    }

    func testCanonicalBunkerBindingAllowsOnlyWithItsCapturedModelBounds() throws {
        let binding = try fixture("bunker")
        let resourceID = "model-prototype-127b015a0354e97c"
        let material = try material(
            family: "bunker",
            mapResourceIDs: bunkerAliases(binding),
            binding: binding)
        XCTAssertTrue(binding.isValid)
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material,
            modelResourceID: resourceID))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material,
            modelResourceID: "model-prototype-not-captured"))
    }

    func testCanonicalPocketBeachBaseAndTierBindingsAllowOnlyWithTheirCapturedBounds() throws {
        let binding = try fixture("pocketBeach")
        let material = try material(
            family: "pocketBeach",
            mapResourceIDs: bunkerAliases(binding),
            binding: binding)
        let modelResourceIDs = [
            "model-prototype-9017115430ef2351",
            "model-prototype-b52371a87a728534"
        ]
        XCTAssertTrue(binding.isValid)
        for resourceID in modelResourceIDs {
            XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: material,
                modelResourceID: resourceID), resourceID)
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material,
            modelResourceID: "model-prototype-pocket-beach-not-captured"))
    }

    func testPocketBeachCrossFamilyNameAndProgramDriftRemainRejected() throws {
        let resourceID = "model-prototype-9017115430ef2351"
        let original = try fixture("pocketBeach")
        func allows(_ binding: RangeBakedLiveFloorMaterialBinding,
                    map: [String: String]? = nil) -> Bool {
            (try? RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: material(
                    family: "pocketBeach",
                    mapResourceIDs: map ?? (try! bunkerAliases(binding)),
                    binding: binding),
                modelResourceID: resourceID)) ?? false
        }
        XCTAssertTrue(allows(original))

        let bunkerFamily = try mutated("pocketBeach") { object in
            var program = object["program"] as! [String: Any]
            program["familyKind"] = "bunker"
            object["program"] = program
        }
        XCTAssertFalse(allows(bunkerFamily))

        let wrongName = try mutated("pocketBeach") { object in
            object["sourceMaterialName"] = "Bunker_Sand"
        }
        XCTAssertFalse(allows(wrongName))

        let wrongNormal = try mutated("pocketBeach") { object in
            var program = object["program"] as! [String: Any]
            program["normalSource"] = "active-FineRelief-height-bump"
            object["program"] = program
        }
        XCTAssertFalse(allows(wrongNormal))

        let wrongBounds = try mutated("pocketBeach") { object in
            var bounds = object["generatedBoundsNativeByResourceID"] as! [String: Any]
            bounds.removeValue(forKey: resourceID)
            object["generatedBoundsNativeByResourceID"] = bounds
        }
        XCTAssertFalse(allows(wrongBounds))
    }

    func testBunkerContractDriftAndUnownedConsumersRemainRejected() throws {
        let resourceID = "model-prototype-127b015a0354e97c"
        let original = try fixture("bunker")
        let originalMaterial = try material(
            family: "bunker",
            mapResourceIDs: bunkerAliases(original),
            binding: original)
        func allows(_ binding: RangeBakedLiveFloorMaterialBinding,
                    map: [String: String]? = nil) -> Bool {
            (try? RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: material(
                    family: "bunker",
                    mapResourceIDs: map ?? (try! bunkerAliases(binding)),
                    binding: binding),
                modelResourceID: resourceID)) ?? false
        }
        XCTAssertTrue(allows(original))
        for alias in [
            "floorLiveBaseColor", "floorLiveNormal", "floorLiveRoughness",
            "floorLiveHeight", "floorLiveAmbientOcclusion"
        ] {
            var missingTypedRole = originalMaterial.mapResourceIDs
            missingTypedRole.removeValue(forKey: alias)
            XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: try material(
                    family: "bunker",
                    mapResourceIDs: missingTypedRole,
                    binding: original),
                modelResourceID: resourceID), alias)
        }
        let wrongNormal = try mutated("bunker") { object in
            var program = object["program"] as! [String: Any]
            program["normalSource"] = "active-FineRelief-height-bump"
            object["program"] = program
        }
        XCTAssertFalse(allows(wrongNormal))
        let wrongHeightTransport = try mutated("bunker") { object in
            var program = object["program"] as! [String: Any]
            program["heightTransport"] = "normal-slot"
            object["program"] = program
        }
        XCTAssertFalse(allows(wrongHeightTransport))
        let wrongUV = try mutated("bunker") { object in
            var uv = object["uvContract"] as! [String: Any]
            uv["textureSpace"] = "imported-uv0"
            object["uvContract"] = uv
        }
        XCTAssertFalse(allows(wrongUV))
        let extraOpacity = originalMaterial.mapResourceIDs.merging(
            ["opacityResourceID": "unowned-opacity"], uniquingKeysWith: { _, new in new })
        XCTAssertFalse(allows(original, map: extraOpacity))
        let wrongRole = originalMaterial.mapResourceIDs.merging(
            ["floorLiveNormal": try XCTUnwrap(original.imageResourceIDs["baseColor"])],
            uniquingKeysWith: { _, new in new })
        XCTAssertFalse(allows(original, map: wrongRole))
    }

    func testGenericImportedUVLookupRemainsRejected() throws {
        let material = RangeBakedMaterial(
            id: "ordinary",
            mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": "ordinary-base"])
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(textureLookupAllowed: false, material: material))
    }

    func testMismatchedTypedRoleAliasIsRejected() throws {
        var map = aliases()
        map["floorLiveNormal"] = imageIDs["baseColor"]!
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", mapResourceIDs: map)))
    }

    func testConflictingDuplicateAliasesForOneRoleAreRejected() throws {
        var map = aliases()
        map["baseColor"] = "different-base-color"
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", mapResourceIDs: map)))
    }

    func testConflictingTypedConsumersAreRejected() throws {
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", grassField: competingGrassField())))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", floorField: competingFloorField())))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(
                family: "turf",
                sourceCoordinateContract: "source-generated-object-local-v1")))
    }

    func testInvalidSourceCoordinateContractsAreRejected() throws {
        let invalidEncoding = try mutated("turf") { object in
            object["sourceCoordinateEncoding"] = "imported-uv0"
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", binding: invalidEncoding)))

        let invalidUV = try mutated("turf") { object in
            var uv = object["uvContract"] as! [String: Any]
            uv["textureSpace"] = "imported-uv0"
            object["uvContract"] = uv
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", binding: invalidUV)))
    }

    func testUnsupportedFamilyModeAndProgramAreRejected() throws {
        let unsupportedFamily = try mutated("turf") { object in
            var program = object["program"] as! [String: Any]
            program["familyKind"] = "bunker"
            object["program"] = program
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", binding: unsupportedFamily)))

        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", mode: .unlit)))

        let unsupportedProgram = try mutated("turf") { object in
            var program = object["program"] as! [String: Any]
            program["coordinateSource"] = "imported-uv0"
            object["program"] = program
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", binding: unsupportedProgram)))
    }

    func testUnownedAliasesAndWrongTopLevelRecipeAreRejected() throws {
        for alias in [
            "opacityResourceID", "emissionResourceID", "emissive",
            "metallicResourceID", "Metallic", "specularResourceID"
        ] {
            var map = aliases()
            map[alias] = imageIDs["baseColor"]!
            XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: try material(family: "turf", mapResourceIDs: map)), alias)
        }

        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(family: "turf", shaderRecipeID: "unsupported-recipe")))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: try material(
                family: "turf",
                shaderRecipeID: RangeAuxiliaryUVTextureLookupPolicy.floorLiveRecipeID)))
    }

    func testNoImageMaterialAndTextureLookupAllowedRemainAccepted() throws {
        let noImages = RangeBakedMaterial(id: "empty", mode: .pbr)
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(textureLookupAllowed: false, material: noImages))

        let customOnly = RangeBakedMaterial(
            id: "custom-only",
            mode: .pbr,
            mapResourceIDs: ["forestShadowPackedResourceID": "receiver-field"])
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: customOnly))

        let imported = RangeBakedMaterial(
            id: "imported",
            mode: .pbr,
            mapResourceIDs: ["opacityResourceID": "ordinary-opacity"])
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(textureLookupAllowed: true, material: imported))
    }

    func testConnectedRockBaseAndTierRoleClosureAllowsOnlyTypedSourcePositionContract() {
        for base in ["rock-base", "tier-mid-base", "tier-far-base"] {
            XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: connectedRockMaterial(mapResourceIDs: [
                    "baseColorResourceID": base,
                    "roughnessResourceID": "rock-roughness",
                    "normalResourceID": "rock-height",
                    "heightResourceID": "rock-height"
                ])), base)
        }

        for contract in [
            RangeBakedTreeLeafRecipe.coastalRockGradeContractV1,
            RangeBakedTreeLeafRecipe.coastalWeatheredRockContactContractV1
        ] {
            XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: connectedRockMaterial(shaderContractID: contract)), contract)
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: connectedRockMaterial(mapResourceIDs: [
                "baseColorResourceID": "rock-base",
                "roughnessResourceID": "rock-roughness",
                "normalResourceID": "rock-normal",
                "heightResourceID": "rock-height"
            ])))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: connectedRockMaterial(mapResourceIDs: [
                "baseColorResourceID": "rock-base",
                "roughnessResourceID": "rock-roughness",
                "normalResourceID": "rock-height",
                "heightResourceID": "rock-height",
                "opacityResourceID": "unowned-opacity"
            ])))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: connectedRockMaterial(mapResourceIDs: [
                "baseColorResourceID": "rock-base",
                "roughnessResourceID": "rock-roughness",
                "normalResourceID": "rock-height",
                "heightResourceID": "rock-height",
                "ambientOcclusionResourceID": "unowned-ao"
            ])))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: connectedRockMaterial(floorField: competingFloorField())))
    }

    func testGrassTeeFloorFieldUsesTypedRolesAndPreservesLegacyReceiver() {
        let canonical = floorFieldMaterial()
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false, material: canonical))

        var differentGenericBase = canonical.mapResourceIDs
        differentGenericBase["baseColorResourceID"] = "a-different-imported-base"
        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: floorFieldMaterial(mapResourceIDs: differentGenericBase)))

        var missingTypedRole = canonical.mapResourceIDs
        missingTypedRole.removeValue(forKey: "floorMicroAO")
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: floorFieldMaterial(mapResourceIDs: missingTypedRole)))

        var typedOnly = canonical.mapResourceIDs
        typedOnly.removeValue(forKey: "baseColorResourceID")
        typedOnly.removeValue(forKey: "roughnessResourceID")
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: floorFieldMaterial(mapResourceIDs: typedOnly)))

        var unownedMap = canonical.mapResourceIDs
        unownedMap["normalResourceID"] = "unowned-normal"
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: floorFieldMaterial(mapResourceIDs: unownedMap)))

        var duplicateRoughness = canonical.mapResourceIDs
        duplicateRoughness["roughness"] = "tee-roughness"
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: floorFieldMaterial(mapResourceIDs: duplicateRoughness)))

        var duplicateForestRole = canonical.mapResourceIDs
        duplicateForestRole["forestShadowPacked"] = "another-forest-packed"
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: floorFieldMaterial(mapResourceIDs: duplicateForestRole)))

        for binding in [
            floorFieldBinding(schemaVersion: "wrong-schema"),
            floorFieldBinding(sourceMaterialName: "Other_Material"),
            floorFieldBinding(sourceCoordinateEncoding: "imported-uv0"),
            floorFieldBinding(formula: "micro=wrong")
        ] {
            XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: false,
                material: floorFieldMaterial(binding: binding)), binding.schemaVersion)
        }
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: RangeBakedMaterial(
                id: "unproved-grass-tee",
                mode: .pbr,
                mapResourceIDs: canonical.mapResourceIDs,
                shaderProvenance: "live-source-pbr-unproved-surface-v2")))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: RangeBakedMaterial(
                id: canonical.id,
                mode: .pbr,
                mapResourceIDs: canonical.mapResourceIDs,
                grassField: competingGrassField(),
                floorField: floorFieldBinding())))
    }

    /// Reproducible signed-package census for every frame-only auxiliary-UV0
    /// material reference. Set AUXUV0_CENSUS_MANIFEST to the authenticated
    /// package manifest when running the census; ordinary focused test runs
    /// skip this I/O check rather than depending on a developer-local path.
    func testSignedAuxiliaryUV0PolicyCensusFromManifest() throws {
        guard let manifestPath = ProcessInfo.processInfo.environment["AUXUV0_CENSUS_MANIFEST"] else {
            throw XCTSkip("AUXUV0_CENSUS_MANIFEST not set")
        }
        let manifest = try JSONDecoder().decode(
            RangeBakedAssetManifest.self,
            from: Data(contentsOf: URL(fileURLWithPath: manifestPath)))
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        var rows: [(prototype: String, lod: String, resource: String, importedKey: String, material: String, allowed: Bool)] = []

        for prototype in manifest.prototypes {
            for lod in prototype.lods {
                guard let resource = resourcesByID[lod.resourceID],
                      let auxiliary = resource.auxiliaryUV0,
                      auxiliary.textureLookupAllowed == false else { continue }
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                for (importedKey, materialID) in bindings.sorted(by: { $0.key < $1.key }) {
                    guard let material = materialsByID[materialID] else {
                        XCTFail("missing material \(materialID) for \(prototype.id)/\(lod.id)")
                        continue
                    }
                    let allowed = RangeAuxiliaryUVTextureLookupPolicy.allows(
                        textureLookupAllowed: auxiliary.textureLookupAllowed,
                        material: material,
                        modelResourceID: resource.id,
                        manifest: manifest)
                    rows.append((prototype.id, lod.id, resource.id, importedKey, materialID, allowed))
                    print("AUXUV0_ROW prototype=\(prototype.id) lod=\(lod.id) resource=\(resource.id) key=\(importedKey) material=\(materialID) allowed=\(allowed)")
                }
            }
        }

        let rejected = rows.filter { !$0.allowed }
        XCTAssertEqual(rows.count, 92)
        XCTAssertEqual(rejected.count, 0)
        let teeRows = rows.filter { $0.material == RangeGrassTeeLiveAuthority.materialID }
        XCTAssertEqual(teeRows.count, 1)
        XCTAssertTrue(teeRows.allSatisfy(\.allowed))
        print("AUXUV0_CENSUS total=\(rows.count) allowed=\(rows.count - rejected.count) rejected=\(rejected.count)")
    }

}
