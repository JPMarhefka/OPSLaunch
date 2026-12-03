/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ota_policy.h"
#include "firmware_version.h"

#include <assert.h>
#include <string.h>

static const char *hash_a =
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

static void test_reason_numbers_are_historical_and_append_only(void) {
    assert(OTA_POLICY_REASON_NONE == 0);
    assert(OTA_POLICY_REASON_INVALID_URL == 1);
    assert(OTA_POLICY_REASON_INVALID_HASH == 2);
    assert(OTA_POLICY_REASON_DOWNGRADE == 3);
    assert(OTA_POLICY_REASON_INVALID_VERSION == 4);
    assert(OTA_POLICY_REASON_INVALID_MODE == 5);
    assert(OTA_POLICY_REASON_HASH_MISMATCH == 6);
    assert(OTA_POLICY_REASON_HEALTH_TIMEOUT == 7);
    assert(OTA_POLICY_REASON_FATAL_DIAGNOSTIC == 8);
    assert(OTA_POLICY_REASON_EXIT_MAINTENANCE == 9);
    assert(OTA_POLICY_REASON_DOWNLOAD_FAILURE == 10);
    assert(OTA_POLICY_REASON_HEALTH_GATE == 11);
    assert(OTA_POLICY_REASON_TERMINAL_PERSIST_FAILURE == 12);
    assert(OTA_POLICY_REASON_SUCCESS == 13);
    assert(OTA_POLICY_REASON_SELECT_FAILURE == 14);
}

static void test_validation(void) {
    assert(strcmp(OPS_FIRMWARE_VERSION, "0.1.13") == 0);
    assert(!ota_policy_validate_upgrade(OPS_FIRMWARE_VERSION, "0.1.3"));
    assert(!ota_policy_validate_upgrade(OPS_FIRMWARE_VERSION, "0.1.4"));
    assert(ota_policy_validate_upgrade(OPS_FIRMWARE_VERSION, "0.1.14"));
    assert(ota_policy_validate_upgrade("0.1.2", OPS_FIRMWARE_VERSION));
    assert(!ota_policy_validate_upgrade(OPS_FIRMWARE_VERSION, "0.0.9"));
    assert(ota_policy_validate_url("https://updates.example.invalid/ops.bin"));
    assert(!ota_policy_validate_url("http://updates.example.invalid/ops.bin"));
    assert(!ota_policy_validate_url("https:///ops.bin"));
    assert(!ota_policy_validate_url("https://user:password@example.invalid/ops.bin"));
    assert(!ota_policy_validate_url("https://updates.example.invalid/ops bin"));
    assert(ota_policy_validate_sha256(hash_a));
    assert(!ota_policy_validate_sha256("abc"));
    assert(!ota_policy_validate_sha256(
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaag"));
    assert(ota_policy_validate_upgrade("1.2.3", "1.2.4"));
    assert(!ota_policy_validate_upgrade("1.2.3", "1.2.3"));
    assert(!ota_policy_validate_upgrade("1.2.3", "1.1.9"));
    assert(!ota_policy_validate_upgrade("v1.2.3", "1.2.4"));
}

static void test_maintenance_and_hash_policy(void) {
    ota_policy_t policy;
    ota_policy_init(&policy);
    assert(!ota_policy_wifi_allowed(&policy));
    assert(!ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                               "1.0.1", hash_a));
    assert(policy.reason == OTA_POLICY_REASON_INVALID_MODE);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_wifi_allowed(&policy));
    assert(!ota_policy_request(&policy, "http://example.invalid/x", "1.0.0",
                               "1.0.1", hash_a));
    assert(policy.reason == OTA_POLICY_REASON_INVALID_URL);
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    assert(!ota_policy_verify_hash(&policy,
                                   "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"));
    assert(policy.state == OTA_POLICY_FAILED);

    ota_policy_init(&policy);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    assert(ota_policy_verify_hash(&policy, hash_a));
}

static void test_health_requires_all_gates_and_soak(void) {
    ota_policy_t policy;
    ota_policy_init(&policy);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    assert(ota_policy_verify_hash(&policy, hash_a));
    assert(!ota_policy_tick(&policy, 60u * 1000u * 1000u));
    const ota_policy_health_gate_t gates[] = {
        OTA_POLICY_HEALTH_CONFIG_MIGRATED,
        OTA_POLICY_HEALTH_CONTROLLER_INIT,
        OTA_POLICY_HEALTH_UART_RECOVERED,
        OTA_POLICY_HEALTH_RADAR_READY,
        OTA_POLICY_HEALTH_BLE_HEALTHY,
        OTA_POLICY_HEALTH_WATCHDOG_HEALTHY,
        OTA_POLICY_HEALTH_NO_FATAL,
    };
    for (size_t i = 0u; i < sizeof(gates) / sizeof(gates[0]); ++i)
        assert(ota_policy_set_health_gate(&policy, gates[i], true, 100u));
    assert(policy.state == OTA_POLICY_PENDING_HEALTH);
    assert(!ota_policy_tick(&policy, 100u + OTA_POLICY_SOAK_US - 1u));
    assert(ota_policy_tick(&policy, 100u + OTA_POLICY_SOAK_US));
    assert(policy.state == OTA_POLICY_VALIDATED);
    assert((policy.health_gates & OTA_POLICY_HEALTH_SOAK_COMPLETE) != 0u);
}

static void test_fatal_exit_and_no_secret_reason(void) {
    ota_policy_t policy;
    ota_policy_init(&policy);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    ota_policy_record_fatal(&policy, "watchdog timeout");
    assert(policy.state == OTA_POLICY_ROLLBACK_REQUESTED);
    assert(policy.reason == OTA_POLICY_REASON_FATAL_DIAGNOSTIC);
    assert(strstr(ota_policy_reason_text(&policy), "password") == NULL);
    assert(!ota_policy_exit(&policy));
    assert(policy.state == OTA_POLICY_ROLLBACK_REQUESTED);
    assert(!ota_policy_wifi_allowed(&policy));
}

static void test_false_gate_and_deadline_are_typed_failures(void) {
    ota_policy_t policy;
    ota_policy_init(&policy);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    assert(ota_policy_verify_hash(&policy, hash_a));
    assert(ota_policy_set_health_gate(&policy, OTA_POLICY_HEALTH_BLE_HEALTHY,
                                      false, 100u));
    assert(policy.state == OTA_POLICY_ROLLBACK_REQUESTED);
    assert(policy.reason == OTA_POLICY_REASON_HEALTH_GATE);
    ota_policy_init(&policy);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    assert(ota_policy_verify_hash(&policy, hash_a));
    assert(ota_policy_set_health_gate(&policy, OTA_POLICY_HEALTH_CONFIG_MIGRATED,
                                      true, 100u));
    assert(ota_policy_tick(&policy, 100u + OTA_POLICY_HEALTH_TIMEOUT_US));
    assert(policy.reason == OTA_POLICY_REASON_HEALTH_TIMEOUT);
}

static void test_boot_health_uses_supplied_monotonic_start(void) {
    ota_policy_t policy;
    ota_policy_init(&policy);
    assert(ota_policy_enter(&policy));
    assert(ota_policy_request(&policy, "https://example.invalid/x", "1.0.0",
                              "1.0.1", hash_a));
    assert(ota_policy_begin_download(&policy));
    assert(ota_policy_verify_hash(&policy, hash_a));
    assert(ota_policy_tick(&policy, 1000u) == false);
    assert(policy.health_boot_started_us == 0u);
}

int main(void) {
    test_reason_numbers_are_historical_and_append_only();
    test_validation();
    test_maintenance_and_hash_policy();
    test_health_requires_all_gates_and_soak();
    test_fatal_exit_and_no_secret_reason();
    test_false_gate_and_deadline_are_typed_failures();
    test_boot_health_uses_supplied_monotonic_start();
    return 0;
}
