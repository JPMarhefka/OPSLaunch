#ifndef OPSLAUNCH_TEST_FREERTOS_H
#define OPSLAUNCH_TEST_FREERTOS_H

#include <stddef.h>
#include <stdint.h>

typedef unsigned int TickType_t;
typedef int BaseType_t;
typedef void *QueueHandle_t;
typedef void *SemaphoreHandle_t;
typedef struct { int unused; } StaticSemaphore_t;

#define pdTRUE 1
#define pdFALSE 0
#define pdPASS 1
#define portMAX_DELAY UINT32_MAX
#define portTICK_PERIOD_MS 1u

#endif
