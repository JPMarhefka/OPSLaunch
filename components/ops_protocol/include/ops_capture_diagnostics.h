/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_CAPTURE_DIAGNOSTICS_H
#define OPS_CAPTURE_DIAGNOSTICS_H

#include <stdbool.h>
#include <stdint.h>

#include "ops_capture.h"

/* These values describe observations made by the diagnostic helper.  They do
   not change ops_capture_t::clipping_known or ops_capture_t::clipped. */
#define OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX 4095u
#define OPS_CAPTURE_DIAGNOSTIC_LOW_EDGE_BAND_8_MAX 8u
#define OPS_CAPTURE_DIAGNOSTIC_LOW_EDGE_BAND_16_MAX 16u
#define OPS_CAPTURE_DIAGNOSTIC_HIGH_EDGE_BAND_8_MIN 4087u
#define OPS_CAPTURE_DIAGNOSTIC_HIGH_EDGE_BAND_16_MIN 4079u
#define OPS_CAPTURE_DIAGNOSTIC_NEAR_TRIGGER_WINDOW_US 15000u

typedef enum {
    OPS_CAPTURE_DIAGNOSTIC_UNKNOWN = 0,
    OPS_CAPTURE_DIAGNOSTIC_VALID,
    OPS_CAPTURE_DIAGNOSTIC_INVALID_ARGUMENT,
    OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT,
    OPS_CAPTURE_DIAGNOSTIC_INVALID_VALUE,
} ops_capture_diagnostic_validity_t;

typedef struct {
    ops_capture_diagnostic_validity_t validity;
    uint16_t observed_count;
    uint16_t minimum;
    uint16_t maximum;
    uint16_t exact_zero_count;
    uint16_t exact_4095_count;
    uint16_t outside_nominal_12bit_count;
    /* Nominal 12-bit edge observations.  These fields describe sample
       populations and equal-value runs; they are not a clipping verdict. */
    uint16_t low_band_0_8_count;
    uint16_t high_band_4087_4095_count;
    uint16_t low_band_0_16_count;
    uint16_t high_band_4079_4095_count;
    uint16_t longest_low_band_0_8_run;
    uint16_t longest_high_band_4087_4095_run;
    uint16_t longest_low_band_0_16_run;
    uint16_t longest_high_band_4079_4095_run;
    uint16_t minimum_observation_count;
    uint16_t maximum_observation_count;
    uint16_t longest_minimum_run;
    uint16_t longest_maximum_run;
} ops_capture_iq_diagnostic_t;

typedef struct {
    ops_capture_diagnostic_validity_t validity;
    uint16_t record_count;
    uint16_t positive_speed_count;
    uint16_t negative_speed_count;
    uint16_t zero_speed_count;
    bool strongest_positive_valid;
    bool strongest_negative_valid;
    float strongest_positive_speed;
    float strongest_positive_magnitude;
    float strongest_negative_speed;
    float strongest_negative_magnitude;
} ops_capture_sz_diagnostic_t;

typedef struct {
    bool near_trigger_valid;
    uint16_t near_trigger_record_count;
    uint16_t near_trigger_records_scanned;
    /* Compact aggregates cover every validated record in the bounded time
       window; no raw record/peak array is retained. */
    uint16_t near_trigger_records_omitted;
    uint32_t near_trigger_first_offset_us;
    uint32_t near_trigger_last_offset_us;
    uint16_t near_trigger_positive_speed_count;
    uint16_t near_trigger_negative_speed_count;
    uint16_t near_trigger_zero_speed_count;
    bool near_trigger_strongest_positive_valid;
    bool near_trigger_strongest_negative_valid;
    float near_trigger_strongest_positive_speed;
    float near_trigger_strongest_positive_magnitude;
    float near_trigger_strongest_negative_speed;
    float near_trigger_strongest_negative_magnitude;
} ops_capture_diagnostic_timing_t;

typedef struct {
    ops_capture_diagnostic_validity_t validity;
    ops_capture_iq_diagnostic_t i;
    ops_capture_iq_diagnostic_t q;
    ops_capture_sz_diagnostic_t sz;
    ops_capture_diagnostic_timing_t timing;
} ops_capture_diagnostic_t;

/* Read only validated immutable capture storage into a fixed-size summary.
   The helper never assigns to capture, never infers clipping, and never
   allocates or copies the raw arrays. */
bool ops_capture_diagnostics_collect(const ops_capture_t *capture,
                                     ops_capture_diagnostic_t *diagnostic);

#endif /* OPS_CAPTURE_DIAGNOSTICS_H */
