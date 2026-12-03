/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <math.h>
#include <string.h>

#include "launch_shot_result.h"

static const uint8_t k_extended_evidence_fixture[] = {
    0x01, 0x06, 0x01, 0x00, 0xdc, 0x05, 0x00, 0x00,
    0x04, 0x00, 0x00, 0x01, 0x08, 0x00, 0x00, 0x00,
    0x00, 0x00, 0xc0, 0x42, 0xf4, 0x01, 0x00, 0x00,
    0x00, 0x00, 0xc0, 0x42, 0x00, 0x00, 0x80, 0x3f,
    0x04, 0x00, 0x00, 0x00, 0x04, 0x29, 0x00, 0x00,
    0xc7, 0x09, 0xc1, 0x42, 0x33, 0x33, 0x73, 0x3f,
    0x05, 0x00, 0x00, 0x00, 0x14, 0x50, 0x00, 0x00,
    0x40, 0xc4, 0xc1, 0x42, 0x66, 0x66, 0x66, 0x3f,
    0x06, 0x00, 0x00, 0x00, 0x24, 0x77, 0x00, 0x00,
    0x4a, 0x4c, 0xc2, 0x42, 0x9a, 0x99, 0x59, 0x3f,
    0x07, 0x00, 0x00, 0x00, 0x34, 0x9e, 0x00, 0x00,
    0x20, 0xb2, 0xc2, 0x42, 0xcd, 0xcc, 0x4c, 0x3f,
    0x08, 0x00, 0x00, 0x00, 0x44, 0xc5, 0x00, 0x00,
    0x27, 0x00, 0xc3, 0x42, 0x00, 0x00, 0x40, 0x3f,
    0x09, 0x00, 0x00, 0x00,
};

static void test_snapshot_emits_all_five_metrics_in_wire_order(void) {
    radar_controller_snapshot_t snapshot = {0};
    snapshot.sequence = 17u;
    snapshot.completed_at_us = UINT64_C(0x1122334455667788);
    snapshot.config_revision = 9u;
    snapshot.shot.ball_speed_mph = (ops_metric_t){true, 98.5, OPS_METRIC_UNIT_MPH,
        OPS_SOURCE_OPS243_SZ, OPS_KIND_MEASURED, OPS_VALIDITY_VALID,
        OPS_METRIC_REASON_BALL_SELECTED, true, 0.75f};
    snapshot.shot.club_speed_mph = (ops_metric_t){true, 112.25, OPS_METRIC_UNIT_MPH,
        OPS_SOURCE_OPS243_SZ, OPS_KIND_MEASURED, OPS_VALIDITY_VALID,
        OPS_METRIC_REASON_CLUB_SELECTED, false, 0.0f};
    snapshot.shot.smash_factor = (ops_metric_t){true, 1.14, OPS_METRIC_UNIT_RATIO,
        OPS_SOURCE_SZ_DERIVED, OPS_KIND_DERIVED_MEASUREMENT, OPS_VALIDITY_VALID,
        OPS_METRIC_REASON_SMASH_DERIVED, false, 0.0f};
    snapshot.shot.impact_time_us = (ops_metric_t){true, 4567.0, OPS_METRIC_UNIT_US,
        OPS_SOURCE_XMC_TRIGGER, OPS_KIND_MEASURED, OPS_VALIDITY_VALID,
        OPS_METRIC_REASON_IMPACT_TRANSITION, false, 0.0f};
    snapshot.spin.present = true;
    snapshot.spin.unit = OPS_METRIC_UNIT_RPM;
    snapshot.spin.source = OPS_SOURCE_OPS243_IQ;
    snapshot.spin.kind = OPS_KIND_ESTIMATED;
    snapshot.spin.validity = OPS_VALIDITY_VALID;
    snapshot.spin.spin_rpm = 2310.0;
    snapshot.spin.confidence = 0.70;
    snapshot.spin.rejection_reason = OPS_SPIN_REJECT_SCRATCH_CAPACITY;
    ops_algorithm_timing_init(&snapshot.algorithm_timing, snapshot.sequence);
    snapshot.algorithm_timing.valid_mask = OPS_ALGORITHM_TIMING_IQ_FFT |
                                            OPS_ALGORITHM_TIMING_IQ_TOTAL |
                                            OPS_ALGORITHM_TIMING_SPIN_TOTAL |
                                            OPS_ALGORITHM_TIMING_OVERALL;
    snapshot.algorithm_timing.iq_fft_us = 101u;
    snapshot.algorithm_timing.iq_total_us = 303u;
    snapshot.algorithm_timing.spin_total_us = 404u;
    snapshot.algorithm_timing.overall_us = 707u;
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    assert(launch_shot_result_encode(&snapshot, packet, sizeof(packet), &packet_size) ==
           OPS_BLE_OK);
    ops_ble_message_view_t message;
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    size_t offset = 0u;
    unsigned count = 0u;
    uint16_t previous = 0u;
    ops_ble_tlv_view_t field;
    while (ops_ble_next_tlv(&message, &offset, &field) == OPS_BLE_OK) {
        if (field.tag != 0x20u)
            continue;
        assert(field.length == 16u || field.length == 20u);
        uint16_t id = (uint16_t)field.value[0] | (uint16_t)field.value[1] << 8u;
        assert(id == ++count && id > previous);
        if (id == 1u) {
            uint32_t confidence_bits = (uint32_t)field.value[16] |
                                       (uint32_t)field.value[17] << 8u |
                                       (uint32_t)field.value[18] << 16u |
                                       (uint32_t)field.value[19] << 24u;
            float confidence = 0.0f;
            memcpy(&confidence, &confidence_bits, sizeof(confidence));
            assert(field.length == 20u);
            assert((field.value[2] & 2u) != 0u);
            assert(fabsf(confidence - 0.75f) < 1e-6f);
        }
        previous = id;
    }
    assert(count == 5u);
    ops_ble_tlv_view_t timing_field;
    assert(ops_ble_find_tlv(&message, OPS_SHOT_RESULT_TIMING_TAG,
                            &timing_field) == OPS_BLE_OK);
    assert(timing_field.length == OPS_SHOT_RESULT_TIMING_WIRE_SIZE);
    assert(timing_field.value[0] == OPS_ALGORITHM_TIMING_VERSION);
    assert(timing_field.value[1] == snapshot.algorithm_timing.valid_mask);
    assert(timing_field.value[4] == snapshot.sequence);
    assert(timing_field.value[8] == 0u && timing_field.value[9] == 0u);
    /* Optional diagnostics are ignored when unknown or malformed; the
       canonical five metrics remain readable and legacy peers need not know
       this extension. */
    uint8_t unknown_timing[OPS_BLE_MAX_MESSAGE];
    memcpy(unknown_timing, packet, packet_size);
    size_t timing_payload_offset =
        (size_t)(timing_field.value - packet);
    unknown_timing[timing_payload_offset] = 99u;
    assert(ops_ble_decode(unknown_timing, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    ops_ble_tlv_view_t spin_field;
    assert(ops_ble_find_tlv(&message, 0x20u, &spin_field) == OPS_BLE_OK);
    while (spin_field.value[0] != 5u || spin_field.value[1] != 0u) {
        size_t next = 0u;
        bool found = false;
        while (ops_ble_next_tlv(&message, &next, &spin_field) == OPS_BLE_OK) {
            if (spin_field.tag == 0x20u && spin_field.value[0] == 5u &&
                spin_field.value[1] == 0u) { found = true; break; }
        }
        assert(found);
        break;
    }
    assert(spin_field.value[7] == OPS_SPIN_REJECT_SCRATCH_CAPACITY);

    snapshot.accepted_result_valid = true;
    snapshot.accepted_sequence = 3u;
    snapshot.accepted_completed_at_us = UINT64_C(0x8877665544332211);
    snapshot.accepted_config_revision = 4u;
    snapshot.sequence = 8u;
    snapshot.completed_at_us = UINT64_C(0x0102030405060708);
    snapshot.config_revision = 12u;
    assert(launch_shot_result_encode(&snapshot, packet, sizeof(packet),
                                     &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(message.sequence == 3u);
    assert(ops_ble_find_tlv(&message, 2u, &field) == OPS_BLE_OK);
    assert(field.length == 4u);
    assert(field.value[0] == 4u && field.value[1] == 0u &&
           field.value[2] == 0u && field.value[3] == 0u);
    assert(ops_ble_find_tlv(&message, OPS_SHOT_RESULT_TIMING_TAG,
                            &timing_field) != OPS_BLE_OK);

    snapshot.launch_evidence.usable = true;
    snapshot.launch_evidence.version = OPS_LAUNCH_EVIDENCE_VERSION;
    snapshot.launch_evidence.point_count = 6u;
    snapshot.launch_evidence.association_policy = OPS_LAUNCH_EVIDENCE_POLICY_VERSION;
    snapshot.launch_evidence.impact_offset_us = 1500u;
    snapshot.launch_evidence.selected_record_index = 4u;
    snapshot.launch_evidence.selected_peak_index = 0u;
    snapshot.launch_evidence.impact_source = OPS_SOURCE_OPS243_SZ;
    snapshot.launch_evidence.impact_reason = OPS_METRIC_REASON_IMPACT_TRANSITION;
    snapshot.launch_evidence.selected_speed_mph = 96.0f;
    /* Keep the C wire fixture self-consistent with the selected evidence
       speed so the decoded packet can exercise the complete mobile pipeline. */
    snapshot.shot.ball_speed_mph.value = 96.0;
    static const float evidence_radial_speed[] = {
        96.0f, 96.5191f, 96.8833f, 97.1490f, 97.3479f, 97.5003f,
    };
    for (unsigned index = 0u; index < 6u; ++index) {
        snapshot.launch_evidence.points[index].time_offset_us = 500u + index * 10000u;
        snapshot.launch_evidence.points[index].radial_speed_mph = evidence_radial_speed[index];
        snapshot.launch_evidence.points[index].normalized_weight = 1.0f - index * 0.05f;
        snapshot.launch_evidence.points[index].record_index = (uint16_t)(4u + index);
        snapshot.launch_evidence.points[index].peak_index = 0u;
    }
    assert(launch_shot_result_encode(&snapshot, packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    assert(ops_ble_find_tlv(&message, 0x21u, &field) == OPS_BLE_OK);
    assert(field.length == 116u);
    assert(field.length == sizeof(k_extended_evidence_fixture));
    assert(memcmp(field.value, k_extended_evidence_fixture,
                  sizeof(k_extended_evidence_fixture)) == 0);
    assert(field.value[0] == 1u && field.value[1] == 6u && field.value[2] == 1u);

    /* The optional projection is omitted when its immutable source identity
       is not representable, while the five legacy metrics remain encoded. */
    snapshot.launch_evidence.points[1].record_index =
        snapshot.launch_evidence.points[0].record_index;
    assert(launch_shot_result_encode(&snapshot, packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    assert(ops_ble_find_tlv(&message, 0x21u, &field) != OPS_BLE_OK);
    snapshot.launch_evidence.points[1].record_index = 5u;
    snapshot.launch_evidence.points[0].radial_speed_mph = 96.1f;
    assert(launch_shot_result_encode(&snapshot, packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    assert(ops_ble_find_tlv(&message, 0x21u, &field) != OPS_BLE_OK);

    /* Restore the valid projection for the duplicate-field framing check. */
    snapshot.launch_evidence.points[0].radial_speed_mph = 96.0f;
    assert(launch_shot_result_encode(&snapshot, packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    assert(ops_ble_find_tlv(&message, 0x21u, &field) == OPS_BLE_OK);

    /* A duplicate optional TLV is still a structurally readable frame. The
       phone can retain the five raw metrics and report evidence ambiguity. */
    const size_t duplicate_length = 4u + field.length;
    assert(packet_size + duplicate_length <= sizeof(packet));
    memmove(packet + packet_size, field.value - 4u, duplicate_length);
    packet_size += duplicate_length;
    const uint16_t payload_length = (uint16_t)(packet_size - OPS_BLE_HEADER_SIZE);
    packet[10] = (uint8_t)payload_length;
    packet[11] = (uint8_t)(payload_length >> 8u);
    assert(ops_ble_decode(packet, packet_size, &message) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&message) == OPS_BLE_OK);
    uint8_t corrupt[OPS_BLE_MAX_MESSAGE];
    memcpy(corrupt, packet, packet_size);
    corrupt[10] ^= 1u;
    assert(ops_ble_decode(corrupt, packet_size, &message) == OPS_BLE_ERR_LENGTH);
}

int main(void) {
    test_snapshot_emits_all_five_metrics_in_wire_order();
    return 0;
}
