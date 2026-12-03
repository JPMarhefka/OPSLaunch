// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeOpenEXRTransportPolicyTests: XCTestCase {
    private let resourceID = "synthetic-normal-exr"

    private func resource(semantic: String = "normal",
                          path: String = "textures/synthetic-normal.exr",
                          colorSpace: String? = "Non-Color") -> RangeBakedResource {
        RangeBakedResource(
            id: resourceID,
            kind: .texture,
            path: path,
            sha256: String(repeating: "a", count: 64),
            residencyGroup: "test",
            estimatedDecodedBytes: 64,
            width: 2,
            height: 2,
            mipLevels: 1,
            colorSpace: colorSpace,
            semantic: semantic,
            channels: 4)
    }

    private func roleResource(semantic: String, colorSpace: String) -> RangeBakedResource {
        RangeBakedResource(
            id: resourceID,
            kind: .texture,
            path: "textures/synthetic-\(semantic).exr",
            sha256: String(repeating: "a", count: 64),
            residencyGroup: "test",
            estimatedDecodedBytes: 64,
            width: 2,
            height: 2,
            mipLevels: 1,
            colorSpace: colorSpace,
            semantic: semantic,
            channels: 4)
    }

    private func material(id: String = "foliage",
                          mapKey: String = "normalResourceID",
                          recipe: String? = RangeBakedTreeLeafRecipe.nestedFoliageV1,
                          contract: String? = RangeBakedTreeLeafRecipe.nestedFoliageContractV1,
                          mode: RangeBakedMaterialMode = .pbr) -> RangeBakedMaterial {
        RangeBakedMaterial(
            id: id,
            mode: mode,
            mapResourceIDs: [mapKey: resourceID],
            shaderRecipeID: recipe,
            shaderContractID: contract)
    }

    func testValidatedFoliageAndRockAliasesSelectRawXYZ() {
        let normal = resource()
        let foliage = material(mapKey: "normal")
        let rock = material(
            id: "weathered-rock",
            mapKey: "normalResourceID",
            recipe: RangeBakedTreeLeafRecipe.coastalRockGradeV1,
            contract: RangeBakedTreeLeafRecipe.coastalWeatheredRockContactContractV1)

        let decision = RangeOpenEXRTransportPolicyResolver.resolve(
            resource: normal, materials: [foliage, rock])
        XCTAssertEqual(decision.policy, .rawXYZCustomNormalV1)
        XCTAssertEqual(decision.normalConsumerMaterialIDs, ["foliage", "weathered-rock"])
        XCTAssertTrue(decision.unsupportedNormalConsumerMaterialIDs.isEmpty)
    }

    func testUnknownOrMixedConsumersRemainSemanticImport() {
        let normal = resource()
        let supported = material()
        let ordinary = material(
            id: "ordinary-pbr", recipe: nil, contract: nil)
        let decision = RangeOpenEXRTransportPolicyResolver.resolve(
            resource: normal, materials: [supported, ordinary])

        XCTAssertEqual(decision.policy, .semanticImportV1)
        XCTAssertEqual(decision.normalConsumerMaterialIDs, ["foliage", "ordinary-pbr"])
        XCTAssertEqual(decision.unsupportedNormalConsumerMaterialIDs, ["ordinary-pbr"])
    }

    func testTypedLiveFloorNormalPreventsRawXYZWhenConsumerIsUnproven() {
        let normal = resource()
        let supported = material()
        let liveFloor = RangeBakedLiveFloorMaterialBinding(
            schemaVersion: "pass29.floor-live-family.v1",
            sourceHash: String(repeating: "b", count: 64),
            sourceMaterialName: "test-floor",
            recipeID: "range.floor.source-live-3d-v1",
            status: "test",
            sourceCoordinateEncoding: "native-world-xyz-from-world-position-v1",
            sourceBoundsNative: ["minimum": [0, 0, 0], "maximum": [1, 1, 1]],
            ownerCount: 1,
            ownerNames: ["owner"],
            imageResourceIDs: [
                "baseColor": "base", "normal": resourceID,
                "roughness": "rough", "height": "height",
                "ambientOcclusion": "ao"
            ],
            program: ["familyKind": "turf"],
            parameters: [:],
            ramps: [:])
        let floor = RangeBakedMaterial(
            id: "live-floor", mode: .pbr,
            floorLive: liveFloor)

        let decision = RangeOpenEXRTransportPolicyResolver.resolve(
            resource: normal, materials: [supported, floor])
        XCTAssertEqual(decision.policy, .semanticImportV1)
        XCTAssertEqual(decision.normalConsumerMaterialIDs, ["foliage", "live-floor"])
        XCTAssertEqual(decision.unsupportedNormalConsumerMaterialIDs, ["live-floor"])
    }

    func testAbsentWrongRoleAndNonEXRNeverSelectRawXYZ() {
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(
                resource: resource(), materials: []).policy,
            .semanticImportV1)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(
                resource: resource(semantic: "source-image"), materials: [material()]).policy,
            .semanticImportV1)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(
                resource: resource(colorSpace: "sRGB"), materials: [material()]).policy,
            .semanticImportV1)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(
                resource: resource(path: "textures/synthetic-normal.png"), materials: [material()]).policy,
            .semanticImportV1)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(
                resource: resource(), materials: [material(mode: .unlit)]).policy,
            .semanticImportV1)
    }

    func testPolicyVersionSeparatesContentKeys() throws {
        let normal = resource()
        let semantic = try RangeTextureDecodeContract.contentKey(
            for: normal,
            compiledDecodeSuffix: ";exrTransport=\(RangeOpenEXRTextureTransportPolicy.semanticImportV1.identity)")
        let raw = try RangeTextureDecodeContract.contentKey(
            for: normal,
            compiledDecodeSuffix: ";exrTransport=\(RangeOpenEXRTextureTransportPolicy.rawXYZCustomNormalV1.identity)")
        XCTAssertNotEqual(semantic, raw)
        XCTAssertNotEqual(semantic.canonicalDigest, raw.canonicalDigest)
        XCTAssertTrue(raw.decodeOptions.contains("raw-xyz-custom-normal-v1"))
        let legacyRaw = try RangeTextureDecodeContract.contentKey(
            for: normal,
            compiledDecodeSuffix: ";exrTransport=openexr-transport-policy-v1:raw-xyz-custom-normal-v1")
        XCTAssertNotEqual(raw.canonicalDigest, legacyRaw.canonicalDigest)
    }

    func testCustomNormalPolicyUsesNativeRGBAForHalfAndFloat() {
        let raw = RangeOpenEXRTextureTransportPolicy.rawXYZCustomNormalV1

        XCTAssertEqual(RangeOpenEXRTextureTransportPolicy.policyVersion,
                       "openexr-transport-policy-v2")
        XCTAssertEqual(raw.nativeRGBAFormatName(pixelBytes: 2), "rgba16Float")
        XCTAssertEqual(raw.nativeRGBAFormatName(pixelBytes: 4), "rgba32Float")
        XCTAssertNil(RangeOpenEXRTextureTransportPolicy.semanticImportV1.nativeRGBAFormatName(pixelBytes: 2))
        XCTAssertNil(raw.nativeRGBAFormatName(pixelBytes: 1))
    }

    func testScalarAndManagedColorRolesSelectSourceAuthoritativePolicies() {
        let scalar = roleResource(semantic: "roughness", colorSpace: "Non-Color")
        let scalarMaterial = RangeBakedMaterial(
            id: "roughness-consumer", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": resourceID])
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [scalarMaterial]).policy,
            .rawScalarV1)

        let color = roleResource(semantic: "baseColor", colorSpace: "sRGB")
        let colorMaterial = RangeBakedMaterial(
            id: "base-color-consumer", mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": resourceID])
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: color, materials: [colorMaterial]).policy,
            .managedLinearRec709ColorV1)
    }

    func testLinearNonColorEXRScalarUsesTheSameNoTransferPolicy() {
        let scalar = roleResource(semantic: "roughness", colorSpace: "linear-non-color")
        let scalarMaterial = RangeBakedMaterial(
            id: "roughness-exr-consumer", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": resourceID])

        XCTAssertTrue(RangeOpenEXRTransportPolicyResolver.isNonColor("linear-non-color"))
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [scalarMaterial]).policy,
            .rawScalarV1)
    }

    func testLinearNonColorCustomNormalUsesRawXYZPolicy() {
        let normal = resource(colorSpace: "linear-non-color")
        let decision = RangeOpenEXRTransportPolicyResolver.resolve(
            resource: normal, materials: [material()])

        XCTAssertEqual(decision.policy, .rawXYZCustomNormalV1)
        XCTAssertTrue(decision.unsupportedNormalConsumerMaterialIDs.isEmpty)
    }

    func testAnyAdditionalRoleOnSameResourceDisablesScalarAndColorSpecialization() {
        let scalar = roleResource(semantic: "roughness", colorSpace: "Non-Color")
        let mixedScalar = RangeBakedMaterial(
            id: "mixed-scalar", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": resourceID,
                             "normalResourceID": resourceID])
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [mixedScalar]).policy,
            .semanticImportV1)

        let color = roleResource(semantic: "baseColor", colorSpace: "sRGB")
        let mixedColor = RangeBakedMaterial(
            id: "mixed-color", mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": resourceID,
                             "opacityResourceID": resourceID])
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: color, materials: [mixedColor]).policy,
            .semanticImportV1)
    }

    func testTypedFloorFieldReferenceJoinsCompleteConsumerClosure() {
        let scalar = roleResource(semantic: "roughness", colorSpace: "Non-Color")
        let floor = RangeBakedFloorMaterialBinding(
            sourceMaterialName: "typed-floor",
            microColorResourceID: "floor-color",
            microAOResourceID: resourceID,
            heightResourceID: "floor-height",
            macroWorldPaletteResourceID: "floor-palette",
            macroMowingToneResourceID: "floor-mowing",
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
        let floorMaterial = RangeBakedMaterial(
            id: "typed-floor", mode: .pbr,
            mapResourceIDs: ["floorMicroAO": resourceID],
            floorField: floor)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [floorMaterial]).policy,
            .semanticImportV1)
    }
}
