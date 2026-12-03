/* SPDX-License-Identifier: AGPL-3.0-or-later */
#ifndef OPS_RAW_CAPTURE_H
#define OPS_RAW_CAPTURE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "ops_capture.h"

#define OPS_RAW_CAPTURE_HEADER_BYTES 128u
#define OPS_RAW_CAPTURE_RECORD_BYTES 48u
#define OPS_RAW_CAPTURE_MAX_BYTES 31872u
#define OPS_RAW_CAPTURE_CHUNK_BYTES 512u

typedef struct {
    uint32_t sequence;
    uint64_t completed_at_us;
    uint32_t config_revision;
    uint32_t sample_rate_hz;
    uint32_t trigger_offset_us;
    uint8_t launch_evidence_omission;
    uint8_t shot_rejection;
    uint8_t spin_rejection;
    uint16_t ball_record;
    uint8_t ball_peak;
    uint8_t club_peak;
    uint16_t club_record;
    uint16_t ball_bucket_count;
    double ball_speed_mph;
    double club_speed_mph;
    double spin_rpm;
    float spin_confidence;
    uint16_t spin_window_count;
    uint16_t candidate_count;
    uint16_t threshold_tenths_mph;
    uint16_t trigger_magnitude;
    uint8_t power_reduction;
    bool ball_present;
    bool club_present;
    bool spin_present;
    bool impact_transition_present;
} ops_raw_capture_metadata_t;

typedef struct {
    const ops_capture_t *capture;
    uint32_t length;
    uint8_t header[OPS_RAW_CAPTURE_HEADER_BYTES];
} ops_raw_capture_view_t;

bool ops_raw_capture_view_init(ops_raw_capture_view_t *view,
                               const ops_capture_t *capture,
                               const ops_raw_capture_metadata_t *metadata);
bool ops_raw_capture_read(const ops_raw_capture_view_t *view, uint32_t offset,
                          uint8_t *output, size_t length);
uint32_t ops_raw_crc32(const uint8_t *bytes, size_t length);
uint32_t ops_raw_capture_crc32(const ops_raw_capture_view_t *view);

#define OPS_RAW_HOLD_IDLE_US UINT64_C(15000000)
#define OPS_RAW_HOLD_ABSOLUTE_US UINT64_C(300000000)
typedef enum {
    OPS_RAW_HOLD_IDLE = 0, OPS_RAW_HOLD_AVAILABLE = 1, OPS_RAW_HOLD_DOWNLOADING = 2,
    OPS_RAW_HOLD_RELEASED = 3, OPS_RAW_HOLD_ABORTED = 4, OPS_RAW_HOLD_TIMED_OUT = 5
} ops_raw_hold_state_t;
typedef struct {
    bool enabled, active;
    ops_raw_hold_state_t state;
    uint64_t token, last_released_token, started_us, last_progress_us;
    uint32_t crc32;
    ops_raw_capture_view_t view;
} ops_raw_hold_t;
void ops_raw_hold_init(ops_raw_hold_t *hold);
bool ops_raw_hold_set_enabled(ops_raw_hold_t *hold, bool enabled);
bool ops_raw_hold_begin(ops_raw_hold_t *hold, const ops_capture_t *capture,
                        const ops_raw_capture_metadata_t *metadata, uint64_t token, uint64_t now_us);
bool ops_raw_hold_touch(ops_raw_hold_t *hold, uint64_t token, uint64_t now_us);
bool ops_raw_hold_release(ops_raw_hold_t *hold, uint64_t token);
bool ops_raw_hold_expire(ops_raw_hold_t *hold, uint64_t now_us);
#endif
