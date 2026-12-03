/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "ops_algorithms.h"

typedef struct {
    unsigned calls;
} service_counter_t;

static void service(void *context) {
    service_counter_t *counter = context;
    ++counter->calls;
}

static void make_long_shot_capture(ops_capture_t *capture, uint16_t record_count) {
    *capture = (ops_capture_t){0};
    capture->valid = true;
    capture->clipping_known = true;
    capture->sample_time_valid = true;
    capture->trigger_time_valid = true;
    capture->sample_time_s = 100.0;
    capture->trigger_time_s = 100.026;
    capture->sz_count = record_count;
    for (uint16_t i = 0u; i < capture->sz_count; ++i) {
        ops_sz_record_t *record = &capture->sz[i];
        record->time_offset_us = (uint32_t)i * 1000u;
        record->speed_count = OPS_SZ_MAX_PEAKS;
        record->magnitude_count = OPS_SZ_MAX_PEAKS;
        record->unit = OPS_UNIT_MPH;
        for (uint8_t j = 0u; j < OPS_SZ_MAX_PEAKS; ++j) {
            record->speed[j] = -(40.0f + 0.1f * (float)(i * OPS_SZ_MAX_PEAKS + j));
            record->magnitude[j] = (float)(10u + j);
        }
    }
    capture->sz[record_count - 1u].speed[3] = 1.0f;
    capture->sz[record_count - 1u].speed[4] = 0.0f;
}

static void make_spin_capture(ops_capture_t *capture) {
    const double pi = 3.14159265358979323846;
    *capture = (ops_capture_t){0};
    capture->valid = true;
    capture->i_valid = true;
    capture->q_valid = true;
    capture->sample_time_valid = true;
    capture->sample_time_s = 1.0;
    capture->i_count = OPS_IQ_SAMPLE_COUNT;
    capture->q_count = OPS_IQ_SAMPLE_COUNT;
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        double t = (double)n / (double)OPS_SPIN_SAMPLE_RATE_HZ;
        double envelope = 200.0 *
                           (1.0 + 0.04 * sin(2.0 * pi * 120.0 * t));
        double phase = 2.0 * pi * 12000.0 * t;
        capture->i[n] = (uint16_t)llround(2048.0 + envelope * cos(phase));
        capture->q[n] = (uint16_t)llround(2048.0 + envelope * sin(phase));
    }
}

static void test_shot_service_preserves_output(void) {
    ops_capture_t capture;
    make_long_shot_capture(&capture, OPS_SZ_MAX_RECORDS);
    ops_shot_scratch_t plain_scratch = {0};
    ops_shot_scratch_t serviced_scratch = {0};
    ops_shot_result_t plain_result = {0};
    ops_shot_result_t serviced_result = {0};
    ops_shot_diagnostics_t plain_diagnostics = {0};
    ops_shot_diagnostics_t serviced_diagnostics = {0};
    service_counter_t counter = {0};
    const ops_algorithm_trace_t trace = {
        .service = service,
        .context = &counter,
    };
    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, NULL, &plain_scratch,
                          &plain_result, &plain_diagnostics) ==
           OPS_PROCESS_STATUS_OK);
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, NULL,
                                 &serviced_scratch, &serviced_result,
                                 &serviced_diagnostics, &trace) ==
           OPS_PROCESS_STATUS_OK);
    /* This near-capacity capture has about 1,598 candidates.  The ESP path
       uses a 64-pass outer-loop budget, so it must service at least 24 times
       during the quadratic candidate scan; one exhausted-counter reload to
       the global interval is not sufficient. */
    assert(counter.calls >= 24u);
    assert(memcmp(&plain_result, &serviced_result, sizeof(plain_result)) == 0);
    assert(memcmp(&plain_diagnostics, &serviced_diagnostics,
                  sizeof(plain_diagnostics)) == 0);
    assert(memcmp(&plain_scratch, &serviced_scratch, sizeof(plain_scratch)) == 0);
}

static double shot_elapsed_seconds(const ops_capture_t *capture) {
    ops_shot_scratch_t scratch = {0};
    ops_shot_result_t result = {0};
    ops_shot_diagnostics_t diagnostics = {0};
    service_counter_t counter = {0};
    const ops_algorithm_trace_t trace = {
        .service = service,
        .context = &counter,
    };
    clock_t start = clock();
    assert(start != (clock_t)-1);
    assert(ops_process_sz_traced(capture, OPS_CLUB_UNKNOWN, NULL, &scratch,
                                 &result, &diagnostics, &trace) ==
           OPS_PROCESS_STATUS_OK);
    clock_t end = clock();
    assert(end != (clock_t)-1);
    return (double)(end - start) / (double)CLOCKS_PER_SEC;
}

static void test_shot_service_scaling_is_subquadratic(void) {
    ops_capture_t half_capture;
    ops_capture_t full_capture;
    make_long_shot_capture(&half_capture, OPS_SZ_MAX_RECORDS / 2u);
    make_long_shot_capture(&full_capture, OPS_SZ_MAX_RECORDS);
    double half_seconds = shot_elapsed_seconds(&half_capture);
    double full_seconds = shot_elapsed_seconds(&full_capture);
    printf("shot ESP scaling half=%.6f full=%.6f\n", half_seconds, full_seconds);
    /* Doubling records nearly doubles candidates.  A quadratic candidate
       histogram approaches 4x; the fixed histogram must remain subquadratic. */
    assert(full_seconds < half_seconds * 3.0);
}

static void test_shot_out_of_range_fallback_preserves_output(void) {
    ops_capture_t capture;
    make_long_shot_capture(&capture, OPS_SZ_MAX_RECORDS);
    capture.sz[0].speed[0] = -400.0f;
    ops_shot_scratch_t plain_scratch = {0};
    ops_shot_scratch_t serviced_scratch = {0};
    ops_shot_result_t plain_result = {0};
    ops_shot_result_t serviced_result = {0};
    ops_shot_diagnostics_t plain_diagnostics = {0};
    ops_shot_diagnostics_t serviced_diagnostics = {0};
    service_counter_t counter = {0};
    const ops_algorithm_trace_t trace = {
        .service = service,
        .context = &counter,
    };
    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, NULL, &plain_scratch,
                          &plain_result, &plain_diagnostics) ==
           OPS_PROCESS_STATUS_OK);
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, NULL,
                                 &serviced_scratch, &serviced_result,
                                 &serviced_diagnostics, &trace) ==
           OPS_PROCESS_STATUS_OK);
    assert(memcmp(&plain_result, &serviced_result, sizeof(plain_result)) == 0);
    assert(memcmp(&plain_diagnostics, &serviced_diagnostics,
                  sizeof(plain_diagnostics)) == 0);
    assert(memcmp(&plain_scratch, &serviced_scratch, sizeof(plain_scratch)) == 0);
}

static void test_spin_service_preserves_output(void) {
    ops_capture_t capture;
    make_spin_capture(&capture);
#ifdef ESP_PLATFORM
    ops_spin_sample_t plain_filtered_i[OPS_IQ_SAMPLE_COUNT] = {0};
    ops_spin_sample_t plain_filtered_q[OPS_IQ_SAMPLE_COUNT] = {0};
    ops_spin_sample_t plain_work[OPS_IQ_SAMPLE_COUNT + 54u] = {0};
    ops_spin_sample_t serviced_filtered_i[OPS_IQ_SAMPLE_COUNT] = {0};
    ops_spin_sample_t serviced_filtered_q[OPS_IQ_SAMPLE_COUNT] = {0};
    ops_spin_sample_t serviced_work[OPS_IQ_SAMPLE_COUNT + 54u] = {0};
    ops_spin_scratch_t plain_scratch = {
        .filtered_i = plain_filtered_i,
        .filtered_q = plain_filtered_q,
        .work = plain_work,
    };
    ops_spin_scratch_t serviced_scratch = {
        .filtered_i = serviced_filtered_i,
        .filtered_q = serviced_filtered_q,
        .work = serviced_work,
    };
#else
    ops_spin_scratch_t plain_scratch = {0};
    ops_spin_scratch_t serviced_scratch = {0};
#endif
    ops_spin_result_t plain_result = {0};
    ops_spin_result_t serviced_result = {0};
    ops_spin_diagnostics_t plain_diagnostics = {0};
    ops_spin_diagnostics_t serviced_diagnostics = {0};
    service_counter_t counter = {0};
    const ops_algorithm_trace_t trace = {
        .service = service,
        .context = &counter,
    };
    assert(ops_detect_spin(&capture, 120.0, 5.0, NULL, &plain_scratch,
                           &plain_result, &plain_diagnostics) ==
           OPS_SPIN_STATUS_OK);
    assert(ops_detect_spin_traced(&capture, 120.0, 5.0, NULL,
                                  &serviced_scratch, &serviced_result,
                                  &serviced_diagnostics, &trace) ==
           OPS_SPIN_STATUS_OK);
    /* The full-length I/Q capture must service more than once; a single
       end-of-run callback cannot satisfy this literal minimum. */
    assert(counter.calls >= 4u);
    assert(memcmp(&plain_result, &serviced_result, sizeof(plain_result)) == 0);
    assert(memcmp(&plain_diagnostics, &serviced_diagnostics,
                  sizeof(plain_diagnostics)) == 0);
#ifdef ESP_PLATFORM
    assert(memcmp(plain_scratch.filtered_i, serviced_scratch.filtered_i,
                  sizeof(plain_filtered_i)) == 0);
    assert(memcmp(plain_scratch.filtered_q, serviced_scratch.filtered_q,
                  sizeof(plain_filtered_q)) == 0);
    assert(memcmp(plain_scratch.work, serviced_scratch.work,
                  sizeof(plain_work)) == 0);
#else
    assert(memcmp(&plain_scratch, &serviced_scratch, sizeof(plain_scratch)) == 0);
#endif
}

int main(void) {
    test_shot_service_scaling_is_subquadratic();
    test_shot_service_preserves_output();
    test_shot_out_of_range_fallback_preserves_output();
    test_spin_service_preserves_output();
    puts("processing cooperation tests passed");
    return 0;
}
