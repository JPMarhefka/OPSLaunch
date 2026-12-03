/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#include "launch_uart.h"

static uart_config_t captured_uart_config;
static uart_intr_config_t captured_uart_intr_config;
static unsigned int uart_param_config_calls;
static unsigned int uart_intr_config_calls;

SemaphoreHandle_t xSemaphoreCreateMutexStatic(StaticSemaphore_t *storage) {
    return storage;
}

BaseType_t xSemaphoreTake(SemaphoreHandle_t semaphore, TickType_t timeout) {
    (void)semaphore;
    (void)timeout;
    return pdTRUE;
}

BaseType_t xSemaphoreGive(SemaphoreHandle_t semaphore) {
    (void)semaphore;
    return pdTRUE;
}

BaseType_t xQueueReceive(QueueHandle_t queue, void *item, TickType_t timeout) {
    (void)queue;
    (void)item;
    (void)timeout;
    return pdFALSE;
}

BaseType_t xQueueSend(QueueHandle_t queue, const void *item, TickType_t timeout) {
    (void)queue;
    (void)item;
    (void)timeout;
    return pdTRUE;
}

BaseType_t xQueueReset(QueueHandle_t queue) {
    (void)queue;
    return pdTRUE;
}

void vTaskDelay(TickType_t ticks) {
    (void)ticks;
}

esp_err_t gpio_set_level(gpio_num_t gpio_num, unsigned int level) {
    (void)gpio_num;
    (void)level;
    return ESP_OK;
}

esp_err_t gpio_set_direction(gpio_num_t gpio_num, int mode) {
    (void)gpio_num;
    (void)mode;
    return ESP_OK;
}

esp_err_t uart_param_config(uart_port_t port, const uart_config_t *config) {
    (void)port;
    captured_uart_config = *config;
    uart_param_config_calls++;
    return ESP_OK;
}

esp_err_t uart_set_pin(uart_port_t port, int tx, int rx, int rts, int cts) {
    (void)port;
    (void)tx;
    (void)rx;
    (void)rts;
    (void)cts;
    return ESP_OK;
}

esp_err_t uart_driver_install(uart_port_t port, int rx_buffer_size,
                              int tx_buffer_size, int queue_size,
                              QueueHandle_t *event_queue, int intr_alloc_flags) {
    (void)port;
    (void)rx_buffer_size;
    (void)tx_buffer_size;
    (void)queue_size;
    (void)intr_alloc_flags;
    *event_queue = (QueueHandle_t)(uintptr_t)1u;
    return ESP_OK;
}

esp_err_t uart_intr_config(uart_port_t port, const uart_intr_config_t *config) {
    (void)port;
    captured_uart_intr_config = *config;
    uart_intr_config_calls++;
    return ESP_OK;
}

esp_err_t uart_set_baudrate(uart_port_t port, uint32_t baudrate) {
    (void)port;
    (void)baudrate;
    return ESP_OK;
}

int uart_write_bytes(uart_port_t port, const char *src, size_t size) {
    (void)port;
    (void)src;
    return (int)size;
}

int uart_write_bytes_with_break(uart_port_t port, const char *src,
                                size_t size, int break_num) {
    (void)port;
    (void)src;
    (void)break_num;
    return (int)size;
}

esp_err_t uart_wait_tx_done(uart_port_t port, TickType_t ticks) {
    (void)port;
    (void)ticks;
    return ESP_OK;
}

int uart_read_bytes(uart_port_t port, void *buffer, uint32_t length,
                    TickType_t ticks) {
    (void)port;
    (void)buffer;
    (void)length;
    (void)ticks;
    return 0;
}

esp_err_t uart_flush_input(uart_port_t port) {
    (void)port;
    return ESP_OK;
}

esp_err_t uart_get_buffered_data_len(uart_port_t port, size_t *size) {
    (void)port;
    *size = 0u;
    return ESP_OK;
}

esp_err_t uart_driver_delete(uart_port_t port) {
    (void)port;
    return ESP_OK;
}

int64_t esp_timer_get_time(void) {
    return 0;
}

static void test_configure_captures_factory_uart_settings(void) {
    launch_uart_esp_backend_t backend = {0};
    QueueHandle_t event_queue = NULL;

    assert(launch_uart_esp_configure(&backend,
                                     1,
                                     GPIO_NUM_NC,
                                     GPIO_NUM_NC,
                                     &event_queue) == ESP_OK);
    assert(uart_param_config_calls == 1u);
    assert(uart_intr_config_calls == 1u);
    fprintf(stderr, "captured uart_param_config baud=%d\n",
            captured_uart_config.baud_rate);
    assert(captured_uart_config.baud_rate == LAUNCH_UART_BAUD_19200);
    assert((captured_uart_intr_config.intr_enable_mask &
            UART_INTR_RXFIFO_FULL) != 0u);
    assert((captured_uart_intr_config.intr_enable_mask &
            UART_INTR_RXFIFO_TOUT) != 0u);
    assert(captured_uart_intr_config.rxfifo_full_thresh == 64u);
    assert(captured_uart_intr_config.rx_timeout_thresh == 64u);
}

int main(void) {
    test_configure_captures_factory_uart_settings();
    return 0;
}
