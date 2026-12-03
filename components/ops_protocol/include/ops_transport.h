/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_TRANSPORT_H
#define OPS_TRANSPORT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* OPS243/XMC launch-monitor wiring. */
#define OPS_UART_PORT_NUMBER 1
#define OPS_UART_TX_GPIO 17
#define OPS_UART_RX_GPIO 16
#define OPS_UART_WAKE_GPIO 26
/* OPS243 shares the ESP32 reset domain; it has no independent reset GPIO. */
#define OPS_UART_RESET_UNAVAILABLE (-1)

/* Fixed IDF RX ring; at 2 Mbaud 8N1 this buffers about 40.96 ms. */
#define OPS_UART_RX_RING_SIZE 8192u
#define OPS_UART_EVENT_QUEUE_LENGTH 20u
#define OPS_UART_DRAIN_TASK_PRIORITY 12u
#define OPS_UART_ATTEMPT_TIMEOUT_MS 1000u
#define OPS_UART_2M_SETTLE_MS 200u
#define OPS_UART_RESET_LOW_MS 1000u
#define OPS_UART_GENTLE_RESET_WAIT_MS 100u

#define OPS_UART_BAUD_2M 2000000u
#define OPS_UART_BAUD_230400 230400u
#define OPS_UART_BAUD_19200 19200u
#define OPS_UART_BAUD_115200 115200u
#define OPS_UART_BAUD_57600 57600u
#define OPS_UART_BAUD_9600 9600u
#define OPS_UART_BAUD_460800 460800u
#define OPS_UART_BAUD_4800 4800u

typedef enum {
    OPS_UART_EVENT_DATA = 0,
    OPS_UART_EVENT_FIFO_OVERFLOW,
    OPS_UART_EVENT_BUFFER_FULL,
    OPS_UART_EVENT_PARITY_ERROR,
    OPS_UART_EVENT_FRAME_ERROR,
    OPS_UART_EVENT_BREAK,
    OPS_UART_EVENT_UNKNOWN,
} ops_uart_event_type_t;

enum {
    OPS_UART_ERROR_FIFO_OVERFLOW = 1u << 0,
    OPS_UART_ERROR_BUFFER_FULL = 1u << 1,
    OPS_UART_ERROR_PARITY = 1u << 2,
    OPS_UART_ERROR_FRAME = 1u << 3,
};

typedef struct {
    ops_uart_event_type_t type;
    size_t size;
    uint32_t error_flags;
} ops_uart_event_t;

/* A bounded startup diagnostic may inspect the adapter event queue while it
 * owns the RX boundary.  DATA is consumed without invoking the normal parser;
 * FAULT is a conservative abort signal for the guarded transaction. */
typedef enum {
    OPS_UART_POLL_NONE = 0,
    OPS_UART_POLL_DATA,
    OPS_UART_POLL_FAULT,
    OPS_UART_POLL_FIFO_OVERFLOW,
    OPS_UART_POLL_BUFFER_FULL,
    OPS_UART_POLL_PARITY_ERROR,
    OPS_UART_POLL_FRAME_ERROR,
    OPS_UART_POLL_BREAK,
} ops_uart_poll_status_t;

/* The launch transport never owns an adapter or allocates on the RX path. */
typedef struct {
    void *context;
    int (*write)(void *context, const uint8_t *data, size_t length);
    bool (*flush_tx)(void *context, uint32_t timeout_ms);
    bool (*set_baud)(void *context, uint32_t baud);
    int (*read)(void *context, uint8_t *data, size_t capacity, uint32_t timeout_ms);
    ops_uart_poll_status_t (*poll_event)(void *context);
    uint32_t (*now_ms)(void *context);
    void (*sleep_ms)(void *context, uint32_t duration_ms);
    bool (*flush_rx)(void *context);
    bool (*resync)(void *context, uint32_t timeout_ms);
    bool (*wake)(void *context, uint32_t timeout_ms);
    bool (*gpio_reset)(void *context, uint32_t timeout_ms);
    bool (*write_with_break)(void *context,
                             const uint8_t *data,
                             size_t length,
                             uint32_t break_bits);
} launch_uart_hal_t;

#endif /* OPS_TRANSPORT_H */
