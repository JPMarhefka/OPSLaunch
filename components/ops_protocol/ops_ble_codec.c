/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_ble_codec.h"

#include <math.h>
#include <string.h>

static void put_u16(uint8_t *out, uint16_t value) {
    out[0] = (uint8_t)value;
    out[1] = (uint8_t)(value >> 8u);
}

static void put_u32(uint8_t *out, uint32_t value) {
    put_u16(out, (uint16_t)value);
    put_u16(out + 2u, (uint16_t)(value >> 16u));
}

static uint16_t get_u16(const uint8_t *in) {
    return (uint16_t)in[0] | (uint16_t)((uint16_t)in[1] << 8u);
}

static uint32_t get_u32(const uint8_t *in) {
    return (uint32_t)get_u16(in) | ((uint32_t)get_u16(in + 2u) << 16u);
}

static bool utf8_valid(const uint8_t *data, size_t length) {
    size_t index = 0u;
    while (index < length) {
        uint8_t byte = data[index++];
        if (byte <= 0x7fu)
            continue;
        unsigned continuation = 0u;
        uint32_t codepoint;
        if (byte >= 0xc2u && byte <= 0xdfu) {
            continuation = 1u;
            codepoint = byte & 0x1fu;
        } else if (byte >= 0xe0u && byte <= 0xefu) {
            continuation = 2u;
            codepoint = byte & 0x0fu;
        } else if (byte >= 0xf0u && byte <= 0xf4u) {
            continuation = 3u;
            codepoint = byte & 0x07u;
        } else {
            return false;
        }
        if (index + continuation > length)
            return false;
        for (unsigned i = 0u; i < continuation; ++i) {
            uint8_t next = data[index++];
            if ((next & 0xc0u) != 0x80u)
                return false;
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

static size_t wire_width(uint8_t wire_type) {
    switch (wire_type) {
    case OPS_BLE_WIRE_U8:
    case OPS_BLE_WIRE_I8:
    case OPS_BLE_WIRE_BOOL:
        return 1u;
    case OPS_BLE_WIRE_U16:
    case OPS_BLE_WIRE_I16:
        return 2u;
    case OPS_BLE_WIRE_U32:
    case OPS_BLE_WIRE_I32:
    case OPS_BLE_WIRE_F32:
        return 4u;
    case OPS_BLE_WIRE_U64:
    case OPS_BLE_WIRE_I64:
    case OPS_BLE_WIRE_F64:
        return 8u;
    default:
        return 0u;
    }
}

static bool field_is_finite(uint8_t wire_type, const uint8_t *value, size_t length) {
    if (wire_type == OPS_BLE_WIRE_F32) {
        uint32_t bits = get_u32(value);
        float number;
        memcpy(&number, &bits, sizeof(number));
        return isfinite(number);
    }
    if (wire_type == OPS_BLE_WIRE_F64) {
        uint64_t bits = (uint64_t)get_u32(value) | ((uint64_t)get_u32(value + 4u) << 32u);
        double number;
        memcpy(&number, &bits, sizeof(number));
        return isfinite(number);
    }
    (void)length;
    return true;
}

static ops_ble_status_t validate_field(const ops_ble_field_t *field) {
    if (field == NULL || (field->length != 0u && field->value == NULL))
        return OPS_BLE_ERR_ARGUMENT;
    if (field->tag & 0x80u)
        return OPS_BLE_ERR_REQUIRED_TAG;
    size_t width = wire_width(field->wire_type);
    if (width != 0u && field->length != width)
        return OPS_BLE_ERR_WIDTH;
    if (field->wire_type < OPS_BLE_WIRE_U8 || field->wire_type > OPS_BLE_WIRE_NESTED)
        return OPS_BLE_ERR_TYPE;
    if ((field->wire_type == OPS_BLE_WIRE_UTF8 && !utf8_valid(field->value, field->length)) ||
        (((field->wire_type == OPS_BLE_WIRE_F32) ||
          (field->wire_type == OPS_BLE_WIRE_F64)) &&
         !field_is_finite(field->wire_type, field->value, field->length)))
        return field->wire_type == OPS_BLE_WIRE_UTF8 ? OPS_BLE_ERR_UTF8 : OPS_BLE_ERR_NONFINITE;
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_encode(uint8_t message_type,
                                uint8_t flags,
                                uint32_t sequence,
                                const ops_ble_field_t *fields,
                                size_t field_count,
                                uint8_t *out,
                                size_t capacity,
                                size_t *out_size) {
    if (out == NULL || out_size == NULL || (field_count != 0u && fields == NULL))
        return OPS_BLE_ERR_ARGUMENT;
    if (field_count > OPS_BLE_MAX_FIELDS || capacity < OPS_BLE_HEADER_SIZE)
        return OPS_BLE_ERR_CAPACITY;
    size_t order[OPS_BLE_MAX_FIELDS];
    size_t payload_length = 0u;
    for (size_t i = 0u; i < field_count; ++i) {
        ops_ble_status_t status = validate_field(&fields[i]);
        if (status != OPS_BLE_OK)
            return status;
        for (size_t j = 0u; j < i; ++j) {
            if (fields[j].tag == fields[i].tag && fields[i].tag != 0x20u)
                return OPS_BLE_ERR_DUPLICATE;
        }
        order[i] = i;
        if (SIZE_MAX - payload_length < 4u + fields[i].length)
            return OPS_BLE_ERR_CAPACITY;
        payload_length += 4u + fields[i].length;
    }
    if (payload_length > OPS_BLE_MAX_PAYLOAD || payload_length > UINT16_MAX ||
        capacity < OPS_BLE_HEADER_SIZE + payload_length)
        return OPS_BLE_ERR_CAPACITY;
    for (size_t i = 1u; i < field_count; ++i) {
        size_t selected = order[i];
        size_t j = i;
        while (j > 0u && fields[order[j - 1u]].tag > fields[selected].tag) {
            order[j] = order[j - 1u];
            --j;
        }
        order[j] = selected;
    }
    for (size_t i = 1u; i < field_count; ++i) {
        const ops_ble_field_t *previous = &fields[order[i - 1u]];
        const ops_ble_field_t *current = &fields[order[i]];
        if (previous->tag == current->tag && current->tag == 0x20u) {
            if (previous->length < 2u || current->length < 2u)
                return OPS_BLE_ERR_WIDTH;
            uint16_t previous_id = get_u16(previous->value);
            uint16_t current_id = get_u16(current->value);
            if (previous_id >= current_id)
                return OPS_BLE_ERR_ORDER;
        }
    }
    out[0] = 'O';
    out[1] = 'P';
    out[2] = 1u;
    out[3] = 0u;
    out[4] = message_type;
    out[5] = flags;
    put_u32(out + 6u, sequence);
    put_u16(out + 10u, (uint16_t)payload_length);
    size_t offset = OPS_BLE_HEADER_SIZE;
    for (size_t i = 0u; i < field_count; ++i) {
        const ops_ble_field_t *field = &fields[order[i]];
        out[offset++] = field->tag;
        out[offset++] = field->wire_type;
        put_u16(out + offset, field->length);
        offset += 2u;
        memcpy(out + offset, field->value, field->length);
        offset += field->length;
    }
    *out_size = offset;
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_decode(const uint8_t *data,
                                size_t length,
                                ops_ble_message_view_t *view) {
    if (data == NULL || view == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    if (length < OPS_BLE_HEADER_SIZE || length > OPS_BLE_MAX_MESSAGE)
        return OPS_BLE_ERR_LENGTH;
    if (data[0] != 'O' || data[1] != 'P')
        return OPS_BLE_ERR_TYPE;
    if (data[2] != 1u)
        return OPS_BLE_ERR_VERSION;
    uint16_t payload_length = get_u16(data + 10u);
    if (payload_length > OPS_BLE_MAX_PAYLOAD ||
        OPS_BLE_HEADER_SIZE + (size_t)payload_length != length)
        return OPS_BLE_ERR_LENGTH;
    memset(view, 0, sizeof(*view));
    view->data = data;
    view->length = length;
    view->major = data[2];
    view->minor = data[3];
    view->message_type = data[4];
    view->flags = data[5];
    view->sequence = get_u32(data + 6u);
    view->payload = data + OPS_BLE_HEADER_SIZE;
    view->payload_length = payload_length;
    size_t offset = 0u;
    uint8_t previous_tag = 0u;
    uint16_t previous_metric_id = 0u;
    bool have_previous = false;
    while (offset < payload_length) {
        if (payload_length - offset < 4u)
            return OPS_BLE_ERR_LENGTH;
        uint8_t tag = view->payload[offset];
        uint8_t wire_type = view->payload[offset + 1u];
        uint16_t field_length = get_u16(view->payload + offset + 2u);
        offset += 4u;
        if (field_length > payload_length - offset)
            return OPS_BLE_ERR_LENGTH;
        size_t width = wire_width(wire_type);
        if (wire_type < OPS_BLE_WIRE_U8 || wire_type > OPS_BLE_WIRE_NESTED)
            return OPS_BLE_ERR_TYPE;
        if (tag != 0x21u) {
            if (width != 0u && field_length != width)
                return OPS_BLE_ERR_WIDTH;
            if (wire_type == OPS_BLE_WIRE_UTF8 &&
                !utf8_valid(view->payload + offset, field_length))
                return OPS_BLE_ERR_UTF8;
            if ((wire_type == OPS_BLE_WIRE_F32 || wire_type == OPS_BLE_WIRE_F64) &&
                !field_is_finite(wire_type, view->payload + offset, field_length))
                return OPS_BLE_ERR_NONFINITE;
        }
        if (tag & 0x80u)
            return OPS_BLE_ERR_REQUIRED_TAG;
        if (have_previous && tag < previous_tag)
            return OPS_BLE_ERR_ORDER;
        /* Optional launch evidence is decoded as a bounded extension by the
           phone.  The singleton metadata tags still obey the generic OP/1.0
           duplicate/order invariants. */
        if (have_previous && tag == previous_tag && tag != 0x20u && tag != 0x21u)
            return OPS_BLE_ERR_DUPLICATE;
        if (tag == 0x20u) {
            if (field_length < 2u)
                return OPS_BLE_ERR_WIDTH;
            uint16_t metric_id = get_u16(view->payload + offset);
            if (have_previous && tag == previous_tag && metric_id <= previous_metric_id)
                return OPS_BLE_ERR_ORDER;
            previous_metric_id = metric_id;
        }
        previous_tag = tag;
        have_previous = true;
        offset += field_length;
    }
    return OPS_BLE_OK;
}

typedef struct {
    uint8_t tag;
    uint8_t wire_type;
    uint16_t minimum_length;
    uint16_t maximum_length;
} schema_field_t;

static bool schema_has(const ops_ble_message_view_t *view,
                       const schema_field_t *field,
                       ops_ble_tlv_view_t *found) {
    if (ops_ble_find_tlv(view, field->tag, found) != OPS_BLE_OK)
        return false;
    return found->wire_type == field->wire_type &&
           found->length >= field->minimum_length &&
           found->length <= field->maximum_length;
}

static uint16_t schema_u16(const uint8_t *value) {
    return (uint16_t)value[0] | (uint16_t)((uint16_t)value[1] << 8u);
}

static uint8_t schema_u8(const uint8_t *value) {
    return value[0];
}

static ops_ble_status_t schema_required(const ops_ble_message_view_t *view,
                                        const schema_field_t *fields,
                                        size_t count) {
    for (size_t index = 0u; index < count; ++index) {
        ops_ble_tlv_view_t found;
        if (ops_ble_find_tlv(view, fields[index].tag, &found) != OPS_BLE_OK)
            return OPS_BLE_ERR_REQUIRED_TAG;
        if (!schema_has(view, &fields[index], &found))
            return OPS_BLE_ERR_WIDTH;
    }
    return OPS_BLE_OK;
}

static ops_ble_status_t schema_metric(const ops_ble_tlv_view_t *field,
                                      uint16_t expected_id) {
    if (field == NULL || field->tag != 0x20u || field->wire_type != OPS_BLE_WIRE_BYTES ||
        field->length < 8u || field->length > 20u)
        return OPS_BLE_ERR_WIDTH;
    uint16_t id = schema_u16(field->value);
    uint8_t flags = field->value[2];
    if (id != expected_id || (flags & (uint8_t)~3u) != 0u ||
        ((flags & 2u) != 0u && (flags & 1u) == 0u))
        return OPS_BLE_ERR_RANGE;
    size_t expected_length = 8u + ((flags & 1u) != 0u ? 8u : 0u) +
                             ((flags & 2u) != 0u ? 4u : 0u);
    unsigned reason_max = expected_id == 5u ? 22u : 14u;
    if (field->length != expected_length || field->value[3] > 4u ||
        field->value[4] > 4u || field->value[5] > 3u || field->value[6] > 6u ||
        field->value[7] > reason_max)
        return OPS_BLE_ERR_RANGE;
    if ((flags & 1u) != 0u) {
        uint64_t bits = (uint64_t)get_u32(field->value + 8u) |
                        (uint64_t)get_u32(field->value + 12u) << 32u;
        double value;
        memcpy(&value, &bits, sizeof(value));
        if (!isfinite(value))
            return OPS_BLE_ERR_NONFINITE;
    }
    if ((flags & 2u) != 0u) {
        float confidence;
        uint32_t bits = get_u32(field->value + 16u);
        memcpy(&confidence, &bits, sizeof(confidence));
        if (!isfinite(confidence))
            return OPS_BLE_ERR_NONFINITE;
    }
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_validate_schema(const ops_ble_message_view_t *view) {
    if (view == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    static const schema_field_t device_info[] = {
        {1u, OPS_BLE_WIRE_UTF8, 1u, 64u},
        {2u, OPS_BLE_WIRE_UTF8, 1u, 96u},
        {3u, OPS_BLE_WIRE_UTF8, 1u, 16u},
        {4u, OPS_BLE_WIRE_U32, 4u, 4u},
        {5u, OPS_BLE_WIRE_BYTES, 1u, 32u},
    };
    static const schema_field_t status_fields[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u},
        {2u, OPS_BLE_WIRE_U32, 4u, 4u},
        {3u, OPS_BLE_WIRE_U32, 4u, 4u},
        {4u, OPS_BLE_WIRE_U64, 8u, 8u},
    };
    static const schema_field_t config_set[] = {
        {1u, OPS_BLE_WIRE_U16, 2u, 2u},
        {2u, OPS_BLE_WIRE_U16, 2u, 2u},
        {3u, OPS_BLE_WIRE_U8, 1u, 1u},
        {4u, OPS_BLE_WIRE_U32, 4u, 4u},
    };
    static const schema_field_t config_ack[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u},
        {2u, OPS_BLE_WIRE_U32, 4u, 4u},
        {3u, OPS_BLE_WIRE_U32, 4u, 4u},
        {4u, OPS_BLE_WIRE_U16, 2u, 2u},
        {5u, OPS_BLE_WIRE_U16, 2u, 2u},
        {6u, OPS_BLE_WIRE_U8, 1u, 1u},
    };
    static const schema_field_t command[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u},
    };
    static const schema_field_t command_ack[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u},
        {2u, OPS_BLE_WIRE_U8, 1u, 1u},
    };
    static const schema_field_t shot_result[] = {
        {1u, OPS_BLE_WIRE_U64, 8u, 8u},
        {2u, OPS_BLE_WIRE_U32, 4u, 4u},
    };
    static const schema_field_t diagnostics[] = {
        {1u, OPS_BLE_WIRE_BYTES, 1u, OPS_BLE_MAX_PAYLOAD},
    };
    static const schema_field_t maintenance[] = {
        {1u, OPS_BLE_WIRE_UTF8, 1u, 32u},
        {2u, OPS_BLE_WIRE_UTF8, 8u, 63u},
        {3u, OPS_BLE_WIRE_UTF8, 13u, 256u},
        {4u, OPS_BLE_WIRE_BYTES, 32u, 32u},
        {5u, OPS_BLE_WIRE_UTF8, 1u, 32u},
    };
    static const schema_field_t maintenance_ack[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u},
    };
    static const schema_field_t ota_status[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u},
        {2u, OPS_BLE_WIRE_U8, 1u, 1u},
    };
    static const schema_field_t raw_request[] = {{1u, OPS_BLE_WIRE_U8, 1u, 1u}};
    static const schema_field_t raw_reply[] = {
        {1u, OPS_BLE_WIRE_U8, 1u, 1u}, {2u, OPS_BLE_WIRE_U8, 1u, 1u},
        {3u, OPS_BLE_WIRE_BOOL, 1u, 1u}, {4u, OPS_BLE_WIRE_U64, 8u, 8u},
        {5u, OPS_BLE_WIRE_U32, 4u, 4u}, {6u, OPS_BLE_WIRE_U64, 8u, 8u},
        {7u, OPS_BLE_WIRE_U32, 4u, 4u}, {8u, OPS_BLE_WIRE_U32, 4u, 4u},
        {9u, OPS_BLE_WIRE_U32, 4u, 4u}, {10u, OPS_BLE_WIRE_BYTES, 0u, 512u},
        {11u, OPS_BLE_WIRE_U8, 1u, 1u}, {12u, OPS_BLE_WIRE_U16, 2u, 2u},
    };
    const schema_field_t *required = NULL;
    size_t required_count = 0u;
    switch (view->message_type) {
    case OPS_BLE_MSG_DEVICE_INFO:
        required = device_info;
        required_count = sizeof(device_info) / sizeof(device_info[0]);
        break;
    case OPS_BLE_MSG_STATUS:
        required = status_fields;
        required_count = sizeof(status_fields) / sizeof(status_fields[0]);
        break;
    case OPS_BLE_MSG_CONFIG_GET:
        return OPS_BLE_OK;
    case OPS_BLE_MSG_CONFIG_SET:
        required = config_set;
        required_count = sizeof(config_set) / sizeof(config_set[0]);
        break;
    case OPS_BLE_MSG_CONFIG_ACK:
        required = config_ack;
        required_count = sizeof(config_ack) / sizeof(config_ack[0]);
        break;
    case OPS_BLE_MSG_COMMAND:
        required = command;
        required_count = sizeof(command) / sizeof(command[0]);
        break;
    case OPS_BLE_MSG_COMMAND_ACK:
        required = command_ack;
        required_count = sizeof(command_ack) / sizeof(command_ack[0]);
        break;
    case OPS_BLE_MSG_SHOT_RESULT:
        required = shot_result;
        required_count = sizeof(shot_result) / sizeof(shot_result[0]);
        break;
    case OPS_BLE_MSG_DIAGNOSTICS:
        required = diagnostics;
        required_count = sizeof(diagnostics) / sizeof(diagnostics[0]);
        break;
    case OPS_BLE_MSG_MAINTENANCE_SET:
        required = maintenance;
        required_count = sizeof(maintenance) / sizeof(maintenance[0]);
        break;
    case OPS_BLE_MSG_MAINTENANCE_ACK:
        required = maintenance_ack;
        required_count = sizeof(maintenance_ack) / sizeof(maintenance_ack[0]);
        break;
    case OPS_BLE_MSG_OTA_STATUS:
        required = ota_status;
        required_count = sizeof(ota_status) / sizeof(ota_status[0]);
        break;
    case OPS_BLE_MSG_RAW_CAPTURE_REQUEST:
        required = raw_request; required_count = 1u; break;
    case OPS_BLE_MSG_RAW_CAPTURE_REPLY:
        required = raw_reply; required_count = sizeof(raw_reply) / sizeof(raw_reply[0]); break;
    default:
        return OPS_BLE_ERR_TYPE;
    }
    ops_ble_status_t schema_status = schema_required(view, required, required_count);
    if (schema_status != OPS_BLE_OK)
        return schema_status;
    ops_ble_tlv_view_t value;
    if (view->message_type == OPS_BLE_MSG_COMMAND) {
        ops_ble_tlv_view_t opcode;
        if (ops_ble_find_tlv(view, 1u, &opcode) != OPS_BLE_OK || opcode.value[0] > 9u)
            return OPS_BLE_ERR_RANGE;
        size_t count = 0u;
        size_t cursor = 0u;
        while (cursor < view->payload_length) {
            ops_ble_tlv_view_t field;
            if (ops_ble_next_tlv(view, &cursor, &field) != OPS_BLE_OK)
                return OPS_BLE_ERR_LENGTH;
            ++count;
            if (field.tag == 1u)
                continue;
            if (opcode.value[0] == 9u && field.tag == 2u &&
                field.wire_type == OPS_BLE_WIRE_UTF8 && field.length >= 1u &&
                field.length <= 24u && utf8_valid(field.value, field.length))
                continue;
            return OPS_BLE_ERR_RANGE;
        }
        if ((opcode.value[0] == 9u && count != 2u) ||
            (opcode.value[0] != 9u && count != 1u))
            return OPS_BLE_ERR_REQUIRED_TAG;
    }
    if (view->message_type == OPS_BLE_MSG_RAW_CAPTURE_REQUEST) {
        ops_ble_tlv_view_t op, field;
        (void)ops_ble_find_tlv(view, 1u, &op);
        if (op.value[0] > 3u) return OPS_BLE_ERR_RANGE;
        size_t cursor = 0u; unsigned count = 0u;
        while (cursor < view->payload_length) {
            if (ops_ble_next_tlv(view, &cursor, &field) != OPS_BLE_OK) return OPS_BLE_ERR_LENGTH;
            ++count;
            if (field.tag == 1u) continue;
            if (field.tag == 2u && (op.value[0] == 2u || op.value[0] == 3u) && field.wire_type == OPS_BLE_WIRE_U64 && field.length == 8u) {
                if (get_u32(field.value) == 0u && get_u32(field.value + 4u) == 0u) return OPS_BLE_ERR_RANGE;
                continue;
            }
            if (field.tag == 3u && op.value[0] == 2u && field.wire_type == OPS_BLE_WIRE_U32 && field.length == 4u) continue;
            if (field.tag == 4u && op.value[0] == 1u && field.wire_type == OPS_BLE_WIRE_BOOL && field.length == 1u && field.value[0] <= 1u) continue;
            return OPS_BLE_ERR_RANGE;
        }
        unsigned expected = op.value[0] == 0u ? 1u : op.value[0] == 2u ? 3u : 2u;
        if (count != expected) return OPS_BLE_ERR_REQUIRED_TAG;
    }
    if (view->message_type == OPS_BLE_MSG_RAW_CAPTURE_REPLY) {
        ops_ble_tlv_view_t op, status, enabled, total, offset, chunk, state, version;
        (void)ops_ble_find_tlv(view, 1u, &op); (void)ops_ble_find_tlv(view, 2u, &status);
        (void)ops_ble_find_tlv(view, 3u, &enabled); (void)ops_ble_find_tlv(view, 7u, &total);
        (void)ops_ble_find_tlv(view, 9u, &offset); (void)ops_ble_find_tlv(view, 10u, &chunk);
        (void)ops_ble_find_tlv(view, 11u, &state); (void)ops_ble_find_tlv(view, 12u, &version);
        uint32_t total_bytes = get_u32(total.value), returned = get_u32(offset.value);
        if (op.value[0] > 3u || status.value[0] > 7u || enabled.value[0] > 1u || state.value[0] > 5u ||
            schema_u16(version.value) != 1u || total_bytes > 31872u || returned > total_bytes || chunk.length > total_bytes - returned)
            return OPS_BLE_ERR_RANGE;
    }
    if (view->message_type == OPS_BLE_MSG_CONFIG_SET) {
        (void)ops_ble_find_tlv(view, 1u, &value);
        if (schema_u16(value.value) < 10u || schema_u16(value.value) > 2000u)
            return OPS_BLE_ERR_RANGE;
        (void)ops_ble_find_tlv(view, 2u, &value);
        if (schema_u16(value.value) < 1u || schema_u16(value.value) > 2000u)
            return OPS_BLE_ERR_RANGE;
        (void)ops_ble_find_tlv(view, 3u, &value);
        if (schema_u8(value.value) > 7u)
            return OPS_BLE_ERR_RANGE;
    }
    if (view->message_type == OPS_BLE_MSG_SHOT_RESULT) {
        size_t offset = 0u;
        unsigned metric_count = 0u;
        ops_ble_tlv_view_t field;
        while (offset < view->payload_length) {
            if (ops_ble_next_tlv(view, &offset, &field) != OPS_BLE_OK)
                return OPS_BLE_ERR_LENGTH;
            if (field.tag != 0x20u)
                continue;
            ++metric_count;
            if (metric_count > 5u)
                return OPS_BLE_ERR_RANGE;
            ops_ble_status_t metric_status =
                schema_metric(&field, (uint16_t)metric_count);
            if (metric_status != OPS_BLE_OK)
                return metric_status;
        }
        if (metric_count != 5u)
            return OPS_BLE_ERR_REQUIRED_TAG;
        /* 0x22 is an optional diagnostic extension.  Its version, mask, and
           capture identity are checked by the consumer decoder; unknown or
           malformed timing must not make the five canonical metrics
           unreadable.  This keeps older/newer peers interoperable while
           retaining the extension as absent unless it is fully valid. */
    }
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_validate_schema_data(const uint8_t *data, size_t length) {
    ops_ble_message_view_t view;
    ops_ble_status_t status = ops_ble_decode(data, length, &view);
    return status == OPS_BLE_OK ? ops_ble_validate_schema(&view) : status;
}

ops_ble_status_t ops_ble_next_tlv(const ops_ble_message_view_t *view,
                                  size_t *offset,
                                  ops_ble_tlv_view_t *tlv) {
    if (view == NULL || offset == NULL || tlv == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    if (*offset >= view->payload_length)
        return OPS_BLE_ERR_LENGTH;
    size_t cursor = *offset;
    if (view->payload_length - cursor < 4u)
        return OPS_BLE_ERR_LENGTH;
    tlv->tag = view->payload[cursor];
    tlv->wire_type = view->payload[cursor + 1u];
    tlv->length = get_u16(view->payload + cursor + 2u);
    cursor += 4u;
    if (tlv->length > view->payload_length - cursor)
        return OPS_BLE_ERR_LENGTH;
    tlv->value = view->payload + cursor;
    *offset = cursor + tlv->length;
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_find_tlv(const ops_ble_message_view_t *view,
                                  uint8_t tag,
                                  ops_ble_tlv_view_t *tlv) {
    if (view == NULL || tlv == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    size_t offset = 0u;
    while (offset < view->payload_length) {
        ops_ble_status_t status = ops_ble_next_tlv(view, &offset, tlv);
        if (status != OPS_BLE_OK)
            return status;
        if (tlv->tag == tag)
            return OPS_BLE_OK;
    }
    return OPS_BLE_ERR_LENGTH;
}

void ops_ble_reassembler_init(ops_ble_reassembler_t *reassembler) {
    if (reassembler != NULL)
        memset(reassembler, 0, sizeof(*reassembler));
}

ops_ble_status_t ops_ble_fragment_encode_header(uint8_t flags, uint16_t transfer_id,
                                                uint16_t total_length, uint16_t offset,
                                                size_t data_length,
                                                uint8_t out[OPS_BLE_FRAGMENT_HEADER_SIZE]) {
    if (out == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    if ((flags & (uint8_t)~3u) != 0u || total_length == 0u ||
        total_length > OPS_BLE_FRAGMENT_STORAGE || offset > total_length ||
        data_length > (size_t)(total_length - offset) ||
        ((flags & 1u) != 0u && offset != 0u) ||
        ((flags & 2u) != 0u && offset + data_length != total_length))
        return OPS_BLE_ERR_FRAGMENT;
    out[0] = 0xa5u;
    out[1] = flags;
    put_u16(out + 2u, transfer_id);
    put_u16(out + 4u, total_length);
    put_u16(out + 6u, offset);
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_fragment_encode(uint8_t flags,
                                          uint16_t transfer_id,
                                          uint16_t total_length,
                                          uint16_t offset,
                                          const uint8_t *data,
                                          size_t data_length,
                                          uint8_t *out,
                                          size_t capacity,
                                          size_t *out_size) {
    if (out == NULL || out_size == NULL || (data_length != 0u && data == NULL))
        return OPS_BLE_ERR_ARGUMENT;
    if (capacity < OPS_BLE_FRAGMENT_HEADER_SIZE ||
        data_length > capacity - OPS_BLE_FRAGMENT_HEADER_SIZE)
        return OPS_BLE_ERR_FRAGMENT;
    ops_ble_status_t result = ops_ble_fragment_encode_header(flags, transfer_id,
                                                             total_length, offset,
                                                             data_length, out);
    if (result != OPS_BLE_OK)
        return result;
    if (data_length != 0u)
        memcpy(out + OPS_BLE_FRAGMENT_HEADER_SIZE, data, data_length);
    *out_size = OPS_BLE_FRAGMENT_HEADER_SIZE + data_length;
    return OPS_BLE_OK;
}

ops_ble_status_t ops_ble_reassembler_feed(ops_ble_reassembler_t *reassembler,
                                          const uint8_t *frame,
                                          size_t frame_length,
                                          uint64_t now_us,
                                          uint8_t *out,
                                          size_t capacity,
                                          size_t *out_size,
                                          bool *complete) {
    if (reassembler == NULL || frame == NULL || out == NULL || out_size == NULL ||
        complete == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    *complete = false;
    *out_size = 0u;
    if (frame_length < OPS_BLE_FRAGMENT_HEADER_SIZE)
        return OPS_BLE_ERR_FRAGMENT;
    uint8_t flags = frame[1];
    uint16_t transfer_id = get_u16(frame + 2u);
    uint16_t total_length = get_u16(frame + 4u);
    uint16_t offset = get_u16(frame + 6u);
    size_t data_length = frame_length - OPS_BLE_FRAGMENT_HEADER_SIZE;
    bool expired = reassembler->active && now_us >= reassembler->last_activity_us &&
                   now_us - reassembler->last_activity_us > OPS_BLE_FRAGMENT_TIMEOUT_US;
    if (frame[0] != 0xa5u || (flags & (uint8_t)~3u) != 0u || total_length == 0u ||
        total_length > OPS_BLE_FRAGMENT_STORAGE || offset > total_length ||
        data_length > (size_t)(total_length - offset) ||
        ((flags & 1u) != 0u && offset != 0u) ||
        ((flags & 2u) != 0u && offset + data_length != total_length)) {
        if (expired)
            ops_ble_reassembler_init(reassembler);
        return OPS_BLE_ERR_FRAGMENT;
    }
    /* Validate the candidate header before applying timeout semantics.  A
       valid START is a new transfer boundary and may replace an expired
       partial transfer in this same feed call; an expired continuation still
       reports TIMEOUT and cannot revive the old transfer. */
    if (expired) {
        ops_ble_reassembler_init(reassembler);
        if ((flags & 1u) == 0u)
            return OPS_BLE_ERR_TIMEOUT;
    }
    if ((flags & 1u) != 0u) {
        if (!reassembler->active) {
            memset(reassembler->storage, 0, sizeof(reassembler->storage));
            memset(reassembler->received, 0, sizeof(reassembler->received));
            reassembler->active = true;
            reassembler->transfer_id = transfer_id;
            reassembler->total_length = total_length;
            reassembler->received_length = 0u;
        } else if (reassembler->transfer_id != transfer_id ||
                   reassembler->total_length != total_length) {
            return OPS_BLE_ERR_FRAGMENT;
        }
    } else if (!reassembler->active || reassembler->transfer_id != transfer_id ||
               reassembler->total_length != total_length) {
        return OPS_BLE_ERR_FRAGMENT;
    }
    for (size_t i = 0u; i < data_length; ++i) {
        size_t index = offset + i;
        if (reassembler->received[index] != 0u &&
            reassembler->storage[index] != frame[OPS_BLE_FRAGMENT_HEADER_SIZE + i])
            return OPS_BLE_ERR_OVERLAP;
    }
    for (size_t i = 0u; i < data_length; ++i) {
        size_t index = offset + i;
        if (reassembler->received[index] == 0u) {
            reassembler->storage[index] = frame[OPS_BLE_FRAGMENT_HEADER_SIZE + i];
            reassembler->received[index] = 1u;
            reassembler->received_length++;
        }
    }
    reassembler->last_activity_us = now_us;
    if ((flags & 2u) != 0u) {
        if (reassembler->received_length != reassembler->total_length)
            return OPS_BLE_ERR_FRAGMENT;
        if (capacity < reassembler->total_length)
            return OPS_BLE_ERR_CAPACITY;
        memcpy(out, reassembler->storage, reassembler->total_length);
        *out_size = reassembler->total_length;
        *complete = true;
        reassembler->active = false;
    }
    return OPS_BLE_OK;
}
