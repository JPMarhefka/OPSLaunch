/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "radar_controller.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#define OPS_TEST_PI 3.14159265358979323846

typedef struct {
    uint64_t tick;
    bool seen;
    bool spin_started_after_preview;
    radar_controller_speed_preview_t preview;
} preview_test_state_t;

static uint64_t timing_clock(void *context) {
    preview_test_state_t *state = context;
    return state->tick++;
}

static void observe_speed_preview(void *context,
                                  const radar_controller_speed_preview_t *preview) {
    preview_test_state_t *state = context;
    assert(state != NULL && preview != NULL);
    assert(!state->seen);
    state->seen = true;
    state->preview = *preview;
}

static void observe_processing_stage(void *context,
                                     const ops_algorithm_trace_event_t *event) {
    preview_test_state_t *state = context;
    if (event != NULL && event->stage != NULL &&
        strcmp(event->stage, "spin_total") == 0)
        state->spin_started_after_preview = state->seen;
}

static void make_tone(ops_capture_t *capture, bool clipped) {
    memset(capture, 0, sizeof(*capture));
    capture->valid = true;
    capture->i_valid = true;
    capture->q_valid = true;
    capture->i_count = OPS_IQ_SAMPLE_COUNT;
    capture->q_count = OPS_IQ_SAMPLE_COUNT;
    capture->sample_rate_hz = OPS_IQ_SAMPLE_RATE_HZ;
    capture->clipping_known = true;
    capture->clipped = clipped;
    for (unsigned n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        double ball_phase = 2.0 * OPS_TEST_PI * 1088.0 * (double)n /
                            (double)OPS_IQ_FFT_SIZE;
        double club_phase = 2.0 * OPS_TEST_PI * 750.0 * (double)n /
                            (double)OPS_IQ_FFT_SIZE;
        capture->i[n] = (uint16_t)lround(2048.0 + 600.0 * cos(ball_phase) +
                                         240.0 * cos(club_phase));
        capture->q[n] = (uint16_t)lround(2048.0 + 600.0 * sin(ball_phase) +
                                         240.0 * sin(club_phase));
    }
}

static void prepare_controller(radar_controller_t *controller, bool clipped) {
#ifdef ESP_PLATFORM
    static radar_controller_arena_t arena;
    radar_controller_init_with_arena(controller, NULL, 0u, false, 0u, &arena);
#else
    radar_controller_init(controller, NULL, 0u, false, 0u);
#endif
    make_tone(&controller->capture, clipped);
    controller->capture_sequence = 1u;
    controller->state = RADAR_CONTROLLER_PROCESSING;
    atomic_store_explicit(&controller->state_atomic,
                          (uint8_t)RADAR_CONTROLLER_PROCESSING,
                          memory_order_release);
    atomic_store_explicit(&controller->capture_owner, 1u, memory_order_release);
}

static void test_iq_controller_publishes_compact_result_without_raw(void) {
    radar_controller_t controller;
    radar_controller_result_projection_t projection;
    preview_test_state_t preview_state = {.tick = 1000u};
    prepare_controller(&controller, false);
    radar_controller_set_speed_preview_observer(&controller,
                                                observe_speed_preview,
                                                &preview_state);
    radar_controller_set_algorithm_trace(
        &controller,
        &(const ops_algorithm_trace_t){
            .clock = timing_clock,
            .observe = observe_processing_stage,
            .context = &preview_state,
        });
    radar_controller_set_raw_retention(&controller, false);
    assert(radar_controller_process_capture(&controller, 100u));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);
    assert(!controller.raw_capture_retained);
    assert(controller.capture.i_count == 0u);
    assert(radar_controller_result_projection_read(&controller, &projection));
    assert(projection.valid);
    assert(projection.shot.ball_speed_mph.present);
    assert(preview_state.seen);
    assert(preview_state.spin_started_after_preview);
    assert(preview_state.preview.sequence == 1u);
    assert((preview_state.preview.present_flags &
            OPS_STATUS_SPEED_PREVIEW_FLAG_BALL) != 0u);
    assert(preview_state.preview.source == OPS_SOURCE_OPS243_IQ);
    assert(memcmp(&preview_state.preview.ball_speed_mph,
                  &projection.shot.ball_speed_mph.value,
                  sizeof(double)) == 0);
    assert(projection.shot.ball_speed_mph.source == OPS_SOURCE_OPS243_IQ);
    assert(projection.shot.club_speed_mph.source == OPS_SOURCE_OPS243_IQ);
    /* V1 remains SZ impact evidence; a compact I/Q ball must not be relabeled
       as an SZ-selected record/peak. */
    assert(!projection.launch_evidence.usable);
    assert(projection.launch_evidence.omission_reason ==
           OPS_LAUNCH_EVIDENCE_REASON_NO_IMPACT_TRANSITION);
    assert(projection.algorithm_timing.version == OPS_ALGORITHM_TIMING_VERSION);
    assert(projection.algorithm_timing.capture_id == 1u);
    assert((projection.algorithm_timing.valid_mask & OPS_ALGORITHM_TIMING_IQ_TOTAL) != 0u);
    assert((projection.algorithm_timing.valid_mask & OPS_ALGORITHM_TIMING_SPIN_TOTAL) != 0u);
    assert((projection.algorithm_timing.valid_mask & OPS_ALGORITHM_TIMING_OVERALL) != 0u);
    assert(projection.algorithm_timing.iq_total_us > 0u);
    assert(projection.algorithm_timing.spin_total_us > 0u);
    assert(projection.algorithm_timing.overall_us > 0u);
}

static void test_iq_controller_retains_raw_only_when_requested(void) {
    radar_controller_t controller;
    prepare_controller(&controller, false);
    radar_controller_set_raw_retention(&controller, true);
    assert(radar_controller_process_capture(&controller, 200u));
    assert(controller.raw_capture_retained);
    assert(controller.capture.i_count == OPS_IQ_SAMPLE_COUNT);
    assert(radar_controller_release_raw_capture(&controller));
    assert(!controller.raw_capture_retained);
    assert(controller.capture.i_count == 0u);
}

static void test_iq_rejection_does_not_fallback_to_sz(void) {
    radar_controller_t controller;
    radar_controller_result_projection_t projection;
    preview_test_state_t preview_state = {0};
    prepare_controller(&controller, true);
    radar_controller_set_speed_preview_observer(&controller,
                                                observe_speed_preview,
                                                &preview_state);
    assert(radar_controller_process_capture(&controller, 300u));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);
    assert(radar_controller_result_projection_read(&controller, &projection));
    assert(projection.valid);
    assert(!projection.shot.ball_speed_mph.present);
    assert(projection.shot.ball_speed_mph.source == OPS_SOURCE_OPS243_IQ);
    assert(projection.shot.ball_speed_mph.reason == OPS_METRIC_REASON_NO_BALL);
    assert(!projection.launch_evidence.usable);
    assert(!preview_state.seen);
}

int main(void) {
    test_iq_controller_publishes_compact_result_without_raw();
    test_iq_controller_retains_raw_only_when_requested();
    test_iq_rejection_does_not_fallback_to_sz();
    puts("IQ controller integration tests passed");
    return 0;
}
