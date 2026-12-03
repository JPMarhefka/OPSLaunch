/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"

#include <float.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define OPS_IQ_STANDARD_CAPACITY 100u
#define OPS_IQ_OVERLAP_PEAK_CAPACITY 400u
/* Shared work budget, rather than a callback per window/seed. At the
   measured 4096-point workload this bounds BLE/watchdog cooperation to about
   31 callbacks while avoiding a per-window tick delay. */
#define OPS_IQ_SERVICE_INTERVAL 131072u
#define OPS_IQ_WAVELENGTH_METERS 0.01243
#define OPS_IQ_MPS_TO_MPH 2.23694
#define OPS_IQ_PI 3.14159265358979323846
#define OPS_IQ_FFT_STAGE_COUNT 12u
#define OPS_IQ_COEFFICIENT_COUNT \
    (OPS_IQ_STANDARD_WINDOW_SAMPLES + 2u * OPS_IQ_FFT_STAGE_COUNT)


typedef struct {
    uint16_t bin;
    /* Squared magnitude is sufficient for local-max, threshold, ordering,
       and separation decisions.  Materialize the square root only when a
       retained outbound peak is copied to the compact work list. */
    double power;
    double magnitude;
} iq_peak_t;

#ifdef ESP_PLATFORM
#ifdef OPS_DEVICE_IQ_PROCESSOR
typedef ops_iq_float_sample_t iq_work_sample_t;
#define IQ_FILTERED_I(scratch) ((scratch)->iq_filtered_i)
#define IQ_FILTERED_Q(scratch) ((scratch)->iq_filtered_q)
#define IQ_WORK(scratch) ((scratch)->iq_work)
#else
typedef ops_spin_sample_t iq_work_sample_t;
#define IQ_FILTERED_I(scratch) ((scratch)->filtered_i)
#define IQ_FILTERED_Q(scratch) ((scratch)->filtered_q)
#define IQ_WORK(scratch) ((scratch)->work)
#endif
#else
typedef double iq_work_sample_t;
#define IQ_FILTERED_I(scratch) ((scratch)->filtered_i)
#define IQ_FILTERED_Q(scratch) ((scratch)->filtered_q)
#define IQ_WORK(scratch) ((scratch)->work)
#endif

typedef struct {
    double *hann;
    double *fft_step_real;
    double *fft_step_imag;
} iq_coefficient_cache_t;

static bool prepare_iq_coefficients(ops_spin_scratch_t *scratch,
                                    iq_coefficient_cache_t *coefficients) {
    if (scratch == NULL || coefficients == NULL)
        return false;
    *coefficients = (iq_coefficient_cache_t){0};
#if !defined(ESP_PLATFORM) || defined(OPS_DEVICE_IQ_PROCESSOR)
#ifdef ESP_PLATFORM
    coefficients->hann = scratch->iq_hann;
    coefficients->fft_step_real = scratch->iq_fft_step_real;
    coefficients->fft_step_imag = scratch->iq_fft_step_imag;
#else
    coefficients->hann = scratch->auxiliary;
    coefficients->fft_step_real = scratch->auxiliary +
                                  OPS_IQ_STANDARD_WINDOW_SAMPLES;
    coefficients->fft_step_imag = coefficients->fft_step_real +
                                  OPS_IQ_FFT_STAGE_COUNT;
#endif
    if (coefficients->hann == NULL || coefficients->fft_step_real == NULL ||
        coefficients->fft_step_imag == NULL)
        return false;

    for (uint32_t index = 0u; index < OPS_IQ_STANDARD_WINDOW_SAMPLES; ++index) {
        coefficients->hann[index] =
            0.5 * (1.0 - cos(OPS_IQ_PI * 2.0 * (double)index /
                              (double)(OPS_IQ_STANDARD_WINDOW_SAMPLES - 1u)));
    }
    uint32_t stage = 0u;
    for (uint16_t length = 2u; length <= OPS_IQ_FFT_SIZE; length <<= 1u) {
        iq_work_sample_t angle =
            (iq_work_sample_t)(-2.0 * OPS_IQ_PI / (double)length);
        coefficients->fft_step_real[stage] =
            (double)(iq_work_sample_t)cos((double)angle);
        coefficients->fft_step_imag[stage] =
            (double)(iq_work_sample_t)sin((double)angle);
        ++stage;
    }
    return stage == OPS_IQ_FFT_STAGE_COUNT;
#else
    (void)scratch;
    return false;
#endif
}

static void iq_metric_absent(ops_metric_t *metric,
                             ops_metric_unit_t unit,
                             ops_metric_source_t source,
                             ops_metric_kind_t kind,
                             ops_metric_validity_t validity,
                             ops_metric_reason_t reason) {
    *metric = (ops_metric_t){
        .present = false,
        .unit = unit,
        .source = source,
        .kind = kind,
        .validity = validity,
        .reason = reason,
    };
}

static void iq_metric_present(ops_metric_t *metric,
                              double value,
                              ops_metric_unit_t unit,
                              ops_metric_kind_t kind,
                              ops_metric_reason_t reason) {
    *metric = (ops_metric_t){
        .present = true,
        .value = value,
        .unit = unit,
        .source = OPS_SOURCE_OPS243_IQ,
        .kind = kind,
        .validity = OPS_VALIDITY_VALID,
        .reason = reason,
    };
}

static void iq_result_init(ops_shot_result_t *result) {
    *result = (ops_shot_result_t){0};
    iq_metric_absent(&result->ball_speed_mph,
                     OPS_METRIC_UNIT_MPH,
                     OPS_SOURCE_OPS243_IQ,
                     OPS_KIND_DERIVED_MEASUREMENT,
                     OPS_VALIDITY_INSUFFICIENT_DATA,
                     OPS_METRIC_REASON_NO_BALL);
    iq_metric_absent(&result->club_speed_mph,
                     OPS_METRIC_UNIT_MPH,
                     OPS_SOURCE_OPS243_IQ,
                     OPS_KIND_DERIVED_MEASUREMENT,
                     OPS_VALIDITY_INSUFFICIENT_DATA,
                     OPS_METRIC_REASON_NO_CLUB);
    iq_metric_absent(&result->impact_time_us,
                     OPS_METRIC_UNIT_US,
                     OPS_SOURCE_NONE,
                     OPS_KIND_UNAVAILABLE,
                     OPS_VALIDITY_UNAVAILABLE,
                     OPS_METRIC_REASON_TRIGGER_UNAVAILABLE);
    iq_metric_absent(&result->smash_factor,
                     OPS_METRIC_UNIT_RATIO,
                     OPS_SOURCE_OPS243_IQ,
                     OPS_KIND_DERIVED_MEASUREMENT,
                     OPS_VALIDITY_INSUFFICIENT_DATA,
                     OPS_METRIC_REASON_INSUFFICIENT_DATA);
}

static void iq_service(const ops_algorithm_trace_t *trace,
                       uint32_t *remaining) {
    if (trace == NULL || trace->service == NULL)
        return;
    if (*remaining == 0u) {
        trace->service(trace->context);
        *remaining = OPS_IQ_SERVICE_INTERVAL;
    }
    --*remaining;
}

static uint64_t iq_trace_now(const ops_algorithm_trace_t *trace) {
    return trace != NULL && trace->clock != NULL
               ? trace->clock(trace->context)
               : 0u;
}

static uint64_t iq_trace_elapsed(const ops_algorithm_trace_t *trace,
                                 uint64_t start) {
    if (trace == NULL || trace->clock == NULL)
        return UINT64_MAX;
    uint64_t now = trace->clock(trace->context);
    return now >= start ? now - start : UINT64_MAX;
}

static void iq_trace_accumulate(uint64_t *total, uint64_t elapsed) {
    if (total == NULL)
        return;
    if (elapsed == UINT64_MAX || *total == UINT64_MAX) {
        *total = UINT64_MAX;
        return;
    }
    if (UINT64_MAX - *total < elapsed) {
        *total = UINT64_MAX;
        return;
    }
    *total += elapsed;
}

static void iq_trace_emit(const ops_algorithm_trace_t *trace,
                          ops_algorithm_trace_event_type_t type,
                          const char *stage,
                          uint64_t elapsed_us,
                          uint32_t count,
                          int status) {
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

/* Capture samples are uint16_t and the 128-point FFT cannot overflow a
   finite double while squaring its bins.  Preserve the old hypot behavior
   for any non-finite scratch value so malformed test/diagnostic inputs keep
   the same rejection semantics. */
static double iq_power(iq_work_sample_t real, iq_work_sample_t imag) {
    double real_value = (double)real;
    double imag_value = (double)imag;
    if (!isfinite(real_value) || !isfinite(imag_value))
        return hypot(real_value, imag_value);
    return real_value * real_value + imag_value * imag_value;
}

static bool iq_power_near(double lhs, double rhs) {
    if (!isfinite(lhs) || !isfinite(rhs))
        return false;
    /* For the positive, ordinary power domain, an ordered binary64 key is a
       conservative superset of the old 32*epsilon*max(1,H) bound.  Keep the
       exact arithmetic fallback for sub-unit, negative, and non-IEEE values;
       this helper is also used by portable host diagnostics. */
    if (lhs >= 1.0 && rhs >= 1.0 && sizeof(double) == 8u &&
        FLT_RADIX == 2 && DBL_MANT_DIG == 53 && DBL_MAX_EXP == 1024) {
        uint64_t lhs_bits = 0u;
        uint64_t rhs_bits = 0u;
        memcpy(&lhs_bits, &lhs, sizeof(lhs_bits));
        memcpy(&rhs_bits, &rhs, sizeof(rhs_bits));
        uint64_t distance = lhs_bits >= rhs_bits
                                ? lhs_bits - rhs_bits
                                : rhs_bits - lhs_bits;
        /* 64 ULPs is deliberately wider than the historical 32-epsilon
           envelope, including the binade boundary at powers of two.  A true
           result still enters the original hypot comparison. */
        return distance <= 64u;
    }
    /* All callers have already established finiteness.  Preserve the exact
       ordered finite-value predicate for values outside that domain. */
    double lhs_abs = lhs < 0.0 ? -lhs : lhs;
    double rhs_abs = rhs < 0.0 ? -rhs : rhs;
    double scale = 1.0;
    if (lhs_abs > scale)
        scale = lhs_abs;
    if (rhs_abs > scale)
        scale = rhs_abs;
    double difference = lhs >= rhs ? lhs - rhs : rhs - lhs;
    return difference <= 32.0 * DBL_EPSILON * scale;
}

/* Squared-power comparisons are exact for ordinary separated bins.  When a
   power difference is within the binary64 rounding envelope, use the frozen
   hypot comparison so equal-rounded magnitudes, strict local-max ties, and
   the inclusive threshold retain their original behavior. */
static bool iq_local_max(iq_work_sample_t left_real,
                         iq_work_sample_t left_imag,
                         iq_work_sample_t current_real,
                         iq_work_sample_t current_imag,
                         iq_work_sample_t right_real,
                         iq_work_sample_t right_imag,
                         double left_power,
                         double current_power,
                         double right_power,
                         double *current_magnitude) {
    double threshold_power = OPS_IQ_MAGNITUDE_THRESHOLD *
                             OPS_IQ_MAGNITUDE_THRESHOLD;
    bool threshold_near = iq_power_near(current_power, threshold_power);
    /* A finite power that is clearly below the inclusive threshold cannot be
       a local max, regardless of either neighbor.  The existing near-bound
       predicate keeps threshold-adjacent values on the exact hypot path. */
    if (isfinite(current_power) && current_power < threshold_power &&
        !threshold_near)
        return false;
    bool fallback = !isfinite(left_power) || !isfinite(current_power) ||
                    !isfinite(right_power) || iq_power_near(current_power, left_power) ||
                    iq_power_near(current_power, right_power) || threshold_near;
    if (fallback) {
        double left_magnitude = hypot((double)left_real, (double)left_imag);
        double current = hypot((double)current_real, (double)current_imag);
        double right_magnitude = hypot((double)right_real, (double)right_imag);
        if (current_magnitude != NULL)
            *current_magnitude = current;
        return current > left_magnitude && current > right_magnitude &&
               current >= OPS_IQ_MAGNITUDE_THRESHOLD;
    }
    return current_power > left_power && current_power > right_power &&
           current_power >= threshold_power;
}

static void fft_in_place(iq_work_sample_t *real,
                         iq_work_sample_t *imag,
                         const iq_coefficient_cache_t *coefficients,
                         const ops_algorithm_trace_t *trace,
                         uint32_t *service_remaining) {
    uint16_t j = 0u;
    for (uint16_t i = 1u; i < OPS_IQ_FFT_SIZE; ++i) {
        uint16_t bit = OPS_IQ_FFT_SIZE >> 1u;
        while ((j & bit) != 0u) {
            j = (uint16_t)(j ^ bit);
            bit >>= 1u;
        }
        j = (uint16_t)(j ^ bit);
        if (i < j) {
            iq_work_sample_t swap = real[i];
            real[i] = real[j];
            real[j] = swap;
            swap = imag[i];
            imag[i] = imag[j];
            imag[j] = swap;
        }
        iq_service(trace, service_remaining);
    }
#if !defined(ESP_PLATFORM) || defined(OPS_DEVICE_IQ_PROCESSOR)
    uint32_t stage = 0u;
#else
    (void)coefficients;
#endif
    for (uint16_t length = 2u; length <= OPS_IQ_FFT_SIZE; length <<= 1u) {
        iq_work_sample_t step_real;
        iq_work_sample_t step_imag;
#if !defined(ESP_PLATFORM) || defined(OPS_DEVICE_IQ_PROCESSOR)
        step_real = (iq_work_sample_t)coefficients->fft_step_real[stage];
        step_imag = (iq_work_sample_t)coefficients->fft_step_imag[stage];
#else
        iq_work_sample_t angle =
            (iq_work_sample_t)(-2.0 * OPS_IQ_PI / (double)length);
        step_real = (iq_work_sample_t)cos((double)angle);
        step_imag = (iq_work_sample_t)sin((double)angle);
#endif
#if !defined(ESP_PLATFORM) || defined(OPS_DEVICE_IQ_PROCESSOR)
        ++stage;
#endif
        for (uint16_t base = 0u; base < OPS_IQ_FFT_SIZE; base += length) {
            iq_work_sample_t current_real = (iq_work_sample_t)1.0;
            iq_work_sample_t current_imag = (iq_work_sample_t)0.0;
            uint16_t half = (uint16_t)(length / 2u);
            for (uint16_t offset = 0u; offset < half; ++offset) {
                uint16_t even = (uint16_t)(base + offset);
                uint16_t odd = (uint16_t)(even + half);
                iq_work_sample_t product_real = current_real * real[odd] - current_imag * imag[odd];
                iq_work_sample_t product_imag = current_real * imag[odd] + current_imag * real[odd];
                iq_work_sample_t even_real = real[even];
                iq_work_sample_t even_imag = imag[even];
                real[even] = even_real + product_real;
                imag[even] = even_imag + product_imag;
                real[odd] = even_real - product_real;
                imag[odd] = even_imag - product_imag;
                iq_work_sample_t next_real = current_real * step_real - current_imag * step_imag;
                current_imag = current_real * step_imag + current_imag * step_real;
                current_real = next_real;
                iq_service(trace, service_remaining);
            }
        }
    }
}

static bool peak_better(iq_peak_t lhs, iq_peak_t rhs) {
    /* Retained ordering intentionally remains on the original hypot result.
       Power is only a rejection/pruning accelerator; it must not decide
       equal-rounded magnitudes or change the lower-bin tie winner. */
    return lhs.magnitude > rhs.magnitude ||
           (lhs.magnitude == rhs.magnitude && lhs.bin < rhs.bin);
}

static uint8_t collect_peaks(const iq_work_sample_t *real,
                             const iq_work_sample_t *imag,
                             uint16_t low,
                             uint16_t high,
                             bool outbound,
                             iq_peak_t peaks[3],
                             const ops_algorithm_trace_t *trace,
                             uint32_t *service_remaining,
                             uint32_t *power_evaluations) {
    uint8_t count = 0u;
    double left = 0.0;
    double current = 0.0;
    double right = 0.0;
    bool have_power_window = false;
    for (uint16_t bin = (uint16_t)(low + 1u); bin + 1u < high; ++bin) {
        iq_service(trace, service_remaining);

        /* Keep the first service callback before any power work, matching the
           original scan.  Each later iteration shifts the exact cached
           values after that iteration's service callback and evaluates only
           the newly exposed right neighbor.  A continue therefore still
           advances the rolling window at the next loop entry. */
        if (!have_power_window) {
            left = iq_power(real[bin - 1u], imag[bin - 1u]);
            current = iq_power(real[bin], imag[bin]);
            right = iq_power(real[bin + 1u], imag[bin + 1u]);
            have_power_window = true;
            if (power_evaluations != NULL)
                *power_evaluations += 3u;
        } else {
            left = current;
            current = right;
            right = iq_power(real[bin + 1u], imag[bin + 1u]);
            if (power_evaluations != NULL)
                ++*power_evaluations;
        }
        double current_magnitude = NAN;
        if (!iq_local_max(real[bin - 1u], imag[bin - 1u],
                          real[bin], imag[bin],
                          real[bin + 1u], imag[bin + 1u],
                          left, current, right,
                          &current_magnitude))
            continue;
        uint16_t mapped_bin = outbound ? bin : (uint16_t)(OPS_IQ_FFT_SIZE - bin);
        /* A clearly weaker candidate cannot enter the already full top-three
           list.  Near the weakest retained power, keep the original
           magnitude ordering by materializing the exact hypot value. */
        if (count == 3u && current < peaks[2].power &&
            !iq_power_near(current, peaks[2].power))
            continue;
        if (!isfinite(current_magnitude))
            current_magnitude = hypot((double)real[bin], (double)imag[bin]);
        iq_peak_t candidate = {
            .bin = mapped_bin,
            .power = current,
            .magnitude = current_magnitude,
        };
        bool separated = true;
        for (uint8_t index = 0u; index < count; ++index) {
            if (abs((int)peaks[index].bin - (int)mapped_bin) < 50) {
                separated = false;
                break;
            }
        }
        if (!separated)
            continue;
        uint8_t insertion = 0u;
        while (insertion < count && !peak_better(candidate, peaks[insertion]))
            ++insertion;
        if (count < 3u) {
            for (uint8_t index = count; index > insertion; --index)
                peaks[index] = peaks[index - 1u];
            peaks[insertion] = candidate;
            ++count;
        } else if (insertion < 3u) {
            for (uint8_t index = 2u; index > insertion; --index)
                peaks[index] = peaks[index - 1u];
            peaks[insertion] = candidate;
        }
    }
    return count;
}

static void process_window(const ops_capture_t *capture,
                           ops_spin_scratch_t *scratch,
                           uint32_t start,
                           uint32_t step,
                           bool retain_standard,
                           uint16_t *standard_count,
                           uint16_t *overlap_count,
                           const ops_algorithm_trace_t *trace,
                           const iq_coefficient_cache_t *coefficients,
                           uint32_t *service_remaining,
                           uint64_t *fft_elapsed,
                           uint64_t *peak_elapsed,
                           uint32_t *power_evaluations) {
    double sum_i = 0.0;
    double sum_q = 0.0;
    for (uint32_t index = 0u; index < OPS_IQ_STANDARD_WINDOW_SAMPLES; ++index) {
        sum_i += (double)capture->i[start + index];
        sum_q += (double)capture->q[start + index];
    }
    double mean_i = sum_i / (double)OPS_IQ_STANDARD_WINDOW_SAMPLES;
    double mean_q = sum_q / (double)OPS_IQ_STANDARD_WINDOW_SAMPLES;
    iq_work_sample_t *filtered_i = IQ_FILTERED_I(scratch);
    iq_work_sample_t *filtered_q = IQ_FILTERED_Q(scratch);
    iq_work_sample_t *work = IQ_WORK(scratch);
    for (uint32_t index = 0u; index < OPS_IQ_FFT_SIZE; ++index) {
        filtered_i[index] = (iq_work_sample_t)0.0;
        filtered_q[index] = (iq_work_sample_t)0.0;
    }
    for (uint32_t index = 0u; index < OPS_IQ_STANDARD_WINDOW_SAMPLES; ++index) {
        double hann;
#if !defined(ESP_PLATFORM) || defined(OPS_DEVICE_IQ_PROCESSOR)
        hann = coefficients->hann[index];
#else
        hann = 0.5 * (1.0 - cos(OPS_IQ_PI * 2.0 * (double)index /
                               (double)(OPS_IQ_STANDARD_WINDOW_SAMPLES - 1u)));
#endif
        filtered_i[index] = (iq_work_sample_t)(((double)capture->i[start + index] - mean_i) *
                                     (3.3 / 4096.0) * hann);
        filtered_q[index] = (iq_work_sample_t)(((double)capture->q[start + index] - mean_q) *
                                     (3.3 / 4096.0) * hann);
    }
    uint64_t stage_start = iq_trace_now(trace);
    fft_in_place(filtered_i,
                 filtered_q,
                 coefficients,
                 trace,
                 service_remaining);
    iq_trace_accumulate(fft_elapsed, iq_trace_elapsed(trace, stage_start));
    iq_peak_t outbound[3] = {0};
#if !defined(ESP_PLATFORM) || !defined(OPS_DEVICE_IQ_PROCESSOR)
    iq_peak_t inbound[3] = {0};
#endif
    stage_start = iq_trace_now(trace);
    uint8_t outbound_count = collect_peaks(filtered_i,
                                           filtered_q,
                                           150u,
                                           OPS_IQ_FFT_SIZE / 2u,
                                           true,
                                           outbound,
                                           trace,
                                           service_remaining,
                                           power_evaluations);
#if !defined(ESP_PLATFORM) || !defined(OPS_DEVICE_IQ_PROCESSOR)
    uint8_t inbound_count = collect_peaks(filtered_i,
                                          filtered_q,
                                          (uint16_t)(OPS_IQ_FFT_SIZE / 2u + 1u),
                                          (uint16_t)(OPS_IQ_FFT_SIZE - 150u),
                                          false,
                                          inbound,
                                          trace,
                                          service_remaining,
                                          power_evaluations);
#endif
    iq_trace_accumulate(peak_elapsed, iq_trace_elapsed(trace, stage_start));
    uint16_t standard_window = (uint16_t)(start / OPS_IQ_STANDARD_STEP_SAMPLES);
    uint16_t overlap_window = (uint16_t)(start / step);
    for (uint8_t index = 0u; index < outbound_count; ++index) {
        if (*overlap_count < OPS_IQ_OVERLAP_PEAK_CAPACITY) {
            uint16_t output = *overlap_count;
            work[300u + output] =
                (double)outbound[index].bin * (double)capture->sample_rate_hz /
                (double)OPS_IQ_FFT_SIZE * OPS_IQ_WAVELENGTH_METERS / 2.0 *
                OPS_IQ_MPS_TO_MPH;
            work[700u + output] =
                (iq_work_sample_t)outbound[index].magnitude;
            work[1100u + output] = (iq_work_sample_t)overlap_window;
            ++*overlap_count;
        }
        if (retain_standard && *standard_count < OPS_IQ_STANDARD_CAPACITY) {
            uint16_t output = *standard_count;
            work[output] =
                (double)outbound[index].bin * (double)capture->sample_rate_hz /
                (double)OPS_IQ_FFT_SIZE * OPS_IQ_WAVELENGTH_METERS / 2.0 *
                OPS_IQ_MPS_TO_MPH;
            work[100u + output] =
                (iq_work_sample_t)outbound[index].magnitude;
            work[200u + output] = (iq_work_sample_t)standard_window;
            ++*standard_count;
        }
    }
#if !defined(ESP_PLATFORM) || !defined(OPS_DEVICE_IQ_PROCESSOR)
    for (uint8_t index = 0u; index < inbound_count; ++index) {
        (void)inbound[index];
        /* The support-qualified compact result only uses outbound peaks. */
    }
#endif
}

static bool rounded_even(double value, int *rounded) {
    if (!isfinite(value) || rounded == NULL)
        return false;
    double lower = floor(value);
    double fraction = value - lower;
    if (fraction < 0.5)
        *rounded = (int)lower;
    else if (fraction > 0.5)
        *rounded = (int)(lower + 1.0);
    else {
        int candidate = (int)lower;
        *rounded = (candidate % 2 == 0) ? candidate : candidate + 1;
    }
    return true;
}

static double native_ball(const ops_spin_scratch_t *scratch,
                          uint16_t count) {
    const iq_work_sample_t *work = IQ_WORK(scratch);
    int buckets[OPS_IQ_STANDARD_CAPACITY] = {0};
    double bucket_values[OPS_IQ_STANDARD_CAPACITY] = {0};
    uint16_t bucket_count = 0u;
    for (uint16_t index = 0u; index < count; ++index) {
        int rounded = 0;
        double speed = (double)work[index];
        if (!rounded_even(speed, &rounded) || rounded < 0)
            continue;
        uint16_t bucket = UINT16_MAX;
        for (uint16_t candidate = 0u; candidate < bucket_count; ++candidate) {
            if ((int)bucket_values[candidate] == rounded) {
                bucket = candidate;
                break;
            }
        }
        if (bucket == UINT16_MAX && bucket_count < OPS_IQ_STANDARD_CAPACITY) {
            bucket = bucket_count++;
            bucket_values[bucket] = (double)rounded;
        }
        if (bucket != UINT16_MAX)
            ++buckets[bucket];
    }
    if (bucket_count == 0u)
        return NAN;
    int best_bucket = INT_MIN;
    bool have_frequent = false;
    for (uint16_t index = 0u; index < bucket_count; ++index) {
        if (buckets[index] >= 2 && (!have_frequent ||
                                    (int)bucket_values[index] > best_bucket)) {
            best_bucket = (int)bucket_values[index];
            have_frequent = true;
        }
    }
    if (!have_frequent) {
        for (uint16_t index = 0u; index < bucket_count; ++index)
            if ((int)bucket_values[index] > best_bucket)
                best_bucket = (int)bucket_values[index];
    }
    double selected = NAN;
    for (uint16_t index = 0u; index < count; ++index) {
        double speed = (double)work[index];
        if (fabs(speed - (double)best_bucket) <= 2.0 &&
            (!isfinite(selected) || speed > selected))
            selected = speed;
    }
    return selected;
}

static double overlap_club(const ops_spin_scratch_t *scratch,
                           uint16_t count,
                           double ball,
                           double ball_timestamp_ms,
                           uint16_t *selected_index) {
    const iq_work_sample_t *work = IQ_WORK(scratch);
    double fallback_speed = NAN;
    double fallback_magnitude = -DBL_MAX;
    if (selected_index != NULL)
        *selected_index = UINT16_MAX;
    for (uint16_t index = 0u; index < count; ++index) {
        double speed = (double)work[300u + index];
        double magnitude = (double)work[700u + index];
        double timestamp_ms = (double)work[1100u + index] *
                              (double)OPS_IQ_OVERLAP_STEP_SAMPLES /
                              (double)OPS_IQ_SAMPLE_RATE_HZ * 1000.0;
        if (timestamp_ms <= ball_timestamp_ms &&
            ball_timestamp_ms - timestamp_ms <= 100.0 &&
            speed >= ball * 0.67 && speed <= ball * 0.85 &&
            fabs(speed - ball) > 1.0 && magnitude > fallback_magnitude) {
            fallback_speed = speed;
            fallback_magnitude = magnitude;
            if (selected_index != NULL)
                *selected_index = index;
        }
    }
    return fallback_speed;
}

static bool support3(const ops_spin_scratch_t *scratch,
                     uint16_t count,
                     double ball,
                     uint32_t *observed_mask) {
    const iq_work_sample_t *work = IQ_WORK(scratch);
    uint32_t observed = 0u;
    for (uint16_t index = 0u; index < count; ++index) {
        double speed = (double)work[index];
        if (fabs(speed - ball) > OPS_IQ_SPEED_TOLERANCE_MPH)
            continue;
        uint16_t window = (uint16_t)work[200u + index];
        if (window < 32u)
            observed |= UINT32_C(1) << window;
    }
    uint16_t start = 0u;
    uint16_t length = 0u;
    for (uint16_t index = 0u; index < 32u; ++index) {
        if ((observed & (UINT32_C(1) << index)) == 0u)
            continue;
        uint16_t end = index;
        while (end + 1u < 32u &&
               (observed & (UINT32_C(1) << (end + 1u))) != 0u)
            ++end;
        uint16_t run_length = (uint16_t)(end - index + 1u);
        if (run_length >= OPS_IQ_MINIMUM_SUPPORT_WINDOWS &&
            (uint32_t)(end - index) >= OPS_IQ_MINIMUM_SUPPORT_SPAN_STEPS &&
            run_length > length) {
            start = index;
            length = run_length;
        }
        index = end;
    }
    (void)start;
    if (observed_mask != NULL)
        *observed_mask = observed;
    return length >= OPS_IQ_MINIMUM_SUPPORT_WINDOWS;
}

/* Confidence is an evidence score, not a calibrated probability.  The
   selected values above deliberately remain the sole product measurements;
   these helpers only inspect how many independent windows support them. */
static uint16_t iq_longest_run(uint32_t mask) {
    uint16_t longest = 0u;
    uint16_t run = 0u;
    for (uint16_t window = 0u; window < 32u; ++window) {
        if ((mask & (UINT32_C(1) << window)) != 0u) {
            ++run;
            if (run > longest)
                longest = run;
        } else {
            run = 0u;
        }
    }
    return longest;
}

static bool iq_club_role(double speed, double ball) {
    return isfinite(speed) && speed >= ball * 0.67 && speed <= ball * 0.85 &&
           fabs(speed - ball) > 1.0;
}

static uint16_t iq_competing_standard_support(const ops_spin_scratch_t *scratch,
                                              uint16_t count,
                                              double ball) {
    const iq_work_sample_t *work = IQ_WORK(scratch);
    double alternative = NAN;
    double alternative_magnitude = -DBL_MAX;
    for (uint16_t index = 0u; index < count; ++index) {
        double candidate = (double)work[index];
        double magnitude = (double)work[100u + index];
        if (isfinite(candidate) && isfinite(magnitude) &&
            fabs(candidate - ball) > OPS_IQ_SPEED_TOLERANCE_MPH &&
            !iq_club_role(candidate, ball) && magnitude > alternative_magnitude) {
            alternative = candidate;
            alternative_magnitude = magnitude;
        }
    }
    if (!isfinite(alternative))
        return 0u;
    uint32_t mask = 0u;
    for (uint16_t index = 0u; index < count; ++index) {
        double candidate = (double)work[index];
        uint16_t window = (uint16_t)work[200u + index];
        if (window < 32u && isfinite(candidate) &&
            fabs(candidate - alternative) <= OPS_IQ_SPEED_TOLERANCE_MPH)
            mask |= UINT32_C(1) << window;
    }
    uint16_t support = 0u;
    for (uint16_t window = 0u; window < 32u; ++window)
        support += (uint16_t)((mask >> window) & 1u);
    return support;
}

static uint16_t iq_overlap_support(const ops_spin_scratch_t *scratch,
                                   uint16_t count,
                                   double speed,
                                   double ball,
                                   bool require_club_role,
                                   double ball_timestamp_ms,
                                   uint16_t *independent_support) {
    const iq_work_sample_t *work = IQ_WORK(scratch);
    uint16_t matches = 0u;
    uint16_t independent = 0u;
    uint16_t last_window = UINT16_MAX;
    for (uint16_t index = 0u; index < count; ++index) {
        double candidate = (double)work[300u + index];
        uint16_t window = (uint16_t)work[1100u + index];
        double timestamp_ms = (double)window * (double)OPS_IQ_OVERLAP_STEP_SAMPLES /
                              (double)OPS_IQ_SAMPLE_RATE_HZ * 1000.0;
        if (!isfinite(candidate) || !isfinite(speed) ||
            fabs(candidate - speed) > OPS_IQ_SPEED_TOLERANCE_MPH ||
            (require_club_role &&
             (!iq_club_role(candidate, ball) || !isfinite(ball_timestamp_ms) ||
              timestamp_ms > ball_timestamp_ms || ball_timestamp_ms - timestamp_ms > 100.0)))
            continue;
        ++matches;
        if (last_window == UINT16_MAX || window >= (uint16_t)(last_window + 4u)) {
            ++independent;
            last_window = window;
        }
    }
    if (independent_support != NULL)
        *independent_support = independent;
    return matches;
}

static uint16_t iq_competing_club_support(const ops_spin_scratch_t *scratch,
                                          uint16_t count,
                                          double ball,
                                          double club,
                                          double ball_timestamp_ms) {
    const iq_work_sample_t *work = IQ_WORK(scratch);
    double alternative = NAN;
    double alternative_magnitude = -DBL_MAX;
    for (uint16_t index = 0u; index < count; ++index) {
        double candidate = (double)work[300u + index];
        uint16_t window = (uint16_t)work[1100u + index];
        double timestamp_ms = (double)window * (double)OPS_IQ_OVERLAP_STEP_SAMPLES /
                              (double)OPS_IQ_SAMPLE_RATE_HZ * 1000.0;
        if (iq_club_role(candidate, ball) &&
            fabs(candidate - club) > OPS_IQ_SPEED_TOLERANCE_MPH &&
            isfinite(ball_timestamp_ms) && timestamp_ms <= ball_timestamp_ms &&
            ball_timestamp_ms - timestamp_ms <= 100.0 &&
            (double)work[700u + index] > alternative_magnitude) {
            alternative = candidate;
            alternative_magnitude = (double)work[700u + index];
        }
    }
    if (!isfinite(alternative))
        return 0u;
    uint16_t strongest = 0u;
    uint16_t last_window = UINT16_MAX;
    for (uint16_t index = 0u; index < count; ++index) {
        double candidate = (double)work[300u + index];
        uint16_t window = (uint16_t)work[1100u + index];
        double timestamp_ms = (double)window * (double)OPS_IQ_OVERLAP_STEP_SAMPLES /
                              (double)OPS_IQ_SAMPLE_RATE_HZ * 1000.0;
        if (!iq_club_role(candidate, ball) ||
            fabs(candidate - alternative) > OPS_IQ_SPEED_TOLERANCE_MPH ||
            !isfinite(ball_timestamp_ms) || timestamp_ms > ball_timestamp_ms ||
            ball_timestamp_ms - timestamp_ms > 100.0)
            continue;
        if (last_window == UINT16_MAX || window >= (uint16_t)(last_window + 4u)) {
            ++strongest;
            last_window = window;
        }
    }
    return strongest;
}

static float iq_cap_confidence(float confidence,
                               const ops_capture_t *capture,
                               bool near_nyquist) {
    if (capture != NULL && !capture->clipping_known && confidence > 0.74f)
        confidence = 0.74f;
    if (near_nyquist && confidence > 0.50f)
        confidence = 0.50f;
    return confidence;
}

static bool iq_ball_confidence(const ops_spin_scratch_t *scratch,
                               uint16_t standard_count,
                               uint16_t overlap_count,
                               double ball,
                               const ops_capture_t *capture,
                               bool near_nyquist,
                               float *confidence,
                               uint32_t observed) {
    uint16_t support = 0u;
    for (uint16_t window = 0u; window < 32u; ++window)
        support += (uint16_t)((observed >> window) & 1u);
    uint16_t longest = iq_longest_run(observed);
    if (support < OPS_IQ_MINIMUM_SUPPORT_WINDOWS ||
        longest < OPS_IQ_MINIMUM_SUPPORT_WINDOWS)
        return false;
    uint16_t overlap_matches = iq_overlap_support(scratch, overlap_count, ball, ball, false,
                                                  0.0, NULL);
    if (overlap_matches == 0u)
        return false;
    float score = support >= 8u ? 0.90f : support >= 6u ? 0.82f :
                  support >= 5u ? 0.74f : support >= 4u ? 0.65f : 0.55f;
    if (longest < support && score > 0.72f)
        score = 0.72f;
    uint16_t competing = iq_competing_standard_support(scratch, standard_count, ball);
    if (competing >= 3u && score > 0.60f)
        score = 0.60f;
    else if (competing >= 2u && score > 0.70f)
        score = 0.70f;
    if (confidence != NULL)
        *confidence = iq_cap_confidence(score, capture, near_nyquist);
    return confidence != NULL;
}

static bool iq_club_confidence(const ops_spin_scratch_t *scratch,
                               uint16_t overlap_count,
                               double ball,
                               double club,
                               double ball_timestamp_ms,
                               uint16_t selected_index,
                               const ops_capture_t *capture,
                               bool near_nyquist,
                               float *confidence) {
    uint16_t independent = 0u;
    uint16_t matches = iq_overlap_support(scratch, overlap_count, club, ball, true,
                                          ball_timestamp_ms, &independent);
    if (matches == 0u || independent < 2u)
        return false;
    float score = independent >= 8u ? 0.90f : independent >= 5u ? 0.82f :
                  independent >= 4u ? 0.72f : independent >= 3u ? 0.60f : 0.45f;
    uint16_t competing = iq_competing_club_support(scratch, overlap_count, ball, club,
                                                   ball_timestamp_ms);
    if (competing >= 3u && score > 0.60f)
        score = 0.60f;
    else if (competing >= 2u && score > 0.70f)
        score = 0.70f;
    if (selected_index != UINT16_MAX) {
        const iq_work_sample_t *work = IQ_WORK(scratch);
        double club_time_ms = (double)(uint16_t)work[1100u + selected_index] *
                              (double)OPS_IQ_OVERLAP_STEP_SAMPLES /
                              (double)OPS_IQ_SAMPLE_RATE_HZ * 1000.0;
        double lag_ms = ball_timestamp_ms - club_time_ms;
        if (!isfinite(lag_ms) || lag_ms < 0.0 || lag_ms > 100.0)
            return false;
        if (lag_ms > 75.0 && score > 0.60f)
            score = 0.60f;
        else if (lag_ms > 50.0 && score > 0.72f)
            score = 0.72f;
    }
    if (confidence != NULL)
        *confidence = iq_cap_confidence(score, capture, near_nyquist);
    return confidence != NULL;
}

ops_iq_status_t ops_process_iq(const ops_capture_t *capture,
                               ops_spin_scratch_t *scratch,
                               ops_shot_result_t *result,
                               ops_iq_diagnostics_t *diagnostics,
                               const ops_algorithm_trace_t *trace) {
    if (result != NULL)
        iq_result_init(result);
    if (diagnostics != NULL)
        *diagnostics = (ops_iq_diagnostics_t){
            .source = OPS_SOURCE_OPS243_IQ,
            .sample_rate_hz = capture != NULL ? capture->sample_rate_hz : 0u,
        };
    if (diagnostics != NULL)
        ops_algorithm_timing_init(&diagnostics->timing,
                                  trace != NULL ? trace->capture_id : 0u);
    if (capture == NULL || scratch == NULL || result == NULL || diagnostics == NULL) {
        if (diagnostics != NULL)
            diagnostics->rejection_reason = OPS_IQ_REJECT_NULL_INPUT;
        return OPS_IQ_STATUS_INVALID_ARGUMENT;
    }
    diagnostics->complete = capture->i_count == OPS_IQ_SAMPLE_COUNT &&
                            capture->q_count == OPS_IQ_SAMPLE_COUNT;
    diagnostics->finite = true;
    diagnostics->i_valid = capture->i_valid;
    diagnostics->q_valid = capture->q_valid;
    diagnostics->clipping_known = capture->clipping_known;
    diagnostics->clipped = capture->clipped;
    if (!capture->valid) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_CAPTURE_INVALID;
        return OPS_IQ_STATUS_INVALID_INPUT;
    }
    if (!diagnostics->complete) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_SAMPLE_COUNT;
        return OPS_IQ_STATUS_INVALID_INPUT;
    }
    if (!capture->i_valid || !capture->q_valid) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_SOURCE_FLAGS;
        return OPS_IQ_STATUS_INVALID_INPUT;
    }
    if (capture->sample_rate_hz != OPS_IQ_SAMPLE_RATE_HZ) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_SAMPLE_METADATA;
        return OPS_IQ_STATUS_INVALID_INPUT;
    }
    if (capture->clipping_known && capture->clipped) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_KNOWN_CLIPPING;
        return OPS_IQ_STATUS_REJECTED;
    }
#ifdef ESP_PLATFORM
    if (IQ_FILTERED_I(scratch) == NULL || IQ_FILTERED_Q(scratch) == NULL ||
        IQ_WORK(scratch) == NULL) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_SCRATCH;
        return OPS_IQ_STATUS_INVALID_ARGUMENT;
    }
#ifdef OPS_DEVICE_IQ_PROCESSOR
    if (scratch->iq_hann == NULL || scratch->iq_fft_step_real == NULL ||
        scratch->iq_fft_step_imag == NULL) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_SCRATCH;
        return OPS_IQ_STATUS_INVALID_ARGUMENT;
    }
#endif
#endif

    uint16_t standard_count = 0u;
    uint16_t overlap_count = 0u;
    uint32_t service_remaining = OPS_IQ_SERVICE_INTERVAL;
    uint64_t fft_elapsed = 0u;
    uint64_t peak_elapsed = 0u;
    uint64_t coefficient_elapsed = 0u;
    uint32_t power_evaluations = 0u;
    iq_coefficient_cache_t coefficients;
    uint64_t iq_start = iq_trace_now(trace);
    iq_trace_emit(trace, OPS_ALGORITHM_TRACE_BEGIN, "iq_total", 0u,
                  capture->i_count, 0);
    uint64_t coefficient_start = iq_trace_now(trace);
    bool coefficients_ready = prepare_iq_coefficients(scratch, &coefficients);
    coefficient_elapsed = iq_trace_elapsed(trace, coefficient_start);
    if (coefficients_ready) {
        iq_trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "iq_coefficients",
                      coefficient_elapsed, OPS_IQ_COEFFICIENT_COUNT, 0);
    }
    for (uint32_t start = 0u;
         start + OPS_IQ_STANDARD_WINDOW_SAMPLES <= OPS_IQ_SAMPLE_COUNT;
         start += OPS_IQ_OVERLAP_STEP_SAMPLES) {
        process_window(capture,
                       scratch,
                       start,
                       OPS_IQ_OVERLAP_STEP_SAMPLES,
                       start % OPS_IQ_STANDARD_STEP_SAMPLES == 0u,
                       &standard_count,
                       &overlap_count,
                       trace,
                       coefficients_ready ? &coefficients : NULL,
                       &service_remaining,
                       &fft_elapsed,
                       &peak_elapsed,
                       &power_evaluations);
    }
    diagnostics->standard_window_count =
        (uint16_t)((OPS_IQ_SAMPLE_COUNT - OPS_IQ_STANDARD_WINDOW_SAMPLES) /
                       OPS_IQ_STANDARD_STEP_SAMPLES +
                   1u);
    diagnostics->overlap_window_count =
        (uint16_t)((OPS_IQ_SAMPLE_COUNT - OPS_IQ_STANDARD_WINDOW_SAMPLES) /
                       OPS_IQ_OVERLAP_STEP_SAMPLES +
                   1u);
    diagnostics->standard_peak_count = standard_count;
    diagnostics->overlap_peak_count = overlap_count;
    iq_trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "iq_fft", fft_elapsed,
                  diagnostics->overlap_window_count, 0);
    iq_trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "iq_peakscan", peak_elapsed,
                  power_evaluations, 0);
    double ball = native_ball(scratch, standard_count);
    if (!isfinite(ball) || ball <= 0.0) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_NO_BALL;
        iq_trace_emit(trace, OPS_ALGORITHM_TRACE_END, "iq_total",
                      iq_trace_elapsed(trace, iq_start), diagnostics->overlap_peak_count,
                      OPS_IQ_STATUS_REJECTED);
        return OPS_IQ_STATUS_REJECTED;
    }
    diagnostics->native_ball_speed_mph = ball;
    uint16_t timestamp_index = UINT16_MAX;
    double timestamp_magnitude = -DBL_MAX;
    double closest_distance = DBL_MAX;
    const iq_work_sample_t *work = IQ_WORK(scratch);
    for (uint16_t index = 0u; index < overlap_count; ++index) {
        double speed = (double)work[300u + index];
        double distance = fabs(speed - ball);
        if (distance <= OPS_IQ_SPEED_TOLERANCE_MPH &&
            (double)work[700u + index] > timestamp_magnitude) {
            timestamp_index = index;
            timestamp_magnitude = (double)work[700u + index];
        }
        if (distance < closest_distance) {
            closest_distance = distance;
            if (timestamp_index == UINT16_MAX)
                timestamp_index = index;
        }
    }
    if (timestamp_index == UINT16_MAX) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_NO_BALL;
        iq_trace_emit(trace, OPS_ALGORITHM_TRACE_END, "iq_total",
                      iq_trace_elapsed(trace, iq_start), diagnostics->overlap_peak_count,
                      OPS_IQ_STATUS_REJECTED);
        return OPS_IQ_STATUS_REJECTED;
    }
    diagnostics->ball_timestamp_ms = (double)work[1100u + timestamp_index] *
                                      (double)OPS_IQ_OVERLAP_STEP_SAMPLES /
                                      (double)capture->sample_rate_hz * 1000.0;
    uint32_t ball_support_mask = 0u;
    if (!support3(scratch, standard_count, ball, &ball_support_mask)) {
        diagnostics->rejection_reason = OPS_IQ_REJECT_NO_SUPPORT;
        iq_trace_emit(trace, OPS_ALGORITHM_TRACE_END, "iq_total",
                      iq_trace_elapsed(trace, iq_start), diagnostics->overlap_peak_count,
                      OPS_IQ_STATUS_REJECTED);
        return OPS_IQ_STATUS_REJECTED;
    }
    uint16_t selected_club_index = UINT16_MAX;
    double club = overlap_club(scratch,
                               overlap_count,
                               ball,
                               diagnostics->ball_timestamp_ms,
                               &selected_club_index);
    double nyquist = (double)capture->sample_rate_hz * OPS_IQ_WAVELENGTH_METERS /
                     4.0 * OPS_IQ_MPS_TO_MPH;
    diagnostics->near_nyquist = ball >= 0.9 * nyquist;
    float ball_confidence = 0.0f;
    bool have_ball_confidence = iq_ball_confidence(scratch,
                                                   standard_count,
                                                   overlap_count,
                                                   ball,
                                                   capture,
                                                   diagnostics->near_nyquist,
                                                   &ball_confidence,
                                                   ball_support_mask);
    iq_metric_present(&result->ball_speed_mph,
                      ball,
                      OPS_METRIC_UNIT_MPH,
                      OPS_KIND_DERIVED_MEASUREMENT,
                      OPS_METRIC_REASON_BALL_SELECTED);
    if (have_ball_confidence) {
        result->ball_speed_mph.confidence_present = true;
        result->ball_speed_mph.confidence = ball_confidence;
    }
    if (isfinite(club) && club > 0.0) {
        diagnostics->native_club_speed_mph = club;
        iq_metric_present(&result->club_speed_mph,
                          club,
                          OPS_METRIC_UNIT_MPH,
                          OPS_KIND_DERIVED_MEASUREMENT,
                          OPS_METRIC_REASON_CLUB_SELECTED);
        float club_confidence = 0.0f;
        bool have_club_confidence = iq_club_confidence(scratch,
                                                       overlap_count,
                                                       ball,
                                                       club,
                                                       diagnostics->ball_timestamp_ms,
                                                       selected_club_index,
                                                       capture,
                                                       diagnostics->near_nyquist,
                                                       &club_confidence);
        if (have_club_confidence) {
            result->club_speed_mph.confidence_present = true;
            result->club_speed_mph.confidence = club_confidence;
        }
        iq_metric_present(&result->smash_factor,
                          ball / club,
                          OPS_METRIC_UNIT_RATIO,
                          OPS_KIND_DERIVED_MEASUREMENT,
                          OPS_METRIC_REASON_SMASH_DERIVED);
        if (have_ball_confidence && have_club_confidence) {
            result->smash_factor.confidence_present = true;
            result->smash_factor.confidence = ball_confidence < club_confidence
                                                  ? ball_confidence : club_confidence;
        }
    }
    iq_trace_emit(trace, OPS_ALGORITHM_TRACE_END, "iq_total",
                  iq_trace_elapsed(trace, iq_start), diagnostics->overlap_peak_count,
                  OPS_IQ_STATUS_OK);
    return OPS_IQ_STATUS_OK;
}

#ifdef OPS_IQ_TEST_HOOKS
bool ops_iq_test_power_near(double lhs, double rhs) {
    return iq_power_near(lhs, rhs);
}

void ops_iq_test_accumulate(uint64_t *total, uint64_t elapsed) {
    iq_trace_accumulate(total, elapsed);
}

bool ops_iq_test_local_max(float left_real,
                           float left_imag,
                           float current_real,
                           float current_imag,
                           float right_real,
                           float right_imag) {
    double left_power = iq_power((iq_work_sample_t)left_real,
                                 (iq_work_sample_t)left_imag);
    double current_power = iq_power((iq_work_sample_t)current_real,
                                    (iq_work_sample_t)current_imag);
    double right_power = iq_power((iq_work_sample_t)right_real,
                                  (iq_work_sample_t)right_imag);
    return iq_local_max((iq_work_sample_t)left_real,
                        (iq_work_sample_t)left_imag,
                        (iq_work_sample_t)current_real,
                        (iq_work_sample_t)current_imag,
                        (iq_work_sample_t)right_real,
                        (iq_work_sample_t)right_imag,
                        left_power, current_power, right_power, NULL);
}

bool ops_iq_test_peak_better(uint16_t lhs_bin,
                             float lhs_real,
                             float lhs_imag,
                             uint16_t rhs_bin,
                             float rhs_real,
                             float rhs_imag) {
    iq_peak_t lhs = {
        .bin = lhs_bin,
        .power = iq_power((iq_work_sample_t)lhs_real,
                          (iq_work_sample_t)lhs_imag),
        .magnitude = hypot((double)lhs_real, (double)lhs_imag),
    };
    iq_peak_t rhs = {
        .bin = rhs_bin,
        .power = iq_power((iq_work_sample_t)rhs_real,
                          (iq_work_sample_t)rhs_imag),
        .magnitude = hypot((double)rhs_real, (double)rhs_imag),
    };
    return peak_better(lhs, rhs);
}
#endif
