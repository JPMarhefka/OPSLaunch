/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_controller_failure_record.h"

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

bool ops_controller_failure_record_encode(
    uint8_t controller_failure, uint8_t parser_reason,
    bool parser_progress_available, uint32_t capture_sequence,
    uint32_t snapshot_generation, uint32_t parser_bytes_received,
    uint16_t validity_mask, uint16_t i_count, uint16_t q_count,
    uint16_t sz_count, uint8_t out[OPS_CONTROLLER_FAILURE_RECORD_SIZE]) {
    if (out == NULL || controller_failure == 0u)
        return false;
    out[0] = OPS_CONTROLLER_FAILURE_RECORD_FORMAT;
    out[1] = controller_failure;
    out[2] = parser_reason;
    out[3] = parser_progress_available
                 ? OPS_CONTROLLER_FAILURE_RECORD_PROGRESS_FLAG : 0u;
    put_u32(&out[4], capture_sequence);
    put_u32(&out[8], snapshot_generation);
    put_u32(&out[12], parser_bytes_received);
    put_u16(&out[16], parser_progress_available ? validity_mask : 0u);
    put_u16(&out[18], parser_progress_available ? i_count : 0u);
    put_u16(&out[20], parser_progress_available ? q_count : 0u);
    put_u16(&out[22], parser_progress_available ? sz_count : 0u);
    return true;
}
