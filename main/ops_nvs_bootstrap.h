/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_NVS_BOOTSTRAP_H
#define OPS_NVS_BOOTSTRAP_H

#include <stdbool.h>
typedef int ops_nvs_status_t;
typedef ops_nvs_status_t (*ops_nvs_action_fn)(void);

typedef struct {
    ops_nvs_status_t initial_status;
    ops_nvs_status_t erase_status;
    ops_nvs_status_t final_status;
    bool recovery_attempted;
} ops_nvs_bootstrap_result_t;

ops_nvs_bootstrap_result_t ops_nvs_bootstrap(
    ops_nvs_action_fn initialize,
    ops_nvs_action_fn erase,
    ops_nvs_status_t ok,
    ops_nvs_status_t no_free_pages,
    ops_nvs_status_t new_version);

#endif
