/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_launch_evidence.h"

#include <math.h>
#include <stddef.h>
#include <string.h>

static bool finite_positive(float value) {
    return isfinite(value) && value > 0.0f;
}

static bool record_shape_is_valid(const ops_sz_record_t *record) {
    return record != NULL && record->speed_count != 0u &&
           record->speed_count <= OPS_SZ_MAX_PEAKS &&
           record->magnitude_count == record->speed_count &&
           record->unit == OPS_UNIT_MPH;
}

static ops_launch_evidence_reason_t validate_records(const ops_capture_t *capture) {
    uint32_t previous = 0u;
    for (uint16_t index = 0u; index < capture->sz_count; ++index) {
        const ops_sz_record_t *record = &capture->sz[index];
        if (!record_shape_is_valid(record))
            return OPS_LAUNCH_EVIDENCE_REASON_RECORD_SHAPE;
        if (index != 0u && record->time_offset_us <= previous)
            return OPS_LAUNCH_EVIDENCE_REASON_OUT_OF_ORDER_RECORD;
        previous = record->time_offset_us;
        for (uint8_t peak = 0u; peak < record->speed_count; ++peak) {
            if (!isfinite(record->speed[peak]) ||
                !isfinite(record->magnitude[peak]))
                return OPS_LAUNCH_EVIDENCE_REASON_NONFINITE_RECORD;
        }
    }
    return OPS_LAUNCH_EVIDENCE_REASON_NONE;
}

static bool rounded_u32(double value, uint32_t *out) {
    if (!isfinite(value) || value < 0.0 || value > (double)UINT32_MAX + 0.5)
        return false;
    value = floor(value + 0.5);
    if (value > (double)UINT32_MAX)
        return false;
    *out = (uint32_t)value;
    return true;
}

static bool eligible_peak(const ops_sz_record_t *record,
                          float selected_speed,
                          uint8_t *peak_out) {
    unsigned eligible = 0u;
    uint8_t selected = 0u;
    const float minimum = selected_speed * 0.70f;
    const float maximum = selected_speed * 1.02f;
    for (uint8_t peak = 0u; peak < record->speed_count; ++peak) {
        const float speed = record->speed[peak];
        const float magnitude = record->magnitude[peak];
        const float radial = fabsf(speed);
        if (speed < 0.0f && finite_positive(magnitude) &&
            finite_positive(radial) && radial <= 150.0f &&
            radial >= minimum && radial <= maximum) {
            ++eligible;
            selected = peak;
        }
    }
    if (eligible != 1u)
        return false;
    *peak_out = selected;
    return true;
}

static ops_launch_evidence_reason_t count_candidates(
    const ops_capture_t *capture, uint32_t impact_offset, float selected_speed,
    uint16_t selected_record, uint8_t selected_peak, uint16_t *count_out, float *maximum_out,
    bool *anchor_connected, uint16_t *anchor_ordinal_out) {
    uint16_t count = 0u;
    float maximum = 0.0f;
    bool anchor_present = false;
    uint32_t previous_time = 0u;
    bool previous_valid = false;
    uint16_t anchor_ordinal = UINT16_MAX;
    for (uint16_t index = 0u; index < capture->sz_count; ++index) {
        const ops_sz_record_t *record = &capture->sz[index];
        if (record->time_offset_us <= impact_offset ||
            record->time_offset_us - impact_offset > OPS_LAUNCH_EVIDENCE_MAX_POST_IMPACT_US)
            continue;
        uint8_t peak = 0u;
        unsigned eligible = 0u;
        const float minimum = selected_speed * 0.70f;
        const float maximum_speed = selected_speed * 1.02f;
        for (uint8_t candidate = 0u; candidate < record->speed_count; ++candidate) {
            float speed = record->speed[candidate];
            float magnitude = record->magnitude[candidate];
            if (speed < 0.0f && finite_positive(magnitude) &&
                fabsf(speed) <= 150.0f && fabsf(speed) >= minimum &&
                fabsf(speed) <= maximum_speed) {
                ++eligible;
                peak = candidate;
            }
        }
        if (eligible == 0u)
            return OPS_LAUNCH_EVIDENCE_REASON_NO_ELIGIBLE_PEAK;
        if (eligible > 1u)
            return OPS_LAUNCH_EVIDENCE_REASON_AMBIGUOUS_PEAK;
        if (previous_valid && previous_time == record->time_offset_us)
            return OPS_LAUNCH_EVIDENCE_REASON_DUPLICATE_TIME;
        previous_valid = true;
        previous_time = record->time_offset_us;
        const float magnitude = record->magnitude[peak];
        if (magnitude > maximum)
            maximum = magnitude;
        ++count;
        if (index == selected_record) {
            if (peak != selected_peak)
                return OPS_LAUNCH_EVIDENCE_REASON_INVALID_ANCHOR;
            anchor_present = true;
            anchor_ordinal = (uint16_t)(count - 1u);
        }
    }
    *count_out = count;
    *maximum_out = maximum;
    *anchor_connected = anchor_present;
    *anchor_ordinal_out = anchor_ordinal;
    if (count < OPS_LAUNCH_EVIDENCE_MIN_POINTS)
        return OPS_LAUNCH_EVIDENCE_REASON_TOO_FEW_POINTS;
    if (!anchor_present)
        return OPS_LAUNCH_EVIDENCE_REASON_ANCHOR_DISCONNECTED;
    return OPS_LAUNCH_EVIDENCE_REASON_NONE;
}

bool ops_launch_evidence_build(const ops_capture_t *capture,
                               ops_process_status_t shot_status,
                               const ops_shot_result_t *shot,
                               const ops_shot_diagnostics_t *diagnostics,
                               ops_launch_evidence_t *evidence) {
    if (evidence == NULL)
        return false;
    memset(evidence, 0, sizeof(*evidence));
    evidence->version = OPS_LAUNCH_EVIDENCE_VERSION;
    evidence->association_policy = OPS_LAUNCH_EVIDENCE_POLICY_VERSION;
    evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_NULL_INPUT;
    if (capture == NULL || shot == NULL || diagnostics == NULL)
        return true;
    evidence->clipping_flags = (capture->clipping_known ? 1u : 0u) |
                               (capture->clipped ? 2u : 0u);
    if (capture->clipping_known && capture->clipped) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_KNOWN_CLIPPING;
        return true;
    }
    if (shot_status != OPS_PROCESS_STATUS_OK || !capture->valid) {
        evidence->omission_reason = capture->valid
            ? OPS_LAUNCH_EVIDENCE_REASON_INVALID_BALL
            : OPS_LAUNCH_EVIDENCE_REASON_INVALID_CAPTURE;
        return true;
    }
    if (!shot->ball_speed_mph.present ||
        !isfinite(shot->ball_speed_mph.value) ||
        shot->ball_speed_mph.value <= 0.0 ||
        shot->ball_speed_mph.validity != OPS_VALIDITY_VALID) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_INVALID_BALL;
        return true;
    }
    if (!diagnostics->impact_stage_present ||
        !diagnostics->impact_transition_present ||
        diagnostics->impact_source != OPS_SOURCE_OPS243_SZ ||
        diagnostics->impact_reason != OPS_METRIC_REASON_IMPACT_TRANSITION) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_NO_IMPACT_TRANSITION;
        return true;
    }
    if (diagnostics->ball_selected_record_index >= capture->sz_count) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_INVALID_ANCHOR;
        return true;
    }
    const ops_sz_record_t *anchor =
        &capture->sz[diagnostics->ball_selected_record_index];
    if (diagnostics->ball_selected_peak_index >= anchor->speed_count ||
        anchor->speed[diagnostics->ball_selected_peak_index] >= 0.0f ||
        !finite_positive(anchor->magnitude[diagnostics->ball_selected_peak_index]) ||
        fabsf(fabsf(anchor->speed[diagnostics->ball_selected_peak_index]) -
              (float)shot->ball_speed_mph.value) > 0.05f) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_INVALID_ANCHOR;
        return true;
    }
    uint32_t impact_offset = 0u;
    if (!rounded_u32(diagnostics->impact_stage_time_us, &impact_offset)) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_RANGE;
        return true;
    }
    if (anchor->time_offset_us <= impact_offset ||
        anchor->time_offset_us - impact_offset > OPS_LAUNCH_EVIDENCE_MAX_POST_IMPACT_US) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_ANCHOR_DISCONNECTED;
        return true;
    }
    ops_launch_evidence_reason_t reason = validate_records(capture);
    if (reason != OPS_LAUNCH_EVIDENCE_REASON_NONE) {
        evidence->omission_reason = reason;
        return true;
    }
    uint16_t total = 0u;
    float maximum = 0.0f;
    bool anchor_connected = false;
    uint16_t anchor_ordinal = UINT16_MAX;
    reason = count_candidates(capture, impact_offset,
                              (float)shot->ball_speed_mph.value,
                              diagnostics->ball_selected_record_index,
                              diagnostics->ball_selected_peak_index,
                              &total, &maximum, &anchor_connected,
                              &anchor_ordinal);
    if (reason != OPS_LAUNCH_EVIDENCE_REASON_NONE) {
        evidence->omission_reason = reason;
        return true;
    }
    if (!finite_positive(maximum)) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_NONFINITE_EVIDENCE;
        return true;
    }
    const uint16_t selected_count = total > OPS_LAUNCH_EVIDENCE_MAX_POINTS
                                        ? OPS_LAUNCH_EVIDENCE_MAX_POINTS : total;
    uint16_t target_ordinals[OPS_LAUNCH_EVIDENCE_MAX_POINTS];
    for (uint16_t target = 0u; target < selected_count; ++target) {
        target_ordinals[target] = selected_count == 1u
            ? 0u
            : (uint16_t)(((uint32_t)target * (total - 1u) +
                          (selected_count - 1u) / 2u) /
                         (selected_count - 1u));
    }
    bool anchor_selected = false;
    for (uint16_t target = 0u; target < selected_count; ++target)
        anchor_selected |= target_ordinals[target] == anchor_ordinal;
    if (!anchor_selected && selected_count > 2u) {
        uint16_t nearest = 1u;
        uint16_t nearest_distance = UINT16_MAX;
        for (uint16_t target = 1u; target + 1u < selected_count; ++target) {
            const uint16_t target_ordinal = target_ordinals[target];
            const uint16_t distance = target_ordinal > anchor_ordinal
                ? target_ordinal - anchor_ordinal : anchor_ordinal - target_ordinal;
            if (distance < nearest_distance) {
                nearest = target;
                nearest_distance = distance;
            }
        }
        target_ordinals[nearest] = anchor_ordinal;
    }
    /* Replacing an interior coverage target can move it in source order. */
    for (uint16_t i = 1u; i < selected_count; ++i) {
        uint16_t value = target_ordinals[i];
        uint16_t j = i;
        while (j != 0u && target_ordinals[j - 1u] > value) {
            target_ordinals[j] = target_ordinals[j - 1u];
            --j;
        }
        target_ordinals[j] = value;
    }
    uint16_t ordinal = 0u;
    uint16_t selected_ordinal = 0u;
    for (uint16_t index = 0u; index < capture->sz_count; ++index) {
        const ops_sz_record_t *record = &capture->sz[index];
        if (record->time_offset_us <= impact_offset ||
            record->time_offset_us - impact_offset > OPS_LAUNCH_EVIDENCE_MAX_POST_IMPACT_US)
            continue;
        uint8_t peak = 0u;
        if (!eligible_peak(record, (float)shot->ball_speed_mph.value, &peak))
            continue;
        uint16_t target_ordinal = target_ordinals[selected_ordinal];
        if (ordinal != target_ordinal) {
            ++ordinal;
            continue;
        }
        ops_launch_evidence_point_t *point = &evidence->points[selected_ordinal++];
        point->time_offset_us = record->time_offset_us - impact_offset;
        point->radial_speed_mph = fabsf(record->speed[peak]);
        point->normalized_weight = record->magnitude[peak] / maximum;
        point->record_index = index;
        point->peak_index = peak;
        point->reserved = 0u;
        ++ordinal;
    }
    if (selected_ordinal != selected_count || selected_count < OPS_LAUNCH_EVIDENCE_MIN_POINTS) {
        evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_TOO_FEW_POINTS;
        return true;
    }
    evidence->usable = true;
    evidence->point_count = (uint8_t)selected_count;
    evidence->impact_offset_us = impact_offset;
    evidence->selected_record_index = diagnostics->ball_selected_record_index;
    evidence->selected_peak_index = diagnostics->ball_selected_peak_index;
    evidence->impact_source = (uint8_t)diagnostics->impact_source;
    evidence->impact_reason = (uint8_t)diagnostics->impact_reason;
    evidence->selected_speed_mph = (float)shot->ball_speed_mph.value;
    evidence->omission_reason = OPS_LAUNCH_EVIDENCE_REASON_NONE;
    return true;
}
