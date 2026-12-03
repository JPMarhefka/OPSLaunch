// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The three portable Northeast scene identities. They are deliberately
/// separate from the historical private-course manifest so selecting a
/// validation scene cannot rewrite a user's saved classic target/camera.
public enum NortheastRangeSceneID: String, Codable, Equatable, Hashable, Sendable, CaseIterable, Identifiable {
    case flatPractice = "flat-practice"
    case targetRange = "target-range"
    case challengeRange = "challenge-range"

    public var id: String { rawValue }

    /// The stable user-facing label. Keep this separate from `rawValue` so
    /// saved preferences, logs, and wire-adjacent diagnostics remain stable.
    public var displayName: String {
        switch self {
        case .flatPractice: return "Warm-Up"
        case .targetRange: return "Target Practice"
        case .challengeRange: return "Challenge Range"
        }
    }
}

public struct NortheastRangeAssetContract: Equatable, Sendable {
    public static let relativeDirectory = "RangeAssets/Northeast"
    public static let flatPracticeFilename = "FlatPractice.usdz"
    public static let targetRangeFilename = "TargetRange.usdz"
    public static let challengeRangeFilename = "ChallengeRange.usdz"
    public static let golfBallFilename = "GolfBall.usdz"
    public static let targetGeometryFilename = "target-range-geometry.json"
    public static let challengeGeometryFilename = "challenge-range-geometry.json"

    public init() {}

    public func relativePath(for scene: NortheastRangeSceneID) -> String {
        let filename: String
        switch scene {
        case .flatPractice: filename = Self.flatPracticeFilename
        case .targetRange: filename = Self.targetRangeFilename
        case .challengeRange: filename = Self.challengeRangeFilename
        }
        return "\(Self.relativeDirectory)/\(filename)"
    }

    public func geometryRelativePath(for scene: NortheastRangeSceneID) -> String? {
        let filename: String
        switch scene {
        case .flatPractice: return nil
        case .targetRange: filename = Self.targetGeometryFilename
        case .challengeRange: filename = Self.challengeGeometryFilename
        }
        return "\(Self.relativeDirectory)/\(filename)"
    }

    /// Shared dynamic shot-ball art is kept outside each authored course so a
    /// viewport loads one small resource per lifecycle and static scenery never
    /// owns the gameplay ball.
    public var golfBallRelativePath: String {
        "\(Self.relativeDirectory)/\(Self.golfBallFilename)"
    }
}

public enum NortheastRangeGeometryError: Error, Equatable, Sendable {
    case invalidRoot
    case invalidFloor
    case invalidOutsideBehavior
    case invalidRegion(String)
    case duplicateRegionID(String)
    case invalidRegionKind(String)
    case invalidTargetSet
    case invalidTarget(String)
    case targetSurfaceMismatch(String)
    case targetRadialError(String)
    case invalidFlagElevation(String)
    case invalidTeeElevation
    case invalidCoverage
    case invalidMesh(TerrainTriangleMeshError)
    case invalidManifest(RangeManifestError)
    case missingRequiredSurface(GroundSurfaceKind)
    case forbiddenSurface(GroundSurfaceKind)
}

/// Codable representation of the Windows-authored geometry contract.  JSON
/// stays intentionally small: USDZ owns static visuals, while this document
/// owns the exact floor, surface IDs, and target metadata used by physics.
public struct NortheastRangeGeometryDocument: Codable, Equatable, Sendable {
    public struct Floor: Codable, Equatable, Sendable {
        public let vertices: [Vector3D]
        public let indices: [UInt32]
        public let outsideBehavior: TerrainMeshOutsideBehavior

        public init(vertices: [Vector3D], indices: [UInt32], outsideBehavior: TerrainMeshOutsideBehavior = .reject) {
            self.vertices = vertices
            self.indices = indices
            self.outsideBehavior = outsideBehavior
        }

        private enum CodingKeys: String, CodingKey { case vertices, indices, outsideBehavior }
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let behavior = try container.decodeIfPresent(TerrainMeshOutsideBehavior.self, forKey: .outsideBehavior) ?? .reject
            self.init(vertices: try container.decode([Vector3D].self, forKey: .vertices),
                      indices: try container.decode([UInt32].self, forKey: .indices),
                      outsideBehavior: behavior)
        }
    }

    public struct Region: Codable, Equatable, Sendable {
        public let id: String
        public let kind: GroundSurfaceKind
        public let priority: Int
        public let points: [TerrainPoint2D]

        public init(id: String, kind: GroundSurfaceKind, priority: Int, points: [TerrainPoint2D]) {
            self.id = id
            self.kind = kind
            self.priority = priority
            self.points = points
        }
    }

    public struct Flag: Codable, Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let z: Double?

        public init(x: Double, y: Double, z: Double? = nil) {
            self.x = x
            self.y = y
            self.z = z
        }
    }

    public struct Target: Codable, Equatable, Sendable {
        public let id: String
        public let yards: Int
        public let flag: Flag
        public let greenRegionID: String
        public let fringeRegionID: String
        public let bunkerRegionIDs: [String]

        public init(id: String, yards: Int, flag: Flag,
                    greenRegionID: String, fringeRegionID: String,
                    bunkerRegionIDs: [String]) {
            self.id = id
            self.yards = yards
            self.flag = flag
            self.greenRegionID = greenRegionID
            self.fringeRegionID = fringeRegionID
            self.bunkerRegionIDs = bunkerRegionIDs
        }
    }

    public let floor: Floor
    public let regions: [Region]
    public let targets: [Target]

    public init(floor: Floor, regions: [Region], targets: [Target]) {
        self.floor = floor
        self.regions = regions
        self.targets = targets
    }
}

public struct NortheastRangeGeometryValidator: Sendable {
    public static let expectedTargetIDs = ["red", "white", "blue", "yellow", "gold"]
    public static let expectedYardages = [100, 150, 200, 250, 300]
    public static let expectedFlags: [String: TerrainPoint2D] = [
        "red": TerrainPoint2D(88.536399, 22.86),
        "white": TerrainPoint2D(135.241584, -22.86),
        "blue": TerrainPoint2D(180.810895, 27.432),
        "yellow": TerrainPoint2D(226.948112, -27.432),
        "gold": TerrainPoint2D(274.32, 0)
    ]

    public init() {}

    public func validate(_ document: NortheastRangeGeometryDocument,
                         scene: NortheastRangeSceneID = .challengeRange) throws -> TerrainTriangleMesh {
        guard !document.regions.isEmpty, !document.targets.isEmpty else { throw NortheastRangeGeometryError.invalidRoot }
        guard document.floor.outsideBehavior == .reject else { throw NortheastRangeGeometryError.invalidOutsideBehavior }
        let mesh: TerrainTriangleMesh
        do {
            mesh = try TerrainTriangleMesh(vertices: document.floor.vertices,
                                           indices: document.floor.indices,
                                           outsideBehavior: document.floor.outsideBehavior)
        } catch let error as TerrainTriangleMeshError {
            throw NortheastRangeGeometryError.invalidMesh(error)
        }

        var regionIDs = Set<String>()
        for region in document.regions {
            guard region.points.count >= 3,
                  !region.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  region.points.allSatisfy(\.isFinite) else {
                throw NortheastRangeGeometryError.invalidRegion(region.id)
            }
            guard regionIDs.insert(region.id).inserted else {
                throw NortheastRangeGeometryError.duplicateRegionID(region.id)
            }
            let expectedPriority: Int
            switch region.kind {
            case .fairway: expectedPriority = 10
            case .fringe: expectedPriority = 20
            case .green: expectedPriority = 30
            case .sand: expectedPriority = 40
            case .water: expectedPriority = 50
            case .rough: expectedPriority = 0
            }
            guard region.priority == expectedPriority else {
                throw NortheastRangeGeometryError.invalidRegion(region.id)
            }
        }

        let regionKinds = Set(document.regions.map(\.kind))
        switch scene {
        case .flatPractice:
            break
        case .targetRange:
            guard regionKinds.contains(.green), regionKinds.contains(.sand) else {
                throw NortheastRangeGeometryError.missingRequiredSurface(regionKinds.contains(.green) ? .sand : .green)
            }
            guard !regionKinds.contains(.water) else {
                throw NortheastRangeGeometryError.forbiddenSurface(.water)
            }
        case .challengeRange:
            guard regionKinds.contains(.green), regionKinds.contains(.sand), regionKinds.contains(.water) else {
                if !regionKinds.contains(.water) { throw NortheastRangeGeometryError.missingRequiredSurface(.water) }
                if !regionKinds.contains(.green) { throw NortheastRangeGeometryError.missingRequiredSurface(.green) }
                throw NortheastRangeGeometryError.missingRequiredSurface(.sand)
            }
        }

        guard let teeSample = mesh.sample(at: TerrainPoint2D(0, 0)), abs(teeSample.heightMeters) <= 0.01 else {
            throw NortheastRangeGeometryError.invalidTeeElevation
        }

        guard document.targets.count == Self.expectedTargetIDs.count,
              Set(document.targets.map(\.id)) == Set(Self.expectedTargetIDs) else {
            throw NortheastRangeGeometryError.invalidTargetSet
        }
        for target in document.targets {
            guard let targetIndex = Self.expectedTargetIDs.firstIndex(of: target.id),
                  targetIndex < Self.expectedYardages.count,
                  let expectedYardage = Optional(Self.expectedYardages[targetIndex]),
                  target.yards == expectedYardage,
                  let expected = Self.expectedFlags[target.id],
                  target.flag.x.isFinite, target.flag.y.isFinite,
                  target.flag.z.map(\.isFinite) ?? true else {
                throw NortheastRangeGeometryError.invalidTarget(target.id)
            }
            guard hypot(target.flag.x - expected.x, target.flag.y - expected.y) <= 0.01 else {
                throw NortheastRangeGeometryError.targetRadialError(target.id)
            }
            guard regionIDs.contains(target.greenRegionID),
                  regionIDs.contains(target.fringeRegionID),
                  target.bunkerRegionIDs.allSatisfy(regionIDs.contains) else {
                throw NortheastRangeGeometryError.invalidTarget(target.id)
            }
            let flagPoint = TerrainPoint2D(target.flag.x, target.flag.y)
            let highestPriorityRegion = document.regions
                .filter { $0.points.count >= 3 && TerrainRegionShape.polygon(vertices: $0.points).contains(flagPoint) }
                .max { lhs, rhs in lhs.priority < rhs.priority }
            guard highestPriorityRegion?.id == target.greenRegionID,
                  highestPriorityRegion?.kind == .green else {
                throw NortheastRangeGeometryError.targetSurfaceMismatch(target.id)
            }
            guard let floorSample = mesh.sample(at: TerrainPoint2D(target.flag.x, target.flag.y)) else {
                throw NortheastRangeGeometryError.invalidCoverage
            }
            if let flagZ = target.flag.z, abs(flagZ - floorSample.heightMeters) > 0.01 {
                throw NortheastRangeGeometryError.invalidFlagElevation(target.id)
            }
        }

        let floorBounds = mesh.xyBounds
        let requiredPoints = [
            TerrainPoint2D(0, 0),
            floorBounds.minimum,
            TerrainPoint2D(floorBounds.minimum.x, floorBounds.maximum.y),
            TerrainPoint2D(floorBounds.maximum.x, floorBounds.minimum.y),
            floorBounds.maximum
        ] + document.targets.map { TerrainPoint2D($0.flag.x, $0.flag.y) }
        guard requiredPoints.allSatisfy({ mesh.sample(at: $0) != nil }) else {
            throw NortheastRangeGeometryError.invalidCoverage
        }
        return mesh
    }
}

public enum NortheastRangeSceneLoader {
    public static let assetContract = NortheastRangeAssetContract()

    public static func decodeGeometry(_ data: Data) throws -> NortheastRangeGeometryDocument {
        do {
            return try JSONDecoder().decode(NortheastRangeGeometryDocument.self, from: data)
        } catch {
            throw NortheastRangeGeometryError.invalidRoot
        }
    }

    public static func loadGeometry(_ data: Data, scene: NortheastRangeSceneID) throws -> RangeSceneManifest {
        guard scene != .flatPractice else { throw NortheastRangeGeometryError.invalidRoot }
        let document = try decodeGeometry(data)
        let mesh = try NortheastRangeGeometryValidator().validate(document, scene: scene)
        return try makeManifest(document: document, mesh: mesh, sceneID: scene)
    }

    public static func loadGeometry(from url: URL, scene: NortheastRangeSceneID) throws -> RangeSceneManifest {
        try loadGeometry(Data(contentsOf: url, options: [.mappedIfSafe]), scene: scene)
    }

    public static func manifest(for scene: NortheastRangeSceneID, bundle: Bundle = .main) throws -> RangeSceneManifest {
        guard let relative = assetContract.geometryRelativePath(for: scene) else {
            return flatPracticeManifest()
        }
        let path = relative as NSString
        let filename = (path.deletingPathExtension as NSString).lastPathComponent
        guard let url = bundle.url(forResource: filename,
                                   withExtension: "json",
                                   subdirectory: path.deletingLastPathComponent) else {
            throw NortheastRangeGeometryError.invalidRoot
        }
        return try loadGeometry(from: url, scene: scene)
    }

    public static func portableAssetURL(for scene: NortheastRangeSceneID,
                                        bundle: Bundle = .main) -> URL? {
        let path = assetContract.relativePath(for: scene) as NSString
        return bundle.url(forResource: (path.deletingPathExtension as NSString).lastPathComponent,
                          withExtension: path.pathExtension,
                          subdirectory: path.deletingLastPathComponent)
    }

    /// Flat Practice is complete without any authored files.  It has the
    /// exact Northeast target layout, a zero-elevation tee, and a uniform
    /// fairway physics route; the procedural viewport remains the fallback
    /// when FlatPractice.usdz is not staged yet.
    public static func flatPracticeManifest() -> RangeSceneManifest {
        RangeSceneManifest.northeastFlatPractice
    }

    private static func makeManifest(document: NortheastRangeGeometryDocument,
                                     mesh: TerrainTriangleMesh,
                                     sceneID: NortheastRangeSceneID) throws -> RangeSceneManifest {
        let bounds = try RangeBounds2D(minimum: mesh.xyBounds.minimum, maximum: mesh.xyBounds.maximum)
        let regions = try document.regions.map { region in
            try TerrainSurfaceRegion(id: region.id, priority: region.priority,
                                     shape: .polygon(vertices: region.points),
                                     profile: profile(for: region.kind))
        }
        let map = try TerrainSurfaceMap(defaultProfile: .rough, regions: regions)
        let teeDeck = try RangeBounds2D(minimum: TerrainPoint2D(-12, -26), maximum: TerrainPoint2D(12, 26))
        let tee = try RangeTeeComplex(launchOriginMeters: .zero,
                                      deckBounds: teeDeck,
                                      stallCount: 13,
                                      stallSpacingMeters: 3.66,
                                      primaryStallIndex: 6,
                                      dividerRole: .woodDivider,
                                      ballStackRole: .ballStack)
        let elevation = try RangeElevationIntent(style: .greenCrown,
                                                  suggestedHeightMeters: 0.45,
                                                  suggestedHorizontalRadiusMeters: 16)
        var cameras = try cameraPresets(targets: document.targets)
        let targets = try document.targets.map { target -> RangeTarget in
            guard let color = RangeFlagColor(rawValue: target.id) else {
                throw NortheastRangeGeometryError.invalidTarget(target.id)
            }
            return try RangeTarget(id: target.id,
                                   nominalDistanceYards: target.yards,
                                   flagColor: color,
                                   flagPositionMeters: TerrainPoint2D(target.flag.x, target.flag.y),
                                   greenRegionID: target.greenRegionID,
                                   fringeRegionID: target.fringeRegionID,
                                   bunkerRegionIDs: target.bunkerRegionIDs,
                                   visualElevationIntent: elevation,
                                   holeCameraPresetID: "camera.hole.\(target.id)")
        }
        cameras += try [
            RangeCameraPreset(id: "camera.tee", positionMeters: Vector3D(-8, 0, 3.4), lookAtMeters: Vector3D(80, 0, 0), fieldOfViewDegrees: 45, smoothingSeconds: 0.18),
            RangeCameraPreset(id: "camera.follow", positionMeters: Vector3D(-5, 0, 1.8), lookAtMeters: Vector3D(115, 0, 20), fieldOfViewDegrees: 45, smoothingSeconds: 0.12),
            RangeCameraPreset(id: "camera.landing", positionMeters: Vector3D(12, -10, 4), lookAtMeters: Vector3D(182.88, 0, 0.7), fieldOfViewDegrees: 45, smoothingSeconds: 0.12),
            RangeCameraPreset(id: "camera.overhead", positionMeters: Vector3D(173.736, 0, 248.066), lookAtMeters: Vector3D(173.736, 0, 0), fieldOfViewDegrees: 45, smoothingSeconds: 0.2)
        ]
        let manifestID: String
        switch sceneID {
        case .flatPractice: manifestID = "ops.northeast.flat.v1"
        case .targetRange: manifestID = "ops.northeast.target.v1"
        case .challengeRange: manifestID = "ops.northeast.challenge.v1"
        }
        return try RangeSceneManifest(schemaVersion: 2,
                                      id: manifestID,
                                      deterministicSeed: 0x4E4F525448454153,
                                      coordinateSystem: .targetLineSI,
                                      physicsMode: .heightAwareV2,
                                      playableBounds: bounds,
                                      sceneryBounds: bounds,
                                      teeComplex: tee,
                                      launchAnchor: try RangeLaunchAnchor(groundPositionMeters: .zero, sourceObjectIDs: ["northeast.tee"]),
                                      targets: targets,
                                      terrainMap: map,
                                      terrainMesh: mesh,
                                      visualIntent: .standard,
                                      cameraPresets: cameras,
                                      qualityProfiles: [.performance, .balanced, .quality])
    }

    private static func profile(for kind: GroundSurfaceKind) -> GroundSurfaceProfile {
        switch kind {
        case .fairway: return .fairway
        case .fringe: return .fringe
        case .green: return .green
        case .rough: return .rough
        case .sand: return .sand
        case .water: return .water
        }
    }

    private static func cameraPresets(targets: [NortheastRangeGeometryDocument.Target]) throws -> [RangeCameraPreset] {
        try targets.map { target in
            try RangeCameraPreset(id: "camera.hole.\(target.id)",
                                  positionMeters: Vector3D(target.flag.x - 18, target.flag.y - 12, 9),
                                  lookAtMeters: Vector3D(target.flag.x, target.flag.y, 1),
                                  fieldOfViewDegrees: 45,
                                  smoothingSeconds: 0.15)
        }
    }
}

public extension RangeSceneManifest {
    /// Stable app-side Flat Practice manifest.  The target regions exist only
    /// to satisfy the shared target contract; flat playback deliberately uses
    /// a uniform fairway profile and the renderer does not draw these regions.
    static let northeastFlatPractice: RangeSceneManifest = {
        let playable = try! RangeBounds2D(minimum: TerrainPoint2D(-18.288, -91.44), maximum: TerrainPoint2D(365.76, 91.44))
        let scenery = try! RangeBounds2D(minimum: TerrainPoint2D(-73.152, -140), maximum: TerrainPoint2D(420, 140))
        let teeDeck = try! RangeBounds2D(minimum: TerrainPoint2D(-12, -26), maximum: TerrainPoint2D(12, 26))
        let tee = try! RangeTeeComplex(launchOriginMeters: .zero, deckBounds: teeDeck, stallCount: 13, stallSpacingMeters: 3.66, primaryStallIndex: 6, dividerRole: .woodDivider, ballStackRole: .ballStack)
        let elevation = try! RangeElevationIntent(style: .level, suggestedHeightMeters: 0, suggestedHorizontalRadiusMeters: 1)
        let fairway = try! TerrainSurfaceRegion(id: "fairway.northeast", priority: 10, shape: .rectangle(minimum: playable.minimum, maximum: playable.maximum), profile: .fairway)
        var regions = [fairway]
        var targets: [RangeTarget] = []
        let data: [(String, RangeFlagColor, Int, Double, Double)] = [
            ("red", .red, 100, 88.536399, 22.86),
            ("white", .white, 150, 135.241584, -22.86),
            ("blue", .blue, 200, 180.810895, 27.432),
            ("yellow", .yellow, 250, 226.948112, -27.432),
            ("gold", .gold, 300, 274.32, 0)
        ]
        for (id, color, yards, x, y) in data {
            let point = TerrainPoint2D(x, y)
            let greenID = "virtual.green.\(id)", fringeID = "virtual.fringe.\(id)", bunkerA = "virtual.bunker.\(id).a", bunkerB = "virtual.bunker.\(id).b"
            // These are never sampled by flat physics or drawn by Flat's
            // renderer, but maintain the shared target-reference invariant.
            regions.append(try! TerrainSurfaceRegion(id: greenID, priority: 30, shape: .circle(center: point, radius: 0.5), profile: .green))
            regions.append(try! TerrainSurfaceRegion(id: fringeID, priority: 20, shape: .circle(center: point, radius: 0.8), profile: .fringe))
            regions.append(try! TerrainSurfaceRegion(id: bunkerA, priority: 40, shape: .circle(center: TerrainPoint2D(x + 3, y + 3), radius: 0.1), profile: .sand))
            regions.append(try! TerrainSurfaceRegion(id: bunkerB, priority: 40, shape: .circle(center: TerrainPoint2D(x - 3, y - 3), radius: 0.1), profile: .sand))
            targets.append(try! RangeTarget(id: id, nominalDistanceYards: yards, flagColor: color, flagPositionMeters: point, greenRegionID: greenID, fringeRegionID: fringeID, bunkerRegionIDs: [bunkerA, bunkerB], visualElevationIntent: elevation, holeCameraPresetID: "camera.hole.\(id)"))
        }
        var cameras = targets.map { target in
            try! RangeCameraPreset(id: target.holeCameraPresetID, positionMeters: Vector3D(target.flagPositionMeters.x - 18, target.flagPositionMeters.y - 12, 9), lookAtMeters: Vector3D(target.flagPositionMeters.x, target.flagPositionMeters.y, 1), fieldOfViewDegrees: 45, smoothingSeconds: 0.15)
        }
        cameras += [
            try! RangeCameraPreset(id: "camera.tee", positionMeters: Vector3D(-8, 0, 3.4), lookAtMeters: Vector3D(80, 0, 0), fieldOfViewDegrees: 45, smoothingSeconds: 0.18),
            try! RangeCameraPreset(id: "camera.follow", positionMeters: Vector3D(-5, 0, 1.8), lookAtMeters: Vector3D(115, 0, 20), fieldOfViewDegrees: 45, smoothingSeconds: 0.12),
            try! RangeCameraPreset(id: "camera.landing", positionMeters: Vector3D(12, -10, 4), lookAtMeters: Vector3D(182.88, 0, 0.7), fieldOfViewDegrees: 45, smoothingSeconds: 0.12),
            try! RangeCameraPreset(id: "camera.overhead", positionMeters: Vector3D(173.736, 0, 248.066), lookAtMeters: Vector3D(173.736, 0, 0), fieldOfViewDegrees: 45, smoothingSeconds: 0.2)
        ]
        return try! RangeSceneManifest(schemaVersion: 1, id: "ops.northeast.flat.v1", deterministicSeed: 0x4E4F525448454153, coordinateSystem: .targetLineSI, physicsMode: .flatV1, playableBounds: playable, sceneryBounds: scenery, teeComplex: tee, targets: targets, terrainMap: try! TerrainSurfaceMap(defaultProfile: .fairway, regions: regions), visualIntent: .standard, cameraPresets: cameras, qualityProfiles: [.performance, .balanced, .quality])
    }()
}
