/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_STARTUP_DIAGNOSTIC_H
#define OPSLAUNCH_STARTUP_DIAGNOSTIC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define OPS_STARTUP_DIAGNOSTIC_MAGIC UINT32_C(0x4f505344)
#define OPS_STARTUP_DIAGNOSTIC_LEGACY_RECORD_SIZE 8u
#define OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE 12u

typedef enum {
    OPS_STARTUP_DIAGNOSTIC_NONE = 0,
    OPS_STARTUP_DIAGNOSTIC_BLE_START = 1,
    OPS_STARTUP_DIAGNOSTIC_CONTROLLER_ARENA = 2,
    OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME = 3,
    OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK = 4,
} ops_startup_diagnostic_reason_t;

typedef struct {
    ops_startup_diagnostic_reason_t reason;
    uint32_t generation;
} ops_startup_diagnostic_identity_t;

typedef struct {
    uint32_t high_water;
    bool readable;
    bool durable;
} ops_startup_diagnostic_generation_state_t;

typedef enum {
    OPS_STARTUP_DIAGNOSTIC_CLEARED = 0,
    OPS_STARTUP_DIAGNOSTIC_RETRY,
    OPS_STARTUP_DIAGNOSTIC_SUPERSEDED,
} ops_startup_diagnostic_clear_result_t;

typedef enum {
    OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID = 0,
    OPS_STARTUP_DIAGNOSTIC_RECORD_LEGACY,
    OPS_STARTUP_DIAGNOSTIC_RECORD_CURRENT,
} ops_startup_diagnostic_record_format_t;

typedef enum {
    OPS_STARTUP_STATUS_READY = 0,
    OPS_STARTUP_STATUS_FAILED = 1,
} ops_startup_status_state_t;

typedef struct {
    bool pending;
    ops_startup_diagnostic_reason_t reason;
    uint32_t generation;
} ops_startup_diagnostic_t;

void ops_startup_diagnostic_init(ops_startup_diagnostic_t *diagnostic);
bool ops_startup_diagnostic_record(ops_startup_diagnostic_t *diagnostic,
                                   ops_startup_diagnostic_reason_t reason,
                                   uint32_t generation);
bool ops_startup_diagnostic_pending(const ops_startup_diagnostic_t *diagnostic);
ops_startup_status_state_t ops_startup_diagnostic_status_state(
    const ops_startup_diagnostic_t *diagnostic);
bool ops_startup_diagnostic_claim_status(ops_startup_diagnostic_t *diagnostic,
                                         bool published);

bool ops_startup_diagnostic_next_generation(uint32_t current,
                                            uint32_t *next);
bool ops_startup_diagnostic_generation_state_load(
    ops_startup_diagnostic_generation_state_t *state,
    bool high_water_readable, bool high_water_present, uint32_t high_water,
    const ops_startup_diagnostic_identity_t *record_identity);
bool ops_startup_diagnostic_generation_state_prepare(
    const ops_startup_diagnostic_generation_state_t *state,
    ops_startup_diagnostic_reason_t reason,
    ops_startup_diagnostic_identity_t *identity, uint32_t *high_water);
void ops_startup_diagnostic_generation_state_commit(
    ops_startup_diagnostic_generation_state_t *state, uint32_t high_water,
    bool committed);
void ops_startup_diagnostic_generation_state_observe(
    ops_startup_diagnostic_generation_state_t *state,
    const ops_startup_diagnostic_identity_t *identity);
ops_startup_diagnostic_record_format_t ops_startup_diagnostic_decode_persisted(
    const uint8_t *blob, size_t blob_size,
    ops_startup_diagnostic_identity_t *identity, bool *migrated);
bool ops_startup_diagnostic_encode_persisted(
    const ops_startup_diagnostic_identity_t *identity, uint8_t *blob,
    size_t capacity, size_t *blob_size);

#endif /* OPSLAUNCH_STARTUP_DIAGNOSTIC_H */
