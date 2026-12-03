/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"
#include "sz_pipeline_golden_fixture.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static bool near(double actual, double expected) {
    double absolute = fabs(actual - expected);
    double relative = expected == 0.0 ? absolute : absolute / fabs(expected);
    return absolute <= 1.0e-5 || relative <= 5.0e-4;
}

static bool parse_array(const char *line, const char *marker, float *values, uint8_t *count) {
    const char *start = strstr(line, marker);
    if (start == NULL)
        return false;
    start = strchr(start, '[');
    if (start == NULL)
        return false;
    ++start;
    uint8_t parsed = 0u;
    while (*start != '\0' && *start != ']') {
        char *end = NULL;
        float value = strtof(start, &end);
        if (end == start || parsed >= OPS_SZ_MAX_PEAKS || !isfinite(value))
            return false;
        values[parsed++] = value;
        start = end;
        while (*start == ',' || *start == ' ')
            ++start;
    }
    *count = parsed;
    return *start == ']' && parsed > 0u;
}

static bool parse_number(const char *line, const char *marker, double *value) {
    const char *start = strstr(line, marker);
    if (start == NULL)
        return false;
    start += strlen(marker);
    char *end = NULL;
    *value = strtod(start, &end);
    return end != start && isfinite(*value);
}

static void legacy_oracle_config(ops_shot_config_t *config) {
    ops_shot_config_default(config);
    /* The six historical fixtures intentionally preserve the pre-policy
       oracle.  Corrected live mode rejects sparse captures by default. */
    config->allow_legacy_sparse_ball_selection = true;
    config->use_legacy_ball_selection = true;
}

static bool load_capture(const char *shot_id, ops_capture_t *capture) {
    char path[128];
    (void)snprintf(path, sizeof(path), "testdata/golden/%s/sz.jsonl", shot_id);
    FILE *file = fopen(path, "r");
    if (file == NULL)
        return false;
    *capture = (ops_capture_t){0};
    capture->valid = true;
    capture->clipping_known = true;
    capture->sample_time_valid = true;
    capture->trigger_time_valid = true;
    char line[32768];
    bool header = false;
    while (fgets(line, sizeof(line), file) != NULL) {
        if (strstr(line, "\"kind\":\"header\"") != NULL) {
            double sample = 0.0;
            double trigger = 0.0;
            if (!parse_number(line, "\"sample_time\":", &sample) ||
                !parse_number(line, "\"trigger_time\":", &trigger)) {
                (void)fclose(file);
                return false;
            }
            capture->sample_time_s = sample;
            capture->trigger_time_s = trigger;
            capture->clipped = strstr(line, "\"clipped\":true") != NULL;
            header = true;
            continue;
        }
        if (strstr(line, "\"kind\":\"record\"") == NULL)
            continue;
        if (capture->sz_count >= OPS_SZ_MAX_RECORDS) {
            (void)fclose(file);
            return false;
        }
        ops_sz_record_t *record = &capture->sz[capture->sz_count];
        uint8_t speed_count = 0u;
        uint8_t magnitude_count = 0u;
        double time_ms = 0.0;
        if (!parse_array(line, "\"payload\":{\"magnitude\":[", record->magnitude,
                         &magnitude_count) ||
            !parse_array(line, "\"speed\":[", record->speed, &speed_count) ||
            !parse_number(line, "\"time_offset_ms\":", &time_ms) ||
            time_ms < 0.0) {
            (void)fclose(file);
            return false;
        }
        record->speed_count = speed_count;
        record->magnitude_count = magnitude_count;
        record->unit = OPS_UNIT_MPH;
        record->time_offset_us = (uint32_t)floor(time_ms * 1000.0 + 0.5);
        capture->sz_count++;
    }
    (void)fclose(file);
    return header && capture->sz_count > 0u;
}

static void check_metric(const ops_metric_t *actual,
                         const ops_sz_golden_metric_t *expected) {
    assert(actual->present == expected->present);
    assert(actual->unit == expected->unit);
    assert(actual->source == expected->source);
    assert(actual->kind == expected->kind);
    assert(actual->validity == expected->validity);
    assert(actual->reason == expected->reason);
    if (expected->value_present) {
        assert(near(actual->value, expected->value));
    } else {
        assert(!actual->present);
        assert(actual->value == 0.0);
    }
}

static void check_shot(const ops_sz_golden_fixture_t *expected) {
    ops_capture_t capture;
    assert(load_capture(expected->shot_id, &capture));
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    ops_shot_config_t config;
    legacy_oracle_config(&config);
    assert(ops_process_sz(&capture,
                          OPS_CLUB_UNKNOWN,
                          &config,
                          &scratch,
                          &result,
                          &diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(diagnostics.records_checked == expected->record_count);
    assert(diagnostics.normalized_candidate_count == expected->candidate_count);
    assert(diagnostics.ignored_direction_count == expected->ignored_direction_count);
    assert(diagnostics.ignored_zero_count == expected->ignored_zero_count);
    assert(diagnostics.ignored_nonfinite_count == expected->ignored_nonfinite_count);
    assert(diagnostics.clipping_state == expected->clipping_state);
    assert(diagnostics.ball_stage_present == expected->ball_stage_present);
    assert(diagnostics.ball_bucket_mph == expected->ball_bucket_mph);
    assert(diagnostics.ball_bucket_count == expected->ball_bucket_count);
    assert(near(diagnostics.ball_stage_speed_mph, expected->ball_stage_speed_mph));
    assert(diagnostics.ball_bucket_candidate_index == expected->ball_bucket_candidate_index);
    assert(diagnostics.ball_selected_candidate_index == expected->ball_selected_candidate_index);
    assert(diagnostics.ball_selected_record_index == expected->ball_selected_record_index);
    assert(diagnostics.ball_selected_peak_index == expected->ball_selected_peak_index);
    assert(diagnostics.ball_timestamp_candidate_index == expected->ball_timestamp_candidate_index);
    assert(near(diagnostics.ball_timestamp_speed_mph, expected->ball_timestamp_speed_mph));
    assert(diagnostics.ball_timestamp_us == expected->ball_timestamp_us);
    assert(diagnostics.club_stage_present == expected->club_stage_present);
    assert(diagnostics.club_path == expected->club_path);
    if (expected->club_stage_present) {
        assert(near(diagnostics.club_stage_speed_mph, expected->club_stage_speed_mph));
        assert(near((double)diagnostics.club_stage_time_us / 1000.0,
                    expected->club_stage_time_ms));
    }
    assert(diagnostics.impact_stage_present == expected->impact_stage_present);
    assert(diagnostics.impact_transition_present == expected->impact_transition_present);
    assert(diagnostics.impact_source == expected->impact_source);
    assert(diagnostics.impact_reason == expected->impact_reason);
    if (expected->impact_stage_present)
        assert(near(diagnostics.impact_stage_time_us, expected->impact_stage_time_us));

    check_metric(&result.ball_speed_mph, &expected->ball_speed_mph);
    check_metric(&result.club_speed_mph, &expected->club_speed_mph);
    check_metric(&result.impact_time_us, &expected->impact_time_us);
    check_metric(&result.smash_factor, &expected->smash_factor);
}

int main(void) {
    for (size_t i = 0u; i < OPS_SZ_PIPELINE_GOLDEN_FIXTURE_COUNT; ++i)
        check_shot(&OPS_SZ_PIPELINE_GOLDEN_FIXTURES[i]);
    puts("shot processing six-shot golden tests passed");
    return 0;
}
