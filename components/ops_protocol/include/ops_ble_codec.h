/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_BLE_CODEC_H
#define OPS_BLE_CODEC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define OPS_BLE_MAX_MESSAGE 768u
#define OPS_BLE_HEADER_SIZE 12u
#define OPS_BLE_MAX_PAYLOAD (OPS_BLE_MAX_MESSAGE - OPS_BLE_HEADER_SIZE)
#define OPS_BLE_FRAGMENT_HEADER_SIZE 8u
#define OPS_BLE_FRAGMENT_TIMEOUT_US UINT64_C(5000000)
#define OPS_BLE_FRAGMENT_STORAGE 768u
#define OPS_BLE_MAX_FIELDS 64u

typedef enum {
    OPS_BLE_OK = 0,
    OPS_BLE_ERR_ARGUMENT,
    OPS_BLE_ERR_CAPACITY,
    OPS_BLE_ERR_LENGTH,
    OPS_BLE_ERR_VERSION,
    OPS_BLE_ERR_TYPE,
    OPS_BLE_ERR_DUPLICATE,
    OPS_BLE_ERR_WIDTH,
    OPS_BLE_ERR_NONFINITE,
    OPS_BLE_ERR_UTF8,
    OPS_BLE_ERR_REQUIRED_TAG,
    OPS_BLE_ERR_ORDER,
    OPS_BLE_ERR_FRAGMENT,
    OPS_BLE_ERR_TIMEOUT,
    OPS_BLE_ERR_OVERLAP,
    OPS_BLE_ERR_RANGE,
} ops_ble_status_t;

typedef enum {
    OPS_BLE_MSG_DEVICE_INFO = 1u,
    OPS_BLE_MSG_STATUS = 2u,
    OPS_BLE_MSG_CONFIG_GET = 3u,
    OPS_BLE_MSG_CONFIG_SET = 4u,
    OPS_BLE_MSG_CONFIG_ACK = 5u,
    OPS_BLE_MSG_COMMAND = 6u,
    OPS_BLE_MSG_COMMAND_ACK = 7u,
    OPS_BLE_MSG_SHOT_RESULT = 8u,
    OPS_BLE_MSG_DIAGNOSTICS = 9u,
    OPS_BLE_MSG_MAINTENANCE_SET = 10u,
    OPS_BLE_MSG_MAINTENANCE_ACK = 11u,
    OPS_BLE_MSG_OTA_STATUS = 12u,
    OPS_BLE_MSG_RAW_CAPTURE_REQUEST = 13u,
    OPS_BLE_MSG_RAW_CAPTURE_REPLY = 14u,
} ops_ble_message_type_t;

typedef enum {
    OPS_BLE_WIRE_U8 = 1u,
    OPS_BLE_WIRE_U16 = 2u,
    OPS_BLE_WIRE_U32 = 3u,
    OPS_BLE_WIRE_U64 = 4u,
    OPS_BLE_WIRE_I8 = 5u,
    OPS_BLE_WIRE_I16 = 6u,
    OPS_BLE_WIRE_I32 = 7u,
    OPS_BLE_WIRE_I64 = 8u,
    OPS_BLE_WIRE_BOOL = 9u,
    OPS_BLE_WIRE_F32 = 10u,
    OPS_BLE_WIRE_F64 = 11u,
    OPS_BLE_WIRE_UTF8 = 12u,
    OPS_BLE_WIRE_BYTES = 13u,
    OPS_BLE_WIRE_NESTED = 14u,
} ops_ble_wire_type_t;

typedef struct {
    uint8_t tag;
    uint8_t wire_type;
    uint16_t length;
    const uint8_t *value;
} ops_ble_field_t;

typedef struct {
    const uint8_t *data;
    size_t length;
    uint8_t major;
    uint8_t minor;
    uint8_t message_type;
    uint8_t flags;
    uint32_t sequence;
    const uint8_t *payload;
    uint16_t payload_length;
} ops_ble_message_view_t;

typedef struct {
    uint8_t tag;
    uint8_t wire_type;
    uint16_t length;
    const uint8_t *value;
} ops_ble_tlv_view_t;

ops_ble_status_t ops_ble_encode(uint8_t message_type,
                                uint8_t flags,
                                uint32_t sequence,
                                const ops_ble_field_t *fields,
                                size_t field_count,
                                uint8_t *out,
                                size_t capacity,
                                size_t *out_size);
ops_ble_status_t ops_ble_decode(const uint8_t *data,
                                size_t length,
                                ops_ble_message_view_t *view);
/* Object-level validation is separate from framing validation so generic
   codec/golden tests can still exercise forward-compatible partial packets.
   Production dispatch calls this before accepting a request. */
ops_ble_status_t ops_ble_validate_schema(const ops_ble_message_view_t *view);
ops_ble_status_t ops_ble_validate_schema_data(const uint8_t *data, size_t length);
ops_ble_status_t ops_ble_next_tlv(const ops_ble_message_view_t *view,
                                  size_t *offset,
                                  ops_ble_tlv_view_t *tlv);
ops_ble_status_t ops_ble_find_tlv(const ops_ble_message_view_t *view,
                                  uint8_t tag,
                                  ops_ble_tlv_view_t *tlv);

typedef struct {
    bool active;
    uint16_t transfer_id;
    uint16_t total_length;
    uint16_t received_length;
    uint64_t last_activity_us;
    uint8_t storage[OPS_BLE_FRAGMENT_STORAGE];
    uint8_t received[OPS_BLE_FRAGMENT_STORAGE];
} ops_ble_reassembler_t;

void ops_ble_reassembler_init(ops_ble_reassembler_t *reassembler);
ops_ble_status_t ops_ble_fragment_encode_header(uint8_t flags,
                                               uint16_t transfer_id,
                                               uint16_t total_length,
                                               uint16_t offset,
                                               size_t data_length,
                                               uint8_t out[OPS_BLE_FRAGMENT_HEADER_SIZE]);
ops_ble_status_t ops_ble_fragment_encode(uint8_t flags,
                                          uint16_t transfer_id,
                                          uint16_t total_length,
                                          uint16_t offset,
                                          const uint8_t *data,
                                          size_t data_length,
                                          uint8_t *out,
                                          size_t capacity,
                                          size_t *out_size);
ops_ble_status_t ops_ble_reassembler_feed(ops_ble_reassembler_t *reassembler,
                                          const uint8_t *frame,
                                          size_t frame_length,
                                          uint64_t now_us,
                                          uint8_t *out,
                                          size_t capacity,
                                          size_t *out_size,
                                          bool *complete);

#endif /* OPS_BLE_CODEC_H */
