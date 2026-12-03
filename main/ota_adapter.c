/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ota_adapter.h"

#include <stdio.h>
#include <string.h>

static void cleanup(ota_adapter_t *adapter) {
    if (adapter->wifi_active && adapter->ops.wifi_stop != NULL)
        adapter->ops.wifi_stop(adapter->ops.context);
    adapter->wifi_active = false;
    memset(&adapter->credentials, 0, sizeof(adapter->credentials));
}

static bool persist_terminal_once(ota_adapter_t *adapter) {
    if (adapter == NULL)
        return false;
    if (adapter->terminal_persisted)
        return !adapter->terminal_persist_failed;
    adapter->terminal_persisted = true;
    if (adapter->ops.persist_terminal == NULL ||
        adapter->ops.persist_terminal(adapter->ops.context,
                                      adapter->policy.state,
                                      adapter->policy.reason))
        return true;
    adapter->terminal_persist_failed = true;
    ota_policy_record_failure(&adapter->policy,
                              OTA_POLICY_REASON_TERMINAL_PERSIST_FAILURE,
                              "terminal_persist_failed");
    return false;
}

static bool terminal_rollback(ota_adapter_t *adapter) {
    if (adapter == NULL || adapter->terminal_handled)
        return adapter != NULL && !adapter->terminal_persist_failed;
    adapter->terminal_handled = true;
    bool persisted = persist_terminal_once(adapter);
    if (adapter->ops.rollback_reboot != NULL)
        adapter->ops.rollback_reboot(adapter->ops.context);
    return persisted;
}

static bool terminal_failure(ota_adapter_t *adapter) {
    if (adapter == NULL)
        return false;
    (void)persist_terminal_once(adapter);
    cleanup(adapter);
    return false;
}

void ota_adapter_init(ota_adapter_t *adapter, const ota_adapter_ops_t *ops) {
    if (adapter == NULL)
        return;
    memset(adapter, 0, sizeof(*adapter));
    ota_policy_init(&adapter->policy);
    if (ops != NULL)
        adapter->ops = *ops;
}

bool ota_adapter_prepare_maintenance(ota_adapter_t *adapter,
                                     const ota_adapter_credentials_t *credentials) {
    if (adapter == NULL || credentials == NULL || adapter->ops.wifi_start == NULL ||
        !ota_policy_enter(&adapter->policy))
        return false;
    if (strlen(credentials->ssid) == 0u || strlen(credentials->ssid) > 32u ||
        strlen(credentials->passphrase) < 8u || strlen(credentials->passphrase) > 63u) {
        (void)ota_policy_exit(&adapter->policy);
        return false;
    }
    memcpy(&adapter->credentials, credentials, sizeof(adapter->credentials));
    return true;
}

bool ota_adapter_start_maintenance(ota_adapter_t *adapter) {
    if (adapter == NULL || adapter->policy.mode != OTA_POLICY_MAINTENANCE ||
        adapter->wifi_active || adapter->credentials.ssid[0] == '\0' ||
        adapter->credentials.passphrase[0] == '\0' || adapter->ops.wifi_start == NULL)
        return false;
    if (!adapter->ops.wifi_start(adapter->ops.context, &adapter->credentials)) {
        ota_policy_record_failure(&adapter->policy, OTA_POLICY_REASON_DOWNLOAD_FAILURE,
                                  "wifi_start_failed");
        return terminal_failure(adapter);
    }
    adapter->wifi_active = true;
    return true;
}

bool ota_adapter_enter_maintenance(ota_adapter_t *adapter,
                                    const ota_adapter_credentials_t *credentials) {
    if (!ota_adapter_prepare_maintenance(adapter, credentials))
        return false;
    if (!ota_adapter_start_maintenance(adapter)) {
        cleanup(adapter);
        (void)ota_policy_exit(&adapter->policy);
        return false;
    }
    return true;
}

bool ota_adapter_start(ota_adapter_t *adapter,
                       const char *url,
                       const char *current_version,
                       const char *target_version,
                       const char *expected_sha256) {
    if (adapter == NULL || !adapter->wifi_active ||
        adapter->ops.download_to_pending == NULL || adapter->ops.select_pending == NULL ||
        !ota_policy_request(&adapter->policy, url, current_version, target_version,
                            expected_sha256) ||
        !ota_policy_begin_download(&adapter->policy)) {
        if (adapter != NULL && adapter->policy.state == OTA_POLICY_FAILED)
            return terminal_failure(adapter);
        return false;
    }
    char actual_sha256[65] = {0};
    if (!adapter->ops.download_to_pending(adapter->ops.context, &adapter->policy,
                                          actual_sha256, sizeof(actual_sha256)) ||
        !ota_policy_verify_hash(&adapter->policy, actual_sha256)) {
        if (adapter->policy.state != OTA_POLICY_FAILED)
            ota_policy_record_failure(&adapter->policy,
                                      OTA_POLICY_REASON_DOWNLOAD_FAILURE,
                                      "download_failed");
        return terminal_failure(adapter);
    }
    if (!adapter->ops.select_pending(adapter->ops.context)) {
        ota_policy_record_failure(&adapter->policy,
                                  OTA_POLICY_REASON_SELECT_FAILURE,
                                  "select_pending_failed");
        return terminal_failure(adapter);
    }
    adapter->pending_selected = true;
    adapter->terminal_handled = false;
    adapter->terminal_persisted = false;
    adapter->terminal_persist_failed = false;
    adapter->health_supervision_complete = false;
    adapter->mark_valid_called = false;
    return true;
}

bool ota_adapter_set_health(ota_adapter_t *adapter,
                            ota_policy_health_gate_t gate,
                            bool healthy,
                            uint64_t now_us) {
    if (adapter == NULL)
        return false;
    if (adapter->health_supervision_complete)
        return true;
    if (!ota_policy_set_health_gate(&adapter->policy, gate, healthy, now_us)) {
        return false;
    }
    return ota_adapter_tick(adapter, now_us);
}

bool ota_adapter_tick(ota_adapter_t *adapter, uint64_t now_us) {
    if (adapter == NULL)
        return false;
    bool transitioned = ota_policy_tick(&adapter->policy, now_us);
    if (adapter->policy.state == OTA_POLICY_ROLLBACK_REQUESTED) {
        (void)terminal_rollback(adapter);
        return false;
    }
    if (transitioned && adapter->policy.state == OTA_POLICY_VALIDATED) {
        if (!adapter->mark_valid_called) {
            adapter->mark_valid_called = true;
            if (adapter->ops.mark_valid == NULL ||
                !adapter->ops.mark_valid(adapter->ops.context)) {
                ota_policy_record_fatal(&adapter->policy, "mark_valid_failed");
                (void)terminal_rollback(adapter);
                return false;
            }
        }
        adapter->policy.reason = OTA_POLICY_REASON_SUCCESS;
        (void)snprintf(adapter->policy.reason_text,
                       sizeof(adapter->policy.reason_text), "validated");
        if (!persist_terminal_once(adapter)) {
            /* The image was marked valid, but losing the terminal record must
               not permit an unobservable resume.  Roll back exactly once and
               keep the typed persistence failure in policy state. */
            cleanup(adapter);
            (void)terminal_rollback(adapter);
            return false;
        }
        cleanup(adapter);
        adapter->policy.mode = OTA_POLICY_NORMAL;
        adapter->policy.state = OTA_POLICY_IDLE;
        adapter->health_supervision_complete = true;
    }
    return true;
}

bool ota_adapter_health_supervision_complete(const ota_adapter_t *adapter) {
    return adapter != NULL && adapter->health_supervision_complete;
}

bool ota_adapter_begin_boot_health(ota_adapter_t *adapter, bool pending_verify,
                                   uint64_t now_us) {
    if (adapter == NULL || !pending_verify || now_us == 0u ||
        adapter->policy.mode != OTA_POLICY_NORMAL ||
        adapter->policy.state != OTA_POLICY_IDLE)
        return false;
    adapter->policy.mode = OTA_POLICY_MAINTENANCE;
    adapter->policy.state = OTA_POLICY_VERIFYING;
    adapter->policy.reason = OTA_POLICY_REASON_NONE;
    adapter->policy.health_gates = 0u;
    adapter->policy.health_started_us = 0u;
    adapter->policy.health_boot_started_us = now_us;
    adapter->pending_selected = true;
    adapter->terminal_handled = false;
    adapter->mark_valid_called = false;
    adapter->health_supervision_complete = false;
    return true;
}

bool ota_adapter_exit_maintenance(ota_adapter_t *adapter) {
    if (adapter == NULL || adapter->policy.mode != OTA_POLICY_MAINTENANCE)
        return false;
    bool ok = ota_policy_exit(&adapter->policy);
    if (adapter->policy.state == OTA_POLICY_ROLLBACK_REQUESTED) {
        cleanup(adapter);
        (void)terminal_rollback(adapter);
        return false;
    }
    cleanup(adapter);
    return ok;
}

const ota_policy_t *ota_adapter_policy(const ota_adapter_t *adapter) {
    return adapter == NULL ? NULL : &adapter->policy;
}
