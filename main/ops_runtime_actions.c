/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_runtime_actions.h"

#include <string.h>

void ops_start_ota_action_init(ops_start_ota_action_t *action) {
    if (action != NULL)
        memset(action, 0, sizeof(*action));
}

bool ops_start_ota_action_request(ops_start_ota_action_t *action) {
    if (action == NULL || action->pending || action->executed)
        return false;
    action->pending = true;
    action->ack_accepted = false;
    return true;
}

bool ops_start_ota_action_ack_accepted(ops_start_ota_action_t *action) {
    if (action == NULL || !action->pending || action->executed)
        return false;
    action->ack_accepted = true;
    return true;
}

bool ops_start_ota_action_poll(ops_start_ota_action_t *action,
                               bool controller_quiesced,
                               bool uart_task_exited,
                               ops_runtime_action_fn run,
                               void *context) {
    if (action == NULL || !action->pending || !action->ack_accepted ||
        action->executed || !controller_quiesced || !uart_task_exited ||
        run == NULL)
        return false;
    action->executed = true;
    action->pending = false;
    (void)run(context);
    return true;
}

void ops_config_ack_transaction_init(ops_config_ack_transaction_t *transaction) {
    if (transaction != NULL)
        memset(transaction, 0, sizeof(*transaction));
}

bool ops_config_ack_transaction_begin(ops_config_ack_transaction_t *transaction,
                                       uint32_t sequence,
                                       uint32_t base_revision,
                                       uint8_t initial_result) {
    if (transaction == NULL || transaction->pending)
        return false;
    transaction->pending = true;
    transaction->sequence = sequence;
    transaction->base_revision = base_revision;
    transaction->initial_result = initial_result;
    return true;
}

bool ops_config_ack_transaction_finalize(ops_config_ack_transaction_t *transaction,
                                          bool safe_boundary,
                                          bool apply_succeeded,
                                          uint32_t applied_revision,
                                          uint32_t pending_revision,
                                          uint8_t *result) {
    if (transaction == NULL || result == NULL || !transaction->pending ||
        !safe_boundary)
        return false;
    if (transaction->initial_result != 0u)
        *result = transaction->initial_result;
    else if (!apply_succeeded)
        *result = 3u;
    else if (transaction->base_revision == UINT32_MAX ||
             applied_revision != transaction->base_revision + 1u ||
             pending_revision != 0u)
        *result = 4u;
    else
        *result = 0u;
    transaction->pending = false;
    return true;
}
