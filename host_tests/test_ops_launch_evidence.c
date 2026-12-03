/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <math.h>
#include <string.h>

#include "ops_algorithms.h"
#include "ops_launch_evidence.h"

static void make_capture(ops_capture_t *capture, unsigned post_count) {
    memset(capture, 0, sizeof(*capture));
    capture->valid = true;
    capture->clipping_known = true;
    capture->sz_count = (uint16_t)(post_count + 1u);
    for (unsigned index = 0u; index < capture->sz_count; ++index) {
        ops_sz_record_t *record = &capture->sz[index];
        /* The selected ball anchor is the first post-impact record.  The
           impact transition itself is bracketed by the prior club candidate
           and this record, as it is in the normal processor topology. */
        record->time_offset_us = index == 0u ? 1000u : 2000u + (index - 1u) * 10000u;
        record->speed_count = 1u;
        record->magnitude_count = 1u;
        record->unit = OPS_UNIT_MPH;
        record->speed[0] = -80.0f;
        /* Keep a later maximum to prove normalization does not assume the
           selected anchor is the strongest post-impact observation. */
        record->magnitude[0] = index == 1u ? 12.0f : 10.0f - (float)index * 0.25f;
    }
}

static void make_inputs(ops_capture_t *capture, ops_shot_result_t *shot,
                        ops_shot_diagnostics_t *diagnostics) {
    make_capture(capture, 6u);
    memset(shot, 0, sizeof(*shot));
    shot->ball_speed_mph = (ops_metric_t){
        .present = true, .value = 80.0, .unit = OPS_METRIC_UNIT_MPH,
        .source = OPS_SOURCE_OPS243_SZ, .kind = OPS_KIND_MEASURED,
        .validity = OPS_VALIDITY_VALID, .reason = OPS_METRIC_REASON_BALL_SELECTED};
    memset(diagnostics, 0, sizeof(*diagnostics));
    diagnostics->ball_selected_record_index = 1u;
    diagnostics->ball_selected_peak_index = 0u;
    diagnostics->impact_stage_present = true;
    diagnostics->impact_transition_present = true;
    diagnostics->impact_stage_time_us = 1500.0;
    diagnostics->impact_source = OPS_SOURCE_OPS243_SZ;
    diagnostics->impact_reason = OPS_METRIC_REASON_IMPACT_TRANSITION;
}

static void test_usable_and_immutable(void) {
    ops_capture_t capture;
    ops_shot_result_t shot;
    ops_shot_diagnostics_t diagnostics;
    make_inputs(&capture, &shot, &diagnostics);
    ops_capture_t before = capture;
    ops_launch_evidence_t evidence;
    assert(ops_launch_evidence_build(&capture, OPS_PROCESS_STATUS_OK, &shot,
                                     &diagnostics, &evidence));
    assert(evidence.usable);
    assert(evidence.point_count == 6u);
    assert(evidence.points[0].time_offset_us == 500u);
    assert(evidence.points[5].time_offset_us == 50500u);
    assert(evidence.points[0].normalized_weight > evidence.points[5].normalized_weight);
    assert(memcmp(&capture, &before, sizeof(capture)) == 0);
}

static void test_ambiguity_and_clipping_reject(void) {
    ops_capture_t capture;
    ops_shot_result_t shot;
    ops_shot_diagnostics_t diagnostics;
    make_inputs(&capture, &shot, &diagnostics);
    capture.sz[2].speed_count = 2u;
    capture.sz[2].magnitude_count = 2u;
    capture.sz[2].speed[1] = -79.0f;
    capture.sz[2].magnitude[1] = 9.0f;
    ops_launch_evidence_t evidence;
    assert(ops_launch_evidence_build(&capture, OPS_PROCESS_STATUS_OK, &shot,
                                     &diagnostics, &evidence));
    assert(!evidence.usable);
    assert(evidence.omission_reason == OPS_LAUNCH_EVIDENCE_REASON_AMBIGUOUS_PEAK);
    capture.sz[2].speed_count = 1u;
    capture.sz[2].magnitude_count = 1u;
    capture.clipped = true;
    assert(ops_launch_evidence_build(&capture, OPS_PROCESS_STATUS_OK, &shot,
                                     &diagnostics, &evidence));
    assert(!evidence.usable);
    assert(evidence.omission_reason == OPS_LAUNCH_EVIDENCE_REASON_KNOWN_CLIPPING);
}

static void test_deterministic_bounded_coverage(void) {
    ops_capture_t capture;
    ops_shot_result_t shot;
    ops_shot_diagnostics_t diagnostics;
    make_inputs(&capture, &shot, &diagnostics);
    capture.sz_count = 13u;
    for (unsigned index = 7u; index < 13u; ++index) {
        capture.sz[index].time_offset_us = 2000u + (index - 1u) * 10000u;
        capture.sz[index].speed_count = 1u;
        capture.sz[index].magnitude_count = 1u;
        capture.sz[index].unit = OPS_UNIT_MPH;
        capture.sz[index].speed[0] = -80.0f;
        capture.sz[index].magnitude[0] = 8.0f;
    }
    ops_launch_evidence_t evidence;
    assert(ops_launch_evidence_build(&capture, OPS_PROCESS_STATUS_OK, &shot,
                                     &diagnostics, &evidence));
    assert(evidence.usable && evidence.point_count == 8u);
    assert(evidence.points[0].time_offset_us == 500u);
    assert(evidence.points[7].time_offset_us == 110500u);
}

static void test_real_processor_to_evidence_pipeline(void) {
    ops_capture_t capture = {0};
    capture.valid = true;
    capture.clipping_known = true;
    capture.sz_count = 14u;
    for (unsigned index = 0u; index < capture.sz_count; ++index) {
        ops_sz_record_t *record = &capture.sz[index];
        record->time_offset_us = 1000u + index * 1000u;
        record->speed_count = 1u;
        record->magnitude_count = 1u;
        record->unit = OPS_UNIT_MPH;
        /* Records 0–3 form a short pre-impact club context; the remaining
           records form the sustained ball track accepted by the corrected
           selector. */
        record->speed[0] = index < 4u ? -60.0f : -80.0f;
        record->magnitude[0] = index == 13u ? 150.0f : 20.0f + (float)index;
    }

    ops_shot_scratch_t scratch = {0};
    ops_shot_result_t shot = {0};
    ops_shot_diagnostics_t diagnostics = {0};
    assert(ops_process_sz_traced(&capture, OPS_CLUB_UNKNOWN, NULL, &scratch,
                                 &shot, &diagnostics, NULL) == OPS_PROCESS_STATUS_OK);
    assert(shot.ball_speed_mph.present);
    assert(shot.ball_speed_mph.value == 80.0);
    assert(diagnostics.ball_selected_record_index == 4u);
    assert(diagnostics.ball_selected_peak_index == 0u);
    assert(diagnostics.impact_transition_present);
    assert(diagnostics.impact_source == OPS_SOURCE_OPS243_SZ);
    assert(diagnostics.impact_reason == OPS_METRIC_REASON_IMPACT_TRANSITION);

    ops_launch_evidence_t evidence = {0};
    assert(ops_launch_evidence_build(&capture, OPS_PROCESS_STATUS_OK, &shot,
                                     &diagnostics, &evidence));
    assert(evidence.usable);
    assert(evidence.point_count == OPS_LAUNCH_EVIDENCE_MAX_POINTS);
    assert(evidence.selected_record_index == diagnostics.ball_selected_record_index);
    assert(evidence.selected_peak_index == diagnostics.ball_selected_peak_index);
    assert(fabsf(evidence.selected_speed_mph - (float)shot.ball_speed_mph.value) <= 0.05f);
    assert(evidence.points[0].record_index == 4u);
    assert(evidence.points[0].time_offset_us == 500u);
    assert(evidence.points[evidence.point_count - 1u].record_index == 13u);
    bool anchor_found = false;
    for (uint8_t index = 0u; index < evidence.point_count; ++index) {
        assert(index == 0u || evidence.points[index - 1u].record_index <
                                  evidence.points[index].record_index);
        if (evidence.points[index].record_index == evidence.selected_record_index &&
            evidence.points[index].peak_index == evidence.selected_peak_index)
            anchor_found = true;
    }
    assert(anchor_found);
}

static void test_compact_iq_does_not_reuse_sz_launch_evidence(void) {
    ops_capture_t capture = {0};
    capture.valid = true;
    capture.i_valid = true;
    capture.q_valid = true;
    capture.i_count = OPS_IQ_SAMPLE_COUNT;
    capture.q_count = OPS_IQ_SAMPLE_COUNT;
    capture.sample_rate_hz = OPS_IQ_SAMPLE_RATE_HZ;
    ops_shot_result_t shot = {0};
    shot.ball_speed_mph = (ops_metric_t){
        .present = true, .value = 110.0, .unit = OPS_METRIC_UNIT_MPH,
        .source = OPS_SOURCE_OPS243_IQ, .kind = OPS_KIND_DERIVED_MEASUREMENT,
        .validity = OPS_VALIDITY_VALID, .reason = OPS_METRIC_REASON_BALL_SELECTED};
    ops_shot_diagnostics_t diagnostics = {0};
    ops_launch_evidence_t evidence;
    assert(ops_launch_evidence_build(&capture, OPS_PROCESS_STATUS_OK, &shot,
                                     &diagnostics, &evidence));
    assert(!evidence.usable);
    assert(evidence.omission_reason == OPS_LAUNCH_EVIDENCE_REASON_NO_IMPACT_TRANSITION);
}

int main(void) {
    test_usable_and_immutable();
    test_ambiguity_and_clipping_reject();
    test_deterministic_bounded_coverage();
    test_real_processor_to_evidence_pipeline();
    test_compact_iq_does_not_reuse_sz_launch_evidence();
    return 0;
}
