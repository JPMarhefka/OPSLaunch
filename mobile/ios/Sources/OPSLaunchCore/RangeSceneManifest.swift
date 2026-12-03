// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum RangePhysicsMode: String, Codable, Equatable, Sendable { case flatV1, heightAwareV2 }

public enum RangeManifestError: Error, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)
    case emptyID
    case duplicateID(String)
    case nonFiniteValue
    case invalidBounds
    case invalidStallConfiguration
    case targetOutsidePlayableBounds(String)
    case unresolvedRegionReference(String)
    case unresolvedCameraReference(String)
    case missingQualityProfile(String)
    case invalidElevation
    case invalidPhysicsContract
}
public typealias RangeSceneManifestError = RangeManifestError

public struct RangeBounds2D: Codable, Equatable, Sendable {
    public let minimum: TerrainPoint2D
    public let maximum: TerrainPoint2D
    public init(minimum: TerrainPoint2D, maximum: TerrainPoint2D) throws {
        guard minimum.isFinite && maximum.isFinite else { throw RangeManifestError.nonFiniteValue }
        guard maximum.x > minimum.x && maximum.y > minimum.y else { throw RangeManifestError.invalidBounds }
        self.minimum = minimum; self.maximum = maximum
    }
    public func contains(_ point: TerrainPoint2D) -> Bool {
        point.x >= minimum.x && point.x <= maximum.x && point.y >= minimum.y && point.y <= maximum.y
    }
    private enum CodingKeys: String, CodingKey { case minimum, maximum }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(minimum: c.decode(TerrainPoint2D.self, forKey: .minimum), maximum: c.decode(TerrainPoint2D.self, forKey: .maximum))
    }
}

public enum RangeVisualRole: String, Codable, Equatable, Sendable, CaseIterable {
    case teeGrass, fairwayGrass, roughGrass, fringeGrass, greenGrass, bunkerSand
    case woodDivider, ballStack, flagPole, treeCanopy, treeTrunk, shrub, cartPath, distantTerrain
}
public enum RangeElevationStyle: String, Codable, Equatable, Sendable { case greenCrown, fieldSwells, boundaryBerms, level }
public struct RangeElevationIntent: Codable, Equatable, Sendable {
    public let style: RangeElevationStyle
    public let suggestedHeightMeters: Double
    public let suggestedHorizontalRadiusMeters: Double
    public init(style: RangeElevationStyle, suggestedHeightMeters: Double, suggestedHorizontalRadiusMeters: Double) throws {
        guard suggestedHeightMeters.isFinite && suggestedHeightMeters >= 0 && suggestedHorizontalRadiusMeters.isFinite && suggestedHorizontalRadiusMeters > 0 else { throw RangeManifestError.nonFiniteValue }
        self.style = style; self.suggestedHeightMeters = suggestedHeightMeters; self.suggestedHorizontalRadiusMeters = suggestedHorizontalRadiusMeters
    }
    private enum CodingKeys: String, CodingKey { case style, suggestedHeightMeters, suggestedHorizontalRadiusMeters }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(style: c.decode(RangeElevationStyle.self, forKey: .style), suggestedHeightMeters: c.decode(Double.self, forKey: .suggestedHeightMeters), suggestedHorizontalRadiusMeters: c.decode(Double.self, forKey: .suggestedHorizontalRadiusMeters)) }
}

public struct RangeVisualIntent: Codable, Equatable, Sendable {
    public let materialRoles: [RangeVisualRole]
    public let mowingBandDirectionRadians: Double
    public let mowingBandWidthMeters: Double
    public let mowingBandContrast: Double
    public let vegetationZones: [String]
    public let elevationIntents: [RangeElevationIntent]
    public let atmosphere: String
    public let usesDeterministicSeed: Bool
    public init(materialRoles: [RangeVisualRole], mowingBandDirectionRadians: Double = 0, mowingBandWidthMeters: Double = 8, mowingBandContrast: Double = 0.12, vegetationZones: [String] = [], elevationIntents: [RangeElevationIntent] = [], atmosphere: String = "privateCourse", usesDeterministicSeed: Bool = true) throws {
        guard mowingBandDirectionRadians.isFinite && mowingBandWidthMeters.isFinite && mowingBandWidthMeters > 0 && mowingBandContrast.isFinite && mowingBandContrast >= 0 else { throw RangeManifestError.nonFiniteValue }
        self.materialRoles = materialRoles; self.mowingBandDirectionRadians = mowingBandDirectionRadians; self.mowingBandWidthMeters = mowingBandWidthMeters; self.mowingBandContrast = mowingBandContrast; self.vegetationZones = vegetationZones; self.elevationIntents = elevationIntents; self.atmosphere = atmosphere; self.usesDeterministicSeed = usesDeterministicSeed
    }
    public static let standard: RangeVisualIntent = try! RangeVisualIntent(materialRoles: RangeVisualRole.allCases, vegetationZones: ["sideBelts", "rearTreeWall", "specimenTrees", "teeLandscape"], elevationIntents: [try! RangeElevationIntent(style: .fieldSwells, suggestedHeightMeters: 0.7, suggestedHorizontalRadiusMeters: 60), try! RangeElevationIntent(style: .boundaryBerms, suggestedHeightMeters: 0.8, suggestedHorizontalRadiusMeters: 40)])
    private enum CodingKeys: String, CodingKey { case materialRoles, mowingBandDirectionRadians, mowingBandWidthMeters, mowingBandContrast, vegetationZones, elevationIntents, atmosphere, usesDeterministicSeed }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(materialRoles: c.decode([RangeVisualRole].self, forKey: .materialRoles), mowingBandDirectionRadians: c.decode(Double.self, forKey: .mowingBandDirectionRadians), mowingBandWidthMeters: c.decode(Double.self, forKey: .mowingBandWidthMeters), mowingBandContrast: c.decode(Double.self, forKey: .mowingBandContrast), vegetationZones: c.decode([String].self, forKey: .vegetationZones), elevationIntents: c.decode([RangeElevationIntent].self, forKey: .elevationIntents), atmosphere: c.decode(String.self, forKey: .atmosphere), usesDeterministicSeed: c.decode(Bool.self, forKey: .usesDeterministicSeed)) }
}

public struct RangeTeeComplex: Codable, Equatable, Sendable {
    public let launchOriginMeters: Vector3D
    public let deckBounds: RangeBounds2D
    public let stallCount: Int
    public let stallSpacingMeters: Double
    public let primaryStallIndex: Int
    public let dividerRole: RangeVisualRole
    public let ballStackRole: RangeVisualRole
    public init(launchOriginMeters: Vector3D, deckBounds: RangeBounds2D, stallCount: Int, stallSpacingMeters: Double, primaryStallIndex: Int, dividerRole: RangeVisualRole, ballStackRole: RangeVisualRole) throws {
        guard launchOriginMeters.isFinite else { throw RangeManifestError.nonFiniteValue }
        guard stallCount > 0 && stallSpacingMeters.isFinite && stallSpacingMeters > 0 && (0..<stallCount).contains(primaryStallIndex) else { throw RangeManifestError.invalidStallConfiguration }
        self.launchOriginMeters = launchOriginMeters; self.deckBounds = deckBounds; self.stallCount = stallCount; self.stallSpacingMeters = stallSpacingMeters; self.primaryStallIndex = primaryStallIndex; self.dividerRole = dividerRole; self.ballStackRole = ballStackRole
    }
    private enum CodingKeys: String, CodingKey { case launchOriginMeters, deckBounds, stallCount, stallSpacingMeters, primaryStallIndex, dividerRole, ballStackRole }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(launchOriginMeters: c.decode(Vector3D.self, forKey: .launchOriginMeters), deckBounds: c.decode(RangeBounds2D.self, forKey: .deckBounds), stallCount: c.decode(Int.self, forKey: .stallCount), stallSpacingMeters: c.decode(Double.self, forKey: .stallSpacingMeters), primaryStallIndex: c.decode(Int.self, forKey: .primaryStallIndex), dividerRole: c.decode(RangeVisualRole.self, forKey: .dividerRole), ballStackRole: c.decode(RangeVisualRole.self, forKey: .ballStackRole)) }
}

/// The source-qualified launch anchor shared by trajectory generation and
/// visual placement.  The imported Native29 scene keeps the measured source
/// seat and ball center alongside the gameplay ground origin; the renderer
/// applies the radius exactly once when placing the gameplay ball.
public struct RangeLaunchAnchor: Codable, Equatable, Sendable {
    public let groundPositionMeters: Vector3D
    public let ballCenterMeters: Vector3D
    public let ballRadiusMeters: Double
    public let sourceLaunchSeatMeters: Vector3D?
    public let sourceBallCenterMeters: Vector3D?
    public let sourceObjectIDs: [String]
    public let bayIndex: Int

    public init(groundPositionMeters: Vector3D,
                ballCenterMeters: Vector3D? = nil,
                ballRadiusMeters: Double = 0.02135,
                sourceLaunchSeatMeters: Vector3D? = nil,
                sourceBallCenterMeters: Vector3D? = nil,
                sourceObjectIDs: [String] = [],
                bayIndex: Int = 0) throws {
        let center = ballCenterMeters ?? groundPositionMeters + Vector3D(0, 0, ballRadiusMeters)
        let sourceCenter = sourceBallCenterMeters ?? sourceLaunchSeatMeters.map { $0 + Vector3D(0, 0, ballRadiusMeters) }
        let tolerance = 1e-6
        let valid = groundPositionMeters.isFinite && center.isFinite &&
            ballRadiusMeters.isFinite && ballRadiusMeters > 0 &&
            abs(center.x - groundPositionMeters.x) <= tolerance &&
            abs(center.y - groundPositionMeters.y) <= tolerance &&
            abs(center.z - groundPositionMeters.z - ballRadiusMeters) <= tolerance &&
            (sourceLaunchSeatMeters?.isFinite ?? true) &&
            (sourceCenter?.isFinite ?? true) &&
            (sourceLaunchSeatMeters == nil || (sourceCenter != nil &&
                abs(sourceCenter!.x - sourceLaunchSeatMeters!.x) <= tolerance &&
                abs(sourceCenter!.y - sourceLaunchSeatMeters!.y) <= tolerance &&
                abs(sourceCenter!.z - sourceLaunchSeatMeters!.z - ballRadiusMeters) <= tolerance)) &&
            bayIndex >= 0 && sourceObjectIDs.allSatisfy({ !$0.isEmpty })
        guard valid else {
            throw RangeManifestError.invalidPhysicsContract
        }
        self.groundPositionMeters = groundPositionMeters
        self.ballCenterMeters = center
        self.ballRadiusMeters = ballRadiusMeters
        self.sourceLaunchSeatMeters = sourceLaunchSeatMeters
        self.sourceBallCenterMeters = sourceCenter
        self.sourceObjectIDs = sourceObjectIDs
        self.bayIndex = bayIndex
    }

    private enum CodingKeys: String, CodingKey {
        case groundPositionMeters, ballCenterMeters, ballRadiusMeters
        case sourceLaunchSeatMeters, sourceBallCenterMeters, sourceObjectIDs, bayIndex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(groundPositionMeters: c.decode(Vector3D.self, forKey: .groundPositionMeters),
                      ballCenterMeters: c.decodeIfPresent(Vector3D.self, forKey: .ballCenterMeters),
                      ballRadiusMeters: c.decodeIfPresent(Double.self, forKey: .ballRadiusMeters) ?? 0.02135,
                      sourceLaunchSeatMeters: c.decodeIfPresent(Vector3D.self, forKey: .sourceLaunchSeatMeters),
                      sourceBallCenterMeters: c.decodeIfPresent(Vector3D.self, forKey: .sourceBallCenterMeters),
                      sourceObjectIDs: c.decodeIfPresent([String].self, forKey: .sourceObjectIDs) ?? [],
                      bayIndex: c.decodeIfPresent(Int.self, forKey: .bayIndex) ?? 0)
    }

    public static let native29: RangeLaunchAnchor = try! RangeLaunchAnchor(
        groundPositionMeters: Vector3D(-8.6, 0, 0),
        ballCenterMeters: Vector3D(-8.6, 0, 0.02135),
        ballRadiusMeters: 0.02135,
        sourceLaunchSeatMeters: Vector3D(-8.6, 0, 0.052435532212257385),
        sourceBallCenterMeters: Vector3D(-8.6, 0, 0.07378552854061127),
        sourceObjectIDs: ["GolfBag_User_ActiveBay", "BayAFrame_06", "GolfBallPyramid_06", "GolfBallTray_06", "TeeDeck_12x52m"],
        bayIndex: 6)
}

public enum RangeFlagColor: String, Codable, Equatable, Sendable { case red, white, blue, yellow, gold }
public struct RangeTarget: Codable, Equatable, Sendable {
    public let id: String
    public let nominalDistanceYards: Int
    public let flagColor: RangeFlagColor
    public let flagPositionMeters: TerrainPoint2D
    public let greenRegionID: String
    public let fringeRegionID: String
    public let bunkerRegionIDs: [String]
    public let visualElevationIntent: RangeElevationIntent
    public let holeCameraPresetID: String
    public init(id: String, nominalDistanceYards: Int, flagColor: RangeFlagColor, flagPositionMeters: TerrainPoint2D, greenRegionID: String, fringeRegionID: String, bunkerRegionIDs: [String], visualElevationIntent: RangeElevationIntent, holeCameraPresetID: String) throws {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RangeManifestError.emptyID }
        guard nominalDistanceYards > 0 && flagPositionMeters.isFinite else { throw RangeManifestError.nonFiniteValue }
        // Authored courses may have one, two, or three bunkers around a
        // target.  The original private preset happened to use two, but the
        // portable Northeast contract intentionally preserves the source
        // count instead of manufacturing a second region reference.
        guard !greenRegionID.isEmpty && !fringeRegionID.isEmpty && !holeCameraPresetID.isEmpty && bunkerRegionIDs.count <= 3 && bunkerRegionIDs.allSatisfy({ !$0.isEmpty }) else { throw RangeManifestError.unresolvedRegionReference(id) }
        self.id=id; self.nominalDistanceYards=nominalDistanceYards; self.flagColor=flagColor; self.flagPositionMeters=flagPositionMeters; self.greenRegionID=greenRegionID; self.fringeRegionID=fringeRegionID; self.bunkerRegionIDs=bunkerRegionIDs; self.visualElevationIntent=visualElevationIntent; self.holeCameraPresetID=holeCameraPresetID
    }
    private enum CodingKeys: String, CodingKey { case id, nominalDistanceYards, flagColor, flagPositionMeters, greenRegionID, fringeRegionID, bunkerRegionIDs, visualElevationIntent, holeCameraPresetID }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(id: c.decode(String.self, forKey: .id), nominalDistanceYards: c.decode(Int.self, forKey: .nominalDistanceYards), flagColor: c.decode(RangeFlagColor.self, forKey: .flagColor), flagPositionMeters: c.decode(TerrainPoint2D.self, forKey: .flagPositionMeters), greenRegionID: c.decode(String.self, forKey: .greenRegionID), fringeRegionID: c.decode(String.self, forKey: .fringeRegionID), bunkerRegionIDs: c.decode([String].self, forKey: .bunkerRegionIDs), visualElevationIntent: c.decode(RangeElevationIntent.self, forKey: .visualElevationIntent), holeCameraPresetID: c.decode(String.self, forKey: .holeCameraPresetID)) }
}

public struct RangeCameraPreset: Codable, Equatable, Sendable {
    public let id: String
    public let positionMeters: Vector3D
    public let lookAtMeters: Vector3D
    public let fieldOfViewDegrees: Double
    public let smoothingSeconds: Double
    public init(id: String, positionMeters: Vector3D, lookAtMeters: Vector3D, fieldOfViewDegrees: Double = 55, smoothingSeconds: Double = 0.2) throws {
        guard !id.isEmpty, positionMeters.isFinite, lookAtMeters.isFinite, fieldOfViewDegrees.isFinite && (1...179).contains(fieldOfViewDegrees), smoothingSeconds.isFinite && smoothingSeconds >= 0 else { throw RangeManifestError.nonFiniteValue }
        self.id=id; self.positionMeters=positionMeters; self.lookAtMeters=lookAtMeters; self.fieldOfViewDegrees=fieldOfViewDegrees; self.smoothingSeconds=smoothingSeconds
    }
    private enum CodingKeys: String, CodingKey { case id, positionMeters, lookAtMeters, fieldOfViewDegrees, smoothingSeconds }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(id: c.decode(String.self, forKey: .id), positionMeters: c.decode(Vector3D.self, forKey: .positionMeters), lookAtMeters: c.decode(Vector3D.self, forKey: .lookAtMeters), fieldOfViewDegrees: c.decode(Double.self, forKey: .fieldOfViewDegrees), smoothingSeconds: c.decode(Double.self, forKey: .smoothingSeconds)) }
}

public struct RangeQualityProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let vegetationDensity: Double
    public let shadowDistanceMeters: Double
    public let requestedFrameRate: Int
    public let environmentLighting: Bool
    public init(id: String, vegetationDensity: Double, shadowDistanceMeters: Double, requestedFrameRate: Int = 60, environmentLighting: Bool = true) throws {
        guard !id.isEmpty && vegetationDensity.isFinite && (0...1).contains(vegetationDensity) && shadowDistanceMeters.isFinite && shadowDistanceMeters >= 0 && [30, 60].contains(requestedFrameRate) else { throw RangeManifestError.nonFiniteValue }
        self.id=id; self.vegetationDensity=vegetationDensity; self.shadowDistanceMeters=shadowDistanceMeters; self.requestedFrameRate=requestedFrameRate; self.environmentLighting=environmentLighting
    }
    public static let performance: RangeQualityProfile = try! .init(id: "performance", vegetationDensity: 0.35, shadowDistanceMeters: 45, requestedFrameRate: 30, environmentLighting: false)
    public static let balanced: RangeQualityProfile = try! .init(id: "balanced", vegetationDensity: 0.65, shadowDistanceMeters: 75, requestedFrameRate: 60, environmentLighting: true)
    public static let quality: RangeQualityProfile = try! .init(id: "quality", vegetationDensity: 1, shadowDistanceMeters: 110, requestedFrameRate: 60, environmentLighting: true)
    private enum CodingKeys: String, CodingKey { case id, vegetationDensity, shadowDistanceMeters, requestedFrameRate, environmentLighting }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(id: c.decode(String.self, forKey: .id), vegetationDensity: c.decode(Double.self, forKey: .vegetationDensity), shadowDistanceMeters: c.decode(Double.self, forKey: .shadowDistanceMeters), requestedFrameRate: c.decode(Int.self, forKey: .requestedFrameRate), environmentLighting: c.decode(Bool.self, forKey: .environmentLighting)) }
}

public struct RangeAimSolution: Equatable, Sendable {
    public let teeOriginMeters: Vector3D
    public let flagPositionMeters: TerrainPoint2D
    public let distanceMeters: Double
    public let yawRadians: Double
    public init(teeOriginMeters: Vector3D, flagPositionMeters: TerrainPoint2D) throws {
        guard teeOriginMeters.isFinite && flagPositionMeters.isFinite else { throw RangeManifestError.nonFiniteValue }
        let dx = flagPositionMeters.x - teeOriginMeters.x, dy = flagPositionMeters.y - teeOriginMeters.y
        let distance = hypot(dx, dy)
        guard distance.isFinite && distance > 0 else { throw RangeManifestError.invalidBounds }
        self.teeOriginMeters=teeOriginMeters; self.flagPositionMeters=flagPositionMeters; self.distanceMeters=distance; self.yawRadians=atan2(dy, dx)
    }
    public init(teeOrigin: Vector3D, flagPosition: TerrainPoint2D) throws {
        try self.init(teeOriginMeters: teeOrigin, flagPositionMeters: flagPosition)
    }
    public func worldPosition(for local: Vector3D) -> Vector3D {
        let c=cos(yawRadians), s=sin(yawRadians)
        return Vector3D(teeOriginMeters.x + local.x*c - local.y*s, teeOriginMeters.y + local.x*s + local.y*c, local.z)
    }
    public func worldVector(for local: Vector3D) -> Vector3D {
        let c=cos(yawRadians), s=sin(yawRadians)
        return Vector3D(local.x*c - local.y*s, local.x*s + local.y*c, local.z)
    }
    public func worldVelocity(for local: Vector3D) -> Vector3D { worldVector(for: local) }
    public func worldAngularVelocity(for local: Vector3D) -> Vector3D { worldVector(for: local) }
    public func transformPosition(_ local: Vector3D) -> Vector3D { worldPosition(for: local) }
    public func transformVector(_ local: Vector3D) -> Vector3D { worldVector(for: local) }
}

extension RangeAimSolution: Codable {
    private enum CodingKeys: String, CodingKey { case teeOriginMeters, flagPositionMeters }
    public func encode(to encoder: Encoder) throws { var c = encoder.container(keyedBy: CodingKeys.self); try c.encode(teeOriginMeters, forKey: .teeOriginMeters); try c.encode(flagPositionMeters, forKey: .flagPositionMeters) }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(teeOriginMeters: c.decode(Vector3D.self, forKey: .teeOriginMeters), flagPositionMeters: c.decode(TerrainPoint2D.self, forKey: .flagPositionMeters)) }
}

public struct RangeSceneManifest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let id: String
    public let deterministicSeed: UInt64
    public let coordinateSystem: TrajectoryCoordinateSystem
    public let physicsMode: RangePhysicsMode
    public let playableBounds: RangeBounds2D
    public let sceneryBounds: RangeBounds2D
    public let teeComplex: RangeTeeComplex
    public let launchAnchor: RangeLaunchAnchor
    public let targets: [RangeTarget]
    public let terrainMap: TerrainSurfaceMap
    /// Imported Blender floor in world metres. It is absent for flat v1 and
    /// required for heightAwareV2; material/contact semantics stay in
    /// `terrainMap` so an importer can replace geometry independently.
    public let terrainMesh: TerrainTriangleMesh?
    public let visualIntent: RangeVisualIntent
    public let cameraPresets: [RangeCameraPreset]
    public let qualityProfiles: [RangeQualityProfile]
    public init(schemaVersion: Int, id: String, deterministicSeed: UInt64, coordinateSystem: TrajectoryCoordinateSystem, physicsMode: RangePhysicsMode, playableBounds: RangeBounds2D, sceneryBounds: RangeBounds2D, teeComplex: RangeTeeComplex, launchAnchor: RangeLaunchAnchor? = nil, targets: [RangeTarget], terrainMap: TerrainSurfaceMap, terrainMesh: TerrainTriangleMesh? = nil, visualIntent: RangeVisualIntent, cameraPresets: [RangeCameraPreset], qualityProfiles: [RangeQualityProfile]) throws {
        let anchor = try launchAnchor ?? RangeLaunchAnchor(groundPositionMeters: teeComplex.launchOriginMeters, sourceObjectIDs: ["legacy.teeComplex"], bayIndex: teeComplex.primaryStallIndex)
        guard anchor.groundPositionMeters == teeComplex.launchOriginMeters else {
            throw RangeManifestError.invalidPhysicsContract
        }
        guard (schemaVersion == 1 && physicsMode == .flatV1 && terrainMesh == nil) || (schemaVersion == 2 && physicsMode == .heightAwareV2 && terrainMesh != nil) else {
            if schemaVersion != 1 && schemaVersion != 2 { throw RangeManifestError.unsupportedSchemaVersion(schemaVersion) }
            throw RangeManifestError.invalidPhysicsContract
        }
        if physicsMode == .flatV1 {
            guard abs(teeComplex.launchOriginMeters.z) <= 1e-12 else { throw RangeManifestError.invalidElevation }
        } else if launchAnchor != nil, launchAnchor?.sourceObjectIDs != ["legacy.teeComplex"] {
            guard let terrainMesh,
                  let teeFloor = terrainMesh.sample(at: TerrainPoint2D(teeComplex.launchOriginMeters.x, teeComplex.launchOriginMeters.y)),
                  teeComplex.launchOriginMeters.z >= teeFloor.heightMeters - 1e-9 else {
                throw RangeManifestError.invalidPhysicsContract
            }
        }
        if let terrainMesh {
            let requiredCoverage = [playableBounds.minimum, TerrainPoint2D(playableBounds.minimum.x, playableBounds.maximum.y), TerrainPoint2D(playableBounds.maximum.x, playableBounds.minimum.y), playableBounds.maximum, TerrainPoint2D(teeComplex.launchOriginMeters.x, teeComplex.launchOriginMeters.y)]
            guard requiredCoverage.allSatisfy({ terrainMesh.sample(at: $0) != nil }) else { throw RangeManifestError.invalidPhysicsContract }
        }
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RangeManifestError.emptyID }
        guard sceneryBounds.contains(playableBounds.minimum) && sceneryBounds.contains(playableBounds.maximum) else { throw RangeManifestError.invalidBounds }
        guard targets.allSatisfy({ playableBounds.contains($0.flagPositionMeters) }) else { throw RangeManifestError.targetOutsidePlayableBounds("flag") }
        let targetIDs = targets.map(\.id); guard Set(targetIDs).count == targetIDs.count else { throw RangeManifestError.duplicateID("target") }
        let cameraIDs = cameraPresets.map(\.id); guard Set(cameraIDs).count == cameraIDs.count else { throw RangeManifestError.duplicateID("camera") }
        let regionIDs = Set(terrainMap.regions.map(\.id))
        for target in targets {
            guard regionIDs.contains(target.greenRegionID), regionIDs.contains(target.fringeRegionID), target.bunkerRegionIDs.allSatisfy(regionIDs.contains) else { throw RangeManifestError.unresolvedRegionReference(target.id) }
            guard target.greenRegionID != target.fringeRegionID, Set(target.bunkerRegionIDs).count == target.bunkerRegionIDs.count,
                  !target.bunkerRegionIDs.contains(target.greenRegionID), !target.bunkerRegionIDs.contains(target.fringeRegionID) else { throw RangeManifestError.duplicateID(target.id) }
            guard terrainMap.regions.first(where: { $0.id == target.greenRegionID })?.profile.kind == .green,
                  terrainMap.regions.first(where: { $0.id == target.fringeRegionID })?.profile.kind == .fringe,
                  target.bunkerRegionIDs.allSatisfy({ bunkerID in terrainMap.regions.first(where: { region in region.id == bunkerID })?.profile.kind == .sand }) else { throw RangeManifestError.unresolvedRegionReference(target.id) }
            guard cameraIDs.contains(target.holeCameraPresetID) else { throw RangeManifestError.unresolvedCameraReference(target.holeCameraPresetID) }
            guard target.visualElevationIntent.suggestedHeightMeters >= 0 else { throw RangeManifestError.invalidElevation }
        }
        let qualityIDs = Set(qualityProfiles.map(\.id)); for required in ["performance", "balanced", "quality"] where !qualityIDs.contains(required) { throw RangeManifestError.missingQualityProfile(required) }
        guard qualityProfiles.count == qualityIDs.count else { throw RangeManifestError.duplicateID("quality") }
        self.schemaVersion=schemaVersion; self.id=id; self.deterministicSeed=deterministicSeed; self.coordinateSystem=coordinateSystem; self.physicsMode=physicsMode; self.playableBounds=playableBounds; self.sceneryBounds=sceneryBounds; self.teeComplex=teeComplex; self.launchAnchor=anchor; self.targets=targets; self.terrainMap=terrainMap; self.terrainMesh=terrainMesh; self.visualIntent=visualIntent; self.cameraPresets=cameraPresets; self.qualityProfiles=qualityProfiles
    }

    public init(schemaVersion: Int, id: String, deterministicSeed: UInt64, coordinateSystem: TrajectoryCoordinateSystem, physicsMode: RangePhysicsMode, playableBounds: RangeBounds2D, sceneryBounds: RangeBounds2D, teeComplex: RangeTeeComplex, launchAnchor: RangeLaunchAnchor? = nil, targets: [RangeTarget], terrainMap: TerrainSurfaceMap, visualIntent: RangeVisualIntent, cameraPresets: [RangeCameraPreset], qualityProfiles: [RangeQualityProfile]) throws {
        try self.init(schemaVersion: schemaVersion, id: id, deterministicSeed: deterministicSeed, coordinateSystem: coordinateSystem, physicsMode: physicsMode, playableBounds: playableBounds, sceneryBounds: sceneryBounds, teeComplex: teeComplex, launchAnchor: launchAnchor, targets: targets, terrainMap: terrainMap, terrainMesh: nil, visualIntent: visualIntent, cameraPresets: cameraPresets, qualityProfiles: qualityProfiles)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(schemaVersion: c.decode(Int.self, forKey: .schemaVersion), id: c.decode(String.self, forKey: .id), deterministicSeed: c.decode(UInt64.self, forKey: .deterministicSeed), coordinateSystem: c.decode(TrajectoryCoordinateSystem.self, forKey: .coordinateSystem), physicsMode: c.decode(RangePhysicsMode.self, forKey: .physicsMode), playableBounds: c.decode(RangeBounds2D.self, forKey: .playableBounds), sceneryBounds: c.decode(RangeBounds2D.self, forKey: .sceneryBounds), teeComplex: c.decode(RangeTeeComplex.self, forKey: .teeComplex), launchAnchor: c.decodeIfPresent(RangeLaunchAnchor.self, forKey: .launchAnchor), targets: c.decode([RangeTarget].self, forKey: .targets), terrainMap: c.decode(TerrainSurfaceMap.self, forKey: .terrainMap), terrainMesh: c.decodeIfPresent(TerrainTriangleMesh.self, forKey: .terrainMesh), visualIntent: c.decode(RangeVisualIntent.self, forKey: .visualIntent), cameraPresets: c.decode([RangeCameraPreset].self, forKey: .cameraPresets), qualityProfiles: c.decode([RangeQualityProfile].self, forKey: .qualityProfiles))
    }
    private enum CodingKeys: String, CodingKey { case schemaVersion, id, deterministicSeed, coordinateSystem, physicsMode, playableBounds, sceneryBounds, teeComplex, launchAnchor, targets, terrainMap, terrainMesh, visualIntent, cameraPresets, qualityProfiles }

    public var terrainContract: TerrainContract? {
        guard let terrainMesh else { return nil }
        let rollPolicy: TerrainRollPolicy = id == "ops.northeast.challenge.v1"
            ? .challengeGradeAware
            : .standard
        return TerrainContract(surfaceMap: terrainMap, floorMesh: terrainMesh, rollPolicy: rollPolicy)
    }

    /// Cup centres are derived from the authored target coordinates and floor
    /// mesh.  This keeps the JSON contract authoritative while ensuring the
    /// physics cup sits on the same triangle as the rendered green.
    public var northeastHoles: [NortheastRangeHole] {
        guard let terrainMesh else { return [] }
        return targets.compactMap { target in
            guard let sample = terrainMesh.sample(at: target.flagPositionMeters) else { return nil }
            return NortheastRangeHole(id: "cup.\(target.id)", targetID: target.id,
                                      centerMeters: sample.position)
        }
    }
}
