/* SPDX-License-Identifier: AGPL-3.0-or-later */

/*
 * Direct portable C adaptation of the bounded OpenFlight SZ stages named in
 * the Task 7 ruling.  The implementation intentionally keeps every work list
 * in caller-owned ops_shot_scratch_t storage; no allocation, recursion, VLA,
 * or mutable process-global state is used.
 */

#include "ops_algorithms.h"

#include <float.h>
#include <limits.h>
#include <math.h>
#include <string.h>

static uint64_t trace_now(const ops_algorithm_trace_t *trace) {
    return trace != NULL && trace->clock != NULL
               ? trace->clock(trace->context)
               : 0u;
}

static uint64_t trace_elapsed(const ops_algorithm_trace_t *trace,
                              uint64_t start) {
    if (trace == NULL || trace->clock == NULL)
        return UINT64_MAX;
    uint64_t now = trace->clock(trace->context);
    return now >= start ? now - start : UINT64_MAX;
}

static void trace_emit(const ops_algorithm_trace_t *trace,
                       ops_algorithm_trace_event_type_t type,
                       const char *stage, uint64_t elapsed_us,
                       uint32_t count, int status) {
    if (trace == NULL)
        return;
    const bool elapsed_valid = elapsed_us != UINT64_MAX;
    ops_algorithm_trace_event_t event = {
        .type = type,
        .capture_id = trace->capture_id,
        .stage = stage,
        .elapsed_us = elapsed_valid ? elapsed_us : 0u,
        .elapsed_valid = elapsed_valid,
        .count = count,
        .status = status,
    };
    if (trace->timing != NULL)
        ops_algorithm_timing_observe(trace->timing, &event);
    if (trace->observe == NULL)
        return;
    trace->observe(trace->context, &event);
}

static __attribute__((always_inline)) inline void
service_checkpoint_impl(const ops_algorithm_trace_t *trace,
                        uint32_t *remaining,
                        uint32_t reload_interval) {
    if (*remaining == 0u) {
        trace->service(trace->context);
        *remaining = reload_interval;
    }
    --*remaining;
}

#define service_checkpoint_with_interval(trace, remaining, interval) \
    do { \
        if ((trace) != NULL && (trace)->service != NULL) \
            service_checkpoint_impl((trace), (remaining), (interval)); \
    } while (0)

#define service_checkpoint(trace, remaining) \
    service_checkpoint_with_interval((trace), (remaining), \
                                     OPS_ALGORITHM_SERVICE_INTERVAL)

static void metric_absent(ops_metric_t *metric,
                          ops_metric_unit_t unit,
                          ops_metric_source_t source,
                          ops_metric_kind_t kind,
                          ops_metric_validity_t validity,
                          ops_metric_reason_t reason) {
    *metric = (ops_metric_t){
        .present = false,
        .value = 0.0,
        .unit = unit,
        .source = source,
        .kind = kind,
        .validity = validity,
        .reason = reason,
        .confidence_present = false,
        .confidence = 0.0f,
    };
}

static void metric_present(ops_metric_t *metric,
                           double value,
                           ops_metric_unit_t unit,
                           ops_metric_source_t source,
                           ops_metric_kind_t kind,
                           ops_metric_reason_t reason) {
    metric->present = true;
    metric->value = value;
    metric->unit = unit;
    metric->source = source;
    metric->kind = kind;
    metric->validity = OPS_VALIDITY_VALID;
    metric->reason = reason;
    metric->confidence_present = false;
    metric->confidence = 0.0f;
}

static void result_init(ops_shot_result_t *result) {
    metric_absent(&result->ball_speed_mph,
                  OPS_METRIC_UNIT_MPH,
                  OPS_SOURCE_OPS243_SZ,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_INSUFFICIENT_DATA,
                  OPS_METRIC_REASON_NO_BALL);
    metric_absent(&result->club_speed_mph,
                  OPS_METRIC_UNIT_MPH,
                  OPS_SOURCE_OPS243_SZ,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_INSUFFICIENT_DATA,
                  OPS_METRIC_REASON_NO_CLUB);
    metric_absent(&result->impact_time_us,
                  OPS_METRIC_UNIT_US,
                  OPS_SOURCE_NONE,
                  OPS_KIND_UNAVAILABLE,
                  OPS_VALIDITY_UNAVAILABLE,
                  OPS_METRIC_REASON_TRIGGER_UNAVAILABLE);
    metric_absent(&result->smash_factor,
                  OPS_METRIC_UNIT_RATIO,
                  OPS_SOURCE_SZ_DERIVED,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_INSUFFICIENT_DATA,
                  OPS_METRIC_REASON_INSUFFICIENT_DATA);
}

static void result_invalid(ops_shot_result_t *result) {
    metric_absent(&result->ball_speed_mph,
                  OPS_METRIC_UNIT_MPH,
                  OPS_SOURCE_OPS243_SZ,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_INVALID_INPUT,
                  OPS_METRIC_REASON_INVALID_CAPTURE);
    metric_absent(&result->club_speed_mph,
                  OPS_METRIC_UNIT_MPH,
                  OPS_SOURCE_OPS243_SZ,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_INVALID_INPUT,
                  OPS_METRIC_REASON_INVALID_CAPTURE);
    metric_absent(&result->impact_time_us,
                  OPS_METRIC_UNIT_US,
                  OPS_SOURCE_NONE,
                  OPS_KIND_UNAVAILABLE,
                  OPS_VALIDITY_INVALID_INPUT,
                  OPS_METRIC_REASON_INVALID_CAPTURE);
    metric_absent(&result->smash_factor,
                  OPS_METRIC_UNIT_RATIO,
                  OPS_SOURCE_SZ_DERIVED,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_INVALID_INPUT,
                  OPS_METRIC_REASON_INVALID_CAPTURE);
}

static void apply_clipped_metric(ops_metric_t *metric) {
    if (metric->present || metric->validity == OPS_VALIDITY_VALID) {
        double value = metric->value;
        metric_absent(metric,
                      metric->unit,
                      metric->source,
                      metric->kind,
                      OPS_VALIDITY_CLIPPED_INPUT,
                      OPS_METRIC_REASON_CLIPPED_INPUT);
        /* The numeric stage remains in diagnostics.  Product metrics are
           deliberately absent and never expose this parity value. */
        (void)value;
    }
}

void ops_shot_config_default(ops_shot_config_t *config) {
    if (config == NULL)
        return;
    config->max_club_window_ms = OPS_SZ_MAX_CLUB_WINDOW_MS;
    config->allow_legacy_sparse_ball_selection = false;
    config->use_legacy_ball_selection = false;
}

static bool rounded_ties_even(double value, double *rounded) {
    if (!isfinite(value) || rounded == NULL)
        return false;
    double lower = floor(value);
    double fraction = value - lower;
    if (fraction < 0.5) {
        *rounded = lower;
    } else if (fraction > 0.5) {
        *rounded = lower + 1.0;
    } else {
        double parity = fmod(fabs(lower), 2.0);
        *rounded = (parity == 0.0) ? lower : lower + 1.0;
    }
    return isfinite(*rounded);
}

#ifdef ESP_PLATFORM
static bool resolve_target_candidate(const ops_capture_t *capture,
                                     const ops_shot_scratch_t *scratch,
                                     uint16_t candidate_index,
                                     uint16_t *record_index,
                                     uint8_t *peak_index) {
    if (capture == NULL || scratch == NULL || record_index == NULL ||
        candidate_index >= scratch->candidate_count || capture->sz_count == 0u)
        return false;

    uint16_t low = 0u;
    uint16_t high = capture->sz_count;
    while (low < high) {
        uint16_t middle = (uint16_t)(low + (high - low) / 2u);
        if (scratch->candidate_end_offsets[middle] > candidate_index)
            high = middle;
        else
            low = (uint16_t)(middle + 1u);
    }
    if (low >= capture->sz_count)
        return false;

    uint16_t previous_end = low == 0u ? 0u : scratch->candidate_end_offsets[low - 1u];
    uint16_t ordinal = (uint16_t)(candidate_index - previous_end);
    const ops_sz_record_t *record = &capture->sz[low];
    for (uint8_t index = 0u; index < record->speed_count; ++index) {
        if (record->speed[index] >= 0.0f)
            continue;
        if (ordinal == 0u) {
            *record_index = low;
            if (peak_index != NULL)
                *peak_index = index;
            return true;
        }
        --ordinal;
    }
    return false;
}
#endif

static uint32_t candidate_time_us(const ops_capture_t *capture,
                                  const ops_shot_scratch_t *scratch,
                                  uint16_t candidate_index) {
#ifdef ESP_PLATFORM
    uint16_t record_index = UINT16_MAX;
    if (resolve_target_candidate(capture,
                                 scratch,
                                 candidate_index,
                                 &record_index,
                                 NULL))
        return capture->sz[record_index].time_offset_us;
    return 0u;
#else
    (void)capture;
    if (scratch == NULL || candidate_index >= scratch->candidate_count)
        return 0u;
    return scratch->candidates[candidate_index].time_offset_us;
#endif
}

static uint16_t candidate_record_index(const ops_capture_t *capture,
                                       const ops_shot_scratch_t *scratch,
                                       uint16_t candidate_index) {
#ifdef ESP_PLATFORM
    uint16_t record_index = UINT16_MAX;
    if (resolve_target_candidate(capture,
                                 scratch,
                                 candidate_index,
                                 &record_index,
                                 NULL))
        return record_index;
    return UINT16_MAX;
#else
    (void)capture;
    if (scratch == NULL || candidate_index >= scratch->candidate_count)
        return UINT16_MAX;
    return scratch->candidates[candidate_index].record_index;
#endif
}

static uint8_t candidate_peak_index(const ops_capture_t *capture,
                                    const ops_shot_scratch_t *scratch,
                                    uint16_t candidate_index) {
#ifdef ESP_PLATFORM
    uint16_t record_index = UINT16_MAX;
    uint8_t peak_index = UINT8_MAX;
    if (resolve_target_candidate(capture,
                                 scratch,
                                 candidate_index,
                                 &record_index,
                                 &peak_index))
        return peak_index;
    return UINT8_MAX;
#else
    (void)capture;
    if (scratch == NULL || candidate_index >= scratch->candidate_count)
        return UINT8_MAX;
    return scratch->candidates[candidate_index].peak_index;
#endif
}

static float candidate_magnitude(const ops_capture_t *capture,
                                 const ops_shot_scratch_t *scratch,
                                 uint16_t candidate_index) {
#ifdef ESP_PLATFORM
    uint16_t record_index = UINT16_MAX;
    uint8_t peak_index = UINT8_MAX;
    if (resolve_target_candidate(capture,
                                 scratch,
                                 candidate_index,
                                 &record_index,
                                 &peak_index))
        return capture->sz[record_index].magnitude[peak_index];
    return 0.0f;
#else
    (void)capture;
    if (scratch == NULL || candidate_index >= scratch->candidate_count)
        return 0.0f;
    return scratch->candidates[candidate_index].magnitude;
#endif
}

static float candidate_speed(const ops_capture_t *capture,
                             const ops_shot_scratch_t *scratch,
                             uint16_t candidate_index) {
#ifdef ESP_PLATFORM
    uint16_t record_index = UINT16_MAX;
    uint8_t peak_index = UINT8_MAX;
    if (resolve_target_candidate(capture,
                                 scratch,
                                 candidate_index,
                                 &record_index,
                                 &peak_index))
        return -capture->sz[record_index].speed[peak_index];
    return 0.0f;
#else
    (void)capture;
    if (scratch == NULL || candidate_index >= scratch->candidate_count)
        return 0.0f;
    return scratch->candidates[candidate_index].speed_mph;
#endif
}

#ifdef ESP_PLATFORM
#define OPS_SHOT_INDEX_GET(scratch, offset) ((scratch)->club_indices[(offset)])
#define OPS_SHOT_INDEX_SET(scratch, offset, value) \
    ((scratch)->club_indices[(offset)] = (value))
#else
#define OPS_SHOT_INDEX_GET(scratch, offset) ((scratch)->bucket_counts[(offset)])
#define OPS_SHOT_INDEX_SET(scratch, offset, value) \
    ((scratch)->bucket_counts[(offset)] = (value))
#endif

#ifndef ESP_PLATFORM
static int bucket_index(const ops_shot_scratch_t *scratch, double bucket,
                        const ops_algorithm_trace_t *trace,
                        uint32_t *service_remaining) {
    for (uint16_t i = 0u; i < scratch->bucket_count; ++i) {
        service_checkpoint(trace, service_remaining);
        if (scratch->bucket_values[i] == bucket)
            return (int)i;
    }
    return -1;
}
#endif

/*
 * Histogram support is evidence from independent SZ records, not a count of
 * flattened peaks.  Normalization appends candidates record-by-record, so a
 * single pass can mark whether the current source record has contributed the
 * requested bucket without a record-by-bucket matrix or another buffer.
 */
static bool candidate_bucket_seen_in_record(
    const ops_capture_t *capture,
    const ops_shot_scratch_t *scratch,
    uint16_t candidate_index,
    double target_bucket,
    const ops_algorithm_trace_t *trace,
    uint32_t *service_remaining) {
    const uint16_t record = candidate_record_index(capture, scratch,
                                                   candidate_index);
    /* A source record contributes at most five peaks and normalization keeps
       all of its outbound candidates contiguous.  Looking back five slots
       is therefore a bounded same-record check, rather than a candidate-wide
       rescan. */
    for (uint16_t distance = 1u;
         distance <= OPS_SZ_MAX_PEAKS && distance <= candidate_index;
         ++distance) {
        service_checkpoint_with_interval(trace, service_remaining, 64u);
        uint16_t previous_index = (uint16_t)(candidate_index - distance);
        if (candidate_record_index(capture, scratch, previous_index) != record)
            break;
        double previous_bucket = 0.0;
        (void)rounded_ties_even(
            (double)candidate_speed(capture, scratch, previous_index),
            &previous_bucket);
        if (previous_bucket == target_bucket)
            return true;
    }
    return false;
}

#ifdef ESP_PLATFORM
static uint16_t bucket_record_support(const ops_capture_t *capture,
                                      const ops_shot_scratch_t *scratch,
                                      double target_bucket,
                                      const ops_algorithm_trace_t *trace) {
    uint16_t support = 0u;
    uint16_t current_record = UINT16_MAX;
    bool current_record_matches = false;
    /* This is intentionally a separate, coarse budget for the exceptional
       out-of-range path.  The fixed 0..319 histogram cannot represent these
       buckets, so the legacy bounded quadratic scan remains necessary; it
       must not inherit the common-path 64-operation cooperative budget. */
    uint32_t inner_service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace, &inner_service_remaining,
                                         OPS_ALGORITHM_SERVICE_INTERVAL);
        uint16_t record = candidate_record_index(capture, scratch, i);
        if (record != current_record) {
            current_record = record;
            current_record_matches = false;
        }
        double bucket = 0.0;
        (void)rounded_ties_even((double)candidate_speed(capture, scratch, i), &bucket);
        if (bucket == target_bucket && !current_record_matches) {
            ++support;
            current_record_matches = true;
        }
    }
    return support;
}
#endif

static bool trigger_offset_us(const ops_capture_t *capture,
                              double *offset_us,
                              uint32_t *bounded_offset_us) {
    if (capture == NULL || offset_us == NULL || bounded_offset_us == NULL ||
        !capture->sample_time_valid || !capture->trigger_time_valid ||
        !isfinite(capture->sample_time_s) || !isfinite(capture->trigger_time_s) ||
        capture->trigger_time_s < capture->sample_time_s)
        return false;
    double delta = (capture->trigger_time_s - capture->sample_time_s) * 1000000.0;
    if (!isfinite(delta) || delta < 0.0)
        return false;
    *offset_us = delta;
    *bounded_offset_us = delta >= (double)UINT32_MAX ? UINT32_MAX : (uint32_t)floor(delta + 0.5);
    return true;
}

static uint16_t quantile_pick_from_branch(const ops_capture_t *capture,
                                          ops_shot_scratch_t *scratch,
                                          uint16_t branch_count,
                                          uint32_t ball_time_us,
                                          double start_ms,
                                          double end_ms,
                                          double quantile,
                                          const ops_algorithm_trace_t *trace) {
    uint32_t service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
#ifdef ESP_PLATFORM
    uint16_t value_count = 0u;
    for (uint16_t i = 0u; i < branch_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        uint16_t candidate_index = OPS_SHOT_INDEX_GET(scratch, i);
        uint32_t candidate_time = candidate_time_us(capture, scratch, candidate_index);
        double relative_ms = ((double)candidate_time - (double)ball_time_us) / 1000.0;
        if (relative_ms >= start_ms && relative_ms <= end_ms)
            OPS_SHOT_INDEX_SET(scratch, value_count++, candidate_index);
    }
    if (value_count == 0u)
        return UINT16_MAX;

    /* Stable insertion sort over candidate indexes avoids a second values
       array; the candidate values themselves remain untouched. */
    for (uint16_t i = 1u; i < value_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        uint16_t candidate_index = OPS_SHOT_INDEX_GET(scratch, i);
        uint16_t j = i;
        while (j > 0u &&
               candidate_speed(capture, scratch, OPS_SHOT_INDEX_GET(scratch, j - 1u)) >
                   candidate_speed(capture, scratch, candidate_index)) {
            OPS_SHOT_INDEX_SET(scratch, j, OPS_SHOT_INDEX_GET(scratch, j - 1u));
            --j;
        }
        OPS_SHOT_INDEX_SET(scratch, j, candidate_index);
    }

    double position = ((double)value_count - 1.0) * quantile;
    uint16_t lower = (uint16_t)floor(position);
    uint16_t upper = (uint16_t)ceil(position);
    double target = candidate_speed(capture, scratch,
                                    OPS_SHOT_INDEX_GET(scratch, lower));
    if (upper != lower) {
        double upper_value =
            candidate_speed(capture, scratch, OPS_SHOT_INDEX_GET(scratch, upper));
        target += (upper_value - target) * (position - floor(position));
    }

    uint16_t selected = UINT16_MAX;
    double best_distance = DBL_MAX;
    uint32_t best_time = 0u;
    for (uint16_t i = 0u; i < value_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        uint16_t index = OPS_SHOT_INDEX_GET(scratch, i);
        double distance = fabs((double)candidate_speed(capture, scratch, index) - target);
        uint32_t candidate_time = candidate_time_us(capture, scratch, index);
        if (selected == UINT16_MAX || distance < best_distance ||
            (distance == best_distance && candidate_time > best_time)) {
            selected = index;
            best_distance = distance;
            best_time = candidate_time;
        }
    }
    return selected;
#else
    uint16_t value_count = 0u;
    for (uint16_t i = 0u; i < branch_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        uint16_t candidate_index = OPS_SHOT_INDEX_GET(scratch, i);
        const ops_sz_candidate_t *candidate = &scratch->candidates[candidate_index];
        double relative_ms = ((double)candidate_time_us(capture, scratch, candidate_index) -
                              (double)ball_time_us) /
                             1000.0;
        if (relative_ms < start_ms || relative_ms > end_ms)
            continue;
        scratch->bucket_values[value_count] = candidate->speed_mph;
        scratch->bucket_counts[value_count] = candidate_index;
        ++value_count;
    }
    if (value_count == 0u)
        return UINT16_MAX;

    /* Stable insertion sort keeps the source order of equal speeds. */
    for (uint16_t i = 1u; i < value_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        double value = scratch->bucket_values[i];
        uint16_t index = scratch->bucket_counts[i];
        uint16_t j = i;
        while (j > 0u && scratch->bucket_values[j - 1u] > value) {
            scratch->bucket_values[j] = scratch->bucket_values[j - 1u];
            scratch->bucket_counts[j] = scratch->bucket_counts[j - 1u];
            --j;
        }
        scratch->bucket_values[j] = value;
        scratch->bucket_counts[j] = index;
    }

    double position = ((double)value_count - 1.0) * quantile;
    uint16_t lower = (uint16_t)floor(position);
    uint16_t upper = (uint16_t)ceil(position);
    double target = scratch->bucket_values[lower];
    if (upper != lower)
        target += (scratch->bucket_values[upper] - target) * (position - floor(position));

    uint16_t selected = UINT16_MAX;
    double best_distance = DBL_MAX;
    uint32_t best_time = 0u;
    for (uint16_t i = 0u; i < value_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        uint16_t index = scratch->bucket_counts[i];
        const ops_sz_candidate_t *candidate = &scratch->candidates[index];
        double distance = fabs((double)candidate->speed_mph - target);
        uint32_t candidate_time = candidate_time_us(capture, scratch, index);
        if (selected == UINT16_MAX || distance < best_distance ||
            (distance == best_distance && candidate_time > best_time)) {
            selected = index;
            best_distance = distance;
            best_time = candidate_time;
        }
    }
    return selected;
#endif
}

static bool is_smooth_club(ops_club_type_t club_type) {
    return club_type == OPS_CLUB_SW || club_type == OPS_CLUB_LW;
}

static uint16_t find_legacy_club(const ops_capture_t *capture,
                                 const ops_shot_scratch_t *scratch,
                                 uint16_t candidate_count,
                                 float ball_speed,
                                 uint32_t ball_time_us,
                                 float max_window_ms,
                                 const ops_algorithm_trace_t *trace) {
    uint16_t selected = UINT16_MAX;
    uint32_t service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    for (uint16_t i = 0u; i < candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        float candidate_speed_value = candidate_speed(capture, scratch, i);
        uint32_t candidate_time = candidate_time_us(capture, scratch, i);
        if (candidate_time > ball_time_us)
            continue;
        double age_ms = ((double)ball_time_us - (double)candidate_time) / 1000.0;
        if (age_ms > (double)max_window_ms ||
            candidate_speed_value < ball_speed * OPS_SZ_CLUB_MIN_RATIO ||
            candidate_speed_value > ball_speed * OPS_SZ_CLUB_MAX_RATIO ||
            fabs((double)candidate_speed_value - ball_speed) <= OPS_SZ_CLUB_BALL_EXCLUSION_MPH)
            continue;
        if (selected == UINT16_MAX ||
            candidate_magnitude(capture, scratch, i) >
                candidate_magnitude(capture, scratch, selected))
            selected = i;
    }
    return selected;
}

static void set_speed_metric(ops_metric_t *metric,
                             double speed_mph,
                             ops_metric_reason_t reason) {
    metric_present(metric,
                   speed_mph,
                   OPS_METRIC_UNIT_MPH,
                   OPS_SOURCE_OPS243_SZ,
                   OPS_KIND_DERIVED_MEASUREMENT,
                   reason);
}

static void set_impact_fallback(const ops_capture_t *capture,
                                ops_shot_result_t *result,
                                ops_shot_diagnostics_t *diagnostics,
                                ops_metric_reason_t reason) {
    double offset_us = 0.0;
    uint32_t bounded_offset_us = 0u;
    if (!trigger_offset_us(capture, &offset_us, &bounded_offset_us)) {
        diagnostics->trigger_available = false;
        diagnostics->impact_stage_present = false;
        diagnostics->impact_transition_present = false;
        diagnostics->impact_source = OPS_SOURCE_NONE;
        diagnostics->impact_reason = OPS_METRIC_REASON_TRIGGER_UNAVAILABLE;
        metric_absent(&result->impact_time_us,
                      OPS_METRIC_UNIT_US,
                      OPS_SOURCE_NONE,
                      OPS_KIND_UNAVAILABLE,
                      OPS_VALIDITY_UNAVAILABLE,
                      OPS_METRIC_REASON_TRIGGER_UNAVAILABLE);
        return;
    }
    diagnostics->trigger_available = true;
    diagnostics->trigger_offset_us = bounded_offset_us;
    diagnostics->impact_stage_present = true;
    diagnostics->impact_transition_present = false;
    diagnostics->impact_stage_time_us = offset_us;
    diagnostics->impact_source = OPS_SOURCE_XMC_TRIGGER;
    diagnostics->impact_reason = reason;
    metric_present(&result->impact_time_us,
                   offset_us,
                   OPS_METRIC_UNIT_US,
                   OPS_SOURCE_XMC_TRIGGER,
                   OPS_KIND_MEASURED,
                   reason);
}

static void apply_speed_clipping(ops_shot_result_t *result,
                                 const ops_shot_diagnostics_t *diagnostics) {
    if (diagnostics->clipping_state != OPS_CLIPPING_CLIPPED)
        return;
    apply_clipped_metric(&result->ball_speed_mph);
    apply_clipped_metric(&result->club_speed_mph);
    apply_clipped_metric(&result->smash_factor);
}

typedef struct {
    bool valid;
    uint16_t representative_index;
    uint16_t record_count;
    uint16_t first_record_index;
    uint16_t last_record_index;
    uint32_t start_time_us;
    uint32_t end_time_us;
    uint32_t last_time_us;
    float last_speed_mph;
    double speed_sum_mph;
    double magnitude_sum;
    double mean_speed_mph;
    float strength_ratio;
    float score;
} ops_sz_track_t;

static float track_speed_tolerance(float speed_mph) {
    float relative = fabsf(speed_mph) * OPS_SZ_BALL_TRACK_RELATIVE_TOLERANCE;
    return fmaxf(OPS_SZ_BALL_TRACK_MAX_STEP_MPH, relative);
}

/*
 * Build one contiguous, same-direction track without retaining a second
 * candidate list.  A source record contributes at most one candidate to a
 * track, and a missing/decreasing/gapped record terminates that track.  The
 * caller may repeat this bounded scan for each seed; this keeps the ESP
 * workspace unchanged and makes the policy identical on host and compact
 * branches.
 */
static void scan_sz_track(const ops_capture_t *capture,
                          const ops_shot_scratch_t *scratch,
                          uint16_t seed,
                          const ops_algorithm_trace_t *trace,
                          uint32_t *service_remaining,
                          ops_sz_track_t *track) {
    *track = (ops_sz_track_t){0};
    if (scratch == NULL || seed >= scratch->candidate_count)
        return;

    track->valid = true;
    track->representative_index = seed;
    track->first_record_index = candidate_record_index(capture, scratch, seed);
    track->last_record_index = track->first_record_index;
    track->start_time_us = candidate_time_us(capture, scratch, seed);
    track->end_time_us = track->start_time_us;
    track->last_time_us = track->start_time_us;
    track->last_speed_mph = candidate_speed(capture, scratch, seed);
    track->speed_sum_mph = track->last_speed_mph;
    track->magnitude_sum = candidate_magnitude(capture, scratch, seed);
    track->record_count = 1u;

    uint16_t cursor = (uint16_t)(seed + 1u);
    while (cursor < scratch->candidate_count) {
        uint16_t record_index = candidate_record_index(capture, scratch, cursor);
        if (record_index == track->last_record_index) {
            ++cursor;
            continue;
        }

        uint32_t record_time_us = candidate_time_us(capture, scratch, cursor);
        if (record_time_us < track->last_time_us ||
            record_time_us - track->last_time_us > OPS_SZ_BALL_TRACK_MAX_GAP_US)
            break;

        float tolerance = track_speed_tolerance(track->last_speed_mph);
        uint16_t chosen = UINT16_MAX;
        uint16_t next = cursor;
        while (next < scratch->candidate_count &&
               candidate_record_index(capture, scratch, next) == record_index) {
            service_checkpoint_with_interval(trace,
                                             service_remaining,
                                             OPS_SZ_BALL_TRACK_SERVICE_INTERVAL);
            float speed_mph = candidate_speed(capture, scratch, next);
            if (fabsf(speed_mph - track->last_speed_mph) <= tolerance &&
                (chosen == UINT16_MAX ||
                 candidate_magnitude(capture, scratch, next) >
                     candidate_magnitude(capture, scratch, chosen)))
                chosen = next;
            ++next;
        }
        if (chosen == UINT16_MAX)
            break;

        float speed_mph = candidate_speed(capture, scratch, chosen);
        track->last_record_index = record_index;
        track->last_time_us = candidate_time_us(capture, scratch, chosen);
        track->end_time_us = track->last_time_us;
        track->last_speed_mph = speed_mph;
        track->speed_sum_mph += speed_mph;
        track->magnitude_sum += candidate_magnitude(capture, scratch, chosen);
        ++track->record_count;
        track->mean_speed_mph = track->speed_sum_mph / (double)track->record_count;
        if (fabs((double)speed_mph - track->mean_speed_mph) <
            fabs((double)candidate_speed(capture, scratch,
                                         track->representative_index) -
                 track->mean_speed_mph))
            track->representative_index = chosen;
        cursor = next;
    }

    track->mean_speed_mph = track->speed_sum_mph / (double)track->record_count;
    track->strength_ratio = 0.0f;
    track->score = 0.0f;
}

/* Only the first candidate of a contiguous speed/time lineage is a valid
   seed.  Without this canonical-seed guard, every suffix of one rising
   target becomes a second, shorter track and can be mistaken for club
   context. */
static bool sz_track_seed_is_canonical(const ops_capture_t *capture,
                                       const ops_shot_scratch_t *scratch,
                                       uint16_t seed,
                                       const ops_algorithm_trace_t *trace,
                                       uint32_t *service_remaining) {
    if (scratch == NULL || seed >= scratch->candidate_count)
        return false;
    uint16_t seed_record = candidate_record_index(capture, scratch, seed);
    uint32_t seed_time = candidate_time_us(capture, scratch, seed);
    float seed_speed = candidate_speed(capture, scratch, seed);
    uint16_t previous = seed;
    while (previous > 0u) {
        --previous;
        uint16_t previous_record = candidate_record_index(capture, scratch, previous);
        if (previous_record == seed_record)
            continue;
        uint32_t previous_time = candidate_time_us(capture, scratch, previous);
        if (previous_time > seed_time ||
            seed_time - previous_time > OPS_SZ_BALL_TRACK_MAX_GAP_US)
            break;
        uint16_t first = previous;
        while (first > 0u &&
               candidate_record_index(capture, scratch, (uint16_t)(first - 1u)) ==
                   previous_record)
            --first;
        for (uint16_t candidate = first;; ++candidate) {
            service_checkpoint_with_interval(trace,
                                             service_remaining,
                                             OPS_SZ_BALL_TRACK_SERVICE_INTERVAL);
            float prior_speed = candidate_speed(capture, scratch, candidate);
            if (fabsf(seed_speed - prior_speed) <= track_speed_tolerance(prior_speed)) {
                return false;
            }
            if (candidate == previous)
                break;
        }
        break;
    }
    return true;
}

static bool sz_track_qualifies(const ops_sz_track_t *track,
                               double maximum_magnitude) {
    if (track == NULL || !track->valid || track->record_count < OPS_SZ_BALL_TRACK_MIN_RECORDS ||
        track->end_time_us < track->start_time_us ||
        track->end_time_us - track->start_time_us < OPS_SZ_BALL_TRACK_MIN_SPAN_US ||
        maximum_magnitude <= 0.0)
        return false;
    double mean_magnitude = track->magnitude_sum / (double)track->record_count;
    double ratio = mean_magnitude / maximum_magnitude;
    if (!isfinite(ratio) || ratio < OPS_SZ_BALL_TRACK_MIN_STRENGTH_RATIO)
        return false;
    return true;
}

static bool sz_track_pair_qualifies(const ops_sz_track_t *track,
                                    double maximum_magnitude) {
    if (track == NULL || !track->valid ||
        track->record_count < OPS_SZ_BALL_TRACK_PAIR_MIN_RECORDS ||
        track->end_time_us < track->start_time_us ||
        track->end_time_us - track->start_time_us < OPS_SZ_BALL_TRACK_PAIR_MIN_SPAN_US ||
        maximum_magnitude <= 0.0)
        return false;
    double mean_magnitude = track->magnitude_sum / (double)track->record_count;
    double ratio = mean_magnitude / maximum_magnitude;
    return isfinite(ratio) && ratio >= OPS_SZ_BALL_TRACK_MIN_STRENGTH_RATIO;
}

static void score_sz_track(ops_sz_track_t *track, double maximum_magnitude) {
    if (track == NULL || maximum_magnitude <= 0.0)
        return;
    double mean_magnitude = track->magnitude_sum / (double)track->record_count;
    double ratio = mean_magnitude / maximum_magnitude;
    if (ratio < 0.0)
        ratio = 0.0;
    if (ratio > 1.0)
        ratio = 1.0;
    track->strength_ratio = (float)ratio;
    track->score = (float)((double)(track->end_time_us - track->start_time_us) *
                           sqrt(ratio));
}

static void reject_ball_selection(ops_shot_result_t *result,
                                  ops_shot_diagnostics_t *diagnostics,
                                  ops_ball_selection_path_t path,
                                  ops_shot_reject_reason_t reason) {
    diagnostics->ball_selection_path = path;
    diagnostics->rejection_reason = reason;
    diagnostics->ball_stage_present = false;
    metric_absent(&result->ball_speed_mph,
                  OPS_METRIC_UNIT_MPH,
                  OPS_SOURCE_OPS243_SZ,
                  OPS_KIND_DERIVED_MEASUREMENT,
                  OPS_VALIDITY_REJECTED,
                  OPS_METRIC_REASON_NO_BALL);
}

static void apply_coherent_ball_policy(const ops_capture_t *capture,
                                       ops_shot_scratch_t *scratch,
                                       ops_shot_result_t *result,
                                       ops_shot_diagnostics_t *diagnostics,
                                       const ops_algorithm_trace_t *trace) {
    diagnostics->ball_selection_path = OPS_BALL_SELECTION_LEGACY_SPARSE;
    if (scratch->candidate_count < OPS_SZ_BALL_TRACK_MIN_CANDIDATES)
        return;

    double maximum_magnitude = 0.0;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i)
        maximum_magnitude = fmax(maximum_magnitude,
                                (double)candidate_magnitude(capture, scratch, i));

    float strongest_score = 0.0f;
    uint32_t service_remaining = OPS_SZ_BALL_TRACK_SERVICE_INTERVAL;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace,
                                         &service_remaining,
                                         OPS_SZ_BALL_TRACK_SERVICE_INTERVAL);
        if (!sz_track_seed_is_canonical(capture,
                                        scratch,
                                        i,
                                        trace,
                                        &service_remaining))
            continue;
        ops_sz_track_t track;
        scan_sz_track(capture, scratch, i, trace, &service_remaining, &track);
        if (!sz_track_qualifies(&track, maximum_magnitude))
            continue;
        score_sz_track(&track, maximum_magnitude);
        if (track.score > strongest_score)
            strongest_score = track.score;
    }

    if (!(strongest_score > 0.0f)) {
        reject_ball_selection(result, diagnostics,
                              OPS_BALL_SELECTION_REJECTED_NO_TRACK,
                              OPS_REJECT_NO_COHERENT_TRACK);
        return;
    }

    float minimum_score = strongest_score * OPS_SZ_BALL_TRACK_SCORE_MARGIN;
    ops_sz_track_t selected_track = {0};
    bool have_selected = false;
    /* Reuse the same service budget across every selector pass.  Resetting a
       65k-operation counter per seed made the quadratic audit invisible to
       the ESP watchdog pump. */
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace,
                                         &service_remaining,
                                         OPS_SZ_BALL_TRACK_SERVICE_INTERVAL);
        if (!sz_track_seed_is_canonical(capture,
                                        scratch,
                                        i,
                                        trace,
                                        &service_remaining))
            continue;
        ops_sz_track_t track;
        scan_sz_track(capture, scratch, i, trace, &service_remaining, &track);
        if (!sz_track_qualifies(&track, maximum_magnitude))
            continue;
        score_sz_track(&track, maximum_magnitude);
        if (track.score < minimum_score)
            continue;
        if (!have_selected || track.mean_speed_mph > selected_track.mean_speed_mph) {
            selected_track = track;
            have_selected = true;
        }
    }
    if (!have_selected) {
        reject_ball_selection(result, diagnostics,
                              OPS_BALL_SELECTION_REJECTED_NO_TRACK,
                              OPS_REJECT_NO_COHERENT_TRACK);
        return;
    }

    bool have_alternative = false;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace,
                                         &service_remaining,
                                         OPS_SZ_BALL_TRACK_SERVICE_INTERVAL);
        if (!sz_track_seed_is_canonical(capture,
                                        scratch,
                                        i,
                                        trace,
                                        &service_remaining))
            continue;
        ops_sz_track_t track;
        scan_sz_track(capture, scratch, i, trace, &service_remaining, &track);
        if (!sz_track_pair_qualifies(&track, maximum_magnitude) ||
            track.representative_index == selected_track.representative_index)
            continue;
        if (track.end_time_us > selected_track.start_time_us +
                                OPS_SZ_BALL_TRACK_PAIR_MAX_OVERLAP_US)
            continue;
        double speed_ratio = track.mean_speed_mph / selected_track.mean_speed_mph;
        if (speed_ratio >= OPS_SZ_BALL_TRACK_PAIR_MIN_RATIO &&
            speed_ratio <= OPS_SZ_BALL_TRACK_PAIR_MAX_RATIO &&
            track.mean_speed_mph <= selected_track.mean_speed_mph -
                                        OPS_SZ_BALL_TRACK_MIN_SEPARATION_MPH) {
            have_alternative = true;
            break;
        }
    }
    diagnostics->ball_track_alternative_count = have_alternative ? 1u : 0u;
    diagnostics->ball_track_record_count = selected_track.record_count;
    diagnostics->ball_track_span_us = selected_track.end_time_us -
                                      selected_track.start_time_us;
    diagnostics->ball_track_mean_speed_mph = selected_track.mean_speed_mph;
    diagnostics->ball_track_strength_ratio = selected_track.strength_ratio;
    diagnostics->ball_track_score = selected_track.score;
    diagnostics->ball_track_candidate_index = selected_track.representative_index;
    diagnostics->ball_track_start_us = selected_track.start_time_us;
    diagnostics->ball_track_end_us = selected_track.end_time_us;
    if (!have_alternative) {
        reject_ball_selection(result, diagnostics,
                              OPS_BALL_SELECTION_REJECTED_NO_PAIR,
                              OPS_REJECT_NO_BALL_CLUB_PAIR);
        return;
    }

    uint16_t selected = selected_track.representative_index;
    diagnostics->ball_selection_path = OPS_BALL_SELECTION_COHERENT_TRACK;
    diagnostics->ball_stage_present = true;
    diagnostics->ball_stage_speed_mph = candidate_speed(capture, scratch, selected);
    double selected_bucket = 0.0;
    (void)rounded_ties_even(diagnostics->ball_stage_speed_mph, &selected_bucket);
    diagnostics->ball_bucket_mph = selected_bucket > (double)INT32_MAX
                                        ? INT32_MAX
                                        : selected_bucket < (double)INT32_MIN
                                              ? INT32_MIN
                                              : (int32_t)selected_bucket;
    diagnostics->ball_bucket_count = selected_track.record_count;
    diagnostics->ball_bucket_candidate_index = selected;
    diagnostics->ball_selected_candidate_index = selected;
    diagnostics->ball_selected_record_index = candidate_record_index(capture, scratch, selected);
    diagnostics->ball_selected_peak_index = candidate_peak_index(capture, scratch, selected);
    diagnostics->ball_timestamp_candidate_index = selected;
    diagnostics->ball_timestamp_us = candidate_time_us(capture, scratch, selected);
    diagnostics->ball_timestamp_speed_mph = candidate_speed(capture, scratch, selected);
    set_speed_metric(&result->ball_speed_mph,
                     diagnostics->ball_stage_speed_mph,
                     OPS_METRIC_REASON_BALL_SELECTED);
}

static void process_ball_stage(const ops_capture_t *capture,
                               ops_shot_scratch_t *scratch,
                               ops_shot_result_t *result,
                               ops_shot_diagnostics_t *diagnostics,
                               const ops_algorithm_trace_t *trace,
                               bool allow_legacy_sparse_ball_selection,
                               bool use_legacy_ball_selection) {
    if (scratch->candidate_count == 0u) {
        diagnostics->rejection_reason = OPS_REJECT_NO_OUTBOUND_CANDIDATE;
        diagnostics->ball_selection_path = OPS_BALL_SELECTION_REJECTED_NO_TRACK;
        return;
    }

#ifdef ESP_PLATFORM
    /* The ESP32 working set has no bucket-value/count arrays.  Recompute the
       bounded histogram by candidate scans; this is on the lower-priority
       processing path and keeps the exact tie rules without extra storage. */
    bool have_repeated = false;
    bool direct_histogram = true;
    double selected_bucket = 0.0;
    uint16_t selected_bucket_count = 0u;
    uint16_t bucket_candidate = 0u;
    /* club_indices is free until the club stage and provides 320 uint16
       counters for integral rounded-MPH buckets. */
    memset(scratch->club_indices, 0, sizeof(scratch->club_indices));
    uint32_t service_remaining = 64u;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace, &service_remaining, 64u);
        double bucket = 0.0;
        if (!rounded_ties_even((double)candidate_speed(capture, scratch, i), &bucket) ||
            bucket < 0.0 || bucket >= (double)OPS_SZ_MAX_RECORDS) {
            direct_histogram = false;
            break;
        }
        uint16_t bucket_index_value = (uint16_t)bucket;
        if (!candidate_bucket_seen_in_record(capture, scratch, i, bucket,
                                              trace, &service_remaining) &&
            scratch->club_indices[bucket_index_value] != UINT16_MAX)
            ++scratch->club_indices[bucket_index_value];
    }

    if (direct_histogram) {
        /* The old path selected the greatest repeated rounded bucket, which
           an ascending histogram scan reproduces exactly. */
        for (uint16_t bucket = 0u; bucket < OPS_SZ_MAX_RECORDS; ++bucket) {
            service_checkpoint_with_interval(trace, &service_remaining, 64u);
            if (scratch->club_indices[bucket] >= 2u) {
                have_repeated = true;
                selected_bucket = (double)bucket;
                selected_bucket_count = scratch->club_indices[bucket];
            }
        }
        if (!have_repeated) {
            uint16_t max_index = 0u;
            for (uint16_t i = 1u; i < scratch->candidate_count; ++i) {
                service_checkpoint_with_interval(trace, &service_remaining, 64u);
                if (candidate_speed(capture, scratch, i) >
                    candidate_speed(capture, scratch, max_index))
                    max_index = i;
            }
            (void)rounded_ties_even((double)candidate_speed(capture, scratch, max_index),
                                    &selected_bucket);
            bucket_candidate = max_index;
            selected_bucket_count = bucket_record_support(
                capture, scratch, selected_bucket, trace);
        } else {
            for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
                service_checkpoint_with_interval(trace, &service_remaining, 64u);
                double bucket = 0.0;
                (void)rounded_ties_even((double)candidate_speed(capture, scratch, i), &bucket);
                if (bucket == selected_bucket) {
                    bucket_candidate = i;
                    break;
                }
            }
        }
    } else {
        /* Preserve the exact quadratic behavior for buckets that cannot use
           the fixed 0..319 counter workspace. */
        memset(scratch->club_indices, 0, sizeof(scratch->club_indices));
        service_remaining = 64u;
        for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
            service_checkpoint_with_interval(trace, &service_remaining, 64u);
            double bucket = 0.0;
            (void)rounded_ties_even((double)candidate_speed(capture, scratch, i), &bucket);
            uint16_t count = bucket_record_support(
                capture, scratch, bucket, trace);
            if (count >= 2u &&
                (!have_repeated || bucket > selected_bucket)) {
                have_repeated = true;
                selected_bucket = bucket;
                selected_bucket_count = count;
            }
        }
        if (!have_repeated) {
            uint16_t max_index = 0u;
            for (uint16_t i = 1u; i < scratch->candidate_count; ++i) {
                service_checkpoint_with_interval(trace, &service_remaining, 64u);
                if (candidate_speed(capture, scratch, i) >
                    candidate_speed(capture, scratch, max_index))
                    max_index = i;
            }
            (void)rounded_ties_even((double)candidate_speed(capture, scratch, max_index),
                                    &selected_bucket);
            bucket_candidate = max_index;
            selected_bucket_count = bucket_record_support(
                capture, scratch, selected_bucket, trace);
        } else {
            for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
                service_checkpoint_with_interval(trace, &service_remaining, 64u);
                double bucket = 0.0;
                (void)rounded_ties_even((double)candidate_speed(capture, scratch, i), &bucket);
                if (bucket == selected_bucket) {
                    bucket_candidate = i;
                    break;
                }
            }
        }
    }

    uint16_t selected = UINT16_MAX;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace, &service_remaining, 64u);
        if (fabs((double)candidate_speed(capture, scratch, i) - selected_bucket) <= 2.0 &&
            (selected == UINT16_MAX ||
             candidate_speed(capture, scratch, i) >
                 candidate_speed(capture, scratch, selected)))
            selected = i;
    }
    if (selected == UINT16_MAX)
        selected = bucket_candidate;

    diagnostics->ball_stage_present = true;
    diagnostics->ball_stage_speed_mph = candidate_speed(capture, scratch, selected);
    diagnostics->ball_bucket_mph = selected_bucket > (double)INT32_MAX
                                        ? INT32_MAX
                                        : selected_bucket < (double)INT32_MIN
                                              ? INT32_MIN
                                              : (int32_t)selected_bucket;
    diagnostics->ball_bucket_count = selected_bucket_count;
    diagnostics->ball_bucket_candidate_index = bucket_candidate;
    diagnostics->ball_selected_candidate_index = selected;
    diagnostics->ball_selected_record_index =
        candidate_record_index(capture, scratch, selected);
    diagnostics->ball_selected_peak_index = candidate_peak_index(capture, scratch, selected);
    set_speed_metric(&result->ball_speed_mph,
                     candidate_speed(capture, scratch, selected),
                     OPS_METRIC_REASON_BALL_SELECTED);

    uint16_t timestamp_selected = UINT16_MAX;
    uint16_t closest_selected = UINT16_MAX;
    double closest_distance = DBL_MAX;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint_with_interval(trace, &service_remaining, 64u);
        double distance = fabs((double)candidate_speed(capture, scratch, i) -
                               diagnostics->ball_stage_speed_mph);
        if (distance <= OPS_SZ_BALL_SPEED_MATCH_TOLERANCE_MPH) {
            if (timestamp_selected == UINT16_MAX ||
                candidate_magnitude(capture, scratch, i) >
                    candidate_magnitude(capture, scratch, timestamp_selected))
                timestamp_selected = i;
        }
        if (closest_selected == UINT16_MAX || distance < closest_distance) {
            closest_selected = i;
            closest_distance = distance;
        }
    }
    if (timestamp_selected == UINT16_MAX)
        timestamp_selected = closest_selected;
    diagnostics->ball_timestamp_candidate_index = timestamp_selected;
    diagnostics->ball_timestamp_us = candidate_time_us(capture, scratch, timestamp_selected);
    diagnostics->ball_timestamp_speed_mph =
        candidate_speed(capture, scratch, timestamp_selected);
#else
    uint32_t service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    scratch->bucket_count = 0u;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        double bucket = 0.0;
        (void)rounded_ties_even((double)scratch->candidates[i].speed_mph, &bucket);
        int index = bucket_index(scratch, bucket, trace, &service_remaining);
        if (index < 0) {
            index = (int)scratch->bucket_count++;
            scratch->bucket_values[index] = bucket;
            scratch->bucket_counts[index] = 0u;
        }
        if (!candidate_bucket_seen_in_record(capture, scratch, i, bucket,
                                              trace, &service_remaining) &&
            scratch->bucket_counts[index] != UINT16_MAX)
            ++scratch->bucket_counts[index];
    }

    bool have_repeated = false;
    double selected_bucket = 0.0;
    uint16_t selected_bucket_count = 0u;
    for (uint16_t i = 0u; i < scratch->bucket_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        if (scratch->bucket_counts[i] >= 2u &&
            (!have_repeated || scratch->bucket_values[i] > selected_bucket)) {
            have_repeated = true;
            selected_bucket = scratch->bucket_values[i];
            selected_bucket_count = scratch->bucket_counts[i];
        }
    }

    uint16_t bucket_candidate = 0u;
    if (!have_repeated) {
        selected_bucket = candidate_speed(capture, scratch, 0u);
        uint16_t max_index = 0u;
        for (uint16_t i = 1u; i < scratch->candidate_count; ++i) {
            service_checkpoint(trace, &service_remaining);
            if (candidate_speed(capture, scratch, i) >
                candidate_speed(capture, scratch, max_index))
                max_index = i;
        }
        double rounded = 0.0;
        (void)rounded_ties_even((double)candidate_speed(capture, scratch, max_index), &rounded);
        selected_bucket = rounded;
        bucket_candidate = max_index;
        for (uint16_t i = 0u; i < scratch->bucket_count; ++i) {
            if (scratch->bucket_values[i] == selected_bucket) {
                selected_bucket_count = scratch->bucket_counts[i];
                break;
            }
        }
    } else {
        for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
            service_checkpoint(trace, &service_remaining);
            double rounded = 0.0;
            (void)rounded_ties_even((double)candidate_speed(capture, scratch, i), &rounded);
            if (rounded == selected_bucket) {
                bucket_candidate = i;
                break;
            }
        }
    }

    uint16_t selected = UINT16_MAX;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        if (fabs((double)candidate_speed(capture, scratch, i) - selected_bucket) <= 2.0 &&
            (selected == UINT16_MAX ||
             candidate_speed(capture, scratch, i) >
                 candidate_speed(capture, scratch, selected)))
            selected = i;
    }
    if (selected == UINT16_MAX)
        selected = bucket_candidate;

    diagnostics->ball_stage_present = true;
    diagnostics->ball_stage_speed_mph = candidate_speed(capture, scratch, selected);
    diagnostics->ball_bucket_mph = selected_bucket > (double)INT32_MAX
                                        ? INT32_MAX
                                        : selected_bucket < (double)INT32_MIN
                                              ? INT32_MIN
                                              : (int32_t)selected_bucket;
    diagnostics->ball_bucket_count = selected_bucket_count;
    diagnostics->ball_bucket_candidate_index = bucket_candidate;
    diagnostics->ball_selected_candidate_index = selected;
    diagnostics->ball_selected_record_index = scratch->candidates[selected].record_index;
    diagnostics->ball_selected_peak_index = scratch->candidates[selected].peak_index;
    set_speed_metric(&result->ball_speed_mph,
                     candidate_speed(capture, scratch, selected),
                     OPS_METRIC_REASON_BALL_SELECTED);

    uint16_t timestamp_selected = UINT16_MAX;
    uint16_t closest_selected = UINT16_MAX;
    double closest_distance = DBL_MAX;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        float candidate_speed_value = candidate_speed(capture, scratch, i);
        double distance = fabs((double)candidate_speed_value -
                               diagnostics->ball_stage_speed_mph);
        if (distance <= OPS_SZ_BALL_SPEED_MATCH_TOLERANCE_MPH) {
            if (timestamp_selected == UINT16_MAX ||
                candidate_magnitude(capture, scratch, i) >
                    candidate_magnitude(capture, scratch, timestamp_selected))
                timestamp_selected = i;
        }
        if (closest_selected == UINT16_MAX || distance < closest_distance) {
            closest_selected = i;
            closest_distance = distance;
        }
    }
    if (timestamp_selected == UINT16_MAX)
        timestamp_selected = closest_selected;
    diagnostics->ball_timestamp_candidate_index = timestamp_selected;
    diagnostics->ball_timestamp_us = candidate_time_us(capture, scratch, timestamp_selected);
    diagnostics->ball_timestamp_speed_mph =
        candidate_speed(capture, scratch, timestamp_selected);
#endif

    diagnostics->legacy_ball_stage_present = diagnostics->ball_stage_present;
    diagnostics->legacy_ball_stage_speed_mph = diagnostics->ball_stage_speed_mph;
    diagnostics->legacy_ball_bucket_mph = diagnostics->ball_bucket_mph;
    diagnostics->legacy_ball_bucket_count = diagnostics->ball_bucket_count;
    diagnostics->legacy_ball_selected_candidate_index =
        diagnostics->ball_selected_candidate_index;
    diagnostics->legacy_ball_selected_record_index =
        diagnostics->ball_selected_record_index;
    diagnostics->legacy_ball_selected_peak_index =
        diagnostics->ball_selected_peak_index;
    if (use_legacy_ball_selection) {
        /* Frozen OpenFlight/golden validation must retain the historical
           bucket result exactly.  This mode is never selected by the live
           controller; corrected mode continues below. */
        diagnostics->ball_selection_path = OPS_BALL_SELECTION_LEGACY_SPARSE;
        return;
    }
    if (scratch->candidate_count < OPS_SZ_BALL_TRACK_MIN_CANDIDATES &&
        !allow_legacy_sparse_ball_selection) {
        reject_ball_selection(result, diagnostics,
                              OPS_BALL_SELECTION_REJECTED_NO_TRACK,
                              OPS_REJECT_NO_COHERENT_TRACK);
        return;
    }
    apply_coherent_ball_policy(capture, scratch, result, diagnostics, trace);
}

static void process_club_stage(const ops_capture_t *capture,
                               ops_shot_scratch_t *scratch,
                               ops_club_type_t club_type,
                               float max_window_ms,
                               ops_shot_result_t *result,
                               ops_shot_diagnostics_t *diagnostics,
                               const ops_algorithm_trace_t *trace) {
    if (!diagnostics->ball_stage_present)
        return;
    /* process_ball_stage may use the ESP branch workspace as a histogram;
       reinitialize it before storing club branch representatives. */
    memset(scratch->club_indices, 0, sizeof(scratch->club_indices));
    uint32_t ball_time_us = diagnostics->ball_timestamp_us;
    float ball_speed = (float)diagnostics->ball_stage_speed_mph;
    uint16_t legacy = find_legacy_club(capture,
                                       scratch,
                                       scratch->candidate_count,
                                       ball_speed,
                                       ball_time_us,
                                       max_window_ms,
                                       trace);
    uint16_t branch_count = 0u;
    uint32_t service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        float candidate_speed_value = candidate_speed(capture, scratch, i);
        uint32_t candidate_time = candidate_time_us(capture, scratch, i);
        double relative_ms = ((double)candidate_time - (double)ball_time_us) / 1000.0;
        if (relative_ms < -(double)fmin(max_window_ms, OPS_SZ_CLUB_BRANCH_HISTORY_MS) ||
            relative_ms > OPS_SZ_CLUB_TERMINAL_END_MS ||
            candidate_speed_value <= 0.0f ||
            candidate_speed_value > OPS_SZ_CLUB_MAX_PLAUSIBLE_SPEED_MPH)
            continue;
        uint16_t duplicate = UINT16_MAX;
        for (uint16_t j = 0u; j < branch_count; ++j) {
            service_checkpoint(trace, &service_remaining);
            uint16_t previous = OPS_SHOT_INDEX_GET(scratch, j);
            if (candidate_time_us(capture, scratch, previous) == candidate_time) {
                duplicate = j;
                break;
            }
        }
        if (duplicate == UINT16_MAX) {
            OPS_SHOT_INDEX_SET(scratch, branch_count++, i);
        } else {
            uint16_t previous = OPS_SHOT_INDEX_GET(scratch, duplicate);
            if (candidate_speed_value >
                candidate_speed(capture, scratch, previous))
                OPS_SHOT_INDEX_SET(scratch, duplicate, i);
        }
    }
    scratch->club_count = branch_count;
    diagnostics->club_branch_count = branch_count;

    uint16_t selected = legacy;
    ops_club_path_t path = OPS_CLUB_PATH_MAGNITUDE_FALLBACK;
    if (branch_count >= 3u) {
        if (is_smooth_club(club_type)) {
            selected = quantile_pick_from_branch(capture,
                                                 scratch,
                                                 branch_count,
                                                 ball_time_us,
                                                 OPS_SZ_CLUB_TERMINAL_START_MS,
                                                 OPS_SZ_CLUB_TERMINAL_END_MS,
                                                 OPS_SZ_CLUB_TERMINAL_QUANTILE,
                                                 trace);
            if (selected != UINT16_MAX)
                path = OPS_CLUB_PATH_SMOOTH_TERMINAL;
            else
                selected = legacy;
        } else {
            float tolerance = fmaxf(OPS_SZ_CLUB_BALL_MATCH_MIN_MPH,
                                    ball_speed * OPS_SZ_CLUB_BALL_MATCH_FRACTION);
            double onset_relative_ms = 0.0;
            bool onset_found = false;
            for (uint16_t i = 0u; i + 1u < branch_count; ++i) {
                service_checkpoint(trace, &service_remaining);
                uint16_t first_index = OPS_SHOT_INDEX_GET(scratch, i);
                uint16_t second_index = OPS_SHOT_INDEX_GET(scratch, i + 1u);
                double first_relative_ms =
                    ((double)candidate_time_us(capture, scratch, first_index) -
                     (double)ball_time_us) /
                    1000.0;
                if (first_relative_ms < -OPS_SZ_CLUB_BALL_ONSET_SEARCH_MS)
                    continue;
                if (fabs((double)candidate_speed(capture, scratch, first_index) - ball_speed) <=
                        tolerance &&
                    fabs((double)candidate_speed(capture, scratch, second_index) - ball_speed) <=
                        tolerance) {
                    onset_relative_ms = first_relative_ms;
                    onset_found = true;
                    break;
                }
            }
            if (!onset_found)
                onset_relative_ms = -3.2;
            double plateau_start_ms = onset_relative_ms - OPS_SZ_CLUB_PLATEAU_LOOKBACK_MS;
            double plateau_end_ms = onset_relative_ms - OPS_SZ_CLUB_PLATEAU_GUARD_MS;
            selected = quantile_pick_from_branch(capture,
                                                 scratch,
                                                 branch_count,
                                                 ball_time_us,
                                                 plateau_start_ms,
                                                 plateau_end_ms,
                                                 OPS_SZ_CLUB_PLATEAU_QUANTILE,
                                                 trace);
            if (selected != UINT16_MAX) {
                if (candidate_speed(capture, scratch, selected) >
                    ball_speed * OPS_SZ_CLUB_BALL_CONTAMINATION_RATIO) {
                    diagnostics->club_contamination_detected = true;
                    selected = legacy;
                    path = OPS_CLUB_PATH_CONTAMINATION_FALLBACK;
                } else {
                    path = OPS_CLUB_PATH_BRANCH_PLATEAU;
                }
            } else {
                selected = legacy;
            }
        }
    }

    diagnostics->club_path = path;
    diagnostics->club_fallback = path == OPS_CLUB_PATH_MAGNITUDE_FALLBACK ||
                                 path == OPS_CLUB_PATH_CONTAMINATION_FALLBACK ||
                                 (path == OPS_CLUB_PATH_NONE && selected != UINT16_MAX);
    if (selected == UINT16_MAX)
        return;
    diagnostics->club_stage_present = true;
    diagnostics->club_stage_speed_mph = candidate_speed(capture, scratch, selected);
    diagnostics->club_stage_time_us = candidate_time_us(capture, scratch, selected);
    diagnostics->club_stage_candidate_index = selected;
    diagnostics->club_stage_record_index = candidate_record_index(capture, scratch, selected);
    diagnostics->club_stage_peak_index = candidate_peak_index(capture, scratch, selected);
    set_speed_metric(&result->club_speed_mph,
                     candidate_speed(capture, scratch, selected),
                     OPS_METRIC_REASON_CLUB_SELECTED);
}

static void process_impact(const ops_capture_t *capture,
                           ops_shot_result_t *result,
                           ops_shot_diagnostics_t *diagnostics,
                           ops_shot_scratch_t *scratch,
                           const ops_algorithm_trace_t *trace) {
    if (!diagnostics->ball_stage_present) {
        set_impact_fallback(capture,
                            result,
                            diagnostics,
                            OPS_METRIC_REASON_IMPACT_NO_BALL);
        return;
    }

    uint16_t first_ball = UINT16_MAX;
    uint32_t service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        float candidate_speed_value = candidate_speed(capture, scratch, i);
        if (fabs((double)candidate_speed_value - diagnostics->ball_stage_speed_mph) >
            OPS_SZ_BALL_SPEED_MATCH_TOLERANCE_MPH)
            continue;
        uint32_t candidate_time = candidate_time_us(capture, scratch, i);
        uint32_t first_ball_time = candidate_time_us(capture, scratch, first_ball);
        if (first_ball == UINT16_MAX || candidate_time < first_ball_time ||
            (candidate_time == first_ball_time &&
             candidate_magnitude(capture, scratch, i) >
                 candidate_magnitude(capture, scratch, first_ball)))
            first_ball = i;
    }
    if (first_ball == UINT16_MAX) {
        set_impact_fallback(capture,
                            result,
                            diagnostics,
                            OPS_METRIC_REASON_IMPACT_NO_BALL);
        return;
    }

    uint32_t first_ball_time = candidate_time_us(capture, scratch, first_ball);
    bool have_eligible = false;
    bool have_nearby = false;
    for (uint16_t i = 0u; i < scratch->candidate_count; ++i) {
        service_checkpoint(trace, &service_remaining);
        if (i == first_ball)
            continue;
        float candidate_speed_value = candidate_speed(capture, scratch, i);
        uint32_t candidate_time = candidate_time_us(capture, scratch, i);
        if (candidate_time > first_ball_time)
            continue;
        uint32_t gap_us = first_ball_time - candidate_time;
        if (gap_us > 25000u ||
            candidate_speed_value < diagnostics->ball_stage_speed_mph * OPS_SZ_CLUB_MIN_RATIO ||
            candidate_speed_value > diagnostics->ball_stage_speed_mph * OPS_SZ_CLUB_MAX_RATIO ||
            candidate_speed_value >= candidate_speed(capture, scratch, first_ball) -
                                         OPS_SZ_CLUB_BALL_EXCLUSION_MPH)
            continue;
        have_eligible = true;
        if (diagnostics->club_stage_present &&
            fabs((double)candidate_speed_value - diagnostics->club_stage_speed_mph) <=
                OPS_SZ_IMPACT_CLUB_NEARBY_TOLERANCE_MPH)
            have_nearby = true;
    }
    if (!have_eligible) {
        set_impact_fallback(capture,
                            result,
                            diagnostics,
                            OPS_METRIC_REASON_IMPACT_NO_CLUB);
        return;
    }

    uint16_t last_club = UINT16_MAX;
    for (uint16_t index = 0u; index < scratch->candidate_count; ++index) {
        service_checkpoint(trace, &service_remaining);
        if (index == first_ball)
            continue;
        float candidate_speed_value = candidate_speed(capture, scratch, index);
        uint32_t index_time = candidate_time_us(capture, scratch, index);
        if (index_time > first_ball_time)
            continue;
        uint32_t gap_us = first_ball_time - index_time;
        if (gap_us > 25000u ||
            candidate_speed_value < diagnostics->ball_stage_speed_mph * OPS_SZ_CLUB_MIN_RATIO ||
            candidate_speed_value > diagnostics->ball_stage_speed_mph * OPS_SZ_CLUB_MAX_RATIO ||
            candidate_speed_value >= candidate_speed(capture, scratch, first_ball) -
                                         OPS_SZ_CLUB_BALL_EXCLUSION_MPH)
            continue;
        if (diagnostics->club_stage_present && have_nearby &&
            fabs((double)candidate_speed_value - diagnostics->club_stage_speed_mph) >
                OPS_SZ_IMPACT_CLUB_NEARBY_TOLERANCE_MPH)
            continue;
        uint32_t last_club_time = candidate_time_us(capture, scratch, last_club);
        if (index_time > last_club_time ||
            (index_time == last_club_time &&
             candidate_magnitude(capture, scratch, index) >
                 candidate_magnitude(capture, scratch, last_club)))
            last_club = index;
    }
    if (last_club == UINT16_MAX) {
        set_impact_fallback(capture,
                            result,
                            diagnostics,
                            OPS_METRIC_REASON_IMPACT_NO_CLUB);
        return;
    }
    double delta = (double)candidate_speed(capture, scratch, first_ball) -
                   (double)candidate_speed(capture, scratch, last_club);
    uint32_t last_club_time = candidate_time_us(capture, scratch, last_club);
    double gap_ms = ((double)first_ball_time - (double)last_club_time) /
                    1000.0;
    diagnostics->impact_speed_delta_mph = delta;
    diagnostics->impact_transition_gap_ms = gap_ms;
    diagnostics->impact_last_club_time_us = last_club_time;
    diagnostics->impact_first_ball_time_us = first_ball_time;
    if (delta < OPS_SZ_IMPACT_TRANSITION_MIN_DELTA_MPH) {
        set_impact_fallback(capture,
                            result,
                            diagnostics,
                            OPS_METRIC_REASON_IMPACT_DELTA);
        return;
    }

    double transition_time_us =
        ((double)first_ball_time + (double)last_club_time) /
        2.0;
    diagnostics->impact_stage_present = true;
    diagnostics->impact_transition_present = true;
    diagnostics->impact_stage_time_us = transition_time_us;
    diagnostics->impact_source = OPS_SOURCE_OPS243_SZ;
    diagnostics->impact_reason = OPS_METRIC_REASON_IMPACT_TRANSITION;
    metric_present(&result->impact_time_us,
                   transition_time_us,
                   OPS_METRIC_UNIT_US,
                   OPS_SOURCE_OPS243_SZ,
                   OPS_KIND_DERIVED_MEASUREMENT,
                   OPS_METRIC_REASON_IMPACT_TRANSITION);
}

static ops_process_status_t ops_process_sz_core(const ops_capture_t *capture,
                                                ops_club_type_t club_type,
                                                const ops_shot_config_t *config,
                                                ops_shot_scratch_t *scratch,
                                                ops_shot_result_t *result,
                                                ops_shot_diagnostics_t *diagnostics,
                                                const ops_algorithm_trace_t *trace) {
    if (diagnostics != NULL)
        *diagnostics = (ops_shot_diagnostics_t){0};
    if (result != NULL)
        result_init(result);
    if (scratch != NULL)
        *scratch = (ops_shot_scratch_t){0};
    if (capture == NULL || scratch == NULL || result == NULL || diagnostics == NULL) {
        if (diagnostics != NULL)
            diagnostics->rejection_reason = OPS_REJECT_NULL_INPUT;
        if (result != NULL)
            result_invalid(result);
        return OPS_PROCESS_STATUS_INVALID_ARGUMENT;
    }

    ops_shot_config_t effective_config;
    ops_shot_config_default(&effective_config);
    if (config != NULL && isfinite(config->max_club_window_ms) &&
        config->max_club_window_ms > 0.0f)
        effective_config.max_club_window_ms = config->max_club_window_ms;
    if (config != NULL)
        effective_config.allow_legacy_sparse_ball_selection =
            config->allow_legacy_sparse_ball_selection;
    if (config != NULL)
        effective_config.use_legacy_ball_selection =
            config->use_legacy_ball_selection;

    diagnostics->clipping_state = capture->clipping_known
                                      ? (capture->clipped ? OPS_CLIPPING_CLIPPED
                                                          : OPS_CLIPPING_CLEAN)
                                      : OPS_CLIPPING_UNKNOWN;

    if (!capture->valid) {
        diagnostics->rejection_reason = OPS_REJECT_CAPTURE_INVALID;
        result_invalid(result);
        return OPS_PROCESS_STATUS_INVALID_INPUT;
    }
    if (capture->sz_count == 0u || capture->sz_count > OPS_SZ_MAX_RECORDS) {
        diagnostics->rejection_reason = OPS_REJECT_RECORD_COUNT;
        result_invalid(result);
        return OPS_PROCESS_STATUS_INVALID_INPUT;
    }

    diagnostics->records_checked = capture->sz_count;
    double ignored_nonfinite = 0.0;
    uint32_t previous_time_us = 0u;
    for (uint16_t i = 0u; i < capture->sz_count; ++i) {
        const ops_sz_record_t *record = &capture->sz[i];
        if (record->speed_count == 0u || record->speed_count > OPS_SZ_MAX_PEAKS ||
            record->magnitude_count == 0u || record->magnitude_count > OPS_SZ_MAX_PEAKS ||
            record->speed_count != record->magnitude_count) {
            diagnostics->rejection_reason = OPS_REJECT_RECORD_SHAPE;
            result_invalid(result);
            return OPS_PROCESS_STATUS_INVALID_INPUT;
        }
        if (record->unit != OPS_UNIT_MPH) {
            diagnostics->rejection_reason = OPS_REJECT_UNSUPPORTED_UNIT;
            result_invalid(result);
            return OPS_PROCESS_STATUS_INVALID_INPUT;
        }
        if (i > 0u && record->time_offset_us < previous_time_us) {
            diagnostics->rejection_reason = OPS_REJECT_DECREASING_TIME;
            result_invalid(result);
            return OPS_PROCESS_STATUS_INVALID_INPUT;
        }
        previous_time_us = record->time_offset_us;
        for (uint8_t j = 0u; j < record->speed_count; ++j) {
            if (!isfinite(record->speed[j]) || !isfinite(record->magnitude[j])) {
                ++ignored_nonfinite;
            }
        }
    }
    diagnostics->ignored_nonfinite_count = ignored_nonfinite > UINT16_MAX
                                                ? UINT16_MAX
                                                : (uint16_t)ignored_nonfinite;
    if (ignored_nonfinite > 0.0) {
        diagnostics->rejection_reason = OPS_REJECT_NONFINITE_INPUT;
        result_invalid(result);
        return OPS_PROCESS_STATUS_INVALID_INPUT;
    }

    for (uint16_t i = 0u; i < capture->sz_count; ++i) {
        const ops_sz_record_t *record = &capture->sz[i];
        for (uint8_t j = 0u; j < record->speed_count; ++j) {
            float speed = record->speed[j];
            if (speed < 0.0f) {
                if (scratch->candidate_count >= OPS_SZ_MAX_CANDIDATES) {
                    diagnostics->rejection_reason = OPS_REJECT_SCRATCH_CAPACITY;
                    result_invalid(result);
                    return OPS_PROCESS_STATUS_OVERFLOW;
                }
#ifndef ESP_PLATFORM
                ops_sz_candidate_t *candidate =
                    &scratch->candidates[scratch->candidate_count++];
                candidate->speed_mph = -speed;
                candidate->magnitude = record->magnitude[j];
                candidate->time_offset_us = record->time_offset_us;
                candidate->record_index = i;
                candidate->peak_index = j;
                candidate->reserved = 0u;
#else
                ++scratch->candidate_count;
#endif
            } else if (speed == 0.0f) {
                ++diagnostics->ignored_zero_count;
            } else {
                ++diagnostics->ignored_direction_count;
            }
        }
#ifdef ESP_PLATFORM
        scratch->candidate_end_offsets[i] = scratch->candidate_count;
#endif
    }
    diagnostics->normalized_candidate_count = scratch->candidate_count;

    uint64_t stage_start = trace_now(trace);
    process_ball_stage(capture,
                       scratch,
                       result,
                       diagnostics,
                       trace,
                       effective_config.allow_legacy_sparse_ball_selection,
                       effective_config.use_legacy_ball_selection);
    trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "ball", trace_elapsed(trace, stage_start),
               diagnostics->normalized_candidate_count, 0);
    if (diagnostics->ball_stage_present) {
        stage_start = trace_now(trace);
        process_club_stage(capture,
                           scratch,
                           club_type,
                           effective_config.max_club_window_ms,
                           result,
                           diagnostics,
                           trace);
        trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "club", trace_elapsed(trace, stage_start),
                   diagnostics->club_branch_count, 0);
    }
    stage_start = trace_now(trace);
    process_impact(capture, result, diagnostics, scratch, trace);
    trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "impact", trace_elapsed(trace, stage_start),
               diagnostics->impact_stage_present ? 1u : 0u, 0);

    if (result->ball_speed_mph.present && result->club_speed_mph.present &&
        result->ball_speed_mph.value > 0.0 && result->club_speed_mph.value > 0.0) {
        metric_present(&result->smash_factor,
                       result->ball_speed_mph.value / result->club_speed_mph.value,
                       OPS_METRIC_UNIT_RATIO,
                       OPS_SOURCE_SZ_DERIVED,
                       OPS_KIND_DERIVED_MEASUREMENT,
                       OPS_METRIC_REASON_SMASH_DERIVED);
    }

    apply_speed_clipping(result, diagnostics);
    return OPS_PROCESS_STATUS_OK;
}

ops_process_status_t ops_process_sz_traced(const ops_capture_t *capture,
                                           ops_club_type_t club_type,
                                           const ops_shot_config_t *config,
                                           ops_shot_scratch_t *scratch,
                                           ops_shot_result_t *result,
                                           ops_shot_diagnostics_t *diagnostics,
                                           const ops_algorithm_trace_t *trace) {
    uint64_t trace_start = trace_now(trace);
    trace_emit(trace, OPS_ALGORITHM_TRACE_BEGIN, "sz_total", 0u,
               capture != NULL ? capture->sz_count : 0u, 0);
    ops_process_status_t status = ops_process_sz_core(
        capture, club_type, config, scratch, result, diagnostics, trace);
    trace_emit(trace, OPS_ALGORITHM_TRACE_END, "sz_total",
               trace_elapsed(trace, trace_start),
               diagnostics != NULL ? diagnostics->normalized_candidate_count : 0u,
               status);
    return status;
}

ops_process_status_t ops_process_sz(const ops_capture_t *capture,
                                    ops_club_type_t club_type,
                                    const ops_shot_config_t *config,
                                    ops_shot_scratch_t *scratch,
                                    ops_shot_result_t *result,
                                    ops_shot_diagnostics_t *diagnostics) {
    return ops_process_sz_traced(capture, club_type, config, scratch, result,
                                 diagnostics, NULL);
}
