/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_algorithms.h"

#include <assert.h>
#include <stdio.h>

static void test_esp_null_scratch_is_rejected_before_workspace_access(void) {
    ops_spin_result_t result;
    ops_spin_diagnostics_t diagnostics;
    ops_spin_status_t status = ops_detect_spin(NULL, 120.0, 5.0, NULL, NULL,
                                               &result, &diagnostics);
    assert(status == OPS_SPIN_STATUS_INVALID_ARGUMENT);
}

int main(void) {
    test_esp_null_scratch_is_rejected_before_workspace_access();
    puts("ESP null-scratch spin test passed");
    return 0;
}
