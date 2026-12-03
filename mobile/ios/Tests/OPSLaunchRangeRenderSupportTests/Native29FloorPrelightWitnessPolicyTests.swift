// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29FloorPrelightWitnessPolicyTests: XCTestCase {
    private let resourceID = "model-prototype-23be4ee19d78e7b2"
    private let roughID = "mat-grass-rough-0045"
    private let fairwayID = "mat-grass-fairway-0044"

    func testCoverageModeUsesDistinctMarkerShaderAndBindingKey() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "1"),
            .prelightColor)
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "coverage"),
            .coverageMarker)

        let prelight = Native29FloorPrelightWitnessPolicy.selection(
            mode: .prelightColor,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())
        let coverage = Native29FloorPrelightWitnessPolicy.selection(
            mode: .coverageMarker,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(
            prelight.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.shaderIdentity)
        XCTAssertEqual(
            coverage.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.coverageShaderIdentity)
        XCTAssertEqual(prelight.mode, .prelightColor)
        XCTAssertEqual(coverage.mode, .coverageMarker)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: prelight),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: coverage))
    }

    func testWorldPaletteModeUsesDistinctShaderAndBindingKey() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "palette"),
            .worldPalette)

        let selection = Native29FloorPrelightWitnessPolicy.selection(
            mode: .worldPalette,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(selection.mode, .worldPalette)
        XCTAssertEqual(
            selection.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.worldPaletteShaderIdentity)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: selection),
            "canonical-signature")
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: selection),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature",
                selection: Native29FloorPrelightWitnessPolicy.selection(
                    mode: .coverageMarker,
                    resourceID: resourceID,
                    usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
                    permit: permit())))
    }

    func testWorldPaletteClassificationModeUsesDistinctShaderAndBindingKey() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "palette-classify"),
            .worldPaletteClassification)

        let selection = Native29FloorPrelightWitnessPolicy.selection(
            mode: .worldPaletteClassification,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(selection.mode, .worldPaletteClassification)
        XCTAssertEqual(
            selection.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.worldPaletteClassificationShaderIdentity)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: selection),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature",
                selection: Native29FloorPrelightWitnessPolicy.selection(
                    mode: .worldPalette,
                    resourceID: resourceID,
                    usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
                    permit: permit())))
    }

    func testWorldPaletteLegacyModeUsesDocumentedCustomValueShaderAndBindingKey() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "palette-legacy"),
            .worldPaletteLegacy)

        let selection = Native29FloorPrelightWitnessPolicy.selection(
            mode: .worldPaletteLegacy,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(selection.mode, .worldPaletteLegacy)
        XCTAssertEqual(
            selection.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.worldPaletteLegacyShaderIdentity)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: selection),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature",
                selection: Native29FloorPrelightWitnessPolicy.selection(
                    mode: .worldPaletteClassification,
                    resourceID: resourceID,
                    usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
                    permit: permit())))
    }

    func testPrelightConstantsModeUsesDistinctShaderAndBindingKey() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "prelight-constants"),
            .prelightConstants)

        let selection = Native29FloorPrelightWitnessPolicy.selection(
            mode: .prelightConstants,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(selection.mode, .prelightConstants)
        XCTAssertEqual(
            selection.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.prelightConstantsShaderIdentity)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: selection),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature",
                selection: Native29FloorPrelightWitnessPolicy.selection(
                    mode: .prelightColor,
                    resourceID: resourceID,
                    usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
                    permit: permit())))
    }

    func testLitConstantsModeUsesDistinctShaderAndDoesNotAliasPrelightConstants() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "lit-constants"),
            .litConstants)

        let lit = Native29FloorPrelightWitnessPolicy.selection(
            mode: .litConstants,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())
        let prelight = Native29FloorPrelightWitnessPolicy.selection(
            mode: .prelightConstants,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(lit.mode, .litConstants)
        XCTAssertEqual(
            lit.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.litConstantsShaderIdentity)
        XCTAssertNotEqual(lit.shaderIdentity, prelight.shaderIdentity)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: lit),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: prelight))
    }

    func testNeutralNormalLitConstantsModeUsesDistinctShaderAndBindingKey() {
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.mode(environmentValue: "lit-constants-neutral-normal"),
            .litConstantsNeutralNormal)

        let neutral = Native29FloorPrelightWitnessPolicy.selection(
            mode: .litConstantsNeutralNormal,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())
        let lit = Native29FloorPrelightWitnessPolicy.selection(
            mode: .litConstants,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(neutral.mode, .litConstantsNeutralNormal)
        XCTAssertEqual(
            neutral.shaderIdentity,
            Native29FloorPrelightWitnessPolicy.litConstantsNeutralNormalShaderIdentity)
        XCTAssertNotEqual(neutral.shaderIdentity, lit.shaderIdentity)
        XCTAssertNotEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: neutral),
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: lit))
    }

    func testInvalidOrDefaultModeIsOffAndNormalKeyIsUnchanged() {
        XCTAssertNil(Native29FloorPrelightWitnessPolicy.mode(environmentValue: nil))
        XCTAssertNil(Native29FloorPrelightWitnessPolicy.mode(environmentValue: ""))
        XCTAssertNil(Native29FloorPrelightWitnessPolicy.mode(environmentValue: "0"))
        XCTAssertNil(Native29FloorPrelightWitnessPolicy.mode(environmentValue: "PRELIGHT"))

        let normal = Native29FloorPrelightWitnessPolicy.selection(
            mode: nil,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())
        XCTAssertNil(normal.shaderIdentity)
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: normal),
            "canonical-signature")
    }

    func testCoverageStillRequiresExactAuthenticatedUsedSlots() {
        let cases: [(String, [String: String], Native29DiagnosticPermit?)] = [
            (resourceID, ["slot0": roughID], permit()),
            (resourceID, ["slot0": roughID, "slot1": "other-material"], permit()),
            ("other-resource", ["slot0": roughID, "slot1": fairwayID], permit()),
            (resourceID, ["slot0": roughID, "slot1": fairwayID], nil),
            (resourceID, ["slot0": roughID, "slot1": fairwayID], permit(sourceMasterSHA256: "wrong"))
        ]

        for mode in [
            Native29FloorPrelightWitnessPolicy.Mode.coverageMarker,
            .worldPalette,
            .worldPaletteClassification,
            .worldPaletteLegacy,
            .prelightConstants,
            .litConstants,
            .litConstantsNeutralNormal
        ] {
            for (resourceID, bindings, permit) in cases {
                let selection = Native29FloorPrelightWitnessPolicy.selection(
                    mode: mode,
                    resourceID: resourceID,
                    usedSlotBindings: bindings,
                    permit: permit)
                XCTAssertNil(selection.shaderIdentity, "unexpected \(mode) selection")
                XCTAssertEqual(
                    Native29FloorPrelightWitnessPolicy.variantKey(
                        baseSignature: "canonical-signature", selection: selection),
                    "canonical-signature")
            }
        }
    }

    func testExactAuthenticatedUsedLandformSelectsDistinctWitnessVariant() {
        let selection = Native29FloorPrelightWitnessPolicy.selection(
            requested: true,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(selection.shaderIdentity,
                       Native29FloorPrelightWitnessPolicy.shaderIdentity)
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: selection),
            "canonical-signature|floorPrelightShader=\(Native29FloorPrelightWitnessPolicy.shaderIdentity)")
    }

    func testAbsentOrUnauthenticatedInputsRemainUnselected() {
        let cases: [(Bool, String, [String: String], Native29DiagnosticPermit?)] = [
            (false, resourceID, ["slot0": roughID, "slot1": fairwayID], permit()),
            (true, "other-resource", ["slot0": roughID, "slot1": fairwayID], permit()),
            (true, resourceID, ["slot0": roughID], permit()),
            (true, resourceID, ["slot0": roughID, "slot1": "other-material"], permit()),
            (true, resourceID, ["slot0": roughID, "slot1": fairwayID, "slot2": roughID], permit()),
            (true, resourceID, ["slot0": roughID, "slot1": fairwayID], nil),
            (true, resourceID, ["slot0": roughID, "slot1": fairwayID], permit(sourceMasterSHA256: "wrong"))
        ]

        for (requested, resourceID, bindings, permit) in cases {
            let selection = Native29FloorPrelightWitnessPolicy.selection(
                requested: requested,
                resourceID: resourceID,
                usedSlotBindings: bindings,
                permit: permit)
            XCTAssertNil(selection.shaderIdentity, "unexpected selection for \(resourceID)")
            XCTAssertEqual(
                Native29FloorPrelightWitnessPolicy.variantKey(
                    baseSignature: "canonical-signature", selection: selection),
                "canonical-signature")
        }
    }

    func testDefaultTokenDoesNotChangeForOtherResourcesOrModes() {
        let ordinary = Native29FloorPrelightWitnessPolicy.selection(
            requested: false,
            resourceID: resourceID,
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())
        let other = Native29FloorPrelightWitnessPolicy.selection(
            requested: true,
            resourceID: "model-other",
            usedSlotBindings: ["slot0": roughID, "slot1": fairwayID],
            permit: permit())

        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: ordinary),
            "canonical-signature")
        XCTAssertEqual(
            Native29FloorPrelightWitnessPolicy.variantKey(
                baseSignature: "canonical-signature", selection: other),
            "canonical-signature")
    }

    private func permit(sourceMasterSHA256: String = Native29RangeSourceContext.geometrySourceSHA256)
        -> Native29DiagnosticPermit {
        Native29DiagnosticPermit(
            pendingSparseRowIDs: [],
            sourceMasterSHA256: sourceMasterSHA256,
            runtimeResourceIDs: [resourceID])
    }
}
