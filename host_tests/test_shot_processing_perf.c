/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static double elapsed_seconds(const struct timespec *start,
                              const struct timespec *end) {
    return (double)(end->tv_sec - start->tv_sec) +
           (double)(end->tv_nsec - start->tv_nsec) / 1000000000.0;
}

static void make_near_capacity_capture(ops_capture_t *capture) {
    *capture = (ops_capture_t){0};
    capture->valid = true;
    capture->clipping_known = true;
    capture->sample_time_valid = true;
    capture->trigger_time_valid = true;
    capture->sample_time_s = 100.0;
    capture->trigger_time_s = 100.026;
    capture->sz_count = OPS_SZ_MAX_RECORDS;

    for (uint16_t i = 0u; i < capture->sz_count; ++i) {
        ops_sz_record_t *record = &capture->sz[i];
        *record = (ops_sz_record_t){0};
        record->time_offset_us = (uint32_t)i * 1000u;
        record->speed_count = OPS_SZ_MAX_PEAKS;
        record->magnitude_count = OPS_SZ_MAX_PEAKS;
        record->unit = OPS_UNIT_MPH;
        record->speed[0] = -80.0f;
        record->speed[1] = -80.0f;
        record->speed[2] = -80.0f;
        record->speed[3] = -79.5f;
        record->speed[4] = -79.5f;
        record->magnitude[0] = 10.0f;
        record->magnitude[1] = 20.0f;
        record->magnitude[2] = 30.0f;
        record->magnitude[3] = 40.0f;
        record->magnitude[4] = 50.0f;
    }

    /* Keep the last record in the capture while exercising positive and zero
       normalization; its last outbound peak is the deterministic timestamp
       tie winner. */
    ops_sz_record_t *last = &capture->sz[OPS_SZ_MAX_RECORDS - 1u];
    last->speed[3] = 1.0f;
    last->speed[4] = 0.0f;
    last->magnitude[0] = 100.0f;
    last->magnitude[1] = 101.0f;
    last->magnitude[2] = 102.0f;
}

static void test_target_indexed_candidate_resolution_is_bounded(void) {
    ops_capture_t capture;
    make_near_capacity_capture(&capture);

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    ops_shot_config_t config;
    struct timespec start;
    struct timespec end;

    ops_shot_config_default(&config);
    /* This benchmark targets the bounded indexed legacy selector itself. The
       synthetic capture intentionally has no separate club track, so opt
       into the frozen selector instead of asserting the live pair gate. */
    config.allow_legacy_sparse_ball_selection = true;
    config.use_legacy_ball_selection = true;

    assert(timespec_get(&start, TIME_UTC) == TIME_UTC);
    assert(ops_process_sz(&capture,
                          OPS_CLUB_UNKNOWN,
                          &config,
                          &scratch,
                          &result,
                          &diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(timespec_get(&end, TIME_UTC) == TIME_UTC);

    assert(diagnostics.records_checked == OPS_SZ_MAX_RECORDS);
    assert(diagnostics.normalized_candidate_count == 1598u);
    assert(diagnostics.ignored_direction_count == 1u);
    assert(diagnostics.ignored_zero_count == 1u);
    assert(diagnostics.ignored_nonfinite_count == 0u);
    assert(diagnostics.ball_stage_present);
    assert(diagnostics.ball_bucket_mph == 80);
    /* Histogram support is now the number of independent source records, not
       the flattened candidate count. */
    assert(diagnostics.ball_bucket_count == OPS_SZ_MAX_RECORDS);
    assert(diagnostics.ball_bucket_candidate_index == 0u);
    assert(diagnostics.ball_selected_candidate_index == 0u);
    assert(diagnostics.ball_selected_record_index == 0u);
    assert(diagnostics.ball_selected_peak_index == 0u);
    assert(result.ball_speed_mph.present);
    assert(result.ball_speed_mph.value == 80.0);
    assert(diagnostics.ball_timestamp_candidate_index == 1597u);
    assert(diagnostics.ball_timestamp_us == 319000u);
    assert(diagnostics.ball_timestamp_speed_mph == 80.0f);
    assert(!diagnostics.club_stage_present);
    assert(diagnostics.club_branch_count == 31u);
    assert(diagnostics.impact_stage_present);
    assert(!diagnostics.impact_transition_present);
    assert(diagnostics.impact_reason == OPS_METRIC_REASON_IMPACT_NO_CLUB);
    assert(result.impact_time_us.present);
    assert(result.impact_time_us.value > 25999.0);
    assert(result.impact_time_us.value < 26001.0);

    printf("shot target elapsed: %.6f s scratch=%zu bytes\n",
           elapsed_seconds(&start, &end),
           sizeof(ops_shot_scratch_t));
    /* A generous target budget: the indexed path does a bounded binary search
       and at most five-peak scan per accessor.  The pre-fix full-capture
       rescans exceed this by orders of magnitude on this same input. */
    assert(elapsed_seconds(&start, &end) < 0.5);
}

int main(void) {
    test_target_indexed_candidate_resolution_is_bounded();
    puts("shot processing target performance test passed");
    return 0;
}
