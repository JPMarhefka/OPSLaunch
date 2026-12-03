/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "ops_controller_failure_record.h"
#include "ops_ble_codec.h"

static void test_exact_v1_layout(void) {
    uint8_t record[OPS_CONTROLLER_FAILURE_RECORD_SIZE];
    const uint8_t expected[] = {
        0x01u, 0x05u, 0x09u, 0x01u,
        0x44u, 0x33u, 0x22u, 0x11u,
        0x88u, 0x77u, 0x66u, 0x55u,
        0xccu, 0xbbu, 0xaau, 0x99u,
        0xe7u, 0x00u, 0x02u, 0x01u,
        0x04u, 0x03u, 0x06u, 0x05u,
    };
    assert(ops_controller_failure_record_encode(
        5u, 9u, true, UINT32_C(0x11223344), UINT32_C(0x55667788),
        UINT32_C(0x99aabbcc), 0x00e7u, 0x0102u, 0x0304u, 0x0506u,
        record));
    assert(memcmp(record, expected, sizeof(expected)) == 0);
}

static void test_unavailable_progress_is_zeroed_and_requires_failure(void) {
    uint8_t record[OPS_CONTROLLER_FAILURE_RECORD_SIZE];
    memset(record, 0xa5, sizeof(record));
    assert(ops_controller_failure_record_encode(
        2u, 3u, false, 7u, 8u, 9u, 0xffffu, 10u, 11u, 12u, record));
    assert(record[0] == 1u && record[1] == 2u && record[2] == 3u && record[3] == 0u);
    for (size_t index = 16u; index < sizeof(record); ++index)
        assert(record[index] == 0u);
    assert(!ops_controller_failure_record_encode(
        0u, 3u, false, 7u, 8u, 9u, 0u, 0u, 0u, 0u, record));
    assert(!ops_controller_failure_record_encode(
        2u, 3u, false, 7u, 8u, 9u, 0u, 0u, 0u, 0u, NULL));
}

static void test_status_packet_golden_includes_optional_record(void) {
    const uint8_t state[] = {3u};
    const uint8_t revision[] = {0x44u, 0x33u, 0x22u, 0x11u};
    const uint8_t pending[] = {0u, 0u, 0u, 0u};
    const uint8_t uptime[] = {1u, 0u, 0u, 0u, 0u, 0u, 0u, 0u};
    const uint8_t failure[] = {
        0x01u, 0x05u, 0x09u, 0x01u,
        0x44u, 0x33u, 0x22u, 0x11u,
        0x88u, 0x77u, 0x66u, 0x55u,
        0xccu, 0xbbu, 0xaau, 0x99u,
        0xe7u, 0x00u, 0x02u, 0x01u,
        0x04u, 0x03u, 0x06u, 0x05u,
    };
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(state), state},
        {2u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
        {3u, OPS_BLE_WIRE_U32, sizeof(pending), pending},
        {4u, OPS_BLE_WIRE_U64, sizeof(uptime), uptime},
        {5u, OPS_BLE_WIRE_BYTES, sizeof(failure), failure},
    };
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, UINT32_C(0x01020304),
                          fields, sizeof(fields) / sizeof(fields[0]), packet,
                          sizeof(packet), &packet_size) == OPS_BLE_OK);
    const uint8_t expected[] = {
        0x4fu, 0x50u, 0x01u, 0x00u, 0x02u, 0x00u,
        0x04u, 0x03u, 0x02u, 0x01u, 0x3du, 0x00u,
        0x01u, 0x01u, 0x01u, 0x00u, 0x03u,
        0x02u, 0x03u, 0x04u, 0x00u, 0x44u, 0x33u, 0x22u, 0x11u,
        0x03u, 0x03u, 0x04u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u,
        0x04u, 0x04u, 0x08u, 0x00u, 0x01u, 0x00u, 0x00u, 0x00u,
        0x00u, 0x00u, 0x00u, 0x00u,
        0x05u, 0x0du, 0x18u, 0x00u,
        0x01u, 0x05u, 0x09u, 0x01u,
        0x44u, 0x33u, 0x22u, 0x11u,
        0x88u, 0x77u, 0x66u, 0x55u,
        0xccu, 0xbbu, 0xaau, 0x99u,
        0xe7u, 0x00u, 0x02u, 0x01u,
        0x04u, 0x03u, 0x06u, 0x05u,
    };
    assert(packet_size == sizeof(expected));
    assert(memcmp(packet, expected, sizeof(expected)) == 0);
}

int main(void) {
    test_exact_v1_layout();
    test_unavailable_progress_is_zeroed_and_requires_failure();
    test_status_packet_golden_includes_optional_record();
    return 0;
}
