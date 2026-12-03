/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <pthread.h>

#include "launch_ble.h"
#include "launch_config.h"
#include "ops_ble_mailbox.h"

typedef struct {
    unsigned calls;
    uint8_t characteristic;
    uint8_t data[OPS_BLE_MAX_MESSAGE];
    size_t length;
} request_capture_t;

static bool request(void *context, uint8_t characteristic,
                    const uint8_t *data, size_t length) {
    request_capture_t *capture = context;
    capture->calls++;
    capture->characteristic = characteristic;
    capture->length = length;
    memcpy(capture->data, data, length);
    return true;
}

static void make_config_packet(uint8_t *packet, size_t *packet_size) {
    static const uint8_t threshold[] = {0xfa, 0x00};
    static const uint8_t magnitude[] = {40u, 0u};
    static const uint8_t power[] = {0u};
    static const uint8_t revision[] = {1u, 0u, 0u, 0u};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U16, sizeof(threshold), threshold},
        {2u, OPS_BLE_WIRE_U16, sizeof(magnitude), magnitude},
        {3u, OPS_BLE_WIRE_U8, sizeof(power), power},
        {4u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
    };
    assert(ops_ble_encode(OPS_BLE_MSG_CONFIG_SET, 0u, 9u,
                          fields, sizeof(fields) / sizeof(fields[0]), packet,
                          OPS_BLE_MAX_MESSAGE, packet_size) == OPS_BLE_OK);
}

static void feed_frame(launch_ble_t *ble, uint8_t characteristic,
                       uint16_t transfer_id, const uint8_t *packet,
                       size_t packet_size, uint16_t offset, size_t length,
                       uint8_t flags, uint64_t now_us, bool *complete) {
    uint8_t frame[OPS_BLE_FRAGMENT_HEADER_SIZE + 12u];
    size_t frame_size = 0u;
    assert(ops_ble_fragment_encode(flags, transfer_id, (uint16_t)packet_size,
                                   offset, packet + offset, length,
                                   frame, sizeof(frame), &frame_size) == OPS_BLE_OK);
    assert(launch_ble_receive_fragment(ble, characteristic, frame, frame_size,
                                       now_us, complete) == OPS_BLE_OK);
}

static void feed_packet(launch_ble_t *ble, uint8_t characteristic,
                        uint16_t transfer_id, const uint8_t *packet,
                        size_t packet_size, uint64_t now_us,
                        bool *complete) {
    for (size_t offset = 0u; offset < packet_size; offset += 12u) {
        size_t length = packet_size - offset;
        if (length > 12u)
            length = 12u;
        uint8_t flags = (offset == 0u ? 1u : 0u) |
                        (offset + length == packet_size ? 2u : 0u);
        feed_frame(ble, characteristic, transfer_id, packet, packet_size,
                   (uint16_t)offset, length, flags, now_us++, complete);
    }
}

static void test_characteristic_latest_stores_and_interleaved_fragments(void) {
    request_capture_t capture = {0};
    launch_ble_t ble;
    launch_ble_init(&ble, request, &capture);
    static const uint8_t device_info[] = "device";
    for (uint8_t characteristic = 0u; characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT;
         ++characteristic) {
        assert(launch_ble_publish(&ble, characteristic, device_info,
                                  sizeof(device_info) - 1u));
        assert(ble.latest_length[characteristic] == sizeof(device_info) - 1u);
        assert(memcmp(ble.latest[characteristic], device_info,
                      sizeof(device_info) - 1u) == 0);
    }

    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    make_config_packet(packet, &packet_size);
    bool complete = false;
    feed_packet(&ble, 2u, 1u, packet, packet_size, 100u, &complete);
    assert(complete && capture.calls == 1u && capture.characteristic == 2u);

    /* A second characteristic has an independent transfer identity/state. */
    complete = false;
    feed_packet(&ble, 3u, 2u, packet, packet_size, 200u, &complete);
    assert(complete && capture.calls == 2u && capture.characteristic == 3u);

    static const uint8_t identity_a[LAUNCH_BLE_IDENTITY_SIZE] = {1u, 2u, 3u, 4u, 5u, 6u};
    static const uint8_t identity_b[LAUNCH_BLE_IDENTITY_SIZE] = {6u, 5u, 4u, 3u, 2u, 1u};
    uint8_t result = 0u;
    launch_ble_idempotency_remember(&ble, identity_a, 99u, 7u, 4u);
    assert(launch_ble_idempotency_find(&ble, identity_a, 99u, 7u, &result));
    assert(result == 4u);
    assert(!launch_ble_idempotency_find(&ble, identity_b, 99u, 7u, &result));
}

static void test_reassembler_start_after_expiry_recovers_in_same_feed_call(void) {
    uint8_t stale_start[OPS_BLE_FRAGMENT_HEADER_SIZE + 3u];
    uint8_t fresh_start[OPS_BLE_FRAGMENT_HEADER_SIZE + 3u];
    uint8_t fresh_continuation[OPS_BLE_FRAGMENT_HEADER_SIZE + 3u];
    size_t stale_size = 0u;
    size_t fresh_size = 0u;
    size_t continuation_size = 0u;
    static const uint8_t stale_data[] = {'a', 'b', 'c'};
    static const uint8_t fresh_data[] = {'u', 'v', 'w'};
    static const uint8_t continuation_data[] = {'x', 'y', 'z'};
    assert(ops_ble_fragment_encode(1u, 2u, 6u, 0u, stale_data,
                                   sizeof(stale_data), stale_start,
                                   sizeof(stale_start), &stale_size) == OPS_BLE_OK);
    assert(ops_ble_fragment_encode(1u, 3u, 6u, 0u, fresh_data,
                                   sizeof(fresh_data), fresh_start,
                                   sizeof(fresh_start), &fresh_size) == OPS_BLE_OK);
    assert(ops_ble_fragment_encode(2u, 3u, 6u, 3u, continuation_data,
                                   sizeof(continuation_data), fresh_continuation,
                                   sizeof(fresh_continuation), &continuation_size) == OPS_BLE_OK);

    ops_ble_reassembler_t reassembler;
    ops_ble_reassembler_init(&reassembler);
    uint8_t output[OPS_BLE_FRAGMENT_STORAGE];
    size_t output_size = 0u;
    bool complete = false;
    assert(ops_ble_reassembler_feed(&reassembler, stale_start, stale_size,
                                    100u, output, sizeof(output),
                                    &output_size, &complete) == OPS_BLE_OK);
    assert(!complete);
    assert(ops_ble_reassembler_feed(
               &reassembler, fresh_start, fresh_size,
               100u + OPS_BLE_FRAGMENT_TIMEOUT_US + 1u,
               output, sizeof(output), &output_size, &complete) == OPS_BLE_OK);
    assert(!complete);
    assert(ops_ble_reassembler_feed(&reassembler, fresh_continuation,
                                    continuation_size,
                                    100u + OPS_BLE_FRAGMENT_TIMEOUT_US + 2u,
                                    output, sizeof(output), &output_size,
                                    &complete) == OPS_BLE_OK);
    assert(complete && output_size == 6u);
    assert(memcmp(output, "uvwxyz", 6u) == 0);

    ops_ble_reassembler_init(&reassembler);
    assert(ops_ble_reassembler_feed(&reassembler, stale_start, stale_size,
                                    100u, output, sizeof(output),
                                    &output_size, &complete) == OPS_BLE_OK);
    assert(ops_ble_reassembler_feed(&reassembler, fresh_continuation,
                                    continuation_size,
                                    100u + OPS_BLE_FRAGMENT_TIMEOUT_US + 1u,
                                    output, sizeof(output), &output_size,
                                    &complete) == OPS_BLE_ERR_TIMEOUT);
    assert(!complete);
}

typedef struct {
    launch_ble_t *ble;
    const uint8_t *first;
    const uint8_t *second;
} latest_interleave_context_t;

static void *latest_publisher_thread(void *context) {
    latest_interleave_context_t *state = context;
    for (unsigned iteration = 0u; iteration < 10000u; ++iteration) {
        const uint8_t *value = iteration & 1u ? state->first : state->second;
        assert(launch_ble_publish(state->ble, 0u, value, OPS_BLE_MAX_MESSAGE));
    }
    return NULL;
}

static void *latest_reader_thread(void *context) {
    latest_interleave_context_t *state = context;
    uint8_t value[OPS_BLE_MAX_MESSAGE];
    for (unsigned iteration = 0u; iteration < 10000u; ++iteration) {
        size_t length = 0u;
        assert(launch_ble_copy_latest(state->ble, 0u, value, sizeof(value), &length));
        assert(length == OPS_BLE_MAX_MESSAGE);
        bool matches_first = memcmp(value, state->first, length) == 0;
        bool matches_second = memcmp(value, state->second, length) == 0;
        assert(matches_first || matches_second);
    }
    return NULL;
}

static void test_latest_snapshot_interleaving_is_torn_read_free(void) {
    launch_ble_t ble;
    pthread_t publisher;
    pthread_t reader;
    static uint8_t first[OPS_BLE_MAX_MESSAGE];
    static uint8_t second[OPS_BLE_MAX_MESSAGE];
    latest_interleave_context_t context = {
        .ble = &ble, .first = first, .second = second,
    };
    memset(first, 0x11, sizeof(first));
    memset(second, 0xee, sizeof(second));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_publish(&ble, 0u, first, sizeof(first)));
    assert(pthread_create(&publisher, NULL, latest_publisher_thread, &context) == 0);
    assert(pthread_create(&reader, NULL, latest_reader_thread, &context) == 0);
    assert(pthread_join(publisher, NULL) == 0);
    assert(pthread_join(reader, NULL) == 0);
}

static void test_security_identity_changes_only_after_encryption_bond(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.lifecycle_active_generation = 1u;
    static const uint8_t identity[] = {1u, 2u, 3u, 4u, 5u, 6u};
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];
    assert(!launch_ble_security_update(&ble, identity, false, true));
    assert(!launch_ble_current_identity(&ble, readback));
    assert(launch_ble_security_update(&ble, identity, true, true));
    assert(launch_ble_current_identity(&ble, readback));
    assert(memcmp(readback, identity, sizeof(identity)) == 0);
    assert(!launch_ble_security_update(&ble, identity, false, false));
    assert(!launch_ble_current_identity(&ble, readback));
}

typedef struct {
    launch_ble_t *ble;
    const uint8_t *first;
    const uint8_t *second;
} identity_stress_context_t;

static void *identity_publisher_thread(void *context) {
    identity_stress_context_t *state = context;
    for (unsigned iteration = 0u; iteration < 10000u; ++iteration) {
        const uint8_t *identity = iteration & 1u ? state->first : state->second;
        assert(launch_ble_security_update(state->ble, identity, true, true));
        if ((iteration % 3u) == 0u)
            assert(!launch_ble_security_update(state->ble, identity, false, false));
    }
    return NULL;
}

static void *identity_reader_thread(void *context) {
    identity_stress_context_t *state = context;
    uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE];
    for (unsigned iteration = 0u; iteration < 10000u; ++iteration) {
        uint32_t generation = UINT32_MAX;
        bool valid = launch_ble_current_identity_with_generation(
            state->ble, identity, &generation);
        if (!valid) {
            assert(generation == 0u);
            continue;
        }
        assert(generation == state->ble->lifecycle_active_generation);
        assert(memcmp(identity, state->first, LAUNCH_BLE_IDENTITY_SIZE) == 0 ||
               memcmp(identity, state->second, LAUNCH_BLE_IDENTITY_SIZE) == 0);
    }
    return NULL;
}

static void test_identity_snapshot_generation_is_atomic_and_stale_mailbox_rejected(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.lifecycle_active_generation = 17u;
    static const uint8_t identity_a[LAUNCH_BLE_IDENTITY_SIZE] =
        {0x10u, 0x11u, 0x12u, 0x13u, 0x14u, 0x15u};
    static const uint8_t identity_b[LAUNCH_BLE_IDENTITY_SIZE] =
        {0xa0u, 0xa1u, 0xa2u, 0xa3u, 0xa4u, 0xa5u};
    assert(launch_ble_security_update(&ble, identity_a, true, true));
    uint8_t captured[LAUNCH_BLE_IDENTITY_SIZE];
    uint32_t captured_generation = 0u;
    assert(launch_ble_current_identity_with_generation(
        &ble, captured, &captured_generation));
    assert(launch_ble_identity_is_current(&ble, captured, captured_generation));
    assert(launch_ble_security_update(&ble, identity_b, true, true));
    assert(!launch_ble_identity_is_current(&ble, captured, captured_generation));
    assert(launch_ble_identity_is_current(&ble, identity_b, 17u));
    /* A reconnect can retain the same peer address while its lifecycle
       generation changes.  The old mailbox capture must still be rejected. */
    ble.lifecycle_active_generation = 18u;
    assert(launch_ble_security_update(&ble, identity_b, true, true));
    assert(!launch_ble_identity_is_current(&ble, captured, captured_generation));
    assert(!launch_ble_identity_is_current(&ble, identity_b, 17u));
    assert(launch_ble_identity_is_current(&ble, identity_b, 18u));
    assert(!launch_ble_security_update(&ble, identity_b, false, false));
    assert(!launch_ble_identity_is_current(&ble, identity_b, 17u));

    pthread_t publisher;
    pthread_t reader;
    identity_stress_context_t context = {
        .ble = &ble, .first = identity_a, .second = identity_b,
    };
    assert(pthread_create(&publisher, NULL, identity_publisher_thread, &context) == 0);
    assert(pthread_create(&reader, NULL, identity_reader_thread, &context) == 0);
    assert(pthread_join(publisher, NULL) == 0);
    assert(pthread_join(reader, NULL) == 0);
}

static void test_indications_share_connection_fifo_and_backpressure(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    const uint8_t config_ack[] = {1u, 2u, 3u};
    const uint8_t command_ack[] = {4u, 5u};
    assert(launch_ble_publish(&ble, 2u, config_ack, sizeof(config_ack)));
    assert(ble.indication_active);
    assert(ble.indication_characteristic == 2u);
    assert(launch_ble_publish(&ble, 3u, command_ack, sizeof(command_ack)));
    assert(ble.indication_queue_count == 1u);
    for (unsigned index = 0u; index < LAUNCH_BLE_INDICATION_QUEUE_DEPTH - 1u; ++index)
        assert(launch_ble_publish(&ble, 2u, config_ack, sizeof(config_ack)));
    assert(!launch_ble_publish(&ble, 3u, command_ack, sizeof(command_ack)));
    assert(!launch_ble_indication_complete(&ble, -1));
    assert(ble.indication_active && ble.indication_queue_count ==
           LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(ble.indication_active && ble.indication_characteristic == 3u);
}

static bool fail_head_once(void *context, uint8_t characteristic) {
    unsigned *calls = context;
    (void)characteristic;
    (*calls)++;
    /* Initial Ack starts; the first FIFO successor hits the transient
       transport failure and the explicit pump retries it. */
    return *calls != 2u;
}

static bool fail_direct_once(void *context, uint8_t characteristic) {
    unsigned *calls = context;
    (void)characteristic;
    (*calls)++;
    return *calls != 1u;
}

static void test_indication_head_retries_after_transport_start_failure(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    unsigned calls = 0u;
    launch_ble_set_indication_start_hook(&ble, fail_head_once, &calls);
    const uint8_t first[] = {1u};
    const uint8_t second[] = {2u};
    assert(launch_ble_publish(&ble, 2u, first, sizeof(first)));
    assert(launch_ble_publish(&ble, 3u, second, sizeof(second)));
    assert(!launch_ble_indication_complete(&ble, 0));
    assert(!ble.indication_active && ble.indication_retry_pending);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.indication_active && !ble.indication_retry_pending);
    assert(ble.indication_characteristic == 3u);
}

static void test_direct_indication_start_failure_retains_head_for_retry(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    unsigned calls = 0u;
    launch_ble_set_indication_start_hook(&ble, fail_direct_once, &calls);
    const uint8_t first[] = {9u};
    assert(!launch_ble_publish(&ble, 2u, first, sizeof(first)));
    assert(ble.indication_retry_pending);
    assert(ble.indication_queue_count == 1u);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.indication_active && ble.indication_characteristic == 2u);
}

static void test_forced_nimble_start_failure_is_not_ready(void) {
    launch_ble_startup_status_t status = {
        .gatt_registered = true,
        .nimble_initialized = false,
        .store_initialized = true,
        .callbacks_configured = true,
        .host_task_started = true,
        .synced = true,
        .advertising_started = true,
    };
    assert(!launch_ble_startup_succeeded(&status));
    status.nimble_initialized = true;
    assert(launch_ble_startup_succeeded(&status));
}

static void test_config_ack_reservation_precedes_mutation(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    const uint8_t ack[] = {0u};
    assert(launch_ble_publish(&ble, 2u, ack, sizeof(ack)));
    for (unsigned index = 0u; index < LAUNCH_BLE_INDICATION_QUEUE_DEPTH; ++index)
        assert(launch_ble_publish(&ble, 2u, ack, sizeof(ack)));
    launch_config_owner_t owner;
    assert(launch_config_owner_load(&owner, NULL, 0u, false, 0u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);
    launch_config_patch_t patch = {
        .trigger_magnitude = true,
        .trigger_magnitude_value = 55u,
    };
    assert(!launch_ble_indication_reserve(&ble, 2u));
    assert(!owner.pending_valid);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(launch_ble_indication_reserve(&ble, 2u));
    assert(launch_config_stage(&owner, &patch, owner.applied.revision) ==
           LAUNCH_CONFIG_OK);
    const uint8_t committed_ack[] = {0u, 5u};
    assert(launch_ble_publish_reserved(&ble, 2u, committed_ack,
                                       sizeof(committed_ack)));
    assert(owner.pending_valid && owner.pending.trigger_magnitude == 55u);
}

static void test_indication_reservation_can_be_cancelled_without_queue_mutation(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_indication_reserve(&ble, 2u));
    assert(launch_ble_indication_cancel(&ble, 2u));
    assert(!launch_ble_indication_cancel(&ble, 2u));
    const uint8_t ack[] = {0xaau, 0x55u};
    assert(launch_ble_indication_reserve(&ble, 2u));
    assert(launch_ble_publish_reserved(&ble, 2u, ack, sizeof(ack)));
    assert(!ble.indication_reservation_active);
}

typedef struct {
    _Atomic bool busy;
    _Atomic bool pending;
    uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE];
    uint32_t generation;
    bool identity_valid;
    _Atomic bool producer_go;
    _Atomic bool producer_done;
    unsigned iterations;
} mailbox_release_fixture_t;

static void *mailbox_producer(void *context) {
    mailbox_release_fixture_t *fixture = context;
    for (unsigned index = 0u; index < fixture->iterations; ++index) {
        while (!atomic_load_explicit(&fixture->producer_go,
                                     memory_order_acquire)) {
        }
        bool expected = false;
        while (!atomic_compare_exchange_weak_explicit(
            &fixture->busy, &expected, true, memory_order_acquire,
            memory_order_relaxed)) {
            expected = false;
        }
        /* The acquire CAS is the handoff from the consumer's final busy
           release.  All metadata must already describe an empty mailbox. */
        assert(!atomic_load_explicit(&fixture->pending, memory_order_acquire));
        assert(!fixture->identity_valid);
        assert(fixture->generation == 0u);
        for (size_t byte = 0u; byte < sizeof(fixture->identity); ++byte)
            assert(fixture->identity[byte] == 0u);
        atomic_store_explicit(&fixture->producer_done, true,
                              memory_order_release);
        while (atomic_load_explicit(&fixture->producer_go,
                                    memory_order_acquire)) {
        }
        atomic_store_explicit(&fixture->busy, false, memory_order_release);
    }
    return NULL;
}

static void test_mailbox_release_admits_producer_after_metadata_cleanup(void) {
    mailbox_release_fixture_t fixture = {0};
    fixture.iterations = 10000u;
    pthread_t producer;
    assert(pthread_create(&producer, NULL, mailbox_producer, &fixture) == 0);
    for (unsigned index = 0u; index < fixture.iterations; ++index) {
        while (atomic_load_explicit(&fixture.producer_done,
                                    memory_order_acquire)) {
        }
        bool expected = false;
        while (!atomic_compare_exchange_weak_explicit(
            &fixture.busy, &expected, true, memory_order_acquire,
            memory_order_relaxed)) {
            expected = false;
        }
        memset(fixture.identity, 0xa5, sizeof(fixture.identity));
        fixture.generation = 0x12340000u + index;
        fixture.identity_valid = true;
        atomic_store_explicit(&fixture.pending, true, memory_order_release);
        atomic_store_explicit(&fixture.producer_go, true, memory_order_release);
        ops_ble_mailbox_release(&fixture.pending, &fixture.busy,
                                fixture.identity, sizeof(fixture.identity),
                                &fixture.generation,
                                &fixture.identity_valid);
        while (!atomic_load_explicit(&fixture.producer_done,
                                     memory_order_acquire)) {
        }
        atomic_store_explicit(&fixture.producer_go, false, memory_order_release);
        atomic_store_explicit(&fixture.producer_done, false,
                              memory_order_release);
    }
    assert(pthread_join(producer, NULL) == 0);
}

int main(void) {
    test_characteristic_latest_stores_and_interleaved_fragments();
    test_reassembler_start_after_expiry_recovers_in_same_feed_call();
    test_latest_snapshot_interleaving_is_torn_read_free();
    test_security_identity_changes_only_after_encryption_bond();
    test_identity_snapshot_generation_is_atomic_and_stale_mailbox_rejected();
    test_indications_share_connection_fifo_and_backpressure();
    test_indication_head_retries_after_transport_start_failure();
    test_direct_indication_start_failure_retains_head_for_retry();
    test_forced_nimble_start_failure_is_not_ready();
    test_config_ack_reservation_precedes_mutation();
    test_indication_reservation_can_be_cancelled_without_queue_mutation();
    test_mailbox_release_admits_producer_after_metadata_cleanup();
    return 0;
}
