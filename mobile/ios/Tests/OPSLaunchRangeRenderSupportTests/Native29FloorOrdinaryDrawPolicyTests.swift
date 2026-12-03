import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29FloorOrdinaryDrawPolicyTests: XCTestCase {
    private let resourceID = "model-prototype-23be4ee19d78e7b2"
    private let prototypeID = "prototype-23be4ee19d78e7b2"
    private let ownerID = "obj-rangelandform-visual-4712"
    private let roughID = "mat-grass-rough-0045"
    private let fairwayID = "mat-grass-fairway-0044"

    func testExactAuthenticatedClassifierStaticSingleInstanceIsEligible() {
        XCTAssertTrue(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: classifierSelection(),
                batch: batch()).isEligible)
    }

    func testAbsentAndInvalidOptInRemainDisabled() {
        for value in [nil, "", "0", "ordinary", "true"] {
            let decision = Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: value,
                classifierSelection: classifierSelection(),
                batch: batch())
            XCTAssertEqual(decision, .disabled, "unexpected opt-in for \(value ?? "nil")")
        }
    }

    func testClassifierModeMustBeWorldPaletteClassification() {
        for mode in [
            Native29FloorPrelightWitnessPolicy.Mode.prelightColor,
            .coverageMarker,
            .worldPalette
        ] {
            let selection = Native29FloorPrelightWitnessPolicy.selection(
                mode: mode,
                resourceID: resourceID,
                usedSlotBindings: usedBindings(),
                permit: permit())
            XCTAssertEqual(
                Native29FloorOrdinaryDrawPolicy.decision(
                    ordinaryDrawEnvironmentValue: "1",
                    classifierSelection: selection,
                    batch: batch()),
                .rejected(.classifierModeNotPaletteClassification))
        }
    }

    func testPermitAndIdentityFailuresRemainRejected() {
        let staleSelection = Native29FloorPrelightWitnessPolicy.selection(
            mode: .worldPaletteClassification,
            resourceID: resourceID,
            usedSlotBindings: usedBindings(),
            permit: permit(sourceMasterSHA256: "stale"))
        XCTAssertEqual(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: staleSelection,
                batch: batch()),
            .rejected(.classifierSelectionUnauthenticated))

        let nilSelection = Native29FloorPrelightWitnessPolicy.selection(
            mode: .worldPaletteClassification,
            resourceID: resourceID,
            usedSlotBindings: usedBindings(),
            permit: nil)
        XCTAssertEqual(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: nilSelection,
                batch: batch()),
            .rejected(.classifierSelectionUnauthenticated))

        for (label, candidate) in [
            ("owner", batch(instanceIDs: ["other-owner"])),
            ("prototype", batch(prototypeID: "other-prototype")),
            ("resource", batch(resourceID: "other-resource"))
        ] {
            XCTAssertEqual(
                Native29FloorOrdinaryDrawPolicy.decision(
                    ordinaryDrawEnvironmentValue: "1",
                    classifierSelection: classifierSelection(),
                    batch: candidate),
                .rejected(.batchIdentityMismatch),
                "unexpected \(label) admission")
        }
    }

    func testCompactDynamicAndNonSingleBatchesRemainRejected() {
        XCTAssertEqual(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: classifierSelection(),
                batch: batch(compactStreamID: "stream:turf")),
            .rejected(.compactStreamPresent))
        XCTAssertEqual(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: classifierSelection(),
                batch: batch(isDynamicTurf: true)),
            .rejected(.dynamicTurfBatch))
        XCTAssertEqual(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: classifierSelection(),
                batch: batch(instanceIDs: [ownerID, "second"])),
            .rejected(.instanceCountMismatch))
        XCTAssertEqual(
            Native29FloorOrdinaryDrawPolicy.decision(
                ordinaryDrawEnvironmentValue: "1",
                classifierSelection: classifierSelection(),
                batch: batch(transformCount: 0)),
            .rejected(.transformCountMismatch))
    }

    private func batch(
        resourceID: String? = nil,
        prototypeID: String? = nil,
        instanceIDs: [String]? = nil,
        compactStreamID: String? = nil,
        isDynamicTurf: Bool = false,
        transformCount: Int = 1
    ) -> Native29FloorOrdinaryDrawPolicy.BatchIdentity {
        Native29FloorOrdinaryDrawPolicy.BatchIdentity(
            resourceID: resourceID ?? self.resourceID,
            prototypeID: prototypeID ?? self.prototypeID,
            instanceIDs: instanceIDs ?? [ownerID],
            compactStreamID: compactStreamID,
            isDynamicTurf: isDynamicTurf,
            transformCount: transformCount)
    }

    private func classifierSelection(
        permit: Native29DiagnosticPermit? = nil
    ) -> Native29FloorPrelightWitnessPolicy.Selection {
        Native29FloorPrelightWitnessPolicy.selection(
            mode: .worldPaletteClassification,
            resourceID: resourceID,
            usedSlotBindings: usedBindings(),
            permit: permit ?? self.permit())
    }

    private func usedBindings() -> [String: String] {
        ["slot0": roughID, "slot1": fairwayID]
    }

    private func permit(sourceMasterSHA256: String = Native29RangeSourceContext.geometrySourceSHA256)
        -> Native29DiagnosticPermit {
        Native29DiagnosticPermit(
            pendingSparseRowIDs: [],
            sourceMasterSHA256: sourceMasterSHA256,
            runtimeResourceIDs: [resourceID])
    }
}
