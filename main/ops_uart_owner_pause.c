/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_uart_owner_pause.h"

#include <stddef.h>

void ops_uart_owner_pause_init(ops_uart_owner_pause_t *pause) {
    if (pause == NULL)
        return;
    atomic_init(&pause->requested, false);
    atomic_init(&pause->acknowledged, false);
}

void ops_uart_owner_pause_request(ops_uart_owner_pause_t *pause) {
    if (pause == NULL)
        return;
    atomic_store_explicit(&pause->requested, true, memory_order_release);
}

void ops_uart_owner_pause_cancel(ops_uart_owner_pause_t *pause) {
    if (pause == NULL)
        return;
    atomic_store_explicit(&pause->requested, false, memory_order_release);
}

bool ops_uart_owner_pause_is_requested(const ops_uart_owner_pause_t *pause) {
    return pause != NULL &&
           atomic_load_explicit(&pause->requested, memory_order_acquire);
}

bool ops_uart_owner_pause_is_acknowledged(const ops_uart_owner_pause_t *pause) {
    return pause != NULL &&
           atomic_load_explicit(&pause->acknowledged, memory_order_acquire);
}

bool ops_uart_owner_pause_checkpoint(ops_uart_owner_pause_t *pause,
                                     bool runtime_active,
                                     bool stop_requested) {
    if (pause == NULL || !runtime_active || stop_requested ||
        !ops_uart_owner_pause_is_requested(pause))
        return false;
    atomic_store_explicit(&pause->acknowledged, true, memory_order_release);
    return true;
}

void ops_uart_owner_pause_release_ack(ops_uart_owner_pause_t *pause) {
    if (pause == NULL)
        return;
    atomic_store_explicit(&pause->acknowledged, false, memory_order_release);
}
