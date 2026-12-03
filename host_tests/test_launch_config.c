/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_config.h"

#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

static void test_defaults_and_validation(void) {
    launch_config_t config;
    launch_config_defaults(&config);
    assert(config.schema == LAUNCH_CONFIG_SCHEMA_VERSION);
    assert(config.revision == 1u);
    assert(config.trigger_threshold_tenths_mph == 500u);
    assert(config.trigger_magnitude == 100u);
    assert(config.fine_power_reduction == 0u);
    assert(launch_config_validate(&config) == LAUNCH_CONFIG_OK);

    config.trigger_threshold_tenths_mph = 9u;
    assert(launch_config_validate(&config) == LAUNCH_CONFIG_ERR_RANGE);
    config.trigger_threshold_tenths_mph = 250u;
    config.fine_power_reduction = 8u;
    assert(launch_config_validate(&config) == LAUNCH_CONFIG_ERR_RANGE);
}

static void test_crc_corruption_defaults_with_diagnostic(void) {
    launch_config_owner_t owner;
    launch_config_t saved;
    uint8_t blob[LAUNCH_CONFIG_BLOB_MAX_SIZE];
    size_t blob_size = 0u;
    launch_config_defaults(&saved);
    assert(launch_config_encode(&saved, blob, sizeof(blob), &blob_size) == LAUNCH_CONFIG_OK);
    blob[blob_size - 1u] ^= 0x55u;

    assert(launch_config_owner_load(&owner, blob, blob_size, false, 0u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);
    assert(owner.diagnostic == LAUNCH_CONFIG_DIAG_CORRUPT_BLOB);
    assert(owner.applied.revision == 1u);
}

static void test_baud_migration_only_for_product_baud(void) {
    launch_config_owner_t owner;
    assert(launch_config_owner_load(&owner, NULL, 0u, true, 2000000u) ==
           LAUNCH_CONFIG_LOAD_MIGRATED);
    assert(owner.diagnostic == LAUNCH_CONFIG_DIAG_MIGRATED_BAUD);
    assert(owner.applied.revision == 1u);

    assert(launch_config_owner_load(&owner, NULL, 0u, true, 230400u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);
    assert(owner.diagnostic == LAUNCH_CONFIG_DIAG_LEGACY_UNSUPPORTED);
}

static void test_stage_expected_revision_and_deferred_apply(void) {
    launch_config_owner_t owner;
    launch_config_patch_t patch = {0};
    launch_config_t applied;
    launch_config_defaults(&applied);
    assert(launch_config_owner_load(&owner, NULL, 0u, false, 0u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);

    patch.trigger_threshold_tenths_mph = true;
    patch.trigger_threshold_value = 300u;
    assert(launch_config_stage(&owner, &patch, 1u) == LAUNCH_CONFIG_OK);
    assert(owner.pending_valid);
    assert(owner.applied.trigger_threshold_tenths_mph == 500u);
    assert(launch_config_stage(&owner, &patch, 1u) == LAUNCH_CONFIG_ERR_CONFLICT);

    assert(launch_config_apply_pending(&owner, true, &applied) == LAUNCH_CONFIG_OK);
    assert(!owner.pending_valid);
    assert(owner.applied.trigger_threshold_tenths_mph == 300u);
    assert(owner.applied.revision == 2u);
    assert(applied.revision == 2u);
}

static void test_runtime_failure_does_not_advance_revision(void) {
    launch_config_owner_t owner;
    launch_config_patch_t patch = {0};
    launch_config_t result;
    assert(launch_config_owner_load(&owner, NULL, 0u, false, 0u) ==
           LAUNCH_CONFIG_LOAD_DEFAULTED);
    patch.trigger_magnitude = true;
    patch.trigger_magnitude_value = 90u;
    assert(launch_config_stage(&owner, &patch, 1u) == LAUNCH_CONFIG_OK);
    assert(launch_config_apply_pending(&owner, false, &result) ==
           LAUNCH_CONFIG_ERR_RUNTIME);
    assert(owner.pending_valid);
    assert(owner.applied.revision == 1u);
    assert(owner.diagnostic == LAUNCH_CONFIG_DIAG_RUNTIME_APPLY_FAILED);
}

static void test_atomic_blob_round_trip_and_dynamic_commands(void) {
    launch_config_t config;
    uint8_t blob[LAUNCH_CONFIG_BLOB_MAX_SIZE];
    uint8_t decoded_blob[LAUNCH_CONFIG_BLOB_MAX_SIZE];
    size_t blob_size = 0u;
    size_t decoded_size = 0u;
    launch_config_defaults(&config);
    config.trigger_threshold_tenths_mph = 1234u;
    config.trigger_magnitude = 777u;
    config.fine_power_reduction = 7u;
    assert(launch_config_encode(&config, blob, sizeof(blob), &blob_size) == LAUNCH_CONFIG_OK);
    assert(launch_config_decode(blob, blob_size, &config) == LAUNCH_CONFIG_OK);
    assert(launch_config_encode(&config, decoded_blob, sizeof(decoded_blob), &decoded_size) ==
           LAUNCH_CONFIG_OK);
    assert(blob_size == decoded_size);
    assert(memcmp(blob, decoded_blob, blob_size) == 0);

    uint8_t command[32];
    size_t command_size = 0u;
    config.trigger_threshold_tenths_mph = 500u;
    assert(launch_config_build_commands(&config, command, sizeof(command), &command_size) ==
           LAUNCH_CONFIG_OK);
    assert(command_size == strlen("ST-50\rR>50\rSM777\rP7\r"));
    assert(memcmp(command, "ST-50\rR>50\rSM777\rP7\r", command_size) == 0);

    config.trigger_threshold_tenths_mph = 1234u;
    assert(launch_config_build_commands(&config, command, sizeof(command), &command_size) ==
           LAUNCH_CONFIG_OK);
    assert(command_size == strlen("ST-123.4\rR>123.4\rSM777\rP7\r"));
    assert(memcmp(command, "ST-123.4\rR>123.4\rSM777\rP7\r", command_size) == 0);

    config.trigger_threshold_tenths_mph = 1500u;
    config.trigger_magnitude = 500u;
    config.fine_power_reduction = 0u;
    assert(launch_config_build_commands(&config, command, sizeof(command), &command_size) ==
           LAUNCH_CONFIG_OK);
    assert(command_size == strlen("ST-150\rR>150\rSM500\rP0\r"));
    assert(memcmp(command, "ST-150\rR>150\rSM500\rP0\r", command_size) == 0);
}

int main(void) {
    test_defaults_and_validation();
    test_crc_corruption_defaults_with_diagnostic();
    test_baud_migration_only_for_product_baud();
    test_stage_expected_revision_and_deferred_apply();
    test_runtime_failure_does_not_advance_revision();
    test_atomic_blob_round_trip_and_dynamic_commands();
    return 0;
}
