/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_OTA_POLICY_H
#define OPSLAUNCH_OTA_POLICY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define OTA_POLICY_MAX_URL 256u
#define OTA_POLICY_MAX_VERSION 32u
#define OTA_POLICY_MAX_REASON 48u
#define OTA_POLICY_HEALTH_ALL 0xffu
#define OTA_POLICY_HEALTH_PRE_SOAK 0x7fu
#define OTA_POLICY_SOAK_US UINT64_C(60000000)
#define OTA_POLICY_HEALTH_TIMEOUT_US UINT64_C(300000000)

typedef enum {
    OTA_POLICY_NORMAL = 0,
    OTA_POLICY_MAINTENANCE,
} ota_policy_mode_t;

typedef enum {
    OTA_POLICY_IDLE = 0,
    OTA_POLICY_REQUESTED,
    OTA_POLICY_DOWNLOADING,
    OTA_POLICY_VERIFYING,
    OTA_POLICY_PENDING_HEALTH,
    OTA_POLICY_VALIDATED,
    OTA_POLICY_FAILED,
    OTA_POLICY_ROLLBACK_REQUESTED,
} ota_policy_state_t;

typedef enum {
    OTA_POLICY_REASON_NONE = 0,
    /* Values 1..12 are persisted/BLE history; never renumber them. */
    OTA_POLICY_REASON_INVALID_URL = 1,
    OTA_POLICY_REASON_INVALID_HASH = 2,
    OTA_POLICY_REASON_DOWNGRADE = 3,
    OTA_POLICY_REASON_INVALID_VERSION = 4,
    OTA_POLICY_REASON_INVALID_MODE = 5,
    OTA_POLICY_REASON_HASH_MISMATCH = 6,
    OTA_POLICY_REASON_HEALTH_TIMEOUT = 7,
    OTA_POLICY_REASON_FATAL_DIAGNOSTIC = 8,
    OTA_POLICY_REASON_EXIT_MAINTENANCE = 9,
    OTA_POLICY_REASON_DOWNLOAD_FAILURE = 10,
    OTA_POLICY_REASON_HEALTH_GATE = 11,
    OTA_POLICY_REASON_TERMINAL_PERSIST_FAILURE = 12,
    OTA_POLICY_REASON_SUCCESS = 13,
    OTA_POLICY_REASON_SELECT_FAILURE = 14,
} ota_policy_reason_t;

typedef enum {
    OTA_POLICY_HEALTH_CONFIG_MIGRATED = 1u << 0,
    OTA_POLICY_HEALTH_CONTROLLER_INIT = 1u << 1,
    OTA_POLICY_HEALTH_UART_RECOVERED = 1u << 2,
    OTA_POLICY_HEALTH_RADAR_READY = 1u << 3,
    OTA_POLICY_HEALTH_BLE_HEALTHY = 1u << 4,
    OTA_POLICY_HEALTH_WATCHDOG_HEALTHY = 1u << 5,
    OTA_POLICY_HEALTH_NO_FATAL = 1u << 6,
    OTA_POLICY_HEALTH_SOAK_COMPLETE = 1u << 7,
} ota_policy_health_gate_t;

typedef struct {
    ota_policy_mode_t mode;
    ota_policy_state_t state;
    ota_policy_reason_t reason;
    uint8_t health_gates;
    uint64_t health_started_us;
    uint64_t health_boot_started_us;
    char url[OTA_POLICY_MAX_URL + 1u];
    char target_version[OTA_POLICY_MAX_VERSION];
    char expected_sha256[65];
    char reason_text[OTA_POLICY_MAX_REASON];
} ota_policy_t;

void ota_policy_init(ota_policy_t *policy);
bool ota_policy_validate_url(const char *url);
bool ota_policy_validate_sha256(const char *sha256);
bool ota_policy_validate_upgrade(const char *current_version,
                                 const char *target_version);
bool ota_policy_enter(ota_policy_t *policy);
/* Returns false when an image is selected or under health verification and
   rollback is required before leaving maintenance. */
bool ota_policy_exit(ota_policy_t *policy);
bool ota_policy_request(ota_policy_t *policy,
                        const char *url,
                        const char *current_version,
                        const char *target_version,
                        const char *expected_sha256);
bool ota_policy_begin_download(ota_policy_t *policy);
bool ota_policy_verify_hash(ota_policy_t *policy, const char *actual_sha256);
bool ota_policy_set_health_gate(ota_policy_t *policy,
                                ota_policy_health_gate_t gate,
                                bool healthy,
                                uint64_t now_us);
void ota_policy_record_fatal(ota_policy_t *policy, const char *reason);
void ota_policy_record_failure(ota_policy_t *policy,
                               ota_policy_reason_t reason,
                               const char *reason_text);
bool ota_policy_tick(ota_policy_t *policy, uint64_t now_us);
bool ota_policy_wifi_allowed(const ota_policy_t *policy);
const char *ota_policy_reason_text(const ota_policy_t *policy);

#endif /* OPSLAUNCH_OTA_POLICY_H */
