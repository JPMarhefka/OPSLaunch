/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_STREAM_PARSER_H
#define OPS_STREAM_PARSER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops_capture.h"

#define OPS_PARSER_MAX_DEPTH 16u
#define OPS_PARSER_KEY_TOKEN_MAX 64u
#define OPS_PARSER_STRING_TOKEN_MAX 96u
#define OPS_PARSER_NUMBER_TOKEN_MAX 64u
#define OPS_PARSER_QUIET_WINDOW_US UINT64_C(750000)

typedef enum {
    OPS_PARSER_STATUS_IN_PROGRESS = 0,
    OPS_PARSER_STATUS_COMPLETE,
    OPS_PARSER_STATUS_UART_ERROR,
    OPS_PARSER_STATUS_RESET,
    OPS_PARSER_STATUS_CANCELLED,
    OPS_PARSER_STATUS_INCOMPLETE_CAPTURE,
    OPS_PARSER_STATUS_FAILED,
} ops_parser_status_t;

/* Short aliases make the public polling contract easy to read at call sites. */
#define OPS_PARSER_IN_PROGRESS OPS_PARSER_STATUS_IN_PROGRESS
#define OPS_PARSER_COMPLETE OPS_PARSER_STATUS_COMPLETE

typedef enum {
    OPS_PARSER_INPUT_UART_ERROR = 0,
    OPS_PARSER_INPUT_RESET,
    OPS_PARSER_INPUT_CANCEL,
} ops_parser_input_event_t;

typedef enum {
    OPS_JSON_OBJECT = 1,
    OPS_JSON_ARRAY = 2,
} ops_json_container_kind_t;

typedef enum {
    OPS_ARRAY_GENERIC = 0,
    OPS_ARRAY_I,
    OPS_ARRAY_Q,
    OPS_ARRAY_SPEED,
    OPS_ARRAY_MAGNITUDE,
} ops_array_kind_t;

typedef enum {
    OPS_OBJECT_EXPECT_KEY_OR_END = 0,
    OPS_OBJECT_EXPECT_KEY,
    OPS_OBJECT_EXPECT_COLON,
    OPS_OBJECT_EXPECT_VALUE,
    OPS_OBJECT_AFTER_VALUE,
    OPS_ARRAY_EXPECT_VALUE_OR_END,
    OPS_ARRAY_EXPECT_VALUE,
    OPS_ARRAY_AFTER_VALUE,
} ops_json_state_t;

typedef enum {
    OPS_FIELD_UNKNOWN = 0,
    OPS_FIELD_I,
    OPS_FIELD_Q,
    OPS_FIELD_SAMPLE_TIME,
    OPS_FIELD_TRIGGER_TIME,
    OPS_FIELD_TRIGGER_VELOCITY_DETECTED,
    OPS_FIELD_TIME,
    OPS_FIELD_UNIT,
    OPS_FIELD_SPEED,
    OPS_FIELD_MAGNITUDE,
} ops_field_kind_t;

typedef struct {
    uint8_t kind;
    uint8_t state;
    uint8_t array_kind;
    uint8_t pending_field;
    uint16_t relevant_seen;
    bool has_any;
    bool after_comma;
    bool has_time;
    bool has_unit;
    bool has_speed;
    bool has_magnitude;
    double sz_time_s;
    uint8_t sz_unit;
    uint8_t speed_count;
    uint8_t magnitude_count;
    uint16_t element_count;
    float speed[OPS_SZ_MAX_PEAKS];
    float magnitude[OPS_SZ_MAX_PEAKS];
} ops_parser_frame_t;

typedef enum {
    OPS_TOKEN_NONE = 0,
    OPS_TOKEN_KEY,
    OPS_TOKEN_STRING,
    OPS_TOKEN_NUMBER,
    OPS_TOKEN_LITERAL,
} ops_parser_token_kind_t;

typedef struct {
    ops_capture_t *capture;
    ops_parser_status_t status;
    ops_parser_reason_t reason;
    uint64_t last_activity_us;
    uint64_t last_poll_us;
    uint32_t line_bytes;
    uint32_t global_fields;
    uint8_t depth;
    uint8_t token_frame;
    uint8_t token_field;
    uint8_t literal_length;
    uint8_t literal_index;
    uint8_t unicode_digits;
    bool received_byte;
    bool pending_cr;
    bool root_done;
    bool line_nonspace;
    bool token_escape;
    ops_parser_token_kind_t token_kind;
    uint32_t unicode_value;
    size_t token_length;
    char key_token[OPS_PARSER_KEY_TOKEN_MAX];
    char string_token[OPS_PARSER_STRING_TOKEN_MAX];
    char number_token[OPS_PARSER_NUMBER_TOKEN_MAX];
    const char *literal_expected;
    ops_parser_frame_t stack[OPS_PARSER_MAX_DEPTH];
} ops_parser_t;

/* Bounded scalar state captured after a terminal parser failure. This is a
   progress view: it does not expose I/Q/SZ sample storage or copy arrays. */
typedef struct {
    bool sample_time_valid;
    bool trigger_time_valid;
    bool i_valid;
    bool q_valid;
    bool sz_present;
    bool trigger_velocity_detected_valid;
    bool capture_valid;
    bool received_byte;
    bool pending_cr;
    bool root_done;
    bool line_nonspace;
    uint8_t depth;
    uint8_t token_frame;
    uint8_t token_field;
    uint8_t token_kind;
    uint8_t active_array_kind;
    uint16_t active_array_count;
    uint16_t token_length;
    uint32_t bytes_received;
    uint32_t lines_completed;
    uint32_t ignored_metadata;
    uint32_t line_bytes;
    uint16_t i_count;
    uint16_t q_count;
    uint16_t sz_count;
    uint64_t last_activity_us;
    uint64_t last_poll_us;
    uint64_t quiet_elapsed_us;
} ops_parser_progress_t;

_Static_assert(sizeof(ops_parser_progress_t) <= 96u,
               "parser progress diagnostics must remain bounded");

_Static_assert(sizeof(ops_parser_t) <= 4096u,
               "parser storage must remain a small fixed caller-owned object");

void ops_parser_init(ops_parser_t *parser, ops_capture_t *capture);
void ops_parser_reset(ops_parser_t *parser, ops_capture_t *capture);
ops_parser_status_t ops_parser_feed(ops_parser_t *parser,
                                    const uint8_t *bytes,
                                    size_t length,
                                    uint64_t now_us);
ops_parser_status_t ops_parser_poll(ops_parser_t *parser, uint64_t now_us);
void ops_parser_progress_read(const ops_parser_t *parser,
                              ops_parser_progress_t *progress);
ops_parser_status_t ops_parser_signal(ops_parser_t *parser,
                                      ops_parser_input_event_t event,
                                      uint64_t now_us);
ops_parser_status_t ops_parser_status(const ops_parser_t *parser);
ops_parser_reason_t ops_parser_reason(const ops_parser_t *parser);

#endif /* OPS_STREAM_PARSER_H */
