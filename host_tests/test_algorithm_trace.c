/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#include "ops_algorithms.h"
#include "spin_pipeline_golden_fixture.h"

typedef struct {
    uint64_t now_us;
    ops_algorithm_trace_event_t events[32];
    size_t event_count;
} trace_fixture_t;

static bool parse_number(const char *line, const char *marker, double *value) {
    const char *start = strstr(line, marker);
    char *end = NULL;
    if (start == NULL)
        return false;
    start += strlen(marker);
    *value = strtod(start, &end);
    return end != start && isfinite(*value);
}

static bool parse_array(const char *line, const char *marker, float *values,
                        uint8_t *count) {
    const char *start = strstr(line, marker);
    if (start == NULL)
        return false;
    start += strlen(marker);
    *count = 0u;
    while (*start != '\0' && *start != ']') {
        char *end = NULL;
        double value = strtod(start, &end);
        if (end == start || !isfinite(value) || *count >= OPS_SZ_MAX_PEAKS)
            return false;
        values[(*count)++] = (float)value;
        start = end;
        while (*start == ',' || *start == ' ')
            ++start;
    }
    return *start == ']';
}

static bool load_golden_sz(ops_capture_t *capture) {
    FILE *file = fopen("testdata/golden/shot-01/sz.jsonl", "r");
    if (file == NULL)
        return false;
    *capture = (ops_capture_t){.valid = true};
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
            capture->sample_time_valid = true;
            capture->trigger_time_valid = true;
            capture->sample_time_s = sample;
            capture->trigger_time_s = trigger;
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
        double offset_ms = 0.0;
        if (!parse_array(line, "\"payload\":{\"magnitude\":[",
                         record->magnitude, &magnitude_count) ||
            !parse_array(line, "\"speed\":[", record->speed, &speed_count) ||
            !parse_number(line, "\"time_offset_ms\":", &offset_ms) ||
            offset_ms < 0.0 || speed_count != magnitude_count) {
            (void)fclose(file);
            return false;
        }
        record->speed_count = speed_count;
        record->magnitude_count = magnitude_count;
        record->unit = OPS_UNIT_MPH;
        record->time_offset_us = (uint32_t)floor(offset_ms * 1000.0 + 0.5);
        capture->sz_count++;
    }
    (void)fclose(file);
    return header && capture->sz_count > 0u;
}

static uint64_t fake_clock(void *context) {
    trace_fixture_t *fixture = context;
    uint64_t now = fixture->now_us;
    fixture->now_us += 10u;
    return now;
}

static uint64_t regressing_clock(void *context) {
    uint64_t *now = context;
    return (*now)--;
}

static void observe(void *context, const ops_algorithm_trace_event_t *event) {
    trace_fixture_t *fixture = context;
    assert(fixture->event_count < sizeof(fixture->events) / sizeof(fixture->events[0]));
    fixture->events[fixture->event_count++] = *event;
    fixture->now_us += 10u;
}

static void make_sz_capture(ops_capture_t *capture) {
    *capture = (ops_capture_t){0};
    capture->valid = true;
    capture->sz_count = 1u;
    capture->sz[0].unit = OPS_UNIT_MPH;
    capture->sz[0].speed_count = 1u;
    capture->sz[0].magnitude_count = 1u;
    capture->sz[0].speed[0] = -42.0f;
    capture->sz[0].magnitude[0] = 100.0f;
}

static void test_sz_trace_has_durations_counts_and_isolation(void) {
    ops_capture_t capture;
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    ops_shot_scratch_t plain_scratch;
    ops_shot_result_t plain_result;
    ops_shot_diagnostics_t plain_diagnostics;
    trace_fixture_t fixture = {0};
    ops_shot_config_t legacy_config;
    ops_shot_config_default(&legacy_config);
    /* This one-record trace is a frozen legacy-oracle check. */
    legacy_config.allow_legacy_sparse_ball_selection = true;
    legacy_config.use_legacy_ball_selection = true;
    ops_algorithm_timing_t timing;
    ops_algorithm_timing_init(&timing, 41u);
    const ops_algorithm_trace_t trace = {
        .clock = fake_clock,
        .observe = observe,
        .context = &fixture,
        .capture_id = 41u,
        .timing = &timing,
    };
    make_sz_capture(&capture);
    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, &legacy_config, &plain_scratch,
                          &plain_result, &plain_diagnostics) ==
           OPS_PROCESS_STATUS_OK);
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, &legacy_config, &scratch,
                                 &result, &diagnostics, &trace) ==
           OPS_PROCESS_STATUS_OK);
    assert(memcmp(&result, &plain_result, sizeof(result)) == 0);
    assert(memcmp(&diagnostics, &plain_diagnostics, sizeof(diagnostics)) == 0);
    assert(fixture.event_count == 5u);
    assert(fixture.events[0].type == OPS_ALGORITHM_TRACE_BEGIN);
    assert(strcmp(fixture.events[0].stage, "sz_total") == 0);
    assert(fixture.events[1].type == OPS_ALGORITHM_TRACE_STAGE);
    assert(strcmp(fixture.events[1].stage, "ball") == 0);
    assert(fixture.events[1].count == 1u);
    assert(fixture.events[1].elapsed_us > 0u);
    assert(fixture.events[4].type == OPS_ALGORITHM_TRACE_END);
    assert(fixture.events[4].status == OPS_PROCESS_STATUS_OK);
    assert(fixture.events[4].elapsed_us > 0u);
    assert(timing.version == OPS_ALGORITHM_TIMING_VERSION);
    assert(timing.capture_id == 41u);
    assert((timing.valid_mask & OPS_ALGORITHM_TIMING_SZ_TOTAL) != 0u);
    assert(timing.sz_total_us == fixture.events[4].elapsed_us);
    fixture.event_count = 0u;
    fixture.now_us = 1000u;
    trace_fixture_t second = fixture;
    ops_algorithm_timing_t second_timing;
    ops_algorithm_timing_init(&second_timing, 42u);
    const ops_algorithm_trace_t second_trace = {
        .clock = fake_clock,
        .observe = NULL,
        .context = &second,
        .capture_id = 42u,
        .timing = &second_timing,
    };
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, NULL, &scratch,
                                 &result, &diagnostics, &second_trace) ==
           OPS_PROCESS_STATUS_OK);
    assert(second.event_count == 0u);
    assert(second_timing.capture_id == 42u);
    assert((second_timing.valid_mask & OPS_ALGORITHM_TIMING_SZ_TOTAL) != 0u);
}

static void test_spin_trace_finalizes_invalid_input(void) {
    ops_capture_t capture = {0};
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    ops_spin_scratch_t plain_scratch;
    ops_spin_result_t plain_result;
    ops_spin_diagnostics_t plain_diagnostics;
    trace_fixture_t fixture = {0};
    const ops_algorithm_trace_t trace = {
        .clock = fake_clock,
        .observe = observe,
        .context = &fixture,
        .capture_id = 9u,
    };
    assert(ops_detect_spin(&capture, 40.0, 0.0, NULL, &plain_scratch,
                           &plain_result, &plain_diagnostics) ==
           OPS_SPIN_STATUS_INVALID_INPUT);
    assert(ops_detect_spin_traced(&capture, 40.0, 0.0, NULL, &scratch, &result,
                                  &diagnostics, &trace) ==
           OPS_SPIN_STATUS_INVALID_INPUT);
    assert(memcmp(&result, &plain_result, sizeof(result)) == 0);
    assert(memcmp(&diagnostics, &plain_diagnostics, sizeof(diagnostics)) == 0);
    assert(fixture.event_count == 2u);
    assert(fixture.events[0].type == OPS_ALGORITHM_TRACE_BEGIN);
    assert(fixture.events[1].type == OPS_ALGORITHM_TRACE_END);
    assert(fixture.events[1].status == OPS_SPIN_STATUS_INVALID_INPUT);
    assert(fixture.events[1].elapsed_us > 0u);

    ops_algorithm_timing_t no_clock_timing;
    ops_algorithm_timing_init(&no_clock_timing, 10u);
    const ops_algorithm_trace_t no_clock_trace = {
        .context = NULL,
        .capture_id = 10u,
        .timing = &no_clock_timing,
    };
    assert(ops_detect_spin_traced(&capture, 40.0, 0.0, NULL, &scratch, &result,
                                  &diagnostics, &no_clock_trace) ==
           OPS_SPIN_STATUS_INVALID_INPUT);
    assert(no_clock_timing.valid_mask == 0u);

    uint64_t now = 100u;
    ops_algorithm_timing_t regressing_timing;
    ops_algorithm_timing_init(&regressing_timing, 11u);
    const ops_algorithm_trace_t regressing_trace = {
        .clock = regressing_clock,
        .context = &now,
        .capture_id = 11u,
        .timing = &regressing_timing,
    };
    assert(ops_detect_spin_traced(&capture, 40.0, 0.0, NULL, &scratch, &result,
                                  &diagnostics, &regressing_trace) ==
           OPS_SPIN_STATUS_INVALID_INPUT);
    assert(regressing_timing.valid_mask == 0u);
}

static void test_timing_overflow_clears_validity_until_next_valid_sample(void) {
    ops_algorithm_timing_t timing;
    ops_algorithm_timing_init(&timing, 77u);
    ops_algorithm_timing_set_overall(&timing, 12u);
    assert((timing.valid_mask & OPS_ALGORITHM_TIMING_OVERALL) != 0u);
    assert(timing.overall_us == 12u);
    ops_algorithm_timing_set_overall(&timing, UINT64_MAX);
    assert((timing.valid_mask & OPS_ALGORITHM_TIMING_OVERALL) == 0u);
    assert(timing.overall_us == UINT32_MAX);
    ops_algorithm_timing_set_overall(&timing, 13u);
    assert((timing.valid_mask & OPS_ALGORITHM_TIMING_OVERALL) != 0u);
    assert(timing.overall_us == 13u);
}

static void test_traced_golden_fixture_parity(void) {
    ops_capture_t sz_capture;
    ops_shot_scratch_t sz_scratch;
    ops_shot_scratch_t sz_plain_scratch;
    ops_shot_result_t sz_result;
    ops_shot_result_t sz_plain_result;
    ops_shot_diagnostics_t sz_diagnostics;
    ops_shot_diagnostics_t sz_plain_diagnostics;
    trace_fixture_t sz_trace_fixture = {0};
    ops_shot_config_t legacy_config;
    ops_shot_config_default(&legacy_config);
    /* Preserve the historical fixture oracle explicitly; this is not the
       corrected live sparse-capture policy. */
    legacy_config.allow_legacy_sparse_ball_selection = true;
    legacy_config.use_legacy_ball_selection = true;
    const ops_algorithm_trace_t sz_trace = {
        .clock = fake_clock,
        .observe = observe,
        .context = &sz_trace_fixture,
        .capture_id = 101u,
    };
    assert(load_golden_sz(&sz_capture));
    assert(ops_process_sz(&sz_capture, OPS_CLUB_UNKNOWN, &legacy_config,
                          &sz_plain_scratch, &sz_plain_result,
                          &sz_plain_diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(ops_process_sz_traced(&sz_capture, OPS_CLUB_UNKNOWN, &legacy_config,
                                 &sz_scratch, &sz_result, &sz_diagnostics,
                                 &sz_trace) == OPS_PROCESS_STATUS_OK);
    assert(memcmp(&sz_result, &sz_plain_result, sizeof(sz_result)) == 0);
    assert(memcmp(&sz_diagnostics, &sz_plain_diagnostics,
                  sizeof(sz_diagnostics)) == 0);

    ops_capture_t spin_capture = {0};
    ops_spin_scratch_t spin_scratch;
    ops_spin_scratch_t spin_plain_scratch;
    ops_spin_result_t spin_result;
    ops_spin_result_t spin_plain_result;
    ops_spin_diagnostics_t spin_diagnostics;
    ops_spin_diagnostics_t spin_plain_diagnostics;
    trace_fixture_t spin_trace_fixture = {0};
    const ops_algorithm_trace_t spin_trace = {
        .clock = fake_clock,
        .observe = observe,
        .context = &spin_trace_fixture,
        .capture_id = 102u,
    };
    size_t golden_index = 0u;
    while (golden_index < OPS_SPIN_GOLDEN_CASE_COUNT &&
           OPS_SPIN_GOLDEN_CASES[golden_index].status != OPS_SPIN_STATUS_OK)
        ++golden_index;
    assert(golden_index < OPS_SPIN_GOLDEN_CASE_COUNT);
    const ops_spin_golden_case_t *golden = &OPS_SPIN_GOLDEN_CASES[golden_index];
    /* A successful golden case exercises filter, spectrum, autocorrelation,
       and persistence boundaries. */
    spin_capture.valid = true;
    spin_capture.i_valid = true;
    spin_capture.q_valid = true;
    spin_capture.sample_time_valid = true;
    spin_capture.sample_time_s = 1.0;
    spin_capture.i_count = OPS_IQ_SAMPLE_COUNT;
    spin_capture.q_count = OPS_IQ_SAMPLE_COUNT;
    memcpy(spin_capture.i, golden->i_samples,
           sizeof(spin_capture.i));
    memcpy(spin_capture.q, golden->q_samples,
           sizeof(spin_capture.q));
    const double *prior = golden->has_prior
                              ? &golden->expected_spin_rpm
                              : NULL;
    assert(ops_detect_spin(&spin_capture,
                           golden->ball_speed_mph,
                           golden->ball_timestamp_ms,
                           prior, &spin_plain_scratch, &spin_plain_result,
                           &spin_plain_diagnostics) ==
           golden->status);
    assert(ops_detect_spin_traced(&spin_capture,
                                  golden->ball_speed_mph,
                                  golden->ball_timestamp_ms,
                                  prior, &spin_scratch, &spin_result,
                                  &spin_diagnostics, &spin_trace) ==
           golden->status);
    assert(memcmp(&spin_result, &spin_plain_result, sizeof(spin_result)) == 0);
    assert(memcmp(&spin_diagnostics, &spin_plain_diagnostics,
                  sizeof(spin_diagnostics)) == 0);
    assert(spin_trace_fixture.event_count >= 6u);
    assert(strcmp(spin_trace_fixture.events[0].stage, "spin_total") == 0);
    assert(strcmp(spin_trace_fixture.events[1].stage, "spin_filter") == 0);
    assert(strcmp(spin_trace_fixture.events[2].stage, "spin_spectrum") == 0);
    assert(strcmp(spin_trace_fixture.events[3].stage, "spin_autocorrelation") == 0);
    assert(strcmp(spin_trace_fixture.events[4].stage, "spin_persistence") == 0);
    assert(spin_trace_fixture.events[spin_trace_fixture.event_count - 1u].type ==
           OPS_ALGORITHM_TRACE_END);
    assert(spin_trace_fixture.events[spin_trace_fixture.event_count - 1u].status ==
           OPS_SPIN_STATUS_OK);
}

int main(void) {
    test_sz_trace_has_durations_counts_and_isolation();
    test_spin_trace_finalizes_invalid_input();
    test_timing_overflow_clears_validity_until_next_valid_sample();
    test_traced_golden_fixture_parity();
    return 0;
}
