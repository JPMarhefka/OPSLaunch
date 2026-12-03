/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_OTA_ADAPTER_H
#define OPSLAUNCH_OTA_ADAPTER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ota_policy.h"

typedef struct {
    char ssid[33];
    char passphrase[64];
} ota_adapter_credentials_t;

typedef struct {
    bool (*wifi_start)(void *context, const ota_adapter_credentials_t *credentials);
    bool (*download_to_pending)(void *context,
                                const ota_policy_t *policy,
                                char *actual_sha256,
                                size_t actual_capacity);
    bool (*select_pending)(void *context);
    void (*wifi_stop)(void *context);
    bool (*mark_valid)(void *context);
    void (*rollback_reboot)(void *context);
    bool (*persist_terminal)(void *context,
                            ota_policy_state_t state,
                            ota_policy_reason_t reason);
    void *context;
} ota_adapter_ops_t;

typedef struct {
    ota_policy_t policy;
    ota_adapter_ops_t ops;
    ota_adapter_credentials_t credentials;
    bool wifi_active;
    bool pending_selected;
    bool terminal_handled;
    bool mark_valid_called;
    bool terminal_persisted;
    bool terminal_persist_failed;
    bool health_supervision_complete;
} ota_adapter_t;

void ota_adapter_init(ota_adapter_t *adapter, const ota_adapter_ops_t *ops);
/* Stage encrypted/bonded credentials without starting Wi-Fi. */
bool ota_adapter_prepare_maintenance(ota_adapter_t *adapter,
                                     const ota_adapter_credentials_t *credentials);
/* Start Wi-Fi after the normal runtime owners have been stopped and released. */
bool ota_adapter_start_maintenance(ota_adapter_t *adapter);
bool ota_adapter_enter_maintenance(ota_adapter_t *adapter,
                                    const ota_adapter_credentials_t *credentials);
bool ota_adapter_start(ota_adapter_t *adapter,
                       const char *url,
                       const char *current_version,
                       const char *target_version,
                       const char *expected_sha256);
bool ota_adapter_set_health(ota_adapter_t *adapter,
                            ota_policy_health_gate_t gate,
                            bool healthy,
                            uint64_t now_us);
bool ota_adapter_tick(ota_adapter_t *adapter, uint64_t now_us);
bool ota_adapter_health_supervision_complete(const ota_adapter_t *adapter);
/* Begin the post-reboot pending-image health gate without starting Wi-Fi. */
bool ota_adapter_begin_boot_health(ota_adapter_t *adapter, bool pending_verify,
                                   uint64_t now_us);
bool ota_adapter_exit_maintenance(ota_adapter_t *adapter);
const ota_policy_t *ota_adapter_policy(const ota_adapter_t *adapter);

#ifdef ESP_PLATFORM
#include "esp_err.h"
ota_adapter_ops_t ota_adapter_esp_ops(void);
bool ota_adapter_esp_pending_verify(void);
#endif

#endif /* OPSLAUNCH_OTA_ADAPTER_H */
