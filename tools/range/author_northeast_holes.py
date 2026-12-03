#!/usr/bin/env python3
"""Author Northeast range art into the approved USDZ scenes.

This is intentionally a small, deterministic USD authoring tool.  It reads the
already approved range packages, clips only Floor_Surface triangles intersecting
the five opening polygons, and writes a package with the original texture bytes
copied verbatim.  Coordinates in the source meshes are USD (Y up), while the
geometry manifest is OPS (X downrange, Y right, Z up):

    usd = (ops_y, ops_z, -ops_x)

No scene transforms are introduced.  The floor collision manifests are not
inputs to this script and are never rewritten.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Iterable, Sequence

import numpy as np
from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, Vt


ROOT = Path(__file__).resolve().parents[2]
CANONICAL = ROOT / "mobile/ios/OPSLaunchApp/RangeAssets/Northeast"
BLENDER_PYTHON = "/Applications/Blender.app/Contents/Resources/4.5/python/bin/python3.11"

OPENING_RADIUS = 0.054
OPENING_SIDES = 32
CUP_DEPTH = 0.115
LINER_START = 0.0254
POLE_HEIGHT = 2.29
FLAG_WIDTH = 0.60
FLAG_HEIGHT = 0.38

TARGETS = (
    ("red", 100),
    ("white", 150),
    ("blue", 200),
    ("yellow", 250),
    ("gold", 300),
)


def as_array(value: object) -> np.ndarray:
    """Convert a USD vector to a float array without changing its type on write."""

    return np.asarray(tuple(value), dtype=float)


def cross2(a: Sequence[float], b: Sequence[float], c: Sequence[float]) -> float:
    """2-D cross product of (b-a) and (c-a), in the USD X/Z plane."""

    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def polygon_area(poly: Sequence[Sequence[float]]) -> float:
    if len(poly) < 3:
        return 0.0
    return 0.5 * sum(
        poly[i][0] * poly[(i + 1) % len(poly)][1]
        - poly[(i + 1) % len(poly)][0] * poly[i][1]
        for i in range(len(poly))
    )


def clip_half_plane(
    poly: Sequence[np.ndarray],
    a: np.ndarray,
    b: np.ndarray,
    keep_inside: bool,
    eps: float = 1e-10,
) -> list[np.ndarray]:
    """Clip a convex polygon against one directed half-plane.

    Hole polygons are CCW in the USD X/Z plane.  ``keep_inside`` keeps the
    left-hand (hole interior) side; false keeps the opposite side, which is the
    piece that can be emitted while walking the opening edges.
    """

    if len(poly) < 3:
        return []

    def signed(p: np.ndarray) -> float:
        return float((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]))

    def accepted(v: float) -> bool:
        return v >= -eps if keep_inside else v <= eps

    result: list[np.ndarray] = []
    prev = np.asarray(poly[-1], dtype=float)
    prev_v = signed(prev)
    prev_ok = accepted(prev_v)
    for current_raw in poly:
        current = np.asarray(current_raw, dtype=float)
        current_v = signed(current)
        current_ok = accepted(current_v)
        if current_ok != prev_ok:
            denom = prev_v - current_v
            if abs(denom) > 1e-14:
                result.append(prev + (current - prev) * (prev_v / denom))
        if current_ok:
            result.append(current)
        prev, prev_v, prev_ok = current, current_v, current_ok
    return result


def opening_polygon(center: np.ndarray) -> list[np.ndarray]:
    return [
        center + OPENING_RADIUS * np.array((math.cos(i * 2.0 * math.pi / OPENING_SIDES),
                                              math.sin(i * 2.0 * math.pi / OPENING_SIDES)))
        for i in range(OPENING_SIDES)
    ]


def convex_intersection(
    triangle: Sequence[np.ndarray], hole: Sequence[np.ndarray]
) -> list[np.ndarray]:
    result = [np.asarray(p, dtype=float) for p in triangle]
    for i, a in enumerate(hole):
        result = clip_half_plane(result, a, hole[(i + 1) % len(hole)], True)
        if len(result) < 3:
            return []
    return result


def barycentric(point: np.ndarray, triangle: np.ndarray) -> np.ndarray:
    """Barycentric coordinates in the USD X/Z plane."""

    a2, b2, c2 = triangle[:, (0, 2)]
    matrix = np.column_stack((a2 - c2, b2 - c2))
    den = float(np.linalg.det(matrix))
    if abs(den) < 1e-14:
        return np.array((1.0, 0.0, 0.0))
    wa, wb = np.linalg.solve(matrix, point - c2)
    return np.array((wa, wb, 1.0 - wa - wb))


def interpolate_value(values: Sequence[object], weights: np.ndarray, normal: bool = False) -> object:
    raw = np.asarray(values[0], dtype=float) * weights[0]
    raw += np.asarray(values[1], dtype=float) * weights[1]
    raw += np.asarray(values[2], dtype=float) * weights[2]
    if normal:
        length = float(np.linalg.norm(raw))
        if length > 1e-12:
            raw = raw / length
    if len(raw) == 2:
        return Gf.Vec2f(float(raw[0]), float(raw[1]))
    if len(raw) == 3:
        return Gf.Vec3f(float(raw[0]), float(raw[1]), float(raw[2]))
    if len(raw) == 4:
        return Gf.Vec4f(*[float(v) for v in raw])
    return values[0]


def find_rim_height(points: np.ndarray, indices: np.ndarray, center: np.ndarray) -> float:
    # Every approved target is authored at an existing Floor_Surface vertex.
    # Prefer that vertex over an earlier broad triangle whose edge happens to
    # contain the same point at a scene-region boundary.
    for face in indices:
        tri = points[face]
        uv = tri[:, (0, 2)]
        matches = np.where(np.linalg.norm(uv - center, axis=1) <= 1e-4)[0]
        if len(matches):
            return float(tri[int(matches[0]), 1])
    best: tuple[float, float] | None = None
    for face in indices:
        tri = points[face]
        uv = tri[:, (0, 2)]
        weights = barycentric(center, tri)
        if float(weights.min()) >= -1e-5:
            margin = float(weights.min())
            value = float(np.dot(weights, tri[:, 1]))
            if best is None or margin > best[0]:
                best = (margin, value)
    if best is not None:
        return best[1]
    raise ValueError(f"Opening center {center.tolist()} is not on Floor_Surface")


def material(stage: Usd.Stage, path: str, color: tuple[float, float, float], roughness: float = 0.8) -> UsdShade.Material:
    mat = UsdShade.Material.Define(stage, path)
    shader = UsdShade.Shader.Define(stage, path + "/Surface")
    shader.CreateIdAttr("UsdPreviewSurface")
    shader.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(*color))
    shader.CreateInput("roughness", Sdf.ValueTypeNames.Float).Set(roughness)
    mat.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), "surface")
    return mat


def bind(mesh: UsdGeom.Mesh, mat: UsdShade.Material) -> None:
    UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(mat)


def set_mesh_data(
    mesh: UsdGeom.Mesh,
    points: Sequence[Sequence[float]],
    faces: Sequence[Sequence[int]],
    normals: Sequence[Sequence[float]] | None = None,
) -> None:
    mesh.CreatePointsAttr().Set(Vt.Vec3fArray([Gf.Vec3f(*map(float, p)) for p in points]))
    mesh.CreateFaceVertexCountsAttr().Set(Vt.IntArray([len(f) for f in faces]))
    mesh.CreateFaceVertexIndicesAttr().Set(Vt.IntArray([v for f in faces for v in f]))
    mesh.CreateSubdivisionSchemeAttr().Set(UsdGeom.Tokens.none)
    mesh.CreateOrientationAttr().Set(UsdGeom.Tokens.rightHanded)
    mesh.CreateDoubleSidedAttr().Set(True)
    if normals is not None:
        mesh.CreateNormalsAttr().Set(Vt.Vec3fArray([Gf.Vec3f(*map(float, n)) for n in normals]))
        mesh.SetNormalsInterpolation(UsdGeom.Tokens.faceVarying)
    p = np.asarray(points, dtype=float)
    if len(p):
        mesh.CreateExtentAttr().Set(Vt.Vec3fArray([Gf.Vec3f(*p.min(axis=0)), Gf.Vec3f(*p.max(axis=0))]))


def mesh_normals(points: Sequence[Sequence[float]], faces: Sequence[Sequence[int]]) -> list[tuple[float, float, float]]:
    p = np.asarray(points, dtype=float)
    result: list[tuple[float, float, float]] = []
    for face in faces:
        normal = np.cross(p[face[1]] - p[face[0]], p[face[2]] - p[face[0]])
        length = float(np.linalg.norm(normal))
        normal = normal / length if length > 1e-12 else np.array((0.0, 1.0, 0.0))
        result.extend([tuple(normal)] * len(face))
    return result


def author_floor(stage: Usd.Stage, root: Usd.Prim, centers: Sequence[tuple[str, np.ndarray]]) -> dict[str, float]:
    floor = UsdGeom.Mesh(root.GetChild("Floor_Surface"))
    original_points = np.asarray(floor.GetPointsAttr().Get(), dtype=float)
    original_indices = np.asarray(floor.GetFaceVertexIndicesAttr().Get(), dtype=int).reshape(-1, 3)
    original_counts = floor.GetFaceVertexCountsAttr().Get()
    if set(original_counts) != {3}:
        raise ValueError("Floor_Surface must be triangles")
    original_normals = list(floor.GetNormalsAttr().Get())
    primvars = UsdGeom.PrimvarsAPI(floor).GetPrimvars()
    face_varying = {
        pvar.GetName(): list(pvar.GetAttr().Get())
        for pvar in primvars
        if pvar.GetInterpolation() == UsdGeom.Tokens.faceVarying and pvar.GetAttr().Get() is not None
    }
    # Every output face is associated with exactly one original face.  This
    # lets us preserve all existing material subset membership while replacing
    # only triangles crossed by an opening.
    subset_members: dict[str, set[int]] = {}
    for subset in UsdGeom.Subset.GetGeomSubsets(floor):
        subset_members[str(subset.GetPath())] = set(int(v) for v in (subset.GetIndicesAttr().Get() or []))
    holes = [(name, center, opening_polygon(center)) for name, center in centers]
    rim_heights = {name: find_rim_height(original_points, original_indices, center) for name, center in centers}

    out_points = [tuple(p) for p in original_points]
    out_faces: list[list[int]] = []
    out_normals: list[object] = []
    out_pvars: dict[str, list[object]] = {name: [] for name in face_varying}
    out_from_original: list[int] = []
    clipped = 0

    for face_index, face in enumerate(original_indices):
        tri3 = original_points[face]
        tri2 = tri3[:, (0, 2)]
        # At most one opening can touch a triangle in this range.  Select the
        # first positive-area intersection after a cheap XY bounding-box test.
        hit_hole = None
        for _, center, hole in holes:
            lower = tri2.min(axis=0)
            upper = tri2.max(axis=0)
            if (lower <= center + OPENING_RADIUS).all() and (upper >= center - OPENING_RADIUS).all():
                intersection = convex_intersection(list(tri2), hole)
                if abs(polygon_area(intersection)) > 1e-12:
                    hit_hole = hole
                    break
        if hit_hole is None:
            out_face_index = len(out_faces)
            out_faces.append([int(v) for v in face])
            out_from_original.append(face_index)
            out_normals.extend(original_normals[face_index * 3:face_index * 3 + 3])
            for name, values in face_varying.items():
                out_pvars[name].extend(values[face_index * 3:face_index * 3 + 3])
            continue

        # Subtract the convex hole one edge at a time.  Each piece emitted on
        # the outside side of an edge is already final; the inside remainder is
        # carried to the next edge.  The final inside remainder is discarded.
        pending: list[list[np.ndarray]] = [[np.asarray(v, dtype=float) for v in tri2]]
        pieces: list[list[np.ndarray]] = []
        for i, a in enumerate(hit_hole):
            b = hit_hole[(i + 1) % len(hit_hole)]
            next_pending: list[list[np.ndarray]] = []
            for poly in pending:
                outside = clip_half_plane(poly, a, b, False)
                if len(outside) >= 3 and abs(polygon_area(outside)) > 1e-12:
                    pieces.append(outside)
                inside = clip_half_plane(poly, a, b, True)
                if len(inside) >= 3 and abs(polygon_area(inside)) > 1e-12:
                    next_pending.append(inside)
            pending = next_pending
            if not pending:
                break
        if not pieces:
            raise ValueError(f"Opening fully removed floor triangle {face_index}")
        clipped += 1
        original_sign = 1.0 if polygon_area(list(tri2)) >= 0 else -1.0
        for piece in pieces:
            if polygon_area(piece) * original_sign < 0:
                piece = list(reversed(piece))
            # Convex polygons can be triangulated as a fan.  Triangles are
            # intentionally unshared because every new corner needs its own
            # interpolated face-varying normal and UV payload.
            for i in range(1, len(piece) - 1):
                tri_piece = [piece[0], piece[i], piece[i + 1]]
                weights_piece = [barycentric(point2, tri3) for point2 in tri_piece]
                points_piece = [np.dot(weights, tri3) for weights in weights_piece]
                # USD stores point3f as float32.  Tiny fan slivers at a
                # polygon/triangle tangent can therefore collapse to a zero
                # area face after quantization even though their double
                # precision construction area was positive.  Drop those
                # degenerate faces before writing the mesh.
                points_f32 = np.asarray(points_piece, dtype=np.float32)
                area_f32 = np.linalg.norm(np.cross(points_f32[1] - points_f32[0],
                                                    points_f32[2] - points_f32[0]))
                if len({tuple(row) for row in points_f32}) < 3 or area_f32 <= 1e-10:
                    continue
                indices_new: list[int] = []
                for weights, point3 in zip(weights_piece, points_piece):
                    indices_new.append(len(out_points))
                    out_points.append(tuple(point3))
                    out_normals.append(interpolate_value(original_normals[face_index * 3:face_index * 3 + 3], weights, True))
                    for name, values in face_varying.items():
                        out_pvars[name].append(interpolate_value(values[face_index * 3:face_index * 3 + 3], weights))
                out_faces.append(indices_new)
                out_from_original.append(face_index)

    set_mesh_data(floor, out_points, out_faces, out_normals)
    for name, values in out_pvars.items():
        pvar = UsdGeom.PrimvarsAPI(floor).GetPrimvar(name)
        pvar.GetAttr().Set(values)

    # Reindex material subsets against the rebuilt face stream.  Keep names,
    # bindings, and the partition family intact.
    for path, old_members in subset_members.items():
        subset = UsdGeom.Subset(stage.GetPrimAtPath(path))
        subset.GetIndicesAttr().Set(Vt.IntArray([
            i for i, source_face in enumerate(out_from_original) if source_face in old_members
        ]))
    return {"clippedTriangles": float(clipped), **rim_heights}


def ring_mesh(
    stage: Usd.Stage,
    path: str,
    center: tuple[float, float],
    z_top: float,
    z_bottom: float,
    outer_radius: float,
    inner_radius: float,
    mat: UsdShade.Material,
    segments: int = OPENING_SIDES,
) -> UsdGeom.Mesh:
    """Create a vertical annular wall in USD X/Y, with USD Z as depth axis?"""

    # USD's Y axis is world up.  center is USD (x,z), so points are (x,y,z).
    points: list[tuple[float, float, float]] = []
    for z in (z_top, z_bottom):
        for radius in (outer_radius, inner_radius):
            points.extend((
                (center[0] + radius * math.cos(i * 2 * math.pi / segments), z,
                 center[1] + radius * math.sin(i * 2 * math.pi / segments))
                for i in range(segments)
            ))
    # index group: top outer, top inner, bottom outer, bottom inner
    faces: list[list[int]] = []
    for i in range(segments):
        n = (i + 1) % segments
        # The positive-angle ring advances clockwise when viewed from +Y.
        # Keep the top annulus +Y, outer wall +radial, inner wall into the
        # cavity, and the hidden underside -Y.
        faces.append([i, n, segments + n, segments + i])
        faces.append([2 * segments + i, 2 * segments + n, 3 * segments + n, 3 * segments + i])
        faces.append([i, n, 2 * segments + n, 2 * segments + i])
        faces.append([segments + i, 3 * segments + i, 3 * segments + n, segments + n])
    mesh = UsdGeom.Mesh.Define(stage, path)
    set_mesh_data(mesh, points, faces, mesh_normals(points, faces))
    bind(mesh, mat)
    return mesh


def disk_mesh(stage: Usd.Stage, path: str, center: tuple[float, float], z: float,
              radius: float, mat: UsdShade.Material, segments: int = OPENING_SIDES) -> UsdGeom.Mesh:
    points = [(center[0], z, center[1])]
    points.extend((center[0] + radius * math.cos(i * 2 * math.pi / segments), z,
                   center[1] + radius * math.sin(i * 2 * math.pi / segments)) for i in range(segments))
    faces = [[0, (i + 1) % segments + 1, i + 1] for i in range(segments)]
    mesh = UsdGeom.Mesh.Define(stage, path)
    set_mesh_data(mesh, points, faces, mesh_normals(points, faces))
    bind(mesh, mat)
    return mesh


def cylinder_mesh(stage: Usd.Stage, path: str, center: tuple[float, float], z0: float, z1: float,
                  radius: float, mat: UsdShade.Material, segments: int = 16) -> UsdGeom.Mesh:
    points = [
        (center[0] + radius * math.cos(i * 2 * math.pi / segments), z, center[1] + radius * math.sin(i * 2 * math.pi / segments))
        for z in (z0, z1) for i in range(segments)
    ]
    faces = [[i, segments + i, segments + (i + 1) % segments, (i + 1) % segments] for i in range(segments)]
    mesh = UsdGeom.Mesh.Define(stage, path)
    set_mesh_data(mesh, points, faces, mesh_normals(points, faces))
    bind(mesh, mat)
    return mesh


def pole_mesh(stage: Usd.Stage, path: str, center: tuple[float, float], base_z: float,
              ivory: UsdShade.Material, charcoal: UsdShade.Material) -> UsdGeom.Mesh:
    # Keep the visible shaft, painted band, and cloth at their approved
    # authored heights.  Only the lowest ring is extended through the cup so
    # the shaft is seated in the ferrule rather than hovering at the green
    # surface.  ``base_z`` remains the grass-level rim height used by the
    # existing flag/fabric geometry.
    rings = ((-CUP_DEPTH, 0.0065), (0.08, 0.0065), (1.18, 0.0125), (1.25, 0.0125),
             (1.32, 0.0125), (POLE_HEIGHT, 0.0065))
    segments = 16
    points = [
        (center[0] + radius * math.cos(i * 2 * math.pi / segments), base_z + height,
         center[1] + radius * math.sin(i * 2 * math.pi / segments))
        for height, radius in rings for i in range(segments)
    ]
    faces: list[list[int]] = []
    band_faces: list[int] = []
    for ring in range(len(rings) - 1):
        for i in range(segments):
            faces.append([ring * segments + i, (ring + 1) * segments + i,
                          (ring + 1) * segments + (i + 1) % segments, ring * segments + (i + 1) % segments])
            if ring in (3, 4):
                band_faces.append(len(faces) - 1)
    mesh = UsdGeom.Mesh.Define(stage, path)
    set_mesh_data(mesh, points, faces, mesh_normals(points, faces))
    bind(mesh, ivory)
    subset = UsdGeom.Subset.Define(stage, path + "/paintedBand")
    subset.CreateElementTypeAttr().Set(UsdGeom.Tokens.face)
    subset.CreateFamilyNameAttr().Set(UsdShade.Tokens.materialBind)
    subset.GetIndicesAttr().Set(Vt.IntArray(band_faces))
    UsdGeom.Subset.SetFamilyType(mesh, UsdShade.Tokens.materialBind, UsdGeom.Tokens.partition)
    UsdShade.MaterialBindingAPI.Apply(subset.GetPrim()).Bind(charcoal)
    body = UsdGeom.Subset.Define(stage, path + "/poleBody")
    body.CreateElementTypeAttr().Set(UsdGeom.Tokens.face)
    body.CreateFamilyNameAttr().Set(UsdShade.Tokens.materialBind)
    body_faces = [i for i in range(len(faces)) if i not in set(band_faces)]
    body.GetIndicesAttr().Set(Vt.IntArray(body_faces))
    UsdShade.MaterialBindingAPI.Apply(body.GetPrim()).Bind(ivory)
    return mesh


def flag_mesh(stage: Usd.Stage, path: str, center: tuple[float, float], base_z: float,
              mat: UsdShade.Material) -> UsdGeom.Mesh:
    """Create a slightly bowed, gently sagging solid-color cloth panel."""

    columns, rows = 8, 5
    points: list[tuple[float, float, float]] = []
    for row in range(rows):
        v = row / (rows - 1)
        for col in range(columns):
            u = col / (columns - 1)
            # Top remains at base+2.27, while the free edge sags by <=.03 m.
            sag = 0.03 * math.sin(math.pi * u) * (0.25 + 0.75 * v)
            z = base_z + 2.27 - FLAG_HEIGHT * v - sag
            # Curvature is in OPS X, which is -USD Z; keep it shallow and
            # centered so the panel reads as cloth rather than a flat card.
            curve = 0.035 * math.sin(math.pi * u)
            points.append((center[0] + FLAG_WIDTH * u, z, center[1] - curve))
    faces: list[list[int]] = []
    for row in range(rows - 1):
        for col in range(columns - 1):
            a = row * columns + col
            b = a + 1
            c = a + columns + 1
            d = a + columns
            faces.extend(([a, b, c], [a, c, d]))
    mesh = UsdGeom.Mesh.Define(stage, path)
    set_mesh_data(mesh, points, faces, mesh_normals(points, faces))
    bind(mesh, mat)
    mesh.CreateDoubleSidedAttr().Set(True)
    return mesh


def author_props(stage: Usd.Stage, root: Usd.Prim, targets: Sequence[dict], rim_heights: dict[str, float],
                preserve_existing_cups: bool = False) -> None:
    root_path = str(root.GetPath())
    ivory = UsdShade.Material(stage.GetPrimAtPath(root_path + "/Looks/Furniture_warm_ivory"))
    charcoal = UsdShade.Material(stage.GetPrimAtPath(root_path + "/Looks/Furniture_charcoal"))
    if not preserve_existing_cups:
        dark = material(stage, root_path + "/Looks/Cup_dark_recess", (0.012, 0.018, 0.010), 0.98)
        liner = material(stage, root_path + "/Looks/Cup_white_liner", (0.90, 0.90, 0.84), 0.62)
        ferrule = material(stage, root_path + "/Looks/Cup_ferrule", (0.055, 0.060, 0.052), 0.72)

    for target in targets:
        ident, yards = target["id"], target["yards"]
        center_ops = np.array((target["flag"]["x"], target["flag"]["y"]), dtype=float)
        center_usd = (float(center_ops[1]), float(-center_ops[0]))
        base_z = float(rim_heights[ident])
        old_pole = root_path + f"/Flag_{ident}_{yards}"
        old_flag = root_path + f"/Flag_{ident}_{yards}_Fabric"
        # Remove the legacy low-detail pole and flat fabric in place.  The
        # names remain stable for downstream consumers and authored landmarks.
        stage.RemovePrim(old_pole)
        stage.RemovePrim(old_flag)
        pole_mesh(stage, old_pole, center_usd, base_z, ivory, charcoal)
        flag_mesh(stage, old_flag, center_usd, base_z,
                  UsdShade.Material(stage.GetPrimAtPath(root_path + f"/Looks/Flag_{ident}")))

        if preserve_existing_cups:
            continue
        cup_root = UsdGeom.Xform.Define(stage, root_path + f"/Cup_{ident}_{yards}")
        cup_root.GetPrim().CreateAttribute("opsCenter", Sdf.ValueTypeNames.Float2).Set(
            Gf.Vec2f(float(center_ops[0]), float(center_ops[1])))
        cup_root.GetPrim().CreateAttribute("openingRadius", Sdf.ValueTypeNames.Float).Set(OPENING_RADIUS)
        cup_root.GetPrim().CreateAttribute("recessDepth", Sdf.ValueTypeNames.Float).Set(CUP_DEPTH)
        cup_root.GetPrim().CreateAttribute("linerStartBelowRim", Sdf.ValueTypeNames.Float).Set(LINER_START)
        cup_path = str(cup_root.GetPath())
        ring_mesh(stage, cup_path + "/Recess", center_usd, base_z + 0.0005, base_z - LINER_START,
                  OPENING_RADIUS, OPENING_RADIUS - 0.003, dark)
        ring_mesh(stage, cup_path + "/Liner", center_usd, base_z - LINER_START, base_z - CUP_DEPTH,
                  0.052, 0.0495, liner)
        disk_mesh(stage, cup_path + "/Bottom", center_usd, base_z - CUP_DEPTH, 0.0495, dark)
        cylinder_mesh(stage, cup_path + "/Ferrule", center_usd, base_z - CUP_DEPTH - 0.001,
                      base_z - CUP_DEPTH + 0.024, 0.011, ferrule, 16)


def existing_cup_rim_heights(stage: Usd.Stage, root: Usd.Prim,
                             targets: Sequence[dict]) -> dict[str, float]:
    """Read grass-level rims from an already cut accepted cup stage.

    The first pass of this tool cuts Floor_Surface and authors each cup.  A
    later art-only pass must not reconstruct that geometry, so derive the
    original rim from the existing Recess top ring instead.  The .0005 offset
    is the authored overlap used by ``author_props``.
    """

    rim_heights: dict[str, float] = {}
    for target in targets:
        ident, yards = target["id"], target["yards"]
        cup = root.GetChild(f"Cup_{ident}_{yards}")
        recess = cup.GetChild("Recess") if cup else Usd.Prim()
        if not recess or recess.GetTypeName() != "Mesh":
            raise ValueError(f"Accepted stage is missing Cup_{ident}_{yards}/Recess")
        points = np.asarray(UsdGeom.Mesh(recess).GetPointsAttr().Get(), dtype=float)
        if points.size == 0:
            raise ValueError(f"Accepted stage has empty Cup_{ident}_{yards}/Recess")
        rim_heights[ident] = float(points[:, 1].max()) - 0.0005
    return rim_heights


def uniform_timber_bindings(stage: Usd.Stage, root: Usd.Prim) -> dict[str, int]:
    """Use the existing weathered grain on every timber divider face.

    The accepted stage deliberately keeps the honey material and texture in
    the package for byte-preservation and future source regeneration.  Only
    the alternate material bindings beneath Grass_Station_Timber_Divider are
    changed; blackened-steel hardware and every other scene binding remain
    untouched.
    """

    weathered = UsdShade.Material.Get(stage, str(root.GetPath()) + "/Looks/Timber_Weathered")
    if not weathered:
        raise ValueError(f"Missing Timber_Weathered material beneath {root.GetPath()}")

    station_count = 0
    rebound = 0
    for prim in stage.Traverse():
        is_station = prim.GetName().startswith("Grass_Station_Timber_Divider")
        is_station_subset = prim.GetParent().GetName().startswith("Grass_Station_Timber_Divider")
        if not (is_station or is_station_subset):
            continue
        if is_station and prim.GetTypeName() == "Mesh":
            station_count += 1
        # The timber and hardware are authored as partition subsets on the
        # divider mesh.  Rebinding only the subset carrying Timber_Honey keeps
        # topology, face membership, UVs, hardware, and other overrides intact.
        if prim.GetTypeName() != "GeomSubset":
            continue
        binding = UsdShade.MaterialBindingAPI(prim).GetDirectBinding()
        material = binding.GetMaterial()
        if material and material.GetPath().name == "Timber_Honey":
            # GetDirectBinding() is read-only; author the replacement on the
            # same subset relationship through the schema API.
            UsdShade.MaterialBindingAPI(prim).Bind(weathered)
            rebound += 1
    return {"timberStations": station_count, "timberHoneyBindingsRebound": rebound}


def extract_package(src: Path, work: Path) -> tuple[Path, Path]:
    with zipfile.ZipFile(src) as package:
        package.extractall(work)
    usdc = work / f"{src.stem}.usdc"
    if not usdc.exists():
        raise FileNotFoundError(f"USDZ has no {usdc.name}")
    return work, usdc


def build_scene(src: Path, dst: Path, work: Path) -> dict:
    extract_root, usdc = extract_package(src, work / "extracted")
    stage = Usd.Stage.Open(str(usdc))
    if not stage:
        raise RuntimeError(f"Could not open {usdc}")
    root = stage.GetDefaultPrim()
    if not root:
        raise RuntimeError(f"Missing default prim in {src}")
    scene_name = root.GetName()
    timber_result = uniform_timber_bindings(stage, root)
    rim_heights: dict[str, float] = {}
    if scene_name in {"TargetRange", "ChallengeRange"}:
        slug = "target-range" if scene_name == "TargetRange" else "challenge-range"
        manifest_path = src.parent / f"{slug}-geometry.json"
        manifest = json.loads(manifest_path.read_text())
        centers = [(t["id"], np.array((float(t["flag"]["y"]), -float(t["flag"]["x"])))) for t in manifest["targets"]]
        cup_paths = [root.GetChild(f"Cup_{target['id']}_{target['yards']}") for target in manifest["targets"]]
        preserve_existing_cups = all(bool(cup) for cup in cup_paths)
        if preserve_existing_cups:
            # Do not touch the already approved real cut/cup geometry.
            rim_heights = existing_cup_rim_heights(stage, root, manifest["targets"])
        else:
            if any(bool(cup) for cup in cup_paths):
                raise ValueError(f"{scene_name} has a partial cup set; refusing to rebuild live cup geometry")
            rim_heights = author_floor(stage, root, centers)
        author_props(stage, root, manifest["targets"], rim_heights,
                     preserve_existing_cups=preserve_existing_cups)
    elif scene_name != "FlatPractice":
        raise ValueError(f"Unexpected Northeast scene root {scene_name!r}")

    # Export the root layer rather than the composed stage.  Stage.Export
    # resolves package-relative Sdf.AssetPath values to absolute paths when
    # the source was extracted, which would make a black/missing-texture USDZ.
    # Exporting the root layer keeps the original relative textures/ opinions.
    exported = extract_root / f"{src.stem}.usdc"
    stage.GetRootLayer().Export(str(exported), "")

    # usdzip supplies the USDZ 64-byte data alignment required by ARKit.  Pass
    # an explicit root file followed by explicit texture files so no scratch
    # directory names or extra resources enter the package.
    dst.parent.mkdir(parents=True, exist_ok=True)
    texture_files = [
        str(file.relative_to(extract_root))
        for file in sorted(extract_root.joinpath("textures").rglob("*"))
        if file.is_file()
    ]
    subprocess.run(["/usr/bin/usdzip", str(dst), exported.name, *texture_files],
                   cwd=str(extract_root), check=True)
    return {"scene": root.GetName(), **rim_heights, **timber_result,
            "packageBytes": dst.stat().st_size,
            "sourceTextureFiles": len(list((extract_root / "textures").glob("*")))}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, default=CANONICAL,
                        help="Directory containing the approved input USDZ packages and manifests")
    parser.add_argument("--output-dir", type=Path, default=CANONICAL,
                        help="Directory receiving the three Northeast USDZ scenes")
    parser.add_argument("--work-dir", type=Path, default=None,
                        help="Scratch directory (never used as an app asset source)")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if args.work_dir is None:
        args.work_dir = Path(tempfile.gettempdir()) / "opslaunch-range-art"
    args.work_dir.mkdir(parents=True, exist_ok=True)
    results = []
    for name in ("FlatPractice", "TargetRange", "ChallengeRange"):
        src = args.source_dir / f"{name}.usdz"
        dst = args.output_dir / f"{name}.usdz"
        if not src.exists():
            raise FileNotFoundError(src)
        work = Path(tempfile.mkdtemp(prefix=name + "-", dir=str(args.work_dir)))
        # Never export over an input path in-place while it is open.  A caller
        # can use --output-dir equal to --source-dir because replacement occurs
        # only after this scene's staged package is closed.
        staged = work / f"{name}.usdz"
        result = build_scene(src, staged, work)
        dst.parent.mkdir(parents=True, exist_ok=True)
        if dst.resolve() == src.resolve():
            backup = work / f"{name}.approved.usdz"
            shutil.copy2(src, backup)
        os.replace(staged, dst)
        results.append(result)
    print(json.dumps(results, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
