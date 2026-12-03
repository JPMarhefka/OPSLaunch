#!/usr/bin/env python3
"""Generate the bounded C golden fixture directly from the Task 7 oracle."""

# SPDX-License-Identifier: AGPL-3.0-or-later

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any


SCHEMA_VERSION = "ops243-sz-pipeline-v1"
SHOT_IDS = tuple(f"shot-{number:02d}" for number in range(1, 7))
METRIC_NAMES = (
    "ball_speed_mph",
    "club_speed_mph",
    "impact_time_us",
    "smash_factor",
)

UNIT_ENUMS = {
    "none": "OPS_METRIC_UNIT_NONE",
    "mph": "OPS_METRIC_UNIT_MPH",
    "us": "OPS_METRIC_UNIT_US",
    "ratio": "OPS_METRIC_UNIT_RATIO",
}
SOURCE_ENUMS = {
    "NONE": "OPS_SOURCE_NONE",
    "OPS243_SZ": "OPS_SOURCE_OPS243_SZ",
    "OPS243_IQ": "OPS_SOURCE_OPS243_IQ",
    "XMC_TRIGGER": "OPS_SOURCE_XMC_TRIGGER",
    "SZ_DERIVED": "OPS_SOURCE_SZ_DERIVED",
}
KIND_ENUMS = {
    "MEASURED": "OPS_KIND_MEASURED",
    "DERIVED_MEASUREMENT": "OPS_KIND_DERIVED_MEASUREMENT",
    "ESTIMATED": "OPS_KIND_ESTIMATED",
    "UNAVAILABLE": "OPS_KIND_UNAVAILABLE",
}
VALIDITY_ENUMS = {
    "VALID": "OPS_VALIDITY_VALID",
    "CLIPPED_INPUT": "OPS_VALIDITY_CLIPPED_INPUT",
    "INVALID_INPUT": "OPS_VALIDITY_INVALID_INPUT",
    "INSUFFICIENT_DATA": "OPS_VALIDITY_INSUFFICIENT_DATA",
    "REJECTED": "OPS_VALIDITY_REJECTED",
    "OVERFLOW": "OPS_VALIDITY_OVERFLOW",
    "UNAVAILABLE": "OPS_VALIDITY_UNAVAILABLE",
}
REASON_ENUMS = {
    "none": "OPS_METRIC_REASON_NONE",
    "ball_speed_selected": "OPS_METRIC_REASON_BALL_SELECTED",
    "club_speed_selected": "OPS_METRIC_REASON_CLUB_SELECTED",
    "clipped_input": "OPS_METRIC_REASON_CLIPPED_INPUT",
    "invalid_capture": "OPS_METRIC_REASON_INVALID_CAPTURE",
    "insufficient_data": "OPS_METRIC_REASON_INSUFFICIENT_DATA",
    "no_club": "OPS_METRIC_REASON_NO_CLUB",
    "no_ball": "OPS_METRIC_REASON_NO_BALL",
    "impact_transition": "OPS_METRIC_REASON_IMPACT_TRANSITION",
    "no_club_transition_candidate": "OPS_METRIC_REASON_IMPACT_NO_CLUB",
    "impact_delta_below_threshold": "OPS_METRIC_REASON_IMPACT_DELTA",
    "trigger_fallback": "OPS_METRIC_REASON_TRIGGER_FALLBACK",
    "trigger_unavailable": "OPS_METRIC_REASON_TRIGGER_UNAVAILABLE",
    "smash_factor_derived": "OPS_METRIC_REASON_SMASH_DERIVED",
}
PATH_ENUMS = {
    "none": "OPS_CLUB_PATH_NONE",
    "magnitude_fallback": "OPS_CLUB_PATH_MAGNITUDE_FALLBACK",
    "branch_plateau": "OPS_CLUB_PATH_BRANCH_PLATEAU",
    "smooth_terminal": "OPS_CLUB_PATH_SMOOTH_TERMINAL",
    "contamination_fallback": "OPS_CLUB_PATH_CONTAMINATION_FALLBACK",
}


def _enum(mapping: dict[str, str], value: str, field: str) -> str:
    try:
        return mapping[value]
    except KeyError as error:
        raise ValueError(f"unsupported {field}: {value!r}") from error


def _number(value: Any, field: str) -> str:
    if value is None:
        return "0.0"
    number = float(value)
    if number != number or number in (float("inf"), float("-inf")):
        raise ValueError(f"non-finite {field}")
    return format(number, ".17g")


def _integer(value: Any, field: str) -> str:
    if not isinstance(value, int) or isinstance(value, bool):
        raise ValueError(f"{field} is not an integer")
    return str(value)


def _boolean(value: Any, field: str) -> str:
    if not isinstance(value, bool):
        raise ValueError(f"{field} is not boolean")
    return "true" if value else "false"


def _metric_initializer(metric: dict[str, Any], name: str) -> list[str]:
    value = metric.get("value")
    value_present = value is not None
    return [
        f"        .present = {_boolean(metric['present'], f'{name}.present')},",
        f"        .value_present = {_boolean(value_present, f'{name}.value_present')},",
        f"        .value = {_number(value, f'{name}.value')},",
        f"        .unit = {_enum(UNIT_ENUMS, metric['unit'], f'{name}.unit')},",
        f"        .source = {_enum(SOURCE_ENUMS, metric['source'], f'{name}.source')},",
        f"        .kind = {_enum(KIND_ENUMS, metric['kind'], f'{name}.kind')},",
        f"        .validity = {_enum(VALIDITY_ENUMS, metric['validity'], f'{name}.validity')},",
        f"        .reason = {_enum(REASON_ENUMS, metric['reason'], f'{name}.reason')},",
    ]


def _shot_initializer(shot: dict[str, Any]) -> list[str]:
    shot_id = shot["shot_id"]
    ball = shot["ball"]
    club = shot["club"]
    impact = shot["impact"]
    validity = shot["validity"]
    source = _enum(SOURCE_ENUMS, impact["source"], f"{shot_id}.impact.source")
    reason = _enum(REASON_ENUMS, impact["reason"], f"{shot_id}.impact.reason")
    path = _enum(PATH_ENUMS, club["path"], f"{shot_id}.club.path")
    impact_present = impact["timestamp_us"] is not None
    transition = impact["source"] == "OPS243_SZ"
    lines = [
        "    {",
        f'        .shot_id = "{shot_id}",',
        f"        .record_count = {_integer(shot['input']['record_count'], f'{shot_id}.record_count')}u,",
        f"        .candidate_count = {_integer(shot['input']['normalized_candidate_count'], f'{shot_id}.candidate_count')}u,",
        f"        .ignored_direction_count = {_integer(shot['input']['ignored_direction_count'], f'{shot_id}.ignored_direction_count')}u,",
        f"        .ignored_zero_count = {_integer(shot['input']['ignored_zero_count'], f'{shot_id}.ignored_zero_count')}u,",
        f"        .ignored_nonfinite_count = {_integer(shot['input']['ignored_nonfinite_count'], f'{shot_id}.ignored_nonfinite_count')}u,",
        f"        .clipping_state = {'OPS_CLIPPING_CLIPPED' if validity['clipped'] else 'OPS_CLIPPING_CLEAN'},",
        f"        .ball_stage_present = true,",
        f"        .ball_bucket_mph = {_integer(ball['bucket_mph'], f'{shot_id}.ball.bucket_mph')},",
        f"        .ball_bucket_count = {_integer(ball['bucket_count'], f'{shot_id}.ball.bucket_count')}u,",
        f"        .ball_stage_speed_mph = {_number(ball['stage_speed_mph'], f'{shot_id}.ball.stage_speed_mph')},",
        f"        .ball_bucket_candidate_index = {_integer(ball['bucket_candidate_index'], f'{shot_id}.ball.bucket_candidate_index')}u,",
        f"        .ball_selected_candidate_index = {_integer(ball['selected_candidate_index'], f'{shot_id}.ball.selected_candidate_index')}u,",
        f"        .ball_selected_record_index = {_integer(ball['selected_record_index'], f'{shot_id}.ball.selected_record_index')}u,",
        f"        .ball_selected_peak_index = {_integer(ball['selected_peak_index'], f'{shot_id}.ball.selected_peak_index')}u,",
        f"        .ball_timestamp_candidate_index = {_integer(ball['timestamp_candidate_index'], f'{shot_id}.ball.timestamp_candidate_index')}u,",
        f"        .ball_timestamp_speed_mph = {_number(ball['timestamp_speed_mph'], f'{shot_id}.ball.timestamp_speed_mph')},",
        f"        .ball_timestamp_us = {_integer(ball['timestamp_us'], f'{shot_id}.ball.timestamp_us')}u,",
        f"        .club_stage_present = {_boolean(club['present'], f'{shot_id}.club.present')},",
        f"        .club_stage_speed_mph = {_number(club['speed_mph'], f'{shot_id}.club.speed_mph')},",
        f"        .club_stage_time_ms = {_number(club['timestamp_ms'], f'{shot_id}.club.timestamp_ms')},",
        f"        .club_path = {path},",
        f"        .impact_stage_present = {_boolean(impact_present, f'{shot_id}.impact.present')},",
        f"        .impact_transition_present = {_boolean(transition, f'{shot_id}.impact.transition')},",
        f"        .impact_source = {source},",
        f"        .impact_reason = {reason},",
        f"        .impact_stage_time_us = {_number(impact['timestamp_us'], f'{shot_id}.impact.timestamp_us')},",
    ]
    for metric_name in METRIC_NAMES:
        lines.append(f"        .{metric_name} = {{")
        lines.extend(_metric_initializer(shot["result"][metric_name], f"{shot_id}.{metric_name}"))
        lines.append("        },")
    lines.append("    },")
    return lines


def render_fixture(payload: dict[str, Any]) -> bytes:
    if payload.get("schema_version") != SCHEMA_VERSION:
        raise ValueError("oracle artifact schema mismatch")
    shots = payload.get("shots")
    if not isinstance(shots, list) or [shot.get("shot_id") for shot in shots] != list(SHOT_IDS):
        raise ValueError("oracle artifact must contain six ordered shots")
    lines = [
        "/* SPDX-License-Identifier: AGPL-3.0-or-later */",
        "/* GENERATED from testdata/reports/sz-pipeline-golden.json; do not hand edit. */",
        "",
        "#ifndef OPS_SZ_PIPELINE_GOLDEN_FIXTURE_H",
        "#define OPS_SZ_PIPELINE_GOLDEN_FIXTURE_H",
        "",
        "typedef struct {",
        "    bool present;",
        "    bool value_present;",
        "    double value;",
        "    ops_metric_unit_t unit;",
        "    ops_metric_source_t source;",
        "    ops_metric_kind_t kind;",
        "    ops_metric_validity_t validity;",
        "    ops_metric_reason_t reason;",
        "} ops_sz_golden_metric_t;",
        "",
        "typedef struct {",
        "    const char *shot_id;",
        "    uint16_t record_count;",
        "    uint16_t candidate_count;",
        "    uint16_t ignored_direction_count;",
        "    uint16_t ignored_zero_count;",
        "    uint16_t ignored_nonfinite_count;",
        "    ops_clipping_state_t clipping_state;",
        "    bool ball_stage_present;",
        "    int32_t ball_bucket_mph;",
        "    uint16_t ball_bucket_count;",
        "    double ball_stage_speed_mph;",
        "    uint16_t ball_bucket_candidate_index;",
        "    uint16_t ball_selected_candidate_index;",
        "    uint16_t ball_selected_record_index;",
        "    uint8_t ball_selected_peak_index;",
        "    uint16_t ball_timestamp_candidate_index;",
        "    double ball_timestamp_speed_mph;",
        "    uint32_t ball_timestamp_us;",
        "    bool club_stage_present;",
        "    double club_stage_speed_mph;",
        "    double club_stage_time_ms;",
        "    ops_club_path_t club_path;",
        "    bool impact_stage_present;",
        "    bool impact_transition_present;",
        "    ops_metric_source_t impact_source;",
        "    ops_metric_reason_t impact_reason;",
        "    double impact_stage_time_us;",
        "    ops_sz_golden_metric_t ball_speed_mph;",
        "    ops_sz_golden_metric_t club_speed_mph;",
        "    ops_sz_golden_metric_t impact_time_us;",
        "    ops_sz_golden_metric_t smash_factor;",
        "} ops_sz_golden_fixture_t;",
        "",
        f"#define OPS_SZ_PIPELINE_GOLDEN_FIXTURE_COUNT {len(shots)}u",
        "",
        "static const ops_sz_golden_fixture_t OPS_SZ_PIPELINE_GOLDEN_FIXTURES[OPS_SZ_PIPELINE_GOLDEN_FIXTURE_COUNT] = {",
    ]
    for shot in shots:
        lines.extend(_shot_initializer(shot))
    lines.extend(
        [
            "};",
            "",
            "#endif",
            "",
        ]
    )
    return "\n".join(lines).encode("utf-8")


def generate(artifact: Path, output: Path) -> None:
    payload = json.loads(artifact.read_text(encoding="utf-8"))
    output.write_bytes(render_fixture(payload))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args(argv)
    generate(args.artifact.resolve(), args.output.resolve())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
