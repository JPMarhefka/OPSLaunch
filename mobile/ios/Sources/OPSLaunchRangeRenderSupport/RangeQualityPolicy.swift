// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public enum RangeRenderQuality: String, Codable, CaseIterable, Equatable, Hashable, Identifiable, Sendable {
    case auto, performance, balanced, quality
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public enum RangeThermalState: String, Equatable, Sendable {
    case nominal, fair, serious, critical
}

public enum RangeQualityPolicy {
    /// Auto intentionally resolves to an existing manifest profile. It does
    /// not claim a measured frame rate; it only reacts to system pressure.
    public static func resolve(preference: RangeRenderQuality,
                               lowPowerMode: Bool,
                               thermalState: RangeThermalState) -> RangeRenderQuality {
        guard preference == .auto else { return preference }
        if lowPowerMode || thermalState == .serious || thermalState == .critical {
            return .performance
        }
        return .balanced
    }

    public static func profile(preference: RangeRenderQuality,
                               lowPowerMode: Bool,
                               thermalState: RangeThermalState,
                               profiles: [RangeQualityProfile]) -> RangeQualityProfile {
        let resolved = resolve(preference: preference, lowPowerMode: lowPowerMode, thermalState: thermalState)
        return profiles.first(where: { $0.id == resolved.rawValue }) ?? .balanced
    }
}

public struct RangePreferences: Equatable, Codable, Sendable {
    /// The selected production Northeast scene.  This is intentionally a new
    /// key with a flat default so existing installs retain their target/camera
    /// and do not attempt to admit a terrain pair until the user selects it.
    public var sceneID: NortheastRangeSceneID
    public var targetID: String?
    public var cameraID: String
    public var quality: RangeRenderQuality

    private enum CodingKeys: String, CodingKey {
        case sceneID, targetID, cameraID, quality
    }

    public init(sceneID: NortheastRangeSceneID = .flatPractice,
                targetID: String? = nil,
                cameraID: String = "camera.tee",
                quality: RangeRenderQuality = .auto) {
        self.sceneID = sceneID
        self.targetID = targetID
        self.cameraID = cameraID
        self.quality = quality
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sceneID: try values.decodeIfPresent(NortheastRangeSceneID.self, forKey: .sceneID) ?? .flatPractice,
                  targetID: try values.decodeIfPresent(String.self, forKey: .targetID),
                  cameraID: try values.decodeIfPresent(String.self, forKey: .cameraID) ?? "camera.tee",
                  quality: try values.decodeIfPresent(RangeRenderQuality.self, forKey: .quality) ?? .auto)
    }
}

public struct RangePreferenceStore {
    private let defaults: UserDefaults
    private let sceneKey = "OPSLaunch.range.sceneID"
    private let targetKey = "OPSLaunch.range.targetID"
    private let cameraKey = "OPSLaunch.range.cameraID"
    private let qualityKey = "OPSLaunch.range.quality"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> RangePreferences {
        let scene = defaults.string(forKey: sceneKey).flatMap(NortheastRangeSceneID.init(rawValue:)) ?? .flatPractice
        let quality = defaults.string(forKey: qualityKey).flatMap(RangeRenderQuality.init(rawValue:)) ?? .auto
        return RangePreferences(sceneID: scene,
                                targetID: defaults.string(forKey: targetKey),
                                cameraID: defaults.string(forKey: cameraKey) ?? "camera.tee",
                                quality: quality)
    }

    public func save(_ preferences: RangePreferences) {
        defaults.set(preferences.sceneID.rawValue, forKey: sceneKey)
        defaults.set(preferences.targetID, forKey: targetKey)
        defaults.set(preferences.cameraID, forKey: cameraKey)
        defaults.set(preferences.quality.rawValue, forKey: qualityKey)
    }
}
