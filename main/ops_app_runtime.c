/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_app_runtime.h"

#include "ops_ble_codec.h"

#include <stdio.h>
#include <string.h>

static uint16_t read_u16(const uint8_t *value) {
    return (uint16_t)value[0] | (uint16_t)((uint16_t)value[1] << 8u);
}

static uint32_t read_u32(const uint8_t *value) {
    return (uint32_t)value[0] | ((uint32_t)value[1] << 8u) |
           ((uint32_t)value[2] << 16u) | ((uint32_t)value[3] << 24u);
}

static void write_u32(uint8_t *value, uint32_t number) {
    value[0] = (uint8_t)number;
    value[1] = (uint8_t)(number >> 8u);
    value[2] = (uint8_t)(number >> 16u);
    value[3] = (uint8_t)(number >> 24u);
}

static bool valid_hooks(const ops_app_runtime_hooks_t *hooks) {
    return hooks != NULL && hooks->publish != NULL;
}

enum {
    PENDING_ACK_NONE = 0u,
    PENDING_ACK_COMMAND = 1u,
    PENDING_ACK_CONFIG = 2u,
    PENDING_ACK_MAINTENANCE = 3u,
};

static void mark_completed(ops_app_runtime_t *runtime, uint8_t message_type,
                           uint32_t sequence, uint8_t opcode) {
    runtime->completed_request_valid = true;
    runtime->completed_request_type = message_type;
    runtime->completed_request_sequence = sequence;
    runtime->completed_request_opcode = opcode;
}

static bool completed_matches(const ops_app_runtime_t *runtime,
                              uint8_t message_type, uint32_t sequence,
                              uint8_t opcode) {
    return runtime != NULL && runtime->completed_request_valid &&
           runtime->completed_request_type == message_type &&
           runtime->completed_request_sequence == sequence &&
           runtime->completed_request_opcode == opcode;
}

static void clear_post_ack_action(ops_app_runtime_t *runtime) {
    if (runtime != NULL)
        memset(&runtime->post_ack_action, 0,
               sizeof(runtime->post_ack_action));
}

static ops_app_runtime_delivery_t publish_packet(
    ops_app_runtime_t *runtime, const ops_app_runtime_hooks_t *hooks,
    void *context, uint8_t characteristic, const uint8_t *packet,
    size_t packet_length) {
    if (!valid_hooks(hooks) || packet == NULL || packet_length == 0u ||
        packet_length > sizeof(runtime->pending_ack))
        return OPS_APP_RUNTIME_DELIVERY_REJECTED;
    return hooks->publish(context, characteristic, packet, packet_length);
}

static bool save_pending_ack(ops_app_runtime_t *runtime, uint8_t characteristic,
                             const uint8_t *packet, size_t packet_length,
                             uint8_t kind, uint8_t message_type,
                             uint32_t sequence, uint8_t opcode, uint8_t result,
                             const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE]) {
    if (runtime == NULL || packet == NULL ||
        packet_length > sizeof(runtime->pending_ack) ||
        runtime->pending_ack_kind != PENDING_ACK_NONE)
        return false;
    memcpy(runtime->pending_ack, packet, packet_length);
    runtime->pending_ack_length = packet_length;
    runtime->pending_ack_characteristic = characteristic;
    runtime->pending_ack_kind = kind;
    runtime->pending_ack_message_type = message_type;
    runtime->pending_ack_sequence = sequence;
    runtime->pending_ack_opcode = opcode;
    runtime->pending_ack_result = result;
    runtime->pending_ack_identity_valid = identity != NULL;
    if (identity != NULL)
        memcpy(runtime->pending_ack_identity, identity,
               OPS_APP_RUNTIME_IDENTITY_SIZE);
    return true;
}

static bool encode_command_ack(ops_app_runtime_t *runtime,
                               const ops_app_runtime_hooks_t *hooks,
                               void *context, uint32_t sequence, uint8_t opcode,
                               uint8_t result,
                               const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE]) {
    uint8_t result_value[] = {result};
    uint8_t opcode_value[] = {opcode};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(result_value), result_value},
        {2u, OPS_BLE_WIRE_U8, sizeof(opcode_value), opcode_value},
    };
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_length = 0u;
    if (ops_ble_encode(OPS_BLE_MSG_COMMAND_ACK, 0u, sequence, fields,
                       sizeof(fields) / sizeof(fields[0]), packet,
                       sizeof(packet), &packet_length) != OPS_BLE_OK)
        return false;
    ops_app_runtime_delivery_t delivery = publish_packet(
        runtime, hooks, context, 3u, packet, packet_length);
    if (delivery != OPS_APP_RUNTIME_DELIVERY_REJECTED)
        return true;
    if (!save_pending_ack(runtime, 3u, packet, packet_length,
                          PENDING_ACK_COMMAND, OPS_BLE_MSG_COMMAND,
                          sequence, opcode, result, identity))
        return false;
    return false;
}

static bool read_config(const ops_app_runtime_hooks_t *hooks, void *context,
                        launch_config_t *applied, launch_config_t *pending,
                        bool *pending_valid) {
    return hooks != NULL && hooks->read_config != NULL &&
           hooks->read_config(context, applied, pending, pending_valid);
}

static bool encode_config_ack(ops_app_runtime_t *runtime,
                              const ops_app_runtime_hooks_t *hooks,
                              void *context, uint8_t message_type,
                              uint32_t sequence, uint8_t result) {
    launch_config_t applied;
    launch_config_t pending;
    bool pending_valid = false;
    if (!read_config(hooks, context, &applied, &pending, &pending_valid))
        return false;
    uint8_t result_value[] = {result};
    uint8_t applied_revision[4];
    uint8_t pending_revision[4];
    uint8_t threshold[2];
    uint8_t magnitude[2];
    uint8_t power[] = {applied.fine_power_reduction};
    write_u32(applied_revision, applied.revision);
    write_u32(pending_revision, pending_valid ? pending.revision : 0u);
    threshold[0] = (uint8_t)applied.trigger_threshold_tenths_mph;
    threshold[1] = (uint8_t)(applied.trigger_threshold_tenths_mph >> 8u);
    magnitude[0] = (uint8_t)applied.trigger_magnitude;
    magnitude[1] = (uint8_t)(applied.trigger_magnitude >> 8u);
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(result_value), result_value},
        {2u, OPS_BLE_WIRE_U32, sizeof(applied_revision), applied_revision},
        {3u, OPS_BLE_WIRE_U32, sizeof(pending_revision), pending_revision},
        {4u, OPS_BLE_WIRE_U16, sizeof(threshold), threshold},
        {5u, OPS_BLE_WIRE_U16, sizeof(magnitude), magnitude},
        {6u, OPS_BLE_WIRE_U8, sizeof(power), power},
    };
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_length = 0u;
    if (ops_ble_encode(OPS_BLE_MSG_CONFIG_ACK, 0u, sequence, fields,
                       sizeof(fields) / sizeof(fields[0]), packet,
                       sizeof(packet), &packet_length) != OPS_BLE_OK)
        return false;
    runtime->latest_config_sequence = sequence;
    runtime->latest_config_sequence_valid = true;
    ops_app_runtime_delivery_t delivery = publish_packet(
        runtime, hooks, context, 2u, packet, packet_length);
    if (delivery == OPS_APP_RUNTIME_DELIVERY_REJECTED) {
        if (!save_pending_ack(runtime, 2u, packet, packet_length,
                              PENDING_ACK_CONFIG, message_type,
                              sequence, 0u, result, NULL))
            return false;
        runtime->config_ack_pending = true;
        return false;
    }
    runtime->config_ack_pending = false;
    return true;
}

static bool encode_maintenance_ack(ops_app_runtime_t *runtime,
                                   const ops_app_runtime_hooks_t *hooks,
                                   void *context, uint32_t sequence,
                                   uint8_t result) {
    uint8_t result_value[] = {result};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(result_value), result_value},
    };
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_length = 0u;
    if (ops_ble_encode(OPS_BLE_MSG_MAINTENANCE_ACK, 0u, sequence, fields,
                       sizeof(fields) / sizeof(fields[0]), packet,
                       sizeof(packet), &packet_length) != OPS_BLE_OK)
        return false;
    ops_app_runtime_delivery_t delivery = publish_packet(
        runtime, hooks, context, 2u, packet, packet_length);
    if (delivery != OPS_APP_RUNTIME_DELIVERY_REJECTED)
        return true;
    if (!save_pending_ack(runtime, 2u, packet, packet_length,
                          PENDING_ACK_MAINTENANCE,
                          OPS_BLE_MSG_MAINTENANCE_SET, sequence, 0u, result,
                          NULL))
        return false;
    return false;
}

static void remember_command(const ops_app_runtime_hooks_t *hooks, void *context,
                             const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                             uint32_t sequence, uint8_t opcode, uint8_t result) {
    if (hooks != NULL && hooks->idempotency_remember != NULL && identity != NULL)
        hooks->idempotency_remember(context, identity, sequence, opcode, result);
}

static bool command_ack(ops_app_runtime_t *runtime,
                        const ops_app_runtime_hooks_t *hooks, void *context,
                        const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                        uint32_t sequence, uint8_t opcode, uint8_t result) {
    bool delivered = encode_command_ack(runtime, hooks, context, sequence, opcode,
                                         result, identity);
    if (delivered) {
        remember_command(hooks, context, identity, sequence, opcode, result);
    }
    return delivered;
}

static bool begin_restart_action(ops_app_runtime_t *runtime,
                                 const ops_ble_message_view_t *message,
                                 uint8_t opcode,
                                 const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                                 const ops_app_runtime_hooks_t *hooks,
                                 void *context) {
    if (runtime == NULL || message == NULL || runtime->post_ack_action.pending)
        return false;
    memset(&runtime->post_ack_action, 0, sizeof(runtime->post_ack_action));
    runtime->post_ack_action.pending = true;
    runtime->post_ack_action.message_type = message->message_type;
    runtime->post_ack_action.sequence = message->sequence;
    runtime->post_ack_action.opcode = opcode;
    runtime->post_ack_action.kind = OPS_APP_RUNTIME_POST_ACK_RESTART_DEVICE;
    runtime->post_ack_action.identity_valid = identity != NULL;
    if (identity != NULL)
        memcpy(runtime->post_ack_action.identity, identity,
               OPS_APP_RUNTIME_IDENTITY_SIZE);
    bool delivered = encode_command_ack(runtime, hooks, context, message->sequence,
                                         opcode, 0u, identity);
    if (delivered)
        runtime->post_ack_action.ack_accepted = true;
    return delivered;
}

bool ops_app_runtime_publish_ota_status(ops_app_runtime_t *runtime,
                                        uint32_t sequence,
                                        const ops_app_runtime_hooks_t *hooks,
                                        void *context) {
    if (runtime == NULL || hooks == NULL || hooks->read_ota_status == NULL)
        return false;
    ops_app_runtime_ota_status_t status;
    if (!hooks->read_ota_status(context, &status))
        return false;
    uint8_t state[] = {status.state};
    uint8_t reason[] = {status.reason};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(state), state},
        {2u, OPS_BLE_WIRE_U8, sizeof(reason), reason},
    };
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_length = 0u;
    if (ops_ble_encode(OPS_BLE_MSG_OTA_STATUS, 0u, sequence, fields,
                       sizeof(fields) / sizeof(fields[0]), packet,
                       sizeof(packet), &packet_length) != OPS_BLE_OK)
        return false;
    return publish_packet(runtime, hooks, context, 5u, packet, packet_length) !=
           OPS_APP_RUNTIME_DELIVERY_REJECTED;
}

static bool finalize_config(ops_app_runtime_t *runtime,
                            const ops_app_runtime_hooks_t *hooks,
                            void *context) {
    if (runtime == NULL || !runtime->pending_config ||
        hooks == NULL || hooks->config_safe_boundary == NULL ||
        !hooks->config_safe_boundary(context)) {
        /* Processing owns the capture until its result is published. Queue
           the existing quiesce boundary so the controller task can stop
           before an automatic re-arm; finalize on the next supervisor poll. */
        if (hooks != NULL && hooks->request_quiesce != NULL)
            (void)hooks->request_quiesce(context);
        return false;
    }
    if (!runtime->config_apply_attempted) {
        launch_config_t committed;
        runtime->config_apply_attempted = true;
        runtime->config_apply_succeeded = hooks->apply_config != NULL &&
                                          hooks->apply_config(context, &committed);
    }
    launch_config_t applied_view;
    launch_config_t pending_view;
    bool pending_valid = false;
    if (!read_config(hooks, context, &applied_view, &pending_view, &pending_valid))
        return false;
    uint8_t result = 0u;
    if (!ops_runtime_coordinator_config_ack_finalize(
            &runtime->coordinator, true, runtime->config_apply_succeeded,
            applied_view.revision,
            pending_valid ? pending_view.revision : 0u, &result))
        return false;
    uint32_t sequence = runtime->pending_config_sequence;
    runtime->pending_config = false;
    runtime->config_apply_attempted = false;
    runtime->config_apply_succeeded = false;
    runtime->latest_config_sequence = sequence;
    runtime->latest_config_sequence_valid = true;
    return encode_config_ack(runtime, hooks, context, OPS_BLE_MSG_CONFIG_SET,
                             sequence, result);
}

static bool restore_config_runtime_after_stop(
    const ops_app_runtime_hooks_t *hooks, void *context) {
    return hooks != NULL && hooks->restore_config_runtime != NULL &&
           hooks->restore_config_runtime(context);
}

static void cancel_indication_reservation(const ops_app_runtime_hooks_t *hooks,
                                          void *context, uint8_t characteristic) {
    if (hooks != NULL && hooks->cancel_indication != NULL)
        (void)hooks->cancel_indication(context, characteristic);
}

/* Complete a ConfigSet that arrived at a terminal controller boundary.  The
   request is owned by the coordinator only long enough to produce the normal
   nonzero ConfigAck; no draft is staged or applied.  If indication delivery
   is backpressured encode_config_ack retains only the ACK, so the request
   mailbox is still released and a later command can be accepted. */
static bool reject_failed_config(ops_app_runtime_t *runtime,
                                 const ops_app_runtime_hooks_t *hooks,
                                 void *context, uint32_t sequence,
                                 uint32_t expected_revision) {
    if (runtime == NULL || hooks == NULL || hooks->discard_config == NULL ||
        !hooks->discard_config(context))
        return false;
    uint8_t result = (uint8_t)LAUNCH_CONFIG_ERR_RUNTIME;
    if (!ops_runtime_coordinator_config_ack_begin(
            &runtime->coordinator, sequence, expected_revision, result) ||
        !ops_runtime_coordinator_config_ack_finalize(
            &runtime->coordinator, true, false, 0u, 0u, &result))
        return false;
    runtime->pending_config = false;
    runtime->deferred_config_stage = false;
    memset(&runtime->deferred_config_patch, 0,
           sizeof(runtime->deferred_config_patch));
    runtime->deferred_config_expected_revision = 0u;
    runtime->config_apply_attempted = false;
    runtime->config_apply_succeeded = false;
    runtime->pending_config_sequence = sequence;
    runtime->latest_config_sequence = sequence;
    runtime->latest_config_sequence_valid = true;
    return encode_config_ack(runtime, hooks, context, OPS_BLE_MSG_CONFIG_SET,
                             sequence, result);
}

static bool stage_deferred_config(ops_app_runtime_t *runtime,
                                  const ops_app_runtime_hooks_t *hooks,
                                  void *context) {
    if (runtime == NULL || !runtime->deferred_config_stage ||
        hooks == NULL || hooks->is_processing == NULL ||
        hooks->is_processing(context))
        return false;
    if (hooks->is_failed != NULL && hooks->is_failed(context)) {
        if (hooks->reserve_indication == NULL ||
            !hooks->reserve_indication(context, 2u))
            return false;
        const bool rejected = reject_failed_config(
            runtime, hooks, context, runtime->pending_config_sequence,
            runtime->deferred_config_expected_revision);
        if (!rejected)
            cancel_indication_reservation(hooks, context, 2u);
        return rejected;
    }
    if (hooks->stop_uart_join == NULL || !hooks->stop_uart_join(context)) {
        return false;
    }
    /* stop_uart_join transfers controller ownership to this path. Every exit
       below must hand it back, including indication reservation failure. */
    if (hooks->reserve_indication == NULL ||
        !hooks->reserve_indication(context, 2u)) {
        (void)restore_config_runtime_after_stop(hooks, context);
        return false;
    }
    uint8_t initial_result = 0u;
    bool staged = hooks->stage_config != NULL &&
                  hooks->stage_config(context, &runtime->deferred_config_patch,
                                      runtime->deferred_config_expected_revision);
    if (!staged)
        initial_result = (uint8_t)LAUNCH_CONFIG_ERR_CONFLICT;
    if (!staged)
        (void)restore_config_runtime_after_stop(hooks, context);
    if (!ops_runtime_coordinator_config_ack_begin(
            &runtime->coordinator, runtime->pending_config_sequence,
            runtime->deferred_config_expected_revision, initial_result))
    {
        if (staged && hooks->discard_config != NULL)
            (void)hooks->discard_config(context);
        if (staged)
            (void)restore_config_runtime_after_stop(hooks, context);
        cancel_indication_reservation(hooks, context, 2u);
        return false;
    }
    runtime->deferred_config_stage = false;
    if (initial_result != 0u) {
        uint8_t result = initial_result;
        if (!ops_runtime_coordinator_config_ack_finalize(
                &runtime->coordinator, true, false, 0u, 0u, &result))
        {
            cancel_indication_reservation(hooks, context, 2u);
            return false;
        }
        runtime->pending_config = false;
        runtime->latest_config_sequence = runtime->pending_config_sequence;
        runtime->latest_config_sequence_valid = true;
        const bool delivered = encode_config_ack(
            runtime, hooks, context, OPS_BLE_MSG_CONFIG_SET,
            runtime->pending_config_sequence, result);
        if (!delivered)
            cancel_indication_reservation(hooks, context, 2u);
        return delivered;
    }
    /* A successful stage must only reach apply from a safe boundary. The
       production boundary is receiving here; retain the existing retry
       semantics for alternate hosts while still restoring the stopped UART. */
    if (hooks->config_safe_boundary == NULL ||
        !hooks->config_safe_boundary(context)) {
        if (hooks->discard_config != NULL)
            (void)hooks->discard_config(context);
        (void)restore_config_runtime_after_stop(hooks, context);
        cancel_indication_reservation(hooks, context, 2u);
        return false;
    }
    const bool finalized = finalize_config(runtime, hooks, context);
    if (!finalized)
        cancel_indication_reservation(hooks, context, 2u);
    return finalized;
}

static ops_app_runtime_processing_t handle_config(
    ops_app_runtime_t *runtime, const ops_ble_message_view_t *message,
    const ops_app_runtime_hooks_t *hooks, void *context) {
    if (runtime == NULL || message == NULL || hooks == NULL ||
        hooks->reserve_indication == NULL || hooks->stage_config == NULL ||
        hooks->config_safe_boundary == NULL || hooks->apply_config == NULL ||
        hooks->read_config == NULL)
        return OPS_APP_RUNTIME_RETRY_PENDING;
    ops_ble_tlv_view_t threshold;
    ops_ble_tlv_view_t magnitude;
    ops_ble_tlv_view_t power;
    ops_ble_tlv_view_t revision;
    if (ops_ble_find_tlv(message, 1u, &threshold) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 2u, &magnitude) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 3u, &power) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 4u, &revision) != OPS_BLE_OK)
        return OPS_APP_RUNTIME_CONSUMED;
    launch_config_patch_t patch = {
        .trigger_threshold_tenths_mph = true,
        .trigger_threshold_value = read_u16(threshold.value),
        .trigger_magnitude = true,
        .trigger_magnitude_value = read_u16(magnitude.value),
        .fine_power_reduction = true,
        .fine_power_reduction_value = power.value[0],
    };
    uint32_t expected_revision = read_u32(revision.value);
    if (runtime->pending_config &&
        runtime->pending_config_sequence == message->sequence)
        return OPS_APP_RUNTIME_RETRY_PENDING;
    if (runtime->config_ack_pending &&
        runtime->pending_config_sequence == message->sequence)
        return OPS_APP_RUNTIME_RETRY_PENDING;
    if (completed_matches(runtime, OPS_BLE_MSG_CONFIG_SET, message->sequence, 0u))
        return OPS_APP_RUNTIME_CONSUMED;
    if (hooks->is_failed != NULL && hooks->is_failed(context)) {
        if (!hooks->reserve_indication(context, 2u))
            return OPS_APP_RUNTIME_RETRY_PENDING;
        const bool rejected = reject_failed_config(runtime, hooks, context,
                                                   message->sequence,
                                                   expected_revision);
        if (!rejected)
            cancel_indication_reservation(hooks, context, 2u);
        return rejected ? OPS_APP_RUNTIME_CONSUMED
                        : OPS_APP_RUNTIME_RETRY_PENDING;
    }
    /* Never touch the controller configuration while the UART owner may be
       polling or publishing a capture. A processing request remains queued at
       the BLE boundary; the owner services the requested quiesce after it
       publishes the result, and this message is retried then. */
    if (hooks->is_processing != NULL && hooks->is_processing(context)) {
        runtime->pending_config = true;
        runtime->pending_config_sequence = message->sequence;
        runtime->deferred_config_patch = patch;
        runtime->deferred_config_expected_revision = expected_revision;
        runtime->deferred_config_stage = true;
        if (hooks->request_quiesce != NULL)
            (void)hooks->request_quiesce(context);
        return OPS_APP_RUNTIME_RETRY_PENDING;
    }
    if (!hooks->reserve_indication(context, 2u))
        return OPS_APP_RUNTIME_RETRY_PENDING;
    if (hooks->stop_uart_join == NULL || !hooks->stop_uart_join(context)) {
        cancel_indication_reservation(hooks, context, 2u);
        return OPS_APP_RUNTIME_RETRY_PENDING;
    }
    uint8_t result = 0u;
    bool staged = hooks->stage_config(context, &patch, expected_revision);
    if (!staged) {
        result = (uint8_t)LAUNCH_CONFIG_ERR_CONFLICT;
        (void)restore_config_runtime_after_stop(hooks, context);
    }
    if (!ops_runtime_coordinator_config_ack_begin(
            &runtime->coordinator, message->sequence, expected_revision, result))
    {
        if (staged && hooks->discard_config != NULL)
            (void)hooks->discard_config(context);
        if (staged)
            (void)restore_config_runtime_after_stop(hooks, context);
        cancel_indication_reservation(hooks, context, 2u);
        return OPS_APP_RUNTIME_RETRY_PENDING;
    }
    runtime->pending_config_sequence = message->sequence;
    runtime->pending_config = result == 0u;
    if (runtime->pending_config) {
        if (!hooks->config_safe_boundary(context)) {
            if (hooks->discard_config != NULL)
                (void)hooks->discard_config(context);
            (void)restore_config_runtime_after_stop(hooks, context);
            if (hooks->request_quiesce != NULL)
                (void)hooks->request_quiesce(context);
            cancel_indication_reservation(hooks, context, 2u);
            return OPS_APP_RUNTIME_RETRY_PENDING;
        }
        if (!finalize_config(runtime, hooks, context)) {
            cancel_indication_reservation(hooks, context, 2u);
            return OPS_APP_RUNTIME_RETRY_PENDING;
        }
        mark_completed(runtime, OPS_BLE_MSG_CONFIG_SET, message->sequence, 0u);
        return OPS_APP_RUNTIME_CONSUMED;
    } else {
        uint8_t failure = result;
        if (!ops_runtime_coordinator_config_ack_finalize(
                &runtime->coordinator, true, false, 0u, 0u, &failure))
        {
            cancel_indication_reservation(hooks, context, 2u);
            return OPS_APP_RUNTIME_RETRY_PENDING;
        }
        result = failure;
    }
    if (!encode_config_ack(runtime, hooks, context, OPS_BLE_MSG_CONFIG_SET,
                           message->sequence, result)) {
        cancel_indication_reservation(hooks, context, 2u);
        return OPS_APP_RUNTIME_RETRY_PENDING;
    }
    mark_completed(runtime, OPS_BLE_MSG_CONFIG_SET, message->sequence, 0u);
    return OPS_APP_RUNTIME_CONSUMED;
}

static ops_app_runtime_processing_t handle_maintenance(
    ops_app_runtime_t *runtime, const ops_ble_message_view_t *message,
    const ops_app_runtime_hooks_t *hooks, void *context) {
    if (runtime == NULL || message == NULL || hooks == NULL ||
        hooks->prepare_ota == NULL)
        return OPS_APP_RUNTIME_RETRY_PENDING;
    ops_ble_tlv_view_t ssid;
    ops_ble_tlv_view_t passphrase;
    ops_ble_tlv_view_t url;
    ops_ble_tlv_view_t hash;
    ops_ble_tlv_view_t version;
    if (ops_ble_find_tlv(message, 1u, &ssid) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 2u, &passphrase) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 3u, &url) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 4u, &hash) != OPS_BLE_OK ||
        ops_ble_find_tlv(message, 5u, &version) != OPS_BLE_OK ||
        url.length > OTA_POLICY_MAX_URL || version.length >= OTA_POLICY_MAX_VERSION ||
        hash.length != 32u)
        return OPS_APP_RUNTIME_CONSUMED;
    ops_app_runtime_ota_request_t request = {0};
    if (url.length == 0u || ssid.length >= 33u || passphrase.length >= 64u)
        return OPS_APP_RUNTIME_CONSUMED;
    memcpy(request.ssid, ssid.value, ssid.length);
    request.ssid[ssid.length] = '\0';
    memcpy(request.passphrase, passphrase.value, passphrase.length);
    request.passphrase[passphrase.length] = '\0';
    memcpy(request.url, url.value, url.length);
    request.url[url.length] = '\0';
    memcpy(request.version, version.value, version.length);
    request.version[version.length] = '\0';
    for (size_t index = 0u; index < hash.length; ++index)
        (void)snprintf(request.hash + index * 2u,
                       sizeof(request.hash) - index * 2u, "%02x", hash.value[index]);
    request.valid = hooks->prepare_ota(context, &request);
    if (request.valid)
        runtime->ota_request = request;
    uint8_t result = request.valid ? 0u : 3u;
    if (!encode_maintenance_ack(runtime, hooks, context, message->sequence, result))
        return OPS_APP_RUNTIME_RETRY_PENDING;
    if (result != 0u) {
        mark_completed(runtime, OPS_BLE_MSG_MAINTENANCE_SET, message->sequence, 0u);
        return OPS_APP_RUNTIME_CONSUMED;
    }
    (void)ops_app_runtime_publish_ota_status(runtime, message->sequence, hooks, context);
    mark_completed(runtime, OPS_BLE_MSG_MAINTENANCE_SET, message->sequence, 0u);
    return OPS_APP_RUNTIME_CONSUMED;
}

static bool begin_start_ota(ops_app_runtime_t *runtime, uint32_t sequence,
                            uint8_t opcode, uint64_t now_us,
                            const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                            const ops_app_runtime_hooks_t *hooks, void *context) {
    (void)now_us;
    if (runtime == NULL || hooks == NULL || hooks->is_maintenance == NULL ||
        hooks->is_quiesced == NULL || hooks->stop_uart_join == NULL ||
        hooks->uart_exited == NULL || hooks->run_ota == NULL ||
        !runtime->ota_request.valid || !hooks->is_maintenance(context))
        return command_ack(runtime, hooks, context, identity, sequence, opcode, 3u);
    if (runtime->coordinator.start_ota_action.pending)
        return command_ack(runtime, hooks, context, identity, sequence, opcode, 1u);
    if (hooks->is_processing != NULL && hooks->is_processing(context)) {
        if (hooks->request_quiesce == NULL || !hooks->request_quiesce(context))
            return command_ack(runtime, hooks, context, identity, sequence, opcode, 3u);
        runtime->deferred_start_ota = true;
        runtime->deferred_start_ota_sequence = sequence;
        runtime->deferred_start_ota_opcode = opcode;
        if (identity != NULL) {
            memcpy(runtime->deferred_start_ota_identity, identity,
                   OPS_APP_RUNTIME_IDENTITY_SIZE);
            runtime->deferred_start_ota_identity_valid = true;
        }
        return command_ack(runtime, hooks, context, identity, sequence, opcode, 1u);
    }
    if (!hooks->is_quiesced(context)) {
        if (hooks->request_quiesce == NULL || !hooks->request_quiesce(context) ||
            !hooks->is_quiesced(context))
            return command_ack(runtime, hooks, context, identity, sequence, opcode, 3u);
    }
    if (!hooks->stop_uart_join(context) || !hooks->uart_exited(context))
        return command_ack(runtime, hooks, context, identity, sequence, opcode, 3u);
    if (!ops_runtime_coordinator_start_ota_request(&runtime->coordinator))
        return command_ack(runtime, hooks, context, identity, sequence, opcode, 1u);
    bool delivered = command_ack(runtime, hooks, context, identity, sequence, opcode, 0u);
    if (delivered) {
        (void)ops_runtime_coordinator_start_ota_ack_accepted(&runtime->coordinator);
        (void)ops_runtime_coordinator_start_ota_poll(
            &runtime->coordinator, hooks->is_quiesced(context),
            hooks->uart_exited(context), hooks->run_ota, context);
    }
    return delivered;
}

static bool begin_deferred_command(ops_app_runtime_t *runtime,
                                   const ops_ble_message_view_t *message,
                                   uint8_t opcode,
                                   const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                                   const ops_app_runtime_hooks_t *hooks,
                                   void *context) {
    if (hooks->request_quiesce == NULL || !hooks->request_quiesce(context))
        return command_ack(runtime, hooks, context, identity, message->sequence,
                            opcode, 3u);
    runtime->deferred_command = true;
    runtime->deferred_command_sequence = message->sequence;
    runtime->deferred_command_opcode = opcode;
    if (identity != NULL) {
        memcpy(runtime->deferred_command_identity, identity,
               OPS_APP_RUNTIME_IDENTITY_SIZE);
        runtime->deferred_command_identity_valid = true;
    }
    return command_ack(runtime, hooks, context, identity, message->sequence,
                       opcode, 1u);
}

static bool handle_set_device_name(ops_app_runtime_t *runtime,
                                   const ops_ble_message_view_t *message,
                                   const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                                   const ops_app_runtime_hooks_t *hooks,
                                   void *context) {
    if (runtime == NULL || message == NULL || hooks == NULL ||
        hooks->set_device_name == NULL)
        return command_ack(runtime, hooks, context, identity, message->sequence, 9u, 3u);
    if ((hooks->is_maintenance != NULL && hooks->is_maintenance(context)) ||
        (hooks->is_processing != NULL && hooks->is_processing(context)) ||
        (hooks->is_receiving != NULL && hooks->is_receiving(context)) ||
        (hooks->is_raw_hold != NULL && hooks->is_raw_hold(context)) ||
        (hooks->is_failed != NULL && hooks->is_failed(context)))
        return command_ack(runtime, hooks, context, identity, message->sequence, 9u, 3u);
    ops_ble_tlv_view_t name;
    if (ops_ble_find_tlv(message, 2u, &name) != OPS_BLE_OK ||
        name.wire_type != OPS_BLE_WIRE_UTF8 || name.length == 0u || name.length > 24u ||
        !hooks->set_device_name(context, name.value, name.length))
        return command_ack(runtime, hooks, context, identity, message->sequence, 9u, 3u);
    return command_ack(runtime, hooks, context, identity, message->sequence, 9u, 0u);
}

static bool run_controller_command(ops_app_runtime_t *runtime,
                                   uint32_t sequence, uint8_t opcode,
                                   const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                                   const ops_app_runtime_hooks_t *hooks,
                                   void *context) {
    uint8_t result = 0u;
    switch (opcode) {
    case 1u:
    case 2u:
        result = hooks->rearm != NULL && hooks->rearm(context) ? 0u : 3u;
        break;
    case 3u:
        if (hooks->stop_uart_join == NULL || !hooks->stop_uart_join(context) ||
            hooks->prepare_reinitialize == NULL ||
            !hooks->prepare_reinitialize(context) ||
            hooks->restart_runtime == NULL || !hooks->restart_runtime(context))
            result = 3u;
        break;
    case 5u:
        if (hooks->stop_uart_join == NULL || !hooks->stop_uart_join(context) ||
            hooks->enter_maintenance == NULL || !hooks->enter_maintenance(context))
            result = 3u;
        break;
    case 6u:
        if (hooks->exit_maintenance == NULL || !hooks->exit_maintenance(context) ||
            hooks->restart_runtime == NULL || !hooks->restart_runtime(context))
            result = 3u;
        break;
    case 7u:
        if (hooks->publish_latest_shot != NULL &&
            !hooks->publish_latest_shot(context))
            result = 3u;
        break;
    default:
        result = 3u;
        break;
    }
    bool delivered = command_ack(runtime, hooks, context, identity, sequence,
                                 opcode, result);
    if (opcode == 6u && hooks->read_ota_status != NULL)
        (void)ops_app_runtime_publish_ota_status(runtime, sequence, hooks, context);
    return delivered;
}

static ops_app_runtime_processing_t handle_command(
    ops_app_runtime_t *runtime, const ops_ble_message_view_t *message,
    const ops_app_runtime_hooks_t *hooks, void *context,
    const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE], uint64_t now_us) {
    if (runtime == NULL || message == NULL || hooks == NULL)
        return OPS_APP_RUNTIME_RETRY_PENDING;
    ops_ble_tlv_view_t opcode;
    if (ops_ble_find_tlv(message, 1u, &opcode) != OPS_BLE_OK)
        return OPS_APP_RUNTIME_CONSUMED;
    if (completed_matches(runtime, OPS_BLE_MSG_COMMAND, message->sequence,
                          opcode.value[0]))
        return OPS_APP_RUNTIME_CONSUMED;
    uint8_t cached = 0u;
    if (identity != NULL && hooks->idempotency_find != NULL &&
        hooks->idempotency_find(context, identity, message->sequence,
                                opcode.value[0], &cached)) {
        if (!encode_command_ack(runtime, hooks, context, message->sequence,
                                opcode.value[0], cached, identity))
            return OPS_APP_RUNTIME_RETRY_PENDING;
        mark_completed(runtime, OPS_BLE_MSG_COMMAND, message->sequence,
                       opcode.value[0]);
        return OPS_APP_RUNTIME_CONSUMED;
    }
    if (opcode.value[0] == 8u) {
        if (!begin_start_ota(runtime, message->sequence, opcode.value[0], now_us,
                             identity, hooks, context))
            return OPS_APP_RUNTIME_RETRY_PENDING;
        mark_completed(runtime, OPS_BLE_MSG_COMMAND, message->sequence,
                       opcode.value[0]);
        return OPS_APP_RUNTIME_CONSUMED;
    }
    if ((opcode.value[0] == 3u || opcode.value[0] == 5u) &&
        hooks->is_processing != NULL && hooks->is_processing(context)) {
        if (!begin_deferred_command(runtime, message, opcode.value[0], identity,
                                     hooks, context))
            return OPS_APP_RUNTIME_RETRY_PENDING;
        mark_completed(runtime, OPS_BLE_MSG_COMMAND, message->sequence,
                       opcode.value[0]);
        return OPS_APP_RUNTIME_CONSUMED;
    }
    if (opcode.value[0] == 4u) {
        if (runtime->post_ack_action.pending)
            return OPS_APP_RUNTIME_RETRY_PENDING;
        return begin_restart_action(runtime, message, opcode.value[0], identity,
                                    hooks, context)
                   ? OPS_APP_RUNTIME_CONSUMED
                   : OPS_APP_RUNTIME_RETRY_PENDING;
    }
    if (opcode.value[0] == 9u) {
        bool delivered = handle_set_device_name(runtime, message, identity, hooks, context);
        if (delivered)
            mark_completed(runtime, OPS_BLE_MSG_COMMAND, message->sequence, 9u);
        return delivered ? OPS_APP_RUNTIME_CONSUMED : OPS_APP_RUNTIME_RETRY_PENDING;
    }
    if (!run_controller_command(runtime, message->sequence, opcode.value[0],
                                identity, hooks, context))
        return OPS_APP_RUNTIME_RETRY_PENDING;
    mark_completed(runtime, OPS_BLE_MSG_COMMAND, message->sequence,
                   opcode.value[0]);
    return OPS_APP_RUNTIME_CONSUMED;
}

static bool pending_ack_matches(
    const ops_app_runtime_t *runtime, const ops_ble_message_view_t *message,
    const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE]) {
    if (runtime == NULL || message == NULL || runtime->pending_ack_kind == PENDING_ACK_NONE ||
        runtime->pending_ack_message_type != message->message_type ||
        runtime->pending_ack_sequence != message->sequence)
        return false;
    if (message->message_type == OPS_BLE_MSG_COMMAND) {
        ops_ble_tlv_view_t opcode;
        if (ops_ble_find_tlv(message, 1u, &opcode) != OPS_BLE_OK ||
            opcode.value[0] != runtime->pending_ack_opcode)
            return false;
        if (runtime->pending_ack_identity_valid &&
            (identity == NULL ||
             memcmp(identity, runtime->pending_ack_identity,
                    OPS_APP_RUNTIME_IDENTITY_SIZE) != 0))
            return false;
        return true;
    }
    return true;
}

static bool retry_pending_ack(ops_app_runtime_t *runtime,
                              const ops_app_runtime_hooks_t *hooks,
                              void *context) {
    if (runtime == NULL || runtime->pending_ack_kind == PENDING_ACK_NONE)
        return true;
    ops_app_runtime_delivery_t delivery = publish_packet(
        runtime, hooks, context, runtime->pending_ack_characteristic,
        runtime->pending_ack, runtime->pending_ack_length);
    if (delivery == OPS_APP_RUNTIME_DELIVERY_REJECTED)
        return false;
    uint8_t kind = runtime->pending_ack_kind;
    uint8_t message_type = runtime->pending_ack_message_type;
    uint32_t sequence = runtime->pending_ack_sequence;
    uint8_t opcode = runtime->pending_ack_opcode;
    if (kind == PENDING_ACK_COMMAND && opcode == 4u &&
        runtime->post_ack_action.pending) {
        runtime->post_ack_action.ack_accepted = true;
    } else if (kind == PENDING_ACK_COMMAND && runtime->pending_ack_identity_valid) {
        remember_command(hooks, context, runtime->pending_ack_identity,
                         sequence, opcode, runtime->pending_ack_result);
    }
    runtime->pending_ack_kind = PENDING_ACK_NONE;
    runtime->pending_ack_message_type = 0u;
    runtime->pending_ack_length = 0u;
    runtime->pending_ack_identity_valid = false;
    if (kind == PENDING_ACK_CONFIG)
        runtime->config_ack_pending = false;
    if (!(kind == PENDING_ACK_COMMAND && opcode == 4u))
        mark_completed(runtime, message_type, sequence, opcode);
    if (kind == PENDING_ACK_COMMAND && opcode == 8u)
        (void)ops_runtime_coordinator_start_ota_ack_accepted(&runtime->coordinator);
    return true;
}

static bool poll_post_ack_action(ops_app_runtime_t *runtime,
                                 const ops_app_runtime_hooks_t *hooks,
                                 void *context) {
    if (runtime == NULL || !runtime->post_ack_action.pending ||
        !runtime->post_ack_action.ack_accepted ||
        runtime->post_ack_action.kind != OPS_APP_RUNTIME_POST_ACK_RESTART_DEVICE)
        return false;
    if (hooks == NULL || hooks->restart_device == NULL ||
        !hooks->restart_device(context))
        return false;
    uint8_t message_type = runtime->post_ack_action.message_type;
    uint32_t sequence = runtime->post_ack_action.sequence;
    uint8_t opcode = runtime->post_ack_action.opcode;
    if (runtime->post_ack_action.identity_valid)
        remember_command(hooks, context, runtime->post_ack_action.identity,
                         sequence, opcode, 0u);
    mark_completed(runtime, message_type, sequence, opcode);
    clear_post_ack_action(runtime);
    return true;
}

ops_app_runtime_processing_t ops_app_runtime_handle_message(
    ops_app_runtime_t *runtime, const uint8_t *request, size_t request_length,
    uint8_t characteristic,
    const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE], uint64_t now_us,
    const ops_app_runtime_hooks_t *hooks, void *context) {
    if (runtime == NULL || request == NULL || request_length == 0u ||
        !valid_hooks(hooks))
        return OPS_APP_RUNTIME_RETRY_PENDING;
    ops_ble_message_view_t message;
    if (ops_ble_decode(request, request_length, &message) != OPS_BLE_OK ||
        ops_ble_validate_schema(&message) != OPS_BLE_OK)
        return OPS_APP_RUNTIME_CONSUMED;
    if (runtime->post_ack_action.pending &&
        runtime->pending_ack_kind == PENDING_ACK_NONE)
        return OPS_APP_RUNTIME_RETRY_PENDING;
    if (runtime->pending_ack_kind != PENDING_ACK_NONE) {
        if (!pending_ack_matches(runtime, &message, identity))
            return OPS_APP_RUNTIME_RETRY_PENDING;
        return retry_pending_ack(runtime, hooks, context)
                   ? OPS_APP_RUNTIME_CONSUMED : OPS_APP_RUNTIME_RETRY_PENDING;
    }
    switch (message.message_type) {
    case OPS_BLE_MSG_CONFIG_SET:
        if (characteristic != 2u)
            return OPS_APP_RUNTIME_CONSUMED;
        return handle_config(runtime, &message, hooks, context);
    case OPS_BLE_MSG_CONFIG_GET:
        if (characteristic != 2u)
            return OPS_APP_RUNTIME_CONSUMED;
        runtime->latest_config_sequence = message.sequence;
        runtime->latest_config_sequence_valid = true;
        if (!ops_app_runtime_config_readback(runtime, hooks, context))
            return OPS_APP_RUNTIME_RETRY_PENDING;
        mark_completed(runtime, OPS_BLE_MSG_CONFIG_GET, message.sequence, 0u);
        return OPS_APP_RUNTIME_CONSUMED;
    case OPS_BLE_MSG_MAINTENANCE_SET:
        if (characteristic != 2u)
            return OPS_APP_RUNTIME_CONSUMED;
        return handle_maintenance(runtime, &message, hooks, context);
    case OPS_BLE_MSG_COMMAND:
        if (characteristic != 3u)
            return OPS_APP_RUNTIME_CONSUMED;
        return handle_command(runtime, &message, hooks, context, identity, now_us);
    default:
        return OPS_APP_RUNTIME_CONSUMED;
    }
}

bool ops_app_runtime_config_readback(ops_app_runtime_t *runtime,
                                     const ops_app_runtime_hooks_t *hooks,
                                     void *context) {
    if (runtime == NULL || !runtime->latest_config_sequence_valid)
        return false;
    bool delivered = encode_config_ack(runtime, hooks, context,
                                       OPS_BLE_MSG_CONFIG_GET,
                                       runtime->latest_config_sequence, 0u);
    if (!delivered)
        runtime->pending_ack_message_type = OPS_BLE_MSG_CONFIG_GET;
    return delivered;
}

bool ops_app_runtime_poll(ops_app_runtime_t *runtime, uint64_t now_us,
                          const ops_app_runtime_hooks_t *hooks, void *context) {
    (void)now_us;
    if (runtime == NULL || !valid_hooks(hooks))
        return false;
    bool progress = false;
    if (runtime->pending_ack_kind != PENDING_ACK_NONE) {
        progress = retry_pending_ack(runtime, hooks, context);
        if (runtime->pending_ack_kind != PENDING_ACK_NONE)
            return progress;
    }
    if (runtime->deferred_config_stage) {
        if (stage_deferred_config(runtime, hooks, context)) {
            if (!runtime->pending_config)
                mark_completed(runtime, OPS_BLE_MSG_CONFIG_SET,
                               runtime->pending_config_sequence, 0u);
            progress = true;
        }
        if (runtime->deferred_config_stage || runtime->pending_config)
            return progress;
    }
    if (runtime->deferred_start_ota) {
        if (hooks->is_processing != NULL && hooks->is_processing(context))
            return progress;
        if (hooks->is_quiesced == NULL || !hooks->is_quiesced(context))
            return progress;
        if (hooks->stop_uart_join == NULL || !hooks->stop_uart_join(context) ||
            hooks->uart_exited == NULL || !hooks->uart_exited(context))
            return progress;
        if (!ops_runtime_coordinator_start_ota_request(&runtime->coordinator))
            return progress;
        runtime->deferred_start_ota = false;
        const uint8_t *identity = runtime->deferred_start_ota_identity_valid
                                      ? runtime->deferred_start_ota_identity : NULL;
        bool delivered = command_ack(
            runtime, hooks, context, identity, runtime->deferred_start_ota_sequence,
            runtime->deferred_start_ota_opcode, 0u);
        if (!delivered)
            return progress;
        runtime->deferred_start_ota_identity_valid = false;
        (void)ops_runtime_coordinator_start_ota_ack_accepted(&runtime->coordinator);
        progress = true;
    }
    if (runtime->deferred_command) {
        if (hooks->is_processing != NULL && hooks->is_processing(context))
            return progress;
        if (hooks->is_quiesced == NULL || !hooks->is_quiesced(context))
            return progress;
        const uint8_t *deferred_identity =
            runtime->deferred_command_identity_valid
                ? runtime->deferred_command_identity : NULL;
        runtime->deferred_command = false;
        runtime->deferred_command_identity_valid = false;
        bool delivered = run_controller_command(
            runtime, runtime->deferred_command_sequence,
            runtime->deferred_command_opcode,
            deferred_identity,
            hooks, context);
        if (!delivered)
            return progress;
        progress = true;
    }
    if (runtime->coordinator.start_ota_action.pending &&
        runtime->coordinator.start_ota_action.ack_accepted &&
        hooks->is_quiesced != NULL && hooks->uart_exited != NULL &&
        ops_runtime_coordinator_start_ota_poll(
            &runtime->coordinator, hooks->is_quiesced(context),
            hooks->uart_exited(context), hooks->run_ota, context))
        progress = true;
    if (runtime->pending_config && finalize_config(runtime, hooks, context)) {
        mark_completed(runtime, OPS_BLE_MSG_CONFIG_SET,
                       runtime->latest_config_sequence, 0u);
        progress = true;
    }
    if (poll_post_ack_action(runtime, hooks, context))
        progress = true;
    return progress;
}

void ops_app_runtime_init(ops_app_runtime_t *runtime) {
    if (runtime == NULL)
        return;
    memset(runtime, 0, sizeof(*runtime));
    ops_runtime_coordinator_init(&runtime->coordinator);
}

bool ops_app_runtime_note_startup_diagnostic(
    ops_app_runtime_t *runtime, ops_startup_diagnostic_reason_t reason,
    uint32_t generation) {
    if (runtime == NULL || reason == OPS_STARTUP_DIAGNOSTIC_NONE ||
        generation == 0u)
        return false;
    runtime->startup_diagnostic_pending = true;
    runtime->startup_diagnostic_publish_accepted = false;
    runtime->startup_diagnostic_reason = reason;
    runtime->startup_diagnostic_generation = generation;
    return true;
}

bool ops_app_runtime_startup_diagnostic_pending(
    const ops_app_runtime_t *runtime) {
    return runtime != NULL && runtime->startup_diagnostic_pending;
}

bool ops_app_runtime_publish_startup_diagnostic(
    ops_app_runtime_t *runtime, uint32_t sequence,
    const ops_app_runtime_hooks_t *hooks, void *context) {
    if (runtime == NULL || !runtime->startup_diagnostic_pending)
        return true;
    if (!runtime->startup_diagnostic_publish_accepted) {
        uint8_t payload[] = {(uint8_t)runtime->startup_diagnostic_reason};
        const ops_ble_field_t field = {
            1u, OPS_BLE_WIRE_BYTES, sizeof(payload), payload};
        uint8_t packet[OPS_BLE_MAX_MESSAGE];
        size_t packet_length = 0u;
        if (ops_ble_encode(OPS_BLE_MSG_DIAGNOSTICS, 0u, sequence, &field, 1u,
                           packet, sizeof(packet), &packet_length) != OPS_BLE_OK)
            return false;
        ops_app_runtime_delivery_t delivery = publish_packet(
            runtime, hooks, context, 1u, packet, packet_length);
        if (delivery == OPS_APP_RUNTIME_DELIVERY_REJECTED)
            return false;
        runtime->startup_diagnostic_publish_accepted = true;
    }
    if (hooks == NULL || hooks->compare_clear_startup_diagnostic == NULL)
        return false;
    const ops_startup_diagnostic_identity_t expected = {
        .reason = runtime->startup_diagnostic_reason,
        .generation = runtime->startup_diagnostic_generation,
    };
    ops_startup_diagnostic_identity_t current = {0};
    ops_startup_diagnostic_clear_result_t result =
        hooks->compare_clear_startup_diagnostic(context, &expected, &current);
    if (result == OPS_STARTUP_DIAGNOSTIC_CLEARED) {
        runtime->startup_diagnostic_pending = false;
        runtime->startup_diagnostic_publish_accepted = false;
        runtime->startup_diagnostic_reason = OPS_STARTUP_DIAGNOSTIC_NONE;
        runtime->startup_diagnostic_generation = 0u;
        return true;
    }
    if (result == OPS_STARTUP_DIAGNOSTIC_SUPERSEDED &&
        current.reason != OPS_STARTUP_DIAGNOSTIC_NONE && current.generation != 0u) {
        runtime->startup_diagnostic_reason = current.reason;
        runtime->startup_diagnostic_generation = current.generation;
        runtime->startup_diagnostic_publish_accepted = false;
    }
    return false;
}

void ops_app_runtime_supervisor_init(ops_app_runtime_supervisor_t *supervisor,
                                     bool pending_health) {
    if (supervisor == NULL)
        return;
    memset(supervisor, 0, sizeof(*supervisor));
    supervisor->pending_health = pending_health;
    atomic_init(&supervisor->mailbox_pending, false);
}

bool ops_app_runtime_supervisor_report_fatal(
    ops_app_runtime_supervisor_t *supervisor,
    const ops_app_runtime_fatal_event_t *event) {
    if (supervisor == NULL || event == NULL ||
        event->diagnostic_reason == OPS_STARTUP_DIAGNOSTIC_NONE ||
        event->controller_failure == RADAR_CONTROLLER_FAILURE_NONE ||
        event->failed_gates == 0u ||
        atomic_load_explicit(&supervisor->mailbox_pending, memory_order_acquire))
        return false;
    supervisor->mailbox_event = *event;
    atomic_store_explicit(&supervisor->mailbox_pending, true, memory_order_release);
    return true;
}

bool ops_app_runtime_supervisor_mailbox_pending(
    const ops_app_runtime_supervisor_t *supervisor) {
    return supervisor != NULL &&
           atomic_load_explicit(&supervisor->mailbox_pending, memory_order_acquire);
}

bool ops_app_runtime_supervisor_pump(
    ops_app_runtime_supervisor_t *supervisor,
    const ops_app_runtime_supervisor_hooks_t *hooks,
    void *context) {
    if (supervisor == NULL || hooks == NULL)
        return false;
    if (!supervisor->pending) {
        if (!atomic_load_explicit(&supervisor->mailbox_pending, memory_order_acquire))
            return true;
        supervisor->event = supervisor->mailbox_event;
        supervisor->snapshot_ok = false;
        supervisor->status_owned = false;
        supervisor->uart_joined = false;
        supervisor->health_fed = false;
        supervisor->pending = true;
        supervisor->stage = OPS_APP_RUNTIME_FAILURE_PERSIST_DIAGNOSTIC;
    }
    for (;;) {
        switch (supervisor->stage) {
        case OPS_APP_RUNTIME_FAILURE_PERSIST_DIAGNOSTIC:
            if (hooks->persist_diagnostic == NULL ||
                !hooks->persist_diagnostic(context,
                                           supervisor->event.diagnostic_reason))
                return false;
            supervisor->stage = OPS_APP_RUNTIME_FAILURE_SNAPSHOT;
            break;
        case OPS_APP_RUNTIME_FAILURE_SNAPSHOT:
            supervisor->snapshot_ok = hooks->record_snapshot != NULL &&
                                       hooks->record_snapshot(
                                           context, supervisor->event.controller_failure);
            if (!supervisor->snapshot_ok)
                return false;
            supervisor->stage = OPS_APP_RUNTIME_FAILURE_STATUS;
            break;
        case OPS_APP_RUNTIME_FAILURE_STATUS:
            supervisor->status_owned = !supervisor->event.status_applicable ||
                                       (hooks->publish_failed_status != NULL &&
                                        hooks->publish_failed_status(
                                            context, &supervisor->event));
            if (!supervisor->status_owned)
                return false;
            supervisor->stage = supervisor->event.uart_applicable
                                    ? OPS_APP_RUNTIME_FAILURE_UART_JOIN
                                    : OPS_APP_RUNTIME_FAILURE_HEALTH;
            break;
        case OPS_APP_RUNTIME_FAILURE_UART_JOIN:
            supervisor->uart_joined = hooks->stop_uart_join != NULL &&
                                      hooks->stop_uart_join(context);
            if (!supervisor->uart_joined)
                return false;
            supervisor->stage = OPS_APP_RUNTIME_FAILURE_HEALTH;
            break;
        case OPS_APP_RUNTIME_FAILURE_HEALTH:
            if (!supervisor->health_fed) {
                if (supervisor->pending_health && hooks->feed_health != NULL)
                    hooks->feed_health(context, supervisor->event.failed_gates);
                supervisor->health_fed = true;
            }
            supervisor->stage = OPS_APP_RUNTIME_FAILURE_IDLE;
            supervisor->pending = false;
            atomic_store_explicit(&supervisor->mailbox_pending, false,
                                  memory_order_release);
            return true;
        case OPS_APP_RUNTIME_FAILURE_IDLE:
        default:
            supervisor->pending = false;
            atomic_store_explicit(&supervisor->mailbox_pending, false,
                                  memory_order_release);
            return true;
        }
    }
}
