#!/usr/bin/env python3
"""Render full-resolution, texture-bearing overhead selector maps.

The source is opened as the live authored USDZ and the camera/lights are
provided by a temporary session layer.  The package itself is never flattened
or rewritten.  OPS coordinates are mapped to the USD stage as ``(y, z, -x)``;
the camera looks down -USD-Y and uses -USD-X as image up so the output agrees
with the app's map convention: tee/OPS-x minimum on the left, OPS-y minimum at
the top.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import zipfile
from pathlib import Path

from pxr import Gf, Usd, UsdGeom, UsdLux, UsdShade


SCENES = {
    "FlatPractice": (-18.288, 365.76, -91.44, 91.44),
    "TargetRange": (-73.152, 420.0, -140.0, 140.0),
    "ChallengeRange": (-73.152, 420.0, -140.0, 140.0),
}


# These are deliberately render-stage-only transforms.  The source crowns are
# already in the package and carry their authored materials; references below
# add no mobile payload and are discarded with the extracted stage.
PINE_SPRAY_TEMPLATES = (
    "Pine_Sprays_00_01",
    "Pine_Sprays_01_01",
    "Pine_Sprays_03_01",
    "Pine_Sprays_06_01",
    "Pine_Sprays_11_01",
    "Pine_Sprays_15_01",
    "Pine_Sprays_00_08",
    "Pine_Sprays_03_08",
    "Pine_Sprays_07_08",
    "Pine_Sprays_11_08",
    "Pine_Sprays_15_08",
)

# (OPS x, OPS y, scale, degrees, template index).  The placement intentionally
# meanders outside the playable rectangle: overhead crowns read as a clearing
# inside a larger woodland instead of a rectangular hedge or a repeated row.
FLAT_FOREST_CLUSTERS = (
    (-42, -83, .86, 28, 0), (8, -98, 1.02, 152, 3), (57, -82, .90, 266, 6),
    (111, -103, 1.05, 320, 1), (169, -86, .88, 74, 5), (228, -101, 1.00, 216, 7),
    (287, -84, .92, 12, 2), (345, -98, 1.05, 188, 8),
    (-19, 84, 1.02, 206, 5), (36, 101, .88, 76, 1), (94, 82, 1.08, 294, 7),
    (151, 103, .92, 146, 2), (211, 86, 1.04, 338, 8), (269, 101, .88, 48, 3),
    (327, 84, 1.02, 198, 0), (375, 99, .90, 94, 6),
)


def make_session(path: Path, scene: str, width: int) -> tuple[float, float, int, int]:
    min_x, max_x, min_y, max_y = SCENES[scene]
    extent_x = max_x - min_x
    extent_y = max_y - min_y
    # Match the selector's established raster contract: the long terrain maps
    # are 2048x1162 (the exact aspect is 1162.8px), while Flat is 2048x975.
    height = int(width * extent_y / extent_x)
    center_x = (min_x + max_x) * 0.5
    center_y = (min_y + max_y) * 0.5

    stage = Usd.Stage.CreateNew(str(path))
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1.0)

    camera = UsdGeom.Camera.Define(stage, "/OpsMap/Camera")
    # Camera aperture is authored in tenths of stage units.  Multiplying the
    # metre extents by 10 gives a 1:1 orthographic window over the playable
    # bounds, with no extra map margin.
    camera.CreateProjectionAttr().Set(UsdGeom.Tokens.orthographic)
    camera.CreateHorizontalApertureAttr().Set(extent_x * 10.0)
    camera.CreateVerticalApertureAttr().Set(extent_y * 10.0)
    camera.CreateClippingRangeAttr().Set(Gf.Vec2f(0.1, 2000.0))
    eye = Gf.Vec3d(center_y, 1000.0, -center_x)
    target = Gf.Vec3d(center_y, 0.0, -center_x)
    view = Gf.Matrix4d().SetLookAt(eye, target, Gf.Vec3d(-1.0, 0.0, 0.0))
    camera.AddTransformOp().Set(view.GetInverse())

    # Keep the source's material graph and baked target maps intact while
    # supplying a soft, deterministic review light.  No dome/background is
    # enabled, so pixels outside the authored terrain remain transparent in
    # the renderer rather than introducing sky or neighboring terrain.
    key = UsdLux.DistantLight.Define(stage, "/OpsMap/Key")
    key.CreateIntensityAttr().Set(1.0)
    key.CreateAngleAttr().Set(1.5)
    key.AddRotateXYZOp().Set(Gf.Vec3f(-52.0, -32.0, 0.0))
    fill = UsdLux.DistantLight.Define(stage, "/OpsMap/Fill")
    fill.CreateIntensityAttr().Set(0.3)
    fill.CreateAngleAttr().Set(4.0)
    fill.AddRotateXYZOp().Set(Gf.Vec3f(-22.0, 150.0, 0.0))
    stage.GetRootLayer().Save()
    return extent_x, extent_y, width, height


def _mesh_bounds(stage: Usd.Stage, path: str) -> tuple[Gf.Vec3d, Gf.Vec3d] | None:
    prim = stage.GetPrimAtPath(path)
    if not prim or prim.GetTypeName() != "Mesh":
        return None
    points = UsdGeom.Mesh(prim).GetPointsAttr().Get() or []
    if not points:
        return None
    xs = [float(point[0]) for point in points]
    ys = [float(point[1]) for point in points]
    zs = [float(point[2]) for point in points]
    return Gf.Vec3d(min(xs), min(ys), min(zs)), Gf.Vec3d(max(xs), max(ys), max(zs))


def _hide_render_only_forest_art(stage: Usd.Stage, scene: str) -> dict[str, int]:
    """Remove the authored card forest from this extracted render copy.

    Hide direct card meshes and remove Horizon faces from mixed meshes,
    preserving the Pine_Fascicles faces and their UVs. Suppress the small
    paired crown meshes that form the low-poly perimeter silhouette.
    """

    horizon_path = f"/{scene}/Looks/Pine_Horizon_Cutout"
    hidden_cards = 0
    filtered_subsets = 0
    hidden_low_poly_crowns = 0
    for prim in stage.Traverse():
        name = prim.GetName()
        if name.startswith("Pine_Sprays_"):
            row = name.rsplit("_", 1)[-1]
            direct_targets = [
                str(target)
                for relationship in prim.GetRelationships()
                if relationship.GetName() == "material:binding"
                for target in relationship.GetTargets()
            ]
            if horizon_path in direct_targets:
                UsdGeom.Imageable(prim).GetVisibilityAttr().Set(UsdGeom.Tokens.invisible)
                paired = stage.GetPrimAtPath(
                    f"/{scene}/Crown_Volumes_{name.removeprefix('Pine_Sprays_')}"
                )
                if paired:
                    UsdGeom.Imageable(paired).GetVisibilityAttr().Set(UsdGeom.Tokens.invisible)
                hidden_cards += 1
            elif row not in {"01", "08"}:
                # The package's distant needle batches are the remaining
                # source of the opaque cross/wall silhouettes.  The approved
                # inner rows stay authored; the deeper woodland is supplied by
                # varied references below.
                UsdGeom.Imageable(prim).GetVisibilityAttr().Set(UsdGeom.Tokens.invisible)
            horizon_subsets = [
                child for child in prim.GetChildren()
                if "Horizon" in child.GetName() and child.GetTypeName() == "GeomSubset"
            ]
            if horizon_subsets:
                mesh = UsdGeom.Mesh(prim)
                counts = list(mesh.GetFaceVertexCountsAttr().Get() or [])
                vertex_indices = list(mesh.GetFaceVertexIndicesAttr().Get() or [])
                bad_faces = {
                    int(face)
                    for subset in horizon_subsets
                    for face in (subset.GetAttribute("indices").Get() or [])
                }
                if bad_faces and counts and len(vertex_indices) == sum(counts):
                    keep_faces = [face for face in range(len(counts)) if face not in bad_faces]
                    offsets = []
                    cursor = 0
                    for count in counts:
                        offsets.append(cursor)
                        cursor += int(count)
                    new_counts = [counts[face] for face in keep_faces]
                    new_indices = []
                    for face in keep_faces:
                        start = offsets[face]
                        new_indices.extend(vertex_indices[start:start + int(counts[face])])
                    mesh.GetFaceVertexCountsAttr().Set(new_counts)
                    mesh.GetFaceVertexIndicesAttr().Set(new_indices)
                    # The source uses unindexed faceVarying UVs (same length as
                    # faceVertexIndices); keep the authored UVs aligned after
                    # dropping the card faces.
                    for primvar in UsdGeom.PrimvarsAPI(prim).GetPrimvars():
                        if primvar.GetInterpolation() != UsdGeom.Tokens.faceVarying:
                            continue
                        values = list(primvar.Get() or [])
                        if len(values) != len(vertex_indices):
                            continue
                        new_values = []
                        for face in keep_faces:
                            start = offsets[face]
                            new_values.extend(values[start:start + int(counts[face])])
                        primvar.Set(new_values)
                    for child in list(prim.GetChildren()):
                        stage.RemovePrim(child.GetPath())
                    material = UsdShade.Material.Get(stage, f"/{scene}/Looks/Pine_Fascicles")
                    binding = prim.GetRelationship("material:binding") or prim.CreateRelationship("material:binding")
                    binding.SetTargets([material.GetPath()])
                    filtered_subsets += 1
        elif name.startswith("Crown_Volumes_"):
            row = name.rsplit("_", 1)[-1]
            bounds = _mesh_bounds(stage, str(prim.GetPath()))
            if bounds is not None:
                point_count = len(UsdGeom.Mesh(prim).GetPointsAttr().Get() or [])
                if row not in {"01", "08"} or point_count < 1000:
                    UsdGeom.Imageable(prim).GetVisibilityAttr().Set(UsdGeom.Tokens.invisible)
                    hidden_low_poly_crowns += 1
    return {
        "hiddenCardMeshes": hidden_cards,
        "filteredHorizonSubsets": filtered_subsets,
        "hiddenLowPolyCrowns": hidden_low_poly_crowns,
    }


def _forest_layout(scene: str) -> list[tuple[float, float, float, float, int]]:
    """Return irregular, staggered outer-band positions for one map."""

    positions = []
    if scene == "FlatPractice":
        positions.extend(FLAT_FOREST_CLUSTERS)
        xs = [-37, -10, 20, 51, 84, 116, 149, 181, 214, 247, 280, 313, 346, 378]
        top_offsets = [0, 8, -5, 11, -3, 6, -8, 3, 12, -4, 7, -6, 5, -2]
        for i, x in enumerate(xs):
            positions.append((x, -92 + top_offsets[i], .76 + .06 * (i % 4), (37 * i + 19) % 360, i))
            positions.append((x + (8 if i % 3 == 0 else -5), 93 - top_offsets[i], .82 + .05 * ((i + 1) % 4), (71 * i + 83) % 360, i + 4))
    else:
        # Two staggered lanes across each long edge and two inward vertical
        # lanes make the clearing feel embedded in a much larger woodland.
        # The nearest centers remain outside the mown envelope.
        xs = [-75, -54, -32, -10, 12, 34, 56, 78, 100, 122, 144, 166,
              188, 210, 232, 254, 276, 298, 320, 342, 364, 386, 408, 420]
        offsets = [0, 7, -5, 9, -4, 6, -8, 3, 8, -6, 5, -3,
                   7, -5, 4, -7, 6, -4, 8, -6, 5, -3, 7, -4]
        for i, x in enumerate(xs):
            positions.append((x, -116 + offsets[i], .74 + .05 * (i % 5), (29 * i + 17) % 360, i))
            positions.append((x + (8 if i % 3 == 0 else -6), -140 - offsets[i], .70 + .05 * ((i + 2) % 5), (47 * i + 71) % 360, i + 4))
            positions.append((x + (8 if i % 3 == 0 else -6), 116 - offsets[i], .76 + .05 * ((i + 2) % 5), (47 * i + 71) % 360, i + 4))
            positions.append((x, 140 + offsets[i], .72 + .05 * (i % 5), (29 * i + 17) % 360, i))
        for i, y in enumerate([-136, -113, -90, -67, -44, -21, 2, 25, 48, 71, 94, 117, 140]):
            positions.append((-55 + (i % 2) * 4, y, .74 + .05 * (i % 4), (61 * i + 29) % 360, i + 1))
            positions.append((-73 - (i % 2) * 4, y + (5 if i % 3 == 0 else -4), .70 + .05 * ((i + 1) % 4), (83 * i + 53) % 360, i + 6))
            positions.append((398 - (i % 2) * 4, y + (5 if i % 3 == 0 else -4), .76 + .05 * ((i + 1) % 4), (83 * i + 53) % 360, i + 6))
            positions.append((420 + (i % 2) * 4, y, .72 + .05 * (i % 4), (61 * i + 29) % 360, i + 1))
        # A close overlap lane carries the canopy through the crop edge and
        # masks isolated baked rocks between the deeper staggered rows.
        for i, x in enumerate([-75, -40, 0, 40, 80, 120, 160, 200, 240, 280, 320, 360, 400, 420]):
            positions.append((x, -132 + (5 if i % 3 == 0 else -3), .84 + .04 * (i % 4), (41 * i + 31) % 360, i + 3))
            positions.append((x + (6 if i % 2 == 0 else -5), 132 - (4 if i % 3 == 0 else -2), .88 + .04 * ((i + 1) % 4), (67 * i + 59) % 360, i + 8))
    return positions


def _add_forest_crowns(stage: Usd.Stage, scene: str) -> int:
    """Add varied internal references to existing textured pine sprays.

    The authored Crown_Volumes are retained for the approved first row.  For
    the map-only deep woodland, the Pine_Sprays texture clumps read cleaner
    overhead than duplicating their decorative low-poly crown/underbrush mesh.
    """

    parent_path = f"/{scene}/MapOnlyForest"
    UsdGeom.Xform.Define(stage, parent_path)
    source_bounds: dict[str, tuple[Gf.Vec3d, Gf.Vec3d]] = {}
    added = 0
    templates = [f"/{scene}/{name}" for name in PINE_SPRAY_TEMPLATES]
    for index, (ops_x, ops_y, scale, angle, template_index) in enumerate(_forest_layout(scene)):
        pine_path = templates[template_index % len(templates)]
        if pine_path not in source_bounds:
            bounds = _mesh_bounds(stage, pine_path)
            if bounds is None:
                continue
            source_bounds[pine_path] = bounds
        minimum, maximum = source_bounds[pine_path]
        source_center_x = (minimum[0] + maximum[0]) * 0.5
        source_center_z = (minimum[2] + maximum[2]) * 0.5
        cluster_path = f"{parent_path}/Cluster_{index:03d}"
        # Leave the referenced prim's Mesh schema intact.  Defining an Xform
        # here would override the referenced type and leave only orphaned
        # GeomSubset children in the composed stage.
        cluster_prim = stage.DefinePrim(cluster_path)
        cluster_prim.GetReferences().AddInternalReference(pine_path)
        cluster = UsdGeom.Xformable(cluster_prim)
        # USD stage coordinates are (OPS y, z, -OPS x); rotate around the
        # vertical stage axis while keeping each source crown's authored base.
        transform = Gf.Matrix4d(1)
        transform.SetTranslate(Gf.Vec3d(ops_y, 0.0, -ops_x))
        rotation = Gf.Matrix4d(1)
        rotation.SetRotate(Gf.Rotation(Gf.Vec3d(0.0, 1.0, 0.0), float(angle)))
        scaling = Gf.Matrix4d(1)
        scaling.SetScale(Gf.Vec3d(float(scale), float(scale), float(scale)))
        recenter = Gf.Matrix4d(1)
        recenter.SetTranslate(Gf.Vec3d(-source_center_x, 0.0, -source_center_z))
        # Gf uses row-vector multiplication; apply recentering first, then
        # scale/rotate, and finally translate to the requested OPS position.
        cluster.AddTransformOp(opSuffix="forestPlacement").Set(recenter * scaling * rotation * transform)
        added += 1
    return added


def polish_render_stage(stage: Usd.Stage, scene: str) -> dict[str, object]:
    suppressed = _hide_render_only_forest_art(stage, scene)
    added = _add_forest_crowns(stage, scene)
    stage.GetRootLayer().Save()
    return {**suppressed, "addedCanopyClusters": added}


def prepare_render_source(source: Path, scratch: Path) -> tuple[Path, str | None]:
    """Extract one package without flattening, applying only render-local fixes."""

    extracted = scratch / f"{source.stem}-source"
    # The work directory is caller-owned scratch.  Refresh only this exact
    # scene extraction so rerunning against a newer live package cannot reuse
    # stale geometry or textures, while avoiding duplicate heavy copies.
    if extracted.exists():
        shutil.rmtree(extracted)
    extracted.mkdir(parents=True, exist_ok=True)
    root_file = extracted / f"{source.stem}.usdc"
    with zipfile.ZipFile(source) as package:
        package.extractall(extracted)

    stage = Usd.Stage.Open(str(root_file))
    if not stage:
        raise RuntimeError(f"unable to open extracted stage {root_file}")
    forest = polish_render_stage(stage, source.stem)
    workarounds = [f"forest-polish-{json.dumps(forest, sort_keys=True)}"]
    if source.stem == "ChallengeRange":
        # Metal's USD preview path produces a clipped-white pond when the
        # authored pond normal map is connected in a 500 m overhead view.  Do
        # not alter the shipped stage: remove only that normal connection in
        # this extracted render copy, retain the ripple color texture, and
        # make the water a matte surface for a stable readable map.
        shader = UsdShade.Shader.Get(stage, "/ChallengeRange/Looks/water/Surface")
        if not shader:
            raise RuntimeError("ChallengeRange water shader missing")
        shader.GetInput("normal").ClearSources()
        shader.GetInput("metallic").Set(0.0)
        shader.GetInput("roughness").Set(1.0)
        stage.GetRootLayer().Save()
        workarounds.append("disconnect-water-normal-metallic0-roughness1-render-copy")
    return root_file, ";".join(workarounds)


def render_scene(source: Path, destination: Path, scratch: Path, width: int, jpeg_quality: int) -> dict[str, object]:
    scene = source.stem
    render_source, workaround = prepare_render_source(source, scratch)
    session = scratch / f"{scene}-map-session.usda"
    raw_destination = scratch / f"{scene}-map-raw.jpg"
    extent_x, extent_y, width, expected_height = make_session(session, scene, width)
    destination.parent.mkdir(parents=True, exist_ok=True)
    command = [
        "/usr/bin/usdrecord",
        "--sessionLayer", str(session),
        "--camera", "/OpsMap/Camera",
        "--disableCameraLight",
        "--renderer", "Metal",
        "--color", "sRGB",
        "--imageWidth", str(width),
        str(render_source),
        str(raw_destination),
    ]
    log_path = scratch / f"{scene}-map-usdrecord.log"
    with log_path.open("w") as log:
        subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=True)
    if not raw_destination.exists() or raw_destination.stat().st_size <= 0:
        raise RuntimeError(f"usdrecord did not produce {raw_destination}")
    # usdrecord's JPEG defaults are intentionally conservative.  Re-encode
    # once through the platform sRGB JPEG encoder to keep the three selector
    # maps compact while retaining their full raster dimensions and profile.
    subprocess.run([
        "/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions",
        str(jpeg_quality), str(raw_destination), "--out", str(destination),
    ], stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT, check=True)
    if not destination.exists() or destination.stat().st_size <= 0:
        raise RuntimeError(f"sips did not produce {destination}")
    return {
        "scene": scene,
        "output": str(destination),
        "width": width,
        "expectedHeight": expected_height,
        "extentMeters": [extent_x, extent_y],
        "session": str(session),
        "renderSource": str(render_source),
        "renderOnlyWorkaround": workaround,
        "jpegQuality": jpeg_quality,
        "log": str(log_path),
        "bytes": destination.stat().st_size,
    }


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--width", type=int, default=2048)
    parser.add_argument("--jpeg-quality", type=int, default=90)
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    args.work_dir.mkdir(parents=True, exist_ok=True)
    results = []
    for scene in SCENES:
        source = args.source_dir / f"{scene}.usdz"
        destination = args.output_dir / f"{scene}-map.jpg"
        if not source.exists():
            raise FileNotFoundError(source)
        results.append(render_scene(source, destination, args.work_dir, args.width, args.jpeg_quality))
    print(json.dumps(results, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
