/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "launch_ble.h"
#include "launch_config.h"
#include "ota_adapter.h"
#include "ops_runtime_coordinator.h"
#include "ops_app_runtime.h"
#include "radar_controller.h"

static void test_set_controller_state(radar_controller_t *controller,
                                       radar_controller_state_t state) {
    controller->state = state;
    atomic_store_explicit(&controller->state_atomic, (uint8_t)state,
                          memory_order_release);
}

typedef struct {
    unsigned publish_calls;
    uint8_t published_characteristic;
    uint8_t published[OPS_BLE_MAX_MESSAGE];
    size_t published_length;
    ops_app_runtime_delivery_t delivery;
    bool maintenance;
    bool processing;
    bool receiving;
    radar_controller_t *controller;
    bool raw_hold;
    bool failed;
    bool name_ok;
    unsigned name_calls;
    uint8_t name[25];
    size_t name_length;
    bool quiesced;
    bool uart_exited;
    bool staged;
    bool apply_ok;
    bool apply_called;
    unsigned apply_calls;
    bool ota_prepared;
    bool prepare_ok;
    unsigned ota_runs;
    bool restart_ok;
    unsigned restart_calls;
    unsigned restart_runtime_calls;
    bool reinitialize_ok;
    unsigned reinitialize_calls;
    unsigned remember_calls;
    uint8_t ota_state;
    uint8_t ota_reason;
    launch_config_t config;
    launch_config_t pending;
    bool pending_valid;
    bool indication_reserved;
    unsigned indication_cancel_calls;
    unsigned identity_find_calls;
} boundary_trace_t;

static const uint8_t boundary_identity[OPS_APP_RUNTIME_IDENTITY_SIZE] =
    {1u, 2u, 3u, 4u, 5u, 6u};

static ops_app_runtime_delivery_t boundary_publish(
    void *context, uint8_t characteristic, const uint8_t *bytes, size_t length) {
    boundary_trace_t *trace = context;
    trace->publish_calls++;
    trace->published_characteristic = characteristic;
    trace->published_length = length;
    assert(length <= sizeof(trace->published));
    memcpy(trace->published, bytes, length);
    if (characteristic == 2u)
        trace->indication_reserved = false;
    return trace->delivery;
}

static bool boundary_reserve(void *context, uint8_t characteristic) {
    boundary_trace_t *trace = context;
    if (characteristic != 2u || trace->indication_reserved)
        return false;
    trace->indication_reserved = true;
    return true;
}

static bool boundary_cancel(void *context, uint8_t characteristic) {
    boundary_trace_t *trace = context;
    if (characteristic != 2u || !trace->indication_reserved)
        return false;
    trace->indication_reserved = false;
    trace->indication_cancel_calls++;
    return true;
}

static bool boundary_is_maintenance(void *context) {
    return ((boundary_trace_t *)context)->maintenance;
}

static bool boundary_is_processing(void *context) {
    return ((boundary_trace_t *)context)->processing;
}

static bool boundary_is_receiving(void *context) {
    boundary_trace_t *trace = context;
    return trace->controller != NULL
               ? radar_controller_is_receiving_capture_data(trace->controller)
               : trace->receiving;
}

static bool boundary_is_raw_hold(void *context) {
    return ((boundary_trace_t *)context)->raw_hold;
}

static bool boundary_set_device_name(void *context, const uint8_t *name,
                                     size_t length) {
    boundary_trace_t *trace = context;
    trace->name_calls++;
    if (!trace->name_ok || name == NULL || length == 0u || length > 24u)
        return false;
    memcpy(trace->name, name, length);
    trace->name[length] = '\0';
    trace->name_length = length;
    return true;
}

static bool boundary_is_failed(void *context) {
    return ((boundary_trace_t *)context)->failed;
}

static bool boundary_request_quiesce(void *context) {
    boundary_trace_t *trace = context;
    trace->quiesced = true;
    return true;
}

static bool boundary_is_quiesced(void *context) {
    return ((boundary_trace_t *)context)->quiesced;
}

static bool boundary_uart_exited(void *context) {
    return ((boundary_trace_t *)context)->uart_exited;
}

static bool boundary_stop_uart_join(void *context) {
    boundary_trace_t *trace = context;
    trace->uart_exited = true;
    return true;
}

static bool boundary_config_safe(void *context) {
    return !((boundary_trace_t *)context)->processing;
}

static bool boundary_stage_config(void *context, const launch_config_patch_t *patch,
                                  uint32_t expected_revision) {
    boundary_trace_t *trace = context;
    if (expected_revision != trace->config.revision || trace->pending_valid)
        return false;
    trace->pending = trace->config;
    if (patch->trigger_threshold_tenths_mph)
        trace->pending.trigger_threshold_tenths_mph = patch->trigger_threshold_value;
    if (patch->trigger_magnitude)
        trace->pending.trigger_magnitude = patch->trigger_magnitude_value;
    if (patch->fine_power_reduction)
        trace->pending.fine_power_reduction = patch->fine_power_reduction_value;
    trace->pending.revision++;
    trace->pending_valid = true;
    trace->staged = true;
    return true;
}

static bool boundary_apply_config(void *context, launch_config_t *committed) {
    boundary_trace_t *trace = context;
    trace->apply_called = true;
    trace->apply_calls++;
    if (!trace->apply_ok)
        return false;
    assert(trace->pending_valid);
    trace->config = trace->pending;
    trace->pending_valid = false;
    *committed = trace->config;
    return true;
}

static bool boundary_discard_config(void *context) {
    ((boundary_trace_t *)context)->pending_valid = false;
    return true;
}

static bool boundary_read_config(void *context, launch_config_t *applied,
                                 launch_config_t *pending, bool *pending_valid) {
    boundary_trace_t *trace = context;
    *applied = trace->config;
    *pending = trace->pending;
    *pending_valid = trace->pending_valid;
    return true;
}

static bool boundary_prepare_ota(void *context,
                                 const ops_app_runtime_ota_request_t *request) {
    boundary_trace_t *trace = context;
    assert(strcmp(request->ssid, "OPS") == 0);
    assert(strcmp(request->passphrase, "temporary-pass") == 0);
    assert(request->url[0] != '\0');
    assert(request->version[0] != '\0');
    assert(request->hash[0] != '\0');
    trace->ota_prepared = trace->prepare_ok;
    trace->maintenance = true;
    return trace->prepare_ok;
}

static bool boundary_run_ota(void *context) {
    ((boundary_trace_t *)context)->ota_runs++;
    return true;
}

static bool boundary_restart_device(void *context) {
    boundary_trace_t *trace = context;
    trace->restart_calls++;
    return trace->restart_ok;
}

static bool boundary_prepare_reinitialize(void *context) {
    boundary_trace_t *trace = context;
    trace->reinitialize_calls++;
    return trace->reinitialize_ok;
}

static bool boundary_restart_runtime(void *context) {
    boundary_trace_t *trace = context;
    trace->restart_runtime_calls++;
    return trace->restart_ok;
}

static bool boundary_read_ota_status(void *context,
                                     ops_app_runtime_ota_status_t *status) {
    boundary_trace_t *trace = context;
    status->state = trace->ota_state;
    status->reason = trace->ota_reason;
    return true;
}

static bool boundary_idempotency_find(
    void *context, const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
    uint32_t sequence, uint8_t opcode, uint8_t *result) {
    boundary_trace_t *trace = context;
    assert(memcmp(identity, boundary_identity, sizeof(boundary_identity)) == 0);
    assert(sequence != 0u);
    assert(opcode != 0u);
    assert(result != NULL);
    trace->identity_find_calls++;
    return false;
}

static void boundary_idempotency_remember(
    void *context, const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
    uint32_t sequence, uint8_t opcode, uint8_t result) {
    boundary_trace_t *trace = context;
    assert(memcmp(identity, boundary_identity, sizeof(boundary_identity)) == 0);
    assert(sequence != 0u);
    assert(opcode != 0u);
    assert(result == 0u || result == 1u || result == 3u);
    trace->remember_calls++;
    trace->identity_find_calls++;
}

static ops_app_runtime_hooks_t boundary_hooks(void) {
    return (ops_app_runtime_hooks_t){
        .publish = boundary_publish,
        .reserve_indication = boundary_reserve,
        .cancel_indication = boundary_cancel,
        .is_maintenance = boundary_is_maintenance,
        .is_processing = boundary_is_processing,
        .is_receiving = boundary_is_receiving,
        .is_raw_hold = boundary_is_raw_hold,
        .is_failed = boundary_is_failed,
        .request_quiesce = boundary_request_quiesce,
        .is_quiesced = boundary_is_quiesced,
        .stop_uart_join = boundary_stop_uart_join,
        .uart_exited = boundary_uart_exited,
        .config_safe_boundary = boundary_config_safe,
        .stage_config = boundary_stage_config,
        .apply_config = boundary_apply_config,
        .discard_config = boundary_discard_config,
        .read_config = boundary_read_config,
        .prepare_ota = boundary_prepare_ota,
        .read_ota_status = boundary_read_ota_status,
        .run_ota = boundary_run_ota,
        .prepare_reinitialize = boundary_prepare_reinitialize,
        .restart_runtime = boundary_restart_runtime,
        .restart_device = boundary_restart_device,
        .set_device_name = boundary_set_device_name,
        .idempotency_find = boundary_idempotency_find,
        .idempotency_remember = boundary_idempotency_remember,
    };
}

static void assert_field_bytes(const ops_ble_message_view_t *message,
                               uint8_t tag, uint8_t wire_type,
                               const uint8_t *expected, size_t expected_length);

typedef struct {
    radar_controller_t controller;
    radar_controller_transport_t transport;
    bool recovery_ok;
    bool uart_running;
    bool stop_ok;
    bool restore_ok;
    bool read_ok;
    bool use_real_ble;
    launch_ble_t ble;
    bool indication_reserved;
    unsigned restore_calls;
    unsigned indication_cancel_calls;
    bool quiesce_requested;
    bool stage_while_uart_running;
    size_t fail_write_at;
    size_t write_count;
    uint8_t writes[64][96];
    size_t lengths[64];
    size_t wait_count;
    uint64_t clock_us;
    unsigned persist_count;
    unsigned publish_calls;
    uint8_t published[OPS_BLE_MAX_MESSAGE];
    size_t published_length;
} config_transaction_trace_t;

static bool config_transaction_recover(void *context) {
    config_transaction_trace_t *trace = context;
    return trace->recovery_ok;
}

static bool config_transaction_write(void *context, const uint8_t *bytes,
                                     size_t length) {
    config_transaction_trace_t *trace = context;
    if (trace->write_count == trace->fail_write_at)
        return false;
    assert(trace->write_count < 64u && length <= 96u);
    memcpy(trace->writes[trace->write_count], bytes, length);
    trace->lengths[trace->write_count++] = length;
    return true;
}

static bool config_transaction_wait(void *context, uint64_t deadline_us) {
    config_transaction_trace_t *trace = context;
    (void)deadline_us;
    trace->wait_count++;
    return true;
}

static uint64_t config_transaction_now(void *context) {
    return ((config_transaction_trace_t *)context)->clock_us;
}

static bool config_transaction_flush(void *context) {
    (void)context;
    return true;
}

static void config_transaction_flush_done(void *context) {
    (void)context;
}

static bool config_transaction_persist(void *context, const launch_config_t *config) {
    config_transaction_trace_t *trace = context;
    (void)config;
    trace->persist_count++;
    return true;
}

static ops_app_runtime_delivery_t config_transaction_publish(
    void *context, uint8_t characteristic, const uint8_t *bytes, size_t length) {
    config_transaction_trace_t *trace = context;
    assert(characteristic == 2u && length <= sizeof(trace->published));
    if (trace->use_real_ble) {
        bool delivered = launch_ble_publish_reserved(&trace->ble, characteristic,
                                                     bytes, length);
        return delivered ? OPS_APP_RUNTIME_DELIVERY_ACCEPTED
                          : OPS_APP_RUNTIME_DELIVERY_REJECTED;
    }
    memcpy(trace->published, bytes, length);
    trace->published_length = length;
    trace->publish_calls++;
    trace->indication_reserved = false;
    return OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
}

static bool config_transaction_reserve(void *context, uint8_t characteristic) {
    config_transaction_trace_t *trace = context;
    if (trace->use_real_ble)
        return launch_ble_indication_reserve(&trace->ble, characteristic);
    if (characteristic != 2u || trace->indication_reserved)
        return false;
    trace->indication_reserved = true;
    return true;
}

static bool config_transaction_cancel(void *context, uint8_t characteristic) {
    config_transaction_trace_t *trace = context;
    if (trace->use_real_ble)
        return launch_ble_indication_cancel(&trace->ble, characteristic);
    if (characteristic != 2u || !trace->indication_reserved)
        return false;
    trace->indication_reserved = false;
    trace->indication_cancel_calls++;
    return true;
}

static bool config_transaction_stop_uart(void *context) {
    config_transaction_trace_t *trace = context;
    if (!trace->stop_ok)
        return false;
    trace->uart_running = false;
    return true;
}

static bool config_transaction_restore_runtime(void *context) {
    config_transaction_trace_t *trace = context;
    trace->restore_calls++;
    if (!trace->restore_ok)
        return false;
    if (radar_controller_is_quiesced(&trace->controller) &&
        radar_controller_resume(&trace->controller, &trace->transport,
                                trace->clock_us) != RADAR_CONTROLLER_TRANSPORT_OK)
        return false;
    trace->uart_running = true;
    return true;
}

static bool config_transaction_processing(void *context) {
    return radar_controller_state(&((config_transaction_trace_t *)context)->controller) ==
           RADAR_CONTROLLER_PROCESSING;
}

static bool config_transaction_request_quiesce(void *context) {
    ((config_transaction_trace_t *)context)->quiesce_requested = true;
    return true;
}

static bool config_transaction_is_quiesced(void *context) {
    return radar_controller_is_quiesced(
        &((config_transaction_trace_t *)context)->controller);
}

static bool config_transaction_safe_boundary(void *context) {
    radar_controller_state_t state = radar_controller_state(
        &((config_transaction_trace_t *)context)->controller);
    return state != RADAR_CONTROLLER_PROCESSING && state != RADAR_CONTROLLER_FAILED;
}

static bool config_transaction_stage(void *context, const launch_config_patch_t *patch,
                                     uint32_t expected_revision) {
    config_transaction_trace_t *trace = context;
    trace->stage_while_uart_running = trace->uart_running;
    return radar_controller_stage_config(
               &trace->controller, patch,
               expected_revision) == LAUNCH_CONFIG_OK;
}

static bool config_transaction_apply(void *context, launch_config_t *committed) {
    config_transaction_trace_t *trace = context;
    if (radar_controller_apply_staged_config_transaction(
            &trace->controller, &trace->transport, trace->clock_us) !=
        RADAR_CONTROLLER_TRANSPORT_OK)
        return false;
    radar_controller_snapshot_t snapshot;
    if (!radar_controller_snapshot_read(&trace->controller, &snapshot))
        return false;
    *committed = snapshot.config;
    return true;
}

static bool config_transaction_read(void *context, launch_config_t *applied,
                                    launch_config_t *pending, bool *pending_valid) {
    config_transaction_trace_t *trace = context;
    if (!trace->read_ok)
        return false;
    radar_controller_snapshot_t snapshot;
    if (!radar_controller_snapshot_read(
            &trace->controller, &snapshot))
        return false;
    *applied = snapshot.config;
    *pending = snapshot.config;
    *pending_valid = snapshot.pending_config_revision != 0u;
    if (*pending_valid)
        pending->revision = snapshot.pending_config_revision;
    return true;
}

static ops_app_runtime_hooks_t config_transaction_hooks(void) {
    return (ops_app_runtime_hooks_t){
        .publish = config_transaction_publish,
        .reserve_indication = config_transaction_reserve,
        .cancel_indication = config_transaction_cancel,
        .is_processing = config_transaction_processing,
        .stop_uart_join = config_transaction_stop_uart,
        .restore_config_runtime = config_transaction_restore_runtime,
        .request_quiesce = config_transaction_request_quiesce,
        .is_quiesced = config_transaction_is_quiesced,
        .config_safe_boundary = config_transaction_safe_boundary,
        .stage_config = config_transaction_stage,
        .apply_config = config_transaction_apply,
        .read_config = config_transaction_read,
    };
}

static size_t encode_message(uint8_t type, uint32_t sequence,
                             const ops_ble_field_t *fields, size_t count,
                             uint8_t *packet) {
    size_t packet_size = 0u;
    assert(ops_ble_encode(type, 0u, sequence, fields, count, packet,
                          OPS_BLE_MAX_MESSAGE, &packet_size) == OPS_BLE_OK);
    return packet_size;
}

static size_t encode_command(uint32_t sequence, uint8_t opcode,
                             uint8_t *packet) {
    return encode_message(OPS_BLE_MSG_COMMAND, sequence,
                          &(ops_ble_field_t){1u, OPS_BLE_WIRE_U8, 1u, &opcode},
                          1u, packet);
}

static size_t encode_set_device_name(uint32_t sequence, uint8_t opcode,
                                     const uint8_t *name, size_t name_length,
                                     uint8_t *packet) {
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, &opcode},
        {2u, OPS_BLE_WIRE_UTF8, name_length, name},
    };
    return encode_message(OPS_BLE_MSG_COMMAND, sequence, fields,
                          sizeof(fields) / sizeof(fields[0]), packet);
}

static size_t encode_maintenance_set(uint32_t sequence, uint8_t *packet) {
    static const uint8_t ssid[] = "OPS";
    static const uint8_t passphrase[] = "temporary-pass";
    static const uint8_t url[] = "https://updates.invalid/ops.bin";
    static const uint8_t version[] = "1.0.1";
    static const uint8_t hash[32] = {
        0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau,
        0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau,
        0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau,
        0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau, 0xaau,
    };
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_UTF8, sizeof(ssid) - 1u, ssid},
        {2u, OPS_BLE_WIRE_UTF8, sizeof(passphrase) - 1u, passphrase},
        {3u, OPS_BLE_WIRE_UTF8, sizeof(url) - 1u, url},
        {4u, OPS_BLE_WIRE_BYTES, sizeof(hash), hash},
        {5u, OPS_BLE_WIRE_UTF8, sizeof(version) - 1u, version},
    };
    return encode_message(OPS_BLE_MSG_MAINTENANCE_SET, sequence, fields,
                          sizeof(fields) / sizeof(fields[0]), packet);
}

static size_t encode_config_set(uint32_t sequence, uint16_t threshold,
                                uint16_t magnitude, uint8_t power,
                                uint32_t expected_revision, uint8_t *packet) {
    uint8_t threshold_bytes[] = {(uint8_t)threshold, (uint8_t)(threshold >> 8u)};
    uint8_t magnitude_bytes[] = {(uint8_t)magnitude, (uint8_t)(magnitude >> 8u)};
    uint8_t revision_bytes[] = {(uint8_t)expected_revision,
                                (uint8_t)(expected_revision >> 8u),
                                (uint8_t)(expected_revision >> 16u),
                                (uint8_t)(expected_revision >> 24u)};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U16, sizeof(threshold_bytes), threshold_bytes},
        {2u, OPS_BLE_WIRE_U16, sizeof(magnitude_bytes), magnitude_bytes},
        {3u, OPS_BLE_WIRE_U8, sizeof(power), &power},
        {4u, OPS_BLE_WIRE_U32, sizeof(revision_bytes), revision_bytes},
    };
    return encode_message(OPS_BLE_MSG_CONFIG_SET, sequence, fields,
                          sizeof(fields) / sizeof(fields[0]), packet);
}

static size_t encode_config_get(uint32_t sequence, uint8_t *packet) {
    return encode_message(OPS_BLE_MSG_CONFIG_GET, sequence, NULL, 0u, packet);
}

static uint8_t ack_result(const boundary_trace_t *trace, uint8_t expected_type) {
    ops_ble_message_view_t message;
    assert(ops_ble_decode(trace->published, trace->published_length, &message) ==
           OPS_BLE_OK);
    assert(message.message_type == expected_type);
    ops_ble_tlv_view_t result;
    assert(ops_ble_find_tlv(&message, 1u, &result) == OPS_BLE_OK);
    return result.value[0];
}

static void assert_field_bytes(const ops_ble_message_view_t *message,
                               uint8_t tag, uint8_t wire_type,
                               const uint8_t *expected, size_t expected_length) {
    ops_ble_tlv_view_t field;
    assert(ops_ble_find_tlv(message, tag, &field) == OPS_BLE_OK);
    assert(field.tag == tag);
    assert(field.wire_type == wire_type);
    assert(field.length == expected_length);
    assert(memcmp(field.value, expected, expected_length) == 0);
}

static void assert_config_ack_literals(const boundary_trace_t *trace,
                                       uint32_t sequence, uint8_t result,
                                       const uint8_t applied_revision[4],
                                       const uint8_t pending_revision[4],
                                       const uint8_t threshold[2],
                                       const uint8_t magnitude[2],
                                       uint8_t power) {
    ops_ble_message_view_t message;
    assert(trace->published_length == 50u);
    assert(ops_ble_decode(trace->published, trace->published_length, &message) ==
           OPS_BLE_OK);
    assert(message.major == 1u && message.minor == 0u);
    assert(message.message_type == OPS_BLE_MSG_CONFIG_ACK);
    assert(message.flags == 0u && message.sequence == sequence);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    const uint8_t result_bytes[] = {result};
    const uint8_t power_bytes[] = {power};
    assert_field_bytes(&message, 1u, OPS_BLE_WIRE_U8, result_bytes, 1u);
    assert_field_bytes(&message, 2u, OPS_BLE_WIRE_U32, applied_revision, 4u);
    assert_field_bytes(&message, 3u, OPS_BLE_WIRE_U32, pending_revision, 4u);
    assert_field_bytes(&message, 4u, OPS_BLE_WIRE_U16, threshold, 2u);
    assert_field_bytes(&message, 5u, OPS_BLE_WIRE_U16, magnitude, 2u);
    assert_field_bytes(&message, 6u, OPS_BLE_WIRE_U8, power_bytes, 1u);
}

static void test_set_device_name_safe_boundaries_and_retry_idempotency(void) {
    static const uint8_t first_name[] = "Garage sensor";
    static const uint8_t second_name[] = "Different name";
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .name_ok = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_set_device_name(
        901u, 9u, first_name, sizeof(first_name) - 1u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 1u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
    assert(trace.name_calls == 1u);
    assert(trace.name_length == sizeof(first_name) - 1u);
    assert(memcmp(trace.name, first_name, trace.name_length) == 0);

    /* The completed sequence/opcode is a singleton transaction. A retry with
       different metadata must return no new mutation. */
    packet_size = encode_set_device_name(
        901u, 9u, second_name, sizeof(second_name) - 1u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 2u,
                                          &hooks, &trace));
    assert(trace.name_calls == 1u);
    assert(memcmp(trace.name, first_name, trace.name_length) == 0);

    bool *gates[] = {&trace.receiving, &trace.processing,
                     &trace.raw_hold, &trace.maintenance, &trace.failed};
    for (size_t index = 0u; index < sizeof(gates) / sizeof(gates[0]); ++index) {
        *gates[index] = true;
        packet_size = encode_set_device_name(
            (uint32_t)(902u + index), 9u, second_name,
            sizeof(second_name) - 1u, packet);
        assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                              boundary_identity,
                                              (uint32_t)(3u + index),
                                              &hooks, &trace));
        assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
        *gates[index] = false;
    }

    /* Persist once before Ack; if the Ack transport is backpressured, retry
       must replay the bounded packet without calling the setter again. */
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED;
    packet_size = encode_set_device_name(
        910u, 9u, second_name, sizeof(second_name) - 1u, packet);
    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           boundary_identity, 9u,
                                           &hooks, &trace));
    assert(trace.name_calls == 2u);
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 10u,
                                          &hooks, &trace));
    assert(trace.name_calls == 2u);
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
}

static void test_set_device_name_allows_armed_waiting_but_not_active_capture(void) {
    static const uint8_t name[] = "Armed sensor";
    static const uint8_t replacement[] = "Busy sensor";
    static const uint8_t rx[] = "{";
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .name_ok = true,
    };
    radar_controller_t controller;
    radar_controller_init(&controller, NULL, 0u, false, 0u);
    trace.controller = &controller;

    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];

    /* Production begin/arm enters RECEIVING before any UART data.  That is
       the normal armed/waiting interval and must remain nameable. */
    radar_controller_begin_capture_at(&controller, 100u);
    assert(radar_controller_state(&controller) == RADAR_CONTROLLER_RECEIVING);
    assert(!radar_controller_is_receiving_capture_data(&controller));
    size_t packet_size = encode_set_device_name(
        1001u, 9u, name, sizeof(name) - 1u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 21u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
    assert(trace.name_calls == 1u);

    /* Empty UART notifications are harmless; only the first non-empty chunk
       marks acquisition busy. */
    assert(radar_controller_feed_uart(&controller, NULL, 0u, 110u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(!radar_controller_is_receiving_capture_data(&controller));
    packet_size = encode_set_device_name(
        1002u, 9u, replacement, sizeof(replacement) - 1u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 22u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
    assert(trace.name_calls == 2u);

    assert(radar_controller_feed_uart(&controller, rx, sizeof(rx) - 1u, 120u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(radar_controller_is_receiving_capture_data(&controller));
    packet_size = encode_set_device_name(
        1003u, 9u, name, sizeof(name) - 1u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 23u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
    assert(trace.name_calls == 2u);

    /* The next production capture boundary clears the live UART bit while
       retaining the normal RECEIVING/armed state. */
    radar_controller_begin_capture_at(&controller, 200u);
    assert(!radar_controller_is_receiving_capture_data(&controller));

    /* Existing owner gates remain authoritative around this metadata path. */
    const struct {
        bool *gate;
        uint32_t sequence;
    } gates[] = {
        {&trace.processing, 1004u},
        {&trace.raw_hold, 1005u},
        {&trace.failed, 1006u},
        {&trace.maintenance, 1007u},
    };
    for (size_t index = 0u; index < sizeof(gates) / sizeof(gates[0]); ++index) {
        *gates[index].gate = true;
        packet_size = encode_set_device_name(
            gates[index].sequence, 9u, replacement,
            sizeof(replacement) - 1u, packet);
        assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                              boundary_identity,
                                              24u + (uint32_t)index,
                                              &hooks, &trace));
        assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
        *gates[index].gate = false;
    }
}

static void test_production_boundary_start_ota_and_processing_ack(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_OWNED,
        .prepare_ok = true,
        .quiesced = true,
        .uart_exited = true,
    };
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_maintenance_set(6u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 99u,
                                          &hooks, &trace));
    assert(trace.ota_prepared);
    assert(trace.maintenance);
    assert(trace.published_characteristic == 5u);
    ops_ble_message_view_t status;
    assert(ops_ble_decode(trace.published, trace.published_length, &status) ==
           OPS_BLE_OK);
    assert(status.message_type == OPS_BLE_MSG_OTA_STATUS);
    ops_ble_tlv_view_t status_state;
    assert(ops_ble_find_tlv(&status, 1u, &status_state) == OPS_BLE_OK);
    assert(status_state.value[0] == trace.ota_state);

    trace.delivery = OPS_APP_RUNTIME_DELIVERY_OWNED;
    packet_size = encode_command(7u, 8u, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 100u,
                                          &hooks, &trace));
    assert(trace.publish_calls == 3u);
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
    assert(trace.ota_prepared);
    assert(trace.ota_runs == 1u);
    assert(!ops_app_runtime_poll(&app, 100u, &hooks, &trace));
    assert(trace.ota_runs == 1u);

    ops_app_runtime_t deferred_app;
    ops_app_runtime_init(&deferred_app);
    deferred_app.ota_request = app.ota_request;
    trace.processing = true;
    trace.quiesced = false;
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    packet_size = encode_command(8u, 8u, packet);
    assert(ops_app_runtime_handle_message(&deferred_app, packet, packet_size, 3u,
                                          boundary_identity, 101u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 1u);
    assert(trace.ota_runs == 1u);
    assert(!ops_app_runtime_poll(&deferred_app, 101u, &hooks, &trace));

    trace.processing = false;
    assert(ops_app_runtime_poll(&deferred_app, 102u, &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
    assert(trace.ota_runs == 2u);
    assert(!ops_app_runtime_poll(&deferred_app, 103u, &hooks, &trace));
}

static void test_production_boundary_config_readback_and_failure(void) {
    boundary_trace_t trace = {.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
                               .apply_ok = true,
                               .uart_exited = true};
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(21u, 300u, 55u, 2u,
                                           trace.config.revision, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 200u,
                                          &hooks, &trace));
    assert(trace.config.revision == 2u);
    assert(trace.config.trigger_threshold_tenths_mph == 300u);
    assert_config_ack_literals(&trace, 21u, 0u,
                               (const uint8_t[]){0x02u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x00u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x2cu, 0x01u},
                               (const uint8_t[]){0x37u, 0x00u}, 2u);
    assert(ops_app_runtime_config_readback(&app, &hooks, &trace));
    assert_config_ack_literals(&trace, 21u, 0u,
                               (const uint8_t[]){0x02u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x00u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x2cu, 0x01u},
                               (const uint8_t[]){0x37u, 0x00u}, 2u);

    trace.apply_ok = false;
    packet_size = encode_config_set(22u, 400u, 65u, 3u, trace.config.revision, packet);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 201u,
                                          &hooks, &trace));
    assert(trace.config.revision == 2u);
    assert(trace.config.trigger_threshold_tenths_mph == 300u);
    assert(trace.pending_valid);
    assert_config_ack_literals(&trace, 22u, 3u,
                               (const uint8_t[]){0x02u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x03u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x2cu, 0x01u},
                               (const uint8_t[]){0x37u, 0x00u}, 2u);
}

static void config_transaction_init(config_transaction_trace_t *trace) {
    memset(trace, 0, sizeof(*trace));
    trace->recovery_ok = true;
    trace->read_ok = true;
    trace->uart_running = true;
    trace->stop_ok = true;
    trace->restore_ok = true;
    trace->fail_write_at = SIZE_MAX;
    trace->transport = (radar_controller_transport_t){
        .recover = config_transaction_recover,
        .write = config_transaction_write,
        .wait_until = config_transaction_wait,
        .now_us = config_transaction_now,
        .flush_rx = config_transaction_flush,
        .flush_rx_commit = config_transaction_flush_done,
        .flush_rx_abort = config_transaction_flush_done,
        .context = trace,
    };
    launch_ble_init(&trace->ble, NULL, NULL);
    radar_controller_init(&trace->controller, NULL, 0u, false, 0u);
    assert(radar_controller_boot(&trace->controller, &trace->transport, 0u) ==
           RADAR_CONTROLLER_TRANSPORT_OK);
    radar_controller_set_config_persist(&trace->controller,
                                        config_transaction_persist, trace);
    trace->write_count = 0u;
}

static void assert_transaction_write(const config_transaction_trace_t *trace,
                                     size_t index, const char *expected) {
    size_t length = strlen(expected);
    assert(index < trace->write_count);
    assert(trace->lengths[index] == length);
    assert(memcmp(trace->writes[index], expected, length) == 0);
}

static uint8_t config_transaction_ack_result(
    const config_transaction_trace_t *trace) {
    ops_ble_message_view_t message;
    assert(ops_ble_decode(trace->published, trace->published_length, &message) ==
           OPS_BLE_OK);
    assert(message.message_type == OPS_BLE_MSG_CONFIG_ACK);
    ops_ble_tlv_view_t result;
    assert(ops_ble_find_tlv(&message, 1u, &result) == OPS_BLE_OK);
    return result.value[0];
}

static void assert_config_transaction_ack(const config_transaction_trace_t *trace,
                                          uint32_t sequence, uint8_t result,
                                          uint32_t applied_revision,
                                          uint32_t pending_revision,
                                          uint16_t threshold, uint16_t magnitude,
                                          uint8_t power) {
    ops_ble_message_view_t message;
    assert(ops_ble_decode(trace->published, trace->published_length, &message) ==
           OPS_BLE_OK);
    assert(message.message_type == OPS_BLE_MSG_CONFIG_ACK);
    assert(message.sequence == sequence);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    uint8_t applied[] = {(uint8_t)applied_revision, (uint8_t)(applied_revision >> 8u),
                         (uint8_t)(applied_revision >> 16u), (uint8_t)(applied_revision >> 24u)};
    uint8_t pending[] = {(uint8_t)pending_revision, (uint8_t)(pending_revision >> 8u),
                         (uint8_t)(pending_revision >> 16u), (uint8_t)(pending_revision >> 24u)};
    uint8_t threshold_bytes[] = {(uint8_t)threshold, (uint8_t)(threshold >> 8u)};
    uint8_t magnitude_bytes[] = {(uint8_t)magnitude, (uint8_t)(magnitude >> 8u)};
    uint8_t result_bytes[] = {result};
    uint8_t power_bytes[] = {power};
    assert_field_bytes(&message, 1u, OPS_BLE_WIRE_U8, result_bytes, 1u);
    assert_field_bytes(&message, 2u, OPS_BLE_WIRE_U32, applied, sizeof(applied));
    assert_field_bytes(&message, 3u, OPS_BLE_WIRE_U32, pending, sizeof(pending));
    assert_field_bytes(&message, 4u, OPS_BLE_WIRE_U16, threshold_bytes,
                       sizeof(threshold_bytes));
    assert_field_bytes(&message, 5u, OPS_BLE_WIRE_U16, magnitude_bytes,
                       sizeof(magnitude_bytes));
    assert_field_bytes(&message, 6u, OPS_BLE_WIRE_U8, power_bytes, 1u);
}

static void test_runtime_configset_from_receiving_runs_controller_transaction(void) {
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(41u, 300u, 55u, 2u, 1u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          NULL, 400u, &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert_transaction_write(&trace, 1u, "ST-30\r");
    assert_transaction_write(&trace, 6u, "P2");
    assert_transaction_write(&trace, 11u, "R>30");
    assert_transaction_write(&trace, 18u, "ST-30\r");
    assert_transaction_write(&trace, 19u, "SM55\r");
    radar_controller_snapshot_t snapshot;
    assert(radar_controller_snapshot_read(&trace.controller, &snapshot));
    assert(snapshot.config_revision == 2u);
    assert(snapshot.pending_config_revision == 0u);
    assert(trace.persist_count == 1u);
    assert(!trace.stage_while_uart_running);
    assert(!app.pending_config);
    assert(config_transaction_ack_result(&trace) == 0u);
    assert_config_transaction_ack(&trace, 41u, 0u, 2u, 0u, 300u, 55u, 2u);
}

static void test_runtime_configset_transport_failure_keeps_pending_without_ack_success(void) {
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    trace.fail_write_at = 3u;
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(42u, 301u, 56u, 3u, 1u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          NULL, 401u, &hooks, &trace));
    radar_controller_snapshot_t snapshot;
    assert(radar_controller_snapshot_read(&trace.controller, &snapshot));
    assert(snapshot.config_revision == 1u);
    assert(snapshot.pending_config_revision == 2u);
    assert(trace.persist_count == 0u);
    assert(config_transaction_ack_result(&trace) == 3u);
    assert_config_transaction_ack(&trace, 42u, 3u, 1u, 2u, 500u, 100u, 0u);
}

static void test_runtime_configset_failed_rejects_and_releases_mailbox(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .failed = true,
        .uart_exited = true,
    };
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t config_packet[OPS_BLE_MAX_MESSAGE];
    size_t config_size = encode_config_set(47u, 301u, 56u, 3u,
                                           trace.config.revision, config_packet);

    assert(ops_app_runtime_handle_message(&app, config_packet, config_size, 2u,
                                          boundary_identity, 412u,
                                          &hooks, &trace));
    assert(!app.pending_config);
    assert(!app.deferred_config_stage);
    assert(!app.config_ack_pending);
    assert(!trace.pending_valid);
    assert(!trace.apply_called);
    assert(ack_result(&trace, OPS_BLE_MSG_CONFIG_ACK) ==
           (uint8_t)LAUNCH_CONFIG_ERR_RUNTIME);

    uint8_t command_packet[OPS_BLE_MAX_MESSAGE];
    size_t command_size = encode_command(48u, 1u, command_packet);
    assert(ops_app_runtime_handle_message(&app, command_packet, command_size, 3u,
                                          boundary_identity, 413u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
}

static void test_runtime_configset_processing_to_failed_rejects_deferred_request(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .processing = true,
        .uart_exited = true,
    };
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(49u, 302u, 57u, 4u,
                                           trace.config.revision, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           boundary_identity, 414u,
                                           &hooks, &trace));
    assert(app.pending_config && app.deferred_config_stage);
    trace.processing = false;
    trace.failed = true;
    assert(ops_app_runtime_poll(&app, 415u, &hooks, &trace));
    assert(!app.pending_config);
    assert(!app.deferred_config_stage);
    assert(!app.config_ack_pending);
    assert(!trace.pending_valid);
    assert(!trace.apply_called);
    assert(ack_result(&trace, OPS_BLE_MSG_CONFIG_ACK) ==
           (uint8_t)LAUNCH_CONFIG_ERR_RUNTIME);

    uint8_t command_packet[OPS_BLE_MAX_MESSAGE];
    size_t command_size = encode_command(50u, 1u, command_packet);
    assert(ops_app_runtime_handle_message(&app, command_packet, command_size, 3u,
                                          boundary_identity, 416u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
}

static void test_runtime_failed_config_rejection_ack_backpressure_releases_mailbox(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED,
        .failed = true,
        .uart_exited = true,
    };
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(51u, 303u, 58u, 5u,
                                           trace.config.revision, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           boundary_identity, 417u,
                                           &hooks, &trace));
    assert(!app.pending_config);
    assert(!app.deferred_config_stage);
    assert(app.config_ack_pending);
    assert(!trace.pending_valid);
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 418u,
                                          &hooks, &trace));
    assert(!app.config_ack_pending);
    assert(ack_result(&trace, OPS_BLE_MSG_CONFIG_ACK) ==
           (uint8_t)LAUNCH_CONFIG_ERR_RUNTIME);

    uint8_t command_packet[OPS_BLE_MAX_MESSAGE];
    size_t command_size = encode_command(52u, 1u, command_packet);
    assert(ops_app_runtime_handle_message(&app, command_packet, command_size, 3u,
                                          boundary_identity, 419u,
                                          &hooks, &trace));
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
}

static void test_runtime_configset_during_processing_waits_for_owner_handoff(void) {
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    test_set_controller_state(&trace.controller, RADAR_CONTROLLER_PROCESSING);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(43u, 302u, 57u, 4u, 1u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           NULL, 402u, &hooks, &trace));
    assert(app.pending_config && app.deferred_config_stage);
    assert(trace.quiesce_requested);
    assert(trace.controller.config_owner.pending_valid == false);
    assert(trace.stage_while_uart_running == false);

    /* The controller owner publishes processing, then hands off to the main
       owner at READY/quiesced before the deferred request is staged. */
    test_set_controller_state(&trace.controller, RADAR_CONTROLLER_READY);
    assert(radar_controller_quiesce(&trace.controller, 403u));
    assert(ops_app_runtime_poll(&app, 404u, &hooks, &trace));
    radar_controller_snapshot_t snapshot;
    assert(radar_controller_snapshot_read(&trace.controller, &snapshot));
    assert(snapshot.config_revision == 2u);
    assert(snapshot.pending_config_revision == 0u);
    assert(!app.pending_config);
    assert_config_transaction_ack(&trace, 43u, 0u, 2u, 0u, 302u, 57u, 4u);
}

static void test_runtime_configset_stop_failure_is_retryable_without_staging(void) {
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    trace.stop_ok = false;
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(44u, 303u, 58u, 5u, 1u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           NULL, 405u, &hooks, &trace));
    assert(trace.controller.config_owner.pending_valid == false);
    assert(trace.publish_calls == 0u);
    trace.stop_ok = true;
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          NULL, 406u, &hooks, &trace));
    assert(trace.controller.config_owner.applied.revision == 2u);
    assert_config_transaction_ack(&trace, 44u, 0u, 2u, 0u, 303u, 58u, 5u);
}

static void test_runtime_stop_failure_releases_real_ble_reservation_for_next_config(void) {
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    trace.use_real_ble = true;
    trace.ble.started = true;
    atomic_store_explicit(&trace.ble.connection_handle, 1u, memory_order_release);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(444u, 304u, 59u, 6u, 1u, packet);

    trace.stop_ok = false;
    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           NULL, 420u, &hooks, &trace));
    assert(!trace.ble.indication_reservation_active);
    assert(!trace.ble.indication_active);
    assert(trace.ble.indication_queue_count == 0u);

    trace.stop_ok = true;
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          NULL, 421u, &hooks, &trace));
    assert(!trace.ble.indication_reservation_active);
    assert(trace.ble.indication_active);
    assert(trace.ble.indication_characteristic == 2u);
    assert(launch_ble_indication_complete(&trace.ble, 0));
    assert(!trace.ble.indication_active);
    assert(trace.ble.indication_queue_count == 0u);
}

static void test_runtime_configset_read_failure_cancels_abandoned_reservation(void) {
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    trace.read_ok = false;
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(441u, 303u, 58u, 5u, 1u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           NULL, 405u, &hooks, &trace));
    assert(trace.indication_cancel_calls == 1u);
    assert(!trace.indication_reserved);
}

static void test_runtime_configset_stage_rejection_restores_uart_runtime(void) {
    static const uint8_t next_capture[] = "{\"sample_time\":1}\n";
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(45u, 303u, 58u, 5u, 99u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          NULL, 407u, &hooks, &trace));
    assert(trace.restore_calls == 1u);
    assert(trace.uart_running);
    assert(radar_controller_state(&trace.controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_feed_uart(&trace.controller, next_capture,
                                      sizeof(next_capture) - 1u, 408u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert_config_transaction_ack(&trace, 45u, (uint8_t)LAUNCH_CONFIG_ERR_CONFLICT,
                                  1u, 0u, 500u, 100u, 0u);
}

static void test_deferred_config_stage_rejection_restores_receiving_runtime(void) {
    static const uint8_t next_capture[] = "{\"sample_time\":1}\n";
    config_transaction_trace_t trace;
    config_transaction_init(&trace);
    test_set_controller_state(&trace.controller, RADAR_CONTROLLER_PROCESSING);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = config_transaction_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(46u, 304u, 59u, 6u, 99u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           NULL, 408u, &hooks, &trace));
    test_set_controller_state(&trace.controller, RADAR_CONTROLLER_READY);
    assert(radar_controller_quiesce(&trace.controller, 409u));
    assert(ops_app_runtime_poll(&app, 410u, &hooks, &trace));
    assert(trace.restore_calls == 1u);
    assert(trace.uart_running);
    assert(radar_controller_state(&trace.controller) == RADAR_CONTROLLER_RECEIVING);
    assert(radar_controller_feed_uart(&trace.controller, next_capture,
                                      sizeof(next_capture) - 1u, 411u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert_config_transaction_ack(&trace, 46u, (uint8_t)LAUNCH_CONFIG_ERR_CONFLICT,
                                  1u, 0u, 500u, 100u, 0u);
}

static void test_configget_sequence_zero_is_acknowledged(void) {
    boundary_trace_t trace = {.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
                               .apply_ok = true,
                               .uart_exited = true};
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_get(0u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 210u,
                                          &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert_config_ack_literals(&trace, 0u, 0u,
                               (const uint8_t[]){0x01u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x00u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0xf4u, 0x01u},
                               (const uint8_t[]){0x64u, 0x00u}, 0u);
}

static void test_configset_unsafe_boundary_defers_one_final_ack(void) {
    boundary_trace_t trace = {.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
                               .apply_ok = true,
                               .processing = true,
                               .uart_exited = true};
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(31u, 333u, 66u, 4u,
                                           trace.config.revision, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           boundary_identity, 300u,
                                           &hooks, &trace));
    assert(app.pending_config);
    assert(trace.quiesced);
    assert(trace.apply_calls == 0u);
    assert(trace.publish_calls == 0u);

    trace.processing = false;
    assert(ops_app_runtime_poll(&app, 301u, &hooks, &trace));
    assert(trace.apply_calls == 1u);
    assert(trace.publish_calls == 1u);
    assert_config_ack_literals(&trace, 31u, 0u,
                               (const uint8_t[]){0x02u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x00u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x4du, 0x01u},
                               (const uint8_t[]){0x42u, 0x00u}, 4u);
    assert(!app.pending_config);
    assert(!ops_app_runtime_poll(&app, 302u, &hooks, &trace));
    assert(trace.apply_calls == 1u);
    assert(trace.publish_calls == 1u);
}

static void test_configset_final_ack_backpressure_does_not_reapply(void) {
    boundary_trace_t trace = {.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
                               .apply_ok = true,
                               .processing = true,
                               .uart_exited = true};
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_config_set(32u, 334u, 67u, 5u,
                                           trace.config.revision, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           boundary_identity, 310u,
                                           &hooks, &trace));
    trace.processing = false;
    assert(ops_app_runtime_poll(&app, 311u, &hooks, &trace));
    assert(trace.apply_calls == 1u);
    assert(trace.publish_calls == 1u);

    trace.delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED;
    packet_size = encode_config_set(33u, 335u, 68u, 6u,
                                    trace.config.revision, packet);
    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                           boundary_identity, 312u,
                                           &hooks, &trace));
    assert(trace.apply_calls == 2u);
    const unsigned failed_publish_calls = trace.publish_calls;
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_poll(&app, 313u, &hooks, &trace));
    assert(trace.publish_calls == failed_publish_calls + 1u);
    assert(trace.apply_calls == 2u);
    assert_config_ack_literals(&trace, 33u, 0u,
                               (const uint8_t[]){0x03u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x00u, 0x00u, 0x00u, 0x00u},
                               (const uint8_t[]){0x4fu, 0x01u},
                               (const uint8_t[]){0x44u, 0x00u}, 6u);
    assert(!app.pending_config);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 314u,
                                          &hooks, &trace));
    assert(trace.apply_calls == 2u);
}

static void test_handler_failure_is_explicit_and_backpressure_retries_request(void) {
    boundary_trace_t trace = {.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
                               .prepare_ok = false,
                               .uart_exited = true};
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_maintenance_set(41u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 2u,
                                          boundary_identity, 400u,
                                          &hooks, &trace));
    assert(trace.published_characteristic == 2u);
    assert(ack_result(&trace, OPS_BLE_MSG_MAINTENANCE_ACK) != 0u);
    assert(!trace.ota_prepared);

    trace.delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED;
    packet_size = encode_command(42u, 1u, packet);
    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           boundary_identity, 401u,
                                           &hooks, &trace));
    const unsigned attempts = trace.publish_calls;
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 402u,
                                          &hooks, &trace));
    assert(trace.publish_calls == attempts + 1u);
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) != 0u);
}

static void test_restart_ack_acceptance_precedes_successful_action(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .restart_ok = true,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(51u, 4u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 500u,
                                          &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert(trace.restart_calls == 0u);
    assert(trace.remember_calls == 0u);
    assert(app.post_ack_action.pending);
    assert(app.post_ack_action.ack_accepted);
    assert(app.post_ack_action.message_type == OPS_BLE_MSG_COMMAND);
    assert(app.post_ack_action.sequence == 51u);
    assert(app.post_ack_action.opcode == 4u);
    assert(app.post_ack_action.kind == OPS_APP_RUNTIME_POST_ACK_RESTART_DEVICE);
    assert(app.post_ack_action.identity_valid);
    assert(memcmp(app.post_ack_action.identity, boundary_identity,
                  sizeof(boundary_identity)) == 0);
    assert(ops_app_runtime_poll(&app, 501u, &hooks, &trace));
    assert(trace.restart_calls == 1u);
    assert(trace.remember_calls == 1u);
    assert(!ops_app_runtime_poll(&app, 502u, &hooks, &trace));
}

static void test_failed_reinitialize_prepares_after_stop_and_is_idempotent(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .failed = true,
        .reinitialize_ok = true,
        .restart_ok = true,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(58u, 3u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 560u,
                                          &hooks, &trace));
    assert(trace.reinitialize_calls == 1u);
    assert(trace.restart_runtime_calls == 1u);
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 0u);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 561u,
                                          &hooks, &trace));
    assert(trace.reinitialize_calls == 1u);
    assert(trace.restart_runtime_calls == 1u);
}

static void test_failed_reinitialize_failure_is_terminal_command_result(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .failed = true,
        .reinitialize_ok = true,
        .restart_ok = false,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(59u, 3u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 562u,
                                          &hooks, &trace));
    assert(trace.reinitialize_calls == 1u);
    assert(trace.restart_runtime_calls == 1u);
    assert(ack_result(&trace, OPS_BLE_MSG_COMMAND_ACK) == 3u);
}

static void test_restart_ack_rejection_retains_ack_and_action(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED,
        .restart_ok = true,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(52u, 4u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           boundary_identity, 510u,
                                           &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert(trace.restart_calls == 0u);
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_poll(&app, 511u, &hooks, &trace));
    assert(trace.publish_calls == 2u);
    assert(trace.restart_calls == 1u);
    assert(trace.remember_calls == 1u);
    assert(!ops_app_runtime_poll(&app, 512u, &hooks, &trace));
}

static void test_restart_transient_failures_retry_until_accepted(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .restart_ok = false,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(53u, 4u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 520u,
                                          &hooks, &trace));
    assert(!ops_app_runtime_poll(&app, 521u, &hooks, &trace));
    assert(!ops_app_runtime_poll(&app, 522u, &hooks, &trace));
    assert(trace.restart_calls == 2u);
    assert(trace.remember_calls == 0u);
    trace.restart_ok = true;
    assert(ops_app_runtime_poll(&app, 523u, &hooks, &trace));
    assert(trace.restart_calls == 3u);
    assert(trace.remember_calls == 1u);
    assert(!ops_app_runtime_poll(&app, 524u, &hooks, &trace));
}

static void test_matching_restart_duplicate_does_not_requeue_or_restart(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .restart_ok = false,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(54u, 4u, packet);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 530u,
                                          &hooks, &trace));
    assert(!ops_app_runtime_poll(&app, 531u, &hooks, &trace));
    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           boundary_identity, 532u,
                                           &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert(trace.restart_calls == 1u);
    trace.restart_ok = true;
    assert(ops_app_runtime_poll(&app, 533u, &hooks, &trace));
    assert(trace.restart_calls == 2u);
    assert(trace.remember_calls == 1u);
}

static void test_different_request_backpressured_until_restart_ownership(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .restart_ok = false,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t restart_packet[OPS_BLE_MAX_MESSAGE];
    uint8_t other_packet[OPS_BLE_MAX_MESSAGE];
    size_t restart_size = encode_command(55u, 4u, restart_packet);
    size_t other_size = encode_command(56u, 1u, other_packet);

    assert(ops_app_runtime_handle_message(&app, restart_packet, restart_size, 3u,
                                          boundary_identity, 540u,
                                          &hooks, &trace));
    assert(!ops_app_runtime_poll(&app, 541u, &hooks, &trace));
    assert(!ops_app_runtime_handle_message(&app, other_packet, other_size, 3u,
                                           boundary_identity, 542u,
                                           &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert(trace.restart_calls == 1u);
    trace.restart_ok = true;
    assert(ops_app_runtime_poll(&app, 543u, &hooks, &trace));
    assert(ops_app_runtime_handle_message(&app, other_packet, other_size, 3u,
                                          boundary_identity, 544u,
                                          &hooks, &trace));
    assert(trace.publish_calls == 2u);
    assert(trace.restart_calls == 2u);
}

static void test_restart_has_one_ack_and_one_successful_ownership(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED,
        .restart_ok = false,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(57u, 4u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           boundary_identity, 550u,
                                           &hooks, &trace));
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_poll(&app, 551u, &hooks, &trace));
    assert(trace.restart_calls == 1u);
    assert(trace.publish_calls == 2u);
    trace.restart_ok = true;
    assert(ops_app_runtime_poll(&app, 552u, &hooks, &trace));
    assert(trace.restart_calls == 2u);
    assert(trace.publish_calls == 2u);
    assert(trace.remember_calls == 1u);
    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 553u,
                                          &hooks, &trace));
    assert(trace.publish_calls == 2u);
    assert(trace.restart_calls == 2u);
    assert(trace.remember_calls == 1u);
}

static void test_pending_restart_ack_is_exclusive_over_ready_config_work(void) {
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
        .processing = true,
        .apply_ok = true,
        .restart_ok = true,
        .uart_exited = true,
    };
    launch_config_defaults(&trace.config);
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t config_packet[OPS_BLE_MAX_MESSAGE];
    uint8_t restart_packet[OPS_BLE_MAX_MESSAGE];
    size_t config_size = encode_config_set(58u, 301u, 56u, 3u,
                                           trace.config.revision,
                                           config_packet);
    size_t restart_size = encode_command(59u, 4u, restart_packet);

    assert(!ops_app_runtime_handle_message(&app, config_packet, config_size, 2u,
                                           boundary_identity, 560u,
                                           &hooks, &trace));
    assert(app.pending_config);
    assert(trace.apply_calls == 0u);

    trace.delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED;
    assert(!ops_app_runtime_handle_message(&app, restart_packet, restart_size, 3u,
                                           boundary_identity, 561u,
                                           &hooks, &trace));
    assert(app.pending_ack_kind != 0u);
    assert(app.pending_ack_message_type == OPS_BLE_MSG_COMMAND);
    assert(app.pending_ack_sequence == 59u);
    assert(app.pending_ack_opcode == 4u);
    assert(app.pending_ack_identity_valid);
    uint8_t original_ack[OPS_BLE_MAX_MESSAGE];
    const size_t original_ack_length = app.pending_ack_length;
    memcpy(original_ack, app.pending_ack, original_ack_length);

    trace.processing = false;
    assert(!ops_app_runtime_poll(&app, 562u, &hooks, &trace));
    assert(trace.apply_calls == 0u);
    assert(app.pending_ack_kind != 0u);
    assert(app.pending_ack_message_type == OPS_BLE_MSG_COMMAND);
    assert(app.pending_ack_sequence == 59u);
    assert(app.pending_ack_opcode == 4u);
    assert(app.pending_ack_length == original_ack_length);
    assert(memcmp(app.pending_ack, original_ack, original_ack_length) == 0);
    assert(app.post_ack_action.pending);
    assert(!app.post_ack_action.ack_accepted);

    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(ops_app_runtime_poll(&app, 563u, &hooks, &trace));
    assert(trace.restart_calls == 1u);
    assert(trace.remember_calls == 1u);
    assert(trace.apply_calls == 1u);
    assert(!app.post_ack_action.pending);
    assert(!app.pending_config);
}

static void test_pending_restart_ack_requires_original_peer_identity(void) {
    static const uint8_t other_identity[OPS_APP_RUNTIME_IDENTITY_SIZE] =
        {6u, 5u, 4u, 3u, 2u, 1u};
    boundary_trace_t trace = {
        .delivery = OPS_APP_RUNTIME_DELIVERY_REJECTED,
        .restart_ok = true,
        .uart_exited = true,
    };
    ops_app_runtime_t app;
    ops_app_runtime_init(&app);
    ops_app_runtime_hooks_t hooks = boundary_hooks();
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = encode_command(60u, 4u, packet);

    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           boundary_identity, 570u,
                                           &hooks, &trace));
    trace.delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    assert(!ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                           other_identity, 571u,
                                           &hooks, &trace));
    assert(trace.publish_calls == 1u);
    assert(trace.restart_calls == 0u);
    assert(trace.remember_calls == 0u);
    assert(app.pending_ack_kind != 0u);
    assert(!app.post_ack_action.ack_accepted);

    assert(ops_app_runtime_handle_message(&app, packet, packet_size, 3u,
                                          boundary_identity, 572u,
                                          &hooks, &trace));
    assert(trace.publish_calls == 2u);
    assert(trace.restart_calls == 0u);
    assert(trace.remember_calls == 0u);
    assert(ops_app_runtime_poll(&app, 573u, &hooks, &trace));
    assert(trace.restart_calls == 1u);
    assert(trace.remember_calls == 1u);
}

typedef struct { unsigned calls; } run_trace_t;

static bool run_ota(void *context) {
    run_trace_t *trace = context;
    trace->calls++;
    return true;
}

static void fill_ack_fifo(launch_ble_t *ble) {
    static const uint8_t ack[] = {0xa1u};
    assert(launch_ble_publish(ble, 2u, ack, sizeof(ack)));
    for (unsigned index = 0u; index < LAUNCH_BLE_INDICATION_QUEUE_DEPTH; ++index)
        assert(launch_ble_publish(ble, 2u, ack, sizeof(ack)));
}

static void test_start_ota_normal_and_processing_backpressure(void) {
    ops_runtime_coordinator_t coordinator;
    run_trace_t trace = {0};
    ops_runtime_coordinator_init(&coordinator);
    assert(ops_runtime_coordinator_start_ota_request(&coordinator));
    assert(!ops_runtime_coordinator_start_ota_poll(&coordinator, true, true,
                                                    run_ota, &trace));
    assert(ops_runtime_coordinator_start_ota_ack_accepted(&coordinator));
    assert(ops_runtime_coordinator_start_ota_poll(&coordinator, true, true,
                                                   run_ota, &trace));
    assert(trace.calls == 1u);

    ops_runtime_coordinator_t deferred;
    ops_runtime_coordinator_init(&deferred);
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    fill_ack_fifo(&ble);
    assert(!launch_ble_publish(&ble, 2u, (const uint8_t[]){0x55u}, 1u));
    assert(ops_runtime_coordinator_start_ota_request(&deferred));
    assert(!ops_runtime_coordinator_start_ota_poll(&deferred, true, true,
                                                    run_ota, &trace));
    assert(trace.calls == 1u);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(launch_ble_publish(&ble, 2u, (const uint8_t[]){0x55u}, 1u));
    assert(ops_runtime_coordinator_start_ota_ack_accepted(&deferred));
    assert(!ops_runtime_coordinator_start_ota_poll(&deferred, false, true,
                                                    run_ota, &trace));
    assert(ops_runtime_coordinator_start_ota_poll(&deferred, true, true,
                                                   run_ota, &trace));
    assert(trace.calls == 2u);
    assert(!ops_runtime_coordinator_start_ota_poll(&deferred, true, true,
                                                    run_ota, &trace));
}

static void test_configset_reservation_apply_and_exact_readback(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    fill_ack_fifo(&ble);
    launch_config_owner_t owner;
    assert(launch_config_owner_load(&owner, NULL, 0u, false, 0u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);
    launch_config_patch_t patch = {
        .trigger_magnitude = true,
        .trigger_magnitude_value = 55u,
    };
    uint32_t base = owner.applied.revision;
    assert(!launch_ble_indication_reserve(&ble, 2u));
    assert(!owner.pending_valid);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(launch_ble_indication_reserve(&ble, 2u));
    assert(launch_config_stage(&owner, &patch, base) == LAUNCH_CONFIG_OK);
    ops_runtime_coordinator_t coordinator;
    ops_runtime_coordinator_init(&coordinator);
    assert(ops_runtime_coordinator_config_ack_begin(&coordinator, 7u, base, 0u));
    launch_config_t committed;
    assert(launch_config_apply_pending(&owner, true, &committed) == LAUNCH_CONFIG_OK);
    uint8_t result = 0xffu;
    assert(ops_runtime_coordinator_config_ack_finalize(
        &coordinator, true, true, committed.revision, 0u, &result));
    assert(result == 0u && committed.revision == base + 1u);
    assert(launch_ble_publish_reserved(&ble, 2u, (const uint8_t[]){0u}, 1u));

    assert(ops_runtime_coordinator_config_ack_begin(&coordinator, 8u,
                                                    committed.revision, 0u));
    assert(ops_runtime_coordinator_config_ack_finalize(
        &coordinator, true, false, committed.revision, committed.revision + 1u,
        &result));
    assert(result != 0u);
    assert(ops_runtime_coordinator_config_ack_begin(&coordinator, 9u,
                                                    committed.revision, 0u));
    assert(ops_runtime_coordinator_config_ack_finalize(
        &coordinator, true, true, committed.revision, 0u, &result));
    assert(result != 0u);
}

typedef struct {
    bool wifi;
    bool selected;
    bool valid;
    unsigned persisted;
    uint8_t persisted_state;
    uint8_t persisted_reason;
} ota_trace_t;

static bool app_ota_wifi(void *context, const ota_adapter_credentials_t *credentials) {
    ota_trace_t *trace = context;
    assert(credentials->ssid[0] != '\0');
    trace->wifi = true;
    return true;
}

static bool app_ota_download(void *context, const ota_policy_t *policy,
                             char *actual, size_t capacity) {
    (void)context;
    assert(policy->url[0] != '\0' && capacity >= 65u);
    for (size_t index = 0u; index < 64u; ++index)
        actual[index] = 'a';
    actual[64] = '\0';
    return true;
}

static bool app_ota_select(void *context) {
    ((ota_trace_t *)context)->selected = true;
    return true;
}

static void app_ota_stop(void *context) {
    ((ota_trace_t *)context)->wifi = false;
}

static bool app_ota_valid(void *context) {
    ((ota_trace_t *)context)->valid = true;
    return true;
}

static bool app_ota_persist(void *context, ota_policy_state_t state,
                            ota_policy_reason_t reason) {
    ota_trace_t *trace = context;
    trace->persisted++;
    trace->persisted_state = (uint8_t)state;
    trace->persisted_reason = (uint8_t)reason;
    return true;
}

static void test_app_health_success_status_roundtrip_and_reentry(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    ota_trace_t trace = {0};
    ota_adapter_ops_t ops = {
        .wifi_start = app_ota_wifi,
        .download_to_pending = app_ota_download,
        .select_pending = app_ota_select,
        .wifi_stop = app_ota_stop,
        .mark_valid = app_ota_valid,
        .persist_terminal = app_ota_persist,
        .context = &trace,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(
        &adapter, &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    const ota_policy_health_gate_t gates[] = {
        OTA_POLICY_HEALTH_CONFIG_MIGRATED, OTA_POLICY_HEALTH_CONTROLLER_INIT,
        OTA_POLICY_HEALTH_UART_RECOVERED, OTA_POLICY_HEALTH_RADAR_READY,
        OTA_POLICY_HEALTH_BLE_HEALTHY, OTA_POLICY_HEALTH_WATCHDOG_HEALTHY,
        OTA_POLICY_HEALTH_NO_FATAL,
    };
    for (size_t index = 0u; index < sizeof(gates) / sizeof(gates[0]); ++index)
        assert(ota_adapter_set_health(&adapter, gates[index], true, 100u));
    assert(ota_adapter_set_health(&adapter, OTA_POLICY_HEALTH_NO_FATAL, true,
                                  100u + OTA_POLICY_SOAK_US));
    assert(trace.valid && trace.persisted == 1u);
    assert(trace.persisted_state == (uint8_t)OTA_POLICY_VALIDATED);
    assert(trace.persisted_reason == (uint8_t)OTA_POLICY_REASON_SUCCESS);
    assert(adapter.policy.mode == OTA_POLICY_NORMAL);
    assert(adapter.policy.state == OTA_POLICY_IDLE);
    assert(ota_adapter_health_supervision_complete(&adapter));
    assert(ota_adapter_prepare_maintenance(
        &adapter, &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
}

int main(void) {
    test_set_device_name_safe_boundaries_and_retry_idempotency();
    test_set_device_name_allows_armed_waiting_but_not_active_capture();
    test_production_boundary_start_ota_and_processing_ack();
    test_production_boundary_config_readback_and_failure();
    test_runtime_configset_from_receiving_runs_controller_transaction();
    test_runtime_configset_transport_failure_keeps_pending_without_ack_success();
    test_runtime_configset_failed_rejects_and_releases_mailbox();
    test_runtime_configset_processing_to_failed_rejects_deferred_request();
    test_runtime_failed_config_rejection_ack_backpressure_releases_mailbox();
    test_runtime_configset_during_processing_waits_for_owner_handoff();
    test_runtime_configset_stop_failure_is_retryable_without_staging();
    test_runtime_stop_failure_releases_real_ble_reservation_for_next_config();
    test_runtime_configset_read_failure_cancels_abandoned_reservation();
    test_runtime_configset_stage_rejection_restores_uart_runtime();
    test_deferred_config_stage_rejection_restores_receiving_runtime();
    test_configget_sequence_zero_is_acknowledged();
    test_configset_unsafe_boundary_defers_one_final_ack();
    test_configset_final_ack_backpressure_does_not_reapply();
    test_handler_failure_is_explicit_and_backpressure_retries_request();
    test_failed_reinitialize_prepares_after_stop_and_is_idempotent();
    test_failed_reinitialize_failure_is_terminal_command_result();
    test_restart_ack_acceptance_precedes_successful_action();
    test_restart_ack_rejection_retains_ack_and_action();
    test_restart_transient_failures_retry_until_accepted();
    test_matching_restart_duplicate_does_not_requeue_or_restart();
    test_different_request_backpressured_until_restart_ownership();
    test_restart_has_one_ack_and_one_successful_ownership();
    test_pending_restart_ack_is_exclusive_over_ready_config_work();
    test_pending_restart_ack_requires_original_peer_identity();
    test_start_ota_normal_and_processing_backpressure();
    test_configset_reservation_apply_and_exact_readback();
    test_app_health_success_status_roundtrip_and_reentry();
    return 0;
}
