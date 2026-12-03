#!/usr/bin/env python3
"""Compare deterministic SZ/IQ reference artifacts without external packages."""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import math
import re
from pathlib import Path
from typing import Any


INPUT_SCHEMA_VERSION = "ops243-reference-input-v1"
GENERATOR_VERSION = "1.1.0"
ADAPTER_VERSION = "openflight-rolling-buffer-adapter-v1"
ADAPTER_LICENSE = "AGPL-3.0-or-later"
AUTHORITATIVE_ARCHIVE_SHA256 = (
    "9aad963526607bebf4e10c85e0810d22aeabbaea98938860e30de5115f0fb09e"
)
OPENFLIGHT_ARCHIVE_SHA256 = (
    "ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360"
)
EXPECTED_SHOT_IDS = tuple(f"shot-{number:02d}" for number in range(1, 7))
REQUIRED_CORPUS_FILES = ("input.json", "sz.jsonl", "stages.json", "output.json", "record.json")
COMPARISON_REPORT_SCHEMA_VERSION = "ops243-sz-iq-comparison-v1"
COMPARISON_REPORT_GENERATOR_VERSION = "1.0.0"
EXPECTED_SZ_RECORD_COUNTS = (70, 109, 180, 257, 170, 177)
REPORT_ARTIFACT_ROOT = "testdata/golden"
PARITY_TOLERANCE = {
    "normalized_intermediate_absolute": 1e-5,
    "normalized_intermediate_relative": 5e-4,
    "spin_fft_bin_rpm": 109.9,
    "note": "Parity tolerance is not an accuracy tolerance.",
}
ALLOWED_RESULT_SOURCES = {"OPS243_SZ", "OPS243_IQ", "XMC_TRIGGER", "SZ_DERIVED", "NONE"}
ALLOWED_RESULT_KINDS = {"MEASURED", "DERIVED_MEASUREMENT", "ESTIMATED", "UNAVAILABLE"}
ALLOWED_RESULT_VALIDITIES = {
    "VALID",
    "CLIPPED_INPUT",
    "INVALID_INPUT",
    "INSUFFICIENT_DATA",
    "REJECTED",
    "OVERFLOW",
    "UNAVAILABLE",
}
REQUIRED_INPUT_FIELDS = (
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


class CorpusValidationError(ValueError):
    """Raised when an input artifact is incomplete or malformed."""


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise CorpusValidationError(message)


def _validate_validity(value: Any, label: str) -> None:
    _require(isinstance(value, dict), f"{label}: validity must be an object")
    for field in ("status", "clipping", "missing_fields", "invalid_fields"):
        _require(field in value, f"{label}: validity missing {field}")


def _validate_full_provenance(value: Any, label: str) -> None:
    _require(isinstance(value, dict), f"{label}: provenance must be an object")
    archive = value.get("archive")
    openflight = value.get("openflight")
    generator = value.get("generator")
    _require(isinstance(archive, dict), f"{label}: provenance archive is missing")
    _require(archive.get("sha256") == AUTHORITATIVE_ARCHIVE_SHA256,
             f"{label}: authoritative archive hash mismatch")
    _require(isinstance(openflight, dict), f"{label}: provenance OpenFlight identity is missing")
    _require(openflight.get("archive_sha256") == OPENFLIGHT_ARCHIVE_SHA256,
             f"{label}: OpenFlight archive hash mismatch")
    _require(isinstance(generator, dict) and generator.get("version") == GENERATOR_VERSION,
             f"{label}: provenance generator version mismatch")
    adapter = value.get("adapter")
    _require(isinstance(adapter, dict), f"{label}: provenance adapter is missing")
    _require(adapter.get("version") == ADAPTER_VERSION,
             f"{label}: provenance adapter version mismatch")
    _require(adapter.get("license") == ADAPTER_LICENSE,
             f"{label}: provenance adapter license mismatch")
    for field in ("adapter_sha256", "source_sha256"):
        _require(
            isinstance(adapter.get(field), str)
            and re.fullmatch(r"[0-9a-f]{64}", adapter[field]) is not None,
            f"{label}: provenance adapter {field} mismatch",
        )
    _require(isinstance(adapter.get("source_paths"), list) and adapter["source_paths"],
             f"{label}: provenance adapter source paths are missing")


def _validate_numeric_stages(payload: dict[str, Any], label: str) -> None:
    adapter = payload.get("adapter")
    _require(isinstance(adapter, dict), f"{label}: adapter identity is missing")
    _require(adapter.get("version") == ADAPTER_VERSION,
             f"{label}: adapter version mismatch")
    intermediate = payload.get("intermediate")
    _require(isinstance(intermediate, dict), f"{label}: numeric stages are missing")
    for stage_name in ("standard_fft", "overlapping_fft"):
        stage = intermediate.get(stage_name)
        _require(isinstance(stage, dict), f"{label}: missing {stage_name}")
        readings = stage.get("readings")
        speeds = stage.get("speeds_mph")
        _require(isinstance(readings, list) and readings,
                 f"{label}: {stage_name} has no readings")
        _require(stage.get("reading_count") == len(readings),
                 f"{label}: {stage_name} count mismatch")
        _require(isinstance(speeds, list) and len(speeds) == len(readings),
                 f"{label}: {stage_name} speed array mismatch")
        _require(isinstance(stage.get("sample_rate_hz"), (int, float))
                 and math.isfinite(float(stage["sample_rate_hz"]))
                 and stage["sample_rate_hz"] > 0,
                 f"{label}: {stage_name} sample rate mismatch")
        for index, reading in enumerate(readings):
            _require(isinstance(reading, dict), f"{label}: {stage_name}[{index}] is not an object")
            for field in ("speed_mph", "magnitude", "timestamp_ms"):
                value = reading.get(field)
                _require(isinstance(value, (int, float)) and math.isfinite(float(value)),
                         f"{label}: {stage_name}[{index}] {field} is not finite")
            _require(isinstance(reading.get("direction"), str),
                     f"{label}: {stage_name}[{index}] direction is not text")
    processed = intermediate.get("processed_capture")
    _require(isinstance(processed, dict), f"{label}: processed capture is missing")
    _require(processed.get("standard_reading_count", 0) > 0
             and processed.get("overlapping_reading_count", 0) > 0,
             f"{label}: processed capture counts are empty")
    if processed.get("status") == "processed":
        value = processed.get("ball_speed_mph")
        _require(isinstance(value, (int, float)) and math.isfinite(float(value)),
                 f"{label}: processed ball speed is not finite")


def _validate_explicit_identity(payload: dict[str, Any], label: str) -> None:
    _require(payload.get("archive_sha256") == AUTHORITATIVE_ARCHIVE_SHA256,
             f"{label}: archive hash mismatch")
    _require(payload.get("openflight_archive_sha256") == OPENFLIGHT_ARCHIVE_SHA256,
             f"{label}: OpenFlight archive hash mismatch")
    _require(payload.get("generator_version") == GENERATOR_VERSION,
             f"{label}: generator version mismatch")


def load_shot_input(shot_dir: Path) -> dict[str, Any]:
    """Read and validate one normalized I/Q input record."""
    path = shot_dir / "input.json"
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise CorpusValidationError(f"{path}: invalid JSON") from error
    _require(isinstance(payload, dict), f"{path}: expected object")
    for field in REQUIRED_INPUT_FIELDS:
        _require(field in payload, f"{path}: missing required field {field}")
    _require(payload["schema_version"] == INPUT_SCHEMA_VERSION,
             f"{path}: unsupported schema")
    _validate_explicit_identity(payload, str(path))
    _validate_full_provenance(payload["provenance"], str(path))
    _require(isinstance(payload["i_samples"], list), f"{path}: I samples must be a list")
    _require(isinstance(payload["q_samples"], list), f"{path}: Q samples must be a list")
    _require(len(payload["i_samples"]) == len(payload["q_samples"]),
             f"{path}: I/Q length mismatch")
    _require(payload["sample_count"] == len(payload["i_samples"]),
             f"{path}: sample_count mismatch")
    _validate_validity(payload["validity"], str(path))
    return payload


def load_sz_records(shot_dir: Path) -> list[dict[str, Any]]:
    """Read normalized SZ JSONL while retaining each source line."""
    path = shot_dir / "sz.jsonl"
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as error:
        raise CorpusValidationError(f"{path}: cannot read") from error
    records: list[dict[str, Any]] = []
    for line_number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            payload = json.loads(line)
        except json.JSONDecodeError as error:
            raise CorpusValidationError(f"{path}:{line_number}: invalid JSON") from error
        _require(isinstance(payload, dict), f"{path}:{line_number}: expected object")
        _validate_explicit_identity(payload, f"{path}:{line_number}")
        provenance = payload.get("provenance")
        _require(isinstance(provenance, dict), f"{path}:{line_number}: provenance is missing")
        _require(provenance.get("archive_sha256") == AUTHORITATIVE_ARCHIVE_SHA256,
                 f"{path}:{line_number}: authoritative archive hash mismatch")
        _require(provenance.get("openflight_archive_sha256") == OPENFLIGHT_ARCHIVE_SHA256,
                 f"{path}:{line_number}: OpenFlight archive hash mismatch")
        _require(provenance.get("generator_version") == GENERATOR_VERSION,
                 f"{path}:{line_number}: provenance generator version mismatch")
        _validate_validity(payload.get("validity"), f"{path}:{line_number}")
        records.append(payload)
    return records


def _difference(path: str, left: Any, right: Any, differences: list[dict[str, Any]]) -> None:
    if left != right:
        differences.append({"path": path, "expected": left, "actual": right})


def _sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _finite_tree(value: Any, label: str) -> None:
    """Reject non-finite numbers without rejecting explicit JSON null evidence."""
    if isinstance(value, bool) or value is None or isinstance(value, (str, int)):
        return
    if isinstance(value, float):
        _require(math.isfinite(value), f"{label}: non-finite number")
        return
    if isinstance(value, list):
        for index, item in enumerate(value):
            _finite_tree(item, f"{label}[{index}]")
        return
    if isinstance(value, dict):
        for key, item in value.items():
            _finite_tree(item, f"{label}.{key}")
        return
    raise CorpusValidationError(f"{label}: unsupported value type {type(value).__name__}")


def _sign(value: float) -> str:
    if value > 0:
        return "positive"
    if value < 0:
        return "negative"
    return "zero"


def _direction_summary(readings: list[dict[str, Any]]) -> dict[str, Any]:
    directions = sorted({reading["direction"] for reading in readings})
    signs = sorted({reading["sign"] for reading in readings})
    return {
        "directions": directions,
        "signs": signs,
        "positive_count": sum(reading["sign"] == "positive" for reading in readings),
        "negative_count": sum(reading["sign"] == "negative" for reading in readings),
        "zero_count": sum(reading["sign"] == "zero" for reading in readings),
    }


def _ranked_peaks(candidates: list[dict[str, Any]], magnitude_key: str, limit: int = 12) -> list[dict[str, Any]]:
    ranked = sorted(
        enumerate(candidates),
        key=lambda item: (-abs(float(item[1][magnitude_key])), item[0]),
    )[:limit]
    peaks: list[dict[str, Any]] = []
    for rank, (index, candidate) in enumerate(ranked, 1):
        peak = copy.deepcopy(candidate)
        peak["rank"] = rank
        peak["candidate_index"] = index
        peaks.append(peak)
    return peaks


def _summarize_fft_stage(stage: dict[str, Any]) -> dict[str, Any]:
    readings: list[dict[str, Any]] = []
    for index, reading in enumerate(stage["readings"]):
        speed = float(reading["speed_mph"])
        readings.append(
            {
                "index": index,
                "speed_mph": speed,
                "magnitude": float(reading["magnitude"]),
                "timestamp_ms": float(reading["timestamp_ms"]),
                "direction": reading["direction"],
                "sign": _sign(speed),
            }
        )
    return {
        "sample_rate_hz": float(stage["sample_rate_hz"]),
        "reading_count": len(readings),
        "candidates": readings,
        "candidate_peaks": _ranked_peaks(readings, "magnitude"),
        "direction_summary": _direction_summary(readings),
    }


def _flatten_sz_records(rows: list[dict[str, Any]], direction: str) -> list[dict[str, Any]]:
    candidates: list[dict[str, Any]] = []
    for record_index, row in enumerate(rows[1:]):
        payload = row["payload"]
        speeds = payload.get("speed")
        magnitudes = payload.get("magnitude")
        _require(isinstance(speeds, list) and isinstance(magnitudes, list),
                 f"SZ record {record_index}: speed/magnitude arrays are missing")
        _require(len(speeds) == len(magnitudes),
                 f"SZ record {record_index}: speed/magnitude array mismatch")
        timestamp = float(payload["time"])
        offset = float(payload["time_offset_ms"])
        for candidate_index, (speed, magnitude) in enumerate(zip(speeds, magnitudes)):
            speed_value = float(speed)
            candidates.append(
                {
                    "record_index": record_index,
                    "source_line": int(row["source_line"]),
                    "candidate_index": candidate_index,
                    "speed_mph": speed_value,
                    "magnitude": float(magnitude),
                    "time_s": timestamp,
                    "time_offset_ms": offset,
                    "direction": direction,
                    "sign": _sign(speed_value),
                }
            )
    return candidates


def _object_summaries(metadata: list[Any]) -> list[dict[str, Any]]:
    summaries: list[dict[str, Any]] = []
    for item in metadata:
        if isinstance(item, dict) and "max_speed_mph" in item:
            summaries.append(copy.deepcopy(item))
    return summaries


def _evidence_value(value: Any, unit: str, source: str, reason: str) -> dict[str, Any]:
    if value is None:
        return {"present": False, "unit": unit, "source": source, "reason": reason}
    return {"present": True, "value": value, "unit": unit, "source": source, "reason": reason}


def _comparison(
    metric: str,
    unit: str,
    iq_value: Any,
    sz_value: Any,
    comparable: bool,
    reason: str,
) -> dict[str, Any]:
    iq = _evidence_value(iq_value, unit, "OPS243_IQ", reason)
    sz = _evidence_value(sz_value, unit, "OPS243_SZ", reason)
    result: dict[str, Any] = {
        "metric": metric,
        "unit": unit,
        "iq": iq,
        "sz": sz,
        "comparable": comparable,
        "reason": reason,
        "absolute_difference": None,
        "relative_difference": None,
        "diagnostic_absolute_difference": None,
        "diagnostic_relative_difference": None,
        "tolerance": {
            "applies": comparable,
            "absolute_max": PARITY_TOLERANCE["normalized_intermediate_absolute"],
            "relative_max": PARITY_TOLERANCE["normalized_intermediate_relative"],
            "note": "Parity tolerance is not an accuracy tolerance.",
        },
    }
    if comparable:
        _require(iq_value is not None and sz_value is not None,
                 f"{metric}: comparable values cannot be absent")
    if iq_value is not None and sz_value is not None:
        left = float(iq_value)
        right = float(sz_value)
        absolute = abs(left - right)
        relative = absolute / abs(left) if left else (0.0 if right == 0 else None)
        result["diagnostic_absolute_difference"] = absolute
        result["diagnostic_relative_difference"] = relative
        if comparable:
            result["absolute_difference"] = absolute
            result["relative_difference"] = relative
    return result


def _discrete_comparison(
    metric: str,
    iq_value: Any,
    sz_value: Any,
    reason: str,
    comparable: bool = True,
) -> dict[str, Any]:
    return {
        "metric": metric,
        "unit": "enum",
        "iq": _evidence_value(iq_value, "enum", "OPS243_IQ", reason),
        "sz": _evidence_value(sz_value, "enum", "OPS243_SZ", reason),
        "comparable": comparable,
        "reason": reason,
        "match": iq_value == sz_value if comparable else None,
        "absolute_difference": None,
        "relative_difference": None,
        "diagnostic_absolute_difference": None,
        "diagnostic_relative_difference": None,
        "tolerance": {"applies": False, "note": "Discrete evidence is compared exactly."},
    }


def _contract_field(
    value: Any,
    unit: str,
    source: str,
    kind: str,
    validity: str,
    reason: str,
    confidence: float | None = None,
) -> dict[str, Any]:
    field: dict[str, Any] = {
        "present": value is not None,
        "unit": unit,
        "source": source,
        "kind": kind,
        "validity": validity,
        "reason": reason,
    }
    if value is not None:
        field["value"] = value
    if confidence is not None:
        field["confidence"] = confidence
    return field


def _result_contract(
    input_payload: dict[str, Any],
    processed: dict[str, Any],
) -> dict[str, dict[str, Any]]:
    clipped = bool(input_payload["validity"].get("clipped"))
    speed_validity = "CLIPPED_INPUT" if clipped else "INSUFFICIENT_DATA"
    speed_reason = (
        "Raw SZ candidates are clipped diagnostic evidence; no validated ball selector exists."
        if clipped
        else "No validated ball selector exists; raw SZ candidates remain diagnostic evidence."
    )
    fields = {
        "ball_speed_mph": _contract_field(
            None,
            "mph",
            "OPS243_SZ",
            "DERIVED_MEASUREMENT",
            speed_validity,
            speed_reason,
        ),
        "club_speed_mph": _contract_field(
            None,
            "mph",
            "OPS243_SZ",
            "DERIVED_MEASUREMENT",
            "INSUFFICIENT_DATA",
            "SZ stream has no defensible club classification.",
        ),
        "impact_time_us": _contract_field(
            (float(input_payload["trigger_time"]) - float(input_payload["sample_time"])) * 1000000.0,
            "us",
            "XMC_TRIGGER",
            "MEASURED",
            "VALID",
            "SZ club-to-ball transition is unavailable; hardware trigger fallback is used.",
        ),
        "smash_factor": _contract_field(
            None,
            "ratio",
            "SZ_DERIVED",
            "DERIVED_MEASUREMENT",
            "INSUFFICIENT_DATA",
            "Smash factor is absent because a valid club speed is unavailable.",
        ),
        "spin_rpm": _contract_field(
            None,
            "rpm",
            "OPS243_IQ",
            "DERIVED_MEASUREMENT",
            "REJECTED",
            "Experimental multitaper spin is report evidence only; V1 detect_spin() is not accepted here.",
        ),
        "launch_angle_deg": _contract_field(
            None, "deg", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated launch model in V1."
        ),
        "horizontal_launch_deg": _contract_field(
            None, "deg", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated horizontal model in V1."
        ),
        "horizontal_launch_direction_deg": _contract_field(
            None, "deg", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated direction model in V1."
        ),
        "spin_axis_deg": _contract_field(
            None, "deg", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated spin-axis model in V1."
        ),
        "carry_yards": _contract_field(
            None, "yards", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated carry model in V1."
        ),
        "total_yards": _contract_field(
            None, "yards", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated total model in V1."
        ),
        "apex_yards": _contract_field(
            None, "yards", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated apex model in V1."
        ),
        "flight_time_s": _contract_field(
            None, "s", "NONE", "UNAVAILABLE", "UNAVAILABLE", "No accepted estimated flight model in V1."
        ),
    }
    # Keep the current IQ result visible as evidence, but never silently fuse it into
    # the owning SZ product field.
    _require(processed.get("status") in ("processed", "no_processed_capture"),
             "processed capture has an unsupported status")
    return fields


def _build_shot_report(
    golden_root: Path,
    manifest_entry: dict[str, Any],
    manifest_provenance: dict[str, Any],
) -> dict[str, Any]:
    shot_id = manifest_entry["shot_id"]
    shot_dir = golden_root / shot_id
    for filename in REQUIRED_CORPUS_FILES:
        _require((shot_dir / filename).is_file(), f"{shot_id}: missing {filename}")
    artifacts = manifest_entry.get("artifacts", {})
    for filename in ("input.json", "output.json", "stages.json", "sz.jsonl"):
        _require(_sha256_file(shot_dir / filename) == artifacts.get(filename),
                 f"{shot_id}/{filename}: immutable artifact hash mismatch")
    _require(_sha256_file(shot_dir / "record.json") == manifest_entry.get("record_sha256"),
             f"{shot_id}/record.json: immutable artifact hash mismatch")

    input_payload = load_shot_input(shot_dir)
    rows = load_sz_records(shot_dir)
    stages = _load_json_object(shot_dir / "stages.json", f"{shot_id}/stages.json")
    output = _load_json_object(shot_dir / "output.json", f"{shot_id}/output.json")
    record = _load_json_object(shot_dir / "record.json", f"{shot_id}/record.json")
    _validate_artifact_envelope(stages, f"{shot_id}/stages.json", shot_id)
    _validate_artifact_envelope(output, f"{shot_id}/output.json", shot_id)
    _validate_artifact_envelope(record, f"{shot_id}/record.json", shot_id)

    header = rows[0]["payload"]
    direction = str(header.get("trigger_direction", "unknown"))
    sz_candidates = _flatten_sz_records(rows, direction)
    _require(sz_candidates, f"{shot_id}: SZ candidate stream is empty")
    sz_peak = copy.deepcopy(_ranked_peaks(sz_candidates, "speed_mph", limit=1)[0])
    object_summaries = _object_summaries(header.get("metadata", []))

    intermediate = stages["intermediate"]
    standard = _summarize_fft_stage(intermediate["standard_fft"])
    overlapping = _summarize_fft_stage(intermediate["overlapping_fft"])
    processed = copy.deepcopy(intermediate["processed_capture"])
    quality = copy.deepcopy(input_payload["iq_quality"])
    validity = copy.deepcopy(input_payload["validity"])
    trigger_offset_ms = (float(input_payload["trigger_time"]) - float(input_payload["sample_time"])) * 1000.0
    header_trigger_offset_ms = (float(header["trigger_time"]) - float(header["sample_time"])) * 1000.0

    source_hashes = copy.deepcopy(record.get("source_hashes", {}))
    artifact_paths = {
        filename: f"{REPORT_ARTIFACT_ROOT}/{shot_id}/{filename}"
        for filename in REQUIRED_CORPUS_FILES
    }
    shot_provenance = copy.deepcopy(input_payload["provenance"])
    source = {
        "archive_member": manifest_entry["source_member"],
        "archive_sha256": manifest_entry["archive_sha256"],
        "artifact_paths": artifact_paths,
        "artifact_sha256": {
            **copy.deepcopy(artifacts),
            "record.json": manifest_entry["record_sha256"],
        },
        "source_hashes": source_hashes,
        "source_format": input_payload["source"].get("source_format"),
    }
    iq_selection = {
        "ball": _evidence_value(
            processed.get("ball_speed_mph"),
            "mph",
            "OPS243_IQ",
            "OpenFlight process_capture ball candidate/selection.",
        ),
        "club": _evidence_value(
            processed.get("club_speed_mph"),
            "mph",
            "OPS243_IQ",
            processed.get("impact", {}).get("reason")
            if processed.get("impact")
            else "No OpenFlight club candidate.",
        ),
        "impact": copy.deepcopy(processed.get("impact")),
        "spin": copy.deepcopy(processed.get("spin")),
    }
    sz_selection = {
        "ball": {
            "present": False,
            "reason": "SZ records expose speed/magnitude candidates but no ball identity.",
            "candidate_peaks": copy.deepcopy(_ranked_peaks(sz_candidates, "speed_mph")),
        },
        "club": {
            "present": False,
            "reason": "SZ records expose speed/magnitude candidates but no club identity.",
            "candidate_peaks": copy.deepcopy(_ranked_peaks(sz_candidates, "speed_mph")),
        },
        "impact": {
            "present": False,
            "reason": "SZ normalized records contain no club-to-ball transition marker.",
            "fallback": "XMC_TRIGGER",
        },
    }

    discrepancies = [
        _comparison(
            "capture_sample_time_s",
            "s",
            float(input_payload["sample_time"]),
            float(header["sample_time"]),
            True,
            "Input and SZ header sample times describe the same capture.",
        ),
        _comparison(
            "capture_trigger_time_s",
            "s",
            float(input_payload["trigger_time"]),
            float(header["trigger_time"]),
            True,
            "Input and SZ header trigger times describe the same capture.",
        ),
        _comparison(
            "trigger_offset_ms",
            "ms",
            trigger_offset_ms,
            header_trigger_offset_ms,
            True,
            "Capture-relative trigger offsets are directly comparable.",
        ),
        _comparison(
            "speed_peak_mph",
            "mph",
            processed.get("ball_speed_mph"),
            abs(float(sz_peak["speed_mph"])),
            False,
            "SZ raw peak and IQ ball candidate have no established same-object identity; delta is diagnostic only.",
        ),
        _comparison(
            "ball_speed_mph",
            "mph",
            processed.get("ball_speed_mph"),
            None,
            False,
            "SZ candidates have no defensible ball identity.",
        ),
        _comparison(
            "club_speed_mph",
            "mph",
            processed.get("club_speed_mph"),
            None,
            False,
            "SZ candidates have no defensible club identity.",
        ),
        _comparison(
            "ball_timestamp_ms",
            "ms",
            processed.get("ball_timestamp_ms"),
            sz_peak["time_offset_ms"],
            False,
            "SZ raw peak and IQ ball candidate have no established same-object identity; delta is diagnostic only.",
        ),
        _comparison(
            "impact_time_ms",
            "ms",
            processed.get("impact", {}).get("timestamp_ms") if processed.get("impact") else None,
            header_trigger_offset_ms,
            False,
            "IQ impact candidate and SZ hardware trigger are different event definitions.",
        ),
        _discrete_comparison(
            "direction_sign",
            standard["direction_summary"]["directions"] + standard["direction_summary"]["signs"],
            [direction, sz_peak["sign"]],
            "SZ outbound wire values are negative while IQ outbound speeds are positive.",
        ),
        _comparison(
            "spin_rpm",
            "rpm",
            processed.get("spin", {}).get("spin_rpm") if processed.get("spin") else None,
            None,
            False,
            "SZ board speed/magnitude records have no spin counterpart; IQ multitaper spin remains evidence only.",
        ),
    ]

    report_shot = {
        "shot_id": shot_id,
        "provenance": shot_provenance,
        "source": source,
        "validity": validity,
        "iq_quality": quality,
        "timing": {
            "sample_time_s": float(input_payload["sample_time"]),
            "trigger_time_s": float(input_payload["trigger_time"]),
            "trigger_offset_ms": trigger_offset_ms,
            "sample_count": int(input_payload["sample_count"]),
        },
        "stages": {
            "iq": {
                "validity": copy.deepcopy(validity),
                "quality": copy.deepcopy(quality),
                "standard_fft": standard,
                "overlapping_fft": overlapping,
                "processed_capture": processed,
                "selection_evidence": iq_selection,
            },
        },
        "sz": {
            "validity": copy.deepcopy(validity),
            "record_count": int(header["record_count"]),
            "point_count": int(stages["sz"]["point_count"]),
            "unit": header.get("unit", stages["sz"].get("unit", "mph")),
            "header": {
                "sample_time_s": float(header["sample_time"]),
                "trigger_time_s": float(header["trigger_time"]),
                "trigger_offset_ms": header_trigger_offset_ms,
                "trigger_direction": direction,
                "trigger_magnitude_threshold": header.get("trigger_magnitude_threshold"),
                "trigger_velocity_threshold_mph": header.get("trigger_velocity_threshold_mph"),
                "processing_enabled": header.get("processing_enabled"),
                "iq_quality": copy.deepcopy(header.get("iq_quality")),
            },
            "candidates": sz_candidates,
            "candidate_peaks": _ranked_peaks(sz_candidates, "speed_mph"),
            "direction_summary": _direction_summary(sz_candidates),
            "metadata": copy.deepcopy(header.get("metadata", [])),
            "object_summaries": object_summaries,
            "observed_peak": sz_peak,
            "selection_evidence": sz_selection,
            "derived_values": {
                "peak_speed_mph": _evidence_value(
                    abs(float(sz_peak["speed_mph"])),
                    "mph",
                    "OPS243_SZ",
                    "Maximum absolute speed candidate; not labeled ball or club.",
                ),
                "peak_magnitude": _evidence_value(
                    sz_peak["magnitude"],
                    "board_units",
                    "OPS243_SZ",
                    "Magnitude paired with the maximum absolute speed candidate.",
                ),
            },
        },
        "selection_evidence": {
            "iq": iq_selection,
            "sz": sz_selection,
        },
        "reference_output": copy.deepcopy(output["result"]),
        "final_reference_output": copy.deepcopy(output["result"]),
        "reference_validity": copy.deepcopy(output["validity"]),
        "result": _result_contract(input_payload, processed),
        "discrepancies": discrepancies,
        "notes": [
            "Numeric oracle outputs are preserved even when clipped; product validity follows the V1 contract.",
            "No SZ/IQ averaging or runtime fallback is implied by this comparison report.",
        ],
    }
    _finite_tree(report_shot, shot_id)
    return report_shot


def build_comparison_report(golden_root: Path) -> dict[str, Any]:
    """Build a deterministic six-shot SZ-vs-IQ report from immutable goldens."""
    golden_root = Path(golden_root)
    manifest = _load_json_object(golden_root / "manifest.json", "golden manifest")
    _require(manifest.get("schema_version") == "ops243-reference-v1", "golden manifest schema mismatch")
    manifest_shots = manifest.get("shots")
    _require(isinstance(manifest_shots, list), "golden manifest shots are missing")
    _require(tuple(item.get("shot_id") for item in manifest_shots) == EXPECTED_SHOT_IDS,
             "golden manifest shots are not in expected order")
    manifest_provenance = copy.deepcopy(manifest["provenance"])
    _validate_full_provenance(manifest_provenance, "golden manifest")
    shots = [
        _build_shot_report(golden_root, item, manifest_provenance)
        for item in manifest_shots
    ]
    report = {
        "schema_version": COMPARISON_REPORT_SCHEMA_VERSION,
        "report_generator": {
            "name": "tools/reference/compare_sz_iq.py",
            "version": COMPARISON_REPORT_GENERATOR_VERSION,
            "mode": "deterministic-six-shot-report",
        },
        "artifact_root": REPORT_ARTIFACT_ROOT,
        "provenance": manifest_provenance,
        "manifest": {
            "path": f"{REPORT_ARTIFACT_ROOT}/manifest.json",
            "sha256": _sha256_file(golden_root / "manifest.json"),
        },
        "parity_tolerance": copy.deepcopy(PARITY_TOLERANCE),
        "reference_parity_note": "Reference parity is deterministic source parity, not ground-truth accuracy.",
        "shots": shots,
    }
    validate_comparison_report(report)
    return report


def write_comparison_report(golden_root: Path, output_path: Path) -> dict[str, Any]:
    """Generate and write a stable report, returning the validated object."""
    report = build_comparison_report(golden_root)
    output_path = Path(output_path)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(
        json.dumps(report, indent=2, sort_keys=True, allow_nan=False) + "\n",
        encoding="utf-8",
    )
    return report


# Descriptive aliases keep the report-generation API discoverable without
# changing the established two-corpus comparison entry points.
generate_comparison_report = build_comparison_report
generate_report = write_comparison_report


def _validate_result_field(field: Any, label: str) -> None:
    _require(isinstance(field, dict), f"{label}: result field must be an object")
    for key in ("present", "unit", "source", "kind", "validity", "reason"):
        _require(key in field, f"{label}: result field missing {key}")
    _require(isinstance(field["present"], bool), f"{label}: present must be boolean")
    _require(isinstance(field["unit"], str) and field["unit"], f"{label}: unit is missing")
    _require(field["source"] in ALLOWED_RESULT_SOURCES, f"{label}: invalid source")
    _require(field["kind"] in ALLOWED_RESULT_KINDS, f"{label}: invalid kind")
    _require(field["validity"] in ALLOWED_RESULT_VALIDITIES, f"{label}: invalid validity")
    _require(isinstance(field["reason"], str) and field["reason"], f"{label}: reason is missing")
    if field["present"]:
        _require("value" in field, f"{label}: present result has no value")
        value = field["value"]
        _require(isinstance(value, (int, float)) and not isinstance(value, bool)
                 and math.isfinite(float(value)), f"{label}: result value is not finite")
    else:
        _require("value" not in field, f"{label}: absent result cannot encode a numeric value")
        _require(field["validity"] != "VALID", f"{label}: absent result cannot be valid")
    if "confidence" in field:
        confidence = field["confidence"]
        _require(isinstance(confidence, (int, float)) and math.isfinite(float(confidence))
                 and 0.0 <= float(confidence) <= 1.0,
                 f"{label}: confidence is not finite in [0,1]")


def _validate_report_fft_stage(stage: Any, label: str) -> None:
    _require(isinstance(stage, dict), f"{label}: stage is missing")
    for key in ("sample_rate_hz", "reading_count", "candidates", "candidate_peaks", "direction_summary"):
        _require(key in stage, f"{label}: stage missing {key}")
    _require(isinstance(stage["sample_rate_hz"], (int, float))
             and math.isfinite(float(stage["sample_rate_hz"]))
             and float(stage["sample_rate_hz"]) > 0,
             f"{label}: sample rate is invalid")
    _require(stage["reading_count"] == len(stage["candidates"]), f"{label}: candidate count mismatch")
    _require(stage["candidates"], f"{label}: candidates are empty")
    for index, candidate in enumerate(stage["candidates"]):
        _require(isinstance(candidate, dict), f"{label}[{index}]: candidate is not an object")
        for key in ("speed_mph", "magnitude", "timestamp_ms"):
            value = candidate.get(key)
            _require(isinstance(value, (int, float)) and math.isfinite(float(value)),
                     f"{label}[{index}]: {key} is not finite")
        _require(isinstance(candidate.get("direction"), str), f"{label}[{index}]: direction missing")
        _require(candidate.get("sign") in {"positive", "negative", "zero"},
                 f"{label}[{index}]: sign missing")
    _require(isinstance(stage["candidate_peaks"], list) and stage["candidate_peaks"],
             f"{label}: candidate peaks are empty")


def validate_comparison_report(report: dict[str, Any]) -> None:
    """Validate report schema, provenance, finite values, and explicit missing states."""
    _require(isinstance(report, dict), "comparison report must be an object")
    _require(report.get("schema_version") == COMPARISON_REPORT_SCHEMA_VERSION,
             "comparison report schema mismatch")
    _finite_tree(report, "comparison report")
    _require(isinstance(report.get("provenance"), dict), "comparison report provenance is missing")
    _validate_full_provenance(report["provenance"], "comparison report")
    _require(isinstance(report.get("shots"), list), "comparison report shots are missing")
    _require(
        tuple(shot.get("shot_id") if isinstance(shot, dict) else None for shot in report["shots"])
        == EXPECTED_SHOT_IDS,
        "comparison report shots must contain all six shots in order",
    )
    _require(report.get("artifact_root") == REPORT_ARTIFACT_ROOT,
             "comparison report artifact root is not reproducible")
    for index, shot in enumerate(report["shots"]):
        label = f"comparison report/{EXPECTED_SHOT_IDS[index]}"
        _require(isinstance(shot, dict), f"{label}: shot is not an object")
        for key in (
            "provenance",
            "source",
            "validity",
            "iq_quality",
            "timing",
            "stages",
            "sz",
            "reference_output",
            "result",
            "discrepancies",
        ):
            _require(key in shot, f"{label}: missing {key}")
        _validate_full_provenance(shot["provenance"], label)
        _validate_validity(shot["validity"], label)
        _require(isinstance(shot["timing"], dict), f"{label}: timing missing")
        for key in ("sample_time_s", "trigger_time_s", "trigger_offset_ms"):
            value = shot["timing"].get(key)
            _require(isinstance(value, (int, float)) and math.isfinite(float(value)),
                     f"{label}: timing {key} is not finite")
        iq_stages = shot["stages"].get("iq")
        _require(isinstance(iq_stages, dict), f"{label}: IQ stages missing")
        for stage_name in ("standard_fft", "overlapping_fft"):
            _validate_report_fft_stage(iq_stages.get(stage_name), f"{label}/{stage_name}")
        _require(isinstance(iq_stages.get("processed_capture"), dict),
                 f"{label}: processed capture missing")
        sz = shot["sz"]
        _require(isinstance(sz, dict), f"{label}: SZ evidence missing")
        for key in ("record_count", "point_count", "candidates", "candidate_peaks", "observed_peak", "selection_evidence"):
            _require(key in sz, f"{label}: SZ evidence missing {key}")
        _require(sz["record_count"] == EXPECTED_SZ_RECORD_COUNTS[index],
                 f"{label}: unexpected SZ record count")
        _require(isinstance(sz["candidates"], list) and sz["candidates"],
                 f"{label}: SZ candidates are empty")
        for candidate_index, candidate in enumerate(sz["candidates"]):
            _require(isinstance(candidate, dict), f"{label}/sz/{candidate_index}: candidate is not an object")
            for key in ("speed_mph", "magnitude", "time_s", "time_offset_ms"):
                value = candidate.get(key)
                _require(isinstance(value, (int, float)) and math.isfinite(float(value)),
                         f"{label}/sz/{candidate_index}: {key} is not finite")
            _require(candidate.get("sign") in {"positive", "negative", "zero"},
                     f"{label}/sz/{candidate_index}: sign missing")
        _require(isinstance(shot["discrepancies"], list) and shot["discrepancies"],
                 f"{label}: discrepancies are missing")
        for discrepancy_index, discrepancy in enumerate(shot["discrepancies"]):
            dlabel = f"{label}/discrepancies/{discrepancy_index}"
            _require(isinstance(discrepancy, dict), f"{dlabel}: discrepancy is not an object")
            for key in (
                "metric",
                "comparable",
                "reason",
                "absolute_difference",
                "relative_difference",
                "diagnostic_absolute_difference",
                "diagnostic_relative_difference",
            ):
                _require(key in discrepancy, f"{dlabel}: discrepancy missing {key}")
            _require(isinstance(discrepancy["comparable"], bool), f"{dlabel}: comparable must be boolean")
            _require(isinstance(discrepancy["reason"], str) and discrepancy["reason"],
                     f"{dlabel}: discrepancy reason missing")
            for key in ("diagnostic_absolute_difference", "diagnostic_relative_difference"):
                value = discrepancy[key]
                _require(value is None or (isinstance(value, (int, float)) and math.isfinite(float(value))),
                         f"{dlabel}: diagnostic {key} is not finite")
            if discrepancy["comparable"] and discrepancy.get("unit") != "enum":
                for key in ("absolute_difference", "relative_difference"):
                    value = discrepancy[key]
                    _require(isinstance(value, (int, float)) and math.isfinite(float(value)),
                             f"{dlabel}: comparable {key} is not finite")
            elif discrepancy["comparable"]:
                _require(discrepancy["absolute_difference"] is None
                         and discrepancy["relative_difference"] is None,
                         f"{dlabel}: discrete discrepancy cannot have numeric deltas")
            else:
                _require(discrepancy["absolute_difference"] is None
                         and discrepancy["relative_difference"] is None,
                         f"{dlabel}: incomparable discrepancy must be explicit null")
        result = shot["result"]
        _require(isinstance(result, dict), f"{label}: result contract missing")
        for field_name in (
            "ball_speed_mph",
            "club_speed_mph",
            "impact_time_us",
            "smash_factor",
            "spin_rpm",
            "launch_angle_deg",
            "horizontal_launch_deg",
            "horizontal_launch_direction_deg",
            "spin_axis_deg",
            "carry_yards",
            "total_yards",
            "apex_yards",
            "flight_time_s",
        ):
            _validate_result_field(result.get(field_name), f"{label}/result/{field_name}")
        if shot["validity"].get("clipped"):
            for field_name in ("ball_speed_mph", "club_speed_mph", "smash_factor", "spin_rpm"):
                field = result[field_name]
                _require(field["validity"] != "VALID",
                         f"{label}/result/{field_name}: clipped input cannot be valid")


def _load_json_object(path: Path, label: str) -> dict[str, Any]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise CorpusValidationError(f"{label}: invalid JSON") from error
    _require(isinstance(payload, dict), f"{label}: expected object")
    return payload


def _validate_artifact_envelope(payload: dict[str, Any], label: str, shot_id: str) -> None:
    _require(payload.get("shot_id") == shot_id, f"{label}: shot_id mismatch")
    _validate_explicit_identity(payload, label)
    _validate_full_provenance(payload.get("provenance"), label)
    _validate_validity(payload.get("validity"), label)
    if "intermediate" in payload:
        _validate_numeric_stages(payload, label)


def _validate_corpus_root(root: Path, label: str) -> list[str]:
    _require(root.exists() and root.is_dir(), f"{label} corpus root does not exist: {root}")
    shot_ids = sorted(path.name for path in root.glob("shot-*") if path.is_dir())
    _require(tuple(shot_ids) == EXPECTED_SHOT_IDS,
             f"{label} corpus must contain {EXPECTED_SHOT_IDS}, got {tuple(shot_ids)}")
    for shot_id in shot_ids:
        shot_dir = root / shot_id
        for filename in REQUIRED_CORPUS_FILES:
            _require((shot_dir / filename).is_file(), f"{label}/{shot_id}: missing {filename}")
        load_shot_input(shot_dir)
        sz_records = load_sz_records(shot_dir)
        _require(sz_records, f"{label}/{shot_id}: empty sz.jsonl")
        for filename in ("stages.json", "output.json", "record.json"):
            payload = _load_json_object(shot_dir / filename, f"{label}/{shot_id}/{filename}")
            _validate_artifact_envelope(payload, f"{label}/{shot_id}/{filename}", shot_id)
    return shot_ids


def compare_shot(expected_dir: Path, actual_dir: Path) -> dict[str, Any]:
    """Compare normalized IQ and SZ data for one shot directory."""
    expected_input = load_shot_input(expected_dir)
    actual_input = load_shot_input(actual_dir)
    expected_sz = load_sz_records(expected_dir)
    actual_sz = load_sz_records(actual_dir)
    differences: list[dict[str, Any]] = []
    _difference("input.json", expected_input, actual_input, differences)
    _difference("sz.jsonl", expected_sz, actual_sz, differences)
    return {
        "shot_id": expected_input.get("shot_id"),
        "match": not differences,
        "differences": differences,
    }


def compare_corpus(expected_root: Path, actual_root: Path) -> dict[str, Any]:
    """Compare all shot input/SZ artifacts in two corpus roots."""
    expected_shots = _validate_corpus_root(expected_root, "expected")
    actual_shots = _validate_corpus_root(actual_root, "actual")
    differences: list[dict[str, Any]] = []
    for shot_id in sorted(set(expected_shots) | set(actual_shots)):
        if shot_id not in expected_shots or shot_id not in actual_shots:
            differences.append({"path": shot_id, "expected": shot_id in expected_shots,
                                "actual": shot_id in actual_shots})
            continue
        report = compare_shot(expected_root / shot_id, actual_root / shot_id)
        differences.extend({"path": f"{shot_id}/{item['path']}",
                            "expected": item["expected"], "actual": item["actual"]}
                           for item in report["differences"])
    return {"match": not differences, "differences": differences}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("expected", type=Path, nargs="?")
    parser.add_argument("actual", type=Path, nargs="?")
    parser.add_argument(
        "--generate-report",
        "--report",
        dest="report_output",
        type=Path,
        help="write the deterministic six-shot report instead of comparing two corpora",
    )
    parser.add_argument(
        "--golden-root",
        type=Path,
        help="golden corpus root for --generate-report (defaults to repository-root testdata/golden)",
    )
    args = parser.parse_args(argv)
    if args.report_output is not None:
        default_root = Path(__file__).resolve().parents[2] / "testdata" / "golden"
        golden_root = args.golden_root or (
            args.expected if args.expected is not None and args.actual is None else default_root
        )
        try:
            report = write_comparison_report(golden_root, args.report_output)
        except (CorpusValidationError, OSError) as error:
            print(json.dumps({"report": False, "error": str(error)}, sort_keys=True))
            return 2
        print(json.dumps({
            "report": True,
            "schema_version": report["schema_version"],
            "shots": [shot["shot_id"] for shot in report["shots"]],
            "output": str(args.report_output),
        }, sort_keys=True))
        return 0
    if args.expected is None or args.actual is None:
        parser.error("expected and actual corpus roots are required unless --generate-report is used")
    try:
        report = compare_corpus(args.expected, args.actual)
    except CorpusValidationError as error:
        print(json.dumps({"match": False, "error": str(error)}, sort_keys=True))
        return 2
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0 if report["match"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
