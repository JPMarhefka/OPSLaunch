#!/usr/bin/env python3
"""Validate spin-golden lineage and emit its bounded C fixture."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path
from typing import Any

try:
    from tools.reference import generate_spin_golden
except ModuleNotFoundError:  # direct ``python tools/reference/...`` invocation
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
    from tools.reference import generate_spin_golden


REASONS = {
    "Ball signal too short": "OPS_SPIN_REJECT_SIGNAL_TOO_SHORT",
    "Upper-rail peak": "OPS_SPIN_REJECT_UPPER_RAIL",
    "Lower-rail peak": "OPS_SPIN_REJECT_LOWER_RAIL",
    "SNR too low": "OPS_SPIN_REJECT_SNR_TOO_LOW",
}
PHASE_METHODS = {
    None: "OPS_SPIN_PHASE_NONE",
    "phase_residual": "OPS_SPIN_PHASE_RESIDUAL",
    "instant_frequency": "OPS_SPIN_PHASE_INSTANT_FREQUENCY",
}


def _sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _reason(value: str | None) -> str:
    if value is None:
        return "OPS_SPIN_REJECT_NONE"
    for prefix, enum_name in REASONS.items():
        if value.startswith(prefix):
            return enum_name
    if value == "No clear spin signal":
        return "OPS_SPIN_REJECT_SNR_TOO_LOW"
    raise ValueError(f"unsupported golden reason: {value}")


def _c_float(value: float | None) -> str:
    number = 0.0 if value is None else float(value)
    if not math.isfinite(number):
        raise ValueError("non-finite fixture value")
    return f"{number:.17g}"


def _c_bool(value: bool) -> str:
    return "true" if value else "false"


def _array(values: list[int]) -> str:
    rows = []
    for offset in range(0, len(values), 16):
        rows.append("        " + ", ".join(str(int(v)) for v in values[offset : offset + 16]))
    return "{\n" + ",\n".join(rows) + "\n    }"


def _verify_hash(expected: str, path: Path, label: str) -> None:
    try:
        actual = _sha256(path)
    except OSError as error:
        raise ValueError(f"{label} source is unavailable: {path}") from error
    if actual != expected:
        raise ValueError(f"{label} hash mismatch: expected {expected}, got {actual}")


def default_reference_root(product_root: Path) -> Path:
    """Select the bundled OpenFlight snapshot, with the legacy sibling fallback."""

    product_root = product_root.resolve()
    bundled = product_root / "reference" / "openflight"
    if bundled.is_dir():
        return bundled
    return product_root.parent / "reference" / "openflight"


def verify_lineage(
    product_root: Path,
    *,
    reference_root: Path | None = None,
    golden_root: Path | None = None,
    corpus_root: Path | None = None,
) -> dict[str, Any]:
    """Verify artifact, corpus, authoritative-source, and adapter identities."""

    product_root = product_root.resolve()
    reference_root = (reference_root or default_reference_root(product_root)).resolve()
    golden_root = (golden_root or product_root / "testdata" / "golden").resolve()
    corpus_root = (corpus_root or product_root / "testdata" / "golden").resolve()
    manifest_path = golden_root / "spin" / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    provenance = manifest.get("provenance", {})
    expected_sources = provenance.get("source_file_sha256", {})
    if provenance.get("reference_root") != "reference/openflight":
        raise ValueError("spin manifest reference root is not canonical")
    source_lines = "\n".join(f"{path} {expected_sources[path]}" for path in provenance["source_paths"])
    expected_source_sha = hashlib.sha256((source_lines + "\n").encode()).hexdigest()
    if provenance.get("source_sha256") != expected_source_sha:
        raise ValueError("spin manifest combined source hash mismatch")
    for path, expected in expected_sources.items():
        _verify_hash(expected, reference_root / path, f"authoritative {path}")
    generator_path = product_root / "tools" / "reference" / "generate_spin_golden.py"
    instrumentation_path = product_root / "tools" / "reference" / "spin_trace_adapter.py"
    _verify_hash(provenance.get("adapter_sha256", ""), generator_path, "generator adapter")
    instrumentation = provenance.get("instrumentation", {})
    _verify_hash(instrumentation.get("sha256", ""), instrumentation_path, "trace instrumentation")
    if instrumentation.get("line_map_sha256") != generate_spin_golden.spin_trace_adapter.LINE_MAP_SHA256:
        raise ValueError("trace line-map identity mismatch")
    if instrumentation.get("line_map") != generate_spin_golden.spin_trace_adapter.EXPECTED_LINE_MAP:
        raise ValueError("trace line-map anchors mismatch")
    if provenance.get("generator", {}).get("version") != generate_spin_golden.GENERATOR_VERSION:
        raise ValueError("spin generator version mismatch")
    shots = manifest.get("shots", [])
    if len(shots) != 6:
        raise ValueError("spin manifest must contain six shots")
    for entry in shots:
        shot_id = entry["shot_id"]
        artifact_path = golden_root / "spin" / entry["artifact"]
        _verify_hash(entry["artifact_sha256"], artifact_path, f"{shot_id} artifact")
        artifact = json.loads(artifact_path.read_text(encoding="utf-8"))
        if artifact.get("provenance") != provenance:
            raise ValueError(f"{shot_id} provenance differs from manifest")
        if artifact.get("stages", {}).get("trace", {}).get("execution") != "actual_detect_spin":
            raise ValueError(f"{shot_id} was not captured from actual detect_spin")
        input_path = corpus_root / shot_id / "input.json"
        output_path = corpus_root / shot_id / "output.json"
        source = artifact.get("source", {})
        if source.get("input_path") != f"testdata/golden/{shot_id}/input.json":
            raise ValueError(f"{shot_id} input path lineage mismatch")
        if source.get("output_path") != f"testdata/golden/{shot_id}/output.json":
            raise ValueError(f"{shot_id} output path lineage mismatch")
        _verify_hash(entry["input_sha256"], input_path, f"{shot_id} input")
        _verify_hash(entry["output_sha256"], output_path, f"{shot_id} output")
        if source.get("input_sha256") != entry["input_sha256"]:
            raise ValueError(f"{shot_id} artifact input lineage mismatch")
        if source.get("output_sha256") != entry["output_sha256"]:
            raise ValueError(f"{shot_id} artifact output lineage mismatch")
        result = artifact.get("result", {})
        for field in ("selected_bin", "present", "rejection_reason"):
            if entry.get(field) != result.get(field):
                raise ValueError(f"{shot_id} manifest {field} mismatch")
    return manifest


def _candidate_initializer(candidate: dict[str, Any]) -> str:
    expected_error = candidate.get("expected_spin_error_pct")
    frequency = float(candidate.get("freq_hz", 0.0))
    bin_index = int(round(frequency * 8192.0 / 30000.0))
    return "{" + ", ".join(
        [
            str(int(candidate.get("rank", 0))),
            str(bin_index),
            _c_float(candidate.get("freq_hz")),
            _c_float(candidate.get("rpm")),
            _c_float(candidate.get("relative_magnitude")),
            _c_float(candidate.get("snr")),
            _c_float(expected_error),
            _c_bool(expected_error is not None),
            _c_bool(bool(candidate.get("at_lower_rail"))),
            _c_bool(bool(candidate.get("at_upper_rail"))),
            _c_bool(bool(candidate.get("selected"))),
        ]
    ) + "}"


def _stage_initializer(stages: dict[str, Any]) -> str:
    filtered = stages["filtered_iq"]
    window = stages["window"]
    fft = stages["fft"]
    noise = stages["noise"]
    acorr = stages["autocorrelation"]
    phase = stages["phase"]
    candidates = stages["candidates"]
    candidate_rows = [_candidate_initializer(item) for item in candidates[:5]]
    candidate_rows.extend(["{0}"] * (5 - len(candidate_rows)))
    valid_bins = [int(value) for value in fft["valid_bins"]]
    valid_freqs = [_c_float(value) for value in fft["valid_frequencies_hz"]]
    valid_magnitudes = [_c_float(value) for value in fft["valid_magnitudes"]]
    valid_bins.extend(["0u"] * (64 - len(valid_bins)))
    valid_freqs.extend(["0.0"] * (64 - len(valid_freqs)))
    valid_magnitudes.extend(["0.0"] * (64 - len(valid_magnitudes)))
    sos = stages["filter"]["sos"]
    sos_rows = [
        "{" + ", ".join(_c_float(value) for value in row) + "}"
        for row in sos
    ]
    sos_rows.extend(["{0.0, 0.0, 0.0, 0.0, 0.0, 0.0}"] * (4 - len(sos_rows)))
    return (
        "    {\n"
        f"        {_c_float(stages['filter']['low_normalized'])}, {_c_float(stages['filter']['high_normalized'])},\n"
        f"        {{{', '.join(sos_rows)}}},\n"
        f"        {{{', '.join(_c_float(value) for value in filtered['i_checkpoints'])}}},\n"
        f"        {{{', '.join(_c_float(value) for value in filtered['q_checkpoints'])}}},\n"
        f"        {{{', '.join(str(int(value)) + 'u' for value in window['window_checkpoint_indices'])}}},\n"
        f"        {{{', '.join(_c_float(value) for value in window['windowed_checkpoints'])}}},\n"
        f"        {int(window['start_sample'])}u, {int(window['end_sample'])}u, {int(window['transient_samples'])}u, {int(window['sample_count'])}u,\n"
        f"        {_c_float(window['envelope_mean'])}, {_c_float(window['envelope_std'])}, {_c_float(stages['modulation']['depth'])},\n"
        f"        {{{', '.join(_c_float(value) for value in stages['detrend']['coefficients'])}}},\n"
        f"        {_c_float(noise['global_floor'])}, {_c_float(noise['local_floor'])}, {_c_float(noise['snr'])},\n"
        f"        {len(valid_bins) - (64 - len(fft['valid_bins']))}u,\n"
        f"        {{{', '.join(str(value) for value in valid_bins)}}},\n"
        f"        {{{', '.join(valid_freqs)}}},\n"
        f"        {{{', '.join(valid_magnitudes)}}},\n"
        f"        {_c_float(acorr['peak'])}, {int(acorr['lag'] or 0)}u, {_c_float(acorr['rpm'])}, {_c_bool(acorr['confirmed'])},\n"
        f"        {_c_bool(phase['attempted'])}, {PHASE_METHODS.get(phase['method'], 'OPS_SPIN_PHASE_NONE')}, {_c_float(phase['rpm'])}, {_c_float(phase['snr'])}, {_c_float(phase['agreement_pct'])}, {_c_bool(phase['confirmed'])},\n"
        f"        {len(candidates[:5])}u, {{{', '.join(candidate_rows)}}}\n"
        "    }"
    )


def generate(product_root: Path, output: Path, reference_root: Path | None = None) -> None:
    product_root = product_root.resolve()
    verify_lineage(product_root, reference_root=reference_root)
    rows: list[str] = [
        "/* Generated by tools/reference/generate_spin_c_fixture.py. */",
        "#ifndef OPS_SPIN_PIPELINE_GOLDEN_FIXTURE_H",
        "#define OPS_SPIN_PIPELINE_GOLDEN_FIXTURE_H",
        "",
        "typedef struct {",
        "    double filter_low_normalized;",
        "    double filter_high_normalized;",
        "    double sos[4][6];",
        "    double filtered_i[OPS_SPIN_CHECKPOINT_COUNT];",
        "    double filtered_q[OPS_SPIN_CHECKPOINT_COUNT];",
        "    uint16_t window_indices[OPS_SPIN_CHECKPOINT_COUNT];",
        "    double windowed[OPS_SPIN_CHECKPOINT_COUNT];",
        "    uint16_t start_sample;",
        "    uint16_t end_sample;",
        "    uint16_t transient_samples;",
        "    uint16_t window_samples;",
        "    double envelope_mean;",
        "    double envelope_std;",
        "    double modulation_depth;",
        "    double detrend[4];",
        "    double global_floor;",
        "    double local_floor;",
        "    double snr;",
        "    uint16_t valid_bin_count;",
        "    uint16_t valid_bins[OPS_SPIN_MAX_VALID_BINS];",
        "    double valid_freqs[OPS_SPIN_MAX_VALID_BINS];",
        "    double valid_magnitudes[OPS_SPIN_MAX_VALID_BINS];",
        "    double autocorrelation_peak;",
        "    uint16_t autocorrelation_lag;",
        "    double autocorrelation_rpm;",
        "    bool autocorrelation_confirmed;",
        "    bool phase_attempted;",
        "    ops_spin_phase_method_t phase_method;",
        "    double phase_rpm;",
        "    double phase_snr;",
        "    double phase_agreement_pct;",
        "    bool phase_confirmed;",
        "    uint8_t candidate_count;",
        "    ops_spin_candidate_t candidates[OPS_SPIN_MAX_CANDIDATES];",
        "} ops_spin_golden_stage_t;",
        "",
        "typedef struct {",
        "    uint16_t i_samples[OPS_IQ_SAMPLE_COUNT];",
        "    uint16_t q_samples[OPS_IQ_SAMPLE_COUNT];",
        "    double ball_speed_mph;",
        "    double ball_timestamp_ms;",
        "    double expected_spin_rpm;",
        "    bool has_prior;",
        "    ops_spin_status_t status;",
        "    ops_spin_reject_reason_t rejection_reason;",
        "    bool present;",
        "    uint16_t selected_bin;",
        "    double spin_rpm;",
        "    ops_spin_golden_stage_t stage;",
        "} ops_spin_golden_case_t;",
        "",
    ]
    cases: list[str] = []
    for shot_number in range(1, 7):
        shot_id = f"shot-{shot_number:02d}"
        source = json.loads(
            (product_root / "testdata" / "golden" / shot_id / "input.json").read_text()
        )
        golden = json.loads(
            (product_root / "testdata" / "golden" / "spin" / f"{shot_id}.json").read_text()
        )
        result = golden["result"]
        selected_bin = "UINT16_MAX" if result["selected_bin"] is None else f"{int(result['selected_bin'])}u"
        cases.append(
            "    {\n"
            f"        {_array(source['i_samples'])},\n"
            f"        {_array(source['q_samples'])},\n"
            f"        {_c_float(golden['source']['ball_speed_mph'])},\n"
            f"        {_c_float(golden['source']['ball_timestamp_ms'])},\n"
            "        0.0,\n"
            "        false,\n"
            f"        {'OPS_SPIN_STATUS_OK' if result['present'] else 'OPS_SPIN_STATUS_REJECTED'},\n"
            f"        {_reason(result['rejection_reason'])},\n"
            f"        {_c_bool(result['present'])},\n"
            f"        {selected_bin},\n"
            f"        {_c_float(result['spin_rpm'])},\n"
            f"{_stage_initializer(golden['stages'])}\n"
            "    }"
        )
    rows.extend(
        [
            "static const size_t OPS_SPIN_GOLDEN_CASE_COUNT = 6u;",
            "static const ops_spin_golden_case_t OPS_SPIN_GOLDEN_CASES[6] = {",
            ",\n".join(cases),
            "};",
            "",
            "#endif",
            "",
        ]
    )
    output.write_text("\n".join(rows), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--product-root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--reference-root", type=Path, default=None)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    generate(args.product_root.resolve(), args.output.resolve(), args.reference_root)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
