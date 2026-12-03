/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <string.h>

#include "ota_adapter.h"

typedef struct {
    bool wifi;
    bool select;
    bool valid;
    bool stopped;
    unsigned downloads;
    unsigned rollbacks;
    unsigned wifi_calls;
    unsigned persisted;
    ota_policy_state_t persisted_state;
    ota_policy_reason_t persisted_reason;
    bool persist_ok;
    bool download_ok;
    bool select_ok;
} fake_ota_t;

static void fake_stop(void *context);

static bool fake_wifi(void *context, const ota_adapter_credentials_t *credentials) {
    fake_ota_t *fake = context;
    assert(strlen(credentials->passphrase) >= 8u);
    fake->wifi_calls++;
    fake->wifi = true;
    return true;
}

static void test_maintenance_credentials_stage_before_wifi_start(void) {
    fake_ota_t fake = {0};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi,
        .wifi_stop = fake_stop,
        .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_credentials_t credentials = {"OPS", "temporary-pass"};
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_prepare_maintenance(&adapter, &credentials));
    assert(fake.wifi_calls == 0u);
    assert(!adapter.wifi_active);
    assert(ota_adapter_start_maintenance(&adapter));
    assert(fake.wifi_calls == 1u);
    assert(adapter.wifi_active);
    assert(ota_adapter_exit_maintenance(&adapter));
}

static bool fake_download(void *context, const ota_policy_t *policy,
                          char *actual, size_t capacity) {
    fake_ota_t *fake = context;
    assert(policy->url[0] != '\0');
    assert(capacity >= 65u);
    if (!fake->download_ok)
        return false;
    strcpy(actual, policy->expected_sha256);
    fake->downloads++;
    return true;
}

static bool fake_select(void *context) {
    fake_ota_t *fake = context;
    fake->select = true;
    return fake->select_ok;
}

static void fake_stop(void *context) {
    ((fake_ota_t *)context)->stopped = true;
}

static bool fake_valid(void *context) {
    ((fake_ota_t *)context)->valid = true;
    return true;
}

static void fake_rollback(void *context) {
    ((fake_ota_t *)context)->rollbacks++;
}

static bool fake_persist(void *context, ota_policy_state_t state,
                         ota_policy_reason_t reason) {
    fake_ota_t *fake = context;
    fake->persisted_state = state;
    fake->persisted_reason = reason;
    assert(reason != OTA_POLICY_REASON_NONE);
    fake->persisted++;
    return fake->persist_ok;
}

static void test_maintenance_ota_keeps_url_and_selects_after_hash(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = true, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi,
        .download_to_pending = fake_download,
        .select_pending = fake_select,
        .wifi_stop = fake_stop,
        .mark_valid = fake_valid,
        .rollback_reboot = fake_rollback,
        .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_credentials_t credentials = {"OPS", "temporary-pass"};
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter, &credentials));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    assert(adapter.policy.state == OTA_POLICY_VERIFYING);
    assert(strcmp(adapter.policy.url, "https://updates.invalid/ops.bin") == 0);
    assert(fake.downloads == 1u && fake.select);
    const ota_policy_health_gate_t gates[] = {
        OTA_POLICY_HEALTH_CONFIG_MIGRATED,
        OTA_POLICY_HEALTH_CONTROLLER_INIT,
        OTA_POLICY_HEALTH_UART_RECOVERED,
        OTA_POLICY_HEALTH_RADAR_READY,
        OTA_POLICY_HEALTH_BLE_HEALTHY,
        OTA_POLICY_HEALTH_WATCHDOG_HEALTHY,
        OTA_POLICY_HEALTH_NO_FATAL,
    };
    for (size_t index = 0u; index < sizeof(gates) / sizeof(gates[0]); ++index)
        assert(ota_adapter_set_health(&adapter, gates[index], true, 100u));
    assert(ota_adapter_set_health(&adapter, OTA_POLICY_HEALTH_NO_FATAL, true,
                                  100u + OTA_POLICY_SOAK_US));
    /* mark_valid is invoked only once all health gates and soak are complete. */
    assert(fake.valid);
    /* A selected image cannot resume normal app execution by leaving
       maintenance; the adapter rolls it back before returning false. */
    assert(!ota_adapter_exit_maintenance(&adapter));
    assert(fake.stopped);
}

static void test_health_rollback_persists_and_invokes_once(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = true, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .mark_valid = fake_valid, .rollback_reboot = fake_rollback,
        .persist_terminal = fake_persist, .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    assert(ota_adapter_set_health(&adapter, OTA_POLICY_HEALTH_BLE_HEALTHY,
                                  false, 100u) == false);
    assert(fake.persisted == 1u && fake.rollbacks == 1u);
    assert(ota_adapter_tick(&adapter, 200u) == false);
    assert(fake.persisted == 1u && fake.rollbacks == 1u);
}

static void test_exit_selected_image_rolls_back_and_blocks_resume(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = true, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .mark_valid = fake_valid, .rollback_reboot = fake_rollback,
        .persist_terminal = fake_persist, .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    assert(!ota_adapter_exit_maintenance(&adapter));
    assert(fake.persisted == 1u && fake.rollbacks == 1u && fake.stopped);
    assert(adapter.policy.reason == OTA_POLICY_REASON_EXIT_MAINTENANCE);
}

static void test_download_failure_persists_typed_terminal_before_cleanup(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = true, .download_ok = false, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .persist_terminal = fake_persist, .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(!ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                              "1.0.0", "1.0.1", hash));
    assert(adapter.policy.reason == OTA_POLICY_REASON_DOWNLOAD_FAILURE);
    assert(fake.persisted == 1u && fake.stopped);
}

static void test_boot_health_accepts_real_start_time(void) {
    fake_ota_t fake = {.persist_ok = true, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {.persist_terminal = fake_persist, .context = &fake};
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_begin_boot_health(&adapter, true, 123456u));
    assert(adapter.policy.health_boot_started_us == 123456u);
}

static void test_persist_failure_still_rolls_back_and_surfaces_failure(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = false, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .rollback_reboot = fake_rollback, .persist_terminal = fake_persist,
        .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    assert(!ota_adapter_exit_maintenance(&adapter));
    assert(fake.rollbacks == 1u && adapter.terminal_persist_failed);
    assert(adapter.policy.reason == OTA_POLICY_REASON_TERMINAL_PERSIST_FAILURE);
}

static void test_select_failure_persists_typed_terminal_before_cleanup(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = true, .download_ok = true, .select_ok = false};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .persist_terminal = fake_persist, .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(!ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                              "1.0.0", "1.0.1", hash));
    assert(adapter.policy.reason == OTA_POLICY_REASON_SELECT_FAILURE);
    assert(fake.persisted == 1u && fake.stopped);
}

static void test_successful_health_exit_returns_to_normal_and_reenters(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = true, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .mark_valid = fake_valid, .persist_terminal = fake_persist,
        .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    const ota_policy_health_gate_t gates[] = {
        OTA_POLICY_HEALTH_CONFIG_MIGRATED, OTA_POLICY_HEALTH_CONTROLLER_INIT,
        OTA_POLICY_HEALTH_UART_RECOVERED, OTA_POLICY_HEALTH_RADAR_READY,
        OTA_POLICY_HEALTH_BLE_HEALTHY, OTA_POLICY_HEALTH_WATCHDOG_HEALTHY,
        OTA_POLICY_HEALTH_NO_FATAL,
    };
    for (size_t index = 0u; index < sizeof(gates) / sizeof(gates[0]); ++index)
        assert(ota_adapter_set_health(&adapter, gates[index], true, 100u));
    assert(ota_adapter_set_health(&adapter, OTA_POLICY_HEALTH_NO_FATAL, true,
                                  100u + OTA_POLICY_SOAK_US));
    assert(adapter.policy.mode == OTA_POLICY_NORMAL);
    assert(adapter.policy.state == OTA_POLICY_IDLE);
    assert(fake.valid && fake.persisted == 1u);
    assert(fake.persisted_state == OTA_POLICY_VALIDATED);
    assert(fake.persisted_reason == OTA_POLICY_REASON_SUCCESS);
    assert(ota_adapter_health_supervision_complete(&adapter));
    assert(ota_adapter_prepare_maintenance(
        &adapter, &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
}

static void test_health_success_persist_failure_rolls_back(void) {
    static const char hash[] =
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    fake_ota_t fake = {.persist_ok = false, .download_ok = true, .select_ok = true};
    ota_adapter_ops_t ops = {
        .wifi_start = fake_wifi, .download_to_pending = fake_download,
        .select_pending = fake_select, .wifi_stop = fake_stop,
        .mark_valid = fake_valid, .rollback_reboot = fake_rollback,
        .persist_terminal = fake_persist, .context = &fake,
    };
    ota_adapter_t adapter;
    ota_adapter_init(&adapter, &ops);
    assert(ota_adapter_enter_maintenance(&adapter,
                                          &(ota_adapter_credentials_t){"OPS", "temporary-pass"}));
    assert(ota_adapter_start(&adapter, "https://updates.invalid/ops.bin",
                             "1.0.0", "1.0.1", hash));
    const ota_policy_health_gate_t gates[] = {
        OTA_POLICY_HEALTH_CONFIG_MIGRATED, OTA_POLICY_HEALTH_CONTROLLER_INIT,
        OTA_POLICY_HEALTH_UART_RECOVERED, OTA_POLICY_HEALTH_RADAR_READY,
        OTA_POLICY_HEALTH_BLE_HEALTHY, OTA_POLICY_HEALTH_WATCHDOG_HEALTHY,
        OTA_POLICY_HEALTH_NO_FATAL,
    };
    for (size_t index = 0u; index < sizeof(gates) / sizeof(gates[0]); ++index)
        assert(ota_adapter_set_health(&adapter, gates[index], true, 100u));
    assert(!ota_adapter_set_health(&adapter, OTA_POLICY_HEALTH_NO_FATAL, true,
                                   100u + OTA_POLICY_SOAK_US));
    assert(fake.rollbacks == 1u && adapter.terminal_persist_failed);
}

int main(void) {
    test_maintenance_credentials_stage_before_wifi_start();
    test_maintenance_ota_keeps_url_and_selects_after_hash();
    test_health_rollback_persists_and_invokes_once();
    test_exit_selected_image_rolls_back_and_blocks_resume();
    test_download_failure_persists_typed_terminal_before_cleanup();
    test_boot_health_accepts_real_start_time();
    test_persist_failure_still_rolls_back_and_surfaces_failure();
    test_select_failure_persists_typed_terminal_before_cleanup();
    test_successful_health_exit_returns_to_normal_and_reenters();
    test_health_success_persist_failure_rolls_back();
    return 0;
}
