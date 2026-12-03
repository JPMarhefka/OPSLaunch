// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// Applies source-qualified Native29 camera poses to the visual manifest that
/// the renderer actually loads.  The staged visual package owns resource,
/// cell, lighting, and attribution contracts; the height-aware Native29 scene
/// owns the measured camera pose/FOV and target mapping.  Keeping this merge at
/// the load boundary prevents a stale historical camera array from silently
/// winning over the corrected physics/source handoff.
public enum RangeNativeCameraComposition {
    public static func applying(native scene: RangeSceneManifest,
                                to baked: RangeBakedAssetManifest) -> RangeBakedAssetManifest {
        let targetByCameraID = Dictionary(uniqueKeysWithValues: scene.targets.map { ($0.holeCameraPresetID, $0.id) })
        // Native29 exports source-qualified green-camera-* IDs, while an
        // older baked manifest may retain camera.hole.target.* IDs. Match by
        // target identity so composition updates the existing runtime preset
        // and preserves its lease fields instead of appending a second Hole
        // camera that the path builder will never select.
        let bakedHoleCameraIDByTargetID: [String: String] = Dictionary(
            uniqueKeysWithValues: baked.cameraPresets.compactMap { preset in
                guard preset.family == "hole", let targetID = preset.targetID else { return nil }
                return (targetID, preset.id)
            })
        var presets = baked.cameraPresets

        for source in scene.cameraPresets {
            let mapping: (id: String, family: String, targetID: String?, up: Vector3D)?
            switch source.id {
            case "tee":
                mapping = ("camera.tee", "tee", nil, Vector3D(0, 1, 0))
            case "followBall":
                mapping = ("camera.follow", "followBall", nil, Vector3D(0, 1, 0))
            case "greenLanding":
                mapping = ("camera.landing", "greenLanding", nil, Vector3D(0, 1, 0))
            case "overhead":
                // Under the existing OPS -> RealityKit adapter, this roll
                // keeps OPS +X screen-right and OPS +Y screen-vertical.
                mapping = ("camera.overhead", "overhead", nil, Vector3D(-1, 0, 0))
            default:
                guard let targetID = targetByCameraID[source.id] else { continue }
                let runtimeID = bakedHoleCameraIDByTargetID[targetID] ?? source.id
                mapping = (runtimeID, "hole", targetID, Vector3D(0, 1, 0))
            }

            guard let mapping else { continue }
            let existing = presets.first(where: { $0.id == mapping.id })
            let fallback = existing
                ?? presets.first(where: { $0.family == mapping.family && $0.targetID == mapping.targetID })
                ?? presets.first(where: { $0.id == "camera.landing" })
            let merged = RangeBakedCameraPreset(
                id: mapping.id,
                family: mapping.family,
                targetID: mapping.targetID,
                positionRealityKit: RangeRealityCoordinateAdapter.realityKitPosition(from: source.positionMeters),
                lookAtRealityKit: RangeRealityCoordinateAdapter.realityKitPosition(from: source.lookAtMeters),
                upRealityKit: mapping.up,
                verticalFOVDegrees: source.fieldOfViewDegrees,
                nearMeters: fallback?.nearMeters ?? 0.05,
                farMeters: fallback?.farMeters ?? 2_000,
                cellIDs: fallback?.cellIDs ?? [],
                lightingDependencies: fallback?.lightingDependencies ?? [])
            if let index = presets.firstIndex(where: { $0.id == mapping.id }) {
                presets[index] = merged
            } else {
                presets.append(merged)
            }
        }

        return RangeBakedAssetManifest(
            schemaVersion: baked.schemaVersion,
            sceneID: baked.sceneID,
            source: baked.source,
            nativeToOPSCalibration: baked.nativeToOPSCalibration,
            visualCoordinateSystem: baked.visualCoordinateSystem,
            metersPerUnit: baked.metersPerUnit,
            axisTransformApplied: baked.axisTransformApplied,
            resources: baked.resources,
            materials: baked.materials,
            prototypes: baked.prototypes,
            cells: baked.cells,
            globalCellIDs: baked.globalCellIDs,
            profiles: baked.profiles,
            cameraPresets: presets,
            anchorsOPS: baked.anchorsOPS,
            physicsScenePath: baked.physicsScenePath,
            attribution: baked.attribution,
            lighting: baked.lighting,
            roleScopedShadowSelection: baked.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: baked.wholeCandidateReconciliationV28)
    }
}
