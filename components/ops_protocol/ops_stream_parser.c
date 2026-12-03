/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_stream_parser.h"

#include <ctype.h>
#include <errno.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    OPS_PARSER_MAX_LINE_BYTES = 65536u,
    OPS_FIELD_BIT_I = 1u << 0,
    OPS_FIELD_BIT_Q = 1u << 1,
    OPS_FIELD_BIT_SAMPLE_TIME = 1u << 2,
    OPS_FIELD_BIT_TRIGGER_TIME = 1u << 3,
    OPS_FIELD_BIT_TRIGGER_VELOCITY_DETECTED = 1u << 4,
    OPS_FIELD_BIT_TIME = 1u << 5,
    OPS_FIELD_BIT_UNIT = 1u << 6,
    OPS_FIELD_BIT_SPEED = 1u << 7,
    OPS_FIELD_BIT_MAGNITUDE = 1u << 8,
};

static bool is_space(uint8_t value) {
    return value == (uint8_t)' ' || value == (uint8_t)'\t';
}

static bool is_number_character(uint8_t value) {
    return (value >= (uint8_t)'0' && value <= (uint8_t)'9') ||
           value == (uint8_t)'-' || value == (uint8_t)'+' ||
           value == (uint8_t)'.' || value == (uint8_t)'e' ||
           value == (uint8_t)'E';
}

static bool is_hex(uint8_t value) {
    return (value >= (uint8_t)'0' && value <= (uint8_t)'9') ||
           (value >= (uint8_t)'a' && value <= (uint8_t)'f') ||
           (value >= (uint8_t)'A' && value <= (uint8_t)'F');
}

static uint8_t hex_value(uint8_t value) {
    if (value >= (uint8_t)'0' && value <= (uint8_t)'9')
        return (uint8_t)(value - (uint8_t)'0');
    if (value >= (uint8_t)'a' && value <= (uint8_t)'f')
        return (uint8_t)(value - (uint8_t)'a' + 10u);
    return (uint8_t)(value - (uint8_t)'A' + 10u);
}

static ops_parser_status_t status_for_reason(ops_parser_reason_t reason) {
    switch (reason) {
    case OPS_PARSER_REASON_UART_ERROR:
        return OPS_PARSER_STATUS_UART_ERROR;
    case OPS_PARSER_REASON_RESET:
        return OPS_PARSER_STATUS_RESET;
    case OPS_PARSER_REASON_CANCELLED:
        return OPS_PARSER_STATUS_CANCELLED;
    case OPS_PARSER_REASON_INCOMPLETE_CAPTURE:
        return OPS_PARSER_STATUS_INCOMPLETE_CAPTURE;
    default:
        return OPS_PARSER_STATUS_FAILED;
    }
}

static bool is_terminal(const ops_parser_t *parser) {
    return parser->status != OPS_PARSER_STATUS_IN_PROGRESS;
}

static void fail_parser(ops_parser_t *parser, ops_parser_reason_t reason) {
    if (is_terminal(parser))
        return;
    parser->reason = reason;
    parser->status = status_for_reason(reason);
    if (parser->capture != NULL) {
        parser->capture->valid = false;
        parser->capture->reason = reason;
    }
}

static void update_token_high_water(ops_parser_t *parser) {
    if (parser->capture == NULL)
        return;
    size_t length = parser->token_length;
    if (length > UINT16_MAX)
        length = UINT16_MAX;
    if (length > parser->capture->diagnostics.max_token_bytes)
        parser->capture->diagnostics.max_token_bytes = (uint16_t)length;
    if (parser->token_kind == OPS_TOKEN_KEY &&
        length > parser->capture->diagnostics.max_key_bytes)
        parser->capture->diagnostics.max_key_bytes = (uint16_t)length;
    if (parser->token_kind == OPS_TOKEN_STRING &&
        length > parser->capture->diagnostics.max_string_bytes)
        parser->capture->diagnostics.max_string_bytes = (uint16_t)length;
    if (parser->token_kind == OPS_TOKEN_NUMBER &&
        length > parser->capture->diagnostics.max_number_bytes)
        parser->capture->diagnostics.max_number_bytes = (uint16_t)length;
}

static bool append_token(ops_parser_t *parser, char *buffer, size_t capacity, uint8_t value) {
    if (parser->token_length + 1u >= capacity) {
        fail_parser(parser, OPS_PARSER_REASON_TOKEN_OVERFLOW);
        return false;
    }
    buffer[parser->token_length++] = (char)value;
    buffer[parser->token_length] = '\0';
    update_token_high_water(parser);
    return true;
}

static uint32_t field_bit(ops_field_kind_t field) {
    switch (field) {
    case OPS_FIELD_I:
        return OPS_FIELD_BIT_I;
    case OPS_FIELD_Q:
        return OPS_FIELD_BIT_Q;
    case OPS_FIELD_SAMPLE_TIME:
        return OPS_FIELD_BIT_SAMPLE_TIME;
    case OPS_FIELD_TRIGGER_TIME:
        return OPS_FIELD_BIT_TRIGGER_TIME;
    case OPS_FIELD_TRIGGER_VELOCITY_DETECTED:
        return OPS_FIELD_BIT_TRIGGER_VELOCITY_DETECTED;
    case OPS_FIELD_TIME:
        return OPS_FIELD_BIT_TIME;
    case OPS_FIELD_UNIT:
        return OPS_FIELD_BIT_UNIT;
    case OPS_FIELD_SPEED:
        return OPS_FIELD_BIT_SPEED;
    case OPS_FIELD_MAGNITUDE:
        return OPS_FIELD_BIT_MAGNITUDE;
    default:
        return 0u;
    }
}

static ops_field_kind_t field_for_key(const ops_parser_t *parser,
                                      const ops_parser_frame_t *frame) {
    if (parser->depth != 1u || frame != &parser->stack[0])
        return OPS_FIELD_UNKNOWN;
    if (strcmp(parser->key_token, "I") == 0)
        return OPS_FIELD_I;
    if (strcmp(parser->key_token, "Q") == 0)
        return OPS_FIELD_Q;
    if (strcmp(parser->key_token, "sample_time") == 0)
        return OPS_FIELD_SAMPLE_TIME;
    if (strcmp(parser->key_token, "trigger_time") == 0)
        return OPS_FIELD_TRIGGER_TIME;
    if (strcmp(parser->key_token, "trigger_velocity_detected") == 0)
        return OPS_FIELD_TRIGGER_VELOCITY_DETECTED;
    if (strcmp(parser->key_token, "time") == 0)
        return OPS_FIELD_TIME;
    if (strcmp(parser->key_token, "unit") == 0)
        return OPS_FIELD_UNIT;
    if (strcmp(parser->key_token, "speed") == 0)
        return OPS_FIELD_SPEED;
    if (strcmp(parser->key_token, "magnitude") == 0)
        return OPS_FIELD_MAGNITUDE;
    return OPS_FIELD_UNKNOWN;
}

static bool is_capture_field(ops_field_kind_t field) {
    return field == OPS_FIELD_I || field == OPS_FIELD_Q ||
           field == OPS_FIELD_SAMPLE_TIME || field == OPS_FIELD_TRIGGER_TIME ||
           field == OPS_FIELD_TRIGGER_VELOCITY_DETECTED;
}

static bool is_legacy_start(uint8_t value) {
    return value == (uint8_t)'#' || value == (uint8_t)'%' ||
           value == (uint8_t)'P' || value == (uint8_t)'H' ||
           value == (uint8_t)'I' || value == (uint8_t)'K' ||
           value == (uint8_t)'L' || value == (uint8_t)'D' ||
           value == (uint8_t)'V';
}

static bool push_frame(ops_parser_t *parser, uint8_t kind, uint8_t array_kind) {
    if (parser->depth >= OPS_PARSER_MAX_DEPTH) {
        fail_parser(parser, OPS_PARSER_REASON_STACK_OVERFLOW);
        return false;
    }
    ops_parser_frame_t *frame = &parser->stack[parser->depth++];
    *frame = (ops_parser_frame_t){0};
    frame->kind = kind;
    frame->array_kind = array_kind;
    frame->state = kind == OPS_JSON_OBJECT
                       ? OPS_OBJECT_EXPECT_KEY_OR_END
                       : OPS_ARRAY_EXPECT_VALUE_OR_END;
    if (parser->capture != NULL && parser->depth > parser->capture->diagnostics.max_depth)
        parser->capture->diagnostics.max_depth = parser->depth;
    return true;
}

static bool strict_decimal(const char *text, double *value) {
    size_t index = 0u;
    if (text[index] == '-')
        index++;
    if (text[index] == '0') {
        index++;
        if (text[index] >= '0' && text[index] <= '9')
            return false;
    } else {
        if (text[index] < '1' || text[index] > '9')
            return false;
        while (text[index] >= '0' && text[index] <= '9')
            index++;
    }
    if (text[index] == '.') {
        index++;
        if (text[index] < '0' || text[index] > '9')
            return false;
        while (text[index] >= '0' && text[index] <= '9')
            index++;
    }
    if (text[index] == 'e' || text[index] == 'E') {
        index++;
        if (text[index] == '+' || text[index] == '-')
            index++;
        if (text[index] < '0' || text[index] > '9')
            return false;
        while (text[index] >= '0' && text[index] <= '9')
            index++;
    }
    if (text[index] != '\0')
        return false;

    errno = 0;
    char *end = NULL;
    double parsed = strtod(text, &end);
    if (end == text || *end != '\0' || errno == ERANGE || !isfinite(parsed))
        return false;
    *value = parsed;
    return true;
}

static bool parse_u16(const char *text, uint16_t *value) {
    if (strchr(text, '.') != NULL || strchr(text, 'e') != NULL ||
        strchr(text, 'E') != NULL || text[0] == '-')
        return false;
    if (text[0] == '\0')
        return false;
    uint32_t result = 0u;
    for (size_t index = 0u; text[index] != '\0'; index++) {
        if (text[index] < '0' || text[index] > '9')
            return false;
        uint32_t digit = (uint32_t)(text[index] - '0');
        if (result > (UINT32_MAX - digit) / 10u)
            return false;
        result = result * 10u + digit;
        if (result > UINT16_MAX)
            return false;
    }
    *value = (uint16_t)result;
    return true;
}

static bool parse_float_finite(const char *text, float *value) {
    double parsed = 0.0;
    if (!strict_decimal(text, &parsed) || !isfinite(parsed) ||
        fabs(parsed) > (double)FLT_MAX)
        return false;
    *value = (float)parsed;
    return isfinite(*value);
}

static bool object_scalar_done(ops_parser_t *parser,
                               ops_parser_frame_t *frame,
                               ops_field_kind_t field,
                               double number,
                               bool is_number,
                               bool is_string,
                               bool is_literal) {
    if (field == OPS_FIELD_I || field == OPS_FIELD_Q ||
        field == OPS_FIELD_SPEED || field == OPS_FIELD_MAGNITUDE)
        return fail_parser(parser, OPS_PARSER_REASON_COUNT_MISMATCH), false;
    if (field == OPS_FIELD_SAMPLE_TIME || field == OPS_FIELD_TRIGGER_TIME) {
        if (!is_number || number < 0.0 || !isfinite(number)) {
            fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
            return false;
        }
        if (field == OPS_FIELD_SAMPLE_TIME) {
            parser->capture->sample_time_s = number;
            parser->capture->sample_time_valid = true;
        } else {
            parser->capture->trigger_time_s = number;
            parser->capture->trigger_time_valid = true;
        }
    } else if (field == OPS_FIELD_TRIGGER_VELOCITY_DETECTED) {
        if (!is_number || !isfinite(number)) {
            fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
            return false;
        }
        parser->capture->trigger_velocity_detected = number;
        parser->capture->trigger_velocity_detected_valid = true;
    } else if (field == OPS_FIELD_TIME) {
        if (!is_number || number < 0.0 || !isfinite(number)) {
            fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
            return false;
        }
        frame->sz_time_s = number;
        frame->has_time = true;
    } else if (field == OPS_FIELD_UNIT) {
        if (!is_string) {
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        }
        frame->has_unit = true;
        frame->sz_unit = OPS_UNIT_MPH;
    } else if (is_literal && field != OPS_FIELD_UNKNOWN) {
        fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
        return false;
    }
    frame->state = OPS_OBJECT_AFTER_VALUE;
    frame->has_any = true;
    return true;
}

static bool array_scalar_done(ops_parser_t *parser,
                              ops_parser_frame_t *frame,
                              bool is_number,
                              bool is_string,
                              bool is_literal) {
    if (!is_number && frame->array_kind != OPS_ARRAY_GENERIC) {
        fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
        return false;
    }
    if (frame->array_kind == OPS_ARRAY_GENERIC) {
        if (frame->element_count == UINT16_MAX) {
            fail_parser(parser, OPS_PARSER_REASON_CAPTURE_OVERFLOW);
            return false;
        }
        frame->element_count++;
        frame->state = OPS_ARRAY_AFTER_VALUE;
        frame->has_any = true;
        (void)is_string;
        (void)is_literal;
        return true;
    }
    frame->state = OPS_ARRAY_AFTER_VALUE;
    frame->has_any = true;
    return true;
}

static bool finish_sz_array(ops_parser_t *parser,
                            ops_parser_frame_t *array,
                            ops_parser_frame_t *parent) {
    if (array->element_count == 0u || array->element_count > OPS_SZ_MAX_PEAKS) {
        fail_parser(parser, OPS_PARSER_REASON_COUNT_MISMATCH);
        return false;
    }
    if (array->array_kind == OPS_ARRAY_SPEED) {
        parent->speed_count = (uint8_t)array->element_count;
        memcpy(parent->speed, array->speed, sizeof(parent->speed));
        parent->has_speed = true;
    } else {
        parent->magnitude_count = (uint8_t)array->element_count;
        memcpy(parent->magnitude, array->magnitude, sizeof(parent->magnitude));
        parent->has_magnitude = true;
    }
    return true;
}

static bool close_array(ops_parser_t *parser) {
    if (parser->depth == 0u)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *array = &parser->stack[parser->depth - 1u];
    if (array->kind != OPS_JSON_ARRAY)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    if (array->state != OPS_ARRAY_EXPECT_VALUE_OR_END &&
        array->state != OPS_ARRAY_AFTER_VALUE)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    if (array->array_kind == OPS_ARRAY_I || array->array_kind == OPS_ARRAY_Q) {
        if (array->element_count != OPS_IQ_SAMPLE_COUNT) {
            fail_parser(parser, OPS_PARSER_REASON_COUNT_MISMATCH);
            return false;
        }
        if (array->array_kind == OPS_ARRAY_I) {
            parser->capture->i_count = array->element_count;
            parser->capture->i_valid = true;
        } else {
            parser->capture->q_count = array->element_count;
            parser->capture->q_valid = true;
        }
    } else if (array->array_kind == OPS_ARRAY_SPEED ||
               array->array_kind == OPS_ARRAY_MAGNITUDE) {
        if (parser->depth < 2u ||
            !finish_sz_array(parser, array, &parser->stack[parser->depth - 2u]))
            return false;
    }
    parser->depth--;
    if (parser->depth == 0u)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *parent = &parser->stack[parser->depth - 1u];
    parent->state = parent->kind == OPS_JSON_OBJECT
                        ? OPS_OBJECT_AFTER_VALUE
                        : OPS_ARRAY_AFTER_VALUE;
    parent->has_any = true;
    return true;
}

static bool commit_sz_record(ops_parser_t *parser, const ops_parser_frame_t *frame) {
    if (frame->sz_unit != OPS_UNIT_MPH) {
        fail_parser(parser, OPS_PARSER_REASON_UNSUPPORTED_UNIT);
        return false;
    }
    if (frame->speed_count == 0u || frame->magnitude_count == 0u ||
        frame->speed_count != frame->magnitude_count ||
        frame->speed_count > OPS_SZ_MAX_PEAKS ||
        frame->magnitude_count > OPS_SZ_MAX_PEAKS) {
        fail_parser(parser, OPS_PARSER_REASON_COUNT_MISMATCH);
        return false;
    }
    if (parser->capture->sz_count >= OPS_SZ_MAX_RECORDS) {
        fail_parser(parser, OPS_PARSER_REASON_SZ_OVERFLOW);
        return false;
    }

    double base = parser->capture->sz_count == 0u
                      ? frame->sz_time_s
                      : parser->capture->sz_base_time_s;
    if (parser->capture->sz_count == 0u)
        parser->capture->sz_base_time_s = base;
    double delta_us = (frame->sz_time_s - base) * 1000000.0;
    if (!isfinite(delta_us) || delta_us < 0.0 ||
        delta_us > (double)UINT32_MAX + 0.5) {
        fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
        return false;
    }
    uint64_t rounded = (uint64_t)floor(delta_us + 0.5);
    if (rounded > UINT32_MAX) {
        fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
        return false;
    }
    ops_sz_record_t *record = &parser->capture->sz[parser->capture->sz_count++];
    *record = (ops_sz_record_t){0};
    record->time_offset_us = (uint32_t)rounded;
    record->speed_count = frame->speed_count;
    record->magnitude_count = frame->magnitude_count;
    record->unit = frame->sz_unit;
    memcpy(record->speed, frame->speed, sizeof(record->speed));
    memcpy(record->magnitude, frame->magnitude, sizeof(record->magnitude));
    return true;
}

static bool finish_root_object(ops_parser_t *parser, const ops_parser_frame_t *frame) {
    bool has_capture_field = (frame->relevant_seen & (OPS_FIELD_BIT_I | OPS_FIELD_BIT_Q |
                                                       OPS_FIELD_BIT_SAMPLE_TIME |
                                                       OPS_FIELD_BIT_TRIGGER_TIME |
                                                       OPS_FIELD_BIT_TRIGGER_VELOCITY_DETECTED)) != 0u;
    bool has_sz_array = frame->has_speed || frame->has_magnitude;
    bool has_all_sz = frame->has_time && frame->has_unit && frame->has_speed &&
                      frame->has_magnitude;
    if (has_all_sz) {
        return commit_sz_record(parser, frame);
    }
    if (has_sz_array) {
        fail_parser(parser, OPS_PARSER_REASON_COUNT_MISMATCH);
        return false;
    }
    if (!has_capture_field)
        parser->capture->diagnostics.ignored_metadata++;
    return true;
}

static bool close_object(ops_parser_t *parser) {
    if (parser->depth == 0u)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *object = &parser->stack[parser->depth - 1u];
    if (object->kind != OPS_JSON_OBJECT ||
        (object->state != OPS_OBJECT_EXPECT_KEY_OR_END &&
         object->state != OPS_OBJECT_AFTER_VALUE))
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    if (parser->depth == 1u) {
        if (!finish_root_object(parser, object))
            return false;
        parser->depth = 0u;
        parser->root_done = true;
        return true;
    }
    parser->depth--;
    ops_parser_frame_t *parent = &parser->stack[parser->depth - 1u];
    parent->state = parent->kind == OPS_JSON_OBJECT
                        ? OPS_OBJECT_AFTER_VALUE
                        : OPS_ARRAY_AFTER_VALUE;
    parent->has_any = true;
    return true;
}

static bool value_started_is_allowed(ops_field_kind_t field, uint8_t value) {
    if (field == OPS_FIELD_I || field == OPS_FIELD_Q ||
        field == OPS_FIELD_SPEED || field == OPS_FIELD_MAGNITUDE)
        return value == (uint8_t)'[';
    if (field == OPS_FIELD_TRIGGER_VELOCITY_DETECTED)
        return value == (uint8_t)'{' || value == (uint8_t)'-' ||
               (value >= (uint8_t)'0' && value <= (uint8_t)'9');
    if (field == OPS_FIELD_SAMPLE_TIME || field == OPS_FIELD_TRIGGER_TIME ||
        field == OPS_FIELD_TIME)
        return value == (uint8_t)'-' || (value >= (uint8_t)'0' && value <= (uint8_t)'9');
    if (field == OPS_FIELD_UNIT)
        return value == (uint8_t)'"';
    return true;
}

static bool begin_literal(ops_parser_t *parser, const char *expected) {
    parser->token_kind = OPS_TOKEN_LITERAL;
    parser->token_length = 0u;
    parser->literal_expected = expected;
    parser->literal_length = (uint8_t)strlen(expected);
    parser->literal_index = 1u;
    return true;
}

static bool begin_number(ops_parser_t *parser,
                         ops_parser_frame_t *frame,
                         uint8_t value) {
    parser->token_kind = OPS_TOKEN_NUMBER;
    parser->token_frame = (uint8_t)(parser->depth - 1u);
    parser->token_field = frame->kind == OPS_JSON_OBJECT
                              ? frame->pending_field
                              : OPS_FIELD_UNKNOWN;
    parser->token_length = 0u;
    return append_token(parser, parser->number_token,
                        sizeof(parser->number_token), value);
}

static bool begin_string(ops_parser_t *parser,
                         ops_parser_frame_t *frame,
                         bool key) {
    parser->token_kind = key ? OPS_TOKEN_KEY : OPS_TOKEN_STRING;
    parser->token_frame = (uint8_t)(parser->depth - 1u);
    parser->token_field = key ? OPS_FIELD_UNKNOWN : frame->pending_field;
    parser->token_length = 0u;
    parser->token_escape = false;
    parser->unicode_digits = 0u;
    parser->unicode_value = 0u;
    return true;
}

static bool consume_number(ops_parser_t *parser) {
    if (parser->token_frame >= parser->depth)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *frame = &parser->stack[parser->token_frame];
    double number = 0.0;
    if (!strict_decimal(parser->number_token, &number)) {
        fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
        return false;
    }
    ops_field_kind_t field = (ops_field_kind_t)parser->token_field;
    parser->token_kind = OPS_TOKEN_NONE;
    parser->token_length = 0u;
    if (frame->kind == OPS_JSON_ARRAY) {
        if (frame->array_kind == OPS_ARRAY_I || frame->array_kind == OPS_ARRAY_Q) {
            uint16_t sample = 0u;
            if (!parse_u16(parser->number_token, &sample)) {
                fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
                return false;
            }
            if (frame->element_count >= OPS_IQ_SAMPLE_COUNT) {
                fail_parser(parser, OPS_PARSER_REASON_CAPTURE_OVERFLOW);
                return false;
            }
            if (frame->array_kind == OPS_ARRAY_I)
                parser->capture->i[frame->element_count] = sample;
            else
                parser->capture->q[frame->element_count] = sample;
            frame->element_count++;
            frame->state = OPS_ARRAY_AFTER_VALUE;
            frame->has_any = true;
            return true;
        }
        if (frame->array_kind == OPS_ARRAY_SPEED ||
            frame->array_kind == OPS_ARRAY_MAGNITUDE) {
            float value = 0.0f;
            if (!parse_float_finite(parser->number_token, &value)) {
                fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
                return false;
            }
            if (frame->element_count >= OPS_SZ_MAX_PEAKS) {
                fail_parser(parser, OPS_PARSER_REASON_SZ_OVERFLOW);
                return false;
            }
            if (frame->array_kind == OPS_ARRAY_SPEED)
                frame->speed[frame->element_count] = value;
            else
                frame->magnitude[frame->element_count] = value;
            frame->element_count++;
            frame->state = OPS_ARRAY_AFTER_VALUE;
            frame->has_any = true;
            return true;
        }
        return array_scalar_done(parser, frame, true, false, false);
    }
    return object_scalar_done(parser, frame, field, number, true, false, false);
}

static bool consume_literal(ops_parser_t *parser) {
    if (parser->literal_index != parser->literal_length)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    if (parser->token_frame >= parser->depth)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *frame = &parser->stack[parser->token_frame];
    ops_field_kind_t field = (ops_field_kind_t)parser->token_field;
    parser->token_kind = OPS_TOKEN_NONE;
    parser->token_length = 0u;
    if (frame->kind == OPS_JSON_ARRAY)
        return array_scalar_done(parser, frame, false, false, true);
    return object_scalar_done(parser, frame, field, 0.0, false, false, true);
}

static bool consume_string(ops_parser_t *parser) {
    if (parser->token_frame >= parser->depth)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *frame = &parser->stack[parser->token_frame];
    if (parser->token_kind == OPS_TOKEN_KEY) {
        ops_field_kind_t field = field_for_key(parser, frame);
        uint32_t bit = field_bit(field);
        if (bit != 0u && (frame->relevant_seen & bit) != 0u) {
            fail_parser(parser, OPS_PARSER_REASON_DUPLICATE_FIELD);
            return false;
        }
        if (bit != 0u)
            frame->relevant_seen = (uint16_t)(frame->relevant_seen | bit);
        if (parser->depth == 1u && is_capture_field(field)) {
            if ((parser->global_fields & bit) != 0u) {
                fail_parser(parser, OPS_PARSER_REASON_DUPLICATE_FIELD);
                return false;
            }
            parser->global_fields |= bit;
        }
        frame->pending_field = (uint8_t)field;
        frame->state = OPS_OBJECT_EXPECT_COLON;
        frame->has_any = true;
        parser->token_kind = OPS_TOKEN_NONE;
        parser->token_length = 0u;
        return true;
    }
    ops_field_kind_t field = (ops_field_kind_t)parser->token_field;
    bool okay = true;
    if (field == OPS_FIELD_UNIT) {
        if (strcmp(parser->string_token, "mph") != 0)
            frame->sz_unit = OPS_UNIT_UNKNOWN;
        else
            frame->sz_unit = OPS_UNIT_MPH;
        frame->has_unit = true;
        frame->state = OPS_OBJECT_AFTER_VALUE;
        frame->has_any = true;
    } else if (frame->kind == OPS_JSON_ARRAY) {
        okay = array_scalar_done(parser, frame, false, true, false);
    } else {
        okay = object_scalar_done(parser, frame, field, 0.0, false, true, false);
    }
    parser->token_kind = OPS_TOKEN_NONE;
    parser->token_length = 0u;
    return okay;
}

static bool begin_value(ops_parser_t *parser, uint8_t value) {
    if (parser->depth == 0u)
        return fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON), false;
    ops_parser_frame_t *frame = &parser->stack[parser->depth - 1u];
    ops_field_kind_t field = frame->kind == OPS_JSON_OBJECT
                                 ? (ops_field_kind_t)frame->pending_field
                                 : OPS_FIELD_UNKNOWN;
    if (frame->kind == OPS_JSON_ARRAY && frame->array_kind != OPS_ARRAY_GENERIC &&
        !(value == (uint8_t)'-' || (value >= (uint8_t)'0' && value <= (uint8_t)'9'))) {
        fail_parser(parser, (value == (uint8_t)'N' || value == (uint8_t)'I')
                               ? OPS_PARSER_REASON_INVALID_NUMBER
                               : OPS_PARSER_REASON_MALFORMED_JSON);
        return false;
    }
    if (!value_started_is_allowed(field, value)) {
        if ((field == OPS_FIELD_SAMPLE_TIME || field == OPS_FIELD_TRIGGER_TIME ||
             field == OPS_FIELD_TIME || field == OPS_FIELD_I || field == OPS_FIELD_Q ||
             field == OPS_FIELD_SPEED || field == OPS_FIELD_MAGNITUDE) &&
            (value == (uint8_t)'N' || value == (uint8_t)'I')) {
            fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
            return false;
        }
        fail_parser(parser, field == OPS_FIELD_I || field == OPS_FIELD_Q ||
                             field == OPS_FIELD_SPEED || field == OPS_FIELD_MAGNITUDE
                         ? OPS_PARSER_REASON_COUNT_MISMATCH
                         : OPS_PARSER_REASON_MALFORMED_JSON);
        return false;
    }
    if (value == (uint8_t)'{') {
        return push_frame(parser, OPS_JSON_OBJECT, OPS_ARRAY_GENERIC);
    }
    if (value == (uint8_t)'[') {
        uint8_t array_kind = OPS_ARRAY_GENERIC;
        if (field == OPS_FIELD_I)
            array_kind = OPS_ARRAY_I;
        else if (field == OPS_FIELD_Q)
            array_kind = OPS_ARRAY_Q;
        else if (field == OPS_FIELD_SPEED)
            array_kind = OPS_ARRAY_SPEED;
        else if (field == OPS_FIELD_MAGNITUDE)
            array_kind = OPS_ARRAY_MAGNITUDE;
        return push_frame(parser, OPS_JSON_ARRAY, array_kind);
    }
    if (value == (uint8_t)'"')
        return begin_string(parser, frame, false);
    if (value == (uint8_t)'-' || (value >= (uint8_t)'0' && value <= (uint8_t)'9'))
        return begin_number(parser, frame, value);
    if (value == (uint8_t)'t')
        return begin_literal(parser, "true");
    if (value == (uint8_t)'f')
        return begin_literal(parser, "false");
    if (value == (uint8_t)'n')
        return begin_literal(parser, "null");
    if (value == (uint8_t)'N' || value == (uint8_t)'I') {
        fail_parser(parser, OPS_PARSER_REASON_INVALID_NUMBER);
        return false;
    }
    fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
    return false;
}

static bool finish_line(ops_parser_t *parser) {
    if (parser->token_kind == OPS_TOKEN_NUMBER) {
        if (!consume_number(parser))
            return false;
    } else if (parser->token_kind == OPS_TOKEN_LITERAL) {
        if (!consume_literal(parser))
            return false;
    } else if (parser->token_kind != OPS_TOKEN_NONE) {
        fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
        return false;
    }
    if (parser->depth == 0u && parser->root_done) {
        parser->capture->diagnostics.lines_completed++;
        if (parser->line_bytes > parser->capture->diagnostics.max_line_bytes)
            parser->capture->diagnostics.max_line_bytes = parser->line_bytes;
        parser->line_bytes = 0u;
        parser->line_nonspace = false;
        parser->root_done = false;
        parser->pending_cr = false;
        return true;
    }
    if (parser->depth == 0u && !parser->line_nonspace) {
        parser->capture->diagnostics.empty_lines++;
        parser->capture->diagnostics.lines_completed++;
        parser->line_bytes = 0u;
        parser->pending_cr = false;
        return true;
    }
    fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
    return false;
}

static bool process_token_byte(ops_parser_t *parser, uint8_t value, bool *reprocess) {
    *reprocess = false;
    if (parser->token_kind == OPS_TOKEN_NUMBER) {
        if (is_number_character(value))
            return append_token(parser, parser->number_token,
                                sizeof(parser->number_token), value);
        if (!consume_number(parser))
            return false;
        *reprocess = true;
        return true;
    }
    if (parser->token_kind == OPS_TOKEN_LITERAL) {
        if (parser->literal_index < parser->literal_length) {
            if (value != (uint8_t)parser->literal_expected[parser->literal_index]) {
                fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
                return false;
            }
            parser->literal_index++;
            return true;
        }
        if (!consume_literal(parser))
            return false;
        *reprocess = true;
        return true;
    }
    if (parser->token_kind != OPS_TOKEN_KEY && parser->token_kind != OPS_TOKEN_STRING)
        return true;
    if (parser->unicode_digits != 0u) {
        if (!is_hex(value)) {
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        }
        parser->unicode_value = (parser->unicode_value << 4u) | hex_value(value);
        parser->unicode_digits--;
        if (parser->unicode_digits == 0u) {
            char *buffer = parser->token_kind == OPS_TOKEN_KEY
                               ? parser->key_token
                               : parser->string_token;
            uint8_t decoded = parser->unicode_value <= 0x7fu
                                   ? (uint8_t)parser->unicode_value
                                   : (uint8_t)'?';
            if (!append_token(parser, buffer,
                              parser->token_kind == OPS_TOKEN_KEY
                                  ? sizeof(parser->key_token)
                                  : sizeof(parser->string_token),
                              decoded))
                return false;
        }
        return true;
    }
    if (parser->token_escape) {
        parser->token_escape = false;
        if (value == (uint8_t)'u') {
            parser->unicode_digits = 4u;
            parser->unicode_value = 0u;
            return true;
        }
        uint8_t decoded = value;
        switch (value) {
        case '"':
        case '\\':
        case '/':
            break;
        case 'b':
            decoded = '\b';
            break;
        case 'f':
            decoded = '\f';
            break;
        case 'n':
            decoded = '\n';
            break;
        case 'r':
            decoded = '\r';
            break;
        case 't':
            decoded = '\t';
            break;
        default:
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        }
        char *buffer = parser->token_kind == OPS_TOKEN_KEY
                           ? parser->key_token
                           : parser->string_token;
        return append_token(parser, buffer,
                            parser->token_kind == OPS_TOKEN_KEY
                                ? sizeof(parser->key_token)
                                : sizeof(parser->string_token),
                            decoded);
    }
    if (value == (uint8_t)'\\') {
        parser->token_escape = true;
        return true;
    }
    if (value == (uint8_t)'"') {
        return parser->token_kind == OPS_TOKEN_KEY
                   ? consume_string(parser)
                   : consume_string(parser);
    }
    if (value < 0x20u) {
        fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
        return false;
    }
    char *buffer = parser->token_kind == OPS_TOKEN_KEY
                       ? parser->key_token
                       : parser->string_token;
    return append_token(parser, buffer,
                        parser->token_kind == OPS_TOKEN_KEY
                            ? sizeof(parser->key_token)
                            : sizeof(parser->string_token),
                        value);
}

static bool process_regular_byte(ops_parser_t *parser, uint8_t value) {
    if (parser->depth == 0u) {
        if (parser->root_done) {
            if (is_space(value))
                return true;
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        }
        if (is_space(value))
            return true;
        if (value == (uint8_t)'{')
            return push_frame(parser, OPS_JSON_OBJECT, OPS_ARRAY_GENERIC);
        if (is_legacy_start(value)) {
            fail_parser(parser, OPS_PARSER_REASON_UNSUPPORTED_LEGACY_FORMAT);
            return false;
        }
        fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
        return false;
    }

    ops_parser_frame_t *frame = &parser->stack[parser->depth - 1u];
    if (frame->kind == OPS_JSON_OBJECT) {
        switch (frame->state) {
        case OPS_OBJECT_EXPECT_KEY_OR_END:
            if (is_space(value))
                return true;
            if (value == (uint8_t)'"')
                return begin_string(parser, frame, true);
            if (value == (uint8_t)'}')
                return close_object(parser);
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        case OPS_OBJECT_EXPECT_KEY:
            if (is_space(value))
                return true;
            if (value == (uint8_t)'"')
                return begin_string(parser, frame, true);
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        case OPS_OBJECT_EXPECT_COLON:
            if (is_space(value))
                return true;
            if (value == (uint8_t)':') {
                frame->state = OPS_OBJECT_EXPECT_VALUE;
                return true;
            }
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        case OPS_OBJECT_EXPECT_VALUE:
            if (is_space(value))
                return true;
            return begin_value(parser, value);
        case OPS_OBJECT_AFTER_VALUE:
            if (is_space(value))
                return true;
            if (value == (uint8_t)',') {
                frame->state = OPS_OBJECT_EXPECT_KEY;
                frame->after_comma = true;
                return true;
            }
            if (value == (uint8_t)'}')
                return close_object(parser);
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        default:
            break;
        }
    } else {
        switch (frame->state) {
        case OPS_ARRAY_EXPECT_VALUE_OR_END:
        case OPS_ARRAY_EXPECT_VALUE:
            if (is_space(value))
                return true;
            if (value == (uint8_t)']' && frame->state == OPS_ARRAY_EXPECT_VALUE_OR_END)
                return close_array(parser);
            return begin_value(parser, value);
        case OPS_ARRAY_AFTER_VALUE:
            if (is_space(value))
                return true;
            if (value == (uint8_t)',') {
                frame->state = OPS_ARRAY_EXPECT_VALUE;
                return true;
            }
            if (value == (uint8_t)']')
                return close_array(parser);
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            return false;
        default:
            break;
        }
    }
    fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
    return false;
}

static bool process_byte(ops_parser_t *parser, uint8_t value) {
    bool reprocess = true;
    while (reprocess && !is_terminal(parser)) {
        reprocess = false;
        if (parser->token_kind != OPS_TOKEN_NONE) {
            if (!process_token_byte(parser, value, &reprocess))
                return false;
            continue;
        }
        if (!process_regular_byte(parser, value))
            return false;
    }
    return !is_terminal(parser);
}

void ops_parser_reset(ops_parser_t *parser, ops_capture_t *capture) {
    if (parser == NULL)
        return;
    *parser = (ops_parser_t){0};
    parser->capture = capture;
    parser->status = OPS_PARSER_STATUS_IN_PROGRESS;
    parser->reason = OPS_PARSER_REASON_NONE;
    if (capture == NULL) {
        parser->status = OPS_PARSER_STATUS_FAILED;
        parser->reason = OPS_PARSER_REASON_UNEXPECTED_MESSAGE;
        return;
    }
    *capture = (ops_capture_t){0};
    capture->sample_rate_hz = OPS_CAPTURE_SAMPLE_RATE_HZ;
}

void ops_parser_init(ops_parser_t *parser, ops_capture_t *capture) {
    ops_parser_reset(parser, capture);
}

ops_parser_status_t ops_parser_feed(ops_parser_t *parser,
                                    const uint8_t *bytes,
                                    size_t length,
                                    uint64_t now_us) {
    if (parser == NULL)
        return OPS_PARSER_STATUS_FAILED;
    if (is_terminal(parser))
        return parser->status;
    if (length != 0u && bytes == NULL) {
        fail_parser(parser, OPS_PARSER_REASON_UNEXPECTED_MESSAGE);
        return parser->status;
    }
    if (length == 0u)
        return parser->status;
    parser->received_byte = true;
    parser->last_activity_us = now_us;
    if (parser->capture != NULL) {
        if (UINT32_MAX - parser->capture->diagnostics.bytes_received < length)
            parser->capture->diagnostics.bytes_received = UINT32_MAX;
        else
            parser->capture->diagnostics.bytes_received += (uint32_t)length;
    }
    for (size_t index = 0u; index < length; index++) {
        uint8_t value = bytes[index];
        if (value == (uint8_t)'\n') {
            if (parser->pending_cr)
                parser->pending_cr = false;
            if (!finish_line(parser))
                break;
            continue;
        }
        if (parser->pending_cr) {
            fail_parser(parser, OPS_PARSER_REASON_MALFORMED_JSON);
            break;
        }
        if (parser->line_bytes >= OPS_PARSER_MAX_LINE_BYTES) {
            fail_parser(parser, OPS_PARSER_REASON_LINE_OVERFLOW);
            break;
        }
        parser->line_bytes++;
        if (parser->capture != NULL && parser->line_bytes > parser->capture->diagnostics.max_line_bytes)
            parser->capture->diagnostics.max_line_bytes = parser->line_bytes;
        if (value == (uint8_t)'\r') {
            parser->pending_cr = true;
            continue;
        }
        if (!is_space(value))
            parser->line_nonspace = true;
        if (!process_byte(parser, value))
            break;
    }
    return parser->status;
}

static bool required_fields_present(const ops_parser_t *parser) {
    return parser->capture != NULL && parser->capture->sample_time_valid &&
           parser->capture->trigger_time_valid && parser->capture->i_valid &&
           parser->capture->q_valid && parser->capture->sz_count > 0u &&
           parser->depth == 0u && parser->token_kind == OPS_TOKEN_NONE &&
           !parser->pending_cr && parser->line_bytes == 0u;
}

ops_parser_status_t ops_parser_poll(ops_parser_t *parser, uint64_t now_us) {
    if (parser == NULL)
        return OPS_PARSER_STATUS_FAILED;
    if (is_terminal(parser))
        return parser->status;
    parser->last_poll_us = now_us;
    if (!parser->received_byte)
        return parser->status;
    if (!parser->capture->sample_time_valid)
        return parser->status;
    if (now_us < parser->last_activity_us ||
        now_us - parser->last_activity_us < OPS_PARSER_QUIET_WINDOW_US)
        return parser->status;
    if (required_fields_present(parser)) {
        parser->status = OPS_PARSER_STATUS_COMPLETE;
        parser->reason = OPS_PARSER_REASON_NONE;
        parser->capture->valid = true;
        parser->capture->reason = OPS_PARSER_REASON_NONE;
    } else {
        fail_parser(parser, OPS_PARSER_REASON_INCOMPLETE_CAPTURE);
    }
    return parser->status;
}

void ops_parser_progress_read(const ops_parser_t *parser,
                              ops_parser_progress_t *progress) {
    if (progress == NULL)
        return;
    *progress = (ops_parser_progress_t){0};
    if (parser == NULL)
        return;

    progress->depth = parser->depth;
    progress->token_kind = (uint8_t)parser->token_kind;
    if (parser->token_kind != OPS_TOKEN_NONE) {
        progress->token_frame = parser->token_frame;
        progress->token_field = parser->token_field;
        progress->token_length = parser->token_length > UINT16_MAX
                                     ? UINT16_MAX
                                     : (uint16_t)parser->token_length;
    }
    progress->received_byte = parser->received_byte;
    progress->pending_cr = parser->pending_cr;
    progress->root_done = parser->root_done;
    progress->line_nonspace = parser->line_nonspace;
    progress->line_bytes = parser->line_bytes;
    progress->last_activity_us = parser->last_activity_us;
    progress->last_poll_us = parser->last_poll_us;
    if (parser->last_poll_us >= parser->last_activity_us)
        progress->quiet_elapsed_us = parser->last_poll_us - parser->last_activity_us;

    if (parser->capture != NULL) {
        const ops_capture_t *capture = parser->capture;
        progress->sample_time_valid = capture->sample_time_valid;
        progress->trigger_time_valid = capture->trigger_time_valid;
        progress->i_valid = capture->i_valid;
        progress->q_valid = capture->q_valid;
        progress->sz_present = capture->sz_count > 0u;
        progress->trigger_velocity_detected_valid =
            capture->trigger_velocity_detected_valid;
        progress->capture_valid = capture->valid;
        progress->bytes_received = capture->diagnostics.bytes_received;
        progress->lines_completed = capture->diagnostics.lines_completed;
        progress->ignored_metadata = capture->diagnostics.ignored_metadata;
        progress->i_count = capture->i_count;
        progress->q_count = capture->q_count;
        progress->sz_count = capture->sz_count;
    }

    if (parser->depth != 0u) {
        const ops_parser_frame_t *frame = &parser->stack[parser->depth - 1u];
        if (frame->kind == OPS_JSON_ARRAY) {
            progress->active_array_kind = frame->array_kind;
            progress->active_array_count = frame->element_count;
        }
    }
}

ops_parser_status_t ops_parser_signal(ops_parser_t *parser,
                                      ops_parser_input_event_t event,
                                      uint64_t now_us) {
    if (parser == NULL)
        return OPS_PARSER_STATUS_FAILED;
    if (is_terminal(parser))
        return parser->status;
    parser->last_activity_us = now_us;
    switch (event) {
    case OPS_PARSER_INPUT_UART_ERROR:
        fail_parser(parser, OPS_PARSER_REASON_UART_ERROR);
        break;
    case OPS_PARSER_INPUT_RESET:
        fail_parser(parser, OPS_PARSER_REASON_RESET);
        break;
    case OPS_PARSER_INPUT_CANCEL:
        fail_parser(parser, OPS_PARSER_REASON_CANCELLED);
        break;
    default:
        fail_parser(parser, OPS_PARSER_REASON_UNEXPECTED_MESSAGE);
        break;
    }
    return parser->status;
}

ops_parser_status_t ops_parser_status(const ops_parser_t *parser) {
    return parser == NULL ? OPS_PARSER_STATUS_FAILED : parser->status;
}

ops_parser_reason_t ops_parser_reason(const ops_parser_t *parser) {
    return parser == NULL ? OPS_PARSER_REASON_UNEXPECTED_MESSAGE : parser->reason;
}
