/* SPDX-License-Identifier: AGPL-3.0-or-later */
#include "ops_ble_codec.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    uint8_t buffer[OPS_BLE_MAX_MESSAGE]; size_t n = 0;
    uint8_t query = 0u, read = 2u, enabled = 1u, token[8] = {1u}, offset[4] = {0u};
    ops_ble_field_t query_fields[] = {{1u, OPS_BLE_WIRE_U8, 1u, &query}};
    assert(ops_ble_encode(13u, 0u, 42u, query_fields, 1u, buffer, sizeof(buffer), &n) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(buffer, n) == OPS_BLE_OK);
    ops_ble_field_t invalid[] = {{1u, OPS_BLE_WIRE_U8, 1u, &read}};
    assert(ops_ble_encode(13u, 0u, 43u, invalid, 1u, buffer, sizeof(buffer), &n) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(buffer, n) != OPS_BLE_OK);
    ops_ble_field_t fields[] = {{1u, OPS_BLE_WIRE_U8, 1u, &read}, {2u, OPS_BLE_WIRE_U64, 8u, token},
                                {3u, OPS_BLE_WIRE_U32, 4u, offset}};
    assert(ops_ble_encode(13u, 0u, 44u, fields, 3u, buffer, sizeof(buffer), &n) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(buffer, n) == OPS_BLE_OK);
    uint8_t set = 1u;
    ops_ble_field_t mode[] = {{1u, OPS_BLE_WIRE_U8, 1u, &set}, {4u, OPS_BLE_WIRE_BOOL, 1u, &enabled}};
    assert(ops_ble_encode(13u, 0u, 45u, mode, 2u, buffer, sizeof(buffer), &n) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(buffer, n) == OPS_BLE_OK);
    uint8_t extra = 0u;
    ops_ble_field_t extra_query[] = {{1u,OPS_BLE_WIRE_U8,1u,&query}, {9u,OPS_BLE_WIRE_U8,1u,&extra}};
    assert(ops_ble_encode(13u,0u,46u,extra_query,2u,buffer,sizeof(buffer),&n) == OPS_BLE_OK);
    assert(ops_ble_validate_schema_data(buffer,n) != OPS_BLE_OK);
    puts("raw request schema passed"); return 0;
}
