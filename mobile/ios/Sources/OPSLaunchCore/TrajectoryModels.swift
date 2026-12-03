// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct Vector3D: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double

    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
    public init(_ x: Double, _ y: Double, _ z: Double) { self.init(x: x, y: y, z: z) }
    public static let zero = Vector3D(x: 0, y: 0, z: 0)
    public var magnitude: Double { (x*x + y*y + z*z).squareRoot() }
    public var horizontalMagnitude: Double { (x*x + y*y).squareRoot() }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public func normalized() -> Vector3D? { let m = magnitude; return m > 0 && m.isFinite ? self / m : nil }
    public func dot(_ other: Vector3D) -> Double { x*other.x + y*other.y + z*other.z }
    public func cross(_ other: Vector3D) -> Vector3D {
        Vector3D(x: y*other.z-z*other.y, y: z*other.x-x*other.z, z: x*other.y-y*other.x)
    }
    public static func +(lhs: Vector3D, rhs: Vector3D) -> Vector3D { Vector3D(x: lhs.x+rhs.x, y: lhs.y+rhs.y, z: lhs.z+rhs.z) }
    public static func -(lhs: Vector3D, rhs: Vector3D) -> Vector3D { Vector3D(x: lhs.x-rhs.x, y: lhs.y-rhs.y, z: lhs.z-rhs.z) }
    public static prefix func -(v: Vector3D) -> Vector3D { Vector3D(x: -v.x, y: -v.y, z: -v.z) }
    public static func *(lhs: Vector3D, rhs: Double) -> Vector3D { Vector3D(x: lhs.x*rhs, y: lhs.y*rhs, z: lhs.z*rhs) }
    public static func *(lhs: Double, rhs: Vector3D) -> Vector3D { rhs * lhs }
    public static func /(lhs: Vector3D, rhs: Double) -> Vector3D { Vector3D(x: lhs.x/rhs, y: lhs.y/rhs, z: lhs.z/rhs) }
}

public enum TrajectoryPhase: String, Codable, Equatable, Sendable { case flight, bounce, roll, stopped }

/// Discrete contact markers carried with a trajectory point.  These are
/// intentionally separate from `TrajectoryPhase`: a pole or fabric hit is a
/// flight event, while a hole capture is a terminal ground event.
public enum TrajectoryInteractionKind: String, Codable, Equatable, Sendable {
    case bounceContact
    case poleContact
    case clothContact
    case holeCapture
}

public struct TrajectoryPoint: Codable, Equatable, Sendable {
    public let timeSeconds: Double
    public let positionMeters: Vector3D
    public let velocityMetersPerSecond: Vector3D
    public let spinRPM: Double
    public let phase: TrajectoryPhase
    /// Optional full angular velocity for renderer playback. Historical
    /// points decode with nil and never fabricate an axis.
    public let angularVelocityRadiansPerSecond: Vector3D?
    /// Ground-only metadata; airborne and historical points keep these nil.
    public let surfaceKind: GroundSurfaceKind?
    public let terrainRegionID: String?
    public let interaction: TrajectoryInteractionKind?
    public init(timeSeconds: Double, positionMeters: Vector3D, velocityMetersPerSecond: Vector3D,
                spinRPM: Double, phase: TrajectoryPhase, angularVelocityRadiansPerSecond: Vector3D? = nil,
                surfaceKind: GroundSurfaceKind? = nil, terrainRegionID: String? = nil,
                interaction: TrajectoryInteractionKind? = nil) {
        self.timeSeconds=timeSeconds; self.positionMeters=positionMeters; self.velocityMetersPerSecond=velocityMetersPerSecond; self.spinRPM=spinRPM; self.phase=phase; self.angularVelocityRadiansPerSecond=angularVelocityRadiansPerSecond; self.surfaceKind=surfaceKind; self.terrainRegionID=terrainRegionID; self.interaction=interaction
    }
}

public struct TrajectoryAssumption: RawRepresentable, Codable, Equatable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public static let standardAtmosphere = Self(rawValue: "standardAtmosphere")
    public static let clubTypicalSpin = Self(rawValue: "clubTypicalSpin")
    public static let sensorDerivedSpin = Self(rawValue: "sensorDerivedSpin")
    public static let centeredHorizontalLaunch = Self(rawValue: "centeredHorizontalLaunch")
    public static let zeroSpinAxis = Self(rawValue: "zeroSpinAxis")
    public static let provisionalSurfaceModel = Self(rawValue: "provisionalSurfaceModel")
    public static let empiricalTurfModel = Self(rawValue: "empiricalTurfModel")
    public static let rangePrior = Self(rawValue: "rangePrior")
    public static let selectedRadialSpeedMagnitude = Self(rawValue: "selectedRadialSpeedMagnitude")
    public static let unknownClipping = Self(rawValue: "unknownClipping")
}

public struct EnvironmentProfile: Codable, Equatable, Sendable {
    public let airDensityKilogramsPerCubicMeter: Double
    public let gravityMetersPerSecondSquared: Double
    public let windVelocityMetersPerSecond: Vector3D
    public init(airDensityKilogramsPerCubicMeter: Double, gravityMetersPerSecondSquared: Double,
                windVelocityMetersPerSecond: Vector3D = .zero) {
        self.airDensityKilogramsPerCubicMeter=airDensityKilogramsPerCubicMeter; self.gravityMetersPerSecondSquared=gravityMetersPerSecondSquared; self.windVelocityMetersPerSecond=windVelocityMetersPerSecond
    }
    public static let standard = Self(airDensityKilogramsPerCubicMeter: 1.225, gravityMetersPerSecondSquared: 9.81)
}

public enum SpinSource: String, Codable, Equatable, Sendable { case measured, clubTypical }

public struct AngleEvidencePoint: Codable, Equatable, Sendable {
    public let timeOffsetSeconds: Double
    public let radialSpeedMPH: Double
    public let weight: Double
    public init(timeOffsetSeconds: Double, radialSpeedMPH: Double, weight: Double) { self.timeOffsetSeconds=timeOffsetSeconds; self.radialSpeedMPH=radialSpeedMPH; self.weight=weight }
}

public struct RadarGeometryPrior: Codable, Equatable, Sendable {
    public let radarHeightMeters: Double
    public let launchHeightMeters: Double
    public let nominalRangeMeters: Double
    public let minimumRangeMeters: Double
    public let maximumRangeMeters: Double
    public let mountPitchDegrees: Double
    public let geometryRevision: Int
    public init(radarHeightMeters: Double = 0.013, launchHeightMeters: Double = 0.02135,
                nominalRangeMeters: Double = 1.8288, minimumRangeMeters: Double = 1.524,
                maximumRangeMeters: Double = 2.1336, mountPitchDegrees: Double = 10,
                geometryRevision: Int = 1) {
        self.radarHeightMeters=radarHeightMeters; self.launchHeightMeters=launchHeightMeters; self.nominalRangeMeters=nominalRangeMeters; self.minimumRangeMeters=minimumRangeMeters; self.maximumRangeMeters=maximumRangeMeters; self.mountPitchDegrees=mountPitchDegrees; self.geometryRevision=geometryRevision
    }
    public static let standard = Self()
    public var isValid: Bool { [radarHeightMeters,launchHeightMeters,nominalRangeMeters,minimumRangeMeters,maximumRangeMeters,mountPitchDegrees].allSatisfy { $0.isFinite } && radarHeightMeters >= 0 && launchHeightMeters >= 0 && minimumRangeMeters > 0 && maximumRangeMeters >= minimumRangeMeters && (minimumRangeMeters...maximumRangeMeters).contains(nominalRangeMeters) && geometryRevision > 0 }
}

public struct VerticalLaunchDiagnostics: Codable, Equatable, Sendable {
    public let fittedRangeMeters: Double
    public let weightedRMSEMilesPerHour: Double
    public let maximumResidualMilesPerHour: Double
    public let usedPointCount: Int
    public let timeSpanSeconds: Double
    public init(fittedRangeMeters: Double, weightedRMSEMilesPerHour: Double, maximumResidualMilesPerHour: Double, usedPointCount: Int, timeSpanSeconds: Double) {
        self.fittedRangeMeters=fittedRangeMeters; self.weightedRMSEMilesPerHour=weightedRMSEMilesPerHour; self.maximumResidualMilesPerHour=maximumResidualMilesPerHour; self.usedPointCount=usedPointCount; self.timeSpanSeconds=timeSpanSeconds
    }
}

public enum VerticalLaunchRejection: String, Codable, Equatable, Error, Sendable { case invalidBallSpeed, invalidGeometry, invalidEvidence, duplicateTimestamp, insufficientEvidence, radialSpeedExceedsBallSpeed, weakFit }

public enum VerticalLaunchEstimationResult: Codable, Equatable, Sendable {
    case accepted(VerticalLaunchEstimate)
    case rejected(VerticalLaunchRejection)
    private enum CodingKeys: String, CodingKey { case accepted, rejected }
    public func encode(to encoder: Encoder) throws { var c=encoder.container(keyedBy: CodingKeys.self); switch self { case .accepted(let v): try c.encode(v, forKey: .accepted); case .rejected(let v): try c.encode(v, forKey: .rejected) } }
    public init(from decoder: Decoder) throws { let c=try decoder.container(keyedBy: CodingKeys.self); if let a=try c.decodeIfPresent(VerticalLaunchEstimate.self, forKey: .accepted) { self = .accepted(a) } else { self = .rejected(try c.decode(VerticalLaunchRejection.self, forKey: .rejected)) } }
}

public struct GroundSurfaceProfile: Codable, Equatable, Sendable {
    public let kind: GroundSurfaceKind
    public let normalRestitution: Double
    public let impactFriction: Double
    public let rollingResistance: Double
    public let minimumBounceSpeedMetersPerSecond: Double
    public init(kind: GroundSurfaceKind, normalRestitution: Double, impactFriction: Double, rollingResistance: Double, minimumBounceSpeedMetersPerSecond: Double) { self.kind=kind; self.normalRestitution=normalRestitution; self.impactFriction=impactFriction; self.rollingResistance=rollingResistance; self.minimumBounceSpeedMetersPerSecond=minimumBounceSpeedMetersPerSecond }
    public var isValid: Bool { [normalRestitution,impactFriction,rollingResistance,minimumBounceSpeedMetersPerSecond].allSatisfy { $0.isFinite && $0 >= 0 } && normalRestitution < 1 && impactFriction <= 1 && rollingResistance > 0 && minimumBounceSpeedMetersPerSecond > 0 }
    // Inferred midpoint-ish Stimp 10 rolling resistance between published
    // values near 0.096 (Stimp 7) and 0.056 (Stimp 12); not a direct turf fit.
    public static let green = Self(kind: .green, normalRestitution: 0.32, impactFriction: 0.12, rollingResistance: 0.072, minimumBounceSpeedMetersPerSecond: 0.45)
    public static let fairway = Self(kind: .fairway, normalRestitution: 0.28, impactFriction: 0.18, rollingResistance: 0.055, minimumBounceSpeedMetersPerSecond: 0.50)
    /// Provisional fringe coefficients: arithmetic midpoint of fairway and
    /// green contact profiles, pending measured fringe data.
    public static let fringe = Self(kind: .fringe, normalRestitution: 0.30, impactFriction: 0.15, rollingResistance: 0.0635, minimumBounceSpeedMetersPerSecond: 0.475)
    public static let rough = Self(kind: .rough, normalRestitution: 0.18, impactFriction: 0.38, rollingResistance: 0.14, minimumBounceSpeedMetersPerSecond: 0.60)
    public static let sand = Self(kind: .sand, normalRestitution: 0.08, impactFriction: 0.62, rollingResistance: 0.30, minimumBounceSpeedMetersPerSecond: 0.75)
    /// Water is a terminal surface.  The coefficients remain finite and
    /// valid so imported manifests can carry a complete `TerrainContract`,
    /// while the ground engine stops before applying a bounce or rollout.
    public static let water = Self(kind: .water, normalRestitution: 0, impactFriction: 0, rollingResistance: 1, minimumBounceSpeedMetersPerSecond: 1)
}
public enum GroundSurfaceKind: String, Codable, Equatable, Sendable { case fairway, fringe, green, rough, sand, water }

public struct TrajectoryLaunchConditions: Equatable, Sendable {
    public let ballSpeedMPH: Double
    public let verticalLaunchDegrees: Double
    public let horizontalLaunchDegrees: Double?
    public let spinRPM: Double?
    public let spinConfidence: Double?
    public let spinAxisDegrees: Double?
    public let verticalLaunchEstimate: VerticalLaunchEstimate?
    public let club: ClubProfile
    public init(ballSpeedMPH: Double, verticalLaunchDegrees: Double, horizontalLaunchDegrees: Double? = nil, spinRPM: Double? = nil, spinConfidence: Double? = nil, spinAxisDegrees: Double? = nil, verticalLaunchEstimate: VerticalLaunchEstimate? = nil, club: ClubProfile) { self.ballSpeedMPH=ballSpeedMPH; self.verticalLaunchDegrees=verticalLaunchDegrees; self.horizontalLaunchDegrees=horizontalLaunchDegrees; self.spinRPM=spinRPM; self.spinConfidence=spinConfidence; self.spinAxisDegrees=spinAxisDegrees; self.verticalLaunchEstimate=verticalLaunchEstimate; self.club=club }
}
