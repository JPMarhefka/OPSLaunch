/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "device_info.h"
#include "firmware_version.h"

#include <string.h>

static bool device_name_utf8_valid(const uint8_t *data, size_t length) {
    size_t index = 0u;
    while (index < length) {
        uint8_t byte = data[index++];
        unsigned continuation = 0u;
        uint32_t codepoint;
        if (byte <= 0x7fu) continue;
        if (byte >= 0xc2u && byte <= 0xdfu) { continuation = 1u; codepoint = byte & 0x1fu; }
        else if (byte >= 0xe0u && byte <= 0xefu) { continuation = 2u; codepoint = byte & 0x0fu; }
        else if (byte >= 0xf0u && byte <= 0xf4u) { continuation = 3u; codepoint = byte & 0x07u; }
        else return false;
        if (index + continuation > length) return false;
        for (unsigned offset = 0u; offset < continuation; ++offset) {
            uint8_t next = data[index++];
            if ((next & 0xc0u) != 0x80u) return false;
            codepoint = (codepoint << 6u) | (next & 0x3fu);
        }
        if ((continuation == 1u && codepoint < 0x80u) ||
            (continuation == 2u && codepoint < 0x800u) ||
            (continuation == 3u && codepoint < 0x10000u) ||
            codepoint > 0x10ffffu || (codepoint >= 0xd800u && codepoint <= 0xdfffu))
            return false;
    }
    return true;
}

bool ops_device_info_stable_id_is_valid(
    const uint8_t stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE]) {
    bool all_zero = true;
    bool all_ff = true;
    if (stable_id == NULL || (stable_id[0] & 0x01u) != 0u)
        return false;
    for (size_t index = 0u; index < OPS_DEVICE_INFO_STABLE_ID_SIZE; ++index) {
        all_zero = all_zero && stable_id[index] == 0u;
        all_ff = all_ff && stable_id[index] == 0xffu;
    }
    return !all_zero && !all_ff;
}

bool ops_device_name_is_valid(const uint8_t *name, size_t length) {
    if (name == NULL || length == 0u || length > OPS_DEVICE_NAME_MAX_BYTES ||
        !device_name_utf8_valid(name, length))
        return false;
    if (name[0] == ' ' || name[length - 1u] == ' ' ||
        name[0] == '\t' || name[length - 1u] == '\t' ||
        name[0] == '\r' || name[length - 1u] == '\r' ||
        name[0] == '\n' || name[length - 1u] == '\n')
        return false;
    for (size_t index = 0u; index < length; ++index) {
        if (name[index] <= 0x1fu || name[index] == 0x7fu)
            return false;
    }
    return true;
}

ops_ble_status_t ops_device_info_encode(
                                        const uint8_t stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE],
                                        const char *xmc_firmware,
                                        uint8_t *out, size_t capacity,
                                        size_t *out_size) {
    return ops_device_info_encode_named(stable_id, xmc_firmware, NULL, 0u,
                                        false, out, capacity, out_size);
}

ops_ble_status_t ops_device_info_encode_named(
                                        const uint8_t stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE],
                                        const char *xmc_firmware,
                                        const uint8_t *device_name,
                                        size_t device_name_length,
                                        bool has_custom_name,
                                        uint8_t *out, size_t capacity,
                                        size_t *out_size) {
    static const uint8_t model[] = "OPSLaunch-ESP32";
    static const uint8_t firmware[] = OPS_FIRMWARE_VERSION;
    static const uint8_t protocol[] = "OP/1.0";
    uint8_t capabilities[] = {0x7fu, 0u, 0u, 0u};
#ifdef OPS_DEVICE_IQ_PROCESSOR
    capabilities[0] |= 0x80u;
#endif
    ops_ble_field_t fields[8];
    size_t field_count = 5u;

    if (!ops_device_info_stable_id_is_valid(stable_id) || out == NULL || out_size == NULL)
        return OPS_BLE_ERR_ARGUMENT;

    fields[0] = (ops_ble_field_t){1u, OPS_BLE_WIRE_UTF8,
                                  sizeof(model) - 1u, model};
    fields[1] = (ops_ble_field_t){2u, OPS_BLE_WIRE_UTF8,
                                  sizeof(firmware) - 1u, firmware};
    fields[2] = (ops_ble_field_t){3u, OPS_BLE_WIRE_UTF8,
                                  sizeof(protocol) - 1u, protocol};
    fields[3] = (ops_ble_field_t){4u, OPS_BLE_WIRE_U32,
                                  sizeof(capabilities), capabilities};
    fields[4] = (ops_ble_field_t){5u, OPS_BLE_WIRE_BYTES,
                                  OPS_DEVICE_INFO_STABLE_ID_SIZE, stable_id};
    if (xmc_firmware != NULL && xmc_firmware[0] != '\0') {
        size_t length = strlen(xmc_firmware);
        if (length > UINT16_MAX)
            return OPS_BLE_ERR_LENGTH;
        fields[field_count++] = (ops_ble_field_t){6u, OPS_BLE_WIRE_UTF8,
                                                  (uint16_t)length,
                                                  (const uint8_t *)xmc_firmware};
    }
    if (device_name != NULL || device_name_length != 0u) {
        if (!ops_device_name_is_valid(device_name, device_name_length))
            return OPS_BLE_ERR_RANGE;
        uint8_t custom = has_custom_name ? 1u : 0u;
        fields[field_count++] = (ops_ble_field_t){7u, OPS_BLE_WIRE_UTF8,
                                                  (uint16_t)device_name_length,
                                                  device_name};
        fields[field_count++] = (ops_ble_field_t){8u, OPS_BLE_WIRE_BOOL,
                                                  sizeof(custom), &custom};
        capabilities[1] |= 0x01u; /* capability bit 0x100 */
    }
    return ops_ble_encode(OPS_BLE_MSG_DEVICE_INFO, 0u, 0u,
                          fields, field_count, out, capacity, out_size);
}
