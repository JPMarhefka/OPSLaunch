/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_APP_RUNTIME_H
#define OPSLAUNCH_APP_RUNTIME_H

#include <stdbool.h>
#include <stddef.h>
#include <stdatomic.h>
#include <stdint.h>

#include "launch_config.h"
#include "ota_policy.h"
#include "ops_ble_codec.h"
#include "ops_runtime_coordinator.h"
#include "ops_startup_diagnostic.h"
#include "radar_controller.h"

#define OPS_APP_RUNTIME_IDENTITY_SIZE 6u

enum {
    OPS_RUNTIME_GATE_BLE = 1u << 0,
    OPS_RUNTIME_GATE_CONTROLLER = 1u << 1,
    OPS_RUNTIME_GATE_UART = 1u << 2,
    OPS_RUNTIME_GATE_RADAR = 1u << 3,
};

typedef enum {
    OPS_APP_RUNTIME_RETRY_PENDING = 0,
    OPS_APP_RUNTIME_CONSUMED = 1,
} ops_app_runtime_processing_t;

/* A typed result distinguishes an application-level rejection from a message
   already owned by the connection indication FIFO.  A false transport return
   is not enough to make that distinction. */
typedef enum {
    OPS_APP_RUNTIME_DELIVERY_REJECTED = 0,
    OPS_APP_RUNTIME_DELIVERY_ACCEPTED,
    OPS_APP_RUNTIME_DELIVERY_OWNED,
} ops_app_runtime_delivery_t;

typedef enum {
    OPS_APP_RUNTIME_POST_ACK_NONE = 0,
    OPS_APP_RUNTIME_POST_ACK_RESTART_DEVICE,
} ops_app_runtime_post_ack_kind_t;

typedef struct {
    bool pending;
    bool ack_accepted;
    uint8_t message_type;
    uint32_t sequence;
    uint8_t opcode;
    uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE];
    bool identity_valid;
    ops_app_runtime_post_ack_kind_t kind;
} ops_app_runtime_post_ack_action_t;

typedef struct {
    bool valid;
    char ssid[33];
    char passphrase[64];
    char url[OTA_POLICY_MAX_URL + 1u];
    char version[OTA_POLICY_MAX_VERSION];
    char hash[65];
} ops_app_runtime_ota_request_t;

typedef struct {
    uint8_t state;
    uint8_t reason;
} ops_app_runtime_ota_status_t;

typedef struct {
    ops_app_runtime_delivery_t (*publish)(void *context,
                                          uint8_t characteristic,
                                          const uint8_t *message,
                                          size_t length);
    bool (*reserve_indication)(void *context, uint8_t characteristic);
    bool (*cancel_indication)(void *context, uint8_t characteristic);
    bool (*is_maintenance)(void *context);
    bool (*is_processing)(void *context);
    bool (*is_receiving)(void *context);
    bool (*is_raw_hold)(void *context);
    /* Failed is terminal for configuration requests.  It is kept separate
       from processing so a request cannot remain pinned while the controller
       waits for explicit recovery. */
    bool (*is_failed)(void *context);
    bool (*request_quiesce)(void *context);
    bool (*is_quiesced)(void *context);
    bool (*stop_uart_join)(void *context);
    /* Restore the operational runtime after stop_uart_join when a config
       request is rejected before the staged transaction can be applied. */
    bool (*restore_config_runtime)(void *context);
    bool (*uart_exited)(void *context);
    bool (*config_safe_boundary)(void *context);
    bool (*stage_config)(void *context, const launch_config_patch_t *patch,
                         uint32_t expected_revision);
    bool (*apply_config)(void *context, launch_config_t *committed);
    bool (*discard_config)(void *context);
    bool (*read_config)(void *context, launch_config_t *applied,
                        launch_config_t *pending, bool *pending_valid);
    bool (*prepare_ota)(void *context,
                        const ops_app_runtime_ota_request_t *request);
    bool (*read_ota_status)(void *context, ops_app_runtime_ota_status_t *status);
    bool (*run_ota)(void *context);
    bool (*publish_latest_shot)(void *context);
    bool (*rearm)(void *context);
    bool (*enter_maintenance)(void *context);
    bool (*exit_maintenance)(void *context);
    /* Explicit Failed recovery preparation, after UART stop/join and before
       the normal runtime restart sequence. */
    bool (*prepare_reinitialize)(void *context);
    bool (*restart_runtime)(void *context);
    bool (*restart_device)(void *context);
    bool (*set_device_name)(void *context, const uint8_t *name, size_t length);
    ops_startup_diagnostic_clear_result_t (*compare_clear_startup_diagnostic)(
        void *context, const ops_startup_diagnostic_identity_t *expected,
        ops_startup_diagnostic_identity_t *current);
    bool (*idempotency_find)(void *context,
                             const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                             uint32_t sequence, uint8_t opcode, uint8_t *result);
    void (*idempotency_remember)(void *context,
                                 const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
                                 uint32_t sequence, uint8_t opcode, uint8_t result);
} ops_app_runtime_hooks_t;

typedef enum {
    OPS_APP_RUNTIME_FAILURE_IDLE = 0,
    OPS_APP_RUNTIME_FAILURE_PERSIST_DIAGNOSTIC,
    OPS_APP_RUNTIME_FAILURE_SNAPSHOT,
    OPS_APP_RUNTIME_FAILURE_STATUS,
    OPS_APP_RUNTIME_FAILURE_UART_JOIN,
    OPS_APP_RUNTIME_FAILURE_HEALTH,
} ops_app_runtime_failure_stage_t;

typedef struct {
    ops_startup_diagnostic_reason_t diagnostic_reason;
    radar_controller_failure_t controller_failure;
    uint8_t failed_gates;
    bool status_applicable;
    bool uart_applicable;
} ops_app_runtime_fatal_event_t;

typedef struct {
    bool pending_health;
    bool pending;
    bool snapshot_ok;
    bool status_owned;
    bool uart_joined;
    bool health_fed;
    ops_app_runtime_failure_stage_t stage;
    ops_app_runtime_fatal_event_t event;
    _Atomic bool mailbox_pending;
    ops_app_runtime_fatal_event_t mailbox_event;
} ops_app_runtime_supervisor_t;

typedef bool (*ops_app_runtime_persist_diagnostic_fn)(
    void *context, ops_startup_diagnostic_reason_t reason);
typedef bool (*ops_app_runtime_record_snapshot_fn)(
    void *context, radar_controller_failure_t failure);
typedef bool (*ops_app_runtime_publish_failed_status_fn)(
    void *context, const ops_app_runtime_fatal_event_t *event);
typedef bool (*ops_app_runtime_stop_uart_join_fn)(void *context);
typedef void (*ops_app_runtime_feed_health_fn)(void *context, uint8_t failed_gates);

typedef struct {
    ops_app_runtime_persist_diagnostic_fn persist_diagnostic;
    ops_app_runtime_record_snapshot_fn record_snapshot;
    ops_app_runtime_publish_failed_status_fn publish_failed_status;
    ops_app_runtime_stop_uart_join_fn stop_uart_join;
    ops_app_runtime_feed_health_fn feed_health;
} ops_app_runtime_supervisor_hooks_t;

typedef struct {
    ops_runtime_coordinator_t coordinator;
    ops_app_runtime_ota_request_t ota_request;
    uint8_t pending_ack_kind;
    uint8_t pending_ack_message_type;
    uint32_t pending_ack_sequence;
    uint8_t pending_ack_opcode;
    uint8_t pending_ack_result;
    uint8_t pending_ack_identity[OPS_APP_RUNTIME_IDENTITY_SIZE];
    bool pending_ack_identity_valid;
    bool deferred_start_ota;
    uint32_t deferred_start_ota_sequence;
    uint8_t deferred_start_ota_opcode;
    uint8_t deferred_start_ota_identity[OPS_APP_RUNTIME_IDENTITY_SIZE];
    bool deferred_start_ota_identity_valid;
    bool deferred_command;
    uint32_t deferred_command_sequence;
    uint8_t deferred_command_opcode;
    uint8_t deferred_command_identity[OPS_APP_RUNTIME_IDENTITY_SIZE];
    bool deferred_command_identity_valid;
    ops_app_runtime_post_ack_action_t post_ack_action;
    bool pending_config;
    /* A ConfigSet received during processing is retained as decoded data,
       without touching the controller. The main owner stages it after the
       UART handoff has reached a safe boundary. */
    bool deferred_config_stage;
    launch_config_patch_t deferred_config_patch;
    uint32_t deferred_config_expected_revision;
    bool config_apply_attempted;
    bool config_apply_succeeded;
    uint32_t pending_config_sequence;
    bool config_ack_pending;
    uint32_t latest_config_sequence;
    bool latest_config_sequence_valid;
    uint8_t pending_ack[OPS_BLE_MAX_MESSAGE];
    size_t pending_ack_length;
    uint8_t pending_ack_characteristic;
    bool completed_request_valid;
    uint8_t completed_request_type;
    uint32_t completed_request_sequence;
    uint8_t completed_request_opcode;
    bool startup_diagnostic_pending;
    bool startup_diagnostic_publish_accepted;
    ops_startup_diagnostic_reason_t startup_diagnostic_reason;
    uint32_t startup_diagnostic_generation;
} ops_app_runtime_t;

void ops_app_runtime_init(ops_app_runtime_t *runtime);

/* Decode and dispatch the exact production request bytes.  The external
   hooks replace only ESP I/O; codec, action, config transaction, Ack, and
   status encoding remain in this production boundary. */
ops_app_runtime_processing_t ops_app_runtime_handle_message(
    ops_app_runtime_t *runtime, const uint8_t *request, size_t request_length,
    uint8_t characteristic,
    const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE], uint64_t now_us,
    const ops_app_runtime_hooks_t *hooks, void *context);

/* Service deferred Ack/action/config work from the existing app supervisor
   loop.  It is safe to call repeatedly after any backpressure or barrier
   failure. */
bool ops_app_runtime_poll(ops_app_runtime_t *runtime, uint64_t now_us,
                          const ops_app_runtime_hooks_t *hooks, void *context);

/* Publish the current typed OTA status through the same encoded production
   path used by app_main. */
bool ops_app_runtime_publish_ota_status(ops_app_runtime_t *runtime,
                                        uint32_t sequence,
                                        const ops_app_runtime_hooks_t *hooks,
                                        void *context);

/* Publish the exact current ConfigAck/readback for the last Config request. */
bool ops_app_runtime_config_readback(ops_app_runtime_t *runtime,
                                     const ops_app_runtime_hooks_t *hooks,
                                     void *context);

void ops_app_runtime_supervisor_init(ops_app_runtime_supervisor_t *supervisor,
                                     bool pending_health);
bool ops_app_runtime_supervisor_report_fatal(
    ops_app_runtime_supervisor_t *supervisor,
    const ops_app_runtime_fatal_event_t *event);
/* Runs every ready stage in order; a failed stage remains pending for the
   next invocation and no later stage is attempted. */
bool ops_app_runtime_supervisor_pump(
    ops_app_runtime_supervisor_t *supervisor,
    const ops_app_runtime_supervisor_hooks_t *hooks,
    void *context);
bool ops_app_runtime_supervisor_mailbox_pending(
    const ops_app_runtime_supervisor_t *supervisor);

bool ops_app_runtime_note_startup_diagnostic(
    ops_app_runtime_t *runtime, ops_startup_diagnostic_reason_t reason,
    uint32_t generation);
bool ops_app_runtime_startup_diagnostic_pending(
    const ops_app_runtime_t *runtime);
bool ops_app_runtime_publish_startup_diagnostic(
    ops_app_runtime_t *runtime, uint32_t sequence,
    const ops_app_runtime_hooks_t *hooks, void *context);

#endif /* OPSLAUNCH_APP_RUNTIME_H */
