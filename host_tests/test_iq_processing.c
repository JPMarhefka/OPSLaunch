/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"

#include <assert.h>
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#define OPS_TEST_PI 3.14159265358979323846

#ifdef OPS_IQ_TEST_HOOKS
extern bool ops_iq_test_local_max(float left_real,
                                  float left_imag,
                                  float current_real,
                                  float current_imag,
                                  float right_real,
                                  float right_imag);
extern bool ops_iq_test_peak_better(uint16_t lhs_bin,
                                    float lhs_real,
                                    float lhs_imag,
                                    uint16_t rhs_bin,
                                    float rhs_real,
                                    float rhs_imag);
extern bool ops_iq_test_power_near(double lhs, double rhs);
extern void ops_iq_test_accumulate(uint64_t *total, uint64_t elapsed);
#endif

#ifdef ESP_PLATFORM
#ifdef OPS_DEVICE_IQ_PROCESSOR
static ops_iq_float_sample_t esp_iq_filtered_i[OPS_IQ_SAMPLE_COUNT];
static ops_iq_float_sample_t esp_iq_filtered_q[OPS_IQ_SAMPLE_COUNT];
static ops_iq_float_sample_t esp_iq_work[OPS_IQ_SAMPLE_COUNT + 54u];
static double esp_iq_hann[OPS_IQ_STANDARD_WINDOW_SAMPLES];
static double esp_iq_fft_step_real[12u];
static double esp_iq_fft_step_imag[12u];
#else
static ops_spin_sample_t esp_filtered_i[OPS_IQ_SAMPLE_COUNT];
static ops_spin_sample_t esp_filtered_q[OPS_IQ_SAMPLE_COUNT];
static ops_spin_sample_t esp_work[OPS_IQ_SAMPLE_COUNT + 54u];
#endif
#endif

static void init_scratch(ops_spin_scratch_t *scratch) {
    *scratch = (ops_spin_scratch_t){0};
#ifdef ESP_PLATFORM
#ifdef OPS_DEVICE_IQ_PROCESSOR
    scratch->iq_filtered_i = esp_iq_filtered_i;
    scratch->iq_filtered_q = esp_iq_filtered_q;
    scratch->iq_work = esp_iq_work;
    scratch->iq_hann = esp_iq_hann;
    scratch->iq_fft_step_real = esp_iq_fft_step_real;
    scratch->iq_fft_step_imag = esp_iq_fft_step_imag;
#else
    scratch->filtered_i = esp_filtered_i;
    scratch->filtered_q = esp_filtered_q;
    scratch->work = esp_work;
#endif
#endif
}

static void make_tone(ops_capture_t *capture, unsigned ball_bin, unsigned club_bin) {
    memset(capture, 0, sizeof(*capture));
    capture->valid = true;
    capture->i_valid = true;
    capture->q_valid = true;
    capture->i_count = OPS_IQ_SAMPLE_COUNT;
    capture->q_count = OPS_IQ_SAMPLE_COUNT;
    capture->sample_rate_hz = OPS_IQ_SAMPLE_RATE_HZ;
    for (unsigned n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        double ball_phase = 2.0 * OPS_TEST_PI * (double)ball_bin * (double)n /
                            (double)OPS_IQ_FFT_SIZE;
        double club_phase = 2.0 * OPS_TEST_PI * (double)club_bin * (double)n /
                            (double)OPS_IQ_FFT_SIZE;
        double i = 2048.0 + 600.0 * cos(ball_phase) + 240.0 * cos(club_phase);
        double q = 2048.0 + 600.0 * sin(ball_phase) + 240.0 * sin(club_phase);
        capture->i[n] = (uint16_t)lround(i);
        capture->q[n] = (uint16_t)lround(q);
    }
}

static void make_ball_with_single_club_window(ops_capture_t *capture,
                                               unsigned ball_bin,
                                               unsigned club_bin) {
    make_tone(capture, ball_bin, ball_bin);
    for (unsigned n = 0u; n < 128u; ++n) {
        double club_phase = 2.0 * OPS_TEST_PI * (double)club_bin * (double)n /
                            (double)OPS_IQ_FFT_SIZE;
        double ball_phase = 2.0 * OPS_TEST_PI * (double)ball_bin * (double)n /
                            (double)OPS_IQ_FFT_SIZE;
        double i = 2048.0 + 600.0 * cos(ball_phase) + 240.0 * cos(club_phase);
        double q = 2048.0 + 600.0 * sin(ball_phase) + 240.0 * sin(club_phase);
        capture->i[n] = (uint16_t)lround(i);
        capture->q[n] = (uint16_t)lround(q);
    }
}

static void count_service(void *context) {
    unsigned *count = context;
    ++*count;
}

typedef struct {
    uint64_t clock_ticks;
    unsigned iq_begin_count;
    unsigned iq_end_count;
    unsigned iq_fft_count;
    unsigned iq_coefficients_count;
    uint32_t iq_coefficient_values;
    unsigned iq_peakscan_count;
    uint32_t iq_fft_windows;
    uint32_t iq_peakscan_power_evaluations;
    int iq_end_status;
} iq_trace_state_t;

static uint64_t iq_trace_clock(void *context) {
    iq_trace_state_t *state = context;
    return ++state->clock_ticks;
}

static void observe_iq_trace(void *context,
                             const ops_algorithm_trace_event_t *event) {
    iq_trace_state_t *state = context;
    assert(event != NULL);
    if (strcmp(event->stage, "iq_total") == 0) {
        if (event->type == OPS_ALGORITHM_TRACE_BEGIN)
            ++state->iq_begin_count;
        else if (event->type == OPS_ALGORITHM_TRACE_END) {
            ++state->iq_end_count;
            state->iq_end_status = event->status;
        }
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE &&
               strcmp(event->stage, "iq_coefficients") == 0) {
        ++state->iq_coefficients_count;
        state->iq_coefficient_values = event->count;
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE &&
               strcmp(event->stage, "iq_fft") == 0) {
        ++state->iq_fft_count;
        state->iq_fft_windows = event->count;
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE &&
               strcmp(event->stage, "iq_peakscan") == 0) {
        ++state->iq_peakscan_count;
        state->iq_peakscan_power_evaluations = event->count;
    }
}

static uint64_t regressing_clock(void *context) {
    uint64_t *now = context;
    return (*now)--;
}

static void test_device_iq_selects_native_ball_and_club(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    capture.clipping_known = true;
    capture.clipped = false;
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_OK);
    assert(result.ball_speed_mph.present);
    assert(result.club_speed_mph.present);
    assert(result.ball_speed_mph.source == OPS_SOURCE_OPS243_IQ);
    assert(result.club_speed_mph.source == OPS_SOURCE_OPS243_IQ);
    assert(fabs(result.ball_speed_mph.value - 110.7862) < 0.2);
    assert(fabs(result.club_speed_mph.value - 76.368) < 0.2);
    assert(result.ball_speed_mph.confidence_present);
    assert(result.club_speed_mph.confidence_present);
    assert(result.smash_factor.confidence_present);
    assert(isfinite(result.ball_speed_mph.confidence));
    assert(isfinite(result.club_speed_mph.confidence));
    assert(isfinite(result.smash_factor.confidence));
    assert(result.ball_speed_mph.confidence >= 0.0f &&
           result.ball_speed_mph.confidence <= 1.0f);
    assert(result.club_speed_mph.confidence >= 0.0f &&
           result.club_speed_mph.confidence <= 1.0f);
    assert(fabsf(result.smash_factor.confidence -
                 fminf(result.ball_speed_mph.confidence,
                       result.club_speed_mph.confidence)) < 1e-6f);
    assert(result.ball_speed_mph.confidence >= result.club_speed_mph.confidence);
    assert(diagnostics.standard_window_count == 32u);
    assert(diagnostics.overlap_window_count == 125u);
    assert(diagnostics.source == OPS_SOURCE_OPS243_IQ);
}

static void test_device_iq_leaves_confidence_unavailable_without_independent_club_support(void) {
    ops_capture_t capture;
    make_ball_with_single_club_window(&capture, 1088u, 750u);
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_OK);
    assert(result.ball_speed_mph.present);
    assert(result.club_speed_mph.present);
    assert(!result.club_speed_mph.confidence_present);
    assert(!result.smash_factor.confidence_present);
}

static void test_device_iq_rejects_incomplete_capture(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.i_valid = true;
    capture.q_valid = true;
    capture.i_count = OPS_IQ_SAMPLE_COUNT - 1u;
    capture.q_count = OPS_IQ_SAMPLE_COUNT;
    capture.sample_rate_hz = OPS_IQ_SAMPLE_RATE_HZ;
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_INVALID_INPUT);
    assert(!result.ball_speed_mph.present);
    assert(diagnostics.rejection_reason == OPS_IQ_REJECT_SAMPLE_COUNT);
}

static void test_device_iq_rejects_unsupported_sample_rate(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    capture.sample_rate_hz = 29000u;
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_IQ_REJECT_SAMPLE_METADATA);
    assert(!result.ball_speed_mph.present);
}

static void test_device_iq_rejects_missing_source_flags(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    capture.q_valid = false;
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_IQ_REJECT_SOURCE_FLAGS);
    assert(!result.ball_speed_mph.present);
}

static void test_device_iq_rejects_one_or_two_window_transient(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    /* A short outbound burst can leak into two adjacent standard windows,
       but it cannot satisfy the support3 independent-window qualification. */
    for (unsigned n = 256u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        capture.i[n] = 2048u;
        capture.q[n] = 2048u;
    }
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_REJECTED);
    assert(diagnostics.rejection_reason == OPS_IQ_REJECT_NO_SUPPORT);
    assert(!result.ball_speed_mph.present);
}

#ifdef ESP_PLATFORM
static void test_device_iq_rejects_missing_esp_scratch(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    ops_spin_scratch_t scratch = {0};
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_INVALID_ARGUMENT);
    assert(diagnostics.rejection_reason == OPS_IQ_REJECT_SCRATCH);
    assert(!result.ball_speed_mph.present);
}
#endif

static void test_device_iq_suppresses_known_clipping_but_preserves_unknown(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    capture.clipping_known = true;
    capture.clipped = true;
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_REJECTED);
    assert(diagnostics.rejection_reason == OPS_IQ_REJECT_KNOWN_CLIPPING);
    assert(diagnostics.clipping_known && diagnostics.clipped);
    assert(!result.ball_speed_mph.present);

    capture.clipping_known = false;
    capture.clipped = false;
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, NULL) ==
           OPS_IQ_STATUS_OK);
    assert(!diagnostics.clipping_known && !diagnostics.clipped);
    assert(result.ball_speed_mph.confidence_present);
    assert(result.ball_speed_mph.confidence <= 0.74f);
    if (result.club_speed_mph.present)
        assert(!result.club_speed_mph.confidence_present ||
               result.club_speed_mph.confidence <= 0.74f);
}

static void test_device_iq_services_bounded_fft_work(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    unsigned service_calls = 0u;
    ops_algorithm_trace_t trace = {
        .service = count_service,
        .context = &service_calls,
    };
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, &trace) ==
           OPS_IQ_STATUS_OK);
    assert(service_calls > 0u && service_calls <= 64u);
}

static void test_device_iq_emits_bounded_stage_trace(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    iq_trace_state_t state = {0};
    ops_algorithm_trace_t trace = {
        .clock = iq_trace_clock,
        .observe = observe_iq_trace,
        .context = &state,
    };
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, &trace) ==
           OPS_IQ_STATUS_OK);
    assert(state.iq_begin_count == 1u);
    assert(state.iq_end_count == 1u);
    assert(state.iq_end_status == OPS_IQ_STATUS_OK);
    assert(state.iq_fft_count == 1u);
    assert(state.iq_fft_windows == diagnostics.overlap_window_count);
    assert(state.iq_coefficients_count == 1u);
    assert(state.iq_coefficient_values == 152u);
    assert(state.iq_peakscan_count == 1u);
#if defined(ESP_PLATFORM) && defined(OPS_DEVICE_IQ_PROCESSOR)
    /* The target float path scans only outbound bins: inbound peaks are not
       consumed by the support-qualified compact result. */
    assert(state.iq_peakscan_power_evaluations == 237250u);
#else
    /* The host/reference path retains both directions for algorithm parity:
       1,898 outbound plus 1,897 inbound unique bins per window across the
       frozen 125 overlap windows. */
    assert(state.iq_peakscan_power_evaluations == 474375u);
#endif
}

static void test_device_iq_timing_requires_a_monotonic_clock(void) {
    ops_capture_t capture;
    make_tone(&capture, 1088u, 750u);
    ops_spin_scratch_t scratch;
    init_scratch(&scratch);
    ops_shot_result_t result = {0};
    ops_iq_diagnostics_t diagnostics = {0};
    ops_algorithm_trace_t no_clock = {
        .capture_id = 91u,
        .timing = &diagnostics.timing,
    };
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, &no_clock) ==
           OPS_IQ_STATUS_OK);
    assert(diagnostics.timing.valid_mask == 0u);

    uint64_t now = 100u;
    memset(&diagnostics, 0, sizeof(diagnostics));
    ops_algorithm_trace_t regressing = {
        .clock = regressing_clock,
        .context = &now,
        .capture_id = 92u,
        .timing = &diagnostics.timing,
    };
    assert(ops_process_iq(&capture, &scratch, &result, &diagnostics, &regressing) ==
           OPS_IQ_STATUS_OK);
    assert(diagnostics.timing.valid_mask == 0u);
}

#ifdef OPS_IQ_TEST_HOOKS
static void test_device_iq_timing_accumulation_overflow_is_absent(void) {
    uint64_t total = UINT64_MAX - 1u;
    ops_iq_test_accumulate(&total, 2u);
    assert(total == UINT64_MAX);
    total = 7u;
    ops_iq_test_accumulate(&total, UINT64_MAX);
    assert(total == UINT64_MAX);
}
#endif

#ifdef OPS_IQ_TEST_HOOKS
static bool reference_power_near(double lhs, double rhs) {
    if (!isfinite(lhs) || !isfinite(rhs))
        return false;
    double lhs_abs = lhs < 0.0 ? -lhs : lhs;
    double rhs_abs = rhs < 0.0 ? -rhs : rhs;
    double scale = 1.0;
    if (lhs_abs > scale)
        scale = lhs_abs;
    if (rhs_abs > scale)
        scale = rhs_abs;
    double difference = lhs >= rhs ? lhs - rhs : rhs - lhs;
    return difference <= 32.0 * DBL_EPSILON * scale;
}

static uint64_t next_test_random(uint64_t *state) {
    *state = *state * UINT64_C(6364136223846793005) + UINT64_C(1);
    return *state;
}

static void test_device_iq_power_near_is_conservative_and_bounded(void) {
    const double binades[] = {
        1.0, nextafter(1.0, 2.0), 2.0, nextafter(2.0, 4.0),
        4.0, nextafter(4.0, 8.0), 8.0, nextafter(8.0, 16.0),
        9.0, nextafter(9.0, INFINITY),
    };
    for (size_t index = 0u; index < sizeof(binades) / sizeof(binades[0]); ++index) {
        for (size_t other = 0u; other < sizeof(binades) / sizeof(binades[0]); ++other) {
            bool reference = reference_power_near(binades[index], binades[other]);
            bool screened = ops_iq_test_power_near(binades[index], binades[other]);
            assert(!reference || screened);
        }
    }

    double threshold_beyond = 9.0;
    for (unsigned index = 0u; index < 65u; ++index)
        threshold_beyond = nextafter(threshold_beyond, INFINITY);
    assert(!ops_iq_test_power_near(9.0, threshold_beyond));
    assert(ops_iq_test_power_near(9.0, nextafter(9.0, INFINITY)));

    uint64_t random = UINT64_C(0x1d872b41);
    for (unsigned index = 0u; index < 10000u; ++index) {
        int exponent = (int)(next_test_random(&random) % 1020u) - 10;
        double fraction = (double)(next_test_random(&random) >> 11) /
                          (double)(UINT64_C(1) << 53);
        double lhs = ldexp(1.0 + fraction, exponent);
        double rhs = lhs;
        unsigned steps = (unsigned)(next_test_random(&random) % 130u);
        for (unsigned step = 0u; step < steps; ++step)
            rhs = nextafter(rhs, INFINITY);
        assert(!reference_power_near(lhs, rhs) ||
               ops_iq_test_power_near(lhs, rhs));
    }

    /* The fallback domain remains exact and rejects nonfinite input. */
    assert(ops_iq_test_power_near(0.0, nextafter(0.0, INFINITY)));
    assert(ops_iq_test_power_near(-4.0, -4.0));
    assert(!ops_iq_test_power_near(INFINITY, INFINITY));
    assert(!ops_iq_test_power_near(NAN, 1.0));
}

static void test_device_iq_preserves_adversarial_hypot_ties(void) {
    /* The center power is just larger than the left power in binary64, but
       both magnitudes round to 4.5 under the original hypot comparison.
       The strict local-max rule must therefore reject the center bin. */
    assert(!ops_iq_test_local_max(4.5f, 0.0f,
                                  4.5f, 0x1p-24f,
                                  0.0f, 0.0f));

    /* The same equal-rounded magnitudes must use the original lower-bin
       tie policy even though their powers differ. */
    assert(ops_iq_test_peak_better(100u, 4.5f, 0.0f,
                                   200u, 4.5f, 0x1p-24f));
    assert(!ops_iq_test_peak_better(200u, 4.5f, 0x1p-24f,
                                    100u, 4.5f, 0.0f));

    /* The threshold remains inclusive at an equal-rounded magnitude. */
    assert(ops_iq_test_local_max(0.0f, 0.0f,
                                 3.0f, 0.0f,
                                 0.0f, 0.0f));
}
#endif

int main(void) {
    test_device_iq_selects_native_ball_and_club();
    test_device_iq_leaves_confidence_unavailable_without_independent_club_support();
    test_device_iq_rejects_incomplete_capture();
    test_device_iq_rejects_unsupported_sample_rate();
    test_device_iq_rejects_missing_source_flags();
    test_device_iq_rejects_one_or_two_window_transient();
    test_device_iq_suppresses_known_clipping_but_preserves_unknown();
    test_device_iq_services_bounded_fft_work();
    test_device_iq_emits_bounded_stage_trace();
    test_device_iq_timing_requires_a_monotonic_clock();
#ifdef OPS_IQ_TEST_HOOKS
    test_device_iq_timing_accumulation_overflow_is_absent();
    test_device_iq_power_near_is_conservative_and_bounded();
    test_device_iq_preserves_adversarial_hypot_ties();
#endif
#ifdef ESP_PLATFORM
    test_device_iq_rejects_missing_esp_scratch();
#endif
    puts("IQ processing unit tests passed");
    return 0;
}
