/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_startup_diagnostic.h"

#include <string.h>

static uint32_t read_u32(const uint8_t *value) {
    return (uint32_t)value[0] | ((uint32_t)value[1] << 8u) |
           ((uint32_t)value[2] << 16u) | ((uint32_t)value[3] << 24u);
}

static void write_u32(uint8_t *value, uint32_t number) {
    value[0] = (uint8_t)number;
    value[1] = (uint8_t)(number >> 8u);
    value[2] = (uint8_t)(number >> 16u);
    value[3] = (uint8_t)(number >> 24u);
}

static bool valid_identity(const ops_startup_diagnostic_identity_t *identity) {
    return identity != NULL && identity->reason != OPS_STARTUP_DIAGNOSTIC_NONE &&
           identity->generation != 0u;
}

void ops_startup_diagnostic_init(ops_startup_diagnostic_t *diagnostic) {
    if (diagnostic != NULL)
        memset(diagnostic, 0, sizeof(*diagnostic));
}

bool ops_startup_diagnostic_record(ops_startup_diagnostic_t *diagnostic,
                                   ops_startup_diagnostic_reason_t reason,
                                   uint32_t generation) {
    if (diagnostic == NULL ||
        !valid_identity(&(ops_startup_diagnostic_identity_t){reason, generation}))
        return false;
    diagnostic->pending = true;
    diagnostic->reason = reason;
    diagnostic->generation = generation;
    return true;
}

bool ops_startup_diagnostic_pending(const ops_startup_diagnostic_t *diagnostic) {
    return diagnostic != NULL && diagnostic->pending;
}

ops_startup_status_state_t ops_startup_diagnostic_status_state(
    const ops_startup_diagnostic_t *diagnostic) {
    return diagnostic != NULL && diagnostic->pending
               ? OPS_STARTUP_STATUS_FAILED
               : OPS_STARTUP_STATUS_READY;
}

bool ops_startup_diagnostic_claim_status(ops_startup_diagnostic_t *diagnostic,
                                         bool published) {
    if (diagnostic == NULL || !diagnostic->pending || !published)
        return false;
    diagnostic->pending = false;
    diagnostic->reason = OPS_STARTUP_DIAGNOSTIC_NONE;
    diagnostic->generation = 0u;
    return true;
}

bool ops_startup_diagnostic_next_generation(uint32_t current,
                                            uint32_t *next) {
    if (next == NULL || current == UINT32_MAX)
        return false;
    uint32_t candidate = current + 1u;
    if (candidate == 0u)
        return false;
    *next = candidate;
    return true;
}

bool ops_startup_diagnostic_generation_state_load(
    ops_startup_diagnostic_generation_state_t *state,
    bool high_water_readable, bool high_water_present, uint32_t high_water,
    const ops_startup_diagnostic_identity_t *record_identity) {
    if (state == NULL || !high_water_readable)
        return false;
    state->high_water = high_water_present ? high_water : 0u;
    state->readable = true;
    state->durable = high_water_present;
    if (record_identity != NULL && valid_identity(record_identity) &&
        record_identity->generation > state->high_water) {
        state->high_water = record_identity->generation;
        state->durable = false;
    }
    return true;
}

bool ops_startup_diagnostic_generation_state_prepare(
    const ops_startup_diagnostic_generation_state_t *state,
    ops_startup_diagnostic_reason_t reason,
    ops_startup_diagnostic_identity_t *identity, uint32_t *high_water) {
    uint32_t next = 0u;
    if (state == NULL || !state->readable || identity == NULL ||
        high_water == NULL || reason == OPS_STARTUP_DIAGNOSTIC_NONE ||
        !ops_startup_diagnostic_next_generation(state->high_water, &next))
        return false;
    identity->reason = reason;
    identity->generation = next;
    *high_water = next;
    return true;
}

void ops_startup_diagnostic_generation_state_commit(
    ops_startup_diagnostic_generation_state_t *state, uint32_t high_water,
    bool committed) {
    if (state == NULL || !committed || high_water == 0u)
        return;
    state->high_water = high_water;
    state->readable = true;
    state->durable = true;
}

void ops_startup_diagnostic_generation_state_observe(
    ops_startup_diagnostic_generation_state_t *state,
    const ops_startup_diagnostic_identity_t *identity) {
    if (state == NULL || identity == NULL || !valid_identity(identity) ||
        identity->generation <= state->high_water)
        return;
    state->high_water = identity->generation;
    state->durable = false;
}

ops_startup_diagnostic_record_format_t ops_startup_diagnostic_decode_persisted(
    const uint8_t *blob, size_t blob_size,
    ops_startup_diagnostic_identity_t *identity, bool *migrated) {
    if (blob == NULL || identity == NULL)
        return OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID;
    if (migrated != NULL)
        *migrated = false;
    if (blob_size != OPS_STARTUP_DIAGNOSTIC_LEGACY_RECORD_SIZE &&
        blob_size != OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE)
        return OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID;
    if (read_u32(blob) != OPS_STARTUP_DIAGNOSTIC_MAGIC ||
        blob[4u] == OPS_STARTUP_DIAGNOSTIC_NONE)
        return OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID;
    identity->reason = (ops_startup_diagnostic_reason_t)blob[4u];
    if (blob_size == OPS_STARTUP_DIAGNOSTIC_LEGACY_RECORD_SIZE) {
        identity->generation = 1u;
        if (migrated != NULL)
            *migrated = true;
        return OPS_STARTUP_DIAGNOSTIC_RECORD_LEGACY;
    }
    identity->generation = read_u32(blob + 8u);
    if (identity->generation == 0u)
        return OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID;
    return OPS_STARTUP_DIAGNOSTIC_RECORD_CURRENT;
}

bool ops_startup_diagnostic_encode_persisted(
    const ops_startup_diagnostic_identity_t *identity, uint8_t *blob,
    size_t capacity, size_t *blob_size) {
    if (!valid_identity(identity) || blob == NULL || blob_size == NULL ||
        capacity < OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE)
        return false;
    memset(blob, 0, OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE);
    write_u32(blob, OPS_STARTUP_DIAGNOSTIC_MAGIC);
    blob[4u] = (uint8_t)identity->reason;
    write_u32(blob + 8u, identity->generation);
    *blob_size = OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE;
    return true;
}
