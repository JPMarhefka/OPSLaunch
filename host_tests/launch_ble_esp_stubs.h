/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_BLE_ESP_STUBS_H
#define OPSLAUNCH_BLE_ESP_STUBS_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>

typedef int BaseType_t;
typedef unsigned UBaseType_t;
typedef uint8_t StackType_t;
typedef void *TaskHandle_t;
typedef void (*TaskFunction_t)(void *);
typedef struct {
    uint8_t opaque[64];
} StaticTask_t;

#define configMAX_PRIORITIES 25u
#define NIMBLE_CORE 0
#define NIMBLE_HS_STACK_SIZE 4096u
#define tskNO_AFFINITY (-1)

typedef struct {
    struct { uint8_t type; } u;
    uint8_t value[16];
} ble_uuid128_t;

typedef struct {
    uint8_t type;
    uint16_t value;
} ble_uuid_t;

#define BLE_UUID16_DECLARE(uuid16) (&(ble_uuid_t){16u, (uint16_t)(uuid16)})

#define BLE_UUID128_INIT(...) { { 0u }, { __VA_ARGS__ } }

struct ble_hs_adv_fields {
    uint8_t flags;
    const ble_uuid128_t *uuids128;
    uint8_t num_uuids128;
    unsigned uuids128_is_complete:1;
    const uint8_t *name;
    uint8_t name_len;
    unsigned name_is_complete:1;
};

struct ble_gap_adv_params {
    uint8_t conn_mode;
    uint8_t disc_mode;
};

#define BLE_HS_ADV_F_DISC_GEN 0x02u
#define BLE_HS_ADV_F_BREDR_UNSUP 0x04u
#define BLE_GAP_CONN_MODE_UND 2u
#define BLE_GAP_DISC_MODE_GEN 2u

struct os_mbuf {
    uint16_t len;
    uint8_t *om_data;
    uint8_t data[320];
};

extern unsigned launch_ble_test_mbuf_failures_remaining;
extern uint16_t launch_ble_test_att_mtu;
extern unsigned launch_ble_test_mbuf_append_failures_remaining;
extern unsigned launch_ble_test_mbuf_append_calls;
extern unsigned launch_ble_test_mbuf_fail_on_append_call;
extern unsigned launch_ble_test_mbuf_free_calls;
extern bool launch_ble_test_indication_busy;
extern unsigned launch_ble_test_competing_mbuf_failures;
extern uint16_t launch_ble_test_mbuf_requested;
extern unsigned launch_ble_test_large_alloc_failures;
#define MYNEWT_VAL(x) MYNEWT_VAL_##x
#define MYNEWT_VAL_BLE_CONTROLLER 0
#define CONFIG_BT_NIMBLE_LEGACY_VHCI_ENABLE 1
#define OS_MBUF_TRAILINGSPACE(mbuf) (sizeof((mbuf)->data) - (size_t)((mbuf)->om_data - (mbuf)->data) - (mbuf)->len)

static inline uint16_t ble_att_mtu(uint16_t connection) {
    (void)connection;
    return launch_ble_test_att_mtu;
}

static inline int os_mbuf_free_chain(struct os_mbuf *mbuf) {
    (void)mbuf;
    ++launch_ble_test_mbuf_free_calls;
    return 0;
}

static inline uint16_t OS_MBUF_PKTLEN(const struct os_mbuf *mbuf) {
    return mbuf == NULL ? 0u : mbuf->len;
}

static inline struct os_mbuf *ble_hs_mbuf_from_flat(const void *data,
                                                    uint16_t length) {
    static struct os_mbuf mbuf;
    if (launch_ble_test_indication_busy && launch_ble_test_competing_mbuf_failures) {
        --launch_ble_test_competing_mbuf_failures;
        return NULL;
    }
    if (launch_ble_test_mbuf_failures_remaining != 0u) {
        launch_ble_test_mbuf_failures_remaining--;
        return NULL;
    }
    if (data == NULL || length > sizeof(mbuf.data))
        return NULL;
    mbuf.om_data = mbuf.data;
    memcpy(mbuf.data, data, length);
    mbuf.len = length;
    return &mbuf;
}

static inline struct os_mbuf *os_msys_get_pkthdr(uint16_t size, uint16_t user_header) {
    static struct os_mbuf mbuf;
    (void)user_header;
    launch_ble_test_mbuf_requested = size;
    if (size > 34u && launch_ble_test_large_alloc_failures) {
        --launch_ble_test_large_alloc_failures;
        return NULL;
    }
    if (launch_ble_test_indication_busy && launch_ble_test_competing_mbuf_failures) {
        --launch_ble_test_competing_mbuf_failures;
        return NULL;
    }
    if (launch_ble_test_mbuf_failures_remaining) {
        --launch_ble_test_mbuf_failures_remaining;
        return NULL;
    }
    if (size > sizeof(mbuf.data)) return NULL;
    mbuf.om_data = mbuf.data;
    mbuf.len = 0u;
    return &mbuf;
}

static inline int os_mbuf_append(struct os_mbuf *mbuf, const void *data,
                                 uint16_t length) {
    ++launch_ble_test_mbuf_append_calls;
    if (launch_ble_test_mbuf_fail_on_append_call == launch_ble_test_mbuf_append_calls)
        return -1;
    if (launch_ble_test_mbuf_append_failures_remaining != 0u) {
        --launch_ble_test_mbuf_append_failures_remaining;
        return -1;
    }
    if (mbuf != NULL && mbuf->om_data == NULL) mbuf->om_data = mbuf->data;
    if (mbuf == NULL || data == NULL || length > OS_MBUF_TRAILINGSPACE(mbuf))
        return -1;
    memcpy(mbuf->om_data + mbuf->len, data, length);
    mbuf->len = (uint16_t)(mbuf->len + length);
    return 0;
}

static inline int os_mbuf_copydata(const struct os_mbuf *mbuf, uint16_t offset,
                                   uint16_t length, void *out) {
    if (mbuf == NULL || out == NULL || offset > mbuf->len ||
        length > mbuf->len - offset)
        return -1;
    memcpy(out, (mbuf->om_data != NULL ? mbuf->om_data : mbuf->data) + offset, length);
    return 0;
}

struct ble_gap_conn_desc {
    uint16_t conn_handle;
    struct { uint8_t val[6]; } peer_id_addr;
    struct { int encrypted; int authenticated; int bonded; } sec_state;
    uint16_t conn_itvl;
    uint16_t conn_latency;
    uint16_t supervision_timeout;
};

struct ble_gap_upd_params {
    uint16_t itvl_min;
    uint16_t itvl_max;
    uint16_t latency;
    uint16_t supervision_timeout;
    uint16_t min_ce_len;
    uint16_t max_ce_len;
};

struct ble_gap_event {
    int type;
    union {
        struct { int status; uint16_t conn_handle; } connect;
        struct { int reason; struct ble_gap_conn_desc conn; } disconnect;
        struct { int status; uint16_t conn_handle; } enc_change;
        struct { int status; uint16_t conn_handle; } conn_update;
        struct { uint16_t attr_handle; uint16_t conn_handle; int status; } notify_tx;
        struct {
            uint16_t attr_handle;
            uint16_t conn_handle;
            uint8_t reason;
            uint8_t prev_notify;
            uint8_t prev_indicate;
            uint8_t cur_notify;
            uint8_t cur_indicate;
        } subscribe;
    };
};

struct ble_gatt_access_ctxt {
    int op;
    struct os_mbuf *om;
};

struct ble_gatt_chr_def {
    const void *uuid;
    int (*access_cb)(uint16_t, uint16_t, struct ble_gatt_access_ctxt *, void *);
    void *arg;
    uint16_t flags;
    uint16_t *val_handle;
};

struct ble_gatt_svc_def {
    uint16_t type;
    const void *uuid;
    struct ble_gatt_chr_def *characteristics;
};

typedef int (*launch_ble_test_access_cb_t)(
    uint16_t, uint16_t, struct ble_gatt_access_ctxt *, void *);

struct ble_store_status_event {
    int event_code;
    union { struct { int obj_type; const union ble_store_value *value; } overflow; };
};
union ble_store_value { struct { uint16_t chr_val_handle; } cccd; };
#define BLE_STORE_EVENT_OVERFLOW 1
#define BLE_STORE_OBJ_TYPE_CCCD 3
#define MALLOC_CAP_INTERNAL 1u
#define MALLOC_CAP_8BIT 2u
static inline size_t heap_caps_get_free_size(unsigned caps) { (void)caps; return 4096u; }
static inline size_t heap_caps_get_largest_free_block(unsigned caps) { (void)caps; return 2048u; }
extern int launch_ble_test_store_status_result;
extern unsigned launch_ble_test_store_status_calls;
struct ble_hs_cfg_stub {
    void (*reset_cb)(int);
    void (*sync_cb)(void);
    int (*store_status_cb)(struct ble_store_status_event *, void *);
    int sm_bonding;
    int sm_mitm;
    int sm_sc;
    int sm_io_cap;
    int sm_our_key_dist;
    int sm_their_key_dist;
};
struct ble_gap_event;
extern struct ble_hs_cfg_stub ble_hs_cfg;
extern int launch_ble_test_indicate_status;
extern int launch_ble_test_conn_find_status;
extern uint16_t launch_ble_test_conn_find_handle;
extern int launch_ble_test_conn_encrypted;
extern int launch_ble_test_conn_authenticated;
extern int launch_ble_test_conn_bonded;
extern uint16_t launch_ble_test_conn_interval;
extern uint16_t launch_ble_test_conn_latency;
extern uint16_t launch_ble_test_conn_supervision_timeout;
extern int launch_ble_test_gap_update_status;
extern unsigned launch_ble_test_gap_update_calls;
extern uint16_t launch_ble_test_gap_update_connection;
extern struct ble_gap_upd_params launch_ble_test_gap_update_params;
extern uint8_t launch_ble_test_conn_identity[6];
extern unsigned launch_ble_test_conn_find_calls;
extern int launch_ble_test_security_initiate_status;
extern unsigned launch_ble_test_security_initiate_calls;
extern uint16_t launch_ble_test_security_initiate_connection;
extern unsigned launch_ble_test_indicate_calls;
extern unsigned launch_ble_test_indicate_fail_on_call;
extern unsigned launch_ble_test_indicate_payload_count;
extern unsigned launch_ble_test_indicate_payload_lengths[80];
extern uint8_t launch_ble_test_indicate_payloads[80][256];
extern int launch_ble_test_notify_sync_completion;
extern unsigned launch_ble_test_gatt_changed_calls;
extern uint16_t launch_ble_test_gatt_changed_start;
extern uint16_t launch_ble_test_gatt_changed_end;
extern unsigned launch_ble_test_find_chr_calls;
extern int launch_ble_test_find_chr_status;
extern uint16_t launch_ble_test_find_chr_service_uuid;
extern uint16_t launch_ble_test_find_chr_characteristic_uuid;
extern uint16_t launch_ble_test_service_changed_handle;
extern int launch_ble_test_find_chr_requires_sync;
extern unsigned launch_ble_test_notify_callback_depth;
extern unsigned launch_ble_test_notify_max_callback_depth;
extern unsigned launch_ble_test_notify_payload_count;
extern unsigned launch_ble_test_notify_payload_lengths[80];
extern uint8_t launch_ble_test_notify_payloads[80][256];
extern int launch_ble_test_ensure_addr_status;
extern unsigned launch_ble_test_ensure_addr_calls;
extern int launch_ble_test_name_status;
extern unsigned launch_ble_test_name_calls;
extern uint8_t launch_ble_test_name[32];
extern unsigned launch_ble_test_name_length;
extern int launch_ble_test_adv_fields_status;
extern int launch_ble_test_adv_rsp_fields_status;
extern unsigned launch_ble_test_adv_rsp_fields_failures_remaining;
extern unsigned launch_ble_test_adv_fields_calls;
extern unsigned launch_ble_test_adv_rsp_fields_calls;
extern struct ble_hs_adv_fields launch_ble_test_adv_fields;
extern struct ble_hs_adv_fields launch_ble_test_adv_rsp_fields;
extern ble_uuid128_t launch_ble_test_adv_uuid;
extern uint8_t launch_ble_test_adv_name[32];
extern unsigned launch_ble_test_adv_name_length;
extern uint8_t launch_ble_test_adv_payload_length;
extern uint8_t launch_ble_test_adv_rsp_payload_length;
extern unsigned launch_ble_test_sync_call_order[8];
extern unsigned launch_ble_test_sync_call_order_count;
extern unsigned launch_ble_test_log_count;
extern char launch_ble_test_log_stage[32];
extern int launch_ble_test_log_status;
void launch_ble_test_log_failure(const char *stage, int status);
#define ESP_LOGE(tag, format, ...) \
    do { (void)(tag); (void)(format); launch_ble_test_log_failure(__VA_ARGS__); } while (0)
static inline void launch_ble_test_log_ignore(const char *tag,
                                              const char *format, ...) {
    (void)tag;
    (void)format;
}
#define ESP_LOGI(tag, format, ...) \
    launch_ble_test_log_ignore(tag, format, __VA_ARGS__)
#define ESP_LOGW(tag, format, ...) \
    launch_ble_test_log_ignore(tag, format, __VA_ARGS__)

enum {
    LAUNCH_BLE_TEST_SYNC_CALL_ENSURE_ADDR = 1u,
    LAUNCH_BLE_TEST_SYNC_CALL_INFER_ADDR,
};

static inline void launch_ble_test_record_sync_call(unsigned call) {
    if (launch_ble_test_sync_call_order_count < 8u)
        launch_ble_test_sync_call_order[launch_ble_test_sync_call_order_count++] = call;
}

#define LAUNCH_BLE_TEST_CALL_ORDER_CAPACITY 32u
enum {
    LAUNCH_BLE_TEST_CALL_NIMBLE_INIT = 1u,
    LAUNCH_BLE_TEST_CALL_GAP_INIT,
    LAUNCH_BLE_TEST_CALL_GATT_INIT,
    LAUNCH_BLE_TEST_CALL_GATTS_COUNT,
    LAUNCH_BLE_TEST_CALL_GATTS_ADD,
    LAUNCH_BLE_TEST_CALL_STORE_INIT,
    LAUNCH_BLE_TEST_CALL_HOST_ENABLE,
    LAUNCH_BLE_TEST_CALL_HOST_STATIC_CREATE,
    LAUNCH_BLE_TEST_CALL_HOST_DELETE,
    LAUNCH_BLE_TEST_CALL_PORT_STOP,
    LAUNCH_BLE_TEST_CALL_PORT_DEINIT,
};
extern unsigned launch_ble_test_call_order[LAUNCH_BLE_TEST_CALL_ORDER_CAPACITY];
extern unsigned launch_ble_test_call_order_count;
extern int launch_ble_test_order_violation;
extern int launch_ble_test_port_initialized;
extern int launch_ble_test_gatts_count_status;
extern int launch_ble_test_gatts_add_status;
extern int launch_ble_test_nimble_init_status;
extern int launch_ble_test_nimble_enable_status;
extern unsigned launch_ble_test_nimble_port_stop_calls;
extern unsigned launch_ble_test_nimble_port_deinit_calls;
extern unsigned launch_ble_test_host_task_start_calls;
extern int launch_ble_test_nimble_port_stop_status;
extern int launch_ble_test_nimble_port_stop_runs_host_task;
extern int launch_ble_test_static_task_create_status;
extern unsigned launch_ble_test_static_task_create_calls;
extern unsigned launch_ble_test_static_task_delete_calls;
extern uint32_t launch_ble_test_static_task_stack_depth;
extern UBaseType_t launch_ble_test_static_task_priority;
extern BaseType_t launch_ble_test_static_task_core;
extern void *launch_ble_test_static_task_parameter;
extern StackType_t *launch_ble_test_static_stack_buffer;
extern StaticTask_t *launch_ble_test_static_task_buffer;
extern int launch_ble_test_static_task_handle_alive;
extern unsigned launch_ble_test_host_task_suspend_calls;
extern int launch_ble_test_host_task_suspended;
extern long long launch_ble_test_time_us;
extern long long launch_ble_test_timer_step_us;
extern unsigned launch_ble_test_mbuf_failures_remaining;
extern int launch_ble_test_infer_status;
extern uint8_t launch_ble_test_inferred_addr_type;
extern unsigned launch_ble_test_infer_calls;
extern int launch_ble_test_infer_output_null;
#define LAUNCH_BLE_TEST_ADV_CALL_CAPACITY 8u
extern uint8_t launch_ble_test_adv_addr_types[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
extern uint8_t launch_ble_test_adv_conn_modes[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
extern uint8_t launch_ble_test_adv_disc_modes[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
extern uint8_t launch_ble_test_adv_params_null[LAUNCH_BLE_TEST_ADV_CALL_CAPACITY];
extern unsigned launch_ble_test_adv_call_count;
extern int launch_ble_test_adv_status;
extern int (*launch_ble_test_gap_callback)(struct ble_gap_event *, void *);
extern void *launch_ble_test_gap_context;
extern void (*launch_ble_test_host_task_fn)(void *);
extern uint16_t launch_ble_test_characteristic_flags[6];
extern launch_ble_test_access_cb_t launch_ble_test_access_callbacks[6];
extern void *launch_ble_test_access_args[6];

static inline void launch_ble_test_record_call(unsigned call) {
    if (launch_ble_test_call_order_count < LAUNCH_BLE_TEST_CALL_ORDER_CAPACITY)
        launch_ble_test_call_order[launch_ble_test_call_order_count++] = call;
}

enum {
    BLE_GATT_ACCESS_OP_READ_CHR = 0,
    BLE_GATT_ACCESS_OP_WRITE_CHR = 1,
    BLE_ATT_ACCESS_OP_READ = 1,
    BLE_ATT_ACCESS_OP_WRITE = 2,
    BLE_ATT_ERR_UNLIKELY = 14,
    BLE_ATT_ERR_INSUFFICIENT_AUTHEN = 5,
    BLE_ATT_ERR_INSUFFICIENT_RES = 17,
    BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN = 13,
    BLE_GAP_EVENT_CONNECT = 1,
    BLE_GAP_EVENT_DISCONNECT = 2,
    BLE_GAP_EVENT_ENC_CHANGE = 3,
    BLE_GAP_EVENT_NOTIFY_TX = 4,
    BLE_GAP_EVENT_SUBSCRIBE = 5,
    BLE_GAP_EVENT_CONN_UPDATE = 6,
    BLE_GATT_SVC_TYPE_PRIMARY = 1,
    BLE_GATT_CHR_F_READ = 1u << 0,
    BLE_GATT_CHR_F_WRITE = 1u << 1,
    BLE_GATT_CHR_F_NOTIFY = 1u << 2,
    BLE_GATT_CHR_F_INDICATE = 1u << 3,
    BLE_GATT_CHR_F_READ_ENC = 1u << 4,
    BLE_GATT_CHR_F_WRITE_ENC = 1u << 5,
    BLE_HS_EDONE = 5,
    BLE_HS_ENOENT = 5,
    BLE_HS_EINVAL = 22,
    BLE_HS_KEY_DIST_ENC_KEY = 1,
    BLE_HS_KEY_DIST_ID_KEY = 2,
    BLE_OWN_ADDR_PUBLIC = 0,
    BLE_OWN_ADDR_RANDOM = 1,
    BLE_SM_IO_CAP_NO_IO = 3,
};
#define BLE_HS_FOREVER UINT32_MAX
#define ESP_OK 0

static inline int ble_gatts_indicate_custom(uint16_t connection,
                                             uint16_t attribute,
                                             struct os_mbuf *mbuf) {
    (void)connection;
    (void)attribute;
    if (mbuf != NULL && launch_ble_test_indicate_payload_count < 80u) {
        unsigned index = launch_ble_test_indicate_payload_count++;
        launch_ble_test_indicate_payload_lengths[index] = mbuf->len;
        memcpy(launch_ble_test_indicate_payloads[index], mbuf->om_data, mbuf->len);
    }
    launch_ble_test_indicate_calls++;
    launch_ble_test_indication_busy = true;
    if (launch_ble_test_indicate_fail_on_call != 0u &&
        launch_ble_test_indicate_calls == launch_ble_test_indicate_fail_on_call)
        return -1;
    return launch_ble_test_indicate_status;
}

static inline int ble_gatts_notify_custom(uint16_t connection,
                                           uint16_t attribute,
                                           struct os_mbuf *mbuf) {
    if (mbuf != NULL && launch_ble_test_notify_payload_count < 80u) {
        unsigned index = launch_ble_test_notify_payload_count++;
        launch_ble_test_notify_payload_lengths[index] = mbuf->len;
        memcpy(launch_ble_test_notify_payloads[index], mbuf->om_data, mbuf->len);
    }
    if (launch_ble_test_notify_sync_completion &&
        launch_ble_test_gap_callback != NULL &&
        launch_ble_test_notify_callback_depth < 8u) {
        struct ble_gap_event event;
        memset(&event, 0, sizeof(event));
        event.type = BLE_GAP_EVENT_NOTIFY_TX;
        event.notify_tx.attr_handle = attribute;
        event.notify_tx.conn_handle = connection;
        event.notify_tx.status = 0;
        launch_ble_test_notify_callback_depth++;
        if (launch_ble_test_notify_callback_depth >
            launch_ble_test_notify_max_callback_depth)
            launch_ble_test_notify_max_callback_depth =
                launch_ble_test_notify_callback_depth;
        (void)launch_ble_test_gap_callback(&event, launch_ble_test_gap_context);
        launch_ble_test_notify_callback_depth--;
    }
    return launch_ble_test_indicate_status;
}

static inline int ble_gap_conn_find(uint16_t connection,
                                    struct ble_gap_conn_desc *descriptor) {
    launch_ble_test_conn_find_calls++;
    if (connection != launch_ble_test_conn_find_handle)
        return -1;
    if (launch_ble_test_conn_find_status != 0)
        return launch_ble_test_conn_find_status;
    if (descriptor != NULL) {
        memset(descriptor, 0, sizeof(*descriptor));
        descriptor->conn_handle = connection;
        memcpy(descriptor->peer_id_addr.val, launch_ble_test_conn_identity,
               sizeof(descriptor->peer_id_addr.val));
        descriptor->sec_state.encrypted = launch_ble_test_conn_encrypted;
        descriptor->sec_state.authenticated = launch_ble_test_conn_authenticated;
        descriptor->sec_state.bonded = launch_ble_test_conn_bonded;
        descriptor->conn_itvl = launch_ble_test_conn_interval;
        descriptor->conn_latency = launch_ble_test_conn_latency;
        descriptor->supervision_timeout = launch_ble_test_conn_supervision_timeout;
    }
    return 0;
}

static inline int ble_gap_security_initiate(uint16_t connection) {
    launch_ble_test_security_initiate_calls++;
    launch_ble_test_security_initiate_connection = connection;
    return launch_ble_test_security_initiate_status;
}

static inline int ble_gap_update_params(
    uint16_t connection, const struct ble_gap_upd_params *params) {
    launch_ble_test_gap_update_calls++;
    launch_ble_test_gap_update_connection = connection;
    if (params != NULL)
        launch_ble_test_gap_update_params = *params;
    return launch_ble_test_gap_update_status;
}

static inline uint8_t launch_ble_test_adv_fields_size(
    const struct ble_hs_adv_fields *fields) {
    uint16_t length = 0u;
    if (fields == NULL)
        return 0u;
    if (fields->flags != 0u)
        length += 3u;
    if (fields->uuids128 != NULL && fields->num_uuids128 != 0u)
        length = (uint16_t)(length + 2u + 16u * fields->num_uuids128);
    if (fields->name != NULL && fields->name_len != 0u)
        length = (uint16_t)(length + 2u + fields->name_len);
    return length > UINT8_MAX ? UINT8_MAX : (uint8_t)length;
}

static inline int ble_gap_adv_set_fields(const struct ble_hs_adv_fields *fields) {
    launch_ble_test_adv_fields_calls++;
    if (fields != NULL) {
        launch_ble_test_adv_fields = *fields;
        launch_ble_test_adv_uuid = (ble_uuid128_t){0};
        if (fields->uuids128 != NULL && fields->num_uuids128 != 0u) {
            launch_ble_test_adv_uuid = fields->uuids128[0];
            launch_ble_test_adv_fields.uuids128 = &launch_ble_test_adv_uuid;
        }
        launch_ble_test_adv_fields.flags = fields->flags;
        launch_ble_test_adv_fields.uuids128_is_complete = fields->uuids128_is_complete;
        launch_ble_test_adv_payload_length = launch_ble_test_adv_fields_size(fields);
    }
    return launch_ble_test_adv_fields_status;
}

static inline int ble_gap_adv_rsp_set_fields(const struct ble_hs_adv_fields *fields) {
    launch_ble_test_adv_rsp_fields_calls++;
    if (fields != NULL) {
        launch_ble_test_adv_rsp_fields = *fields;
        launch_ble_test_adv_name_length = fields->name_len;
        if (fields->name != NULL && fields->name_len <= sizeof(launch_ble_test_adv_name)) {
            memcpy(launch_ble_test_adv_name, fields->name, fields->name_len);
            launch_ble_test_adv_rsp_fields.name = launch_ble_test_adv_name;
        }
        launch_ble_test_adv_rsp_fields.name_len = fields->name_len;
        launch_ble_test_adv_rsp_fields.name_is_complete = fields->name_is_complete;
        launch_ble_test_adv_rsp_payload_length = launch_ble_test_adv_fields_size(fields);
    }
    if (launch_ble_test_adv_rsp_fields_failures_remaining != 0u) {
        launch_ble_test_adv_rsp_fields_failures_remaining--;
        return -207;
    }
    return launch_ble_test_adv_rsp_fields_status;
}

static inline int ble_gap_adv_start(int own_addr, const void *direct_addr,
                                    uint32_t duration,
                                    const struct ble_gap_adv_params *params,
                                    int (*cb)(struct ble_gap_event *, void *),
                                    void *context) {
    (void)direct_addr; (void)duration;
    unsigned call = launch_ble_test_adv_call_count;
    if (call < LAUNCH_BLE_TEST_ADV_CALL_CAPACITY) {
        launch_ble_test_adv_addr_types[call] = (uint8_t)own_addr;
        launch_ble_test_adv_params_null[call] = params == NULL;
        launch_ble_test_adv_conn_modes[call] = params == NULL ? UINT8_MAX : params->conn_mode;
        launch_ble_test_adv_disc_modes[call] = params == NULL ? UINT8_MAX : params->disc_mode;
        launch_ble_test_adv_call_count++;
    }
    launch_ble_test_gap_callback = cb;
    launch_ble_test_gap_context = context;
    return launch_ble_test_adv_status;
}

static inline int ble_gatts_count_cfg(struct ble_gatt_svc_def *services) {
    if (services != NULL && services->characteristics != NULL) {
        for (unsigned index = 0u; index < 6u; ++index) {
            if (services->characteristics[index].val_handle == NULL)
                break;
            launch_ble_test_characteristic_flags[index] =
                services->characteristics[index].flags;
            launch_ble_test_access_callbacks[index] =
                services->characteristics[index].access_cb;
            launch_ble_test_access_args[index] =
                services->characteristics[index].arg;
        }
    }
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_GATTS_COUNT);
    if (!launch_ble_test_port_initialized)
        launch_ble_test_order_violation = 1;
    return launch_ble_test_gatts_count_status;
}

static inline int ble_gatts_add_svcs(struct ble_gatt_svc_def *services) {
    if (services != NULL && services->characteristics != NULL) {
        for (unsigned index = 0u; index < 6u; ++index) {
            if (services->characteristics[index].val_handle == NULL)
                break;
            *services->characteristics[index].val_handle = (uint16_t)(100u + index);
        }
    }
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_GATTS_ADD);
    if (!launch_ble_test_port_initialized)
        launch_ble_test_order_violation = 1;
    return launch_ble_test_gatts_add_status;
}

static inline int ble_gatts_find_chr(const ble_uuid_t *service_uuid,
                                     const ble_uuid_t *characteristic_uuid,
                                     uint16_t *definition_handle,
                                     uint16_t *value_handle) {
    launch_ble_test_find_chr_calls++;
    launch_ble_test_find_chr_service_uuid =
        service_uuid == NULL ? 0u : service_uuid->value;
    launch_ble_test_find_chr_characteristic_uuid =
        characteristic_uuid == NULL ? 0u : characteristic_uuid->value;
    if (launch_ble_test_find_chr_requires_sync &&
        launch_ble_test_sync_call_order_count < 2u)
        return BLE_HS_ENOENT;
    if (launch_ble_test_find_chr_status != 0)
        return launch_ble_test_find_chr_status;
    if (definition_handle != NULL)
        *definition_handle = (uint16_t)(launch_ble_test_service_changed_handle - 1u);
    if (value_handle != NULL)
        *value_handle = launch_ble_test_service_changed_handle;
    return ESP_OK;
}

static inline int ble_hs_id_infer_auto(int privacy, void *out) {
    (void)privacy;
    launch_ble_test_record_sync_call(LAUNCH_BLE_TEST_SYNC_CALL_INFER_ADDR);
    launch_ble_test_infer_calls++;
    if (out == NULL) {
        launch_ble_test_infer_output_null = 1;
        return -1;
    }
    if (launch_ble_test_infer_status != ESP_OK)
        return launch_ble_test_infer_status;
    *(uint8_t *)out = launch_ble_test_inferred_addr_type;
    return ESP_OK;
}

static inline int ble_hs_util_ensure_addr(int prefer_random) {
    (void)prefer_random;
    launch_ble_test_record_sync_call(LAUNCH_BLE_TEST_SYNC_CALL_ENSURE_ADDR);
    launch_ble_test_ensure_addr_calls++;
    return launch_ble_test_ensure_addr_status;
}

static inline int ble_svc_gap_device_name_set(const char *name) {
    launch_ble_test_name_calls++;
    launch_ble_test_name_length = name == NULL ? 0u : strlen(name);
    if (name != NULL && launch_ble_test_name_length <= sizeof(launch_ble_test_name))
        memcpy(launch_ble_test_name, name, launch_ble_test_name_length);
    return launch_ble_test_name_status;
}
static inline void ble_svc_gap_init(void) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_GAP_INIT);
    if (!launch_ble_test_port_initialized)
        launch_ble_test_order_violation = 1;
}
static inline void ble_svc_gatt_init(void) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_GATT_INIT);
    if (!launch_ble_test_port_initialized)
        launch_ble_test_order_violation = 1;
}
static inline void ble_svc_gatt_changed(uint16_t start_handle,
                                        uint16_t end_handle) {
    launch_ble_test_gatt_changed_calls++;
    launch_ble_test_gatt_changed_start = start_handle;
    launch_ble_test_gatt_changed_end = end_handle;
}
static inline void ble_store_config_init(void) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_STORE_INIT);
}
static inline int ble_store_util_status_rr(struct ble_store_status_event *event, void *arg) {
    (void)event; (void)arg;
    launch_ble_test_store_status_calls++;
    return launch_ble_test_store_status_result;
}
static inline int nimble_port_init(void) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_NIMBLE_INIT);
    if (launch_ble_test_nimble_init_status == ESP_OK)
        launch_ble_test_port_initialized = 1;
    return launch_ble_test_nimble_init_status;
}
static inline int esp_nimble_enable(void (*task)(void *)) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_HOST_ENABLE);
    if (launch_ble_test_nimble_enable_status != ESP_OK)
        return launch_ble_test_nimble_enable_status;
    launch_ble_test_host_task_fn = task;
    launch_ble_test_host_task_start_calls++;
    if (ble_hs_cfg.sync_cb != NULL)
        ble_hs_cfg.sync_cb();
    return ESP_OK;
}
static inline TaskHandle_t xTaskCreateStaticPinnedToCore(
    TaskFunction_t task, const char *name, const uint32_t stack_depth,
    void *parameter, UBaseType_t priority, StackType_t *stack_buffer,
    StaticTask_t *task_buffer, const BaseType_t core) {
    static int task_token;
    (void)name;
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_HOST_STATIC_CREATE);
    launch_ble_test_static_task_create_calls++;
    launch_ble_test_static_task_stack_depth = stack_depth;
    launch_ble_test_static_task_priority = priority;
    launch_ble_test_static_task_core = core;
    launch_ble_test_static_task_parameter = parameter;
    launch_ble_test_static_stack_buffer = stack_buffer;
    launch_ble_test_static_task_buffer = task_buffer;
    if (launch_ble_test_static_task_create_status != ESP_OK)
        return NULL;
    launch_ble_test_static_task_handle_alive = 1;
    launch_ble_test_host_task_fn = task;
    if (ble_hs_cfg.sync_cb != NULL)
        ble_hs_cfg.sync_cb();
    return (TaskHandle_t)&task_token;
}
static inline void vTaskDelete(TaskHandle_t task) {
    (void)task;
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_HOST_DELETE);
    launch_ble_test_static_task_delete_calls++;
    launch_ble_test_static_task_handle_alive = 0;
    launch_ble_test_host_task_fn = NULL;
}
static inline void vTaskSuspend(TaskHandle_t task) {
    (void)task;
    launch_ble_test_host_task_suspend_calls++;
    launch_ble_test_host_task_suspended = 1;
}
static inline void nimble_port_run(void) {}
static inline void nimble_port_freertos_deinit(void) {}
static inline int nimble_port_stop(void) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_PORT_STOP);
    launch_ble_test_nimble_port_stop_calls++;
    if (launch_ble_test_nimble_port_stop_status != ESP_OK)
        return launch_ble_test_nimble_port_stop_status;
    if (launch_ble_test_nimble_port_stop_runs_host_task &&
        launch_ble_test_host_task_fn != NULL)
        launch_ble_test_host_task_fn(NULL);
    return 0;
}
static inline int nimble_port_deinit(void) {
    launch_ble_test_record_call(LAUNCH_BLE_TEST_CALL_PORT_DEINIT);
    launch_ble_test_nimble_port_deinit_calls++;
    launch_ble_test_port_initialized = 0;
    return 0;
}
static inline void vTaskDelay(unsigned long ticks) { (void)ticks; }
static inline unsigned long pdMS_TO_TICKS(unsigned long ms) { return ms; }
static inline long long esp_timer_get_time(void) {
    long long now = launch_ble_test_time_us;
    launch_ble_test_time_us += launch_ble_test_timer_step_us;
    return now;
}

#endif
