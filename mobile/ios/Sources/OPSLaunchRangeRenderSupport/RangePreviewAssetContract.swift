// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

public struct RangeNormalizedPoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    fileprivate var isValid: Bool { x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y) }
}

public enum RangePreviewAssetError: Error, Equatable, Sendable {
    case missingTargetMarker(String)
    case invalidTargetMarker(String)
    case missingCameraThumbnail(String)
}

/// Optional contract for the future Blender preview package. A nil map keeps
/// native text controls active; supplied imagery must carry calibrated target
/// hotspots and camera IDs rather than guessed positions.
public struct RangePreviewAssetContract: Codable, Equatable, Sendable {
    public let targetMapImageName: String?
    public let targetMarkers: [String: RangeNormalizedPoint]
    public let cameraThumbnailNames: [String: String]

    public init(targetMapImageName: String?, targetMarkers: [String: RangeNormalizedPoint], cameraThumbnailNames: [String: String]) {
        self.targetMapImageName = targetMapImageName
        self.targetMarkers = targetMarkers
        self.cameraThumbnailNames = cameraThumbnailNames
    }

    @discardableResult
    public func validated(for manifest: RangeSceneManifest) throws -> Self {
        guard targetMapImageName != nil else { return self }
        for target in manifest.targets {
            guard let marker = targetMarkers[target.id] else { throw RangePreviewAssetError.missingTargetMarker(target.id) }
            guard marker.isValid else { throw RangePreviewAssetError.invalidTargetMarker(target.id) }
        }
        return self
    }

    public func cameraThumbnailName(for cameraID: String, target: RangeTarget) -> String? {
        let resolvedID = cameraID == "camera.hole" ? target.holeCameraPresetID : cameraID
        return cameraThumbnailNames[resolvedID]
    }
}
