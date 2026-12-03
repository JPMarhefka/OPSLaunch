// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct LaunchAnalysisProfile: Codable, Equatable, Sendable {
    public enum GeometryProvenance: String, Codable, Sendable { case legacyDefault, userConfigured }
    public let schemaVersion: Int
    public let geometry: RadarGeometryPrior
    public let environment: EnvironmentProfile
    public let geometryProvenance: GeometryProvenance
    public let fallbackEnabled: Bool

    public init(schemaVersion: Int = 1, geometry: RadarGeometryPrior,
                environment: EnvironmentProfile, geometryProvenance: GeometryProvenance, fallbackEnabled: Bool = false) {
        self.schemaVersion = schemaVersion; self.geometry = geometry
        self.environment = environment; self.geometryProvenance = geometryProvenance
        self.fallbackEnabled = fallbackEnabled
    }
    private enum CodingKeys: String, CodingKey { case schemaVersion, geometry, environment, geometryProvenance, fallbackEnabled }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(schemaVersion: try c.decode(Int.self, forKey: .schemaVersion),
                  geometry: try c.decode(RadarGeometryPrior.self, forKey: .geometry),
                  environment: try c.decode(EnvironmentProfile.self, forKey: .environment),
                  geometryProvenance: try c.decode(GeometryProvenance.self, forKey: .geometryProvenance),
                  fallbackEnabled: try c.decodeIfPresent(Bool.self, forKey: .fallbackEnabled) ?? false)
    }
    public func withFallbackEnabled(_ enabled: Bool) -> Self {
        Self(schemaVersion: schemaVersion, geometry: geometry, environment: environment,
             geometryProvenance: geometryProvenance, fallbackEnabled: enabled)
    }
    public static let legacy = Self(geometry: .standard, environment: .standard, geometryProvenance: .legacyDefault)
    public var isValid: Bool {
        let g = geometry, e = environment
        return schemaVersion == 1 && g.isValid && g.radarHeightMeters <= 2 && g.launchHeightMeters <= 0.5 &&
            g.nominalRangeMeters >= 0.3048 && g.nominalRangeMeters <= 6.096 &&
            g.nominalRangeMeters - g.minimumRangeMeters <= 0.9144 + 1e-9 &&
            g.maximumRangeMeters - g.nominalRangeMeters <= 0.9144 + 1e-9 &&
            e.airDensityKilogramsPerCubicMeter.isFinite && e.airDensityKilogramsPerCubicMeter > 0 &&
            e.gravityMetersPerSecondSquared.isFinite && e.gravityMetersPerSecondSquared > 0 &&
            e.windVelocityMetersPerSecond.isFinite
    }
    public static func configured(distanceFeet: Double, radarHeightCM: Double, ballHeightCM: Double,
                                  toleranceFeet: Double, revision: Int) -> Self? {
        guard [distanceFeet, radarHeightCM, ballHeightCM, toleranceFeet].allSatisfy(\.isFinite),
              (1...20).contains(distanceFeet), (0...200).contains(radarHeightCM),
              (0...50).contains(ballHeightCM), (0...3).contains(toleranceFeet),
              distanceFeet > toleranceFeet, revision > 0 else { return nil }
        let range = distanceFeet * 0.3048, tolerance = toleranceFeet * 0.3048
        let geometry = RadarGeometryPrior(radarHeightMeters: radarHeightCM / 100,
                                          launchHeightMeters: ballHeightCM / 100,
                                          nominalRangeMeters: range,
                                          minimumRangeMeters: range - tolerance,
                                          maximumRangeMeters: range + tolerance,
                                          geometryRevision: revision)
        let result = Self(geometry: geometry, environment: .standard, geometryProvenance: .userConfigured)
        return result.isValid ? result : nil
    }
}

public struct LaunchAnalysisProfileStore {
    private let defaults: UserDefaults
    private let key: String
    public init(defaults: UserDefaults = .standard, key: String = "OPSLaunch.launchAnalysisProfile.v1") {
        self.defaults = defaults; self.key = key
    }
    public func load() -> LaunchAnalysisProfile {
        guard let data = defaults.data(forKey: key), data.count <= 4096,
              let value = try? JSONDecoder().decode(LaunchAnalysisProfile.self, from: data), value.isValid else { return .legacy }
        return value
    }
    @discardableResult public func save(_ profile: LaunchAnalysisProfile) -> Bool {
        guard profile.isValid, let data = try? JSONEncoder().encode(profile), data.count <= 4096 else { return false }
        defaults.set(data, forKey: key)
        return defaults.data(forKey: key) == data
    }
}
