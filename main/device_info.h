/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_DEVICE_INFO_H
#define OPSLAUNCH_DEVICE_INFO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops_ble_codec.h"

#define OPS_DEVICE_INFO_STABLE_ID_SIZE 6u
#define OPS_DEVICE_NAME_MAX_BYTES 24u

bool ops_device_info_stable_id_is_valid(
    const uint8_t stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE]);

/* Encode the stable DeviceInfo fields and, when non-empty, optional tag 6. */
ops_ble_status_t ops_device_info_encode(
                                        const uint8_t stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE],
                                        const char *xmc_firmware,
                                        uint8_t *out, size_t capacity,
                                        size_t *out_size);

/* Encode optional persisted naming metadata while retaining the legacy
   wrapper above for callers that do not have a name yet. */
ops_ble_status_t ops_device_info_encode_named(
                                        const uint8_t stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE],
                                        const char *xmc_firmware,
                                        const uint8_t *device_name,
                                        size_t device_name_length,
                                        bool has_custom_name,
                                        uint8_t *out, size_t capacity,
                                        size_t *out_size);

bool ops_device_name_is_valid(const uint8_t *name, size_t length);

#endif
