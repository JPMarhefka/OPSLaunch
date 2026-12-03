/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_LAUNCH_BLE_H
#define OPSLAUNCH_LAUNCH_BLE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdatomic.h>
#include <stdint.h>

#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#else
#include <pthread.h>
#endif

#include "ops_ble_codec.h"

#define LAUNCH_BLE_CHARACTERISTIC_COUNT 6u
#define LAUNCH_BLE_NO_CONNECTION UINT16_MAX
#define LAUNCH_BLE_IDENTITY_SIZE 6u
#define LAUNCH_BLE_IDEMPOTENCY_ENTRIES 8u
#define LAUNCH_BLE_TX_QUEUE_DEPTH 4u
#define LAUNCH_BLE_INDICATION_QUEUE_DEPTH 8u
#define LAUNCH_BLE_LIFECYCLE_QUEUE_DEPTH 8u
#define LAUNCH_BLE_TX_RETRY_MAX_ATTEMPTS 8u
#define LAUNCH_BLE_TX_RETRY_SPACING_US 50000u
#define LAUNCH_BLE_TX_RETRY_DEADLINE_US 1000000u
#define LAUNCH_BLE_RESULT_PRIORITY_US UINT64_C(2000000)

/* NimBLE connection-parameter units: 1.25 ms for intervals and 10 ms for
   supervision timeout.  These are a preference for raw logging only; the
   central may reject or later replace them. */
#define LAUNCH_BLE_RAW_INTERVAL_MIN 12u
#define LAUNCH_BLE_RAW_INTERVAL_MAX 24u
#define LAUNCH_BLE_RAW_LATENCY 0u
#define LAUNCH_BLE_RAW_SUPERVISION_TIMEOUT 600u

typedef bool (*launch_ble_request_fn)(void *context,
                                      uint8_t characteristic,
                                      const uint8_t *data,
                                      size_t length);
typedef bool (*launch_ble_indication_start_hook_fn)(void *context,
                                                    uint8_t characteristic);

typedef enum {
    LAUNCH_BLE_DELIVERY_IDLE = 0,
    LAUNCH_BLE_DELIVERY_PENDING,
    LAUNCH_BLE_DELIVERY_COMPLETE,
    LAUNCH_BLE_DELIVERY_OFFLINE,
    LAUNCH_BLE_DELIVERY_ERROR,
    LAUNCH_BLE_DELIVERY_DISCONNECTED,
    LAUNCH_BLE_DELIVERY_TIMEOUT,
} launch_ble_delivery_state_t;

typedef struct {
    launch_ble_delivery_state_t state;
    uint8_t characteristic;
    uint16_t connection;
    uint16_t transfer_id;
    uint16_t prior_transfer_id;
    uint32_t generation;
    uint64_t deadline_us;
} launch_ble_delivery_t;

/* Host-testable reduction of the target NimBLE startup prerequisites.  The
   ESP adapter fills this only after each operation has returned success. */
typedef struct {
    bool gatt_registered;
    bool nimble_initialized;
    bool store_initialized;
    bool callbacks_configured;
    bool host_task_started;
    bool synced;
    bool advertising_started;
} launch_ble_startup_status_t;

typedef struct {
    uint8_t event;
    uint16_t connection;
    uint32_t generation;
    int status;
    uint8_t characteristic;
    uint16_t attribute_handle;
    uint8_t subscription_reason;
    uint8_t subscription_flags;
    bool subscribed;
    bool encrypted;
    bool bonded;
    uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE];
} launch_ble_lifecycle_record_t;

typedef struct {
    launch_ble_request_fn request;
    void *request_context;
    /* Each characteristic owns an immutable latest value for long reads.
       Publication swaps only the length after all bytes are copied. */
    uint8_t *latest[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint16_t latest_length[LAUNCH_BLE_CHARACTERISTIC_COUNT];
#if defined(ESP_PLATFORM) && !defined(OPSLAUNCH_BLE_HOST_ESP_TEST)
    SemaphoreHandle_t latest_mutex;
    StaticSemaphore_t latest_mutex_storage;
#else
    pthread_mutex_t latest_mutex;
#endif
    uint32_t connections;
    uint32_t notifications;
    uint32_t rejected_requests;
    uint32_t congested_notifications;
    _Atomic uint16_t connection_handle;
    uint16_t tx_offset[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint16_t tx_transfer_id[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint16_t tx_completed_transfer_id[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint16_t tx_failed_transfer_id[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint16_t tx_length[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    /* Bounded metadata for transport diagnostics.  These identify the most
       recent fragment attempt without retaining or copying its payload. */
    uint16_t result_tx_attempt_offset;
    uint16_t result_tx_attempt_chunk;
    uint16_t result_tx_attempt_count;
    int result_tx_last_notify_status;
    uint8_t tx_storage[LAUNCH_BLE_CHARACTERISTIC_COUNT][OPS_BLE_MAX_MESSAGE];
    uint8_t tx_queue[LAUNCH_BLE_CHARACTERISTIC_COUNT][LAUNCH_BLE_TX_QUEUE_DEPTH][OPS_BLE_MAX_MESSAGE];
    uint16_t tx_queue_length[LAUNCH_BLE_CHARACTERISTIC_COUNT][LAUNCH_BLE_TX_QUEUE_DEPTH];
    uint8_t tx_queue_head[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint8_t tx_queue_count[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    bool tx_active[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    bool tx_retry_pending[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint8_t tx_retry_attempts[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint64_t tx_retry_started_us[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    uint64_t tx_retry_next_us[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    bool subscription_known[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    bool subscribed[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    _Atomic bool tx_completion_pending[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    _Atomic int tx_completion_status[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    _Atomic uint8_t lifecycle_head;
    _Atomic uint8_t lifecycle_tail;
    launch_ble_lifecycle_record_t lifecycle_record[LAUNCH_BLE_LIFECYCLE_QUEUE_DEPTH];
    _Atomic bool lifecycle_disconnect_pending;
    _Atomic uint16_t lifecycle_disconnect_connection;
    _Atomic uint32_t lifecycle_disconnect_generation;
    _Atomic uint8_t lifecycle_disconnect_head;
    _Atomic uint16_t lifecycle_producer_handle;
    _Atomic uint32_t lifecycle_producer_generation;
    _Atomic bool lifecycle_overflow;
    _Atomic uint32_t lifecycle_overflow_count;
    /* Diagnostics are bounded counters, never an alternative store policy. */
    _Atomic uint32_t cccd_overflow_count;
    _Atomic uint16_t cccd_overflow_last_attr;
    _Atomic int cccd_overflow_last_status;
    uint32_t cccd_overflow_reported;
    _Atomic uint32_t service_subscribe_count;
    _Atomic uint32_t service_subscribe_last;
    _Atomic uint32_t service_subscribe_generation;
    uint32_t service_subscribe_reported;
    /* Read-path failures are classified separately; ATT 17 is reserved for
       actual response-buffer exhaustion and is not used for an empty startup
       cache or an invalid snapshot copy. */
    _Atomic uint32_t gatt_read_empty_count;
    _Atomic uint32_t gatt_read_copy_failure_count;
    _Atomic uint32_t gatt_read_append_failure_count;
    uint32_t gatt_read_empty_reported;
    uint32_t gatt_read_copy_failure_reported;
    uint32_t gatt_read_append_failure_reported;
    uint32_t lifecycle_active_generation;
    uint16_t reported_att_mtu;
    uint64_t result_priority_started_us;
    uint64_t result_priority_deadline_us;
    uint16_t result_priority_transfer_id;
    /* A persisted-name GAP/scan-response update may need a retry without
       implying that connectable advertising should be started. */
    bool advertising_name_update_pending;
    bool advertising_retry_pending;
    uint8_t device_name[25];
    uint8_t device_name_length;
    uint32_t device_name_revision;
    /* Indications are serialized per connection by NimBLE.  This FIFO owns
       immutable complete Ack messages across Config/Command/Maintenance. */
    uint8_t indication_queue[LAUNCH_BLE_INDICATION_QUEUE_DEPTH][OPS_BLE_MAX_MESSAGE];
    uint16_t indication_queue_length[LAUNCH_BLE_INDICATION_QUEUE_DEPTH];
    uint8_t indication_queue_characteristic[LAUNCH_BLE_INDICATION_QUEUE_DEPTH];
    uint32_t indication_queue_generation[LAUNCH_BLE_INDICATION_QUEUE_DEPTH];
    bool indication_queue_latest_pending[LAUNCH_BLE_INDICATION_QUEUE_DEPTH];
    uint8_t indication_queue_head;
    uint8_t indication_queue_count;
    uint8_t indication_characteristic;
    uint32_t indication_active_generation;
    bool indication_active;
    bool indication_retry_pending;
    bool indication_reservation_active;
    uint8_t indication_reservation_characteristic;
    uint32_t indication_next_generation;
    uint32_t latest_generation[LAUNCH_BLE_CHARACTERISTIC_COUNT];
    launch_ble_indication_start_hook_fn indication_start_hook;
    void *indication_start_hook_context;
    bool started;
    uint16_t service_changed_handle;
    int service_changed_lookup_status;
    bool service_changed_handle_valid;
    _Atomic bool gatt_schema_migration_armed;
    _Atomic bool gatt_schema_reissue_pending;
    _Atomic bool service_changed_subscribed;
    uint8_t idempotency_identity[LAUNCH_BLE_IDEMPOTENCY_ENTRIES][LAUNCH_BLE_IDENTITY_SIZE];
    uint32_t idempotency_sequence[LAUNCH_BLE_IDEMPOTENCY_ENTRIES];
    uint8_t idempotency_opcode[LAUNCH_BLE_IDEMPOTENCY_ENTRIES];
    uint8_t idempotency_result[LAUNCH_BLE_IDEMPOTENCY_ENTRIES];
    uint8_t idempotency_next;
    uint8_t idempotency_valid;
    uint8_t peer_identity[LAUNCH_BLE_IDENTITY_SIZE];
    bool peer_identity_valid;
    uint32_t peer_identity_generation;
    bool security_failed;
    /* A raw-link preference is attempted once per lifecycle generation.  The
       pending fields are atomic because the GAP callback reports the
       central's update asynchronously to the owner task. */
    bool raw_link_update_attempted;
    uint32_t raw_link_update_generation;
    _Atomic bool raw_link_update_pending;
    _Atomic uint32_t raw_link_update_pending_generation;
    _Atomic uint16_t raw_link_update_actual_interval;
    _Atomic uint16_t raw_link_update_actual_latency;
    _Atomic uint16_t raw_link_update_actual_timeout;
    _Atomic bool raw_link_update_actual_available;
    volatile bool host_task_exited;
    volatile bool sync_complete;
    volatile bool sync_failed;
} launch_ble_t;

void launch_ble_init(launch_ble_t *ble,
                     launch_ble_request_fn request,
                     void *request_context);
/* Update the bounded GAP/scan-response name after durable owner storage has
   succeeded. The next advertisement reflects the same effective name. */
bool launch_ble_set_device_name(launch_ble_t *ble, const uint8_t *name,
                                size_t length);
bool launch_ble_publish(launch_ble_t *ble,
                        uint8_t characteristic,
                        const uint8_t *message,
                        size_t length);
/* Copy one immutable latest value while holding the short-lived snapshot
   mutex; the caller owns the destination buffer. */
bool launch_ble_copy_latest(const launch_ble_t *ble, uint8_t characteristic,
                            uint8_t *out, size_t capacity, size_t *length);
/* Begin/poll one bounded notify transfer.  This observes transport fragment
   completion; it is deliberately not an application acknowledgment. */
bool launch_ble_delivery_begin(launch_ble_t *ble,
                               uint8_t characteristic,
                               const uint8_t *message,
                               size_t length,
                               uint64_t now_us,
                               uint64_t timeout_us,
                               launch_ble_delivery_t *delivery);
launch_ble_delivery_state_t launch_ble_delivery_poll(
    launch_ble_t *ble, launch_ble_delivery_t *delivery, uint64_t now_us);
const char *launch_ble_delivery_state_name(launch_ble_delivery_state_t state);
/* Reserve one connection-wide Ack slot before mutating controller state. */
bool launch_ble_indication_reserve(launch_ble_t *ble, uint8_t characteristic);
bool launch_ble_publish_reserved(launch_ble_t *ble, uint8_t characteristic,
                                 const uint8_t *message, size_t length);
/* Release a reservation that will not produce an Ack. This only releases the
   caller's matching reservation and never touches queued indications. */
bool launch_ble_indication_cancel(launch_ble_t *ble, uint8_t characteristic);
/* Retry a head that could not be started by the previous transport event. */
bool launch_ble_indication_pump(launch_ble_t *ble);
/* True when the connection arbiter already owns this exact Ack after a
   transport-start failure; the application must not enqueue a second copy. */
bool launch_ble_indication_owns(const launch_ble_t *ble, uint8_t characteristic,
                                const uint8_t *message, size_t length);
void launch_ble_set_indication_start_hook(
    launch_ble_t *ble, launch_ble_indication_start_hook_fn hook, void *context);
/* Feed one ATT fragment.  Reassembly and schema validation complete before
   request ownership is handed to the lower-priority controller task. */
ops_ble_status_t launch_ble_receive_fragment(launch_ble_t *ble,
                                              uint8_t characteristic,
                                              const uint8_t *frame,
                                              size_t frame_length,
                                              uint64_t now_us,
                                              bool *complete);
bool launch_ble_idempotency_find(const launch_ble_t *ble,
                                 const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
                                 uint32_t sequence,
                                 uint8_t opcode,
                                 uint8_t *result);
void launch_ble_idempotency_remember(launch_ble_t *ble,
                                     const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
                                     uint32_t sequence,
                                     uint8_t opcode,
                                     uint8_t result);
bool launch_ble_current_identity(const launch_ble_t *ble,
                                 uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE]);
bool launch_ble_current_identity_with_generation(
    const launch_ble_t *ble, uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
    uint32_t *generation);
/* Validate a mailbox identity snapshot against one short, synchronized
   current identity/generation read. This is the stale-request boundary used
   by the main task after a reconnect or disconnect. */
bool launch_ble_identity_is_current(
    const launch_ble_t *ble,
    const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE], uint32_t generation);
bool launch_ble_start(launch_ble_t *ble);
/* Notify NimBLE peers that the full ATT database may have changed. */
bool launch_ble_signal_gatt_database_changed(launch_ble_t *ble);
void launch_ble_disarm_gatt_schema_migration(launch_ble_t *ble);
bool launch_ble_current_database_subscribed(const launch_ble_t *ble);
bool launch_ble_startup_succeeded(const launch_ble_startup_status_t *status);
bool launch_ble_stop(launch_ble_t *ble);
bool launch_ble_wait_tx_drain(launch_ble_t *ble, uint32_t timeout_ms);
/* Portable completion hook used by the NimBLE callback and host arbiter tests. */
bool launch_ble_indication_complete(launch_ble_t *ble, int status);
bool launch_ble_result_priority_active(const launch_ble_t *ble);
bool launch_ble_security_update(launch_ble_t *ble,
                                const uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE],
                                bool encrypted,
                                bool bonded);

/* Pure policy helper retained for host tests and diagnostics.  A link is
   already fast enough when its negotiated interval and peripheral latency
   satisfy the raw-mode preference; supervision timeout is intentionally not
   used to decide whether a redundant request is needed. */
bool launch_ble_raw_link_is_fast(uint16_t connection_interval,
                                 uint16_t connection_latency);

/* Ask NimBLE for the raw-mode preference once for the supplied connection
   generation.  This is best-effort and never gates a raw transfer. */
bool launch_ble_request_raw_link_update(launch_ble_t *ble,
                                        uint32_t generation);

#endif /* OPSLAUNCH_LAUNCH_BLE_H */
