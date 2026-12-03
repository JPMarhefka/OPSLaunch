// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29FloorNumericTransportPolicyTests: XCTestCase {
    private func genuineTurfBinding() throws -> RangeBakedLiveFloorMaterialBinding {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "turf", withExtension: "json", subdirectory: "LiveFloorFixtures"))
        return try JSONDecoder().decode(RangeBakedLiveFloorMaterialBinding.self, from: Data(contentsOf: url))
    }

    func testUnshadowedFloorFamiliesUseConstants() {
        for family in [false, true] {
            XCTAssertEqual(
                Native29FloorNumericTransportPolicy.shaderIdentity(
                    isGrassTee: family),
                Native29FloorNumericTransportPolicy.constantsShaderIdentity)
        }
    }

    func testAnyForestRequestRetainsTypedRouteIncludingNotReadyInputs() {
        let cases: [(Bool, String?, String?, String?)] = [
            (true, nil, nil, nil),
            (false, "field", nil, nil),
            (false, nil, "mask", nil),
            (false, nil, nil, "packed")
        ]
        for (profile, field, mask, packed) in cases {
            XCTAssertTrue(
                Native29FloorNumericTransportPolicy.forestShadowRequested(
                    profileOverride: profile,
                    fieldResourceID: field,
                    maskResourceID: mask,
                    packedResourceID: packed))
            XCTAssertEqual(
                Native29FloorNumericTransportPolicy.shaderIdentity(
                    forestShadowProfileOverride: profile,
                    forestShadowFieldResourceID: field,
                    forestShadowMaskResourceID: mask,
                    forestShadowPackedResourceID: packed),
                Native29FloorNumericTransportPolicy.typedShaderIdentity)
        }
    }

    func testAuthenticatedGrassTeeAlwaysUsesConstants() {
        XCTAssertEqual(
            Native29FloorNumericTransportPolicy.shaderIdentity(
                isGrassTee: true,
                forestShadowProfileOverride: true,
                forestShadowFieldResourceID: "field"),
            Native29FloorNumericTransportPolicy.constantsShaderIdentity)
    }

    func testSlotShaderIdentitySeparatesNormalTypedAndDiagnosticVariants() {
        let normal = Native29FloorNumericTransportPolicy.variantKey(
            baseSignature: "base",
            shaderIdentityBySlot: [
                "slot0": Native29FloorNumericTransportPolicy.constantsShaderIdentity,
                "slot1": Native29FloorNumericTransportPolicy.constantsShaderIdentity
            ])
        let typed = Native29FloorNumericTransportPolicy.variantKey(
            baseSignature: "base",
            shaderIdentityBySlot: [
                "slot0": Native29FloorNumericTransportPolicy.typedShaderIdentity,
                "slot1": Native29FloorNumericTransportPolicy.typedShaderIdentity
            ])
        let diagnostic = Native29FloorNumericTransportPolicy.variantKey(
            baseSignature: "base",
            shaderIdentityBySlot: ["slot0": "diagnostic"])

        XCTAssertNotEqual(normal, typed)
        XCTAssertNotEqual(normal, diagnostic)
        XCTAssertEqual(
            normal,
            "base|floorNormalShader=slot0=\(Native29FloorNumericTransportPolicy.constantsShaderIdentity),slot1=\(Native29FloorNumericTransportPolicy.constantsShaderIdentity)")
    }

    func testActualUsedSlotHelperSharesStoreAndDetachedLookupForTwelveSlotBinding() throws {
        let live = try genuineTurfBinding()
        let materials = Dictionary(uniqueKeysWithValues: (0..<12).map { index in
            let id = "mat-slot-\(index)"
            return (id, RangeBakedMaterial(id: id, mode: .pbr, floorLive: live))
        })
        let bindings = Dictionary(uniqueKeysWithValues: (0..<12).map { index in
            ("slot\(index)", "mat-slot-\(index)")
        })
        let usedSlots: Set<String> = ["slot0", "slot1"]

        let storeIdentities = Native29FloorNumericTransportPolicy.shaderIdentities(
            bindings: bindings,
            materialsByID: materials,
            usedSlots: usedSlots)
        let detachedLookupIdentities = Native29FloorNumericTransportPolicy.shaderIdentities(
            bindings: bindings,
            materialsByID: materials,
            usedSlots: usedSlots)

        XCTAssertEqual(storeIdentities, detachedLookupIdentities)
        XCTAssertEqual(Set(storeIdentities.keys), usedSlots)
        XCTAssertEqual(storeIdentities.count, 2)
        XCTAssertTrue(storeIdentities.values.allSatisfy {
            $0 == Native29FloorNumericTransportPolicy.constantsShaderIdentity
        })
        XCTAssertFalse(storeIdentities.keys.contains("slot2"))
        XCTAssertEqual(
            Native29FloorNumericTransportPolicy.shaderIdentities(
                bindings: bindings,
                materialsByID: materials,
                usedSlots: usedSlots,
                forestShadowProfileOverrideMaterialIDs: ["mat-slot-0"])["slot0"],
            Native29FloorNumericTransportPolicy.typedShaderIdentity)
        XCTAssertEqual(
            Native29FloorNumericTransportPolicy.shaderIdentities(
                bindings: bindings,
                materialsByID: materials,
                usedSlots: usedSlots,
                forestShadowProfileOverrideMaterialIDs: ["mat-slot-0"])["slot1"],
            Native29FloorNumericTransportPolicy.constantsShaderIdentity)
    }
}
