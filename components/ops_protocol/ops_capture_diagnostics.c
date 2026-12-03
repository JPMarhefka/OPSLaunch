/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_capture_diagnostics.h"

#include <math.h>
#include <string.h>

static void update_run(bool in_band,
                       uint16_t *current_run,
                       uint16_t *longest_run) {
    if (in_band) {
        if (*current_run != UINT16_MAX)
            (*current_run)++;
        if (*current_run > *longest_run)
            *longest_run = *current_run;
    } else {
        *current_run = 0u;
    }
}

static void collect_iq(const uint16_t *samples,
                       bool valid,
                       uint16_t count,
                       ops_capture_iq_diagnostic_t *diagnostic) {
    *diagnostic = (ops_capture_iq_diagnostic_t){
        .validity = valid ? OPS_CAPTURE_DIAGNOSTIC_UNKNOWN
                          : OPS_CAPTURE_DIAGNOSTIC_UNKNOWN,
    };
    if (!valid || count == 0u)
        return;
    if (count > OPS_IQ_SAMPLE_COUNT) {
        diagnostic->validity = OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT;
        return;
    }

    diagnostic->minimum = samples[0];
    diagnostic->maximum = samples[0];
    uint16_t low_band_0_8_run = 0u;
    uint16_t high_band_4087_4095_run = 0u;
    uint16_t low_band_0_16_run = 0u;
    uint16_t high_band_4079_4095_run = 0u;
    for (uint16_t index = 0u; index < count; ++index) {
        uint16_t sample = samples[index];
        if (sample < diagnostic->minimum)
            diagnostic->minimum = sample;
        if (sample > diagnostic->maximum)
            diagnostic->maximum = sample;
        if (sample == 0u)
            diagnostic->exact_zero_count++;
        if (sample == OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX)
            diagnostic->exact_4095_count++;
        if (sample > OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX)
            diagnostic->outside_nominal_12bit_count++;
        if (sample <= OPS_CAPTURE_DIAGNOSTIC_LOW_EDGE_BAND_8_MAX)
            diagnostic->low_band_0_8_count++;
        if (sample >= OPS_CAPTURE_DIAGNOSTIC_HIGH_EDGE_BAND_8_MIN &&
            sample <= OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX)
            diagnostic->high_band_4087_4095_count++;
        if (sample <= OPS_CAPTURE_DIAGNOSTIC_LOW_EDGE_BAND_16_MAX)
            diagnostic->low_band_0_16_count++;
        if (sample >= OPS_CAPTURE_DIAGNOSTIC_HIGH_EDGE_BAND_16_MIN &&
            sample <= OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX)
            diagnostic->high_band_4079_4095_count++;
        update_run(sample <= OPS_CAPTURE_DIAGNOSTIC_LOW_EDGE_BAND_8_MAX,
                   &low_band_0_8_run, &diagnostic->longest_low_band_0_8_run);
        update_run(sample >= OPS_CAPTURE_DIAGNOSTIC_HIGH_EDGE_BAND_8_MIN &&
                       sample <= OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX,
                   &high_band_4087_4095_run,
                   &diagnostic->longest_high_band_4087_4095_run);
        update_run(sample <= OPS_CAPTURE_DIAGNOSTIC_LOW_EDGE_BAND_16_MAX,
                   &low_band_0_16_run, &diagnostic->longest_low_band_0_16_run);
        update_run(sample >= OPS_CAPTURE_DIAGNOSTIC_HIGH_EDGE_BAND_16_MIN &&
                       sample <= OPS_CAPTURE_DIAGNOSTIC_NOMINAL_12BIT_MAX,
                   &high_band_4079_4095_run,
                   &diagnostic->longest_high_band_4079_4095_run);
    }
    uint16_t minimum_run = 0u;
    uint16_t maximum_run = 0u;
    for (uint16_t index = 0u; index < count; ++index) {
        uint16_t sample = samples[index];
        bool is_minimum = sample == diagnostic->minimum;
        bool is_maximum = sample == diagnostic->maximum;
        if (is_minimum)
            diagnostic->minimum_observation_count++;
        if (is_maximum)
            diagnostic->maximum_observation_count++;
        update_run(is_minimum, &minimum_run, &diagnostic->longest_minimum_run);
        update_run(is_maximum, &maximum_run, &diagnostic->longest_maximum_run);
    }
    diagnostic->observed_count = count;
    diagnostic->validity = OPS_CAPTURE_DIAGNOSTIC_VALID;
}

static bool finite_times_are_ordered(const ops_capture_t *capture) {
    return capture->sample_time_valid && capture->trigger_time_valid &&
           isfinite(capture->sample_time_s) && isfinite(capture->trigger_time_s) &&
           isfinite(capture->sz_base_time_s) && capture->sample_time_s >= 0.0 &&
           capture->trigger_time_s >= capture->sample_time_s &&
           capture->sz_base_time_s >= capture->sample_time_s &&
           capture->trigger_time_s >= capture->sz_base_time_s;
}

static void update_strongest(float speed,
                             float magnitude,
                             bool *valid,
                             float *strongest_speed,
                             float *strongest_magnitude) {
    if (!isfinite(speed) || !isfinite(magnitude))
        return;
    /* The strongest SZ observation is selected by its reported magnitude;
       retain the signed speed from the same peak for direction evidence. */
    if (!*valid || fabsf(magnitude) > fabsf(*strongest_magnitude)) {
        *valid = true;
        *strongest_speed = speed;
        *strongest_magnitude = magnitude;
    }
}

static void update_signed_speed(float speed,
                                float magnitude,
                                uint16_t *positive_count,
                                uint16_t *negative_count,
                                uint16_t *zero_count,
                                bool *positive_valid,
                                bool *negative_valid,
                                float *positive_speed,
                                float *positive_magnitude,
                                float *negative_speed,
                                float *negative_magnitude) {
    if (!isfinite(speed) || !isfinite(magnitude))
        return;
    if (speed > 0.0f) {
        (*positive_count)++;
        update_strongest(speed, magnitude, positive_valid,
                         positive_speed, positive_magnitude);
    } else if (speed < 0.0f) {
        (*negative_count)++;
        update_strongest(speed, magnitude, negative_valid,
                         negative_speed, negative_magnitude);
    } else {
        (*zero_count)++;
    }
}

static bool record_is_well_formed(const ops_sz_record_t *record) {
    return record->speed_count != 0u && record->magnitude_count != 0u &&
           record->speed_count <= OPS_SZ_MAX_PEAKS &&
           record->magnitude_count <= OPS_SZ_MAX_PEAKS &&
           record->speed_count == record->magnitude_count &&
           record->unit == OPS_UNIT_MPH;
}

static bool record_values_are_finite(const ops_sz_record_t *record) {
    for (uint8_t peak = 0u; peak < record->speed_count; ++peak) {
        if (!isfinite(record->speed[peak]) || !isfinite(record->magnitude[peak]))
            return false;
    }
    return true;
}

static bool trigger_offset_us(const ops_capture_t *capture,
                              uint32_t *offset_us) {
    double delta_us = (capture->trigger_time_s - capture->sz_base_time_s) * 1000000.0;
    if (!isfinite(delta_us) || delta_us < 0.0 ||
        delta_us > (double)UINT32_MAX + 0.5)
        return false;
    double rounded = floor(delta_us + 0.5);
    if (rounded > (double)UINT32_MAX)
        return false;
    *offset_us = (uint32_t)rounded;
    return true;
}

static bool record_is_near_trigger(uint32_t trigger_offset_us,
                                   const ops_sz_record_t *record) {
    int64_t delta_us = (int64_t)record->time_offset_us -
                       (int64_t)trigger_offset_us;
    return delta_us >= -(int64_t)OPS_CAPTURE_DIAGNOSTIC_NEAR_TRIGGER_WINDOW_US &&
           delta_us <= (int64_t)OPS_CAPTURE_DIAGNOSTIC_NEAR_TRIGGER_WINDOW_US;
}

static void collect_sz_record(const ops_sz_record_t *record,
                              ops_capture_sz_diagnostic_t *diagnostic) {
    for (uint8_t peak = 0u; peak < record->speed_count; ++peak) {
        update_signed_speed(record->speed[peak], record->magnitude[peak],
                            &diagnostic->positive_speed_count,
                            &diagnostic->negative_speed_count,
                            &diagnostic->zero_speed_count,
                            &diagnostic->strongest_positive_valid,
                            &diagnostic->strongest_negative_valid,
                            &diagnostic->strongest_positive_speed,
                            &diagnostic->strongest_positive_magnitude,
                            &diagnostic->strongest_negative_speed,
                            &diagnostic->strongest_negative_magnitude);
    }
}

static void collect_near_trigger_record(const ops_sz_record_t *record,
                                        ops_capture_diagnostic_timing_t *timing) {
    for (uint8_t peak = 0u; peak < record->speed_count; ++peak) {
        update_signed_speed(record->speed[peak], record->magnitude[peak],
                            &timing->near_trigger_positive_speed_count,
                            &timing->near_trigger_negative_speed_count,
                            &timing->near_trigger_zero_speed_count,
                            &timing->near_trigger_strongest_positive_valid,
                            &timing->near_trigger_strongest_negative_valid,
                            &timing->near_trigger_strongest_positive_speed,
                            &timing->near_trigger_strongest_positive_magnitude,
                            &timing->near_trigger_strongest_negative_speed,
                            &timing->near_trigger_strongest_negative_magnitude);
    }
}

static void collect_sz(const ops_capture_t *capture,
                       ops_capture_diagnostic_t *diagnostic) {
    ops_capture_sz_diagnostic_t *sz = &diagnostic->sz;
    *sz = (ops_capture_sz_diagnostic_t){
        .validity = OPS_CAPTURE_DIAGNOSTIC_UNKNOWN,
        .record_count = capture->sz_count,
    };
    diagnostic->timing = (ops_capture_diagnostic_timing_t){0};
    if (capture->sz_count == 0u)
        return;
    if (capture->sz_count > OPS_SZ_MAX_RECORDS) {
        sz->validity = OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT;
        return;
    }
    uint32_t previous_offset_us = 0u;
    for (uint16_t index = 0u; index < capture->sz_count; ++index) {
        const ops_sz_record_t *record = &capture->sz[index];
        if (!record_is_well_formed(record) ||
            (index != 0u && record->time_offset_us < previous_offset_us)) {
            sz->validity = OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT;
            return;
        }
        if (!record_values_are_finite(record)) {
            sz->validity = OPS_CAPTURE_DIAGNOSTIC_INVALID_VALUE;
            return;
        }
        previous_offset_us = record->time_offset_us;
    }
    for (uint16_t index = 0u; index < capture->sz_count; ++index)
        collect_sz_record(&capture->sz[index], sz);
    sz->validity = OPS_CAPTURE_DIAGNOSTIC_VALID;

    if (!finite_times_are_ordered(capture))
        return;
    uint32_t trigger_offset = 0u;
    if (!trigger_offset_us(capture, &trigger_offset))
        return;
    ops_capture_diagnostic_timing_t *timing = &diagnostic->timing;
    timing->near_trigger_valid = true;
    for (uint16_t index = 0u; index < capture->sz_count; ++index) {
        const ops_sz_record_t *record = &capture->sz[index];
        if (!record_is_near_trigger(trigger_offset, record))
            continue;
        timing->near_trigger_record_count++;
        if (timing->near_trigger_records_scanned == 0u)
            timing->near_trigger_first_offset_us = record->time_offset_us;
        timing->near_trigger_last_offset_us = record->time_offset_us;
        timing->near_trigger_records_scanned++;
        collect_near_trigger_record(record, timing);
    }
}

bool ops_capture_diagnostics_collect(const ops_capture_t *capture,
                                     ops_capture_diagnostic_t *diagnostic) {
    if (capture == NULL || diagnostic == NULL)
        return false;
    *diagnostic = (ops_capture_diagnostic_t){
        .validity = OPS_CAPTURE_DIAGNOSTIC_UNKNOWN,
    };
    collect_iq(capture->i, capture->i_valid, capture->i_count,
               &diagnostic->i);
    collect_iq(capture->q, capture->q_valid, capture->q_count,
               &diagnostic->q);
    collect_sz(capture, diagnostic);
    if (diagnostic->i.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT ||
        diagnostic->q.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT ||
        diagnostic->sz.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT) {
        diagnostic->validity = OPS_CAPTURE_DIAGNOSTIC_INVALID_COUNT;
    } else if (diagnostic->sz.validity == OPS_CAPTURE_DIAGNOSTIC_INVALID_VALUE) {
        diagnostic->validity = OPS_CAPTURE_DIAGNOSTIC_INVALID_VALUE;
    } else if (!capture->valid) {
        /* Preserve observations for a partial/cancelled capture, but keep the
           aggregate status explicitly unknown. */
        diagnostic->validity = OPS_CAPTURE_DIAGNOSTIC_UNKNOWN;
    } else if (diagnostic->i.validity == OPS_CAPTURE_DIAGNOSTIC_VALID ||
               diagnostic->q.validity == OPS_CAPTURE_DIAGNOSTIC_VALID ||
               diagnostic->sz.validity == OPS_CAPTURE_DIAGNOSTIC_VALID) {
        diagnostic->validity = OPS_CAPTURE_DIAGNOSTIC_VALID;
    }
    return true;
}
