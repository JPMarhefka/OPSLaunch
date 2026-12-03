/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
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
static size_t load_fixture(const char *shot, uint8_t *bytes, size_t capacity) {
    char path[256];
    int written = snprintf(path, sizeof(path), "%s/%s/rx.bin", OPS_STREAM_FIXTURE_DIR, shot);
    assert(written > 0 && (size_t)written < sizeof(path));
    FILE *file = fopen(path, "rb");
    assert(file != NULL);
    size_t length = fread(bytes, 1u, capacity, file);
    assert(feof(file));
    assert(fclose(file) == 0);
    return length;
}
#endif

static size_t load_synthetic(uint8_t *bytes, size_t capacity) {
    FILE *file = fopen("testdata/fixtures/synthetic-combined-stream.bin", "rb");
    assert(file != NULL);
    size_t length = fread(bytes, 1u, capacity, file);
    assert(feof(file));
    assert(fclose(file) == 0);
    return length;
}

typedef struct {
    ops_parser_status_t status;
    ops_parser_reason_t reason;
} parser_result_t;

static void assert_diagnostics_equal(const ops_parser_diagnostics_t *expected,
                                     const ops_parser_diagnostics_t *candidate) {
    assert(expected->bytes_received == candidate->bytes_received);
    assert(expected->lines_completed == candidate->lines_completed);
    assert(expected->empty_lines == candidate->empty_lines);
    assert(expected->ignored_metadata == candidate->ignored_metadata);
    assert(expected->max_line_bytes == candidate->max_line_bytes);
    assert(expected->max_key_bytes == candidate->max_key_bytes);
    assert(expected->max_string_bytes == candidate->max_string_bytes);
    assert(expected->max_number_bytes == candidate->max_number_bytes);
    assert(expected->max_token_bytes == candidate->max_token_bytes);
    assert(expected->max_depth == candidate->max_depth);
}

static void assert_capture_equal(const ops_capture_t *expected,
                                 const ops_capture_t *candidate) {
    assert(memcmp(expected->i, candidate->i, sizeof(expected->i)) == 0);
    assert(memcmp(expected->q, candidate->q, sizeof(expected->q)) == 0);
    assert(expected->sample_time_s == candidate->sample_time_s);
    assert(expected->trigger_time_s == candidate->trigger_time_s);
    assert(expected->trigger_velocity_detected == candidate->trigger_velocity_detected);
    assert(expected->sz_base_time_s == candidate->sz_base_time_s);
    assert(memcmp(expected->sz, candidate->sz, sizeof(expected->sz)) == 0);
    assert(expected->i_count == candidate->i_count);
    assert(expected->q_count == candidate->q_count);
    assert(expected->sz_count == candidate->sz_count);
    assert(expected->sample_time_valid == candidate->sample_time_valid);
    assert(expected->trigger_time_valid == candidate->trigger_time_valid);
    assert(expected->trigger_velocity_detected_valid ==
           candidate->trigger_velocity_detected_valid);
    assert(expected->i_valid == candidate->i_valid);
    assert(expected->q_valid == candidate->q_valid);
    assert(expected->valid == candidate->valid);
    assert(expected->clipped == candidate->clipped);
    assert(expected->clipping_known == candidate->clipping_known);
    assert(expected->reason == candidate->reason);
    assert_diagnostics_equal(&expected->diagnostics, &candidate->diagnostics);
}

static void assert_result_equal(const ops_capture_t *expected_capture,
                                const ops_parser_t *expected_parser,
                                parser_result_t expected_result,
                                const ops_capture_t *candidate_capture,
                                const ops_parser_t *candidate_parser,
                                parser_result_t candidate_result) {
    assert(expected_result.status == OPS_PARSER_STATUS_COMPLETE);
    assert(expected_result.reason == OPS_PARSER_REASON_NONE);
    assert(candidate_result.status == expected_result.status);
    assert(candidate_result.reason == expected_result.reason);
    assert(ops_parser_status(expected_parser) == expected_result.status);
    assert(ops_parser_reason(expected_parser) == expected_result.reason);
    assert(ops_parser_status(candidate_parser) == candidate_result.status);
    assert(ops_parser_reason(candidate_parser) == candidate_result.reason);
    assert_capture_equal(expected_capture, candidate_capture);
}

static parser_result_t parse_partition(const uint8_t *bytes,
                                       size_t length,
                                       const size_t *parts,
                                       size_t part_count,
                                       ops_capture_t *capture,
                                       ops_parser_t *parser) {
    ops_parser_init(parser, capture);
    size_t offset = 0u;
    uint64_t last_now_us = 1000000u;
    for (size_t index = 0u; index < part_count; index++) {
        assert(parts[index] > 0u);
        assert(offset + parts[index] <= length);
        last_now_us = 1000000u + (uint64_t)offset;
        assert(ops_parser_feed(parser, bytes + offset, parts[index], last_now_us) ==
               OPS_PARSER_STATUS_IN_PROGRESS);
        offset += parts[index];
    }
    assert(offset == length);
    assert(ops_parser_poll(parser, last_now_us + 749999u) ==
           OPS_PARSER_STATUS_IN_PROGRESS);
    parser_result_t result;
    result.status = ops_parser_poll(parser, last_now_us + 750000u);
    result.reason = ops_parser_reason(parser);
    return result;
}

static parser_result_t parse_whole(const uint8_t *bytes,
                                   size_t length,
                                   ops_capture_t *capture,
                                   ops_parser_t *parser) {
    size_t part = length;
    return parse_partition(bytes, length, &part, 1u, capture, parser);
}

#if defined(OPS_PRIVATE_FIXTURES)
static void test_one_byte_partitions(void) {
    static uint8_t wire[70000];
    static ops_capture_t baseline;
    static ops_capture_t candidate;
    static ops_parser_t baseline_parser;
    static ops_parser_t candidate_parser;
    static size_t parts[70000];
    static const char *shots[] = {
        "shot-001", "shot-002", "shot-003", "shot-004", "shot-005",
    };
    for (size_t shot = 0u; shot < sizeof(shots) / sizeof(shots[0]); shot++) {
        size_t length = load_fixture(shots[shot], wire, sizeof(wire));
        for (size_t index = 0u; index < length; index++)
            parts[index] = 1u;
        parser_result_t baseline_result = parse_whole(wire, length, &baseline,
                                                       &baseline_parser);
        parser_result_t candidate_result = parse_partition(wire, length, parts, length,
                                                            &candidate, &candidate_parser);
        assert_result_equal(&baseline, &baseline_parser, baseline_result,
                            &candidate, &candidate_parser, candidate_result);
    }
}

static void test_recorded_chunk_boundaries(void) {
    static const char *shots[] = {"shot-001", "shot-002", "shot-003", "shot-004", "shot-005"};
    static uint8_t wire[70000];
    static uint8_t line[256];
    static size_t parts[500];
    static uint64_t timestamps[500];
    static ops_capture_t baseline;
    static ops_capture_t candidate;
    static ops_parser_t baseline_parser;
    static ops_parser_t candidate_parser;
    for (size_t shot = 0u; shot < sizeof(shots) / sizeof(shots[0]); shot++) {
        char path[256];
        int written = snprintf(path, sizeof(path), "%s/%s/chunks.jsonl",
                               OPS_STREAM_FIXTURE_DIR, shots[shot]);
        assert(written > 0 && (size_t)written < sizeof(path));
        FILE *chunk_file = fopen(path, "rb");
        assert(chunk_file != NULL);
        size_t part_count = 0u;
        size_t total = 0u;
        uint64_t previous_timestamp = 0u;
        while (fgets((char *)line, sizeof(line), chunk_file) != NULL) {
            unsigned long offset = 0ul;
            unsigned long length = 0ul;
            unsigned long long monotonic_ns = 0ull;
            int matched = sscanf((const char *)line,
                                 "{\"offset\":%lu,\"length\":%lu,\"monotonic_ns\":%llu}",
                                 &offset, &length, &monotonic_ns);
            assert(matched == 3);
            assert(offset == total);
            assert(length > 0ul);
            assert(monotonic_ns > previous_timestamp);
            previous_timestamp = (uint64_t)monotonic_ns;
            parts[part_count++] = (size_t)length;
            timestamps[part_count - 1u] = (uint64_t)monotonic_ns;
            total += (size_t)length;
        }
        assert(fclose(chunk_file) == 0);
        size_t wire_length = load_fixture(shots[shot], wire, sizeof(wire));
        assert(total == wire_length);
        parser_result_t baseline_result = parse_whole(wire, wire_length, &baseline,
                                                       &baseline_parser);
        ops_parser_init(&candidate_parser, &candidate);
        size_t offset = 0u;
        for (size_t index = 0u; index < part_count; index++) {
            uint64_t now_us = timestamps[index] / 1000u;
            assert(ops_parser_feed(&candidate_parser, wire + offset, parts[index], now_us) ==
                   OPS_PARSER_STATUS_IN_PROGRESS);
            offset += parts[index];
        }
        assert(offset == wire_length);
        uint64_t last_us = timestamps[part_count - 1u] / 1000u;
        assert(ops_parser_poll(&candidate_parser, last_us + 749999u) ==
               OPS_PARSER_STATUS_IN_PROGRESS);
        parser_result_t candidate_result;
        candidate_result.status = ops_parser_poll(&candidate_parser, last_us + 750000u);
        candidate_result.reason = ops_parser_reason(&candidate_parser);
        assert_result_equal(&baseline, &baseline_parser, baseline_result,
                            &candidate, &candidate_parser, candidate_result);
    }
}
#endif

static void test_synthetic_every_split(void) {
    static uint8_t wire[30000];
    static size_t parts[2];
    static ops_capture_t baseline;
    static ops_parser_t baseline_parser;
    size_t length = load_synthetic(wire, sizeof(wire));
    parser_result_t baseline_result = parse_whole(wire, length, &baseline, &baseline_parser);
    assert(baseline.i_count == 4096u);
    assert(baseline.q_count == 4096u);
    assert(baseline.sz_count == 1u);
    for (size_t split = 1u; split < length; split++) {
        static ops_capture_t candidate;
        static ops_parser_t candidate_parser;
        parts[0] = split;
        parts[1] = length - split;
        parser_result_t candidate_result = parse_partition(wire, length, parts, 2u,
                                                            &candidate, &candidate_parser);
        assert_result_equal(&baseline, &baseline_parser, baseline_result,
                            &candidate, &candidate_parser, candidate_result);
    }
}

#if defined(OPS_PRIVATE_FIXTURES)
static uint32_t next_partition_seed(uint32_t *seed) {
    uint32_t value = *seed;
    value ^= value << 13u;
    value ^= value >> 17u;
    value ^= value << 5u;
    *seed = value;
    return value;
}
#endif

#if defined(OPS_PRIVATE_FIXTURES)
static void test_seeded_random_partitions(void) {
    static const char *shots[] = {"shot-001", "shot-002", "shot-003", "shot-004", "shot-005"};
    static uint8_t wire[70000];
    static size_t parts[70000];
    static ops_capture_t baseline;
    static ops_parser_t baseline_parser;
    static ops_capture_t candidate;
    static ops_parser_t candidate_parser;
    for (size_t shot = 0u; shot < sizeof(shots) / sizeof(shots[0]); shot++) {
        size_t length = load_fixture(shots[shot], wire, sizeof(wire));
        parser_result_t baseline_result = parse_whole(wire, length, &baseline,
                                                       &baseline_parser);
        for (size_t trial = 0u; trial < 100u; trial++) {
            uint32_t seed = UINT32_C(0x9e3779b9) ^
                            (uint32_t)(shot * 0x1021u + trial + 1u);
            size_t offset = 0u;
            size_t part_count = 0u;
            while (offset < length) {
                size_t remaining = length - offset;
                size_t part = (size_t)(next_partition_seed(&seed) % 257u) + 1u;
                if (part > remaining)
                    part = remaining;
                parts[part_count++] = part;
                offset += part;
            }
            parser_result_t candidate_result = parse_partition(wire, length, parts, part_count,
                                                                &candidate, &candidate_parser);
            assert_result_equal(&baseline, &baseline_parser, baseline_result,
                                &candidate, &candidate_parser, candidate_result);
        }
    }
}
#endif

int main(void) {
#if defined(OPS_PRIVATE_FIXTURES)
    test_one_byte_partitions();
    test_recorded_chunk_boundaries();
#endif
    test_synthetic_every_split();
#if defined(OPS_PRIVATE_FIXTURES)
    test_seeded_random_partitions();
#endif
    puts("test_stream_parser_chunks: ok");
    return 0;
}
