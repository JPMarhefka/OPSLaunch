/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_config.h"

#include <stdio.h>
#include <string.h>

enum {
    CONFIG_MIN_THRESHOLD = 10,
    CONFIG_MAX_THRESHOLD = 2000,
    CONFIG_MIN_MAGNITUDE = 1,
    CONFIG_MAX_MAGNITUDE = 2000,
    CONFIG_MAX_POWER = 7,
    CONFIG_WIRE_SIZE = 4 + 2 + 4 + 2 + 2 + 1 + 1 + 4,
};

static void put_u16(uint8_t *out, uint16_t value) {
    out[0] = (uint8_t)value;
    out[1] = (uint8_t)(value >> 8);
}

static void put_u32(uint8_t *out, uint32_t value) {
    put_u16(out, (uint16_t)value);
    put_u16(out + 2u, (uint16_t)(value >> 16));
}

static uint16_t get_u16(const uint8_t *in) {
    return (uint16_t)in[0] | (uint16_t)((uint16_t)in[1] << 8);
}

static uint32_t get_u32(const uint8_t *in) {
    return (uint32_t)get_u16(in) | ((uint32_t)get_u16(in + 2u) << 16);
}

static uint32_t crc32(const uint8_t *data, size_t length) {
    uint32_t crc = UINT32_C(0xffffffff);
    for (size_t i = 0u; i < length; ++i) {
        crc ^= data[i];
        for (unsigned bit = 0u; bit < 8u; ++bit)
            crc = (crc >> 1u) ^ (UINT32_C(0xedb88320) & (uint32_t)-(int)(crc & 1u));
    }
    return ~crc;
}

void launch_config_defaults(launch_config_t *config) {
    if (config == NULL)
        return;
    *config = (launch_config_t){
        .schema = LAUNCH_CONFIG_SCHEMA_VERSION,
        .revision = 1u,
        .trigger_threshold_tenths_mph = 500u,
        .trigger_magnitude = 100u,
        .fine_power_reduction = 0u,
    };
}

launch_config_status_t launch_config_validate(const launch_config_t *config) {
    if (config == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (config->schema == 0u || config->schema != LAUNCH_CONFIG_SCHEMA_VERSION ||
        config->revision == 0u)
        return LAUNCH_CONFIG_ERR_FORMAT;
    if (config->trigger_threshold_tenths_mph < CONFIG_MIN_THRESHOLD ||
        config->trigger_threshold_tenths_mph > CONFIG_MAX_THRESHOLD ||
        config->trigger_magnitude < CONFIG_MIN_MAGNITUDE ||
        config->trigger_magnitude > CONFIG_MAX_MAGNITUDE ||
        config->fine_power_reduction > CONFIG_MAX_POWER)
        return LAUNCH_CONFIG_ERR_RANGE;
    return LAUNCH_CONFIG_OK;
}

launch_config_status_t launch_config_encode(const launch_config_t *config,
                                            uint8_t *out,
                                            size_t capacity,
                                            size_t *out_size) {
    if (config == NULL || out == NULL || out_size == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (capacity < CONFIG_WIRE_SIZE)
        return LAUNCH_CONFIG_ERR_CAPACITY;
    launch_config_status_t status = launch_config_validate(config);
    if (status != LAUNCH_CONFIG_OK)
        return status;
    put_u32(out, LAUNCH_CONFIG_BLOB_MAGIC);
    put_u16(out + 4u, config->schema);
    put_u32(out + 6u, config->revision);
    put_u16(out + 10u, config->trigger_threshold_tenths_mph);
    put_u16(out + 12u, config->trigger_magnitude);
    out[14u] = config->fine_power_reduction;
    out[15u] = 0u;
    put_u32(out + 16u, crc32(out, 16u));
    *out_size = 20u;
    return LAUNCH_CONFIG_OK;
}

launch_config_status_t launch_config_decode(const uint8_t *blob,
                                            size_t blob_size,
                                            launch_config_t *config) {
    if (blob == NULL || config == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (blob_size != 20u || get_u32(blob) != LAUNCH_CONFIG_BLOB_MAGIC)
        return LAUNCH_CONFIG_ERR_FORMAT;
    if (get_u32(blob + 16u) != crc32(blob, 16u))
        return LAUNCH_CONFIG_ERR_CRC;
    launch_config_t decoded = {
        .schema = get_u16(blob + 4u),
        .revision = get_u32(blob + 6u),
        .trigger_threshold_tenths_mph = get_u16(blob + 10u),
        .trigger_magnitude = get_u16(blob + 12u),
        .fine_power_reduction = blob[14u],
    };
    launch_config_status_t status = launch_config_validate(&decoded);
    if (status != LAUNCH_CONFIG_OK)
        return status;
    *config = decoded;
    return LAUNCH_CONFIG_OK;
}

launch_config_status_t launch_config_owner_load(launch_config_owner_t *owner,
                                                const uint8_t *blob,
                                                size_t blob_size,
                                                bool legacy_baud_present,
                                                uint32_t legacy_baud) {
    if (owner == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    memset(owner, 0, sizeof(*owner));
    launch_config_status_t status = LAUNCH_CONFIG_ERR_FORMAT;
    if (blob != NULL && blob_size != 0u) {
        status = launch_config_decode(blob, blob_size, &owner->applied);
        if (status == LAUNCH_CONFIG_OK) {
            owner->diagnostic = LAUNCH_CONFIG_DIAG_NONE;
            return status;
        }
        owner->diagnostic = status == LAUNCH_CONFIG_ERR_CRC
                                ? LAUNCH_CONFIG_DIAG_CORRUPT_BLOB
                                : LAUNCH_CONFIG_DIAG_SCHEMA_MISMATCH;
    } else if (legacy_baud_present && legacy_baud == 2000000u) {
        launch_config_defaults(&owner->applied);
        owner->diagnostic = LAUNCH_CONFIG_DIAG_MIGRATED_BAUD;
        return LAUNCH_CONFIG_LOAD_MIGRATED;
    } else {
        launch_config_defaults(&owner->applied);
        owner->diagnostic = legacy_baud_present
                                ? LAUNCH_CONFIG_DIAG_LEGACY_UNSUPPORTED
                                : LAUNCH_CONFIG_DIAG_DEFAULTS;
        return LAUNCH_CONFIG_LOAD_DEFAULTED;
    }
    launch_config_defaults(&owner->applied);
    return LAUNCH_CONFIG_LOAD_DEFAULTED;
}

launch_config_status_t launch_config_stage(launch_config_owner_t *owner,
                                           const launch_config_patch_t *patch,
                                           uint32_t expected_revision) {
    if (owner == NULL || patch == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (expected_revision != owner->applied.revision || owner->pending_valid)
        return LAUNCH_CONFIG_ERR_CONFLICT;
    launch_config_t next = owner->applied;
    if (patch->trigger_threshold_tenths_mph)
        next.trigger_threshold_tenths_mph = patch->trigger_threshold_value;
    if (patch->trigger_magnitude)
        next.trigger_magnitude = patch->trigger_magnitude_value;
    if (patch->fine_power_reduction)
        next.fine_power_reduction = patch->fine_power_reduction_value;
    if (next.revision == UINT32_MAX)
        return LAUNCH_CONFIG_ERR_RANGE;
    next.revision++;
    launch_config_status_t status = launch_config_validate(&next);
    if (status != LAUNCH_CONFIG_OK)
        return status;
    owner->pending = next;
    owner->pending_valid = true;
    return LAUNCH_CONFIG_OK;
}

launch_config_status_t launch_config_apply_pending(launch_config_owner_t *owner,
                                                   bool runtime_applied,
                                                   launch_config_t *applied_copy) {
    if (owner == NULL || applied_copy == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    if (!owner->pending_valid)
        return LAUNCH_CONFIG_ERR_FORMAT;
    if (!runtime_applied) {
        owner->runtime_apply_failures++;
        owner->diagnostic = LAUNCH_CONFIG_DIAG_RUNTIME_APPLY_FAILED;
        return LAUNCH_CONFIG_ERR_RUNTIME;
    }
    owner->applied = owner->pending;
    owner->pending_valid = false;
    owner->diagnostic = LAUNCH_CONFIG_DIAG_NONE;
    *applied_copy = owner->applied;
    return LAUNCH_CONFIG_OK;
}

launch_config_status_t launch_config_build_commands(const launch_config_t *config,
                                                    uint8_t *out,
                                                    size_t capacity,
                                                    size_t *out_size) {
    if (config == NULL || out == NULL || out_size == NULL)
        return LAUNCH_CONFIG_ERR_ARGUMENT;
    launch_config_status_t status = launch_config_validate(config);
    if (status != LAUNCH_CONFIG_OK)
        return status;
    unsigned threshold_mph = config->trigger_threshold_tenths_mph / 10u;
    unsigned threshold_tenth = config->trigger_threshold_tenths_mph % 10u;
    int written;
    if (threshold_tenth == 0u) {
        written = snprintf((char *)out, capacity, "ST-%u\rR>%u\rSM%u\rP%u\r",
                           threshold_mph,
                           threshold_mph,
                           config->trigger_magnitude,
                           config->fine_power_reduction);
    } else {
        written = snprintf((char *)out, capacity, "ST-%u.%u\rR>%u.%u\rSM%u\rP%u\r",
                           threshold_mph,
                           threshold_tenth,
                           threshold_mph,
                           threshold_tenth,
                           config->trigger_magnitude,
                           config->fine_power_reduction);
    }
    if (written < 0 || (size_t)written >= capacity)
        return LAUNCH_CONFIG_ERR_CAPACITY;
    *out_size = (size_t)written;
    return LAUNCH_CONFIG_OK;
}
