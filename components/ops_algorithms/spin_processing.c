/* SPDX-License-Identifier: AGPL-3.0-or-later */

/*
 * Deterministic, fixed-memory port of the supplied OpenFlight V1
 * RollingBufferProcessor.detect_spin() envelope path.  The authoritative
 * numeric reference is recorded in docs/spin-pipeline-validation.md; this
 * file contains only the frozen envelope estimator and no runtime dependency.
 */

#include "ops_algorithms.h"

#include <float.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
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
                        uint32_t *remaining) {
    if (*remaining == 0u) {
        trace->service(trace->context);
        *remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    }
    --*remaining;
}

#define service_checkpoint(trace, remaining) \
    do { \
        if ((trace) != NULL && (trace)->service != NULL) \
            service_checkpoint_impl((trace), (remaining)); \
    } while (0)

static __attribute__((always_inline)) inline void
service_checkpoint_force(const ops_algorithm_trace_t *trace,
                         uint32_t *remaining) {
    if (trace != NULL && trace->service != NULL) {
        trace->service(trace->context);
        *remaining = OPS_ALGORITHM_SERVICE_INTERVAL;
    }
}

#ifdef ESP_PLATFORM
#define OPS_SPIN_AUXILIARY(scratch) ((scratch)->filtered_i)
#else
#define OPS_SPIN_AUXILIARY(scratch) ((scratch)->auxiliary)
#endif

#define SPIN_PI 3.141592653589793238462643383279502884
#define SPIN_MPS_TO_MPH 2.23694
#define SPIN_WAVELENGTH_M 0.01243
#define SPIN_BANDPASS_BW_HZ 700.0
#define SPIN_BANDPASS_ORDER 4u
#define SPIN_MIN_SEAM_HZ 33.0
#define SPIN_MAX_SEAM_HZ 200.0
#define SPIN_MIN_SAMPLES 600u
#define SPIN_SNR_HIGH 8.0
#define SPIN_SNR_MEDIUM 5.0
#define SPIN_SNR_MIN 2.5
#define SPIN_AUTOCORR_MIN 0.3
#define SPIN_MIN_CYCLES 2.0
#define SPIN_DC_LEAKAGE_BINS 1u
#define SPIN_LOW_BAND_SUSPECT_MAX_RPM 3100.0
#define SPIN_DETREND_POLY_ORDER 3u
#define SPIN_SIGNAL_LOSS_SMOOTH_SAMPLES 90u
#define SPIN_SIGNAL_LOSS_REF_SAMPLES 450u
#define SPIN_SIGNAL_LOSS_THRESHOLD 0.15
#define SPIN_SIGNAL_LOSS_HOLD_SAMPLES 150u
#define SPIN_UPPER_RAIL_BINS 2u
#define SPIN_PRIOR_MIN_RELATIVE_MAG 0.40
#define SPIN_PRIOR_MAX_RELATIVE_ERROR 0.55
#define SPIN_PRIOR_STRONGEST_FAR_ERROR 0.45
#define SPIN_HIGH_PRIOR_MIN_RPM 6000.0
#define SPIN_IMPLAUSIBLE_LOWER_RAIL_FRACTION 0.60
#define SPIN_LOWER_RAIL_RECOVERY_MIN_RELATIVE_MAG 0.20
#define SPIN_LOWER_RAIL_RECOVERY_MAX_RELATIVE_ERROR 0.35
#define SPIN_PHASE_ENV_SNR_MIN 1.75
#define SPIN_PHASE_SNR_MIN 2.5
#define SPIN_PHASE_AGREEMENT_PCT 10.0
#define SPIN_CONFIDENCE_HIGH 0.7
#define SPIN_FILTER_EDGE 27u
#define SPIN_FILTER_EXTENDED_COUNT (OPS_IQ_SAMPLE_COUNT + 2u * SPIN_FILTER_EDGE)

typedef struct {
    double re;
    double im;
} spin_complex_t;

typedef struct {
    double b0;
    double b1;
    double b2;
    double a1;
    double a2;
} spin_sos_t;

typedef struct {
    uint16_t index;
    double magnitude;
} spin_peak_t;

/* This workspace is overlaid on the ESP32 filtered-Q array after its final
   read.  Keeping candidate and spectrum storage together removes the large
   fixed arrays that otherwise become nested main-task stack frames. */
typedef struct {
    spin_peak_t peaks[OPS_SPIN_MAX_VALID_BINS];
    uint16_t indices[OPS_SPIN_MAX_VALID_BINS];
    uint16_t retained[OPS_SPIN_MAX_CANDIDATES];
    double frequencies[OPS_SPIN_MAX_VALID_BINS];
    double magnitudes[OPS_SPIN_MAX_VALID_BINS];
    uint16_t bins[OPS_SPIN_MAX_VALID_BINS];
} spin_workspace_t;

#ifdef ESP_PLATFORM
static spin_workspace_t *spin_workspace_for_scratch(ops_spin_scratch_t *scratch) {
    return (spin_workspace_t *)(void *)scratch->filtered_q;
}
#endif

typedef struct {
    bool valid;
    ops_spin_phase_method_t method;
    double rpm;
    double snr;
    double agreement_pct;
    bool at_lower_rail;
    bool at_upper_rail;
    bool confirmed;
} spin_phase_witness_t;

static spin_complex_t complex_add(spin_complex_t a, spin_complex_t b) {
    return (spin_complex_t){a.re + b.re, a.im + b.im};
}

static spin_complex_t complex_sub(spin_complex_t a, spin_complex_t b) {
    return (spin_complex_t){a.re - b.re, a.im - b.im};
}

static spin_complex_t complex_mul(spin_complex_t a, spin_complex_t b) {
    return (spin_complex_t){a.re * b.re - a.im * b.im,
                            a.re * b.im + a.im * b.re};
}

static spin_complex_t complex_scale(spin_complex_t a, double scale) {
    return (spin_complex_t){a.re * scale, a.im * scale};
}

static spin_complex_t complex_div(spin_complex_t numerator,
                                  spin_complex_t denominator) {
    double denominator_norm = denominator.re * denominator.re +
                              denominator.im * denominator.im;
    return (spin_complex_t){
        (numerator.re * denominator.re + numerator.im * denominator.im) /
            denominator_norm,
        (numerator.im * denominator.re - numerator.re * denominator.im) /
            denominator_norm,
    };
}

static spin_complex_t complex_sqrt(spin_complex_t value) {
    double magnitude = hypot(value.re, value.im);
    double real_part = sqrt(fmax(0.0, (magnitude + value.re) * 0.5));
    double imaginary_part = sqrt(fmax(0.0, (magnitude - value.re) * 0.5));
    if (value.im < 0.0)
        imaginary_part = -imaginary_part;
    return (spin_complex_t){real_part, imaginary_part};
}

static double complex_abs(spin_complex_t value) {
    return hypot(value.re, value.im);
}

static double ties_even(double value) {
    double lower;
    double fraction;
    if (!isfinite(value))
        return value;
    lower = floor(value);
    fraction = value - lower;
    if (fraction < 0.5)
        return lower;
    if (fraction > 0.5)
        return lower + 1.0;
    return fmod(fabs(lower), 2.0) == 0.0 ? lower : lower + 1.0;
}

static double median_positive(const double *values,
                              size_t count,
                              ops_spin_sample_t *scratch_values,
                              size_t scratch_capacity) {
    size_t live_count = 0u;
    if (values == NULL || scratch_values == NULL || scratch_capacity < count)
        return 0.0;
    for (size_t i = 0u; i < count; ++i) {
        if (values[i] > 0.0)
            scratch_values[live_count++] = values[i];
    }
    for (size_t i = 1u; i < live_count; ++i) {
        double value = scratch_values[i];
        size_t j = i;
        while (j > 0u && scratch_values[j - 1u] > value) {
            scratch_values[j] = scratch_values[j - 1u];
            --j;
        }
        scratch_values[j] = value;
    }
    if (live_count == 0u)
        return 0.0;
    if ((live_count & 1u) != 0u)
        return scratch_values[live_count / 2u];
    return 0.5 * (scratch_values[live_count / 2u - 1u] +
                  scratch_values[live_count / 2u]);
}

static void result_init(ops_spin_result_t *result) {
    memset(result, 0, sizeof(*result));
    result->unit = OPS_METRIC_UNIT_RPM;
    result->source = OPS_SOURCE_OPS243_IQ;
    result->kind = OPS_KIND_ESTIMATED;
    result->validity = OPS_VALIDITY_INSUFFICIENT_DATA;
    result->quality = OPS_SPIN_QUALITY_NONE;
    result->rejection_reason = OPS_SPIN_REJECT_NONE;
    result->selected_bin = UINT16_MAX;
    result->phase_method = OPS_SPIN_PHASE_NONE;
}

static void diagnostics_init(ops_spin_diagnostics_t *diagnostics) {
    memset(diagnostics, 0, sizeof(*diagnostics));
    diagnostics->rejection_reason = OPS_SPIN_REJECT_NONE;
}

static ops_spin_status_t reject_result(ops_spin_result_t *result,
                                       ops_spin_diagnostics_t *diagnostics,
                                       ops_spin_reject_reason_t reason,
                                       ops_metric_validity_t validity) {
    result->present = false;
    result->validity = validity;
    result->quality = OPS_SPIN_QUALITY_NONE;
    result->rejection_reason = reason;
    result->spin_rpm = 0.0;
    diagnostics->rejection_reason = reason;
    return validity == OPS_VALIDITY_INVALID_INPUT ? OPS_SPIN_STATUS_INVALID_INPUT
                                                  : OPS_SPIN_STATUS_REJECTED;
}

static bool design_spin_sos(double low,
                            double high,
                            spin_sos_t sections[4],
                            double diagnostics_sos[4][6]) {
    /* This is the order-4 Butterworth bandpass construction used by
       scipy.signal.butter(..., output="sos").  The analog prototype has
       poles at -exp(j*pi*m/8), m in {-3,-1,1,3}; the bilinear transform uses
       fs=2 because the input edges are normalized to Nyquist. */
    const double cos_pi_8 = 0.9238795325112867561281831893967882868224;
    const double sin_pi_8 = 0.3826834323650897717284599840303988667613;
    const double cos_3pi_8 = 0.3826834323650897717284599840303988667613;
    const double sin_3pi_8 = 0.9238795325112867561281831893967882868224;
    spin_complex_t prototype_a = {-cos_pi_8, sin_pi_8};
    spin_complex_t prototype_b = {-cos_3pi_8, sin_3pi_8};
    spin_complex_t prototypes[2] = {prototype_a, prototype_b};
    spin_complex_t roots[4];
    spin_complex_t all_poles[8];
    double prewarp_low;
    double prewarp_high;
    double bandwidth;
    double center;
    double gain_product;
    double gain;
    int section_order[4] = {0, 1, 2, 3};
    int zero_sign[4] = {0, 0, 0, 0};
    unsigned positive_zero_count = 4u;
    unsigned negative_zero_count = 4u;

    if (!isfinite(low) || !isfinite(high) || low <= 0.0 || high >= 1.0 || low >= high)
        return false;
    prewarp_low = 4.0 * tan(SPIN_PI * low * 0.5);
    prewarp_high = 4.0 * tan(SPIN_PI * high * 0.5);
    bandwidth = prewarp_high - prewarp_low;
    center = sqrt(prewarp_low * prewarp_high);
    if (!isfinite(bandwidth) || !isfinite(center) || bandwidth <= 0.0 || center <= 0.0)
        return false;

    for (size_t prototype_index = 0u; prototype_index < 2u; ++prototype_index) {
        spin_complex_t prototype = prototypes[prototype_index];
        spin_complex_t scaled = complex_scale(prototype, bandwidth * 0.5);
        spin_complex_t discriminant = complex_sub(complex_mul(scaled, scaled),
                                                  (spin_complex_t){center * center, 0.0});
        spin_complex_t root = complex_sqrt(discriminant);
        spin_complex_t analog_first = complex_add(scaled, root);
        spin_complex_t analog_second = complex_sub(scaled, root);
        spin_complex_t first = complex_div(
            complex_add((spin_complex_t){4.0, 0.0}, analog_first),
            complex_sub((spin_complex_t){4.0, 0.0}, analog_first));
        spin_complex_t second = complex_div(
            complex_add((spin_complex_t){4.0, 0.0}, analog_second),
            complex_sub((spin_complex_t){4.0, 0.0}, analog_second));
        if (first.im < 0.0) {
            first.im = -first.im;
            second.im = -second.im;
        }
        /* Keep the smaller-radius root first, matching scipy's SOS order. */
        if (complex_abs(first) <= complex_abs(second)) {
            roots[prototype_index * 2u] = first;
            roots[prototype_index * 2u + 1u] = second;
        } else {
            roots[prototype_index * 2u] = second;
            roots[prototype_index * 2u + 1u] = first;
        }
        all_poles[prototype_index * 4u] = analog_first;
        all_poles[prototype_index * 4u + 1u] = (spin_complex_t){analog_first.re,
                                                                  -analog_first.im};
        all_poles[prototype_index * 4u + 2u] = analog_second;
        all_poles[prototype_index * 4u + 3u] = (spin_complex_t){analog_second.re,
                                                                  -analog_second.im};
    }

    /* Compute k_z = BW^4 * prod(4-z)/prod(4-p), with four analog zeros at 0. */
    spin_complex_t denominator = {1.0, 0.0};
    for (size_t i = 0u; i < 8u; ++i)
        denominator = complex_mul(denominator,
                                  complex_sub((spin_complex_t){4.0, 0.0}, all_poles[i]));
    gain_product = 256.0 / denominator.re;
    gain = bandwidth * bandwidth * bandwidth * bandwidth * gain_product;
    if (!isfinite(gain) || gain <= 0.0)
        return false;

    /* Match scipy's deterministic SOS row order (smallest pole radius first)
       and pair each row with its nearest remaining real zero. */
    for (unsigned pick = 0u; pick < 4u; ++pick) {
        int selected = -1;
        double selected_radius = DBL_MAX;
        for (unsigned candidate = 0u; candidate < 4u; ++candidate) {
            bool already = false;
            for (unsigned prior = 0u; prior < pick; ++prior) {
                if (section_order[prior] == (int)candidate) {
                    already = true;
                    break;
                }
            }
            if (already)
                continue;
            double radius = complex_abs(roots[candidate]);
            if (radius < selected_radius) {
                selected_radius = radius;
                selected = (int)candidate;
            }
        }
        section_order[pick] = selected;
    }
    for (unsigned reverse = 4u; reverse-- > 0u;) {
        int index = section_order[reverse];
        spin_complex_t pole = roots[index];
        double plus_distance = hypot(pole.re - 1.0, pole.im);
        double minus_distance = hypot(pole.re + 1.0, pole.im);
        if (positive_zero_count >= 2u &&
            (negative_zero_count < 2u || plus_distance <= minus_distance)) {
            zero_sign[index] = 1;
            positive_zero_count -= 2u;
        } else {
            zero_sign[index] = -1;
            if (negative_zero_count < 2u)
                return false;
            negative_zero_count -= 2u;
        }
    }

    for (size_t i = 0u; i < 4u; ++i) {
        int index = section_order[i];
        spin_complex_t pole = roots[index];
        double sign = (double)zero_sign[index];
        sections[i].b0 = i == 0u ? gain : 1.0;
        sections[i].b1 = (i == 0u ? gain : 1.0) * (-2.0 * sign);
        sections[i].b2 = i == 0u ? gain : 1.0;
        sections[i].a1 = -2.0 * pole.re;
        sections[i].a2 = pole.re * pole.re + pole.im * pole.im;
        diagnostics_sos[i][0] = sections[i].b0;
        diagnostics_sos[i][1] = sections[i].b1;
        diagnostics_sos[i][2] = sections[i].b2;
        diagnostics_sos[i][3] = 1.0;
        diagnostics_sos[i][4] = sections[i].a1;
        diagnostics_sos[i][5] = sections[i].a2;
    }
    return true;
}

static void section_initial_state(const spin_sos_t *section,
                                  double scale,
                                  double *state_1,
                                  double *state_2) {
    double b0 = section->b0;
    double b1 = section->b1;
    double b2 = section->b2;
    double a1 = section->a1;
    double a2 = section->a2;
    double first_rhs = b1 - a1 * b0;
    double second_rhs = b2 - a2 * b0;
    double denominator = 1.0 + a1 + a2;
    double first = denominator != 0.0 ?
                       (first_rhs + second_rhs) / denominator : 0.0;
    *state_1 = scale * first;
    *state_2 = scale * (second_rhs - a2 * first);
}

static double sosfilt_step(const spin_sos_t *section,
                           double input,
                           double *state_1,
                           double *state_2) {
    double output = section->b0 * input + *state_1;
    double next_1 = section->b1 * input - section->a1 * output + *state_2;
    double next_2 = section->b2 * input - section->a2 * output;
    *state_1 = next_1;
    *state_2 = next_2;
    return output;
}

static bool sosfiltfilt_real(const spin_sos_t sections[4],
                             const ops_spin_sample_t *input,
                             ops_spin_sample_t *extended,
                             ops_spin_sample_t *output,
                             const ops_algorithm_trace_t *trace,
                             uint32_t *service_remaining) {
    double state_1[4];
    double state_2[4];
    double scale = 1.0;
    const size_t length = OPS_IQ_SAMPLE_COUNT;
    const size_t extended_length = SPIN_FILTER_EXTENDED_COUNT;
    if (input == NULL || extended == NULL || output == NULL)
        return false;

    for (size_t i = 0u; i < length; ++i) {
        service_checkpoint(trace, service_remaining);
        extended[SPIN_FILTER_EDGE + i] = input[i];
    }
    for (size_t i = 0u; i < SPIN_FILTER_EDGE; ++i) {
        service_checkpoint(trace, service_remaining);
        extended[SPIN_FILTER_EDGE - 1u - i] =
            2.0 * input[0] - input[i + 1u];
        extended[SPIN_FILTER_EDGE + length + i] =
            2.0 * input[length - 1u] - input[length - 2u - i];
    }

    for (size_t section = 0u; section < 4u; ++section) {
        double denominator_sum = 1.0 + sections[section].a1 + sections[section].a2;
        double numerator_sum = sections[section].b0 + sections[section].b1 +
                               sections[section].b2;
        section_initial_state(&sections[section],
                              scale * extended[0],
                              &state_1[section],
                              &state_2[section]);
        scale *= numerator_sum / denominator_sum;
    }
    for (size_t n = 0u; n < extended_length; ++n) {
        service_checkpoint(trace, service_remaining);
        double value = extended[n];
        for (size_t section = 0u; section < 4u; ++section)
            value = sosfilt_step(&sections[section], value,
                                 &state_1[section], &state_2[section]);
        extended[n] = value;
    }

    /* Keep each I/Q filter pass cooperative even when its complete forward
       pass is shorter than the normal shared service interval. */
    service_checkpoint_force(trace, service_remaining);

    scale = 1.0;
    for (size_t section = 0u; section < 4u; ++section) {
        double denominator_sum = 1.0 + sections[section].a1 + sections[section].a2;
        double numerator_sum = sections[section].b0 + sections[section].b1 +
                               sections[section].b2;
        section_initial_state(&sections[section],
                              scale * extended[extended_length - 1u],
                              &state_1[section],
                              &state_2[section]);
        scale *= numerator_sum / denominator_sum;
    }
    for (size_t n = 0u; n < extended_length; ++n) {
        service_checkpoint(trace, service_remaining);
        size_t index = extended_length - 1u - n;
        double value = extended[index];
        for (size_t section = 0u; section < 4u; ++section)
            value = sosfilt_step(&sections[section], value,
                                 &state_1[section], &state_2[section]);
        extended[index] = value;
    }
    for (size_t i = 0u; i < length; ++i) {
        service_checkpoint(trace, service_remaining);
        output[i] = extended[SPIN_FILTER_EDGE + i];
    }
    return true;
}

static double moving_average_same(const ops_spin_sample_t *values,
                                  size_t count,
                                  size_t index,
                                  size_t kernel_size) {
    size_t center = (kernel_size - 1u) / 2u;
    size_t full_index = index + center;
    double total = 0.0;
    size_t first = full_index >= kernel_size ? full_index - kernel_size + 1u : 0u;
    size_t last = full_index < count ? full_index : count - 1u;
    if (count == 0u)
        return 0.0;
    for (size_t k = first; k <= last; ++k)
        total += values[k];
    return total / (double)kernel_size;
}

static size_t signal_end_sample(const ops_spin_sample_t *envelope,
                                size_t start_sample,
                                ops_spin_sample_t *auxiliary) {
    size_t tail_count;
    double reference;
    unsigned below_run = 0u;
    if (start_sample >= OPS_IQ_SAMPLE_COUNT)
        return OPS_IQ_SAMPLE_COUNT;
    tail_count = OPS_IQ_SAMPLE_COUNT - start_sample;
    if (tail_count < SPIN_SIGNAL_LOSS_REF_SAMPLES)
        return OPS_IQ_SAMPLE_COUNT;

    for (size_t i = 0u; i < tail_count; ++i)
        auxiliary[i] = moving_average_same(envelope + start_sample,
                                            tail_count,
                                            i,
                                            SPIN_SIGNAL_LOSS_SMOOTH_SAMPLES);
    for (size_t i = 1u; i < SPIN_SIGNAL_LOSS_REF_SAMPLES; ++i) {
        double value = auxiliary[i];
        size_t j = i;
        while (j > 0u && auxiliary[j - 1u] > value) {
            auxiliary[j] = auxiliary[j - 1u];
            --j;
        }
        auxiliary[j] = value;
    }
    reference = (SPIN_SIGNAL_LOSS_REF_SAMPLES & 1u) != 0u
                    ? auxiliary[SPIN_SIGNAL_LOSS_REF_SAMPLES / 2u]
                    : 0.5 * (auxiliary[SPIN_SIGNAL_LOSS_REF_SAMPLES / 2u - 1u] +
                              auxiliary[SPIN_SIGNAL_LOSS_REF_SAMPLES / 2u]);
    if (reference <= 0.0)
        return OPS_IQ_SAMPLE_COUNT;
    /* Restore the moving-average values after using the tail of auxiliary as
       a fixed-size median workspace. */
    for (size_t i = 0u; i < tail_count; ++i)
        auxiliary[i] = moving_average_same(envelope + start_sample,
                                           tail_count,
                                           i,
                                           SPIN_SIGNAL_LOSS_SMOOTH_SAMPLES);
    for (size_t i = 0u; i < tail_count; ++i) {
        if (auxiliary[i] < reference * SPIN_SIGNAL_LOSS_THRESHOLD)
            ++below_run;
        else
            below_run = 0u;
        if (below_run >= SPIN_SIGNAL_LOSS_HOLD_SAMPLES)
            return start_sample + i - SPIN_SIGNAL_LOSS_HOLD_SAMPLES + 1u;
    }
    return OPS_IQ_SAMPLE_COUNT;
}

static void fit_poly3(const ops_spin_sample_t *values,
                      size_t count,
                      double coefficients[4]) {
    double matrix[4][5] = {{0.0}};
    if (count == 0u) {
        memset(coefficients, 0, sizeof(double) * 4u);
        return;
    }
    for (size_t row = 0u; row < 4u; ++row) {
        for (size_t col = 0u; col < 4u; ++col) {
            double total = 0.0;
            for (size_t n = 0u; n < count; ++n) {
                double x = count > 1u ?
                               2.0 * (double)n / (double)(count - 1u) - 1.0 : 0.0;
                total += pow(x, (double)(row + col));
            }
            matrix[row][col] = total;
        }
        double total = 0.0;
        for (size_t n = 0u; n < count; ++n)
            total += values[n] * pow(count > 1u ?
                                         2.0 * (double)n / (double)(count - 1u) - 1.0 :
                                         0.0,
                                     (double)row);
        matrix[row][4] = total;
    }
    for (size_t pivot = 0u; pivot < 4u; ++pivot) {
        size_t best = pivot;
        for (size_t row = pivot + 1u; row < 4u; ++row) {
            if (fabs(matrix[row][pivot]) > fabs(matrix[best][pivot]))
                best = row;
        }
        if (best != pivot) {
            for (size_t col = pivot; col < 5u; ++col) {
                double swap = matrix[pivot][col];
                matrix[pivot][col] = matrix[best][col];
                matrix[best][col] = swap;
            }
        }
        if (fabs(matrix[pivot][pivot]) <= DBL_MIN) {
            memset(coefficients, 0, sizeof(double) * 4u);
            return;
        }
        for (size_t row = pivot + 1u; row < 4u; ++row) {
            double factor = matrix[row][pivot] / matrix[pivot][pivot];
            for (size_t col = pivot; col < 5u; ++col)
                matrix[row][col] -= factor * matrix[pivot][col];
        }
    }
    for (size_t row = 4u; row-- > 0u;) {
        double value = matrix[row][4];
        for (size_t col = row + 1u; col < 4u; ++col)
            value -= matrix[row][col] * coefficients[col];
        coefficients[row] = value / matrix[row][row];
    }
}

static double eval_poly3(const double coefficients[4], double x) {
    /* fit_poly3 stores the normalized-basis coefficients in ascending order. */
    return ((coefficients[3] * x + coefficients[2]) * x + coefficients[1]) * x +
           coefficients[0];
}

static void normalized_poly3_to_raw(const double normalized[4],
                                    size_t count,
                                    double raw[4]) {
    double alpha = count > 1u ? 2.0 / (double)(count - 1u) : 0.0;
    double beta = count > 1u ? -1.0 : 0.0;
    double alpha2 = alpha * alpha;
    double alpha3 = alpha2 * alpha;
    double beta2 = beta * beta;
    double beta3 = beta2 * beta;
    /* Return the NumPy/polyfit convention: x^3, x^2, x, constant. */
    raw[0] = normalized[3] * alpha3;
    raw[1] = 3.0 * normalized[3] * alpha2 * beta + normalized[2] * alpha2;
    raw[2] = 3.0 * normalized[3] * alpha * beta2 +
             2.0 * normalized[2] * alpha * beta + normalized[1] * alpha;
    raw[3] = normalized[3] * beta3 + normalized[2] * beta2 +
             normalized[1] * beta + normalized[0];
}

static void apply_hann(ops_spin_sample_t *values, size_t count) {
    if (count <= 1u) {
        if (count == 1u)
            values[0] = 0.0;
        return;
    }
    for (size_t n = 0u; n < count; ++n)
        values[n] *= 0.5 * (1.0 - cos(2.0 * SPIN_PI * (double)n /
                                      (double)(count - 1u)));
}

static double dft_magnitude(const ops_spin_sample_t *values,
                            size_t count,
                            unsigned bin,
                            unsigned fft_size,
                            const ops_algorithm_trace_t *trace,
                            uint32_t *service_remaining) {
    double real_sum = 0.0;
    double imaginary_sum = 0.0;
    double phase_step = 2.0 * SPIN_PI * (double)bin / (double)fft_size;
    double step_real = cos(phase_step);
    double step_imaginary = sin(phase_step);
    double phase_real = 1.0;
    double phase_imaginary = 0.0;
    for (size_t n = 0u; n < count; ++n) {
        service_checkpoint(trace, service_remaining);
        real_sum += values[n] * phase_real;
        imaginary_sum -= values[n] * phase_imaginary;
        double next_real = phase_real * step_real - phase_imaginary * step_imaginary;
        double next_imaginary = phase_real * step_imaginary +
                                phase_imaginary * step_real;
        phase_real = next_real;
        phase_imaginary = next_imaginary;
    }
    return hypot(real_sum, imaginary_sum);
}

static void valid_bins(double *frequencies,
                       double *magnitudes,
                       uint16_t *bins,
                       uint16_t *count,
                       const ops_spin_sample_t *values,
                       size_t sample_count,
                       const ops_algorithm_trace_t *trace,
                       uint32_t *service_remaining) {
    uint16_t used = 0u;
    for (unsigned bin = 1u; bin < OPS_SPIN_FFT_SIZE / 2u; ++bin) {
        service_checkpoint(trace, service_remaining);
        double frequency = (double)bin * (double)OPS_SPIN_SAMPLE_RATE_HZ /
                           (double)OPS_SPIN_FFT_SIZE;
        if (frequency < SPIN_MIN_SEAM_HZ || frequency > SPIN_MAX_SEAM_HZ)
            continue;
        if (used >= OPS_SPIN_MAX_VALID_BINS)
            break;
        bins[used] = (uint16_t)bin;
        frequencies[used] = frequency;
        magnitudes[used] = dft_magnitude(values, sample_count, bin,
                                         OPS_SPIN_FFT_SIZE, trace,
                                         service_remaining);
        ++used;
    }
    *count = used;
    if (used > 0u) {
        unsigned leakage = SPIN_DC_LEAKAGE_BINS < used ? SPIN_DC_LEAKAGE_BINS : used - 1u;
        for (unsigned i = 0u; i < leakage; ++i)
            magnitudes[i] = 0.0;
    }
}

/* Match scipy.signal.find_peaks(..., distance=2): a plateau contributes its
   floor-middle index, and smaller peaks closer than the distance are removed
   first.  The frozen FFT magnitudes normally have no plateaus, but retaining
   this exact edge behavior keeps candidate diagnostics deterministic. */
static uint16_t scipy_peaks_distance_two(const double *magnitudes,
                                          uint16_t count,
                                          uint16_t *peaks) {
    uint16_t raw_count = 0u;
    uint16_t kept = 0u;
    uint16_t i = 1u;
    while (i + 1u < count) {
        uint16_t start = i;
        uint16_t end = i;
        while (end + 1u < count && magnitudes[end + 1u] == magnitudes[start])
            ++end;
        if (magnitudes[start] > magnitudes[start - 1u] &&
            end + 1u < count && magnitudes[end] > magnitudes[end + 1u]) {
            peaks[raw_count++] = (uint16_t)((start + end) / 2u);
        }
        i = (uint16_t)(end + 1u);
    }
    /* SciPy's distance pass processes strongest peaks first.  A distance of
       two only conflicts for adjacent indices; sorting here also documents
       the tie rule used by this bounded port. */
    for (uint16_t n = 1u; n < raw_count; ++n) {
        uint16_t value = peaks[n];
        uint16_t j = n;
        while (j > 0u &&
               (magnitudes[peaks[j - 1u]] < magnitudes[value] ||
                (magnitudes[peaks[j - 1u]] == magnitudes[value] &&
                 peaks[j - 1u] > value))) {
            peaks[j] = peaks[j - 1u];
            --j;
        }
        peaks[j] = value;
    }
    for (uint16_t n = 0u; n < raw_count; ++n) {
        bool conflict = false;
        for (uint16_t j = 0u; j < kept; ++j) {
            uint16_t left = peaks[j] > peaks[n] ? peaks[j] - peaks[n] : peaks[n] - peaks[j];
            if (left < 2u) {
                conflict = true;
                break;
            }
        }
        if (!conflict)
            peaks[kept++] = peaks[n];
    }
    return kept;
}

static uint16_t strongest_index(const double *magnitudes, uint16_t count) {
    uint16_t selected = 0u;
    for (uint16_t i = 1u; i < count; ++i) {
        if (magnitudes[i] > magnitudes[selected])
            selected = i;
    }
    return selected;
}

static uint16_t select_spin_peak(const double *magnitudes,
                                 const double *frequencies,
                                 uint16_t count,
                                 double expected_spin_rpm,
                                 bool has_prior,
                                 uint16_t *peak_indices) {
    uint16_t strongest;
    uint16_t lower_rail_limit = SPIN_DC_LEAKAGE_BINS + SPIN_UPPER_RAIL_BINS;
    uint16_t upper_rail_start;
    double strongest_rpm;
    double strongest_error;
    bool strongest_lower;
    bool strongest_implausible;
    uint16_t candidate_index = UINT16_MAX;
    double candidate_error = DBL_MAX;
    double candidate_rel_mag = -1.0;
    bool have_candidate = false;
    uint16_t recovery_index = UINT16_MAX;
    double recovery_rel_mag = -1.0;
    double recovery_error = DBL_MAX;
    bool have_recovery = false;
    if (count == 0u)
        return 0u;
    strongest = strongest_index(magnitudes, count);
    if (!has_prior || expected_spin_rpm <= 0.0 || magnitudes[strongest] <= 0.0)
        return strongest;
    upper_rail_start = count - SPIN_UPPER_RAIL_BINS;
    strongest_rpm = frequencies[strongest] * 60.0;
    strongest_error = fabs(strongest_rpm - expected_spin_rpm) / expected_spin_rpm;
    strongest_lower = strongest < lower_rail_limit;
    strongest_implausible = strongest_lower &&
                            expected_spin_rpm >= SPIN_HIGH_PRIOR_MIN_RPM &&
                            strongest_rpm < expected_spin_rpm *
                                                 SPIN_IMPLAUSIBLE_LOWER_RAIL_FRACTION;
    uint16_t peak_count = scipy_peaks_distance_two(magnitudes, count, peak_indices);
    for (uint16_t peak = 0u; peak < peak_count; ++peak) {
        uint16_t i = peak_indices[peak];
        if (i < lower_rail_limit || i >= upper_rail_start)
            continue;
        double relative_magnitude = magnitudes[i] / magnitudes[strongest];
        double rpm = frequencies[i] * 60.0;
        double error = fabs(rpm - expected_spin_rpm) / expected_spin_rpm;
        if (relative_magnitude >= SPIN_PRIOR_MIN_RELATIVE_MAG &&
            error <= SPIN_PRIOR_MAX_RELATIVE_ERROR &&
            (!have_candidate || error < candidate_error ||
             (error == candidate_error &&
              (relative_magnitude > candidate_rel_mag ||
               (relative_magnitude == candidate_rel_mag && i < candidate_index))))) {
            candidate_index = i;
            candidate_error = error;
            candidate_rel_mag = relative_magnitude;
            have_candidate = true;
        }
        if (strongest_implausible &&
            relative_magnitude >= SPIN_LOWER_RAIL_RECOVERY_MIN_RELATIVE_MAG &&
            error <= SPIN_LOWER_RAIL_RECOVERY_MAX_RELATIVE_ERROR &&
            (!have_recovery || relative_magnitude > recovery_rel_mag ||
             (relative_magnitude == recovery_rel_mag &&
              (error < recovery_error ||
               (error == recovery_error && i < recovery_index))))) {
            recovery_index = i;
            recovery_rel_mag = relative_magnitude;
            recovery_error = error;
            have_recovery = true;
        }
    }
    if (have_candidate && (strongest_lower ||
                           (strongest_error > SPIN_PRIOR_STRONGEST_FAR_ERROR &&
                            candidate_error < strongest_error)))
        return candidate_index;
    if (have_recovery)
        return recovery_index;
    return strongest;
}

static double local_noise_floor(const double *magnitudes,
                                uint16_t count,
                                uint16_t peak_index,
                                size_t window_samples,
                                ops_spin_sample_t *sort_values,
                                size_t sort_capacity) {
    unsigned exclude = (unsigned)ceil(2.0 * (double)OPS_SPIN_FFT_SIZE /
                                      (double)(window_samples > 0u ? window_samples : 1u));
    unsigned half_width = 3u * exclude;
    uint16_t low = peak_index > half_width ? (uint16_t)(peak_index - half_width) : 0u;
    uint16_t high = (uint16_t)fmin((double)count, (double)peak_index + half_width + 1u);
    double floors[2] = {0.0, 0.0};
    unsigned floor_count = 0u;
    if (sort_capacity < 256u)
        return 0.0;
    for (unsigned side = 0u; side < 2u; ++side) {
        uint16_t begin = side == 0u ? low : (uint16_t)fmin((double)high,
                                                           (double)peak_index + exclude + 1u);
        double left_end = peak_index > exclude ? (double)(peak_index - exclude) : 0.0;
        uint16_t end = side == 0u ? (uint16_t)fmin((double)count, left_end) : high;
        size_t used = 0u;
        for (uint16_t i = begin; i < end; ++i) {
            if (magnitudes[i] > 0.0 && used < sort_capacity)
                sort_values[used++] = magnitudes[i];
        }
        if (used < 3u)
            continue;
        for (size_t i = 1u; i < used; ++i) {
            double value = sort_values[i];
            size_t j = i;
            while (j > 0u && sort_values[j - 1u] > value) {
                sort_values[j] = sort_values[j - 1u];
                --j;
            }
            sort_values[j] = value;
        }
        floors[floor_count++] = (used & 1u) != 0u
                                    ? sort_values[used / 2u]
                                    : 0.5 * (sort_values[used / 2u - 1u] +
                                              sort_values[used / 2u]);
    }
    if (floor_count == 0u)
        return 0.0;
    if (floor_count == 1u)
        return floors[0];
    return fmax(floors[0], floors[1]);
}

static void sort_peak_indices(const double *magnitudes,
                              uint16_t count,
                              uint16_t selected,
                              uint16_t *indices,
                              spin_peak_t *peaks,
                              uint16_t *index_count) {
    uint16_t peak_count = 0u;
    uint16_t local_count = scipy_peaks_distance_two(magnitudes, count, indices);
    for (uint16_t i = 0u; i < local_count; ++i)
        peaks[peak_count++] = (spin_peak_t){indices[i], magnitudes[indices[i]]};
    uint16_t strongest = strongest_index(magnitudes, count);
    bool strongest_present = false;
    for (uint16_t i = 0u; i < peak_count; ++i)
        strongest_present = strongest_present || peaks[i].index == strongest;
    if (!strongest_present)
        peaks[peak_count++] = (spin_peak_t){strongest, magnitudes[strongest]};
    bool selected_present = false;
    for (uint16_t i = 0u; i < peak_count; ++i)
        selected_present = selected_present || peaks[i].index == selected;
    if (!selected_present && peak_count < OPS_SPIN_MAX_VALID_BINS)
        peaks[peak_count++] = (spin_peak_t){selected, magnitudes[selected]};
    for (uint16_t i = 1u; i < peak_count; ++i) {
        spin_peak_t value = peaks[i];
        uint16_t j = i;
        while (j > 0u &&
               (peaks[j - 1u].magnitude < value.magnitude ||
                (peaks[j - 1u].magnitude == value.magnitude &&
                 peaks[j - 1u].index > value.index))) {
            peaks[j] = peaks[j - 1u];
            --j;
        }
        peaks[j] = value;
    }
    *index_count = peak_count;
    for (uint16_t i = 0u; i < peak_count; ++i)
        indices[i] = peaks[i].index;
}

static void fill_candidates(ops_spin_result_t *result,
                            const double *magnitudes,
                            const double *frequencies,
                            const uint16_t *bins,
                            uint16_t count,
                            uint16_t selected,
                            double noise_floor,
                            double expected_spin_rpm,
                            bool has_prior,
                            spin_workspace_t *workspace) {
    uint16_t *indices = workspace->indices;
    uint16_t index_count = 0u;
    double strongest = 0.0;
    for (uint16_t i = 0u; i < count; ++i)
        strongest = fmax(strongest, magnitudes[i]);
    sort_peak_indices(magnitudes, count, selected, indices, workspace->peaks,
                      &index_count);
    uint16_t *retained = workspace->retained;
    uint16_t retained_count = index_count < OPS_SPIN_MAX_CANDIDATES
                                   ? index_count
                                   : OPS_SPIN_MAX_CANDIDATES;
    for (uint16_t i = 0u; i < retained_count; ++i)
        retained[i] = indices[i];
    bool selected_retained = false;
    for (uint16_t i = 0u; i < retained_count; ++i)
        selected_retained = selected_retained || retained[i] == selected;
    if (!selected_retained && retained_count > 0u)
        retained[retained_count - 1u] = selected;
    /* Restore rank order after the selected candidate replacement while
       retaining the selected candidate's true position in the full ranking. */
    for (uint16_t i = 1u; i < retained_count; ++i) {
        uint16_t value = retained[i];
        uint16_t j = i;
        uint16_t value_rank = 0u;
        while (value_rank < index_count && indices[value_rank] != value)
            ++value_rank;
        while (j > 0u) {
            uint16_t prior_rank = 0u;
            while (prior_rank < index_count && indices[prior_rank] != retained[j - 1u])
                ++prior_rank;
            if (prior_rank <= value_rank)
                break;
            retained[j] = retained[j - 1u];
            --j;
        }
        retained[j] = value;
    }
    result->candidate_count = (uint8_t)retained_count;
    for (uint8_t output_index = 0u; output_index < result->candidate_count; ++output_index) {
        uint16_t index = retained[output_index];
        uint16_t rank = 0u;
        while (rank < index_count && indices[rank] != index)
            ++rank;
        ops_spin_candidate_t *candidate = &result->candidates[output_index];
        candidate->rank = (uint16_t)(rank + 1u);
        candidate->bin = bins[index];
        candidate->freq_hz = frequencies[index];
        candidate->rpm = frequencies[index] * 60.0;
        candidate->relative_magnitude = strongest > 0.0 ? magnitudes[index] / strongest : 0.0;
        candidate->snr = noise_floor > 0.0 ? magnitudes[index] / noise_floor : 0.0;
        candidate->at_lower_rail = index < SPIN_DC_LEAKAGE_BINS + SPIN_UPPER_RAIL_BINS;
        candidate->at_upper_rail = index >= count - SPIN_UPPER_RAIL_BINS;
        candidate->selected = index == selected;
        candidate->expected_error_present = has_prior;
        candidate->expected_spin_error_pct = has_prior
                                                ? fabs(candidate->rpm - expected_spin_rpm) /
                                                      expected_spin_rpm * 100.0
                                                : 0.0;
    }
}

static double linear_slope(const ops_spin_sample_t *values,
                           size_t count,
                           double *intercept) {
    double sum_x = 0.0;
    double sum_y = 0.0;
    double sum_xx = 0.0;
    double sum_xy = 0.0;
    if (count == 0u) {
        *intercept = 0.0;
        return 0.0;
    }
    for (size_t i = 0u; i < count; ++i) {
        double x = (double)i;
        sum_x += x;
        sum_y += values[i];
        sum_xx += x * x;
        sum_xy += x * values[i];
    }
    double denominator = (double)count * sum_xx - sum_x * sum_x;
    if (denominator == 0.0) {
        *intercept = sum_y / (double)count;
        return 0.0;
    }
    double slope = ((double)count * sum_xy - sum_x * sum_y) / denominator;
    *intercept = (sum_y - slope * sum_x) / (double)count;
    return slope;
}

static spin_phase_witness_t phase_candidate(const ops_spin_sample_t *signal,
                                            size_t count,
                                            double envelope_rpm,
                                            ops_spin_phase_method_t method,
                                            double expected_spin_rpm,
                                            bool has_prior,
                                            ops_spin_sample_t *auxiliary,
                                            spin_workspace_t *workspace) {
    spin_phase_witness_t witness = {0};
    double *frequencies = workspace->frequencies;
    double *magnitudes = workspace->magnitudes;
    uint16_t *bins = workspace->bins;
    uint16_t bin_count = 0u;
    double mean = 0.0;
    if (count < SPIN_MIN_SAMPLES)
        return witness;
    for (size_t i = 0u; i < count; ++i)
        mean += signal[i];
    mean /= (double)count;
    double variance = 0.0;
    for (size_t i = 0u; i < count; ++i)
        variance += (signal[i] - mean) * (signal[i] - mean);
    if (sqrt(variance / (double)count) < 1.0e-9)
        return witness;
    for (size_t i = 0u; i < count; ++i)
        auxiliary[i] = signal[i] - mean;
    apply_hann(auxiliary, count);
    valid_bins(frequencies, magnitudes, bins, &bin_count, auxiliary, count, NULL, NULL);
    if (bin_count == 0u)
        return witness;
    double floor_value = median_positive(magnitudes, bin_count, auxiliary,
                                         OPS_IQ_SAMPLE_COUNT);
    if (floor_value <= 0.0)
        return witness;
    uint16_t selected = select_spin_peak(magnitudes, frequencies, bin_count,
                                         expected_spin_rpm, has_prior,
                                         workspace->indices);
    double peak_frequency = frequencies[selected];
    double rpm = peak_frequency * 60.0;
    double snr = magnitudes[selected] / floor_value;
    bool lower = selected < SPIN_DC_LEAKAGE_BINS + SPIN_UPPER_RAIL_BINS;
    bool upper = selected >= bin_count - SPIN_UPPER_RAIL_BINS;
    double agreement = fabs(rpm - envelope_rpm) / fmax(envelope_rpm, 1.0) * 100.0;
    witness.valid = true;
    witness.method = method;
    witness.rpm = rpm;
    witness.snr = snr;
    witness.agreement_pct = agreement;
    witness.at_lower_rail = lower;
    witness.at_upper_rail = upper;
    witness.confirmed = snr >= SPIN_PHASE_SNR_MIN && !lower && !upper &&
                        agreement <= SPIN_PHASE_AGREEMENT_PCT;
    return witness;
}

static spin_phase_witness_t phase_confirmation(const ops_spin_sample_t *filtered_i,
                                               const ops_spin_sample_t *filtered_q,
                                               size_t start,
                                               size_t count,
                                               double envelope_rpm,
                                               double expected_spin_rpm,
                                               bool has_prior,
                                               ops_spin_sample_t *phase,
                                               ops_spin_sample_t *residual,
                                               ops_spin_sample_t *instantaneous,
                                               spin_workspace_t *workspace) {
    spin_phase_witness_t best = {0};
    if (count < SPIN_MIN_SAMPLES)
        return best;
    for (size_t i = 0u; i < count; ++i)
        phase[i] = atan2(filtered_q[start + i], filtered_i[start + i]);
    for (size_t i = 1u; i < count; ++i) {
        while (phase[i] - phase[i - 1u] > SPIN_PI)
            phase[i] -= 2.0 * SPIN_PI;
        while (phase[i] - phase[i - 1u] < -SPIN_PI)
            phase[i] += 2.0 * SPIN_PI;
    }
    double intercept = 0.0;
    double slope = linear_slope(phase, count, &intercept);
    for (size_t i = 0u; i < count; ++i)
        residual[i] = phase[i] - (slope * (double)i + intercept);
    best = phase_candidate(residual, count, envelope_rpm,
                           OPS_SPIN_PHASE_RESIDUAL,
                           expected_spin_rpm, has_prior, residual, workspace);

    if (count >= SPIN_MIN_SAMPLES + 1u) {
        for (size_t i = 0u; i + 1u < count; ++i)
            instantaneous[i] = (phase[i + 1u] - phase[i]) *
                               (double)OPS_SPIN_SAMPLE_RATE_HZ / (2.0 * SPIN_PI);
        double frequency_intercept = 0.0;
        double frequency_slope = linear_slope(instantaneous, count - 1u,
                                              &frequency_intercept);
        for (size_t i = 0u; i + 1u < count; ++i)
            residual[i] = instantaneous[i] -
                          (frequency_slope * (double)i + frequency_intercept);
        spin_phase_witness_t frequency = phase_candidate(
            residual, count - 1u, envelope_rpm,
            OPS_SPIN_PHASE_INSTANT_FREQUENCY,
            expected_spin_rpm, has_prior, residual, workspace);
        if (frequency.valid &&
            (!best.valid || (frequency.confirmed && !best.confirmed) ||
             (frequency.confirmed == best.confirmed &&
              (frequency.agreement_pct < best.agreement_pct ||
               (frequency.agreement_pct == best.agreement_pct &&
                frequency.snr > best.snr)))))
            best = frequency;
    }
    return best;
}

static bool persistent_peak(const ops_spin_sample_t *detrended_envelope,
                            size_t count,
                            double peak_frequency,
                            ops_spin_sample_t *auxiliary,
                            spin_workspace_t *workspace) {
    size_t half = count / 2u;
    if (half < SPIN_MIN_SAMPLES / 2u)
        return true;
    for (unsigned segment = 0u; segment < 2u; ++segment) {
        size_t offset = segment == 0u ? 0u : half;
        size_t segment_count = segment == 0u ? half : count - half;
        double mean = 0.0;
        for (size_t i = 0u; i < segment_count; ++i)
            mean += detrended_envelope[offset + i];
        mean /= (double)segment_count;
        for (size_t i = 0u; i < segment_count; ++i)
            auxiliary[i] = detrended_envelope[offset + i] - mean;
        apply_hann(auxiliary, segment_count);
        double *frequencies = workspace->frequencies;
        double *magnitudes = workspace->magnitudes;
        uint16_t *bins = workspace->bins;
        uint16_t bin_count = 0u;
        valid_bins(frequencies, magnitudes, bins, &bin_count,
                   auxiliary, segment_count, NULL, NULL);
        double floor_value = median_positive(magnitudes, bin_count,
                                             auxiliary, OPS_IQ_SAMPLE_COUNT);
        double tolerance = 2.0 * (double)OPS_SPIN_SAMPLE_RATE_HZ /
                           (double)segment_count;
        double near_max = 0.0;
        double max_value = 0.0;
        for (uint16_t i = 0u; i < bin_count; ++i) {
            max_value = fmax(max_value, magnitudes[i]);
            if (fabs(frequencies[i] - peak_frequency) <= tolerance)
                near_max = fmax(near_max, magnitudes[i]);
        }
        if (floor_value <= 0.0 || near_max < 2.5 * floor_value ||
            near_max < 0.7 * max_value)
            return false;
    }
    return true;
}

static double autocorrelation(const ops_spin_sample_t *values,
                              size_t count,
                              uint16_t *best_lag,
                              double *best_rpm,
                              bool *confirmed,
                              double spin_rpm,
                              const ops_algorithm_trace_t *trace,
                              uint32_t *service_remaining) {
    double norm_zero = 0.0;
    double best_value = -DBL_MAX;
    size_t min_lag = (size_t)((double)OPS_SPIN_SAMPLE_RATE_HZ / SPIN_MAX_SEAM_HZ);
    double leakage_floor_hz = SPIN_MIN_SEAM_HZ +
                              (double)SPIN_DC_LEAKAGE_BINS *
                                  (double)OPS_SPIN_SAMPLE_RATE_HZ / OPS_SPIN_FFT_SIZE;
    size_t max_lag = (size_t)((double)OPS_SPIN_SAMPLE_RATE_HZ / leakage_floor_hz);
    *best_lag = 0u;
    *best_rpm = 0.0;
    *confirmed = false;
    for (size_t i = 0u; i < count; ++i) {
        service_checkpoint(trace, service_remaining);
        norm_zero += values[i] * values[i];
    }
    if (norm_zero <= 0.0)
        return 0.0;
    if (max_lag >= count)
        max_lag = count - 1u;
    if (min_lag >= max_lag)
        return 0.0;
    for (size_t lag = min_lag; lag < max_lag; ++lag) {
        service_checkpoint(trace, service_remaining);
        double sum = 0.0;
        for (size_t i = 0u; i + lag < count; ++i) {
            service_checkpoint(trace, service_remaining);
            sum += values[i] * values[i + lag];
        }
        double normalized = sum / norm_zero;
        if (normalized > best_value) {
            best_value = normalized;
            *best_lag = (uint16_t)lag;
        }
    }
    if (*best_lag > 0u && best_value >= SPIN_AUTOCORR_MIN) {
        *best_rpm = (double)OPS_SPIN_SAMPLE_RATE_HZ / (double)*best_lag * 60.0;
        if (fabs(*best_rpm - spin_rpm) / fmax(spin_rpm, 1.0) < 0.10)
            *confirmed = true;
    }
    return best_value > -DBL_MAX ? best_value : 0.0;
}

static ops_spin_status_t ops_detect_spin_core(const ops_capture_t *capture,
                                              double ball_speed_mph,
                                              double ball_timestamp_ms,
                                              const double *expected_spin_rpm,
                                              ops_spin_scratch_t *scratch,
                                              ops_spin_result_t *result,
                                              ops_spin_diagnostics_t *diagnostics,
                                              const ops_algorithm_trace_t *trace) {
    double expected = 0.0;
    bool has_prior = expected_spin_rpm != NULL;
    spin_sos_t sections[4];
    double start_sample_double;
    size_t start_sample;
    size_t end_sample;
    size_t window_start;
    size_t window_end;
    size_t window_count;
    double mean = 0.0;
    double variance = 0.0;
    double detrend_coefficients[4] = {0.0};
    double reported_detrend_coefficients[4] = {0.0};
    double global_floor;
    double local_floor;
    double snr;
    double peak_frequency;
    double spin_rpm;
    double seam_cycles;
    uint16_t bin_count = 0u;
    uint16_t selected_index;
    bool weak_modulation = false;
    bool autocorr_confirmed = false;
    bool positive_doppler = true;
    spin_phase_witness_t phase = {0};
    uint32_t service_remaining = OPS_ALGORITHM_SERVICE_INTERVAL;

    if (result != NULL)
        result_init(result);
    if (diagnostics != NULL)
        diagnostics_init(diagnostics);
    if (capture == NULL || scratch == NULL || result == NULL || diagnostics == NULL)
        return scratch == NULL || result == NULL || diagnostics == NULL
                   ? OPS_SPIN_STATUS_INVALID_ARGUMENT
                   : reject_result(result, diagnostics, OPS_SPIN_REJECT_NULL_INPUT,
                                   OPS_VALIDITY_INVALID_INPUT);
#ifdef ESP_PLATFORM
    spin_workspace_t *workspace = spin_workspace_for_scratch(scratch);
#else
    spin_workspace_t workspace_storage = {0};
    spin_workspace_t *workspace = &workspace_storage;
#endif
#ifdef ESP_PLATFORM
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->filtered_i[n] = 0.0f;
        scratch->filtered_q[n] = 0.0f;
    }
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT + 54u; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->work[n] = 0.0f;
    }
#else
    memset(scratch, 0, sizeof(*scratch));
#endif
    if (!capture->valid || !capture->i_valid || !capture->q_valid)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_CAPTURE_INVALID,
                             OPS_VALIDITY_INVALID_INPUT);
    if (!capture->sample_time_valid || !isfinite(capture->sample_time_s))
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_SAMPLE_METADATA,
                             OPS_VALIDITY_INVALID_INPUT);
    if (capture->i_count != OPS_IQ_SAMPLE_COUNT ||
        capture->q_count != OPS_IQ_SAMPLE_COUNT)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_SAMPLE_COUNT,
                             OPS_VALIDITY_INVALID_INPUT);
    if (!isfinite(ball_speed_mph))
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_NONFINITE_BALL_SPEED,
                             OPS_VALIDITY_INVALID_INPUT);
    if (ball_speed_mph <= 0.0)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_NONPOSITIVE_BALL_SPEED,
                             OPS_VALIDITY_INVALID_INPUT);
    if (!isfinite(ball_timestamp_ms))
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_NONFINITE_TIMESTAMP,
                             OPS_VALIDITY_INVALID_INPUT);
    if (ball_timestamp_ms < 0.0)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_NEGATIVE_TIMESTAMP,
                             OPS_VALIDITY_INVALID_INPUT);
    if (has_prior) {
        expected = *expected_spin_rpm;
        if (!isfinite(expected))
            return reject_result(result, diagnostics, OPS_SPIN_REJECT_NONFINITE_PRIOR,
                                 OPS_VALIDITY_INVALID_INPUT);
        if (expected <= 0.0)
            return reject_result(result, diagnostics, OPS_SPIN_REJECT_NONPOSITIVE_PRIOR,
                                 OPS_VALIDITY_INVALID_INPUT);
    }
    diagnostics->input_clipped = capture->clipping_known && capture->clipped;
    start_sample_double = ball_timestamp_ms * (double)OPS_SPIN_SAMPLE_RATE_HZ / 1000.0;
    if (!isfinite(start_sample_double) || start_sample_double >= OPS_IQ_SAMPLE_COUNT)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_SIGNAL_TOO_SHORT,
                             OPS_VALIDITY_INSUFFICIENT_DATA);
    start_sample = (size_t)start_sample_double;

    double ball_speed_mps = ball_speed_mph / SPIN_MPS_TO_MPH;
    double ball_doppler_hz = 2.0 * ball_speed_mps / SPIN_WAVELENGTH_M;
    double low = (ball_doppler_hz - SPIN_BANDPASS_BW_HZ) /
                 ((double)OPS_SPIN_SAMPLE_RATE_HZ * 0.5);
    double high = (ball_doppler_hz + SPIN_BANDPASS_BW_HZ) /
                  ((double)OPS_SPIN_SAMPLE_RATE_HZ * 0.5);
    low = fmax(low, 0.001);
    high = fmin(high, 0.999);
    diagnostics->filter_low_normalized = low;
    diagnostics->filter_high_normalized = high;
    if (low >= high)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_FILTER_RANGE,
                             OPS_VALIDITY_REJECTED);
    if (!design_spin_sos(low, high, sections, diagnostics->sos))
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_FILTER_FAILED,
                             OPS_VALIDITY_REJECTED);

    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->filtered_i[n] = (double)capture->i[n];
        scratch->filtered_q[n] = (double)capture->q[n];
        mean += scratch->filtered_i[n];
    }
    double q_mean = 0.0;
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        service_checkpoint(trace, &service_remaining);
        q_mean += scratch->filtered_q[n];
    }
    mean /= (double)OPS_IQ_SAMPLE_COUNT;
    q_mean /= (double)OPS_IQ_SAMPLE_COUNT;
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->filtered_i[n] -= mean;
        scratch->filtered_q[n] -= q_mean;
    }
    uint64_t stage_start = trace_now(trace);
    if (!sosfiltfilt_real(sections, scratch->filtered_i, scratch->work,
                         scratch->filtered_i, trace, &service_remaining) ||
        !sosfiltfilt_real(sections, scratch->filtered_q, scratch->work,
                         scratch->filtered_q, trace, &service_remaining))
        {
            trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "spin_filter",
                       trace_elapsed(trace, stage_start), OPS_IQ_SAMPLE_COUNT, 0);
            return reject_result(result, diagnostics, OPS_SPIN_REJECT_FILTER_FAILED,
                                 OPS_VALIDITY_REJECTED);
        }
    trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "spin_filter",
               trace_elapsed(trace, stage_start), OPS_IQ_SAMPLE_COUNT, 0);
    {
        const size_t checkpoints[OPS_SPIN_CHECKPOINT_COUNT] = {0u, 1024u, 2048u, 3072u};
        for (size_t i = 0u; i < OPS_SPIN_CHECKPOINT_COUNT; ++i) {
            diagnostics->filtered_i_checkpoints[i] = scratch->filtered_i[checkpoints[i]];
            diagnostics->filtered_q_checkpoints[i] = scratch->filtered_q[checkpoints[i]];
        }
    }
    /* OPS243 outbound ball evidence is positive Doppler.  A conjugated
       carrier has the same real-filter envelope but a negative analytic phase
       slope; defer this guard until after the frozen envelope rejection gates
       so the diagnostic reason for a rail/short capture remains authoritative. */
    {
        double direction_sum = 0.0;
        double direction_power = 0.0;
        size_t direction_start = start_sample;
        size_t direction_end = fmin(OPS_IQ_SAMPLE_COUNT, start_sample + 600u);
        for (size_t n = direction_start; n + 1u < direction_end; ++n) {
            service_checkpoint(trace, &service_remaining);
            double cross = scratch->filtered_i[n] * scratch->filtered_q[n + 1u] -
                           scratch->filtered_q[n] * scratch->filtered_i[n + 1u];
            double dot = scratch->filtered_i[n] * scratch->filtered_i[n + 1u] +
                         scratch->filtered_q[n] * scratch->filtered_q[n + 1u];
            direction_sum += atan2(cross, dot);
            direction_power += scratch->filtered_i[n] * scratch->filtered_i[n] +
                               scratch->filtered_q[n] * scratch->filtered_q[n];
        }
        positive_doppler = direction_power <= 1.0 || direction_sum > 0.0;
    }
    for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->work[n] = hypot(scratch->filtered_i[n], scratch->filtered_q[n]);
    }
    /* The filtered I workspace is no longer needed after the direction and
       checkpoint checks.  Reusing it as the bounded envelope workspace keeps
       all arithmetic binary64 while removing one 32 KiB ESP32 array. */
    end_sample = signal_end_sample(scratch->work, start_sample,
                                   OPS_SPIN_AUXILIARY(scratch));
    window_start = start_sample;
    window_end = end_sample;
    window_count = window_end > window_start ? window_end - window_start : 0u;
    diagnostics->transient_samples = (uint16_t)(OPS_SPIN_SAMPLE_RATE_HZ /
                                                 SPIN_BANDPASS_BW_HZ);
    if (window_count > 2u * diagnostics->transient_samples + SPIN_MIN_SAMPLES) {
        window_start += diagnostics->transient_samples;
        window_end -= diagnostics->transient_samples;
        window_count = window_end - window_start;
    }
    diagnostics->start_sample = (uint16_t)window_start;
    diagnostics->end_sample = (uint16_t)window_end;
    diagnostics->window_samples = (uint16_t)window_count;
    if (window_count < SPIN_MIN_SAMPLES)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_SIGNAL_TOO_SHORT,
                             OPS_VALIDITY_INSUFFICIENT_DATA);
    for (size_t n = 0u; n < window_count; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->work[n] = scratch->work[window_start + n];
    }
    mean = 0.0;
    for (size_t n = 0u; n < window_count; ++n) {
        service_checkpoint(trace, &service_remaining);
        mean += scratch->work[n];
    }
    mean /= (double)window_count;
    for (size_t n = 0u; n < window_count; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->work[n] -= mean;
        variance += scratch->work[n] * scratch->work[n];
    }
    variance /= (double)window_count;
    double envelope_std = sqrt(variance);
    diagnostics->envelope_mean = mean;
    diagnostics->envelope_std = envelope_std;
    double modulation_depth = mean > 0.0 ? envelope_std / mean : 0.0;
    result->modulation_depth = modulation_depth;
    if (mean > 0.0 && modulation_depth < 0.005)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_MODULATION_TOO_LOW,
                             OPS_VALIDITY_REJECTED);
    if (envelope_std < 1.0e-6)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_ENVELOPE_VARIATION,
                             OPS_VALIDITY_REJECTED);
    weak_modulation = modulation_depth < 0.01;
    fit_poly3(scratch->work, window_count, detrend_coefficients);
    normalized_poly3_to_raw(detrend_coefficients, window_count,
                            reported_detrend_coefficients);
    memcpy(diagnostics->detrend_coefficients, reported_detrend_coefficients,
           sizeof(detrend_coefficients));
    for (size_t n = 0u; n < window_count; ++n) {
        service_checkpoint(trace, &service_remaining);
        scratch->work[n] -= eval_poly3(
            detrend_coefficients,
            window_count > 1u ? 2.0 * (double)n / (double)(window_count - 1u) - 1.0
                              : 0.0);
    }
    /* Save the detrended envelope for persistence before the Hann window. */
    memcpy(OPS_SPIN_AUXILIARY(scratch), scratch->work,
           window_count * sizeof(double));
    apply_hann(scratch->work, window_count);
    {
        const uint16_t checkpoints[OPS_SPIN_CHECKPOINT_COUNT] = {
            0u,
            (uint16_t)(window_count / 4u),
            (uint16_t)(window_count / 2u),
            (uint16_t)(window_count - 1u),
        };
        for (size_t i = 0u; i < OPS_SPIN_CHECKPOINT_COUNT; ++i) {
            diagnostics->window_checkpoint_indices[i] = checkpoints[i];
            diagnostics->windowed_checkpoints[i] = scratch->work[checkpoints[i]];
        }
    }
    stage_start = trace_now(trace);
    valid_bins(diagnostics->valid_frequencies_hz,
               diagnostics->valid_magnitudes,
               diagnostics->valid_bins,
               &bin_count,
               scratch->work,
               window_count,
               trace,
               &service_remaining);
    trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "spin_spectrum", trace_elapsed(trace, stage_start),
               window_count, 0);
    diagnostics->valid_bin_count = bin_count;
    if (bin_count == 0u)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_NO_SEAM_BINS,
                             OPS_VALIDITY_REJECTED);
    selected_index = select_spin_peak(diagnostics->valid_magnitudes,
                                      diagnostics->valid_frequencies_hz,
                                      bin_count,
                                      expected,
                                      has_prior,
                                      workspace->indices);
    result->selected_bin = diagnostics->valid_bins[selected_index];
    peak_frequency = diagnostics->valid_frequencies_hz[selected_index];
    result->peak_freq_hz = peak_frequency;
    result->at_lower_rail = selected_index < SPIN_DC_LEAKAGE_BINS + SPIN_UPPER_RAIL_BINS;
    result->at_upper_rail = selected_index >= bin_count - SPIN_UPPER_RAIL_BINS;
    global_floor = median_positive(diagnostics->valid_magnitudes, bin_count,
                                   OPS_SPIN_AUXILIARY(scratch), OPS_IQ_SAMPLE_COUNT);
    local_floor = local_noise_floor(diagnostics->valid_magnitudes,
                                    bin_count,
                                    selected_index,
                                    window_count,
                                    OPS_SPIN_AUXILIARY(scratch),
                                    OPS_IQ_SAMPLE_COUNT);
    diagnostics->global_noise_floor = global_floor;
    diagnostics->local_noise_floor = local_floor;
    double noise_floor = fmax(global_floor, local_floor);
    snr = noise_floor > 0.0 ? diagnostics->valid_magnitudes[selected_index] / noise_floor : 0.0;
    result->snr = snr;
    fill_candidates(result,
                    diagnostics->valid_magnitudes,
                    diagnostics->valid_frequencies_hz,
                    diagnostics->valid_bins,
                    bin_count,
                    selected_index,
                    noise_floor,
                    expected,
                    has_prior,
                    workspace);
    spin_rpm = peak_frequency * 60.0;
    seam_cycles = peak_frequency * (double)window_count /
                  (double)OPS_SPIN_SAMPLE_RATE_HZ;
    result->seam_cycles = seam_cycles;
    if (result->at_upper_rail && snr < SPIN_SNR_HIGH)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_UPPER_RAIL,
                             OPS_VALIDITY_REJECTED);
    if (result->at_lower_rail && (modulation_depth < 0.012 || snr < SPIN_SNR_MEDIUM))
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_LOWER_RAIL,
                             OPS_VALIDITY_REJECTED);

    double autocorrelation_peak = 0.0;
    uint16_t autocorrelation_lag = 0u;
    double autocorrelation_rpm = 0.0;
    if (snr < SPIN_SNR_MEDIUM && snr >= SPIN_SNR_MIN) {
        stage_start = trace_now(trace);
        autocorrelation_peak = autocorrelation(scratch->work,
                                               window_count,
                                               &autocorrelation_lag,
                                               &autocorrelation_rpm,
                                               &autocorr_confirmed,
                                               spin_rpm,
                                               trace,
                                               &service_remaining);
        trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "spin_autocorrelation",
                   trace_elapsed(trace, stage_start), window_count, 0);
    }
    diagnostics->autocorrelation_peak = autocorrelation_peak;
    diagnostics->autocorrelation_lag = autocorrelation_lag;
    diagnostics->autocorrelation_rpm = autocorrelation_rpm;
    diagnostics->autocorrelation_confirmed = autocorr_confirmed;
    if (seam_cycles < SPIN_MIN_CYCLES)
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_TOO_FEW_CYCLES,
                             OPS_VALIDITY_REJECTED);
    if (snr < SPIN_SNR_MIN && !autocorr_confirmed) {
        if (snr >= SPIN_PHASE_ENV_SNR_MIN && !result->at_lower_rail &&
            !result->at_upper_rail) {
            diagnostics->phase_attempted = true;
            /* The low-SNR branch is the only path that still needs the
               filtered IQ pair.  ESP32 rebuilds both channels from the
               immutable capture after the envelope work reused filtered_i. */
#ifdef ESP_PLATFORM
            double input_i_mean = 0.0;
            double input_q_mean = 0.0;
            for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
                service_checkpoint(trace, &service_remaining);
                input_i_mean += (double)capture->i[n];
                input_q_mean += (double)capture->q[n];
            }
            input_i_mean /= (double)OPS_IQ_SAMPLE_COUNT;
            input_q_mean /= (double)OPS_IQ_SAMPLE_COUNT;
            for (size_t n = 0u; n < OPS_IQ_SAMPLE_COUNT; ++n) {
                service_checkpoint(trace, &service_remaining);
                scratch->filtered_i[n] = (double)capture->i[n] - input_i_mean;
                scratch->filtered_q[n] = (double)capture->q[n] - input_q_mean;
            }
            if (!sosfiltfilt_real(sections, scratch->filtered_i, scratch->work,
                                  scratch->filtered_i, trace,
                                  &service_remaining) ||
                !sosfiltfilt_real(sections, scratch->filtered_q, scratch->work,
                                  scratch->filtered_q, trace,
                                  &service_remaining))
                return reject_result(result, diagnostics, OPS_SPIN_REJECT_FILTER_FAILED,
                                     OPS_VALIDITY_REJECTED);
#endif
#ifdef ESP_PLATFORM
            phase = phase_confirmation(scratch->filtered_i,
                                       scratch->filtered_q,
                                       window_start,
                                       window_count,
                                       spin_rpm,
                                       expected,
                                       has_prior,
                                       scratch->work,
                                       scratch->filtered_i,
                                       scratch->filtered_i,
                                       workspace);
#else
            phase = phase_confirmation(scratch->filtered_i,
                                       scratch->filtered_q,
                                       window_start,
                                       window_count,
                                       spin_rpm,
                                       expected,
                                       has_prior,
                                       scratch->work,
                                       scratch->auxiliary,
                                       scratch->filtered_i,
                                       workspace);
#endif
            if (phase.valid) {
                result->phase_method = phase.method;
                result->phase_rpm = phase.rpm;
                result->phase_snr = phase.snr;
                result->phase_agreement_pct = phase.agreement_pct;
                result->phase_confirmed = phase.confirmed;
            }
            if (phase.valid && phase.confirmed) {
                if (!positive_doppler)
                    return reject_result(result, diagnostics,
                                         OPS_SPIN_REJECT_WRONG_DOPPLER_DIRECTION,
                                         OPS_VALIDITY_REJECTED);
                result->present = true;
                result->validity = diagnostics->input_clipped ? OPS_VALIDITY_CLIPPED_INPUT
                                                               : OPS_VALIDITY_VALID;
                result->spin_rpm = ties_even(spin_rpm);
                result->confidence = 0.3;
                result->quality = OPS_SPIN_QUALITY_LOW;
                return OPS_SPIN_STATUS_OK;
            }
        }
        return reject_result(result, diagnostics, OPS_SPIN_REJECT_SNR_TOO_LOW,
                             OPS_VALIDITY_REJECTED);
    }

    ops_spin_quality_t quality;
    double confidence;
    if (snr >= SPIN_SNR_HIGH && seam_cycles >= 5.0) {
        quality = OPS_SPIN_QUALITY_HIGH;
        confidence = 0.9;
    } else if (snr >= SPIN_SNR_HIGH && seam_cycles >= 3.0) {
        quality = OPS_SPIN_QUALITY_HIGH;
        confidence = 0.8;
    } else if (snr >= SPIN_SNR_MEDIUM && (seam_cycles >= 3.0 || autocorr_confirmed)) {
        quality = OPS_SPIN_QUALITY_MEDIUM;
        confidence = SPIN_CONFIDENCE_HIGH;
    } else if (snr >= SPIN_SNR_MEDIUM || autocorr_confirmed) {
        quality = OPS_SPIN_QUALITY_LOW;
        confidence = 0.5;
    } else {
        quality = OPS_SPIN_QUALITY_LOW;
        confidence = 0.3;
    }
    stage_start = trace_now(trace);
    bool persistent = persistent_peak(OPS_SPIN_AUXILIARY(scratch), window_count,
                                      peak_frequency, scratch->work, workspace);
    trace_emit(trace, OPS_ALGORITHM_TRACE_STAGE, "spin_persistence",
               trace_elapsed(trace, stage_start), window_count, 0);
    if (!persistent) {
        confidence = fmin(confidence, 0.3);
        quality = OPS_SPIN_QUALITY_LOW;
    }
    if (weak_modulation) {
        confidence = fmin(confidence, 0.5);
        if (quality == OPS_SPIN_QUALITY_HIGH)
            quality = OPS_SPIN_QUALITY_MEDIUM;
    }
    if (result->at_lower_rail || spin_rpm <= SPIN_LOW_BAND_SUSPECT_MAX_RPM) {
        confidence = fmin(confidence, 0.5);
        if (quality == OPS_SPIN_QUALITY_HIGH || quality == OPS_SPIN_QUALITY_MEDIUM)
            quality = OPS_SPIN_QUALITY_LOW;
    }
    if (!positive_doppler)
        return reject_result(result, diagnostics,
                             OPS_SPIN_REJECT_WRONG_DOPPLER_DIRECTION,
                             OPS_VALIDITY_REJECTED);
    result->present = true;
    result->validity = diagnostics->input_clipped ? OPS_VALIDITY_CLIPPED_INPUT
                                                   : OPS_VALIDITY_VALID;
    result->spin_rpm = ties_even(spin_rpm);
    result->confidence = confidence;
    result->quality = quality;
    result->rejection_reason = OPS_SPIN_REJECT_NONE;
    diagnostics->rejection_reason = OPS_SPIN_REJECT_NONE;
    return OPS_SPIN_STATUS_OK;
}

ops_spin_status_t ops_detect_spin_traced(const ops_capture_t *capture,
                                         double ball_speed_mph,
                                         double ball_timestamp_ms,
                                         const double *expected_spin_rpm,
                                         ops_spin_scratch_t *scratch,
                                         ops_spin_result_t *result,
                                         ops_spin_diagnostics_t *diagnostics,
                                         const ops_algorithm_trace_t *trace) {
    uint64_t trace_start = trace_now(trace);
    trace_emit(trace, OPS_ALGORITHM_TRACE_BEGIN, "spin_total", 0u,
               capture != NULL ? capture->i_count : 0u, 0);
    ops_spin_status_t status = ops_detect_spin_core(
        capture, ball_speed_mph, ball_timestamp_ms, expected_spin_rpm,
        scratch, result, diagnostics, trace);
    trace_emit(trace, OPS_ALGORITHM_TRACE_END, "spin_total",
               trace_elapsed(trace, trace_start),
               diagnostics != NULL ? diagnostics->valid_bin_count : 0u,
               status);
    return status;
}

ops_spin_status_t ops_detect_spin(const ops_capture_t *capture,
                                  double ball_speed_mph,
                                  double ball_timestamp_ms,
                                  const double *expected_spin_rpm,
                                  ops_spin_scratch_t *scratch,
                                  ops_spin_result_t *result,
                                  ops_spin_diagnostics_t *diagnostics) {
    return ops_detect_spin_traced(capture, ball_speed_mph, ball_timestamp_ms,
                                  expected_spin_rpm, scratch, result,
                                  diagnostics, NULL);
}
