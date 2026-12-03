/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

#include "device_info.h"
#include "firmware_version.h"
#include "ops_ble_codec.h"

static const uint8_t DEVICE_ID_A[OPS_DEVICE_INFO_STABLE_ID_SIZE] =
    {0x24u, 0x6fu, 0x28u, 0x12u, 0x34u, 0x56u};
static const uint8_t DEVICE_ID_B[OPS_DEVICE_INFO_STABLE_ID_SIZE] =
    {0x24u, 0x6fu, 0x28u, 0x65u, 0x43u, 0x21u};

static void assert_common_fields(const ops_ble_message_view_t *view,
                                 const uint8_t expected_id[OPS_DEVICE_INFO_STABLE_ID_SIZE]) {
    static const uint8_t model[] = "OPSLaunch-ESP32";
    static const uint8_t firmware[] = OPS_FIRMWARE_VERSION;
    static const uint8_t protocol[] = "OP/1.0";
#ifdef OPS_DEVICE_IQ_PROCESSOR
    static const uint8_t capabilities[] = {0xffu, 0u, 0u, 0u};
#else
    static const uint8_t capabilities[] = {0x7fu, 0u, 0u, 0u};
#endif
    assert(strcmp(OPS_FIRMWARE_VERSION, "0.1.13") == 0);
    ops_ble_tlv_view_t field;

    assert(view->flags == 0u);
    assert(view->sequence == 0u);
    assert(ops_ble_find_tlv(view, 1u, &field) == OPS_BLE_OK);
    assert(field.wire_type == OPS_BLE_WIRE_UTF8);
    assert(field.length == sizeof(model) - 1u);
    assert(memcmp(field.value, model, field.length) == 0);
    assert(ops_ble_find_tlv(view, 2u, &field) == OPS_BLE_OK);
    assert(field.wire_type == OPS_BLE_WIRE_UTF8);
    assert(field.length == sizeof(firmware) - 1u);
    assert(memcmp(field.value, firmware, field.length) == 0);
    assert(ops_ble_find_tlv(view, 3u, &field) == OPS_BLE_OK);
    assert(field.wire_type == OPS_BLE_WIRE_UTF8);
    assert(field.length == sizeof(protocol) - 1u);
    assert(memcmp(field.value, protocol, field.length) == 0);
    assert(ops_ble_find_tlv(view, 4u, &field) == OPS_BLE_OK);
    assert(field.wire_type == OPS_BLE_WIRE_U32);
    assert(field.length == sizeof(capabilities));
    assert(memcmp(field.value, capabilities, field.length) == 0);
    assert(ops_ble_find_tlv(view, 5u, &field) == OPS_BLE_OK);
    assert(field.wire_type == OPS_BLE_WIRE_BYTES);
    assert(field.length == OPS_DEVICE_INFO_STABLE_ID_SIZE);
    assert(memcmp(field.value, expected_id, field.length) == 0);
}

static void decode_and_assert(const uint8_t *packet, size_t packet_size,
                              const uint8_t expected_id[OPS_DEVICE_INFO_STABLE_ID_SIZE]) {
    ops_ble_message_view_t view;
    assert(ops_ble_decode(packet, packet_size, &view) == OPS_BLE_OK);
    assert(view.message_type == OPS_BLE_MSG_DEVICE_INFO);
    assert_common_fields(&view, expected_id);
}

static void test_device_info_omits_xmc_without_version(void) {
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    ops_ble_tlv_view_t field;
    ops_ble_message_view_t view;
    assert(ops_device_info_encode(DEVICE_ID_A, NULL, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_OK);
    decode_and_assert(packet, packet_size, DEVICE_ID_A);
    assert(ops_ble_decode(packet, packet_size, &view) == OPS_BLE_OK);
    assert(ops_ble_find_tlv(&view, 6u, &field) != OPS_BLE_OK);
}

static void test_device_info_omits_xmc_for_empty_version(void) {
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    ops_ble_message_view_t view;
    assert(ops_device_info_encode(DEVICE_ID_A, "", packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &view) == OPS_BLE_OK);
    assert_common_fields(&view, DEVICE_ID_A);
    assert(ops_ble_find_tlv(&view, 6u, &(ops_ble_tlv_view_t){0}) != OPS_BLE_OK);
}

static void test_device_info_includes_exact_xmc_utf8_version(void) {
    static const char expected[] = "1.3.2";
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    ops_ble_message_view_t view;
    ops_ble_tlv_view_t field;
    assert(ops_device_info_encode(DEVICE_ID_A, expected, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_OK);
    const char *fixture_path = getenv("OPS_DEVICE_INFO_FIXTURE_OUTPUT");
    if (fixture_path != NULL) {
        FILE *fixture = fopen(fixture_path, "wb");
        assert(fixture != NULL);
        assert(fwrite(packet, 1u, packet_size, fixture) == packet_size);
        assert(fclose(fixture) == 0);
    }
    assert(ops_ble_decode(packet, packet_size, &view) == OPS_BLE_OK);
    assert_common_fields(&view, DEVICE_ID_A);
    assert(ops_ble_find_tlv(&view, 6u, &field) == OPS_BLE_OK);
    assert(field.wire_type == OPS_BLE_WIRE_UTF8);
    assert(field.length == sizeof(expected) - 1u);
    assert(memcmp(field.value, expected, field.length) == 0);
}

static void test_device_info_identity_is_exact_distinct_and_repeated(void) {
    uint8_t first[OPS_BLE_MAX_MESSAGE];
    uint8_t second[OPS_BLE_MAX_MESSAGE];
    uint8_t third[OPS_BLE_MAX_MESSAGE];
    size_t first_size = 0u;
    size_t second_size = 0u;
    size_t third_size = 0u;
    ops_ble_message_view_t first_view;
    ops_ble_message_view_t second_view;
    ops_ble_message_view_t third_view;
    ops_ble_tlv_view_t field;
    assert(ops_device_info_encode(DEVICE_ID_A, NULL, first, sizeof(first),
                                  &first_size) == OPS_BLE_OK);
    assert(ops_device_info_encode(DEVICE_ID_B, NULL, second, sizeof(second),
                                  &second_size) == OPS_BLE_OK);
    assert(ops_device_info_encode(DEVICE_ID_A, "1.3.2", third, sizeof(third),
                                  &third_size) == OPS_BLE_OK);
    assert(ops_ble_decode(first, first_size, &first_view) == OPS_BLE_OK);
    assert(ops_ble_decode(second, second_size, &second_view) == OPS_BLE_OK);
    assert(ops_ble_decode(third, third_size, &third_view) == OPS_BLE_OK);
    assert_common_fields(&first_view, DEVICE_ID_A);
    assert_common_fields(&second_view, DEVICE_ID_B);
    assert_common_fields(&third_view, DEVICE_ID_A);
    assert(ops_ble_find_tlv(&first_view, 5u, &field) == OPS_BLE_OK);
    uint8_t first_identity[OPS_DEVICE_INFO_STABLE_ID_SIZE];
    memcpy(first_identity, field.value, sizeof(first_identity));
    assert(ops_ble_find_tlv(&third_view, 5u, &field) == OPS_BLE_OK);
    assert(memcmp(first_identity, field.value, sizeof(first_identity)) == 0);
}

static void test_device_info_rejects_invalid_identity(void) {
    static const uint8_t zero[OPS_DEVICE_INFO_STABLE_ID_SIZE] = {0};
    static const uint8_t ff[OPS_DEVICE_INFO_STABLE_ID_SIZE] =
        {0xffu, 0xffu, 0xffu, 0xffu, 0xffu, 0xffu};
    static const uint8_t multicast[OPS_DEVICE_INFO_STABLE_ID_SIZE] =
        {0x25u, 0x6fu, 0x28u, 0x12u, 0x34u, 0x56u};
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 91u;
    assert(ops_device_info_encode(NULL, NULL, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_ERR_ARGUMENT);
    assert(ops_device_info_encode(zero, NULL, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_ERR_ARGUMENT);
    assert(ops_device_info_encode(ff, NULL, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_ERR_ARGUMENT);
    assert(ops_device_info_encode(multicast, NULL, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_ERR_ARGUMENT);
    assert(packet_size == 91u);
}

static void test_device_info_rejects_capacity_and_oversized_xmc(void) {
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    char *oversized = (char *)malloc(UINT16_MAX + 2u);
    assert(oversized != NULL);
    memset(oversized, 'x', UINT16_MAX + 1u);
    oversized[UINT16_MAX + 1u] = '\0';
    assert(ops_device_info_encode(DEVICE_ID_A, NULL, packet,
                                  OPS_BLE_HEADER_SIZE - 1u,
                                  &packet_size) == OPS_BLE_ERR_CAPACITY);
    assert(ops_device_info_encode(DEVICE_ID_A, oversized, packet, sizeof(packet),
                                  &packet_size) == OPS_BLE_ERR_LENGTH);
    free(oversized);
}

static void test_device_info_named_metadata_and_boundaries(void) {
    static const uint8_t name[] = "Garage";
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    ops_ble_message_view_t view;
    ops_ble_tlv_view_t field;
    assert(ops_device_info_encode_named(DEVICE_ID_A, NULL, name, sizeof(name) - 1u,
                                        true, packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_decode(packet, packet_size, &view) == OPS_BLE_OK);
    assert(ops_ble_validate_schema(&view) == OPS_BLE_OK);
    assert(ops_ble_find_tlv(&view, 7u, &field) == OPS_BLE_OK);
    assert(field.length == sizeof(name) - 1u && memcmp(field.value, name, field.length) == 0);
    assert(ops_ble_find_tlv(&view, 8u, &field) == OPS_BLE_OK && field.value[0] == 1u);
    static const uint8_t leading[] = " bad";
    static const uint8_t control[] = {'b', 1u};
    static const uint8_t overlong[] = "1234567890123456789012345";
    assert(!ops_device_name_is_valid(leading, sizeof(leading) - 1u));
    assert(!ops_device_name_is_valid(control, sizeof(control)));
    assert(!ops_device_name_is_valid(overlong, sizeof(overlong) - 1u));
    assert(ops_device_name_is_valid((const uint8_t *)"éééééééééééé", 24u));
}

int main(void) {
    test_device_info_omits_xmc_without_version();
    test_device_info_omits_xmc_for_empty_version();
    test_device_info_includes_exact_xmc_utf8_version();
    test_device_info_identity_is_exact_distinct_and_repeated();
    test_device_info_rejects_invalid_identity();
    test_device_info_rejects_capacity_and_oversized_xmc();
    test_device_info_named_metadata_and_boundaries();
    return 0;
}
