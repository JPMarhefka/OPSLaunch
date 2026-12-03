#ifndef OPSLAUNCH_TEST_QUEUE_H
#define OPSLAUNCH_TEST_QUEUE_H

#include "freertos/FreeRTOS.h"

BaseType_t xQueueReceive(QueueHandle_t queue, void *item, TickType_t timeout);
BaseType_t xQueueSend(QueueHandle_t queue, const void *item, TickType_t timeout);
BaseType_t xQueueReset(QueueHandle_t queue);

#endif
