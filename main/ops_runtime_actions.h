/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_RUNTIME_ACTIONS_H
#define OPSLAUNCH_RUNTIME_ACTIONS_H

#include <stdbool.h>
#include <stdint.h>

typedef bool (*ops_runtime_action_fn)(void *context);

typedef struct {
    bool pending;
    bool ack_accepted;
    bool executed;
} ops_start_ota_action_t;

void ops_start_ota_action_init(ops_start_ota_action_t *action);
bool ops_start_ota_action_request(ops_start_ota_action_t *action);
bool ops_start_ota_action_ack_accepted(ops_start_ota_action_t *action);
bool ops_start_ota_action_poll(ops_start_ota_action_t *action,
                               bool controller_quiesced,
                               bool uart_task_exited,
                               ops_runtime_action_fn run,
                               void *context);

typedef struct {
    bool pending;
    uint32_t sequence;
    uint32_t base_revision;
    uint8_t initial_result;
} ops_config_ack_transaction_t;

void ops_config_ack_transaction_init(ops_config_ack_transaction_t *transaction);
bool ops_config_ack_transaction_begin(ops_config_ack_transaction_t *transaction,
                                       uint32_t sequence,
                                       uint32_t base_revision,
                                       uint8_t initial_result);
bool ops_config_ack_transaction_finalize(ops_config_ack_transaction_t *transaction,
                                          bool safe_boundary,
                                          bool apply_succeeded,
                                          uint32_t applied_revision,
                                          uint32_t pending_revision,
                                          uint8_t *result);

#endif /* OPSLAUNCH_RUNTIME_ACTIONS_H */
