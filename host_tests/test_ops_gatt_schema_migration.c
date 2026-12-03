/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#include "ops_gatt_schema_migration.h"

typedef struct {
    unsigned signal_calls;
    unsigned persist_calls;
    uint32_t persisted_version;
    bool signal_ok;
    bool persist_ok;
    unsigned sequence;
    unsigned signal_sequence;
    unsigned persist_sequence;
} migration_fixture_t;

static bool signal_schema(void *context) {
    migration_fixture_t *fixture = context;
    fixture->signal_calls++;
    fixture->signal_sequence = ++fixture->sequence;
    return fixture->signal_ok;
}

static bool persist_schema(void *context, uint32_t version) {
    migration_fixture_t *fixture = context;
    fixture->persist_calls++;
    fixture->persisted_version = version;
    fixture->persist_sequence = ++fixture->sequence;
    return fixture->persist_ok;
}

static void test_missing_schema_signals_but_waits_for_peer_proof(void) {
    migration_fixture_t fixture = {.signal_ok = true, .persist_ok = true};
    ops_gatt_schema_migration_result_t result =
        ops_gatt_schema_arm(0u, &fixture, signal_schema);
    assert(result.kind == OPS_GATT_SCHEMA_RETRY_PENDING);
    assert(result.stored_version == 0u);
    assert(result.current_version == OPS_GATT_SCHEMA_CURRENT_VERSION);
    assert(result.signal_attempted);
    assert(result.signal_succeeded);
    assert(!result.persist_attempted);
    assert(fixture.signal_calls == 1u);
    result = ops_gatt_schema_persist(0u, true, false, &fixture, persist_schema);
    assert(result.kind == OPS_GATT_SCHEMA_RETRY_PENDING);
    assert(!result.persist_attempted);
    assert(fixture.persist_calls == 0u);
}

static void test_signal_failure_leaves_retry_pending_without_persist(void) {
    migration_fixture_t fixture = {.signal_ok = false, .persist_ok = true};
    ops_gatt_schema_migration_result_t result =
        ops_gatt_schema_arm(0u, &fixture, signal_schema);
    assert(result.kind == OPS_GATT_SCHEMA_RETRY_PENDING);
    assert(result.signal_attempted);
    assert(!result.signal_succeeded);
    assert(!result.persist_attempted);
    assert(fixture.signal_calls == 1u);
    assert(fixture.persist_calls == 0u);
}

static void test_persist_failure_leaves_retry_pending_after_signal(void) {
    migration_fixture_t fixture = {.signal_ok = true, .persist_ok = false};
    ops_gatt_schema_migration_result_t result =
        ops_gatt_schema_arm(0u, &fixture, signal_schema);
    assert(result.kind == OPS_GATT_SCHEMA_RETRY_PENDING);
    assert(result.signal_attempted);
    assert(!result.persist_attempted);
    assert(fixture.signal_calls == 1u);
    assert(fixture.persist_calls == 0u);

    result = ops_gatt_schema_persist(0u, true, true, &fixture, persist_schema);
    assert(result.kind == OPS_GATT_SCHEMA_RETRY_PENDING);
    assert(result.persist_attempted);
    assert(fixture.persist_calls == 1u);

    fixture.persist_ok = true;
    result = ops_gatt_schema_persist(0u, true, true, &fixture, persist_schema);
    assert(result.kind == OPS_GATT_SCHEMA_SIGNALED_AND_PERSISTED);
    assert(fixture.persist_calls == 2u);
}

static void test_current_or_newer_schema_does_nothing(void) {
    migration_fixture_t fixture = {.signal_ok = false, .persist_ok = false};
    ops_gatt_schema_migration_result_t current =
        ops_gatt_schema_arm(OPS_GATT_SCHEMA_CURRENT_VERSION, &fixture,
                            signal_schema);
    ops_gatt_schema_migration_result_t newer =
        ops_gatt_schema_arm(OPS_GATT_SCHEMA_CURRENT_VERSION + 1u, &fixture,
                            signal_schema);
    assert(current.kind == OPS_GATT_SCHEMA_NOT_NEEDED);
    assert(newer.kind == OPS_GATT_SCHEMA_NOT_NEEDED);
    assert(!current.signal_attempted && !current.persist_attempted);
    assert(!newer.signal_attempted && !newer.persist_attempted);
    assert(fixture.signal_calls == 0u);
    assert(fixture.persist_calls == 0u);
}

static void test_previous_v1_schema_requires_migration_to_current(void) {
    migration_fixture_t fixture = {.signal_ok = true, .persist_ok = true};
    ops_gatt_schema_migration_result_t result =
        ops_gatt_schema_arm(1u, &fixture, signal_schema);
    assert(OPS_GATT_SCHEMA_CURRENT_VERSION == 2u);
    assert(result.kind == OPS_GATT_SCHEMA_RETRY_PENDING);
    assert(result.current_version == 2u);
    assert(result.signal_attempted);
}

int main(void) {
    test_missing_schema_signals_but_waits_for_peer_proof();
    test_signal_failure_leaves_retry_pending_without_persist();
    test_persist_failure_leaves_retry_pending_after_signal();
    test_current_or_newer_schema_does_nothing();
    test_previous_v1_schema_requires_migration_to_current();
    return 0;
}
