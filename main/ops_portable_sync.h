/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_PORTABLE_SYNC_H
#define OPSLAUNCH_PORTABLE_SYNC_H

/* This lock is intentionally limited to fixed-size publication/copy
   operations. It must never surround UART, logging, persistence, or model
   work. ESP critical sections are bounded and do not block a task that can be
   preempted while holding the lock. */
#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
/* The standalone host stack probe defines ESP_PLATFORM to exercise the
   target-shaped controller path but intentionally has no ESP-IDF include
   tree. Fall back to pthreads there; an actual IDF build selects portMUX. */
#if defined(__has_include)
#if __has_include("freertos/FreeRTOS.h")
#define OPSLAUNCH_PORTABLE_SYNC_ESP 1
#endif
#else
#define OPSLAUNCH_PORTABLE_SYNC_ESP 1
#endif
#endif

#if defined(OPSLAUNCH_PORTABLE_SYNC_ESP)
#include "freertos/FreeRTOS.h"
#include "freertos/portmacro.h"
typedef struct {
    portMUX_TYPE mux;
} ops_portable_sync_t;
static inline void ops_portable_sync_init(ops_portable_sync_t *sync) {
    if (sync != NULL)
        sync->mux = (portMUX_TYPE)portMUX_INITIALIZER_UNLOCKED;
}
static inline void ops_portable_sync_lock(ops_portable_sync_t *sync) {
    portENTER_CRITICAL(&sync->mux);
}
static inline void ops_portable_sync_unlock(ops_portable_sync_t *sync) {
    portEXIT_CRITICAL(&sync->mux);
}
#else
#include <pthread.h>
typedef struct {
    pthread_mutex_t mutex;
} ops_portable_sync_t;
static inline void ops_portable_sync_init(ops_portable_sync_t *sync) {
    if (sync != NULL)
        (void)pthread_mutex_init(&sync->mutex, NULL);
}
static inline void ops_portable_sync_lock(ops_portable_sync_t *sync) {
    (void)pthread_mutex_lock(&sync->mutex);
}
static inline void ops_portable_sync_unlock(ops_portable_sync_t *sync) {
    (void)pthread_mutex_unlock(&sync->mutex);
}
#endif

#endif /* OPSLAUNCH_PORTABLE_SYNC_H */
