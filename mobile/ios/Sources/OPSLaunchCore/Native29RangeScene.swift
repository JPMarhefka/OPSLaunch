// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum Native29RangeSceneError: Error, Equatable, Sendable {
    case invalidSceneContract
    case missingTerrain
}

/// Namespaced loader for the baked Native29 scene. The existing flat preset is
/// intentionally left on `RangeSceneManifest.privateCourseDrivingRange`; this
/// entry point only accepts the validated schema-2 height-aware handoff.
public enum Native29RangeScene {
    public static func decode(data: Data) throws -> RangeSceneManifest {
        let manifest = try JSONDecoder().decode(RangeSceneManifest.self, from: data)
        guard manifest.schemaVersion == 2, manifest.physicsMode == .heightAwareV2 else { throw Native29RangeSceneError.invalidSceneContract }
        guard manifest.terrainContract != nil else { throw Native29RangeSceneError.missingTerrain }
        return manifest
    }
}
