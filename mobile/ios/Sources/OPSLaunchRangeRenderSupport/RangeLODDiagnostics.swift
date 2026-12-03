// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation

/// Observations from the actual chooser, never a second projection algorithm.
/// Nil pixels mean that branch did not compute a usable projected footprint.
struct RangeLODDiagnosticObservation: Codable, Equatable, Sendable {
    let requestID: String
    let instanceID: String
    let prototypeID: String
    let profileID: String
    let forceSourceHero: Bool
    let sampleTimeSeconds: Double?
    let compatibleLODs: [RangeBakedLODVariant]
    var branchReason = "notReached"
    var projectionState = "notComputedBeforeEarlyReturnOrError"
    var rawProjectedPixels: Double?
    var cappedProjectedPixels: Double?
    var baseBandIndex: Int?
    var selectedBandIndex: Int?
    var selectedLOD: RangeBakedLODVariant?
    var error: String?

    private enum CodingKeys: String, CodingKey {
        case requestID, instanceID, prototypeID, profileID, forceSourceHero, sampleTimeSeconds, compatibleLODs
        case branchReason, projectionState, rawProjectedPixels, cappedProjectedPixels
        case baseBandIndex, selectedBandIndex, selectedLOD, error
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestID, forKey: .requestID)
        try c.encode(instanceID, forKey: .instanceID)
        try c.encode(prototypeID, forKey: .prototypeID)
        try c.encode(profileID, forKey: .profileID)
        try c.encode(forceSourceHero, forKey: .forceSourceHero)
        try c.encode(sampleTimeSeconds, forKey: .sampleTimeSeconds)
        try c.encode(compatibleLODs, forKey: .compatibleLODs)
        try c.encode(branchReason, forKey: .branchReason)
        try c.encode(projectionState, forKey: .projectionState)
        try c.encode(rawProjectedPixels, forKey: .rawProjectedPixels)
        try c.encode(cappedProjectedPixels, forKey: .cappedProjectedPixels)
        try c.encode(baseBandIndex, forKey: .baseBandIndex)
        try c.encode(selectedBandIndex, forKey: .selectedBandIndex)
        try c.encode(selectedLOD, forKey: .selectedLOD)
        try c.encode(error, forKey: .error)
    }
}

struct RangeLODDiagnosticOwner: Codable, Sendable {
    let cellID: String
    let instanceID: String
    let prototypeID: String
    let selectionStatus: String
    let roleScopeIdentity: String?
    let visibleInRoleScope: Bool?
    let sunAInRoleScope: Bool?
    let sunBInRoleScope: Bool?
    let forceSourceHero: Bool
    var selectedLODID: String?
    var error: String?
}

/// Current sample only. This does not assemble a residency transaction or
/// suppress any error from the ordinary production update.
struct RangeLODDiagnosticReplay: Encodable, Sendable {
    let scope = "diagnosticPerOwnerCurrentSampleOnly"
    let productionAdmission = false
    let requestID: String
    let profileID: String
    let sampleTimeSeconds: Double?
    let resourceCellIDs: [String]
    let manifestOwnerCount: Int
    let expectedOwnerCount: Int
    let visitedOwnerCount: Int
    let cullFilteredOwnerCount: Int
    let missingPrototypeCount: Int
    let errorCount: Int
    let owners: [RangeLODDiagnosticOwner]
}
#endif
