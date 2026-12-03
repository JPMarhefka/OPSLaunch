/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#include "ops_runtime_coordinator.h"

static bool run_ota(void *context) {
    unsigned *calls = context;
    (*calls)++;
    return true;
}

static void test_start_ota_action_coordination(void) {
    ops_runtime_coordinator_t coordinator;
    unsigned calls = 0u;
    ops_runtime_coordinator_init(&coordinator);
    assert(ops_runtime_coordinator_start_ota_request(&coordinator));
    assert(!ops_runtime_coordinator_start_ota_poll(&coordinator, true, true,
                                                    run_ota, &calls));
    assert(ops_runtime_coordinator_start_ota_ack_accepted(&coordinator));
    assert(ops_runtime_coordinator_start_ota_poll(&coordinator, true, true,
                                                   run_ota, &calls));
    assert(calls == 1u);
    assert(!ops_runtime_coordinator_start_ota_poll(&coordinator, true, true,
                                                    run_ota, &calls));
}

static void test_config_ack_transaction_coordination(void) {
    ops_runtime_coordinator_t coordinator;
    uint8_t result = 0xffu;
    ops_runtime_coordinator_init(&coordinator);
    assert(ops_runtime_coordinator_config_ack_begin(&coordinator, 7u, 10u, 0u));
    assert(!ops_runtime_coordinator_config_ack_finalize(
        &coordinator, false, true, 11u, 0u, &result));
    assert(ops_runtime_coordinator_config_ack_finalize(
        &coordinator, true, true, 11u, 0u, &result));
    assert(result == 0u);
    assert(ops_runtime_coordinator_config_ack_begin(&coordinator, 8u, 11u, 0u));
    assert(ops_runtime_coordinator_config_ack_finalize(
        &coordinator, true, false, 11u, 12u, &result));
    assert(result != 0u);
}

int main(void) {
    test_start_ota_action_coordination();
    test_config_ack_transaction_coordination();
    return 0;
}
