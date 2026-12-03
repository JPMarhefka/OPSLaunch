/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "radar_sequence.h"

#include <limits.h>

enum {
    RADAR_SEQUENCE_QUIET_CAPTURE = 1u,
    RADAR_SEQUENCE_QUIET_ARM_DELAY = 2u,
    RADAR_SEQUENCE_QUIET_REARM_DELAY = 3u,
};

static radar_sequence_result_t invalid_transition(radar_sequence_t *sequence) {
    sequence->failure = RADAR_SEQUENCE_FAILURE_INVALID_TRANSITION;
    return RADAR_SEQUENCE_RESULT_INVALID_TRANSITION;
}

static radar_sequence_result_t fail(radar_sequence_t *sequence,
                                    radar_sequence_failure_t failure) {
    sequence->state = RADAR_SEQUENCE_STATE_FAILED;
    sequence->failure = failure;
    sequence->write_index = 0u;
    sequence->deadline_us = 0u;
    sequence->quiet_kind = 0u;
    return RADAR_SEQUENCE_RESULT_FAILED;
}

static uint64_t deadline_after(uint64_t now_us, uint64_t delay_us) {
    if (UINT64_MAX - now_us < delay_us)
        return UINT64_MAX;
    return now_us + delay_us;
}

static bool is_disruption(radar_sequence_event_type_t type) {
    return type == RADAR_SEQUENCE_EVENT_TIMEOUT ||
           type == RADAR_SEQUENCE_EVENT_CANCEL ||
           type == RADAR_SEQUENCE_EVENT_RESET ||
           type == RADAR_SEQUENCE_EVENT_PARSER_OVERFLOW ||
           type == RADAR_SEQUENCE_EVENT_UART_ERROR;
}

static radar_sequence_failure_t disruption_failure(radar_sequence_event_type_t type) {
    switch (type) {
    case RADAR_SEQUENCE_EVENT_TIMEOUT:
        return RADAR_SEQUENCE_FAILURE_TIMEOUT;
    case RADAR_SEQUENCE_EVENT_CANCEL:
        return RADAR_SEQUENCE_FAILURE_CANCELLED;
    case RADAR_SEQUENCE_EVENT_RESET:
        return RADAR_SEQUENCE_FAILURE_RESET;
    case RADAR_SEQUENCE_EVENT_PARSER_OVERFLOW:
        return RADAR_SEQUENCE_FAILURE_PARSER_OVERFLOW;
    case RADAR_SEQUENCE_EVENT_UART_ERROR:
        return RADAR_SEQUENCE_FAILURE_UART_ERROR;
    default:
        return RADAR_SEQUENCE_FAILURE_INVALID_TRANSITION;
    }
}

static bool can_rearm(const radar_sequence_t *sequence) {
    return sequence->armed_once || sequence->has_capture;
}

static radar_sequence_result_t enter_recovery(radar_sequence_t *sequence) {
    sequence->state = RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY;
    sequence->recovery_for_rearm = can_rearm(sequence);
    sequence->write_index = 0u;
    sequence->deadline_us = 0u;
    sequence->quiet_kind = 0u;
    sequence->failure = RADAR_SEQUENCE_FAILURE_NONE;
    return RADAR_SEQUENCE_RESULT_OK;
}

static radar_sequence_result_t handle_disruption(radar_sequence_t *sequence,
                                                  radar_sequence_event_type_t type) {
    if (type == RADAR_SEQUENCE_EVENT_RESET)
        return enter_recovery(sequence);

    if (!can_rearm(sequence))
        return fail(sequence, disruption_failure(type));

    return enter_recovery(sequence);
}

void radar_sequence_init(radar_sequence_t *sequence) {
    if (sequence == NULL)
        return;
    *sequence = (radar_sequence_t){0};
    sequence->state = RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY;
}

static radar_sequence_result_t enter_ready_wait(radar_sequence_t *sequence,
                                                 bool rearm,
                                                 uint64_t now_us) {
    sequence->state = RADAR_SEQUENCE_STATE_QUIET_COMPLETING;
    sequence->quiet_kind = rearm ? RADAR_SEQUENCE_QUIET_REARM_DELAY
                                  : RADAR_SEQUENCE_QUIET_ARM_DELAY;
    sequence->deadline_us = deadline_after(
        now_us,
        rearm ? RADAR_SEQUENCE_REARM_READY_DELAY_US : RADAR_SEQUENCE_ARM_READY_DELAY_US);
    sequence->write_index = 0u;
    return RADAR_SEQUENCE_RESULT_OK;
}

radar_sequence_result_t radar_sequence_poll(radar_sequence_t *sequence, uint64_t now_us) {
    if (sequence == NULL)
        return RADAR_SEQUENCE_RESULT_INVALID_ARGUMENT;
    if (sequence->state == RADAR_SEQUENCE_STATE_FAILED)
        return RADAR_SEQUENCE_RESULT_FAILED;
    if (sequence->state != RADAR_SEQUENCE_STATE_QUIET_COMPLETING)
        return invalid_transition(sequence);
    if (now_us < sequence->deadline_us)
        return invalid_transition(sequence);

    switch (sequence->quiet_kind) {
    case RADAR_SEQUENCE_QUIET_CAPTURE:
        sequence->state = RADAR_SEQUENCE_STATE_REARMING;
        sequence->write_index = 0u;
        sequence->quiet_kind = 0u;
        sequence->deadline_us = 0u;
        sequence->recovery_for_rearm = true;
        return RADAR_SEQUENCE_RESULT_OK;
    case RADAR_SEQUENCE_QUIET_ARM_DELAY:
        sequence->state = RADAR_SEQUENCE_STATE_ARMED;
        sequence->armed_once = true;
        sequence->quiet_kind = 0u;
        sequence->deadline_us = 0u;
        return RADAR_SEQUENCE_RESULT_OK;
    case RADAR_SEQUENCE_QUIET_REARM_DELAY:
        sequence->state = RADAR_SEQUENCE_STATE_READY;
        sequence->armed_once = true;
        sequence->quiet_kind = 0u;
        sequence->deadline_us = 0u;
        return RADAR_SEQUENCE_RESULT_OK;
    default:
        return invalid_transition(sequence);
    }
}

radar_sequence_result_t radar_sequence_handle_event(radar_sequence_t *sequence,
                                                     radar_sequence_event_t event,
                                                     uint64_t now_us) {
    if (sequence == NULL)
        return RADAR_SEQUENCE_RESULT_INVALID_ARGUMENT;
    if (sequence->state == RADAR_SEQUENCE_STATE_FAILED &&
        event.type != RADAR_SEQUENCE_EVENT_RESET)
        return RADAR_SEQUENCE_RESULT_FAILED;

    if (event.type == RADAR_SEQUENCE_EVENT_DEADLINE_REACHED) {
        if (sequence->state != RADAR_SEQUENCE_STATE_QUIET_COMPLETING)
            return invalid_transition(sequence);
        return radar_sequence_poll(sequence, now_us);
    }

    if (is_disruption(event.type)) {
        if (sequence->state == RADAR_SEQUENCE_STATE_FAILED &&
            event.type != RADAR_SEQUENCE_EVENT_RESET)
            return RADAR_SEQUENCE_RESULT_FAILED;
        return handle_disruption(sequence, event.type);
    }

    if (sequence->state == RADAR_SEQUENCE_STATE_FAILED)
        return RADAR_SEQUENCE_RESULT_FAILED;

    switch (event.type) {
    case RADAR_SEQUENCE_EVENT_RECOVERY_COMPLETE:
        if (sequence->state != RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY)
            return invalid_transition(sequence);
        sequence->state = sequence->recovery_for_rearm
                              ? RADAR_SEQUENCE_STATE_REARMING
                              : RADAR_SEQUENCE_STATE_CONFIGURING;
        sequence->write_index = 0u;
        sequence->deadline_us = 0u;
        sequence->quiet_kind = 0u;
        sequence->failure = RADAR_SEQUENCE_FAILURE_NONE;
        return RADAR_SEQUENCE_RESULT_OK;

    case RADAR_SEQUENCE_EVENT_RECOVERY_FAILED:
        if (sequence->state != RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY)
            return invalid_transition(sequence);
        return fail(sequence, RADAR_SEQUENCE_FAILURE_RECOVERY);

    case RADAR_SEQUENCE_EVENT_WRITE_SUCCEEDED: {
        if (sequence->state != RADAR_SEQUENCE_STATE_CONFIGURING &&
            sequence->state != RADAR_SEQUENCE_STATE_REARMING)
            return invalid_transition(sequence);

        size_t count = 0u;
        if (sequence->state == RADAR_SEQUENCE_STATE_CONFIGURING)
            (void)radar_sequence_arm_writes(&count);
        else
            (void)radar_sequence_rearm_writes(&count);
        if (sequence->write_index >= count)
            return invalid_transition(sequence);
        sequence->write_index++;
        if (sequence->write_index != count)
            return RADAR_SEQUENCE_RESULT_OK;
        return enter_ready_wait(sequence,
                                sequence->state == RADAR_SEQUENCE_STATE_REARMING,
                                now_us);
    }

    case RADAR_SEQUENCE_EVENT_WRITE_FAILED:
        if (sequence->state != RADAR_SEQUENCE_STATE_CONFIGURING &&
            sequence->state != RADAR_SEQUENCE_STATE_REARMING)
            return invalid_transition(sequence);
        return fail(sequence, RADAR_SEQUENCE_FAILURE_WRITE);

    case RADAR_SEQUENCE_EVENT_START_RECEIVING:
        if (sequence->state != RADAR_SEQUENCE_STATE_ARMED &&
            sequence->state != RADAR_SEQUENCE_STATE_READY)
            return invalid_transition(sequence);
        sequence->state = RADAR_SEQUENCE_STATE_RECEIVING;
        return RADAR_SEQUENCE_RESULT_OK;

    case RADAR_SEQUENCE_EVENT_CAPTURE_COMPLETE:
        if (sequence->state != RADAR_SEQUENCE_STATE_RECEIVING)
            return invalid_transition(sequence);
        sequence->completed_capture_id = event.capture_id;
        sequence->completed_capture_status = event.capture_status;
        sequence->has_capture = true;
        sequence->state = RADAR_SEQUENCE_STATE_QUIET_COMPLETING;
        sequence->quiet_kind = RADAR_SEQUENCE_QUIET_CAPTURE;
        sequence->deadline_us = now_us;
        sequence->write_index = 0u;
        return RADAR_SEQUENCE_RESULT_OK;

    default:
        return invalid_transition(sequence);
    }
}

radar_sequence_result_t radar_sequence_next_action(const radar_sequence_t *sequence,
                                                    radar_sequence_action_t *action) {
    if (sequence == NULL || action == NULL)
        return RADAR_SEQUENCE_RESULT_INVALID_ARGUMENT;
    *action = (radar_sequence_action_t){0};

    switch (sequence->state) {
    case RADAR_SEQUENCE_STATE_TRANSPORT_RECOVERY:
        action->type = RADAR_SEQUENCE_ACTION_RECOVER_TRANSPORT;
        return RADAR_SEQUENCE_RESULT_OK;
    case RADAR_SEQUENCE_STATE_CONFIGURING:
    case RADAR_SEQUENCE_STATE_REARMING: {
        size_t count = 0u;
        const radar_sequence_write_t *writes =
            sequence->state == RADAR_SEQUENCE_STATE_CONFIGURING
                ? radar_sequence_arm_writes(&count)
                : radar_sequence_rearm_writes(&count);
        if (sequence->write_index >= count)
            return RADAR_SEQUENCE_RESULT_INVALID_TRANSITION;
        action->type = RADAR_SEQUENCE_ACTION_WRITE;
        action->write_data = writes[sequence->write_index].data;
        action->write_length = writes[sequence->write_index].length;
        return RADAR_SEQUENCE_RESULT_OK;
    }
    case RADAR_SEQUENCE_STATE_QUIET_COMPLETING:
        action->type = RADAR_SEQUENCE_ACTION_WAIT;
        action->deadline_us = sequence->deadline_us;
        return RADAR_SEQUENCE_RESULT_OK;
    case RADAR_SEQUENCE_STATE_FAILED:
        action->type = RADAR_SEQUENCE_ACTION_FAILED;
        action->failure = sequence->failure;
        return RADAR_SEQUENCE_RESULT_OK;
    case RADAR_SEQUENCE_STATE_ARMED:
    case RADAR_SEQUENCE_STATE_RECEIVING:
    case RADAR_SEQUENCE_STATE_READY:
        action->type = RADAR_SEQUENCE_ACTION_NONE;
        return RADAR_SEQUENCE_RESULT_OK;
    default:
        return RADAR_SEQUENCE_RESULT_INVALID_TRANSITION;
    }
}

radar_sequence_state_t radar_sequence_state(const radar_sequence_t *sequence) {
    return sequence == NULL ? RADAR_SEQUENCE_STATE_FAILED : sequence->state;
}

radar_sequence_failure_t radar_sequence_failure(const radar_sequence_t *sequence) {
    return sequence == NULL ? RADAR_SEQUENCE_FAILURE_INVALID_TRANSITION : sequence->failure;
}

bool radar_sequence_has_completed_capture(const radar_sequence_t *sequence) {
    return sequence != NULL && sequence->has_capture;
}

uint32_t radar_sequence_capture_id(const radar_sequence_t *sequence) {
    return sequence == NULL ? 0u : sequence->completed_capture_id;
}

uint32_t radar_sequence_capture_status(const radar_sequence_t *sequence) {
    return sequence == NULL ? 0u : sequence->completed_capture_status;
}
