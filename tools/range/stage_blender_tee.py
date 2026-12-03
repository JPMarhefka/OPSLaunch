#!/usr/bin/env python3
"""Stage the bounded v58 Tee diagnostic pair and a provenance descriptor.

The source archive is treated as immutable. Only the reference PNG, the
scene-linear color EXR, the camera-Z depth EXR, and small receipts are copied;
the 128 MB manifest and the rest of the 4 GB handoff are never bundled.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
import zipfile
from pathlib import Path


ARCHIVE_PATHS = {
    "manifest": "package/mobile_manifest.json",
    "receipt": "diagnostics/fixed_view_color_depth_feasibility_v57/fixed_view_color_depth_feasibility_v57_receipt.json",
    "depth_diagnostic": "diagnostics/fixed_view_color_depth_feasibility_v57/v57_depth_occlusion_diagnostic.json",
    "reference": "diagnostics/fixed_view_color_depth_feasibility_v57/v57_tee_environment_display_preview.png",
    "color": "diagnostics/fixed_view_color_depth_feasibility_v57/v57_tee_environment_color_scene_linear.exr",
    "depth": "diagnostics/fixed_view_color_depth_feasibility_v57/v57_tee_environment_camera_z_depth.exr",
}

OUTPUT_NAMES = {
    "reference": "BlenderTeeReference.png",
    "color": "BlenderTeeColor.exr",
    "depth": "BlenderTeeDepth.exr",
    "descriptor": "BlenderTeeContract.json",
}

EXPECTED = {
    "reference": {"sha256": "b2712b57dbbcfdcfa506a64801344aabac208cbf8b688861f9d1797dd8be7247", "bytes": 14914180, "dimensions": [2622, 1206], "channels": 4},
    "color": {"sha256": "4a154c96459503a40831f781145a297e5543cf7ff654f6a1b44bc1f98dc76ae0", "bytes": 13133430, "dimensions": [2622, 1206], "channels": 4},
    "depth": {"sha256": "3a5d4b5df4ad8838a744173ce99fb5c162f4685353a070db370a311fc269e861", "bytes": 12668644, "dimensions": [2622, 1206], "channels": 1},
}

APPROVED_CAMERA_NAME = "camera.tee"
APPROVED_CAMERA_SOURCE_SHA256 = "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7"
APPROVED_CAMERA_MATRIX_SHA256 = "4678cafa2224dbb28f7141306654f1dbe19c5ed52a8349017c56112a63b5cc69"
APPROVED_FIXED_VIEW_RECEIPT_SHA256 = "926bdb2f9d451182a3706c3c7b4a9a76ee29d56d4e57f5c0695f99cb7a1b12dd"
APPROVED_DEPTH_RECEIPT_SHA256 = "8637b973bf91566c5dca38c73be7ed1fa80703babe765c56b8f289313abec614"


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def png_dimensions(data: bytes) -> list[int]:
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("reference is not a PNG with an IHDR")
    return list(struct.unpack(">II", data[16:24]))


def exr_dimensions_and_channels(data: bytes) -> tuple[list[int], int]:
    if data[:4] != b"v/1\x01":
        raise ValueError("diagnostic is not an OpenEXR file")
    offset = 8  # magic + version/flags
    data_window: tuple[int, int, int, int] | None = None
    channels: int | None = None
    while offset < len(data):
        end_name = data.find(b"\0", offset)
        if end_name < 0:
            raise ValueError("unterminated OpenEXR attribute name")
        if end_name == offset:
            break
        name = data[offset:end_name].decode("ascii")
        offset = end_name + 1
        end_type = data.find(b"\0", offset)
        if end_type < 0 or offset + 4 > len(data):
            raise ValueError("malformed OpenEXR attribute")
        kind = data[offset:end_type].decode("ascii")
        offset = end_type + 1
        size = struct.unpack_from("<I", data, offset)[0]
        offset += 4
        payload = data[offset:offset + size]
        offset += size
        if name == "dataWindow" and kind == "box2i" and size == 16:
            data_window = struct.unpack("<4i", payload)
        elif name == "channels" and kind == "chlist":
            count = 0
            cursor = 0
            while cursor < len(payload) and payload[cursor] != 0:
                terminator = payload.find(b"\0", cursor)
                if terminator < 0 or terminator + 17 > len(payload):
                    raise ValueError("malformed OpenEXR channel list")
                cursor = terminator + 1 + 16
                count += 1
            channels = count
    if data_window is None or channels is None:
        raise ValueError("OpenEXR lacks dataWindow or channels")
    min_x, min_y, max_x, max_y = data_window
    return [max_x - min_x + 1, max_y - min_y + 1], channels


def source_reader(source: Path):
    if source.is_file() and source.suffix.lower() == ".zip":
        archive = zipfile.ZipFile(source)
        names = [entry.filename for entry in archive.infolist()]
        duplicates = sorted({name for name in names if names.count(name) > 1})
        if duplicates:
            raise ValueError(f"duplicate archive entries: {', '.join(duplicates)}")
        missing = [path for path in ARCHIVE_PATHS.values() if path not in names]
        if missing:
            raise ValueError("archive missing required entries: " + ", ".join(missing))
        return lambda path: archive.read(path), archive
    if not source.is_dir():
        raise ValueError(f"source must be a handoff directory or ZIP: {source}")
    missing = [path for path in ARCHIVE_PATHS.values() if not (source / path).is_file()]
    if missing:
        raise ValueError("handoff directory missing required files: " + ", ".join(missing))
    return lambda path: (source / path).read_bytes(), None


def validate_resource(kind: str, data: bytes) -> dict:
    actual = {"sha256": sha256(data), "bytes": len(data)}
    expected = EXPECTED[kind]
    if actual["sha256"] != expected["sha256"] or actual["bytes"] != expected["bytes"]:
        raise ValueError(f"{kind} hash/size mismatch: {actual}, expected {expected}")
    if kind == "reference":
        dimensions, channels = png_dimensions(data), 4
    else:
        dimensions, channels = exr_dimensions_and_channels(data)
    if dimensions != expected["dimensions"] or channels != expected["channels"]:
        raise ValueError(f"{kind} dimensions/channels mismatch: {dimensions}/{channels}, expected {expected}")
    actual.update({"dimensions": dimensions, "channels": channels})
    return actual


def stage(source: Path, output: Path) -> dict:
    read, archive = source_reader(source)
    try:
        manifest = read(ARCHIVE_PATHS["manifest"])
        receipt = json.loads(read(ARCHIVE_PATHS["receipt"]))
        depth_diagnostic = json.loads(read(ARCHIVE_PATHS["depth_diagnostic"]))
        receipt_hash = sha256(read(ARCHIVE_PATHS["receipt"]))
        depth_receipt_hash = sha256(read(ARCHIVE_PATHS["depth_diagnostic"]))
        if receipt_hash != APPROVED_FIXED_VIEW_RECEIPT_SHA256 or depth_receipt_hash != APPROVED_DEPTH_RECEIPT_SHA256:
            raise ValueError(f"approved receipt hash mismatch: fixed={receipt_hash}, depth={depth_receipt_hash}")
        resources = {kind: validate_resource(kind, read(path)) for kind, path in ARCHIVE_PATHS.items() if kind in EXPECTED}
        manifest_hash = sha256(manifest)
        if manifest_hash != "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b":
            raise ValueError(f"sealed manifest hash mismatch: {manifest_hash}")
        output.mkdir(parents=True, exist_ok=True)
        for kind in ("reference", "color", "depth"):
            (output / OUTPUT_NAMES[kind]).write_bytes(read(ARCHIVE_PATHS[kind]))

        camera = receipt["camera"]
        if camera["name"] != APPROVED_CAMERA_NAME:
            raise ValueError(f"camera identity mismatch: {camera['name']}")
        if camera["matrixSHA256"] != APPROVED_CAMERA_MATRIX_SHA256:
            raise ValueError(f"camera matrix hash mismatch: {camera['matrixSHA256']}")
        if depth_diagnostic["source"]["sha256"] != APPROVED_CAMERA_SOURCE_SHA256:
            raise ValueError(f"camera source hash mismatch: {depth_diagnostic['source']['sha256']}")
        if camera["resolution"] != [2622, 1206] or camera["pixelAspect"] != [1, 1]:
            raise ValueError(f"camera viewport mismatch: {camera['resolution']} / {camera['pixelAspect']}")
        descriptor = {
            "admissionAuthorized": False,
            "defaultManifest": {"path": "package/mobile_manifest.json", "sha256": manifest_hash, "generation": "v47-sealed-default"},
            "camera": {
                "id": camera["name"],
                "sourceSHA256": depth_diagnostic["source"]["sha256"],
                "projection": {
                    "matrixWorld": [value for row in camera["matrixWorld"] for value in row],
                    "matrixSHA256": camera["matrixSHA256"],
                    "viewport": {"width": camera["resolution"][0], "height": camera["resolution"][1], "pixelAspectX": camera["pixelAspect"][0], "pixelAspectY": camera["pixelAspect"][1]},
                    "clipStart": camera["clipStart"],
                    "clipEnd": camera["clipEnd"],
                    "viewFrameUnitCorners": [{"x": corner[0], "y": corner[1]} for corner in camera["viewFrameUnitCorners"]],
                },
            },
            "staticSceneState": "World|lights:Fill_Area,Jacaranda_Fill,Rim_Area,Sun_Daylight|view:AgX|exposure:1|filmTransparent:false|seed:unqualified",
            "ballExclusionPolicy": "Shot_Teed_Ball excluded from static export; dynamic sphere probe only",
            "requiredResources": [
                {"path": OUTPUT_NAMES["reference"], "sha256": resources["reference"]["sha256"], "byteCount": resources["reference"]["bytes"], "dimensions": {"width": 2622, "height": 1206, "pixelAspectX": 1, "pixelAspectY": 1}, "channels": 4, "semantic": "referencePNG"},
                {"path": OUTPUT_NAMES["color"], "sha256": resources["color"]["sha256"], "byteCount": resources["color"]["bytes"], "dimensions": {"width": 2622, "height": 1206, "pixelAspectX": 1, "pixelAspectY": 1}, "channels": 4, "semantic": "sceneLinearColor"},
                {"path": OUTPUT_NAMES["depth"], "sha256": resources["depth"]["sha256"], "byteCount": resources["depth"]["bytes"], "dimensions": {"width": 2622, "height": 1206, "pixelAspectX": 1, "pixelAspectY": 1}, "channels": 1, "semantic": "cameraZ", "cameraZSentinel": 1000000000},
            ],
            "receipts": {
                "fixedView": receipt_hash,
                "depthOcclusion": depth_receipt_hash,
            },
            "limitations": ["diagnostic-only", "AgX parity pending", "contact shadows pending", "single fixed Tee camera", "no runtime admission"],
        }
        (output / OUTPUT_NAMES["descriptor"]).write_text(json.dumps(descriptor, indent=2) + "\n", encoding="utf-8")
        return {"output": str(output), "manifestSHA256": manifest_hash, "resources": resources, "archive": str(source)}
    finally:
        if archive is not None:
            archive.close()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True, help="immutable handoff ZIP or extracted handoff root")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(stage(args.source, args.output), indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
