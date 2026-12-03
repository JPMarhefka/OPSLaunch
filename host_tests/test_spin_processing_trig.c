/* SPDX-License-Identifier: AGPL-3.0-or-later */

/* This translation unit counts calls made by the real implementation.  The
   wrappers are defined before the production source is included, so each
   wrapper body still calls the genuine libm function. */
#include <math.h>

static unsigned long test_cos_calls;
static unsigned long test_sin_calls;

static double test_counted_cos(double value) {
    ++test_cos_calls;
    return cos(value);
}

static double test_counted_sin(double value) {
    ++test_sin_calls;
    return sin(value);
}

#define cos test_counted_cos
#define sin test_counted_sin
#include "../components/ops_algorithms/spin_processing.c"
#undef cos
#undef sin

#include "spin_pipeline_golden_fixture.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static void test_real_spin_pipeline_avoids_per_sample_trig(void) {
    const ops_spin_golden_case_t *golden = &OPS_SPIN_GOLDEN_CASES[5];
    ops_capture_t capture = {0};
    capture.valid = true;
    capture.i_valid = true;
    capture.q_valid = true;
    capture.sample_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.i_count = OPS_IQ_SAMPLE_COUNT;
    capture.q_count = OPS_IQ_SAMPLE_COUNT;
    memcpy(capture.i, golden->i_samples, sizeof(capture.i));
    memcpy(capture.q, golden->q_samples, sizeof(capture.q));

    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    const double *prior = golden->has_prior ? &golden->expected_spin_rpm : NULL;
    test_cos_calls = 0u;
    test_sin_calls = 0u;
    assert(ops_detect_spin(&capture,
                           golden->ball_speed_mph,
                           golden->ball_timestamp_ms,
                           prior,
                           &scratch,
                           &result,
                           &diagnostics) == golden->status);
    assert(result.present == golden->present);
    assert(result.selected_bin == golden->selected_bin);
    assert(result.rejection_reason == golden->rejection_reason);
    printf("spin trig calls: cos=%lu sin=%lu total=%lu\n",
           test_cos_calls,
           test_sin_calls,
           test_cos_calls + test_sin_calls);
    assert(test_cos_calls + test_sin_calls < 20000u);
}

int main(void) {
    test_real_spin_pipeline_avoids_per_sample_trig();
    puts("spin processing trig-count test passed");
    return 0;
}
