/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void capture_init(ops_capture_t *capture) {
    *capture = (ops_capture_t){0};
    capture->valid = true;
    capture->i_valid = true;
    capture->q_valid = true;
    capture->sample_time_valid = true;
    capture->sample_time_s = 10.0;
    capture->i_count = OPS_IQ_SAMPLE_COUNT;
    capture->q_count = OPS_IQ_SAMPLE_COUNT;
}

static void synth_tone(ops_capture_t *capture,
                       double ball_speed_mph,
                       double seam_bin,
                       double modulation_depth,
                       bool conjugate) {
    const double sample_rate = (double)OPS_SPIN_SAMPLE_RATE_HZ;
    const double wavelength_m = 0.01243;
    const double mps_to_mph = 2.23694;
    const double doppler_hz = 2.0 * (ball_speed_mph / mps_to_mph) / wavelength_m;
    const double seam_hz = seam_bin * sample_rate / (double)OPS_SPIN_FFT_SIZE;
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        double t = (double)n / sample_rate;
        const double pi = 3.141592653589793238462643383279502884;
        double amplitude = 200.0 * (1.0 + modulation_depth *
                                     sin(2.0 * pi * seam_hz * t));
        double phase = 2.0 * pi * doppler_hz * t;
        capture->i[n] = (uint16_t)llround(2048.0 + amplitude * cos(phase));
        capture->q[n] = (uint16_t)llround(2048.0 +
                                          (conjugate ? -1.0 : 1.0) *
                                              amplitude * sin(phase));
    }
}

static void synth_multi_tone(ops_capture_t *capture,
                             double ball_speed_mph,
                             double first_bin,
                             double first_depth,
                             double second_bin,
                             double second_depth) {
    const double sample_rate = (double)OPS_SPIN_SAMPLE_RATE_HZ;
    const double wavelength_m = 0.01243;
    const double mps_to_mph = 2.23694;
    const double doppler_hz = 2.0 * (ball_speed_mph / mps_to_mph) / wavelength_m;
    const double pi = 3.141592653589793238462643383279502884;
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        double t = (double)n / sample_rate;
        double first_hz = first_bin * sample_rate / (double)OPS_SPIN_FFT_SIZE;
        double second_hz = second_bin * sample_rate / (double)OPS_SPIN_FFT_SIZE;
        double amplitude = 200.0 *
                           (1.0 + first_depth * sin(2.0 * pi * first_hz * t) +
                            second_depth * sin(2.0 * pi * second_hz * t));
        double phase = 2.0 * pi * doppler_hz * t;
        capture->i[n] = (uint16_t)llround(2048.0 + amplitude * cos(phase));
        capture->q[n] = (uint16_t)llround(2048.0 + amplitude * sin(phase));
    }
}

static void synth_noisy_tone(ops_capture_t *capture,
                             double ball_speed_mph,
                             double seam_bin,
                             double modulation_depth,
                             double phase_modulation,
                             double noise_depth,
                             const double *noise_frequencies,
                             const double *noise_phases,
                             size_t noise_count) {
    const double sample_rate = (double)OPS_SPIN_SAMPLE_RATE_HZ;
    const double wavelength_m = 0.01243;
    const double mps_to_mph = 2.23694;
    const double pi = 3.141592653589793238462643383279502884;
    const double doppler_hz = 2.0 * (ball_speed_mph / mps_to_mph) / wavelength_m;
    const double seam_hz = seam_bin * sample_rate / (double)OPS_SPIN_FFT_SIZE;
    const double normalization = sqrt((double)noise_count);
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        double t = (double)n / sample_rate;
        double noise = 0.0;
        for (size_t k = 0u; k < noise_count; ++k)
            noise += sin(2.0 * pi * noise_frequencies[k] * t + noise_phases[k]);
        noise /= normalization;
        double amplitude = 200.0 *
                           (1.0 + modulation_depth * sin(2.0 * pi * seam_hz * t) +
                            noise_depth * noise);
        double phase = 2.0 * pi * doppler_hz * t +
                       phase_modulation * sin(2.0 * pi * seam_hz * t);
        capture->i[n] = (uint16_t)llround(2048.0 + amplitude * cos(phase));
        capture->q[n] = (uint16_t)llround(2048.0 + amplitude * sin(phase));
    }
}

static ops_spin_status_t run_spin(ops_capture_t *capture,
                                   double ball_speed_mph,
                                   double ball_timestamp_ms,
                                   const double *prior,
                                   ops_spin_scratch_t *scratch,
                                   ops_spin_result_t *result,
                                   ops_spin_diagnostics_t *diagnostics) {
    return ops_detect_spin(capture,
                           ball_speed_mph,
                           ball_timestamp_ms,
                           prior,
                           scratch,
                           result,
                           diagnostics);
}

static void assert_spin_metadata(const ops_spin_result_t *result) {
    assert(result->unit == OPS_METRIC_UNIT_RPM);
    assert(result->source == OPS_SOURCE_OPS243_IQ);
    assert(result->kind == OPS_KIND_ESTIMATED);
}

static void test_synthetic_bin_and_result_are_deterministic(void) {
    ops_capture_t capture;
    capture_init(&capture);
    synth_tone(&capture, 120.0, 32.0, 0.04, false);

    ops_spin_scratch_t scratch_a;
    ops_spin_scratch_t scratch_b;
    ops_spin_result_t result_a;
    ops_spin_result_t result_b;
    ops_spin_diagnostics_t diagnostics_a;
    ops_spin_diagnostics_t diagnostics_b;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch_a, &result_a,
                    &diagnostics_a) == OPS_SPIN_STATUS_OK);
    assert_spin_metadata(&result_a);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch_b, &result_b,
                    &diagnostics_b) == OPS_SPIN_STATUS_OK);
    assert(result_a.present);
    assert(result_a.validity == OPS_VALIDITY_VALID);
    assert(result_a.selected_bin == 32u);
    assert(fabs(result_a.spin_rpm - 7031.25) <= 109.86328125);
    assert(result_a.selected_bin == result_b.selected_bin);
    assert(memcmp(&result_a, &result_b, sizeof(result_a)) == 0);
    assert(memcmp(&diagnostics_a, &diagnostics_b, sizeof(diagnostics_a)) == 0);
    assert(memcmp(&scratch_a, &scratch_b, sizeof(scratch_a)) == 0);
    assert(diagnostics_a.valid_bin_count > 0u);
    assert(diagnostics_a.sos[0][3] == 1.0);
}

static void test_expected_spin_prior_is_typed_candidate_context(void) {
    ops_capture_t capture;
    capture_init(&capture);
    synth_tone(&capture, 120.0, 32.0, 0.04, false);
    const double prior_rpm = 32.0 * (double)OPS_SPIN_SAMPLE_RATE_HZ /
                             (double)OPS_SPIN_FFT_SIZE * 60.0;
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    assert(run_spin(&capture, 120.0, 5.0, &prior_rpm, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.selected_bin == 32u);
    bool saw_selected = false;
    for (uint8_t i = 0u; i < result.candidate_count; ++i) {
        if (result.candidates[i].selected) {
            assert(result.candidates[i].expected_error_present);
            saw_selected = true;
        }
    }
    assert(saw_selected);
}

static void test_zero_dc_and_conjugate_are_rejected(void) {
    ops_capture_t capture;
    capture_init(&capture);
    memset(capture.i, 0, sizeof(capture.i));
    memset(capture.q, 0, sizeof(capture.q));
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_REJECTED);
    assert_spin_metadata(&result);
    assert(!result.present);
    assert(result.rejection_reason == OPS_SPIN_REJECT_MODULATION_TOO_LOW ||
           result.rejection_reason == OPS_SPIN_REJECT_ENVELOPE_VARIATION);

    capture_init(&capture);
    synth_tone(&capture, 120.0, 32.0, 0.04, true);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_REJECTED);
    assert_spin_metadata(&result);
    assert(!result.present);
}

static void test_clipped_input_retains_clipped_validity(void) {
    ops_capture_t capture;
    capture_init(&capture);
    capture.clipping_known = true;
    capture.clipped = true;
    synth_tone(&capture, 120.0, 32.0, 0.04, false);
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.present);
    assert(result.validity == OPS_VALIDITY_CLIPPED_INPUT);
    assert(diagnostics.input_clipped);
}

static void test_seam_edges_and_saturation_are_explicit(void) {
    ops_capture_t capture;
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;

    capture_init(&capture);
    synth_tone(&capture, 120.0, 11.0, 0.04, false);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.selected_bin == 11u);

    capture_init(&capture);
    synth_tone(&capture, 120.0, 54.0, 0.04, false);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) != OPS_SPIN_STATUS_INVALID_INPUT);
    assert(result.selected_bin == 54u);
    assert(result.at_upper_rail);

    capture_init(&capture);
    synth_tone(&capture, 120.0, 32.0, 0.04, false);
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; n += 257u) {
        capture.i[n] = 0u;
        capture.q[n] = 4095u;
    }
    capture.clipping_known = true;
    capture.clipped = true;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.present);
    assert(result.validity == OPS_VALIDITY_CLIPPED_INPUT);
    assert(diagnostics.input_clipped);
}

static void test_missing_metadata_and_short_input_are_explicit(void) {
    ops_capture_t capture;
    capture_init(&capture);
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    capture.sample_time_valid = false;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_INVALID_INPUT);
    assert_spin_metadata(&result);
    assert(result.rejection_reason == OPS_SPIN_REJECT_SAMPLE_METADATA);

    capture_init(&capture);
    capture.i_count = OPS_IQ_SAMPLE_COUNT - 1u;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_INVALID_INPUT);
    assert(result.rejection_reason == OPS_SPIN_REJECT_SAMPLE_COUNT);

    capture_init(&capture);
    assert(run_spin(&capture, 0.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_INVALID_INPUT);
    assert(result.rejection_reason == OPS_SPIN_REJECT_NONPOSITIVE_BALL_SPEED);

    capture_init(&capture);
    assert(ops_detect_spin(NULL, 120.0, 5.0, NULL, &scratch, &result,
                           &diagnostics) == OPS_SPIN_STATUS_INVALID_INPUT);
    assert_spin_metadata(&result);
    assert(result.rejection_reason == OPS_SPIN_REJECT_NULL_INPUT);
}

static void test_seam_band_edges_constant_carrier_and_short_window(void) {
    ops_capture_t capture;
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    capture_init(&capture);
    synth_tone(&capture, 120.0, 8.0, 0.04, false);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert_spin_metadata(&result);
    assert(result.present);
    assert(result.selected_bin >= 10u && result.selected_bin <= 54u);
    assert(result.at_lower_rail);

    capture_init(&capture);
    synth_tone(&capture, 120.0, 55.0, 0.04, false);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.present);
    assert(result.selected_bin >= 10u && result.selected_bin <= 54u);
    assert(result.at_upper_rail);

    capture_init(&capture);
    synth_tone(&capture, 120.0, 32.0, 0.0, false);
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_REJECTED);
    assert(result.rejection_reason == OPS_SPIN_REJECT_MODULATION_TOO_LOW ||
           result.rejection_reason == OPS_SPIN_REJECT_ENVELOPE_VARIATION);

    capture_init(&capture);
    synth_tone(&capture, 120.0, 32.0, 0.04, false);
    assert(run_spin(&capture, 120.0, 120.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_REJECTED);
    assert(result.rejection_reason == OPS_SPIN_REJECT_SIGNAL_TOO_SHORT);
}

static void test_competing_tones_and_prior_change_selection(void) {
    ops_capture_t capture;
    ops_spin_scratch_t scratch;
    ops_spin_result_t result_without_prior;
    ops_spin_result_t result_with_prior;
    ops_spin_diagnostics_t diagnostics;
    capture_init(&capture);
    synth_multi_tone(&capture, 120.0, 20.0, 0.04, 40.0, 0.03);
    const double prior_rpm = 40.0 * (double)OPS_SPIN_SAMPLE_RATE_HZ /
                             (double)OPS_SPIN_FFT_SIZE * 60.0;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result_without_prior,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(run_spin(&capture, 120.0, 5.0, &prior_rpm, &scratch, &result_with_prior,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result_without_prior.selected_bin == 20u);
    assert(result_with_prior.selected_bin == 40u);
    assert(result_with_prior.candidate_count <= OPS_SPIN_MAX_CANDIDATES);
    bool saw_selected = false;
    for (uint8_t i = 0u; i < result_with_prior.candidate_count; ++i) {
        if (result_with_prior.candidates[i].selected) {
            assert(result_with_prior.candidates[i].rank >= 1u);
            saw_selected = true;
        }
    }
    assert(saw_selected);
}

static void test_marginal_autocorrelation_branch(void) {
    static const double frequencies[] = {
        190.49036963058541, 118.39170131999839, 196.03269885318659,
        46.499615990565566, 134.42842394316995, 95.873259591004512,
        166.91750156662982, 62.146145296052751, 178.56309078933862,
        123.8382139275042, 183.66991831257005, 112.68463848114745,
        104.89287838081199, 164.75410182990302, 197.35355098849726,
        94.7442073729556, 194.81178917581124, 188.14740675682506,
        62.674661822250847, 134.67822001303944,
    };
    static const double phases[] = {
        4.426550602146583, 5.9208071049311704, 4.1803285785449313,
        0.83772534423663292, 3.1266085203721516, 3.0999325572444016,
        3.1414204691101242, 6.0198967567660731, 2.1976068708837602,
        1.4052828017671963, 3.2787063738878914, 4.0265534025003769,
        5.8975922955027755, 3.6550592280634482, 1.6819936910311757,
        5.8389850865346604, 3.088034787366353, 4.2440294317825424,
        2.9895243577855242, 1.3626345659301293,
    };
    ops_capture_t capture;
    capture_init(&capture);
    synth_noisy_tone(&capture, 120.0, 32.0, 0.03, 0.0, 0.04,
                     frequencies, phases, sizeof(frequencies) / sizeof(frequencies[0]));
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.present);
    assert(diagnostics.autocorrelation_peak >= 0.3);
    assert(diagnostics.autocorrelation_confirmed);
}

static void test_phase_confirmed_low_snr_branch(void) {
    static const double frequencies[] = {
        118.47421132494287, 191.72743728643118, 57.074655324178835,
        191.42445767191973, 85.075852485751071, 103.69551697842013,
        171.22633316801378, 101.33625577364994, 124.78214584140093,
        37.602371911592414, 158.8366891486927, 122.86993330761946,
        88.065196655348387, 164.66759347254353, 83.633536491704717,
        108.7341475432688, 55.384963440276515, 100.31986873667059,
        66.977025192916983, 76.806327853788872,
    };
    static const double phases[] = {
        4.7122901441167304, 1.7609670001523308, 3.0469993194306682,
        6.1590296147517787, 6.0392071762085813, 4.5516808280577914,
        3.3989046528378872, 1.7388767614049288, 1.0088946151077967,
        6.0911315949973126, 3.2409107172406784, 0.72763604631643763,
        3.9155156647755027, 4.8775699580696319, 3.8496607306130941,
        5.7606295860868686, 0.24864326545119397, 3.3195405732729362,
        2.8846293445203357, 0.3915553570612188,
    };
    ops_capture_t capture;
    capture_init(&capture);
    synth_noisy_tone(&capture, 120.0, 32.0, 0.002, 0.002, 0.03,
                     frequencies, phases, sizeof(frequencies) / sizeof(frequencies[0]));
    ops_spin_scratch_t scratch;
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    assert(run_spin(&capture, 120.0, 5.0, NULL, &scratch, &result,
                    &diagnostics) == OPS_SPIN_STATUS_OK);
    assert(result.present);
    assert(diagnostics.phase_attempted);
    assert(result.phase_confirmed);
    assert(result.phase_method != OPS_SPIN_PHASE_NONE);
}

int main(void) {
    test_synthetic_bin_and_result_are_deterministic();
    test_expected_spin_prior_is_typed_candidate_context();
    test_zero_dc_and_conjugate_are_rejected();
    test_clipped_input_retains_clipped_validity();
    test_seam_edges_and_saturation_are_explicit();
    test_missing_metadata_and_short_input_are_explicit();
    test_seam_band_edges_constant_carrier_and_short_window();
    test_competing_tones_and_prior_change_selection();
    test_marginal_autocorrelation_branch();
    test_phase_confirmed_low_snr_branch();
    puts("spin processing tests passed");
    return 0;
}
