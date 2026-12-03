/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "ops_capture.h"
#include "ops_stream_parser.h"

#if defined(OPS_PRIVATE_FIXTURES) && !defined(OPS_STREAM_FIXTURE_DIR)
#error "OPS_STREAM_FIXTURE_DIR must be supplied for private fixture tests"
#endif

#if defined(OPS_PRIVATE_FIXTURES)
typedef struct {
    const char *name;
    size_t bytes;
    size_t sz_count;
    size_t ignored_metadata;
    double sample_time;
    double trigger_time;
    uint32_t i_hash;
    uint32_t q_hash;
    uint16_t i_first;
    uint16_t i_last;
    uint16_t q_first;
    uint16_t q_last;
    uint32_t sz_last_offset;
    float sz_first_speed;
    float sz_first_magnitude;
    float sz_last_speed;
    float sz_last_magnitude;
} shot_expectation_t;

static const shot_expectation_t shot_expectations[] = {
    {"shot-001", 61147u, 151u, 37u, 2600.127, 2600.144,
     0x40dde09fu, 0x05416eb7u, 3711u, 4086u, 4u, 4u, 12811500u,
     3.12f, 1417.75f, -26.59f, 422.95f},
    {"shot-002", 60142u, 147u, 34u, 2611.851, 2611.868,
     0xa4116da5u, 0x44239797u, 4095u, 2252u, 4085u, 4u, 6074000u,
     -6.55f, 2141.85f, -20.15f, 24.48f},
    {"shot-003", 64648u, 225u, 20u, 2622.385, 2622.402,
     0xfc76b15bu, 0xe9271c92u, 4088u, 6u, 4u, 4u, 5439000u,
     3.23f, 1697.82f, -24.14f, 23.94f},
    {"shot-004", 54892u, 112u, 22u, 2632.284, 2632.301,
     0x87af740du, 0xc909d3a8u, 4086u, 1810u, 4084u, 2579u, 4138000u,
     -9.95f, 1971.44f, -33.55f, 25.19f},
    {"shot-005", 59294u, 178u, 27u, 2643.510, 2643.527,
     0x0385e6aau, 0xcc23584fu, 11u, 9u, 4085u, 1453u, 6532500u,
     3.28f, 2100.78f, -27.87f, 27.39f},
};

static uint32_t fnv_u16(const uint16_t *values, size_t count) {
    uint32_t hash = UINT32_C(2166136261);
    for (size_t index = 0u; index < count; index++) {
        uint16_t value = values[index];
        hash ^= (uint8_t)(value & 0xffu);
        hash *= UINT32_C(16777619);
        hash ^= (uint8_t)(value >> 8u);
        hash *= UINT32_C(16777619);
    }
    return hash;
}

static size_t load_fixture(const char *shot, uint8_t *bytes, size_t capacity) {
    char path[256];
    int written = snprintf(path, sizeof(path), "%s/%s/rx.bin", OPS_STREAM_FIXTURE_DIR, shot);
    assert(written > 0 && (size_t)written < sizeof(path));
    FILE *file = fopen(path, "rb");
    assert(file != NULL);
    size_t length = fread(bytes, 1u, capacity, file);
    assert(!ferror(file));
    assert(feof(file));
    assert(fclose(file) == 0);
    return length;
}

static void assert_shot(const shot_expectation_t *expected) {
    static uint8_t wire[70000];
    static ops_capture_t capture;
    static ops_parser_t parser;
    size_t length = load_fixture(expected->name, wire, sizeof(wire));
    assert(length == expected->bytes);

    ops_parser_init(&parser, &capture);
    assert(ops_parser_feed(&parser, wire, length, 1000000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 1749999u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 1750000u) == OPS_PARSER_STATUS_COMPLETE);
    assert(ops_parser_status(&parser) == OPS_PARSER_STATUS_COMPLETE);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_NONE);
    assert(capture.valid);
    assert(capture.i_count == 4096u);
    assert(capture.q_count == 4096u);
    assert(capture.sz_count == expected->sz_count);
    uint8_t max_peaks = 0u;
    uint32_t previous_offset = 0u;
    for (size_t index = 0u; index < capture.sz_count; index++) {
        assert(capture.sz[index].speed_count == capture.sz[index].magnitude_count);
        assert(capture.sz[index].speed_count >= 1u && capture.sz[index].speed_count <= 5u);
        assert(capture.sz[index].time_offset_us >= previous_offset);
        previous_offset = capture.sz[index].time_offset_us;
        if (capture.sz[index].speed_count > max_peaks)
            max_peaks = capture.sz[index].speed_count;
    }
    assert(max_peaks == 3u);
    assert(capture.diagnostics.ignored_metadata == expected->ignored_metadata);
    assert(capture.sample_time_s == expected->sample_time);
    assert(capture.trigger_time_s == expected->trigger_time);
    assert(capture.trigger_velocity_detected_valid);
    assert(capture.trigger_velocity_detected == -20.0);
    assert(capture.i[0] == expected->i_first);
    assert(capture.i[4095] == expected->i_last);
    assert(capture.q[0] == expected->q_first);
    assert(capture.q[4095] == expected->q_last);
    assert(fnv_u16(capture.i, capture.i_count) == expected->i_hash);
    assert(fnv_u16(capture.q, capture.q_count) == expected->q_hash);
    assert(capture.sz[0].time_offset_us == 0u);
    assert(capture.sz[0].speed_count == 3u);
    assert(capture.sz[0].magnitude_count == 3u);
    assert(capture.sz[0].unit == OPS_UNIT_MPH);
    assert(fabsf(capture.sz[0].speed[0] - expected->sz_first_speed) < 0.00001f);
    assert(fabsf(capture.sz[0].magnitude[0] - expected->sz_first_magnitude) < 0.00001f);
    assert(capture.sz[capture.sz_count - 1u].time_offset_us == expected->sz_last_offset);
    assert(fabsf(capture.sz[capture.sz_count - 1u].speed[0] - expected->sz_last_speed) < 0.00001f);
    assert(fabsf(capture.sz[capture.sz_count - 1u].magnitude[0] - expected->sz_last_magnitude) < 0.00001f);
    assert(capture.diagnostics.empty_lines == 2u);
    assert(capture.diagnostics.max_depth > 0u);
    assert(capture.diagnostics.max_token_bytes > 0u);

    assert(ops_parser_feed(&parser, (const uint8_t *)"{}\n", 3u, 1800000u) ==
           OPS_PARSER_STATUS_COMPLETE);
    assert(ops_parser_poll(&parser, 999999999u) == OPS_PARSER_STATUS_COMPLETE);
}
#endif

static void assert_error(const uint8_t *bytes,
                         size_t length,
                         ops_parser_reason_t reason) {
    static ops_capture_t capture;
    static ops_parser_t parser;
    ops_parser_init(&parser, &capture);
    ops_parser_status_t status = ops_parser_feed(&parser, bytes, length, 42u);
    assert(status != OPS_PARSER_STATUS_COMPLETE);
    assert(ops_parser_reason(&parser) == reason);
    assert(ops_parser_poll(&parser, 1000000042u) != OPS_PARSER_STATUS_COMPLETE);
    assert(ops_parser_reason(&parser) == reason);
}

static void test_quiet_completion_edges(void) {
    static ops_capture_t capture;
    static ops_parser_t parser;
    static const uint8_t incomplete[] = "{\"sample_time\":1}\n";
    ops_parser_init(&parser, &capture);
    assert(ops_parser_poll(&parser, 750000u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_feed(&parser, incomplete, sizeof(incomplete) - 1u, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 750999u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 751000u) == OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_INCOMPLETE_CAPTURE);
    assert(ops_parser_feed(&parser, incomplete, sizeof(incomplete) - 1u, 9000000u) ==
           OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
}

static void test_incomplete_progress_preserves_metadata_and_required_state(void) {
    static ops_capture_t capture;
    static ops_parser_t parser;
    static const uint8_t metadata_and_partial[] =
        "{\"trigger_magnitude\":40}\n"
        "{\"WindowFunction\" : \"Generated Hann Window\"}\r\n"
        "{\"sample_time\":1}\n";
    ops_parser_progress_t progress;

    ops_parser_init(&parser, &capture);
    assert(ops_parser_feed(&parser, metadata_and_partial,
                           sizeof(metadata_and_partial) - 1u, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 751000u) ==
           OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    ops_parser_progress_read(&parser, &progress);
    assert(progress.sample_time_valid);
    assert(!progress.trigger_time_valid);
    assert(!progress.i_valid);
    assert(!progress.q_valid);
    assert(!progress.sz_present);
    assert(!progress.capture_valid);
    assert(progress.received_byte);
    assert(progress.depth == 0u);
    assert(progress.token_kind == OPS_TOKEN_NONE);
    assert(progress.token_field == OPS_FIELD_UNKNOWN);
    assert(progress.line_bytes == 0u);
    assert(!progress.pending_cr);
    assert(!progress.root_done);
    assert(progress.bytes_received == sizeof(metadata_and_partial) - 1u);
    assert(progress.lines_completed == 3u);
    assert(progress.ignored_metadata == 2u);
    assert(progress.i_count == 0u);
    assert(progress.q_count == 0u);
    assert(progress.sz_count == 0u);
    assert(progress.last_activity_us == 1000u);
    assert(progress.last_poll_us == 751000u);
    assert(progress.quiet_elapsed_us == OPS_PARSER_QUIET_WINDOW_US);
}

static void test_trigger_velocity_metadata_chunk_and_reset(void) {
    static ops_capture_t capture;
    static ops_parser_t parser;
    static const uint8_t metadata[] =
        "{\"trigger_velocity_detected\":-20}\n";
    ops_parser_init(&parser, &capture);
    for (size_t index = 0u; index < sizeof(metadata) - 1u; ++index) {
        assert(ops_parser_feed(&parser, metadata + index, 1u,
                               (uint64_t)(index + 1u)) ==
               OPS_PARSER_STATUS_IN_PROGRESS);
    }
    assert(capture.trigger_velocity_detected_valid);
    assert(capture.trigger_velocity_detected == -20.0);
    ops_parser_reset(&parser, &capture);
    assert(!capture.trigger_velocity_detected_valid);
    assert(capture.trigger_velocity_detected == 0.0);

    static const uint8_t no_trigger[] = "{\"sample_time\":1}\n";
    assert(ops_parser_feed(&parser, no_trigger, sizeof(no_trigger) - 1u,
                           1000u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(!capture.trigger_velocity_detected_valid);
}

static size_t append_text(uint8_t *wire, size_t offset, size_t capacity,
                          const char *text) {
    size_t length = strlen(text);
    assert(offset + length < capacity);
    memcpy(wire + offset, text, length);
    return offset + length;
}

static size_t append_number_list(uint8_t *wire, size_t offset, size_t capacity,
                                 uint16_t count, uint16_t value) {
    for (uint16_t index = 0u; index < count; ++index) {
        int written = snprintf((char *)wire + offset, capacity - offset,
                               "%u%s", (unsigned)value,
                               index + 1u == count ? "]}\n" : ",");
        assert(written > 0 && (size_t)written < capacity - offset);
        offset += (size_t)written;
    }
    return offset;
}

static void test_structured_trigger_velocity_metadata(void) {
    static const uint8_t observed_prefix[] =
        "{\"trigger_velocity_detected\" : {\"time\":93.088, \"magnitude\":67.29";
    static const uint8_t observed_suffix[] = "}}\n";
    static ops_capture_t capture;
    static ops_parser_t parser;
    static ops_parser_progress_t progress;

    ops_parser_init(&parser, &capture);
    for (size_t index = 0u; index < sizeof(observed_prefix) - 1u; ++index) {
        assert(ops_parser_feed(&parser, observed_prefix + index, 1u,
                               (uint64_t)(index + 1u)) ==
               OPS_PARSER_STATUS_IN_PROGRESS);
    }
    ops_parser_progress_read(&parser, &progress);
    assert(progress.depth == 2u);
    assert(progress.token_kind == OPS_TOKEN_NUMBER);
    assert(progress.token_field == OPS_FIELD_UNKNOWN);
    assert(!capture.trigger_velocity_detected_valid);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_NONE);
    assert(ops_parser_feed(&parser, observed_suffix, sizeof(observed_suffix) - 1u,
                           100u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(!capture.trigger_velocity_detected_valid);
    assert(ops_parser_poll(&parser, 750100u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_NONE);
    static const uint8_t metadata_only_sample[] = "{\"sample_time\":1}\n";
    assert(ops_parser_feed(&parser, metadata_only_sample,
                           sizeof(metadata_only_sample) - 1u, 200u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 750200u) == OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_INCOMPLETE_CAPTURE);

    static uint8_t wire[40000];
    size_t length = 0u;
    length = append_text(wire, length, sizeof(wire),
                         "{\"trigger_velocity_detected\":{\"time\":93.088,\"magnitude\":67.29}}\n"
                         "{\"sample_time\":1}\n"
                         "{\"trigger_time\":2}\n"
                         "{\"I\":[");
    length = append_number_list(wire, length, sizeof(wire), OPS_IQ_SAMPLE_COUNT, 100u);
    length = append_text(wire, length, sizeof(wire), "{\"Q\":[");
    length = append_number_list(wire, length, sizeof(wire), OPS_IQ_SAMPLE_COUNT, 200u);
    length = append_text(wire, length, sizeof(wire),
                         "{\"time\":1,\"unit\":\"mph\",\"speed\":[1],\"magnitude\":[2]}\n");
    ops_parser_init(&parser, &capture);
    assert(ops_parser_feed(&parser, wire, length, 1000u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 750999u) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(ops_parser_poll(&parser, 751000u) == OPS_PARSER_STATUS_COMPLETE);
    assert(capture.valid);
    assert(capture.i_valid && capture.q_valid);
    assert(capture.i_count == OPS_IQ_SAMPLE_COUNT);
    assert(capture.q_count == OPS_IQ_SAMPLE_COUNT);
    assert(capture.sz_count == 1u);
    assert(!capture.trigger_velocity_detected_valid);
    assert(capture.trigger_velocity_detected == 0.0);

    static const uint8_t malformed_object[] =
        "{\"trigger_velocity_detected\":{\"time\":1,}}\n";
    static const uint8_t unsupported_array[] =
        "{\"trigger_velocity_detected\":[1]}\n";
    static const uint8_t unsupported_null[] =
        "{\"trigger_velocity_detected\":null}\n";
    static const uint8_t unsupported_bool[] =
        "{\"trigger_velocity_detected\":true}\n";
    static const uint8_t unsupported_string[] =
        "{\"trigger_velocity_detected\":\"67.29\"}\n";
    static const uint8_t duplicate_object[] =
        "{\"trigger_velocity_detected\":{}}\n"
        "{\"trigger_velocity_detected\":-20}\n";
    assert_error(malformed_object, sizeof(malformed_object) - 1u,
                 OPS_PARSER_REASON_MALFORMED_JSON);
    assert_error(unsupported_array, sizeof(unsupported_array) - 1u,
                 OPS_PARSER_REASON_MALFORMED_JSON);
    assert_error(unsupported_null, sizeof(unsupported_null) - 1u,
                 OPS_PARSER_REASON_MALFORMED_JSON);
    assert_error(unsupported_bool, sizeof(unsupported_bool) - 1u,
                 OPS_PARSER_REASON_MALFORMED_JSON);
    assert_error(unsupported_string, sizeof(unsupported_string) - 1u,
                 OPS_PARSER_REASON_MALFORMED_JSON);
    assert_error(duplicate_object, sizeof(duplicate_object) - 1u,
                 OPS_PARSER_REASON_DUPLICATE_FIELD);
}

static void test_signals_are_terminal(void) {
    static ops_capture_t capture;
    static ops_parser_t parser;
    ops_parser_init(&parser, &capture);
    assert(ops_parser_signal(&parser, OPS_PARSER_INPUT_UART_ERROR, 11u) ==
           OPS_PARSER_STATUS_UART_ERROR);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_UART_ERROR);
    assert(ops_parser_signal(&parser, OPS_PARSER_INPUT_CANCEL, 12u) ==
           OPS_PARSER_STATUS_UART_ERROR);
    ops_parser_reset(&parser, &capture);
    assert(ops_parser_signal(&parser, OPS_PARSER_INPUT_RESET, 13u) ==
           OPS_PARSER_STATUS_RESET);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_RESET);
}

static void test_fixed_bounds_and_legacy_rejection(void) {
    static ops_capture_t capture;
    static ops_parser_t parser;
    static uint8_t line[70000];
    memset(line, ' ', sizeof(line));
    line[sizeof(line) - 1u] = '\n';
    ops_parser_init(&parser, &capture);
    assert(ops_parser_feed(&parser, line, sizeof(line), 1u) == OPS_PARSER_STATUS_FAILED);
    assert(ops_parser_reason(&parser) == OPS_PARSER_REASON_LINE_OVERFLOW);

    static const char *legacy_fragments[] = {
        "PI 1,2,3\n", "HD 1\n", "ID 1\n", "KD 1\n", "LD 1\n",
        "DV 1\n", "Hg 1\n", "Ht 1\n", "#1\n", "%1\n",
    };
    for (size_t index = 0u; index < sizeof(legacy_fragments) / sizeof(legacy_fragments[0]); index++)
        assert_error((const uint8_t *)legacy_fragments[index],
                     strlen(legacy_fragments[index]),
                     OPS_PARSER_REASON_UNSUPPORTED_LEGACY_FORMAT);

    static const uint8_t six_peaks[] =
        "{\"time\":1,\"unit\":\"mph\",\"speed\":[1,2,3,4,5,6],\"magnitude\":[1,2,3,4,5,6]}\n";
    assert_error(six_peaks, sizeof(six_peaks) - 1u, OPS_PARSER_REASON_SZ_OVERFLOW);

    char key_overflow[100];
    size_t key_length = 0u;
    key_overflow[key_length++] = '{';
    key_overflow[key_length++] = '"';
    for (size_t index = 0u; index < 80u; index++)
        key_overflow[key_length++] = 'x';
    key_overflow[key_length++] = '"';
    key_overflow[key_length++] = ':';
    key_overflow[key_length++] = '0';
    key_overflow[key_length++] = '}';
    key_overflow[key_length++] = '\n';
    assert_error((const uint8_t *)key_overflow, key_length,
                 OPS_PARSER_REASON_TOKEN_OVERFLOW);

    char string_overflow[160];
    size_t string_length = 0u;
    string_overflow[string_length++] = '{';
    static const char string_prefix[] = "\"metadata\":\"";
    memcpy(string_overflow + string_length, string_prefix, sizeof(string_prefix) - 1u);
    string_length += sizeof(string_prefix) - 1u;
    for (size_t index = 0u; index < 100u; index++)
        string_overflow[string_length++] = 's';
    string_overflow[string_length++] = '"';
    string_overflow[string_length++] = '}';
    string_overflow[string_length++] = '\n';
    assert_error((const uint8_t *)string_overflow, string_length,
                 OPS_PARSER_REASON_TOKEN_OVERFLOW);

    char number_overflow[160];
    size_t number_length = 0u;
    static const char number_prefix[] = "{\"sample_time\":";
    memcpy(number_overflow + number_length, number_prefix, sizeof(number_prefix) - 1u);
    number_length += sizeof(number_prefix) - 1u;
    for (size_t index = 0u; index < 80u; index++)
        number_overflow[number_length++] = '1';
    number_overflow[number_length++] = '}';
    number_overflow[number_length++] = '\n';
    assert_error((const uint8_t *)number_overflow, number_length,
                 OPS_PARSER_REASON_TOKEN_OVERFLOW);

    uint8_t depth_overflow[128];
    size_t depth_length = 0u;
    static const char depth_prefix[] = "{\"x\":";
    memcpy(depth_overflow + depth_length, depth_prefix, sizeof(depth_prefix) - 1u);
    depth_length += sizeof(depth_prefix) - 1u;
    for (size_t index = 0u; index < OPS_PARSER_MAX_DEPTH; index++)
        depth_overflow[depth_length++] = '[';
    depth_overflow[depth_length++] = '\n';
    assert_error(depth_overflow, depth_length, OPS_PARSER_REASON_STACK_OVERFLOW);

    static uint8_t iq_overflow[50000];
    size_t iq_length = 0u;
    memcpy(iq_overflow + iq_length, "{\"I\":[", 6u);
    iq_length += 6u;
    for (size_t index = 0u; index < OPS_IQ_SAMPLE_COUNT + 1u; index++) {
        iq_overflow[iq_length++] = '0';
        iq_overflow[iq_length++] = ',';
    }
    memcpy(iq_overflow + iq_length, "]}\n", 3u);
    iq_length += 3u;
    assert_error(iq_overflow, iq_length, OPS_PARSER_REASON_CAPTURE_OVERFLOW);

    static uint8_t records_overflow[30000];
    size_t records_length = 0u;
    for (size_t index = 0u; index < OPS_SZ_MAX_RECORDS + 1u; index++) {
        int written = snprintf((char *)records_overflow + records_length,
                               sizeof(records_overflow) - records_length,
                               "{\"time\":%zu,\"unit\":\"mph\",\"speed\":[1],\"magnitude\":[2]}\n",
                               index);
        assert(written > 0 && (size_t)written < sizeof(records_overflow) - records_length);
        records_length += (size_t)written;
    }
    assert_error(records_overflow, records_length, OPS_PARSER_REASON_SZ_OVERFLOW);
}

int main(void) {
    assert(sizeof(ops_sz_record_t) == 48u);
    assert(sizeof(((ops_capture_t *)0)->sz) + sizeof(double) < 16u * 1024u);
    assert(sizeof(ops_parser_t) <= 4096u);
    assert(sizeof(((ops_capture_t *)0)->i) / sizeof(uint16_t) == 4096u);
    assert(sizeof(((ops_capture_t *)0)->q) / sizeof(uint16_t) == 4096u);
    assert(OPS_SZ_MAX_RECORDS == 320u);
    assert(OPS_SZ_MAX_PEAKS == 5u);
#if defined(OPS_PRIVATE_FIXTURES)
    for (size_t index = 0u; index < sizeof(shot_expectations) / sizeof(shot_expectations[0]); index++)
        assert_shot(&shot_expectations[index]);
#endif

    static const uint8_t malformed_comma[] = "{\"sample_time\":1,}\n";
    static const uint8_t invalid_nan[] = "{\"sample_time\":NaN}\n";
    static const uint8_t fractional_i[] = "{\"I\":[1.5]}\n";
    static const uint8_t short_i[] = "{\"I\":[]}\n";
    static const uint8_t unsupported_unit[] =
        "{\"time\":1,\"unit\":\"kph\",\"speed\":[1],\"magnitude\":[2]}\n";
    static const uint8_t duplicate_sample[] =
        "{\"sample_time\":1}\n{\"sample_time\":2}\n";
    assert_error(malformed_comma, sizeof(malformed_comma) - 1u,
                 OPS_PARSER_REASON_MALFORMED_JSON);
    assert_error(invalid_nan, sizeof(invalid_nan) - 1u,
                 OPS_PARSER_REASON_INVALID_NUMBER);
    assert_error(fractional_i, sizeof(fractional_i) - 1u,
                 OPS_PARSER_REASON_INVALID_NUMBER);
    assert_error(short_i, sizeof(short_i) - 1u,
                 OPS_PARSER_REASON_COUNT_MISMATCH);
    assert_error(unsupported_unit, sizeof(unsupported_unit) - 1u,
                 OPS_PARSER_REASON_UNSUPPORTED_UNIT);
    assert_error(duplicate_sample, sizeof(duplicate_sample) - 1u,
                 OPS_PARSER_REASON_DUPLICATE_FIELD);
    test_quiet_completion_edges();
    test_incomplete_progress_preserves_metadata_and_required_state();
    test_trigger_velocity_metadata_chunk_and_reset();
    test_structured_trigger_velocity_metadata();
    test_signals_are_terminal();
    test_fixed_bounds_and_legacy_rejection();
    puts("test_stream_parser: ok");
    return 0;
}
