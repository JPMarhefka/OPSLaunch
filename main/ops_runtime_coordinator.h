/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_RUNTIME_COORDINATOR_H
#define OPSLAUNCH_RUNTIME_COORDINATOR_H

#include <stdbool.h>
#include <stdint.h>

#include "ops_runtime_actions.h"

typedef struct {
    ops_start_ota_action_t start_ota_action;
    ops_config_ack_transaction_t config_ack_transaction;
} ops_runtime_coordinator_t;

void ops_runtime_coordinator_init(ops_runtime_coordinator_t *coordinator);
bool ops_runtime_coordinator_start_ota_request(
    ops_runtime_coordinator_t *coordinator);
bool ops_runtime_coordinator_start_ota_ack_accepted(
    ops_runtime_coordinator_t *coordinator);
bool ops_runtime_coordinator_start_ota_poll(
    ops_runtime_coordinator_t *coordinator, bool controller_quiesced,
    bool uart_task_exited, ops_runtime_action_fn run, void *context);
bool ops_runtime_coordinator_config_ack_begin(
    ops_runtime_coordinator_t *coordinator, uint32_t sequence,
    uint32_t base_revision, uint8_t initial_result);
bool ops_runtime_coordinator_config_ack_finalize(
    ops_runtime_coordinator_t *coordinator, bool safe_boundary,
    bool apply_succeeded, uint32_t applied_revision,
    uint32_t pending_revision, uint8_t *result);

#endif
