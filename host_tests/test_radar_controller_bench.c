/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include "radar_controller.h"

enum {
    EVENT_RECOVER = 1,
    EVENT_FLUSH_BEGIN,
    EVENT_WRITE,
    EVENT_DRAIN,
    EVENT_QUERY,
    EVENT_POLL,
    EVENT_WAIT,
    EVENT_FLUSH_COMMIT,
    EVENT_FLUSH_ABORT,
};

typedef struct {
    bool recovery_ok;
    size_t fail_write_at;
    bool wait_ok;
    radar_controller_bench_io_status_t drain_status;
    radar_controller_bench_io_status_t query_status[ RADAR_BENCH_QUERY_COUNT ];
    radar_controller_bench_io_status_t poll_status;
    size_t query_status_count;
    size_t write_count;
    uint8_t writes[RADAR_BENCH_GUARD_WRITE_COUNT +
                   RADAR_BENCH_FINAL_WRITE_COUNT][32];
    size_t write_lengths[RADAR_BENCH_GUARD_WRITE_COUNT +
                         RADAR_BENCH_FINAL_WRITE_COUNT];
    size_t query_count;
    radar_bench_query_t queries[RADAR_BENCH_QUERY_COUNT];
    size_t config_trace_count;
    uint32_t config_trace_revision;
    uint8_t config_trace_power;
    radar_bench_query_t config_trace_query;
    uint8_t events[64];
    size_t event_count;
    size_t flush_begin_count;
    size_t flush_commit_count;
    size_t flush_abort_count;
    size_t wait_count;
    uint64_t clock_us;
    uint64_t wait_deadline_us;
    bool boundary_active;
    bool boundary_violation;
} fake_bench_transport_t;

static void record_event(fake_bench_transport_t *fake, uint8_t event) {
    assert(fake->event_count < sizeof(fake->events));
    fake->events[fake->event_count++] = event;
}

static bool fake_recover(void *context) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_RECOVER);
    return fake->recovery_ok;
}

static bool fake_write(void *context, const uint8_t *data, size_t length) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_WRITE);
    if (!fake->boundary_active)
        fake->boundary_violation = true;
    if (fake->write_count == fake->fail_write_at)
        return false;
    assert(fake->write_count < sizeof(fake->writes) / sizeof(fake->writes[0]));
    assert(length <= sizeof(fake->writes[0]));
    memcpy(fake->writes[fake->write_count], data, length);
    fake->write_lengths[fake->write_count] = length;
    fake->write_count++;
    fake->clock_us++;
    return true;
}

static bool fake_wait(void *context, uint64_t deadline_us) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_WAIT);
    if (!fake->boundary_active)
        fake->boundary_violation = true;
    fake->wait_count++;
    fake->wait_deadline_us = deadline_us;
    fake->clock_us = deadline_us;
    return fake->wait_ok;
}

static uint64_t fake_now(void *context) {
    const fake_bench_transport_t *fake = context;
    return fake->clock_us;
}

static bool fake_flush_rx(void *context) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_FLUSH_BEGIN);
    fake->flush_begin_count++;
    fake->boundary_active = true;
    return true;
}

static void fake_flush_rx_commit(void *context) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_FLUSH_COMMIT);
    fake->flush_commit_count++;
    fake->boundary_active = false;
}

static void fake_flush_rx_abort(void *context) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_FLUSH_ABORT);
    fake->flush_abort_count++;
    fake->boundary_active = false;
}

static radar_controller_bench_io_status_t fake_drain(void *context) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_DRAIN);
    if (!fake->boundary_active)
        fake->boundary_violation = true;
    return fake->drain_status;
}

static radar_controller_bench_io_status_t fake_query(
    void *context, radar_bench_query_t query) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_QUERY);
    if (!fake->boundary_active)
        fake->boundary_violation = true;
    assert(fake->query_count < RADAR_BENCH_QUERY_COUNT);
    fake->queries[fake->query_count] = query;
    size_t index = fake->query_count++;
    if (index < fake->query_status_count)
        return fake->query_status[index];
    return RADAR_CONTROLLER_BENCH_IO_OK;
}

static radar_controller_bench_io_status_t fake_poll(void *context) {
    fake_bench_transport_t *fake = context;
    record_event(fake, EVENT_POLL);
    if (!fake->boundary_active)
        fake->boundary_violation = true;
    return fake->poll_status;
}

static void fake_trace_config(void *context,
                              uint32_t config_revision,
                              uint8_t power_reduction,
                              radar_bench_query_t query) {
    fake_bench_transport_t *fake = context;
    fake->config_trace_count++;
    fake->config_trace_revision = config_revision;
    fake->config_trace_power = power_reduction;
    fake->config_trace_query = query;
}

static radar_controller_transport_t fake_ops(fake_bench_transport_t *fake) {
    return (radar_controller_transport_t){
        .recover = fake_recover,
        .write = fake_write,
        .wait_until = fake_wait,
        .now_us = fake_now,
        .flush_rx = fake_flush_rx,
        .flush_rx_commit = fake_flush_rx_commit,
        .flush_rx_abort = fake_flush_rx_abort,
        .bench_drain_tail = fake_drain,
        .bench_query = fake_query,
        .bench_poll_events = fake_poll,
        .bench_trace_config = fake_trace_config,
        .context = fake,
    };
}

static void assert_write(const fake_bench_transport_t *fake,
                         size_t index,
                         const char *expected) {
    size_t length = strlen(expected);
    assert(index < fake->write_count);
    assert(fake->write_lengths[index] == length);
    assert(memcmp(fake->writes[index], expected, length) == 0);
}

static void stage_user_values(radar_controller_t *controller) {
    launch_config_patch_t patch = {
        .trigger_threshold_tenths_mph = true,
        .trigger_threshold_value = 1234u,
        .trigger_magnitude = true,
        .trigger_magnitude_value = 777u,
        .fine_power_reduction = true,
        .fine_power_reduction_value = 3u,
    };
    assert(radar_controller_stage_config(controller, &patch, 1u) ==
           LAUNCH_CONFIG_OK);
}

static void test_bench_order_boundary_and_dynamic_values(void) {
    radar_controller_t controller;
    fake_bench_transport_t fake = {
        .recovery_ok = true,
        .fail_write_at = SIZE_MAX,
        .wait_ok = true,
        .drain_status = RADAR_CONTROLLER_BENCH_IO_OK,
        .clock_us = 1000u,
    };
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    stage_user_values(&controller);
    assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
           RADAR_CONTROLLER_TRANSPORT_OK);

    assert(fake.boundary_violation == false);
    assert(fake.flush_begin_count == 1u);
    assert(fake.flush_commit_count == 1u);
    assert(fake.flush_abort_count == 0u);
    assert(fake.write_count == RADAR_BENCH_GUARD_WRITE_COUNT +
                                  RADAR_BENCH_FINAL_WRITE_COUNT);
    assert(fake.query_count == RADAR_BENCH_QUERY_COUNT);
    assert(fake.config_trace_count == 1u);
    assert(fake.config_trace_revision == 2u);
    assert(fake.config_trace_power == 3u);
    assert(fake.config_trace_query == RADAR_BENCH_QUERY_MODULE);
    assert(fake.wait_count == 1u);
    assert(fake.wait_deadline_us == fake.clock_us);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_sequence_state(&controller.sequence) ==
           RADAR_SEQUENCE_STATE_RECEIVING);

    assert(fake.events[0] == EVENT_RECOVER);
    assert(fake.events[1] == EVENT_FLUSH_BEGIN);
    assert(fake.events[2] == EVENT_WRITE);
    assert(fake.events[2u + RADAR_BENCH_GUARD_WRITE_COUNT] == EVENT_DRAIN);
    assert(fake.events[3u + RADAR_BENCH_GUARD_WRITE_COUNT] == EVENT_QUERY);
    assert(fake.events[3u + RADAR_BENCH_GUARD_WRITE_COUNT +
                       RADAR_BENCH_QUERY_COUNT] == EVENT_POLL);
    assert(fake.events[4u + RADAR_BENCH_GUARD_WRITE_COUNT +
                       RADAR_BENCH_QUERY_COUNT] == EVENT_WRITE);
    assert(fake.events[5u + RADAR_BENCH_GUARD_WRITE_COUNT +
                       RADAR_BENCH_QUERY_COUNT] == EVENT_POLL);
    assert(fake.events[5u + RADAR_BENCH_GUARD_WRITE_COUNT +
                       RADAR_BENCH_QUERY_COUNT +
                       RADAR_BENCH_FINAL_WRITE_COUNT] == EVENT_WAIT);

    assert_write(&fake, 0u, "PI");
    assert_write(&fake, 1u, "ST-90\r");
    assert_write(&fake, 7u, "ST-200\r");
    assert_write(&fake, 8u, "P3");
    assert_write(&fake, 13u, "R>123.4");
    assert_write(&fake, 20u, "SZ");
    assert_write(&fake, 21u, "SM777\r");
    assert_write(&fake, 22u, "ST-123.4\r");
    assert(fake.queries[0] == RADAR_BENCH_QUERY_VERSION);
    assert(fake.queries[1] == RADAR_BENCH_QUERY_UNITS);
    assert(fake.queries[2] == RADAR_BENCH_QUERY_RANGE);
    assert(fake.queries[3] == RADAR_BENCH_QUERY_MODULE);
    assert(fake.queries[4] == RADAR_BENCH_QUERY_POWER);
}

static void test_bench_dynamic_power_seven_reaches_guard(void) {
    radar_controller_t controller;
    fake_bench_transport_t fake = {
        .recovery_ok = true,
        .fail_write_at = SIZE_MAX,
        .wait_ok = true,
        .drain_status = RADAR_CONTROLLER_BENCH_IO_OK,
        .clock_us = 1000u,
    };
    radar_controller_transport_t ops = fake_ops(&fake);

    radar_controller_init(&controller, NULL, 0u, false, 0u);
    launch_config_patch_t patch = {
        .fine_power_reduction = true,
        .fine_power_reduction_value = 7u,
    };
    assert(radar_controller_stage_config(&controller, &patch, 1u) ==
           LAUNCH_CONFIG_OK);
    assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    assert_write(&fake, 8u, "P7");
}

static void test_bench_capture_or_query_failure_aborts_before_live_arm(void) {
    const radar_controller_bench_io_status_t failures[] = {
        RADAR_CONTROLLER_BENCH_IO_CAPTURE,
        RADAR_CONTROLLER_BENCH_IO_READ_ERROR,
        RADAR_CONTROLLER_BENCH_IO_LIMIT,
    };
    for (size_t failure_index = 0u;
         failure_index < sizeof(failures) / sizeof(failures[0]);
         ++failure_index) {
        radar_controller_t controller;
        fake_bench_transport_t fake = {
            .recovery_ok = true,
            .fail_write_at = SIZE_MAX,
            .wait_ok = true,
            .drain_status = failures[failure_index],
            .clock_us = 1000u,
        };
        radar_controller_transport_t ops = fake_ops(&fake);
        radar_controller_init(&controller, NULL, 0u, false, 0u);

        assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
               RADAR_CONTROLLER_TRANSPORT_BENCH);
        assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
        assert(radar_sequence_state(&controller.sequence) ==
               RADAR_SEQUENCE_STATE_FAILED);
        assert(fake.write_count == RADAR_BENCH_GUARD_WRITE_COUNT);
        assert(fake.query_count == 0u);
        assert(fake.wait_count == 0u);
        assert(fake.flush_commit_count == 0u);
        assert(fake.flush_abort_count == 1u);
        assert(fake.boundary_active == false);
    }

    radar_controller_t controller;
    fake_bench_transport_t fake = {
        .recovery_ok = true,
        .fail_write_at = SIZE_MAX,
        .wait_ok = true,
        .drain_status = RADAR_CONTROLLER_BENCH_IO_OK,
        .query_status = {RADAR_CONTROLLER_BENCH_IO_OK,
                         RADAR_CONTROLLER_BENCH_IO_OK,
                         RADAR_CONTROLLER_BENCH_IO_READ_ERROR},
        .query_status_count = 3u,
        .clock_us = 1000u,
    };
    radar_controller_transport_t ops = fake_ops(&fake);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
           RADAR_CONTROLLER_TRANSPORT_BENCH);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_FAILED);
    assert(fake.write_count == RADAR_BENCH_GUARD_WRITE_COUNT);
    assert(fake.query_count == 3u);
    assert(fake.wait_count == 0u);
    assert(fake.flush_commit_count == 0u);
    assert(fake.flush_abort_count == 1u);
}

static void test_bench_final_write_and_wait_failures_fail_sequence(void) {
    for (size_t failure_write_index = RADAR_BENCH_GUARD_WRITE_COUNT;
         failure_write_index < RADAR_BENCH_GUARD_WRITE_COUNT +
                               RADAR_BENCH_FINAL_WRITE_COUNT;
         ++failure_write_index) {
        radar_controller_t controller;
        fake_bench_transport_t fake = {
            .recovery_ok = true,
            .fail_write_at = failure_write_index,
            .wait_ok = true,
            .drain_status = RADAR_CONTROLLER_BENCH_IO_OK,
            .clock_us = 1000u,
        };
        radar_controller_transport_t ops = fake_ops(&fake);
        radar_controller_init(&controller, NULL, 0u, false, 0u);
        assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
               RADAR_CONTROLLER_TRANSPORT_BENCH);
        assert(radar_sequence_state(&controller.sequence) ==
               RADAR_SEQUENCE_STATE_FAILED);
        assert(fake.flush_commit_count == 0u);
        assert(fake.flush_abort_count == 1u);
    }

    radar_controller_t controller;
    fake_bench_transport_t fake = {
        .recovery_ok = true,
        .fail_write_at = SIZE_MAX,
        .wait_ok = false,
        .drain_status = RADAR_CONTROLLER_BENCH_IO_OK,
        .clock_us = 1000u,
    };
    radar_controller_transport_t ops = fake_ops(&fake);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
           RADAR_CONTROLLER_TRANSPORT_BENCH);
    assert(radar_sequence_state(&controller.sequence) ==
           RADAR_SEQUENCE_STATE_FAILED);
    assert(fake.flush_commit_count == 0u);
    assert(fake.flush_abort_count == 1u);
}

static void test_bench_pending_adapter_fault_aborts_before_live_writes(void) {
    radar_controller_t controller;
    fake_bench_transport_t fake = {
        .recovery_ok = true,
        .fail_write_at = SIZE_MAX,
        .wait_ok = true,
        .drain_status = RADAR_CONTROLLER_BENCH_IO_OK,
        .poll_status = RADAR_CONTROLLER_BENCH_IO_READ_ERROR,
        .clock_us = 1000u,
    };
    radar_controller_transport_t ops = fake_ops(&fake);
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    assert(radar_controller_bench_boot(&controller, &ops, fake.clock_us) ==
           RADAR_CONTROLLER_TRANSPORT_BENCH);
    assert(radar_sequence_state(&controller.sequence) ==
           RADAR_SEQUENCE_STATE_FAILED);
    assert(fake.write_count == RADAR_BENCH_GUARD_WRITE_COUNT);
    assert(fake.query_count == RADAR_BENCH_QUERY_COUNT);
    assert(fake.wait_count == 0u);
    assert(fake.flush_commit_count == 0u);
    assert(fake.flush_abort_count == 1u);
    assert(!fake.boundary_active);
}

int main(void) {
    test_bench_order_boundary_and_dynamic_values();
    test_bench_dynamic_power_seven_reaches_guard();
    test_bench_capture_or_query_failure_aborts_before_live_arm();
    test_bench_final_write_and_wait_failures_fail_sequence();
    test_bench_pending_adapter_fault_aborts_before_live_writes();
    return 0;
}
