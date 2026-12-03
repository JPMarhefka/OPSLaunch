/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <math.h>
#include <string.h>

#include "ops_capture_diagnostics.h"

static void init_capture(ops_capture_t *capture) {
    memset(capture, 0, sizeof(*capture));
    capture->valid = true;
    capture->i_valid = true;
    capture->q_valid = true;
    capture->i_count = 4u;
    capture->q_count = 4u;
    capture->sample_time_valid = true;
    capture->trigger_time_valid = true;
    capture->sample_time_s = 1.000;
    capture->trigger_time_s = 1.026;
    capture->sz_base_time_s = 1.000;
}

static uint32_t capture_hash(const ops_capture_t *capture) {
    const uint8_t *bytes = (const uint8_t *)capture;
    uint32_t hash = UINT32_C(2166136261);
    for (size_t index = 0u; index < sizeof(*capture); ++index)
        hash = (hash ^ bytes[index]) * UINT32_C(16777619);
    return hash;
}

static void test_iq_rails_and_nonrails_are_observations(void) {
    ops_capture_t capture;
    init_capture(&capture);
    capture.i[0] = 0u;
    capture.i[1] = 1u;
    capture.i[2] = 4095u;
    capture.i[3] = 4096u;
    capture.q[0] = 2u;
    capture.q[1] = 4095u;
    capture.q[2] = 65535u;
    capture.q[3] = 7u;
    capture.clipping_known = false;
    capture.clipped = true;
    uint32_t capture_before = capture_hash(&capture);
    bool clipping_known = capture.clipping_known;
    bool clipped = capture.clipped;

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.i.validity == OPS_CAPTURE_DIAGNOSTIC_VALID);
    assert(diagnostic.i.minimum == 0u);
    assert(diagnostic.i.maximum == 4096u);
    assert(diagnostic.i.exact_zero_count == 1u);
    assert(diagnostic.i.exact_4095_count == 1u);
    assert(diagnostic.i.outside_nominal_12bit_count == 1u);
    assert(diagnostic.q.exact_zero_count == 0u);
    assert(diagnostic.q.exact_4095_count == 1u);
    assert(diagnostic.q.outside_nominal_12bit_count == 1u);
    assert(capture.clipping_known == clipping_known);
    assert(capture.clipped == clipped);
    assert(capture_hash(&capture) == capture_before);

    capture.valid = false;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.validity == OPS_CAPTURE_DIAGNOSTIC_UNKNOWN);
}

static void test_iq_edge_bands_and_plateau_runs_are_bounded_observations(void) {
    ops_capture_t capture;
    init_capture(&capture);
    static const uint16_t i_samples[] = {
        0u, 0u, 1u, 8u, 9u, 16u, 16u, 17u,
        4079u, 4080u, 4087u, 4087u, 4088u, 4095u, 4095u, 4096u, 4096u,
    };
    static const uint16_t q_samples[] = {
        0u, 4095u, 0u, 4095u, 0u, 4095u, 0u, 4095u,
    };
    memcpy(capture.i, i_samples, sizeof(i_samples));
    memcpy(capture.q, q_samples, sizeof(q_samples));
    capture.i_count = (uint16_t)(sizeof(i_samples) / sizeof(i_samples[0]));
    capture.q_count = (uint16_t)(sizeof(q_samples) / sizeof(q_samples[0]));

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));

    assert(diagnostic.i.low_band_0_8_count == 4u);
    assert(diagnostic.i.high_band_4087_4095_count == 5u);
    assert(diagnostic.i.low_band_0_16_count == 7u);
    assert(diagnostic.i.high_band_4079_4095_count == 7u);
    assert(diagnostic.i.longest_low_band_0_8_run == 4u);
    assert(diagnostic.i.longest_high_band_4087_4095_run == 5u);
    assert(diagnostic.i.longest_low_band_0_16_run == 7u);
    assert(diagnostic.i.longest_high_band_4079_4095_run == 7u);
    assert(diagnostic.i.minimum_observation_count == 2u);
    assert(diagnostic.i.maximum_observation_count == 2u);
    assert(diagnostic.i.longest_minimum_run == 2u);
    assert(diagnostic.i.longest_maximum_run == 2u);
    assert(diagnostic.i.outside_nominal_12bit_count == 2u);

    assert(diagnostic.q.low_band_0_8_count == 4u);
    assert(diagnostic.q.high_band_4087_4095_count == 4u);
    assert(diagnostic.q.longest_low_band_0_8_run == 1u);
    assert(diagnostic.q.longest_high_band_4087_4095_run == 1u);
}

static void test_iq_nominal_high_bands_exclude_uint16_outside_values(void) {
    ops_capture_t capture;
    init_capture(&capture);
    capture.i[0] = 4079u;
    capture.i[1] = 4095u;
    capture.i[2] = 4096u;
    capture.i[3] = UINT16_MAX;
    capture.i_count = 4u;

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.i.high_band_4079_4095_count == 2u);
    assert(diagnostic.i.high_band_4087_4095_count == 1u);
    assert(diagnostic.i.outside_nominal_12bit_count == 2u);
}

static void test_missing_and_corrupt_counts_are_unknown_without_overread(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.i_valid = true;
    capture.i_count = OPS_IQ_SAMPLE_COUNT + 1u;
    capture.q_valid = false;
    capture.sz_count = OPS_SZ_MAX_RECORDS + 1u;

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.i.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT);
    assert(diagnostic.q.validity == OPS_CAPTURE_DIAGNOSTIC_UNKNOWN);
    assert(diagnostic.sz.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT);
    assert(!diagnostic.timing.near_trigger_valid);

    assert(ops_capture_diagnostics_collect(NULL, &diagnostic) == false);
    assert(ops_capture_diagnostics_collect(&capture, NULL) == false);
}

static void test_signed_sz_counts_and_strongest_values_are_preserved(void) {
    ops_capture_t capture;
    init_capture(&capture);
    capture.sz_count = 2u;
    capture.sz[0].time_offset_us = 11000u;
    capture.sz[0].speed_count = 3u;
    capture.sz[0].magnitude_count = 3u;
    capture.sz[0].unit = OPS_UNIT_MPH;
    capture.sz[0].speed[0] = -12.0f;
    capture.sz[0].speed[1] = 0.0f;
    capture.sz[0].speed[2] = 8.0f;
    capture.sz[0].magnitude[0] = 31.0f;
    capture.sz[0].magnitude[1] = 2.0f;
    capture.sz[0].magnitude[2] = 14.0f;
    capture.sz[1].time_offset_us = 41000u;
    capture.sz[1].speed_count = 1u;
    capture.sz[1].magnitude_count = 1u;
    capture.sz[1].unit = OPS_UNIT_MPH;
    /* The slower negative observation has the larger magnitude.  The
       diagnostic must select it by magnitude and retain its signed speed. */
    capture.sz[1].speed[0] = -5.0f;
    capture.sz[1].magnitude[0] = 44.0f;

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.sz.validity == OPS_CAPTURE_DIAGNOSTIC_VALID);
    assert(diagnostic.sz.positive_speed_count == 1u);
    assert(diagnostic.sz.negative_speed_count == 2u);
    assert(diagnostic.sz.zero_speed_count == 1u);
    assert(diagnostic.sz.strongest_positive_speed == 8.0f);
    assert(diagnostic.sz.strongest_positive_magnitude == 14.0f);
    assert(diagnostic.sz.strongest_negative_speed == -5.0f);
    assert(diagnostic.sz.strongest_negative_magnitude == 44.0f);
}

static void test_near_trigger_window_aggregates_all_records_and_includes_boundaries(void) {
    ops_capture_t capture;
    init_capture(&capture);
    static const uint32_t offsets[] = {
        10000u, 11000u, 12000u, 13000u, 14000u, 15000u, 16000u,
        17000u, 18000u, 19000u, 26000u, 33000u, 41000u, 42000u,
    };
    capture.sz_count = (uint16_t)(sizeof(offsets) / sizeof(offsets[0]));
    for (uint16_t i = 0u; i < capture.sz_count; ++i) {
        ops_sz_record_t *record = &capture.sz[i];
        record->time_offset_us = offsets[i];
        record->speed_count = 1u;
        record->magnitude_count = 1u;
        record->unit = OPS_UNIT_MPH;
        record->speed[0] = (float)(i + 1u);
        record->magnitude[0] = (float)(10u + i);
    }
    /* Trigger at +26 ms: +10 and +42 ms are outside; +11 and +41 ms are
       inclusive window boundaries.  The dense valid records exercise the
       full-window aggregate rather than a leading seven-record subset. */
    assert(capture.trigger_time_s == 1.026);

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.timing.near_trigger_valid);
    assert(diagnostic.timing.near_trigger_record_count == 12u);
    assert(diagnostic.timing.near_trigger_records_scanned == 12u);
    assert(diagnostic.timing.near_trigger_records_omitted == 0u);
    assert(diagnostic.timing.near_trigger_first_offset_us == 11000u);
    assert(diagnostic.timing.near_trigger_last_offset_us == 41000u);
    assert(diagnostic.timing.near_trigger_positive_speed_count == 12u);
    assert(diagnostic.timing.near_trigger_strongest_positive_speed == 13.0f);
    assert(diagnostic.timing.near_trigger_strongest_positive_magnitude == 22.0f);

    capture.trigger_time_valid = false;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(!diagnostic.timing.near_trigger_valid);
}

static void test_invalid_sz_peak_counts_do_not_read_past_fixed_arrays(void) {
    ops_capture_t capture;
    init_capture(&capture);
    capture.sz_count = 1u;
    capture.sz[0].speed_count = OPS_SZ_MAX_PEAKS + 1u;
    capture.sz[0].magnitude_count = 1u;
    capture.sz[0].unit = OPS_UNIT_MPH;

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.sz.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT);
    assert(!diagnostic.timing.near_trigger_valid);
}

static void test_nonfinite_sz_peak_is_invalid_value(void) {
    ops_capture_t capture;
    init_capture(&capture);
    capture.sz_count = 1u;
    capture.sz[0].speed_count = 1u;
    capture.sz[0].magnitude_count = 1u;
    capture.sz[0].unit = OPS_UNIT_MPH;
    capture.sz[0].speed[0] = 12.0f;
    capture.sz[0].magnitude[0] = NAN;

    ops_capture_diagnostic_t diagnostic;
    assert(ops_capture_diagnostics_collect(&capture, &diagnostic));
    assert(diagnostic.sz.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_VALUE);
    assert(diagnostic.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_VALUE);
    assert(!diagnostic.timing.near_trigger_valid);
}

int main(void) {
    test_iq_rails_and_nonrails_are_observations();
    test_iq_edge_bands_and_plateau_runs_are_bounded_observations();
    test_iq_nominal_high_bands_exclude_uint16_outside_values();
    test_missing_and_corrupt_counts_are_unknown_without_overread();
    test_signed_sz_counts_and_strongest_values_are_preserved();
    test_near_trigger_window_aggregates_all_records_and_includes_boundaries();
    test_invalid_sz_peak_counts_do_not_read_past_fixed_arrays();
    test_nonfinite_sz_peak_is_invalid_value();
    return 0;
}
