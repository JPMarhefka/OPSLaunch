/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_LAUNCH_SHOT_RESULT_H
#define OPSLAUNCH_LAUNCH_SHOT_RESULT_H

#include <stddef.h>
#include <stdint.h>

#include "radar_controller.h"
#include "ops_ble_codec.h"

#define OPS_SHOT_RESULT_TIMING_TAG 0x22u
#define OPS_SHOT_RESULT_TIMING_WIRE_SIZE 40u

/* Build the immutable ShotResult object shared by the ESP publisher and host
   parity tests.  The five metric records are always present and canonical. */
ops_ble_status_t launch_shot_result_encode(const radar_controller_snapshot_t *snapshot,
                                           uint8_t *out,
                                           size_t capacity,
                                           size_t *out_size);

ops_ble_status_t launch_shot_result_encode_projection(
    const radar_controller_result_projection_t *projection,
    uint8_t *out, size_t capacity, size_t *out_size);

#endif /* OPSLAUNCH_LAUNCH_SHOT_RESULT_H */
