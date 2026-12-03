/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "radar_controller.h"

#include <math.h>
#include <string.h>

enum {
    RADAR_CAPTURE_OWNER_UART = 0u,
    RADAR_CAPTURE_OWNER_CONTROLLER = 1u,
};

static _Atomic(radar_controller_t *) algorithm_scratch_owner;

/* Evidence omission metadata is bounded trace telemetry. It avoids copying
   capture/SZ arrays into diagnostics while retaining the policy, clipping,
   anchor and typed omission fields needed to explain an absent card. */
#if defined(__GNUC__)
#define RADAR_CONTROLLER_NOINLINE __attribute__((noinline))
#else
#define RADAR_CONTROLLER_NOINLINE
#endif

/* Keep this telemetry helper out of process_capture's Xtensa frame. Reusing
   one bounded event also avoids a four-event stack array while preserving all
   omission, policy, anchor and impact metadata. */
static RADAR_CONTROLLER_NOINLINE void
trace_launch_evidence(const ops_algorithm_trace_t *trace,
                      const ops_launch_evidence_t *evidence,
                      uint32_t capture_id) {
    if (trace == NULL || trace->observe == NULL || evidence == NULL)
        return;
    ops_algorithm_trace_event_t event = {
        .type = OPS_ALGORITHM_TRACE_STAGE, .capture_id = capture_id,
        .stage = "launch_evidence", .count = evidence->point_count,
        .elapsed_valid = false,
        .status = (int)evidence->omission_reason,
    };
    trace->observe(trace->context, &event);
    event.stage = "launch_evidence_policy";
    event.count = evidence->association_policy;
    event.status = (int)evidence->clipping_flags;
    trace->observe(trace->context, &event);
    event.stage = "launch_evidence_anchor";
    event.count = evidence->selected_record_index;
    event.status = (int)evidence->selected_peak_index;
    trace->observe(trace->context, &event);
    event.stage = "launch_evidence_impact";
    event.count = evidence->impact_offset_us;
    event.status = ((int)evidence->impact_source << 8) | evidence->impact_reason;
    trace->observe(trace->context, &event);
}

static void publish_snapshot(radar_controller_t *controller,
                             uint64_t now_us,
                             const radar_controller_snapshot_t *result) {
    uint32_t generation = atomic_load_explicit(&controller->snapshot_generation,
                                                memory_order_relaxed);
    ops_portable_sync_lock(&controller->publication_sync);
    radar_controller_snapshot_t *next = &controller->snapshot;
    next->sequence = controller->capture_sequence;
    next->completed_at_us = now_us;
    next->config_revision = controller->config_owner.applied.revision;
    next->pending_config_revision =
        controller->config_owner.pending_valid ? controller->config_owner.pending.revision : 0u;
    next->state = controller->state;
    next->failure = controller->failure;
    next->config = controller->config_owner.applied;
    next->parser_high_water = controller->parser_high_water;
    next->uart_high_water = controller->uart_high_water;
    next->parser_reason = atomic_load_explicit(&controller->parser_reason_cached,
                                               memory_order_acquire);
    next->parser_bytes_received = atomic_load_explicit(
        &controller->parser_bytes_received_cached, memory_order_acquire);
    if (result != NULL) {
        next->shot = result->shot;
        next->shot_diagnostics = result->shot_diagnostics;
        next->spin = result->spin;
        next->spin_diagnostics = result->spin_diagnostics;
        next->launch_evidence = result->launch_evidence;
        next->algorithm_timing = result->algorithm_timing;
        next->minimum_free_heap = result->minimum_free_heap;
        next->largest_free_block = result->largest_free_block;
        next->accepted_sequence = controller->capture_sequence;
        next->accepted_completed_at_us = now_us;
        next->accepted_config_revision = controller->config_owner.applied.revision;
        next->accepted_result_valid = true;
    }
    next->generation = generation + 2u;
    atomic_store_explicit(&controller->state_atomic, (uint8_t)controller->state,
                          memory_order_release);
    atomic_store_explicit(&controller->failure_atomic, (uint8_t)controller->failure,
                          memory_order_release);
    atomic_store_explicit(&controller->snapshot_generation, generation + 2u,
                          memory_order_release);
    ops_portable_sync_unlock(&controller->publication_sync);
}

static void processing_diagnostic_begin(radar_controller_t *controller,
                                        bool preserve_timing) {
    ops_portable_sync_lock(&controller->publication_sync);
    atomic_store_explicit(&controller->processing_diagnostic_ready, false,
                          memory_order_release);
    if (!preserve_timing) {
        memset(&controller->processing_diagnostic, 0,
               sizeof(controller->processing_diagnostic));
    } else {
        uint8_t *bytes = (uint8_t *)&controller->processing_diagnostic;
        const size_t timing_offset =
            offsetof(radar_controller_processing_diagnostic_t, algorithm_timing);
        memset(bytes, 0, timing_offset);
        memset(bytes + timing_offset + sizeof(controller->processing_diagnostic.algorithm_timing),
               0,
               sizeof(controller->processing_diagnostic) - timing_offset -
                   sizeof(controller->processing_diagnostic.algorithm_timing));
    }
    ops_portable_sync_unlock(&controller->publication_sync);
}

/* Keep capture-boundary arithmetic out of process_capture's fixed task frame.
   The interval is the parser completion timestamp minus first non-empty RX,
   never the later owner-task processing time. */
static RADAR_CONTROLLER_NOINLINE void
append_acquisition_timing(const radar_controller_t *controller,
                          ops_algorithm_timing_t *timing) {
    if (controller == NULL || timing == NULL ||
        !atomic_load_explicit(&controller->capture_first_rx_seen,
                              memory_order_acquire) ||
        !controller->capture_first_rx_valid ||
        !controller->capture_completed_at_valid ||
        controller->capture_completed_at_us < controller->capture_first_rx_us)
        return;
    const uint64_t elapsed = controller->capture_completed_at_us -
                             controller->capture_first_rx_us;
    if (elapsed <= UINT32_MAX)
        ops_algorithm_timing_set_acquisition(timing, elapsed);
}

/* Keep the optional preview projection out of the capture owner's bounded
   processing frame.  This remains a synchronous callback on the same owner;
   it only borrows the result until the callback returns. */
static RADAR_CONTROLLER_NOINLINE void
notify_speed_preview(radar_controller_t *controller,
                     const radar_controller_snapshot_t *result,
                     uint64_t now_us) {
    if (controller == NULL || result == NULL ||
        controller->speed_preview_observer == NULL ||
        !result->shot.ball_speed_mph.present ||
        !isfinite(result->shot.ball_speed_mph.value) ||
        result->shot.ball_speed_mph.value <= 0.0)
        return;
    radar_controller_speed_preview_t *preview = &controller->speed_preview;
    memset(preview, 0, sizeof(*preview));
    preview->sequence = controller->capture_sequence;
    preview->capture_uptime_us = controller->capture_completed_at_valid
        ? controller->capture_completed_at_us : now_us;
    preview->present_flags = OPS_STATUS_SPEED_PREVIEW_FLAG_BALL;
    preview->source = result->shot.ball_speed_mph.source;
    preview->ball_speed_mph = result->shot.ball_speed_mph.value;
    if (result->shot.club_speed_mph.present &&
        isfinite(result->shot.club_speed_mph.value) &&
        result->shot.club_speed_mph.value > 0.0) {
        preview->present_flags |= OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB;
        preview->club_speed_mph = result->shot.club_speed_mph.value;
    }
    if ((preview->present_flags & OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB) != 0u &&
        result->shot.smash_factor.present &&
        isfinite(result->shot.smash_factor.value) &&
        result->shot.smash_factor.value > 0.0) {
        preview->present_flags |= OPS_STATUS_SPEED_PREVIEW_FLAG_SMASH;
        preview->smash_factor = result->shot.smash_factor.value;
    }
    controller->speed_preview_observer(
        controller->speed_preview_observer_context, preview);
}

static void radar_controller_init_impl(radar_controller_t *controller,
                                        const uint8_t *config_blob,
                                        size_t config_blob_size,
                                        bool legacy_baud_present,
                                        uint32_t legacy_baud
#ifdef ESP_PLATFORM
                                        , radar_controller_arena_t *arena
#endif
                                        ) {
    if (controller == NULL)
        return;
    memset(controller, 0, sizeof(*controller));
    ops_portable_sync_init(&controller->publication_sync);
    (void)launch_config_owner_load(&controller->config_owner,
                                   config_blob,
                                   config_blob_size,
                                   legacy_baud_present,
                                   legacy_baud);
    radar_sequence_init(&controller->sequence);
    ops_parser_init(&controller->parser, &controller->capture);
#ifdef ESP_PLATFORM
    controller->arena = arena;
    controller->algorithm_scratch.spin = arena != NULL ? &arena->spin : NULL;
    if (arena != NULL) {
        arena->spin.filtered_i = arena->workspace.spin_double.filtered_i;
        arena->spin.filtered_q = arena->workspace.spin_double.filtered_q;
        arena->spin.work = arena->workspace.spin_double.work;
        arena->spin.iq_filtered_i = arena->workspace.iq_float.filtered_i;
        arena->spin.iq_filtered_q = arena->workspace.iq_float.filtered_q;
        arena->spin.iq_work = arena->workspace.iq_float.work;
#ifdef OPS_DEVICE_IQ_PROCESSOR
        arena->spin.iq_hann = arena->workspace.iq_float.iq_hann;
        arena->spin.iq_fft_step_real = arena->workspace.iq_float.iq_fft_step_real;
        arena->spin.iq_fft_step_imag = arena->workspace.iq_float.iq_fft_step_imag;
#endif
    }
#endif
    controller->state = RADAR_CONTROLLER_READY;
    controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
    atomic_init(&controller->capture_owner, RADAR_CAPTURE_OWNER_CONTROLLER);
    atomic_init(&controller->capture_first_rx_seen, false);
    atomic_init(&controller->quiesce_requested, false);
    atomic_init(&controller->first_rx_trace_pending, false);
    atomic_init(&controller->parser_reason_cached, OPS_PARSER_REASON_NONE);
    atomic_init(&controller->parser_bytes_received_cached, 0u);
    atomic_init(&algorithm_scratch_owner, NULL);
    atomic_init(&controller->snapshot_generation, 0u);
    atomic_init(&controller->state_atomic, (uint8_t)controller->state);
    atomic_init(&controller->failure_atomic, (uint8_t)controller->failure);
    atomic_init(&controller->processing_diagnostic_ready, false);
    publish_snapshot(controller, 0u, NULL);
}

void radar_controller_init(radar_controller_t *controller,
                           const uint8_t *config_blob,
                           size_t config_blob_size,
                           bool legacy_baud_present,
                           uint32_t legacy_baud) {
    radar_controller_init_impl(controller, config_blob, config_blob_size,
                                legacy_baud_present, legacy_baud
#ifdef ESP_PLATFORM
                                , NULL
#endif
                                );
}

#ifdef ESP_PLATFORM
void radar_controller_init_with_arena(radar_controller_t *controller,
                                       const uint8_t *config_blob,
                                       size_t config_blob_size,
                                       bool legacy_baud_present,
                                       uint32_t legacy_baud,
                                       radar_controller_arena_t *arena) {
    radar_controller_init_impl(controller, config_blob, config_blob_size,
                                legacy_baud_present, legacy_baud, arena);
}
#endif

void radar_controller_begin_capture(radar_controller_t *controller) {
    radar_controller_begin_capture_at(controller, 0u);
}

void radar_controller_begin_capture_at(radar_controller_t *controller,
                                        uint64_t now_us) {
    if (controller == NULL || controller->capture_quiesced || controller->raw_capture_retained)
        return;
    ops_parser_reset(&controller->parser, &controller->capture);
    atomic_store_explicit(&controller->parser_bytes_received_cached, 0u,
                          memory_order_release);
    atomic_store_explicit(&controller->parser_reason_cached,
                          OPS_PARSER_REASON_NONE, memory_order_release);
    /* Clear the live UART boundary before publishing RECEIVING.  This keeps
       an immediately following naming check from observing the prior
       capture's first-data bit during the new armed/waiting interval. */
    atomic_store_explicit(&controller->capture_first_rx_seen, false,
                          memory_order_release);
    controller->state = RADAR_CONTROLLER_RECEIVING;
    controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
    controller->capture_sequence++;
    controller->capture_first_rx_us = 0u;
    controller->capture_first_rx_valid = false;
    controller->capture_started_at_us = now_us;
    controller->capture_completed_at_us = 0u;
    controller->capture_completed_at_valid = false;
    publish_snapshot(controller, now_us, NULL);
    atomic_store_explicit(&controller->capture_owner,
                          RADAR_CAPTURE_OWNER_UART,
                          memory_order_release);
    atomic_store_explicit(&controller->first_rx_trace_pending, true,
                          memory_order_release);
}

static void cache_parser_diagnostics(radar_controller_t *controller) {
    atomic_store_explicit(&controller->parser_bytes_received_cached,
                          controller->capture.diagnostics.bytes_received,
                          memory_order_release);
    atomic_store_explicit(&controller->parser_reason_cached,
                          ops_parser_reason(&controller->parser),
                          memory_order_release);
}

bool radar_controller_claim_first_rx_trace(radar_controller_t *controller,
                                           uint32_t *sequence) {
    if (controller == NULL || sequence == NULL ||
        controller->state != RADAR_CONTROLLER_RECEIVING ||
        atomic_load_explicit(&controller->capture_owner, memory_order_acquire) !=
            RADAR_CAPTURE_OWNER_UART)
        return false;
    if (!atomic_exchange_explicit(&controller->first_rx_trace_pending, false,
                                  memory_order_acq_rel))
        return false;
    *sequence = controller->capture_sequence;
    return true;
}

bool radar_controller_claim_first_rx_trace_for_chunk(radar_controller_t *controller,
                                                      size_t length,
                                                      uint32_t *sequence) {
    if (length == 0u)
        return false;
    return radar_controller_claim_first_rx_trace(controller, sequence);
}

void radar_controller_set_config_persist(radar_controller_t *controller,
                                         radar_controller_persist_config_fn persist,
                                         void *context) {
    if (controller == NULL)
        return;
    controller->persist_config = persist;
    controller->persist_config_context = context;
}

void radar_controller_set_algorithm_trace(radar_controller_t *controller,
                                           const ops_algorithm_trace_t *trace) {
    if (controller == NULL)
        return;
    controller->algorithm_trace = trace != NULL ? *trace
                                                : (ops_algorithm_trace_t){0};
}

void radar_controller_set_speed_preview_observer(
    radar_controller_t *controller,
    radar_controller_speed_preview_fn observer,
    void *context) {
    if (controller == NULL)
        return;
    controller->speed_preview_observer = observer;
    controller->speed_preview_observer_context = context;
}

ops_parser_status_t radar_controller_feed_uart(radar_controller_t *controller,
                                                const uint8_t *bytes,
                                                size_t length,
                                                uint64_t now_us) {
    if (controller == NULL)
        return OPS_PARSER_STATUS_FAILED;
    if (controller->state != RADAR_CONTROLLER_RECEIVING)
        return OPS_PARSER_STATUS_FAILED;
    if (atomic_load_explicit(&controller->capture_owner, memory_order_acquire) !=
        RADAR_CAPTURE_OWNER_UART)
        return OPS_PARSER_STATUS_FAILED;
    /* This is the first non-empty RX chunk timestamp for this capture, not a
       human arm/ready event.  Keep it only when it is ordered after the
       capture boundary on the same transport clock. */
    if (length != 0u && bytes != NULL &&
        !atomic_load_explicit(&controller->capture_first_rx_seen,
                              memory_order_acquire)) {
        atomic_store_explicit(&controller->capture_first_rx_seen, true,
                              memory_order_release);
        if (now_us >= controller->capture_started_at_us) {
            controller->capture_first_rx_us = now_us;
            controller->capture_first_rx_valid = true;
        }
    }
    if (length > controller->uart_high_water)
        controller->uart_high_water = (uint32_t)length;
    ops_parser_status_t status = ops_parser_feed(&controller->parser, bytes, length, now_us);
    cache_parser_diagnostics(controller);
    if (status == OPS_PARSER_STATUS_FAILED || status == OPS_PARSER_STATUS_UART_ERROR ||
        status == OPS_PARSER_STATUS_RESET || status == OPS_PARSER_STATUS_CANCELLED ||
        status == OPS_PARSER_STATUS_INCOMPLETE_CAPTURE) {
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_PARSER;
        publish_snapshot(controller, now_us, NULL);
    }
    return status;
}

ops_parser_status_t radar_controller_poll(radar_controller_t *controller,
                                           uint64_t now_us) {
    if (controller == NULL)
        return OPS_PARSER_STATUS_FAILED;
    if (controller->state != RADAR_CONTROLLER_RECEIVING)
        return ops_parser_status(&controller->parser);
    if (atomic_load_explicit(&controller->capture_owner, memory_order_acquire) !=
        RADAR_CAPTURE_OWNER_UART)
        return OPS_PARSER_STATUS_FAILED;
    ops_parser_status_t status = ops_parser_poll(&controller->parser, now_us);
    cache_parser_diagnostics(controller);
    if (status == OPS_PARSER_STATUS_COMPLETE) {
        controller->capture_completed_at_us = now_us;
        controller->capture_completed_at_valid = true;
        radar_sequence_event_t event = {
            .type = RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE,
            .capture_id = controller->capture_sequence,
            .capture_status = 0u,
        };
        if (radar_sequence_handle_event(&controller->sequence, event, now_us) !=
            RADAR_SEQUENCE_RESULT_OK) {
            controller->state = RADAR_CONTROLLER_FAILED;
            controller->failure = RADAR_CONTROLLER_FAILURE_SEQUENCE;
            publish_snapshot(controller, now_us, NULL);
            return OPS_PARSER_STATUS_FAILED;
        }
        controller->state = RADAR_CONTROLLER_PROCESSING;
        if (controller->capture.diagnostics.max_token_bytes > controller->parser_high_water)
            controller->parser_high_water = controller->capture.diagnostics.max_token_bytes;
        /* The Processing snapshot is visible before the capture can be
           consumed by the controller owner. */
        publish_snapshot(controller, now_us, NULL);
        atomic_store_explicit(&controller->capture_owner,
                              RADAR_CAPTURE_OWNER_CONTROLLER,
                              memory_order_release);
    } else if (status != OPS_PARSER_STATUS_IN_PROGRESS) {
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_PARSER;
        publish_snapshot(controller, now_us, NULL);
    }
    return status;
}

bool radar_controller_process_capture(radar_controller_t *controller, uint64_t now_us) {
    if (controller == NULL || controller->state != RADAR_CONTROLLER_PROCESSING ||
        atomic_load_explicit(&controller->capture_owner, memory_order_acquire) !=
            RADAR_CAPTURE_OWNER_CONTROLLER)
        return false;
    processing_diagnostic_begin(controller, false);
    controller->processing_diagnostic.sequence = controller->capture_sequence;
    controller->processing_diagnostic.shot_status = OPS_PROCESS_STATUS_INVALID_ARGUMENT;
    controller->processing_diagnostic.spin_status = OPS_SPIN_STATUS_INVALID_ARGUMENT;
    ops_algorithm_timing_init(&controller->processing_diagnostic.algorithm_timing,
                              controller->capture_sequence);
#ifdef ESP_PLATFORM
    if (controller->algorithm_scratch.spin == NULL) {
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_PROCESSING;
        publish_snapshot(controller, now_us, NULL);
        return false;
    }
#endif
    radar_controller_t *scratch_expected = NULL;
    if (!atomic_compare_exchange_strong_explicit(&algorithm_scratch_owner,
                                                 &scratch_expected,
                                                 controller,
                                                 memory_order_acquire,
                                                 memory_order_relaxed)) {
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_PROCESSING;
        publish_snapshot(controller, now_us, NULL);
        return false;
    }
#ifdef ESP_PLATFORM
    radar_controller_snapshot_t *result = &controller->arena->processing_result;
    memset(result, 0, sizeof(*result));
#else
    radar_controller_snapshot_t result_storage = {0};
    radar_controller_snapshot_t *result = &result_storage;
#endif
    ops_algorithm_trace_t *trace = &controller->processing_trace;
    *trace = controller->algorithm_trace;
    trace->capture_id = controller->capture_sequence;
    trace->timing = &controller->processing_diagnostic.algorithm_timing;
    const uint64_t algorithm_start_us = trace->clock != NULL
        ? trace->clock(trace->context) : 0u;
    ops_spin_scratch_t *spin_scratch =
#ifdef ESP_PLATFORM
        controller->algorithm_scratch.spin;
#else
        &controller->algorithm_scratch.spin;
#endif
    ops_process_status_t shot_status;
#ifdef OPS_DEVICE_IQ_PROCESSOR
#ifdef ESP_PLATFORM
    ops_iq_diagnostics_t *iq_diagnostics =
        &controller->arena->workspace.iq_float.iq_diagnostics;
#else
    ops_iq_diagnostics_t iq_diagnostics_storage;
    ops_iq_diagnostics_t *iq_diagnostics = &iq_diagnostics_storage;
#endif
    trace->timing = &iq_diagnostics->timing;
    ops_iq_status_t iq_status = ops_process_iq(&controller->capture,
                                               spin_scratch,
                                               &result->shot,
                                               iq_diagnostics,
                                               trace);
    append_acquisition_timing(controller, &iq_diagnostics->timing);
    /* IQ owns an arena-backed diagnostics record. Preserve the measured
       phases before spin can reuse the IQ workspace, then let spin append its
       own stages to the disjoint published timing record. */
    controller->processing_diagnostic.algorithm_timing = iq_diagnostics->timing;
    trace->timing = &controller->processing_diagnostic.algorithm_timing;
    /* A support/quality rejection is a valid compact shot outcome with an
       absent ball, not a controller-processing failure. Malformed input or
       missing scratch remains fatal and follows the normal rearm guard. */
    shot_status = iq_status == OPS_IQ_STATUS_OK || iq_status == OPS_IQ_STATUS_REJECTED
                      ? OPS_PROCESS_STATUS_OK
                      : iq_status == OPS_IQ_STATUS_INVALID_ARGUMENT
                            ? OPS_PROCESS_STATUS_INVALID_ARGUMENT
                            : OPS_PROCESS_STATUS_INVALID_INPUT;
    result->shot_diagnostics.ball_stage_present = result->shot.ball_speed_mph.present;
    result->shot_diagnostics.ball_stage_speed_mph = iq_diagnostics->native_ball_speed_mph;
    result->shot_diagnostics.ball_timestamp_us =
        iq_diagnostics->ball_timestamp_ms > 0.0
            ? (uint32_t)(iq_diagnostics->ball_timestamp_ms * 1000.0 + 0.5)
            : 0u;
    result->shot_diagnostics.normalized_candidate_count = iq_diagnostics->standard_peak_count;
#else
    shot_status = ops_process_sz_traced(
        &controller->capture, OPS_CLUB_UNKNOWN, NULL,
        &controller->algorithm_scratch.shot, &result->shot,
        &result->shot_diagnostics, trace);
    append_acquisition_timing(controller,
                              &controller->processing_diagnostic.algorithm_timing);
#endif
    /* Speed selection is complete at this boundary. Publish one compact
       observer event before spin starts; the callback runs on the controller
       owner task and therefore never creates a second BLE/DSP owner. */
    if (shot_status == OPS_PROCESS_STATUS_OK)
        notify_speed_preview(controller, result, now_us);
    bool have_ball = result->shot.ball_speed_mph.present;
    double ball_speed = have_ball ? result->shot.ball_speed_mph.value : 0.0;
    double ball_time_ms = result->shot.ball_speed_mph.present
                              ? result->shot_diagnostics.ball_timestamp_us / 1000.0
                              : 0.0;
    ops_spin_status_t spin_status = ops_detect_spin_traced(
        &controller->capture, ball_speed, ball_time_ms, NULL, spin_scratch,
        &result->spin, &result->spin_diagnostics, trace);
    if (trace->clock != NULL) {
        const uint64_t algorithm_end_us = trace->clock(trace->context);
        if (algorithm_end_us >= algorithm_start_us)
            ops_algorithm_timing_set_overall(
                &controller->processing_diagnostic.algorithm_timing,
                algorithm_end_us - algorithm_start_us);
    }
    processing_diagnostic_begin(controller, true);
    controller->processing_diagnostic.sequence = controller->capture_sequence;
    controller->processing_diagnostic.shot_status = shot_status;
    controller->processing_diagnostic.spin_status = spin_status;
    controller->processing_diagnostic.candidate_count =
        result->shot_diagnostics.normalized_candidate_count;
    controller->processing_diagnostic.spin_window_samples =
        result->spin_diagnostics.window_samples;
    controller->processing_diagnostic.spin_valid_bin_count =
        result->spin_diagnostics.valid_bin_count;
    controller->processing_diagnostic.spin_rejection_reason =
        result->spin_diagnostics.rejection_reason;
    controller->processing_diagnostic.trigger_offset_us =
        result->shot_diagnostics.trigger_offset_us;
    controller->processing_diagnostic.trigger_velocity_detected =
        controller->capture.trigger_velocity_detected;
    controller->processing_diagnostic.trigger_velocity_detected_valid =
        controller->capture.trigger_velocity_detected_valid;
    result->algorithm_timing = controller->processing_diagnostic.algorithm_timing;
    /* Capture diagnostics run after the heavy shot and spin calls have
       returned.  They observe the immutable handoff and leave clipping and
       all estimator inputs untouched. */
    (void)ops_capture_diagnostics_collect(
        &controller->capture, &controller->processing_diagnostic.capture_diagnostic);
    atomic_store_explicit(&controller->processing_diagnostic_ready, true,
                          memory_order_release);
    (void)ops_launch_evidence_build(
        &controller->capture, shot_status, &result->shot,
        &result->shot_diagnostics, &result->launch_evidence);
    trace_launch_evidence(trace, &result->launch_evidence,
                          controller->capture_sequence);
    if (shot_status == OPS_PROCESS_STATUS_INVALID_ARGUMENT ||
        shot_status == OPS_PROCESS_STATUS_INVALID_INPUT ||
        spin_status == OPS_SPIN_STATUS_INVALID_ARGUMENT) {
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_PROCESSING;
        publish_snapshot(controller, now_us, NULL);
        (void)atomic_compare_exchange_strong_explicit(&algorithm_scratch_owner,
                                                       &controller,
                                                       NULL,
                                                       memory_order_release,
                                                       memory_order_relaxed);
        return false;
    }
    controller->state = RADAR_CONTROLLER_READY;
    controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
    publish_snapshot(controller, now_us, result);
    controller->raw_capture_retained = controller->raw_retention_requested;
    if (!controller->raw_capture_retained)
        ops_parser_reset(&controller->parser, &controller->capture);
    (void)atomic_compare_exchange_strong_explicit(&algorithm_scratch_owner,
                                                   &controller,
                                                   NULL,
                                                   memory_order_release,
                                                   memory_order_relaxed);
    return true;
}

void radar_controller_set_raw_retention(radar_controller_t *controller, bool enabled) {
    if (controller != NULL) controller->raw_retention_requested = enabled;
}

bool radar_controller_release_raw_capture(radar_controller_t *controller) {
    if (controller == NULL || !controller->raw_capture_retained) return false;
    controller->raw_capture_retained = false;
    ops_parser_reset(&controller->parser, &controller->capture);
    return true;
}

bool radar_controller_raw_metadata_read(const radar_controller_t *controller,
                                        ops_raw_capture_metadata_t *metadata) {
    if (controller == NULL || metadata == NULL || !controller->raw_capture_retained) return false;
    ops_portable_sync_t *sync = (ops_portable_sync_t *)&controller->publication_sync;
    ops_portable_sync_lock(sync);
    const radar_controller_snapshot_t *s = &controller->snapshot;
    if (!s->accepted_result_valid) { ops_portable_sync_unlock(sync); return false; }
    *metadata = (ops_raw_capture_metadata_t){
        .sequence = s->accepted_sequence, .completed_at_us = s->accepted_completed_at_us,
        .config_revision = s->accepted_config_revision, .sample_rate_hz = OPS_SPIN_SAMPLE_RATE_HZ,
        .trigger_offset_us = s->shot_diagnostics.trigger_offset_us,
        .launch_evidence_omission = (uint8_t)s->launch_evidence.omission_reason,
        .shot_rejection = (uint8_t)s->shot_diagnostics.rejection_reason,
        .spin_rejection = (uint8_t)s->spin_diagnostics.rejection_reason,
        .ball_record = s->shot_diagnostics.ball_selected_record_index,
        .ball_peak = s->shot_diagnostics.ball_selected_peak_index,
        .club_record = s->shot_diagnostics.club_stage_record_index,
        .club_peak = s->shot_diagnostics.club_stage_peak_index,
        .ball_bucket_count = s->shot_diagnostics.ball_bucket_count,
        .ball_speed_mph = s->shot_diagnostics.ball_stage_speed_mph,
        .club_speed_mph = s->shot_diagnostics.club_stage_speed_mph,
        .spin_rpm = s->spin.spin_rpm, .spin_confidence = (float)s->spin.confidence,
        .spin_window_count = s->spin_diagnostics.window_samples,
        .candidate_count = s->shot_diagnostics.normalized_candidate_count,
        .threshold_tenths_mph = s->config.trigger_threshold_tenths_mph,
        .trigger_magnitude = s->config.trigger_magnitude,
        .power_reduction = s->config.fine_power_reduction,
        .ball_present = s->shot_diagnostics.ball_stage_present,
        .club_present = s->shot_diagnostics.club_stage_present,
        .spin_present = s->spin.present,
        .impact_transition_present = s->shot_diagnostics.impact_transition_present,
    };
    ops_portable_sync_unlock(sync);
    return true;
}

static bool copy_command_segment(const uint8_t *commands,
                                 size_t command_size,
                                 size_t segment_index,
                                 bool include_cr,
                                 uint8_t *out,
                                 size_t capacity,
                                 size_t *out_size) {
    size_t segment = 0u;
    size_t start = 0u;
    for (size_t index = 0u; index < command_size; ++index) {
        if (commands[index] != '\r')
            continue;
        if (segment == segment_index) {
            size_t end = index + (include_cr ? 1u : 0u);
            if (end < start || end - start > capacity)
                return false;
            memcpy(out, commands + start, end - start);
            *out_size = end - start;
            return true;
        }
        ++segment;
        start = index + 1u;
    }
    return false;
}

/* Only the four slots frozen by the launch protocol may be substituted.  A
   byte-for-byte lookup keeps all punctuation, order, writes, and delays from
   radar_commands.c immutable. */
static bool sequence_write_for_config(const launch_config_t *config,
                                      const radar_sequence_action_t *action,
                                      uint8_t *out,
                                      size_t capacity,
                                      size_t *out_size) {
    uint8_t commands[96];
    size_t command_size = 0u;
    if (config == NULL || action == NULL || out == NULL || out_size == NULL)
        return false;
    if (action->write_length == 6u &&
        memcmp(action->write_data, "ST-50\r", 6u) == 0) {
        if (launch_config_build_commands(config, commands, sizeof(commands), &command_size) !=
            LAUNCH_CONFIG_OK)
            return false;
        return copy_command_segment(commands, command_size, 0u, true,
                                    out, capacity, out_size);
    }
    if (action->write_length == 4u &&
        memcmp(action->write_data, "R>50", 4u) == 0) {
        if (launch_config_build_commands(config, commands, sizeof(commands), &command_size) !=
            LAUNCH_CONFIG_OK)
            return false;
        return copy_command_segment(commands, command_size, 1u, false,
                                    out, capacity, out_size);
    }
    if (action->write_length == 6u &&
        memcmp(action->write_data, "SM100\r", 6u) == 0) {
        if (launch_config_build_commands(config, commands, sizeof(commands), &command_size) !=
            LAUNCH_CONFIG_OK)
            return false;
        return copy_command_segment(commands, command_size, 2u, true,
                                    out, capacity, out_size);
    }
    if (action->write_length == 2u &&
        memcmp(action->write_data, "P0", 2u) == 0) {
        if (launch_config_build_commands(config, commands, sizeof(commands), &command_size) !=
            LAUNCH_CONFIG_OK)
            return false;
        return copy_command_segment(commands, command_size, 3u, false,
                                    out, capacity, out_size);
    }
    if (action->write_length > capacity)
        return false;
    memcpy(out, action->write_data, action->write_length);
    *out_size = action->write_length;
    return true;
}

static bool bench_write_for_config(const launch_config_t *config,
                                   const radar_bench_write_t *step,
                                   uint8_t *out,
                                   size_t capacity,
                                   size_t *out_size) {
    uint8_t commands[96];
    size_t command_size = 0u;

    if (config == NULL || step == NULL || out == NULL || out_size == NULL)
        return false;
    if (step->kind == RADAR_BENCH_WRITE_FIXED) {
        if (step->data == NULL || step->length > capacity)
            return false;
        memcpy(out, step->data, step->length);
        *out_size = step->length;
        return true;
    }
    if (launch_config_build_commands(config, commands, sizeof(commands),
                                     &command_size) != LAUNCH_CONFIG_OK)
        return false;
    switch (step->kind) {
    case RADAR_BENCH_WRITE_DYNAMIC_R_GT_USER:
        return copy_command_segment(commands, command_size, 1u, false,
                                    out, capacity, out_size);
    case RADAR_BENCH_WRITE_DYNAMIC_SM_USER:
        return copy_command_segment(commands, command_size, 2u, true,
                                    out, capacity, out_size);
    case RADAR_BENCH_WRITE_DYNAMIC_ST_USER:
        return copy_command_segment(commands, command_size, 0u, true,
                                    out, capacity, out_size);
    case RADAR_BENCH_WRITE_DYNAMIC_P_USER:
        return copy_command_segment(commands, command_size, 3u, false,
                                    out, capacity, out_size);
    case RADAR_BENCH_WRITE_FIXED:
    default:
        return false;
    }
}

static radar_controller_transport_status_t transport_failure(
    radar_controller_t *controller,
    radar_controller_transport_status_t status,
    uint64_t now_us) {
    controller->state = RADAR_CONTROLLER_FAILED;
    controller->failure = RADAR_CONTROLLER_FAILURE_SEQUENCE;
    publish_snapshot(controller, now_us, NULL);
    return status;
}

static radar_controller_transport_status_t transport_flush_rx_begin(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    if (!transport->flush_rx(transport->context))
        return transport_failure(controller,
                                 RADAR_CONTROLLER_TRANSPORT_FLUSH_RX,
                                 now_us);
    return RADAR_CONTROLLER_TRANSPORT_OK;
}

static void transport_flush_rx_abort(const radar_controller_transport_t *transport) {
    transport->flush_rx_abort(transport->context);
}

static void transport_flush_rx_commit(const radar_controller_transport_t *transport) {
    transport->flush_rx_commit(transport->context);
}

static radar_controller_transport_status_t execute_sequence_actions(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    bool rearm,
    uint64_t now_us) {
    uint8_t write[96];
    for (unsigned action_count = 0u; action_count <
                                  RADAR_SEQUENCE_ARM_WRITE_COUNT +
                                      RADAR_SEQUENCE_REARM_WRITE_COUNT + 8u;
         ++action_count) {
        radar_sequence_action_t action;
        if (radar_sequence_next_action(&controller->sequence, &action) !=
            RADAR_SEQUENCE_RESULT_OK)
            return transport_failure(controller,
                                     RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                     now_us);
        switch (action.type) {
        case RADAR_SEQUENCE_ACTION_RECOVER_TRANSPORT:
            if (!transport->recover(transport->context)) {
                (void)radar_sequence_handle_event(
                    &controller->sequence,
                    (radar_sequence_event_t){
                        .type = RADAR_SEQUENCE_EVENT_RECOVERY_FAILED},
                    now_us);
                return transport_failure(controller,
                                         RADAR_CONTROLLER_TRANSPORT_RECOVERY,
                                         now_us);
            }
            now_us = transport->now_us(transport->context);
            if (radar_sequence_handle_event(
                    &controller->sequence,
                    (radar_sequence_event_t){
                        .type = RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE},
                    now_us) != RADAR_SEQUENCE_RESULT_OK)
                return transport_failure(controller,
                                         RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                         now_us);
            break;
        case RADAR_SEQUENCE_ACTION_WRITE: {
            const launch_config_t *config = controller->config_owner.pending_valid
                                                 ? &controller->config_owner.pending
                                                 : &controller->config_owner.applied;
            size_t write_size = 0u;
            bool command_ready = sequence_write_for_config(
                config, &action, write, sizeof(write), &write_size);
            bool write_succeeded = command_ready &&
                                   transport->write(transport->context, write, write_size);
            if (command_ready && transport->trace_write != NULL) {
                transport->trace_write(transport->context,
                                       controller->capture_sequence,
                                       rearm,
                                       controller->sequence.write_index,
                                       write,
                                       write_size,
                                       write_succeeded);
            }
            if (!write_succeeded) {
                (void)radar_sequence_handle_event(
                    &controller->sequence,
                    (radar_sequence_event_t){
                        .type = RADAR_SEQUENCE_EVENT_WRITE_FAILED},
                    now_us);
                return transport_failure(controller,
                                         RADAR_CONTROLLER_TRANSPORT_WRITE,
                                         now_us);
            }
            now_us = transport->now_us(transport->context);
            if (radar_sequence_handle_event(
                    &controller->sequence,
                    (radar_sequence_event_t){
                        .type = RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED},
                    now_us) != RADAR_SEQUENCE_RESULT_OK)
                return transport_failure(controller,
                                         RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                         now_us);
            break;
        }
        case RADAR_SEQUENCE_ACTION_WAIT:
            if (!transport->wait_until(transport->context, action.deadline_us))
                return transport_failure(controller,
                                         RADAR_CONTROLLER_TRANSPORT_WAIT,
                                         now_us);
            if (radar_sequence_handle_event(
                    &controller->sequence,
                    (radar_sequence_event_t){
                        .type = RADAR_SEQUENCE_EVENT_DEADLINE_REACHED},
                    action.deadline_us) != RADAR_SEQUENCE_RESULT_OK)
                return transport_failure(controller,
                                         RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                         action.deadline_us);
            now_us = action.deadline_us;
            break;
        case RADAR_SEQUENCE_ACTION_NONE:
            if ((!rearm && radar_sequence_state(&controller->sequence) ==
                              RADAR_SEQUENCE_STATE_ARMED) ||
                (rearm && radar_sequence_state(&controller->sequence) ==
                              RADAR_SEQUENCE_STATE_READY))
                return RADAR_CONTROLLER_TRANSPORT_OK;
            return transport_failure(controller,
                                     RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                     now_us);
        case RADAR_SEQUENCE_ACTION_FAILED:
        default:
            return transport_failure(controller,
                                     RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                     now_us);
        }
    }
    return transport_failure(controller,
                             RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                             now_us);
}

radar_controller_transport_status_t radar_controller_boot(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    if (controller == NULL || transport == NULL || transport->recover == NULL ||
        transport->write == NULL || transport->wait_until == NULL ||
        transport->now_us == NULL ||
        transport->flush_rx == NULL || transport->flush_rx_commit == NULL ||
        transport->flush_rx_abort == NULL)
        return RADAR_CONTROLLER_TRANSPORT_ARGUMENT;
    if (radar_sequence_state(&controller->sequence) !=
        RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY)
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;
    radar_controller_transport_status_t status = execute_sequence_actions(
        controller, transport, false, now_us);
    if (status != RADAR_CONTROLLER_TRANSPORT_OK)
        return status;
    status = transport_flush_rx_begin(controller, transport, now_us);
    if (status != RADAR_CONTROLLER_TRANSPORT_OK)
        return status;
    if (radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
            now_us) != RADAR_SEQUENCE_RESULT_OK) {
        transport_flush_rx_abort(transport);
        return transport_failure(controller, RADAR_CONTROLLER_TRANSPORT_SEQUENCE, now_us);
    }
    radar_controller_begin_capture_at(controller,
                                      transport->now_us(transport->context));
    transport_flush_rx_commit(transport);
    return RADAR_CONTROLLER_TRANSPORT_OK;
}

static radar_controller_transport_status_t radar_controller_bench_failure(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    /* A bounded drain/query failure can happen while CONFIGURING, while a
       final-write or fill-wait failure happens after the deferred sequence
       completion has entered its quiet wait.  TIMEOUT is the sequence's
       common disruption event and forces both states to FAILED. */
    (void)radar_sequence_handle_event(
        &controller->sequence,
        (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_TIMEOUT},
        now_us);
    transport_flush_rx_abort(transport);
    return transport_failure(controller,
                             RADAR_CONTROLLER_TRANSPORT_BENCH,
                             now_us);
}

radar_controller_transport_status_t radar_controller_bench_boot(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    size_t guard_count = 0u;
    size_t final_count = 0u;
    size_t query_count = 0u;
    const radar_bench_write_t *guard = radar_bench_guard_writes(&guard_count);
    const radar_bench_write_t *final = radar_bench_final_writes(&final_count);
    const radar_bench_query_command_t *queries = radar_bench_queries(&query_count);
    uint8_t write[96];

    if (controller == NULL || transport == NULL || transport->recover == NULL ||
        transport->write == NULL || transport->wait_until == NULL ||
        transport->now_us == NULL || transport->flush_rx == NULL ||
        transport->flush_rx_commit == NULL || transport->flush_rx_abort == NULL ||
        transport->bench_drain_tail == NULL || transport->bench_query == NULL ||
        transport->bench_poll_events == NULL ||
        guard == NULL || final == NULL || queries == NULL ||
        guard_count != RADAR_BENCH_GUARD_WRITE_COUNT ||
        final_count != RADAR_BENCH_FINAL_WRITE_COUNT ||
        query_count != RADAR_BENCH_QUERY_COUNT)
        return RADAR_CONTROLLER_TRANSPORT_ARGUMENT;
    if (radar_sequence_state(&controller->sequence) !=
        RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY)
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;

    if (!transport->recover(transport->context)) {
        (void)radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_RECOVERY_FAILED},
            now_us);
        return transport_failure(controller,
                                 RADAR_CONTROLLER_TRANSPORT_RECOVERY,
                                 now_us);
    }
    now_us = transport->now_us(transport->context);
    if (radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE},
            now_us) != RADAR_SEQUENCE_RESULT_OK)
        return transport_failure(controller,
                                 RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                 now_us);

    /* Begin before PI so every guarded write, tail read, query, final live
       write, and fill wait stays under one RX boundary owner. */
    if (transport_flush_rx_begin(controller, transport, now_us) !=
        RADAR_CONTROLLER_TRANSPORT_OK)
        return RADAR_CONTROLLER_TRANSPORT_FLUSH_RX;

    const launch_config_t *config = controller->config_owner.pending_valid
                                         ? &controller->config_owner.pending
                                         : &controller->config_owner.applied;
    for (size_t index = 0u; index < guard_count; ++index) {
        size_t write_size = 0u;
        bool command_ready = bench_write_for_config(
            config, &guard[index], write, sizeof(write), &write_size);
        bool write_succeeded = command_ready &&
                               transport->write(transport->context,
                                                write, write_size);
        if (transport->bench_trace_write != NULL && command_ready)
            transport->bench_trace_write(transport->context, index, write,
                                         write_size, write_succeeded);
        if (!write_succeeded)
            return radar_controller_bench_failure(controller, transport,
                                                   now_us);
        now_us = transport->now_us(transport->context);
        /* SZ is the final guarded write. Defer the state-machine completion
           event until after the drain, queries, final writes, and fill wait. */
        if (index + 1u < guard_count &&
            radar_sequence_handle_event(
                &controller->sequence,
                (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED},
                now_us) != RADAR_SEQUENCE_RESULT_OK)
            return radar_controller_bench_failure(controller, transport, now_us);
    }

    if (transport->bench_drain_tail(transport->context) !=
        RADAR_CONTROLLER_BENCH_IO_OK)
        return radar_controller_bench_failure(controller, transport, now_us);
    for (size_t index = 0u; index < query_count; ++index) {
        if (queries[index].query == RADAR_BENCH_QUERY_MODULE &&
            transport->bench_trace_config != NULL)
            transport->bench_trace_config(
                transport->context, config->revision,
                config->fine_power_reduction, queries[index].query);
        if (transport->bench_query(transport->context, queries[index].query) !=
            RADAR_CONTROLLER_BENCH_IO_OK)
            return radar_controller_bench_failure(controller, transport, now_us);
    }

    for (size_t index = 0u; index < final_count; ++index) {
        /* An adapter error can queue between the last query and either live
           substitution.  Check immediately before each SM/ST write so a
           fault aborts before that write can arm the receiver. */
        if (transport->bench_poll_events(transport->context) !=
            RADAR_CONTROLLER_BENCH_IO_OK)
            return radar_controller_bench_failure(
                controller, transport,
                transport->now_us(transport->context));
        size_t write_size = 0u;
        bool command_ready = bench_write_for_config(
            config, &final[index], write, sizeof(write), &write_size);
        bool write_succeeded = command_ready &&
                               transport->write(transport->context,
                                                write, write_size);
        if (transport->bench_trace_write != NULL && command_ready)
            transport->bench_trace_write(transport->context,
                                         guard_count + index,
                                         write, write_size, write_succeeded);
        if (!write_succeeded)
            return radar_controller_bench_failure(controller, transport,
                                                   now_us);
        now_us = transport->now_us(transport->context);
    }

    if (radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED},
            now_us) != RADAR_SEQUENCE_RESULT_OK)
        return radar_controller_bench_failure(controller, transport, now_us);
    radar_sequence_action_t action = {0};
    if (radar_sequence_next_action(&controller->sequence, &action) !=
            RADAR_SEQUENCE_RESULT_OK ||
        action.type != RADAR_SEQUENCE_ACTION_WAIT ||
        !transport->wait_until(transport->context, action.deadline_us) ||
        radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_DEADLINE_REACHED},
            action.deadline_us) != RADAR_SEQUENCE_RESULT_OK)
        return radar_controller_bench_failure(controller, transport,
                                               transport->now_us(transport->context));
    now_us = action.deadline_us;
    if (radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
            now_us) != RADAR_SEQUENCE_RESULT_OK) {
        transport_flush_rx_abort(transport);
        return transport_failure(controller,
                                 RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                 now_us);
    }
    radar_controller_begin_capture_at(controller,
                                      transport->now_us(transport->context));
    transport_flush_rx_commit(transport);
    return RADAR_CONTROLLER_TRANSPORT_OK;
}

bool radar_controller_quiesce(radar_controller_t *controller, uint64_t now_us) {
    if (controller == NULL || controller->state == RADAR_CONTROLLER_FAILED || controller->raw_capture_retained)
        return false;
    if (controller->state == RADAR_CONTROLLER_PROCESSING) {
        atomic_store_explicit(&controller->quiesce_requested, true,
                              memory_order_release);
        return false;
    }
    if (controller->capture_quiesced)
        return true;
    ops_parser_reset(&controller->parser, &controller->capture);
    atomic_store_explicit(&controller->capture_owner,
                          RADAR_CAPTURE_OWNER_CONTROLLER, memory_order_release);
    controller->capture_quiesced = true;
    atomic_store_explicit(&controller->quiesce_requested, false,
                          memory_order_release);
    controller->state = RADAR_CONTROLLER_READY;
    controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
    radar_sequence_init(&controller->sequence);
    publish_snapshot(controller, now_us, NULL);
    return true;
}

bool radar_controller_prepare_reinitialize(radar_controller_t *controller,
                                            uint64_t now_us) {
    if (controller == NULL || controller->state == RADAR_CONTROLLER_PROCESSING || controller->raw_capture_retained ||
        atomic_load_explicit(&algorithm_scratch_owner, memory_order_acquire) ==
            controller)
        return false;

    /* The caller has already captured any terminal failure telemetry and
       joined UART.  Clear only operational state; accepted result fields in
       the immutable snapshot and the committed config owner stay intact. */
    controller->deferred_config_apply = false;
    controller->config_owner.pending_valid = false;

    /* Publish the discarded draft while the terminal/operational state is
       still the state callers last observed.  This updates the pending
       revision without advertising a synthetic READY window; the later
       state reset remains internal until boot reaches RECEIVING. */
    publish_snapshot(controller, now_us, NULL);
    ops_parser_reset(&controller->parser, &controller->capture);
    atomic_store_explicit(&controller->capture_owner,
                          RADAR_CAPTURE_OWNER_CONTROLLER, memory_order_release);
    atomic_store_explicit(&controller->first_rx_trace_pending, false,
                          memory_order_release);
    atomic_store_explicit(&controller->parser_reason_cached,
                          OPS_PARSER_REASON_NONE, memory_order_release);
    atomic_store_explicit(&controller->parser_bytes_received_cached, 0u,
                          memory_order_release);
    atomic_store_explicit(&controller->quiesce_requested, false,
                          memory_order_release);
    controller->capture_quiesced = false;
    controller->parser_high_water = 0u;
    controller->uart_high_water = 0u;
    controller->state = RADAR_CONTROLLER_READY;
    controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
    atomic_store_explicit(&controller->state_atomic, (uint8_t)controller->state,
                          memory_order_release);
    atomic_store_explicit(&controller->failure_atomic, (uint8_t)controller->failure,
                          memory_order_release);
    processing_diagnostic_begin(controller, false);
    radar_sequence_init(&controller->sequence);
    /* Preparation is an internal handoff between the joined UART task and
       start_radar_runtime.  Do not publish READY here: boot can still fail
       while recovery commands are running, and a status read during that
       window must retain the prior terminal snapshot.  begin_capture_at()
       publishes RECEIVING only after transport recovery succeeds; the boot
       failure path publishes FAILED. */
    return true;
}

bool radar_controller_request_quiesce(radar_controller_t *controller) {
    if (controller == NULL || controller->state == RADAR_CONTROLLER_FAILED)
        return false;
    if (controller->state == RADAR_CONTROLLER_PROCESSING) {
        atomic_store_explicit(&controller->quiesce_requested, true,
                              memory_order_release);
        return true;
    }
    return true;
}

bool radar_controller_quiesce_requested(const radar_controller_t *controller) {
    return controller != NULL &&
           atomic_load_explicit(&controller->quiesce_requested,
                                memory_order_acquire);
}

radar_controller_transport_status_t radar_controller_resume(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    if (controller == NULL || transport == NULL || !controller->capture_quiesced ||
        transport->recover == NULL || transport->write == NULL ||
        transport->wait_until == NULL || transport->now_us == NULL ||
        transport->flush_rx == NULL ||
        transport->flush_rx_commit == NULL || transport->flush_rx_abort == NULL)
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;
    radar_sequence_init(&controller->sequence);
    controller->state = RADAR_CONTROLLER_READY;
    controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
    atomic_store_explicit(&controller->state_atomic, (uint8_t)controller->state,
                          memory_order_release);
    atomic_store_explicit(&controller->failure_atomic, (uint8_t)controller->failure,
                          memory_order_release);
    radar_controller_transport_status_t status = execute_sequence_actions(
        controller, transport, false, now_us);
    if (status != RADAR_CONTROLLER_TRANSPORT_OK)
        return status;
    status = transport_flush_rx_begin(controller, transport, now_us);
    if (status != RADAR_CONTROLLER_TRANSPORT_OK)
        return status;
    if (transport->bench_query != NULL) {
        const launch_config_t *config = controller->config_owner.pending_valid
                                             ? &controller->config_owner.pending
                                             : &controller->config_owner.applied;
        if (transport->bench_trace_config != NULL)
            transport->bench_trace_config(transport->context,
                                          config->revision,
                                          config->fine_power_reduction,
                                          RADAR_BENCH_QUERY_MODULE);
        radar_controller_bench_io_status_t query_status = transport->bench_query(
            transport->context, RADAR_BENCH_QUERY_MODULE);
        now_us = transport->now_us(transport->context);
        if (query_status != RADAR_CONTROLLER_BENCH_IO_OK)
            return radar_controller_bench_failure(controller, transport, now_us);
    }
    /* The XMC accepted every staged command.  Persistence is the final
       commit boundary; a failure leaves the pending revision untouched. */
    if (controller->config_owner.pending_valid &&
        radar_controller_apply_staged_config(controller, true) != LAUNCH_CONFIG_OK) {
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_CONFIG_APPLY;
        publish_snapshot(controller, now_us, NULL);
        transport_flush_rx_abort(transport);
        return RADAR_CONTROLLER_TRANSPORT_CONFIG;
    }
    if (radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
            now_us) != RADAR_SEQUENCE_RESULT_OK) {
        transport_flush_rx_abort(transport);
        return transport_failure(controller, RADAR_CONTROLLER_TRANSPORT_SEQUENCE, now_us);
    }
    controller->capture_quiesced = false;
    atomic_store_explicit(&controller->quiesce_requested, false,
                          memory_order_release);
    radar_controller_begin_capture_at(controller,
                                      transport->now_us(transport->context));
    transport_flush_rx_commit(transport);
    return RADAR_CONTROLLER_TRANSPORT_OK;
}

radar_controller_transport_status_t radar_controller_apply_staged_config_transaction(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    if (controller == NULL || transport == NULL || transport->recover == NULL ||
        transport->write == NULL || transport->wait_until == NULL ||
        transport->now_us == NULL || transport->flush_rx == NULL ||
        transport->flush_rx_commit == NULL || transport->flush_rx_abort == NULL)
        return RADAR_CONTROLLER_TRANSPORT_ARGUMENT;
    if (!controller->config_owner.pending_valid)
        return RADAR_CONTROLLER_TRANSPORT_CONFIG;
    if (controller->state == RADAR_CONTROLLER_PROCESSING ||
        controller->state == RADAR_CONTROLLER_FAILED)
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;
    if (!controller->capture_quiesced &&
        !radar_controller_quiesce(controller, now_us))
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;
    return radar_controller_resume(controller, transport, now_us);
}

bool radar_controller_is_quiesced(const radar_controller_t *controller) {
    return controller != NULL && controller->capture_quiesced;
}

void radar_controller_record_failure(radar_controller_t *controller,
                                     radar_controller_failure_t failure,
                                     uint64_t now_us) {
    if (controller == NULL)
        return;
    controller->state = RADAR_CONTROLLER_FAILED;
    controller->failure = failure == RADAR_CONTROLLER_FAILURE_NONE
        ? RADAR_CONTROLLER_FAILURE_SEQUENCE : failure;
    publish_snapshot(controller, now_us, NULL);
}

radar_controller_transport_status_t radar_controller_rearm(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us) {
    if (controller == NULL || transport == NULL || transport->recover == NULL ||
        transport->write == NULL || transport->wait_until == NULL ||
        transport->now_us == NULL ||
        transport->flush_rx == NULL || transport->flush_rx_commit == NULL ||
        transport->flush_rx_abort == NULL)
        return RADAR_CONTROLLER_TRANSPORT_ARGUMENT;
    if (controller->state != RADAR_CONTROLLER_READY || controller->raw_capture_retained ||
        atomic_load_explicit(&controller->capture_owner, memory_order_acquire) !=
            RADAR_CAPTURE_OWNER_CONTROLLER)
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;
    if (radar_sequence_state(&controller->sequence) !=
        RADAR_SEQUENCE_STATE_QUIET_COMPLETING)
        return RADAR_CONTROLLER_TRANSPORT_SEQUENCE;
    if (radar_sequence_poll(&controller->sequence, now_us) != RADAR_SEQUENCE_RESULT_OK)
        return transport_failure(controller,
                                 RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
                                 now_us);
    radar_controller_transport_status_t status = execute_sequence_actions(
        controller, transport, true, now_us);
    if (status != RADAR_CONTROLLER_TRANSPORT_OK)
        return status;
    status = transport_flush_rx_begin(controller, transport, now_us);
    if (status != RADAR_CONTROLLER_TRANSPORT_OK)
        return status;
    if (controller->config_owner.pending_valid &&
        radar_controller_apply_staged_config(controller, true) != LAUNCH_CONFIG_OK) {
        /* XMC accepted the pending bytes, but persistence did not.  Keep the
           pending revision and stop before a new capture can claim the
           uncommitted configuration. */
        controller->state = RADAR_CONTROLLER_FAILED;
        controller->failure = RADAR_CONTROLLER_FAILURE_CONFIG_APPLY;
        publish_snapshot(controller, now_us, NULL);
        transport_flush_rx_abort(transport);
        return RADAR_CONTROLLER_TRANSPORT_CONFIG;
    }
    if (radar_sequence_handle_event(
            &controller->sequence,
            (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
            now_us) != RADAR_SEQUENCE_RESULT_OK) {
        transport_flush_rx_abort(transport);
        return transport_failure(controller, RADAR_CONTROLLER_TRANSPORT_SEQUENCE, now_us);
    }
    radar_controller_begin_capture_at(controller,
                                      transport->now_us(transport->context));
    transport_flush_rx_commit(transport);
    return RADAR_CONTROLLER_TRANSPORT_OK;
}

launch_config_status_t radar_controller_stage_config(radar_controller_t *controller,
                                                      const launch_config_patch_t *patch,
                                                      uint32_t expected_revision) {
    if (controller == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (controller->raw_capture_retained) return LAUNCH_CONFIG_ERR_RUNTIME;
    launch_config_status_t status = launch_config_stage(&controller->config_owner,
                                                         patch,
                                                         expected_revision);
    if (status == LAUNCH_CONFIG_OK &&
        (controller->state == RADAR_CONTROLLER_RECEIVING ||
         controller->state == RADAR_CONTROLLER_PROCESSING))
        controller->deferred_config_apply = true;
    publish_snapshot(controller, 0u, NULL);
    return status;
}

launch_config_status_t radar_controller_apply_staged_config(radar_controller_t *controller,
                                                             bool runtime_applied) {
    if (controller == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (!controller->config_owner.pending_valid)
        return LAUNCH_CONFIG_ERR_FORMAT;
    if (controller->state == RADAR_CONTROLLER_RECEIVING ||
        controller->state == RADAR_CONTROLLER_PROCESSING) {
        controller->deferred_config_apply = true;
        return LAUNCH_CONFIG_OK;
    }
    if (runtime_applied && controller->persist_config != NULL &&
        !controller->persist_config(controller->persist_config_context,
                                    &controller->config_owner.pending))
        runtime_applied = false;
    launch_config_t applied;
    launch_config_status_t status = launch_config_apply_pending(&controller->config_owner,
                                                                runtime_applied,
                                                                &applied);
    if (status == LAUNCH_CONFIG_ERR_RUNTIME) {
        controller->failure = RADAR_CONTROLLER_FAILURE_CONFIG_APPLY;
        publish_snapshot(controller, 0u, NULL);
        return status;
    }
    if (status == LAUNCH_CONFIG_OK) {
        controller->deferred_config_apply = false;
        controller->failure = RADAR_CONTROLLER_FAILURE_NONE;
        publish_snapshot(controller, 0u, NULL);
    }
    return status;
}

bool radar_controller_discard_staged_config(radar_controller_t *controller) {
    if (controller == NULL || !controller->config_owner.pending_valid)
        return false;
    controller->config_owner.pending_valid = false;
    controller->deferred_config_apply = false;
    publish_snapshot(controller, 0u, NULL);
    return true;
}

bool radar_controller_snapshot_read(const radar_controller_t *controller,
                                    radar_controller_snapshot_t *snapshot) {
    if (controller == NULL || snapshot == NULL)
        return false;
    ops_portable_sync_t *sync = (ops_portable_sync_t *)&controller->publication_sync;
    ops_portable_sync_lock(sync);
    *snapshot = controller->snapshot;
    ops_portable_sync_unlock(sync);
    return true;
}

bool radar_controller_result_projection_read(
    const radar_controller_t *controller,
    radar_controller_result_projection_t *projection) {
    if (controller == NULL || projection == NULL)
        return false;
    ops_portable_sync_t *sync = (ops_portable_sync_t *)&controller->publication_sync;
    ops_portable_sync_lock(sync);
        projection->valid = controller->snapshot.accepted_result_valid;
        projection->sequence = controller->snapshot.accepted_sequence;
        projection->completed_at_us = controller->snapshot.accepted_completed_at_us;
        projection->config_revision = controller->snapshot.accepted_config_revision;
        projection->shot = controller->snapshot.shot;
        projection->spin.present = controller->snapshot.spin.present;
        projection->spin.unit = controller->snapshot.spin.unit;
        projection->spin.source = controller->snapshot.spin.source;
        projection->spin.kind = controller->snapshot.spin.kind;
        projection->spin.validity = controller->snapshot.spin.validity;
        projection->spin.rejection_reason = controller->snapshot.spin.rejection_reason;
        projection->spin.spin_rpm = controller->snapshot.spin.spin_rpm;
        projection->spin.confidence = controller->snapshot.spin.confidence;
        projection->launch_evidence = controller->snapshot.launch_evidence;
        projection->algorithm_timing = controller->snapshot.algorithm_timing;
    ops_portable_sync_unlock(sync);
    return true;
}

bool radar_controller_capture_diagnostic_read(
    const radar_controller_t *controller,
    radar_controller_capture_diagnostic_t *diagnostic) {
    if (controller == NULL || diagnostic == NULL)
        return false;
    ops_portable_sync_t *sync = (ops_portable_sync_t *)&controller->publication_sync;
    ops_portable_sync_lock(sync);
        diagnostic->sequence = controller->snapshot.sequence;
        diagnostic->generation = controller->snapshot.generation;
        diagnostic->state = controller->snapshot.state;
        diagnostic->failure = controller->snapshot.failure;
        diagnostic->parser_high_water = controller->snapshot.parser_high_water;
        diagnostic->uart_high_water = controller->snapshot.uart_high_water;
        diagnostic->parser_reason = controller->snapshot.parser_reason;
        diagnostic->parser_bytes_received = controller->snapshot.parser_bytes_received;
    ops_portable_sync_unlock(sync);
    return true;
}

bool radar_controller_capture_failure_progress_read(
    const radar_controller_t *controller,
    ops_parser_progress_t *progress) {
    radar_controller_capture_diagnostic_t diagnostic;
    if (controller == NULL || progress == NULL ||
        !radar_controller_capture_diagnostic_read(controller, &diagnostic) ||
        diagnostic.state != RADAR_CONTROLLER_FAILED ||
        diagnostic.failure != RADAR_CONTROLLER_FAILURE_PARSER ||
        ops_parser_status(&controller->parser) == OPS_PARSER_STATUS_IN_PROGRESS)
        return false;
    /* Parser terminal status is immutable until the next explicit capture
       begin. The UART owner has therefore stopped mutating these fields. */
    ops_parser_progress_read(&controller->parser, progress);
    return true;
}

bool radar_controller_is_receiving_capture_data(
    const radar_controller_t *controller) {
    if (controller == NULL ||
        radar_controller_state(controller) != RADAR_CONTROLLER_RECEIVING)
        return false;
    return atomic_load_explicit(&controller->capture_first_rx_seen,
                                memory_order_acquire);
}

bool radar_controller_config_snapshot_read(
    const radar_controller_t *controller,
    radar_controller_config_snapshot_t *snapshot) {
    if (controller == NULL || snapshot == NULL)
        return false;
    ops_portable_sync_t *sync = (ops_portable_sync_t *)&controller->publication_sync;
    ops_portable_sync_lock(sync);
        snapshot->state = controller->snapshot.state;
        snapshot->config_revision = controller->snapshot.config_revision;
        snapshot->pending_config_revision = controller->snapshot.pending_config_revision;
        snapshot->config = controller->snapshot.config;
        snapshot->generation = controller->snapshot.generation;
    ops_portable_sync_unlock(sync);
    return true;
}

bool radar_controller_processing_diagnostic_read(
    const radar_controller_t *controller,
    radar_controller_processing_diagnostic_t *diagnostic) {
    if (controller == NULL || diagnostic == NULL)
        return false;
    ops_portable_sync_t *sync = (ops_portable_sync_t *)&controller->publication_sync;
    ops_portable_sync_lock(sync);
    bool ready = atomic_load_explicit(&controller->processing_diagnostic_ready,
                                      memory_order_acquire);
    if (ready)
        *diagnostic = controller->processing_diagnostic;
    ops_portable_sync_unlock(sync);
    return ready;
}

radar_controller_state_t radar_controller_state(const radar_controller_t *controller) {
    return controller == NULL ? RADAR_CONTROLLER_FAILED :
        (radar_controller_state_t)atomic_load_explicit(&controller->state_atomic,
                                                        memory_order_acquire);
}

radar_controller_failure_t radar_controller_failure(const radar_controller_t *controller) {
    return controller == NULL ? RADAR_CONTROLLER_FAILURE_PROCESSING :
        (radar_controller_failure_t)atomic_load_explicit(&controller->failure_atomic,
                                                          memory_order_acquire);
}

const radar_sequence_t *radar_controller_sequence(const radar_controller_t *controller) {
    return controller == NULL ? NULL : &controller->sequence;
}
