#!/usr/bin/env python3
"""Stage the sealed Native29 production closure for the iOS Range target.

The handoff archive contains optional candidate banks alongside the sealed
default manifest.  Candidate labels are not sufficient to exclude a model:
profile-compatible source heroes can be candidate-labelled while still being
the default planner's required geometry.  This tool stages the non-candidate
closure plus those candidate source-hero LODs, while leaving candidate fixed
fan cards and non-final turf streams out of the production closure. Generated
payloads are intentionally ignored by git; the receipt makes the exact
archive, hashes, closure and missing external payloads reviewable and
repeatable.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import shutil
import stat
import tempfile
import zipfile
import ctypes
import sys
from pathlib import Path
from typing import Any, Iterable


MANIFEST_SHA256 = "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b"
PHYSICS_SHA256 = "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df"
DEFAULT_ARCHIVE = "Blender Bake/mac_handoff_kit_pass29_20261019_v58.zip"


class StageFailure(RuntimeError):
    """A fail-closed staging error with reviewable preflight evidence."""

    def __init__(self, message: str, details: dict[str, Any] | None = None):
        super().__init__(message)
        self.details = details or {}


class StageCommitCleanupFailure(StageFailure):
    """The new destination is committed but the old sibling needs recovery."""

    def __init__(self, message: str, recovery_path: Path):
        super().__init__(message, {
            "committed": True,
            "recoveryArtifact": str(recovery_path),
        })


class SourceReader:
    """Read a ZIP or sealed directory without touching the output tree."""

    def __init__(self, source: Path):
        self.source = source
        self.archive: zipfile.ZipFile | None = None
        self.names: set[str] = set()
        self._infos: dict[str, zipfile.ZipInfo] = {}

    def __enter__(self) -> "SourceReader":
        if self.source.is_file():
            self.archive = zipfile.ZipFile(self.source)
            entries = self.archive.infolist()
            duplicate_names = sorted(
                name for name in {info.filename for info in entries}
                if sum(1 for info in entries if info.filename == name) > 1
            )
            if duplicate_names:
                raise StageFailure("source archive contains duplicate entries", {"paths": duplicate_names})
            self._infos = {info.filename: info for info in entries}
            self.names = set(self._infos)
            self._validate_names(self.names)
            for info in self._infos.values():
                mode = (info.external_attr >> 16) & 0o170000
                if mode == stat.S_IFLNK:
                    raise StageFailure("source archive contains a symbolic-link entry", {"path": info.filename})
        else:
            package_root = self.source / "package"
            if not package_root.is_dir():
                raise StageFailure("sealed source directory has no package root", {"source": str(self.source)})
            paths = [p for p in package_root.rglob("*") if p.is_file()]
            if any(p.is_symlink() for p in paths):
                raise StageFailure("sealed source directory contains a symbolic link", {"source": str(self.source)})
            self.names = {"package/" + p.relative_to(package_root).as_posix() for p in paths}
            self._validate_names(self.names)
        return self

    def __exit__(self, exc_type: Any, exc: Any, traceback: Any) -> None:
        if self.archive is not None:
            self.archive.close()

    @staticmethod
    def _validate_names(names: Iterable[str]) -> None:
        for name in names:
            normalized = name.replace("\\", "/")
            components = [part for part in normalized.split("/") if part]
            if normalized.startswith("/") or ":" in normalized or any(part in {".", ".."} for part in components):
                raise StageFailure("unsafe source container path", {"path": name})

    def size(self, name: str) -> int:
        if self.archive is not None:
            return self._infos[name].file_size
        return (self.source / name).stat().st_size

    def sha256(self, name: str) -> str:
        digest = hashlib.sha256()
        if self.archive is not None:
            with self.archive.open(name, "r") as stream:
                while chunk := stream.read(1024 * 1024):
                    digest.update(chunk)
        else:
            with (self.source / name).open("rb") as stream:
                while chunk := stream.read(1024 * 1024):
                    digest.update(chunk)
        return digest.hexdigest()

    def copy(self, name: str, target: Path) -> int:
        target.parent.mkdir(parents=True, exist_ok=True)
        if self.archive is not None:
            with self.archive.open(name, "r") as stream, target.open("wb") as output:
                shutil.copyfileobj(stream, output, length=1024 * 1024)
        else:
            shutil.copy2(self.source / name, target)
        return target.stat().st_size


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    """Hash a staged file without materializing a large payload in memory."""

    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def package_path(path: str) -> str:
    normalized = path.replace("\\", "/")
    if normalized.startswith("/") or ":" in normalized:
        raise ValueError(f"absolute resource path: {path}")
    components = [part for part in normalized.split("/") if part]
    if not components or any(part in {".", ".."} for part in components):
        raise ValueError(f"unsafe resource path: {path}")
    return "package/" + "/".join(components)


def manifest_paths(manifest: dict[str, Any]) -> tuple[set[str], set[str]]:
    """Return all staged default paths and declared-but-missing payloads."""

    resources = [r for r in manifest["resources"] if r.get("candidateOnly") is not True]
    paths = {"package/mobile_manifest.json", package_path(manifest["physicsScenePath"])}
    for resource in resources:
        if resource.get("path"):
            paths.add(package_path(resource["path"]))
        turf = resource.get("turfSpatial") or {}
        for key in ("streamPath", "operationPath"):
            if turf.get(key):
                paths.add(package_path(turf[key]))
        for row in turf.get("sparseLODResources") or []:
            if row.get("sourceAttributeSidecar"):
                paths.add(package_path(row["sourceAttributeSidecar"]))
            if row.get("runtimeModelPath"):
                paths.add(package_path(row["runtimeModelPath"]))
    return paths, {p for p in paths if p.endswith((".p29points", ".p29ops"))}


def production_candidate_resource_ids(manifest: dict[str, Any]) -> set[str]:
    """Return candidate resources selected by the default planner's geometry closure.

    The runtime filters non-final turf spatial streams before selecting their
    variant/sparse rows. Their candidate banks therefore remain QA-only. The
    candidate LODs for source-final point streams are different: the default
    RangeResidencyPlanner keeps every profile-compatible variant LOD while it
    loads the point stream. A non-turf prototype LOD is also a normal
    profile-compatible geometry choice even when its producer marked it
    ``candidateOnly``. Fixed-fan cards are explicitly excluded here:
    production keeps their candidate SourceHero LOD while
    ``allowCandidateFixedFan`` is false.
    """

    resources = {r["id"]: r for r in manifest["resources"]}
    candidate_ids: set[str] = set()
    excluded_categories = {"authored-turf-sparse-exception-candidate"}
    source_final_turf_names = {
        Path(turf["streamPath"]).stem
        for resource in manifest.get("resources", [])
        for turf in [resource.get("turfSpatial") or {}]
        if str(turf.get("streamPath", "")).endswith(".p29points")
    }
    for prototype in manifest.get("prototypes", []):
        category = prototype.get("category")
        prototype_id = str(prototype.get("id", ""))
        is_source_final_turf_variant = (
            category == "authored-turf-variant"
            and any(name in prototype_id for name in source_final_turf_names)
        )
        for lod in prototype.get("lods", []):
            resource_id = lod.get("resourceID")
            resource = resources.get(resource_id)
            if not resource or resource.get("candidateOnly") is not True:
                continue
            if category in excluded_categories:
                continue
            # These candidate rows are the authored geometry closure for the
            # nine source-final streams. The planner selects them by profile
            # and residency; omitting them would silently replace the supplied
            # source geometry with an incomplete turf bank.
            if category == "authored-turf-variant" and not is_source_final_turf_variant:
                continue
            # Candidate fixed-fan cards never enter production selection. The
            # same prototype's source-hero LOD remains eligible and is kept.
            path = resource.get("path", "")
            if (resource.get("semantic") or "").startswith("fixedFan") or path.startswith("fixed_fan/models/"):
                continue
            candidate_ids.add(resource_id)

    # Include candidate dependencies of the selected source geometry. This is
    # intentionally graph-based rather than a broad candidate bank copy.
    pending = list(candidate_ids)
    while pending:
        resource_id = pending.pop()
        for dependency_id in resources[resource_id].get("dependencies", []):
            dependency = resources.get(dependency_id)
            if dependency and dependency.get("candidateOnly") is True and dependency_id not in candidate_ids:
                candidate_ids.add(dependency_id)
                pending.append(dependency_id)
    return candidate_ids


def source_final_turf_candidate_ids(manifest: dict[str, Any], candidate_ids: set[str]) -> set[str]:
    """Return candidate LODs belonging to source-final point streams.

    This is kept as a separately reported subset because the sealed source
    package has two independent gaps: its nine point streams are absent,
    while their 81 supplied candidate variant models are present and part of
    the planner's profile-compatible geometry closure.
    """

    source_final_names = {
        Path(turf["streamPath"]).stem
        for resource in manifest.get("resources", [])
        for turf in [resource.get("turfSpatial") or {}]
        if str(turf.get("streamPath", "")).endswith(".p29points")
    }
    resources = {r["id"]: r for r in manifest["resources"]}
    return {
        resource_id
        for resource_id in candidate_ids
        if any(
            name in str(resources[resource_id].get("path", ""))
            for name in source_final_names
        )
        and str(resources[resource_id].get("path", "")).startswith("turf_lod_runtime_candidate_v1/")
    }


def read_source(source: Path, name: str) -> bytes:
    with SourceReader(source) as reader:
        if name not in reader.names:
            raise StageFailure("required source entry is missing", {"path": name})
        if reader.archive is not None:
            return reader.archive.read(name)
        return (source / name).read_bytes()


def list_source(source: Path) -> set[str]:
    with SourceReader(source) as reader:
        return set(reader.names)


def copy_entry(source: Path, name: str, destination: Path) -> int:
    relative = name.removeprefix("package/")
    target = destination / relative
    with SourceReader(source) as reader:
        if name not in reader.names:
            raise StageFailure("required source entry is missing", {"path": name})
        return reader.copy(name, target)


def source_admission_issues(manifest: dict[str, Any]) -> list[str]:
    """Return sealed source-policy failures without changing manifest fields.

    The normal loader admits only turf descriptors that are final runtime
    loadable. For mesh-only descriptors that means *every* sparse row carries
    the same positive runtime/attribute/appearance/hash-bound evidence used by
    ``RangeBakedTurfSparseLODResource.isFinalRuntimeLoadable``. Candidate
    labels are deliberately ignored here; source-final candidate LODs remain
    part of the selected closure. The v58 source has a whole-candidate gate
    plus sparse rows without this positive proof, so it must fail before any
    production bytes are copied.
    """

    issues: list[str] = []
    whole_candidate = manifest.get("wholeCandidateReconciliationV28")
    if not isinstance(whole_candidate, dict) or whole_candidate.get("appearanceConformanceAdmitted") is not True:
        issues.append("wholeCandidateReconciliationV28.appearanceConformanceAdmitted!=true")

    def is_sha256(value: Any) -> bool:
        return isinstance(value, str) and re.fullmatch(r"[0-9a-fA-F]{64}", value) is not None

    def sparse_row_is_final(row: dict[str, Any]) -> bool:
        # Keep this predicate in lockstep with the Swift runtime's positive
        # evidence requirements. Missing fields are failures, even when a
        # row is outside the historical green-edge subset.
        if not (
            row.get("runtimeLoadable") is True
            and row.get("candidateOnly") is False
            and row.get("attributesComplete") is True
            and row.get("appearanceConformanceAdmitted") is True
            and row.get("heightToneUV1") is True
        ):
            return False
        if not all(is_sha256(row.get(key)) for key in (
            "runtimeModelSHA256", "sourceMeshbinSHA256", "sourceAttributesSHA256")):
            return False
        if not isinstance(row.get("sourceAttributeSidecar"), str) or not row["sourceAttributeSidecar"]:
            return False
        if not isinstance(row.get("sourceInstanceIDAttribute"), str) or not row["sourceInstanceIDAttribute"]:
            return False
        if row.get("normalBaked") is not True or row.get("posePreserved") is not True:
            return False
        if not isinstance(row.get("runtimeRootNormalMix"), str) or not row["runtimeRootNormalMix"]:
            return False
        if not isinstance(row.get("posePreservedFrom"), str) or not row["posePreservedFrom"]:
            return False

        normal_bake = row.get("sourceNormalBake")
        edge_evidence = row.get("sourceEdgeEvidence")
        if isinstance(normal_bake, dict):
            if edge_evidence is not None:
                return False
            if normal_bake.get("id") != "pass17-trimmed-bsdf-root-normal-v1":
                return False
            if str(normal_bake.get("sourceMeshbinSHA256", "")).lower() != str(row["sourceMeshbinSHA256"]).lower():
                return False
            if not is_sha256(normal_bake.get("originalCornerNormalSHA256")):
                return False
            slots = normal_bake.get("sourceMaterialSlots")
            if not isinstance(slots, list) or not any(isinstance(slot, str) and slot for slot in slots):
                return False
            leaf_weight = normal_bake.get("leafNormalWeight")
            root_weight = normal_bake.get("rootNormalWeight")
            if not all(isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
                       and value >= 0 for value in (leaf_weight, root_weight)):
                return False
            if abs(leaf_weight + root_weight - 1.0) > 1e-6:
                return False
            root_normal = row.get("rootNormalWorldAttribute")
            return isinstance(root_normal, str) and bool(root_normal)
        if isinstance(edge_evidence, dict):
            if row.get("rootNormalWorldAttribute") not in (None, ""):
                return False
            if edge_evidence.get("id") != "pass29-edge-grass-default-up-v1":
                return False
            if str(edge_evidence.get("sourceMeshbinSHA256", "")).lower() != str(row["sourceMeshbinSHA256"]).lower():
                return False
            if str(edge_evidence.get("sourceAttributesSHA256", "")).lower() != str(row["sourceAttributesSHA256"]).lower():
                return False
            if edge_evidence.get("sourceAttributeSidecar") != row["sourceAttributeSidecar"]:
                return False
            if edge_evidence.get("normalPolicy") != "source-corner-normal-plus-default-up-root-v1":
                return False
            if edge_evidence.get("outputSpace") != "realityKitYUp":
                return False
            for key in ("sourceClumpIDAttribute", "sourceBaseCenterAttribute",
                        "sourceBladeShiftAttribute", "heightAttribute",
                        "toneAttribute", "posePreservedFrom"):
                if not isinstance(edge_evidence.get(key), str) or not edge_evidence[key]:
                    return False
            return True
        return False

    def operation_is_final(operation: Any) -> bool:
        return isinstance(operation, dict) and operation.get("admitted") is True \
            and operation.get("stage") == "final-instance-stream-v1" \
            and operation.get("representation") == "final-instance-stream-v1"

    for resource in manifest.get("resources", []):
        turf = resource.get("turfSpatial") or {}
        if not turf:
            continue
        if turf.get("meshOnlySparse") is True:
            rows = turf.get("sparseLODResources")
            if not isinstance(rows, list) or not rows:
                issues.append(f"{resource.get('id', '<unknown>')}: mesh-only turf descriptor has no sparse rows")
                continue
            for row in rows:
                if not isinstance(row, dict) or not sparse_row_is_final(row):
                    row_id = row.get("resourceID", "<unknown>") if isinstance(row, dict) else "<malformed>"
                    issues.append(f"{resource.get('id', '<unknown>')}: sparse row {row_id} is not final runtime-loadable")
        elif not operation_is_final(turf.get("operation")):
            issues.append(f"{resource.get('id', '<unknown>')}: turf descriptor is not final runtime-loadable")
    return issues


def expected_resource_hashes(manifest: dict[str, Any],
                            candidate_ids: set[str],
                            manifest_sha256: str = MANIFEST_SHA256,
                            physics_sha256: str = PHYSICS_SHA256) -> dict[str, str]:
    """Collect every hash explicitly supplied by the sealed manifest."""

    expected: dict[str, str] = {
        "package/mobile_manifest.json": manifest_sha256,
        package_path(manifest["physicsScenePath"]): physics_sha256,
    }
    resources_by_id = {r["id"]: r for r in manifest["resources"]}
    selected_resources = [r for r in manifest["resources"] if r.get("candidateOnly") is not True]
    selected_resources.extend(resources_by_id[resource_id] for resource_id in sorted(candidate_ids))
    for resource in selected_resources:
        path = resource.get("path")
        resource_hash = resource.get("sha256")
        if path and resource_hash:
            _merge_expected_hash(expected, package_path(path), str(resource_hash))
        turf = resource.get("turfSpatial") or {}
        if turf.get("streamPath") and turf.get("streamSHA256"):
            _merge_expected_hash(expected, package_path(turf["streamPath"]), str(turf["streamSHA256"]))
        if turf.get("operationPath") and turf.get("operationSHA256"):
            _merge_expected_hash(expected, package_path(turf["operationPath"]), str(turf["operationSHA256"]))
        for row in turf.get("sparseLODResources") or []:
            if row.get("sourceAttributeSidecar") and row.get("sourceAttributesSHA256"):
                _merge_expected_hash(expected, package_path(row["sourceAttributeSidecar"]), str(row["sourceAttributesSHA256"]))
            if row.get("runtimeModelPath") and row.get("runtimeModelSHA256"):
                _merge_expected_hash(expected, package_path(row["runtimeModelPath"]), str(row["runtimeModelSHA256"]))
    return expected


def _merge_expected_hash(expected: dict[str, str], path: str, digest: str) -> None:
    old = expected.get(path)
    if old is not None and old.lower() != digest.lower():
        raise StageFailure("sealed manifest gives conflicting resource hashes", {"path": path, "hashes": [old, digest]})
    expected[path] = digest.lower()


def _validate_hashes(reader: SourceReader,
                     paths: Iterable[str],
                     expected: dict[str, str]) -> tuple[list[str], list[str], list[str]]:
    verified: list[str] = []
    unverified: list[str] = []
    mismatches: list[str] = []
    for path in sorted(paths):
        wanted = expected.get(path)
        if not wanted:
            unverified.append(path)
            continue
        actual = reader.sha256(path)
        if actual.lower() != wanted.lower():
            mismatches.append(f"{path}: expected {wanted}, got {actual}")
        else:
            verified.append(path)
    return verified, mismatches, unverified


def _write_json_atomic(path: Path, value: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(value, stream, indent=2, sort_keys=True)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def _failure_receipt(source: Path,
                     destination: Path,
                     failure: StageFailure,
                     receipt_path: Path) -> dict[str, Any]:
    return {
        "schemaVersion": 2,
        "status": "blocked",
        "source": str(source),
        "destination": str(destination),
        "failure": {"message": str(failure), **failure.details},
        "destinationPreserved": True,
        "transaction": {
            "committed": False,
            "atomic": True,
            "receipt": str(receipt_path),
        },
    }


def _committed_failure_receipt(source: Path,
                               destination: Path,
                               receipt_path: Path,
                               failure: BaseException,
                               recovery_artifact: Path | None) -> dict[str, Any]:
    """Describe a failure after the production exchange has committed.

    The old generic failure receipt claimed ``destinationPreserved`` even
    after a successful swap and could cause a recovery sibling to be deleted
    by a caller. Once the exchange returns, the new destination is the truth;
    only an exchanged old tree is preserved as a recovery artifact.
    """

    details: dict[str, Any] = {
        "message": str(failure),
        "committed": True,
        "destination": str(destination),
    }
    if recovery_artifact is not None:
        details["recoveryArtifact"] = str(recovery_artifact)
    return {
        "schemaVersion": 2,
        "status": "committedWithRecoveryArtifact" if recovery_artifact is not None else "committedWithReceiptError",
        "source": str(source),
        "destination": str(destination),
        "failure": details,
        "destinationPreserved": recovery_artifact is not None,
        "transaction": {
            "committed": True,
            "atomic": True,
            "phase": "production-destination-committed-receipt-report-failed",
            "recoveryArtifact": str(recovery_artifact) if recovery_artifact is not None else None,
            "receipt": str(receipt_path),
        },
    }


def _atomic_exchange(staging: Path, destination: Path) -> None:
    """Exchange two directories with one kernel operation on macOS.

    ``os.replace`` cannot replace an existing non-empty directory and a
    two-rename backup sequence leaves a window where a process termination can
    strand the app without its last valid package.  Darwin's
    ``renameatx_np(RENAME_SWAP)`` exchanges the names atomically.  Keep the
    platform check explicit: silently falling back to a non-atomic operation
    would turn a packaging failure into a production corruption risk.
    """

    if sys.platform != "darwin":
        raise StageFailure("atomic replacement of an existing package is unsupported on this platform", {
            "platform": sys.platform,
            "destination": str(destination),
        })
    try:
        libc = ctypes.CDLL(None, use_errno=True)
        renameatx_np = libc.renameatx_np
        renameatx_np.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        renameatx_np.restype = ctypes.c_int
    except (AttributeError, OSError) as exc:
        raise StageFailure("Darwin atomic directory exchange is unavailable", {"error": str(exc)}) from exc
    # AT_FDCWD is accepted by renameatx_np for absolute paths.  RENAME_SWAP
    # is 0x00000002 in <rename.h> and exchanges existing directory entries.
    result = renameatx_np(-2, os.fsencode(staging), -2, os.fsencode(destination), 0x00000002)
    if result != 0:
        error = ctypes.get_errno()
        raise StageFailure("atomic production destination exchange failed", {
            "errno": error,
            "error": os.strerror(error),
            "destination": str(destination),
        })


def _commit_staging(staging: Path, destination: Path) -> None:
    """Commit a validated sibling without exposing a partial package."""

    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists() and not destination.is_dir():
        raise StageFailure("production destination is not a directory", {"destination": str(destination)})
    if destination.exists():
        _atomic_exchange(staging, destination)
        # The former production package now owns the staging name. Remove it
        # only after the exchange succeeded; a failed exchange leaves the old
        # destination untouched and the caller removes the sibling safely.
        try:
            shutil.rmtree(staging)
        except Exception as exc:
            # The exchange already committed the new destination. Never let
            # the outer failure cleanup delete this recovery artifact or claim
            # that the old destination was preserved.
            raise StageCommitCleanupFailure(
                f"production package committed; old destination cleanup needs recovery: {exc}",
                staging) from exc
    else:
        try:
            os.replace(staging, destination)
        except Exception as exc:
            raise StageFailure("atomic production destination install failed", {"error": str(exc)}) from exc


def stage(source: Path,
          destination: Path,
          receipt_path: Path,
          *,
          expected_manifest_sha256: str = MANIFEST_SHA256,
          expected_physics_sha256: str = PHYSICS_SHA256) -> dict[str, Any]:
    """Preflight, verify, and atomically stage one complete package.

    The destination is never touched until all declared paths are present,
    source admission is valid, and every manifest-provided resource hash has
    been checked.  This ordering is intentional: the known-invalid v58 ZIP
    fails on its nine absent point streams and 32 unadmitted green-edge rows
    without allocating or copying its 2.2 GB partial closure.
    """

    staging: Path | None = None
    committed = False
    recovery_artifact: Path | None = None
    try:
        destination = destination.resolve()
        receipt_path = receipt_path.resolve()
        if destination == receipt_path or destination in receipt_path.parents:
            raise StageFailure("receipt must be outside production destination", {"receipt": str(receipt_path)})

        with SourceReader(source) as reader:
            if "package/mobile_manifest.json" not in reader.names:
                raise StageFailure("sealed manifest is missing", {"path": "package/mobile_manifest.json"})
            manifest_bytes = reader.archive.read("package/mobile_manifest.json") if reader.archive is not None else (source / "package/mobile_manifest.json").read_bytes()
            actual_manifest_sha256 = sha256(manifest_bytes)
            if actual_manifest_sha256 != expected_manifest_sha256:
                raise StageFailure("sealed manifest SHA256 mismatch", {
                    "expected": expected_manifest_sha256,
                    "actual": actual_manifest_sha256,
                })
            try:
                manifest = json.loads(manifest_bytes)
            except json.JSONDecodeError as exc:
                raise StageFailure("sealed manifest is not valid JSON", {"error": str(exc)}) from exc
            try:
                physics_name = package_path(manifest["physicsScenePath"])
            except (KeyError, TypeError, ValueError) as exc:
                raise StageFailure("manifest physics path is unsafe or missing", {"error": str(exc)}) from exc
            if physics_name not in reader.names:
                raise StageFailure("Native29 physics entry is missing", {"path": physics_name})
            physics_bytes = reader.archive.read(physics_name) if reader.archive is not None else (source / physics_name).read_bytes()
            actual_physics_sha256 = sha256(physics_bytes)
            if actual_physics_sha256 != expected_physics_sha256:
                raise StageFailure("Native29 physics SHA256 mismatch", {
                    "expected": expected_physics_sha256,
                    "actual": actual_physics_sha256,
                })

            try:
                paths, payloads = manifest_paths(manifest)
                candidate_ids = production_candidate_resource_ids(manifest)
                source_final_turf_ids = source_final_turf_candidate_ids(manifest, candidate_ids)
                resources_by_id = {r["id"]: r for r in manifest["resources"]}
                for resource_id in candidate_ids:
                    resource = resources_by_id[resource_id]
                    if resource.get("path"):
                        paths.add(package_path(resource["path"]))
                    turf = resource.get("turfSpatial") or {}
                    for key in ("streamPath", "operationPath"):
                        if turf.get(key):
                            paths.add(package_path(turf[key]))
                    for row in turf.get("sparseLODResources") or []:
                        if row.get("sourceAttributeSidecar"):
                            paths.add(package_path(row["sourceAttributeSidecar"]))
                        if row.get("runtimeModelPath"):
                            paths.add(package_path(row["runtimeModelPath"]))
            except (KeyError, TypeError, ValueError) as exc:
                raise StageFailure("manifest closure is malformed or contains an unsafe path", {"error": str(exc)}) from exc

            missing = sorted(paths - reader.names)
            admission_issues = source_admission_issues(manifest)
            if missing or admission_issues:
                raise StageFailure("sealed Native29 package is incomplete or source admission is blocked", {
                    "missingDeclaredPaths": missing,
                    "missingExternalPayloads": sorted(payloads - reader.names),
                    "sourceAdmissionIssues": admission_issues,
                    "declaredPathCount": len(paths),
                    "presentPathCount": len(paths) - len(missing),
                })

            expected = expected_resource_hashes(
                manifest,
                candidate_ids,
                manifest_sha256=expected_manifest_sha256,
                physics_sha256=expected_physics_sha256,
            )
            verified_paths, hash_mismatches, unverified_paths = _validate_hashes(reader, paths, expected)
            if hash_mismatches:
                raise StageFailure("sealed resource hash validation failed", {
                    "hashMismatches": hash_mismatches,
                    "verifiedPathCount": len(verified_paths),
                    "unverifiedPaths": unverified_paths,
                })

            # The parent is the only filesystem location touched before the
            # complete source preflight succeeds.  Creating it is harmless
            # for a new destination and lets the sibling staging directory
            # be committed with one atomic rename.
            destination.parent.mkdir(parents=True, exist_ok=True)
            staging = Path(tempfile.mkdtemp(prefix=f".{destination.name}.staging-", dir=destination.parent))
            copied_paths: list[str] = []
            for required in sorted(paths):
                relative = required.removeprefix("package/")
                reader.copy(required, staging / relative)
                copied_paths.append(required)

        # Validate the generated sibling after copy and before any destination
        # rename. This catches a short write or container-copy defect.
        target_hash_mismatches: list[str] = []
        target_unverified: list[str] = []
        for path in copied_paths:
            target = staging / path.removeprefix("package/")
            wanted = expected.get(path)
            if wanted:
                actual = sha256_file(target)
                if actual != wanted:
                    target_hash_mismatches.append(f"{path}: expected {wanted}, got {actual}")
            else:
                target_unverified.append(path)
        if target_hash_mismatches:
            raise StageFailure("staged resource hash validation failed", {
                "hashMismatches": target_hash_mismatches,
                "unverifiedPaths": target_unverified,
            })

        staged_bytes = sum((staging / path.removeprefix("package/")).stat().st_size for path in copied_paths)
        receipt = {
            "schemaVersion": 2,
            "status": "staged",
            "source": str(source),
            "manifest": {"path": "package/mobile_manifest.json", "sha256": expected_manifest_sha256, "bytes": len(manifest_bytes)},
            "physics": {
                "path": physics_name.removeprefix("package/"),
                "sha256": expected_physics_sha256,
                "bytes": len(physics_bytes),
                "identity": manifest.get("physicsScenePath"),
            },
            "resourceCounts": {
                "manifestResources": len(manifest["resources"]),
                "qualifiedResources": sum(1 for r in manifest["resources"] if r.get("candidateOnly") is not True),
                "candidateResourcesNotInDefaultClosure": sum(1 for r in manifest["resources"] if r.get("candidateOnly") is True) - len(candidate_ids),
                "candidateSourceHeroResourcesStaged": len(candidate_ids) - len(source_final_turf_ids),
                "candidateSourceFinalTurfVariantResourcesStaged": len(source_final_turf_ids),
            },
            "candidateClosure": {
                "stagedResourceIDs": sorted(candidate_ids),
                "rule": "candidate profile-compatible source heroes plus all profile-compatible candidate LODs for the nine source-final turf point streams and their candidate dependency closure; excludes non-final turf banks and fixed-fan cards",
            },
            "closure": {
                "declaredPaths": len(paths),
                "stagedPaths": len(copied_paths),
                "stagedBytes": staged_bytes,
                "missingDeclaredPaths": [],
                "missingExternalPayloads": [],
            },
            "verification": {
                "sourceHashVerifiedPaths": len(verified_paths),
                "stagedHashVerifiedPaths": len(copied_paths) - len(target_unverified),
                "unverifiedPaths": target_unverified,
                "sourceAdmissionIssues": [],
                "atomicCommit": True,
            },
            "workload": {
                "quotedSelectedTeeSourceTriangles": 1007736027,
                "selectedTeeSourceTriangles": 1007736027,
                "computedStagedFileBytes": staged_bytes,
                "source": "sealed handoff START_HERE.md / manifest productionStatus",
                "isPerformanceForecast": False,
            },
            "exclusions": [
                "package/mobile_manifest_v48_candidate.json",
                "non-final turf point/attribute streams and sparse candidate banks",
                "fixed-fan candidate cards (production keeps the source hero; candidate-QA may opt into cards)",
                "unreferenced candidate banks",
                "v57 diagnostic color/depth/PNG files",
            ],
        }
        # A pending receipt is the only state published before the atomic
        # exchange. If the process is interrupted here, no false success
        # receipt can claim that the new bytes reached the app bundle.
        receipt["status"] = "pending"
        receipt["transaction"] = {
            "committed": False,
            "atomic": True,
            "phase": "validated-sibling-awaiting-atomic-exchange",
        }
        _write_json_atomic(receipt_path, receipt)
        try:
            _commit_staging(staging, destination)
        except StageCommitCleanupFailure as failure:
            # The destination has already exchanged successfully. Preserve
            # the old tree under the sibling path and record the committed
            # state truthfully for recovery rather than reporting the old
            # destination as preserved.
            committed = True
            recovery_artifact = Path(str(failure.details["recoveryArtifact"]))
            staging = None
            receipt["status"] = "committedWithRecoveryArtifact"
            receipt["transaction"] = {
                "committed": True,
                "atomic": True,
                "phase": "committed-old-tree-retained-for-recovery",
                "recoveryArtifact": str(recovery_artifact),
            }
            _write_json_atomic(receipt_path, receipt)
            raise
        # The exchange has committed before any final receipt or cleanup
        # reporting I/O. From this point onward every exception handler must
        # preserve the new destination and any recovery sibling.
        committed = True
        staging = None
        receipt["status"] = "committed"
        receipt["transaction"] = {
            "committed": True,
            "atomic": True,
            "phase": "production-destination-committed",
        }
        _write_json_atomic(receipt_path, receipt)
        return receipt
    except StageCommitCleanupFailure:
        raise
    except StageFailure as failure:
        if committed:
            report = _committed_failure_receipt(source, destination, receipt_path, failure, recovery_artifact)
            try:
                _write_json_atomic(receipt_path, report)
            except Exception:
                # The destination state is already committed. A transient
                # receipt-report failure must not turn it into an uncommitted
                # claim or delete the recovery sibling.
                pass
            raise
        if staging is not None and staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
        report = _failure_receipt(source, destination, failure, receipt_path)
        _write_json_atomic(receipt_path, report)
        raise
    except Exception as exc:
        if committed:
            failure = StageFailure("production package committed but final receipt/report failed", {
                "committed": True,
                "recoveryArtifact": str(recovery_artifact) if recovery_artifact is not None else None,
                "error": str(exc),
            })
            report = _committed_failure_receipt(source, destination, receipt_path, failure, recovery_artifact)
            try:
                _write_json_atomic(receipt_path, report)
            except Exception:
                pass
            raise failure from exc
        if staging is not None and staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
        failure = StageFailure("unexpected staging failure", {"error": str(exc)})
        report = _failure_receipt(source, destination, failure, receipt_path)
        _write_json_atomic(receipt_path, report)
        raise failure from exc


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("source", nargs="?", default=DEFAULT_ARCHIVE, type=Path)
    parser.add_argument("--output", type=Path, default=Path("mobile/ios/OPSLaunchApp/RangeAssets/Native29/package"))
    parser.add_argument("--receipt", type=Path, default=Path(".superpowers/sdd/2026-10-19-native29-main-range/native29-stage-receipt.json"))
    args = parser.parse_args()
    try:
        receipt = stage(args.source, args.output, args.receipt)
    except StageFailure as failure:
        print(json.dumps({"status": "blocked", "error": str(failure), **failure.details}, indent=2, sort_keys=True))
        return 2
    print(json.dumps(receipt, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
