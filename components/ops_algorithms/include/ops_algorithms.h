/* SPDX-License-Identifier: AGPL-3.0-or-later */

/*
 * Direct, fixed-memory SZ adaptation of the attributed OpenFlight rolling
 * buffer ball/club/impact stages.  This component is derived from the
 * supplied OpenFlight snapshot under AGPL-3.0-or-later; the exact source
 * paths, hashes, and adaptation decisions are recorded in
 * docs/shot-pipeline-validation.md.
 */

#ifndef OPS_ALGORITHMS_H
#define OPS_ALGORITHMS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops_capture.h"

#ifdef OPS_DEVICE_IQ_PROCESSOR
#define OPS_ACTIVE_PROCESSOR_PROVENANCE "ops243_iq_device-v1"
#else
#define OPS_ACTIVE_PROCESSOR_PROVENANCE "ops243_sz_coherent-v2"
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define OPS_SZ_MAX_CANDIDATES (OPS_SZ_MAX_RECORDS * OPS_SZ_MAX_PEAKS)
#define OPS_ALGORITHM_SERVICE_INTERVAL (65536u)

/* Frozen OpenFlight-derived SZ constants. */
#define OPS_SZ_CLUB_BRANCH_HISTORY_MS 30.0f
#define OPS_SZ_CLUB_BALL_ONSET_SEARCH_MS 10.0f
#define OPS_SZ_CLUB_BALL_MATCH_MIN_MPH 4.0f
#define OPS_SZ_CLUB_BALL_MATCH_FRACTION 0.06f
#define OPS_SZ_CLUB_PLATEAU_LOOKBACK_MS 18.0f
#define OPS_SZ_CLUB_PLATEAU_GUARD_MS 4.0f
/* Keep both interpolation inputs as C doubles; Python/NumPy uses binary64. */
#define OPS_SZ_CLUB_PLATEAU_QUANTILE 0.70
#define OPS_SZ_CLUB_TERMINAL_QUANTILE 0.50
#define OPS_SZ_CLUB_BALL_CONTAMINATION_RATIO 0.95f
#define OPS_SZ_CLUB_TERMINAL_START_MS (-2.5f)
#define OPS_SZ_CLUB_TERMINAL_END_MS 1.0f
#define OPS_SZ_CLUB_MAX_PLAUSIBLE_SPEED_MPH 150.0f
#define OPS_SZ_CLUB_MIN_RATIO 0.67f
#define OPS_SZ_CLUB_MAX_RATIO 0.85f
#define OPS_SZ_CLUB_BALL_EXCLUSION_MPH 1.0f
#define OPS_SZ_BALL_SPEED_MATCH_TOLERANCE_MPH 3.0f
#define OPS_SZ_BALL_TRACK_MAX_GAP_US 1500u
#define OPS_SZ_BALL_TRACK_MAX_STEP_MPH 4.0f
#define OPS_SZ_BALL_TRACK_RELATIVE_TOLERANCE 0.04f
#define OPS_SZ_BALL_TRACK_MIN_RECORDS 6u
#define OPS_SZ_BALL_TRACK_MIN_SPAN_US 8534u
#define OPS_SZ_BALL_TRACK_MIN_STRENGTH_RATIO 0.05f
#define OPS_SZ_BALL_TRACK_SCORE_MARGIN 0.20f
#define OPS_SZ_BALL_TRACK_MIN_SEPARATION_MPH 5.0f
#define OPS_SZ_BALL_TRACK_MIN_CANDIDATES 12u
#define OPS_SZ_BALL_TRACK_PAIR_MIN_RECORDS 3u
#define OPS_SZ_BALL_TRACK_PAIR_MIN_SPAN_US 2500u
#define OPS_SZ_BALL_TRACK_PAIR_MAX_OVERLAP_US 2000u
#define OPS_SZ_BALL_TRACK_PAIR_MIN_RATIO 0.50f
#define OPS_SZ_BALL_TRACK_PAIR_MAX_RATIO 0.85f
#define OPS_SZ_BALL_TRACK_SERVICE_INTERVAL 8192u
#define OPS_SZ_IMPACT_TRANSITION_MIN_DELTA_MPH 15.0f
#define OPS_SZ_IMPACT_TRANSITION_MAX_GAP_MS 25.0f
#define OPS_SZ_IMPACT_CLUB_NEARBY_TOLERANCE_MPH 5.0f
#define OPS_SZ_MAX_CLUB_WINDOW_MS 100.0f

typedef enum {
    OPS_CLUB_UNKNOWN = 0,
    OPS_CLUB_DRIVER,
    OPS_CLUB_WOOD_3,
    OPS_CLUB_WOOD_5,
    OPS_CLUB_WOOD_7,
    OPS_CLUB_HYBRID_3,
    OPS_CLUB_HYBRID_5,
    OPS_CLUB_HYBRID_7,
    OPS_CLUB_HYBRID_9,
    OPS_CLUB_IRON_2,
    OPS_CLUB_IRON_3,
    OPS_CLUB_IRON_4,
    OPS_CLUB_IRON_5,
    OPS_CLUB_IRON_6,
    OPS_CLUB_IRON_7,
    OPS_CLUB_IRON_8,
    OPS_CLUB_IRON_9,
    OPS_CLUB_PW,
    OPS_CLUB_GW,
    OPS_CLUB_SW,
    OPS_CLUB_LW,
} ops_club_type_t;

typedef enum {
    OPS_METRIC_UNIT_NONE = 0,
    OPS_METRIC_UNIT_MPH,
    OPS_METRIC_UNIT_US,
    OPS_METRIC_UNIT_RATIO,
    OPS_METRIC_UNIT_RPM,
} ops_metric_unit_t;

typedef enum {
    OPS_SOURCE_NONE = 0,
    OPS_SOURCE_OPS243_SZ,
    OPS_SOURCE_OPS243_IQ,
    OPS_SOURCE_XMC_TRIGGER,
    OPS_SOURCE_SZ_DERIVED,
} ops_metric_source_t;

typedef enum {
    OPS_KIND_MEASURED = 0,
    OPS_KIND_DERIVED_MEASUREMENT,
    OPS_KIND_ESTIMATED,
    OPS_KIND_UNAVAILABLE,
} ops_metric_kind_t;

typedef enum {
    OPS_VALIDITY_VALID = 0,
    OPS_VALIDITY_CLIPPED_INPUT,
    OPS_VALIDITY_INVALID_INPUT,
    OPS_VALIDITY_INSUFFICIENT_DATA,
    OPS_VALIDITY_REJECTED,
    OPS_VALIDITY_OVERFLOW,
    OPS_VALIDITY_UNAVAILABLE,
} ops_metric_validity_t;

typedef enum {
    OPS_METRIC_REASON_NONE = 0,
    OPS_METRIC_REASON_BALL_SELECTED,
    OPS_METRIC_REASON_CLUB_SELECTED,
    OPS_METRIC_REASON_CLIPPED_INPUT,
    OPS_METRIC_REASON_INVALID_CAPTURE,
    OPS_METRIC_REASON_INSUFFICIENT_DATA,
    OPS_METRIC_REASON_NO_CLUB,
    OPS_METRIC_REASON_NO_BALL,
    OPS_METRIC_REASON_IMPACT_TRANSITION,
    OPS_METRIC_REASON_IMPACT_NO_BALL,
    OPS_METRIC_REASON_IMPACT_NO_CLUB,
    OPS_METRIC_REASON_IMPACT_DELTA,
    OPS_METRIC_REASON_TRIGGER_FALLBACK,
    OPS_METRIC_REASON_TRIGGER_UNAVAILABLE,
    OPS_METRIC_REASON_SMASH_DERIVED,
} ops_metric_reason_t;

typedef struct {
    bool present;
    double value;
    ops_metric_unit_t unit;
    ops_metric_source_t source;
    ops_metric_kind_t kind;
    ops_metric_validity_t validity;
    ops_metric_reason_t reason;
    bool confidence_present;
    float confidence;
} ops_metric_t;

typedef enum {
    OPS_PROCESS_STATUS_OK = 0,
    OPS_PROCESS_STATUS_INVALID_ARGUMENT,
    OPS_PROCESS_STATUS_INVALID_INPUT,
    OPS_PROCESS_STATUS_OVERFLOW,
} ops_process_status_t;

typedef enum {
    OPS_REJECT_NONE = 0,
    OPS_REJECT_NULL_INPUT,
    OPS_REJECT_CAPTURE_INVALID,
    OPS_REJECT_RECORD_COUNT,
    OPS_REJECT_RECORD_SHAPE,
    OPS_REJECT_UNSUPPORTED_UNIT,
    OPS_REJECT_NONFINITE_INPUT,
    OPS_REJECT_DECREASING_TIME,
    OPS_REJECT_NO_OUTBOUND_CANDIDATE,
    OPS_REJECT_NO_COHERENT_TRACK,
    OPS_REJECT_NO_BALL_CLUB_PAIR,
    OPS_REJECT_SCRATCH_CAPACITY,
} ops_shot_reject_reason_t;

typedef enum {
    OPS_CLIPPING_UNKNOWN = 0,
    OPS_CLIPPING_CLEAN,
    OPS_CLIPPING_CLIPPED,
} ops_clipping_state_t;

typedef enum {
    OPS_CLUB_PATH_NONE = 0,
    OPS_CLUB_PATH_MAGNITUDE_FALLBACK,
    OPS_CLUB_PATH_BRANCH_PLATEAU,
    OPS_CLUB_PATH_SMOOTH_TERMINAL,
    OPS_CLUB_PATH_CONTAMINATION_FALLBACK,
} ops_club_path_t;

typedef enum {
    OPS_BALL_SELECTION_NONE = 0,
    OPS_BALL_SELECTION_LEGACY_SPARSE,
    OPS_BALL_SELECTION_COHERENT_TRACK,
    OPS_BALL_SELECTION_REJECTED_NO_TRACK,
    OPS_BALL_SELECTION_REJECTED_NO_PAIR,
} ops_ball_selection_path_t;

typedef struct {
    /* The defaults are the frozen values above.  max_club_window_ms is the
       only caller-selected search bound; zero selects the frozen 100 ms.
       Sparse legacy ball selection is an explicit diagnostic guard only;
       production callers must leave it false.  The full legacy validation
       mode is reserved for frozen replay/golden oracles and is not a live
       product setting. */
    float max_club_window_ms;
    bool allow_legacy_sparse_ball_selection;
    bool use_legacy_ball_selection;
} ops_shot_config_t;

typedef struct {
    float speed_mph;
#ifndef ESP_PLATFORM
    float magnitude;
#endif
#ifndef ESP_PLATFORM
    uint32_t time_offset_us;
#endif
#ifdef ESP_PLATFORM
    /* Record/peak are recovered from the immutable capture by candidate
       index.  Keeping only the values and timestamp preserves the 1,600
       candidate bound while removing redundant source coordinates. */
#else
    uint16_t record_index;
    uint8_t peak_index;
    uint8_t reserved;
#endif
} ops_sz_candidate_t;

typedef struct {
#ifdef ESP_PLATFORM
    /* Branch representatives are one per capture time, so at most one per
       SZ record is needed.  Impact selection scans candidates directly. */
    uint16_t club_indices[OPS_SZ_MAX_RECORDS];
    /* Cumulative end offsets let target candidate accessors resolve an
       immutable candidate index without rescanning earlier records. */
    uint16_t candidate_end_offsets[OPS_SZ_MAX_RECORDS];
    uint16_t candidate_count;
    uint16_t bucket_count;
    uint16_t club_count;
#else
    ops_sz_candidate_t candidates[OPS_SZ_MAX_CANDIDATES];
    double bucket_values[OPS_SZ_MAX_CANDIDATES];
    uint16_t bucket_counts[OPS_SZ_MAX_CANDIDATES];
    uint16_t club_indices[OPS_SZ_MAX_CANDIDATES];
    uint16_t candidate_count;
    uint16_t bucket_count;
    uint16_t club_count;
#endif
} ops_shot_scratch_t;

typedef struct {
    uint16_t normalized_candidate_count;
    uint16_t records_checked;
    uint16_t ignored_direction_count;
    uint16_t ignored_zero_count;
    uint16_t ignored_nonfinite_count;

    /* The legacy greatest-repeated-bucket selection is retained for replay
       comparison even when the corrected coherent-track policy is used. */
    bool legacy_ball_stage_present;
    double legacy_ball_stage_speed_mph;
    int32_t legacy_ball_bucket_mph;
    uint16_t legacy_ball_bucket_count;
    uint16_t legacy_ball_selected_candidate_index;
    uint16_t legacy_ball_selected_record_index;
    uint8_t legacy_ball_selected_peak_index;

    ops_ball_selection_path_t ball_selection_path;
    uint16_t ball_track_record_count;
    uint32_t ball_track_span_us;
    double ball_track_mean_speed_mph;
    float ball_track_strength_ratio;
    float ball_track_score;
    uint16_t ball_track_candidate_index;
    uint16_t ball_track_alternative_count;
    uint32_t ball_track_start_us;
    uint32_t ball_track_end_us;

    bool ball_stage_present;
    double ball_stage_speed_mph;
    int32_t ball_bucket_mph;
    uint16_t ball_bucket_count;
    uint16_t ball_bucket_candidate_index;
    uint16_t ball_selected_candidate_index;
    uint16_t ball_selected_record_index;
    uint8_t ball_selected_peak_index;
    uint32_t ball_timestamp_us;
    float ball_timestamp_speed_mph;
    uint16_t ball_timestamp_candidate_index;

    bool club_stage_present;
    double club_stage_speed_mph;
    uint32_t club_stage_time_us;
    uint16_t club_stage_candidate_index;
    uint16_t club_stage_record_index;
    uint8_t club_stage_peak_index;
    ops_club_path_t club_path;
    bool club_fallback;
    bool club_contamination_detected;
    uint16_t club_branch_count;

    bool impact_stage_present;
    bool impact_transition_present;
    double impact_stage_time_us;
    double impact_speed_delta_mph;
    double impact_transition_gap_ms;
    uint32_t impact_last_club_time_us;
    uint32_t impact_first_ball_time_us;
    ops_metric_source_t impact_source;
    ops_metric_reason_t impact_reason;
    uint32_t trigger_offset_us;
    bool trigger_available;

    ops_clipping_state_t clipping_state;
    ops_shot_reject_reason_t rejection_reason;
} ops_shot_diagnostics_t;

typedef struct {
    ops_metric_t ball_speed_mph;
    ops_metric_t club_speed_mph;
    ops_metric_t impact_time_us;
    ops_metric_t smash_factor;
} ops_shot_result_t;

typedef enum {
    OPS_ALGORITHM_TRACE_BEGIN = 0,
    OPS_ALGORITHM_TRACE_STAGE,
    OPS_ALGORITHM_TRACE_END,
} ops_algorithm_trace_event_type_t;

typedef struct {
    ops_algorithm_trace_event_type_t type;
    uint32_t capture_id;
    const char *stage;
    uint64_t elapsed_us;
    /* False means the clock was unavailable or regressed for this interval;
       elapsed_us is then normalized to zero for legacy observers but is
       absent from the published timing mask. */
    bool elapsed_valid;
    uint32_t count;
    int status;
} ops_algorithm_trace_event_t;

/* Compact, optional per-capture timing retained independently of the IQ/SZ
   scratch union.  A zero duration is meaningful only when its validity bit is
   set; absent/legacy fields must never be interpreted as measured zero. */
#define OPS_ALGORITHM_TIMING_VERSION 1u
enum {
    OPS_ALGORITHM_TIMING_IQ_COEFFICIENTS = 1u << 0,
    OPS_ALGORITHM_TIMING_IQ_FFT = 1u << 1,
    OPS_ALGORITHM_TIMING_IQ_PEAKSCAN = 1u << 2,
    OPS_ALGORITHM_TIMING_IQ_TOTAL = 1u << 3,
    OPS_ALGORITHM_TIMING_SZ_TOTAL = 1u << 4,
    OPS_ALGORITHM_TIMING_SPIN_TOTAL = 1u << 5,
    OPS_ALGORITHM_TIMING_OVERALL = 1u << 6,
    OPS_ALGORITHM_TIMING_ACQUISITION = 1u << 7,
};

typedef struct {
    uint8_t version;
    uint8_t valid_mask;
    uint16_t reserved;
    uint32_t capture_id;
    uint32_t iq_coefficients_us;
    uint32_t iq_fft_us;
    uint32_t iq_peakscan_us;
    uint32_t iq_total_us;
    uint32_t sz_total_us;
    uint32_t spin_total_us;
    uint32_t overall_us;
    uint32_t acquisition_us;
} ops_algorithm_timing_t;

static inline bool ops_algorithm_timing_stage_is(const char *lhs,
                                                 const char *rhs) {
    if (lhs == NULL || rhs == NULL)
        return false;
    while (*lhs != '\0' && *rhs != '\0' && *lhs == *rhs) {
        ++lhs;
        ++rhs;
    }
    return *lhs == *rhs;
}

static inline uint32_t ops_algorithm_timing_bounded_us(uint64_t elapsed_us,
                                                       bool *overflowed) {
    if (elapsed_us > UINT32_MAX) {
        if (overflowed != NULL)
            *overflowed = true;
        return UINT32_MAX;
    }
    return (uint32_t)elapsed_us;
}

static inline void ops_algorithm_timing_store(uint32_t *destination,
                                              uint8_t *mask, uint8_t bit,
                                              uint64_t elapsed_us) {
    bool overflowed = false;
    *destination = ops_algorithm_timing_bounded_us(elapsed_us, &overflowed);
    if (!overflowed)
        *mask |= bit;
    else
        *mask &= (uint8_t)~bit;
}

static inline void ops_algorithm_timing_init(ops_algorithm_timing_t *timing,
                                             uint32_t capture_id) {
    if (timing == NULL)
        return;
    *timing = (ops_algorithm_timing_t){
        .version = OPS_ALGORITHM_TIMING_VERSION,
        .capture_id = capture_id,
    };
}

static inline void ops_algorithm_timing_observe(
    ops_algorithm_timing_t *timing,
    const ops_algorithm_trace_event_t *event) {
    if (timing == NULL || event == NULL ||
        timing->version != OPS_ALGORITHM_TIMING_VERSION || event->stage == NULL)
        return;
    if (event->capture_id != 0u && timing->capture_id != 0u &&
        event->capture_id != timing->capture_id)
        return;
    if (!event->elapsed_valid)
        return;
    if (timing->capture_id == 0u)
        timing->capture_id = event->capture_id;
    if (event->type == OPS_ALGORITHM_TRACE_END &&
        ops_algorithm_timing_stage_is(event->stage, "iq_total")) {
        ops_algorithm_timing_store(&timing->iq_total_us, &timing->valid_mask,
                                   OPS_ALGORITHM_TIMING_IQ_TOTAL,
                                   event->elapsed_us);
    } else if (event->type == OPS_ALGORITHM_TRACE_END &&
               ops_algorithm_timing_stage_is(event->stage, "sz_total")) {
        ops_algorithm_timing_store(&timing->sz_total_us, &timing->valid_mask,
                                   OPS_ALGORITHM_TIMING_SZ_TOTAL,
                                   event->elapsed_us);
    } else if (event->type == OPS_ALGORITHM_TRACE_END &&
               ops_algorithm_timing_stage_is(event->stage, "spin_total")) {
        ops_algorithm_timing_store(&timing->spin_total_us, &timing->valid_mask,
                                   OPS_ALGORITHM_TIMING_SPIN_TOTAL,
                                   event->elapsed_us);
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE &&
               ops_algorithm_timing_stage_is(event->stage, "iq_coefficients")) {
        ops_algorithm_timing_store(&timing->iq_coefficients_us,
                                   &timing->valid_mask,
                                   OPS_ALGORITHM_TIMING_IQ_COEFFICIENTS,
                                   event->elapsed_us);
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE &&
               ops_algorithm_timing_stage_is(event->stage, "iq_fft")) {
        ops_algorithm_timing_store(&timing->iq_fft_us, &timing->valid_mask,
                                   OPS_ALGORITHM_TIMING_IQ_FFT,
                                   event->elapsed_us);
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE &&
               ops_algorithm_timing_stage_is(event->stage, "iq_peakscan")) {
        ops_algorithm_timing_store(&timing->iq_peakscan_us, &timing->valid_mask,
                                   OPS_ALGORITHM_TIMING_IQ_PEAKSCAN,
                                   event->elapsed_us);
    }
}

static inline void ops_algorithm_timing_set_overall(
    ops_algorithm_timing_t *timing, uint64_t elapsed_us) {
    if (timing == NULL || timing->version != OPS_ALGORITHM_TIMING_VERSION)
        return;
    ops_algorithm_timing_store(&timing->overall_us, &timing->valid_mask,
                               OPS_ALGORITHM_TIMING_OVERALL, elapsed_us);
}

static inline void ops_algorithm_timing_set_acquisition(
    ops_algorithm_timing_t *timing, uint64_t elapsed_us) {
    if (timing == NULL || timing->version != OPS_ALGORITHM_TIMING_VERSION)
        return;
    ops_algorithm_timing_store(&timing->acquisition_us, &timing->valid_mask,
                               OPS_ALGORITHM_TIMING_ACQUISITION, elapsed_us);
}

typedef uint64_t (*ops_algorithm_clock_fn)(void *context);
typedef void (*ops_algorithm_trace_fn)(void *context,
                                       const ops_algorithm_trace_event_t *event);
typedef void (*ops_algorithm_service_fn)(void *context);

typedef struct {
    ops_algorithm_clock_fn clock;
    ops_algorithm_trace_fn observe;
    ops_algorithm_service_fn service;
    void *context;
    uint32_t capture_id;
    /* Optional fixed-memory sink for wire-visible timing. */
    ops_algorithm_timing_t *timing;
} ops_algorithm_trace_t;

/*
 * Deterministic OpenFlight-derived IQ spin result contract.  Spin is an
 * IQ-sourced estimate; it is never a calibrated or directly measured claim.
 */
typedef enum {
    OPS_SPIN_QUALITY_NONE = 0,
    OPS_SPIN_QUALITY_LOW,
    OPS_SPIN_QUALITY_MEDIUM,
    OPS_SPIN_QUALITY_HIGH,
} ops_spin_quality_t;

typedef enum {
    OPS_SPIN_PHASE_NONE = 0,
    OPS_SPIN_PHASE_RESIDUAL,
    OPS_SPIN_PHASE_INSTANT_FREQUENCY,
} ops_spin_phase_method_t;

typedef enum {
    OPS_SPIN_REJECT_NONE = 0,
    OPS_SPIN_REJECT_NULL_INPUT,
    OPS_SPIN_REJECT_CAPTURE_INVALID,
    OPS_SPIN_REJECT_SAMPLE_METADATA,
    OPS_SPIN_REJECT_SAMPLE_COUNT,
    OPS_SPIN_REJECT_NONFINITE_BALL_SPEED,
    OPS_SPIN_REJECT_NONPOSITIVE_BALL_SPEED,
    OPS_SPIN_REJECT_NONFINITE_TIMESTAMP,
    OPS_SPIN_REJECT_NEGATIVE_TIMESTAMP,
    OPS_SPIN_REJECT_NONFINITE_PRIOR,
    OPS_SPIN_REJECT_NONPOSITIVE_PRIOR,
    OPS_SPIN_REJECT_WRONG_DOPPLER_DIRECTION,
    OPS_SPIN_REJECT_FILTER_RANGE,
    OPS_SPIN_REJECT_FILTER_FAILED,
    OPS_SPIN_REJECT_SIGNAL_TOO_SHORT,
    OPS_SPIN_REJECT_MODULATION_TOO_LOW,
    OPS_SPIN_REJECT_ENVELOPE_VARIATION,
    OPS_SPIN_REJECT_NO_SEAM_BINS,
    OPS_SPIN_REJECT_UPPER_RAIL,
    OPS_SPIN_REJECT_LOWER_RAIL,
    OPS_SPIN_REJECT_TOO_FEW_CYCLES,
    OPS_SPIN_REJECT_SNR_TOO_LOW,
    OPS_SPIN_REJECT_SCRATCH_CAPACITY,
} ops_spin_reject_reason_t;

typedef enum {
    OPS_SPIN_STATUS_OK = 0,
    OPS_SPIN_STATUS_INVALID_ARGUMENT,
    OPS_SPIN_STATUS_INVALID_INPUT,
    OPS_SPIN_STATUS_REJECTED,
} ops_spin_status_t;

#define OPS_SPIN_MAX_CANDIDATES (5u)
#define OPS_SPIN_MAX_VALID_BINS (64u)
#define OPS_SPIN_SAMPLE_RATE_HZ (30000u)
#define OPS_SPIN_FFT_SIZE (8192u)
#define OPS_SPIN_CHECKPOINT_COUNT (4u)
#define OPS_IQ_SAMPLE_RATE_HZ OPS_CAPTURE_SAMPLE_RATE_HZ
#define OPS_IQ_FFT_SIZE (4096u)
#define OPS_IQ_STANDARD_WINDOW_SAMPLES (128u)
#define OPS_IQ_STANDARD_STEP_SAMPLES (128u)
#define OPS_IQ_OVERLAP_STEP_SAMPLES (32u)
#define OPS_IQ_MAGNITUDE_THRESHOLD (3.0)
#define OPS_IQ_SPEED_TOLERANCE_MPH (3.0)
#define OPS_IQ_MINIMUM_SUPPORT_WINDOWS (3u)
#define OPS_IQ_MINIMUM_SUPPORT_SPAN_STEPS (2u)

typedef struct {
    uint16_t rank;
    uint16_t bin;
    double freq_hz;
    double rpm;
    double relative_magnitude;
    double snr;
    double expected_spin_error_pct;
    bool expected_error_present;
    bool at_lower_rail;
    bool at_upper_rail;
    bool selected;
} ops_spin_candidate_t;

typedef struct {
    bool present;
    ops_metric_unit_t unit;
    ops_metric_source_t source;
    ops_metric_kind_t kind;
    ops_metric_validity_t validity;
    ops_spin_quality_t quality;
    ops_spin_reject_reason_t rejection_reason;
    double spin_rpm;
    double confidence;
    double snr;
    double modulation_depth;
    double peak_freq_hz;
    uint16_t selected_bin;
    double seam_cycles;
    bool at_lower_rail;
    bool at_upper_rail;
    ops_spin_candidate_t candidates[OPS_SPIN_MAX_CANDIDATES];
    uint8_t candidate_count;
    ops_spin_phase_method_t phase_method;
    double phase_rpm;
    double phase_snr;
    double phase_agreement_pct;
    bool phase_confirmed;
} ops_spin_result_t;

typedef struct {
    bool input_clipped;
    double filter_low_normalized;
    double filter_high_normalized;
    double sos[4][6];
    uint16_t start_sample;
    uint16_t end_sample;
    uint16_t transient_samples;
    uint16_t window_samples;
    double envelope_mean;
    double envelope_std;
    double detrend_coefficients[4];
    double global_noise_floor;
    double local_noise_floor;
    double autocorrelation_peak;
    uint16_t autocorrelation_lag;
    double autocorrelation_rpm;
    bool autocorrelation_confirmed;
    bool phase_attempted;
    ops_spin_reject_reason_t rejection_reason;
    uint16_t valid_bin_count;
    uint16_t valid_bins[OPS_SPIN_MAX_VALID_BINS];
    double valid_frequencies_hz[OPS_SPIN_MAX_VALID_BINS];
    double valid_magnitudes[OPS_SPIN_MAX_VALID_BINS];
    double filtered_i_checkpoints[OPS_SPIN_CHECKPOINT_COUNT];
    double filtered_q_checkpoints[OPS_SPIN_CHECKPOINT_COUNT];
    uint16_t window_checkpoint_indices[OPS_SPIN_CHECKPOINT_COUNT];
    double windowed_checkpoints[OPS_SPIN_CHECKPOINT_COUNT];
} ops_spin_diagnostics_t;

/* Caller-owned spin working storage.  No heap or PSRAM is used.  The fixed
   workspace remains binary64 on every target so the accepted T8 numerical
   behavior is unchanged. */
typedef double ops_spin_sample_t;
/* The optional compact device-I/Q build uses a separate, explicitly typed
   float view of the same arena while the established spin path retains its
   binary64 workspace. No pointer cast or aliasing is used between the views. */
typedef float ops_iq_float_sample_t;
typedef struct {
#ifdef ESP_PLATFORM
    ops_spin_sample_t *filtered_i;
    ops_spin_sample_t *filtered_q;
    ops_spin_sample_t *work;
    ops_iq_float_sample_t *iq_filtered_i;
    ops_iq_float_sample_t *iq_filtered_q;
    ops_iq_float_sample_t *iq_work;
#ifdef OPS_DEVICE_IQ_PROCESSOR
    /* Per-capture coefficient storage owned by the controller arena.  The
       values are still binary64 so target libm results and the float FFT
       conversion points remain unchanged. */
    double *iq_hann;
    double *iq_fft_step_real;
    double *iq_fft_step_imag;
#endif
#else
    ops_spin_sample_t filtered_i[OPS_IQ_SAMPLE_COUNT];
    ops_spin_sample_t filtered_q[OPS_IQ_SAMPLE_COUNT];
    ops_spin_sample_t work[OPS_IQ_SAMPLE_COUNT + 54u];
    ops_spin_sample_t auxiliary[OPS_IQ_SAMPLE_COUNT];
#endif
} ops_spin_scratch_t;

typedef enum {
    OPS_IQ_REJECT_NONE = 0,
    OPS_IQ_REJECT_NULL_INPUT,
    OPS_IQ_REJECT_CAPTURE_INVALID,
    OPS_IQ_REJECT_SAMPLE_METADATA,
    OPS_IQ_REJECT_SAMPLE_COUNT,
    OPS_IQ_REJECT_SOURCE_FLAGS,
    OPS_IQ_REJECT_NONFINITE_INPUT,
    OPS_IQ_REJECT_NO_BALL,
    OPS_IQ_REJECT_NO_SUPPORT,
    OPS_IQ_REJECT_KNOWN_CLIPPING,
    OPS_IQ_REJECT_SCRATCH,
} ops_iq_reject_reason_t;

typedef enum {
    OPS_IQ_STATUS_OK = 0,
    OPS_IQ_STATUS_INVALID_ARGUMENT,
    OPS_IQ_STATUS_INVALID_INPUT,
    OPS_IQ_STATUS_REJECTED,
} ops_iq_status_t;

typedef struct {
    ops_metric_source_t source;
    ops_iq_reject_reason_t rejection_reason;
    uint32_t sample_rate_hz;
    uint16_t standard_window_count;
    uint16_t overlap_window_count;
    uint16_t standard_peak_count;
    uint16_t overlap_peak_count;
    bool complete;
    bool finite;
    bool i_valid;
    bool q_valid;
    bool clipping_known;
    bool clipped;
    bool near_nyquist;
    double native_ball_speed_mph;
    double native_club_speed_mph;
    double ball_timestamp_ms;
    /* Arena-backed timing is populated by the IQ processor itself.  The
       controller copies it to disjoint published storage before spin may
       reuse the IQ workspace. */
    ops_algorithm_timing_t timing;
} ops_iq_diagnostics_t;

ops_iq_status_t ops_process_iq(const ops_capture_t *capture,
                               ops_spin_scratch_t *scratch,
                               ops_shot_result_t *result,
                               ops_iq_diagnostics_t *diagnostics,
                               const ops_algorithm_trace_t *trace);

/*
 * Run the deterministic V1 OpenFlight envelope detector.  A NULL prior
 * pointer disables prior-based peak selection.  The caller owns all storage;
 * capture metadata is validated before any samples are processed.
 */
ops_spin_status_t ops_detect_spin(const ops_capture_t *capture,
                                  double ball_speed_mph,
                                  double ball_timestamp_ms,
                                  const double *expected_spin_rpm,
                                  ops_spin_scratch_t *scratch,
                                  ops_spin_result_t *result,
                                  ops_spin_diagnostics_t *diagnostics);
ops_spin_status_t ops_detect_spin_traced(const ops_capture_t *capture,
                                         double ball_speed_mph,
                                         double ball_timestamp_ms,
                                         const double *expected_spin_rpm,
                                         ops_spin_scratch_t *scratch,
                                         ops_spin_result_t *result,
                                         ops_spin_diagnostics_t *diagnostics,
                                         const ops_algorithm_trace_t *trace);

_Static_assert(sizeof(ops_spin_scratch_t) <= 139264u,
               "spin scratch must remain within the Task 8 bound");

void ops_shot_config_default(ops_shot_config_t *config);

/*
 * Process exactly one immutable typed capture.  All scratch/result/diagnostic
 * storage is supplied by the caller and remains bounded at 1600 candidates.
 * A NULL config selects the frozen defaults; all other pointers are required.
 */
ops_process_status_t ops_process_sz(const ops_capture_t *capture,
                                    ops_club_type_t club_type,
                                    const ops_shot_config_t *config,
                                    ops_shot_scratch_t *scratch,
                                    ops_shot_result_t *result,
                                    ops_shot_diagnostics_t *diagnostics);
ops_process_status_t ops_process_sz_traced(const ops_capture_t *capture,
                                           ops_club_type_t club_type,
                                           const ops_shot_config_t *config,
                                           ops_shot_scratch_t *scratch,
                                           ops_shot_result_t *result,
                                           ops_shot_diagnostics_t *diagnostics,
                                           const ops_algorithm_trace_t *trace);

_Static_assert(OPS_SZ_MAX_CANDIDATES == 1600u,
               "SZ candidate bound must remain 320 records x 5 peaks");
#ifndef ESP_PLATFORM
_Static_assert(sizeof(ops_sz_candidate_t) == 16u,
               "normalized SZ candidate layout must remain fixed");
#else
_Static_assert(sizeof(ops_sz_candidate_t) == 4u,
               "ESP32 normalized SZ candidate layout must remain compact");
#endif
_Static_assert(sizeof(ops_shot_scratch_t) < 64u * 1024u,
               "Task 7 scratch must remain below 64 KiB");
_Static_assert(sizeof(ops_capture_t) + sizeof(ops_shot_scratch_t) +
                   sizeof(ops_shot_result_t) + sizeof(ops_shot_diagnostics_t) <
                   100u * 1024u,
               "capture plus Task 7 working set must remain below 100 KiB");

#ifdef __cplusplus
}
#endif

#endif /* OPS_ALGORITHMS_H */
