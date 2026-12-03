#!/usr/bin/env python3
"""Prepare an isolated Developer Mode Native29 validation project.

This utility intentionally has no production destination. It verifies the
sealed manifest and every runtime resource declared by it, writes the typed
v59r2 diagnostic contract, and then copies the current iOS source tree to an
external mirror whose only Native29 asset root is
``RangeAssets/Native29Diagnostic/package``. The 116 sparse attribute files are
evidence-only according to the verified contract and are recorded by hash but
are not copied into the phone runtime package.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import stat
import tempfile
from pathlib import Path
from typing import Any, Iterable

try:
    from .stage_native29_range import (
        production_candidate_resource_ids,
        source_admission_issues,
        source_final_turf_candidate_ids,
    )
except ImportError:
    # The focused tests load this file by path, while the command is also
    # executed directly from ``tools/range``. Load the production policy by
    # sibling path in both cases without making the staging tool depend on
    # package installation state.
    import importlib.util
    import sys

    _policy_path = Path(__file__).with_name("stage_native29_range.py")
    _policy_spec = importlib.util.spec_from_file_location("native29_production_stage_policy", _policy_path)
    if _policy_spec is None or _policy_spec.loader is None:
        raise
    _policy_module = importlib.util.module_from_spec(_policy_spec)
    sys.modules[_policy_spec.name] = _policy_module
    _policy_spec.loader.exec_module(_policy_module)
    production_candidate_resource_ids = _policy_module.production_candidate_resource_ids
    source_admission_issues = _policy_module.source_admission_issues
    source_final_turf_candidate_ids = _policy_module.source_final_turf_candidate_ids


MANIFEST_SHA256 = "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b"
PHYSICS_SHA256 = "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df"
GEOMETRY_SHA256 = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
CAMERA_SHA256 = "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7"
RUNTIME_CLOSURE_COUNT = 918
RUNTIME_CLOSURE_SHA256 = "4a8351f44b75f6599150656b4ec05baf72e83c7175e032dd8c490a1ff22691bb"
PROJECT_EXCLUDED_PREFIXES = (
    ".build", "DerivedData", "xcuserdata", ".swiftpm", ".git", "__pycache__",
    "OPSLaunchApp/RangeAssets/Native29Diagnostic",
    "Native29Assets.local.xcconfig",
)
_SYSTEM_ALIAS_LINKS = {
    Path("/var"): Path("/private/var"),
    Path("/tmp"): Path("/private/tmp"),
}


class DiagnosticStageFailure(RuntimeError):
    pass


def digest_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _write_json_atomic(path: Path, value: dict[str, Any]) -> None:
    """Write a small receipt durably without exposing a partial JSON file."""

    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(value, stream, sort_keys=True, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def _relative_is_excluded(relative: str, excluded_prefixes: tuple[str, ...]) -> bool:
    parts = relative.split("/")
    return any(
        ("/" not in prefix and prefix in parts)
        or (relative == prefix or relative.startswith(prefix + "/"))
        for prefix in excluded_prefixes
    )


def _casefold_collision(paths: Iterable[str], label: str) -> None:
    seen: dict[str, str] = {}
    for path in sorted(paths):
        folded = path.casefold()
        previous = seen.get(folded)
        if previous is not None and previous != path:
            raise DiagnosticStageFailure(
                f"case-fold collision in {label}", {"paths": [previous, path]})
        seen[folded] = path


def validate_tree(root: Path, *, excluded_prefixes: tuple[str, ...] = (), label: str) -> None:
    """Reject linked components and case collisions before copying/auditing."""

    if root.is_symlink():
        raise DiagnosticStageFailure(f"{label} root is linked: {root}")
    root = root.resolve()
    if not root.is_dir() or root.is_symlink():
        raise DiagnosticStageFailure(f"{label} root is missing or linked: {root}")
    paths: list[str] = []
    for directory, directories, files in os.walk(root, topdown=True, followlinks=False):
        directory_path = Path(directory)
        relative_directory = directory_path.relative_to(root).as_posix() if directory_path != root else ""
        kept_directories: list[str] = []
        for name in sorted(directories):
            relative = f"{relative_directory}/{name}".strip("/")
            path = directory_path / name
            if _relative_is_excluded(relative, excluded_prefixes):
                continue
            if path.is_symlink():
                raise DiagnosticStageFailure(f"{label} contains a symbolic-link directory", {"path": relative})
            kept_directories.append(name)
            paths.append(relative)
        directories[:] = kept_directories
        for name in sorted(files):
            relative = f"{relative_directory}/{name}".strip("/")
            if _relative_is_excluded(relative, excluded_prefixes):
                continue
            path = directory_path / name
            if path.is_symlink():
                raise DiagnosticStageFailure(f"{label} contains a symbolic-link file", {"path": relative})
            paths.append(relative)
    _casefold_collision(paths, label)


def tree_digest(root: Path, excluded_prefixes: tuple[str, ...] = ()) -> str:
    validate_tree(root, excluded_prefixes=excluded_prefixes, label="tree")
    digest = hashlib.sha256()
    for path in sorted(path for path in root.rglob("*") if path.is_file() and not path.is_symlink()):
        relative_string = path.relative_to(root).as_posix()
        if _relative_is_excluded(relative_string, excluded_prefixes):
            continue
        relative = relative_string.encode()
        digest.update(len(relative).to_bytes(8, "big"))
        digest.update(relative)
        digest.update(bytes.fromhex(digest_file(path)))
    return digest.hexdigest()


def tree_files(root: Path, excluded_prefixes: tuple[str, ...] = ()) -> list[str]:
    """Return the exact audited file inventory used by ``tree_digest``."""

    validate_tree(root, excluded_prefixes=excluded_prefixes, label="tree")
    return sorted(
        relative
        for path in root.rglob("*")
        if path.is_file() and not path.is_symlink()
        for relative in [path.relative_to(root).as_posix()]
        if not _relative_is_excluded(relative, excluded_prefixes)
    )


def _reject_linked_path(path: Path, label: str) -> None:
    """Reject a symlink in a root, parent, or existing path component."""

    absolute = path.absolute()
    current = Path(absolute.anchor)
    for component in absolute.parts[1:]:
        current /= component
        if current.is_symlink():
            # macOS exposes the canonical temporary directory as /private/var
            # while Python commonly hands callers its harmless /var alias.
            # Treat that fixed system alias as canonical; every task/project
            # supplied component is still rejected before any copy begins.
            alias_target = _SYSTEM_ALIAS_LINKS.get(current)
            if alias_target is not None and current.resolve() == alias_target:
                continue
            raise DiagnosticStageFailure(f"linked path component in {label}", {"path": str(path)})


def safe_relative(path: str | Path) -> Path:
    path = str(path)
    normalized = path.replace("\\", "/")
    candidate = Path(normalized)
    if not normalized or candidate.is_absolute() or ":" in normalized:
        raise DiagnosticStageFailure(f"unsafe package path: {path}")
    parts = [part for part in normalized.split("/") if part]
    if any(part in {".", ".."} for part in parts):
        raise DiagnosticStageFailure(f"unsafe package path: {path}")
    return Path(*parts)


def _canonical_path(root: Path, relative: str, label: str) -> Path:
    safe = safe_relative(relative)
    root = root.resolve()
    candidate = (root / safe).resolve(strict=False)
    if candidate != root and root not in candidate.parents:
        raise DiagnosticStageFailure(f"canonical path escapes {label}", {"path": relative})
    cursor = root
    for component in safe.parts:
        cursor = cursor / component
        if cursor.is_symlink():
            raise DiagnosticStageFailure(f"linked path component in {label}", {"path": relative})
    return candidate


def _regular_file(root: Path, relative: str, label: str | None = None) -> Path:
    path = _canonical_path(root, relative, label or relative)
    if not path.exists() or not path.is_file() or path.is_symlink():
        raise DiagnosticStageFailure(f"missing or linked runtime resource: {label}")
    return path


def runtime_closure_digest(resource_ids: Iterable[str]) -> str:
    canonical = "\n".join(sorted(resource_ids)) + "\n"
    return hashlib.sha256(canonical.encode()).hexdigest()


def _reject_overlap(first: Path, second: Path, label: str) -> None:
    first = first.resolve(strict=False)
    second = second.resolve(strict=False)
    if first == second or first in second.parents or second in first.parents:
        raise DiagnosticStageFailure(f"{label} overlaps", {"first": str(first), "second": str(second)})


def selected_resource_ids(manifest: dict[str, Any]) -> set[str]:
    """Return the same default closure selected by the production planner.

    Diagnostic admission relaxes only the known pending sparse rows. It does
    not turn every candidate-labelled bank into runtime input. Keep the
    production closure selector as the single policy owner so source heroes
    and the 81 supplied source-final turf LOD variants remain available while
    fixed-fan/optional/unreferenced candidate banks stay out of the phone
    bundle.
    """
    candidate_ids = production_candidate_resource_ids(manifest)
    return {
        resource["id"]
        for resource in manifest.get("resources", [])
        if resource.get("candidateOnly") is not True or resource["id"] in candidate_ids
    }


def runtime_paths(manifest: dict[str, Any], resource_ids: set[str] | None = None) -> set[str]:
    selected_ids = resource_ids if resource_ids is not None else selected_resource_ids(manifest)
    paths = {"mobile_manifest.json", manifest["physicsScenePath"]}
    for resource in manifest.get("resources", []):
        if resource.get("id") not in selected_ids:
            continue
        paths.add(resource["path"])
        turf = resource.get("turfSpatial") or {}
        for key in ("streamPath", "operationPath"):
            if turf.get(key):
                paths.add(turf[key])
        for row in turf.get("sparseLODResources") or []:
            # The 116 source-attribute sidecars are proof-only under the
            # v59r2 contract. Runtime model payloads remain required only
            # when their resource ID belongs to the selected planner
            # closure; an unselected candidate row must not pull its bank
            # back into the phone package by path alone.
            if row.get("resourceID") in selected_ids and row.get("runtimeModelPath"):
                paths.add(row["runtimeModelPath"])
    return {safe_relative(path).as_posix() for path in paths}


def pending_row_ids(manifest: dict[str, Any]) -> list[str]:
    pending: list[str] = []
    for resource in manifest.get("resources", []):
        turf = resource.get("turfSpatial") or {}
        if turf.get("meshOnlySparse") is not True:
            continue
        for row in turf.get("sparseLODResources") or []:
            # The diagnostic permit may relax appearance only. A row with a
            # missing runtime/source proof is not a pending appearance row;
            # the structural policy below must reject it.
            if row.get("appearanceConformanceAdmitted") is False:
                pending.append(row["resourceID"])
    return sorted(set(pending))


def diagnostic_source_admission_issues(manifest: dict[str, Any],
                                       pending_ids: set[str]) -> list[str]:
    """Apply the production source predicate with one typed exception.

    The diagnostic route can inspect the fixed source rows whose only pending
    bit is authored appearance. It cannot turn a missing hash/evidence field,
    non-final operation, or an unknown appearance row into runtime geometry.
    Reusing the production predicate keeps this policy in lockstep with the
    normal loader; the whole-candidate appearance gate remains blocked and is
    reported separately in the permit.
    """

    diagnostic_manifest = json.loads(json.dumps(manifest))
    for resource in diagnostic_manifest.get("resources", []):
        turf = resource.get("turfSpatial") or {}
        for row in turf.get("sparseLODResources") or []:
            if row.get("resourceID") in pending_ids and row.get("appearanceConformanceAdmitted") is False:
                row["appearanceConformanceAdmitted"] = True
    return [
        issue for issue in source_admission_issues(diagnostic_manifest)
        if not issue.startswith("wholeCandidateReconciliationV28.appearanceConformanceAdmitted")
    ]


def verify_package(package: Path, contract_report: Path) -> tuple[dict[str, Any], dict[str, Any], list[str]]:
    _reject_linked_path(package, "runtime package")
    package = package.resolve()
    if not package.is_dir():
        raise DiagnosticStageFailure(f"package directory is missing: {package}")
    validate_tree(package, label="runtime package")
    manifest_path = package / "mobile_manifest.json"
    _regular_file(package, "mobile_manifest.json")
    manifest_bytes = manifest_path.read_bytes()
    actual_manifest = hashlib.sha256(manifest_bytes).hexdigest()
    if actual_manifest != MANIFEST_SHA256:
        raise DiagnosticStageFailure(f"manifest hash mismatch: {actual_manifest}")
    manifest = json.loads(manifest_bytes)
    physics_path = _regular_file(package, manifest["physicsScenePath"])
    actual_physics = digest_file(physics_path)
    if actual_physics != PHYSICS_SHA256:
        raise DiagnosticStageFailure(f"physics hash mismatch: {actual_physics}")
    source = manifest.get("source", {}).get("blendSHA256", "").lower()
    if source != GEOMETRY_SHA256:
        raise DiagnosticStageFailure("sealed geometry source identity mismatch")
    report = json.loads(contract_report.read_text())
    # The internal source-contract report and the external closure contract
    # carry the same admission fields under different keys. Accept both only
    # after requiring the exact v59r2 values below.
    admission = report.get("diagnosticAdmission") or report.get("diagnosticContract", {})
    required = {
        "schema": "Native29.source-completion-diagnostic-contract.v59r2",
        "productionAdmission": "BLOCKED",
        "pendingApprovalCount": 33,
        "optionalV48Promoted": False,
        "appAdmissionBypass": False,
        "pointIndexBindingsBound": True,
    }
    for key, expected in required.items():
        if admission.get(key) != expected:
            raise DiagnosticStageFailure(f"diagnostic contract mismatch: {key}")
    if admission.get("defaultManifestSHA256") != MANIFEST_SHA256 or admission.get("physicsSHA256") != PHYSICS_SHA256:
        raise DiagnosticStageFailure("diagnostic contract visual/physics binding mismatch")
    if admission.get("sourceMasterSHA256") != GEOMETRY_SHA256 or admission.get("approvedCSHA256") != CAMERA_SHA256:
        raise DiagnosticStageFailure("diagnostic contract source/camera binding mismatch")
    sidecar_evidence = report.get("sparseAttributeEvidence", {})
    if sidecar_evidence.get("runtimeReadRequired") is not False:
        raise DiagnosticStageFailure("evidence sidecars are unexpectedly runtime-required")

    resource_ids = selected_resource_ids(manifest)
    closure_digest = runtime_closure_digest(resource_ids)
    if len(resource_ids) != RUNTIME_CLOSURE_COUNT or closure_digest != RUNTIME_CLOSURE_SHA256:
        raise DiagnosticStageFailure(
            "sealed runtime closure does not match the pinned planner closure",
            {"count": len(resource_ids), "digest": closure_digest,
             "expectedCount": RUNTIME_CLOSURE_COUNT, "expectedDigest": RUNTIME_CLOSURE_SHA256})
    selected_resources = [resource for resource in manifest.get("resources", [])
                          if resource.get("id") in resource_ids]
    paths = runtime_paths(manifest, resource_ids)
    for relative in paths:
        _regular_file(package, relative)
    for resource in selected_resources:
        actual = digest_file(_regular_file(package, resource["path"]))
        if actual.lower() != resource["sha256"].lower():
            raise DiagnosticStageFailure(f"resource hash mismatch: {resource['id']}")
        turf = resource.get("turfSpatial") or {}
        for path_key, hash_key, label in (("streamPath", "streamSHA256", "stream"),
                                           ("operationPath", "operationSHA256", "operation")):
            if turf.get(path_key):
                payload_path = turf[path_key]
                actual_payload = digest_file(_regular_file(package, payload_path))
                if actual_payload.lower() != turf.get(hash_key, "").lower():
                    raise DiagnosticStageFailure(f"{label} hash mismatch: {resource['id']}")
        for row in turf.get("sparseLODResources") or []:
            if row.get("resourceID") not in resource_ids:
                continue
            if row.get("runtimeModelPath"):
                model_path = row["runtimeModelPath"]
                actual_model = digest_file(_regular_file(package, model_path))
                if actual_model.lower() != row.get("runtimeModelSHA256", "").lower():
                    raise DiagnosticStageFailure(f"runtime model hash mismatch: {row.get('resourceID', resource['id'])}")
    pending = pending_row_ids(manifest)
    if len(pending) != 32:
        raise DiagnosticStageFailure(f"expected 32 pending sparse rows, found {len(pending)}")
    admission_issues = diagnostic_source_admission_issues(manifest, set(pending))
    if admission_issues:
        raise DiagnosticStageFailure("diagnostic source admission is structurally blocked", {
            "sourceAdmissionIssues": admission_issues,
            "pendingSparseRowIDs": pending,
        })
    report["diagnosticAdmission"] = admission
    report["sparseAttributeEvidence"] = sidecar_evidence
    return manifest, report, pending


def _permit(report: dict[str, Any], pending: list[str], resource_ids: set[str]) -> dict[str, Any]:
    admission = report["diagnosticAdmission"]
    return {
        "schema": admission["schema"],
        "diagnosticOnly": admission["diagnosticOnly"],
        "productionAdmission": admission["productionAdmission"],
        "pendingApprovalCount": admission["pendingApprovalCount"],
        "pendingSparseRowIDs": pending,
        "sourceMasterSHA256": admission["sourceMasterSHA256"],
        "approvedCSHA256": admission["approvedCSHA256"],
        "defaultManifestSHA256": admission["defaultManifestSHA256"],
        "physicsSHA256": admission["physicsSHA256"],
        "pointIndexBindingsBound": admission["pointIndexBindingsBound"],
        "optionalV48Promoted": admission["optionalV48Promoted"],
        "appAdmissionBypass": admission["appAdmissionBypass"],
        "sparseAttributeEvidenceRuntimeReadRequired": False,
        "runtimeResourceIDs": sorted(resource_ids),
        "runtimeResourceCount": len(resource_ids),
        "runtimeClosureSHA256": runtime_closure_digest(resource_ids),
    }


def stage_package(package: Path, destination: Path, contract_report: Path) -> dict[str, Any]:
    """Verify then copy one complete runtime package to a fresh destination."""
    _reject_linked_path(package, "runtime package")
    _reject_linked_path(destination, "runtime output")
    _reject_linked_path(contract_report, "contract report")
    package = package.resolve()
    destination = destination.resolve(strict=False)
    contract_report = contract_report.resolve(strict=False)
    _reject_overlap(package, destination, "runtime package/output")
    _reject_overlap(package, contract_report, "runtime package/contract report")
    _reject_overlap(destination, contract_report, "output/contract report")
    if destination.exists():
        raise DiagnosticStageFailure(f"diagnostic output must be fresh: {destination}")
    manifest, report, pending = verify_package(package, contract_report)
    resource_ids = selected_resource_ids(manifest)
    paths = runtime_paths(manifest, resource_ids)
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{destination.name}.staging-", dir=destination.parent))
    try:
        for relative in sorted(paths):
            source = _regular_file(package, relative)
            target = staging / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
        # Re-hash both sides after copying. This catches a source mutation or
        # interrupted/corrupt copy before the destination can be committed.
        for relative in sorted(paths):
            source = _regular_file(package, relative)
            target = _regular_file(staging, relative)
            source_hash = digest_file(source)
            target_hash = digest_file(target)
            if source_hash != target_hash:
                raise DiagnosticStageFailure("runtime copy changed during staging", {"path": relative})
        permit = _permit(report, pending, resource_ids)
        (staging / "diagnostic_contract.json").write_text(json.dumps(permit, sort_keys=True, indent=2) + "\n")
        os.replace(staging, destination)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    staged_bytes = sum(path.stat().st_size for path in destination.rglob("*") if path.is_file())
    sidecars = report.get("sparseAttributeEvidence", {})
    return {
        "schema": "Native29.diagnostic-stage-receipt.v1",
        "status": "committed",
        "destination": str(destination),
        "manifestSHA256": MANIFEST_SHA256,
        "physicsSHA256": PHYSICS_SHA256,
        "geometrySourceSHA256": GEOMETRY_SHA256,
        "approvedCSHA256": CAMERA_SHA256,
        "pendingApprovalCount": 33,
        "pendingSparseRowCount": len(pending),
        "runtimeResourceCount": len(resource_ids),
        "runtimePathCount": len(paths),
        "runtimeClosureSHA256": runtime_closure_digest(resource_ids),
        "stagedBytes": staged_bytes,
        "closure": {
            "selectedResourceIDs": sorted(resource_ids),
            "selectedResourceCount": len(resource_ids),
            "candidateSourceFinalTurfVariantResources": len(
                source_final_turf_candidate_ids(manifest, production_candidate_resource_ids(manifest))),
            "candidatePolicy": "production planner closure plus source-qualified candidate LOD dependencies; excludes optional v48, fixed-fan cards, non-final turf banks and unreferenced candidate banks",
        },
        "evidenceOnlySidecars": {
            "count": sidecars.get("declaredRows", 0),
            "runtimeReadRequired": sidecars.get("runtimeReadRequired"),
            "omittedFromPhonePackage": True,
            "bindingReceipt": str(contract_report),
        },
        "productionAdmission": "BLOCKED",
    }


def mirror_project(project_source: Path, package: Path, output_root: Path, contract_report: Path) -> dict[str, Any]:
    _reject_linked_path(project_source, "project source")
    _reject_linked_path(package, "runtime package")
    _reject_linked_path(output_root, "mirror output")
    _reject_linked_path(contract_report, "contract report")
    project_source = project_source.resolve()
    package = package.resolve()
    output_root = output_root.resolve(strict=False)
    contract_report = contract_report.resolve(strict=False)
    _reject_overlap(project_source, output_root, "project source/output")
    _reject_overlap(package, output_root, "runtime package/output")
    _reject_overlap(project_source, package, "project source/runtime package")
    _reject_overlap(contract_report, output_root, "contract report/output")
    _reject_overlap(contract_report, project_source, "contract report/project source")
    _reject_overlap(contract_report, package, "contract report/runtime package")
    if output_root.exists():
        raise DiagnosticStageFailure(f"mirror output must be fresh: {output_root}")
    validate_tree(project_source, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES, label="project source")
    source_snapshot_before = tree_digest(project_source, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES)
    source_files_before = tree_files(project_source, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES)
    source_project_file = project_source / "OPSLaunchApp.xcodeproj" / "project.pbxproj"
    source_version_file = project_source / "Version.xcconfig"
    _regular_file(project_source, "OPSLaunchApp.xcodeproj/project.pbxproj")
    _regular_file(project_source, "Version.xcconfig")
    base_ignore = shutil.ignore_patterns(".build", "DerivedData", "xcuserdata", ".swiftpm", ".git", "__pycache__", "Native29Assets.local.xcconfig")

    def ignore_project_generated(directory: str, names: list[str]) -> set[str]:
        ignored = set(base_ignore(directory, names))
        directory_path = Path(directory).resolve()
        try:
            relative_directory = directory_path.relative_to(project_source).as_posix()
        except ValueError:
            relative_directory = ""
        if relative_directory == "OPSLaunchApp/RangeAssets" and "Native29Diagnostic" in names:
            # The diagnostic package is always staged afresh after the source
            # mirror. Never follow or preserve a stale generated payload from
            # the primary checkout.
            ignored.add("Native29Diagnostic")
        return ignored
    output_root.parent.mkdir(parents=True, exist_ok=True)
    pending_receipt_path = output_root.parent / f".{output_root.name}.pending.json"
    if pending_receipt_path.exists():
        raise DiagnosticStageFailure(f"stale pending mirror receipt exists: {pending_receipt_path}")
    staging = Path(tempfile.mkdtemp(prefix=f".{output_root.name}.staging-", dir=output_root.parent))
    committed = False
    try:
        project_destination = staging / "mobile" / "ios"
        project_destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(project_source, project_destination, ignore=ignore_project_generated)
        runtime_destination = project_destination / "OPSLaunchApp" / "RangeAssets" / "Native29Diagnostic" / "package"
        receipt = stage_package(package, runtime_destination, contract_report)
        source_snapshot_after = tree_digest(project_source, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES)
        source_files_after = tree_files(project_source, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES)
        mirror_snapshot = tree_digest(project_destination, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES)
        mirror_files = tree_files(project_destination, excluded_prefixes=PROJECT_EXCLUDED_PREFIXES)
        if source_snapshot_after != source_snapshot_before or source_files_after != source_files_before:
            raise DiagnosticStageFailure("project source changed during mirror copy", {
                "before": source_snapshot_before, "after": source_snapshot_after,
                "beforeFiles": len(source_files_before), "afterFiles": len(source_files_after)})
        if mirror_snapshot != source_snapshot_before:
            raise DiagnosticStageFailure("project mirror differs from primary source", {
                "source": source_snapshot_before, "mirror": mirror_snapshot,
                "sourceFiles": len(source_files_before), "mirrorFiles": len(mirror_files)})
        mirror_project_file = project_destination / "OPSLaunchApp.xcodeproj" / "project.pbxproj"
        mirror_version_file = project_destination / "Version.xcconfig"
        source_project_hash = digest_file(source_project_file)
        mirror_project_hash = digest_file(mirror_project_file)
        source_version_hash = digest_file(source_version_file)
        mirror_version_hash = digest_file(mirror_version_file)
        if source_project_hash != mirror_project_hash or source_version_hash != mirror_version_hash:
            raise DiagnosticStageFailure("project/version file differs in mirror", {
                "sourceProject": source_project_hash, "mirrorProject": mirror_project_hash,
                "sourceVersion": source_version_hash, "mirrorVersion": mirror_version_hash})
        receipt["projectSource"] = str(project_source)
        receipt["mirror"] = str(output_root / "mobile" / "ios")
        receipt["sourceSnapshotSHA256"] = source_snapshot_before
        receipt["mirrorSnapshotSHA256"] = mirror_snapshot
        receipt["sourceMirrorEqual"] = True
        receipt["sourceMirror"] = {
            "sourceRoot": str(project_source),
            "mirrorRoot": str(output_root / "mobile" / "ios"),
            "excludedPrefixes": list(PROJECT_EXCLUDED_PREFIXES),
            "sourceFileCount": len(source_files_before),
            "mirrorFileCount": len(mirror_files),
            "sourceIncludedFiles": source_files_before,
            "mirrorIncludedFiles": mirror_files,
        }
        receipt["sourceProjectFileSHA256"] = source_project_hash
        receipt["mirrorProjectFileSHA256"] = mirror_project_hash
        receipt["sourceVersionFile"] = {"path": str(source_version_file), "sha256": source_version_hash,
                                         "contents": source_version_file.read_text()}
        receipt["mirrorVersionFile"] = {
            "path": str(output_root / "mobile" / "ios" / "Version.xcconfig"),
            "sha256": mirror_version_hash,
                                         "contents": mirror_version_file.read_text()}
        receipt["destination"] = str(output_root)
        pending_receipt = dict(receipt)
        pending_receipt["status"] = "pending"
        pending_receipt["transaction"] = {
            "committed": False,
            "destination": str(output_root),
            "pendingReceipt": str(pending_receipt_path),
        }
        _write_json_atomic(pending_receipt_path, pending_receipt)
        os.replace(staging, output_root)
        committed = True
        receipt["status"] = "committed"
        receipt["transaction"] = {
            "committed": True,
            "destination": str(output_root),
            "pendingReceipt": str(pending_receipt_path),
        }
        try:
            _write_json_atomic(output_root / "diagnostic_stage_receipt.json", receipt)
        except BaseException as error:
            recovery_path = output_root.parent / f".{output_root.name}.receipt-recovery.json"
            recovery_receipt = {
                "schema": "Native29.diagnostic-stage-receipt.v1",
                "status": "committedWithReceiptError",
                "destination": str(output_root),
                "committed": True,
                "error": str(error),
                "recoveryArtifact": str(pending_receipt_path),
            }
            try:
                _write_json_atomic(recovery_path, recovery_receipt)
            except BaseException:
                # The directory exchange is still authoritative even if a
                # second receipt write is unavailable. Keep the pending file
                # as the recovery artifact and surface the committed state.
                recovery_path = pending_receipt_path
            raise DiagnosticStageFailure(
                "mirror committed but final receipt write failed",
                {"committed": True, "destination": str(output_root),
                 "recoveryArtifact": str(recovery_path), "error": str(error)},
            ) from error
        try:
            pending_receipt_path.unlink()
        except FileNotFoundError:
            pass
        except BaseException as error:
            raise DiagnosticStageFailure(
                "mirror committed but pending receipt cleanup failed",
                {"committed": True, "destination": str(output_root),
                 "recoveryArtifact": str(pending_receipt_path), "error": str(error)},
            ) from error
        return receipt
    except BaseException:
        if not committed:
            shutil.rmtree(staging, ignore_errors=True)
            try:
                pending_receipt_path.unlink()
            except FileNotFoundError:
                pass
        raise


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-source", type=Path, required=True)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--contract-report", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = mirror_project(args.project_source, args.package, args.output, args.contract_report)
    except DiagnosticStageFailure as error:
        print(f"blocked: {error}", file=os.sys.stderr)
        return 2
    print(json.dumps(result, sort_keys=True, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
