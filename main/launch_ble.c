/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_ble.h"

#include <limits.h>
#include <string.h>

#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
#include "esp_attr.h"
static DRAM_ATTR __attribute__((aligned(4)))
    uint8_t launch_ble_latest_storage[LAUNCH_BLE_CHARACTERISTIC_COUNT][OPS_BLE_MAX_MESSAGE];
#else
static uint8_t launch_ble_latest_storage[LAUNCH_BLE_CHARACTERISTIC_COUNT][OPS_BLE_MAX_MESSAGE];
#endif

static ops_ble_reassembler_t launch_ble_inbound[LAUNCH_BLE_CHARACTERISTIC_COUNT];
static uint8_t launch_ble_inbound_output[OPS_BLE_MAX_MESSAGE];

static void latest_lock(launch_ble_t *ble) {
#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
    (void)xSemaphoreTake(ble->latest_mutex, portMAX_DELAY);
#else
    (void)pthread_mutex_lock(&ble->latest_mutex);
#endif
}

static void latest_unlock(launch_ble_t *ble) {
#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
    (void)xSemaphoreGive(ble->latest_mutex);
#else
    (void)pthread_mutex_unlock(&ble->latest_mutex);
#endif
}

static void latest_store(launch_ble_t *ble, uint8_t characteristic,
                         const uint8_t *message, size_t length) {
    latest_lock(ble);
    memcpy(ble->latest[characteristic], message, length);
    ble->latest_length[characteristic] = (uint16_t)length;
    latest_unlock(ble);
}

static bool latest_copy(const launch_ble_t *ble, uint8_t characteristic,
                        uint8_t *out, size_t capacity, size_t *length) {
    launch_ble_t *mutable_ble = (launch_ble_t *)ble;
    uint16_t latest_length;
    if (ble == NULL || out == NULL || length == NULL ||
        characteristic >= LAUNCH_BLE_CHARACTERISTIC_COUNT)
        return false;
    latest_lock(mutable_ble);
    latest_length = ble->latest_length[characteristic];
    if (latest_length > capacity) {
        latest_unlock(mutable_ble);
        return false;
    }
    memcpy(out, ble->latest[characteristic], latest_length);
    latest_unlock(mutable_ble);
    *length = latest_length;
    return true;
}

static bool characteristic_indicates(uint8_t characteristic) {
    return characteristic == 2u || characteristic == 3u;
}

static uint32_t next_indication_generation(launch_ble_t *ble) {
    ble->indication_next_generation++;
    if (ble->indication_next_generation == 0u)
        ble->indication_next_generation = 1u;
    return ble->indication_next_generation;
}

static void update_latest_if_newer(launch_ble_t *ble, uint8_t characteristic,
                                   const uint8_t *message, size_t length,
                                   uint32_t generation) {
    if (ble == NULL || message == NULL || characteristic >= LAUNCH_BLE_CHARACTERISTIC_COUNT ||
        generation == 0u || length > OPS_BLE_MAX_MESSAGE)
        return;
    latest_lock(ble);
    if (generation < ble->latest_generation[characteristic]) {
        latest_unlock(ble);
        return;
    }
    memcpy(ble->latest[characteristic], message, length);
    ble->latest_length[characteristic] = (uint16_t)length;
    ble->latest_generation[characteristic] = generation;
    latest_unlock(ble);
}

static void clear_connection_state(launch_ble_t *ble) {
    atomic_store_explicit(&ble->connection_handle, LAUNCH_BLE_NO_CONNECTION,
                          memory_order_release);
    memset(ble->tx_active, 0, sizeof(ble->tx_active));
    for (size_t characteristic = 0u;
         characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++characteristic) {
        atomic_store_explicit(&ble->tx_completion_pending[characteristic], false,
                              memory_order_release);
        atomic_store_explicit(&ble->tx_completion_status[characteristic], 0,
                              memory_order_relaxed);
    }
    memset(ble->tx_queue_count, 0, sizeof(ble->tx_queue_count));
    memset(ble->tx_queue_head, 0, sizeof(ble->tx_queue_head));
    memset(ble->tx_offset, 0, sizeof(ble->tx_offset));
    memset(ble->tx_length, 0, sizeof(ble->tx_length));
    memset(ble->tx_retry_pending, 0, sizeof(ble->tx_retry_pending));
    memset(ble->tx_retry_attempts, 0, sizeof(ble->tx_retry_attempts));
    memset(ble->tx_retry_started_us, 0, sizeof(ble->tx_retry_started_us));
    memset(ble->tx_retry_next_us, 0, sizeof(ble->tx_retry_next_us));
    ble->result_tx_attempt_offset = 0u;
    ble->result_tx_attempt_chunk = 0u;
    ble->result_tx_attempt_count = 0u;
    ble->result_tx_last_notify_status = 0;
    memset(ble->tx_transfer_id, 0, sizeof(ble->tx_transfer_id));
    memset(ble->tx_completed_transfer_id, 0,
           sizeof(ble->tx_completed_transfer_id));
    memset(ble->tx_failed_transfer_id, 0,
           sizeof(ble->tx_failed_transfer_id));
    memset(ble->subscription_known, 0, sizeof(ble->subscription_known));
    memset(ble->subscribed, 0, sizeof(ble->subscribed));
    ble->indication_active = false;
    ble->indication_retry_pending = false;
    ble->indication_reservation_active = false;
    ble->indication_queue_count = 0u;
    latest_lock(ble);
    memset(ble->peer_identity, 0, sizeof(ble->peer_identity));
    ble->peer_identity_valid = false;
    ble->peer_identity_generation = 0u;
    latest_unlock(ble);
    ble->security_failed = false;
    ble->raw_link_update_attempted = false;
    ble->raw_link_update_generation = 0u;
    atomic_store_explicit(&ble->raw_link_update_pending, false,
                          memory_order_release);
    atomic_store_explicit(&ble->raw_link_update_pending_generation, 0u,
                          memory_order_release);
    atomic_store_explicit(&ble->raw_link_update_actual_interval, 0u,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->raw_link_update_actual_latency, 0u,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->raw_link_update_actual_timeout, 0u,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->raw_link_update_actual_available, false,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->service_changed_subscribed, false,
                          memory_order_release);
    atomic_store_explicit(&ble->gatt_schema_reissue_pending, false,
                          memory_order_release);
    ble->lifecycle_active_generation = 0u;
    ble->reported_att_mtu = 0u;
    ble->result_priority_started_us = 0u;
    ble->result_priority_deadline_us = 0u;
    ble->result_priority_transfer_id = 0u;
}

#ifdef ESP_PLATFORM
static void clear_result_priority(launch_ble_t *ble, uint8_t characteristic) {
    if (characteristic != 4u) return;
    ble->result_priority_started_us = 0u;
    ble->result_priority_deadline_us = 0u;
    ble->result_priority_transfer_id = 0u;
}

#if !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
#include "sdkconfig.h"
/* Keep the production BLE image quiet enough for raw-transfer timing. A
 * stale sdkconfig can otherwise override sdkconfig.defaults and silently
 * re-enable per-event NimBLE INFO traffic. */
#if !defined(CONFIG_BT_NIMBLE_LOG_LEVEL_WARNING) || \
    defined(CONFIG_BT_NIMBLE_LOG_LEVEL_INFO) || \
    !defined(CONFIG_BT_NIMBLE_LOG_LEVEL) || CONFIG_BT_NIMBLE_LOG_LEVEL != 2
#error "OPSLaunch requires NimBLE WARNING logging (CONFIG_BT_NIMBLE_LOG_LEVEL=2)"
#endif
/* Five application subscriptions plus NimBLE's Service Changed indication
 * must fit for every supported bond. This store is global, not per peer. */
#if !defined(CONFIG_BT_NIMBLE_MAX_CCCDS) || !defined(CONFIG_BT_NIMBLE_MAX_BONDS) || \
    CONFIG_BT_NIMBLE_MAX_CCCDS < CONFIG_BT_NIMBLE_MAX_BONDS * 6
#error "NimBLE CCCD store must hold six subscriptions per bonded peer"
#endif
#if !defined(CONFIG_BT_NIMBLE_HOST_TASK_STACK_SIZE) || \
    CONFIG_BT_NIMBLE_HOST_TASK_STACK_SIZE < 4096
#error "OPSLaunch requires CONFIG_BT_NIMBLE_HOST_TASK_STACK_SIZE >= 4096"
#endif
#if !defined(CONFIG_BT_NIMBLE_SM_SC_ONLY) || CONFIG_BT_NIMBLE_SM_SC_ONLY != 0
#error "OPSLaunch Just Works policy requires CONFIG_BT_NIMBLE_SM_SC_ONLY=0; protected GATT accepts encrypted bonded links without MITM"
#endif
#endif

#ifdef OPSLAUNCH_BLE_HOST_ESP_TEST
#include "launch_ble_esp_stubs.h"
#else
#include "host/ble_hs.h"
#include "host/ble_att.h"
#include "host/ble_hs_mbuf.h"
#include "host/ble_gatt.h"
#include "host/ble_uuid.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "freertos/idf_additions.h"
#include "esp_err.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
#include "store/config/ble_store_config.h"
#include "host/ble_store.h"
#endif

extern void ble_store_config_init(void);

static const char *TAG = "launch_ble";

static launch_ble_t *active_ble;
static uint16_t characteristic_handles[LAUNCH_BLE_CHARACTERISTIC_COUNT];
static uint8_t active_own_addr_type;
static bool active_own_addr_type_valid;

/* Preserve the SDK's round-robin policy and defer all formatting to the owner
 * task. The snapshot is best effort if multiple overflows occur between pumps. */
static int store_status_with_diagnostics(struct ble_store_status_event *event,
                                         void *arg) {
    int status = ble_store_util_status_rr(event, arg);
    launch_ble_t *ble = active_ble;
    if (ble != NULL && event != NULL &&
        event->event_code == BLE_STORE_EVENT_OVERFLOW &&
        event->overflow.obj_type == BLE_STORE_OBJ_TYPE_CCCD) {
        uint16_t handle = event->overflow.value != NULL ?
            event->overflow.value->cccd.chr_val_handle : 0u;
        atomic_store_explicit(&ble->cccd_overflow_last_attr, handle,
                              memory_order_relaxed);
        atomic_store_explicit(&ble->cccd_overflow_last_status, status,
                              memory_order_relaxed);
        atomic_fetch_add_explicit(&ble->cccd_overflow_count, 1u,
                                  memory_order_release);
    }
    return status;
}
static StackType_t launch_ble_host_task_stack[NIMBLE_HS_STACK_SIZE]
    __attribute__((aligned(16)));
static StaticTask_t launch_ble_host_task_buffer;
static TaskHandle_t launch_ble_host_task_handle;

static bool characteristic_notifies(uint8_t characteristic) {
    return characteristic == 1u || characteristic == 4u ||
           characteristic == 5u;
}

/* A CCCD unsubscribe is a terminal boundary for notification work on that
   characteristic.  The owner loop performs this mutation after the GAP
   callback has queued the lifecycle record, so a deferred mbuf retry cannot
   race the subscription transition.  Latest-value storage remains intact for
   the long-read path; only transport work is discarded. */
static void cancel_characteristic_transport(launch_ble_t *ble,
                                            uint8_t characteristic) {
    if (ble == NULL || characteristic >= LAUNCH_BLE_CHARACTERISTIC_COUNT)
        return;

    bool had_work = ble->tx_active[characteristic] ||
                    ble->tx_retry_pending[characteristic] ||
                    ble->tx_queue_count[characteristic] != 0u ||
                    atomic_load_explicit(&ble->tx_completion_pending[characteristic],
                                         memory_order_acquire);

    if (ble->indication_active &&
        ble->indication_characteristic == characteristic) {
        had_work = true;
        ble->indication_active = false;
        ble->indication_retry_pending = false;
    }
    if (ble->indication_reservation_active &&
        ble->indication_reservation_characteristic == characteristic) {
        had_work = true;
        ble->indication_reservation_active = false;
    }

    /* Preserve queued indications belonging to other characteristics while
       compacting this characteristic out of the bounded FIFO. */
    uint8_t kept = 0u;
    for (uint8_t index = 0u; index < ble->indication_queue_count; ++index) {
        uint8_t source = (uint8_t)((ble->indication_queue_head + index) %
                                   LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
        if (ble->indication_queue_characteristic[source] == characteristic) {
            had_work = true;
            continue;
        }
        uint8_t destination = (uint8_t)((ble->indication_queue_head + kept) %
                                        LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
        if (destination != source) {
            memmove(ble->indication_queue[destination],
                    ble->indication_queue[source], OPS_BLE_MAX_MESSAGE);
            ble->indication_queue_length[destination] =
                ble->indication_queue_length[source];
            ble->indication_queue_characteristic[destination] =
                ble->indication_queue_characteristic[source];
            ble->indication_queue_generation[destination] =
                ble->indication_queue_generation[source];
            ble->indication_queue_latest_pending[destination] =
                ble->indication_queue_latest_pending[source];
        }
        kept++;
    }
    ble->indication_queue_count = kept;

    ble->tx_active[characteristic] = false;
    clear_result_priority(ble, characteristic);
    ble->tx_retry_pending[characteristic] = false;
    ble->tx_retry_attempts[characteristic] = 0u;
    ble->tx_retry_started_us[characteristic] = 0u;
    ble->tx_retry_next_us[characteristic] = 0u;
    ble->tx_queue_count[characteristic] = 0u;
    ble->tx_queue_head[characteristic] = 0u;
    atomic_store_explicit(&ble->tx_completion_pending[characteristic], false,
                          memory_order_release);
    atomic_store_explicit(&ble->tx_completion_status[characteristic], 0,
                          memory_order_relaxed);

    if (!had_work)
        return;
    ble->tx_failed_transfer_id[characteristic] =
        ble->tx_transfer_id[characteristic];
    ble->congested_notifications++;
    if (characteristic == 4u) {
        ble->result_tx_last_notify_status = INT_MIN;
        ESP_LOGI(TAG,
                 "BLE result_transfer_terminal channel=4 state=failed transfer=%u notify_status=%d current_offset=%u length=%u continuation=%u reason=unsubscribed client_receipt=unknown",
                 ble->tx_transfer_id[characteristic], INT_MIN,
                 ble->tx_offset[characteristic], ble->tx_length[characteristic],
                 ble->tx_offset[characteristic] < ble->tx_length[characteristic]);
    }
}

static int gap_event(struct ble_gap_event *event, void *arg);

static int apply_gap_advertising_name(const uint8_t *name, size_t length) {
    const char *fallback = "OPSLaunch";
    if (name == NULL || length == 0u) {
        name = (const uint8_t *)fallback;
        length = strlen(fallback);
    }
    if (length > 24u)
        return BLE_HS_EINVAL;
    int status = ble_svc_gap_device_name_set((const char *)name);
    if (status != 0)
        return status;
    return status;
}

static int apply_scan_response_name(const uint8_t *name, size_t length) {
    const char *fallback = "OPSLaunch";
    struct ble_hs_adv_fields scan_rsp_fields;
    if (name == NULL || length == 0u) {
        name = (const uint8_t *)fallback;
        length = strlen(fallback);
    }
    if (length > 24u)
        return BLE_HS_EINVAL;
    memset(&scan_rsp_fields, 0, sizeof(scan_rsp_fields));
    scan_rsp_fields.name = (uint8_t *)name;
    scan_rsp_fields.name_len = (uint8_t)length;
    scan_rsp_fields.name_is_complete = 1u;
    return ble_gap_adv_rsp_set_fields(&scan_rsp_fields);
}

static int apply_advertising_name(const uint8_t *name, size_t length) {
    int status = apply_gap_advertising_name(name, length);
    if (status != 0)
        return status;
    return apply_scan_response_name(name, length);
}

/* The GAP callbacks and the application owner can update the persisted name
   concurrently.  Snapshot the bounded NUL-terminated value under the same
   mutex used for the latest-value store, then make NimBLE calls after the
   mutex is released. */
static int apply_saved_advertising_name(launch_ble_t *ble,
                                        bool *snapshot_is_current) {
    uint8_t name[25];
    size_t length;
    uint32_t revision;
    if (ble == NULL)
        return BLE_HS_EINVAL;
    latest_lock(ble);
    length = ble->device_name_length;
    revision = ble->device_name_revision;
    if (length > 24u) {
        latest_unlock(ble);
        return BLE_HS_EINVAL;
    }
    memcpy(name, ble->device_name, length);
    name[length] = '\0';
    latest_unlock(ble);
    int status = apply_advertising_name(name, length);
    latest_lock(ble);
    const bool current = status == 0 && ble->device_name_revision == revision;
    /* Compare and update the dirty bit in the same critical section as the
       revision check. A newer setter cannot be erased by a stale apply. */
    ble->advertising_name_update_pending = !current;
    if (snapshot_is_current != NULL)
        *snapshot_is_current = current;
    latest_unlock(ble);
    return status;
}

static void log_startup_failure(const char *stage, int status) {
    ESP_LOGE(TAG, "BLE startup stage=%s status=%d", stage, status);
}

static int start_advertising(launch_ble_t *ble) {
    struct ble_gap_adv_params adv_params;
    int status;
    if (ble == NULL || ble != active_ble || !active_own_addr_type_valid) {
        status = BLE_HS_EINVAL;
        log_startup_failure("advertising-start", status);
        return status;
    }
    memset(&adv_params, 0, sizeof(adv_params));
    adv_params.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv_params.disc_mode = BLE_GAP_DISC_MODE_GEN;
    status = ble_gap_adv_start(active_own_addr_type, NULL, BLE_HS_FOREVER,
                               &adv_params, gap_event, ble);
    if (status != 0)
        log_startup_failure("advertising-start", status);
    return status;
}

static void lifecycle_note_overflow(launch_ble_t *ble) {
    atomic_store_explicit(&ble->lifecycle_overflow, true, memory_order_release);
    uint32_t count = atomic_load_explicit(&ble->lifecycle_overflow_count,
                                          memory_order_relaxed);
    while (count != UINT32_MAX &&
           !atomic_compare_exchange_weak_explicit(
               &ble->lifecycle_overflow_count, &count, count + 1u,
               memory_order_relaxed, memory_order_relaxed)) {
    }
}

static uint32_t lifecycle_begin_session(launch_ble_t *ble, uint16_t connection) {
    uint32_t generation = atomic_load_explicit(&ble->lifecycle_producer_generation,
                                               memory_order_relaxed);
    generation++;
    if (generation == 0u)
        generation = 1u;
    atomic_store_explicit(&ble->lifecycle_producer_handle, connection,
                          memory_order_release);
    atomic_store_explicit(&ble->lifecycle_producer_generation, generation,
                          memory_order_release);
    return generation;
}

enum {
    LAUNCH_BLE_LIFECYCLE_CONNECT = 1u,
    LAUNCH_BLE_LIFECYCLE_CONNECT_FAILED,
    LAUNCH_BLE_LIFECYCLE_ENC_CHANGE,
    LAUNCH_BLE_LIFECYCLE_SUBSCRIBE,
    LAUNCH_BLE_LIFECYCLE_CONN_UPDATE,
};

static bool lifecycle_enqueue(launch_ble_t *ble,
                              const launch_ble_lifecycle_record_t *record) {
    uint8_t head = atomic_load_explicit(&ble->lifecycle_head,
                                        memory_order_relaxed);
    uint8_t next = (uint8_t)((head + 1u) % LAUNCH_BLE_LIFECYCLE_QUEUE_DEPTH);
    if (next == atomic_load_explicit(&ble->lifecycle_tail, memory_order_acquire)) {
        lifecycle_note_overflow(ble);
        return false;
    }
    ble->lifecycle_record[head] = *record;
    atomic_store_explicit(&ble->lifecycle_head, next, memory_order_release);
    return true;
}

static bool lifecycle_dequeue(launch_ble_t *ble,
                              launch_ble_lifecycle_record_t *record) {
    uint8_t tail = atomic_load_explicit(&ble->lifecycle_tail,
                                        memory_order_relaxed);
    uint8_t head = atomic_load_explicit(&ble->lifecycle_head,
                                        memory_order_acquire);
    if (tail == head)
        return false;
    *record = ble->lifecycle_record[tail];
    atomic_store_explicit(&ble->lifecycle_tail,
                          (uint8_t)((tail + 1u) % LAUNCH_BLE_LIFECYCLE_QUEUE_DEPTH),
                          memory_order_release);
    return true;
}

static void request_advertising(launch_ble_t *ble) {
    if (ble == NULL)
        return;
    /* Reapply both the GAP name and scan response before every retry.  A
       successful adv_start must never clear a pending name update that did
       not actually reach NimBLE. */
    bool snapshot_is_current = false;
    if (apply_saved_advertising_name(ble, &snapshot_is_current) != 0 ||
        !snapshot_is_current) {
        ble->advertising_retry_pending = true;
        return;
    }
    ble->advertising_retry_pending = start_advertising(ble) != 0;
}

static void begin_result_priority(launch_ble_t *ble, uint8_t characteristic) {
    if (characteristic != 4u) return;
    uint64_t now = (uint64_t)esp_timer_get_time();
    ble->result_priority_started_us = now;
    ble->result_priority_deadline_us = now > UINT64_MAX - LAUNCH_BLE_RESULT_PRIORITY_US ?
        UINT64_MAX : now + LAUNCH_BLE_RESULT_PRIORITY_US;
    ble->result_priority_transfer_id = ble->tx_transfer_id[characteristic];
}

static bool notify_next_fragment(launch_ble_t *ble, uint8_t characteristic) {
    if (!ble->tx_active[characteristic])
        return true;
    uint8_t *latest = ble->tx_storage[characteristic];
    uint16_t latest_length = ble->tx_length[characteristic];
    if (ble->tx_offset[characteristic] >= latest_length) {
        ble->tx_active[characteristic] = false;
        return true;
    }
    size_t offset = ble->tx_offset[characteristic];
    uint16_t connection = atomic_load_explicit(&ble->connection_handle, memory_order_acquire);
    uint16_t mtu = ble_att_mtu(connection);
    if (mtu < 23u)
        return false;
    if (mtu != ble->reported_att_mtu) {
        ble->reported_att_mtu = mtu;
        ESP_LOGI(TAG, "BLE outbound mtu conn=%u generation=%lu mtu=%u value_cap=%u",
                 connection, (unsigned long)ble->lifecycle_active_generation, mtu,
                 (unsigned)(mtu - 3u < 244u ? mtu - 3u : 244u));
    }
    size_t value_capacity = mtu - 3u;
    if (value_capacity > 244u)
        value_capacity = 244u;
    size_t chunk = latest_length - offset;
    if (chunk > value_capacity - OPS_BLE_FRAGMENT_HEADER_SIZE)
        chunk = value_capacity - OPS_BLE_FRAGMENT_HEADER_SIZE;
    uint8_t frame[OPS_BLE_FRAGMENT_HEADER_SIZE];
    uint8_t flags = offset == 0u ? 1u : 0u;
    if (offset + chunk == latest_length)
        flags |= 2u;
    size_t frame_length = OPS_BLE_FRAGMENT_HEADER_SIZE + chunk;
    if (ops_ble_fragment_encode_header(flags, ble->tx_transfer_id[characteristic],
                                       latest_length, (uint16_t)offset,
                                       chunk, frame) != OPS_BLE_OK)
        return false;
    if (characteristic == 4u) {
        ble->result_tx_attempt_offset = (uint16_t)offset;
        ble->result_tx_attempt_chunk = (uint16_t)chunk;
        if (ble->result_tx_attempt_count != UINT16_MAX)
            ble->result_tx_attempt_count++;
        ble->result_tx_last_notify_status = INT_MIN;
    }
    /* Mirror ble_hs_mbuf_att_pkt's HCI/L2CAP/ATT leading space, but ask the
       allocator for the complete frame so it selects a pool large enough to
       avoid an avoidable second block. */
#if CONFIG_BT_NIMBLE_LEGACY_VHCI_ENABLE
    const uint16_t leading_space = 14u; /* HCI 4 + L2CAP 4 + ATT 5 + type 1 */
#else
    const uint16_t leading_space = 18u; /* additionally controller header 4 */
#endif
#if MYNEWT_VAL(BLE_CONTROLLER)
    const uint16_t user_header = sizeof(struct ble_mbuf_hdr);
#else
    const uint16_t user_header = 0u;
#endif
    struct os_mbuf *mbuf = os_msys_get_pkthdr((uint16_t)(leading_space + frame_length),
                                              user_header);
    if (mbuf == NULL && chunk > 12u) {
        /* A small pool may still have room when the large pool is exhausted.
           Nothing was sent, so keep this transfer and offset unchanged. */
        chunk = 12u;
        flags = offset == 0u ? 1u : 0u;
        if (offset + chunk == latest_length)
            flags |= 2u;
        if (ops_ble_fragment_encode_header(flags, ble->tx_transfer_id[characteristic],
                                           latest_length, (uint16_t)offset,
                                           chunk, frame) != OPS_BLE_OK)
            return false;
        frame_length = OPS_BLE_FRAGMENT_HEADER_SIZE + chunk;
        if (characteristic == 4u)
            ble->result_tx_attempt_chunk = (uint16_t)chunk;
        mbuf = os_msys_get_pkthdr((uint16_t)(leading_space + frame_length), user_header);
    }
    if (mbuf != NULL && OS_MBUF_TRAILINGSPACE(mbuf) < leading_space + frame_length) {
        os_mbuf_free_chain(mbuf);
        mbuf = NULL;
    }
    if (mbuf != NULL) {
        mbuf->om_data += leading_space;
        if (os_mbuf_append(mbuf, frame, sizeof(frame)) != 0 ||
            os_mbuf_append(mbuf, latest + offset, (uint16_t)chunk) != 0) {
            os_mbuf_free_chain(mbuf);
            mbuf = NULL;
        }
    }
    if (mbuf == NULL) {
        if (characteristic == 4u)
            ESP_LOGI(TAG,
                     "BLE result_fragment_attempt channel=4 transfer=%u offset=%u chunk=%u frame_len=%u notify_rc=not_called client_receipt=unknown",
                     ble->tx_transfer_id[characteristic],
                     ble->result_tx_attempt_offset,
                     ble->result_tx_attempt_chunk,
                     (unsigned)frame_length);
        if (characteristic == 4u) {
            uint64_t now_us = (uint64_t)esp_timer_get_time();
            if (!ble->tx_retry_pending[characteristic]) {
                ble->tx_retry_pending[characteristic] = true;
                ble->tx_retry_attempts[characteristic] = 1u;
                ble->tx_retry_started_us[characteristic] = now_us;
            } else if (ble->tx_retry_attempts[characteristic] < UINT8_MAX) {
                ble->tx_retry_attempts[characteristic]++;
            }
            ble->tx_retry_next_us[characteristic] =
                now_us > UINT64_MAX - LAUNCH_BLE_TX_RETRY_SPACING_US
                    ? UINT64_MAX
                    : now_us + LAUNCH_BLE_TX_RETRY_SPACING_US;
            if (ble->tx_retry_attempts[characteristic] >=
                    LAUNCH_BLE_TX_RETRY_MAX_ATTEMPTS ||
                now_us >= ble->tx_retry_started_us[characteristic] +
                               LAUNCH_BLE_TX_RETRY_DEADLINE_US)
                ble->tx_retry_pending[characteristic] = false;
        }
        return false;
    }
    int status;
    if (characteristic_indicates(characteristic))
        status = ble_gatts_indicate_custom(
            atomic_load_explicit(&ble->connection_handle, memory_order_relaxed),
            characteristic_handles[characteristic], mbuf);
    else
        status = ble_gatts_notify_custom(
            atomic_load_explicit(&ble->connection_handle, memory_order_relaxed),
            characteristic_handles[characteristic], mbuf);
    if (characteristic == 4u) {
        ble->result_tx_last_notify_status = status;
        ESP_LOGI(TAG,
                 "BLE result_fragment_attempt channel=4 transfer=%u offset=%u chunk=%u frame_len=%u notify_rc=%d client_receipt=unknown",
                 ble->tx_transfer_id[characteristic],
                 ble->result_tx_attempt_offset,
                 ble->result_tx_attempt_chunk,
                 (unsigned)frame_length, status);
    }
    if (status != 0) {
        atomic_store_explicit(&ble->tx_completion_pending[characteristic], false,
                              memory_order_release);
        return false;
    }
    ble->tx_retry_pending[characteristic] = false;
    ble->tx_retry_attempts[characteristic] = 0u;
    ble->tx_retry_started_us[characteristic] = 0u;
    ble->tx_retry_next_us[characteristic] = 0u;
    ble->tx_offset[characteristic] = (uint16_t)(offset + chunk);
    return true;
}

static bool tx_start_queued(launch_ble_t *ble, uint8_t characteristic) {
    if (ble->tx_queue_count[characteristic] == 0u)
        return false;
    uint8_t head = ble->tx_queue_head[characteristic];
    memcpy(ble->tx_storage[characteristic],
           ble->tx_queue[characteristic][head],
           ble->tx_queue_length[characteristic][head]);
    ble->tx_length[characteristic] = ble->tx_queue_length[characteristic][head];
    ble->tx_queue_head[characteristic] =
        (uint8_t)((head + 1u) % LAUNCH_BLE_TX_QUEUE_DEPTH);
    ble->tx_queue_count[characteristic]--;
    ble->tx_offset[characteristic] = 0u;
    ble->tx_retry_pending[characteristic] = false;
    ble->tx_retry_attempts[characteristic] = 0u;
    ble->tx_retry_started_us[characteristic] = 0u;
    ble->tx_retry_next_us[characteristic] = 0u;
    ble->tx_transfer_id[characteristic]++;
    if (ble->tx_transfer_id[characteristic] == 0u)
        ble->tx_transfer_id[characteristic] = 1u;
    ble->tx_active[characteristic] = true;
    begin_result_priority(ble, characteristic);
    return notify_next_fragment(ble, characteristic);
}

static bool indication_start_queued(launch_ble_t *ble) {
    if (ble->indication_queue_count == 0u)
        return false;
    uint8_t head = ble->indication_queue_head;
    uint8_t characteristic = ble->indication_queue_characteristic[head];
    uint32_t generation = ble->indication_queue_generation[head];
    memcpy(ble->tx_storage[characteristic], ble->indication_queue[head],
           ble->indication_queue_length[head]);
    ble->tx_length[characteristic] = ble->indication_queue_length[head];
    ble->tx_offset[characteristic] = 0u;
    ble->tx_retry_pending[characteristic] = false;
    ble->tx_retry_attempts[characteristic] = 0u;
    ble->tx_retry_started_us[characteristic] = 0u;
    ble->tx_retry_next_us[characteristic] = 0u;
    ble->tx_transfer_id[characteristic]++;
    if (ble->tx_transfer_id[characteristic] == 0u)
        ble->tx_transfer_id[characteristic] = 1u;
    ble->tx_active[characteristic] = true;
    ble->indication_characteristic = characteristic;
    ble->indication_active_generation = generation;
    ble->indication_active = true;
    if (ble->indication_start_hook != NULL &&
        !ble->indication_start_hook(ble->indication_start_hook_context,
                                    characteristic)) {
        ble->tx_active[characteristic] = false;
        ble->indication_active = false;
        ble->indication_retry_pending = true;
        return false;
    }
    if (!notify_next_fragment(ble, characteristic)) {
        ble->tx_active[characteristic] = false;
        ble->indication_active = false;
        ble->indication_retry_pending = true;
        return false;
    }
    if (ble->indication_queue_latest_pending[head]) {
        update_latest_if_newer(ble, characteristic, ble->tx_storage[characteristic],
                               ble->tx_length[characteristic], generation);
        ble->notifications++;
        ble->indication_queue_latest_pending[head] = false;
    }
    ble->indication_queue_head =
        (uint8_t)((head + 1u) % LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
    ble->indication_queue_count--;
    return true;
}

static const ble_uuid128_t service_uuid = BLE_UUID128_INIT(
    0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f,
    0x4e, 0x4d, 0x6d, 0x7c, 0x00, 0x00, 0x42, 0x7a);
static const ble_uuid128_t characteristic_uuids[LAUNCH_BLE_CHARACTERISTIC_COUNT] = {
    BLE_UUID128_INIT(0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f, 0x4e, 0x4d, 0x6d, 0x7c, 0x01, 0x00, 0x42, 0x7a),
    BLE_UUID128_INIT(0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f, 0x4e, 0x4d, 0x6d, 0x7c, 0x02, 0x00, 0x42, 0x7a),
    BLE_UUID128_INIT(0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f, 0x4e, 0x4d, 0x6d, 0x7c, 0x03, 0x00, 0x42, 0x7a),
    BLE_UUID128_INIT(0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f, 0x4e, 0x4d, 0x6d, 0x7c, 0x04, 0x00, 0x42, 0x7a),
    BLE_UUID128_INIT(0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f, 0x4e, 0x4d, 0x6d, 0x7c, 0x05, 0x00, 0x42, 0x7a),
    BLE_UUID128_INIT(0x30, 0x24, 0x6b, 0x5e, 0x9d, 0x0a, 0x15, 0x8f, 0x4e, 0x4d, 0x6d, 0x7c, 0x06, 0x00, 0x42, 0x7a),
};

static int gatt_access(uint16_t connection,
                       uint16_t attribute,
                       struct ble_gatt_access_ctxt *context,
                       void *arg) {
    launch_ble_t *ble = arg;
    uint8_t index = 0u;
    uint8_t value[OPS_BLE_MAX_MESSAGE];
    struct ble_gap_conn_desc descriptor;
    int op = context == NULL ? -1 : context->op;
    if (ble == NULL || context == NULL) {
        ESP_LOGW(TAG,
                 "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                 UINT8_MAX, op, connection, 0, 0, 0, BLE_ATT_ERR_UNLIKELY);
        return BLE_ATT_ERR_UNLIKELY;
    }
    while (index < LAUNCH_BLE_CHARACTERISTIC_COUNT &&
           characteristic_handles[index] != attribute)
        ++index;
    if (index == LAUNCH_BLE_CHARACTERISTIC_COUNT) {
        ESP_LOGW(TAG,
                 "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                 index, op, connection, 0, 0, 0, BLE_ATT_ERR_UNLIKELY);
        return BLE_ATT_ERR_UNLIKELY;
    }
    if (ble_gap_conn_find(connection, &descriptor) != 0) {
        ESP_LOGW(TAG,
                 "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                 index, op, connection, 0, 0, 0,
                 BLE_ATT_ERR_INSUFFICIENT_AUTHEN);
        return BLE_ATT_ERR_INSUFFICIENT_AUTHEN;
    }
    if (index != 0u && (!descriptor.sec_state.encrypted ||
                        !descriptor.sec_state.bonded)) {
        ESP_LOGW(TAG,
                 "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                 index, op, connection, descriptor.sec_state.encrypted,
                 descriptor.sec_state.authenticated, descriptor.sec_state.bonded,
                 BLE_ATT_ERR_INSUFFICIENT_AUTHEN);
        return BLE_ATT_ERR_INSUFFICIENT_AUTHEN;
    }
    if (context->op == BLE_GATT_ACCESS_OP_READ_CHR) {
        size_t value_length = 0u;
        if (!latest_copy(ble, index, value, sizeof(value), &value_length)) {
            atomic_fetch_add_explicit(&ble->gatt_read_copy_failure_count, 1u,
                                      memory_order_release);
            ESP_LOGW(TAG,
                     "BLE GATT read failure index=%u reason=snapshot_copy_failed conn=%u att=%d",
                     index, connection, BLE_ATT_ERR_UNLIKELY);
            return BLE_ATT_ERR_UNLIKELY;
        }
        if (value_length == 0u) {
            atomic_fetch_add_explicit(&ble->gatt_read_empty_count, 1u,
                                      memory_order_release);
            ESP_LOGW(TAG,
                     "BLE GATT read failure index=%u reason=empty_latest_cache conn=%u att=%d",
                     index, connection, BLE_ATT_ERR_UNLIKELY);
            return BLE_ATT_ERR_UNLIKELY;
        }
        if (os_mbuf_append(context->om, value, value_length) != 0) {
            atomic_fetch_add_explicit(&ble->gatt_read_append_failure_count, 1u,
                                      memory_order_release);
            ESP_LOGW(TAG,
                     "BLE GATT read failure index=%u reason=response_mbuf_exhausted conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                     index, op, connection, descriptor.sec_state.encrypted,
                     descriptor.sec_state.authenticated, descriptor.sec_state.bonded,
                     BLE_ATT_ERR_INSUFFICIENT_RES);
            return BLE_ATT_ERR_INSUFFICIENT_RES;
        }
        return 0;
    }
    if (context->op == BLE_GATT_ACCESS_OP_WRITE_CHR) {
        uint16_t length = OS_MBUF_PKTLEN(context->om);
        if (length > sizeof(value)) {
            ESP_LOGW(TAG,
                     "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                     index, op, connection, descriptor.sec_state.encrypted,
                     descriptor.sec_state.authenticated, descriptor.sec_state.bonded,
                     BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN);
            return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
        }
        bool complete = false;
        if (os_mbuf_copydata(context->om, 0, length, value) != 0 ||
            launch_ble_receive_fragment(ble, index, value, length,
                                        (uint64_t)esp_timer_get_time(),
                                        &complete) != OPS_BLE_OK) {
            ble->rejected_requests++;
            ESP_LOGW(TAG,
                     "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
                     index, op, connection, descriptor.sec_state.encrypted,
                     descriptor.sec_state.authenticated, descriptor.sec_state.bonded,
                     BLE_ATT_ERR_UNLIKELY);
            return BLE_ATT_ERR_UNLIKELY;
        }
        return 0;
    }
    ESP_LOGW(TAG,
             "BLE GATT denial index=%u op=%d conn=%u encrypted=%d authenticated=%d bonded=%d att=%d",
             index, op, connection, descriptor.sec_state.encrypted,
             descriptor.sec_state.authenticated, descriptor.sec_state.bonded,
             BLE_ATT_ERR_UNLIKELY);
    return BLE_ATT_ERR_UNLIKELY;
}

static struct ble_gatt_svc_def services[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &service_uuid.u,
        .characteristics = (struct ble_gatt_chr_def[]){
            {.uuid = &characteristic_uuids[0].u, .access_cb = gatt_access, .arg = NULL,
             .flags = BLE_GATT_CHR_F_READ,
             .val_handle = &characteristic_handles[0]},
            {.uuid = &characteristic_uuids[1].u, .access_cb = gatt_access, .arg = NULL,
             .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC,
             .val_handle = &characteristic_handles[1]},
            {.uuid = &characteristic_uuids[2].u, .access_cb = gatt_access, .arg = NULL,
             .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_INDICATE |
                      BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_WRITE_ENC,
             .val_handle = &characteristic_handles[2]},
            {.uuid = &characteristic_uuids[3].u, .access_cb = gatt_access, .arg = NULL,
             .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_INDICATE |
                      BLE_GATT_CHR_F_WRITE_ENC,
             .val_handle = &characteristic_handles[3]},
            {.uuid = &characteristic_uuids[4].u, .access_cb = gatt_access, .arg = NULL,
             .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC,
             .val_handle = &characteristic_handles[4]},
            {.uuid = &characteristic_uuids[5].u, .access_cb = gatt_access, .arg = NULL,
             .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC,
             .val_handle = &characteristic_handles[5]},
            {0},
        },
    },
    {0},
};

static void on_sync(void) {
    struct ble_hs_adv_fields adv_fields;
    uint32_t name_revision;
    if (active_ble == NULL)
        return;
    active_own_addr_type_valid = false;
    uint8_t own_addr_type = 0u;
    int status = ble_hs_util_ensure_addr(0);
    if (status != 0) {
        log_startup_failure("ensure-address", status);
        goto complete;
    }
    status = ble_hs_id_infer_auto(0, &own_addr_type);
    if (status != 0) {
        log_startup_failure("infer-address", status);
        goto complete;
    }
    active_own_addr_type = own_addr_type;
    uint8_t name_snapshot[25];
    size_t name_length;
    latest_lock(active_ble);
    name_length = active_ble->device_name_length;
    name_revision = active_ble->device_name_revision;
    if (name_length > 24u) {
        latest_unlock(active_ble);
        status = BLE_HS_EINVAL;
        log_startup_failure("name", status);
        goto complete;
    }
    memcpy(name_snapshot, active_ble->device_name, name_length);
    name_snapshot[name_length] = '\0';
    latest_unlock(active_ble);
    status = apply_gap_advertising_name(name_snapshot, name_length);
    if (status != 0) {
        log_startup_failure("name", status);
        goto complete;
    }
    memset(&adv_fields, 0, sizeof(adv_fields));
    adv_fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    adv_fields.uuids128 = &service_uuid;
    adv_fields.num_uuids128 = 1u;
    adv_fields.uuids128_is_complete = 1u;
    status = ble_gap_adv_set_fields(&adv_fields);
    if (status != 0) {
        log_startup_failure("advertising-fields", status);
        goto complete;
    }
    status = apply_scan_response_name(name_snapshot, name_length);
    if (status != 0) {
        log_startup_failure("scan-response-fields", status);
        goto complete;
    }
    latest_lock(active_ble);
    bool snapshot_is_current = active_ble->device_name_revision == name_revision;
    if (snapshot_is_current)
        active_ble->advertising_name_update_pending = false;
    latest_unlock(active_ble);
    if (!snapshot_is_current) {
        /* A durable rename may arrive while the host is syncing.  Reapply the
           newest coherent snapshot before advertising; if another update
           races that retry, leave the dirty bit for the owner-task pump. */
        status = apply_saved_advertising_name(active_ble, &snapshot_is_current);
        if (status != 0) {
            /* The name fields can be transiently busy while NimBLE is
               finishing host startup. Keep startup successful, but defer the
               advertising transition until the owner-task pump can reapply a
               coherent name snapshot. */
            active_own_addr_type_valid = true;
            active_ble->advertising_retry_pending = true;
            status = 0;
            goto complete;
        }
    }
    if (!snapshot_is_current) {
        /* A setter raced the retry. The helper has already left the dirty bit
           set under the revision lock; do not start advertising the old name. */
        active_own_addr_type_valid = true;
        active_ble->advertising_retry_pending = true;
        status = 0;
        goto complete;
    }
    active_own_addr_type_valid = true;
    status = start_advertising(active_ble);
complete:
    active_ble->sync_failed = status != 0;
    active_ble->sync_complete = true;
}

static void on_reset(int reason) {
    (void)reason;
}

static void nimble_host_task(void *context) {
    launch_ble_t *ble = context != NULL ? context : active_ble;
    nimble_port_run();
    nimble_port_freertos_deinit();
    if (ble != NULL)
        ble->host_task_exited = true;
    vTaskSuspend(NULL);
}

static bool start_nimble_host_task(launch_ble_t *ble) {
    launch_ble_host_task_handle = xTaskCreateStaticPinnedToCore(
        nimble_host_task, "nimble_host", NIMBLE_HS_STACK_SIZE, ble,
        (configMAX_PRIORITIES - 4), launch_ble_host_task_stack,
        &launch_ble_host_task_buffer, NIMBLE_CORE);
    return launch_ble_host_task_handle != NULL;
}

static bool nimble_startup_cleanup(launch_ble_t *ble, bool host_task_started) {
    bool cleanup_ok = true;
    if (host_task_started) {
        ble->host_task_exited = false;
        int stop_status = nimble_port_stop();
        if (stop_status != ESP_OK) {
            cleanup_ok = false;
        } else {
            int64_t deadline = esp_timer_get_time() + 5000000;
            while (!ble->host_task_exited && esp_timer_get_time() < deadline)
                vTaskDelay(pdMS_TO_TICKS(10));
            if (!ble->host_task_exited)
                cleanup_ok = false;
        }
    }
    if (launch_ble_host_task_handle != NULL) {
        vTaskDelete(launch_ble_host_task_handle);
        launch_ble_host_task_handle = NULL;
        if (ble != NULL)
            ble->host_task_exited = true;
    }
    if (nimble_port_deinit() != ESP_OK)
        cleanup_ok = false;
    return cleanup_ok;
}

static int gap_event(struct ble_gap_event *event, void *arg) {
    launch_ble_t *ble = arg;
    if (ble == NULL || event == NULL)
        return BLE_HS_EINVAL;
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
    {
        launch_ble_lifecycle_record_t record = {0};
        if (event->connect.status == 0) {
            record.event = LAUNCH_BLE_LIFECYCLE_CONNECT;
            record.connection = event->connect.conn_handle;
            record.generation = lifecycle_begin_session(ble,
                                                         record.connection);
        } else {
            record.event = LAUNCH_BLE_LIFECYCLE_CONNECT_FAILED;
            record.connection = LAUNCH_BLE_NO_CONNECTION;
            record.status = event->connect.status;
        }
        (void)lifecycle_enqueue(ble, &record);
        break;
    }
    case BLE_GAP_EVENT_DISCONNECT:
    {
        uint16_t producer_handle = atomic_load_explicit(
            &ble->lifecycle_producer_handle, memory_order_acquire);
        uint32_t producer_generation = atomic_load_explicit(
            &ble->lifecycle_producer_generation, memory_order_acquire);
        uint8_t producer_head = atomic_load_explicit(&ble->lifecycle_head,
                                                     memory_order_acquire);
        if (producer_handle != event->disconnect.conn.conn_handle)
            break;
        atomic_store_explicit(&ble->lifecycle_disconnect_connection,
                              event->disconnect.conn.conn_handle,
                              memory_order_relaxed);
        atomic_store_explicit(&ble->lifecycle_disconnect_generation,
                              producer_generation,
                              memory_order_relaxed);
        atomic_store_explicit(&ble->lifecycle_disconnect_head, producer_head,
                              memory_order_relaxed);
        atomic_store_explicit(&ble->lifecycle_producer_handle,
                              LAUNCH_BLE_NO_CONNECTION, memory_order_release);
        atomic_store_explicit(&ble->lifecycle_disconnect_pending, true,
                              memory_order_release);
        break;
    }
    case BLE_GAP_EVENT_ENC_CHANGE: {
        launch_ble_lifecycle_record_t record = {0};
        struct ble_gap_conn_desc descriptor;
        int descriptor_status = -1;
        int encrypted = 0;
        int authenticated = 0;
        int bonded = 0;
        record.event = LAUNCH_BLE_LIFECYCLE_ENC_CHANGE;
        record.connection = event->enc_change.conn_handle;
        if (atomic_load_explicit(&ble->lifecycle_producer_handle,
                                 memory_order_acquire) == record.connection)
            record.generation = atomic_load_explicit(
                &ble->lifecycle_producer_generation, memory_order_acquire);
        record.status = event->enc_change.status;
        if (record.status == 0)
            descriptor_status = ble_gap_conn_find(record.connection, &descriptor);
        if (descriptor_status == 0) {
            encrypted = descriptor.sec_state.encrypted;
            authenticated = descriptor.sec_state.authenticated;
            bonded = descriptor.sec_state.bonded;
            record.encrypted = encrypted != 0;
            record.bonded = bonded != 0;
            memcpy(record.identity, descriptor.peer_id_addr.val,
                   LAUNCH_BLE_IDENTITY_SIZE);
        } else {
            record.status = record.status == 0 ? BLE_HS_EINVAL : record.status;
        }
        ESP_LOGI(TAG,
                 "BLE ENC_CHANGE conn=%u status=%d encrypted=%d authenticated=%d bonded=%d",
                 record.connection, event->enc_change.status, encrypted,
                 authenticated, bonded);
        (void)lifecycle_enqueue(ble, &record);
        break;
    }
    case BLE_GAP_EVENT_CONN_UPDATE: {
        if (!atomic_load_explicit(&ble->raw_link_update_pending,
                                  memory_order_acquire) ||
            event->conn_update.conn_handle !=
                atomic_load_explicit(&ble->connection_handle,
                                     memory_order_acquire))
            break;
        launch_ble_lifecycle_record_t record = {0};
        struct ble_gap_conn_desc descriptor;
        record.event = LAUNCH_BLE_LIFECYCLE_CONN_UPDATE;
        record.connection = event->conn_update.conn_handle;
        record.generation = atomic_load_explicit(
            &ble->raw_link_update_pending_generation, memory_order_acquire);
        record.status = event->conn_update.status;
        atomic_store_explicit(&ble->raw_link_update_actual_available, false,
                              memory_order_relaxed);
        if (ble_gap_conn_find(record.connection, &descriptor) == 0) {
            atomic_store_explicit(&ble->raw_link_update_actual_interval,
                                  descriptor.conn_itvl, memory_order_relaxed);
            atomic_store_explicit(&ble->raw_link_update_actual_latency,
                                  descriptor.conn_latency, memory_order_relaxed);
            atomic_store_explicit(&ble->raw_link_update_actual_timeout,
                                  descriptor.supervision_timeout,
                                  memory_order_relaxed);
            atomic_store_explicit(&ble->raw_link_update_actual_available, true,
                                  memory_order_release);
        }
        (void)lifecycle_enqueue(ble, &record);
        break;
    }
    case BLE_GAP_EVENT_NOTIFY_TX: {
        uint8_t characteristic = 0u;
        while (characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT &&
               characteristic_handles[characteristic] != event->notify_tx.attr_handle)
            ++characteristic;
        if (characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT &&
            event->notify_tx.conn_handle ==
                atomic_load_explicit(&ble->connection_handle,
                                     memory_order_acquire) &&
            event->notify_tx.attr_handle == characteristic_handles[characteristic]) {
            /* NimBLE may invoke this synchronously from the ATT start.  Only
               record the completion; the main-loop pump advances the next
               fragment after that NimBLE call has returned. */
            if (characteristic == 4u)
                ESP_LOGI(TAG,
                         "BLE result_notify_tx_event channel=4 conn=%u attr=%u status=%d correlation=pump client_receipt=unknown",
                         event->notify_tx.conn_handle,
                         event->notify_tx.attr_handle,
                         event->notify_tx.status);
            atomic_store_explicit(&ble->tx_completion_status[characteristic],
                                  event->notify_tx.status, memory_order_relaxed);
            atomic_store_explicit(&ble->tx_completion_pending[characteristic], true,
                                  memory_order_release);
        }
        break;
    }
    case BLE_GAP_EVENT_SUBSCRIBE: {
        if (ble->service_changed_handle_valid &&
            event->subscribe.attr_handle == ble->service_changed_handle) {
            uint32_t flags = (event->subscribe.prev_notify ? 1u : 0u) |
                             (event->subscribe.cur_notify ? 2u : 0u) |
                             (event->subscribe.prev_indicate ? 4u : 0u) |
                             (event->subscribe.cur_indicate ? 8u : 0u);
            atomic_store_explicit(&ble->service_subscribe_last,
                ((uint32_t)event->subscribe.conn_handle << 16) |
                ((uint32_t)event->subscribe.reason << 8) | flags,
                memory_order_relaxed);
            atomic_store_explicit(&ble->service_subscribe_generation,
                atomic_load_explicit(&ble->lifecycle_producer_generation,
                                     memory_order_acquire), memory_order_relaxed);
            atomic_fetch_add_explicit(&ble->service_subscribe_count, 1u,
                                      memory_order_release);
            uint16_t current = atomic_load_explicit(
                &ble->connection_handle, memory_order_acquire);
            uint16_t producer = atomic_load_explicit(
                &ble->lifecycle_producer_handle, memory_order_acquire);
            if (event->subscribe.conn_handle != current ||
                event->subscribe.conn_handle != producer ||
                atomic_load_explicit(&ble->lifecycle_producer_generation,
                                     memory_order_acquire) == 0u)
                break;
            if (event->subscribe.cur_indicate != 0u) {
                if (atomic_load_explicit(&ble->gatt_schema_migration_armed,
                                         memory_order_acquire) &&
                    !atomic_load_explicit(&ble->service_changed_subscribed,
                                          memory_order_acquire))
                    atomic_store_explicit(&ble->gatt_schema_reissue_pending,
                                          true, memory_order_release);
                atomic_store_explicit(&ble->service_changed_subscribed, true,
                                      memory_order_release);
            } else {
                atomic_store_explicit(&ble->service_changed_subscribed, false,
                                      memory_order_release);
            }
            break;
        }
        uint8_t characteristic = 0u;
        while (characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT &&
               characteristic_handles[characteristic] !=
                   event->subscribe.attr_handle)
            ++characteristic;
        if (characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT &&
            event->subscribe.conn_handle ==
                atomic_load_explicit(&ble->lifecycle_producer_handle,
                                     memory_order_acquire)) {
            launch_ble_lifecycle_record_t record = {0};
            record.event = LAUNCH_BLE_LIFECYCLE_SUBSCRIBE;
            record.connection = event->subscribe.conn_handle;
            record.generation = atomic_load_explicit(
                &ble->lifecycle_producer_generation, memory_order_acquire);
            record.characteristic = characteristic;
            record.attribute_handle = event->subscribe.attr_handle;
            record.subscription_reason = event->subscribe.reason;
            record.subscription_flags =
                (event->subscribe.prev_notify ? 1u : 0u) |
                (event->subscribe.cur_notify ? 2u : 0u) |
                (event->subscribe.prev_indicate ? 4u : 0u) |
                (event->subscribe.cur_indicate ? 8u : 0u);
            record.subscribed = event->subscribe.cur_notify != 0 ||
                                event->subscribe.cur_indicate != 0;
            (void)lifecycle_enqueue(ble, &record);
        }
        break;
    }
    default:
        break;
    }
    return 0;
}

#endif

void launch_ble_init(launch_ble_t *ble,
                     launch_ble_request_fn request,
                     void *request_context) {
    if (ble == NULL)
        return;
    memset(ble, 0, sizeof(*ble));
#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
    ble->latest_mutex = xSemaphoreCreateMutexStatic(&ble->latest_mutex_storage);
#else
    (void)pthread_mutex_init(&ble->latest_mutex, NULL);
#endif
    for (size_t characteristic = 0u;
         characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++characteristic) {
        atomic_init(&ble->tx_completion_pending[characteristic], false);
        atomic_init(&ble->tx_completion_status[characteristic], 0);
    }
    atomic_init(&ble->connection_handle, LAUNCH_BLE_NO_CONNECTION);
    atomic_init(&ble->lifecycle_head, 0u);
    atomic_init(&ble->lifecycle_tail, 0u);
    atomic_init(&ble->lifecycle_disconnect_pending, false);
    atomic_init(&ble->lifecycle_disconnect_connection, LAUNCH_BLE_NO_CONNECTION);
    atomic_init(&ble->lifecycle_disconnect_generation, 0u);
    atomic_init(&ble->lifecycle_disconnect_head, 0u);
    atomic_init(&ble->lifecycle_producer_handle, LAUNCH_BLE_NO_CONNECTION);
    atomic_init(&ble->lifecycle_producer_generation, 0u);
    atomic_init(&ble->lifecycle_overflow, false);
    atomic_init(&ble->lifecycle_overflow_count, 0u);
    atomic_init(&ble->cccd_overflow_count, 0u);
    atomic_init(&ble->cccd_overflow_last_attr, 0u);
    atomic_init(&ble->cccd_overflow_last_status, 0);
    atomic_init(&ble->service_subscribe_count, 0u);
    atomic_init(&ble->service_subscribe_last, 0u);
    atomic_init(&ble->service_subscribe_generation, 0u);
    atomic_init(&ble->gatt_read_empty_count, 0u);
    atomic_init(&ble->gatt_read_copy_failure_count, 0u);
    atomic_init(&ble->gatt_read_append_failure_count, 0u);
    memset(launch_ble_latest_storage, 0, sizeof(launch_ble_latest_storage));
    memset(launch_ble_inbound, 0, sizeof(launch_ble_inbound));
    memset(launch_ble_inbound_output, 0, sizeof(launch_ble_inbound_output));
    for (size_t index = 0u; index < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++index)
        ble->latest[index] = launch_ble_latest_storage[index];
    ble->host_task_exited = true;
    ble->request = request;
    ble->request_context = request_context;
    ble->advertising_name_update_pending = false;
    ble->advertising_retry_pending = false;
    ble->service_changed_handle = 0u;
    ble->service_changed_lookup_status = -1;
    ble->service_changed_handle_valid = false;
    atomic_init(&ble->gatt_schema_migration_armed, false);
    atomic_init(&ble->gatt_schema_reissue_pending, false);
    atomic_init(&ble->service_changed_subscribed, false);
    atomic_store_explicit(&ble->connection_handle, LAUNCH_BLE_NO_CONNECTION,
                          memory_order_release);
}

bool launch_ble_set_device_name(launch_ble_t *ble, const uint8_t *name,
                                size_t length) {
    if (ble == NULL || name == NULL || length == 0u || length > 24u)
        return false;
    uint8_t snapshot[25];
#ifdef ESP_PLATFORM
    uint32_t revision;
#endif
    latest_lock(ble);
    memcpy(ble->device_name, name, length);
    ble->device_name[length] = '\0';
    ble->device_name_length = (uint8_t)length;
    ble->device_name_revision++;
    if (ble->device_name_revision == 0u)
        ble->device_name_revision = 1u;
#ifdef ESP_PLATFORM
    revision = ble->device_name_revision;
#endif
    memcpy(snapshot, ble->device_name, length);
    snapshot[length] = '\0';
    const bool defer_until_sync = !ble->sync_complete || ble->sync_failed;
    if (defer_until_sync && !ble->sync_failed)
        ble->advertising_name_update_pending = true;
    latest_unlock(ble);
    if (defer_until_sync) {
        return true;
    }
#ifndef ESP_PLATFORM
    (void)snapshot;
    return true;
#else
    int status = apply_advertising_name(snapshot, length);
    if (status != 0) {
        /* Keep this separate from the disconnected advertising-start retry.
           A connected central must never cause an advertising restart merely
           because one name field update failed. */
        latest_lock(ble);
        ble->advertising_name_update_pending = true;
        latest_unlock(ble);
        return false;
    }
    latest_lock(ble);
    ble->advertising_name_update_pending =
        ble->device_name_revision != revision;
    latest_unlock(ble);
    return true;
#endif
}

bool launch_ble_copy_latest(const launch_ble_t *ble, uint8_t characteristic,
                            uint8_t *out, size_t capacity, size_t *length) {
    return latest_copy(ble, characteristic, out, capacity, length);
}

bool launch_ble_startup_succeeded(const launch_ble_startup_status_t *status) {
    return status != NULL && status->gatt_registered &&
           status->nimble_initialized && status->store_initialized &&
           status->callbacks_configured &&
           status->host_task_started && status->synced &&
           status->advertising_started;
}

bool launch_ble_publish(launch_ble_t *ble,
                        uint8_t characteristic,
                        const uint8_t *message,
                        size_t length) {
    if (ble == NULL || characteristic >= LAUNCH_BLE_CHARACTERISTIC_COUNT ||
        ble->latest[characteristic] == NULL || message == NULL ||
        length > OPS_BLE_MAX_MESSAGE)
        return false;
    bool delivered = true;
    bool connected = ble->started &&
                     atomic_load_explicit(&ble->connection_handle,
                                          memory_order_acquire) !=
                         LAUNCH_BLE_NO_CONNECTION;
    if (ble->indication_reservation_active &&
        characteristic_indicates(characteristic))
        return false;
    if (connected && characteristic_indicates(characteristic) &&
        ble->indication_queue_count >= LAUNCH_BLE_INDICATION_QUEUE_DEPTH) {
        ble->congested_notifications++;
        return false;
    }
    if (connected && characteristic_indicates(characteristic)) {
        uint32_t generation = next_indication_generation(ble);
        /* Indications are the request/Ack reliability boundary.  Do not
           overwrite a latest/readback store until the complete immutable
           transfer has been accepted by the connection arbiter. */
        if (ble->indication_active || ble->indication_queue_count != 0u ||
            launch_ble_result_priority_active(ble)) {
            uint8_t tail = (uint8_t)((ble->indication_queue_head +
                                      ble->indication_queue_count) %
                                     LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
            memcpy(ble->indication_queue[tail], message, length);
            ble->indication_queue_length[tail] = (uint16_t)length;
            ble->indication_queue_characteristic[tail] = characteristic;
            ble->indication_queue_generation[tail] = generation;
            ble->indication_queue_latest_pending[tail] = false;
            ble->indication_queue_count++;
            if (!ble->indication_active)
                ble->indication_retry_pending = true;
            update_latest_if_newer(ble, characteristic, message, length, generation);
            ble->notifications++;
            return true;
        }
        memcpy(ble->tx_storage[characteristic], message, length);
        ble->tx_length[characteristic] = (uint16_t)length;
        ble->tx_offset[characteristic] = 0u;
        ble->tx_retry_pending[characteristic] = false;
        ble->tx_retry_attempts[characteristic] = 0u;
        ble->tx_retry_started_us[characteristic] = 0u;
        ble->tx_retry_next_us[characteristic] = 0u;
        ble->tx_transfer_id[characteristic]++;
        if (ble->tx_transfer_id[characteristic] == 0u)
            ble->tx_transfer_id[characteristic] = 1u;
        ble->tx_active[characteristic] = true;
        ble->indication_characteristic = characteristic;
        ble->indication_active_generation = generation;
        ble->indication_active = true;
        if (ble->indication_start_hook != NULL &&
            !ble->indication_start_hook(ble->indication_start_hook_context,
                                        characteristic)) {
            ble->tx_active[characteristic] = false;
            ble->indication_active = false;
            /* A direct start can fail before the message reaches the
               connection FIFO. Preserve the immutable head and make the
               retry state observable to the owner. */
            memcpy(ble->indication_queue[0], message, length);
            ble->indication_queue_length[0] = (uint16_t)length;
            ble->indication_queue_characteristic[0] = characteristic;
            ble->indication_queue_generation[0] = generation;
            ble->indication_queue_latest_pending[0] = true;
            ble->indication_queue_head = 0u;
            ble->indication_queue_count = 1u;
            ble->indication_retry_pending = true;
            return false;
        }
#ifdef ESP_PLATFORM
        delivered = notify_next_fragment(ble, characteristic);
        if (!delivered) {
            ble->tx_active[characteristic] = false;
            ble->indication_active = false;
            /* NimBLE can reject the first indication before any completion
               callback exists.  Keep this exact immutable head in the same
               connection FIFO used by later Acks; the owner will retry it
               through launch_ble_indication_pump(). */
            uint8_t tail = (uint8_t)((ble->indication_queue_head +
                                      ble->indication_queue_count) %
                                     LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
            memcpy(ble->indication_queue[tail], message, length);
            ble->indication_queue_length[tail] = (uint16_t)length;
            ble->indication_queue_characteristic[tail] = characteristic;
            ble->indication_queue_generation[tail] = generation;
            ble->indication_queue_latest_pending[tail] = true;
            ble->indication_queue_count++;
            ble->indication_retry_pending = true;
            return false;
        }
#endif
        update_latest_if_newer(ble, characteristic, message, length, generation);
        ble->notifications++;
        return true;
    }
    /* Do not mutate any latest store until congestion has been checked.  A
       later publish can never overwrite bytes referenced by an in-flight
       fragment transfer. */
    latest_store(ble, characteristic, message, length);
#ifdef ESP_PLATFORM
    if (ble->started &&
        atomic_load_explicit(&ble->connection_handle, memory_order_acquire) !=
            LAUNCH_BLE_NO_CONNECTION &&
        characteristic_notifies((uint8_t)characteristic)) {
        if (ble->tx_active[characteristic]) {
            if (characteristic_indicates((uint8_t)characteristic)) {
                if (ble->tx_queue_count[characteristic] >= LAUNCH_BLE_TX_QUEUE_DEPTH) {
                    ble->congested_notifications++;
                    return false;
                }
                uint8_t tail = (uint8_t)((ble->tx_queue_head[characteristic] +
                                          ble->tx_queue_count[characteristic]) %
                                         LAUNCH_BLE_TX_QUEUE_DEPTH);
                memcpy(ble->tx_queue[characteristic][tail], message, length);
                ble->tx_queue_length[characteristic][tail] = (uint16_t)length;
                ble->tx_queue_count[characteristic]++;
                return true;
            }
            /* Notify streams are latest-value stores: coalesce one queued
               value without touching the immutable active transfer. */
            uint8_t tail = ble->tx_queue_head[characteristic];
            memcpy(ble->tx_queue[characteristic][tail], message, length);
            ble->tx_queue_length[characteristic][tail] = (uint16_t)length;
            if (ble->tx_queue_count[characteristic] == 0u)
                ble->tx_queue_count[characteristic] = 1u;
            return true;
        }
        memcpy(ble->tx_storage[characteristic], message, length);
        ble->tx_length[characteristic] = (uint16_t)length;
        ble->tx_offset[characteristic] = 0u;
        ble->tx_retry_pending[characteristic] = false;
        ble->tx_retry_attempts[characteristic] = 0u;
        ble->tx_retry_started_us[characteristic] = 0u;
        ble->tx_retry_next_us[characteristic] = 0u;
        ble->tx_transfer_id[characteristic]++;
        if (ble->tx_transfer_id[characteristic] == 0u)
            ble->tx_transfer_id[characteristic] = 1u;
        ble->tx_active[characteristic] = true;
        begin_result_priority(ble, characteristic);
        delivered = notify_next_fragment(ble, (uint8_t)characteristic);
        if (!delivered && !ble->tx_retry_pending[characteristic]) {
            ble->tx_active[characteristic] = false;
            clear_result_priority(ble, characteristic);
        }
        if (!delivered && ble->tx_retry_pending[characteristic])
            delivered = true;
    }
#endif
    if (delivered)
        ble->notifications++;
    return delivered;
}

static uint64_t delivery_deadline(uint64_t now_us, uint64_t timeout_us) {
    return UINT64_MAX - now_us < timeout_us ? UINT64_MAX : now_us + timeout_us;
}

bool launch_ble_delivery_begin(launch_ble_t *ble,
                               uint8_t characteristic,
                               const uint8_t *message,
                               size_t length,
                               uint64_t now_us,
                               uint64_t timeout_us,
                               launch_ble_delivery_t *delivery) {
    if (delivery == NULL)
        return false;
    *delivery = (launch_ble_delivery_t){
        .state = LAUNCH_BLE_DELIVERY_IDLE,
        .characteristic = characteristic,
        .deadline_us = delivery_deadline(now_us, timeout_us),
    };
    if (ble == NULL || characteristic >= LAUNCH_BLE_CHARACTERISTIC_COUNT ||
        message == NULL || length > OPS_BLE_MAX_MESSAGE)
        return false;
    bool connected = ble->started &&
                     atomic_load_explicit(&ble->connection_handle,
                                          memory_order_acquire) !=
                         LAUNCH_BLE_NO_CONNECTION;
    if (!connected || !ble->subscription_known[characteristic] ||
        !ble->subscribed[characteristic]) {
        /* Keep the immutable latest/readback value current even when no
           subscriber can receive the notification. */
        latest_store(ble, characteristic, message, length);
        delivery->state = LAUNCH_BLE_DELIVERY_OFFLINE;
        return true;
    }
    bool transfer_busy = ble->tx_active[characteristic] ||
                         ble->tx_queue_count[characteristic] != 0u;
    delivery->prior_transfer_id = ble->tx_transfer_id[characteristic];
    if (!launch_ble_publish(ble, characteristic, message, length)) {
        delivery->state = LAUNCH_BLE_DELIVERY_ERROR;
        return true;
    }
    delivery->connection = atomic_load_explicit(&ble->connection_handle,
                                                 memory_order_acquire);
    delivery->generation = ble->lifecycle_active_generation;
    delivery->transfer_id = transfer_busy ? 0u : ble->tx_transfer_id[characteristic];
    delivery->state = ble->tx_active[characteristic]
                          ? LAUNCH_BLE_DELIVERY_PENDING
                          : LAUNCH_BLE_DELIVERY_COMPLETE;
    return true;
}

launch_ble_delivery_state_t launch_ble_delivery_poll(
    launch_ble_t *ble, launch_ble_delivery_t *delivery, uint64_t now_us) {
    if (ble == NULL || delivery == NULL)
        return LAUNCH_BLE_DELIVERY_ERROR;
    if (delivery->state != LAUNCH_BLE_DELIVERY_PENDING)
        return delivery->state;
    (void)launch_ble_indication_pump(ble);
    uint16_t connection = atomic_load_explicit(&ble->connection_handle,
                                               memory_order_acquire);
    if (!ble->started || connection == LAUNCH_BLE_NO_CONNECTION ||
        connection != delivery->connection ||
        ble->lifecycle_active_generation != delivery->generation) {
        delivery->state = LAUNCH_BLE_DELIVERY_DISCONNECTED;
        return delivery->state;
    }
    if (ble->subscription_known[delivery->characteristic] &&
        !ble->subscribed[delivery->characteristic]) {
        delivery->state = LAUNCH_BLE_DELIVERY_OFFLINE;
        return delivery->state;
    }
    /* A transfer queued behind an already-active status must still obey the
       same bounded delivery gate; a missing old callback cannot hold the
       processing owner forever. */
    if (now_us >= delivery->deadline_us) {
        delivery->state = LAUNCH_BLE_DELIVERY_TIMEOUT;
        return delivery->state;
    }
    if (delivery->transfer_id == 0u) {
        if (ble->tx_queue_count[delivery->characteristic] != 0u)
            return delivery->state;
        if (ble->tx_transfer_id[delivery->characteristic] ==
            delivery->prior_transfer_id) {
            if (!ble->tx_active[delivery->characteristic])
                delivery->state = LAUNCH_BLE_DELIVERY_ERROR;
            return delivery->state;
        }
        delivery->transfer_id = ble->tx_transfer_id[delivery->characteristic];
    }
    if (ble->tx_failed_transfer_id[delivery->characteristic] ==
        delivery->transfer_id) {
        delivery->state = LAUNCH_BLE_DELIVERY_ERROR;
        return delivery->state;
    }
    if (ble->tx_completed_transfer_id[delivery->characteristic] ==
            delivery->transfer_id) {
        delivery->state = LAUNCH_BLE_DELIVERY_COMPLETE;
        return delivery->state;
    }
    if (!ble->tx_active[delivery->characteristic] &&
        ble->tx_transfer_id[delivery->characteristic] == delivery->transfer_id) {
        delivery->state = LAUNCH_BLE_DELIVERY_ERROR;
        return delivery->state;
    }
    return delivery->state;
}

const char *launch_ble_delivery_state_name(launch_ble_delivery_state_t state) {
    switch (state) {
    case LAUNCH_BLE_DELIVERY_COMPLETE: return "complete";
    case LAUNCH_BLE_DELIVERY_OFFLINE: return "offline";
    case LAUNCH_BLE_DELIVERY_ERROR: return "error";
    case LAUNCH_BLE_DELIVERY_DISCONNECTED: return "disconnected";
    case LAUNCH_BLE_DELIVERY_TIMEOUT: return "timeout";
    case LAUNCH_BLE_DELIVERY_PENDING: return "pending";
    case LAUNCH_BLE_DELIVERY_IDLE: return "idle";
    default: return "unknown";
    }
}

bool launch_ble_result_priority_active(const launch_ble_t *ble) {
    if (ble == NULL || !ble->tx_active[4u] || ble->result_priority_transfer_id == 0u ||
        ble->result_priority_transfer_id != ble->tx_transfer_id[4u]) return false;
#ifdef ESP_PLATFORM
    uint64_t now = (uint64_t)esp_timer_get_time();
    return now >= ble->result_priority_started_us && now < ble->result_priority_deadline_us;
#else
    return false;
#endif
}

bool launch_ble_indication_complete(launch_ble_t *ble, int status) {
    if (ble == NULL || !ble->indication_active)
        return false;
    uint8_t characteristic = ble->indication_characteristic;
    if (status != 0) {
        /* Keep the accepted Ack active for retry; an ATT error must not drop
           it or advance the FIFO. */
        ble->tx_offset[characteristic] = 0u;
#ifdef ESP_PLATFORM
        if (launch_ble_result_priority_active(ble)) {
            ble->indication_retry_pending = true;
            return false;
        }
        if (!notify_next_fragment(ble, characteristic)) {
            ble->indication_retry_pending = true;
            ble->congested_notifications++;
        } else {
            ble->indication_retry_pending = false;
        }
#endif
        return false;
    }
#ifdef ESP_PLATFORM
    if (ble->tx_offset[characteristic] < ble->tx_length[characteristic]) {
        if (launch_ble_result_priority_active(ble)) {
            ble->indication_retry_pending = true;
            return true;
        }
        if (!notify_next_fragment(ble, characteristic)) {
            ble->indication_retry_pending = true;
            ble->congested_notifications++;
            return false;
        }
        return true;
    }
#endif
    if (ble->indication_queue_count != 0u) {
#ifdef ESP_PLATFORM
        if (launch_ble_result_priority_active(ble)) {
            ble->tx_active[characteristic] = false;
            ble->indication_active = false;
            ble->indication_retry_pending = true;
            return true;
        }
        if (!indication_start_queued(ble)) {
            ble->congested_notifications++;
            return false;
        }
#else
        uint8_t head = ble->indication_queue_head;
        characteristic = ble->indication_queue_characteristic[head];
        uint32_t generation = ble->indication_queue_generation[head];
        if (ble->indication_start_hook != NULL &&
            !ble->indication_start_hook(ble->indication_start_hook_context,
                                        characteristic)) {
            ble->indication_retry_pending = true;
            ble->indication_active = false;
            ble->congested_notifications++;
            return false;
        }
        memcpy(ble->tx_storage[characteristic], ble->indication_queue[head],
               ble->indication_queue_length[head]);
        ble->tx_length[characteristic] = ble->indication_queue_length[head];
        ble->tx_offset[characteristic] = 0u;
        ble->indication_characteristic = characteristic;
        ble->indication_active_generation = generation;
        ble->indication_queue_head =
            (uint8_t)((head + 1u) % LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
        ble->indication_queue_count--;
        if (ble->indication_queue_latest_pending[head]) {
            update_latest_if_newer(ble, characteristic, ble->tx_storage[characteristic],
                                   ble->tx_length[characteristic], generation);
            ble->notifications++;
            ble->indication_queue_latest_pending[head] = false;
        }
#endif
        ble->indication_retry_pending = false;
        ble->indication_active = true;
        return true;
    }
    ble->tx_active[characteristic] = false;
    ble->indication_active = false;
    return true;
}

bool launch_ble_indication_reserve(launch_ble_t *ble, uint8_t characteristic) {
    if (ble == NULL || !characteristic_indicates(characteristic) ||
        ble->indication_reservation_active)
        return false;
    bool connected = ble->started &&
                     atomic_load_explicit(&ble->connection_handle,
                                          memory_order_acquire) !=
                         LAUNCH_BLE_NO_CONNECTION;
    if (connected && ble->indication_queue_count >= LAUNCH_BLE_INDICATION_QUEUE_DEPTH)
        return false;
    ble->indication_reservation_active = true;
    ble->indication_reservation_characteristic = characteristic;
    return true;
}

bool launch_ble_publish_reserved(launch_ble_t *ble, uint8_t characteristic,
                                 const uint8_t *message, size_t length) {
    if (ble == NULL || !ble->indication_reservation_active ||
        ble->indication_reservation_characteristic != characteristic)
        return false;
    ble->indication_reservation_active = false;
    bool delivered = launch_ble_publish(ble, characteristic, message, length);
    /* Reservation acceptance transfers ownership to the immutable connection
       FIFO even when NimBLE rejects the immediate transport start.  Report
       that accepted ownership to prevent the application from enqueueing a
       fallback copy. */
    return delivered || launch_ble_indication_owns(ble, characteristic, message,
                                                   length);
}

bool launch_ble_indication_cancel(launch_ble_t *ble, uint8_t characteristic) {
    if (ble == NULL || !ble->indication_reservation_active ||
        ble->indication_reservation_characteristic != characteristic)
        return false;
    ble->indication_reservation_active = false;
    ble->indication_reservation_characteristic = 0u;
    return true;
}

bool launch_ble_indication_pump(launch_ble_t *ble) {
    if (ble == NULL)
        return false;
    bool advertising_work = false;
#ifdef ESP_PLATFORM
    uint32_t service_count = atomic_load_explicit(&ble->service_subscribe_count,
                                                   memory_order_acquire);
    if (service_count != ble->service_subscribe_reported) {
        uint32_t last = atomic_load_explicit(&ble->service_subscribe_last,
                                             memory_order_relaxed);
        ble->service_subscribe_reported = service_count;
        ESP_LOGI(TAG,
                 "BLE subscribe service_changed count=%lu conn=%u generation=%lu attr=%u reason=%u flags=%u snapshot=best_effort",
                 (unsigned long)service_count, (unsigned)(last >> 16),
                 (unsigned long)atomic_load_explicit(&ble->service_subscribe_generation, memory_order_relaxed),
                 ble->service_changed_handle, (unsigned)((last >> 8) & 0xffu),
                 (unsigned)(last & 0xffu));
    }
    uint32_t overflow_count = atomic_load_explicit(&ble->cccd_overflow_count,
                                                    memory_order_acquire);
    if (overflow_count != ble->cccd_overflow_reported) {
        ble->cccd_overflow_reported = overflow_count;
        ESP_LOGW(TAG,
                 "BLE CCCD store_overflow count=%lu last_attr=%u policy_status=%d owner_conn=%u owner_generation=%lu snapshot=best_effort",
                 (unsigned long)overflow_count,
                 atomic_load_explicit(&ble->cccd_overflow_last_attr, memory_order_relaxed),
                 atomic_load_explicit(&ble->cccd_overflow_last_status, memory_order_relaxed),
                 atomic_load_explicit(&ble->connection_handle, memory_order_acquire),
                 (unsigned long)ble->lifecycle_active_generation);
        return true;
    }
    uint32_t empty_reads = atomic_load_explicit(&ble->gatt_read_empty_count,
                                                memory_order_acquire);
    uint32_t copy_failures = atomic_load_explicit(&ble->gatt_read_copy_failure_count,
                                                  memory_order_acquire);
    uint32_t append_failures = atomic_load_explicit(&ble->gatt_read_append_failure_count,
                                                    memory_order_acquire);
    if (empty_reads != ble->gatt_read_empty_reported ||
        copy_failures != ble->gatt_read_copy_failure_reported ||
        append_failures != ble->gatt_read_append_failure_reported) {
        ble->gatt_read_empty_reported = empty_reads;
        ble->gatt_read_copy_failure_reported = copy_failures;
        ble->gatt_read_append_failure_reported = append_failures;
        ESP_LOGW(TAG,
                 "BLE GATT read diagnostics empty_cache=%lu snapshot_copy=%lu response_mbuf=%lu conn=%u generation=%lu",
                 (unsigned long)empty_reads, (unsigned long)copy_failures,
                 (unsigned long)append_failures,
                 atomic_load_explicit(&ble->connection_handle, memory_order_acquire),
                 (unsigned long)ble->lifecycle_active_generation);
        return true;
    }
    if (atomic_exchange_explicit(&ble->lifecycle_disconnect_pending, false,
                                 memory_order_acquire)) {
        uint16_t disconnect_connection = atomic_load_explicit(
            &ble->lifecycle_disconnect_connection, memory_order_acquire);
        uint32_t disconnect_generation = atomic_load_explicit(
            &ble->lifecycle_disconnect_generation, memory_order_acquire);
        uint8_t disconnect_head = atomic_load_explicit(
            &ble->lifecycle_disconnect_head, memory_order_acquire);
        if (disconnect_connection != LAUNCH_BLE_NO_CONNECTION &&
            disconnect_generation != 0u) {
            atomic_store_explicit(&ble->lifecycle_tail, disconnect_head,
                                  memory_order_release);
            clear_connection_state(ble);
            request_advertising(ble);
        }
        return true;
    }
    if (atomic_exchange_explicit(&ble->lifecycle_overflow, false,
                                 memory_order_acquire)) {
        ESP_LOGW(TAG, "BLE lifecycle queue_overflow count=%lu conn=%u generation=%lu",
                 (unsigned long)atomic_load_explicit(&ble->lifecycle_overflow_count, memory_order_relaxed),
                 atomic_load_explicit(&ble->connection_handle, memory_order_acquire),
                 (unsigned long)ble->lifecycle_active_generation);
        uint8_t head = atomic_load_explicit(&ble->lifecycle_head,
                                            memory_order_acquire);
        atomic_store_explicit(&ble->lifecycle_tail, head, memory_order_release);
        clear_connection_state(ble);
        request_advertising(ble);
        return true;
    }
    if (atomic_exchange_explicit(&ble->gatt_schema_reissue_pending, false,
                                 memory_order_acquire)) {
        if (atomic_load_explicit(&ble->gatt_schema_migration_armed,
                                 memory_order_acquire) &&
            ble->service_changed_handle_valid)
            ble_svc_gatt_changed(0x0001u, 0xffffu);
        return true;
    }
    launch_ble_lifecycle_record_t lifecycle_record;
    if (lifecycle_dequeue(ble, &lifecycle_record)) {
        if (lifecycle_record.event == LAUNCH_BLE_LIFECYCLE_CONNECT) {
            clear_connection_state(ble);
            atomic_store_explicit(&ble->connection_handle,
                                  lifecycle_record.connection,
                                  memory_order_release);
            ble->lifecycle_active_generation = lifecycle_record.generation;
            ble->connections++;
            struct ble_gap_conn_desc descriptor;
            int descriptor_status = ble_gap_conn_find(
                lifecycle_record.connection, &descriptor);
            if (descriptor_status == 0 && descriptor.sec_state.encrypted &&
                descriptor.sec_state.bonded) {
                ESP_LOGI(TAG, "BLE security conn=%u already-secure",
                         lifecycle_record.connection);
            } else {
                int status = ble_gap_security_initiate(
                    lifecycle_record.connection);
                ESP_LOGI(TAG,
                         "BLE security conn=%u initiate status=%d descriptor_status=%d",
                         lifecycle_record.connection, status, descriptor_status);
            }
        } else if (lifecycle_record.event == LAUNCH_BLE_LIFECYCLE_ENC_CHANGE) {
            uint16_t current = atomic_load_explicit(&ble->connection_handle,
                                                    memory_order_acquire);
            if (current == lifecycle_record.connection &&
                ble->lifecycle_active_generation == lifecycle_record.generation &&
                lifecycle_record.generation != 0u) {
                if (lifecycle_record.status == 0 && lifecycle_record.encrypted &&
                    lifecycle_record.bonded) {
                    (void)launch_ble_security_update(
                        ble, lifecycle_record.identity, true, true);
                } else {
                    uint8_t zero[LAUNCH_BLE_IDENTITY_SIZE] = {0};
                    (void)launch_ble_security_update(ble, zero, false, false);
                }
            }
        } else if (lifecycle_record.event == LAUNCH_BLE_LIFECYCLE_CONN_UPDATE) {
            uint16_t current = atomic_load_explicit(&ble->connection_handle,
                                                    memory_order_acquire);
            uint32_t pending_generation = atomic_load_explicit(
                &ble->raw_link_update_pending_generation, memory_order_acquire);
            if (current == lifecycle_record.connection &&
                ble->lifecycle_active_generation == lifecycle_record.generation &&
                pending_generation == lifecycle_record.generation &&
                atomic_exchange_explicit(&ble->raw_link_update_pending, false,
                                         memory_order_acq_rel)) {
                const bool actual_available = atomic_load_explicit(
                    &ble->raw_link_update_actual_available, memory_order_acquire);
                ESP_LOGI(TAG,
                         "BLE raw_link_update conn=%u generation=%lu result=%s status=%d actual_available=%d actual_interval=%u actual_latency=%u actual_timeout=%u",
                         lifecycle_record.connection,
                         (unsigned long)lifecycle_record.generation,
                         lifecycle_record.status == 0 ? "observed-success" : "rejected",
                         lifecycle_record.status,
                         actual_available ? 1 : 0,
                         atomic_load_explicit(&ble->raw_link_update_actual_interval,
                                              memory_order_relaxed),
                         atomic_load_explicit(&ble->raw_link_update_actual_latency,
                                              memory_order_relaxed),
                         atomic_load_explicit(&ble->raw_link_update_actual_timeout,
                                              memory_order_relaxed));
            }
        } else if (lifecycle_record.event == LAUNCH_BLE_LIFECYCLE_CONNECT_FAILED) {
            clear_connection_state(ble);
            request_advertising(ble);
        } else if (lifecycle_record.event == LAUNCH_BLE_LIFECYCLE_SUBSCRIBE) {
            uint16_t current = atomic_load_explicit(&ble->connection_handle,
                                                    memory_order_acquire);
            ESP_LOGI(TAG,
                     "BLE subscribe owner conn=%u generation=%lu channel=%u attr=%u reason=%u flags=%u current=%u active_generation=%lu queue_overflows=%lu heap_free=%lu heap_largest=%lu",
                     lifecycle_record.connection, (unsigned long)lifecycle_record.generation,
                     lifecycle_record.characteristic, lifecycle_record.attribute_handle,
                     lifecycle_record.subscription_reason, lifecycle_record.subscription_flags,
                     current, (unsigned long)ble->lifecycle_active_generation,
                     (unsigned long)atomic_load_explicit(&ble->lifecycle_overflow_count, memory_order_relaxed),
                     (unsigned long)heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT),
                     (unsigned long)heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT));
            if (current == lifecycle_record.connection &&
                ble->lifecycle_active_generation == lifecycle_record.generation &&
                lifecycle_record.characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT) {
                bool was_subscribed =
                    ble->subscription_known[lifecycle_record.characteristic] &&
                    ble->subscribed[lifecycle_record.characteristic];
                ble->subscription_known[lifecycle_record.characteristic] = true;
                ble->subscribed[lifecycle_record.characteristic] =
                    lifecycle_record.subscribed;
                if (!lifecycle_record.subscribed)
                    cancel_characteristic_transport(
                        ble, lifecycle_record.characteristic);
                if (!was_subscribed && lifecycle_record.subscribed &&
                    lifecycle_record.characteristic == 1u) {
                    uint8_t latest_value[OPS_BLE_MAX_MESSAGE];
                    size_t latest_length = 0u;
                    if (latest_copy(ble, lifecycle_record.characteristic,
                                    latest_value, sizeof(latest_value),
                                    &latest_length) && latest_length != 0u)
                        (void)launch_ble_publish(
                            ble, lifecycle_record.characteristic, latest_value,
                            latest_length);
                }
            }
        }
        return true;
    }
    bool advertising_name_update_pending = false;
    latest_lock(ble);
    advertising_name_update_pending = ble->advertising_name_update_pending;
    latest_unlock(ble);
    if (advertising_name_update_pending) {
        advertising_work = true;
    }
    if (advertising_name_update_pending &&
        atomic_load_explicit(&ble->connection_handle, memory_order_acquire) ==
            LAUNCH_BLE_NO_CONNECTION) {
        /* Retry the bounded GAP/scan-response field update in place.  Never
           turn a connected session into a fresh connectable advertisement;
           start_advertising is reserved for a normal disconnected transition
           below. */
        bool snapshot_is_current = false;
        (void)apply_saved_advertising_name(ble, &snapshot_is_current);
    }
    if (ble->advertising_retry_pending) {
        if (atomic_load_explicit(&ble->connection_handle, memory_order_acquire) ==
            LAUNCH_BLE_NO_CONNECTION) {
            advertising_work = true;
            request_advertising(ble);
        }
    }
    for (uint8_t characteristic = 0u;
         characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++characteristic) {
        if (!atomic_exchange_explicit(&ble->tx_completion_pending[characteristic],
                                      false, memory_order_acquire))
            continue;
        int status = atomic_load_explicit(&ble->tx_completion_status[characteristic],
                                          memory_order_relaxed);
        if (characteristic == 4u)
            ESP_LOGI(TAG,
                     "BLE result_notify_tx_observed channel=4 status=%d transfer=%u attempt_offset=%u attempt_chunk=%u current_offset=%u client_receipt=unknown",
                     status, ble->tx_transfer_id[characteristic],
                     ble->result_tx_attempt_offset,
                     ble->result_tx_attempt_chunk,
                     ble->tx_offset[characteristic]);
        if (characteristic_indicates(characteristic) &&
            ble->indication_active &&
            characteristic == ble->indication_characteristic)
            return launch_ble_indication_complete(
                ble, status == BLE_HS_EDONE ? 0 : status);
        if (!characteristic_indicates(characteristic) &&
            ble->tx_active[characteristic]) {
            if (status != 0) {
                ble->tx_active[characteristic] = false;
                clear_result_priority(ble, characteristic);
                ble->tx_failed_transfer_id[characteristic] =
                    ble->tx_transfer_id[characteristic];
                ble->congested_notifications++;
                if (characteristic == 4u)
                    ESP_LOGI(TAG,
                             "BLE result_transfer_terminal channel=4 state=failed transfer=%u notify_status=%d current_offset=%u length=%u continuation=0 client_receipt=unknown",
                             ble->tx_transfer_id[characteristic], status,
                             ble->tx_offset[characteristic],
                             ble->tx_length[characteristic]);
                return true;
            }
            if (ble->tx_offset[characteristic] >= ble->tx_length[characteristic]) {
                ble->tx_completed_transfer_id[characteristic] =
                    ble->tx_transfer_id[characteristic];
                clear_result_priority(ble, characteristic);
                if (characteristic == 4u)
                    ESP_LOGI(TAG,
                             "BLE result_transfer_terminal channel=4 state=complete transfer=%u notify_status=%d current_offset=%u length=%u continuation=0 client_receipt=unknown",
                             ble->tx_transfer_id[characteristic], status,
                             ble->tx_offset[characteristic],
                             ble->tx_length[characteristic]);
                if (ble->tx_queue_count[characteristic] != 0u) {
                    if (!tx_start_queued(ble, characteristic)) {
                        if (!ble->tx_retry_pending[characteristic]) {
                            ble->tx_active[characteristic] = false;
                            clear_result_priority(ble, characteristic);
                            ble->tx_failed_transfer_id[characteristic] =
                                ble->tx_transfer_id[characteristic];
                            ble->congested_notifications++;
                        }
                    }
                } else {
                    ble->tx_active[characteristic] = false;
                    clear_result_priority(ble, characteristic);
                }
                return true;
            }
            if (!notify_next_fragment(ble, characteristic)) {
                if (!ble->tx_retry_pending[characteristic]) {
                    ble->tx_active[characteristic] = false;
                    clear_result_priority(ble, characteristic);
                    ble->tx_failed_transfer_id[characteristic] =
                        ble->tx_transfer_id[characteristic];
                    ble->congested_notifications++;
                    if (characteristic == 4u)
                        ESP_LOGI(TAG,
                                 "BLE result_transfer_terminal channel=4 state=failed transfer=%u notify_status=%d current_offset=%u length=%u continuation=1 client_receipt=unknown",
                                 ble->tx_transfer_id[characteristic],
                                 ble->result_tx_last_notify_status,
                                 ble->tx_offset[characteristic],
                                 ble->tx_length[characteristic]);
                }
            }
            return true;
        }
        return false;
    }
    for (uint8_t characteristic = 0u;
         characteristic < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++characteristic) {
        if (!ble->tx_retry_pending[characteristic] || !ble->tx_active[characteristic])
            continue;
        uint64_t now_us = (uint64_t)esp_timer_get_time();
        if (now_us < ble->tx_retry_next_us[characteristic])
            continue;
        bool expired = now_us >= ble->tx_retry_started_us[characteristic] +
                                   LAUNCH_BLE_TX_RETRY_DEADLINE_US;
        bool exhausted = ble->tx_retry_attempts[characteristic] >=
                         LAUNCH_BLE_TX_RETRY_MAX_ATTEMPTS;
        if (expired || exhausted) {
            ble->tx_retry_pending[characteristic] = false;
            ble->tx_active[characteristic] = false;
            clear_result_priority(ble, characteristic);
            ble->tx_failed_transfer_id[characteristic] =
                ble->tx_transfer_id[characteristic];
            ble->congested_notifications++;
            if (characteristic == 4u)
                ESP_LOGI(TAG,
                         "BLE result_transfer_terminal channel=4 state=failed transfer=%u notify_status=%d current_offset=%u length=%u continuation=1 client_receipt=unknown",
                         ble->tx_transfer_id[characteristic],
                         ble->result_tx_last_notify_status,
                         ble->tx_offset[characteristic],
                         ble->tx_length[characteristic]);
            return true;
        }
        if (!notify_next_fragment(ble, characteristic)) {
            if (!ble->tx_retry_pending[characteristic]) {
                ble->tx_active[characteristic] = false;
                clear_result_priority(ble, characteristic);
                ble->tx_failed_transfer_id[characteristic] =
                    ble->tx_transfer_id[characteristic];
                ble->congested_notifications++;
                if (characteristic == 4u)
                    ESP_LOGI(TAG,
                             "BLE result_transfer_terminal channel=4 state=failed transfer=%u notify_status=%d current_offset=%u length=%u continuation=1 client_receipt=unknown",
                             ble->tx_transfer_id[characteristic],
                             ble->result_tx_last_notify_status,
                             ble->tx_offset[characteristic],
                             ble->tx_length[characteristic]);
            }
            return true;
        }
        return true;
    }
    if (!ble->indication_retry_pending)
        return advertising_work;
    if (launch_ble_result_priority_active(ble))
        return advertising_work;
    if (ble->indication_active && ble->tx_active[ble->indication_characteristic]) {
        uint8_t characteristic = ble->indication_characteristic;
        if (!notify_next_fragment(ble, characteristic))
            return advertising_work;
        ble->indication_retry_pending = false;
        return true;
    }
    if (ble->indication_queue_count == 0u)
        return advertising_work;
    if (!indication_start_queued(ble))
        return advertising_work;
#else
    if (ble->indication_queue_count == 0u)
        return advertising_work;
    uint8_t head = ble->indication_queue_head;
    uint8_t characteristic = ble->indication_queue_characteristic[head];
    uint32_t generation = ble->indication_queue_generation[head];
    if (ble->indication_start_hook != NULL &&
        !ble->indication_start_hook(ble->indication_start_hook_context,
                                    characteristic))
        return advertising_work;
    memcpy(ble->tx_storage[characteristic], ble->indication_queue[head],
           ble->indication_queue_length[head]);
    ble->tx_length[characteristic] = ble->indication_queue_length[head];
    ble->tx_offset[characteristic] = 0u;
    ble->tx_active[characteristic] = true;
    ble->indication_characteristic = characteristic;
    ble->indication_active_generation = generation;
    ble->indication_queue_head =
        (uint8_t)((head + 1u) % LAUNCH_BLE_INDICATION_QUEUE_DEPTH);
    ble->indication_queue_count--;
    ble->indication_active = true;
    if (ble->indication_queue_latest_pending[head]) {
        update_latest_if_newer(ble, characteristic, ble->tx_storage[characteristic],
                               ble->tx_length[characteristic], generation);
        ble->notifications++;
        ble->indication_queue_latest_pending[head] = false;
    }
#endif
    ble->indication_retry_pending = false;
    return true;
}

bool launch_ble_indication_owns(const launch_ble_t *ble, uint8_t characteristic,
                                const uint8_t *message, size_t length) {
    if (ble == NULL || message == NULL ||
        !ble->indication_retry_pending || ble->indication_queue_count == 0u)
        return false;
    uint8_t head = ble->indication_queue_head;
    return ble->indication_queue_characteristic[head] == characteristic &&
           ble->indication_queue_length[head] == length &&
           memcmp(ble->indication_queue[head], message, length) == 0;
}

void launch_ble_set_indication_start_hook(
    launch_ble_t *ble, launch_ble_indication_start_hook_fn hook, void *context) {
    if (ble == NULL)
        return;
    ble->indication_start_hook = hook;
    ble->indication_start_hook_context = context;
}

ops_ble_status_t launch_ble_receive_fragment(launch_ble_t *ble,
                                              uint8_t characteristic,
                                              const uint8_t *frame,
                                              size_t frame_length,
                                              uint64_t now_us,
                                              bool *complete) {
    if (ble == NULL || characteristic >= LAUNCH_BLE_CHARACTERISTIC_COUNT ||
        frame == NULL || complete == NULL)
        return OPS_BLE_ERR_ARGUMENT;
    size_t output_size = 0u;
    ops_ble_status_t status = ops_ble_reassembler_feed(
        &launch_ble_inbound[characteristic], frame, frame_length, now_us,
        launch_ble_inbound_output, sizeof(launch_ble_inbound_output),
        &output_size, complete);
    if (status != OPS_BLE_OK || !*complete)
        return status;
    status = ops_ble_validate_schema_data(launch_ble_inbound_output, output_size);
    if (status != OPS_BLE_OK)
        return status;
    if (ble->request == NULL ||
        !ble->request(ble->request_context, characteristic,
                      launch_ble_inbound_output, output_size)) {
        ble->rejected_requests++;
        return OPS_BLE_ERR_FRAGMENT;
    }
    return OPS_BLE_OK;
}

bool launch_ble_idempotency_find(const launch_ble_t *ble,
                                 const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
                                 uint32_t sequence,
                                 uint8_t opcode,
                                 uint8_t *result) {
    if (ble == NULL || identity == NULL || result == NULL)
        return false;
    for (size_t index = 0u; index < LAUNCH_BLE_IDEMPOTENCY_ENTRIES; ++index) {
        if ((ble->idempotency_valid & (uint8_t)(1u << index)) != 0u &&
            ble->idempotency_sequence[index] == sequence &&
            ble->idempotency_opcode[index] == opcode &&
            memcmp(ble->idempotency_identity[index], identity,
                   LAUNCH_BLE_IDENTITY_SIZE) == 0) {
            *result = ble->idempotency_result[index];
            return true;
        }
    }
    return false;
}

void launch_ble_idempotency_remember(launch_ble_t *ble,
                                     const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
                                     uint32_t sequence,
                                     uint8_t opcode,
                                     uint8_t result) {
    if (ble == NULL || identity == NULL)
        return;
    size_t index = ble->idempotency_next++ % LAUNCH_BLE_IDEMPOTENCY_ENTRIES;
    memcpy(ble->idempotency_identity[index], identity, LAUNCH_BLE_IDENTITY_SIZE);
    ble->idempotency_sequence[index] = sequence;
    ble->idempotency_opcode[index] = opcode;
    ble->idempotency_result[index] = result;
    ble->idempotency_valid |= (uint8_t)(1u << index);
}

bool launch_ble_current_identity(const launch_ble_t *ble,
                                 uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE]) {
    return launch_ble_current_identity_with_generation(ble, identity, NULL);
}

bool launch_ble_current_identity_with_generation(
    const launch_ble_t *ble, uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
    uint32_t *generation) {
    if (ble == NULL || identity == NULL)
        return false;
    launch_ble_t *mutable_ble = (launch_ble_t *)ble;
    latest_lock(mutable_ble);
    bool valid = ble->peer_identity_valid;
    if (generation != NULL)
        *generation = 0u;
    if (valid) {
        memcpy(identity, ble->peer_identity, LAUNCH_BLE_IDENTITY_SIZE);
        if (generation != NULL)
            *generation = ble->peer_identity_generation;
    }
    latest_unlock(mutable_ble);
    return valid;
}

bool launch_ble_identity_is_current(
    const launch_ble_t *ble,
    const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE], uint32_t generation) {
    if (ble == NULL || identity == NULL || generation == 0u)
        return false;
    uint8_t current[LAUNCH_BLE_IDENTITY_SIZE];
    uint32_t current_generation = 0u;
    if (!launch_ble_current_identity_with_generation(ble, current,
                                                     &current_generation))
        return false;
    return current_generation == generation &&
           memcmp(current, identity, LAUNCH_BLE_IDENTITY_SIZE) == 0;
}

#ifdef ESP_PLATFORM
static void resolve_service_changed_handle(launch_ble_t *ble) {
    uint16_t definition_handle = 0u;
    uint16_t value_handle = 0u;
    ble->service_changed_lookup_status = ble_gatts_find_chr(
        BLE_UUID16_DECLARE(0x1801u), BLE_UUID16_DECLARE(0x2a05u),
        &definition_handle, &value_handle);
    ble->service_changed_handle = value_handle;
    ble->service_changed_handle_valid =
        ble->service_changed_lookup_status == 0 && value_handle != 0u;
}
#endif

bool launch_ble_start(launch_ble_t *ble) {
    if (ble == NULL)
        return false;
#ifdef ESP_PLATFORM
    launch_ble_startup_status_t startup = {0};
    active_ble = ble;
    active_own_addr_type = BLE_OWN_ADDR_PUBLIC;
    active_own_addr_type_valid = false;
    for (size_t i = 0u; i < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++i)
        ((struct ble_gatt_chr_def *)services[0].characteristics)[i].arg = ble;
    if (nimble_port_init() != ESP_OK) {
        active_ble = NULL;
        active_own_addr_type_valid = false;
        return false;
    }
    startup.nimble_initialized = true;
    /* NimBLE init owns host-state construction and may reset this structure;
       configure it only after the port is initialized. */
    ble_hs_cfg.reset_cb = on_reset;
    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_mitm = 0;
    ble_hs_cfg.sm_sc = 1;
    ble_hs_cfg.sm_io_cap = BLE_SM_IO_CAP_NO_IO;
    ble_hs_cfg.sm_our_key_dist = BLE_HS_KEY_DIST_ENC_KEY | BLE_HS_KEY_DIST_ID_KEY;
    ble_hs_cfg.sm_their_key_dist = BLE_HS_KEY_DIST_ENC_KEY | BLE_HS_KEY_DIST_ID_KEY;
    ble_hs_cfg.store_status_cb = store_status_with_diagnostics;
    startup.callbacks_configured = ble_hs_cfg.reset_cb != NULL &&
                                   ble_hs_cfg.sync_cb != NULL &&
                                   ble_hs_cfg.store_status_cb != NULL;
    ble_svc_gap_init();
    ble_svc_gatt_init();
    if (ble_gatts_count_cfg(services) != 0 || ble_gatts_add_svcs(services) != 0) {
        if (!nimble_startup_cleanup(ble, false))
            ble->sync_failed = true;
        active_ble = NULL;
        active_own_addr_type_valid = false;
        return false;
    }
    startup.gatt_registered = true;
    ble_store_config_init();
    startup.store_initialized = true;
    ble->sync_complete = false;
    ble->sync_failed = false;
    ble->host_task_exited = false;
    if (!start_nimble_host_task(ble)) {
        ble->host_task_exited = true;
        if (!nimble_startup_cleanup(ble, false))
            ble->sync_failed = true;
        active_ble = NULL;
        active_own_addr_type_valid = false;
        return false;
    }
    startup.host_task_started = true;
    int64_t deadline = esp_timer_get_time() + 5000000;
    while (!ble->sync_complete && esp_timer_get_time() < deadline)
        vTaskDelay(pdMS_TO_TICKS(10));
    startup.synced = ble->sync_complete && !ble->sync_failed;
    if (startup.synced)
        resolve_service_changed_handle(ble);
    startup.advertising_started = startup.synced;
    if (!launch_ble_startup_succeeded(&startup)) {
        if (!nimble_startup_cleanup(ble, true))
            ble->sync_failed = true;
        active_ble = NULL;
        active_own_addr_type_valid = false;
        return false;
    }
#endif
    ble->started = true;
    return true;
}

bool launch_ble_signal_gatt_database_changed(launch_ble_t *ble) {
    if (ble == NULL || !ble->started || !ble->sync_complete || ble->sync_failed)
        return false;
#ifdef ESP_PLATFORM
    if (!ble->service_changed_handle_valid)
        return false;
    atomic_store_explicit(&ble->gatt_schema_migration_armed, true,
                          memory_order_release);
    ble_svc_gatt_changed(0x0001u, 0xffffu);
#endif
    return true;
}

void launch_ble_disarm_gatt_schema_migration(launch_ble_t *ble) {
    if (ble == NULL)
        return;
    atomic_store_explicit(&ble->gatt_schema_migration_armed, false,
                          memory_order_release);
    atomic_store_explicit(&ble->gatt_schema_reissue_pending, false,
                          memory_order_release);
}

bool launch_ble_current_database_subscribed(const launch_ble_t *ble) {
    if (ble == NULL || !ble->started || !ble->sync_complete || ble->sync_failed ||
        atomic_load_explicit(&ble->connection_handle, memory_order_acquire) ==
            LAUNCH_BLE_NO_CONNECTION)
        return false;
    static const uint8_t required[] = {1u, 4u, 5u};
    for (size_t index = 0u; index < sizeof(required); ++index) {
        const uint8_t characteristic = required[index];
        if (!ble->subscription_known[characteristic] ||
            !ble->subscribed[characteristic])
            return false;
    }
    return true;
}

bool launch_ble_stop(launch_ble_t *ble) {
    if (ble == NULL)
        return false;
    bool cleanup_ok = true;
#ifdef ESP_PLATFORM
    if (ble->started) {
        cleanup_ok = nimble_startup_cleanup(ble, true);
    }
    active_own_addr_type_valid = false;
    active_ble = NULL;
#endif
    ble->started = false;
    clear_connection_state(ble);
    atomic_store_explicit(&ble->lifecycle_head, 0u, memory_order_release);
    atomic_store_explicit(&ble->lifecycle_tail, 0u, memory_order_release);
    atomic_store_explicit(&ble->lifecycle_disconnect_connection,
                          LAUNCH_BLE_NO_CONNECTION, memory_order_relaxed);
    atomic_store_explicit(&ble->lifecycle_disconnect_generation, 0u,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->lifecycle_disconnect_head, 0u,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->lifecycle_producer_handle,
                          LAUNCH_BLE_NO_CONNECTION, memory_order_release);
    atomic_store_explicit(&ble->lifecycle_producer_generation, 0u,
                          memory_order_relaxed);
    atomic_store_explicit(&ble->lifecycle_disconnect_pending, false,
                          memory_order_release);
    atomic_store_explicit(&ble->lifecycle_overflow, false,
                          memory_order_release);
    atomic_store_explicit(&ble->lifecycle_overflow_count, 0u,
                          memory_order_relaxed);
    ble->advertising_retry_pending = false;
    ble->advertising_name_update_pending = false;
    ble->host_task_exited = true;
    return cleanup_ok;
}

bool launch_ble_wait_tx_drain(launch_ble_t *ble, uint32_t timeout_ms) {
    if (ble == NULL)
        return false;
#ifdef ESP_PLATFORM
    uint64_t deadline = (uint64_t)esp_timer_get_time() +
                        (uint64_t)timeout_ms * 1000u;
    while (ble->started &&
           atomic_load_explicit(&ble->connection_handle, memory_order_acquire) !=
               LAUNCH_BLE_NO_CONNECTION) {
        (void)launch_ble_indication_pump(ble);
        bool active = false;
        for (size_t index = 0u; index < LAUNCH_BLE_CHARACTERISTIC_COUNT; ++index)
            active = active || ble->tx_active[index] || ble->tx_queue_count[index] != 0u;
        active = active || ble->indication_active || ble->indication_queue_count != 0u;
        if (!active)
            return true;
        if ((uint64_t)esp_timer_get_time() >= deadline)
            return false;
        vTaskDelay(pdMS_TO_TICKS(10));
    }
#else
    (void)timeout_ms;
#endif
    return true;
}

bool launch_ble_security_update(launch_ble_t *ble,
                                const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
                                bool encrypted,
                                bool bonded) {
    if (ble == NULL || identity == NULL)
        return false;
    latest_lock(ble);
    if (!encrypted || !bonded) {
        ble->security_failed = true;
        ble->peer_identity_valid = false;
        memset(ble->peer_identity, 0, sizeof(ble->peer_identity));
        ble->peer_identity_generation = 0u;
        latest_unlock(ble);
        return false;
    }
    memcpy(ble->peer_identity, identity, LAUNCH_BLE_IDENTITY_SIZE);
    ble->peer_identity_valid = true;
    ble->peer_identity_generation = ble->lifecycle_active_generation;
    ble->security_failed = false;
    latest_unlock(ble);
    return true;
}

bool launch_ble_raw_link_is_fast(uint16_t connection_interval,
                                 uint16_t connection_latency) {
    return connection_interval >= LAUNCH_BLE_RAW_INTERVAL_MIN &&
           connection_interval <= LAUNCH_BLE_RAW_INTERVAL_MAX &&
           connection_latency == LAUNCH_BLE_RAW_LATENCY;
}

bool launch_ble_request_raw_link_update(launch_ble_t *ble,
                                        uint32_t generation) {
    if (ble == NULL || generation == 0u || !ble->started ||
        ble->lifecycle_active_generation != generation ||
        atomic_load_explicit(&ble->connection_handle, memory_order_acquire) ==
            LAUNCH_BLE_NO_CONNECTION)
        return false;
    if (ble->raw_link_update_attempted &&
        ble->raw_link_update_generation == generation)
        return false;

    /* Consume the generation before consulting the controller.  An absent,
       stale, or insecure descriptor is a terminal best-effort outcome for
       this generation; raw mode must never spin or block waiting for it. */
    ble->raw_link_update_attempted = true;
    ble->raw_link_update_generation = generation;

#ifdef ESP_PLATFORM
    const uint16_t connection = atomic_load_explicit(
        &ble->connection_handle, memory_order_acquire);
    struct ble_gap_conn_desc descriptor;
    const int descriptor_status = ble_gap_conn_find(connection, &descriptor);
    if (descriptor_status != 0) {
        ESP_LOGI(TAG,
                 "BLE raw_link_update conn=%u generation=%lu result=descriptor-unavailable status=%d",
                 connection, (unsigned long)generation, descriptor_status);
        return false;
    }
    if (!descriptor.sec_state.encrypted || !descriptor.sec_state.bonded) {
        ESP_LOGI(TAG,
                 "BLE raw_link_update conn=%u generation=%lu result=not-secure encrypted=%d bonded=%d authenticated=%d",
                 connection, (unsigned long)generation,
                 descriptor.sec_state.encrypted, descriptor.sec_state.bonded,
                 descriptor.sec_state.authenticated);
        return false;
    }
    if (launch_ble_raw_link_is_fast(descriptor.conn_itvl,
                                    descriptor.conn_latency)) {
        ESP_LOGI(TAG,
                 "BLE raw_link_update conn=%u generation=%lu result=already-fast actual_interval=%u actual_latency=%u actual_timeout=%u",
                 connection, (unsigned long)generation,
                 descriptor.conn_itvl, descriptor.conn_latency,
                 descriptor.supervision_timeout);
        return true;
    }

    struct ble_gap_upd_params params;
    memset(&params, 0, sizeof(params));
    params.itvl_min = LAUNCH_BLE_RAW_INTERVAL_MIN;
    params.itvl_max = LAUNCH_BLE_RAW_INTERVAL_MAX;
    params.latency = LAUNCH_BLE_RAW_LATENCY;
    params.supervision_timeout = LAUNCH_BLE_RAW_SUPERVISION_TIMEOUT;
    atomic_store_explicit(&ble->raw_link_update_pending_generation,
                          generation, memory_order_release);
    atomic_store_explicit(&ble->raw_link_update_pending, true,
                          memory_order_release);
    const int status = ble_gap_update_params(connection, &params);
    ESP_LOGI(TAG,
             "BLE raw_link_update conn=%u generation=%lu actual_interval=%u actual_latency=%u actual_timeout=%u requested_interval=%u..%u requested_latency=%u requested_timeout=%u request_status=%d",
             connection, (unsigned long)generation, descriptor.conn_itvl,
             descriptor.conn_latency, descriptor.supervision_timeout,
             params.itvl_min, params.itvl_max, params.latency,
             params.supervision_timeout, status);
    if (status != 0)
        atomic_store_explicit(&ble->raw_link_update_pending, false,
                              memory_order_release);
    return status == 0;
#else
    (void)generation;
    return false;
#endif
}
