/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_CAPTURE_H
#define OPS_CAPTURE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define OPS_IQ_SAMPLE_COUNT 4096u
#define OPS_CAPTURE_SAMPLE_RATE_HZ 30000u
#define OPS_SZ_MAX_RECORDS 320u
#define OPS_SZ_MAX_PEAKS 5u

/* These reason codes are shared by the parser and its transport diagnostics. */
typedef enum {
    OPS_PARSER_REASON_NONE = 0,
    OPS_PARSER_REASON_UART_ERROR,
    OPS_PARSER_REASON_RESET,
    OPS_PARSER_REASON_CANCELLED,
    OPS_PARSER_REASON_INCOMPLETE_CAPTURE,
    OPS_PARSER_REASON_MALFORMED_JSON,
    OPS_PARSER_REASON_INVALID_NUMBER,
    OPS_PARSER_REASON_DUPLICATE_FIELD,
    OPS_PARSER_REASON_COUNT_MISMATCH,
    OPS_PARSER_REASON_UNSUPPORTED_UNIT,
    OPS_PARSER_REASON_UNSUPPORTED_LEGACY_FORMAT,
    OPS_PARSER_REASON_LINE_OVERFLOW,
    OPS_PARSER_REASON_TOKEN_OVERFLOW,
    OPS_PARSER_REASON_CAPTURE_OVERFLOW,
    OPS_PARSER_REASON_SZ_OVERFLOW,
    OPS_PARSER_REASON_STACK_OVERFLOW,
    OPS_PARSER_REASON_UNEXPECTED_MESSAGE,
} ops_parser_reason_t;

typedef enum {
    OPS_UNIT_UNKNOWN = 0,
    OPS_UNIT_MPH = 1,
} ops_unit_t;

/* Kept at exactly 48 bytes so 320 records consume 15,360 bytes. */
typedef struct {
    uint32_t time_offset_us;
    float speed[OPS_SZ_MAX_PEAKS];
    float magnitude[OPS_SZ_MAX_PEAKS];
    uint8_t speed_count;
    uint8_t magnitude_count;
    uint8_t unit;
    uint8_t flags;
} ops_sz_record_t;

_Static_assert(sizeof(ops_sz_record_t) == 48u, "OPS SZ records must remain 48 bytes");
_Static_assert(OPS_SZ_MAX_RECORDS * sizeof(ops_sz_record_t) + sizeof(double) < 16u * 1024u,
               "SZ records plus base time must remain below 16 KiB");

typedef struct {
    uint32_t bytes_received;
    uint32_t lines_completed;
    uint32_t empty_lines;
    uint32_t ignored_metadata;
    uint32_t max_line_bytes;
    uint16_t max_key_bytes;
    uint16_t max_string_bytes;
    uint16_t max_number_bytes;
    uint16_t max_token_bytes;
    uint8_t max_depth;
} ops_parser_diagnostics_t;

typedef struct {
    uint16_t i[OPS_IQ_SAMPLE_COUNT];
    uint16_t q[OPS_IQ_SAMPLE_COUNT];
    double sample_time_s;
    double trigger_time_s;
    double trigger_velocity_detected;
    double sz_base_time_s;
    ops_sz_record_t sz[OPS_SZ_MAX_RECORDS];
    uint16_t i_count;
    uint16_t q_count;
    uint16_t sz_count;
    uint32_t sample_rate_hz;
    bool sample_time_valid;
    bool trigger_time_valid;
    bool trigger_velocity_detected_valid;
    bool i_valid;
    bool q_valid;
    bool valid;
    bool clipped;
    bool clipping_known;
    ops_parser_reason_t reason;
    ops_parser_diagnostics_t diagnostics;
} ops_capture_t;

#endif /* OPS_CAPTURE_H */
