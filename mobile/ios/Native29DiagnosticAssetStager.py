#!/usr/bin/env python3
"""Fail-closed Native29 diagnostic asset staging for an app build.

This script is intentionally independent of the Swift loader. It validates
the sealed manifest, diagnostic contract, exact runtime closure, and every
selected resource hash before it writes the app's diagnostic namespace. The
source package lives outside the checkout; a local xcconfig supplies its path
for the developer's validation build. No source or contract path is copied
into the product.

An empty package setting is a successful *clear* operation. A configured but
invalid package fails before touching an existing destination. A configured
valid package is copied into a sibling and committed with a directory swap.
"""

from __future__ import annotations

import ctypes
import errno
import hashlib
import json
import os
import shutil
import stat
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable


MANIFEST_SHA256 = "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b"
PHYSICS_SHA256 = "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df"
GEOMETRY_SHA256 = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
CAMERA_SHA256 = "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7"
RUNTIME_CLOSURE_COUNT = 918
RUNTIME_CLOSURE_SHA256 = "4a8351f44b75f6599150656b4ec05baf72e83c7175e032dd8c490a1ff22691bb"
CONTRACT_SCHEMA = "Native29.source-completion-diagnostic-contract.v59r2"
EXPECTED_PENDING_ROWS = 32
RENAME_SWAP = 0x00000002
TEXTURE_PILOT_NAMESPACE = "Native29SourceBaselineTexturePilot"
TEXTURE_PILOT_CONTEXT = "Native29SourceBaselineTexturePilot.json"
TEXTURE_PILOT_CONTEXT_SHA256 = "7d6d0437b3ed67c0ab0b08d784a76242e40a68d5482e1a34ad4a7f85adacc224"
TEXTURE_PILOT_SHA256 = "f57003f16adfa56a7038f4bf4ed1c316ff03fa9b490201917bb6f01fdba91c98"
TEXTURE_PILOT_BYTES = 6308307
TEXTURE_PILOT_MEMBER = f"derivatives/tex-derivative-sha256{TEXTURE_PILOT_SHA256}-rgb-half-none.exr"
RAW_GEOMETRY_NAMESPACE = "Native29RawGeometry"
RAW_GEOMETRY_CONTEXT = "Native29RawGeometry.json"
RAW_GEOMETRY_CONTEXT_SHA256 = "50a06aef8d376b2e9b184fbcbc3cf1c14bf26bf6ae510096a07d128ce42e4494"
RAW_CAMERA_SKY_NAMESPACE = "Native29SourceCameraSky"
RAW_CAMERA_SKY_CONTEXT = "Native29SourceCameraSky.json"
RAW_CAMERA_SKY_CONTEXT_BYTES = 1854
RAW_CAMERA_SKY_CONTEXT_SHA256 = "405af996e71fe1a545db496b11eaebc1d35142a3975f79e4af0230f4a3a65f77"
RAW_CAMERA_SKY_SOURCE = "kloppenheim_03_puresky_2k.exr"
RAW_CAMERA_SKY_SOURCE_SHA256 = "ded1d56d1f7a7462cced247f53a193b8e4f995d4e53f9f734addcd58cad42eee"
RAW_CAMERA_SKY_SOURCE_BYTES = 19658210
RAW_CAMERA_SKY_MAPPING_SHA256 = "52139fa0eaea0742a5a2e122ee2636ca5def340348a71b28cdd98662688aa525"
RAW_CAMERA_SKY_TERMINAL_SHA256 = "1d2764fb05942eee7f2fe685a6b6a03ec0332ad658ca3492f181e1951e37f05d"
RAW_CAMERA_SKY_WORKER_SHA256 = "1a3a1425fe16d325ef6de70b9099f9e2985ac0fe70a2e512803f78f46c96b819"
RAW_CAMERA_SKY_MAPPING_MEMBER = "environment_mapping_result.json"
RAW_CAMERA_SKY_TERMINAL_MEMBER = "terminal_receipt.json"
RAW_CAMERA_SKY_WORKER_MEMBER = "worker_diagnostics.json"
RAW_CAMERA_SKY_GRADE = {
    "hue": 0.5,
    "saturation": 1.55,
    "value": 1.12,
    "fac": 1.0,
    "gamma": 0.82,
    "tintFactor": 0.42,
    "tintRGBA": [0.1, 0.34, 0.98, 1.0],
    "backgroundStrength": 0.78,
    "sourceProvenance": "blender-gpu-9e2066aef7ef|hue_sat_val|gamma|mix_color|background|linear-rec709",
}


class StageFailure(RuntimeError):
    pass


@dataclass(frozen=True)
class ValidationPins:
    manifest_sha256: str = MANIFEST_SHA256
    physics_sha256: str = PHYSICS_SHA256
    geometry_sha256: str = GEOMETRY_SHA256
    camera_sha256: str = CAMERA_SHA256
    closure_count: int = RUNTIME_CLOSURE_COUNT
    closure_sha256: str = RUNTIME_CLOSURE_SHA256
    contract_schema: str = CONTRACT_SCHEMA


PRODUCTION_PINS = ValidationPins()


def digest_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _canonical(path: Path) -> Path:
    return path.expanduser().absolute().resolve(strict=False)


def _reject_symlink_components(path: Path, label: str) -> None:
    absolute = path.expanduser().absolute()
    current = Path(absolute.anchor)
    for component in absolute.parts[1:]:
        current /= component
        if current.is_symlink():
            # /var is a stable macOS alias for /private/var. Build roots and
            # package inputs are not allowed to use this exception; only the
            # system alias is accepted so ordinary temporary paths work.
            if current == Path("/var") and current.resolve() == Path("/private/var"):
                continue
            raise StageFailure(f"{label} contains a symlink component: {current}")


def _inside(root: Path, candidate: Path, label: str) -> None:
    root = _canonical(root)
    candidate = _canonical(candidate)
    if candidate != root and root not in candidate.parents:
        raise StageFailure(f"{label} escapes its allowed root: {candidate}")


def _reject_overlap(first: Path, second: Path, label: str) -> None:
    first = _canonical(first)
    second = _canonical(second)
    if first == second or first in second.parents or second in first.parents:
        raise StageFailure(f"{label} overlaps")


def _safe_relative(value: str) -> Path:
    normalized = value.replace("\\", "/")
    candidate = Path(normalized)
    if not normalized or candidate.is_absolute() or ":" in normalized:
        raise StageFailure(f"unsafe package path: {value}")
    parts = [part for part in normalized.split("/") if part]
    if any(part in {".", ".."} for part in parts):
        raise StageFailure(f"unsafe package path: {value}")
    return Path(*parts)


def _regular_file(root: Path, relative: str, label: str) -> Path:
    safe = _safe_relative(relative)
    candidate = root / safe
    _reject_symlink_components(candidate, label)
    _inside(root, candidate, label)
    if not candidate.exists() or not candidate.is_file() or candidate.is_symlink():
        raise StageFailure(f"missing or linked {label}: {relative}")
    return candidate


def _tree_paths(root: Path) -> list[str]:
    _reject_symlink_components(root, "package root")
    root = _canonical(root)
    if not root.is_dir() or root.is_symlink():
        raise StageFailure(f"package root is not a directory: {root}")
    paths: list[str] = []
    folded: dict[str, str] = {}
    def record_namespace(relative: str) -> None:
        key = relative.casefold()
        previous = folded.get(key)
        if previous is not None and previous != relative:
            raise StageFailure(f"package path case collision: {previous} / {relative}")
        folded[key] = relative

    for directory, directories, files in os.walk(root, topdown=True, followlinks=False):
        directory_path = Path(directory)
        kept: list[str] = []
        for name in sorted(directories):
            child = directory_path / name
            if child.is_symlink():
                raise StageFailure(f"package contains symlink directory: {child}")
            kept.append(name)
            record_namespace(child.relative_to(root).as_posix())
        directories[:] = kept
        for name in sorted(files):
            child = directory_path / name
            if child.is_symlink():
                raise StageFailure(f"package contains symlink file: {child}")
            relative = child.relative_to(root).as_posix()
            record_namespace(relative)
            paths.append(relative)
    return sorted(paths)


def _closure_digest(ids: Iterable[str]) -> str:
    return hashlib.sha256(("\n".join(sorted(ids)) + "\n").encode()).hexdigest()


def _contract_admission(report: dict[str, Any], pins: ValidationPins) -> dict[str, Any]:
    admission = report.get("diagnosticContract") or report.get("diagnosticAdmission") or {}
    expected = {
        "schema": pins.contract_schema,
        "diagnosticOnly": True,
        "productionAdmission": "BLOCKED",
        "pendingApprovalCount": 33,
        "optionalV48Promoted": False,
        "appAdmissionBypass": False,
        "pointIndexBindingsBound": True,
        "sourceMasterSHA256": pins.geometry_sha256,
        "approvedCSHA256": pins.camera_sha256,
        "defaultManifestSHA256": pins.manifest_sha256,
        "physicsSHA256": pins.physics_sha256,
    }
    for key, value in expected.items():
        if admission.get(key) != value:
            raise StageFailure(f"diagnostic contract mismatch: {key}")
    if report.get("sparseAttributeEvidence", {}).get("runtimeReadRequired") is not False:
        raise StageFailure("contract marks evidence-only sidecars as runtime-required")
    if report.get("admissionAudit", {}).get("productionAdmission") != "BLOCKED":
        raise StageFailure("source admission report is not production-blocked")
    return admission


def validate_package(package: Path, contract_path: Path, pins: ValidationPins = PRODUCTION_PINS) -> tuple[list[str], dict[str, Any]]:
    """Validate a complete package and return its exact copy file set."""

    package = package.expanduser().absolute()
    contract_path = contract_path.expanduser().absolute()
    _reject_symlink_components(package, "runtime package")
    _reject_symlink_components(contract_path, "diagnostic contract")
    package = _canonical(package)
    contract_path = _canonical(contract_path)
    if not package.is_dir():
        raise StageFailure(f"runtime package is missing: {package}")
    if not contract_path.is_file() or contract_path.is_symlink():
        raise StageFailure(f"diagnostic contract is missing: {contract_path}")
    _reject_overlap(package, contract_path, "package/contract")
    paths = _tree_paths(package)
    manifest_path = _regular_file(package, "mobile_manifest.json", "manifest")
    permit_path = _regular_file(package, "diagnostic_contract.json", "diagnostic permit")
    manifest_bytes = manifest_path.read_bytes()
    if hashlib.sha256(manifest_bytes).hexdigest() != pins.manifest_sha256:
        raise StageFailure("manifest SHA256 does not match sealed pin")
    manifest = json.loads(manifest_bytes)
    permit = json.loads(permit_path.read_text(encoding="utf-8"))
    report = json.loads(contract_path.read_text(encoding="utf-8"))
    _contract_admission(report, pins)

    physics_relative = manifest.get("physicsScenePath")
    if not isinstance(physics_relative, str):
        raise StageFailure("manifest has no physicsScenePath")
    physics_path = _regular_file(package, physics_relative, "physics")
    if digest_file(physics_path) != pins.physics_sha256:
        raise StageFailure("physics SHA256 does not match sealed pin")
    source = (manifest.get("source") or {}).get("blendSHA256", "").lower()
    if source != pins.geometry_sha256:
        raise StageFailure("sealed geometry source identity mismatch")

    permit_expected = {
        "schema": pins.contract_schema,
        "diagnosticOnly": True,
        "productionAdmission": "BLOCKED",
        "pendingApprovalCount": 33,
        "optionalV48Promoted": False,
        "appAdmissionBypass": False,
        "pointIndexBindingsBound": True,
        "defaultManifestSHA256": pins.manifest_sha256,
        "physicsSHA256": pins.physics_sha256,
        "sourceMasterSHA256": pins.geometry_sha256,
        "approvedCSHA256": pins.camera_sha256,
        "sparseAttributeEvidenceRuntimeReadRequired": False,
    }
    for key, expected in permit_expected.items():
        if permit.get(key) != expected:
            raise StageFailure(f"runtime permit mismatch: {key}")
    pending = permit.get("pendingSparseRowIDs")
    if not isinstance(pending, list) or len(pending) != EXPECTED_PENDING_ROWS or len(set(pending)) != len(pending):
        raise StageFailure("runtime permit pending sparse row set is invalid")
    ids = permit.get("runtimeResourceIDs")
    if not isinstance(ids, list) or len(ids) != pins.closure_count or len(set(ids)) != len(ids):
        raise StageFailure("runtime permit closure has duplicate or missing IDs")
    if sorted(ids) != ids or _closure_digest(ids) != pins.closure_sha256:
        raise StageFailure("runtime permit closure digest does not match sealed planner pin")
    if permit.get("runtimeResourceCount") not in (None, pins.closure_count):
        raise StageFailure("runtime permit resource count mismatch")
    if permit.get("runtimeClosureSHA256") not in (None, pins.closure_sha256):
        raise StageFailure("runtime permit closure digest mismatch")
    selected = set(ids)
    resources = {resource.get("id"): resource for resource in manifest.get("resources", [])}
    if len(resources) != len(manifest.get("resources", [])):
        raise StageFailure("manifest contains duplicate resource IDs")
    if not selected.issubset(resources):
        raise StageFailure("runtime permit selects a resource absent from manifest")

    required: set[str] = {"mobile_manifest.json", "diagnostic_contract.json", physics_relative}
    for resource_id in sorted(selected):
        resource = resources[resource_id]
        resource_path = resource.get("path")
        if not isinstance(resource_path, str):
            raise StageFailure(f"resource has no path: {resource_id}")
        resource_file = _regular_file(package, resource_path, f"resource {resource_id}")
        if digest_file(resource_file).lower() != str(resource.get("sha256", "")).lower():
            raise StageFailure(f"resource hash mismatch: {resource_id}")
        required.add(_safe_relative(resource_path).as_posix())
        turf = resource.get("turfSpatial") or {}
        for path_key, hash_key, label in (("streamPath", "streamSHA256", "stream"),
                                           ("operationPath", "operationSHA256", "operation")):
            relative = turf.get(path_key)
            if relative:
                if not isinstance(relative, str):
                    raise StageFailure(f"{label} path is invalid: {resource_id}")
                payload = _regular_file(package, relative, f"{label} {resource_id}")
                if digest_file(payload).lower() != str(turf.get(hash_key, "")).lower():
                    raise StageFailure(f"{label} hash mismatch: {resource_id}")
                required.add(_safe_relative(relative).as_posix())
        for row in turf.get("sparseLODResources") or []:
            if row.get("resourceID") not in selected or not row.get("runtimeModelPath"):
                continue
            relative = row["runtimeModelPath"]
            payload = _regular_file(package, relative, f"runtime model {row.get('resourceID', resource_id)}")
            if digest_file(payload).lower() != str(row.get("runtimeModelSHA256", "")).lower():
                raise StageFailure(f"runtime model hash mismatch: {row.get('resourceID', resource_id)}")
            required.add(_safe_relative(relative).as_posix())

    actual = set(paths)
    if actual != required:
        missing = sorted(required - actual)
        extra = sorted(actual - required)
        raise StageFailure(f"runtime package closure differs (missing={missing[:3]}, extra={extra[:3]})")
    return sorted(required), {
        "runtimeResourceCount": len(selected),
        "runtimePathCount": len(required),
        "stagedBytes": sum((package / path).stat().st_size for path in required),
    }


def _atomic_replace_directory(staged: Path, destination: Path) -> None:
    """Atomically install staged directory, preserving an existing one."""
    if not destination.exists():
        os.replace(staged, destination)
        return
    if destination.is_symlink() or not destination.is_dir():
        raise StageFailure("existing diagnostic destination is not a real directory")
    rename = getattr(ctypes.CDLL(None, use_errno=True), "renameatx_np", None)
    if rename is None:
        raise StageFailure("atomic directory replacement is unsupported on this platform")
    # Darwin's renameatx_np takes directory fds plus paths. AT_FDCWD keeps
    # the operation anchored to the absolute paths we already canonicalized.
    rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    result = rename(-2, os.fsencode(staged), -2, os.fsencode(destination), RENAME_SWAP)
    if result != 0:
        error = ctypes.get_errno() or errno.EIO
        raise StageFailure(f"atomic diagnostic replacement failed: {os.strerror(error)}")
    # The swap leaves the old destination at the staging path. It is safe to
    # remove only after the exchange has committed.
    shutil.rmtree(staged)


def clear_destination(destination: Path) -> None:
    destination = _canonical(destination)
    _reject_symlink_components(destination, "diagnostic output")
    namespace = destination.parent
    if namespace.name != "Native29Diagnostic" or namespace.parent.name != "RangeAssets":
        raise StageFailure("diagnostic output is outside the fixed app namespace")
    if namespace.exists() and namespace.is_symlink():
        raise StageFailure("diagnostic namespace is linked")
    if namespace.exists():
        shutil.rmtree(namespace)


def _copy_regular_file(source: Path, target: Path) -> str:
    """Copy one validated regular file without eagerly duplicating its data.

    APFS clonefile creates a distinct file with copy-on-write data and cloned
    file attributes/xattrs. With flags=0, the destination receives the normal
    target ACL behavior (source ACL copying would require CLONE_ACL); ordinary
    asset files also do not rely on setuid/setgid bits, which the filesystem
    may clear during cloning. The caller still hashes the target and the
    staged package is revalidated before commit, so cloning is only a storage
    optimization. A normal copy is used on non-Darwin hosts and only for the
    platform-reported clonefile fallbacks; other failures must remain visible
    to the existing staging cleanup path.
    """
    source = source.expanduser().absolute()
    target = target.expanduser().absolute()
    _reject_symlink_components(source, "runtime source")
    if source.is_symlink() or not source.is_file():
        raise StageFailure(f"runtime source is not a regular file: {source}")
    _reject_symlink_components(target, "runtime target")
    if target.exists() or target.is_symlink():
        raise StageFailure(f"runtime target already exists: {target}")

    if sys.platform != "darwin":
        shutil.copy2(source, target)
        return "copy2"

    try:
        clonefile = getattr(ctypes.CDLL(None, use_errno=True), "clonefile")
    except AttributeError:
        shutil.copy2(source, target)
        return "copy2-fallback"
    clonefile.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint32]
    clonefile.restype = ctypes.c_int
    result = clonefile(os.fsencode(source), os.fsencode(target), 0)
    if result == 0:
        return "clonefile"
    error_number = ctypes.get_errno() or errno.EIO
    if error_number in {errno.ENOTSUP, errno.EOPNOTSUPP, errno.EXDEV}:
        shutil.copy2(source, target)
        return "copy2-fallback"
    raise OSError(error_number, os.strerror(error_number), str(source), str(target))


def stage_package(package: Path | None, contract_path: Path | None, destination: Path, *, target_build_dir: Path | None = None, pins: ValidationPins = PRODUCTION_PINS) -> dict[str, Any]:
    """Clear or atomically install the exact package into one app namespace."""
    destination = destination.expanduser().absolute()
    if destination.name != "package" or destination.parent.name != "Native29Diagnostic" or destination.parent.parent.name != "RangeAssets":
        raise StageFailure("diagnostic output is outside the fixed app namespace")
    _reject_symlink_components(destination, "diagnostic output")
    if target_build_dir is not None:
        _reject_symlink_components(target_build_dir, "build output")
        _inside(_canonical(target_build_dir), destination, "diagnostic output")
    destination = _canonical(destination)
    if (package is None) != (contract_path is None):
        raise StageFailure("package and contract must be configured together")
    if package is None and contract_path is None:
        clear_destination(destination)
        return {"status": "cleared", "destination": str(destination)}
    assert package is not None and contract_path is not None
    package = package.expanduser().absolute()
    contract_path = contract_path.expanduser().absolute()
    _reject_symlink_components(package, "runtime package")
    _reject_symlink_components(contract_path, "diagnostic contract")
    package = _canonical(package)
    contract_path = _canonical(contract_path)
    _reject_overlap(package, destination, "runtime package/output")
    _reject_overlap(contract_path, destination, "contract/output")
    files, metadata = validate_package(package, contract_path, pins)
    destination.parent.mkdir(parents=True, exist_ok=True)
    _reject_symlink_components(destination.parent, "diagnostic output parent")
    staging = Path(tempfile.mkdtemp(prefix=".package-staging-", dir=destination.parent))
    try:
        for relative in files:
            source = _regular_file(package, relative, f"runtime file {relative}")
            target = staging / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            _copy_regular_file(source, target)
            if digest_file(target) != digest_file(source):
                raise StageFailure(f"source changed or copy was corrupted: {relative}")
        # Validate the staged copy independently before making it visible. A
        # source mutation or interrupted copy must never become the app's
        # committed diagnostic package.
        staged_files, staged_metadata = validate_package(staging, contract_path, pins)
        if staged_files != files or staged_metadata["runtimePathCount"] != len(files):
            raise StageFailure("staged package closure changed before commit")
        _atomic_replace_directory(staging, destination)
    except BaseException:
        if staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
        raise
    return {"status": "committed", "destination": str(destination), **metadata}


def _env_path(name: str) -> Path | None:
    value = os.environ.get(name, "").strip()
    return Path(value) if value else None


def stage_texture_pilot(pilot_root: Path | None, destination: Path, *, configuration: str, target_build_dir: Path) -> dict[str, Any]:
    """Stage one independent DEBUG representation; never modify the package."""
    _reject_symlink_components(destination, "texture pilot output")
    _inside(target_build_dir, destination, "texture pilot output")
    if destination.name != TEXTURE_PILOT_NAMESPACE or destination.parent.name != "RangeAssets":
        raise StageFailure("texture pilot output is outside its fixed namespace")
    if configuration != "Debug" or pilot_root is None:
        if destination.exists():
            shutil.rmtree(destination)
        return {"status": "cleared", "namespace": TEXTURE_PILOT_NAMESPACE}
    _reject_overlap(pilot_root, destination, "texture pilot input/output")
    source = _regular_file(pilot_root, TEXTURE_PILOT_MEMBER, "texture pilot")
    context = Path(__file__).parent / TEXTURE_PILOT_CONTEXT
    _reject_symlink_components(context, "texture pilot context")
    if digest_file(context) != TEXTURE_PILOT_CONTEXT_SHA256:
        raise StageFailure("texture pilot context identity mismatch")
    if source.stat().st_size != TEXTURE_PILOT_BYTES or digest_file(source) != TEXTURE_PILOT_SHA256:
        raise StageFailure("texture pilot identity mismatch")
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=".texture-pilot-staging-", dir=destination.parent))
    try:
        target = staging / TEXTURE_PILOT_MEMBER
        target.parent.mkdir(parents=True)
        shutil.copyfile(source, target)
        shutil.copyfile(context, staging / TEXTURE_PILOT_CONTEXT)
        if target.stat().st_size != TEXTURE_PILOT_BYTES or digest_file(target) != TEXTURE_PILOT_SHA256 or digest_file(staging / TEXTURE_PILOT_CONTEXT) != TEXTURE_PILOT_CONTEXT_SHA256:
            raise StageFailure("staged texture pilot identity mismatch")
        _atomic_replace_directory(staging, destination)
    except BaseException:
        if staging.exists():
            shutil.rmtree(staging)
        raise
    return {"status": "committed", "namespace": TEXTURE_PILOT_NAMESPACE,
            "contextSHA256": TEXTURE_PILOT_CONTEXT_SHA256, "derivativeSHA256": TEXTURE_PILOT_SHA256}


def stage_raw_geometry(root: Path | None, destination: Path, *, configuration: str, target_build_dir: Path) -> dict[str, Any]:
    """Separate fixed raw-model namespace; source maps remain external evidence."""
    _reject_symlink_components(destination, "raw geometry output")
    _inside(target_build_dir, destination, "raw geometry output")
    if destination.name != RAW_GEOMETRY_NAMESPACE or destination.parent.name != "RangeAssets":
        raise StageFailure("raw geometry output is outside its fixed namespace")
    if configuration != "Debug" or root is None:
        if destination.exists():
            shutil.rmtree(destination)
        return {"status": "cleared", "namespace": RAW_GEOMETRY_NAMESPACE}
    _reject_overlap(root, destination, "raw geometry input/output")
    context = Path(__file__).parent / RAW_GEOMETRY_CONTEXT
    _reject_symlink_components(context, "raw geometry context")
    context_bytes = context.read_bytes()
    if hashlib.sha256(context_bytes).hexdigest() != RAW_GEOMETRY_CONTEXT_SHA256:
        raise StageFailure("raw geometry context identity mismatch")
    models = json.loads(context_bytes)["models"]
    sources = []
    for model in models:
        source = _regular_file(root, model["member"], "raw geometry model")
        if source.stat().st_size != model["bytes"] or digest_file(source) != model["sha256"]:
            raise StageFailure(f"raw geometry model identity mismatch: {model['id']}")
        sources.append((model, source))
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=".raw-geometry-staging-", dir=destination.parent))
    try:
        (staging / RAW_GEOMETRY_CONTEXT).write_bytes(context_bytes)
        for model, source in sources:
            target = staging / model["member"]
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            if target.stat().st_size != model["bytes"] or digest_file(target) != model["sha256"]:
                raise StageFailure(f"staged raw geometry identity mismatch: {model['id']}")
        _atomic_replace_directory(staging, destination)
    except BaseException:
        if staging.exists():
            shutil.rmtree(staging)
        raise
    return {"status": "committed", "namespace": RAW_GEOMETRY_NAMESPACE,
            "contextSHA256": RAW_GEOMETRY_CONTEXT_SHA256, "modelCount": len(models)}


def stage_raw_camera_sky(root: Path | None, destination: Path, *, configuration: str,
                         target_build_dir: Path) -> dict[str, Any]:
    """Stage only the authenticated original EXR and compact context.

    This namespace is DEBUG-only and sibling to the sealed diagnostic package.
    A configured input is validated completely before the atomic destination
    swap, so an invalid courier cannot disturb a previous staged result.
    """
    _reject_symlink_components(destination, "raw camera sky output")
    _inside(target_build_dir, destination, "raw camera sky output")
    if destination.name != RAW_CAMERA_SKY_NAMESPACE or destination.parent.name != "RangeAssets":
        raise StageFailure("raw camera sky output is outside its fixed namespace")
    if configuration != "Debug" or root is None:
        if destination.exists():
            shutil.rmtree(destination)
        return {"status": "cleared", "namespace": RAW_CAMERA_SKY_NAMESPACE}
    _reject_overlap(root, destination, "raw camera sky input/output")
    root = _canonical(root)
    context = _regular_file(root, RAW_CAMERA_SKY_CONTEXT, "raw camera sky context")
    if context.stat().st_size != RAW_CAMERA_SKY_CONTEXT_BYTES or digest_file(context) != RAW_CAMERA_SKY_CONTEXT_SHA256:
        raise StageFailure("raw camera sky context identity mismatch")
    try:
        payload = json.loads(context.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise StageFailure("raw camera sky context is not JSON") from exc
    program = payload.get("program")
    if not isinstance(program, dict) or payload.get("schema") != "native29.source-camera-sky.raw-context.v1":
        raise StageFailure("raw camera sky context schema mismatch")
    if any(key in payload for key in ("mappingMetadataRelativePath",
                                      "terminalReceiptRelativePath",
                                      "workerDiagnosticsRelativePath")):
        raise StageFailure("raw camera sky context contains external courier paths")
    if (payload.get("resourceID") != "source.sky" or
            payload.get("sourceEXRRelativePath") != RAW_CAMERA_SKY_SOURCE or
            payload.get("sourceEXRBytes") != RAW_CAMERA_SKY_SOURCE_BYTES or
            payload.get("sourceEXRSHA256") != RAW_CAMERA_SKY_SOURCE_SHA256 or
            payload.get("mappingMetadataSHA256") != RAW_CAMERA_SKY_MAPPING_SHA256 or
            payload.get("terminalReceiptSHA256") != RAW_CAMERA_SKY_TERMINAL_SHA256 or
            payload.get("workerDiagnosticsSHA256") != RAW_CAMERA_SKY_WORKER_SHA256 or
            payload.get("sourceImageName") != "Kloppenheim03_PureSky_2K" or
            payload.get("estimatedDecodedBytes") != 234881024):
        raise StageFailure("raw camera sky context pin mismatch")
    if (program.get("schemaID") != "native29.source-camera-sky.raw-blender.v3" or
            program.get("cameraSkyResourceID") != "source.sky" or
            program.get("cameraSkyResourceSHA256") != RAW_CAMERA_SKY_SOURCE_SHA256 or
            program.get("width") != 2048 or program.get("height") != 1024 or
            program.get("cameraToSourceAColumnMajor") != [1, 0, 0, 0, 1, 0, 0, 0, 1] or
            program.get("sourceToNativeQColumnMajor") != [0, 0, -1, -1, 0, 0, 0, 1, 0] or
            program.get("colorSpace") != "scene-linear-rec709" or
            program.get("projection") != "equirectangular-uv-v1" or
            program.get("rowOrigin") != "top" or
            program.get("cubeFaceOrder") != ["+X", "-X", "+Y", "-Y", "+Z", "-Z"] or
            program.get("cubeFaceMapping") != "metal-cube-right-handed-v1" or
            program.get("provenance") != "blender-gpu-9e2066aef7ef|source-camera-world|mapping-r2" or
            program.get("rawProjection") != "blender-environment-equirectangular-v1" or
            program.get("exposurePolicy") != "after-grade-camera-stops-v1" or
            program.get("authoredViewExposure") != 1.0 or
            program.get("appliedCameraExposureStops") != 1.0 or
            program.get("colorGrade") != RAW_CAMERA_SKY_GRADE):
        raise StageFailure("raw camera sky program pin mismatch")
    members = [
        (RAW_CAMERA_SKY_SOURCE, RAW_CAMERA_SKY_SOURCE_BYTES, RAW_CAMERA_SKY_SOURCE_SHA256),
        (RAW_CAMERA_SKY_MAPPING_MEMBER, None, RAW_CAMERA_SKY_MAPPING_SHA256),
        (RAW_CAMERA_SKY_TERMINAL_MEMBER, None, RAW_CAMERA_SKY_TERMINAL_SHA256),
        (RAW_CAMERA_SKY_WORKER_MEMBER, None, RAW_CAMERA_SKY_WORKER_SHA256),
    ]
    source_file: Path | None = None
    for relative, expected_bytes, expected_sha in members:
        source = _regular_file(root, relative, "raw camera sky member")
        if expected_bytes is not None and source.stat().st_size != expected_bytes:
            raise StageFailure("raw camera sky source byte count mismatch")
        if digest_file(source) != expected_sha:
            raise StageFailure(f"raw camera sky member identity mismatch: {relative}")
        if relative == RAW_CAMERA_SKY_SOURCE:
            source_file = source
    if source_file is None:
        raise StageFailure("raw camera sky source is missing")
    # The courier files above are external proof inputs. They authenticate the
    # compact context but must never become app resources or PBX outputs.
    sources: list[tuple[str, Path]] = [(RAW_CAMERA_SKY_CONTEXT, context),
                                       (RAW_CAMERA_SKY_SOURCE, source_file)]
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=".raw-camera-sky-staging-", dir=destination.parent))
    try:
        for relative, source in sources:
            target = staging / _safe_relative(relative)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            if digest_file(target) != digest_file(source):
                raise StageFailure(f"staged raw camera sky identity mismatch: {relative}")
        _atomic_replace_directory(staging, destination)
    except BaseException:
        if staging.exists():
            shutil.rmtree(staging)
        raise
    return {"status": "committed", "namespace": RAW_CAMERA_SKY_NAMESPACE,
            "contextSHA256": RAW_CAMERA_SKY_CONTEXT_SHA256,
            "sourceSHA256": RAW_CAMERA_SKY_SOURCE_SHA256,
            "sourceBytes": RAW_CAMERA_SKY_SOURCE_BYTES}


def main() -> int:
    try:
        destination = _env_path("TARGET_BUILD_DIR")
        resources = os.environ.get("UNLOCALIZED_RESOURCES_FOLDER_PATH", "").strip()
        if destination is None or not resources:
            raise StageFailure("Xcode build output variables are missing")
        output = destination / resources / "RangeAssets" / "Native29Diagnostic" / "package"
        result = stage_package(_env_path("NATIVE29_DIAGNOSTIC_PACKAGE_ROOT"),
                               _env_path("NATIVE29_DIAGNOSTIC_CONTRACT_PATH"),
                               output,
                               target_build_dir=destination)
        result["texturePilot"] = stage_texture_pilot(
            _env_path("NATIVE29_SOURCE_BASELINE_TEXTURE_PILOT_ROOT"),
            destination / resources / "RangeAssets" / TEXTURE_PILOT_NAMESPACE,
            configuration=os.environ.get("CONFIGURATION", ""), target_build_dir=destination)
        result["rawGeometry"] = stage_raw_geometry(
            _env_path("NATIVE29_RAW_GEOMETRY_ROOT"),
            destination / resources / "RangeAssets" / RAW_GEOMETRY_NAMESPACE,
            configuration=os.environ.get("CONFIGURATION", ""), target_build_dir=destination)
        result["rawCameraSky"] = stage_raw_camera_sky(
            _env_path("NATIVE29_SOURCE_CAMERA_SKY_ROOT"),
            destination / resources / "RangeAssets" / RAW_CAMERA_SKY_NAMESPACE,
            configuration=os.environ.get("CONFIGURATION", ""), target_build_dir=destination)
        print(json.dumps(result, sort_keys=True))
        return 0
    except StageFailure as error:
        print(f"Native29 diagnostic staging blocked: {error}", file=sys.stderr)
        return 2
    except Exception as error:
        print(f"Native29 diagnostic staging failed: {error}", file=sys.stderr)
        return 3


if __name__ == "__main__":
    raise SystemExit(main())
