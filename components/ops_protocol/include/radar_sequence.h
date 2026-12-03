/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef RADAR_SEQUENCE_H
#define RADAR_SEQUENCE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define RADAR_SEQUENCE_ARM_WRITE_COUNT 21u
#define RADAR_SEQUENCE_REARM_WRITE_COUNT 19u
#define RADAR_SEQUENCE_ARM_READY_DELAY_US 300000u
#define RADAR_SEQUENCE_REARM_READY_DELAY_US 186500u

typedef enum {
    RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY = 0,
    RADAR_SEQUENCE_STATE_CONFIGURING,
    RADAR_SEQUENCE_STATE_ARMED,
    RADAR_SEQUENCE_STATE_RECEIVING,
    RADAR_SEQUENCE_STATE_QUIET_COMPLETING,
    RADAR_SEQUENCE_STATE_REARMING,
    RADAR_SEQUENCE_STATE_READY,
    RADAR_SEQUENCE_STATE_FAILED,
} radar_sequence_state_t;

typedef enum {
    RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE = 0,
    RADAR_SEQUENCE_EVENT_RECOVERY_FAILED,
    RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED,
    RADAR_SEQUENCE_EVENT_WRITE_FAILED,
    RADAR_SEQUENCE_EVENT_START_RECEIVING,
    RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE,
    RADAR_SEQUENCE_EVENT_DEADLINE_REACHED,
    RADAR_SEQUENCE_EVENT_TIMEOUT,
    RADAR_SEQUENCE_EVENT_CANCEL,
    RADAR_SEQUENCE_EVENT_RESET,
    RADAR_SEQUENCE_EVENT_PARSER_OVERFLOW,
    RADAR_SEQUENCE_EVENT_UART_ERROR,
} radar_sequence_event_type_t;

typedef struct {
    radar_sequence_event_type_t type;
    uint32_t capture_id;
    uint32_t capture_status;
} radar_sequence_event_t;

typedef enum {
    RADAR_SEQUENCE_FAILURE_NONE = 0,
    RADAR_SEQUENCE_FAILURE_INVALID_TRANSITION,
    RADAR_SEQUENCE_FAILURE_RECOVERY,
    RADAR_SEQUENCE_FAILURE_WRITE,
    RADAR_SEQUENCE_FAILURE_TIMEOUT,
    RADAR_SEQUENCE_FAILURE_CANCELLED,
    RADAR_SEQUENCE_FAILURE_RESET,
    RADAR_SEQUENCE_FAILURE_PARSER_OVERFLOW,
    RADAR_SEQUENCE_FAILURE_UART_ERROR,
} radar_sequence_failure_t;

typedef enum {
    RADAR_SEQUENCE_ACTION_NONE = 0,
    RADAR_SEQUENCE_ACTION_RECOVER_TRANSPORT,
    RADAR_SEQUENCE_ACTION_WRITE,
    RADAR_SEQUENCE_ACTION_WAIT,
    RADAR_SEQUENCE_ACTION_FAILED,
} radar_sequence_action_type_t;

typedef struct {
    radar_sequence_action_type_t type;
    const uint8_t *write_data;
    size_t write_length;
    uint64_t deadline_us;
    radar_sequence_failure_t failure;
} radar_sequence_action_t;

typedef enum {
    RADAR_SEQUENCE_RESULT_OK = 0,
    RADAR_SEQUENCE_RESULT_INVALID_ARGUMENT,
    RADAR_SEQUENCE_RESULT_INVALID_TRANSITION,
    RADAR_SEQUENCE_RESULT_FAILED,
} radar_sequence_result_t;

typedef struct {
    const uint8_t *data;
    size_t length;
} radar_sequence_write_t;

/* The command tables are immutable and preserve one transport write per entry. */
const radar_sequence_write_t *radar_sequence_arm_writes(size_t *count);
const radar_sequence_write_t *radar_sequence_rearm_writes(size_t *count);

/* Caller-owned state; no allocation, clock, transport handle, or global state is used. */
typedef struct {
    radar_sequence_state_t state;
    radar_sequence_failure_t failure;
    uint8_t quiet_kind;
    bool recovery_for_rearm;
    bool armed_once;
    bool has_capture;
    size_t write_index;
    uint64_t deadline_us;
    uint32_t completed_capture_id;
    uint32_t completed_capture_status;
} radar_sequence_t;

void radar_sequence_init(radar_sequence_t *sequence);

/* now_us is supplied by the caller's monotonic clock; this function never sleeps. */
radar_sequence_result_t radar_sequence_handle_event(radar_sequence_t *sequence,
                                                     radar_sequence_event_t event,
                                                     uint64_t now_us);

/* Advance only passive waits. Exact deadline equality is sufficient to become ready. */
radar_sequence_result_t radar_sequence_poll(radar_sequence_t *sequence, uint64_t now_us);

radar_sequence_result_t radar_sequence_next_action(const radar_sequence_t *sequence,
                                                    radar_sequence_action_t *action);

radar_sequence_state_t radar_sequence_state(const radar_sequence_t *sequence);
radar_sequence_failure_t radar_sequence_failure(const radar_sequence_t *sequence);
bool radar_sequence_has_completed_capture(const radar_sequence_t *sequence);
uint32_t radar_sequence_capture_id(const radar_sequence_t *sequence);
uint32_t radar_sequence_capture_status(const radar_sequence_t *sequence);

#endif /* RADAR_SEQUENCE_H */
