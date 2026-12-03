/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <limits.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "launch_ble_esp_stubs.h"
#include "launch_ble.h"
#include "ops_capture_lifecycle.h"
#include "ops_raw_service.h"

struct ble_hs_cfg_stub ble_hs_cfg;
int launch_ble_test_store_status_result;
unsigned launch_ble_test_store_status_calls;
int launch_ble_test_indicate_status = -1;
uint16_t launch_ble_test_characteristic_flags[6];
int launch_ble_test_conn_find_status;
uint16_t launch_ble_test_conn_find_handle;
int launch_ble_test_conn_encrypted;
int launch_ble_test_conn_authenticated;
int launch_ble_test_conn_bonded;
uint16_t launch_ble_test_conn_interval;
uint16_t launch_ble_test_conn_latency;
uint16_t launch_ble_test_conn_supervision_timeout;
int launch_ble_test_gap_update_status;
unsigned launch_ble_test_gap_update_calls;
uint16_t launch_ble_test_gap_update_connection;
struct ble_gap_upd_params launch_ble_test_gap_update_params;
uint8_t launch_ble_test_conn_identity[LAUNCH_BLE_IDENTITY_SIZE];
unsigned launch_ble_test_conn_find_calls;
int launch_ble_test_security_initiate_status;
unsigned launch_ble_test_security_initiate_calls;
uint16_t launch_ble_test_security_initiate_connection;
unsigned launch_ble_test_indicate_calls;
unsigned launch_ble_test_indicate_fail_on_call;
unsigned launch_ble_test_indicate_payload_count;
unsigned launch_ble_test_indicate_payload_lengths[80];
uint8_t launch_ble_test_indicate_payloads[80][256];
int launch_ble_test_notify_sync_completion;
unsigned launch_ble_test_gatt_changed_calls;
uint16_t launch_ble_test_gatt_changed_start;
uint16_t launch_ble_test_gatt_changed_end;
unsigned launch_ble_test_find_chr_calls;
int launch_ble_test_find_chr_status;
uint16_t launch_ble_test_find_chr_service_uuid;
uint16_t launch_ble_test_find_chr_characteristic_uuid;
uint16_t launch_ble_test_service_changed_handle;
int launch_ble_test_find_chr_requires_sync;
unsigned launch_ble_test_notify_callback_depth;
unsigned launch_ble_test_notify_max_callback_depth;
unsigned launch_ble_test_notify_payload_count;
unsigned launch_ble_test_notify_payload_lengths[80];
uint8_t launch_ble_test_notify_payloads[80][256];
int launch_ble_test_ensure_addr_status;
unsigned launch_ble_test_ensure_addr_calls;
int launch_ble_test_name_status;
unsigned launch_ble_test_name_calls;
uint8_t launch_ble_test_name[32];
unsigned launch_ble_test_name_length;
int launch_ble_test_adv_fields_status;
int launch_ble_test_adv_rsp_fields_status;
unsigned launch_ble_test_adv_rsp_fields_failures_remaining;
unsigned launch_ble_test_adv_fields_calls;
unsigned launch_ble_test_adv_rsp_fields_calls;
struct ble_hs_adv_fields launch_ble_test_adv_fields;
struct ble_hs_adv_fields launch_ble_test_adv_rsp_fields;
ble_uuid128_t launch_ble_test_adv_uuid;
uint8_t launch_ble_test_adv_name[32];
unsigned launch_ble_test_adv_name_length;
uint8_t launch_ble_test_adv_payload_length;
uint8_t launch_ble_test_adv_rsp_payload_length;
unsigned launch_ble_test_sync_call_order[8];
unsigned launch_ble_test_sync_call_order_count;
unsigned launch_ble_test_log_count;
char launch_ble_test_log_stage[32];
int launch_ble_test_log_status;
unsigned launch_ble_test_call_order[LAUNCH_BLE_TEST_CALL_ORDER_CAPACITY];
unsigned launch_ble_test_call_order_count;
int launch_ble_test_order_violation;
int launch_ble_test_port_initialized;
int launch_ble_test_gatts_count_status;
int launch_ble_test_gatts_add_status;
int launch_ble_test_nimble_init_status;
int launch_ble_test_nimble_enable_status;
unsigned launch_ble_test_nimble_port_stop_calls;
unsigned launch_ble_test_nimble_port_deinit_calls;
unsigned launch_ble_test_host_task_start_calls;
int launch_ble_test_nimble_port_stop_status;
int launch_ble_test_nimble_port_stop_runs_host_task;
int launch_ble_test_static_task_create_status;
unsigned launch_ble_test_static_task_create_calls;
unsigned launch_ble_test_static_task_delete_calls;
uint32_t launch_ble_test_static_task_stack_depth;
UBaseType_t launch_ble_test_static_task_priority;
BaseType_t launch_ble_test_static_task_core;
void *launch_ble_test_static_task_parameter;
StackType_t *launch_ble_test_static_stack_buffer;
StaticTask_t *launch_ble_test_static_task_buffer;
int launch_ble_test_static_task_handle_alive;
unsigned launch_ble_test_host_task_suspend_calls;
int launch_ble_test_host_task_suspended;
long long launch_ble_test_time_us;
long long launch_ble_test_timer_step_us;
unsigned launch_ble_test_mbuf_failures_remaining;
uint16_t launch_ble_test_att_mtu = 23u;
unsigned launch_ble_test_mbuf_append_failures_remaining;
unsigned launch_ble_test_mbuf_append_calls;
unsigned launch_ble_test_mbuf_fail_on_append_call;
unsigned launch_ble_test_mbuf_free_calls;
bool launch_ble_test_indication_busy;
unsigned launch_ble_test_competing_mbuf_failures;
uint16_t launch_ble_test_mbuf_requested;
unsigned launch_ble_test_large_alloc_failures;
int launch_ble_test_infer_status;
uint8_t launch_ble_test_inferred_addr_type;
unsigned launch_ble_test_infer_calls;
int launch_ble_test_infer_output_null;
uint8_t launch_ble_test_adv_addr_types[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
uint8_t launch_ble_test_adv_conn_modes[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
uint8_t launch_ble_test_adv_disc_modes[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
uint8_t launch_ble_test_adv_params_null[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
unsigned launch_ble_test_adv_call_count;
int launch_ble_test_adv_status;
int (*launch_ble_test_gap_callback)(struct ble_gap_event *, void *);
void *launch_ble_test_gap_context;
void (*launch_ble_test_host_task_fn)(void *);
launch_ble_test_access_cb_t launch_ble_test_access_callbacks[6];
void *launch_ble_test_access_args[6];

void launch_ble_test_log_failure(const char *stage, int status) {
    launch_ble_test_log_count++;
    strncpy(launch_ble_test_log_stage, stage, sizeof(launch_ble_test_log_stage) - 1u);
    launch_ble_test_log_stage[sizeof(launch_ble_test_log_stage) - 1u] = '\0';
    launch_ble_test_log_status = status;
}

static void reset_esp_start_stubs(void) {
    memset(&ble_hs_cfg, 0, sizeof(ble_hs_cfg));
    launch_ble_test_conn_find_status = 0;
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_authenticated = 1;
    launch_ble_test_conn_bonded = 1;
    launch_ble_test_conn_interval = 40u;
    launch_ble_test_conn_latency = 0u;
    launch_ble_test_conn_supervision_timeout = 600u;
    launch_ble_test_gap_update_status = 0;
    launch_ble_test_gap_update_calls = 0u;
    launch_ble_test_gap_update_connection = 0u;
    memset(&launch_ble_test_gap_update_params, 0,
           sizeof(launch_ble_test_gap_update_params));
    memset(launch_ble_test_conn_identity, 0,
           sizeof(launch_ble_test_conn_identity));
    launch_ble_test_conn_find_calls = 0u;
    launch_ble_test_security_initiate_status = 0;
    launch_ble_test_security_initiate_calls = 0u;
    launch_ble_test_security_initiate_connection = 0u;
    launch_ble_test_notify_sync_completion = 0;
    launch_ble_test_gatt_changed_calls = 0u;
    launch_ble_test_gatt_changed_start = 0u;
    launch_ble_test_gatt_changed_end = 0u;
    launch_ble_test_find_chr_calls = 0u;
    launch_ble_test_find_chr_status = ESP_OK;
    launch_ble_test_find_chr_service_uuid = 0u;
    launch_ble_test_find_chr_characteristic_uuid = 0u;
    launch_ble_test_service_changed_handle = 0x0042u;
    launch_ble_test_find_chr_requires_sync = 0;
    launch_ble_test_notify_callback_depth = 0u;
    launch_ble_test_notify_max_callback_depth = 0u;
    launch_ble_test_notify_payload_count = 0u;
    memset(launch_ble_test_notify_payload_lengths, 0,
           sizeof(launch_ble_test_notify_payload_lengths));
    memset(launch_ble_test_notify_payloads, 0,
           sizeof(launch_ble_test_notify_payloads));
    launch_ble_test_ensure_addr_status = ESP_OK;
    launch_ble_test_ensure_addr_calls = 0u;
    launch_ble_test_name_status = ESP_OK;
    launch_ble_test_name_calls = 0u;
    memset(launch_ble_test_name, 0, sizeof(launch_ble_test_name));
    launch_ble_test_name_length = 0u;
    launch_ble_test_adv_fields_status = ESP_OK;
    launch_ble_test_adv_rsp_fields_status = ESP_OK;
    launch_ble_test_adv_rsp_fields_failures_remaining = 0u;
    launch_ble_test_adv_fields_calls = 0u;
    launch_ble_test_adv_rsp_fields_calls = 0u;
    memset(&launch_ble_test_adv_fields, 0, sizeof(launch_ble_test_adv_fields));
    memset(&launch_ble_test_adv_rsp_fields, 0, sizeof(launch_ble_test_adv_rsp_fields));
    memset(&launch_ble_test_adv_uuid, 0, sizeof(launch_ble_test_adv_uuid));
    memset(launch_ble_test_adv_name, 0, sizeof(launch_ble_test_adv_name));
    launch_ble_test_adv_name_length = 0u;
    launch_ble_test_adv_payload_length = 0u;
    launch_ble_test_adv_rsp_payload_length = 0u;
    memset(launch_ble_test_sync_call_order, 0, sizeof(launch_ble_test_sync_call_order));
    launch_ble_test_sync_call_order_count = 0u;
    launch_ble_test_log_count = 0u;
    memset(launch_ble_test_log_stage, 0, sizeof(launch_ble_test_log_stage));
    launch_ble_test_log_status = 0;
    memset(launch_ble_test_call_order, 0, sizeof(launch_ble_test_call_order));
    launch_ble_test_call_order_count = 0u;
    launch_ble_test_order_violation = 0;
    launch_ble_test_port_initialized = 0;
    memset(launch_ble_test_characteristic_flags, 0,
           sizeof(launch_ble_test_characteristic_flags));
    launch_ble_test_gatts_count_status = 0;
    launch_ble_test_gatts_add_status = 0;
    launch_ble_test_nimble_init_status = ESP_OK;
    launch_ble_test_nimble_enable_status = ESP_OK;
    launch_ble_test_nimble_port_stop_calls = 0u;
    launch_ble_test_nimble_port_deinit_calls = 0u;
    launch_ble_test_host_task_start_calls = 0u;
    launch_ble_test_nimble_port_stop_status = ESP_OK;
    launch_ble_test_nimble_port_stop_runs_host_task = 1;
    launch_ble_test_static_task_create_status = ESP_OK;
    launch_ble_test_static_task_create_calls = 0u;
    launch_ble_test_static_task_delete_calls = 0u;
    launch_ble_test_static_task_stack_depth = 0u;
    launch_ble_test_static_task_priority = 0u;
    launch_ble_test_static_task_core = -1;
    launch_ble_test_static_task_parameter = NULL;
    launch_ble_test_static_stack_buffer = NULL;
    launch_ble_test_static_task_buffer = NULL;
    launch_ble_test_static_task_handle_alive = 0;
    launch_ble_test_host_task_suspend_calls = 0u;
    launch_ble_test_host_task_suspended = 0;
    launch_ble_test_time_us = 1;
    launch_ble_test_timer_step_us = 0;
    launch_ble_test_mbuf_failures_remaining = 0u;
    launch_ble_test_att_mtu = 23u;
    launch_ble_test_mbuf_append_failures_remaining = 0u;
    launch_ble_test_mbuf_append_calls = 0u;
    launch_ble_test_mbuf_fail_on_append_call = 0u;
    launch_ble_test_mbuf_free_calls = 0u;
    launch_ble_test_indication_busy = false;
    launch_ble_test_competing_mbuf_failures = 0u;
    launch_ble_test_mbuf_requested = 0u;
    launch_ble_test_large_alloc_failures = 0u;
    launch_ble_test_infer_status = ESP_OK;
    launch_ble_test_inferred_addr_type = BLE_OWN_ADDR_RANDOM;
    launch_ble_test_infer_calls = 0u;
    launch_ble_test_infer_output_null = 0;
    memset(launch_ble_test_adv_addr_types, 0, sizeof(launch_ble_test_adv_addr_types));
    memset(launch_ble_test_adv_conn_modes, 0, sizeof(launch_ble_test_adv_conn_modes));
    memset(launch_ble_test_adv_disc_modes, 0, sizeof(launch_ble_test_adv_disc_modes));
    memset(launch_ble_test_adv_params_null, 0, sizeof(launch_ble_test_adv_params_null));
    launch_ble_test_adv_call_count = 0u;
    launch_ble_test_adv_status = ESP_OK;
    launch_ble_test_gap_callback = NULL;
    launch_ble_test_gap_context = NULL;
    launch_ble_test_host_task_fn = NULL;
    memset(launch_ble_test_access_callbacks, 0,
           sizeof(launch_ble_test_access_callbacks));
    memset(launch_ble_test_access_args, 0, sizeof(launch_ble_test_access_args));
}

static void test_esp_security_handoff_preserves_ordered_identity(void) {
    static const uint8_t identity[] = {1u, 2u, 3u, 4u, 5u, 6u};
    launch_ble_t ble;
    struct ble_gap_event connect;
    struct ble_gap_event enc_change;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];

    reset_esp_start_stubs();
    memcpy(launch_ble_test_conn_identity, identity, sizeof(identity));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));

    memset(&connect, 0, sizeof(connect));
    connect.type = BLE_GAP_EVENT_CONNECT;
    connect.connect.status = 0;
    connect.connect.conn_handle = 7u;
    memset(&enc_change, 0, sizeof(enc_change));
    enc_change.type = BLE_GAP_EVENT_ENC_CHANGE;
    enc_change.enc_change.status = 0;
    enc_change.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&connect, launch_ble_test_gap_context) == 0);
    assert(launch_ble_test_gap_callback(&enc_change, launch_ble_test_gap_context) == 0);
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, readback));

    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) == 7u);
    assert(!launch_ble_current_identity(&ble, readback));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_current_identity(&ble, readback));
    assert(memcmp(readback, identity, sizeof(identity)) == 0);
    assert(!ble.security_failed);
    assert(launch_ble_stop(&ble));
}

static void test_esp_stale_security_handoff_cannot_replace_identity(void) {
    static const uint8_t identity_a[] = {1u, 2u, 3u, 4u, 5u, 6u};
    static const uint8_t identity_b[] = {6u, 5u, 4u, 3u, 2u, 1u};
    launch_ble_t ble;
    struct ble_gap_event event;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];

    reset_esp_start_stubs();
    memcpy(launch_ble_test_conn_identity, identity_a, sizeof(identity_a));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_current_identity(&ble, readback));
    assert(memcmp(readback, identity_a, sizeof(identity_a)) == 0);

    launch_ble_test_conn_find_handle = 8u;
    memcpy(launch_ble_test_conn_identity, identity_b, sizeof(identity_b));
    event.enc_change.conn_handle = 8u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) == 7u);
    assert(launch_ble_current_identity(&ble, readback));
    assert(memcmp(readback, identity_a, sizeof(identity_a)) == 0);
    assert(!ble.security_failed);
    assert(launch_ble_stop(&ble));
}

static void test_esp_lifecycle_saturation_fails_closed_and_recovers_advertising(void) {
    static const uint8_t identity[] = {1u, 2u, 3u, 4u, 5u, 6u};
    launch_ble_t ble;
    struct ble_gap_event event;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    memcpy(launch_ble_test_conn_identity, identity, sizeof(identity));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_current_identity(&ble, readback));
    ble.tx_active[1u] = true;
    ble.tx_queue_count[1u] = 1u;

    event.type = BLE_GAP_EVENT_CONNECT;
    for (unsigned index = 0u; index < LAUNCH_BLE_LIFECYCLE_QUEUE_DEPTH; ++index) {
        event.connect.conn_handle = (uint16_t)(20u + index);
        assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    }
    assert(atomic_load_explicit(&ble.lifecycle_overflow, memory_order_acquire));
    assert(atomic_load_explicit(&ble.lifecycle_overflow_count, memory_order_relaxed) != 0u);

    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 27u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    launch_ble_test_adv_status = -1;
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, readback));
    assert(!ble.tx_active[1u] && ble.tx_queue_count[1u] == 0u);
    assert(ble.advertising_retry_pending);
    assert(launch_ble_test_adv_call_count >= 2u);

    /* The saturated normal queue still has to be discarded fail-closed after
       the dedicated disconnect handoff has been serviced. */
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, readback));

    launch_ble_test_adv_status = 0;
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.advertising_retry_pending);
    assert(launch_ble_test_adv_call_count >= 3u);
    assert(launch_ble_stop(&ble));
}

static void test_esp_disconnect_barrier_discards_pre_disconnect_records(void) {
    static const uint8_t identity[] = {1u, 2u, 3u, 4u, 5u, 6u};
    launch_ble_t ble;
    struct ble_gap_event event;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];

    reset_esp_start_stubs();
    memcpy(launch_ble_test_conn_identity, identity, sizeof(identity));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);

    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, readback));
    for (unsigned pump = 0u; pump < 4u; ++pump) {
        (void)launch_ble_indication_pump(&ble);
        assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
               LAUNCH_BLE_NO_CONNECTION);
        assert(!launch_ble_current_identity(&ble, readback));
    }
    assert(launch_ble_stop(&ble));
}

static void test_esp_same_handle_reconnect_rejects_old_generation(void) {
    static const uint8_t identity_a[] = {1u, 2u, 3u, 4u, 5u, 6u};
    static const uint8_t identity_b[] = {6u, 5u, 4u, 3u, 2u, 1u};
    launch_ble_t ble;
    struct ble_gap_event event;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];

    reset_esp_start_stubs();
    memcpy(launch_ble_test_conn_identity, identity_a, sizeof(identity_a));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);

    memcpy(launch_ble_test_conn_identity, identity_b, sizeof(identity_b));
    event.type = BLE_GAP_EVENT_CONNECT;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);

    assert(atomic_load_explicit(&ble.lifecycle_disconnect_head,
                                memory_order_acquire) == 2u);
    assert(atomic_load_explicit(&ble.lifecycle_head, memory_order_acquire) == 4u);
    assert(ble.lifecycle_record[2u].event == 1u);
    assert(ble.lifecycle_record[2u].connection == 7u);
    assert(ble.lifecycle_record[3u].event == 3u);
    assert(ble.lifecycle_record[0u].generation != 0u);
    assert(ble.lifecycle_record[2u].generation != 0u);
    assert(ble.lifecycle_record[2u].generation != ble.lifecycle_record[0u].generation);
    assert(ble.lifecycle_record[3u].generation == ble.lifecycle_record[2u].generation);
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, readback));
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) == 7u);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_current_identity(&ble, readback));
    assert(memcmp(readback, identity_b, sizeof(identity_b)) == 0);
    assert(launch_ble_stop(&ble));
}

static bool request_requires_current_identity(void *context, uint8_t characteristic,
                                              const uint8_t *data, size_t length) {
    launch_ble_t *ble = context;
    uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE];
    (void)characteristic;
    (void)data;
    (void)length;
    return launch_ble_current_identity(ble, identity);
}

static size_t make_authorization_packet(uint8_t *packet) {
    static const uint8_t threshold[] = {0xfa, 0x00};
    static const uint8_t magnitude[] = {40u, 0u};
    static const uint8_t power[] = {0u};
    static const uint8_t revision[] = {1u, 0u, 0u, 0u};
    const ops_ble_field_t fields[] = {
        {1u, OPS_BLE_WIRE_U16, sizeof(threshold), threshold},
        {2u, OPS_BLE_WIRE_U16, sizeof(magnitude), magnitude},
        {3u, OPS_BLE_WIRE_U8, sizeof(power), power},
        {4u, OPS_BLE_WIRE_U32, sizeof(revision), revision},
    };
    size_t packet_size = 0u;
    assert(ops_ble_encode(OPS_BLE_MSG_CONFIG_SET, 0u, 9u, fields,
                          sizeof(fields) / sizeof(fields[0]), packet,
                          OPS_BLE_MAX_MESSAGE, &packet_size) == OPS_BLE_OK);
    return packet_size;
}

static ops_ble_status_t send_authorization_packet(launch_ble_t *ble,
                                                   uint16_t transfer_id) {
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = make_authorization_packet(packet);
    bool complete = false;
    for (size_t offset = 0u; offset < packet_size; offset += 12u) {
        size_t length = packet_size - offset;
        if (length > 12u)
            length = 12u;
        uint8_t flags = (offset == 0u ? 1u : 0u) |
                        (offset + length == packet_size ? 2u : 0u);
        uint8_t frame[OPS_BLE_FRAGMENT_HEADER_SIZE + 12u];
        size_t frame_size = 0u;
        assert(ops_ble_fragment_encode(flags, transfer_id, (uint16_t)packet_size,
                                       (uint16_t)offset, packet + offset, length,
                                       frame, sizeof(frame), &frame_size) == OPS_BLE_OK);
        ops_ble_status_t status = launch_ble_receive_fragment(
            ble, 2u, frame, frame_size, 100u + offset, &complete);
        if (status != OPS_BLE_OK)
            return status;
    }
    assert(complete);
    return OPS_BLE_OK;
}

static void test_esp_request_hook_requires_ordered_security_handoff(void) {
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_init(&ble, request_requires_current_identity, &ble);
    assert(launch_ble_start(&ble));
    assert(send_authorization_packet(&ble, 20u) != OPS_BLE_OK);

    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(send_authorization_packet(&ble, 21u) != OPS_BLE_OK);
    assert(launch_ble_indication_pump(&ble));
    assert(send_authorization_packet(&ble, 22u) != OPS_BLE_OK);
    assert(launch_ble_indication_pump(&ble));
    assert(send_authorization_packet(&ble, 23u) == OPS_BLE_OK);
    assert(launch_ble_stop(&ble));
}

typedef struct {
    launch_ble_t *ble;
    int (*gap_callback)(struct ble_gap_event *, void *);
    void *gap_context;
    atomic_bool done;
} lifecycle_stress_args_t;

static void *emit_lifecycle_sequence(void *context) {
    lifecycle_stress_args_t *args = context;
    int (*gap_callback)(struct ble_gap_event *, void *) = args->gap_callback;
    void *gap_context = args->gap_context;
    struct ble_gap_event event;
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    for (unsigned iteration = 0u; iteration < 256u; ++iteration) {
        (void)gap_callback(&event, gap_context);
        event.type = BLE_GAP_EVENT_ENC_CHANGE;
        event.enc_change.status = 0;
        event.enc_change.conn_handle = 7u;
        (void)gap_callback(&event, gap_context);
        event.type = BLE_GAP_EVENT_DISCONNECT;
        event.disconnect.conn.conn_handle = 7u;
        (void)gap_callback(&event, gap_context);
        event.type = BLE_GAP_EVENT_CONNECT;
    }
    atomic_store_explicit(&args->done, true, memory_order_release);
    return NULL;
}

static void test_esp_lifecycle_handoff_survives_concurrent_producer_pump(void) {
    launch_ble_t ble;
    lifecycle_stress_args_t args;
    pthread_t thread;

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    args.ble = &ble;
    args.gap_callback = launch_ble_test_gap_callback;
    args.gap_context = launch_ble_test_gap_context;
    atomic_init(&args.done, false);
    assert(pthread_create(&thread, NULL, emit_lifecycle_sequence, &args) == 0);
    while (!atomic_load_explicit(&args.done, memory_order_acquire)) {
        (void)launch_ble_indication_pump(&ble);
        sched_yield();
    }
    assert(pthread_join(thread, NULL) == 0);
    for (unsigned pump = 0u; pump < 16u; ++pump)
        (void)launch_ble_indication_pump(&ble);
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, (uint8_t[LAUNCH_BLE_IDENTITY_SIZE]){0}));
    for (uint8_t characteristic = 0u;
         characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++characteristic) {
        assert(!ble.tx_active[characteristic]);
        assert(ble.tx_queue_count[characteristic] == 0u);
    }
    assert(launch_ble_stop(&ble));
}

static void test_esp_stale_disconnect_does_not_clear_active_session(void) {
    static const uint8_t identity[] = {1u, 2u, 3u, 4u, 5u, 6u};
    launch_ble_t ble;
    struct ble_gap_event event;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];
    unsigned advertising_calls;

    reset_esp_start_stubs();
    memcpy(launch_ble_test_conn_identity, identity, sizeof(identity));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_current_identity(&ble, readback));
    advertising_calls = launch_ble_test_adv_call_count;

    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 8u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(atomic_load_explicit(&ble.lifecycle_producer_handle,
                                memory_order_acquire) == 7u);
    assert(!launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) == 7u);
    assert(launch_ble_current_identity(&ble, readback));
    assert(memcmp(readback, identity, sizeof(identity)) == 0);
    assert(launch_ble_test_adv_call_count == advertising_calls);
    assert(launch_ble_stop(&ble));
}

static void test_esp_stale_disconnect_cannot_overwrite_valid_pending_disconnect(void) {
    static const uint8_t identity[] = {1u, 2u, 3u, 4u, 5u, 6u};
    launch_ble_t ble;
    struct ble_gap_event event;
    uint8_t readback[LAUNCH_BLE_IDENTITY_SIZE];
    unsigned advertising_calls;

    reset_esp_start_stubs();
    memcpy(launch_ble_test_conn_identity, identity, sizeof(identity));
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_ENC_CHANGE;
    event.enc_change.status = 0;
    event.enc_change.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_current_identity(&ble, readback));
    advertising_calls = launch_ble_test_adv_call_count;

    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.disconnect.conn.conn_handle = 8u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!launch_ble_current_identity(&ble, readback));
    assert(launch_ble_test_adv_call_count == advertising_calls + 1u);
    assert(launch_ble_stop(&ble));
}

static void test_esp_lifecycle_generation_wraps_and_resets(void) {
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    atomic_store_explicit(&ble.lifecycle_producer_generation, UINT32_MAX,
                          memory_order_relaxed);
    atomic_store_explicit(&ble.lifecycle_producer_handle, LAUNCH_BLE_NO_CONNECTION,
                          memory_order_relaxed);
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    /* The callback is registered only after start; use the normal setup. */
    assert(launch_ble_start(&ble));
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(ble.lifecycle_record[0u].generation == 1u);
    assert(atomic_load_explicit(&ble.lifecycle_producer_generation,
                               memory_order_acquire) == 1u);
    assert(launch_ble_stop(&ble));
    assert(atomic_load_explicit(&ble.lifecycle_producer_generation,
                               memory_order_acquire) == 0u);
    assert(atomic_load_explicit(&ble.lifecycle_producer_handle,
                               memory_order_acquire) == LAUNCH_BLE_NO_CONNECTION);
    assert(ble.lifecycle_active_generation == 0u);
    assert(!atomic_load_explicit(&ble.lifecycle_disconnect_pending,
                                 memory_order_acquire));
}

static void test_esp_start_initializes_port_before_gatt(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(!launch_ble_test_order_violation);
    assert(launch_ble_test_call_order_count >= 5u);
    assert(launch_ble_test_call_order[0] == LAUNCH_BLE_TEST_CALL_NIMBLE_INIT);
    assert(launch_ble_test_call_order[1] == LAUNCH_BLE_TEST_CALL_GAP_INIT);
    assert(launch_ble_test_call_order[2] == LAUNCH_BLE_TEST_CALL_GATT_INIT);
    assert(launch_ble_test_call_order[3] == LAUNCH_BLE_TEST_CALL_GATTS_COUNT);
    assert(launch_ble_test_call_order[4] == LAUNCH_BLE_TEST_CALL_GATTS_ADD);
    assert(launch_ble_test_static_task_create_calls == 1u);
    assert(launch_ble_test_static_task_stack_depth == NIMBLE_HS_STACK_SIZE);
    assert(launch_ble_test_static_task_priority == configMAX_PRIORITIES - 4u);
    assert(launch_ble_test_static_task_core == NIMBLE_CORE);
    assert(launch_ble_test_static_task_parameter == &ble);
    assert(launch_ble_test_static_stack_buffer != NULL);
    assert(launch_ble_test_static_task_buffer != NULL);
    assert(launch_ble_test_host_task_start_calls == 0u);
    assert(launch_ble_stop(&ble));
    assert(launch_ble_test_host_task_suspend_calls == 1u);
    assert(launch_ble_test_call_order[5] == LAUNCH_BLE_TEST_CALL_STORE_INIT);
    assert(launch_ble_test_call_order[6] == LAUNCH_BLE_TEST_CALL_HOST_STATIC_CREATE);
    assert(launch_ble_test_call_order[7] == LAUNCH_BLE_TEST_CALL_PORT_STOP);
    assert(launch_ble_test_call_order[8] == LAUNCH_BLE_TEST_CALL_HOST_DELETE);
    assert(launch_ble_test_call_order[9] == LAUNCH_BLE_TEST_CALL_PORT_DEINIT);
}

static void test_esp_static_task_creation_failure_deinitializes_immediately(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_test_static_task_create_status = -1;
    launch_ble_init(&ble, NULL, NULL);

    assert(!launch_ble_start(&ble));
    assert(launch_ble_test_static_task_create_calls == 1u);
    assert(launch_ble_test_host_task_start_calls == 0u);
    assert(!ble.sync_complete);
    assert(!ble.started);
    assert(launch_ble_test_nimble_port_stop_calls == 0u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(!launch_ble_test_static_task_handle_alive);
}

static void test_esp_static_host_task_stop_deletes_once(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(launch_ble_test_static_task_handle_alive);
    assert(launch_ble_stop(&ble));
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(launch_ble_test_static_task_delete_calls == 1u);
    assert(!launch_ble_test_static_task_handle_alive);
    assert(launch_ble_test_host_task_suspend_calls == 1u);

    assert(launch_ble_stop(&ble));
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(launch_ble_test_static_task_delete_calls == 1u);
}

static void test_esp_stop_error_force_deletes_before_deinit(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_test_nimble_port_stop_status = -1;
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(!launch_ble_stop(&ble));
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_host_task_suspend_calls == 0u);
    assert(launch_ble_test_static_task_delete_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(!launch_ble_test_static_task_handle_alive);
    assert(launch_ble_test_call_order[7] == LAUNCH_BLE_TEST_CALL_PORT_STOP);
    assert(launch_ble_test_call_order[8] == LAUNCH_BLE_TEST_CALL_HOST_DELETE);
    assert(launch_ble_test_call_order[9] == LAUNCH_BLE_TEST_CALL_PORT_DEINIT);

    assert(launch_ble_stop(&ble));
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(launch_ble_test_static_task_delete_calls == 1u);
}

static void test_esp_stop_timeout_force_deletes_before_deinit(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_test_nimble_port_stop_runs_host_task = 0;
    launch_ble_test_timer_step_us = 6000000;
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(!launch_ble_stop(&ble));
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_host_task_suspend_calls == 0u);
    assert(launch_ble_test_static_task_delete_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(!launch_ble_test_static_task_handle_alive);
    assert(launch_ble_test_call_order[7] == LAUNCH_BLE_TEST_CALL_PORT_STOP);
    assert(launch_ble_test_call_order[8] == LAUNCH_BLE_TEST_CALL_HOST_DELETE);
    assert(launch_ble_test_call_order[9] == LAUNCH_BLE_TEST_CALL_PORT_DEINIT);

    assert(launch_ble_stop(&ble));
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(launch_ble_test_static_task_delete_calls == 1u);
}

static void test_esp_registration_failure_deinitializes_without_host_task(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_test_gatts_count_status = -1;
    launch_ble_init(&ble, NULL, NULL);

    assert(!launch_ble_start(&ble));
    assert(!ble.started);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(launch_ble_test_nimble_port_stop_calls == 0u);
    assert(launch_ble_test_host_task_start_calls == 0u);
    assert(!launch_ble_test_port_initialized);
}

static void test_esp_registration_add_failure_deinitializes_without_host_task(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_test_gatts_add_status = -1;
    launch_ble_init(&ble, NULL, NULL);

    assert(!launch_ble_start(&ble));
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    assert(launch_ble_test_nimble_port_stop_calls == 0u);
    assert(launch_ble_test_host_task_start_calls == 0u);
}

static void test_esp_sync_uses_inferred_address_type_for_all_advertising(void) {
    launch_ble_t ble;
    struct ble_gap_event event;
    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(launch_ble_test_infer_calls == 1u);
    assert(!launch_ble_test_infer_output_null);
    assert(launch_ble_test_adv_call_count == 1u);
    assert(launch_ble_test_adv_addr_types[0] == BLE_OWN_ADDR_RANDOM);
    assert(launch_ble_test_gap_callback != NULL);

    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 1;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!launch_ble_indication_pump(&ble));
    assert(launch_ble_test_adv_call_count == 2u);
    assert(launch_ble_test_adv_addr_types[1] == BLE_OWN_ADDR_RANDOM);
    for (size_t index = 0u; index < launch_ble_test_adv_call_count; ++index) {
        assert(!launch_ble_test_adv_params_null[index]);
        assert(launch_ble_test_adv_conn_modes[index] == BLE_GAP_CONN_MODE_UND);
        assert(launch_ble_test_adv_disc_modes[index] == BLE_GAP_DISC_MODE_GEN);
    }
    assert(launch_ble_stop(&ble));
}

static void test_esp_sync_inference_failure_does_not_advertise(void) {
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_test_infer_status = -1;
    launch_ble_init(&ble, NULL, NULL);

    assert(!launch_ble_start(&ble));
    assert(ble.sync_complete);
    assert(ble.sync_failed);
    assert(launch_ble_test_infer_calls == 1u);
    assert(!launch_ble_test_infer_output_null);
    assert(launch_ble_test_adv_call_count == 0u);
    assert(launch_ble_test_nimble_port_stop_calls == 1u);
    assert(launch_ble_test_nimble_port_deinit_calls == 1u);
}

static void test_esp_advertising_payload_and_params_are_valid(void) {
    static const uint8_t expected_uuid[16] = {
        0x30u, 0x24u, 0x6bu, 0x5eu, 0x9du, 0x0au, 0x15u, 0x8fu,
        0x4eu, 0x4du, 0x6du, 0x7cu, 0x00u, 0x00u, 0x42u, 0x7au,
    };
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(launch_ble_test_ensure_addr_calls == 1u);
    assert(launch_ble_test_infer_calls == 1u);
    assert(launch_ble_test_sync_call_order_count >= 2u);
    assert(launch_ble_test_sync_call_order[0] == LAUNCH_BLE_TEST_SYNC_CALL_ENSURE_ADDR);
    assert(launch_ble_test_sync_call_order[1] == LAUNCH_BLE_TEST_SYNC_CALL_INFER_ADDR);
    assert(launch_ble_test_name_calls == 1u);
    assert(launch_ble_test_name_length == strlen("OPSLaunch"));
    assert(memcmp(launch_ble_test_name, "OPSLaunch", launch_ble_test_name_length) == 0);
    assert(launch_ble_test_adv_fields_calls == 1u);
    assert((launch_ble_test_adv_fields.flags &
            (BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP)) ==
           (BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP));
    assert(launch_ble_test_adv_fields.uuids128_is_complete);
    assert(launch_ble_test_adv_fields.num_uuids128 == 1u);
    assert(memcmp(launch_ble_test_adv_uuid.value, expected_uuid,
                  sizeof(expected_uuid)) == 0);
    assert(launch_ble_test_adv_payload_length <= 31u);
    assert(launch_ble_test_adv_rsp_fields_calls == 1u);
    assert(launch_ble_test_adv_rsp_fields.name_is_complete);
    assert(launch_ble_test_adv_name_length == strlen("OPSLaunch"));
    assert(memcmp(launch_ble_test_adv_name, "OPSLaunch", launch_ble_test_adv_name_length) == 0);
    assert(launch_ble_test_adv_rsp_payload_length <= 31u);
    assert(launch_ble_test_adv_call_count == 1u);
    assert(!launch_ble_test_adv_params_null[0]);
    assert(launch_ble_test_adv_conn_modes[0] == BLE_GAP_CONN_MODE_UND);
    assert(launch_ble_test_adv_disc_modes[0] == BLE_GAP_DISC_MODE_GEN);

    assert(launch_ble_stop(&ble));
}

static void test_esp_each_advertising_start_stage_failure_is_diagnostic_and_clean(void) {
    struct failure_case {
        const char *stage;
        int status;
        int *configured_status;
        unsigned expected_ensure_calls;
        unsigned expected_infer_calls;
        unsigned expected_name_calls;
        unsigned expected_adv_fields_calls;
        unsigned expected_adv_rsp_fields_calls;
        unsigned expected_adv_calls;
    };
    struct failure_case cases[] = {
        {"ensure-address", -101, &launch_ble_test_ensure_addr_status, 1u, 0u, 0u, 0u, 0u, 0u},
        {"infer-address", -102, &launch_ble_test_infer_status, 1u, 1u, 0u, 0u, 0u, 0u},
        {"name", -103, &launch_ble_test_name_status, 1u, 1u, 1u, 0u, 0u, 0u},
        {"advertising-fields", -104, &launch_ble_test_adv_fields_status, 1u, 1u, 1u, 1u, 0u, 0u},
        {"scan-response-fields", -105, &launch_ble_test_adv_rsp_fields_status, 1u, 1u, 1u, 1u, 1u, 0u},
        {"advertising-start", -106, &launch_ble_test_adv_status, 1u, 1u, 1u, 1u, 1u, 1u},
    };

    for (size_t index = 0u; index < sizeof(cases) / sizeof(cases[0]); ++index) {
        launch_ble_t ble;
        reset_esp_start_stubs();
        *cases[index].configured_status = cases[index].status;
        launch_ble_init(&ble, NULL, NULL);

        assert(!launch_ble_start(&ble));
        assert(ble.sync_complete);
        assert(ble.sync_failed);
        assert(launch_ble_test_log_count == 1u);
        assert(strcmp(launch_ble_test_log_stage, cases[index].stage) == 0);
        assert(launch_ble_test_log_status == cases[index].status);
        assert(launch_ble_test_ensure_addr_calls == cases[index].expected_ensure_calls);
        assert(launch_ble_test_infer_calls == cases[index].expected_infer_calls);
        assert(launch_ble_test_name_calls == cases[index].expected_name_calls);
        assert(launch_ble_test_adv_fields_calls == cases[index].expected_adv_fields_calls);
        assert(launch_ble_test_adv_rsp_fields_calls == cases[index].expected_adv_rsp_fields_calls);
        assert(launch_ble_test_adv_call_count == cases[index].expected_adv_calls);
        assert(launch_ble_test_nimble_port_stop_calls == 1u);
        assert(launch_ble_test_nimble_port_deinit_calls == 1u);
    }
}

static void test_esp_name_scan_response_failure_retries_before_advertising(void) {
    static const uint8_t name[] = "Kitchen sensor";
    launch_ble_t ble;
    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    const unsigned prior_rsp_calls = launch_ble_test_adv_rsp_fields_calls;
    const unsigned prior_adv_calls = launch_ble_test_adv_call_count;
    launch_ble_test_adv_rsp_fields_failures_remaining = 1u;
    assert(!launch_ble_set_device_name(&ble, name, sizeof(name) - 1u));
    assert(ble.advertising_name_update_pending);
    assert(!ble.advertising_retry_pending);
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.advertising_name_update_pending);
    assert(!ble.advertising_retry_pending);
    assert(launch_ble_test_adv_rsp_fields_calls == prior_rsp_calls + 2u);
    assert(launch_ble_test_adv_call_count == prior_adv_calls);
    assert(launch_ble_test_adv_name_length == sizeof(name) - 1u);
    assert(memcmp(launch_ble_test_adv_name, name, sizeof(name) - 1u) == 0);
    assert(launch_ble_stop(&ble));
}

static void test_esp_connected_name_retry_does_not_restart_advertising(void) {
    static const uint8_t name[] = "Connected sensor";
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) == 7u);

    const unsigned prior_adv_calls = launch_ble_test_adv_call_count;
    const unsigned prior_rsp_calls = launch_ble_test_adv_rsp_fields_calls;
    launch_ble_test_adv_rsp_fields_failures_remaining = 1u;
    assert(!launch_ble_set_device_name(&ble, name, sizeof(name) - 1u));
    assert(ble.advertising_name_update_pending);
    assert(!ble.advertising_retry_pending);
    assert(launch_ble_indication_pump(&ble));
    /* NimBLE may reject scan-response updates while advertising. Defer the
       retry until the normal disconnect transition instead of spinning or
       restarting connectable advertising on the live connection. */
    assert(ble.advertising_name_update_pending);
    assert(launch_ble_test_adv_call_count == prior_adv_calls);
    assert(launch_ble_test_adv_rsp_fields_calls == prior_rsp_calls + 1u);

    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.connection_handle, memory_order_acquire) ==
           LAUNCH_BLE_NO_CONNECTION);
    assert(!ble.advertising_name_update_pending);
    assert(launch_ble_test_adv_call_count == prior_adv_calls + 1u);
    assert(launch_ble_test_adv_rsp_fields_calls == prior_rsp_calls + 2u);
    assert(launch_ble_stop(&ble));
}

static void test_esp_notify_completion_is_deferred_to_public_pump(void) {
    static const uint8_t message[] = "abcdefghijklmnopqrstuvwxy";
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_test_notify_sync_completion = 1;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));

    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_publish(&ble, 1u, message, sizeof(message) - 1u));
    assert(launch_ble_test_notify_max_callback_depth == 1u);

    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 3u);
    assert(launch_ble_test_notify_payload_lengths[0] == 20u);
    assert(launch_ble_test_notify_payload_lengths[1] == 20u);
    assert(launch_ble_test_notify_payload_lengths[2] == 9u);
    assert(launch_ble_test_notify_payloads[0][6] == 0u);
    assert(launch_ble_test_notify_payloads[1][6] == 12u);
    assert(launch_ble_test_notify_payloads[2][6] == 24u);
    assert(memcmp(launch_ble_test_notify_payloads[0] + 8u, message, 12u) == 0);
    assert(memcmp(launch_ble_test_notify_payloads[1] + 8u, message + 12u, 12u) == 0);
    assert(memcmp(launch_ble_test_notify_payloads[2] + 8u, message + 24u, 1u) == 0);
    assert(!ble.tx_active[1u]);
    assert(launch_ble_stop(&ble));
}

static void connect_test_ble(launch_ble_t *ble, uint16_t connection) {
    struct ble_gap_event connect;
    memset(&connect, 0, sizeof(connect));
    connect.type = BLE_GAP_EVENT_CONNECT;
    connect.connect.status = 0;
    connect.connect.conn_handle = connection;
    assert(launch_ble_test_gap_callback(&connect, launch_ble_test_gap_context) == 0);
    struct ble_gap_event subscribe;
    memset(&subscribe, 0, sizeof(subscribe));
    subscribe.type = BLE_GAP_EVENT_SUBSCRIBE;
    subscribe.subscribe.attr_handle = 101u;
    subscribe.subscribe.conn_handle = connection;
    subscribe.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&subscribe, launch_ble_test_gap_context) == 0);
    /* Owner-loop ordering: CONNECT and CCCD subscription may both arrive
       before the first pump, but the queued records apply in that order. */
    assert(launch_ble_indication_pump(ble));
    assert(launch_ble_indication_pump(ble));
}

static void subscribe_test_ble_channel4(launch_ble_t *ble, uint16_t connection) {
    struct ble_gap_event subscribe;
    memset(&subscribe, 0, sizeof(subscribe));
    subscribe.type = BLE_GAP_EVENT_SUBSCRIBE;
    subscribe.subscribe.attr_handle = 104u;
    subscribe.subscribe.conn_handle = connection;
    subscribe.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&subscribe, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(ble));
}

static void test_outbound_fragment_uses_negotiated_mtu(void) {
    static const uint16_t mtus[] = {23u, 185u, 247u};
    uint8_t raw[600] = {0};
    for (size_t test = 0; test < sizeof(mtus)/sizeof(mtus[0]); ++test) {
        launch_ble_t ble;
        reset_esp_start_stubs();
        launch_ble_test_indicate_payload_count = 0u;
        launch_ble_test_att_mtu = mtus[test];
        launch_ble_test_indicate_status = 0;
        launch_ble_init(&ble, NULL, NULL);
        assert(launch_ble_start(&ble));
        connect_test_ble(&ble, 7u);
        assert(launch_ble_publish(&ble, 3u, raw, sizeof(raw)));
        assert(launch_ble_test_indicate_payload_lengths[0] == mtus[test] - 3u);
        assert(launch_ble_test_mbuf_requested == mtus[test] - 3u + 14u);
        assert(launch_ble_stop(&ble));
    }
}

static void test_large_pool_exhaustion_falls_back_without_restarting_transfer(void) {
    launch_ble_t ble; uint8_t raw[600] = {0}; struct ble_gap_event event = {0};
    reset_esp_start_stubs(); launch_ble_test_att_mtu = 247u;
    launch_ble_test_indicate_status = 0; launch_ble_test_indicate_payload_count = 0;
    launch_ble_init(&ble, NULL, NULL); assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u); launch_ble_test_large_alloc_failures = 1u;
    assert(launch_ble_publish(&ble, 3u, raw, sizeof(raw)));
    assert(launch_ble_test_indicate_payload_lengths[0] == 20u);
    uint16_t transfer = ble.tx_transfer_id[3u]; assert(ble.tx_offset[3u] == 12u);
    event.type = BLE_GAP_EVENT_NOTIFY_TX; event.notify_tx.conn_handle = 7u;
    event.notify_tx.attr_handle = 103u; event.notify_tx.status = BLE_HS_EDONE;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_indicate_payload_lengths[1] == 244u);
    assert(ble.tx_offset[3u] == 248u && ble.tx_transfer_id[3u] == transfer);
    assert(launch_ble_stop(&ble));
}

static void test_result_priority_expires_without_stalling_raw_indication(void) {
    launch_ble_t ble; uint8_t raw[600] = {0}, shot[136] = {0};
    struct ble_gap_event event = {0};
    reset_esp_start_stubs(); launch_ble_test_indicate_status = 0;
    launch_ble_test_indicate_payload_count = 0;
    launch_ble_init(&ble, NULL, NULL); assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u); subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_publish(&ble, 3u, raw, sizeof(raw)));
    assert(launch_ble_publish(&ble, 4u, shot, sizeof(shot)));
    event.type = BLE_GAP_EVENT_NOTIFY_TX; event.notify_tx.conn_handle = 7u;
    event.notify_tx.attr_handle = 103u; event.notify_tx.status = BLE_HS_EDONE;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_indicate_payload_count == 1u);
    /* A result retry due after the priority deadline must not prevent the
       already-confirmed raw indication from progressing when priority ends. */
    launch_ble_test_time_us = 1990000;
    launch_ble_test_mbuf_failures_remaining = 1u;
    event.notify_tx.attr_handle = 104u; event.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.tx_retry_pending[4u]);
    launch_ble_test_time_us = 2000001;
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_indicate_payload_count == 2u);
    assert(ble.tx_active[4u]);
    assert(launch_ble_stop(&ble));
}

static void test_mtu_frames_and_result_priority_with_raw_reply(void) {
    static const uint16_t mtus[] = {23u, 185u, 247u};
    uint8_t raw[600], shot[136], restored[OPS_BLE_MAX_MESSAGE];
    for (size_t i = 0; i < sizeof(raw); ++i) raw[i] = (uint8_t)(i * 17u);
    for (size_t i = 0; i < sizeof(shot); ++i) shot[i] = (uint8_t)(i * 13u);
    for (size_t test = 0; test < sizeof(mtus)/sizeof(mtus[0]); ++test) {
        launch_ble_t ble;
        struct ble_gap_event event = {0};
        reset_esp_start_stubs();
        launch_ble_test_indicate_payload_count = 0u;
        launch_ble_test_att_mtu = mtus[test];
        launch_ble_test_indicate_status = 0;
        launch_ble_init(&ble, NULL, NULL);
        assert(launch_ble_start(&ble));
        connect_test_ble(&ble, 7u);
        subscribe_test_ble_channel4(&ble, 7u);
        assert(launch_ble_publish(&ble, 3u, raw, sizeof(raw)));
        assert(launch_ble_test_indicate_payload_count == 1u);
        assert(launch_ble_publish(&ble, 4u, shot, sizeof(shot)));
        size_t chunk = mtus[test] == 23u ? 12u : (size_t)mtus[test] - 11u;
        assert(ble.tx_offset[4u] == (chunk < sizeof(shot) ? chunk : sizeof(shot)));
        event.type = BLE_GAP_EVENT_NOTIFY_TX;
        event.notify_tx.conn_handle = 7u;
        event.notify_tx.attr_handle = 103u;
        event.notify_tx.status = BLE_HS_EDONE;
        assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
        (void)launch_ble_indication_pump(&ble);
        assert(launch_ble_test_indicate_payload_count == 1u);
        assert(ble.indication_active && ble.indication_retry_pending);
        event.notify_tx.attr_handle = 104u;
        event.notify_tx.status = 0;
        for (unsigned steps = 0; ble.tx_active[4u] && steps < 40u; ++steps) {
            assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
            (void)launch_ble_indication_pump(&ble);
        }
        assert(!ble.tx_active[4u]);
        assert(ble.tx_completed_transfer_id[4u] == ble.tx_transfer_id[4u]);
        assert(launch_ble_test_indicate_payload_count == 1u);
        assert(launch_ble_indication_pump(&ble));
        event.notify_tx.attr_handle = 103u;
        event.notify_tx.status = BLE_HS_EDONE;
        for (unsigned steps = 0; ble.indication_active && steps < 80u; ++steps) {
            assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
            (void)launch_ble_indication_pump(&ble);
        }
        assert(!ble.indication_active);
        ops_ble_reassembler_t reassembler;
        ops_ble_reassembler_init(&reassembler);
        size_t length = 0u; bool complete = false;
        for (unsigned i = 0; i < launch_ble_test_indicate_payload_count; ++i) {
            assert(launch_ble_test_indicate_payload_lengths[i] <= mtus[test] - 3u);
            assert(ops_ble_reassembler_feed(&reassembler, launch_ble_test_indicate_payloads[i],
                launch_ble_test_indicate_payload_lengths[i], i, restored, sizeof(restored),
                &length, &complete) == OPS_BLE_OK);
        }
        assert(complete && length == sizeof(raw) && memcmp(restored, raw, length) == 0);
        assert(launch_ble_stop(&ble));
    }
}

static void test_raw_competition_does_not_exhaust_result_at_offset_120(void) {
    launch_ble_t ble;
    uint8_t raw[600] = {0}, shot[136] = {0};
    struct ble_gap_event event = {0};
    reset_esp_start_stubs();
    launch_ble_test_indicate_payload_count = 0u;
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_publish(&ble, 3u, raw, sizeof(raw)));
    assert(launch_ble_publish(&ble, 4u, shot, sizeof(shot)));
    event.type = BLE_GAP_EVENT_NOTIFY_TX;
    event.notify_tx.conn_handle = 7u;
    event.notify_tx.attr_handle = 104u;
    event.notify_tx.status = 0;
    while (ble.tx_offset[4u] < 120u) {
        assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
        assert(launch_ble_indication_pump(&ble));
    }
    assert(ble.tx_offset[4u] == 120u);
    /* The confirmed raw indication has released its buffer. If its next
       fragment starts, the simulated shared pool rejects eight allocations,
       exactly reproducing the observed terminal failure. */
    launch_ble_test_indication_busy = false;
    event.notify_tx.attr_handle = 103u;
    event.notify_tx.status = BLE_HS_EDONE;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    launch_ble_test_competing_mbuf_failures = 8u;
    assert(launch_ble_test_indicate_payload_count == 1u);
    assert(!launch_ble_test_indication_busy);
    event.notify_tx.attr_handle = 104u;
    event.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.tx_offset[4u] == 132u && ble.tx_active[4u]);
    assert(launch_ble_test_competing_mbuf_failures == 8u);
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.tx_active[4u]);
    assert(ble.tx_completed_transfer_id[4u] == ble.tx_transfer_id[4u]);
    assert(launch_ble_stop(&ble));
}

static void test_failed_mbuf_append_frees_and_retries_result(void) {
    launch_ble_t ble;
    uint8_t shot[136] = {0};
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_test_att_mtu = 247u;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    launch_ble_test_mbuf_fail_on_append_call = launch_ble_test_mbuf_append_calls + 2u;
    assert(launch_ble_publish(&ble, 4u, shot, sizeof(shot)));
    assert(launch_ble_test_mbuf_free_calls == 1u);
    assert(ble.tx_retry_pending[4u] && ble.tx_offset[4u] == 0u);
    launch_ble_test_time_us = 51000;
    assert(launch_ble_indication_pump(&ble));
    assert(ble.tx_offset[4u] == sizeof(shot));
    assert(launch_ble_stop(&ble));
}

static void test_result_immediate_transport_failure_records_failed_transfer(void) {
    launch_ble_t ble; launch_ble_delivery_t delivery;
    uint8_t shot[136] = {0}; struct ble_gap_event event = {0};
    reset_esp_start_stubs(); launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL); assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u); subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 4u, shot, sizeof(shot), 0u, 5000000u, &delivery));
    launch_ble_test_indicate_status = -42;
    event.type = BLE_GAP_EVENT_NOTIFY_TX; event.notify_tx.conn_handle = 7u;
    event.notify_tx.attr_handle = 104u; event.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.tx_active[4u]);
    assert(ble.tx_failed_transfer_id[4u] == delivery.transfer_id);
    assert(launch_ble_delivery_poll(&ble, &delivery, 1u) == LAUNCH_BLE_DELIVERY_ERROR);
    assert(launch_ble_stop(&ble));
}

/* Optional proof fixture: real C raw replies traverse the production BLE
   indication arbiter; Swift consumes the resulting variable-sized frames. */
static void emit_full_capture_cross_language_frames(void) {
    const char *capture_path = getenv("OPS_FRAMING_CAPTURE_FIXTURE");
    const char *output_dir = getenv("OPS_FRAMING_PROOF_ROOT");
    if (capture_path == NULL || output_dir == NULL) return;
    static uint8_t capture[OPS_RAW_CAPTURE_MAX_BYTES];
    FILE *in = fopen(capture_path, "rb"); assert(in != NULL);
    assert(fread(capture, 1u, sizeof(capture), in) == sizeof(capture));
    assert(fgetc(in) == EOF && fclose(in) == 0);
    uint32_t crc = ops_raw_crc32(capture, sizeof(capture));
    const uint16_t mtus[] = {23u, 185u, 247u};
    for (size_t index = 0; index < sizeof(mtus)/sizeof(mtus[0]); ++index) {
        char path[1024];
        assert(snprintf(path, sizeof(path), "%s/frames-%u.bin", output_dir,
                        (unsigned)mtus[index]) > 0);
        FILE *out = fopen(path, "wb"); assert(out != NULL);
        launch_ble_t ble;
        reset_esp_start_stubs(); launch_ble_test_att_mtu = mtus[index];
        launch_ble_test_indicate_status = 0;
        launch_ble_init(&ble, NULL, NULL); assert(launch_ble_start(&ble));
        connect_test_ble(&ble, 7u);
        for (uint32_t offset = 0; offset < sizeof(capture); offset += OPS_RAW_CAPTURE_CHUNK_BYTES) {
            ops_raw_reply_t reply = {0}; uint8_t wire[OPS_BLE_MAX_MESSAGE]; size_t wire_size = 0u;
            reply.op = OPS_RAW_READ; reply.status = OPS_RAW_OK; reply.enabled = true;
            reply.token = 99u; reply.sequence = 42u; reply.completed_at_us = UINT64_C(987654321);
            reply.total = sizeof(capture); reply.crc32 = crc; reply.offset = offset;
            reply.chunk_length = (uint16_t)(sizeof(capture) - offset < OPS_RAW_CAPTURE_CHUNK_BYTES ?
                sizeof(capture) - offset : OPS_RAW_CAPTURE_CHUNK_BYTES);
            reply.state = OPS_RAW_HOLD_DOWNLOADING; reply.version = 1u;
            memcpy(reply.chunk, capture + offset, reply.chunk_length);
            assert(ops_raw_service_encode_reply(&reply, offset / OPS_RAW_CAPTURE_CHUNK_BYTES + 1u,
                                                wire, sizeof(wire), &wire_size));
            launch_ble_test_indicate_payload_count = 0u;
            assert(launch_ble_publish(&ble, 3u, wire, wire_size));
            struct ble_gap_event event = {0}; event.type = BLE_GAP_EVENT_NOTIFY_TX;
            event.notify_tx.conn_handle = 7u; event.notify_tx.attr_handle = 103u;
            event.notify_tx.status = BLE_HS_EDONE;
            for (unsigned steps = 0; ble.indication_active && steps < 80u; ++steps) {
                assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
                (void)launch_ble_indication_pump(&ble);
            }
            assert(!ble.indication_active && launch_ble_test_indicate_payload_count > 0u);
            for (unsigned i = 0; i < launch_ble_test_indicate_payload_count; ++i) {
                unsigned length = launch_ble_test_indicate_payload_lengths[i];
                uint8_t le[2] = {(uint8_t)length, (uint8_t)(length >> 8u)};
                assert(fwrite(le, 1u, 2u, out) == 2u);
                assert(fwrite(launch_ble_test_indicate_payloads[i], 1u, length, out) == length);
            }
            const uint8_t end[2] = {0u, 0u}; assert(fwrite(end, 1u, 2u, out) == 2u);
        }
        assert(fclose(out) == 0); assert(launch_ble_stop(&ble));
    }
}

static void test_cccd_diagnostics_are_deferred_and_preserve_store_policy(void) {
    launch_ble_t ble;
    struct ble_gap_event subscription = {0};
    union ble_store_value value = {0};
    struct ble_store_status_event overflow = {0};
    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscription.type = BLE_GAP_EVENT_SUBSCRIBE;
    subscription.subscribe.conn_handle = 7u;
    subscription.subscribe.attr_handle = 105u;
    subscription.subscribe.reason = 1u;
    subscription.subscribe.prev_notify = 0u;
    subscription.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&subscription, launch_ble_test_gap_context) == 0);
    uint8_t tail = atomic_load(&ble.lifecycle_tail);
    assert(ble.lifecycle_record[tail].attribute_handle == 105u);
    assert(ble.lifecycle_record[tail].subscription_reason == 1u);
    assert(ble.lifecycle_record[tail].subscription_flags == 2u);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.subscribed[5u]);
    value.cccd.chr_val_handle = 105u;
    overflow.event_code = BLE_STORE_EVENT_OVERFLOW;
    overflow.overflow.obj_type = BLE_STORE_OBJ_TYPE_CCCD;
    overflow.overflow.value = &value;
    launch_ble_test_store_status_result = 42;
    launch_ble_test_store_status_calls = 0;
    assert(ble_hs_cfg.store_status_cb(&overflow, NULL) == 42);
    assert(launch_ble_test_store_status_calls == 1u);
    assert(atomic_load(&ble.cccd_overflow_count) == 1u);
    assert(atomic_load(&ble.cccd_overflow_last_attr) == 105u);
    assert(atomic_load(&ble.cccd_overflow_last_status) == 42);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.cccd_overflow_reported == 1u);
    assert(launch_ble_stop(&ble));
}

static void test_result_channel4_fragment_lifecycle_is_bounded_and_observable(void) {
    static const size_t message_lengths[] = {80u, 124u};
    for (size_t case_index = 0u;
         case_index < sizeof(message_lengths) / sizeof(message_lengths[0]);
         ++case_index) {
        launch_ble_t ble;
        launch_ble_delivery_t delivery;
        struct ble_gap_event completion;
        uint8_t message[124u];
        memset(message, (int)(0x40u + case_index), sizeof(message));
        reset_esp_start_stubs();
        launch_ble_test_indicate_status = 0;
        launch_ble_init(&ble, NULL, NULL);
        assert(launch_ble_start(&ble));
        connect_test_ble(&ble, 7u);
        subscribe_test_ble_channel4(&ble, 7u);
        size_t length = message_lengths[case_index];
        assert(launch_ble_delivery_begin(&ble, 4u, message, length,
                                         100u, 5000000u, &delivery));
        assert(delivery.state == LAUNCH_BLE_DELIVERY_PENDING);
        unsigned expected_fragments = (unsigned)((length + 11u) / 12u);
        assert(expected_fragments == (case_index == 0u ? 7u : 11u));
        memset(&completion, 0, sizeof(completion));
        completion.type = BLE_GAP_EVENT_NOTIFY_TX;
        completion.notify_tx.attr_handle = 104u;
        completion.notify_tx.conn_handle = 7u;
        completion.notify_tx.status = 0;
        for (unsigned fragment = 1u; fragment < expected_fragments; ++fragment) {
            assert(launch_ble_test_gap_callback(&completion,
                                                launch_ble_test_gap_context) == 0);
            assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
                   LAUNCH_BLE_DELIVERY_PENDING);
        }
        assert(launch_ble_test_gap_callback(&completion,
                                            launch_ble_test_gap_context) == 0);
        assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
               LAUNCH_BLE_DELIVERY_COMPLETE);
        assert(launch_ble_test_notify_payload_count == expected_fragments);
        assert(ble.result_tx_attempt_count == expected_fragments);
        assert(ble.result_tx_last_notify_status == 0);
        assert(ble.tx_completed_transfer_id[4u] == delivery.transfer_id);
        assert(!ble.tx_active[4u]);
        assert(launch_ble_stop(&ble));
    }

    launch_ble_t ble;
    launch_ble_delivery_t delivery;
    struct ble_gap_event completion;
    uint8_t message[80u];
    memset(message, 0x5au, sizeof(message));
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 4u, message, sizeof(message),
                                     100u, 5000000u, &delivery));
    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 104u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = -1;
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_ERROR);
    assert(ble.tx_failed_transfer_id[4u] == delivery.transfer_id);
    assert(!ble.tx_active[4u]);
    assert(launch_ble_stop(&ble));

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 4u, message, sizeof(message),
                                     100u, 5000000u, &delivery));
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_PENDING);
    assert(ble.tx_active[4u]);
    assert(ble.tx_completed_transfer_id[4u] != delivery.transfer_id);
    assert(launch_ble_stop(&ble));
}

static void test_result_channel4_mbuf_pressure_defers_exact_fragment(void) {
    static const uint8_t message[] = "abcdefghijklmnopqrstuvwxy";
    launch_ble_t ble;
    launch_ble_delivery_t delivery;
    struct ble_gap_event completion;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 4u, message, sizeof(message) - 1u,
                                     100u, 5000000u, &delivery));
    assert(delivery.state == LAUNCH_BLE_DELIVERY_PENDING);
    assert(ble.tx_offset[4u] == 12u);

    launch_ble_test_mbuf_failures_remaining = 1u;
    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 104u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_PENDING);
    assert(ble.tx_active[4u]);
    assert(ble.tx_offset[4u] == 12u);
    assert(ble.tx_retry_pending[4u]);
    assert(launch_ble_test_notify_payload_count == 1u);

    launch_ble_test_time_us = 49000;
    assert(!launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 1u);
    launch_ble_test_time_us = 51000;
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 2u);
    assert(ble.tx_offset[4u] == 24u);
    assert(!ble.tx_retry_pending[4u]);

    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 3u);
    assert(ble.tx_offset[4u] == sizeof(message) - 1u);
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.tx_active[4u]);
    assert(ble.tx_completed_transfer_id[4u] == delivery.transfer_id);
    assert(launch_ble_delivery_poll(&ble, &delivery, 51000u) ==
           LAUNCH_BLE_DELIVERY_COMPLETE);
    assert(launch_ble_stop(&ble));
}

static void test_result_channel4_mbuf_pressure_is_bounded_and_cancellable(void) {
    static const uint8_t message[] = "abcdefghijklmnopqrstuvwxy";
    launch_ble_t ble;
    launch_ble_delivery_t delivery;
    struct ble_gap_event completion;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 4u, message, sizeof(message) - 1u,
                                     100u, 5000000u, &delivery));
    launch_ble_test_mbuf_failures_remaining = LAUNCH_BLE_TX_RETRY_MAX_ATTEMPTS;
    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 104u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_PENDING);
    for (unsigned retry = 1u; retry < LAUNCH_BLE_TX_RETRY_MAX_ATTEMPTS; ++retry) {
        launch_ble_test_time_us = (long long)(50001u * retry);
        assert(launch_ble_indication_pump(&ble));
        if (retry + 1u < LAUNCH_BLE_TX_RETRY_MAX_ATTEMPTS) {
            assert(ble.tx_active[4u]);
            assert(ble.tx_retry_pending[4u]);
        }
    }
    assert(!ble.tx_active[4u]);
    assert(!ble.tx_retry_pending[4u]);
    assert(ble.tx_failed_transfer_id[4u] == delivery.transfer_id);
    assert(launch_ble_test_notify_payload_count == 1u);
    assert(launch_ble_delivery_poll(&ble, &delivery, 400008u) ==
           LAUNCH_BLE_DELIVERY_ERROR);

    /* A disconnect/stop clears all deferred state before a later connection. */
    launch_ble_init(&ble, NULL, NULL);
    ble.tx_retry_pending[4u] = true;
    ble.tx_active[4u] = true;
    assert(launch_ble_stop(&ble));
    assert(!ble.tx_retry_pending[4u]);
    assert(!ble.tx_active[4u]);
}

static void test_result_channel4_unsubscribe_cancels_deferred_transfer(void) {
    static const uint8_t message[] = "abcdefghijklmnopqrstuvwxy";
    launch_ble_t ble;
    launch_ble_delivery_t delivery;
    struct ble_gap_event completion;
    struct ble_gap_event unsubscribe;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    subscribe_test_ble_channel4(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 4u, message, sizeof(message) - 1u,
                                     100u, 5000000u, &delivery));
    assert(delivery.state == LAUNCH_BLE_DELIVERY_PENDING);
    assert(ble.tx_offset[4u] == 12u);

    /* The continuation has been accepted by the owner but its mbuf
       allocation is deferred.  An unsubscribe must cancel this exact
       immutable offset before the retry deadline becomes eligible. */
    launch_ble_test_mbuf_failures_remaining = 1u;
    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 104u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&completion,
                                        launch_ble_test_gap_context) == 0);
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_PENDING);
    assert(ble.tx_retry_pending[4u]);
    unsigned payloads_before_cancel = launch_ble_test_notify_payload_count;
    uint16_t transfer_id = delivery.transfer_id;

    memset(&unsubscribe, 0, sizeof(unsubscribe));
    unsubscribe.type = BLE_GAP_EVENT_SUBSCRIBE;
    unsubscribe.subscribe.attr_handle = 104u;
    unsubscribe.subscribe.conn_handle = 7u;
    unsubscribe.subscribe.cur_notify = 0u;
    assert(launch_ble_test_gap_callback(&unsubscribe,
                                        launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.subscribed[4u]);
    assert(!ble.tx_active[4u]);
    assert(!ble.tx_retry_pending[4u]);
    assert(ble.tx_failed_transfer_id[4u] == transfer_id);
    assert(ble.result_tx_last_notify_status == INT_MIN);

    launch_ble_test_time_us = 51000;
    assert(!launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == payloads_before_cancel);
    assert(launch_ble_delivery_poll(&ble, &delivery, 51000u) ==
           LAUNCH_BLE_DELIVERY_OFFLINE);

    /* Resubscription cannot revive the cancelled transfer. */
    subscribe_test_ble_channel4(&ble, 7u);
    assert(!ble.tx_active[4u]);
    assert(!ble.tx_retry_pending[4u]);
    assert(launch_ble_test_notify_payload_count == payloads_before_cancel);
    assert(launch_ble_stop(&ble));
}

static void test_esp_status_replays_once_on_first_subscription(void) {
    static const uint8_t message[] = "retained-status-boot-value";
    launch_ble_t ble;
    launch_ble_delivery_t delivery;
    struct ble_gap_event event;
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_delivery_begin(&ble, 1u, message, sizeof(message) - 1u,
                                     100u, 5000000u, &delivery));
    assert(delivery.state == LAUNCH_BLE_DELIVERY_OFFLINE);
    assert(ble.latest_length[1u] == sizeof(message) - 1u);
    assert(launch_ble_test_notify_payload_count == 0u);

    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.attr_handle = 101u;
    event.subscribe.conn_handle = 7u;
    event.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 1u);
    assert(launch_ble_test_notify_payload_lengths[0u] == 20u);
    assert(memcmp(launch_ble_test_notify_payloads[0u] + 8u, message, 12u) == 0);

    event.type = BLE_GAP_EVENT_NOTIFY_TX;
    event.notify_tx.attr_handle = 101u;
    event.notify_tx.conn_handle = 7u;
    event.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 2u);
    assert(launch_ble_test_notify_payload_lengths[1u] == 20u);
    assert(memcmp(launch_ble_test_notify_payloads[1u] + 8u, message + 12u, 12u) == 0);
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 3u);
    assert(launch_ble_test_notify_payload_lengths[2u] == 10u);
    assert(memcmp(launch_ble_test_notify_payloads[2u] + 8u, message + 24u, 2u) == 0);
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!ble.tx_active[1u]);

    /* Duplicate subscription does not replay the retained value again. */
    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 3u);

    /* Unsubscribe suppresses delivery and leaves the retained value readable. */
    event.subscribe.cur_notify = 0u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_delivery_begin(&ble, 1u, message, sizeof(message) - 1u,
                                     100u, 5000000u, &delivery));
    assert(delivery.state == LAUNCH_BLE_DELIVERY_OFFLINE);
    assert(launch_ble_test_notify_payload_count == 3u);
    assert(launch_ble_stop(&ble));
}

static void test_esp_device_info_is_read_only_and_does_not_replay_on_subscription(void) {
    static const uint8_t message[] = "retained-device-info";
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    assert((launch_ble_test_characteristic_flags[0] & BLE_GATT_CHR_F_READ) != 0u);
    assert((launch_ble_test_characteristic_flags[0] & BLE_GATT_CHR_F_NOTIFY) == 0u);
    assert(launch_ble_test_characteristic_flags[1] ==
           (BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC));
    assert(launch_ble_test_characteristic_flags[2] ==
           (BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_INDICATE |
            BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_WRITE_ENC));
    assert(launch_ble_test_characteristic_flags[3] ==
           (BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_INDICATE | BLE_GATT_CHR_F_WRITE_ENC));
    assert(launch_ble_test_characteristic_flags[4] ==
           (BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC));
    assert(launch_ble_test_characteristic_flags[5] ==
           (BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC));
    assert(launch_ble_publish(&ble, 0u, message, sizeof(message) - 1u));
    assert(launch_ble_test_notify_payload_count == 0u);

    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);

    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.attr_handle = 100u;
    event.subscribe.conn_handle = 7u;
    event.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);

    event.type = BLE_GAP_EVENT_NOTIFY_TX;
    event.notify_tx.attr_handle = 100u;
    event.notify_tx.conn_handle = 7u;
    event.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(!launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(!launch_ble_indication_pump(&ble));
    assert(!ble.tx_active[0u]);

    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);
    assert(launch_ble_stop(&ble));
}

static void test_esp_indication_subscription_counts_as_subscribed(void) {
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));

    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.attr_handle = 102u;
    event.subscribe.conn_handle = 7u;
    event.subscribe.cur_notify = 0u;
    event.subscribe.cur_indicate = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.subscription_known[2u]);
    assert(ble.subscribed[2u]);
    assert(launch_ble_stop(&ble));
}

static void test_esp_empty_status_and_stale_subscription_do_not_replay(void) {
    launch_ble_t ble;
    struct ble_gap_event event;
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));

    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.attr_handle = 101u;
    event.subscribe.conn_handle = 7u;
    event.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);

    /* The producer rejects a stale connection before it can enter the queue. */
    event.subscribe.conn_handle = 8u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(!launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);

    /* A queued stale generation is ignored by the owner-loop session guard. */
    uint8_t head = atomic_load_explicit(&ble.lifecycle_head, memory_order_acquire);
    ble.lifecycle_record[head] = (launch_ble_lifecycle_record_t){
        .event = 4u,
        .connection = 7u,
        .generation = 0u,
        .characteristic = 1u,
        .subscribed = true,
    };
    atomic_store_explicit(&ble.lifecycle_head,
                          (uint8_t)((head + 1u) % LAUNCH_BLE_LIFECYCLE_QUEUE_DEPTH),
                          memory_order_release);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_notify_payload_count == 0u);
    assert(launch_ble_stop(&ble));
}

static void test_delivery_without_cccd_is_offline(void) {
    launch_ble_t ble;
    ops_capture_lifecycle_t lifecycle;
    static const uint8_t message[] = "processing-status";
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    struct ble_gap_event connect;
    memset(&connect, 0, sizeof(connect));
    connect.type = BLE_GAP_EVENT_CONNECT;
    connect.connect.status = 0;
    connect.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&connect, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    struct ble_gap_event unsubscribe;
    memset(&unsubscribe, 0, sizeof(unsubscribe));
    unsubscribe.type = BLE_GAP_EVENT_SUBSCRIBE;
    unsubscribe.subscribe.attr_handle = 101u;
    unsubscribe.subscribe.conn_handle = 7u;
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    assert(lifecycle.delivery.state == LAUNCH_BLE_DELIVERY_OFFLINE);
    unsubscribe.subscribe.cur_notify = 1u;
    assert(launch_ble_test_gap_callback(&unsubscribe,
                                        launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    assert(ops_capture_lifecycle_pending(&lifecycle));
    unsubscribe.subscribe.cur_notify = 0u;
    assert(launch_ble_test_gap_callback(&unsubscribe,
                                        launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(ops_capture_lifecycle_poll(&lifecycle, &ble, 100u) ==
           LAUNCH_BLE_DELIVERY_OFFLINE);
    assert(launch_ble_test_notify_payload_count >= 1u);
    launch_ble_test_indicate_status = -1;
    assert(launch_ble_stop(&ble));
}

static void test_processing_delivery_waits_for_all_45_bytes(void) {
    launch_ble_t ble;
    ops_capture_lifecycle_t lifecycle;
    struct ble_gap_event completion;
    uint8_t message[45];
    unsigned process_calls = 0u;
    memset(message, 0xa5, sizeof(message));
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message, sizeof(message),
                                       100u));
    assert(ops_capture_lifecycle_pending(&lifecycle));
    assert(launch_ble_test_notify_payload_count == 1u);
    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 101u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = 0;
    for (unsigned fragment = 0u; fragment < 3u; ++fragment) {
        assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
        assert(ops_capture_lifecycle_poll(&lifecycle, &ble, 100u) ==
               LAUNCH_BLE_DELIVERY_PENDING);
        /* This is the production hook boundary: no calculation is allowed
           while any status fragment remains in flight. */
        assert(process_calls == 0u);
    }
    assert(launch_ble_test_notify_payload_count == 4u);
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(ops_capture_lifecycle_poll(&lifecycle, &ble, 100u) ==
           LAUNCH_BLE_DELIVERY_COMPLETE);
    ++process_calls;
    assert(process_calls == 1u);
    assert(!ops_capture_lifecycle_pending(&lifecycle));
    /* A second owner-loop pass must not invoke the processing hook again. */
    assert(ops_capture_lifecycle_poll(&lifecycle, &ble, 100u) ==
           LAUNCH_BLE_DELIVERY_COMPLETE);
    assert(process_calls == 1u);
    assert(!ble.tx_active[1u]);
    assert(launch_ble_stop(&ble));
}

static void test_processing_delivery_reports_failures_offline_and_deadline(void) {
    launch_ble_t ble;
    ops_capture_lifecycle_t lifecycle;
    struct ble_gap_event completion;
    static const uint8_t message[] = "processing-status";

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = -1;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    assert(lifecycle.delivery.state == LAUNCH_BLE_DELIVERY_ERROR);
    assert(launch_ble_stop(&ble));

    /* A processing status queued behind a stuck preexisting transfer is also
       bounded by the same delivery deadline. */
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    assert(launch_ble_publish(&ble, 1u, message, sizeof(message) - 1u));
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    assert(lifecycle.delivery.state == LAUNCH_BLE_DELIVERY_PENDING);
    assert(ops_capture_lifecycle_poll(&lifecycle, &ble,
                                      100u + OPS_BLE_FRAGMENT_TIMEOUT_US) ==
           LAUNCH_BLE_DELIVERY_TIMEOUT);
    assert(launch_ble_stop(&ble));

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 101u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = -1;
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    assert(ops_capture_lifecycle_poll(&lifecycle, &ble, 100u) ==
           LAUNCH_BLE_DELIVERY_ERROR);
    assert(launch_ble_stop(&ble));

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    assert(ops_capture_lifecycle_poll(&lifecycle, &ble,
                                      100u + OPS_BLE_FRAGMENT_TIMEOUT_US) ==
           LAUNCH_BLE_DELIVERY_TIMEOUT);
    assert(launch_ble_stop(&ble));

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    struct ble_gap_event unsubscribe;
    memset(&unsubscribe, 0, sizeof(unsubscribe));
    unsubscribe.type = BLE_GAP_EVENT_SUBSCRIBE;
    unsubscribe.subscribe.attr_handle = 101u;
    unsubscribe.subscribe.conn_handle = 7u;
    unsubscribe.subscribe.cur_notify = 0u;
    assert(launch_ble_test_gap_callback(&unsubscribe,
                                        launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    ops_capture_lifecycle_init(&lifecycle);
    assert(ops_capture_lifecycle_begin(&lifecycle, &ble, message,
                                       sizeof(message) - 1u, 100u));
    assert(lifecycle.delivery.state == LAUNCH_BLE_DELIVERY_OFFLINE);
    assert(launch_ble_stop(&ble));
}

static void test_esp_queued_completion_is_cleared_on_disconnect(void) {
    launch_ble_t ble;
    launch_ble_delivery_t delivery;
    struct ble_gap_event event;
    uint8_t message[45];
    memset(message, 0x5a, sizeof(message));
    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    connect_test_ble(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 1u, message, sizeof(message),
                                    100u, 5000000u, &delivery));
    memset(&event, 0, sizeof(event));
    /* A completion can be queued by the NimBLE callback before the owner loop
       observes a disconnect.  Disconnect cleanup must discard that event. */
    event.type = BLE_GAP_EVENT_NOTIFY_TX;
    event.notify_tx.attr_handle = 101u;
    event.notify_tx.conn_handle = 7u;
    event.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    event.type = BLE_GAP_EVENT_DISCONNECT;
    event.disconnect.conn.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    /* This test exercises completion cleanup, not retained-status replay. */
    ble.latest_length[1u] = 0u;
    connect_test_ble(&ble, 7u);
    assert(launch_ble_delivery_begin(&ble, 1u, message, sizeof(message),
                                    100u, 5000000u, &delivery));
    event.type = BLE_GAP_EVENT_NOTIFY_TX;
    event.notify_tx.attr_handle = 101u;
    event.notify_tx.conn_handle = 7u;
    event.notify_tx.status = 0;
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_PENDING);
    /* The queued old completion was cleared with the old connection.  The
       replacement transfer therefore needs all four fresh completions. */
    assert(launch_ble_delivery_poll(&ble, &delivery, 100u) ==
           LAUNCH_BLE_DELIVERY_PENDING);
    for (unsigned fragment = 0u; fragment < 4u; ++fragment) {
        assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
        launch_ble_delivery_state_t state = launch_ble_delivery_poll(&ble, &delivery, 100u);
        if (fragment < 3u)
            assert(state == LAUNCH_BLE_DELIVERY_PENDING);
        else
            assert(state == LAUNCH_BLE_DELIVERY_COMPLETE);
    }
    assert(launch_ble_stop(&ble));
}

typedef struct {
    launch_ble_t *ble;
    struct ble_gap_event event;
    atomic_bool done;
} completion_thread_args_t;

typedef struct {
    struct ble_gap_event event;
    atomic_bool start;
    atomic_bool done;
} disconnect_thread_args_t;

static void *emit_notify_completion(void *context) {
    completion_thread_args_t *args = context;
    (void)launch_ble_test_gap_callback(&args->event,
                                       launch_ble_test_gap_context);
    atomic_store_explicit(&args->done, true, memory_order_release);
    return NULL;
}

static void *emit_disconnect(void *context) {
    disconnect_thread_args_t *args = context;
    while (!atomic_load_explicit(&args->start, memory_order_acquire))
        sched_yield();
    (void)launch_ble_test_gap_callback(&args->event,
                                       launch_ble_test_gap_context);
    atomic_store_explicit(&args->done, true, memory_order_release);
    return NULL;
}

static void test_esp_completion_handoff_survives_concurrent_pump(void) {
    static const uint8_t message[] = "abcdefghijklmnopqrstuvwxy";
    launch_ble_t ble;
    struct ble_gap_event connect;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&connect, 0, sizeof(connect));
    connect.type = BLE_GAP_EVENT_CONNECT;
    connect.connect.status = 0;
    connect.connect.conn_handle = 9u;
    assert(launch_ble_test_gap_callback(&connect, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));

    for (unsigned iteration = 0u; iteration < 128u; ++iteration) {
        assert(launch_ble_publish(&ble, 1u, message, sizeof(message) - 1u));
        for (unsigned fragment = 0u; fragment < 3u; ++fragment) {
            completion_thread_args_t args = {
                .ble = &ble,
            };
            memset(&args.event, 0, sizeof(args.event));
            args.event.type = BLE_GAP_EVENT_NOTIFY_TX;
            args.event.notify_tx.attr_handle = 101u;
            args.event.notify_tx.conn_handle = 9u;
            args.event.notify_tx.status = 0;
            atomic_init(&args.done, false);
            pthread_t thread;
            assert(pthread_create(&thread, NULL, emit_notify_completion, &args) == 0);
            while (!atomic_load_explicit(&args.done, memory_order_acquire)) {
                (void)launch_ble_indication_pump(&ble);
                sched_yield();
            }
            assert(pthread_join(thread, NULL) == 0);
            (void)launch_ble_indication_pump(&ble);
        }
        assert(!ble.tx_active[1u]);
    }
    assert(launch_ble_stop(&ble));
}

static void test_esp_wait_tx_drain_pumps_deferred_completion(void) {
    static const uint8_t message[] = "abcdefghijklmnopqrstuvwxy";
    struct ble_gap_event connect;
    struct ble_gap_event completion;
    launch_ble_t ble;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_test_timer_step_us = 1000000;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&connect, 0, sizeof(connect));
    connect.type = BLE_GAP_EVENT_CONNECT;
    connect.connect.status = 0;
    connect.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&connect, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    launch_ble_test_notify_sync_completion = 0;
    assert(launch_ble_publish(&ble, 1u, message, sizeof(message) - 1u));

    memset(&completion, 0, sizeof(completion));
    completion.type = BLE_GAP_EVENT_NOTIFY_TX;
    completion.notify_tx.attr_handle = 101u;
    completion.notify_tx.conn_handle = 7u;
    completion.notify_tx.status = 0;
    assert(launch_ble_test_gap_callback(&completion, launch_ble_test_gap_context) == 0);
    launch_ble_test_notify_sync_completion = 1;

    assert(launch_ble_wait_tx_drain(&ble, 5000u));
    assert(launch_ble_test_notify_payload_count == 3u);
    assert(!ble.tx_active[1u]);
    assert(launch_ble_stop(&ble));
}

static void test_esp_disconnect_cleanup_is_deferred_from_host_callback(void) {
    launch_ble_t ble;

    reset_esp_start_stubs();
    launch_ble_test_indicate_status = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    ble.started = true;
    ble.connection_handle = 7u;
    ble.tx_active[1u] = true;
    ble.tx_length[1u] = 12u;
    ble.tx_offset[1u] = 0u;
    memset(ble.tx_storage[1u], 0x41, ble.tx_length[1u]);

    for (unsigned iteration = 0u; iteration < 128u; ++iteration) {
        disconnect_thread_args_t args;
        pthread_t thread;

        ble.connection_handle = 7u;
        atomic_store_explicit(&ble.lifecycle_producer_handle, 7u,
                              memory_order_release);
        atomic_store_explicit(&ble.lifecycle_producer_generation, 1u,
                              memory_order_release);
        ble.tx_active[1u] = true;
        ble.tx_length[1u] = 12u;
        ble.tx_offset[1u] = 0u;
        atomic_store_explicit(&ble.tx_completion_status[1u], 0,
                              memory_order_relaxed);
        atomic_store_explicit(&ble.tx_completion_pending[1u], true,
                              memory_order_release);
        memset(&args, 0, sizeof(args));
        args.event.type = BLE_GAP_EVENT_DISCONNECT;
        args.event.disconnect.conn.conn_handle = 7u;
        atomic_init(&args.start, false);
        atomic_init(&args.done, false);
        assert(pthread_create(&thread, NULL, emit_disconnect, &args) == 0);
        atomic_store_explicit(&args.start, true, memory_order_release);
        while (!atomic_load_explicit(&args.done, memory_order_acquire)) {
            (void)launch_ble_indication_pump(&ble);
            sched_yield();
        }
        assert(pthread_join(thread, NULL) == 0);
        (void)launch_ble_indication_pump(&ble);
        assert(ble.connection_handle == LAUNCH_BLE_NO_CONNECTION);
        assert(!ble.tx_active[1u]);
        assert(ble.tx_queue_count[1u] == 0u);
    }
    assert(launch_ble_stop(&ble));
}

static void test_esp_direct_indication_failure_retains_fifo_head(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    const uint8_t first[] = {0x71u, 0x72u};
    const uint8_t second[] = {0x81u};

    assert(!launch_ble_publish(&ble, 2u, first, sizeof(first)));
    assert(ble.indication_retry_pending);
    assert(ble.indication_queue_count == 1u);
    assert(ble.indication_queue_length[ble.indication_queue_head] == sizeof(first));
    assert(ble.indication_queue[ble.indication_queue_head][0] == first[0]);
    assert(launch_ble_indication_owns(&ble, 2u, first, sizeof(first)));

    launch_ble_test_indicate_status = 0;
    assert(launch_ble_publish(&ble, 2u, second, sizeof(second)));
    assert(ble.indication_queue_count == 2u);
    assert(launch_ble_indication_pump(&ble));
    assert(ble.indication_active);
    assert(ble.indication_characteristic == 2u);
    assert(ble.latest_length[2u] == sizeof(second));
    /* The retried generation is older than the successor accepted while the
       head was backpressured; readback must remain the newer value. */
    assert(ble.latest[2u][0] == second[0]);
    assert(ble.notifications == 2u);
    assert(!launch_ble_indication_owns(&ble, 2u, first, sizeof(first)));
    assert(launch_ble_indication_complete(&ble, 0));
    assert(ble.indication_active);
    assert(ble.indication_characteristic == 2u);
    assert(ble.tx_storage[2u][0] == second[0]);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(!ble.indication_active);
}

static void test_esp_later_fragment_failure_retains_active_transfer_for_retry(void) {
    launch_ble_t ble;
    uint8_t payload[25];
    for (uint8_t index = 0u; index < sizeof(payload); ++index)
        payload[index] = (uint8_t)(0xa0u + index);
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    launch_ble_test_indicate_status = 0;
    launch_ble_test_indicate_calls = 0u;
    launch_ble_test_indicate_fail_on_call = 2u;
    launch_ble_test_indicate_payload_count = 0u;

    assert(launch_ble_publish(&ble, 2u, payload, sizeof(payload)));
    assert(ble.indication_active);
    assert(ble.tx_offset[2u] == 12u);
    assert(!launch_ble_indication_complete(&ble, 0));
    assert(ble.indication_active);
    assert(ble.indication_retry_pending);
    assert(ble.tx_offset[2u] == 12u);

    launch_ble_test_indicate_fail_on_call = 0u;
    assert(launch_ble_indication_pump(&ble));
    assert(ble.indication_active);
    assert(!ble.indication_retry_pending);
    assert(ble.tx_offset[2u] == 24u);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(ble.tx_offset[2u] == sizeof(payload));
    assert(launch_ble_indication_complete(&ble, 0));
    assert(!ble.indication_active);
    assert(launch_ble_test_indicate_payload_count == 4u);
    assert(launch_ble_test_indicate_payload_lengths[0] == 20u);
    assert(launch_ble_test_indicate_payloads[0][1] == 1u);
    assert(launch_ble_test_indicate_payloads[0][6] == 0u);
    assert(memcmp(launch_ble_test_indicate_payloads[0] + 8u, payload, 12u) == 0);
    assert(launch_ble_test_indicate_payload_lengths[1] == 20u);
    assert(launch_ble_test_indicate_payloads[1][6] == 12u);
    assert(memcmp(launch_ble_test_indicate_payloads[1] + 8u, payload + 12u, 12u) == 0);
    assert(launch_ble_test_indicate_payload_lengths[2] == 20u);
    assert(launch_ble_test_indicate_payloads[2][6] == 12u);
    assert(memcmp(launch_ble_test_indicate_payloads[2] + 8u, payload + 12u, 12u) == 0);
    assert(launch_ble_test_indicate_payload_lengths[3] == 9u);
    assert(launch_ble_test_indicate_payloads[3][6] == 24u);
    assert(memcmp(launch_ble_test_indicate_payloads[3] + 8u, payload + 24u, 1u) == 0);
}

static void test_reserved_ack_transport_failure_is_one_accepted_fifo_head(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    launch_ble_test_indicate_status = -1;
    launch_ble_test_indicate_calls = 0u;
    launch_ble_test_indicate_fail_on_call = 0u;
    const uint8_t ack[] = {0x91u, 0x92u, 0x93u};

    assert(launch_ble_indication_reserve(&ble, 2u));
    /* Reservation acceptance owns the immutable Ack even when ATT start
       fails; the caller must not enqueue a fallback copy. */
    assert(launch_ble_publish_reserved(&ble, 2u, ack, sizeof(ack)));
    assert(ble.indication_retry_pending);
    assert(ble.indication_queue_count == 1u);
    assert(launch_ble_indication_owns(&ble, 2u, ack, sizeof(ack)));

    launch_ble_test_indicate_status = 0;
    assert(launch_ble_indication_pump(&ble));
    assert(ble.indication_queue_count == 0u);
    assert(launch_ble_indication_complete(&ble, 0));
    assert(!ble.indication_active);
    assert(launch_ble_test_indicate_calls == 2u);
}

static void test_reserved_ack_later_fragment_failure_keeps_one_transfer(void) {
    launch_ble_t ble;
    uint8_t ack[25];
    for (uint8_t index = 0u; index < sizeof(ack); ++index)
        ack[index] = (uint8_t)(0xb0u + index);
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.connection_handle = 1u;
    launch_ble_test_indicate_status = 0;
    launch_ble_test_indicate_calls = 0u;
    launch_ble_test_indicate_fail_on_call = 2u;
    launch_ble_test_indicate_payload_count = 0u;

    assert(launch_ble_indication_reserve(&ble, 2u));
    assert(launch_ble_publish_reserved(&ble, 2u, ack, sizeof(ack)));
    assert(!ble.indication_reservation_active);
    assert(ble.indication_queue_count == 0u);
    assert(ble.indication_active);
    assert(!launch_ble_indication_complete(&ble, 0));
    assert(ble.indication_retry_pending);
    assert(ble.indication_active);

    launch_ble_test_indicate_fail_on_call = 0u;
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_indication_complete(&ble, 0));
    assert(launch_ble_indication_complete(&ble, 0));
    assert(!ble.indication_active);
    assert(ble.indication_queue_count == 0u);
    assert(launch_ble_test_indicate_calls == 4u);
    assert(launch_ble_test_indicate_payload_count == 4u);
    assert(memcmp(launch_ble_test_indicate_payloads[0] + 8u, ack, 12u) == 0);
    assert(memcmp(launch_ble_test_indicate_payloads[1] + 8u, ack + 12u, 12u) == 0);
    assert(memcmp(launch_ble_test_indicate_payloads[2] + 8u, ack + 12u, 12u) == 0);
    assert(memcmp(launch_ble_test_indicate_payloads[3] + 8u, ack + 24u, 1u) == 0);
}

static void test_gatt_database_changed_adapter_requires_synced_start(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    assert(!launch_ble_signal_gatt_database_changed(&ble));
    assert(launch_ble_test_gatt_changed_calls == 0u);

    reset_esp_start_stubs();
    assert(launch_ble_start(&ble));
    assert(launch_ble_test_find_chr_calls == 1u);
    assert(launch_ble_test_find_chr_service_uuid == 0x1801u);
    assert(launch_ble_test_find_chr_characteristic_uuid == 0x2a05u);
    assert(ble.service_changed_handle == launch_ble_test_service_changed_handle);
    assert(ble.service_changed_handle_valid);
    assert(launch_ble_test_gatt_changed_calls == 0u);
    assert(launch_ble_signal_gatt_database_changed(&ble));
    assert(launch_ble_test_gatt_changed_calls == 1u);
    assert(launch_ble_test_gatt_changed_start == 0x0001u);
    assert(launch_ble_test_gatt_changed_end == 0xffffu);

    struct ble_gap_event event;
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_SUBSCRIBE;
    event.subscribe.attr_handle = ble.service_changed_handle;
    event.subscribe.conn_handle = 8u;
    event.subscribe.cur_indicate = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    (void)launch_ble_indication_pump(&ble);
    assert(launch_ble_test_gatt_changed_calls == 1u);

    event.subscribe.conn_handle = 7u;
    event.subscribe.cur_indicate = 1u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(atomic_load(&ble.service_subscribe_count) == 2u);
    assert((atomic_load(&ble.service_subscribe_last) >> 16) == 7u);
    assert(launch_ble_test_gatt_changed_calls == 1u);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_gatt_changed_calls == 2u);
    launch_ble_disarm_gatt_schema_migration(&ble);
    assert(launch_ble_stop(&ble));
}

static void test_esp_service_changed_lookup_occurs_after_sync(void) {
    launch_ble_t ble;

    reset_esp_start_stubs();
    launch_ble_test_find_chr_requires_sync = 1;
    launch_ble_init(&ble, NULL, NULL);

    assert(launch_ble_start(&ble));
    assert(launch_ble_test_sync_call_order_count >= 2u);
    assert(launch_ble_test_find_chr_calls == 1u);
    assert(ble.service_changed_lookup_status == ESP_OK);
    assert(ble.service_changed_handle == launch_ble_test_service_changed_handle);
    assert(ble.service_changed_handle_valid);
    assert(launch_ble_stop(&ble));
}

typedef struct {
    unsigned calls;
    uint8_t characteristic;
    uint8_t data[OPS_BLE_MAX_MESSAGE];
    size_t length;
} esp_access_request_capture_t;

static bool capture_esp_access_request(void *context, uint8_t characteristic,
                                       const uint8_t *data, size_t length) {
    esp_access_request_capture_t *capture = context;
    capture->calls++;
    capture->characteristic = characteristic;
    capture->length = length;
    memcpy(capture->data, data, length);
    return true;
}

static void test_esp_registered_gatt_callback_uses_real_dispatch_ops(void) {
    static const uint8_t device_info[] = "device-info";
    launch_ble_t ble;
    esp_access_request_capture_t capture = {0};
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    uint8_t frame[OPS_BLE_FRAGMENT_HEADER_SIZE + 12u];
    size_t frame_size = 0u;
    struct os_mbuf mbuf;
    struct ble_gatt_access_ctxt context;

    reset_esp_start_stubs();
    launch_ble_init(&ble, capture_esp_access_request, &capture);
    assert(launch_ble_start(&ble));
    assert(launch_ble_test_access_callbacks[0] != NULL);
    assert(launch_ble_test_access_callbacks[2] != NULL);
    assert(launch_ble_test_access_args[0] == &ble);
    assert(launch_ble_test_access_args[2] == &ble);

    assert(launch_ble_publish(&ble, 0u, device_info,
                              sizeof(device_info) - 1u));
    memset(&mbuf, 0, sizeof(mbuf));
    context.op = BLE_GATT_ACCESS_OP_READ_CHR;
    context.om = &mbuf;
    assert(launch_ble_test_access_callbacks[0](7u, 100u, &context,
                                                launch_ble_test_access_args[0]) == 0);
    assert(mbuf.len == sizeof(device_info) - 1u);
    assert(memcmp(mbuf.data, device_info, mbuf.len) == 0);

    assert(ops_ble_encode(OPS_BLE_MSG_CONFIG_GET, 0u, 7u, NULL, 0u,
                          packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_fragment_encode(3u, 1u, (uint16_t)packet_size, 0u,
                                   packet, packet_size, frame, sizeof(frame),
                                   &frame_size) == OPS_BLE_OK);
    memset(&mbuf, 0, sizeof(mbuf));
    memcpy(mbuf.data, frame, frame_size);
    mbuf.len = (uint16_t)frame_size;
    context.op = BLE_GATT_ACCESS_OP_WRITE_CHR;
    context.om = &mbuf;
    assert(launch_ble_test_access_callbacks[2](7u, 102u, &context,
                                                launch_ble_test_access_args[2]) == 0);
    assert(capture.calls == 1u);
    assert(capture.characteristic == 2u);
    assert(capture.length == packet_size);
    assert(memcmp(capture.data, packet, packet_size) == 0);
    assert(launch_ble_stop(&ble));
}

static void test_esp_gatt_read_classifies_empty_copy_and_mbuf_failures(void) {
    launch_ble_t ble;
    struct os_mbuf mbuf;
    struct ble_gatt_access_ctxt context;
    static const uint8_t status[] = {0x4f, 0x50, 0x01, 0x00, 0x02, 0x00,
                                     0x00, 0x00, 0x00, 0x00, 0x00, 0x00};

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&mbuf, 0, sizeof(mbuf));
    context.op = BLE_GATT_ACCESS_OP_READ_CHR;
    context.om = &mbuf;
    /* Startup with no status publication is observable as a distinct
       transient, never mislabeled response-buffer exhaustion. */
    assert(launch_ble_test_access_callbacks[1](7u, 101u, &context,
                                                launch_ble_test_access_args[1]) ==
           BLE_ATT_ERR_UNLIKELY);
    assert(atomic_load_explicit(&ble.gatt_read_empty_count,
                                memory_order_relaxed) == 1u);

    assert(launch_ble_publish(&ble, 1u, status, sizeof(status)));
    launch_ble_test_mbuf_append_failures_remaining = 1u;
    memset(&mbuf, 0, sizeof(mbuf));
    assert(launch_ble_test_access_callbacks[1](7u, 101u, &context,
                                                launch_ble_test_access_args[1]) ==
           BLE_ATT_ERR_INSUFFICIENT_RES);
    assert(atomic_load_explicit(&ble.gatt_read_append_failure_count,
                                memory_order_relaxed) == 1u);
    memset(&mbuf, 0, sizeof(mbuf));
    assert(launch_ble_test_access_callbacks[1](7u, 101u, &context,
                                                launch_ble_test_access_args[1]) == 0);
    assert(mbuf.len == sizeof(status));
    assert(launch_ble_stop(&ble));
}

static void test_esp_protected_write_accepts_encrypted_bonded_just_works(void) {
    launch_ble_t ble;
    esp_access_request_capture_t capture = {0};
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    uint8_t frame[OPS_BLE_FRAGMENT_HEADER_SIZE + 12u];
    size_t frame_size = 0u;
    struct os_mbuf mbuf;
    struct ble_gatt_access_ctxt context;

    reset_esp_start_stubs();
    launch_ble_test_conn_authenticated = 0;
    launch_ble_init(&ble, capture_esp_access_request, &capture);
    assert(launch_ble_start(&ble));
    assert(ops_ble_encode(OPS_BLE_MSG_CONFIG_GET, 0u, 7u, NULL, 0u,
                          packet, sizeof(packet), &packet_size) == OPS_BLE_OK);
    assert(ops_ble_fragment_encode(3u, 1u, (uint16_t)packet_size, 0u,
                                   packet, packet_size, frame, sizeof(frame),
                                   &frame_size) == OPS_BLE_OK);
    memset(&mbuf, 0, sizeof(mbuf));
    memcpy(mbuf.data, frame, frame_size);
    mbuf.len = (uint16_t)frame_size;
    context.op = BLE_GATT_ACCESS_OP_WRITE_CHR;
    context.om = &mbuf;

    assert(launch_ble_test_access_callbacks[2](7u, 102u, &context,
                                                launch_ble_test_access_args[2]) == 0);
    assert(capture.calls == 1u);

    launch_ble_test_conn_encrypted = 0;
    assert(launch_ble_test_access_callbacks[2](7u, 102u, &context,
                                                launch_ble_test_access_args[2]) ==
           BLE_ATT_ERR_INSUFFICIENT_AUTHEN);
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 0;
    assert(launch_ble_test_access_callbacks[2](7u, 102u, &context,
                                                launch_ble_test_access_args[2]) ==
           BLE_ATT_ERR_INSUFFICIENT_AUTHEN);
    assert(launch_ble_stop(&ble));
}

static void test_esp_secure_connect_skips_security_reinitiation(void) {
    launch_ble_t ble;
    struct ble_gap_event event;

    reset_esp_start_stubs();
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_security_initiate_calls == 0u);
    assert(launch_ble_stop(&ble));

    reset_esp_start_stubs();
    launch_ble_test_conn_encrypted = 0;
    launch_ble_test_conn_bonded = 0;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_security_initiate_calls == 1u);
    assert(launch_ble_test_security_initiate_connection == 7u);
    assert(launch_ble_stop(&ble));

    reset_esp_start_stubs();
    launch_ble_test_conn_find_status = -1;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(launch_ble_test_security_initiate_calls == 1u);
    assert(launch_ble_test_security_initiate_connection == 7u);
    assert(launch_ble_stop(&ble));
}

static void test_current_database_subscription_requires_only_baseline_channels(void) {
    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.sync_complete = true;
    atomic_store_explicit(&ble.connection_handle, 7u, memory_order_release);
    const uint8_t required[] = {1u, 4u, 5u};
    for (size_t index = 0u; index < sizeof(required); ++index) {
        ble.subscription_known[required[index]] = true;
        ble.subscribed[required[index]] = true;
    }
    assert(launch_ble_current_database_subscribed(&ble));
    ble.subscribed[0] = false;
    assert(launch_ble_current_database_subscribed(&ble));
    ble.subscribed[2] = false;
    ble.subscribed[3] = false;
    assert(launch_ble_current_database_subscribed(&ble));
    for (size_t index = 0u; index < sizeof(required); ++index) {
        uint8_t characteristic = required[index];
        ble.subscribed[characteristic] = false;
        assert(!launch_ble_current_database_subscribed(&ble));
        ble.subscribed[characteristic] = true;
        ble.subscription_known[characteristic] = false;
        assert(!launch_ble_current_database_subscribed(&ble));
        ble.subscription_known[characteristic] = true;
    }
}

static void test_raw_link_policy_is_bounded_and_does_not_require_mitm(void) {
    assert(!launch_ble_raw_link_is_fast(11u, 0u));
    assert(launch_ble_raw_link_is_fast(12u, 0u));
    assert(launch_ble_raw_link_is_fast(24u, 0u));
    assert(!launch_ble_raw_link_is_fast(25u, 0u));
    assert(!launch_ble_raw_link_is_fast(20u, 1u));

    launch_ble_t ble;
    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.lifecycle_active_generation = 9u;
    atomic_store_explicit(&ble.connection_handle, 7u, memory_order_release);

    /* Just Works is encrypted and bonded but not MITM-authenticated. */
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_authenticated = 0;
    launch_ble_test_conn_bonded = 1;
    launch_ble_test_conn_find_status = 0;
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_interval = 40u;
    launch_ble_test_conn_latency = 0u;
    launch_ble_test_conn_supervision_timeout = 600u;
    assert(launch_ble_request_raw_link_update(&ble, 9u));
    assert(launch_ble_test_gap_update_calls == 1u);
    assert(launch_ble_test_gap_update_connection == 7u);
    assert(launch_ble_test_gap_update_params.itvl_min == 12u);
    assert(launch_ble_test_gap_update_params.itvl_max == 24u);
    assert(launch_ble_test_gap_update_params.latency == 0u);
    assert(launch_ble_test_gap_update_params.supervision_timeout == 600u);
    assert(atomic_load_explicit(&ble.raw_link_update_pending,
                                memory_order_acquire));
    /* A second raw enable in the same generation cannot create a retry. */
    assert(!launch_ble_request_raw_link_update(&ble, 9u));
    assert(launch_ble_test_gap_update_calls == 1u);

    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.lifecycle_active_generation = 10u;
    atomic_store_explicit(&ble.connection_handle, 7u, memory_order_release);
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 0;
    launch_ble_test_conn_find_status = 0;
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_gap_update_calls = 0u;
    assert(!launch_ble_request_raw_link_update(&ble, 10u));
    assert(launch_ble_test_gap_update_calls == 0u);

    launch_ble_init(&ble, NULL, NULL);
    ble.started = true;
    ble.lifecycle_active_generation = 11u;
    atomic_store_explicit(&ble.connection_handle, 7u, memory_order_release);
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 1;
    launch_ble_test_conn_find_status = 0;
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_interval = 24u;
    launch_ble_test_conn_latency = 0u;
    launch_ble_test_gap_update_calls = 0u;
    assert(launch_ble_request_raw_link_update(&ble, 11u));
    assert(launch_ble_test_gap_update_calls == 0u);
}

static void test_raw_link_update_completion_rejection_and_stale_events(void) {
    launch_ble_t ble;
    struct ble_gap_event event;
    reset_esp_start_stubs();
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 1;
    launch_ble_test_conn_interval = 40u;
    launch_ble_test_conn_latency = 0u;
    launch_ble_init(&ble, NULL, NULL);
    assert(launch_ble_start(&ble));
    memset(&event, 0, sizeof(event));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    const uint32_t generation = ble.lifecycle_active_generation;
    assert(generation != 0u);

    /* A successful controller event is observed with actual parameters. */
    assert(launch_ble_request_raw_link_update(&ble, generation));
    assert(atomic_load_explicit(&ble.raw_link_update_pending, memory_order_acquire));
    launch_ble_test_conn_interval = 20u;
    launch_ble_test_conn_supervision_timeout = 600u;
    event.type = BLE_GAP_EVENT_CONN_UPDATE;
    event.conn_update.status = 0;
    event.conn_update.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!atomic_load_explicit(&ble.raw_link_update_pending, memory_order_acquire));
    assert(atomic_load_explicit(&ble.raw_link_update_actual_available,
                                memory_order_acquire));
    assert(atomic_load_explicit(&ble.raw_link_update_actual_interval,
                                memory_order_relaxed) == 20u);
    assert(launch_ble_stop(&ble));

    /* A central rejection is still consumed as a terminal observed event. */
    launch_ble_init(&ble, NULL, NULL);
    reset_esp_start_stubs();
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 1;
    assert(launch_ble_start(&ble));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    const uint32_t rejected_generation = ble.lifecycle_active_generation;
    assert(launch_ble_request_raw_link_update(&ble, rejected_generation));
    event.type = BLE_GAP_EVENT_CONN_UPDATE;
    event.conn_update.status = -7;
    event.conn_update.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!atomic_load_explicit(&ble.raw_link_update_pending, memory_order_acquire));
    assert(launch_ble_stop(&ble));

    /* The callback records an unavailable actual descriptor explicitly. */
    launch_ble_init(&ble, NULL, NULL);
    reset_esp_start_stubs();
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 1;
    assert(launch_ble_start(&ble));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    const uint32_t unavailable_generation = ble.lifecycle_active_generation;
    assert(launch_ble_request_raw_link_update(&ble, unavailable_generation));
    launch_ble_test_conn_find_status = -1;
    event.type = BLE_GAP_EVENT_CONN_UPDATE;
    event.conn_update.status = 0;
    event.conn_update.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    assert(!atomic_load_explicit(&ble.raw_link_update_pending,
                                 memory_order_acquire));
    assert(!atomic_load_explicit(&ble.raw_link_update_actual_available,
                                 memory_order_acquire));
    assert(launch_ble_stop(&ble));

    /* Wrong-handle and stale-generation events cannot consume the pending
       result or affect a later connection. */
    launch_ble_init(&ble, NULL, NULL);
    reset_esp_start_stubs();
    launch_ble_test_conn_find_handle = 7u;
    launch_ble_test_conn_encrypted = 1;
    launch_ble_test_conn_bonded = 1;
    assert(launch_ble_start(&ble));
    event.type = BLE_GAP_EVENT_CONNECT;
    event.connect.status = 0;
    event.connect.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(launch_ble_indication_pump(&ble));
    const uint32_t stale_generation = ble.lifecycle_active_generation;
    assert(launch_ble_request_raw_link_update(&ble, stale_generation));
    event.type = BLE_GAP_EVENT_CONN_UPDATE;
    event.conn_update.status = 0;
    event.conn_update.conn_handle = 8u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    assert(atomic_load_explicit(&ble.raw_link_update_pending, memory_order_acquire));
    event.conn_update.conn_handle = 7u;
    assert(launch_ble_test_gap_callback(&event, launch_ble_test_gap_context) == 0);
    ble.lifecycle_active_generation = stale_generation + 1u;
    assert(launch_ble_indication_pump(&ble));
    assert(atomic_load_explicit(&ble.raw_link_update_pending, memory_order_acquire));
    assert(launch_ble_stop(&ble));
}

int main(void) {
    emit_full_capture_cross_language_frames();
    test_outbound_fragment_uses_negotiated_mtu();
    test_large_pool_exhaustion_falls_back_without_restarting_transfer();
    test_result_priority_expires_without_stalling_raw_indication();
    test_mtu_frames_and_result_priority_with_raw_reply();
    test_raw_competition_does_not_exhaust_result_at_offset_120();
    test_failed_mbuf_append_frees_and_retries_result();
    test_result_immediate_transport_failure_records_failed_transfer();
    test_cccd_diagnostics_are_deferred_and_preserve_store_policy();
    test_esp_empty_status_and_stale_subscription_do_not_replay();
    test_esp_status_replays_once_on_first_subscription();
    test_esp_device_info_is_read_only_and_does_not_replay_on_subscription();
    test_esp_indication_subscription_counts_as_subscribed();
    test_delivery_without_cccd_is_offline();
    test_esp_static_task_creation_failure_deinitializes_immediately();
    test_esp_start_initializes_port_before_gatt();
    test_esp_static_host_task_stop_deletes_once();
    test_esp_stop_error_force_deletes_before_deinit();
    test_esp_stop_timeout_force_deletes_before_deinit();
    test_esp_registration_failure_deinitializes_without_host_task();
    test_esp_registration_add_failure_deinitializes_without_host_task();
    test_esp_sync_uses_inferred_address_type_for_all_advertising();
    test_esp_sync_inference_failure_does_not_advertise();
    test_esp_advertising_payload_and_params_are_valid();
    test_esp_each_advertising_start_stage_failure_is_diagnostic_and_clean();
    test_esp_name_scan_response_failure_retries_before_advertising();
    test_esp_connected_name_retry_does_not_restart_advertising();
    test_esp_direct_indication_failure_retains_fifo_head();
    test_esp_later_fragment_failure_retains_active_transfer_for_retry();
    test_reserved_ack_transport_failure_is_one_accepted_fifo_head();
    test_reserved_ack_later_fragment_failure_keeps_one_transfer();
    test_esp_notify_completion_is_deferred_to_public_pump();
    test_processing_delivery_waits_for_all_45_bytes();
    test_result_channel4_fragment_lifecycle_is_bounded_and_observable();
    test_result_channel4_mbuf_pressure_defers_exact_fragment();
    test_result_channel4_mbuf_pressure_is_bounded_and_cancellable();
    test_result_channel4_unsubscribe_cancels_deferred_transfer();
    test_processing_delivery_reports_failures_offline_and_deadline();
    test_esp_queued_completion_is_cleared_on_disconnect();
    test_esp_completion_handoff_survives_concurrent_pump();
    test_esp_disconnect_cleanup_is_deferred_from_host_callback();
    test_esp_wait_tx_drain_pumps_deferred_completion();
    test_esp_security_handoff_preserves_ordered_identity();
    test_esp_stale_security_handoff_cannot_replace_identity();
    test_esp_lifecycle_saturation_fails_closed_and_recovers_advertising();
    test_esp_disconnect_barrier_discards_pre_disconnect_records();
    test_esp_same_handle_reconnect_rejects_old_generation();
    test_esp_request_hook_requires_ordered_security_handoff();
    test_esp_lifecycle_handoff_survives_concurrent_producer_pump();
    test_esp_stale_disconnect_does_not_clear_active_session();
    test_esp_stale_disconnect_cannot_overwrite_valid_pending_disconnect();
    test_esp_lifecycle_generation_wraps_and_resets();
    test_gatt_database_changed_adapter_requires_synced_start();
    test_esp_service_changed_lookup_occurs_after_sync();
    test_esp_registered_gatt_callback_uses_real_dispatch_ops();
    test_esp_gatt_read_classifies_empty_copy_and_mbuf_failures();
    test_esp_protected_write_accepts_encrypted_bonded_just_works();
    test_esp_secure_connect_skips_security_reinitiation();
    test_current_database_subscription_requires_only_baseline_channels();
    test_raw_link_policy_is_bounded_and_does_not_require_mitm();
    test_raw_link_update_completion_rejection_and_stale_events();
    return 0;
}
