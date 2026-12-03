/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static bool near(double actual, double expected) {
    double absolute = fabs(actual - expected);
    double relative = expected == 0.0 ? absolute : absolute / fabs(expected);
    return absolute <= 1.0e-5 || relative <= 5.0e-4;
}

static ops_capture_t capture_with_speeds(const float *speeds,
                                         const float *magnitudes,
                                         size_t count) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.clipped = false;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    capture.sz_count = (uint16_t)count;
    for (size_t i = 0; i < count; ++i) {
        capture.sz[i].time_offset_us = (uint32_t)(i * 1000u);
        capture.sz[i].speed_count = 1u;
        capture.sz[i].magnitude_count = 1u;
        capture.sz[i].unit = OPS_UNIT_MPH;
        capture.sz[i].speed[0] = speeds[i];
        capture.sz[i].magnitude[0] = magnitudes[i];
    }
    return capture;
}

static void set_record(ops_capture_t *capture,
                       uint16_t record_index,
                       uint32_t time_offset_us,
                       const float *speeds,
                       const float *magnitudes,
                       uint8_t count) {
    ops_sz_record_t *record = &capture->sz[record_index];
    *record = (ops_sz_record_t){0};
    record->time_offset_us = time_offset_us;
    record->speed_count = count;
    record->magnitude_count = count;
    record->unit = OPS_UNIT_MPH;
    for (uint8_t i = 0u; i < count; ++i) {
        record->speed[i] = speeds[i];
        record->magnitude[i] = magnitudes[i];
    }
}

static ops_process_status_t process_capture(ops_capture_t *capture,
                                            ops_club_type_t club_type,
                                            ops_shot_result_t *result,
                                            ops_shot_diagnostics_t *diagnostics,
                                            ops_shot_scratch_t *scratch) {
    ops_shot_config_t config;
    ops_shot_config_default(&config);
    /* These legacy-oracle tests opt in explicitly; production defaults must
       reject sparse captures rather than silently publish a bucket speed. */
    config.allow_legacy_sparse_ball_selection = true;
    return ops_process_sz(capture, club_type, &config, scratch, result, diagnostics);
}

static void test_sparse_default_is_diagnostic_only(void) {
    const float speeds[] = {-120.2f, -120.1f};
    const float magnitudes[] = {10.0f, 20.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 2u);
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, NULL, &scratch, &result,
                          &diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(!result.ball_speed_mph.present);
    assert(diagnostics.legacy_ball_stage_present);
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_REJECTED_NO_TRACK);
    assert(diagnostics.rejection_reason == OPS_REJECT_NO_COHERENT_TRACK);
}

static void count_service(void *context) {
    uint32_t *count = context;
    ++*count;
}

static uint64_t dense_trace_clock(void *context) {
    (void)context;
    return 0u;
}

static void test_dense_histogram_work_is_bounded(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    capture.sz_count = OPS_SZ_MAX_RECORDS;
    for (uint16_t record = 0u; record < capture.sz_count; ++record) {
        capture.sz[record].time_offset_us = (uint32_t)record * 500u;
        capture.sz[record].speed_count = OPS_SZ_MAX_PEAKS;
        capture.sz[record].magnitude_count = OPS_SZ_MAX_PEAKS;
        capture.sz[record].unit = OPS_UNIT_MPH;
        for (uint8_t peak = 0u; peak < OPS_SZ_MAX_PEAKS; ++peak) {
            capture.sz[record].speed[peak] =
                -(100.0f + (float)(peak % 2u) * 0.2f);
            capture.sz[record].magnitude[peak] = (float)(peak + 1u);
        }
    }
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    uint32_t service_calls = 0u;
    const ops_algorithm_trace_t trace = {
        .clock = dense_trace_clock,
        .service = count_service,
        .context = &service_calls,
    };
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, NULL, &scratch,
                                 &result, &diagnostics, &trace) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.normalized_candidate_count == OPS_SZ_MAX_CANDIDATES);
#ifdef ESP_PLATFORM
    /* The old ESP direct histogram rescanned all 1,600 candidates for each
       candidate, generating roughly 40k service calls.  Same-record bounded
       checks keep this comfortably linear. */
    assert(service_calls < 1000u);
#endif
    /* The coherent-track selector is deliberately exercised by this dense
       capture too; its shared cooperative budget must not leave the device
       task with zero checkpoints for the new quadratic audit. */
    assert(service_calls > 0u);

    /* Out-of-range rounded buckets cannot use the fixed ESP counter workspace.
       Keep their finite legacy semantics, but ensure the exceptional
       quadratic fallback has its own coarse cooperative budget rather than
       inheriting the common-path 64-operation checkpoint. */
    for (uint16_t record = 0u; record < capture.sz_count; ++record) {
        for (uint8_t peak = 0u; peak < OPS_SZ_MAX_PEAKS; ++peak)
            capture.sz[record].speed[peak] =
                -(400.0f + (float)(peak % 2u) * 0.2f);
    }
    service_calls = 0u;
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, NULL, &scratch,
                                 &result, &diagnostics, &trace) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.normalized_candidate_count == OPS_SZ_MAX_CANDIDATES);
#ifdef ESP_PLATFORM
    /* A coarse fallback budget is still serviceable, without ~one callback
       per 64 inner-scan operations. */
    assert(service_calls < 1000u);
#endif
}

static void test_ball_fastest_repeated_bucket_and_timestamp(void) {
    const float speeds[] = {-61.4f, -80.4f, -80.4f, -80.4f, -81.1f, -50.0f};
    const float magnitudes[] = {10.0f, 10.0f, 30.0f, 20.0f, 99.0f, 50.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 6u);
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    ops_shot_config_t config;
    ops_shot_config_default(&config);
    config.allow_legacy_sparse_ball_selection = true;

    ops_process_status_t status = ops_process_sz(
        &capture, OPS_CLUB_UNKNOWN, &config, &scratch, &result, &diagnostics);

    assert(status == OPS_PROCESS_STATUS_OK);
    assert(result.ball_speed_mph.present);
    assert(result.ball_speed_mph.validity == OPS_VALIDITY_VALID);
    assert(fabs(result.ball_speed_mph.value - 81.1) < 1.0e-5);
    assert(diagnostics.ball_bucket_mph == 80);
    assert(diagnostics.ball_bucket_count == 3u);
    assert(diagnostics.ball_timestamp_us == 4000u);
    assert(diagnostics.normalized_candidate_count == 6u);
}

static void test_ball_bucket_support_counts_distinct_records(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;

    /* Two near-identical peaks from one record must not outrank a lower
       bucket supported by two independent records.  The peak order is
       intentionally unsorted to keep support tied to source records. */
    const float duplicate_record_speeds[] = {-145.2f, -145.1f};
    const float duplicate_record_magnitudes[] = {30.0f, 20.0f};
    set_record(&capture, 0u, 1000u, duplicate_record_speeds,
               duplicate_record_magnitudes, 2u);
    const float lower_first_speeds[] = {-100.1f, 200.0f};
    const float lower_second_speed[] = {-100.2f};
    const float lower_first_magnitudes[] = {10.0f, 10.0f};
    const float lower_magnitude[] = {10.0f};
    set_record(&capture, 1u, 2000u, lower_first_speeds,
               lower_first_magnitudes, 2u);
    set_record(&capture, 2u, 3000u, lower_second_speed, lower_magnitude, 1u);
    capture.sz_count = 3u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_bucket_mph == 100);
    assert(diagnostics.ball_bucket_count == 2u);
    assert(near(result.ball_speed_mph.value, 100.2));
    assert(diagnostics.ball_selected_record_index == 2u);
}

static void test_one_record_bucket_is_not_repeated_support(void) {
    const float speeds[] = {-120.2f, -120.1f};
    const float magnitudes[] = {10.0f, 20.0f};
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    set_record(&capture, 0u, 1000u, speeds, magnitudes, 2u);
    capture.sz_count = 1u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_bucket_mph == 120);
    assert(diagnostics.ball_bucket_count == 1u);
    assert(near(result.ball_speed_mph.value, 120.2));
}

static void test_coherent_track_outranks_weak_fast_artifact(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    for (uint16_t i = 0u; i < 16u; ++i) {
        float speeds[3] = {0.0f, 0.0f, 0.0f};
        float magnitudes[3] = {0.0f, 0.0f, 0.0f};
        uint8_t count = 1u;
        if (i < 5u) {
            speeds[0] = -70.0f;
            magnitudes[0] = 70.0f;
        } else {
            speeds[0] = -(100.0f + (float)(i % 3u) * 0.4f);
            magnitudes[0] = 100.0f;
            if (i < 9u) {
                speeds[count] = -200.0f;
                magnitudes[count++] = 5.0f;
            }
        }
        set_record(&capture, i, (uint32_t)i * 1000u, speeds, magnitudes, count);
    }
    capture.sz_count = 16u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics,
                           &scratch) == OPS_PROCESS_STATUS_OK);
    assert(result.ball_speed_mph.present);
    assert(near(result.ball_speed_mph.value, 100.4));
    assert(near(diagnostics.legacy_ball_stage_speed_mph, 200.0));
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_COHERENT_TRACK);
    assert(diagnostics.ball_track_record_count >= OPS_SZ_BALL_TRACK_MIN_RECORDS);
    assert(diagnostics.ball_track_alternative_count == 1u);
    assert(diagnostics.ball_track_strength_ratio > 0.9f);
}

static void test_coherent_fast_track_is_not_capped(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    for (uint16_t i = 0u; i < 16u; ++i) {
        float speeds[2] = {0.0f, 0.0f};
        float magnitudes[2] = {0.0f, 0.0f};
        uint8_t count = 1u;
        if (i < 5u) {
            speeds[0] = -150.0f;
            magnitudes[0] = 70.0f;
        } else {
            speeds[0] = -210.0f - (float)(i % 2u) * 0.5f;
            magnitudes[0] = 100.0f;
        }
        set_record(&capture, i, (uint32_t)i * 1000u, speeds, magnitudes, count);
    }
    capture.sz_count = 16u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics,
                           &scratch) == OPS_PROCESS_STATUS_OK);
    assert(result.ball_speed_mph.present);
    assert(result.ball_speed_mph.value > 209.0);
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_COHERENT_TRACK);
}

static void test_single_coherent_track_is_rejected_as_ambiguous(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    for (uint16_t i = 0u; i < 16u; ++i) {
        float speed = -78.0f - (float)(i % 2u) * 0.2f;
        float magnitude = 100.0f;
        set_record(&capture, i, (uint32_t)i * 1000u, &speed, &magnitude, 1u);
    }
    capture.sz_count = 16u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics,
                           &scratch) == OPS_PROCESS_STATUS_OK);
    assert(!result.ball_speed_mph.present);
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_REJECTED_NO_PAIR);
    assert(diagnostics.rejection_reason == OPS_REJECT_NO_BALL_CLUB_PAIR);
}

static void test_rising_single_track_is_not_two_tracks(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    for (uint16_t i = 0u; i < 40u; ++i) {
        float speed = -(100.0f + (float)i * 0.5f);
        float magnitude = 100.0f;
        set_record(&capture, i, (uint32_t)i * 1000u, &speed, &magnitude, 1u);
    }
    capture.sz_count = 40u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics,
                           &scratch) == OPS_PROCESS_STATUS_OK);
    assert(!result.ball_speed_mph.present);
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_REJECTED_NO_PAIR);
    assert(diagnostics.rejection_reason == OPS_REJECT_NO_BALL_CLUB_PAIR);
}

static void test_later_slower_track_is_not_club_context(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    for (uint16_t i = 0u; i < 40u; ++i) {
        float speed = i < 20u ? -100.0f : -70.0f;
        float magnitude = 100.0f;
        set_record(&capture, i, (uint32_t)i * 1000u, &speed, &magnitude, 1u);
    }
    capture.sz_count = 40u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics,
                           &scratch) == OPS_PROCESS_STATUS_OK);
    assert(!result.ball_speed_mph.present);
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_REJECTED_NO_PAIR);
    assert(diagnostics.rejection_reason == OPS_REJECT_NO_BALL_CLUB_PAIR);
}

static void test_short_preimpact_club_pairs_long_ball_without_score_match(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 100.0;
    capture.trigger_time_s = 100.026;
    for (uint16_t i = 0u; i < 20u; ++i) {
        float speed = i < 4u ? -71.0f : -105.0f;
        float magnitude = i < 4u ? 12.0f : 100.0f;
        set_record(&capture, i, (uint32_t)i * 1000u, &speed, &magnitude, 1u);
    }
    capture.sz_count = 20u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics,
                           &scratch) == OPS_PROCESS_STATUS_OK);
    assert(result.ball_speed_mph.present);
    assert(near(result.ball_speed_mph.value, 105.0));
    assert(diagnostics.ball_selection_path == OPS_BALL_SELECTION_COHERENT_TRACK);
    assert(diagnostics.ball_track_alternative_count == 1u);
}

static void test_direction_zero_and_missing_data_are_explicit(void) {
    const float speeds[] = {0.0f, 12.0f, -42.0f};
    const float magnitudes[] = {1.0f, 2.0f, 3.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 3u);
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    ops_shot_config_t config;
    ops_shot_config_default(&config);
    config.allow_legacy_sparse_ball_selection = true;

    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, &config, &scratch, &result,
                          &diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ignored_zero_count == 1u);
    assert(diagnostics.ignored_direction_count == 1u);
    assert(result.ball_speed_mph.present);

    capture.sz[2].speed[0] = 42.0f;
    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, &config, &scratch, &result,
                          &diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(!result.ball_speed_mph.present);
    assert(result.ball_speed_mph.validity == OPS_VALIDITY_INSUFFICIENT_DATA);
    assert(diagnostics.rejection_reason == OPS_REJECT_NO_OUTBOUND_CANDIDATE);
}

static void test_clipping_preserves_stages_but_blocks_product_speed(void) {
    const float speeds[] = {-40.0f, -79.0f, -79.0f};
    const float magnitudes[] = {20.0f, 20.0f, 25.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 3u);
    capture.clipped = true;
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    ops_shot_config_t config;
    ops_shot_config_default(&config);
    config.allow_legacy_sparse_ball_selection = true;

    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, &config, &scratch, &result,
                          &diagnostics) == OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_stage_present);
    assert(!result.ball_speed_mph.present);
    assert(result.ball_speed_mph.validity == OPS_VALIDITY_CLIPPED_INPUT);
    assert(result.impact_time_us.present);
    assert(result.impact_time_us.validity == OPS_VALIDITY_VALID);
}

static void test_invalid_bounds_and_nulls_do_not_fabricate_metrics(void) {
    const float speeds[] = {-42.0f};
    const float magnitudes[] = {3.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 1u);
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    capture.sz_count = OPS_SZ_MAX_RECORDS + 1u;

    assert(ops_process_sz(&capture, OPS_CLUB_UNKNOWN, NULL, &scratch, &result,
                          &diagnostics) == OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(!result.ball_speed_mph.present);
    assert(result.ball_speed_mph.validity == OPS_VALIDITY_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_REJECT_RECORD_COUNT);
    assert(ops_process_sz(NULL, OPS_CLUB_UNKNOWN, NULL, &scratch, &result,
                          &diagnostics) == OPS_PROCESS_STATUS_INVALID_ARGUMENT);
    assert(diagnostics.rejection_reason == OPS_REJECT_NULL_INPUT);
}

static void test_ties_even_max_fallback_and_boundaries(void) {
    const float speeds[] = {-10.5f, -11.5f, -80.0f};
    const float magnitudes[] = {1.0f, 2.0f, 5.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 3u);
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_bucket_mph == 80);
    assert(diagnostics.ball_bucket_count == 1u);
    assert(near(result.ball_speed_mph.value, 80.0));

    const float boundary_speeds[] = {-78.0f, -80.0f, -83.0f, -80.0f};
    const float boundary_magnitudes[] = {10.0f, 11.0f, 12.0f, 13.0f};
    capture = capture_with_speeds(boundary_speeds, boundary_magnitudes, 4u);
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_bucket_mph == 80);
    assert(near(result.ball_speed_mph.value, 80.0));
    /* The +3 mph timestamp candidate is outside the ±3 selector only when
       its distance is strictly greater; the exact boundary is accepted. */
    assert(diagnostics.ball_timestamp_us == 3000u);

    /* 14.5 is bucket 14 under ties-to-even but bucket 15 under half-away.
       The exact bucket and the ±2 mph winner therefore both change. */
    const float ties_even_speeds[] = {-14.5f, -14.5f, -16.5f};
    const float ties_even_magnitudes[] = {1.0f, 2.0f, 3.0f};
    capture = capture_with_speeds(ties_even_speeds, ties_even_magnitudes, 3u);
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_bucket_mph == 14);
    assert(near(result.ball_speed_mph.value, 14.5));

    /* The +2 mph candidate is included; moving it just outside changes the
       selected result.  This makes the inclusive bound outcome-determining. */
    const float plus_two_speeds[] = {-100.0f, -100.0f, -102.0f};
    const float plus_two_magnitudes[] = {1.0f, 2.0f, 3.0f};
    capture = capture_with_speeds(plus_two_speeds, plus_two_magnitudes, 3u);
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(near(result.ball_speed_mph.value, 102.0));
    capture.sz[2].speed[0] = -102.01f;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(near(result.ball_speed_mph.value, 100.0));

    /* The +3 mph timestamp candidate wins at the inclusive edge, then fails
       the timestamp match when moved just outside it. */
    const float plus_three_speeds[] = {-80.0f, -80.0f, -83.0f};
    const float plus_three_magnitudes[] = {1.0f, 2.0f, 99.0f};
    capture = capture_with_speeds(plus_three_speeds, plus_three_magnitudes, 3u);
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_timestamp_candidate_index == 2u);
    capture.sz[2].speed[0] = -83.01f;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_timestamp_candidate_index != 2u);

    const float minus_three_speeds[] = {-80.0f, -80.0f, -77.0f};
    const float minus_three_magnitudes[] = {1.0f, 2.0f, 99.0f};
    capture = capture_with_speeds(minus_three_speeds, minus_three_magnitudes, 3u);
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_timestamp_candidate_index == 2u);
    capture.sz[2].speed[0] = -76.99f;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_timestamp_candidate_index != 2u);
}

static void test_magnitude_ties_and_club_branch_paths(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.trigger_time_s = 1.026;
    const float speeds[] = {-60.0f, -60.0f, -80.0f, -80.0f, -80.0f};
    const float magnitudes[] = {10.0f, 10.0f, 20.0f, 20.0f, 20.0f};
    set_record(&capture, 0u, 10000u, speeds, magnitudes, 5u);
    capture.sz_count = 1u;
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.ball_timestamp_us == 10000u);
    assert(diagnostics.ball_timestamp_candidate_index == 2u);
    assert(diagnostics.club_path == OPS_CLUB_PATH_MAGNITUDE_FALLBACK);
    assert(diagnostics.club_stage_present);
    assert(near(result.club_speed_mph.value, 60.0));

    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.trigger_time_s = 1.026;
    const float branch_times[] = {0.0f, 50.0f, 60.0f, 70.0f, 78.0f, 80.0f, 80.0f};
    const float branch_magnitudes[] = {20.0f, 20.0f, 20.0f, 20.0f, 20.0f, 30.0f, 40.0f};
    uint32_t offsets[] = {5000u, 10000u, 14000u, 18000u, 22000u, 24000u, 25000u};
    for (uint16_t i = 0u; i < 7u; ++i)
        set_record(&capture, i, offsets[i], &((float[]){-branch_times[i]})[0],
                   &branch_magnitudes[i], 1u);
    capture.sz_count = 7u;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.club_path == OPS_CLUB_PATH_BRANCH_PLATEAU);
    assert(diagnostics.club_stage_present);
}

static void test_wedge_quantile_contamination_and_smash(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.trigger_time_s = 1.026;
    const float speeds[] = {47.0f, 52.0f, 57.0f, 62.0f, 66.0f, 68.0f, 69.0f, 70.0f};
    const float magnitudes[] = {20.0f, 20.0f, 20.0f, 20.0f, 20.0f, 20.0f, 20.0f, 40.0f};
    const uint32_t wedge_offsets[] = {18000u, 20000u, 22000u, 24000u,
                                     26000u, 30000u, 31000u, 32000u};
    for (uint16_t i = 0u; i < 8u; ++i) {
        float speed = -speeds[i];
        set_record(&capture, i, wedge_offsets[i], &speed,
                   &magnitudes[i], 1u);
    }
    capture.sz_count = 8u;
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    const ops_club_type_t wedge_types[] = {OPS_CLUB_SW, OPS_CLUB_LW};
    for (size_t i = 0u; i < sizeof(wedge_types) / sizeof(wedge_types[0]); ++i) {
        assert(process_capture(&capture, wedge_types[i], &result, &diagnostics, &scratch) ==
               OPS_PROCESS_STATUS_OK);
        assert(diagnostics.club_path == OPS_CLUB_PATH_SMOOTH_TERMINAL);
        assert(near(diagnostics.club_stage_speed_mph, 69.0));
        assert(result.smash_factor.present);
    }

    /* Non-wedge plateau contamination falls back to the strongest credible
       legacy candidate rather than promoting the ball branch. */
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.trigger_time_s = 1.026;
    const float contam_speed[] = {-75.0f, -96.0f, -75.0f, -96.0f, -75.0f, -98.0f,
                                  -100.0f, -100.0f};
    const float contam_mag[] = {500.0f, 20.0f, 20.0f, 20.0f, 20.0f, 20.0f, 300.0f,
                                400.0f};
    for (uint16_t i = 0u; i < 8u; ++i)
        set_record(&capture, i, (uint32_t)((10u + i * 2u) * 1000u), &contam_speed[i],
                   &contam_mag[i], 1u);
    capture.sz_count = 8u;
    assert(process_capture(&capture, OPS_CLUB_IRON_9, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.club_path == OPS_CLUB_PATH_CONTAMINATION_FALLBACK);
    assert(near(diagnostics.club_stage_speed_mph, 75.0));
}

static void test_non_wedge_plateau_quantile_is_double_and_tie_latest(void) {
    ops_capture_t capture;
    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.trigger_time_s = 1.026;

    /* Six plateau values [40, 50, 60, 70, 80, 90] produce
       (6 - 1) * 0.70 == 3.5, so the linear target is exactly 75.  The
       nearest-observed tie must select 80, whose wire timestamp is later
       than the 70 reading. */
    const float speeds[] = {-40.0f, -50.0f, -60.0f, -70.0f, -80.0f, -90.0f, -100.0f};
    const float magnitudes[] = {1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 5.0f};
    const uint32_t offsets[] = {9000u, 10000u, 11000u, 12000u,
                                13000u, 14000u, 30000u};
    for (uint16_t i = 0u; i < 7u; ++i)
        set_record(&capture, i, offsets[i], &speeds[i], &magnitudes[i], 1u);
    capture.sz_count = 7u;

    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_IRON_9, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.club_path == OPS_CLUB_PATH_BRANCH_PLATEAU);
    assert(diagnostics.club_branch_count == 7u);
    assert(near(diagnostics.club_stage_speed_mph, 80.0));
    assert(diagnostics.club_stage_time_us == 13000u);
}

static void test_impact_fallbacks_clipping_unknown_and_capacity(void) {
    const float speeds[] = {-60.0f, -80.0f};
    const float magnitudes[] = {20.0f, 30.0f};
    ops_capture_t capture = capture_with_speeds(speeds, magnitudes, 2u);
    capture.sz[0].time_offset_us = 10000u;
    capture.sz[1].time_offset_us = 11000u;
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(result.impact_time_us.source == OPS_SOURCE_OPS243_SZ);
    assert(near(result.impact_time_us.value, 10500.0));

    capture.sz[0].speed[0] = -68.0f;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(result.impact_time_us.source == OPS_SOURCE_XMC_TRIGGER);
    assert(result.impact_time_us.reason == OPS_METRIC_REASON_IMPACT_DELTA);
    capture.trigger_time_valid = false;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(!result.impact_time_us.present);
    capture.trigger_time_valid = true;
    capture.clipping_known = false;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.clipping_state == OPS_CLIPPING_UNKNOWN);
    assert(result.ball_speed_mph.validity == OPS_VALIDITY_VALID);

    memset(&capture, 0, sizeof(capture));
    capture.valid = true;
    capture.clipping_known = true;
    capture.sample_time_valid = true;
    capture.trigger_time_valid = true;
    capture.sample_time_s = 1.0;
    capture.trigger_time_s = 1.026;
    capture.sz_count = OPS_SZ_MAX_RECORDS;
    for (uint16_t i = 0u; i < capture.sz_count; ++i) {
        capture.sz[i].time_offset_us = i;
        capture.sz[i].speed_count = OPS_SZ_MAX_PEAKS;
        capture.sz[i].magnitude_count = OPS_SZ_MAX_PEAKS;
        capture.sz[i].unit = OPS_UNIT_MPH;
        for (uint8_t j = 0u; j < OPS_SZ_MAX_PEAKS; ++j) {
            capture.sz[i].speed[j] = -40.0f - (float)j;
            capture.sz[i].magnitude[j] = 1.0f;
        }
    }
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_OK);
    assert(diagnostics.normalized_candidate_count == OPS_SZ_MAX_CANDIDATES);
}

static void test_malformed_fields_are_rejected(void) {
    const float speed[] = {-42.0f};
    const float magnitude[] = {3.0f};
    ops_capture_t capture = capture_with_speeds(speed, magnitude, 1u);
    ops_shot_scratch_t scratch;
    ops_shot_result_t result;
    ops_shot_diagnostics_t diagnostics;
    capture.sz[0].unit = OPS_UNIT_UNKNOWN;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_REJECT_UNSUPPORTED_UNIT);
    capture.sz[0].unit = OPS_UNIT_MPH;
    capture.sz[0].speed_count = 0u;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_REJECT_RECORD_SHAPE);
    capture = capture_with_speeds(speed, magnitude, 1u);
    capture.sz[0].magnitude_count = 0u;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_REJECT_RECORD_SHAPE);
    capture = capture_with_speeds(speed, magnitude, 1u);
    capture.sz[0].speed[0] = NAN;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_REJECT_NONFINITE_INPUT);
    capture = capture_with_speeds(speed, magnitude, 2u);
    capture.sz[0].time_offset_us = 1000u;
    capture.sz[1].time_offset_us = 0u;
    assert(process_capture(&capture, OPS_CLUB_UNKNOWN, &result, &diagnostics, &scratch) ==
           OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(diagnostics.rejection_reason == OPS_REJECT_DECREASING_TIME);
}

int main(void) {
    test_sparse_default_is_diagnostic_only();
    test_dense_histogram_work_is_bounded();
    test_ball_fastest_repeated_bucket_and_timestamp();
    test_ball_bucket_support_counts_distinct_records();
    test_one_record_bucket_is_not_repeated_support();
    test_coherent_track_outranks_weak_fast_artifact();
    test_coherent_fast_track_is_not_capped();
    test_single_coherent_track_is_rejected_as_ambiguous();
    test_rising_single_track_is_not_two_tracks();
    test_later_slower_track_is_not_club_context();
    test_short_preimpact_club_pairs_long_ball_without_score_match();
    test_direction_zero_and_missing_data_are_explicit();
    test_clipping_preserves_stages_but_blocks_product_speed();
    test_invalid_bounds_and_nulls_do_not_fabricate_metrics();
    test_ties_even_max_fallback_and_boundaries();
    test_magnitude_ties_and_club_branch_paths();
    test_wedge_quantile_contamination_and_smash();
    test_non_wedge_plateau_quantile_is_double_and_tie_latest();
    test_impact_fallbacks_clipping_unknown_and_capacity();
    test_malformed_fields_are_rejected();
    puts("shot processing unit tests passed");
    return 0;
}
