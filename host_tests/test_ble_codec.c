/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_ble_codec.h"

#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void test_status_golden_is_canonical_little_endian(void) {
    static const uint8_t state[] = {2u};
    static const uint8_t revision[] = {7u, 0u, 0u, 0u};
    static const uint8_t uptime[] = {0x88u, 0x77u, 0x66u, 0x55u,
                                     0x44u, 0x33u, 0x22u, 0x11u};
    static const ops_ble_field_t fields[] = {
        {2u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
        {3u, OPS_BLE_WIRE_U64, sizeof(uptime), uptime},
        {1u, OPS_BLE_WIRE_U8, sizeof(state), state},
    };
    static const uint8_t expected[] = {
        'O', 'P', 1u, 0u, OPS_BLE_MSG_STATUS, 0u,
        0x2au, 0u, 0u, 0u, 0x19u, 0u,
        1u, OPS_BLE_WIRE_U8, 1u, 0u, 2u,
        2u, OPS_BLE_WIRE_U32, 4u, 0u, 7u, 0u, 0u, 0u,
        3u, OPS_BLE_WIRE_U64, 8u, 0u,
        0x88u, 0x77u, 0x66u, 0x55u, 0x44u, 0x33u, 0x22u, 0x11u,
    };
    uint8_t encoded[OPS_BLE_MAX_MESSAGE];
    size_t encoded_size = 0u;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 42u,
                          fields, sizeof(fields) / sizeof(fields[0]),
                          encoded, sizeof(encoded), &encoded_size) == OPS_BLE_OK);
    assert(encoded_size == sizeof(expected));
    assert(memcmp(encoded, expected, sizeof(expected)) == 0);
}

static void test_decoder_rejects_bad_fields_and_required_unknown(void) {
    static const uint8_t optional[] = {0x42u};
    static const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, optional},
    };
    uint8_t encoded[OPS_BLE_MAX_MESSAGE];
    size_t encoded_size = 0u;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 1u, fields, 1u,
                          encoded, sizeof(encoded), &encoded_size) == OPS_BLE_OK);
    ops_ble_message_view_t view;
    assert(ops_ble_decode(encoded, encoded_size, &view) == OPS_BLE_OK);
    encoded[2] = 2u;
    assert(ops_ble_decode(encoded, encoded_size, &view) == OPS_BLE_ERR_VERSION);
    encoded[2] = 1u;
    encoded[10] = 0xffu;
    encoded[11] = 0x03u;
    assert(ops_ble_decode(encoded, encoded_size, &view) == OPS_BLE_ERR_LENGTH);

    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 1u, fields, 1u,
                          encoded, sizeof(encoded), &encoded_size) == OPS_BLE_OK);
    encoded[12] = 0x80u;
    assert(ops_ble_decode(encoded, encoded_size, &view) == OPS_BLE_ERR_REQUIRED_TAG);
}

static void test_decoder_rejects_duplicate_nonfinite_and_invalid_utf8(void) {
    static const uint8_t a[] = {1u};
    static const uint8_t b[] = {2u};
    static const ops_ble_field_t duplicate[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, a}, {1u, OPS_BLE_WIRE_U8, 1u, b},
    };
    uint8_t encoded[OPS_BLE_MAX_MESSAGE];
    size_t encoded_size = 0u;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 1u, duplicate, 2u,
                          encoded, sizeof(encoded), &encoded_size) == OPS_BLE_ERR_DUPLICATE);

    uint64_t nan_bits = UINT64_C(0x7ff8000000000001);
    ops_ble_field_t number = {1u, OPS_BLE_WIRE_F64, sizeof(nan_bits),
                              (const uint8_t *)&nan_bits};
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 1u, &number, 1u,
                          encoded, sizeof(encoded), &encoded_size) == OPS_BLE_ERR_NONFINITE);

    static const uint8_t bad_utf8[] = {0xc0u, 0x80u};
    ops_ble_field_t string = {1u, OPS_BLE_WIRE_UTF8, sizeof(bad_utf8), bad_utf8};
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 1u, &string, 1u,
                          encoded, sizeof(encoded), &encoded_size) == OPS_BLE_ERR_UTF8);
}

static void test_repeated_metrics_are_canonical_by_metric_id(void) {
    static const uint8_t first[] = {2u, 0u, 0u, 0u};
    static const uint8_t second[] = {1u, 0u, 0u, 0u};
    static const ops_ble_field_t fields[] = {
        {0x20u, OPS_BLE_WIRE_U32, sizeof(first), first},
        {0x20u, OPS_BLE_WIRE_U32, sizeof(second), second},
    };
    uint8_t encoded[OPS_BLE_MAX_MESSAGE];
    size_t encoded_size = 0u;
    ops_ble_message_view_t view;
    assert(ops_ble_encode(OPS_BLE_MSG_SHOT_RESULT, 0u, 3u,
                          fields, 2u, encoded, sizeof(encoded), &encoded_size) ==
           OPS_BLE_ERR_ORDER);
    assert(ops_ble_encode(OPS_BLE_MSG_SHOT_RESULT, 0u, 3u,
                          fields + 1u, 1u, encoded, sizeof(encoded), &encoded_size) ==
           OPS_BLE_OK);
    /* A valid packet with two repeated metric TLVs, but descending IDs. */
    encoded[12] = 0x20u;
    encoded[13] = OPS_BLE_WIRE_U32;
    encoded[14] = 4u;
    encoded[15] = 0u;
    memcpy(encoded + 16u, first, sizeof(first));
    encoded[20] = 0x20u;
    encoded[21] = OPS_BLE_WIRE_U32;
    encoded[22] = 4u;
    encoded[23] = 0u;
    memcpy(encoded + 24u, second, sizeof(second));
    encoded[10] = 16u;
    encoded[11] = 0u;
    assert(ops_ble_decode(encoded, 28u, &view) == OPS_BLE_ERR_ORDER);
}

static void test_fragment_reassembly_duplicate_and_conflict(void) {
    ops_ble_reassembler_t reassembler;
    uint8_t frame[32];
    uint8_t output[OPS_BLE_MAX_MESSAGE];
    size_t frame_size = 0u;
    size_t output_size = 0u;
    bool complete = false;
    static const uint8_t first[] = {0xa5u, 1u, 9u, 0u, 6u, 0u, 0u, 0u,
                                    'a', 'b', 'c'};
    static const uint8_t second[] = {0xa5u, 2u, 9u, 0u, 6u, 0u, 3u, 0u,
                                     'd', 'e', 'f'};
    ops_ble_reassembler_init(&reassembler);
    assert(ops_ble_reassembler_feed(&reassembler, first, sizeof(first), 100u,
                                    output, sizeof(output), &output_size, &complete) == OPS_BLE_OK);
    assert(!complete);
    assert(ops_ble_reassembler_feed(&reassembler, first, sizeof(first), 101u,
                                    output, sizeof(output), &output_size, &complete) == OPS_BLE_OK);
    assert(ops_ble_reassembler_feed(&reassembler, second, sizeof(second), 102u,
                                    output, sizeof(output), &output_size, &complete) == OPS_BLE_OK);
    assert(complete && output_size == 6u && memcmp(output, "abcdef", 6u) == 0);

    ops_ble_reassembler_init(&reassembler);
    assert(ops_ble_reassembler_feed(&reassembler, first, sizeof(first), 100u,
                                    output, sizeof(output), &output_size, &complete) == OPS_BLE_OK);
    uint8_t conflict[sizeof(first)];
    memcpy(conflict, first, sizeof(first));
    conflict[8] = 'z';
    assert(ops_ble_reassembler_feed(&reassembler, conflict, sizeof(conflict), 101u,
                                    output, sizeof(output), &output_size, &complete) ==
           OPS_BLE_ERR_OVERLAP);

    assert(ops_ble_fragment_encode(1u, 9u, 6u, 0u, (const uint8_t *)"abc", 3u,
                                   frame, sizeof(frame), &frame_size) == OPS_BLE_OK);
    assert(frame_size == 11u);
}

static void test_schema_validation_requires_typed_object_fields(void) {
    uint8_t state[] = {2u};
    static const uint8_t revision[] = {1u, 0u, 0u, 0u};
    static const uint8_t uptime[] = {0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(state), state},
        {2u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
        {3u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
        {4u, OPS_BLE_WIRE_U64, sizeof(uptime), uptime},
    };
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    ops_ble_message_view_t view;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 4u,
                          fields, sizeof(fields) / sizeof(fields[0]),
                          packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(packet, packet_size) == OPS_BLE_OK);
    /* State 4 is the truthful preboot Preparing override.  It is a
       transport-level state, not the live controller READY state, and must
       remain valid for clients that understand the startup gate. */
    state[0] = 4u;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 4u,
                          fields, sizeof(fields) / sizeof(fields[0]),
                          packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(packet, packet_size) == OPS_BLE_OK);
    state[0] = 2u;
    packet[12] = 0x80u;
    assert(ops_ble_decode(packet, packet_size, &view) == OPS_BLE_ERR_REQUIRED_TAG);
    packet[12] = 1u;
    packet[10] = 5u;
    packet[11] = 0u;
    assert(ops_ble_validate_schema_data(packet, 17u) == OPS_BLE_ERR_REQUIRED_TAG);
}

static void test_encoder_rejects_required_unknown_tag(void) {
    static const uint8_t value[] = {1u};
    const ops_ble_field_t field = {0x80u, OPS_BLE_WIRE_U8, sizeof(value), value};
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    assert(ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, 5u, &field, 1u,
                          packet, sizeof(packet), &packet_size) ==
           OPS_BLE_ERR_REQUIRED_TAG);
}

static void test_shared_invalid_fixture_is_rejected(void) {
    FILE *fixture = fopen("testdata/ble/v1-invalid-required-tag.hex", "r");
    assert(fixture != NULL);
    char hex[OPS_BLE_MAX_MESSAGE * 2u + 1u] = {0};
    assert(fscanf(fixture, "%768s", hex) == 1);
    fclose(fixture);
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t size = strlen(hex) / 2u;
    for (size_t index = 0u; index < size; ++index) {
        unsigned value = 0u;
        assert(sscanf(hex + index * 2u, "%2x", &value) == 1);
        packet[index] = (uint8_t)value;
    }
    ops_ble_message_view_t view;
    assert(ops_ble_decode(packet, size, &view) == OPS_BLE_ERR_REQUIRED_TAG);
}

int main(void) {
    test_status_golden_is_canonical_little_endian();
    test_decoder_rejects_bad_fields_and_required_unknown();
    test_decoder_rejects_duplicate_nonfinite_and_invalid_utf8();
    test_repeated_metrics_are_canonical_by_metric_id();
    test_fragment_reassembly_duplicate_and_conflict();
    test_schema_validation_requires_typed_object_fields();
    test_encoder_rejects_required_unknown_tag();
    test_shared_invalid_fixture_is_rejected();
    return 0;
}
