#ifndef OPSLAUNCH_TEST_UART_H
#define OPSLAUNCH_TEST_UART_H

#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"
#include "freertos/queue.h"

typedef int uart_port_t;
typedef enum {
    UART_DATA = 0,
    UART_FIFO_OVF,
    UART_BUFFER_FULL,
    UART_BREAK,
    UART_PARITY_ERR,
    UART_FRAME_ERR,
} uart_event_type_t;
typedef struct {
    uart_event_type_t type;
    size_t size;
} uart_event_t;
typedef enum { UART_DATA_8_BITS = 0 } uart_word_length_t;
typedef enum { UART_PARITY_DISABLE = 0 } uart_parity_t;
typedef enum { UART_STOP_BITS_1 = 0 } uart_stop_bits_t;
typedef enum { UART_HW_FLOWCTRL_DISABLE = 0 } uart_hw_flowcontrol_t;
typedef struct {
    int baud_rate;
    uart_word_length_t data_bits;
    uart_parity_t parity;
    uart_stop_bits_t stop_bits;
    uart_hw_flowcontrol_t flow_ctrl;
} uart_config_t;
typedef struct {
    uint32_t intr_enable_mask;
    uint8_t rxfifo_full_thresh;
    uint8_t rx_timeout_thresh;
} uart_intr_config_t;

#define UART_PIN_NO_CHANGE (-1)
#define UART_INTR_RXFIFO_FULL (1u << 0)
#define UART_INTR_PARITY_ERR (1u << 1)
#define UART_INTR_RXFIFO_OVF (1u << 2)
#define UART_INTR_BRK_DET (1u << 3)
#define UART_INTR_FRAM_ERR (1u << 4)
#define UART_INTR_GLITCH_DET (1u << 5)
#define UART_INTR_RXFIFO_TOUT (1u << 8)

esp_err_t uart_param_config(uart_port_t port, const uart_config_t *config);
esp_err_t uart_set_pin(uart_port_t port, int tx, int rx, int rts, int cts);
esp_err_t uart_driver_install(uart_port_t port, int rx_buffer_size,
                              int tx_buffer_size, int queue_size,
                              QueueHandle_t *event_queue, int intr_alloc_flags);
esp_err_t uart_intr_config(uart_port_t port, const uart_intr_config_t *config);
esp_err_t uart_set_baudrate(uart_port_t port, uint32_t baudrate);
int uart_write_bytes(uart_port_t port, const char *src, size_t size);
int uart_write_bytes_with_break(uart_port_t port, const char *src,
                                size_t size, int break_num);
esp_err_t uart_wait_tx_done(uart_port_t port, TickType_t ticks);
int uart_read_bytes(uart_port_t port, void *buffer, uint32_t length,
                    TickType_t ticks);
esp_err_t uart_flush_input(uart_port_t port);
esp_err_t uart_get_buffered_data_len(uart_port_t port, size_t *size);
esp_err_t uart_driver_delete(uart_port_t port);

#endif
