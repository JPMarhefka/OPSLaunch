/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_CAPTURE_LIFECYCLE_H
#define OPS_CAPTURE_LIFECYCLE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "launch_ble.h"
#include "launch_config.h"

typedef struct {
    launch_ble_delivery_t delivery;
    bool active;
} ops_capture_lifecycle_t;

void ops_capture_lifecycle_init(ops_capture_lifecycle_t *lifecycle);
bool ops_capture_lifecycle_begin(ops_capture_lifecycle_t *lifecycle,
                                 launch_ble_t *ble,
                                 const uint8_t *message,
                                 size_t length,
                                 uint64_t now_us);
launch_ble_delivery_state_t ops_capture_lifecycle_poll(
    ops_capture_lifecycle_t *lifecycle, launch_ble_t *ble, uint64_t now_us);
bool ops_capture_lifecycle_pending(const ops_capture_lifecycle_t *lifecycle);

#endif /* OPS_CAPTURE_LIFECYCLE_H */
