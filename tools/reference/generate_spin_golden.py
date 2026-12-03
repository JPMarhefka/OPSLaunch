#!/usr/bin/env python3
"""Generate deterministic stages from one actual OpenFlight ``detect_spin`` call.

This development-only adapter imports the supplied OpenFlight snapshot through
an explicit source-root path, instruments the real method with
``spin_trace_adapter``, and serializes frame locals/helper returns.  It does
not contain a second implementation of the detector and never rewrites the
preserved six-shot corpus.
"""

from __future__ import annotations

import argparse
import hashlib
import importlib
import json
import math
import sys
from pathlib import Path
from typing import Any

import numpy as np

try:
    from tools.reference import spin_trace_adapter
except ModuleNotFoundError:  # direct ``python tools/reference/...`` invocation
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
    from tools.reference import spin_trace_adapter


GENERATOR_VERSION = "ops243-spin-golden-v3"
SPIN_SAMPLE_RATE_HZ = 30_000
SPIN_FFT_SIZE = 8192
SPIN_FILTERED_CHECKPOINTS = (0, 1024, 2048, 3072)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def canonical_json_bytes(value: Any) -> bytes:
    return (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + "\n").encode(
        "utf-8"
    )


def _finite(value: Any, field: str) -> float:
    result = float(value)
    if not math.isfinite(result):
        raise ValueError(f"{field} is not finite")
    return result


def _json_value(value: Any) -> Any:
    if isinstance(value, np.ndarray):
        return [_json_value(item) for item in value.tolist()]
    if isinstance(value, np.generic):
        return _json_value(value.item())
    if isinstance(value, complex):
        return {"real": float(value.real), "imag": float(value.imag)}
    if isinstance(value, (list, tuple)):
        return [_json_value(item) for item in value]
    if isinstance(value, dict):
        return {str(key): _json_value(item) for key, item in value.items()}
    if isinstance(value, float):
        if not math.isfinite(value):
            raise ValueError("non-finite trace value")
        return value
    return value


def _array(value: Any) -> np.ndarray:
    if value is None:
        return np.asarray([], dtype=np.float64)
    return np.asarray(value, dtype=np.float64)


def _first_call(trace: spin_trace_adapter.SpinTrace, name: str) -> Any:
    records = trace.calls.get(name, [])
    return records[0]["value"] if records else None


def _helper_value(
    trace: spin_trace_adapter.SpinTrace,
    function: str,
    caller: str | None = None,
    index: int = 0,
) -> Any:
    records = trace.call_records(function, caller)
    return records[index]["value"] if index < len(records) else None


def _line_locals(trace: spin_trace_adapter.SpinTrace, line: int) -> dict[str, Any]:
    for record in reversed(trace.detect_line_locals):
        if record["line"] == line:
            return record["locals"]
    return {}


def _candidate_payload(candidate: Any) -> dict[str, Any]:
    return {
        "rank": int(candidate.rank),
        "bin": int(round(float(candidate.freq_hz) * SPIN_FFT_SIZE / SPIN_SAMPLE_RATE_HZ)),
        "rpm": _finite(candidate.rpm, "candidate_rpm"),
        "freq_hz": _finite(candidate.freq_hz, "candidate_freq_hz"),
        "relative_magnitude": _finite(
            candidate.relative_magnitude, "candidate_relative_magnitude"
        ),
        "snr": _finite(candidate.snr, "candidate_snr"),
        "at_lower_rail": bool(candidate.at_lower_rail),
        "at_upper_rail": bool(candidate.at_upper_rail),
        "expected_spin_error_pct": (
            _finite(candidate.expected_spin_error_pct, "candidate_expected_error")
            if candidate.expected_spin_error_pct is not None
            else None
        ),
        "selected": bool(candidate.selected),
    }


def _result_payload(result: Any, selected_bin: int | None) -> dict[str, Any]:
    return {
        "present": bool(result.spin_rpm > 0),
        "spin_rpm": _finite(result.spin_rpm, "spin_rpm"),
        "confidence": _finite(result.confidence, "confidence"),
        "snr": _finite(result.snr, "snr"),
        "quality": str(result.quality),
        "modulation_depth": (
            _finite(result.modulation_depth, "modulation_depth")
            if result.modulation_depth is not None
            else None
        ),
        "peak_freq_hz": (
            _finite(result.peak_freq_hz, "peak_freq_hz")
            if result.peak_freq_hz is not None
            else None
        ),
        "selected_bin": selected_bin,
        "seam_cycles": (
            _finite(result.seam_cycles, "seam_cycles")
            if result.seam_cycles is not None
            else None
        ),
        "at_lower_rail": bool(result.at_lower_rail),
        "at_upper_rail": bool(result.at_upper_rail),
        "phase_method": result.phase_method,
        "phase_rpm": result.phase_rpm,
        "phase_snr": result.phase_snr,
        "phase_agreement_pct": result.phase_agreement_pct,
        "phase_confirmed": bool(result.phase_confirmed),
        "rejection_reason": result.rejection_reason,
        "candidates": [_candidate_payload(candidate) for candidate in result.candidates],
    }


def _candidate_trace(result: Any) -> list[dict[str, Any]]:
    """Serialize candidates returned by the actual helper/result only."""

    return [_candidate_payload(candidate) for candidate in result.candidates]


def _helper_return_value(value: Any) -> Any:
    if isinstance(value, list) and value and hasattr(value[0], "to_dict"):
        return [_candidate_payload(item) for item in value]
    if isinstance(value, dict):
        return _json_value(value)
    if isinstance(value, np.ndarray):
        return _json_value(value)
    if isinstance(value, np.generic):
        return _json_value(value)
    return value


def _capture_actual_stages(
    processor: Any,
    trace: spin_trace_adapter.SpinTrace,
    result: Any,
) -> tuple[dict[str, Any], int | None]:
    """Convert captured authoritative locals/returns to canonical JSON values."""

    del processor
    locals_ = trace.detect_locals
    filtered_calls = trace.calls["sosfiltfilt"]
    filtered = np.asarray(filtered_calls[0]["value"]) if filtered_calls else np.asarray([])
    filtered_i = np.asarray(filtered.real, dtype=np.float64)
    filtered_q = np.asarray(filtered.imag, dtype=np.float64)
    sos = _first_call(trace, "butter")
    windowed = _array(locals_.get("windowed"))
    envelope = _array(locals_.get("envelope"))
    ball_envelope = _array(locals_.get("ball_envelope"))
    start_sample = int(locals_.get("spin_window_start_sample", 0))
    end_sample = int(locals_.get("spin_window_end_sample", start_sample))
    transient = int(locals_.get("transient_samples", 0))
    window_indices = (
        [0, len(windowed) // 4, len(windowed) // 2, len(windowed) - 1]
        if len(windowed)
        else [0, 0, 0, 0]
    )
    filtered_i_checkpoints = [
        float(filtered_i[index]) if index < len(filtered_i) else 0.0
        for index in SPIN_FILTERED_CHECKPOINTS
    ]
    filtered_q_checkpoints = [
        float(filtered_q[index]) if index < len(filtered_q) else 0.0
        for index in SPIN_FILTERED_CHECKPOINTS
    ]
    windowed_checkpoints = [
        float(windowed[index]) if index < len(windowed) else 0.0 for index in window_indices
    ]
    valid_freqs = _array(locals_.get("valid_freqs"))
    valid_mag = _array(locals_.get("valid_mag"))
    selected_idx_value = locals_.get("peak_idx")
    selected_idx = int(selected_idx_value) if selected_idx_value is not None else None
    selected_bin = (
        int(round(float(valid_freqs[selected_idx]) * SPIN_FFT_SIZE / SPIN_SAMPLE_RATE_HZ))
        if selected_idx is not None and selected_idx < len(valid_freqs)
        else None
    )
    polyfit = _first_call(trace, "polyfit")
    detrend_coefficients = _array(polyfit).tolist() if polyfit is not None else [0.0] * 4
    global_floor_locals = _line_locals(trace, 972)
    global_floor = float(global_floor_locals.get("noise_floor", 0.0))
    local_floor = float(locals_.get("local_floor", 0.0))
    combined_floor = float(locals_.get("noise_floor", 0.0))
    helper_records = [
        {
            "function": record["function"],
            "caller": record["caller"],
            "line": record["line"],
            "return_type": type(record["value"]).__name__,
            "value": _helper_return_value(record["value"]),
        }
        for record in trace.helper_returns
    ]
    norm = _array(locals_.get("norm"))
    norm_indices = (
        [0, len(norm) // 4, len(norm) // 2, len(norm) - 1]
        if len(norm)
        else [0, 0, 0, 0]
    )
    stages = {
        "trace": {
            "execution": "actual_detect_spin",
            "instrumentation_version": spin_trace_adapter.INSTRUMENTATION_VERSION,
            "line_map_sha256": spin_trace_adapter.LINE_MAP_SHA256,
            "helpers": helper_records,
        },
        "filter": {
            "low_normalized": float(locals_.get("low", 0.0)),
            "high_normalized": float(locals_.get("high", 0.0)),
            "sos": _json_value(sos) if sos is not None else [],
        },
        "filtered_iq": {
            "i": _json_value(filtered_i),
            "q": _json_value(filtered_q),
            "checkpoint_indices": list(SPIN_FILTERED_CHECKPOINTS),
            "i_checkpoints": filtered_i_checkpoints,
            "q_checkpoints": filtered_q_checkpoints,
        },
        "window": {
            "start_sample": start_sample,
            "end_sample": end_sample,
            "transient_samples": transient,
            "sample_count": len(ball_envelope),
            "envelope_mean": float(locals_.get("envelope_mean", 0.0)),
            "envelope_std": float(locals_.get("envelope_std", 0.0)),
            "envelope": _json_value(envelope),
            "window_checkpoint_indices": window_indices,
            "windowed_checkpoints": windowed_checkpoints,
            "windowed": _json_value(windowed),
            "signal_loss_detected": end_sample < len(envelope),
        },
        "modulation": {
            "mean": float(locals_.get("envelope_mean", 0.0)),
            "std": float(locals_.get("envelope_std", 0.0)),
            "depth": (
                _finite(result.modulation_depth, "modulation_depth")
                if result.modulation_depth is not None
                else None
            ),
            "weak": bool(locals_.get("weak_modulation", False)),
        },
        "signal_loss": {
            "start_sample": start_sample,
            "end_sample": int(_helper_value(trace, "_ball_signal_end_sample") or end_sample),
            "detected": end_sample < len(envelope),
        },
        "detrend": {"coefficients": detrend_coefficients},
        "fft": {
            "valid_bins": [
                int(round(float(freq) * SPIN_FFT_SIZE / SPIN_SAMPLE_RATE_HZ))
                for freq in valid_freqs
            ],
            "valid_frequencies_hz": _json_value(valid_freqs),
            "valid_magnitudes": _json_value(valid_mag),
            "leakage_bins": int(locals_.get("leakage", 0)),
            "selected_index": selected_idx,
            "selected_bin": selected_bin,
        },
        "noise": {
            "global_floor": global_floor,
            "local_floor": local_floor,
            "combined_floor": combined_floor,
            "snr": float(locals_.get("fft_snr", 0.0)),
        },
        "candidates": _candidate_trace(result),
        "autocorrelation": {
            "attempted": bool(norm.size),
            "peak": float(locals_.get("acorr_peak_val", 0.0)),
            "lag": (
                int(locals_["acorr_lag"]) if "acorr_lag" in locals_ else None
            ),
            "rpm": (
                _finite(locals_["acorr_rpm"], "acorr_rpm")
                if "acorr_rpm" in locals_
                else None
            ),
            "confirmed": bool(locals_.get("autocorr_confirmed", False)),
            "checkpoint_indices": norm_indices,
            "checkpoints": (
                [float(norm[index]) for index in norm_indices] if len(norm) else [0.0] * 4
            ),
        },
        "phase": {
            "attempted": bool(trace.call_records("_phase_spin_confirmation", "detect_spin")),
            "method": result.phase_method,
            "rpm": result.phase_rpm,
            "snr": result.phase_snr,
            "agreement_pct": result.phase_agreement_pct,
            "confirmed": bool(result.phase_confirmed),
        },
        "decision": {
            "present": bool(result.spin_rpm > 0),
            "quality": str(result.quality),
            "reason": result.rejection_reason,
            "selected_bin": selected_bin if result.peak_freq_hz is not None else None,
        },
    }
    return stages, selected_bin


def _load_reference(reference_root: Path) -> tuple[Any, Any, Any]:
    source_root = str((reference_root / "src").resolve())
    if source_root not in sys.path:
        sys.path.insert(0, source_root)
    processor_module = importlib.import_module("openflight.rolling_buffer.processor")
    types_module = importlib.import_module("openflight.rolling_buffer.types")
    return (
        processor_module.RollingBufferProcessor,
        types_module.IQCapture,
        processor_module,
    )


def _source_provenance(reference_root: Path) -> dict[str, Any]:
    source_paths = [
        "src/openflight/rolling_buffer/processor.py",
        "src/openflight/rolling_buffer/types.py",
        "pyproject.toml",
        "uv.lock",
    ]
    source_hashes = {path: sha256_file(reference_root / path) for path in source_paths}
    adapter_path = Path(__file__).resolve()
    instrumentation_path = Path(spin_trace_adapter.__file__).resolve()
    return {
        "generator": {"name": adapter_path.name, "version": GENERATOR_VERSION},
        "adapter_sha256": sha256_file(adapter_path),
        "instrumentation": {
            "name": instrumentation_path.name,
            "version": spin_trace_adapter.INSTRUMENTATION_VERSION,
            "sha256": sha256_file(instrumentation_path),
            "line_map": spin_trace_adapter.EXPECTED_LINE_MAP,
            "line_map_sha256": spin_trace_adapter.LINE_MAP_SHA256,
        },
        "license": "AGPL-3.0-or-later",
        "reference_root": "reference/openflight",
        "source_paths": source_paths,
        "source_file_sha256": source_hashes,
        "source_sha256": sha256_bytes(
            ("\n".join(f"{path} {source_hashes[path]}" for path in source_paths) + "\n").encode()
        ),
        "scipy": "butter(output='sos') + sosfiltfilt(padtype='odd')",
        "scipy_license": "BSD-3-Clause; development/numeric reference only",
        "scipy_implementation_adapted": False,
        "sample_rate_hz": SPIN_SAMPLE_RATE_HZ,
        "fft_size": SPIN_FFT_SIZE,
    }


def generate_corpus(
    *,
    product_root: Path,
    reference_root: Path,
    golden_root: Path,
) -> dict[str, Any]:
    processor_type, iq_capture_type, processor_module = _load_reference(reference_root)
    processor = processor_type()
    output_dir = golden_root / "spin"
    output_dir.mkdir(parents=True, exist_ok=True)
    provenance = _source_provenance(reference_root)
    cases: list[dict[str, Any]] = []
    for shot_number in range(1, 7):
        shot_id = f"shot-{shot_number:02d}"
        source_dir = product_root / "testdata" / "golden" / shot_id
        input_path = source_dir / "input.json"
        output_path = source_dir / "output.json"
        input_payload = json.loads(input_path.read_text(encoding="utf-8"))
        output_payload = json.loads(output_path.read_text(encoding="utf-8"))
        capture = iq_capture_type(
            sample_time=_finite(input_payload["sample_time"], "sample_time"),
            trigger_time=_finite(input_payload["trigger_time"], "trigger_time"),
            i_samples=[int(value) for value in input_payload["i_samples"]],
            q_samples=[int(value) for value in input_payload["q_samples"]],
        )
        ball_speed = _finite(output_payload["result"]["ball_speed_mph"], "ball_speed_mph")
        ball_timestamp = _finite(
            output_payload["result"]["ball_timestamp_ms"], "ball_timestamp_ms"
        )
        result, trace = spin_trace_adapter.run_actual_detect_spin(
            processor,
            processor_module,
            capture,
            ball_speed,
            ball_timestamp,
        )
        stages, selected_bin = _capture_actual_stages(processor, trace, result)
        result_payload = _result_payload(
            result, selected_bin if result.peak_freq_hz is not None else None
        )
        payload = {
            "schema_version": "ops243-spin-golden-v2",
            "shot_id": shot_id,
            "source": {
                "input_path": f"testdata/golden/{shot_id}/input.json",
                "input_sha256": sha256_file(input_path),
                "output_path": f"testdata/golden/{shot_id}/output.json",
                "output_sha256": sha256_file(output_path),
                "sample_count": len(capture.i_samples),
                "ball_speed_mph": ball_speed,
                "ball_timestamp_ms": ball_timestamp,
            },
            "provenance": provenance,
            "stages": stages,
            "result": result_payload,
        }
        output_path_spin = output_dir / f"{shot_id}.json"
        output_path_spin.write_bytes(canonical_json_bytes(payload))
        cases.append(payload)

    manifest = {
        "schema_version": "ops243-spin-golden-manifest-v2",
        "generator_version": GENERATOR_VERSION,
        "provenance": provenance,
        "shots": [
            {
                "shot_id": case["shot_id"],
                "artifact": f"{case['shot_id']}.json",
                "artifact_sha256": sha256_file(output_dir / f"{case['shot_id']}.json"),
                "input_sha256": case["source"]["input_sha256"],
                "output_sha256": case["source"]["output_sha256"],
                "selected_bin": case["result"]["selected_bin"],
                "present": case["result"]["present"],
                "rejection_reason": case["result"]["rejection_reason"],
            }
            for case in cases
        ],
    }
    (output_dir / "manifest.json").write_bytes(canonical_json_bytes(manifest))
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--product-root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--reference-root", type=Path, required=True)
    parser.add_argument("--golden-root", type=Path, default=None)
    args = parser.parse_args(argv)
    product_root = args.product_root.resolve()
    golden_root = (args.golden_root or product_root / "testdata" / "golden").resolve()
    generate_corpus(
        product_root=product_root,
        reference_root=args.reference_root.resolve(),
        golden_root=golden_root,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
