/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_capture_lifecycle.h"

#include <string.h>

void ops_capture_lifecycle_init(ops_capture_lifecycle_t *lifecycle) {
    if (lifecycle != NULL)
        memset(lifecycle, 0, sizeof(*lifecycle));
}

bool ops_capture_lifecycle_begin(ops_capture_lifecycle_t *lifecycle,
                                 launch_ble_t *ble,
                                 const uint8_t *message,
                                 size_t length,
                                 uint64_t now_us) {
    if (lifecycle == NULL || ble == NULL || lifecycle->active)
        return false;
    if (!launch_ble_delivery_begin(ble, 1u, message, length, now_us,
                                   OPS_BLE_FRAGMENT_TIMEOUT_US,
                                   &lifecycle->delivery))
        return false;
    lifecycle->active = lifecycle->delivery.state == LAUNCH_BLE_DELIVERY_PENDING;
    return true;
}

launch_ble_delivery_state_t ops_capture_lifecycle_poll(
    ops_capture_lifecycle_t *lifecycle, launch_ble_t *ble, uint64_t now_us) {
    if (lifecycle == NULL || ble == NULL)
        return LAUNCH_BLE_DELIVERY_ERROR;
    if (!lifecycle->active)
        return lifecycle->delivery.state;
    launch_ble_delivery_state_t state = launch_ble_delivery_poll(
        ble, &lifecycle->delivery, now_us);
    if (state != LAUNCH_BLE_DELIVERY_PENDING)
        lifecycle->active = false;
    return state;
}

bool ops_capture_lifecycle_pending(const ops_capture_lifecycle_t *lifecycle) {
    return lifecycle != NULL && lifecycle->active;
}
