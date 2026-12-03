/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>

#if defined(OPS_PRIVATE_FIXTURES) && !defined(OPS_PRIVATE_FIXTURE_ROOT)
#error "OPS_PRIVATE_FIXTURE_ROOT must be supplied for private fixture tests"
#endif

#include "radar_controller.h"

static void test_set_controller_state(radar_controller_t *controller,
                                       radar_controller_state_t state) {
    controller->state = state;
    atomic_store_explicit(&controller->state_atomic, (uint8_t)state,
                          memory_order_release);
}

typedef struct {
    bool recovery_ok;
    size_t fail_write_at;
    size_t write_count;
    uint8_t writes[64][96];
    size_t lengths[64];
    size_t trace_count;
    uint32_t trace_sequences[64];
    bool trace_rearm[64];
    size_t trace_indices[64];
    bool trace_results[64];
    uint8_t trace_bytes[64][96];
    size_t trace_lengths[64];
    size_t wait_count;
    uint64_t deadlines[4];
    size_t flush_rx_count;
    size_t flush_rx_commit_count;
    size_t flush_rx_abort_count;
    size_t persist_count;
    bool persist_ok;
    size_t bench_query_count;
    radar_bench_query_t bench_query;
    radar_controller_bench_io_status_t bench_query_status;
    bool bench_query_saw_active_rx_boundary;
    size_t operation_order;
    size_t last_write_order;
    size_t bench_query_order;
    size_t persist_order;
    size_t flush_commit_order;
    uint64_t clock_us;
    uint64_t recover_advance_us;
    uint64_t write_advance_us;
    uint64_t final_write_time_us;
    bool reject_expired_deadline;
} fake_transport_t;

static bool fake_recover(void *context) {
    fake_transport_t *fake = context;
    fake->clock_us += fake->recover_advance_us;
    return fake->recovery_ok;
}

static bool fake_write(void *context, const uint8_t *bytes, size_t length) {
    fake_transport_t *fake = context;
    if (fake->write_count == fake->fail_write_at)
        return false;
    assert(fake->write_count < sizeof(fake->writes) / sizeof(fake->writes[0]));
    assert(length <= sizeof(fake->writes[0]));
    memcpy(fake->writes[fake->write_count], bytes, length);
    fake->lengths[fake->write_count] = length;
    fake->write_count++;
    fake->last_write_order = ++fake->operation_order;
    fake->clock_us += fake->write_advance_us;
    fake->final_write_time_us = fake->clock_us;
    return true;
}

static bool fake_wait(void *context, uint64_t deadline_us) {
    fake_transport_t *fake = context;
    assert(fake->wait_count < sizeof(fake->deadlines) / sizeof(fake->deadlines[0]));
    fake->deadlines[fake->wait_count++] = deadline_us;
    if (fake->reject_expired_deadline && deadline_us <= fake->clock_us)
        return false;
    return true;
}

static uint64_t fake_now(void *context) {
    const fake_transport_t *fake = context;
    return fake->clock_us;
}

static bool fake_flush_rx(void *context) {
    fake_transport_t *fake = context;
    fake->flush_rx_count++;
    return true;
}

static void fake_flush_rx_commit(void *context) {
    fake_transport_t *fake = context;
    fake->flush_rx_commit_count++;
    fake->flush_commit_order = ++fake->operation_order;
}

static void fake_flush_rx_abort(void *context) {
    fake_transport_t *fake = context;
    fake->flush_rx_abort_count++;
}

static void fake_trace_write(void *context,
                             uint32_t capture_sequence,
                             bool rearm,
                             size_t write_index,
                             const uint8_t *data,
                             size_t length,
                             bool write_succeeded) {
    fake_transport_t *fake = context;
    assert(fake->trace_count < sizeof(fake->trace_indices) /
                                sizeof(fake->trace_indices[0]));
    assert(length <= sizeof(fake->trace_bytes[0]));
    size_t index = fake->trace_count++;
    fake->trace_sequences[index] = capture_sequence;
    fake->trace_rearm[index] = rearm;
    fake->trace_indices[index] = write_index;
    fake->trace_results[index] = write_succeeded;
    fake->trace_lengths[index] = length;
    memcpy(fake->trace_bytes[index], data, length);
}

static bool fake_persist(void *context, const launch_config_t *config) {
    fake_transport_t *fake = context;
    (void)config;
    fake->persist_count++;
    fake->persist_order = ++fake->operation_order;
    return fake->persist_ok;
}

static radar_controller_bench_io_status_t fake_bench_query(
    void *context, radar_bench_query_t query) {
    fake_transport_t *fake = context;
    fake->bench_query_count++;
    fake->bench_query = query;
    fake->bench_query_saw_active_rx_boundary =
        fake->flush_rx_count ==
        fake->flush_rx_commit_count + fake->flush_rx_abort_count + 1u;
    fake->bench_query_order = ++fake->operation_order;
    return fake->bench_query_status;
}

static radar_controller_transport_t fake_ops(fake_transport_t *fake) {
    return (radar_controller_transport_t){
        .recover = fake_recover,
        .write = fake_write,
        .trace_write = fake_trace_write,
        .wait_until = fake_wait,
        .now_us = fake_now,
        .flush_rx = fake_flush_rx,
        .flush_rx_commit = fake_flush_rx_commit,
        .flush_rx_abort = fake_flush_rx_abort,
        .context = fake,
    };
}

static void assert_write(const fake_transport_t *fake,
                         size_t index,
                         const char *expected) {
    size_t length = strlen(expected);
    assert(index < fake->write_count);
    assert(fake->lengths[index] == length);
    assert(memcmp(fake->writes[index], expected, length) == 0);
}

static void test_boot_owns_recovery_arm_and_receive(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .clock_us = 1000u};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 1000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(fake.write_count == RADAR_SEQUENCE_ARM_WRITE_COUNT);
    assert(fake.wait_count == 1u);
    assert(fake.deadlines[0] == 1000u + RADAR_SEQUENCE_ARM_READY_DELAY_US);
    assert_write(&fake, 0u, "PI");
    assert_write(&fake, 1u, "ST-50\r");
    assert_write(&fake, 11u, "R>50");
    assert_write(&fake, 12u, "\r");
    assert_write(&fake, 18u, "ST-50\r");
    assert_write(&fake, 19u, "SM100\r");
    assert_write(&fake, 6u, "P0");
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    radar_controller_snapshot_t snapshot;
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.completed_at_us == fake.clock_us);
}

static void test_boot_ready_deadline_uses_post_recovery_write_clock(void) {
    radar_controller_t controller;
    fake_transport_t fake = {
        .recovery_ok = true,
        .fail_write_at = SIZE_MAX,
        .recover_advance_us = 4000000u,
        .write_advance_us = 1000u,
        .reject_expired_deadline = true,
    };
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(fake.wait_count == 1u);
    assert(fake.deadlines[0] >=
           fake.final_write_time_us + RADAR_SEQUENCE_ARM_READY_DELAY_US);
}

static void mark_capture_ready(radar_controller_t *controller) {
    assert(radar_sequence_handle_event(
               &controller->sequence,
               (radar_sequence_event_t){
                   .type = RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE,
                   .capture_id = 2u},
               2000000u) == RADAR_SEQUENCE_RESULT_OK);
    controller->state = RADAR_CONTROLLER_READY;
    atomic_store_explicit(&controller->capture_owner, 1u, memory_order_release);
}

static void stage_test_config(radar_controller_t *controller) {
    launch_config_patch_t patch = {
        .trigger_threshold_tenths_mph = true,
        .trigger_threshold_value = 610u,
        .trigger_magnitude = true,
        .trigger_magnitude_value = 101u,
        .fine_power_reduction = true,
        .fine_power_reduction_value = 7u,
    };
    assert(radar_controller_stage_config(controller, &patch, 1u) == LAUNCH_CONFIG_OK);
}

static void test_rearm_uses_pending_then_commits_after_success(void) {
    radar_controller_t controller;
    radar_controller_snapshot_t snapshot;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                              .persist_ok = true};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    mark_capture_ready(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);
    fake.write_count = 0u;
    fake.wait_count = 0u;
    assert(radar_controller_rearm(&controller, &ops, 2000000u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(fake.write_count == RADAR_SEQUENCE_REARM_WRITE_COUNT);
    assert_write(&fake, 16u, "ST-61\r");
    assert_write(&fake, 17u, "SM101\r");
    assert_write(&fake, 9u, "R>61");
    assert_write(&fake, 10u, "\r");
    assert_write(&fake, 4u, "P7");
    assert(fake.persist_count == 1u);
    assert(fake.flush_rx_count == 2u);
    assert(fake.flush_rx_commit_count == 2u);
    assert(fake.flush_rx_abort_count == 0u);
    assert(!controller.config_owner.pending_valid);
    assert(controller.config_owner.applied.revision == 2u);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_snapshot_read(&controller, &snapshot));
    assert(snapshot.completed_at_us == fake.clock_us);
}

static void test_rearm_failure_preserves_pending_and_does_not_persist(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                              .persist_ok = true};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    mark_capture_ready(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);
    fake.write_count = 0u;
    fake.fail_write_at = 3u;
    assert(radar_controller_rearm(&controller, &ops, 2000000u) ==
           RADAR_CONTROLLER_TRANSPORT_WRITE);
    assert(controller.config_owner.pending_valid);
    assert(controller.config_owner.applied.revision == 1u);
    assert(fake.persist_count == 0u);
    assert(fake.flush_rx_abort_count == 0u);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
}

static void test_rearm_persistence_failure_stays_failed_with_pending_config(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .persist_ok = false};
    radar_controller_transport_t ops = fake_ops(&fake);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    mark_capture_ready(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);
    assert(radar_controller_rearm(&controller, &ops, 2000000u) ==
           RADAR_CONTROLLER_TRANSPORT_CONFIG);
    assert(controller.config_owner.pending_valid);
    assert(controller.config_owner.applied.revision == 1u);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(fake.flush_rx_abort_count == 1u);
    assert(radar_controller_failure(&controller) ==
           RADAR_CONTROLLER_FAILURE_CONFIG_APPLY);
}

static void test_transport_trace_is_after_actual_write_and_has_action_context(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .persist_ok = true};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(fake.trace_count == RADAR_SEQUENCE_ARM_WRITE_COUNT);
    assert(fake.trace_sequences[0] == 0u);
    assert(!fake.trace_rearm[0]);
    assert(fake.trace_indices[1] == 1u);
    assert(fake.trace_results[1]);
    assert(fake.trace_lengths[1] == fake.lengths[1]);
    assert(memcmp(fake.trace_bytes[1], fake.writes[1], fake.lengths[1]) == 0);

    fake.write_count = 0u;
    fake.trace_count = 0u;
    fake.fail_write_at = 0u;
    mark_capture_ready(&controller);
    assert(radar_controller_rearm(&controller, &ops, 2000000u) ==
           RADAR_CONTROLLER_TRANSPORT_WRITE);
    assert(fake.trace_count == 1u);
    assert(fake.trace_rearm[0]);
    assert(fake.trace_indices[0] == 0u);
    assert(!fake.trace_results[0]);
    assert(fake.trace_lengths[0] != 0u);
}

static void test_quiesce_discards_partial_capture_and_resume_is_explicit(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX};
    radar_controller_transport_t ops = fake_ops(&fake);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) == RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_is_quiesced(&controller) == false);
    assert(radar_controller_quiesce(&controller, 100u));
    assert(radar_controller_is_quiesced(&controller));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_READY);
    assert(radar_controller_rearm(&controller, &ops, 200u) ==
           RADAR_CONTROLLER_TRANSPORT_SEQUENCE);
    assert(radar_controller_resume(&controller, &ops, 300u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(!radar_controller_is_quiesced(&controller));
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
}

static void test_processing_quiesce_is_deferred_until_result_boundary(void) {
    radar_controller_t controller;
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    test_set_controller_state(&controller, RADAR_CONTROLLER_PROCESSING);
    assert(radar_controller_request_quiesce(&controller));
    assert(radar_controller_quiesce_requested(&controller));
    assert(!radar_controller_quiesce(&controller, 10u));
    test_set_controller_state(&controller, RADAR_CONTROLLER_READY);
    assert(radar_controller_quiesce(&controller, 11u));
    assert(radar_controller_is_quiesced(&controller));
    assert(!radar_controller_quiesce_requested(&controller));
}

static void test_pending_config_transaction_from_receiving_quiesces_and_resumes(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .persist_ok = true};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);

    fake.write_count = 0u;
    assert(radar_controller_apply_staged_config_transaction(&controller, &ops, 200u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert_write(&fake, 1u, "ST-61\r");
    assert_write(&fake, 6u, "P7");
    assert_write(&fake, 11u, "R>61");
    assert_write(&fake, 18u, "ST-61\r");
    assert_write(&fake, 19u, "SM101\r");
    assert(fake.persist_count == 1u);
    assert(controller.config_owner.applied.revision == 2u);
    assert(!controller.config_owner.pending_valid);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
}

static void test_pending_config_transaction_failure_retains_pending_without_commit(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .persist_ok = true};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);
    fake.write_count = 0u;
    fake.fail_write_at = 3u;

    assert(radar_controller_apply_staged_config_transaction(&controller, &ops, 200u) ==
           RADAR_CONTROLLER_TRANSPORT_WRITE);
    assert(controller.config_owner.pending_valid);
    assert(controller.config_owner.applied.revision == 1u);
    assert(fake.persist_count == 0u);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
}

static void test_resume_readback_is_after_writes_before_commit(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .persist_ok = true,
                             .bench_query_status = RADAR_CONTROLLER_BENCH_IO_OK};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);
    fake.write_count = 0u;
    fake.operation_order = 0u;
    ops.bench_query = fake_bench_query;

    assert(radar_controller_apply_staged_config_transaction(&controller, &ops, 200u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert(fake.bench_query_count == 1u);
    assert(fake.bench_query == RADAR_BENCH_QUERY_MODULE);
    assert(fake.bench_query_saw_active_rx_boundary);
    assert(fake.last_write_order < fake.bench_query_order);
    assert(fake.bench_query_order < fake.persist_order);
    assert(fake.persist_order < fake.flush_commit_order);
    assert_write(&fake, 6u, "P7");
    assert(fake.persist_count == 1u);
    assert(controller.config_owner.applied.revision == 2u);
    assert(!controller.config_owner.pending_valid);
    assert(fake.flush_rx_abort_count == 0u);
}

static void test_resume_readback_failure_preserves_pending_config(void) {
    radar_controller_t controller;
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX,
                             .persist_ok = true,
                             .bench_query_status = RADAR_CONTROLLER_BENCH_IO_READ_ERROR};
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    stage_test_config(&controller);
    radar_controller_set_config_persist(&controller, fake_persist, &fake);
    fake.write_count = 0u;
    ops.bench_query = fake_bench_query;

    assert(radar_controller_apply_staged_config_transaction(&controller, &ops, 200u) ==
           RADAR_CONTROLLER_TRANSPORT_BENCH);
    assert(fake.bench_query_count == 1u);
    assert(fake.bench_query == RADAR_BENCH_QUERY_MODULE);
    assert(fake.persist_count == 0u);
    assert(controller.config_owner.pending_valid);
    assert(controller.config_owner.applied.revision == 1u);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(fake.flush_rx_commit_count == 1u);
    assert(fake.flush_rx_abort_count == 1u);
}

#if defined(OPS_PRIVATE_FIXTURES)
static void test_retained_real_capture_rearms_only_after_release(void) {
    static uint8_t wire[70000]; static radar_controller_t controller;
    FILE *file = fopen(OPS_PRIVATE_FIXTURE_ROOT "/shot-001/rx.bin", "rb"); assert(file != NULL);
    size_t length = fread(wire, 1u, sizeof(wire), file); assert(feof(file) && !ferror(file)); assert(fclose(file) == 0);
    fake_transport_t fake = {.recovery_ok = true, .fail_write_at = SIZE_MAX, .persist_ok = true};
    radar_controller_transport_t ops = fake_ops(&fake);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&controller, &ops, 0u) == RADAR_CONTROLLER_TRANSPORT_OK);
    radar_controller_set_raw_retention(&controller, true);
    assert(radar_controller_feed_uart(&controller, wire, length, 1000000u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_poll(&controller, 1750000u) == OPS_PARSER_STATUS_COMPLETE);
    assert(radar_controller_process_capture(&controller, 1800000u));
    uint16_t count = controller.capture.i_count; assert(count > 0u);
    fake.write_count = 0u; fake.wait_count = 0u;
    assert(radar_controller_rearm(&controller, &ops, 2000000u) == RADAR_CONTROLLER_TRANSPORT_SEQUENCE);
    assert(fake.write_count == 0u && controller.capture.i_count == count);
    assert(radar_controller_release_raw_capture(&controller));
    assert(radar_controller_rearm(&controller, &ops, 2000000u) == RADAR_CONTROLLER_TRANSPORT_OK);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
}
#endif

int main(void) {
    test_boot_owns_recovery_arm_and_receive();
#if defined(OPS_PRIVATE_FIXTURES)
    test_retained_real_capture_rearms_only_after_release();
#endif
    test_boot_ready_deadline_uses_post_recovery_write_clock();
    test_rearm_uses_pending_then_commits_after_success();
    test_rearm_failure_preserves_pending_and_does_not_persist();
    test_rearm_persistence_failure_stays_failed_with_pending_config();
    test_transport_trace_is_after_actual_write_and_has_action_context();
    test_quiesce_discards_partial_capture_and_resume_is_explicit();
    test_processing_quiesce_is_deferred_until_result_boundary();
    test_pending_config_transaction_from_receiving_quiesces_and_resumes();
    test_pending_config_transaction_failure_retains_pending_without_commit();
    test_resume_readback_is_after_writes_before_commit();
    test_resume_readback_failure_preserves_pending_config();
    return 0;
}
