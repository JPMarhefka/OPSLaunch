/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"
#include "spin_pipeline_golden_fixture.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#define SPIN_STAGE_ABS_TOLERANCE 1.0e-5
#define SPIN_STAGE_REL_TOLERANCE 5.0e-4

static void assert_close(double actual, double expected) {
    double scale = fmax(fabs(actual), fabs(expected));
    assert(fabs(actual - expected) <= SPIN_STAGE_ABS_TOLERANCE ||
           fabs(actual - expected) <= SPIN_STAGE_REL_TOLERANCE * scale);
}

static void assert_stage(const ops_spin_golden_case_t *golden,
                         const ops_spin_result_t *result,
                         const ops_spin_diagnostics_t *diagnostics) {
    const ops_spin_golden_stage_t *expected = &golden->stage;
    assert_close(diagnostics->filter_low_normalized, expected->filter_low_normalized);
    assert_close(diagnostics->filter_high_normalized, expected->filter_high_normalized);
    for (size_t row = 0u; row < 4u; ++row)
        for (size_t column = 0u; column < 6u; ++column)
            assert_close(diagnostics->sos[row][column], expected->sos[row][column]);
    for (size_t i = 0u; i < 4u; ++i) {
        assert_close(diagnostics->filtered_i_checkpoints[i], expected->filtered_i[i]);
        assert_close(diagnostics->filtered_q_checkpoints[i], expected->filtered_q[i]);
        assert(diagnostics->window_checkpoint_indices[i] == expected->window_indices[i]);
        assert_close(diagnostics->windowed_checkpoints[i], expected->windowed[i]);
    }
    assert(diagnostics->start_sample == expected->start_sample);
    assert(diagnostics->end_sample == expected->end_sample);
    assert(diagnostics->transient_samples == expected->transient_samples);
    assert(diagnostics->window_samples == expected->window_samples);
    assert_close(diagnostics->envelope_mean, expected->envelope_mean);
    assert_close(diagnostics->envelope_std, expected->envelope_std);
    assert_close(result->modulation_depth, expected->modulation_depth);
    for (size_t i = 0u; i < 4u; ++i)
        assert_close(diagnostics->detrend_coefficients[i], expected->detrend[i]);
    assert_close(diagnostics->global_noise_floor, expected->global_floor);
    assert_close(diagnostics->local_noise_floor, expected->local_floor);
    assert_close(result->snr, expected->snr);
    assert(diagnostics->valid_bin_count == expected->valid_bin_count);
    for (size_t i = 0u; i < expected->valid_bin_count; ++i) {
        assert(diagnostics->valid_bins[i] == expected->valid_bins[i]);
        assert_close(diagnostics->valid_frequencies_hz[i], expected->valid_freqs[i]);
        assert_close(diagnostics->valid_magnitudes[i], expected->valid_magnitudes[i]);
    }
    assert_close(diagnostics->autocorrelation_peak, expected->autocorrelation_peak);
    assert(diagnostics->autocorrelation_lag == expected->autocorrelation_lag);
    assert_close(diagnostics->autocorrelation_rpm, expected->autocorrelation_rpm);
    assert(diagnostics->autocorrelation_confirmed == expected->autocorrelation_confirmed);
    assert(diagnostics->phase_attempted == expected->phase_attempted);
    assert(result->phase_method == expected->phase_method);
    assert(result->phase_confirmed == expected->phase_confirmed);
    assert_close(result->phase_rpm, expected->phase_rpm);
    assert_close(result->phase_snr, expected->phase_snr);
    assert_close(result->phase_agreement_pct, expected->phase_agreement_pct);
    assert(result->candidate_count == expected->candidate_count);
    for (size_t i = 0u; i < expected->candidate_count; ++i) {
        const ops_spin_candidate_t *actual = &result->candidates[i];
        const ops_spin_candidate_t *want = &expected->candidates[i];
        assert(actual->rank == want->rank);
        assert(actual->bin == want->bin);
        assert_close(actual->freq_hz, want->freq_hz);
        assert_close(actual->rpm, want->rpm);
        assert_close(actual->relative_magnitude, want->relative_magnitude);
        assert_close(actual->snr, want->snr);
        assert(actual->selected == want->selected);
    }
}

static void test_spin_golden_fixture_contract(void) {
    assert(OPS_SPIN_GOLDEN_CASE_COUNT >= 6u);
    for (size_t i = 0u; i < OPS_SPIN_GOLDEN_CASE_COUNT; ++i) {
        const ops_spin_golden_case_t *golden = &OPS_SPIN_GOLDEN_CASES[i];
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
#ifdef ESP_PLATFORM
        ops_spin_sample_t filtered_i[OPS_IQ_SAMPLE_COUNT];
        ops_spin_sample_t filtered_q[OPS_IQ_SAMPLE_COUNT];
        ops_spin_sample_t work[OPS_IQ_SAMPLE_COUNT + 54u];
        scratch.filtered_i = filtered_i;
        scratch.filtered_q = filtered_q;
        scratch.work = work;
#endif
        ops_spin_result_t result;
        ops_spin_diagnostics_t diagnostics;
        const double *prior = golden->has_prior ? &golden->expected_spin_rpm : NULL;
        ops_spin_status_t status = ops_detect_spin(&capture,
                                                   golden->ball_speed_mph,
                                                   golden->ball_timestamp_ms,
                                                   prior,
                                                   &scratch,
                                                   &result,
                                                   &diagnostics);
        assert(status == golden->status);
        assert(result.unit == OPS_METRIC_UNIT_RPM);
        assert(result.source == OPS_SOURCE_OPS243_IQ);
        assert(result.kind == OPS_KIND_ESTIMATED);
        assert(result.rejection_reason == golden->rejection_reason);
        assert(result.selected_bin == golden->selected_bin);
        assert(result.present == golden->present);
        assert_stage(golden, &result, &diagnostics);
        if (result.present) {
            assert(fabs(result.spin_rpm - golden->spin_rpm) <= 109.86328125);
        }
    }
}

int main(void) {
    test_spin_golden_fixture_contract();
    puts("spin golden tests passed");
    return 0;
}
