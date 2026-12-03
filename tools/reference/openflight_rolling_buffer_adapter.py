#!/usr/bin/env python3
"""Expose numeric OpenFlight rolling-buffer stages for the dev-only corpus.

This adapter is intentionally small: the signal-processing implementation
remains in the verified OpenFlight source tree, while this file constructs the
canonical capture type, invokes its public processing entry points, and
serializes the numeric timelines for offline inspection.
"""

# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 OPSLaunch contributors
#
# Derived from and executed against OpenFlight Contributors' AGPL-3.0-or-later
# project.  The upstream API surface used here is:
#   src/openflight/rolling_buffer/processor.py
#   src/openflight/rolling_buffer/types.py
# The upstream project declares AGPL-3.0-or-later in pyproject.toml.

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path
from typing import Any


ADAPTER_VERSION = "openflight-rolling-buffer-adapter-v1"
ADAPTER_LICENSE = "AGPL-3.0-or-later"
UPSTREAM_SOURCE_PATHS = (
    "src/openflight/rolling_buffer/processor.py",
    "src/openflight/rolling_buffer/types.py",
)


def _sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _sha256_file(path: Path) -> str:
    return _sha256_bytes(path.read_bytes())


def _source_identity(reference_root: Path) -> dict[str, Any]:
    file_hashes = {
        relative_path: _sha256_file(reference_root / relative_path)
        for relative_path in UPSTREAM_SOURCE_PATHS
    }
    rows = [f"{relative_path} {file_hashes[relative_path]}" for relative_path in UPSTREAM_SOURCE_PATHS]
    return {
        "source_paths": list(UPSTREAM_SOURCE_PATHS),
        "source_file_sha256": file_hashes,
        "source_sha256": _sha256_bytes(("\n".join(rows) + "\n").encode("utf-8")),
    }


def _finite(value: Any, field: str) -> float:
    number = float(value)
    if not math.isfinite(number):
        raise ValueError(f"{field} is not finite")
    return number


def _reading_payload(reading: Any) -> dict[str, Any]:
    return {
        "speed_mph": _finite(reading.speed_mph, "speed_mph"),
        "magnitude": _finite(reading.magnitude, "magnitude"),
        "timestamp_ms": _finite(reading.timestamp_ms, "timestamp_ms"),
        "direction": str(reading.direction),
    }


def _timeline_payload(timeline: Any) -> dict[str, Any]:
    readings = [_reading_payload(reading) for reading in timeline.readings]
    return {
        "sample_rate_hz": _finite(timeline.sample_rate_hz, "sample_rate_hz"),
        "reading_count": len(readings),
        "speeds_mph": [reading["speed_mph"] for reading in readings],
        "magnitudes": [reading["magnitude"] for reading in readings],
        "timestamps_ms": [reading["timestamp_ms"] for reading in readings],
        "directions": [reading["direction"] for reading in readings],
        "readings": readings,
    }


def _impact_payload(impact: Any) -> dict[str, Any] | None:
    if impact is None:
        return None
    fields = (
        "timestamp_ms",
        "source",
        "reason",
        "speed_delta_mph",
        "transition_gap_ms",
        "last_club_speed_mph",
        "last_club_timestamp_ms",
        "last_club_center_ms",
        "first_ball_speed_mph",
        "first_ball_timestamp_ms",
        "first_ball_center_ms",
    )
    payload: dict[str, Any] = {}
    for field in fields:
        value = getattr(impact, field)
        payload[field] = _finite(value, field) if isinstance(value, (int, float)) else value
    return payload


def _spin_payload(spin: Any) -> dict[str, Any] | None:
    if spin is None:
        return None
    fields = (
        "spin_rpm",
        "confidence",
        "snr",
        "quality",
        "method",
        "multipath_fade_hz",
        "modulation_depth",
        "peak_freq_hz",
        "seam_cycles",
        "at_lower_rail",
        "at_upper_rail",
        "phase_method",
        "phase_rpm",
        "phase_snr",
        "phase_agreement_pct",
        "phase_confirmed",
        "rejection_reason",
    )
    payload: dict[str, Any] = {}
    for field in fields:
        value = getattr(spin, field)
        payload[field] = _finite(value, field) if isinstance(value, (int, float)) else value
    payload["candidates"] = [candidate.to_dict() for candidate in spin.candidates]
    return payload


def _processed_payload(processed: Any, standard: Any, overlapping: Any) -> dict[str, Any]:
    if processed is None:
        return {
            "status": "no_processed_capture",
            "standard_reading_count": len(standard.readings),
            "overlapping_reading_count": len(overlapping.readings),
        }
    return {
        "status": "processed",
        "standard_reading_count": len(standard.readings),
        "overlapping_reading_count": len(overlapping.readings),
        "ball_speed_mph": _finite(processed.ball_speed_mph, "ball_speed_mph"),
        "ball_timestamp_ms": _finite(processed.ball_timestamp_ms, "ball_timestamp_ms"),
        "club_speed_mph": (
            _finite(processed.club_speed_mph, "club_speed_mph")
            if processed.club_speed_mph is not None
            else None
        ),
        "club_timestamp_ms": (
            _finite(processed.club_timestamp_ms, "club_timestamp_ms")
            if processed.club_timestamp_ms is not None
            else None
        ),
        "smash_factor": (
            _finite(processed.smash_factor, "smash_factor")
            if processed.smash_factor is not None
            else None
        ),
        "impact": _impact_payload(processed.impact),
        "spin": _spin_payload(processed.spin),
    }


def _load_openflight(reference_root: Path) -> tuple[Any, Any]:
    source_root = str((reference_root / "src").resolve())
    if source_root not in sys.path:
        sys.path.insert(0, source_root)
    from openflight.rolling_buffer.processor import RollingBufferProcessor
    from openflight.rolling_buffer.types import IQCapture

    return RollingBufferProcessor, IQCapture


def _process_shot(
    hit_dir: Path,
    processor: Any,
    iq_capture_type: Any,
) -> dict[str, Any]:
    payload = json.loads((hit_dir / "input.json").read_text(encoding="utf-8"))
    capture = iq_capture_type(
        sample_time=_finite(payload["sample_time"], "sample_time"),
        trigger_time=_finite(payload["trigger_time"], "trigger_time"),
        i_samples=[int(value) for value in payload["i_samples"]],
        q_samples=[int(value) for value in payload["q_samples"]],
    )
    standard = processor.process_standard(capture)
    overlapping = processor.process_overlapping(capture)
    processed = processor.process_capture(capture)
    return {
        "shot_id": payload["shot_id"],
        "capture": {
            "sample_count": len(capture.i_samples),
            "sample_time": _finite(capture.sample_time, "sample_time"),
            "trigger_time": _finite(capture.trigger_time, "trigger_time"),
        },
        "standard_fft": _timeline_payload(standard),
        "overlapping_fft": _timeline_payload(overlapping),
        "processed_capture": _processed_payload(processed, standard, overlapping),
    }


def collect_stages(reference_root: Path, session_root: Path) -> dict[str, Any]:
    """Run OpenFlight's processor and return deterministic numeric stages."""
    processor_type, iq_capture_type = _load_openflight(reference_root)
    processor = processor_type()
    shots = {}
    for hit_dir in sorted(session_root.glob("hit-*")):
        if hit_dir.is_dir():
            shot = _process_shot(hit_dir, processor, iq_capture_type)
            shots[shot["shot_id"]] = shot
    if len(shots) != 6:
        raise ValueError(f"expected six staged shots, got {sorted(shots)}")
    adapter_identity = {
        "name": Path(__file__).name,
        "version": ADAPTER_VERSION,
        "license": ADAPTER_LICENSE,
        "adapter_sha256": _sha256_file(Path(__file__).resolve()),
        "derivation": "direct public OpenFlight RollingBufferProcessor instrumentation",
        **_source_identity(reference_root),
    }
    return {"adapter": adapter_identity, "shots": shots}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference_root", type=Path)
    parser.add_argument("session_root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args(argv)
    result = collect_stages(args.reference_root.resolve(), args.session_root.resolve())
    args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
