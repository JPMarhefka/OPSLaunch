/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "radar_controller.h"
#include "ops_raw_service.h"

#include <assert.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>

#if defined(OPS_PRIVATE_FIXTURES) && !defined(OPS_PRIVATE_FIXTURE_ROOT)
#error "OPS_PRIVATE_FIXTURE_ROOT must be supplied for private fixture tests"
#endif

_Static_assert(sizeof(radar_controller_capture_diagnostic_t) <= 32u,
               "capture diagnostic must remain compact for the UART task stack");
_Static_assert(sizeof(radar_controller_config_snapshot_t) <= 32u,
               "config snapshot must remain compact for the main task stack");

#if defined(OPS_PRIVATE_FIXTURES)
typedef struct { radar_controller_t *controller; bool allow_pause; bool paused; } process_test_context_t;
static bool process_test_pause(void *opaque) {
    process_test_context_t *context = opaque;
    context->paused = context->allow_pause;
    return context->paused;
}
static bool process_test_capture(void *opaque) {
    process_test_context_t *context = opaque;
    assert(context->paused);
    return radar_controller_process_capture(context->controller, 1800000u);
}
#endif

static void test_set_controller_state(radar_controller_t *controller,
                                       radar_controller_state_t state) {
    controller->state = state;
    atomic_store_explicit(&controller->state_atomic, (uint8_t)state,
                          memory_order_release);
}

static void test_uart_path_only_accumulates_until_controller_poll(void) {
    radar_controller_t controller;
    static const uint8_t capture[] =
        "{\"sample_time\":1}\n";
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture(&controller);
    assert(radar_controller_feed_uart(&controller, capture, sizeof(capture) - 1u, 100u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_poll(&controller, 100u + OPS_PARSER_QUIET_WINDOW_US) !=
           OPS_PARSER_STATUS_COMPLETE);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(radar_controller_failure(&controller) == RADAR_CONTROLLER_FAILURE_PARSER);
}

static void test_failed_capture_exposes_bounded_parser_progress(void) {
    static const uint8_t metadata_and_partial[] =
        "{\"trigger_magnitude\":40}\n"
        "{\"WindowFunction\" : \"Generated Hann Window\"}\r\n"
        "{\"sample_time\":1}\n";
    radar_controller_t controller;
    ops_parser_progress_t progress;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture_at(&controller, 100u);
    assert(radar_controller_feed_uart(&controller, metadata_and_partial,
                                      sizeof(metadata_and_partial) - 1u,
                                      1000u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 751000u) ==
           OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    assert(radar_controller_capture_failure_progress_read(&controller, &progress));
    assert(progress.sample_time_valid);
    assert(!progress.trigger_time_valid);
    assert(!progress.i_valid);
    assert(!progress.q_valid);
    assert(!progress.sz_present);
    assert(progress.bytes_received == sizeof(metadata_and_partial) - 1u);
    assert(progress.ignored_metadata == 2u);
    assert(progress.last_poll_us == 751000u);
}

#if defined(OPS_PRIVATE_FIXTURES)
static void test_capture_boundaries_publish_receiving_and_processing(void) {
    static uint8_t wire[70000];
    radar_controller_t controller;
    radar_controller_snapshot_t snapshot;
    FILE *file = fopen(OPS_PRIVATE_FIXTURE_ROOT "/shot-001/rx.bin", "rb");
    assert(file != NULL);
    size_t length = fread(wire, 1u, sizeof(wire), file);
    assert(!ferror(file));
    assert(feof(file));
    assert(fclose(file) == 0);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    controller.sequence.state = RADAR_SEQUENCE_STATE_ARMED;
    radar_controller_begin_capture(&controller);
    assert(radar_sequence_handle_event(
               &controller.sequence,
               (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
               0u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_RECEIVING);
    assert(snapshot.sequence == 1u);
    assert(snapshot.completed_at_us == 0u);

    assert(radar_controller_feed_uart(&controller, wire, length, 1000000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    ops_parser_status_t completion = radar_controller_poll(&controller, 1750000u);
    assert(completion == OPS_PARSER_STATUS_COMPLETE);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_PROCESSING);
    assert(snapshot.sequence == 1u);
    assert(snapshot.completed_at_us == 1750000u);
}

static void test_failed_attempt_does_not_replace_accepted_resync_result(void) {
    static uint8_t wire[70000];
    radar_controller_t controller;
    radar_controller_snapshot_t snapshot;
    radar_controller_processing_diagnostic_t attempt;
    FILE *file = fopen(OPS_PRIVATE_FIXTURE_ROOT "/shot-001/rx.bin", "rb");
    assert(file != NULL);
    size_t length = fread(wire, 1u, sizeof(wire), file);
    assert(!ferror(file));
    assert(feof(file));
    assert(fclose(file) == 0);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    controller.sequence.state = RADAR_SEQUENCE_STATE_ARMED;
    radar_controller_begin_capture_at(&controller, 100u);
    assert(radar_sequence_handle_event(
               &controller.sequence,
               (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
               100u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_controller_feed_uart(&controller, wire, length, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 1750000u) == OPS_PARSER_STATUS_COMPLETE);
    assert(radar_controller_process_capture(&controller, 1800000u));
    radar_controller_processing_diagnostic_t accepted_diagnostic;
    assert(radar_controller_processing_diagnostic_read(&controller,
                                                       &accepted_diagnostic));
    assert((accepted_diagnostic.algorithm_timing.valid_mask &
            OPS_ALGORITHM_TIMING_ACQUISITION) != 0u);
    /* Completion is recorded at parser quiet-window completion, not at the
       later controller-owner processing call. */
    assert(accepted_diagnostic.algorithm_timing.acquisition_us == 1749000u);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.accepted_result_valid);
    assert(snapshot.accepted_sequence == 1u);
    radar_controller_result_projection_t projection;
    assert(radar_controller_result_projection_read(&controller, &projection));
    assert(projection.valid);
    assert(projection.sequence == 1u);

    radar_controller_begin_capture_at(&controller, 2000000u);
    controller.capture.valid = false;
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);
    assert(!radar_controller_process_capture(&controller, 2100000u));
    assert(radar_controller_processing_diagnostic_read(&controller, &attempt));
    assert(attempt.sequence == 2u);
    assert(attempt.shot_status == OPS_PROCESS_STATUS_INVALID_INPUT);
    assert(attempt.candidate_count == 0u);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_FAILED);
    assert(snapshot.accepted_result_valid);
    assert(snapshot.accepted_sequence == 1u);
    assert(snapshot.sequence == 2u);
    assert(radar_controller_result_projection_read(&controller, &projection));
    assert(projection.valid);
    assert(projection.sequence == 1u);
}
#endif

static void test_first_rx_trace_claim_is_once_per_capture(void) {
    radar_controller_t controller;
    uint32_t sequence = 0u;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture(&controller);
    assert(radar_controller_claim_first_rx_trace(&controller, &sequence));
    assert(sequence == 1u);
    assert(!radar_controller_claim_first_rx_trace(&controller, &sequence));

    radar_controller_begin_capture(&controller);
    assert(radar_controller_claim_first_rx_trace(&controller, &sequence));
    assert(sequence == 2u);
}

static void test_xmc_setup_metadata_does_not_start_capture_deadline(void) {
    static const uint8_t xmc_setup_metadata[] =
        "{\"WindowFunction\" : \"Generated Hann Window\"}\r\n";
    _Static_assert(sizeof(xmc_setup_metadata) - 1u == 46u,
                   "observed XMC setup metadata must remain exact");
    radar_controller_t controller;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture(&controller);
    assert(radar_controller_feed_uart(&controller, xmc_setup_metadata,
                                      sizeof(xmc_setup_metadata) - 1u, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 1000u +
                                 OPS_PARSER_QUIET_WINDOW_US + 1u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_failure(&controller) == RADAR_CONTROLLER_FAILURE_NONE);
    assert(ops_parser_reason(&controller.parser) == OPS_PARSER_REASON_NONE);
    assert(!controller.capture.sample_time_valid);
    assert(controller.capture.diagnostics.bytes_received == 46u);
}

static void test_zero_length_chunk_does_not_consume_first_rx_trace(void) {
    static const uint8_t delayed_sz_ack[] =
        "{\"ContinuousSampling\":\"Process Continuous Sampling Raw Data enabled\"}\r\n";
    _Static_assert(sizeof(delayed_sz_ack) - 1u == 71u,
                   "candidate SZ acknowledgement must remain exact");
    radar_controller_t controller;
    uint32_t sequence = 0u;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture(&controller);
    assert(!radar_controller_claim_first_rx_trace_for_chunk(&controller, 0u,
                                                             &sequence));
    assert(radar_controller_claim_first_rx_trace_for_chunk(
        &controller, sizeof(delayed_sz_ack) - 1u, &sequence));
    assert(sequence == 1u);
}

static void test_snapshot_publication_uses_cached_parser_diagnostics(void) {
    static const uint8_t delayed_sz_ack[] =
        "{\"ContinuousSampling\":\"Process Continuous Sampling Raw Data enabled\"}\r\n";
    radar_controller_t controller;
    radar_controller_capture_diagnostic_t diagnostic;
    launch_config_patch_t patch = {0};
    FILE *source_file = fopen("main/radar_controller.c", "rb");
    char source[16384];
    size_t source_size;

    assert(source_file != NULL);
    source_size = fread(source, 1u, sizeof(source) - 1u, source_file);
    assert(fclose(source_file) == 0);
    source[source_size] = '\0';
    const char *publish = strstr(source, "static void publish_snapshot");
    const char *next_function = publish == NULL
        ? NULL : strstr(publish, "static void radar_controller_init_impl");
    assert(publish != NULL);
    assert(next_function != NULL);
    assert(strstr(publish, "ops_parser_reason(&controller->parser)") == NULL ||
           strstr(publish, "ops_parser_reason(&controller->parser)") >= next_function);
    assert(strstr(publish, "controller->capture.diagnostics.bytes_received") == NULL ||
           strstr(publish, "controller->capture.diagnostics.bytes_received") >= next_function);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture(&controller);
    assert(radar_controller_feed_uart(&controller, delayed_sz_ack,
                                      sizeof(delayed_sz_ack) - 1u, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    patch.trigger_magnitude = true;
    patch.trigger_magnitude_value = 55u;
    assert(radar_controller_stage_config(&controller, &patch, 1u) == LAUNCH_CONFIG_OK);
    assert(radar_controller_capture_diagnostic_read(&controller, &diagnostic));
    assert(diagnostic.parser_reason == OPS_PARSER_REASON_NONE);
    assert(diagnostic.parser_bytes_received == 71u);
    assert(radar_controller_poll(&controller, 1000u + OPS_PARSER_QUIET_WINDOW_US) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_capture_diagnostic_read(&controller, &diagnostic));
    assert(diagnostic.state == RADAR_CONTROLLER_RECEIVING);
    assert(diagnostic.failure == RADAR_CONTROLLER_FAILURE_NONE);
    assert(diagnostic.parser_reason == OPS_PARSER_REASON_NONE);
    assert(diagnostic.parser_bytes_received == 71u);
}

static void test_immutable_snapshot_has_one_generation(void) {
    radar_controller_t controller;
    radar_controller_snapshot_t snapshot;
    launch_config_patch_t patch = {0};
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.config_revision == 1u);
    patch.trigger_magnitude = true;
    patch.trigger_magnitude_value = 55u;
    assert(radar_controller_stage_config(&controller, &patch, 1u) == LAUNCH_CONFIG_OK);
    assert(radar_controller_apply_staged_config(&controller, true) == LAUNCH_CONFIG_OK);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.config_revision == 2u);
    assert(snapshot.pending_config_revision == 0u);
    assert(snapshot.config.trigger_magnitude == 55u);
    assert(snapshot.generation % 2u == 0u);
}

typedef struct {
    const radar_controller_t *controller;
    atomic_bool stop;
    atomic_bool invalid;
    unsigned successful_reads;
} snapshot_reader_t;

static void *snapshot_reader(void *context) {
    snapshot_reader_t *reader = context;
    while (!atomic_load_explicit(&reader->stop, memory_order_acquire)) {
        radar_controller_snapshot_t snapshot;
        if (!radar_controller_snapshot_read(reader->controller, &snapshot)) {
            sched_yield();
            continue;
        }
        reader->successful_reads++;
        if ((snapshot.generation & 1u) != 0u ||
            snapshot.config_revision != snapshot.config.revision ||
            (snapshot.accepted_result_valid &&
             snapshot.accepted_sequence > snapshot.sequence)) {
            atomic_store_explicit(&reader->invalid, true, memory_order_release);
            break;
        }
    }
    return NULL;
}

static void test_snapshot_reader_never_observes_torn_in_place_publication(void) {
    radar_controller_t controller;
    snapshot_reader_t reader = {
        .controller = &controller,
    };
    pthread_t thread;
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    atomic_init(&reader.stop, false);
    atomic_init(&reader.invalid, false);
    assert(pthread_create(&thread, NULL, snapshot_reader, &reader) == 0);
    for (unsigned iteration = 0u; iteration < 400u; ++iteration) {
        launch_config_patch_t patch = {
            .trigger_magnitude = true,
            .trigger_magnitude_value = (uint16_t)(40u + iteration % 20u),
        };
        uint32_t revision = controller.config_owner.applied.revision;
        assert(radar_controller_stage_config(&controller, &patch, revision) ==
               LAUNCH_CONFIG_OK);
        assert(radar_controller_apply_staged_config(&controller, true) ==
               LAUNCH_CONFIG_OK);
        sched_yield();
    }
    atomic_store_explicit(&reader.stop, true, memory_order_release);
    assert(pthread_join(thread, NULL) == 0);
    assert(reader.successful_reads > 0u);
    assert(!atomic_load_explicit(&reader.invalid, memory_order_acquire));
}

static void test_config_failure_is_typed_and_recoverable(void) {
    radar_controller_t controller;
    launch_config_patch_t patch = {0};
    radar_controller_snapshot_t snapshot;
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    patch.trigger_threshold_tenths_mph = true;
    patch.trigger_threshold_value = 400u;
    assert(radar_controller_stage_config(&controller, &patch, 1u) == LAUNCH_CONFIG_OK);
    assert(radar_controller_apply_staged_config(&controller, false) == LAUNCH_CONFIG_ERR_RUNTIME);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.failure == RADAR_CONTROLLER_FAILURE_CONFIG_APPLY);
    assert(snapshot.pending_config_revision == 2u);
    assert(radar_controller_apply_staged_config(&controller, true) == LAUNCH_CONFIG_OK);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);
}

static void test_compact_capture_diagnostic_read_avoids_full_snapshot_copy(void) {
    radar_controller_t controller;
    radar_controller_capture_diagnostic_t diagnostic;
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture(&controller);
    controller.parser_high_water = 1234u;
    controller.uart_high_water = 2345u;

    radar_controller_record_failure(&controller,
                                    RADAR_CONTROLLER_FAILURE_PARSER,
                                    3456u);

    assert(!radar_controller_capture_diagnostic_read(NULL, &diagnostic));
    assert(!radar_controller_capture_diagnostic_read(&controller, NULL));
    assert(radar_controller_capture_diagnostic_read(&controller, &diagnostic));
    assert(diagnostic.state == RADAR_CONTROLLER_FAILED);
    assert(diagnostic.failure == RADAR_CONTROLLER_FAILURE_PARSER);
    assert(diagnostic.sequence == 1u);
    assert(diagnostic.generation == 6u);
    assert(diagnostic.parser_high_water == 1234u);
    assert(diagnostic.uart_high_water == 2345u);
}

static void test_compact_config_snapshot_read_is_consistent_and_bounded(void) {
    radar_controller_t controller;
    radar_controller_config_snapshot_t config;
    launch_config_patch_t patch = {
        .trigger_magnitude = true,
        .trigger_magnitude_value = 41u,
    };

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(!radar_controller_config_snapshot_read(NULL, &config));
    assert(!radar_controller_config_snapshot_read(&controller, NULL));
    assert(radar_controller_config_snapshot_read(&controller, &config));
    assert(config.state == RADAR_CONTROLLER_READY);
    assert(config.config_revision == 1u);
    assert(config.pending_config_revision == 0u);
    assert(config.config.revision == 1u);
    assert(config.config.trigger_magnitude == 100u);
    assert((config.generation & 1u) == 0u);

    assert(radar_controller_stage_config(&controller, &patch, 1u) == LAUNCH_CONFIG_OK);
    assert(radar_controller_config_snapshot_read(&controller, &config));
    assert(config.config_revision == 1u);
    assert(config.pending_config_revision == 2u);
    assert(config.config.revision == 1u);
    assert(config.config.trigger_magnitude == 100u);

    assert(radar_controller_apply_staged_config(&controller, true) == LAUNCH_CONFIG_OK);
    assert(radar_controller_config_snapshot_read(&controller, &config));
    assert(config.state == RADAR_CONTROLLER_READY);
    assert(config.config_revision == 2u);
    assert(config.pending_config_revision == 0u);
    assert(config.config.revision == 2u);
    assert(config.config.trigger_magnitude == 41u);

    atomic_store_explicit(&controller.snapshot_generation, 1u, memory_order_release);
    assert(radar_controller_config_snapshot_read(&controller, &config));
    assert((config.generation & 1u) == 0u);
    atomic_store_explicit(&controller.snapshot_generation,
                          controller.snapshot.generation, memory_order_release);
}

typedef struct {
    radar_controller_t *controller;
    bool flush_ok;
    size_t flush_count;
    size_t commit_count;
    size_t abort_count;
    char events[64];
    size_t event_count;
} boundary_trace_t;

static void boundary_event(boundary_trace_t *trace, char event) {
    assert(trace->event_count < sizeof(trace->events));
    trace->events[trace->event_count++] = event;
}

static bool boundary_recover(void *context) {
    boundary_trace_t *trace = context;
    boundary_event(trace, 'C');
    return true;
}

static bool boundary_write(void *context, const uint8_t *data, size_t length) {
    boundary_trace_t *trace = context;
    (void)data;
    (void)length;
    boundary_event(trace, 'W');
    return true;
}

static bool boundary_wait(void *context, uint64_t deadline_us) {
    boundary_trace_t *trace = context;
    (void)deadline_us;
    boundary_event(trace, 'T');
    return true;
}

static uint64_t boundary_now(void *context) {
    (void)context;
    return 0u;
}

static bool boundary_flush(void *context) {
    boundary_trace_t *trace = context;
    boundary_event(trace, 'R');
    trace->flush_count++;
    assert(radar_controller_state(trace->controller) !=
           RADAR_CONTROLLER_RECEIVING);
    return trace->flush_ok;
}

static void boundary_commit(void *context) {
    boundary_trace_t *trace = context;
    boundary_event(trace, 'K');
    trace->commit_count++;
    assert(radar_controller_state(trace->controller) ==
           RADAR_CONTROLLER_RECEIVING);
}

static void boundary_abort(void *context) {
    boundary_trace_t *trace = context;
    boundary_event(trace, 'A');
    trace->abort_count++;
}

static radar_controller_transport_t boundary_transport(boundary_trace_t *trace) {
    return (radar_controller_transport_t){
        .recover = boundary_recover,
        .write = boundary_write,
        .wait_until = boundary_wait,
        .now_us = boundary_now,
        .flush_rx = boundary_flush,
        .flush_rx_commit = boundary_commit,
        .flush_rx_abort = boundary_abort,
        .context = trace,
    };
}

#if defined(OPS_PRIVATE_FIXTURES)
static size_t load_structured_trigger_fixture(uint8_t *wire, size_t capacity) {
    static uint8_t source[70001];
    static const char trigger_line[] =
        "{\"trigger_velocity_detected\" : -20}\r\n";
    static const char structured_line[] =
        "{\"trigger_velocity_detected\":{\"time\":93.088,\"magnitude\":67.29}}\n";
    FILE *file = fopen(OPS_PRIVATE_FIXTURE_ROOT "/shot-001/rx.bin", "rb");
    assert(file != NULL);
    size_t source_length = fread(source, 1u, sizeof(source) - 1u, file);
    assert(!ferror(file));
    assert(feof(file));
    assert(fclose(file) == 0);
    source[source_length] = '\0';
    char *legacy_trigger = strstr((char *)source, trigger_line);
    assert(legacy_trigger != NULL);
    size_t trigger_offset = (size_t)(legacy_trigger - (char *)source);
    size_t trigger_length = sizeof(trigger_line) - 1u;
    size_t structured_length = sizeof(structured_line) - 1u;
    size_t output_length = structured_length + source_length - trigger_length;
    assert(output_length < capacity);
    memcpy(wire, structured_line, structured_length);
    memcpy(wire + structured_length, source, trigger_offset);
    memcpy(wire + structured_length + trigger_offset,
           source + trigger_offset + trigger_length,
           source_length - trigger_offset - trigger_length);
    return output_length;
}

static void test_structured_trigger_metadata_completes_and_rearms(void) {
    static uint8_t wire[70020];
    radar_controller_t controller;
    boundary_trace_t trace = {.flush_ok = true};
    size_t length = load_structured_trigger_fixture(wire, sizeof(wire));
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    trace.controller = &controller;
    controller.sequence.state = RADAR_SEQUENCE_STATE_ARMED;
    radar_controller_begin_capture_at(&controller, 100u);
    assert(radar_sequence_handle_event(
               &controller.sequence,
               (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING},
               100u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_controller_feed_uart(&controller, wire, length, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 751000u) ==
           OPS_PARSER_STATUS_COMPLETE);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_PROCESSING);
    assert(radar_controller_process_capture(&controller, 752000u));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);

    radar_controller_transport_t transport = boundary_transport(&trace);
    assert(radar_controller_rearm(&controller, &transport, 2000000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(trace.flush_count == 1u);
    assert(trace.commit_count == 1u);
}
#endif

static void assert_boundary_after_wait(const boundary_trace_t *trace) {
    assert(trace->flush_count == 1u);
    assert(trace->event_count >= 3u);
    assert(trace->events[trace->event_count - 3u] == 'T');
    assert(trace->events[trace->event_count - 2u] == 'R');
    assert(trace->events[trace->event_count - 1u] == 'K');
    assert(trace->commit_count == 1u);
    assert(trace->abort_count == 0u);
}

static void test_post_sequence_rx_boundary_boot_resume_and_rearm(void) {
    radar_controller_t controller;
    boundary_trace_t trace = {.flush_ok = true};
    radar_controller_transport_t transport;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    trace.controller = &controller;
    transport = boundary_transport(&trace);
    assert(radar_controller_boot(&controller, &transport, 1000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert_boundary_after_wait(&trace);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);

    trace.event_count = 0u;
    trace.flush_count = 0u;
    trace.commit_count = 0u;
    trace.abort_count = 0u;
    assert(radar_sequence_handle_event(
               &controller.sequence,
               (radar_sequence_event_t){
                   .type = RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE,
                   .capture_id = 1u},
               2000000u) == RADAR_SEQUENCE_RESULT_OK);
    test_set_controller_state(&controller, RADAR_CONTROLLER_READY);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);
    assert(radar_controller_rearm(&controller, &transport, 2000000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert_boundary_after_wait(&trace);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);

    trace.event_count = 0u;
    trace.flush_count = 0u;
    trace.commit_count = 0u;
    trace.abort_count = 0u;
    assert(radar_controller_quiesce(&controller, 3000000u));
    assert(radar_controller_resume(&controller, &transport, 3000000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert_boundary_after_wait(&trace);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
}

static void test_post_sequence_rx_boundary_failure_stops_before_capture(void) {
    radar_controller_t controller;
    boundary_trace_t trace = {.flush_ok = false};
    radar_controller_transport_t transport;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    trace.controller = &controller;
    transport = boundary_transport(&trace);
    assert(radar_controller_boot(&controller, &transport, 1000u) ==
           RADAR_CONTROLLER_TRANSPORT_FLUSH_RX);
    assert(trace.flush_count == 1u);
    assert(trace.events[trace.event_count - 1u] == 'R');
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(radar_controller_failure(&controller) == RADAR_CONTROLLER_FAILURE_SEQUENCE);
}

static void test_failed_controller_reinitialize_discards_draft_and_reboots(void) {
    static const uint8_t partial_capture[] =
        "{\"sample_time\":1}\n";
    radar_controller_t controller;
    boundary_trace_t trace = {.flush_ok = true};
    radar_controller_transport_t transport;
    radar_controller_snapshot_t snapshot;
    launch_config_patch_t patch = {
        .trigger_magnitude = true,
        .trigger_magnitude_value = 41u,
    };

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    trace.controller = &controller;
    transport = boundary_transport(&trace);
    assert(radar_controller_boot(&controller, &transport, 1000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_stage_config(&controller, &patch, 1u) ==
           LAUNCH_CONFIG_OK);
    assert(radar_controller_feed_uart(&controller, partial_capture,
                                      sizeof(partial_capture) - 1u, 2000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 2000u + OPS_PARSER_QUIET_WINDOW_US) ==
           OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(radar_controller_failure(&controller) == RADAR_CONTROLLER_FAILURE_PARSER);
    assert(radar_controller_prepare_reinitialize(&controller, 3000u));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);
    assert(radar_sequence_state(&controller.sequence) ==
           RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
    assert(atomic_load_explicit(&controller.capture_owner, memory_order_acquire) == 1u);
    assert(!controller.capture_quiesced);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_FAILED);
    assert(snapshot.failure == RADAR_CONTROLLER_FAILURE_PARSER);
    assert(snapshot.pending_config_revision == 0u);
    assert(snapshot.config_revision == 1u);
    assert(snapshot.config.trigger_magnitude == 100u);

    trace.event_count = 0u;
    trace.flush_ok = false;
    assert(radar_controller_boot(&controller, &transport, 4000u) ==
           RADAR_CONTROLLER_TRANSPORT_FLUSH_RX);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(radar_controller_failure(&controller) == RADAR_CONTROLLER_FAILURE_SEQUENCE);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_FAILED);
    assert(snapshot.failure == RADAR_CONTROLLER_FAILURE_SEQUENCE);
    trace.flush_ok = true;
    assert(radar_controller_prepare_reinitialize(&controller, 5000u));
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_FAILED);
    assert(snapshot.failure == RADAR_CONTROLLER_FAILURE_SEQUENCE);
    trace.event_count = 0u;
    assert(radar_controller_boot(&controller, &transport, 6000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
}

static void test_failed_controller_reinitialize_refuses_processing(void) {
    radar_controller_t controller;
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);
    assert(!radar_controller_prepare_reinitialize(&controller, 7000u));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_PROCESSING);
}

static void test_ready_controller_reinitialize_preserves_published_state(void) {
    radar_controller_t controller;
    boundary_trace_t trace = {.flush_ok = true};
    radar_controller_transport_t transport;
    radar_controller_snapshot_t snapshot;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    trace.controller = &controller;
    transport = boundary_transport(&trace);
    assert(radar_controller_boot(&controller, &transport, 8000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_RECEIVING);

    trace.event_count = 0u;
    assert(radar_controller_prepare_reinitialize(&controller, 9000u));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_RECEIVING);

    assert(radar_controller_boot(&controller, &transport, 10000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.state == RADAR_CONTROLLER_RECEIVING);
}

static void test_processing_projection_contains_capture_observations(void) {
    radar_controller_t controller;
    radar_controller_processing_diagnostic_t diagnostic;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture_at(&controller, 100u);
    static const uint8_t first_rx[] = "{\"sample_time\":1}\n";
    assert(radar_controller_feed_uart(&controller, first_rx,
                                      sizeof(first_rx) - 1u, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    controller.capture_completed_at_us = 1900u;
    controller.capture_completed_at_valid = true;
    controller.capture.valid = true;
    controller.capture.i_valid = true;
    controller.capture.q_valid = true;
    controller.capture.i_count = 2u;
    controller.capture.q_count = 2u;
    controller.capture.i[0] = 0u;
    controller.capture.i[1] = 4095u;
    controller.capture.q[0] = 7u;
    controller.capture.q[1] = 4096u;
    controller.capture.sample_time_valid = true;
    controller.capture.trigger_time_valid = true;
    controller.capture.sample_time_s = 1.0;
    controller.capture.trigger_time_s = 1.026;
    controller.capture.sz_base_time_s = 1.0;
    controller.capture.sz_count = 1u;
    controller.capture.sz[0].time_offset_us = 26000u;
    controller.capture.sz[0].speed_count = 1u;
    controller.capture.sz[0].magnitude_count = 1u;
    controller.capture.sz[0].unit = OPS_UNIT_MPH;
    controller.capture.sz[0].speed[0] = -25.0f;
    controller.capture.sz[0].magnitude[0] = 40.0f;
    controller.capture.clipping_known = false;
    controller.capture.clipped = false;
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);

    assert(radar_controller_process_capture(&controller, 2000u));
    assert(radar_controller_processing_diagnostic_read(&controller, &diagnostic));
    assert(diagnostic.capture_diagnostic.i.validity == OPS_CAPTURE_DIAGNOSTIC_VALID);
    assert(diagnostic.capture_diagnostic.i.exact_zero_count == 1u);
    assert(diagnostic.capture_diagnostic.i.exact_4095_count == 1u);
    assert(diagnostic.capture_diagnostic.q.outside_nominal_12bit_count == 1u);
    assert(diagnostic.capture_diagnostic.sz.negative_speed_count == 1u);
    assert(diagnostic.capture_diagnostic.sz.strongest_negative_speed == -25.0f);
    assert(diagnostic.capture_diagnostic.timing.near_trigger_valid);
    assert(diagnostic.capture_diagnostic.timing.near_trigger_first_offset_us == 26000u);
    assert((diagnostic.algorithm_timing.valid_mask &
            OPS_ALGORITHM_TIMING_ACQUISITION) != 0u);
    assert(diagnostic.algorithm_timing.acquisition_us == 900u);
    assert(!controller.capture.clipping_known);
    assert(!controller.capture.clipped);
}

static void test_acquisition_timing_requires_ordered_nonempty_rx_and_resets(void) {
    static const uint8_t bytes[] = "{\"sample_time\":1}\n";
    radar_controller_t controller;
    radar_controller_processing_diagnostic_t diagnostic;

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_begin_capture_at(&controller, 100u);
    assert(radar_controller_feed_uart(&controller, NULL, 0u, 90u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(!controller.capture_first_rx_seen);
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);
    assert(!radar_controller_process_capture(&controller, 200u));
    assert(radar_controller_processing_diagnostic_read(&controller, &diagnostic));
    assert((diagnostic.algorithm_timing.valid_mask &
            OPS_ALGORITHM_TIMING_ACQUISITION) == 0u);

    radar_controller_begin_capture_at(&controller, 300u);
    assert(radar_controller_feed_uart(&controller, bytes, sizeof(bytes) - 1u, 250u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(controller.capture_first_rx_seen && !controller.capture_first_rx_valid);
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);
    assert(!radar_controller_process_capture(&controller, 400u));
    assert(radar_controller_processing_diagnostic_read(&controller, &diagnostic));
    assert((diagnostic.algorithm_timing.valid_mask &
            OPS_ALGORITHM_TIMING_ACQUISITION) == 0u);

    radar_controller_begin_capture_at(&controller, 500u);
    assert(radar_controller_feed_uart(&controller, bytes, sizeof(bytes) - 1u, 501u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    controller.capture_completed_at_us = 550u;
    controller.capture_completed_at_valid = true;
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    atomic_store_explicit(&controller.capture_owner, 1u, memory_order_release);
    assert(!radar_controller_process_capture(&controller, 601u));
    assert(radar_controller_processing_diagnostic_read(&controller, &diagnostic));
    assert((diagnostic.algorithm_timing.valid_mask &
            OPS_ALGORITHM_TIMING_ACQUISITION) != 0u);
    assert(diagnostic.algorithm_timing.acquisition_us == 49u);

    radar_controller_begin_capture_at(&controller, 700u);
    assert(!controller.capture_first_rx_seen);
    assert(!controller.capture_first_rx_valid);
    assert(!controller.capture_completed_at_valid);
}

#if defined(OPS_PRIVATE_FIXTURES)
static void test_raw_retention_keeps_capture_until_release(void) {
    static uint8_t wire[70000];
    static radar_controller_t controller;
    FILE *file = fopen(OPS_PRIVATE_FIXTURE_ROOT "/shot-001/rx.bin", "rb");
    assert(file != NULL);
    size_t length = fread(wire, 1u, sizeof(wire), file);
    assert(!ferror(file) && feof(file)); assert(fclose(file) == 0);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    radar_controller_set_raw_retention(&controller, true);
    controller.sequence.state = RADAR_SEQUENCE_STATE_ARMED;
    radar_controller_begin_capture_at(&controller, 100u);
    assert(radar_sequence_handle_event(&controller.sequence,
        (radar_sequence_event_t){.type = RADAR_SEQUENCE_EVENT_START_RECEIVING}, 100u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_controller_feed_uart(&controller, wire, length, 1000u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 1750000u) == OPS_PARSER_STATUS_COMPLETE);
    uint16_t i_count = controller.capture.i_count, sz_count = controller.capture.sz_count;
    uint16_t first_sample = controller.capture.i[0];
    assert(i_count && sz_count);
    process_test_context_t process = {&controller, false, false};
    assert(ops_raw_process_owned(process_test_pause, process_test_capture, &process) == OPS_RAW_PROCESS_PAUSE_FAILED);
    assert(controller.capture.i_count == i_count && controller.capture.i[0] == first_sample);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_PROCESSING);
    process.allow_pause = true;
    assert(ops_raw_process_owned(process_test_pause, process_test_capture, &process) == OPS_RAW_PROCESS_COMPLETE);
    assert(controller.raw_capture_retained);
    ops_raw_capture_metadata_t metadata;
    assert(radar_controller_raw_metadata_read(&controller, &metadata));
    assert(metadata.sequence == 1u && metadata.completed_at_us == 1800000u);
    radar_controller_result_projection_t projection;
    assert(radar_controller_result_projection_read(&controller, &projection) && projection.valid);
    assert(metadata.sequence == projection.sequence && metadata.completed_at_us == projection.completed_at_us);
    assert(metadata.sample_rate_hz == 30000u);
    assert(controller.capture.i_count == i_count && controller.capture.sz_count == sz_count);
    radar_controller_begin_capture_at(&controller, 1800100u);
    assert(controller.capture.i_count == i_count && controller.capture.i[0] == first_sample);
    assert(!radar_controller_quiesce(&controller, 1800200u));
    assert(!radar_controller_prepare_reinitialize(&controller, 1800200u));
    assert(radar_controller_release_raw_capture(&controller));
    assert(!controller.raw_capture_retained && controller.capture.i_count == 0);
}
#endif

int main(void) {
    test_uart_path_only_accumulates_until_controller_poll();
    test_failed_capture_exposes_bounded_parser_progress();
#if defined(OPS_PRIVATE_FIXTURES)
    test_capture_boundaries_publish_receiving_and_processing();
    test_raw_retention_keeps_capture_until_release();
    test_failed_attempt_does_not_replace_accepted_resync_result();
#endif
    test_first_rx_trace_claim_is_once_per_capture();
    test_xmc_setup_metadata_does_not_start_capture_deadline();
    test_zero_length_chunk_does_not_consume_first_rx_trace();
    test_snapshot_publication_uses_cached_parser_diagnostics();
    test_immutable_snapshot_has_one_generation();
    test_snapshot_reader_never_observes_torn_in_place_publication();
    test_config_failure_is_typed_and_recoverable();
    test_compact_capture_diagnostic_read_avoids_full_snapshot_copy();
    test_compact_config_snapshot_read_is_consistent_and_bounded();
#if defined(OPS_PRIVATE_FIXTURES)
    test_structured_trigger_metadata_completes_and_rearms();
#endif
    test_post_sequence_rx_boundary_boot_resume_and_rearm();
    test_post_sequence_rx_boundary_failure_stops_before_capture();
    test_failed_controller_reinitialize_discards_draft_and_reboots();
    test_failed_controller_reinitialize_refuses_processing();
    test_ready_controller_reinitialize_preserves_published_state();
    test_processing_projection_contains_capture_observations();
    test_acquisition_timing_requires_ordered_nonempty_rx_and_resets();
    return 0;
}
