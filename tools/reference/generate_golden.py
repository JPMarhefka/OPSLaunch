#!/usr/bin/env python3
"""Generate the deterministic, traceable OPS243 reference corpus.

The attributed OpenFlight oracle and numeric-stage adapter run in short-lived
subprocesses whose source root and locked environment are passed as explicit
paths.  This keeps the tooling development-only while preserving the
reference tree's licensing and provenance boundary.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Iterable
from zipfile import ZipFile


SCHEMA_VERSION = "ops243-reference-v1"
INPUT_SCHEMA_VERSION = "ops243-reference-input-v1"
OUTPUT_SCHEMA_VERSION = "ops243-reference-output-v1"
STAGES_SCHEMA_VERSION = "ops243-reference-stages-v1"
RECORD_SCHEMA_VERSION = "ops243-reference-record-v1"
GENERATOR_VERSION = "1.1.0"
ADAPTER_VERSION = "openflight-rolling-buffer-adapter-v1"
ADAPTER_LICENSE = "AGPL-3.0-or-later"
ADAPTER_RELATIVE_PATH = "tools/reference/openflight_rolling_buffer_adapter.py"
ADAPTER_SOURCE_PATHS = (
    "src/openflight/rolling_buffer/processor.py",
    "src/openflight/rolling_buffer/types.py",
)

AUTHORITATIVE_ARCHIVE_SHA256 = (
    "9aad963526607bebf4e10c85e0810d22aeabbaea98938860e30de5115f0fb09e"
)
OPENFLIGHT_ARCHIVE_SHA256 = (
    "ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360"
)
OPENFLIGHT_COMMIT = "a00b8e48cb977faf05be513f76454bce67bdf28f"
OPENFLIGHT_SNAPSHOT = "dirty-supplied-snapshot"

REQUIRED_SHOT_FILES = ("input.json", "sz.jsonl", "stages.json", "output.json")
_EXPECTED_SHOT_IDS = tuple(f"shot-{number:02d}" for number in range(1, 7))
_HIT_PATTERN = re.compile(r"^session-[^/]+/(hit-(\d+)-[^/]+)/(.+)$")

_SOURCE_FILES = (
    "src/openflight/rolling_buffer/processor.py",
    "src/openflight/rolling_buffer/types.py",
    "src/openflight/ops243.py",
    "src/openflight/sigmf_capture.py",
    "scripts/analysis/reprocess_sigmf_session.py",
    "tests/test_reprocess_sigmf_session.py",
    "tests/test_ops243.py",
    "pyproject.toml",
    "uv.lock",
)

_REFERENCE_FILE_SHA256 = {
    "src/openflight/rolling_buffer/processor.py": "69ccf713634c67f9207c34f737b00238a492465d01851d52d2dc7445a78065f0",
    "src/openflight/rolling_buffer/types.py": "fff7fd728a400c83d788adbebf37fed5b1024319a963c5c640718fe66971b0fa",
    "src/openflight/ops243.py": "6a7fdfe5bbd53f938e1799433b933a61d944475ed0dd7ee876fe72d43070336b",
    "src/openflight/sigmf_capture.py": "d05de7b823fc76a6eb137b7bacaa1f3b02393109c3a7421800179cb2920e97ab",
    "scripts/analysis/reprocess_sigmf_session.py": "761e5cc06daeb5ab654308813e77cf4104492c688478ac2ee742e01fe58fabb9",
    "tests/test_reprocess_sigmf_session.py": "9b2593d151114007e6918dc485c5335d7bdc2b8f9495202afdef5598a227ae16",
    "tests/test_ops243.py": "733bac0c3d22726b0ee41761f75c87cb32e4e86f23d5c6859637b60be5b7bfd5",
    "pyproject.toml": "a8978605a11b85c1e8383722bc408f071dd433f669e7492c1eceb2cc05dae8b6",
    "uv.lock": "6f97f7800b743071d16514c77063f1bbf685a45f436965489295b38ad3c81b38",
}
_REFERENCE_CONTENT_MANIFEST_SHA256 = "1bd9e07f3e66ad43a53bb74f4a3f38d56a5f783f3dc4ccf93bfe89c4c8b62519"
_REFERENCE_STATUS_LINES = (
    " M README.md",
    " M docs/kiosk-configuration-commands.md",
    " M docs/ops243-uart-migration.md",
    " M docs/rolling_buffer_spin_detection.md",
    " M docs/sigmf/openflight.sigmf-ext.md",
    " M src/openflight/ops243.py",
    " M src/openflight/rolling_buffer/__init__.py",
    " M src/openflight/rolling_buffer/monitor.py",
    " M src/openflight/rolling_buffer/processor.py",
    " M src/openflight/rolling_buffer/trigger.py",
    " M src/openflight/rolling_buffer/types.py",
    " M src/openflight/server.py",
    " M src/openflight/session_logger.py",
    " M src/openflight/shot_visualization.py",
    " M src/openflight/sigmf_capture.py",
    " M tests/test_ops243.py",
    " M tests/test_ops243_uart.py",
    " M tests/test_rolling_buffer.py",
    " M tests/test_session_logger.py",
    " M tests/test_sigmf_capture.py",
)


class CorpusValidationError(ValueError):
    """Raised when a corpus record is incomplete or internally inconsistent."""


class InputMutationError(RuntimeError):
    """Raised if an input archive changes during generation."""


class CanonicalRunnerError(RuntimeError):
    """Raised when the explicit OpenFlight oracle cannot be executed."""


def _product_root() -> Path:
    return Path(__file__).resolve().parents[2]


def _repository_root() -> Path:
    return _product_root().parent


def default_archive_path() -> Path:
    bundled = _product_root() / "docs" / "session-20260813T004127Z.zip"
    legacy = _repository_root() / "docs" / "session-20260813T004127Z.zip"
    return legacy if not bundled.is_file() and legacy.is_file() else bundled


def default_reference_root() -> Path:
    bundled = _product_root() / "reference" / "openflight"
    if bundled.is_dir():
        return bundled
    return _repository_root() / "reference" / "openflight"


def default_output_path() -> Path:
    return _product_root() / "testdata" / "golden"


def adapter_path() -> Path:
    return _product_root() / ADAPTER_RELATIVE_PATH


def canonical_json_bytes(value: Any) -> bytes:
    """Serialize JSON with stable ordering and no generation timestamp."""
    try:
        rendered = json.dumps(
            value,
            ensure_ascii=False,
            allow_nan=False,
            indent=2,
            sort_keys=True,
        )
    except (TypeError, ValueError) as error:
        raise CorpusValidationError(f"value is not deterministic JSON: {error}") from error
    return (rendered + "\n").encode("utf-8")


def canonical_jsonl_bytes(records: Iterable[Any]) -> bytes:
    """Serialize JSONL records deterministically, one object per line."""
    lines = []
    for record in records:
        try:
            lines.append(
                json.dumps(
                    record,
                    ensure_ascii=False,
                    allow_nan=False,
                    separators=(",", ":"),
                    sort_keys=True,
                )
            )
        except (TypeError, ValueError) as error:
            raise CorpusValidationError(f"JSONL record is not deterministic: {error}") from error
    return ("\n".join(lines) + ("\n" if lines else "")).encode("utf-8")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def assert_file_unchanged(path: Path, expected_sha256: str) -> None:
    """Assert that a read-only input still has its original digest."""
    actual = sha256_file(path)
    if actual != expected_sha256:
        raise InputMutationError(
            f"read-only input changed: {path} (expected {expected_sha256}, got {actual})"
        )


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise CorpusValidationError(message)


def _finite_number(value: Any, field: str) -> float:
    try:
        number = float(value)
    except (TypeError, ValueError) as error:
        raise CorpusValidationError(f"{field} must be numeric") from error
    _require(math.isfinite(number), f"{field} must be finite")
    return number


def _parse_native_iq_text(text: str, source_name: str) -> dict[str, Any]:
    """Parse the archive's split native OPS243 ``iq.txt`` artifact.

    The archive contains a native ``iq.txt`` split into I and Q JSON
    fragments.  It is deliberately not combined with ``board-speed-magnitude``
    and is never interpreted as one raw UART byte stream.
    """
    sample_time: float | None = None
    trigger_time: float | None = None
    fragments: dict[str, list[str]] = {"I": [], "Q": []}
    current_name: str | None = None

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("Hg"):
            sample_time = _finite_number(line[2:], "sample_time")
            continue
        if line.startswith("Ht"):
            trigger_time = _finite_number(line[2:], "trigger_time")
            continue
        if not line.startswith("#%"):
            continue
        fragment = line[2:]
        if fragment.startswith('{"I":['):
            current_name = "I"
        elif fragment.startswith('{"Q":['):
            current_name = "Q"
        if current_name is None:
            continue
        fragments[current_name].append(fragment)
        if fragment.endswith("]}"):
            current_name = None

    _require(sample_time is not None, f"{source_name}: missing Hg sample time")
    _require(trigger_time is not None, f"{source_name}: missing Ht trigger time")
    values: dict[str, list[int]] = {}
    for name in ("I", "Q"):
        _require(fragments[name], f"{source_name}: missing {name} array")
        payload = "".join(fragments[name]).replace(",]}", "]}", 1)
        try:
            decoded = json.loads(payload)
        except json.JSONDecodeError as error:
            raise CorpusValidationError(f"{source_name}: invalid {name} array") from error
        _require(isinstance(decoded, dict) and isinstance(decoded.get(name), list),
                 f"{source_name}: {name} array is not a list")
        parsed: list[int] = []
        for index, value in enumerate(decoded[name]):
            _require(
                isinstance(value, int) and not isinstance(value, bool),
                f"{source_name}: {name}[{index}] is not an integer",
            )
            parsed.append(value)
        values[name] = parsed

    _require(values["I"] and values["Q"], f"{source_name}: empty I/Q array")
    _require(
        len(values["I"]) == len(values["Q"]),
        f"{source_name}: I/Q length mismatch ({len(values['I'])} != {len(values['Q'])})",
    )
    return {
        "sample_time": sample_time,
        "trigger_time": trigger_time,
        "i_samples": values["I"],
        "q_samples": values["Q"],
        "source_format": "native_ops243_split_iq_text",
        "combined_uart_capture": False,
    }


def _iq_quality(i_samples: list[int], q_samples: list[int]) -> dict[str, Any]:
    """Compute the OpenFlight-compatible clipping diagnostic without repair."""
    sample_count = min(len(i_samples), len(q_samples))
    if sample_count == 0:
        return {"status": "unavailable", "sample_count": 0}
    i_values = i_samples[:sample_count]
    q_values = q_samples[:sample_count]
    all_values = i_values + q_values
    lower_rail = sum(value <= 20 for value in all_values)
    upper_rail = sum(value >= 4095 - 20 for value in all_values)
    near_rail = lower_rail + upper_rail
    near_rail_pct = near_rail / len(all_values) * 100.0
    i_mean = sum(i_values) / sample_count
    q_mean = sum(q_values) / sample_count
    centered_i = [value - i_mean for value in i_values]
    centered_q = [value - q_mean for value in q_values]
    i_std = (sum(value * value for value in centered_i) / sample_count) ** 0.5
    q_std = (sum(value * value for value in centered_q) / sample_count) ** 0.5
    amplitudes = [
        (i_value * i_value + q_value * q_value) ** 0.5
        for i_value, q_value in zip(centered_i, centered_q)
    ]

    def longest_rail(values: list[int]) -> int:
        longest = current = 0
        for value in values:
            if value <= 20 or value >= 4095 - 20:
                current += 1
                longest = max(longest, current)
            else:
                current = 0
        return longest

    if near_rail_pct >= 25.0:
        status = "severely_clipped"
    elif near_rail_pct > 0.0:
        status = "partially_clipped"
    elif (sum(value * value for value in amplitudes) / sample_count) ** 0.5 >= 1000.0:
        status = "high_amplitude"
    else:
        status = "clean"
    return {
        "status": status,
        "sample_count": sample_count,
        "i_min": min(i_values),
        "i_max": max(i_values),
        "q_min": min(q_values),
        "q_max": max(q_values),
        "i_std": i_std,
        "q_std": q_std,
        "near_lower_rail_pct": lower_rail / len(all_values) * 100.0,
        "near_upper_rail_pct": upper_rail / len(all_values) * 100.0,
        "near_rail_pct": near_rail_pct,
        "max_consecutive_rail_samples": max(longest_rail(i_values), longest_rail(q_values)),
        "centered_complex_rms": (
            sum(value * value for value in amplitudes) / sample_count
        )
        ** 0.5,
        "peak_complex_amplitude": max(amplitudes),
    }


def _validate_sample_ranges(i_samples: list[int], q_samples: list[int]) -> list[str]:
    invalid: list[str] = []
    if len(i_samples) != len(q_samples):
        invalid.append("iq_length_mismatch")
    for name, values in (("I", i_samples), ("Q", q_samples)):
        for index, value in enumerate(values):
            if not 0 <= value <= 4095:
                invalid.append(f"{name}[{index}]_outside_12bit_range")
    return invalid


def _parse_board_jsonl(data: bytes, source_name: str) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    lines = data.decode("utf-8").splitlines()
    records: list[dict[str, Any]] = []
    for line_number, raw_line in enumerate(lines, 1):
        if not raw_line.strip():
            continue
        try:
            payload = json.loads(raw_line)
        except json.JSONDecodeError as error:
            raise CorpusValidationError(f"{source_name}:{line_number}: invalid JSON") from error
        _require(isinstance(payload, dict), f"{source_name}:{line_number}: expected object")
        records.append(payload)
    _require(records, f"{source_name}: empty board/SZ input")
    header = records[0]
    _require(header.get("type") == "ops243_board_speed_magnitude",
             f"{source_name}: missing OPS243 board header")
    return records, header


def _artifact_identity(provenance: dict[str, Any]) -> dict[str, str]:
    return {
        "archive_sha256": AUTHORITATIVE_ARCHIVE_SHA256,
        "openflight_archive_sha256": provenance["openflight"]["archive_sha256"],
        "generator_version": GENERATOR_VERSION,
    }


def _public_source_metadata(source_metadata: dict[str, Any]) -> dict[str, Any]:
    """Return portable source metadata for a checked-in public input.

    SigMF capture configuration records the absolute directory used by the
    workstation that produced a capture.  It is useful to the private
    archival workflow but is neither a processing input nor portable public
    provenance.  Copy the metadata and its nested configuration before
    omitting that one local-only field so the raw archive-derived object stays
    unchanged for the rest of generation.
    """
    public_metadata = dict(source_metadata)
    configuration = source_metadata.get("openflight:configuration")
    if isinstance(configuration, dict):
        public_configuration = dict(configuration)
        public_configuration.pop("sigmf_capture_dir", None)
        public_metadata["openflight:configuration"] = public_configuration
    return public_metadata


def _normalise_sz_jsonl(
    records: list[dict[str, Any]],
    provenance: dict[str, Any],
    validity: dict[str, Any],
) -> bytes:
    normalised = []
    identity = _artifact_identity(provenance)
    for line_number, payload in enumerate(records, 1):
        normalised.append({**identity,
                           "kind": "header" if line_number == 1 else "record",
                           "payload": payload, "source_line": line_number,
                           "provenance": {
                               "archive_sha256": identity["archive_sha256"],
                               "openflight_archive_sha256": provenance["openflight"]["archive_sha256"],
                               "openflight_commit": provenance["openflight"]["embedded_commit"],
                               "generator_version": identity["generator_version"],
                           },
                           "validity": validity})
    return canonical_jsonl_bytes(normalised)


def _board_summary(records: list[dict[str, Any]]) -> dict[str, Any]:
    point_count = 0
    for payload in records[1:]:
        speeds = payload.get("speed", [])
        magnitudes = payload.get("magnitude", [])
        if isinstance(speeds, list) and isinstance(magnitudes, list):
            point_count += min(len(speeds), len(magnitudes))
    header = records[0]
    return {
        "header_type": header.get("type"),
        "record_count": len(records) - 1,
        "point_count": point_count,
        "unit": header.get("unit"),
        "processing_enabled": header.get("board_output_status") == "records_emitted",
    }


def _capture_from_archive(zip_file: ZipFile, hit_name: str) -> dict[str, Any]:
    prefix = f"session-20260813T004127Z/{hit_name}/"
    required = (
        "capture.sigmf-meta",
        "capture.sigmf-data",
        "iq.txt",
        "board-speed-magnitude.jsonl",
    )
    source_bytes: dict[str, bytes] = {}
    for filename in required:
        member = prefix + filename
        try:
            source_bytes[filename] = zip_file.read(member)
        except KeyError as error:
            raise CorpusValidationError(f"{hit_name}: archive missing {filename}") from error

    try:
        metadata = json.loads(source_bytes["capture.sigmf-meta"].decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise CorpusValidationError(f"{hit_name}: invalid capture.sigmf-meta") from error
    _require(isinstance(metadata, dict), f"{hit_name}: metadata is not an object")
    captures = metadata.get("captures")
    _require(isinstance(captures, list) and captures and isinstance(captures[0], dict),
             f"{hit_name}: metadata has no capture record")

    iq = _parse_native_iq_text(source_bytes["iq.txt"].decode("utf-8"), f"{hit_name}/iq.txt")
    invalid_fields = _validate_sample_ranges(iq["i_samples"], iq["q_samples"])
    quality = _iq_quality(iq["i_samples"], iq["q_samples"])
    board_records, board_header = _parse_board_jsonl(
        source_bytes["board-speed-magnitude.jsonl"], f"{hit_name}/board-speed-magnitude.jsonl"
    )
    source_hashes = {name: sha256_bytes(value) for name, value in source_bytes.items()}
    validity = {
        "status": "invalid" if invalid_fields else "valid",
        "invalid_fields": invalid_fields,
        "missing_fields": [],
        "sample_count": len(iq["i_samples"]),
        "clipping": quality["status"],
        "clipped": quality["status"] in {"partially_clipped", "severely_clipped"},
        "preserved_without_repair": True,
    }
    return {
        "hit_name": hit_name,
        "source_member": prefix,
        "source_bytes": source_bytes,
        "source_hashes": source_hashes,
        "source_metadata": captures[0],
        "iq": iq,
        "iq_quality": quality,
        "validity": validity,
        "board_records": board_records,
        "board_header": board_header,
    }


def _discover_hits(zip_file: ZipFile) -> list[str]:
    hits = set()
    for member in zip_file.namelist():
        match = _HIT_PATTERN.match(member)
        if match and match.group(3) == "capture.sigmf-meta":
            hits.add(match.group(1))
    ordered = sorted(hits, key=lambda value: int(re.match(r"hit-(\d+)-", value).group(1)))
    shot_numbers = [int(re.match(r"hit-(\d+)-", value).group(1)) for value in ordered]
    _require(shot_numbers == list(range(1, 7)), f"archive must contain six shots 1..6, got {shot_numbers}")
    return ordered


def _run_git(reference_root: Path, *arguments: str) -> str:
    completed = subprocess.run(
        ["git", "-C", str(reference_root), *arguments],
        capture_output=True,
        text=True,
        check=False,
    )
    if completed.returncode != 0:
        raise CanonicalRunnerError(
            f"cannot verify OpenFlight identity ({' '.join(arguments)}): {completed.stderr.strip()}"
        )
    return completed.stdout


def _verify_reference_identity(reference_root: Path) -> dict[str, Any]:
    """Verify the exact supplied dirty OpenFlight snapshot before execution."""
    expected_root = default_reference_root().resolve()
    _require(reference_root.resolve() == expected_root,
             f"unverified OpenFlight root: expected {expected_root}, got {reference_root}")
    _require(reference_root.is_dir(), f"OpenFlight root is not a directory: {reference_root}")
    head = _run_git(reference_root, "rev-parse", "HEAD").strip()
    _require(head == OPENFLIGHT_COMMIT,
             f"OpenFlight HEAD mismatch: expected {OPENFLIGHT_COMMIT}, got {head}")
    status_lines = tuple(_run_git(
        reference_root, "status", "--porcelain=v1", "--untracked-files=all"
    ).splitlines())
    _require(status_lines == _REFERENCE_STATUS_LINES,
             "OpenFlight dirty snapshot status does not match the supplied identity")
    rows = []
    source_file_sha256: dict[str, str] = {}
    for relative_path in _SOURCE_FILES:
        path = reference_root / relative_path
        _require(path.is_file(), f"OpenFlight bounded source file missing: {path}")
        digest = sha256_file(path)
        _require(digest == _REFERENCE_FILE_SHA256[relative_path],
                 f"OpenFlight content mismatch: {relative_path}")
        source_file_sha256[relative_path] = digest
        rows.append(f"{relative_path} {digest}")
    content_manifest = sha256_bytes(("\n".join(rows) + "\n").encode("utf-8"))
    _require(content_manifest == _REFERENCE_CONTENT_MANIFEST_SHA256,
             "OpenFlight bounded content manifest mismatch")
    return {
        "source_root": "reference/openflight",
        "archive_sha256": OPENFLIGHT_ARCHIVE_SHA256,
        "embedded_commit": head,
        "snapshot": OPENFLIGHT_SNAPSHOT,
        "status": "dirty",
        "status_lines": list(status_lines),
        "content_manifest_sha256": content_manifest,
        "bounded_source_file_sha256": source_file_sha256,
        "canonical_script": "reference/openflight/scripts/analysis/reprocess_sigmf_session.py",
        "environment": (
            "uv run --project reference/openflight --locked --isolated --python 3.11 python"
        ),
        "bounded_source_files": list(_SOURCE_FILES),
    }


def _adapter_identity(reference_identity: dict[str, Any]) -> dict[str, Any]:
    path = adapter_path()
    _require(path.is_file(), f"OpenFlight adapter missing: {path}")
    source_hashes = {
        relative_path: reference_identity["bounded_source_file_sha256"][relative_path]
        for relative_path in ADAPTER_SOURCE_PATHS
    }
    rows = [f"{relative_path} {source_hashes[relative_path]}"
            for relative_path in ADAPTER_SOURCE_PATHS]
    return {
        "name": path.name,
        "version": ADAPTER_VERSION,
        "license": ADAPTER_LICENSE,
        "adapter_sha256": sha256_file(path),
        "source_paths": list(ADAPTER_SOURCE_PATHS),
        "source_file_sha256": source_hashes,
        "source_sha256": sha256_bytes(("\n".join(rows) + "\n").encode("utf-8")),
        "derivation": "direct public OpenFlight RollingBufferProcessor instrumentation",
    }


def _provenance(
    reference_identity: dict[str, Any],
    archive_sha256: str,
    adapter_identity: dict[str, Any],
) -> dict[str, Any]:
    return {
        "generator": {
            "name": "generate_golden.py",
            "version": GENERATOR_VERSION,
            "mode": "development-only",
        },
        "archive": {
            "path": "docs/session-20260813T004127Z.zip",
            "sha256": archive_sha256,
            "authoritative": True,
        },
        "openflight": reference_identity,
        "adapter": adapter_identity,
    }


def _canonical_command(reference_root: Path) -> list[str]:
    uv = shutil.which("uv")
    if uv is None:
        raise CanonicalRunnerError(
            "uv is required; install uv or invoke generation in the documented OpenFlight environment"
        )
    return [
        uv,
        "run",
        "--quiet",
        "--project",
        str(reference_root.resolve()),
        "--locked",
        "--isolated",
        "--python",
        "3.11",
        "python",
    ]


def _run_reprocess_script(reference_root: Path, session_root: Path) -> None:
    script = reference_root / "scripts" / "analysis" / "reprocess_sigmf_session.py"
    _require(script.is_file(), f"canonical runner missing: {script}")
    command = _canonical_command(reference_root) + [str(script.resolve()), str(session_root.resolve())]
    completed = subprocess.run(command, capture_output=True, text=True, check=False)
    if completed.returncode != 0:
        raise CanonicalRunnerError(
            "canonical OpenFlight reprocess failed\n"
            f"command: {' '.join(command)}\n"
            f"stdout:\n{completed.stdout}\n"
            f"stderr:\n{completed.stderr}"
        )


def _run_stage_adapter(
    reference_root: Path,
    session_root: Path,
    output_path: Path,
    adapter_identity: dict[str, Any],
) -> dict[str, dict[str, Any]]:
    adapter = adapter_path()
    command = _canonical_command(reference_root) + [
        str(adapter.resolve()),
        str(reference_root.resolve()),
        str(session_root.resolve()),
        str(output_path.resolve()),
    ]
    completed = subprocess.run(command, capture_output=True, text=True, check=False)
    if completed.returncode != 0:
        raise CanonicalRunnerError(
            "OpenFlight numeric-stage adapter failed\n"
            f"command: {' '.join(command)}\n"
            f"stdout:\n{completed.stdout}\n"
            f"stderr:\n{completed.stderr}"
        )
    result = _load_json_object(output_path, "OpenFlight adapter output")
    _require(result.get("adapter") == adapter_identity,
             "OpenFlight adapter identity changed during generation")
    shots = result.get("shots")
    _require(isinstance(shots, dict), "OpenFlight adapter output missing shots")
    _require(tuple(sorted(shots)) == _EXPECTED_SHOT_IDS,
             f"OpenFlight adapter shots must be {_EXPECTED_SHOT_IDS}")
    return shots


def _canonical_result(capture_metadata: dict[str, Any], shot_number: int) -> dict[str, Any]:
    fields = (
        "ball_speed_mph",
        "club_speed_mph",
        "smash_factor",
        "ball_timestamp_ms",
        "club_timestamp_ms",
        "impact_timestamp_ms",
        "impact_source",
        "spin_rpm",
        "spin_confidence",
        "spin_quality",
        "spin_snr",
        "spin_modulation_depth",
        "spin_peak_freq_hz",
        "spin_seam_cycles",
        "spin_rejection_reason",
    )
    return {
        "shot_number": shot_number,
        "reprocessing_status": capture_metadata.get("openflight:reprocessing_status", "unknown"),
        **{field: capture_metadata.get(f"openflight:{field}") for field in fields},
    }


def _write_bytes(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def _stage_input(
    path: Path,
    shot: dict[str, Any],
    shot_id: str,
    provenance: dict[str, Any],
) -> dict[str, Any]:
    iq = shot["iq"]
    payload = {
        "schema_version": INPUT_SCHEMA_VERSION,
        "shot_id": shot_id,
        **_artifact_identity(provenance),
        "provenance": provenance,
        "source": {
            "archive_member": shot["source_member"],
            "archive_sha256": AUTHORITATIVE_ARCHIVE_SHA256,
            "source_format": iq["source_format"],
            "combined_uart_capture": iq["combined_uart_capture"],
            "file_sha256": shot["source_hashes"],
        },
        "sample_time": iq["sample_time"],
        "trigger_time": iq["trigger_time"],
        "sample_count": len(iq["i_samples"]),
        "i_samples": iq["i_samples"],
        "q_samples": iq["q_samples"],
        "iq_quality": shot["iq_quality"],
        "validity": shot["validity"],
        "source_metadata": _public_source_metadata(shot["source_metadata"]),
    }
    _write_bytes(path / "input.json", canonical_json_bytes(payload))
    return payload


def _validate_input_payload(payload: dict[str, Any], location: str) -> None:
    required = (
        "schema_version",
        "shot_id",
        "archive_sha256",
        "openflight_archive_sha256",
        "generator_version",
        "provenance",
        "source",
        "sample_time",
        "trigger_time",
        "sample_count",
        "i_samples",
        "q_samples",
        "iq_quality",
        "validity",
    )
    for field in required:
        _require(field in payload, f"{location}: missing required field {field}")
    _require(payload["schema_version"] == INPUT_SCHEMA_VERSION,
             f"{location}: unsupported input schema")
    _require(payload["generator_version"] == GENERATOR_VERSION,
             f"{location}: generator version mismatch")
    _require(payload["archive_sha256"] == AUTHORITATIVE_ARCHIVE_SHA256,
             f"{location}: archive hash mismatch")
    _require(payload["openflight_archive_sha256"] == OPENFLIGHT_ARCHIVE_SHA256,
             f"{location}: OpenFlight archive hash mismatch")
    _require(isinstance(payload["i_samples"], list) and isinstance(payload["q_samples"], list),
             f"{location}: I/Q samples must be lists")
    _require(len(payload["i_samples"]) == len(payload["q_samples"]),
             f"{location}: I/Q length mismatch")
    _require(payload["sample_count"] == len(payload["i_samples"]),
             f"{location}: sample_count mismatch")
    _require(isinstance(payload["validity"], dict), f"{location}: validity must be an object")
    for field in ("status", "clipping", "missing_fields", "invalid_fields"):
        _require(field in payload["validity"], f"{location}: validity missing {field}")


def _validate_artifact_payload(
    payload: dict[str, Any],
    location: str,
    provenance: dict[str, Any],
    validity: dict[str, Any],
) -> None:
    _require(isinstance(payload, dict), f"{location}: expected object")
    _require(payload.get("shot_id") == location.split("/", 1)[0],
             f"{location}: shot_id mismatch")
    _require(payload.get("archive_sha256") == AUTHORITATIVE_ARCHIVE_SHA256,
             f"{location}: archive hash mismatch")
    _require(payload.get("openflight_archive_sha256") == OPENFLIGHT_ARCHIVE_SHA256,
             f"{location}: OpenFlight archive hash mismatch")
    _require(payload.get("generator_version") == GENERATOR_VERSION,
             f"{location}: generator version mismatch")
    _require(payload.get("provenance") == provenance, f"{location}: provenance mismatch")
    _require(payload.get("validity") == validity, f"{location}: validity mismatch")


def _load_json_object(path: Path, location: str) -> dict[str, Any]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise CorpusValidationError(f"{location}: invalid JSON") from error
    _require(isinstance(payload, dict), f"{location}: expected object")
    return payload


def _load_json_object_from_text(text: str, location: str) -> dict[str, Any]:
    try:
        payload = json.loads(text)
    except json.JSONDecodeError as error:
        raise CorpusValidationError(f"{location}: invalid JSON") from error
    _require(isinstance(payload, dict), f"{location}: expected object")
    return payload


def _validate_numeric_stage_payload(
    payload: dict[str, Any],
    location: str,
    provenance: dict[str, Any],
) -> None:
    adapter = provenance.get("adapter")
    _require(payload.get("adapter") == adapter, f"{location}: adapter identity mismatch")
    intermediate = payload.get("intermediate")
    _require(isinstance(intermediate, dict), f"{location}: numeric intermediate stages missing")
    for stage_name in ("standard_fft", "overlapping_fft"):
        stage = intermediate.get(stage_name)
        _require(isinstance(stage, dict), f"{location}: missing {stage_name}")
        readings = stage.get("readings")
        speeds = stage.get("speeds_mph")
        _require(isinstance(readings, list) and readings,
                 f"{location}: {stage_name} has no numeric readings")
        _require(stage.get("reading_count") == len(readings),
                 f"{location}: {stage_name} reading count mismatch")
        _require(isinstance(speeds, list) and len(speeds) == len(readings),
                 f"{location}: {stage_name} speed array mismatch")
        _require(
            _finite_number(
                stage.get("sample_rate_hz"),
                f"{location}/{stage_name}/sample_rate_hz",
            ) > 0,
            f"{location}: {stage_name} invalid sample rate",
        )
        for index, reading in enumerate(readings):
            _require(
                isinstance(reading, dict),
                f"{location}: {stage_name}[{index}] is not an object",
            )
            for field in ("speed_mph", "magnitude", "timestamp_ms"):
                _finite_number(reading.get(field), f"{location}/{stage_name}[{index}]/{field}")
            _require(isinstance(reading.get("direction"), str),
                     f"{location}: {stage_name}[{index}] direction is not text")
    processed = intermediate.get("processed_capture")
    _require(isinstance(processed, dict), f"{location}: processed capture stage missing")
    _require(processed.get("standard_reading_count", 0) > 0,
             f"{location}: processed standard count is empty")
    _require(processed.get("overlapping_reading_count", 0) > 0,
             f"{location}: processed overlapping count is empty")
    if processed.get("status") == "processed":
        _finite_number(processed.get("ball_speed_mph"), f"{location}/ball_speed_mph")


def validate_manifest(manifest: dict[str, Any], corpus_root: Path) -> None:
    """Validate manifest completeness and every committed artifact hash."""
    _require(isinstance(manifest, dict), "manifest must be an object")
    _require(manifest.get("schema_version") == SCHEMA_VERSION, "unsupported manifest schema")
    generator = manifest.get("generator")
    _require(isinstance(generator, dict), "manifest missing generator")
    _require(generator.get("version") == GENERATOR_VERSION, "manifest generator version mismatch")
    provenance = manifest.get("provenance")
    _require(isinstance(provenance, dict), "manifest missing provenance")
    archive = provenance.get("archive")
    openflight = provenance.get("openflight")
    _require(isinstance(archive, dict) and archive.get("sha256"), "manifest missing archive hash")
    _require(isinstance(openflight, dict) and openflight.get("embedded_commit"),
             "manifest missing OpenFlight commit")
    _require(archive.get("sha256") == AUTHORITATIVE_ARCHIVE_SHA256,
             "manifest authoritative archive hash mismatch")
    _require(openflight.get("archive_sha256") == OPENFLIGHT_ARCHIVE_SHA256,
             "manifest OpenFlight archive hash mismatch")
    _require(openflight.get("embedded_commit") == OPENFLIGHT_COMMIT,
             "manifest OpenFlight commit mismatch")
    adapter = provenance.get("adapter")
    _require(isinstance(adapter, dict), "manifest missing adapter identity")
    _require(adapter.get("version") == ADAPTER_VERSION,
             "manifest adapter version mismatch")
    _require(adapter.get("license") == ADAPTER_LICENSE,
             "manifest adapter license mismatch")
    _require(
        isinstance(adapter.get("adapter_sha256"), str)
        and re.fullmatch(r"[0-9a-f]{64}", adapter["adapter_sha256"]) is not None,
        "manifest adapter hash mismatch",
    )
    for field, expected in _artifact_identity(provenance).items():
        _require(manifest.get(field) == expected, f"manifest {field} mismatch")
    shots = manifest.get("shots")
    _require(isinstance(shots, list), "manifest shots must be a list")
    shot_ids = [shot.get("shot_id") for shot in shots if isinstance(shot, dict)]
    _require(tuple(shot_ids) == _EXPECTED_SHOT_IDS, f"manifest shots must be {_EXPECTED_SHOT_IDS}")
    for shot in shots:
        _require(isinstance(shot, dict), "manifest shot must be an object")
        shot_id = shot["shot_id"]
        for field, expected in _artifact_identity(provenance).items():
            _require(shot.get(field) == expected, f"{shot_id}: {field} mismatch")
        shot_dir = corpus_root / shot_id
        _require(shot_dir.is_dir(), f"{shot_id}: missing directory")
        artifacts = shot.get("artifacts")
        _require(isinstance(artifacts, dict), f"{shot_id}: missing artifacts")
        _require(set(artifacts) == set(REQUIRED_SHOT_FILES),
                 f"{shot_id}: artifact list must be {REQUIRED_SHOT_FILES}")
        for filename in REQUIRED_SHOT_FILES:
            artifact = shot_dir / filename
            _require(artifact.is_file(), f"{shot_id}: missing {filename}")
            digest = artifacts.get(filename)
            _require(isinstance(digest, str) and re.fullmatch(r"[0-9a-f]{64}", digest) is not None,
                     f"{shot_id}: invalid hash for {filename}")
            _require(sha256_file(artifact) == digest, f"{shot_id}: hash mismatch for {filename}")
        record = shot_dir / "record.json"
        _require(record.is_file(), f"{shot_id}: missing record.json")
        if shot.get("record_sha256"):
            _require(sha256_file(record) == shot["record_sha256"],
                     f"{shot_id}: record hash mismatch")
        try:
            input_payload = json.loads((shot_dir / "input.json").read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise CorpusValidationError(f"{shot_id}: invalid input.json") from error
        _validate_input_payload(input_payload, f"{shot_id}/input.json")
        _require(isinstance(shot.get("validity"), dict), f"{shot_id}: missing validity")
        _require("clipping" in shot["validity"], f"{shot_id}: validity missing clipping")
        _require(input_payload.get("provenance") == provenance,
                 f"{shot_id}: input provenance mismatch")
        _require(input_payload.get("validity") == shot["validity"],
                 f"{shot_id}: input validity mismatch")
        for filename in ("stages.json", "output.json", "record.json"):
            payload = _load_json_object(shot_dir / filename, f"{shot_id}/{filename}")
            _validate_artifact_payload(payload, f"{shot_id}/{filename}", provenance, shot["validity"])
            if filename == "stages.json":
                _validate_numeric_stage_payload(payload, f"{shot_id}/{filename}", provenance)
        try:
            sz_lines = (shot_dir / "sz.jsonl").read_text(encoding="utf-8").splitlines()
        except OSError as error:
            raise CorpusValidationError(f"{shot_id}/sz.jsonl: cannot read") from error
        _require(sz_lines, f"{shot_id}/sz.jsonl: empty")
        for line_number, line in enumerate(sz_lines, 1):
            payload = _load_json_object_from_text(line, f"{shot_id}/sz.jsonl:{line_number}")
            line_provenance = payload.get("provenance", {})
            _require(line_provenance.get("archive_sha256") == AUTHORITATIVE_ARCHIVE_SHA256,
                     f"{shot_id}/sz.jsonl:{line_number}: archive provenance mismatch")
            _require(line_provenance.get("openflight_archive_sha256")
                     == provenance["openflight"]["archive_sha256"],
                     f"{shot_id}/sz.jsonl:{line_number}: OpenFlight provenance mismatch")
            _require(line_provenance.get("generator_version") == GENERATOR_VERSION,
                     f"{shot_id}/sz.jsonl:{line_number}: generator version mismatch")
            _require(payload.get("validity") == shot["validity"],
                     f"{shot_id}/sz.jsonl:{line_number}: validity mismatch")


def generate_corpus(
    archive_path: Path | None = None,
    output_dir: Path | None = None,
    reference_root: Path | None = None,
) -> dict[str, Any]:
    """Generate all six shots and return the validated manifest."""
    archive_path = (archive_path or default_archive_path()).resolve()
    output_dir = (output_dir or default_output_path()).resolve()
    reference_root = (reference_root or default_reference_root()).resolve()
    _require(archive_path.is_file(), f"authoritative archive not found: {archive_path}")
    archive_sha256 = sha256_file(archive_path)
    _require(archive_sha256 == AUTHORITATIVE_ARCHIVE_SHA256,
             f"archive hash mismatch: expected {AUTHORITATIVE_ARCHIVE_SHA256}, got {archive_sha256}")
    before_hash = archive_sha256
    reference_identity = _verify_reference_identity(reference_root)
    adapter_identity = _adapter_identity(reference_identity)
    provenance = _provenance(reference_identity, archive_sha256, adapter_identity)

    output_parent = output_dir.parent
    output_parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".golden-stage-", dir=output_parent) as stage_name:
        stage_root = Path(stage_name)
        shots: list[dict[str, Any]] = []
        with ZipFile(archive_path) as zip_file:
            for hit_name in _discover_hits(zip_file):
                shot_number = int(re.match(r"hit-(\d+)-", hit_name).group(1))
                shot_id = f"shot-{shot_number:02d}"
                shot = _capture_from_archive(zip_file, hit_name)
                # Keep the original hit-* directory name because the
                # canonical reprocess script discovers those directories.
                shot_stage = stage_root / hit_name
                shot_stage.mkdir()
                input_payload = _stage_input(shot_stage, shot, shot_id, provenance)
                # Preserve source split artifacts exactly in the temporary oracle session.
                for filename in ("capture.sigmf-meta", "iq.txt", "board-speed-magnitude.jsonl"):
                    _write_bytes(shot_stage / filename, shot["source_bytes"][filename])
                shots.append({**shot, "shot_id": shot_id, "shot_number": shot_number,
                              "input_payload": input_payload})

        _run_reprocess_script(reference_root, stage_root)
        stage_results = _run_stage_adapter(
            reference_root,
            stage_root,
            stage_root / "numeric-stages.json",
            adapter_identity,
        )
        # Fail before publishing anything if a supplied input was touched by
        # the oracle or by this runner.
        assert_file_unchanged(archive_path, before_hash)

        temp_output = Path(tempfile.mkdtemp(prefix=".golden-output-", dir=output_parent))
        try:
            manifest_shots = []
            for shot in shots:
                shot_id = shot["shot_id"]
                shot_dir = temp_output / shot_id
                shot_dir.mkdir(parents=True)
                updated_metadata = json.loads(
                    (stage_root / shot["hit_name"] / "capture.sigmf-meta").read_text(encoding="utf-8")
                )
                capture_metadata = updated_metadata["captures"][0]
                canonical_result = _canonical_result(capture_metadata, shot["shot_number"])
                numeric_stages = stage_results[shot_id]
                output_payload = {
                    "schema_version": OUTPUT_SCHEMA_VERSION,
                    "shot_id": shot_id,
                    **_artifact_identity(provenance),
                    "provenance": provenance,
                    "validity": shot["validity"],
                    "result": canonical_result,
                }
                stages_payload = {
                    "schema_version": STAGES_SCHEMA_VERSION,
                    "shot_id": shot_id,
                    **_artifact_identity(provenance),
                    "provenance": provenance,
                    "validity": shot["validity"],
                    "adapter": adapter_identity,
                    "intermediate": {
                        "capture": numeric_stages["capture"],
                        "standard_fft": numeric_stages["standard_fft"],
                        "overlapping_fft": numeric_stages["overlapping_fft"],
                        "processed_capture": numeric_stages["processed_capture"],
                    },
                    "algorithm": {
                        "runner": "reference/openflight/scripts/analysis/reprocess_sigmf_session.py",
                        "boundary": "external canonical script subprocess",
                        "stages": [
                            "archive_input",
                            "normalized_iq",
                            "normalized_sz",
                            "canonical_reprocess_output",
                        ],
                    },
                    "input": {
                        "sample_count": shot["validity"]["sample_count"],
                        "iq_quality": shot["iq_quality"],
                        "validity": shot["validity"],
                    },
                    "sz": _board_summary(shot["board_records"]),
                    "reference": {
                        "status": canonical_result["reprocessing_status"],
                        "canonical_output": canonical_result,
                    },
                }
                _write_bytes(shot_dir / "input.json", canonical_json_bytes(shot["input_payload"]))
                _write_bytes(
                    shot_dir / "sz.jsonl",
                    _normalise_sz_jsonl(shot["board_records"], provenance, shot["validity"]),
                )
                _write_bytes(shot_dir / "stages.json", canonical_json_bytes(stages_payload))
                _write_bytes(shot_dir / "output.json", canonical_json_bytes(output_payload))
                artifact_hashes = {filename: sha256_file(shot_dir / filename)
                                   for filename in REQUIRED_SHOT_FILES}
                record_payload = {
                    "schema_version": RECORD_SCHEMA_VERSION,
                    "shot_id": shot_id,
                    **_artifact_identity(provenance),
                    "provenance": provenance,
                    "source_hashes": shot["source_hashes"],
                    "validity": shot["validity"],
                    "artifacts": artifact_hashes,
                    "result": canonical_result,
                }
                _write_bytes(shot_dir / "record.json", canonical_json_bytes(record_payload))
                manifest_shots.append({
                    "shot_id": shot_id,
                    **_artifact_identity(provenance),
                    "source_member": shot["source_member"],
                    "validity": shot["validity"],
                    "artifacts": artifact_hashes,
                    "record_sha256": sha256_file(shot_dir / "record.json"),
                })

            manifest = {
                "schema_version": SCHEMA_VERSION,
                **_artifact_identity(provenance),
                "generator": provenance["generator"],
                "provenance": provenance,
                "shots": manifest_shots,
            }
            _write_bytes(temp_output / "manifest.json", canonical_json_bytes(manifest))
            validate_manifest(manifest, temp_output)
            if output_dir.exists():
                shutil.rmtree(output_dir)
            os.replace(temp_output, output_dir)
        except Exception:
            shutil.rmtree(temp_output, ignore_errors=True)
            raise
    assert_file_unchanged(archive_path, before_hash)
    return json.loads((output_dir / "manifest.json").read_text(encoding="utf-8"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, default=default_archive_path())
    parser.add_argument("--output", type=Path, default=default_output_path())
    parser.add_argument("--reference-root", type=Path, default=default_reference_root())
    args = parser.parse_args(argv)
    manifest = generate_corpus(args.archive, args.output, args.reference_root)
    print(json.dumps({"shots": len(manifest["shots"]), "output": str(args.output)}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
