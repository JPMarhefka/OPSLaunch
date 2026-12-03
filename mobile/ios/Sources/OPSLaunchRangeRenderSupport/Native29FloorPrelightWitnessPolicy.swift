// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The only diagnostic shader variant admitted by the Native29 floor
/// prelight witness. This is an investigation selector, not a production
/// material policy or a substitute for the authenticated render contract.
public enum Native29FloorPrelightWitnessPolicy {
    public static let resourceID = "model-prototype-23be4ee19d78e7b2"
    public static let roughMaterialID = "mat-grass-rough-0045"
    public static let fairwayMaterialID = "mat-grass-fairway-0044"
    public static let shaderIdentity = "opsLaunchRangeFloorPrelightColorWitness"
    public static let coverageShaderIdentity = "opsLaunchRangeFloorCoverageWitness"
    public static let worldPaletteShaderIdentity = "opsLaunchRangeFloorWorldPaletteWitness"
    public static let worldPaletteClassificationShaderIdentity =
        "opsLaunchRangeFloorWorldPaletteClassificationWitness"
    public static let worldPaletteLegacyShaderIdentity =
        "opsLaunchRangeFloorWorldPaletteLegacyWitness"
    public static let prelightConstantsShaderIdentity =
        "opsLaunchRangeFloorPrelightConstantsWitness"
    public static let litConstantsShaderIdentity =
        "opsLaunchRangeFloorLitConstantsWitness"
    public static let litConstantsNeutralNormalShaderIdentity =
        "opsLaunchRangeFloorLitNeutralNormalConstantsWitness"

    /// A typed DEBUG-Simulator request. The existing value `1` remains the
    /// prelight-color witness; `coverage` is an independent constant-marker
    /// witness. No other process/environment value is admitted.
    public enum Mode: String, Equatable, Sendable {
        case prelightColor = "1"
        case coverageMarker = "coverage"
        case worldPalette = "palette"
        case worldPaletteClassification = "palette-classify"
        case worldPaletteLegacy = "palette-legacy"
        case prelightConstants = "prelight-constants"
        case litConstants = "lit-constants"
        case litConstantsNeutralNormal = "lit-constants-neutral-normal"
    }

    public static func mode(environmentValue: String?) -> Mode? {
        guard let environmentValue else { return nil }
        return Mode(rawValue: environmentValue)
    }

    public struct Selection: Equatable, Sendable {
        public let mode: Mode?
        public let shaderIdentity: String?

        public var isSelected: Bool { shaderIdentity != nil }

        fileprivate init(mode: Mode?) {
            self.mode = mode
            switch mode {
            case .prelightColor:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.shaderIdentity
            case .coverageMarker:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.coverageShaderIdentity
            case .worldPalette:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.worldPaletteShaderIdentity
            case .worldPaletteClassification:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.worldPaletteClassificationShaderIdentity
            case .worldPaletteLegacy:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.worldPaletteLegacyShaderIdentity
            case .prelightConstants:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.prelightConstantsShaderIdentity
            case .litConstants:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.litConstantsShaderIdentity
            case .litConstantsNeutralNormal:
                self.shaderIdentity = Native29FloorPrelightWitnessPolicy.litConstantsNeutralNormalShaderIdentity
            case nil:
                self.shaderIdentity = nil
            }
        }
    }

    /// Selects a diagnostic mode only for the exact used landform slots and
    /// a permit whose identity fields match the current Native29 contract.
    /// Full manifest/closure validation remains the caller's responsibility;
    /// this inexpensive check prevents an absent, stale, or production permit
    /// from changing a material/cache token.
    public static func selection(
        mode: Mode?,
        resourceID: String,
        usedSlotBindings: [String: String],
        permit: Native29DiagnosticPermit?
    ) -> Selection {
        guard let mode,
              resourceID == Self.resourceID,
              usedSlotBindings == [
                "slot0": Self.roughMaterialID,
                "slot1": Self.fairwayMaterialID
              ],
              isAuthenticatedPermit(permit, resourceID: resourceID) else {
            return Selection(mode: nil)
        }
        return Selection(mode: mode)
    }

    /// Selects the witness only for the exact used landform slots and a
    /// permit whose identity fields match the current Native29 contract.
    /// Full manifest/closure validation remains the caller's responsibility;
    /// this inexpensive check prevents an absent, stale, or production permit
    /// from changing a material/cache token.
    public static func selection(
        requested: Bool,
        resourceID: String,
        usedSlotBindings: [String: String],
        permit: Native29DiagnosticPermit?
    ) -> Selection {
        selection(
            mode: requested ? .prelightColor : nil,
            resourceID: resourceID,
            usedSlotBindings: usedSlotBindings,
            permit: permit)
    }

    /// Adds the selected shader identity to the effective binding signature.
    /// The ordinary token is byte-for-byte unchanged when the witness is not
    /// selected, so normal and diagnostic variants cannot alias each other.
    public static func variantKey(baseSignature: String,
                                  selection: Selection) -> String {
        guard let shaderIdentity = selection.shaderIdentity else { return baseSignature }
        return "\(baseSignature)|floorPrelightShader=\(shaderIdentity)"
    }

    private static func isAuthenticatedPermit(_ permit: Native29DiagnosticPermit?,
                                              resourceID: String) -> Bool {
        guard let permit,
              permit.schema == Native29DiagnosticPermit.schema,
              permit.diagnosticOnly,
              permit.productionAdmission == "BLOCKED",
              permit.sourceMasterSHA256.caseInsensitiveCompare(Native29RangeSourceContext.geometrySourceSHA256) == .orderedSame,
              permit.approvedCSHA256.caseInsensitiveCompare(Native29RangeSourceContext.cameraSourceSHA256) == .orderedSame,
              permit.defaultManifestSHA256.caseInsensitiveCompare(Native29RangeSourceContext.visualManifestSHA256) == .orderedSame,
              permit.physicsSHA256.caseInsensitiveCompare(Native29RangeSourceContext.physicsSHA256) == .orderedSame,
              permit.pointIndexBindingsBound,
              !permit.optionalV48Promoted,
              !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            return false
        }
        return permit.runtimeResourceIDs.contains(resourceID)
    }
}
