#!/usr/bin/env python3
"""Generate the reproducible Task 7 SZ ball/club/impact oracle.

This is development-only tooling.  It imports only the cited OpenFlight
rolling-buffer implementation, constructs a ``SpeedTimeline`` from the
normalized outbound SZ records, and calls the signed-off private/public
stages.  The one deliberate adaptation is timestamp semantics: SZ timestamps
are already board reading times, so the OpenFlight I/Q FFT half-window center
offset is removed from the reported impact timestamp.
"""

# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 OPSLaunch contributors
#
# Derived from OpenFlight Contributors' AGPL-3.0-or-later project.  Upstream
# source paths used by this adapter:
#   src/openflight/rolling_buffer/processor.py
#   src/openflight/rolling_buffer/types.py

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path
from typing import Any


ADAPTER_VERSION = "sz-openflight-oracle-adapter-v1"
ADAPTER_LICENSE = "AGPL-3.0-or-later"
AUTHORITATIVE_ARCHIVE_SHA256 = "9aad963526607bebf4e10c85e0810d22aeabbaea98938860e30de5115f0fb09e"
OPENFLIGHT_ARCHIVE_SHA256 = "ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360"
OPENFLIGHT_COMMIT = "a00b8e48cb977faf05be513f76454bce67bdf28f"
OPENFLIGHT_SNAPSHOT = "dirty-supplied-snapshot"
UPSTREAM_SOURCE_PATHS = (
    "src/openflight/rolling_buffer/processor.py",
    "src/openflight/rolling_buffer/types.py",
)
CONSTANTS = {
    "ball_speed_match_tolerance_mph": 3.0,
    "club_ball_exclusion_mph": 1.0,
    "club_ball_match_fraction": 0.06,
    "club_ball_match_min_mph": 4.0,
    "club_ball_contamination_ratio": 0.95,
    "club_branch_history_ms": 30.0,
    "club_max_plausible_speed_mph": 150.0,
    "club_plateau_guard_ms": 4.0,
    "club_plateau_lookback_ms": 18.0,
    "club_plateau_quantile": 0.70,
    "club_terminal_quantile": 0.50,
    "club_terminal_end_ms": 1.0,
    "club_terminal_start_ms": -2.5,
    "impact_club_nearby_tolerance_mph": 5.0,
    "impact_transition_max_gap_ms": 25.0,
    "impact_transition_min_delta_mph": 15.0,
    "legacy_club_max_ratio": 0.85,
    "legacy_club_min_ratio": 0.67,
}


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def canonical_json(value: Any) -> bytes:
    return (json.dumps(value, allow_nan=False, indent=2, sort_keys=True) + "\n").encode()


def _finite(value: Any, field: str) -> float:
    number = float(value)
    if not math.isfinite(number):
        raise ValueError(f"{field} is not finite")
    return number


def _round_microseconds(milliseconds: Any) -> int:
    value = _finite(milliseconds, "time_offset_ms") * 1000.0
    if value < 0.0 or value > 0xFFFFFFFF:
        raise ValueError("time offset is outside uint32 microseconds")
    return int(math.floor(value + 0.5))


def _source_identity(reference_root: Path) -> dict[str, Any]:
    file_hashes = {
        relative: sha256_file(reference_root / relative) for relative in UPSTREAM_SOURCE_PATHS
    }
    rows = [f"{relative} {file_hashes[relative]}" for relative in UPSTREAM_SOURCE_PATHS]
    return {
        "source_paths": list(UPSTREAM_SOURCE_PATHS),
        "source_file_sha256": file_hashes,
        "source_sha256": sha256_bytes(("\n".join(rows) + "\n").encode()),
    }


def _load_openflight(reference_root: Path) -> tuple[Any, Any, Any, Any, Any]:
    source_root = str((reference_root / "src").resolve())
    if source_root not in sys.path:
        sys.path.insert(0, source_root)
    from openflight.launch_monitor import ClubType
    from openflight.rolling_buffer.processor import RollingBufferProcessor
    from openflight.rolling_buffer.types import IQCapture, SpeedReading, SpeedTimeline

    return RollingBufferProcessor, ClubType, IQCapture, SpeedReading, SpeedTimeline


def _normalized_records(path: Path) -> tuple[dict[str, Any], list[dict[str, Any]], dict[str, int], int]:
    lines = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not lines or lines[0].get("kind") != "header":
        raise ValueError(f"{path}: missing normalized header")
    header = lines[0]
    candidates: list[dict[str, Any]] = []
    ignored = {"direction": 0, "zero": 0, "nonfinite": 0}
    for record_index, row in enumerate(lines[1:]):
        payload = row["payload"]
        speeds = payload["speed"]
        magnitudes = payload["magnitude"]
        if len(speeds) != len(magnitudes) or not 1 <= len(speeds) <= 5:
            raise ValueError(f"{path}: malformed record {record_index}")
        time_us = _round_microseconds(payload["time_offset_ms"])
        for peak_index, (raw_speed, raw_magnitude) in enumerate(zip(speeds, magnitudes)):
            speed = _finite(raw_speed, "speed")
            magnitude = _finite(raw_magnitude, "magnitude")
            if speed < 0.0:
                candidates.append(
                    {
                        "speed_mph": -speed,
                        "magnitude": magnitude,
                        "time_offset_us": time_us,
                        "record_index": record_index,
                        "peak_index": peak_index,
                    }
                )
            elif speed == 0.0:
                ignored["zero"] += 1
            else:
                ignored["direction"] += 1
    return header, candidates, ignored, len(lines) - 1


def _python_bucket(value: float) -> int:
    # Python's round(float) is the required ties-to-even 1-mph bucket rule.
    return int(round(value))


def _ball_stage(processor: Any, candidates: list[dict[str, Any]], SpeedReading: Any) -> dict[str, Any]:
    readings = [
        SpeedReading(c["speed_mph"], c["magnitude"], c["time_offset_us"] / 1000.0, "outbound")
        for c in candidates
    ]
    ball_speed = _finite(processor._find_consistent_ball_speed(readings), "ball_speed_mph")
    buckets: dict[int, int] = {}
    for candidate in candidates:
        bucket = _python_bucket(candidate["speed_mph"])
        buckets[bucket] = buckets.get(bucket, 0) + 1
    repeated = [bucket for bucket, count in buckets.items() if count >= 2]
    selected_bucket = max(repeated) if repeated else _python_bucket(max(c["speed_mph"] for c in candidates))
    bucket_count = buckets[selected_bucket]
    bucket_index = next(
        index
        for index, candidate in enumerate(candidates)
        if _python_bucket(candidate["speed_mph"]) == selected_bucket
    )
    selected_index = max(
        (index for index, candidate in enumerate(candidates)
         if abs(candidate["speed_mph"] - selected_bucket) <= 2.0),
        key=lambda index: candidates[index]["speed_mph"],
    )
    matching = [
        index
        for index, candidate in enumerate(candidates)
        if abs(candidate["speed_mph"] - ball_speed) <= 3.0
    ]
    if matching:
        timestamp_index = max(matching, key=lambda index: candidates[index]["magnitude"])
    else:
        timestamp_index = min(
            range(len(candidates)),
            key=lambda index: abs(candidates[index]["speed_mph"] - ball_speed),
        )
    return {
        "bucket_mph": selected_bucket,
        "bucket_count": bucket_count,
        "bucket_candidate_index": bucket_index,
        "stage_speed_mph": ball_speed,
        "selected_candidate_index": selected_index,
        "selected_record_index": candidates[selected_index]["record_index"],
        "selected_peak_index": candidates[selected_index]["peak_index"],
        "timestamp_candidate_index": timestamp_index,
        "timestamp_speed_mph": candidates[timestamp_index]["speed_mph"],
        "timestamp_us": candidates[timestamp_index]["time_offset_us"],
    }


def _club_path(processor: Any,
               timeline: Any,
               ball_speed: float,
               ball_timestamp_ms: float,
               club_speed: float | None,
               club_timestamp_ms: float | None,
               club_type: Any,
               ClubType: Any) -> str:
    legacy_speed, legacy_timestamp = processor._find_club_speed_by_magnitude(
        timeline, ball_speed, ball_timestamp_ms, 100.0
    )
    branch: dict[float, Any] = {}
    for reading in timeline.readings:
        relative_ms = reading.timestamp_ms - ball_timestamp_ms
        if not reading.is_outbound or not -30.0 <= relative_ms <= 1.0:
            continue
        if not 0.0 < reading.speed_mph <= 150.0:
            continue
        current = branch.get(reading.timestamp_ms)
        if current is None or reading.speed_mph > current.speed_mph:
            branch[reading.timestamp_ms] = reading
    upper = sorted(branch.values(), key=lambda reading: reading.timestamp_ms)
    if len(upper) < 3:
        return "magnitude_fallback"
    if club_speed is None:
        return "magnitude_fallback"
    if club_type in {ClubType.SW, ClubType.LW}:
        terminal = [
            reading
            for reading in upper
            if -2.5 <= reading.timestamp_ms - ball_timestamp_ms <= 1.0
        ]
        terminal_pick = processor._quantile_reading(
            terminal, CONSTANTS["club_terminal_quantile"]
        )
        if terminal_pick is not None and abs(terminal_pick.speed_mph - club_speed) <= 1.0e-6:
            return "smooth_terminal"
    tolerance = max(4.0, ball_speed * 0.06)
    onset_timestamp_ms: float | None = None
    for first, second in zip(upper, upper[1:]):
        if first.timestamp_ms - ball_timestamp_ms < -10.0:
            continue
        if (abs(first.speed_mph - ball_speed) <= tolerance and
                abs(second.speed_mph - ball_speed) <= tolerance):
            onset_timestamp_ms = first.timestamp_ms
            break
    if onset_timestamp_ms is None:
        onset_timestamp_ms = ball_timestamp_ms - 3.2
    plateau = [
        reading
        for reading in upper
        if onset_timestamp_ms - 18.0
        <= reading.timestamp_ms
        <= onset_timestamp_ms - 4.0
    ]
    plateau_pick = processor._quantile_reading(
        plateau, CONSTANTS["club_plateau_quantile"]
    )
    if plateau_pick is not None:
        if plateau_pick.speed_mph > ball_speed * 0.95:
            return "contamination_fallback"
        if abs(plateau_pick.speed_mph - club_speed) <= 1.0e-6:
            return "branch_plateau"
    if legacy_speed is not None and club_timestamp_ms == legacy_timestamp:
        return "magnitude_fallback"
    return "magnitude_fallback"


def _process_shot(path: Path,
                  validity: dict[str, Any],
                  processor: Any,
                  ClubType: Any,
                  IQCapture: Any,
                  SpeedReading: Any,
                  SpeedTimeline: Any) -> dict[str, Any]:
    header, candidates, ignored, record_count = _normalized_records(path)
    readings = [
        SpeedReading(c["speed_mph"], c["magnitude"], c["time_offset_us"] / 1000.0, "outbound")
        for c in candidates
    ]
    timeline = SpeedTimeline(readings=readings, sample_rate_hz=1000.0)
    processor_instance = processor()
    ball = _ball_stage(processor_instance, candidates, SpeedReading)
    ball_timestamp_ms = ball["timestamp_us"] / 1000.0
    club_speed, club_timestamp = processor_instance.find_club_speed(
        timeline,
        ball["stage_speed_mph"],
        ball_timestamp_ms,
        club_type=ClubType.UNKNOWN,
    )
    capture = IQCapture(
        sample_time=_finite(header["payload"]["sample_time"], "sample_time"),
        trigger_time=_finite(header["payload"]["trigger_time"], "trigger_time"),
        i_samples=[],
        q_samples=[],
    )
    impact = processor_instance.estimate_impact(
        timeline,
        ball["stage_speed_mph"],
        club_speed_mph=club_speed,
        capture=capture,
    )
    impact_payload: dict[str, Any] = {
        "source": impact.source,
        "reason": impact.reason or (
            "impact_transition" if impact.source == "ops_transition" else "no_club_transition_candidate"
        ),
        "speed_delta_mph": impact.speed_delta_mph,
        "transition_gap_ms": impact.transition_gap_ms,
        "last_club_speed_mph": impact.last_club_speed_mph,
        "last_club_timestamp_ms": impact.last_club_timestamp_ms,
        "first_ball_speed_mph": impact.first_ball_speed_mph,
        "first_ball_timestamp_ms": impact.first_ball_timestamp_ms,
    }
    # Override only the I/Q-specific center offset.  Raw SZ board times are
    # already reading times, so transition impact is a record-time midpoint.
    if impact.source == "ops_transition":
        impact_payload["timestamp_us"] = (
            _finite(impact.last_club_timestamp_ms, "last_club_timestamp_ms")
            + _finite(impact.first_ball_timestamp_ms, "first_ball_timestamp_ms")
        ) * 500.0
        impact_payload["source"] = "OPS243_SZ"
        impact_payload["reason"] = "impact_transition"
    elif impact.source == "sound_trigger":
        impact_payload["timestamp_us"] = (
            capture.trigger_time - capture.sample_time
        ) * 1_000_000.0
        impact_payload["source"] = "XMC_TRIGGER"
        impact_payload["reason"] = impact.reason or "no_club_transition_candidate"
    else:
        impact_payload["timestamp_us"] = None
        impact_payload["source"] = "NONE"
        impact_payload["reason"] = "trigger_unavailable"

    clipped = bool(validity["clipped"])
    result = {
        "ball_speed_mph": {
            "present": bool(not clipped),
            "value": ball["stage_speed_mph"] if not clipped else None,
            "unit": "mph",
            "source": "OPS243_SZ",
            "kind": "DERIVED_MEASUREMENT",
            "validity": "CLIPPED_INPUT" if clipped else "VALID",
            "reason": "clipped_input" if clipped else "ball_speed_selected",
        },
        "club_speed_mph": {
            "present": bool(club_speed is not None and not clipped),
            "value": club_speed if club_speed is not None and not clipped else None,
            "unit": "mph",
            "source": "OPS243_SZ",
            "kind": "DERIVED_MEASUREMENT",
            "validity": "CLIPPED_INPUT" if clipped and club_speed is not None else (
                "VALID" if club_speed is not None else "INSUFFICIENT_DATA"
            ),
            "reason": "clipped_input" if clipped and club_speed is not None else (
                "club_speed_selected" if club_speed is not None else "no_club"
            ),
        },
        "impact_time_us": {
            "present": impact_payload["timestamp_us"] is not None,
            "value": impact_payload["timestamp_us"],
            "unit": "us",
            "source": impact_payload["source"],
            "kind": "MEASURED" if impact_payload["source"] == "XMC_TRIGGER" else (
                "DERIVED_MEASUREMENT" if impact_payload["source"] == "OPS243_SZ" else "UNAVAILABLE"
            ),
            "validity": "VALID" if impact_payload["timestamp_us"] is not None else "UNAVAILABLE",
            "reason": impact_payload["reason"],
        },
        "smash_factor": {
            "present": bool(club_speed is not None and not clipped),
            "value": (ball["stage_speed_mph"] / club_speed
                       if club_speed is not None and not clipped else None),
            "unit": "ratio",
            "source": "SZ_DERIVED",
            "kind": "DERIVED_MEASUREMENT",
            "validity": "VALID" if club_speed is not None and not clipped else (
                "CLIPPED_INPUT" if clipped and club_speed is not None else "INSUFFICIENT_DATA"
            ),
            "reason": "smash_factor_derived" if club_speed is not None and not clipped else (
                "clipped_input" if clipped and club_speed is not None else "insufficient_data"
            ),
        },
    }
    return {
        "shot_id": path.parent.name,
        "input": {
            "sz_jsonl_sha256": sha256_file(path),
            "record_count": record_count,
            "normalized_candidate_count": len(candidates),
            "ignored_direction_count": ignored["direction"],
            "ignored_zero_count": ignored["zero"],
            "ignored_nonfinite_count": ignored["nonfinite"],
        },
        "validity": validity,
        "normalized_candidates": candidates,
        "ball": ball,
        "club": {
            "present": club_speed is not None,
            "speed_mph": club_speed,
            "timestamp_ms": club_timestamp,
            "path": _club_path(
                processor_instance,
                timeline,
                ball["stage_speed_mph"],
                ball_timestamp_ms,
                club_speed,
                club_timestamp,
                ClubType.UNKNOWN,
                ClubType,
            ),
        },
        "impact": impact_payload,
        "result": result,
        "source_identity": {
            "authoritative_archive_sha256": AUTHORITATIVE_ARCHIVE_SHA256,
            "archive_sha256": OPENFLIGHT_ARCHIVE_SHA256,
            "embedded_commit": OPENFLIGHT_COMMIT,
            "snapshot": OPENFLIGHT_SNAPSHOT,
            "timestamp_semantics": "raw board reading time; no IQ FFT half-window center offset",
        },
    }


def collect_pipeline(reference_root: Path, golden_root: Path) -> dict[str, Any]:
    processor, ClubType, IQCapture, SpeedReading, SpeedTimeline = _load_openflight(reference_root)
    manifest = json.loads((golden_root / "manifest.json").read_text(encoding="utf-8"))
    validity_by_shot = {shot["shot_id"]: shot["validity"] for shot in manifest["shots"]}
    shots = []
    for number in range(1, 7):
        shot_id = f"shot-{number:02d}"
        path = golden_root / shot_id / "sz.jsonl"
        shot = _process_shot(
            path,
            validity_by_shot[shot_id],
            processor,
            ClubType,
            IQCapture,
            SpeedReading,
            SpeedTimeline,
        )
        shot["input"]["manifest_record_sha256"] = next(
            entry["record_sha256"] for entry in manifest["shots"] if entry["shot_id"] == shot_id
        )
        shot["input"]["manifest_artifacts"] = next(
            entry["artifacts"] for entry in manifest["shots"] if entry["shot_id"] == shot_id
        )
        shots.append(shot)
    adapter_identity = {
        "name": Path(__file__).name,
        "version": ADAPTER_VERSION,
        "license": ADAPTER_LICENSE,
        "adapter_sha256": sha256_file(Path(__file__).resolve()),
        "derivation": "direct OpenFlight SZ SpeedTimeline instrumentation with raw-board-time adaptation",
        **_source_identity(reference_root),
    }
    return {
        "schema_version": "ops243-sz-pipeline-v1",
        "generator": {"name": Path(__file__).name, "version": "1.0.0", "mode": "development-only"},
        "provenance": {
            "adapter": adapter_identity,
            "openflight": {
                "archive_sha256": OPENFLIGHT_ARCHIVE_SHA256,
                "embedded_commit": OPENFLIGHT_COMMIT,
                "snapshot": OPENFLIGHT_SNAPSHOT,
                "source_root": "reference/openflight",
            },
            "authoritative_session_archive_sha256": AUTHORITATIVE_ARCHIVE_SHA256,
            "source_manifest": "testdata/golden/manifest.json",
        },
        "constants": CONSTANTS,
        "shots": shots,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference-root", type=Path, required=True)
    parser.add_argument("--golden-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args(argv)
    payload = collect_pipeline(args.reference_root.resolve(), args.golden_root.resolve())
    args.output.write_bytes(canonical_json(payload))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
