/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "radar_sequence.h"

#ifndef RADAR_SEQUENCE_FIXTURE_DIR
#define RADAR_SEQUENCE_FIXTURE_DIR "testdata/fixtures"
#endif

static const size_t arm_lengths[RADAR_SEQUENCE_ARM_WRITE_COUNT] = {
    2u, 6u, 2u, 4u, 1u, 2u, 2u, 2u, 3u, 1u, 2u,
    4u, 1u, 2u, 2u, 2u, 3u, 1u, 6u, 6u, 2u,
};

static const size_t rearm_lengths[RADAR_SEQUENCE_REARM_WRITE_COUNT] = {
    2u, 4u, 1u, 2u, 2u, 2u, 3u, 1u, 2u, 4u,
    1u, 2u, 2u, 2u, 3u, 1u, 6u, 6u, 2u,
};

static radar_sequence_event_t event_of(radar_sequence_event_type_t type) {
    radar_sequence_event_t event = {0};
    event.type = type;
    return event;
}

static size_t read_fixture(const char *name, uint8_t *bytes, size_t capacity) {
    char path[256];
    int written = snprintf(path, sizeof(path), "%s/%s", RADAR_SEQUENCE_FIXTURE_DIR, name);
    assert(written > 0 && (size_t)written < sizeof(path));

    FILE *file = fopen(path, "rb");
    assert(file != NULL);
    size_t length = fread(bytes, 1u, capacity, file);
    assert(!ferror(file));
    assert(feof(file));
    assert(fclose(file) == 0);
    return length;
}

static bool contains_bytes(const uint8_t *bytes,
                           size_t length,
                           const uint8_t *needle,
                           size_t needle_length) {
    if (needle_length == 0u || needle_length > length)
        return false;
    for (size_t offset = 0u; offset + needle_length <= length; offset++) {
        if (memcmp(bytes + offset, needle, needle_length) == 0)
            return true;
    }
    return false;
}

static void assert_forbidden(const uint8_t *bytes, size_t length, bool rearm) {
    static const uint8_t forbidden[][4] = {
        {'S', '#', '4', 0},
        {'S', '#', '1', '6'},
        {'S', 'z', 0, 0},
        {'G', 'S', 0, 0},
        {'P', 'A', 0, 0},
        {'S', '#', '0', 0},
        {'S', '!', 0, 0},
    };
    static const size_t forbidden_lengths[] = {3u, 4u, 2u, 2u, 2u, 3u, 2u};

    for (size_t index = 0u; index < sizeof(forbidden_lengths) / sizeof(forbidden_lengths[0]); index++)
        assert(!contains_bytes(bytes, length, forbidden[index], forbidden_lengths[index]));

    static const uint8_t sz[] = {'S', 'Z'};
    static const uint8_t s_hash_1[] = {'S', '#', '1'};
    assert(contains_bytes(bytes, length, sz, sizeof(sz)));
    assert(contains_bytes(bytes, length, s_hash_1, sizeof(s_hash_1)));
    static const uint8_t s_hash_6[] = {'S', '#', '6'};
    assert(!contains_bytes(bytes, length, s_hash_6, sizeof(s_hash_6)));

    if (rearm) {
        static const uint8_t pi[] = {'P', 'I'};
        assert(!contains_bytes(bytes, length, pi, sizeof(pi)));
    }
}

static void assert_recovery_action(const radar_sequence_t *sequence) {
    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_RECOVER_TRANSPORT);
    assert(action.write_data == NULL);
    assert(action.write_length == 0u);
}

static uint64_t consume_table(radar_sequence_t *sequence,
                              const uint8_t *fixture,
                              size_t fixture_length,
                              const size_t *write_lengths,
                              size_t write_count,
                              uint64_t now_us) {
    size_t fixture_offset = 0u;
    for (size_t index = 0u; index < write_count; index++) {
        radar_sequence_action_t action = {0};
        assert(radar_sequence_next_action(sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
        assert(action.type == RADAR_SEQUENCE_ACTION_WRITE);
        assert(action.write_length == write_lengths[index]);
        assert(fixture_offset + action.write_length <= fixture_length);
        assert(memcmp(action.write_data, fixture + fixture_offset, action.write_length) == 0);
        fixture_offset += action.write_length;

        assert(radar_sequence_handle_event(sequence,
                                           event_of(RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED),
                                           now_us) == RADAR_SEQUENCE_RESULT_OK);
        now_us++;
    }
    assert(fixture_offset == fixture_length);
    return now_us - 1u;
}

static void arm_to_armed(radar_sequence_t *sequence, uint64_t now_us) {
    static uint8_t fixture[64];
    size_t fixture_length = read_fixture("radar-arm-sequence.bin", fixture, sizeof(fixture));
    radar_sequence_init(sequence);
    assert_recovery_action(sequence);
    assert(radar_sequence_handle_event(sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       now_us) == RADAR_SEQUENCE_RESULT_OK);
    uint64_t last_write_us = consume_table(sequence,
                                           fixture,
                                           fixture_length,
                                           arm_lengths,
                                           RADAR_SEQUENCE_ARM_WRITE_COUNT,
                                           now_us);
    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_WAIT);
    assert(action.deadline_us == last_write_us + RADAR_SEQUENCE_ARM_READY_DELAY_US);
    assert(radar_sequence_poll(sequence, action.deadline_us - 1u) ==
           RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       action.deadline_us) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(sequence) == RADAR_SEQUENCE_STATE_ARMED);
}

static uint64_t arm_to_arm_wait(radar_sequence_t *sequence, uint64_t now_us) {
    static uint8_t fixture[64];
    size_t fixture_length = read_fixture("radar-arm-sequence.bin", fixture, sizeof(fixture));
    radar_sequence_init(sequence);
    assert_recovery_action(sequence);
    assert(radar_sequence_handle_event(sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       now_us) == RADAR_SEQUENCE_RESULT_OK);
    uint64_t last_write_us = consume_table(sequence,
                                           fixture,
                                           fixture_length,
                                           arm_lengths,
                                           RADAR_SEQUENCE_ARM_WRITE_COUNT,
                                           now_us);
    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_WAIT);
    assert(action.deadline_us == last_write_us + RADAR_SEQUENCE_ARM_READY_DELAY_US);
    return action.deadline_us;
}

static void begin_rearm(radar_sequence_t *sequence, uint64_t now_us) {
    assert(radar_sequence_handle_event(sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_START_RECEIVING),
                                       now_us) == RADAR_SEQUENCE_RESULT_OK);
    radar_sequence_event_t complete = event_of(RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE);
    complete.capture_id = 0x12345678u;
    complete.capture_status = 7u;
    assert(radar_sequence_handle_event(sequence, complete, now_us + 1u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       now_us + 1u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(sequence) == RADAR_SEQUENCE_STATE_REARMING);
}

static uint64_t rearm_to_rearm_wait(radar_sequence_t *sequence, uint64_t now_us) {
    static uint8_t fixture[64];
    size_t fixture_length = read_fixture("radar-rearm-sequence.bin", fixture, sizeof(fixture));
    arm_to_armed(sequence, now_us);
    begin_rearm(sequence, now_us + 1u);
    uint64_t last_write_us = consume_table(sequence,
                                           fixture,
                                           fixture_length,
                                           rearm_lengths,
                                           RADAR_SEQUENCE_REARM_WRITE_COUNT,
                                           now_us + 2u);
    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_WAIT);
    assert(action.deadline_us == last_write_us + RADAR_SEQUENCE_REARM_READY_DELAY_US);
    return action.deadline_us;
}

static void test_arm_writes_are_literal_and_separate(void) {
    static uint8_t fixture[64];
    size_t fixture_length = read_fixture("radar-arm-sequence.bin", fixture, sizeof(fixture));
    assert(fixture_length == 56u);
    assert_forbidden(fixture, fixture_length, false);

    radar_sequence_t sequence;
    radar_sequence_init(&sequence);
    assert_recovery_action(&sequence);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       1000u) == RADAR_SEQUENCE_RESULT_OK);
    uint64_t last_write_us = consume_table(&sequence,
                                           fixture,
                                           fixture_length,
                                           arm_lengths,
                                           RADAR_SEQUENCE_ARM_WRITE_COUNT,
                                           1000u);

    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(&sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_WAIT);
    assert(action.deadline_us == last_write_us + 300000u);
    assert(radar_sequence_poll(&sequence, action.deadline_us - 1u) ==
           RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       action.deadline_us) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_ARMED);
}

static void test_rearm_writes_and_exact_186_5ms_boundary(void) {
    static uint8_t fixture[64];
    size_t fixture_length = read_fixture("radar-rearm-sequence.bin", fixture, sizeof(fixture));
    assert(fixture_length == 48u);
    assert_forbidden(fixture, fixture_length, true);

    radar_sequence_t sequence;
    arm_to_armed(&sequence, 2000u);
    begin_rearm(&sequence, 5000u);
    uint64_t last_write_us = consume_table(&sequence,
                                           fixture,
                                           fixture_length,
                                           rearm_lengths,
                                           RADAR_SEQUENCE_REARM_WRITE_COUNT,
                                           5001u);

    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(&sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_WAIT);
    assert(action.deadline_us == last_write_us + 186500u);
    assert(radar_sequence_poll(&sequence, action.deadline_us - 1u) ==
           RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       action.deadline_us) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_READY);
    assert(radar_sequence_capture_id(&sequence) == 0x12345678u);
    assert(radar_sequence_capture_status(&sequence) == 7u);
    assert(radar_sequence_has_completed_capture(&sequence));
}

static void test_invalid_transitions_are_explicit(void) {
    radar_sequence_t sequence;
    radar_sequence_init(&sequence);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED),
                                       0u) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE),
                                       0u) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
}

static void test_initial_arm_write_failure_never_reports_ready(void) {
    radar_sequence_t sequence;
    radar_sequence_init(&sequence);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       100u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_WRITE_FAILED),
                                       101u) == RADAR_SEQUENCE_RESULT_FAILED);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_FAILED);
    assert(radar_sequence_failure(&sequence) == RADAR_SEQUENCE_FAILURE_WRITE);
    assert(!radar_sequence_has_completed_capture(&sequence));
    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(&sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_FAILED);
}

static void test_rearm_write_failure_preserves_capture(void) {
    radar_sequence_t sequence;
    arm_to_armed(&sequence, 1000u);
    begin_rearm(&sequence, 2000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_WRITE_FAILED),
                                       2001u) == RADAR_SEQUENCE_RESULT_FAILED);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_FAILED);
    assert(radar_sequence_failure(&sequence) == RADAR_SEQUENCE_FAILURE_WRITE);
    assert(radar_sequence_has_completed_capture(&sequence));
    assert(radar_sequence_capture_id(&sequence) == 0x12345678u);
    assert(radar_sequence_capture_status(&sequence) == 7u);
}

static void assert_failed_event_is_sticky(radar_sequence_t *sequence,
                                           radar_sequence_event_t event,
                                           radar_sequence_failure_t expected_failure,
                                           bool expected_capture,
                                           uint32_t expected_capture_id,
                                           uint32_t expected_capture_status) {
    assert(radar_sequence_state(sequence) == RADAR_SEQUENCE_STATE_FAILED);
    assert(radar_sequence_failure(sequence) == expected_failure);
    assert(radar_sequence_has_completed_capture(sequence) == expected_capture);
    assert(radar_sequence_capture_id(sequence) == expected_capture_id);
    assert(radar_sequence_capture_status(sequence) == expected_capture_status);
    assert(radar_sequence_handle_event(sequence, event, 999999u) ==
           RADAR_SEQUENCE_RESULT_FAILED);
    assert(radar_sequence_state(sequence) == RADAR_SEQUENCE_STATE_FAILED);
    assert(radar_sequence_failure(sequence) == expected_failure);
    assert(radar_sequence_has_completed_capture(sequence) == expected_capture);
    assert(radar_sequence_capture_id(sequence) == expected_capture_id);
    assert(radar_sequence_capture_status(sequence) == expected_capture_status);
}

static void test_failed_state_rejects_stale_events_until_reset(void) {
    radar_sequence_t initial;
    radar_sequence_init(&initial);
    assert(radar_sequence_handle_event(&initial,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       100u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_handle_event(&initial,
                                       event_of(RADAR_SEQUENCE_EVENT_WRITE_FAILED),
                                       101u) == RADAR_SEQUENCE_RESULT_FAILED);
    assert_failed_event_is_sticky(&initial,
                                  event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                  RADAR_SEQUENCE_FAILURE_WRITE,
                                  false,
                                  0u,
                                  0u);
    assert_failed_event_is_sticky(&initial,
                                  event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                  RADAR_SEQUENCE_FAILURE_WRITE,
                                  false,
                                  0u,
                                  0u);
    assert(radar_sequence_handle_event(&initial,
                                       event_of(RADAR_SEQUENCE_EVENT_RESET),
                                       102u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&initial) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
    assert(radar_sequence_failure(&initial) == RADAR_SEQUENCE_FAILURE_NONE);
    assert_recovery_action(&initial);
    assert(radar_sequence_handle_event(&initial,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       103u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&initial) == RADAR_SEQUENCE_STATE_CONFIGURING);

    radar_sequence_t rearm;
    arm_to_armed(&rearm, 2000u);
    begin_rearm(&rearm, 3000u);
    assert(radar_sequence_handle_event(&rearm,
                                       event_of(RADAR_SEQUENCE_EVENT_WRITE_FAILED),
                                       3001u) == RADAR_SEQUENCE_RESULT_FAILED);
    assert_failed_event_is_sticky(&rearm,
                                  event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                  RADAR_SEQUENCE_FAILURE_WRITE,
                                  true,
                                  0x12345678u,
                                  7u);
    assert_failed_event_is_sticky(&rearm,
                                  event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                  RADAR_SEQUENCE_FAILURE_WRITE,
                                  true,
                                  0x12345678u,
                                  7u);
    assert(radar_sequence_handle_event(&rearm,
                                       event_of(RADAR_SEQUENCE_EVENT_RESET),
                                       3002u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&rearm) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
    assert(radar_sequence_failure(&rearm) == RADAR_SEQUENCE_FAILURE_NONE);
    assert(radar_sequence_has_completed_capture(&rearm));
    assert(radar_sequence_capture_id(&rearm) == 0x12345678u);
    assert(radar_sequence_capture_status(&rearm) == 7u);
    assert_recovery_action(&rearm);
    assert(radar_sequence_handle_event(&rearm,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                       3003u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&rearm) == RADAR_SEQUENCE_STATE_REARMING);
    radar_sequence_action_t action = {0};
    assert(radar_sequence_next_action(&rearm, &action) == RADAR_SEQUENCE_RESULT_OK);
    assert(action.type == RADAR_SEQUENCE_ACTION_WRITE);
    assert(action.write_length == 2u);
    assert(memcmp(action.write_data, "GC", 2u) == 0);
}

static void test_timeout_is_always_a_fault_for_each_quiet_state(void) {
    radar_sequence_t sequence;
    uint64_t arm_deadline = arm_to_arm_wait(&sequence, 1000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_TIMEOUT),
                                       arm_deadline) == RADAR_SEQUENCE_RESULT_FAILED);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_FAILED);
    assert(radar_sequence_failure(&sequence) == RADAR_SEQUENCE_FAILURE_TIMEOUT);

    arm_to_armed(&sequence, 2000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_START_RECEIVING),
                                       3000u) == RADAR_SEQUENCE_RESULT_OK);
    radar_sequence_event_t complete = event_of(RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE);
    complete.capture_id = 0xabcdef01u;
    complete.capture_status = 9u;
    assert(radar_sequence_handle_event(&sequence, complete, 3001u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_TIMEOUT),
                                       3001u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
    assert(radar_sequence_has_completed_capture(&sequence));
    assert(radar_sequence_capture_id(&sequence) == 0xabcdef01u);
    assert(radar_sequence_capture_status(&sequence) == 9u);
    assert_recovery_action(&sequence);

    uint64_t rearm_deadline = rearm_to_rearm_wait(&sequence, 4000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_TIMEOUT),
                                       rearm_deadline) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
    assert(radar_sequence_state(&sequence) != RADAR_SEQUENCE_STATE_READY);
    assert(radar_sequence_has_completed_capture(&sequence));
    assert(radar_sequence_capture_id(&sequence) == 0x12345678u);
    assert(radar_sequence_capture_status(&sequence) == 7u);
    assert_recovery_action(&sequence);
}

static void test_deadline_event_requires_owned_wait_and_due_clock(void) {
    radar_sequence_t sequence;
    radar_sequence_init(&sequence);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       0u) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);

    uint64_t arm_deadline = arm_to_arm_wait(&sequence, 5000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       arm_deadline - 1u) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       arm_deadline) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_ARMED);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       arm_deadline) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);

    arm_to_armed(&sequence, 6000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_START_RECEIVING),
                                       7000u) == RADAR_SEQUENCE_RESULT_OK);
    radar_sequence_event_t complete = event_of(RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE);
    complete.capture_id = 0x10203040u;
    complete.capture_status = 11u;
    assert(radar_sequence_handle_event(&sequence, complete, 7001u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       7000u) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       7001u) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_REARMING);

    uint64_t rearm_deadline = rearm_to_rearm_wait(&sequence, 8000u);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       rearm_deadline - 1u) == RADAR_SEQUENCE_RESULT_INVALID_TRANSITION);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_QUIET_COMPLETING);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_DEADLINE_REACHED),
                                       rearm_deadline) == RADAR_SEQUENCE_RESULT_OK);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_READY);
}

static void test_runtime_disruptions_recover_then_rearm(void) {
    static const radar_sequence_event_type_t disruptions[] = {
        RADAR_SEQUENCE_EVENT_RESET,
        RADAR_SEQUENCE_EVENT_CANCEL,
        RADAR_SEQUENCE_EVENT_PARSER_OVERFLOW,
        RADAR_SEQUENCE_EVENT_UART_ERROR,
        RADAR_SEQUENCE_EVENT_TIMEOUT,
    };

    for (size_t index = 0u; index < sizeof(disruptions) / sizeof(disruptions[0]); index++) {
        radar_sequence_t sequence;
        arm_to_armed(&sequence, 3000u);
        assert(radar_sequence_handle_event(&sequence,
                                           event_of(RADAR_SEQUENCE_EVENT_START_RECEIVING),
                                           4000u) == RADAR_SEQUENCE_RESULT_OK);
        assert(radar_sequence_handle_event(&sequence, event_of(disruptions[index]), 4002u) ==
               RADAR_SEQUENCE_RESULT_OK);
        assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY);
        assert_recovery_action(&sequence);
        assert(radar_sequence_handle_event(&sequence,
                                           event_of(RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE),
                                           4003u) == RADAR_SEQUENCE_RESULT_OK);
        assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_REARMING);
        radar_sequence_action_t action = {0};
        assert(radar_sequence_next_action(&sequence, &action) == RADAR_SEQUENCE_RESULT_OK);
        assert(action.type == RADAR_SEQUENCE_ACTION_WRITE);
        assert(action.write_length == 2u);
        assert(memcmp(action.write_data, "GC", 2u) == 0);
    }
}

static void test_recovery_failure_is_typed(void) {
    radar_sequence_t sequence;
    radar_sequence_init(&sequence);
    assert(radar_sequence_handle_event(&sequence,
                                       event_of(RADAR_SEQUENCE_EVENT_RECOVERY_FAILED),
                                       0u) == RADAR_SEQUENCE_RESULT_FAILED);
    assert(radar_sequence_state(&sequence) == RADAR_SEQUENCE_STATE_FAILED);
    assert(radar_sequence_failure(&sequence) == RADAR_SEQUENCE_FAILURE_RECOVERY);
}

int main(void) {
    test_arm_writes_are_literal_and_separate();
    test_rearm_writes_and_exact_186_5ms_boundary();
    test_invalid_transitions_are_explicit();
    test_initial_arm_write_failure_never_reports_ready();
    test_rearm_write_failure_preserves_capture();
    test_failed_state_rejects_stale_events_until_reset();
    test_timeout_is_always_a_fault_for_each_quiet_state();
    test_deadline_event_requires_owned_wait_and_due_clock();
    test_runtime_disruptions_recover_then_rearm();
    test_recovery_failure_is_typed();
    puts("test_radar_sequence: PASS");
    return 0;
}
