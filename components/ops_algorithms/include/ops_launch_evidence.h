/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_LAUNCH_EVIDENCE_H
#define OPS_LAUNCH_EVIDENCE_H

#include <stdbool.h>
#include <stdint.h>

#include "ops_capture.h"
#include "ops_algorithms.h"

#define OPS_LAUNCH_EVIDENCE_VERSION 1u
#define OPS_LAUNCH_EVIDENCE_POLICY_VERSION 1u
#define OPS_LAUNCH_EVIDENCE_MAX_POINTS 8u
#define OPS_LAUNCH_EVIDENCE_MIN_POINTS 6u
#define OPS_LAUNCH_EVIDENCE_MAX_POST_IMPACT_US 150000u

typedef enum {
    OPS_LAUNCH_EVIDENCE_REASON_NONE = 0,
    OPS_LAUNCH_EVIDENCE_REASON_NULL_INPUT,
    OPS_LAUNCH_EVIDENCE_REASON_INVALID_CAPTURE,
    OPS_LAUNCH_EVIDENCE_REASON_INVALID_BALL,
    OPS_LAUNCH_EVIDENCE_REASON_INVALID_ANCHOR,
    OPS_LAUNCH_EVIDENCE_REASON_NO_IMPACT_TRANSITION,
    OPS_LAUNCH_EVIDENCE_REASON_KNOWN_CLIPPING,
    OPS_LAUNCH_EVIDENCE_REASON_RECORD_SHAPE,
    OPS_LAUNCH_EVIDENCE_REASON_NONFINITE_RECORD,
    OPS_LAUNCH_EVIDENCE_REASON_OUT_OF_ORDER_RECORD,
    OPS_LAUNCH_EVIDENCE_REASON_NO_ELIGIBLE_PEAK,
    OPS_LAUNCH_EVIDENCE_REASON_AMBIGUOUS_PEAK,
    OPS_LAUNCH_EVIDENCE_REASON_DUPLICATE_TIME,
    OPS_LAUNCH_EVIDENCE_REASON_ANCHOR_DISCONNECTED,
    OPS_LAUNCH_EVIDENCE_REASON_TOO_FEW_POINTS,
    OPS_LAUNCH_EVIDENCE_REASON_NONFINITE_EVIDENCE,
    OPS_LAUNCH_EVIDENCE_REASON_RANGE,
} ops_launch_evidence_reason_t;

typedef struct {
    uint32_t time_offset_us;
    float radial_speed_mph;
    float normalized_weight;
    uint16_t record_index;
    uint8_t peak_index;
    uint8_t reserved;
} ops_launch_evidence_point_t;

/* Immutable, fixed size post impact projection.  The producer writes this
   only after all SZ processing has completed; consumers never retain capture
   arrays or algorithm scratch. */
typedef struct {
    bool usable;
    uint8_t version;
    uint8_t point_count;
    uint8_t association_policy;
    uint8_t clipping_flags;
    uint32_t impact_offset_us;
    uint16_t selected_record_index;
    uint8_t selected_peak_index;
    uint8_t impact_source;
    uint8_t impact_reason;
    uint8_t reserved[3];
    float selected_speed_mph;
    ops_launch_evidence_point_t points[OPS_LAUNCH_EVIDENCE_MAX_POINTS];
    ops_launch_evidence_reason_t omission_reason;
} ops_launch_evidence_t;

_Static_assert(sizeof(ops_launch_evidence_t) <= 192u,
               "launch evidence must remain compact");

bool ops_launch_evidence_build(const ops_capture_t *capture,
                               ops_process_status_t shot_status,
                               const ops_shot_result_t *shot,
                               const ops_shot_diagnostics_t *diagnostics,
                               ops_launch_evidence_t *evidence);

#endif /* OPS_LAUNCH_EVIDENCE_H */
