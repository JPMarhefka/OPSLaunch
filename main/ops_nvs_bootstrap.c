/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_nvs_bootstrap.h"

#include <stddef.h>

ops_nvs_bootstrap_result_t ops_nvs_bootstrap(
    ops_nvs_action_fn initialize,
    ops_nvs_action_fn erase,
    ops_nvs_status_t ok,
    ops_nvs_status_t no_free_pages,
    ops_nvs_status_t new_version) {
    ops_nvs_bootstrap_result_t result = {
        .initial_status = ok,
        .erase_status = ok,
        .final_status = ok,
        .recovery_attempted = false,
    };

    if (initialize == NULL || erase == NULL) {
        result.final_status = new_version;
        return result;
    }

    result.initial_status = initialize();
    result.final_status = result.initial_status;
    if (result.initial_status != no_free_pages &&
        result.initial_status != new_version)
        return result;

    result.recovery_attempted = true;
    result.erase_status = erase();
    if (result.erase_status != ok) {
        result.final_status = result.erase_status;
        return result;
    }

    result.final_status = initialize();
    return result;
}
