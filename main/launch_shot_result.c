/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_shot_result.h"

#include <math.h>
#include <string.h>

static void put_u16(uint8_t *out, uint16_t value) {
    out[0] = (uint8_t)value;
    out[1] = (uint8_t)(value >> 8u);
}

static void put_u32(uint8_t *out, uint32_t value) {
    out[0] = (uint8_t)value;
    out[1] = (uint8_t)(value >> 8u);
    out[2] = (uint8_t)(value >> 16u);
    out[3] = (uint8_t)(value >> 24u);
}

static void put_f32(uint8_t *out, float value) {
    uint32_t bits = 0u;
    memcpy(&bits, &value, sizeof(bits));
    put_u32(out, bits);
}

static bool valid_metric(const ops_metric_t *metric, unsigned reason_max) {
    if (metric == NULL || metric->unit > OPS_METRIC_UNIT_RPM ||
        metric->source > OPS_SOURCE_SZ_DERIVED || metric->kind > OPS_KIND_UNAVAILABLE ||
        metric->validity > OPS_VALIDITY_UNAVAILABLE ||
        (unsigned)metric->reason > reason_max ||
        (!metric->present && metric->confidence_present))
        return false;
    return (!metric->present || (isfinite(metric->value) &&
                                 (!metric->confidence_present || isfinite(metric->confidence))));
}

static bool encode_metric(uint16_t id, const ops_metric_t *metric,
                          unsigned reason_max,
                          uint8_t *storage, size_t *length) {
    if (!valid_metric(metric, reason_max) || storage == NULL || length == NULL)
        return false;
    put_u16(storage, id);
    storage[2] = (uint8_t)((metric->present ? 1u : 0u) |
                           (metric->confidence_present ? 2u : 0u));
    storage[3] = (uint8_t)metric->unit;
    storage[4] = (uint8_t)metric->source;
    storage[5] = (uint8_t)metric->kind;
    storage[6] = (uint8_t)metric->validity;
    storage[7] = (uint8_t)metric->reason;
    *length = 8u;
    if (metric->present) {
        uint64_t bits = 0u;
        memcpy(&bits, &metric->value, sizeof(bits));
        for (unsigned index = 0u; index < 8u; ++index)
            storage[(*length)++] = (uint8_t)(bits >> (index * 8u));
    }
    if (metric->confidence_present) {
        uint32_t bits = 0u;
        memcpy(&bits, &metric->confidence, sizeof(bits));
        put_u32(storage + *length, bits);
        *length += 4u;
    }
    return *length == 8u || *length == 16u || *length == 20u;
}

ops_ble_status_t launch_shot_result_encode_projection(
    const radar_controller_result_projection_t *projection,
    uint8_t *out, size_t capacity, size_t *out_size) {
    if (projection == NULL || out == NULL || out_size == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    uint8_t timestamp[8];
    uint8_t revision[4];
    uint32_t sequence = projection->sequence;
    uint64_t completed_at_us = projection->completed_at_us;
    for (unsigned index = 0u; index < sizeof(timestamp); ++index)
        timestamp[index] = (uint8_t)(completed_at_us >> (index * 8u));
    put_u32(revision, projection->config_revision);
    uint8_t metric_storage[5][20];
    size_t metric_lengths[5] = {0u};
    ops_metric_t metrics[5] = {
        projection->shot.ball_speed_mph,
        projection->shot.club_speed_mph,
        projection->shot.smash_factor,
        projection->shot.impact_time_us,
        {
            .present = projection->spin.present,
            .value = projection->spin.spin_rpm,
            .unit = projection->spin.unit,
            .source = projection->spin.source,
            .kind = projection->spin.kind,
            .validity = projection->spin.validity,
            .reason = (ops_metric_reason_t)projection->spin.rejection_reason,
            .confidence_present = projection->spin.present,
            .confidence = (float)projection->spin.confidence,
        },
    };
    ops_ble_field_t fields[9] = {
        {1u, OPS_BLE_WIRE_U64, sizeof(timestamp), timestamp},
        {2u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
    };
    for (size_t index = 0u; index < 5u; ++index) {
        unsigned reason_max = index == 4u
                                  ? (unsigned)OPS_SPIN_REJECT_SCRATCH_CAPACITY
                                  : (unsigned)OPS_METRIC_REASON_SMASH_DERIVED;
        if (!encode_metric((uint16_t)(index + 1u), &metrics[index], reason_max,
                           metric_storage[index], &metric_lengths[index]))
            return OPS_BLE_ERR_RANGE;
        fields[index + 2u] = (ops_ble_field_t){0x20u, OPS_BLE_WIRE_BYTES,
                                                (uint16_t)metric_lengths[index],
                                                metric_storage[index]};
    }
    size_t field_count = 7u;
    uint8_t evidence_storage[20u + 16u * OPS_LAUNCH_EVIDENCE_MAX_POINTS];
    size_t evidence_length = 0u;
    const ops_launch_evidence_t *evidence = &projection->launch_evidence;
    if (evidence->usable && evidence->version == OPS_LAUNCH_EVIDENCE_VERSION &&
        evidence->association_policy == OPS_LAUNCH_EVIDENCE_POLICY_VERSION &&
        evidence->omission_reason == OPS_LAUNCH_EVIDENCE_REASON_NONE &&
        evidence->point_count >= OPS_LAUNCH_EVIDENCE_MIN_POINTS &&
        evidence->point_count <= OPS_LAUNCH_EVIDENCE_MAX_POINTS &&
        (evidence->clipping_flags & 0xfcu) == 0u &&
        (evidence->clipping_flags & 0x03u) != 0x03u &&
        evidence->impact_source == OPS_SOURCE_OPS243_SZ &&
        evidence->impact_reason == OPS_METRIC_REASON_IMPACT_TRANSITION &&
        evidence->selected_record_index < OPS_SZ_MAX_RECORDS &&
        evidence->selected_peak_index < OPS_SZ_MAX_PEAKS &&
        isfinite(evidence->selected_speed_mph) && evidence->selected_speed_mph > 0.0f) {
        evidence_storage[0] = evidence->version;
        evidence_storage[1] = evidence->point_count;
        evidence_storage[2] = evidence->association_policy;
        evidence_storage[3] = evidence->clipping_flags;
        put_u32(evidence_storage + 4u, evidence->impact_offset_us);
        put_u16(evidence_storage + 8u, evidence->selected_record_index);
        evidence_storage[10] = evidence->selected_peak_index;
        evidence_storage[11] = evidence->impact_source;
        evidence_storage[12] = evidence->impact_reason;
        evidence_storage[13] = evidence_storage[14] = evidence_storage[15] = 0u;
        put_f32(evidence_storage + 16u, evidence->selected_speed_mph);
        evidence_length = 20u;
        bool valid_points = true;
        uint32_t previous_time = 0u;
        uint16_t previous_record = 0u;
        bool anchor_found = false;
        for (uint8_t index = 0u; index < evidence->point_count; ++index) {
            const ops_launch_evidence_point_t *point = &evidence->points[index];
            if (point->reserved != 0u || !isfinite(point->radial_speed_mph) ||
                point->radial_speed_mph <= 0.0f ||
                point->radial_speed_mph > 150.0f ||
                point->radial_speed_mph < evidence->selected_speed_mph * 0.70f ||
                point->radial_speed_mph > evidence->selected_speed_mph * 1.02f ||
                point->time_offset_us == 0u ||
                point->time_offset_us > OPS_LAUNCH_EVIDENCE_MAX_POST_IMPACT_US ||
                point->record_index >= OPS_SZ_MAX_RECORDS ||
                point->peak_index >= OPS_SZ_MAX_PEAKS ||
                !isfinite(point->normalized_weight) ||
                point->normalized_weight <= 0.0f || point->normalized_weight > 1.0f ||
                (index != 0u && point->record_index <= previous_record) ||
                (index != 0u && point->time_offset_us <= previous_time)) {
                valid_points = false;
                break;
            }
            if (point->record_index == evidence->selected_record_index &&
                point->peak_index == evidence->selected_peak_index) {
                if (fabsf(point->radial_speed_mph - evidence->selected_speed_mph) > 0.05f)
                    valid_points = false;
                anchor_found = true;
            }
            put_u32(evidence_storage + evidence_length, point->time_offset_us);
            put_f32(evidence_storage + evidence_length + 4u, point->radial_speed_mph);
            put_f32(evidence_storage + evidence_length + 8u, point->normalized_weight);
            put_u16(evidence_storage + evidence_length + 12u, point->record_index);
            evidence_storage[evidence_length + 14u] = point->peak_index;
            evidence_storage[evidence_length + 15u] = 0u;
            previous_time = point->time_offset_us;
            previous_record = point->record_index;
            evidence_length += 16u;
        }
        if (valid_points && anchor_found) {
            fields[field_count++] = (ops_ble_field_t){0x21u, OPS_BLE_WIRE_BYTES,
                                                       (uint16_t)evidence_length,
                                                       evidence_storage};
        } else {
            evidence_length = 0u;
        }
    }
    const ops_algorithm_timing_t *timing = &projection->algorithm_timing;
    uint8_t timing_storage[OPS_SHOT_RESULT_TIMING_WIRE_SIZE] = {0};
    bool timing_valid = timing->version == OPS_ALGORITHM_TIMING_VERSION &&
                        timing->capture_id == sequence && timing->valid_mask != 0u;
    if (timing_valid) {
        timing_storage[0] = timing->version;
        timing_storage[1] = timing->valid_mask;
        put_u32(timing_storage + 4u, timing->capture_id);
        put_u32(timing_storage + 8u, timing->iq_coefficients_us);
        put_u32(timing_storage + 12u, timing->iq_fft_us);
        put_u32(timing_storage + 16u, timing->iq_peakscan_us);
        put_u32(timing_storage + 20u, timing->iq_total_us);
        put_u32(timing_storage + 24u, timing->sz_total_us);
        put_u32(timing_storage + 28u, timing->spin_total_us);
        put_u32(timing_storage + 32u, timing->overall_us);
        put_u32(timing_storage + 36u, timing->acquisition_us);
        fields[field_count++] = (ops_ble_field_t){OPS_SHOT_RESULT_TIMING_TAG,
                                                   OPS_BLE_WIRE_BYTES,
                                                   OPS_SHOT_RESULT_TIMING_WIRE_SIZE,
                                                   timing_storage};
    }
    return ops_ble_encode(OPS_BLE_MSG_SHOT_RESULT, 0u, sequence,
                          fields, field_count,
                          out, capacity, out_size);
}

ops_ble_status_t launch_shot_result_encode(const radar_controller_snapshot_t *snapshot,
                                           uint8_t *out,
                                           size_t capacity,
                                           size_t *out_size) {
    if (snapshot == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    radar_controller_result_projection_t projection = {
        .valid = snapshot->accepted_result_valid,
        .sequence = snapshot->accepted_result_valid ? snapshot->accepted_sequence : snapshot->sequence,
        .completed_at_us = snapshot->accepted_result_valid ? snapshot->accepted_completed_at_us : snapshot->completed_at_us,
        .config_revision = snapshot->accepted_result_valid ? snapshot->accepted_config_revision : snapshot->config_revision,
        .shot = snapshot->shot,
        .spin = {
            .present = snapshot->spin.present,
            .unit = snapshot->spin.unit,
            .source = snapshot->spin.source,
            .kind = snapshot->spin.kind,
            .validity = snapshot->spin.validity,
            .rejection_reason = snapshot->spin.rejection_reason,
            .spin_rpm = snapshot->spin.spin_rpm,
            .confidence = snapshot->spin.confidence,
        },
        .launch_evidence = snapshot->launch_evidence,
        .algorithm_timing = snapshot->algorithm_timing,
    };
    return launch_shot_result_encode_projection(&projection, out, capacity, out_size);
}
