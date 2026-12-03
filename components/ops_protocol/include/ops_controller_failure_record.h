/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_CONTROLLER_FAILURE_RECORD_H
#define OPS_CONTROLLER_FAILURE_RECORD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define OPS_CONTROLLER_FAILURE_RECORD_FORMAT 1u
#define OPS_CONTROLLER_FAILURE_RECORD_SIZE 24u
#define OPS_CONTROLLER_FAILURE_RECORD_PROGRESS_FLAG 0x01u

/* Status tag 5 is deliberately a fixed scalar record.  The helper owns the
   little-endian layout so firmware and host golden tests share one contract
   without exposing parser arrays or dynamic strings. */
bool ops_controller_failure_record_encode(
    uint8_t controller_failure, uint8_t parser_reason,
    bool parser_progress_available, uint32_t capture_sequence,
    uint32_t snapshot_generation, uint32_t parser_bytes_received,
    uint16_t validity_mask, uint16_t i_count, uint16_t q_count,
    uint16_t sz_count, uint8_t out[OPS_CONTROLLER_FAILURE_RECORD_SIZE]);

#endif /* OPS_CONTROLLER_FAILURE_RECORD_H */
