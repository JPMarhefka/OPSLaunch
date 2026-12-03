#!/usr/bin/env python3
"""Render compact, daylight selector previews from the authored Northeast USDZs.

The authored packages are opened read-only by ``usdrecord``.  A temporary
session layer supplies only a perspective camera and review lighting; the
native RGBA render is composited with a small render-only sky plate so the
picker card retains a stable blue-sky band even when Metal leaves the dome
background transparent.
"""

from __future__ import annotations

import argparse
import math
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter


SCENES = ("FlatPractice", "TargetRange", "ChallengeRange")
WIDTH = 900
HEIGHT = 506


def _unit(vector: tuple[float, float, float]) -> tuple[float, float, float]:
    length = math.sqrt(sum(value * value for value in vector))
    return tuple(value / length for value in vector)


def _cross(a: tuple[float, float, float], b: tuple[float, float, float]) -> tuple[float, float, float]:
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def _camera_matrix(
    eye: tuple[float, float, float],
    target: tuple[float, float, float],
) -> tuple[tuple[float, float, float], ...]:
    """Return a positive-determinant row-vector USD camera transform."""

    forward = _unit(tuple(target[index] - eye[index] for index in range(3)))
    # Stage coordinates are (OPS y, height, -OPS x).  This right vector keeps
    # the tee/near side on the left while local camera -Z aims at the target.
    right = _unit((-forward[2], 0.0, forward[0]))
    up = _cross(right, forward)
    back = tuple(-value for value in forward)
    return right, up, back


def _session_text(
    sky_path: Path,
    eye: tuple[float, float, float],
    target: tuple[float, float, float],
) -> str:
    rows = _camera_matrix(eye, target)
    matrix_rows = [
        f"({row[0]:.9f}, {row[1]:.9f}, {row[2]:.9f}, 0)"
        for row in rows
    ]
    matrix_rows.append(f"({eye[0]:.9f}, {eye[1]:.9f}, {eye[2]:.9f}, 1)")
    matrix = ",\n            ".join(matrix_rows)
    return f'''#usda 1.0

def "OpsPreview"
{{
    def Camera "Camera"
    {{
        float2 clippingRange = (0.1, 2000)
        float focalLength = 32
        float horizontalAperture = 36
        float verticalAperture = 20.25
        matrix4d xformOp:transform = (
            {matrix}
        )
        uniform token[] xformOpOrder = ["xformOp:transform"]
    }}

    def DistantLight "Sun"
    {{
        float inputs:angle = 6
        color3f inputs:color = (1, 0.95, 0.85)
        float inputs:intensity = 1.8
        float3 xformOp:rotateXYZ = (-42, -28, 0)
        uniform token[] xformOpOrder = ["xformOp:rotateXYZ"]
    }}

    def DistantLight "SkyFill"
    {{
        float inputs:angle = 25
        color3f inputs:color = (0.67, 0.78, 1)
        float inputs:intensity = 0.7
        float3 xformOp:rotateXYZ = (-22, 145, 0)
        uniform token[] xformOpOrder = ["xformOp:rotateXYZ"]
    }}

    def DomeLight "Sky"
    {{
        float inputs:intensity = 1
        asset inputs:texture:file = @{sky_path}@
    }}
}}
'''


def _write_sky(path: Path) -> None:
    image = Image.new("RGB", (WIDTH, HEIGHT))
    pixels = []
    for y in range(HEIGHT):
        blend = min(1.0, max(0.0, y / 150.0)) ** 0.7
        top = (95, 170, 225)
        horizon = (193, 220, 235)
        color = tuple(round(top[i] * (1.0 - blend) + horizon[i] * blend) for i in range(3))
        pixels.extend([color] * WIDTH)
    image.putdata(pixels)
    sky = image.convert("RGBA")

    clouds = Image.new("RGBA", (WIDTH, HEIGHT), (0, 0, 0, 0))
    draw = ImageDraw.Draw(clouds)
    # A few broad, low-opacity wisps stay believable at card scale and avoid
    # the hard silhouette that a procedural cloud mask can introduce.
    cloud_specs = (
        (-75, 35, 170, 22, 92), (120, 62, 110, 18, 78),
        (365, 27, 150, 24, 96), (625, 64, 125, 18, 82),
        (855, 32, 175, 25, 100),
    )
    for x, y, radius_x, radius_y, alpha in cloud_specs:
        draw.ellipse(
            (x - radius_x, y - radius_y, x + radius_x, y + radius_y),
            fill=(255, 255, 255, alpha),
        )
    sky = Image.alpha_composite(sky, clouds.filter(ImageFilter.GaussianBlur(18)))
    sky.convert("RGB").save(path, quality=90, optimize=True)


def render_scene(
    scene: str,
    source_dir: Path,
    output_dir: Path,
    work_dir: Path,
    sky_path: Path,
) -> dict[str, object]:
    # The same elevated side view keeps the three cards visually coherent and
    # puts Challenge's island pond near the visual center without cropping it.
    eye = (-112.0, 48.0, 48.0)
    target = (30.0, -35.0, -185.0)
    session = work_dir / f"{scene}-preview.usda"
    session.write_text(_session_text(sky_path, eye, target), encoding="utf-8")
    raw = work_dir / f"{scene}-preview.png"
    source = source_dir / f"{scene}.usdz"
    subprocess.run(
        [
            "/usr/bin/usdrecord", "--sessionLayer", str(session),
            "--camera", "/OpsPreview/Camera", "--disableCameraLight",
            "--renderer", "Metal", "--color", "sRGB", "--imageWidth", str(WIDTH),
            str(source), str(raw),
        ],
        check=True,
    )
    render = Image.open(raw).convert("RGBA")
    sky = Image.open(sky_path).convert("RGBA")
    result = Image.alpha_composite(sky, render).convert("RGB")
    destination = output_dir / f"{scene}-preview.jpg"
    destination.parent.mkdir(parents=True, exist_ok=True)
    result.save(destination, quality=88, optimize=True)
    return {
        "scene": scene,
        "output": str(destination),
        "resolution": [result.width, result.height],
        "bytes": destination.stat().st_size,
        "raw": str(raw),
        "session": str(session),
    }


def main() -> None:
    repo = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source-dir", type=Path,
        default=repo / "mobile/ios/OPSLaunchApp/RangeAssets/Northeast",
    )
    parser.add_argument(
        "--output-dir", type=Path,
        default=repo / "mobile/ios/OPSLaunchApp/RangeAssets/Northeast",
    )
    parser.add_argument(
        "--work-dir", type=Path,
        default=Path("/private/tmp/opslaunch-range-preview-work"),
    )
    args = parser.parse_args()
    args.work_dir.mkdir(parents=True, exist_ok=True)
    sky_path = args.work_dir / "preview-sky.jpg"
    _write_sky(sky_path)
    results = [
        render_scene(scene, args.source_dir, args.output_dir, args.work_dir, sky_path)
        for scene in SCENES
    ]
    import json
    print(json.dumps(results, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
