/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "ops_startup_diagnostic.h"

typedef struct {
    bool high_water_present;
    uint32_t high_water;
    bool record_present;
    ops_startup_diagnostic_identity_t record;
    bool commit_ok;
} generation_storage_t;

static void generation_boot(
    const generation_storage_t *storage,
    ops_startup_diagnostic_generation_state_t *state) {
    const ops_startup_diagnostic_identity_t *record =
        storage->record_present ? &storage->record : NULL;
    assert(ops_startup_diagnostic_generation_state_load(
        state, true, storage->high_water_present, storage->high_water,
        record));
}

static bool generation_persist(
    generation_storage_t *storage,
    ops_startup_diagnostic_generation_state_t *state,
    ops_startup_diagnostic_reason_t reason) {
    ops_startup_diagnostic_identity_t identity = {0};
    uint32_t high_water = 0u;
    if (!ops_startup_diagnostic_generation_state_prepare(
            state, reason, &identity, &high_water))
        return false;
    if (!storage->commit_ok) {
        ops_startup_diagnostic_generation_state_commit(state, high_water,
                                                        false);
        return false;
    }
    storage->high_water_present = true;
    storage->high_water = high_water;
    storage->record_present = true;
    storage->record = identity;
    ops_startup_diagnostic_generation_state_commit(state, high_water, true);
    return true;
}

static void test_pre_ble_failure_persists_until_status_ownership(void) {
    ops_startup_diagnostic_t diagnostic;
    ops_startup_diagnostic_init(&diagnostic);
    assert(ops_startup_diagnostic_record(&diagnostic,
                                         OPS_STARTUP_DIAGNOSTIC_BLE_START, 4u));
    assert(ops_startup_diagnostic_pending(&diagnostic));
    assert(ops_startup_diagnostic_status_state(&diagnostic) ==
           OPS_STARTUP_STATUS_FAILED);
    assert(!ops_startup_diagnostic_claim_status(&diagnostic, false));
    assert(ops_startup_diagnostic_pending(&diagnostic));
    assert(ops_startup_diagnostic_claim_status(&diagnostic, true));
    assert(!ops_startup_diagnostic_pending(&diagnostic));
}

static void test_live_failure_is_immediately_reducible(void) {
    ops_startup_diagnostic_t diagnostic;
    ops_startup_diagnostic_init(&diagnostic);
    assert(ops_startup_diagnostic_record(&diagnostic,
                                         OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK, 5u));
    assert(ops_startup_diagnostic_status_state(&diagnostic) ==
           OPS_STARTUP_STATUS_FAILED);
}

static void test_current_record_generation_is_nonzero_and_monotonic(void) {
    uint32_t next = 0u;
    assert(ops_startup_diagnostic_next_generation(0u, &next));
    assert(next == 1u);
    assert(ops_startup_diagnostic_next_generation(next, &next));
    assert(next == 2u);
    assert(!ops_startup_diagnostic_next_generation(UINT32_MAX, &next));
}

static void test_legacy_reason_only_record_migrates_to_generation_one(void) {
    uint8_t legacy[OPS_STARTUP_DIAGNOSTIC_LEGACY_RECORD_SIZE] = {
        0x44u, 0x53u, 0x50u, 0x4fu,
        OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME, 0u, 0u, 0u,
    };
    ops_startup_diagnostic_identity_t identity = {0};
    bool migrated = false;
    assert(ops_startup_diagnostic_decode_persisted(
               legacy, sizeof(legacy), &identity, &migrated) ==
           OPS_STARTUP_DIAGNOSTIC_RECORD_LEGACY);
    assert(migrated);
    assert(identity.reason == OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME);
    assert(identity.generation == 1u);

    uint8_t current[OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE] = {0};
    size_t current_size = 0u;
    assert(ops_startup_diagnostic_encode_persisted(
        &identity, current, sizeof(current), &current_size));
    assert(current_size == sizeof(current));
    ops_startup_diagnostic_identity_t roundtrip = {0};
    migrated = true;
    assert(ops_startup_diagnostic_decode_persisted(
               current, current_size, &roundtrip, &migrated) ==
           OPS_STARTUP_DIAGNOSTIC_RECORD_CURRENT);
    assert(!migrated);
    assert(memcmp(&identity, &roundtrip, sizeof(identity)) == 0);
}

static void test_generation_high_water_survives_clear_and_reboot(void) {
    generation_storage_t storage = {.commit_ok = true};
    ops_startup_diagnostic_generation_state_t state = {0};
    generation_boot(&storage, &state);
    assert(generation_persist(&storage, &state,
                              OPS_STARTUP_DIAGNOSTIC_BLE_START));
    assert(storage.high_water == 1u);
    assert(storage.record.generation == 1u);

    storage.record_present = false;
    ops_startup_diagnostic_generation_state_t rebooted = {0};
    generation_boot(&storage, &rebooted);
    assert(generation_persist(&storage, &rebooted,
                              OPS_STARTUP_DIAGNOSTIC_BLE_START));
    assert(storage.high_water == 2u);
    assert(storage.record.generation == 2u);
    assert(generation_persist(&storage, &rebooted,
                              OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME));
    assert(storage.high_water == 3u);
    assert(storage.record.reason == OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME);
    assert(storage.record.generation == 3u);
}

static void test_generation_commit_failure_does_not_advance_state(void) {
    generation_storage_t storage = {.commit_ok = true};
    ops_startup_diagnostic_generation_state_t state = {0};
    generation_boot(&storage, &state);
    assert(generation_persist(&storage, &state,
                              OPS_STARTUP_DIAGNOSTIC_BLE_START));
    const uint32_t old_high_water = state.high_water;
    const ops_startup_diagnostic_identity_t old_record = storage.record;
    storage.commit_ok = false;
    assert(!generation_persist(&storage, &state,
                               OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK));
    assert(state.high_water == old_high_water);
    assert(storage.high_water == old_high_water);
    assert(memcmp(&storage.record, &old_record, sizeof(old_record)) == 0);
    storage.commit_ok = true;
    assert(generation_persist(&storage, &state,
                              OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK));
    assert(storage.record.generation == old_high_water + 1u);
}

static void test_record_generation_raises_effective_high_water_on_next_write(void) {
    generation_storage_t storage = {
        .record_present = true,
        .record = {OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME, 7u},
        .commit_ok = true,
    };
    ops_startup_diagnostic_generation_state_t state = {0};
    generation_boot(&storage, &state);
    assert(state.high_water == 7u);
    assert(!state.durable);
    assert(generation_persist(&storage, &state,
                              OPS_STARTUP_DIAGNOSTIC_BLE_START));
    assert(storage.high_water == 8u);
    assert(storage.record.generation == 8u);
    assert(state.durable);
}

static void test_generation_overflow_fails_without_reuse(void) {
    generation_storage_t storage = {
        .high_water_present = true,
        .high_water = UINT32_MAX,
        .commit_ok = true,
    };
    ops_startup_diagnostic_generation_state_t state = {0};
    generation_boot(&storage, &state);
    assert(!generation_persist(&storage, &state,
                               OPS_STARTUP_DIAGNOSTIC_BLE_START));
    assert(storage.high_water == UINT32_MAX);
    assert(!storage.record_present);
}

int main(void) {
    test_pre_ble_failure_persists_until_status_ownership();
    test_live_failure_is_immediately_reducible();
    test_current_record_generation_is_nonzero_and_monotonic();
    test_legacy_reason_only_record_migrates_to_generation_one();
    test_generation_high_water_survives_clear_and_reboot();
    test_generation_commit_failure_does_not_advance_state();
    test_record_generation_raises_effective_high_water_on_next_write();
    test_generation_overflow_fails_without_reuse();
    return 0;
}
