/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include "ops_nvs_bootstrap.h"

static int init_results[2];
static unsigned init_count;
static int erase_result;
static unsigned erase_count;

static int fake_init(void) {
    unsigned index = init_count < 2u ? init_count : 1u;
    init_count++;
    return init_results[index];
}

static int fake_erase(void) {
    erase_count++;
    return erase_result;
}

static void reset_fixture(void) {
    init_results[0] = 0;
    init_results[1] = 0;
    init_count = 0u;
    erase_result = 0;
    erase_count = 0u;
}

static void test_ready_partition_is_not_erased(void) {
    reset_fixture();
    ops_nvs_bootstrap_result_t result = ops_nvs_bootstrap(
        fake_init, fake_erase, 0, 100, 101);
    assert(result.final_status == 0);
    assert(!result.recovery_attempted);
    assert(init_count == 1u);
    assert(erase_count == 0u);
}

static void test_recoverable_partition_is_erased_and_reinitialized(void) {
    reset_fixture();
    init_results[0] = 100;
    init_results[1] = 0;
    ops_nvs_bootstrap_result_t result = ops_nvs_bootstrap(
        fake_init, fake_erase, 0, 100, 101);
    assert(result.initial_status == 100);
    assert(result.recovery_attempted);
    assert(result.erase_status == 0);
    assert(result.final_status == 0);
    assert(init_count == 2u);
    assert(erase_count == 1u);
}

static void test_unrecoverable_init_error_is_preserved_without_erase(void) {
    reset_fixture();
    init_results[0] = 200;
    ops_nvs_bootstrap_result_t result = ops_nvs_bootstrap(
        fake_init, fake_erase, 0, 100, 101);
    assert(result.final_status == 200);
    assert(!result.recovery_attempted);
    assert(init_count == 1u);
    assert(erase_count == 0u);
}

static void test_erase_failure_is_the_terminal_status(void) {
    reset_fixture();
    init_results[0] = 101;
    erase_result = 201;
    ops_nvs_bootstrap_result_t result = ops_nvs_bootstrap(
        fake_init, fake_erase, 0, 100, 101);
    assert(result.recovery_attempted);
    assert(result.erase_status == 201);
    assert(result.final_status == 201);
    assert(init_count == 1u);
    assert(erase_count == 1u);
}

int main(void) {
    test_ready_partition_is_not_erased();
    test_recoverable_partition_is_erased_and_reinitialized();
    test_unrecoverable_init_error_is_preserved_without_erase();
    test_erase_failure_is_the_terminal_status();
    return 0;
}
