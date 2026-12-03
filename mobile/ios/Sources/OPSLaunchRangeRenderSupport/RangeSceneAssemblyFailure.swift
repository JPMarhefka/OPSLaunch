// SPDX-License-Identifier: AGPL-3.0-or-later

/// A fail-closed scene transaction can reject a candidate for several
/// independent reasons.  Keeping that reason typed prevents the UI from
/// reporting every rejected transaction as a grass-field coverage failure.
/// The context is intentionally limited to the identifiers needed to repair
/// the authored closure; it is not a payload/source-record dump.
public struct RangeSceneAssemblyFailure: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Kind: String, Equatable, Sendable {
        case manifestUnavailable = "manifest-unavailable"
        case staticPartitionBinding = "static-partition-binding"
        case staticResourceUnavailable = "static-resource-unavailable"
        case staticTemplateUnavailable = "static-template-unavailable"
        case prototypeUnavailable = "prototype-unavailable"
        case lodUnavailable = "lod-unavailable"
        case transformInvalid = "transform-invalid"
        case childPartitionBinding = "child-partition-binding"
        case instanceResourceUnavailable = "instance-resource-unavailable"
        case instanceTemplateUnavailable = "instance-template-unavailable"
        case materialVariantSourceRandom = "material-variant-source-random"
        case fixedFanAliasUnavailable = "fixed-fan-alias-unavailable"
        case emptyMaterialBinding = "empty-material-binding"
        case variantMaterialInstallation = "variant-material-installation"
        case grassFieldCoverage = "grass-field-coverage"
        case unknown = "unknown"
    }

    public let kind: Kind
    public let cellID: String?
    public let instanceID: String?
    public let prototypeID: String?
    public let resourceID: String?
    public let detail: String?

    public init(kind: Kind,
                cellID: String? = nil,
                instanceID: String? = nil,
                prototypeID: String? = nil,
                resourceID: String? = nil,
                detail: String? = nil) {
        self.kind = kind
        self.cellID = cellID
        self.instanceID = instanceID
        self.prototypeID = prototypeID
        self.resourceID = resourceID
        self.detail = detail
    }

    /// Short enough for the validation HUD while retaining the exact typed
    /// boundary and the authored ID that should be inspected next.
    public var diagnosticMessage: String {
        var parts = ["scene assembly rejected", kind.rawValue]
        if let cellID { parts.append("cell=\(cellID)") }
        if let instanceID { parts.append("instance=\(instanceID)") }
        if let prototypeID { parts.append("prototype=\(prototypeID)") }
        if let resourceID { parts.append("resource=\(resourceID)") }
        if let detail, !detail.isEmpty { parts.append(detail) }
        return parts.joined(separator: " · ")
    }

    public var description: String { diagnosticMessage }
}
