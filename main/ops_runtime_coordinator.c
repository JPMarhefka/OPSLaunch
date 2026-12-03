/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_runtime_coordinator.h"

#include <string.h>

void ops_runtime_coordinator_init(ops_runtime_coordinator_t *coordinator) {
    if (coordinator == NULL)
        return;
    memset(coordinator, 0, sizeof(*coordinator));
    ops_start_ota_action_init(&coordinator->start_ota_action);
    ops_config_ack_transaction_init(&coordinator->config_ack_transaction);
}

bool ops_runtime_coordinator_start_ota_request(
    ops_runtime_coordinator_t *coordinator) {
    return coordinator != NULL &&
           ops_start_ota_action_request(&coordinator->start_ota_action);
}

bool ops_runtime_coordinator_start_ota_ack_accepted(
    ops_runtime_coordinator_t *coordinator) {
    return coordinator != NULL &&
           ops_start_ota_action_ack_accepted(&coordinator->start_ota_action);
}

bool ops_runtime_coordinator_start_ota_poll(
    ops_runtime_coordinator_t *coordinator, bool controller_quiesced,
    bool uart_task_exited, ops_runtime_action_fn run, void *context) {
    return coordinator != NULL && ops_start_ota_action_poll(
        &coordinator->start_ota_action, controller_quiesced, uart_task_exited,
        run, context);
}

bool ops_runtime_coordinator_config_ack_begin(
    ops_runtime_coordinator_t *coordinator, uint32_t sequence,
    uint32_t base_revision, uint8_t initial_result) {
    return coordinator != NULL && ops_config_ack_transaction_begin(
        &coordinator->config_ack_transaction, sequence, base_revision,
        initial_result);
}

bool ops_runtime_coordinator_config_ack_finalize(
    ops_runtime_coordinator_t *coordinator, bool safe_boundary,
    bool apply_succeeded, uint32_t applied_revision,
    uint32_t pending_revision, uint8_t *result) {
    return coordinator != NULL && ops_config_ack_transaction_finalize(
        &coordinator->config_ack_transaction, safe_boundary, apply_succeeded,
        applied_revision, pending_revision, result);
}
