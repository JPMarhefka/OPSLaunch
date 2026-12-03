/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_UART_OWNER_PAUSE_H
#define OPS_UART_OWNER_PAUSE_H

#include <stdbool.h>
#include <stdatomic.h>

/* A small cross-platform handoff state shared by the main task and the sole
 * UART owner.  The owner only acknowledges at a completed loop boundary;
 * callers wait for that acknowledgement before touching the transport. */
typedef struct {
    _Atomic bool requested;
    _Atomic bool acknowledged;
} ops_uart_owner_pause_t;

void ops_uart_owner_pause_init(ops_uart_owner_pause_t *pause);
void ops_uart_owner_pause_request(ops_uart_owner_pause_t *pause);
void ops_uart_owner_pause_cancel(ops_uart_owner_pause_t *pause);
bool ops_uart_owner_pause_is_requested(const ops_uart_owner_pause_t *pause);
bool ops_uart_owner_pause_is_acknowledged(const ops_uart_owner_pause_t *pause);

/* Called once between completed owner turns.  A true result means the caller
 * must skip all queue, RX, parser, and controller work until release. */
bool ops_uart_owner_pause_checkpoint(ops_uart_owner_pause_t *pause,
                                     bool runtime_active,
                                     bool stop_requested);
void ops_uart_owner_pause_release_ack(ops_uart_owner_pause_t *pause);

#endif
