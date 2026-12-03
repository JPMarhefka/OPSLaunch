/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdio.h>

#include "ops_startup_ownership.h"

static void test_ready_startup_permits_runtime(void) {
    assert(ops_startup_ownership_state(true, false) ==
           OPS_STARTUP_OWNERSHIP_READY);
}

static void test_join_success_permits_degraded_runtime(void) {
    assert(ops_startup_ownership_state(false, true) ==
           OPS_STARTUP_OWNERSHIP_FAILED_RELEASED);
}

static void test_join_timeout_forbids_runtime_until_uart_exits(void) {
    assert(ops_startup_ownership_state(false, false) ==
           OPS_STARTUP_OWNERSHIP_FAILED_PENDING);
    assert(ops_startup_ownership_state(false, true) ==
           OPS_STARTUP_OWNERSHIP_FAILED_RELEASED);
}

int main(void) {
    test_ready_startup_permits_runtime();
    test_join_success_permits_degraded_runtime();
    test_join_timeout_forbids_runtime_until_uart_exits();
    puts("test_startup_ownership: PASS");
    return 0;
}
