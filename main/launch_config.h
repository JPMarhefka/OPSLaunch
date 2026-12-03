/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_LAUNCH_CONFIG_H
#define OPSLAUNCH_LAUNCH_CONFIG_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define LAUNCH_CONFIG_SCHEMA_VERSION 1u
#define LAUNCH_CONFIG_BLOB_MAGIC UINT32_C(0x4f504346)
#define LAUNCH_CONFIG_BLOB_MAX_SIZE 32u
#define LAUNCH_CONFIG_NAMESPACE "opslaunch"
#define LAUNCH_CONFIG_BLOB_KEY "config"
#define LAUNCH_CONFIG_LEGACY_BAUD_KEY "baud"

typedef enum {
    LAUNCH_CONFIG_OK = 0,
    LAUNCH_CONFIG_ERR_ARGUMENT,
    LAUNCH_CONFIG_ERR_RANGE,
    LAUNCH_CONFIG_ERR_FORMAT,
    LAUNCH_CONFIG_ERR_CRC,
    LAUNCH_CONFIG_ERR_CONFLICT,
    LAUNCH_CONFIG_ERR_RUNTIME,
    LAUNCH_CONFIG_ERR_CAPACITY,
    /* Non-error load outcomes are intentionally distinct from OK. */
    LAUNCH_CONFIG_LOAD_DEFAULTED,
    LAUNCH_CONFIG_LOAD_MIGRATED,
} launch_config_status_t;

typedef enum {
    LAUNCH_CONFIG_DIAG_NONE = 0,
    LAUNCH_CONFIG_DIAG_DEFAULTS,
    LAUNCH_CONFIG_DIAG_CORRUPT_BLOB,
    LAUNCH_CONFIG_DIAG_SCHEMA_MISMATCH,
    LAUNCH_CONFIG_DIAG_LEGACY_UNSUPPORTED,
    LAUNCH_CONFIG_DIAG_MIGRATED_BAUD,
    LAUNCH_CONFIG_DIAG_RUNTIME_APPLY_FAILED,
} launch_config_diagnostic_t;

typedef struct {
    uint16_t schema;
    uint32_t revision;
    uint16_t trigger_threshold_tenths_mph;
    uint16_t trigger_magnitude;
    uint8_t fine_power_reduction;
} launch_config_t;

typedef struct {
    bool trigger_threshold_tenths_mph;
    uint16_t trigger_threshold_value;
    bool trigger_magnitude;
    uint16_t trigger_magnitude_value;
    bool fine_power_reduction;
    uint8_t fine_power_reduction_value;
} launch_config_patch_t;

typedef struct {
    launch_config_t applied;
    launch_config_t pending;
    bool pending_valid;
    launch_config_diagnostic_t diagnostic;
    uint32_t runtime_apply_failures;
} launch_config_owner_t;

void launch_config_defaults(launch_config_t *config);
launch_config_status_t launch_config_validate(const launch_config_t *config);
launch_config_status_t launch_config_encode(const launch_config_t *config,
                                            uint8_t *out,
                                            size_t capacity,
                                            size_t *out_size);
launch_config_status_t launch_config_decode(const uint8_t *blob,
                                            size_t blob_size,
                                            launch_config_t *config);

launch_config_status_t launch_config_owner_load(launch_config_owner_t *owner,
                                                const uint8_t *blob,
                                                size_t blob_size,
                                                bool legacy_baud_present,
                                                uint32_t legacy_baud);
launch_config_status_t launch_config_stage(launch_config_owner_t *owner,
                                           const launch_config_patch_t *patch,
                                           uint32_t expected_revision);
/* Applying at a safe controller boundary is the only operation that advances
   the revision. The caller supplies the XMC result; false leaves pending set. */
launch_config_status_t launch_config_apply_pending(launch_config_owner_t *owner,
                                                   bool runtime_applied,
                                                   launch_config_t *applied_copy);

launch_config_status_t launch_config_build_commands(const launch_config_t *config,
                                                    uint8_t *out,
                                                    size_t capacity,
                                                    size_t *out_size);

#endif /* OPSLAUNCH_LAUNCH_CONFIG_H */
