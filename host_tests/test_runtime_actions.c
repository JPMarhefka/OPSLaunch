/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdint.h>

#include "ops_runtime_actions.h"
#include "launch_config.h"

typedef struct {
    unsigned calls;
} run_fake_t;

static bool run_once(void *context) {
    run_fake_t *fake = context;
    fake->calls++;
    return true;
}

static void test_normal_start_ota_waits_for_ack(void) {
    ops_start_ota_action_t action;
    run_fake_t fake = {0};
    ops_start_ota_action_init(&action);
    assert(ops_start_ota_action_request(&action));
    assert(!ops_start_ota_action_poll(&action, true, true, run_once, &fake));
    assert(fake.calls == 0u);
    assert(ops_start_ota_action_ack_accepted(&action));
    assert(ops_start_ota_action_poll(&action, true, true, run_once, &fake));
    assert(fake.calls == 1u);
    assert(!ops_start_ota_action_poll(&action, true, true, run_once, &fake));
}

static void test_processing_deferred_and_backpressure_run_once(void) {
    ops_start_ota_action_t action;
    run_fake_t fake = {0};
    ops_start_ota_action_init(&action);
    assert(ops_start_ota_action_request(&action));
    assert(!ops_start_ota_action_poll(&action, false, true, run_once, &fake));
    assert(ops_start_ota_action_ack_accepted(&action));
    assert(!ops_start_ota_action_poll(&action, false, true, run_once, &fake));
    assert(ops_start_ota_action_poll(&action, true, true, run_once, &fake));
    assert(fake.calls == 1u);
}

static void test_config_transaction_requires_committed_successor(void) {
    ops_config_ack_transaction_t transaction;
    uint8_t result = 0xffu;
    ops_config_ack_transaction_init(&transaction);
    assert(ops_config_ack_transaction_begin(&transaction, 42u, 7u, 0u));
    assert(!ops_config_ack_transaction_finalize(&transaction, false, true, 8u, 0u,
                                                &result));
    assert(ops_config_ack_transaction_finalize(&transaction, true, true, 8u, 0u,
                                               &result));
    assert(result == 0u);

    assert(ops_config_ack_transaction_begin(&transaction, 43u, 8u, 0u));
    assert(ops_config_ack_transaction_finalize(&transaction, true, false, 8u, 9u,
                                               &result));
    assert(result != 0u);

    assert(ops_config_ack_transaction_begin(&transaction, 44u, 8u, 0u));
    assert(ops_config_ack_transaction_finalize(&transaction, true, true, 8u, 9u,
                                               &result));
    assert(result != 0u);
}

static void test_config_owner_commit_and_stale_base(void) {
    launch_config_owner_t owner;
    assert(launch_config_owner_load(&owner, NULL, 0u, false, 0u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);
    launch_config_patch_t patch = {
        .trigger_magnitude = true,
        .trigger_magnitude_value = 55u,
    };
    uint32_t base = owner.applied.revision;
    assert(launch_config_stage(&owner, &patch, base) == LAUNCH_CONFIG_OK);
    assert(owner.applied.revision == base);
    assert(owner.pending_valid && owner.pending.revision == base + 1u);
    launch_config_t committed;
    assert(launch_config_apply_pending(&owner, false, &committed) ==
           LAUNCH_CONFIG_ERR_RUNTIME);
    assert(owner.pending_valid && owner.applied.revision == base);
    assert(launch_config_apply_pending(&owner, true, &committed) == LAUNCH_CONFIG_OK);
    assert(!owner.pending_valid && committed.revision == base + 1u);
    assert(launch_config_stage(&owner, &patch, base) == LAUNCH_CONFIG_ERR_CONFLICT);
}

int main(void) {
    test_normal_start_ota_waits_for_ack();
    test_processing_deferred_and_backpressure_run_once();
    test_config_transaction_requires_committed_successor();
    test_config_owner_commit_and_stale_base();
    return 0;
}
