// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Opt-in policy for the one-instance Native29 floor draw-path discriminator.
///
/// This is a DEBUG-Simulator diagnostic selector. It does not admit a source
/// resource, select a material, or replace the renderer's residency/permit
/// decision. The caller must supply the already authenticated floor classifier
/// selection and the complete batch identity; every ordinary/production path
/// remains disabled unless the exact private opt-in is present.
public enum Native29FloorOrdinaryDrawPolicy {
    public static let environmentKey = "OPSLAUNCH_NATIVE29_FLOOR_ORDINARY_DRAW"
    public static let ownerInstanceID = "obj-rangelandform-visual-4712"
    public static let prototypeID = "prototype-23be4ee19d78e7b2"
    public static let resourceID = "model-prototype-23be4ee19d78e7b2"

    public struct BatchIdentity: Equatable, Sendable {
        public let resourceID: String
        public let prototypeID: String
        public let instanceIDs: [String]
        public let compactStreamID: String?
        public let isDynamicTurf: Bool
        public let transformCount: Int

        public init(resourceID: String,
                    prototypeID: String,
                    instanceIDs: [String],
                    compactStreamID: String?,
                    isDynamicTurf: Bool,
                    transformCount: Int) {
            self.resourceID = resourceID
            self.prototypeID = prototypeID
            self.instanceIDs = instanceIDs
            self.compactStreamID = compactStreamID
            self.isDynamicTurf = isDynamicTurf
            self.transformCount = transformCount
        }
    }

    public enum Rejection: String, Equatable, Sendable {
        case classifierSelectionUnauthenticated
        case classifierModeNotPaletteClassification
        case batchIdentityMismatch
        case compactStreamPresent
        case dynamicTurfBatch
        case instanceCountMismatch
        case transformCountMismatch
    }

    public enum Decision: Equatable, Sendable {
        case disabled
        case rejected(Rejection)
        case eligible

        public var isEligible: Bool { self == .eligible }
    }

    /// The only accepted private opt-in spelling. Production and phone
    /// callers never invoke this policy; the DEBUG-Simulator caller still
    /// supplies this result so malformed values fail closed.
    public static func isRequested(environmentValue: String?) -> Bool {
        environmentValue == "1"
    }

    /// Decide whether the exact authenticated classifier batch may use the
    /// ordinary ModelEntity diagnostic path. The classifier selection is
    /// produced by Native29FloorPrelightWitnessPolicy, which authenticates the
    /// permit, used material slots, and source identities before this helper
    /// sees it. A nil selection therefore remains an explicit denial.
    public static func decision(
        ordinaryDrawEnvironmentValue: String?,
        classifierSelection: Native29FloorPrelightWitnessPolicy.Selection,
        batch: BatchIdentity
    ) -> Decision {
        guard isRequested(environmentValue: ordinaryDrawEnvironmentValue) else {
            return .disabled
        }
        guard classifierSelection.isSelected else {
            return .rejected(.classifierSelectionUnauthenticated)
        }
        guard classifierSelection.mode == .worldPaletteClassification,
              classifierSelection.shaderIdentity == Native29FloorPrelightWitnessPolicy.worldPaletteClassificationShaderIdentity else {
            return .rejected(.classifierModeNotPaletteClassification)
        }
        guard batch.resourceID == Self.resourceID,
              batch.prototypeID == Self.prototypeID else {
            return .rejected(.batchIdentityMismatch)
        }
        guard batch.compactStreamID == nil else {
            return .rejected(.compactStreamPresent)
        }
        guard !batch.isDynamicTurf else {
            return .rejected(.dynamicTurfBatch)
        }
        guard batch.instanceIDs.count == 1 else {
            return .rejected(.instanceCountMismatch)
        }
        guard batch.transformCount == 1 else {
            return .rejected(.transformCountMismatch)
        }
        guard batch.instanceIDs == [Self.ownerInstanceID] else {
            return .rejected(.batchIdentityMismatch)
        }
        return .eligible
    }
}
