/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_LAUNCH_STATUS_PREVIEW_H
#define OPSLAUNCH_LAUNCH_STATUS_PREVIEW_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops_algorithms.h"

#define OPS_STATUS_SPEED_PREVIEW_TAG 6u
#define OPS_STATUS_SPEED_PREVIEW_VERSION 1u
#define OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE 40u
#define OPS_STATUS_SPEED_PREVIEW_FLAG_BALL 0x01u
#define OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB 0x02u
#define OPS_STATUS_SPEED_PREVIEW_FLAG_SMASH 0x04u

/* Values selected by the shot processor before spin/launch analysis. This
   fixed-memory handoff is never an accepted result or retained history. */
typedef struct {
    uint32_t sequence;
    uint64_t capture_uptime_us;
    uint8_t present_flags;
    ops_metric_source_t source;
    double ball_speed_mph;
    double club_speed_mph;
    double smash_factor;
} radar_controller_speed_preview_t;

bool launch_status_speed_preview_encode(
    const radar_controller_speed_preview_t *preview,
    uint8_t out[OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE]);

bool launch_status_speed_preview_decode(
    const uint8_t *bytes, size_t length, uint32_t status_sequence,
    radar_controller_speed_preview_t *preview);

#endif /* OPSLAUNCH_LAUNCH_STATUS_PREVIEW_H */
