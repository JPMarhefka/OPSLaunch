/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "ops_app_runtime.h"

typedef struct {
    unsigned publish_calls;
    ops_app_runtime_delivery_t delivery;
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_length;
    ops_startup_diagnostic_clear_result_t clear_result;
    ops_startup_diagnostic_identity_t current_identity;
    ops_startup_diagnostic_identity_t expected_identity;
    unsigned clear_calls;
} trace_t;

static ops_app_runtime_delivery_t publish(void *context, uint8_t characteristic,
                                          const uint8_t *packet, size_t length) {
    trace_t *trace = context;
    assert(characteristic == 1u);
    trace->publish_calls++;
    memcpy(trace->packet, packet, length);
    trace->packet_length = length;
    return trace->delivery;
}

static ops_startup_diagnostic_clear_result_t clear_diagnostic(
    void *context, const ops_startup_diagnostic_identity_t *expected,
    ops_startup_diagnostic_identity_t *current) {
    trace_t *trace = context;
    assert(expected != NULL);
    trace->expected_identity = *expected;
    trace->clear_calls++;
    if (current != NULL)
        *current = trace->current_identity;
    return trace->clear_result;
}

static bool persist(void *context, ops_startup_diagnostic_reason_t reason) {
    (void)context;
    assert(reason == OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK);
    return true;
}

static bool snapshot(void *context, radar_controller_failure_t failure) {
    (void)context;
    assert(failure == RADAR_CONTROLLER_FAILURE_SEQUENCE);
    return true;
}

static bool status(void *context, const ops_app_runtime_fatal_event_t *event) {
    (void)context;
    assert(event->diagnostic_reason == OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK);
    return true;
}

static bool join(void *context) {
    (void)context;
    return true;
}

static void health(void *context, uint8_t failed_gates) {
    (void)context;
    assert(failed_gates == OPS_RUNTIME_GATE_CONTROLLER);
}

typedef struct {
    unsigned events[16];
    size_t count;
    bool persist_ok;
    bool snapshot_ok;
    bool status_ok;
    bool join_ok;
} stage_trace_t;

enum {
    STAGE_PERSIST = 1u,
    STAGE_SNAPSHOT,
    STAGE_STATUS,
    STAGE_JOIN,
    STAGE_HEALTH,
};

static void stage_record(stage_trace_t *trace, unsigned event) {
    assert(trace->count < sizeof(trace->events) / sizeof(trace->events[0]));
    trace->events[trace->count++] = event;
}

static bool stage_persist(void *context, ops_startup_diagnostic_reason_t reason) {
    stage_trace_t *trace = context;
    assert(reason == OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK);
    stage_record(trace, STAGE_PERSIST);
    return trace->persist_ok;
}

static bool stage_snapshot(void *context, radar_controller_failure_t failure) {
    stage_trace_t *trace = context;
    assert(failure == RADAR_CONTROLLER_FAILURE_SEQUENCE);
    stage_record(trace, STAGE_SNAPSHOT);
    return trace->snapshot_ok;
}

static bool stage_status(void *context,
                         const ops_app_runtime_fatal_event_t *event) {
    stage_trace_t *trace = context;
    assert(event->failed_gates == (OPS_RUNTIME_GATE_CONTROLLER |
                                   OPS_RUNTIME_GATE_UART));
    stage_record(trace, STAGE_STATUS);
    return trace->status_ok;
}

static bool stage_join(void *context) {
    stage_trace_t *trace = context;
    stage_record(trace, STAGE_JOIN);
    return trace->join_ok;
}

static void stage_health(void *context, uint8_t failed_gates) {
    stage_trace_t *trace = context;
    assert(failed_gates == (OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART));
    stage_record(trace, STAGE_HEALTH);
}

static void test_supervisor_retries_only_failed_stage_in_order(void) {
    ops_app_runtime_supervisor_t supervisor;
    stage_trace_t trace = {0};
    const ops_app_runtime_supervisor_hooks_t hooks = {
        .persist_diagnostic = stage_persist,
        .record_snapshot = stage_snapshot,
        .publish_failed_status = stage_status,
        .stop_uart_join = stage_join,
        .feed_health = stage_health,
    };
    const ops_app_runtime_fatal_event_t event = {
        .diagnostic_reason = OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK,
        .controller_failure = RADAR_CONTROLLER_FAILURE_SEQUENCE,
        .failed_gates = OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART,
        .status_applicable = true,
        .uart_applicable = true,
    };
    ops_app_runtime_supervisor_init(&supervisor, true);
    assert(ops_app_runtime_supervisor_report_fatal(&supervisor, &event));
    assert(!ops_app_runtime_supervisor_pump(&supervisor, &hooks, &trace));
    assert(trace.count == 1u && trace.events[0] == STAGE_PERSIST);
    trace.persist_ok = true;
    assert(!ops_app_runtime_supervisor_pump(&supervisor, &hooks, &trace));
    assert(trace.count == 3u && trace.events[1] == STAGE_PERSIST &&
           trace.events[2] == STAGE_SNAPSHOT);
    trace.snapshot_ok = true;
    assert(!ops_app_runtime_supervisor_pump(&supervisor, &hooks, &trace));
    assert(trace.count == 5u && trace.events[3] == STAGE_SNAPSHOT &&
           trace.events[4] == STAGE_STATUS);
    trace.status_ok = true;
    assert(!ops_app_runtime_supervisor_pump(&supervisor, &hooks, &trace));
    assert(trace.count == 7u && trace.events[5] == STAGE_STATUS &&
           trace.events[6] == STAGE_JOIN);
    trace.join_ok = true;
    assert(ops_app_runtime_supervisor_pump(&supervisor, &hooks, &trace));
    assert(trace.count == 9u && trace.events[7] == STAGE_JOIN &&
           trace.events[8] == STAGE_HEALTH);
    assert(ops_app_runtime_supervisor_pump(&supervisor, &hooks, &trace));
    assert(trace.count == 9u);
}

static void test_supervisor_mailbox_rejects_overwrite_before_acquire(void) {
    ops_app_runtime_supervisor_t supervisor;
    const ops_app_runtime_supervisor_hooks_t hooks = {
        .persist_diagnostic = persist,
        .record_snapshot = snapshot,
        .publish_failed_status = status,
        .stop_uart_join = join,
        .feed_health = health,
    };
    const ops_app_runtime_fatal_event_t first = {
        .diagnostic_reason = OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK,
        .controller_failure = RADAR_CONTROLLER_FAILURE_SEQUENCE,
        .failed_gates = OPS_RUNTIME_GATE_CONTROLLER,
        .status_applicable = true,
        .uart_applicable = false,
    };
    ops_app_runtime_fatal_event_t overwritten = first;
    overwritten.diagnostic_reason = OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME;
    ops_app_runtime_supervisor_init(&supervisor, true);
    assert(ops_app_runtime_supervisor_report_fatal(&supervisor, &first));
    assert(ops_app_runtime_supervisor_mailbox_pending(&supervisor));
    assert(!ops_app_runtime_supervisor_report_fatal(&supervisor, &overwritten));
    assert(ops_app_runtime_supervisor_mailbox_pending(&supervisor));
    assert(ops_app_runtime_supervisor_pump(&supervisor, &hooks, NULL));
    assert(!ops_app_runtime_supervisor_mailbox_pending(&supervisor));
}

typedef struct {
    ops_app_runtime_supervisor_t *supervisor;
    atomic_bool stop;
    atomic_uint accepted;
    atomic_uint completed;
    atomic_bool invalid;
} mailbox_stress_trace_t;

static void validate_stress_event(mailbox_stress_trace_t *trace,
                                  const ops_app_runtime_fatal_event_t *event) {
    bool first = event->diagnostic_reason == OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK &&
                 event->controller_failure == RADAR_CONTROLLER_FAILURE_SEQUENCE &&
                 event->failed_gates == OPS_RUNTIME_GATE_CONTROLLER;
    bool second = event->diagnostic_reason == OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME &&
                  event->controller_failure == RADAR_CONTROLLER_FAILURE_MEMORY &&
                  event->failed_gates == (OPS_RUNTIME_GATE_UART | OPS_RUNTIME_GATE_RADAR);
    if ((!first && !second) || !event->status_applicable || !event->uart_applicable)
        atomic_store_explicit(&trace->invalid, true, memory_order_relaxed);
}

static bool stress_persist(void *context,
                           ops_startup_diagnostic_reason_t reason) {
    mailbox_stress_trace_t *trace = context;
    if (reason != OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK &&
        reason != OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME)
        atomic_store_explicit(&trace->invalid, true, memory_order_relaxed);
    return true;
}

static bool stress_snapshot(void *context, radar_controller_failure_t failure) {
    mailbox_stress_trace_t *trace = context;
    if (failure != RADAR_CONTROLLER_FAILURE_SEQUENCE &&
        failure != RADAR_CONTROLLER_FAILURE_MEMORY)
        atomic_store_explicit(&trace->invalid, true, memory_order_relaxed);
    return true;
}

static bool stress_status(void *context,
                          const ops_app_runtime_fatal_event_t *event) {
    mailbox_stress_trace_t *trace = context;
    validate_stress_event(trace, event);
    return true;
}

static bool stress_join(void *context) {
    (void)context;
    return true;
}

static void stress_health(void *context, uint8_t failed_gates) {
    mailbox_stress_trace_t *trace = context;
    if (failed_gates != OPS_RUNTIME_GATE_CONTROLLER &&
        failed_gates != (OPS_RUNTIME_GATE_UART | OPS_RUNTIME_GATE_RADAR))
        atomic_store_explicit(&trace->invalid, true, memory_order_relaxed);
    atomic_fetch_add_explicit(&trace->completed, 1u, memory_order_relaxed);
}

static void *stress_producer(void *context) {
    mailbox_stress_trace_t *trace = context;
    for (unsigned index = 0u; index < 4000u; ++index) {
        const bool first = (index & 1u) == 0u;
        const ops_app_runtime_fatal_event_t event = {
            .diagnostic_reason = first ? OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK
                                       : OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
            .controller_failure = first ? RADAR_CONTROLLER_FAILURE_SEQUENCE
                                        : RADAR_CONTROLLER_FAILURE_MEMORY,
            .failed_gates = first ? OPS_RUNTIME_GATE_CONTROLLER
                                   : (OPS_RUNTIME_GATE_UART | OPS_RUNTIME_GATE_RADAR),
            .status_applicable = true,
            .uart_applicable = true,
        };
        if (ops_app_runtime_supervisor_report_fatal(trace->supervisor, &event))
            atomic_fetch_add_explicit(&trace->accepted, 1u, memory_order_relaxed);
        sched_yield();
    }
    atomic_store_explicit(&trace->stop, true, memory_order_release);
    return NULL;
}

static void *stress_consumer(void *context) {
    mailbox_stress_trace_t *trace = context;
    const ops_app_runtime_supervisor_hooks_t hooks = {
        .persist_diagnostic = stress_persist,
        .record_snapshot = stress_snapshot,
        .publish_failed_status = stress_status,
        .stop_uart_join = stress_join,
        .feed_health = stress_health,
    };
    for (;;) {
        if (ops_app_runtime_supervisor_mailbox_pending(trace->supervisor))
            (void)ops_app_runtime_supervisor_pump(trace->supervisor, &hooks, trace);
        else if (atomic_load_explicit(&trace->stop, memory_order_acquire)) {
            /* The producer publishes the final mailbox before releasing stop;
               recheck after yielding so that the consumer cannot exit in the
               narrow interval between those two atomic observations. */
            sched_yield();
            if (!ops_app_runtime_supervisor_mailbox_pending(trace->supervisor))
                break;
        } else
            sched_yield();
    }
    return NULL;
}

static void test_supervisor_mailbox_concurrent_publication_is_typed(void) {
    ops_app_runtime_supervisor_t supervisor;
    mailbox_stress_trace_t trace = {
        .supervisor = &supervisor,
    };
    pthread_t producer;
    pthread_t consumer;
    ops_app_runtime_supervisor_init(&supervisor, true);
    atomic_init(&trace.stop, false);
    atomic_init(&trace.accepted, 0u);
    atomic_init(&trace.completed, 0u);
    atomic_init(&trace.invalid, false);
    assert(pthread_create(&consumer, NULL, stress_consumer, &trace) == 0);
    assert(pthread_create(&producer, NULL, stress_producer, &trace) == 0);
    assert(pthread_join(producer, NULL) == 0);
    assert(pthread_join(consumer, NULL) == 0);
    assert(!atomic_load_explicit(&trace.invalid, memory_order_acquire));
    assert(atomic_load_explicit(&trace.accepted, memory_order_acquire) > 0u);
    unsigned accepted = atomic_load_explicit(&trace.accepted, memory_order_acquire);
    unsigned completed = atomic_load_explicit(&trace.completed, memory_order_acquire);
    assert(completed == accepted);
    assert(!ops_app_runtime_supervisor_mailbox_pending(&supervisor));
}

static void test_diagnostic_handoff_retries_publish_and_clear_without_duplicates(void) {
    ops_app_runtime_t runtime;
    trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED,
        .clear_result = OPS_STARTUP_DIAGNOSTIC_CLEARED,
    };
    const ops_app_runtime_hooks_t hooks = {
        .publish = publish,
        .compare_clear_startup_diagnostic = clear_diagnostic,
    };
    ops_app_runtime_init(&runtime);
    assert(ops_app_runtime_note_startup_diagnostic(
        &runtime, OPS_STARTUP_DIAGNOSTIC_BLE_START, 7u));
    assert(!ops_app_runtime_publish_startup_diagnostic(&runtime, 11u,
                                                       &hooks, &trace));
    assert(ops_app_runtime_startup_diagnostic_pending(&runtime));
    assert(trace.publish_calls == 1u);
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_publish_startup_diagnostic(&runtime, 11u,
                                                      &hooks, &trace));
    assert(!ops_app_runtime_startup_diagnostic_pending(&runtime));
    assert(trace.publish_calls == 2u);
    assert(trace.clear_calls == 1u);
    assert(trace.expected_identity.reason == OPS_STARTUP_DIAGNOSTIC_BLE_START);
    assert(trace.expected_identity.generation == 7u);

    assert(ops_app_runtime_note_startup_diagnostic(
        &runtime, OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME, 8u));
    trace.clear_result = OPS_STARTUP_DIAGNOSTIC_RETRY;
    assert(!ops_app_runtime_publish_startup_diagnostic(&runtime, 12u,
                                                       &hooks, &trace));
    assert(ops_app_runtime_startup_diagnostic_pending(&runtime));
    assert(trace.publish_calls == 3u);
    assert(trace.clear_calls == 2u);
    trace.clear_result = OPS_STARTUP_DIAGNOSTIC_CLEARED;
    assert(ops_app_runtime_publish_startup_diagnostic(&runtime, 12u,
                                                      &hooks, &trace));
    assert(!ops_app_runtime_startup_diagnostic_pending(&runtime));
    assert(trace.publish_calls == 3u);
    assert(trace.clear_calls == 3u);

    ops_ble_message_view_t message;
    assert(ops_ble_decode(trace.packet, trace.packet_length, &message) == OPS_BLE_OK);
    assert(message.message_type == OPS_BLE_MSG_DIAGNOSTICS);
    ops_ble_tlv_view_t payload;
    assert(ops_ble_find_tlv(&message, 1u, &payload) == OPS_BLE_OK);
    assert(payload.length == 1u && payload.value[0] == OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME);
}

static void test_diagnostic_superseded_by_different_reason_republishes_current(void) {
    ops_app_runtime_t runtime;
    trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .clear_result = OPS_STARTUP_DIAGNOSTIC_SUPERSEDED,
        .current_identity = {
            .reason = OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
            .generation = 12u,
        },
    };
    const ops_app_runtime_hooks_t hooks = {
        .publish = publish,
        .compare_clear_startup_diagnostic = clear_diagnostic,
    };
    ops_app_runtime_init(&runtime);
    assert(ops_app_runtime_note_startup_diagnostic(
        &runtime, OPS_STARTUP_DIAGNOSTIC_BLE_START, 11u));
    assert(!ops_app_runtime_publish_startup_diagnostic(&runtime, 20u,
                                                       &hooks, &trace));
    assert(trace.publish_calls == 1u && trace.clear_calls == 1u);
    assert(ops_app_runtime_startup_diagnostic_pending(&runtime));
    trace.clear_result = OPS_STARTUP_DIAGNOSTIC_CLEARED;
    assert(ops_app_runtime_publish_startup_diagnostic(&runtime, 21u,
                                                      &hooks, &trace));
    assert(trace.publish_calls == 2u && trace.clear_calls == 2u);
    assert(!ops_app_runtime_startup_diagnostic_pending(&runtime));
    assert(trace.expected_identity.reason == OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME);
    assert(trace.expected_identity.generation == 12u);
    ops_ble_message_view_t message;
    assert(ops_ble_decode(trace.packet, trace.packet_length, &message) == OPS_BLE_OK);
    ops_ble_tlv_view_t payload;
    assert(ops_ble_find_tlv(&message, 1u, &payload) == OPS_BLE_OK);
    assert(payload.length == 1u && payload.value[0] == OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME);
}

static void test_diagnostic_superseded_by_newer_same_reason_republishes_current(void) {
    ops_app_runtime_t runtime;
    trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .clear_result = OPS_STARTUP_DIAGNOSTIC_SUPERSEDED,
        .current_identity = {
            .reason = OPS_STARTUP_DIAGNOSTIC_BLE_START,
            .generation = 19u,
        },
    };
    const ops_app_runtime_hooks_t hooks = {
        .publish = publish,
        .compare_clear_startup_diagnostic = clear_diagnostic,
    };
    ops_app_runtime_init(&runtime);
    assert(ops_app_runtime_note_startup_diagnostic(
        &runtime, OPS_STARTUP_DIAGNOSTIC_BLE_START, 18u));
    assert(!ops_app_runtime_publish_startup_diagnostic(&runtime, 30u,
                                                       &hooks, &trace));
    trace.clear_result = OPS_STARTUP_DIAGNOSTIC_CLEARED;
    assert(ops_app_runtime_publish_startup_diagnostic(&runtime, 31u,
                                                      &hooks, &trace));
    assert(trace.publish_calls == 2u && trace.clear_calls == 2u);
    assert(trace.expected_identity.reason == OPS_STARTUP_DIAGNOSTIC_BLE_START);
    assert(trace.expected_identity.generation == 19u);
}

int main(void) {
    test_supervisor_mailbox_rejects_overwrite_before_acquire();
    test_supervisor_mailbox_concurrent_publication_is_typed();
    test_supervisor_retries_only_failed_stage_in_order();
    test_diagnostic_handoff_retries_publish_and_clear_without_duplicates();
    test_diagnostic_superseded_by_different_reason_republishes_current();
    test_diagnostic_superseded_by_newer_same_reason_republishes_current();
    return 0;
}
