/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_MEMORY_BUDGET_H
#define OPS_MEMORY_BUDGET_H

#define OPS_MAIN_TASK_STACK_MIN_BYTES 6144u
#ifndef OPS_UART_DRAIN_TASK_STACK_BYTES
#define OPS_UART_DRAIN_TASK_STACK_BYTES 4096u
#endif
#ifndef OPS_UART_DRAIN_TASK_STACK_MIN_BYTES
#define OPS_UART_DRAIN_TASK_STACK_MIN_BYTES 4096u
#endif
#ifndef OPS_UART_RX_RING_MIN_BYTES
#define OPS_UART_RX_RING_MIN_BYTES 8192u
#endif

#if !defined(CONFIG_ESP_MAIN_TASK_STACK_SIZE) || \
    CONFIG_ESP_MAIN_TASK_STACK_SIZE < OPS_MAIN_TASK_STACK_MIN_BYTES
#error "CONFIG_ESP_MAIN_TASK_STACK_SIZE must be at least 6144 bytes"
#endif

#if OPS_UART_DRAIN_TASK_STACK_BYTES < OPS_UART_DRAIN_TASK_STACK_MIN_BYTES
#error "UART drain task stack must remain at least 4096 bytes"
#endif

#if OPS_UART_RX_RING_MIN_BYTES < 8192u
#error "UART RX ring contract must remain at least 8192 bytes"
#endif

#endif /* OPS_MEMORY_BUDGET_H */
