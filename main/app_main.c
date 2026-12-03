/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "radar_controller.h"

#include <esp_log.h>
#include <esp_heap_caps.h>
#include <esp_attr.h>
#include <esp_mac.h>
#include <esp_system.h>
#include <esp_random.h>
#include <esp_timer.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/task.h>
#include <nvs_flash.h>
#include <nvs.h>

#include <stdatomic.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "launch_uart.h"
#include "launch_ble.h"
#include "device_info.h"
#include "firmware_version.h"
#include "ota_adapter.h"
#include "launch_shot_result.h"
#include "ops_startup_diagnostic.h"
#include "ops_uart_owner_pause.h"
#include "ops_app_runtime.h"
#include "ops_memory_budget.h"
#include "ops_startup_ownership.h"
#include "ops_capture_lifecycle.h"
#include "ops_gatt_schema_migration.h"
#include "ops_nvs_bootstrap.h"
#include "ops_controller_failure_record.h"
#include "ops_ble_mailbox.h"
#include "ops_raw_service.h"

static const char *TAG = "opslaunch";

enum {
    RADAR_CONTROLLER_INITIAL_HEAP_REGION_SIZE = 0x1bcb0u,
    RADAR_CONTROLLER_HEAP_BLOCK_LIMIT = 40u * 1024u,
};
_Static_assert(sizeof(radar_controller_arena_t) <
                   RADAR_CONTROLLER_INITIAL_HEAP_REGION_SIZE,
               "controller arena must fit the measured ESP32 heap region");
_Static_assert(sizeof(radar_controller_t) <= RADAR_CONTROLLER_HEAP_BLOCK_LIMIT,
               "controller block exceeds the measured ESP32 remaining region");
_Static_assert(sizeof(radar_controller_arena_t) > sizeof(radar_controller_t),
               "controller arena must remain the first allocation");

static radar_controller_t *controller;
static radar_controller_arena_t *controller_arena;
static void *controller_block;
static size_t controller_block_size;
static size_t controller_arena_size;
static launch_uart_t uart;
static launch_uart_esp_backend_t uart_backend;
static QueueHandle_t uart_events;
static nvs_handle_t config_nvs;
static launch_ble_t ble;
static ota_adapter_t ota;
static TaskHandle_t main_task_handle;
static TaskHandle_t uart_drain_task_handle;
static _Atomic bool radar_runtime_active = true;
static _Atomic bool uart_stop_requested;
static _Atomic bool uart_task_exited = true;
static _Atomic bool uart_boot_complete;
static _Atomic bool uart_boot_success;
/* Main-task radar rearm/recovery requests pause the UART owner at a completed
   loop boundary.  The owner never sleeps while holding the RX mutex. */
static ops_uart_owner_pause_t uart_owner_pause;
/* Main/BLE requests only set this mailbox. The UART owner consumes it and is
   the sole caller that mutates the controller's quiesce state while a capture
   may still be processing. */
static _Atomic bool controller_quiesce_request_pending;
static DRAM_ATTR __attribute__((aligned(4)))
    uint8_t ble_request_storage[OPS_BLE_MAX_MESSAGE];
static uint16_t ble_request_length;
static uint8_t ble_request_characteristic;
static uint8_t ble_request_identity[LAUNCH_BLE_IDENTITY_SIZE];
static uint32_t ble_request_generation;
static bool ble_request_identity_valid;
static _Atomic bool ble_request_busy;
static _Atomic bool ble_request_pending;
/* Sequence zero is the valid boot snapshot; reserve UINT32_MAX as the
   unpublished sentinel so initial Ready/Failed status is observable. */
static uint32_t last_status_generation = UINT32_MAX;
static ops_capture_lifecycle_t processing_status_lifecycle;
static char ota_url[OTA_POLICY_MAX_URL + 1u];
static char ota_hash[65];
static char ota_version[OTA_POLICY_MAX_VERSION];
static bool ota_boot_health_pending;
static uint8_t device_info_stable_id[OPS_DEVICE_INFO_STABLE_ID_SIZE];
static bool device_info_stable_id_ready;
static uint8_t device_name_storage[OPS_DEVICE_NAME_MAX_BYTES + 1u];
static size_t device_name_length;
static bool device_name_custom;
/* The controller's live state stays READY=0 after allocation, but the
   preadvertising snapshot must not make the phone present an armable radar
   before the UART owner has completed XMC startup. */
static bool preboot_status_pending;
/* Sole main-task raw capture owner. Buffers are bounded; the capture arrays
   remain in the controller rather than being copied to a second arena. */
static ops_raw_service_t raw_service;
static ops_raw_reply_t raw_reply;
static uint8_t raw_reply_wire[OPS_BLE_MAX_MESSAGE];
static uint8_t raw_peer_identity[LAUNCH_BLE_IDENTITY_SIZE];
static uint32_t raw_peer_generation;
static bool raw_peer_valid;
static bool raw_rearm_pending;
static ops_app_runtime_t app_runtime;
static ops_app_runtime_supervisor_t app_supervisor;
static radar_controller_snapshot_t startup_failure_snapshot;
static bool startup_failure_snapshot_valid;
static const ops_app_runtime_hooks_t app_runtime_hooks;

static bool request_uart_owner_pause(void);
static bool release_uart_owner_pause(void);
static bool fail_uart_pause_handoff(const char *phase);
static void publish_device_info(void);
static void publish_speed_preview_observer(
    void *context, const radar_controller_speed_preview_t *preview);

#define STARTUP_PERSIST_KEY "startup_diag"
#define STARTUP_GENERATION_KEY "startup_gen"
#define GATT_SCHEMA_PERSIST_KEY "gatt_schema"
#define DEVICE_NAME_PERSIST_KEY "device_name"
_Static_assert(sizeof(STARTUP_GENERATION_KEY) <= NVS_KEY_NAME_MAX_SIZE,
               "startup generation key exceeds NVS key limit");
_Static_assert(sizeof(GATT_SCHEMA_PERSIST_KEY) <= NVS_KEY_NAME_MAX_SIZE,
               "GATT schema key exceeds NVS key limit");
_Static_assert(sizeof(DEVICE_NAME_PERSIST_KEY) <= NVS_KEY_NAME_MAX_SIZE,
               "device name key exceeds NVS key limit");
static ops_startup_diagnostic_identity_t startup_persisted;
static ops_startup_diagnostic_generation_state_t
    startup_diagnostic_generation_state;
static ops_startup_diagnostic_t startup_diagnostic;
static uint32_t gatt_schema_stored_version;
static bool gatt_schema_migration_pending;
static bool gatt_schema_signal_succeeded;
static bool gatt_schema_persist_failure_logged;
static uint64_t gatt_schema_next_persist_retry_us;

static bool signal_gatt_schema_changed(void *context) {
    return launch_ble_signal_gatt_database_changed((launch_ble_t *)context);
}

static bool persist_gatt_schema_version(void *context, uint32_t version) {
    (void)context;
    if (config_nvs == 0) {
        ESP_LOGW(TAG, "gatt-schema persist stage=handle status=unavailable");
        return false;
    }
    const esp_err_t set_status =
        nvs_set_u32(config_nvs, GATT_SCHEMA_PERSIST_KEY, version);
    ESP_LOGI(TAG, "gatt-schema persist stage=set status=%s version=%u",
             esp_err_to_name(set_status), (unsigned)version);
    if (set_status != ESP_OK)
        return false;
    const esp_err_t commit_status = nvs_commit(config_nvs);
    ESP_LOGI(TAG, "gatt-schema persist stage=commit status=%s version=%u",
             esp_err_to_name(commit_status), (unsigned)version);
    return commit_status == ESP_OK;
}

static void migrate_gatt_schema(void) {
    const ops_gatt_schema_migration_result_t result =
        ops_gatt_schema_arm(gatt_schema_stored_version, &ble,
                            signal_gatt_schema_changed);
    gatt_schema_migration_pending =
        gatt_schema_stored_version < result.current_version;
    gatt_schema_signal_succeeded = result.signal_succeeded;
    ESP_LOGI(TAG,
             "gatt-schema result=%s stored=%u current=%u "
             "signal-attempted=%u signal-succeeded=%u "
             "service-changed-lookup=%d handle=%u valid=%u",
             ops_gatt_schema_result_name(result.kind),
             (unsigned)result.stored_version,
             (unsigned)result.current_version,
             result.signal_attempted ? 1u : 0u,
             result.signal_succeeded ? 1u : 0u,
             ble.service_changed_lookup_status,
             (unsigned)ble.service_changed_handle,
             ble.service_changed_handle_valid ? 1u : 0u);
}

static void maybe_complete_gatt_schema_migration(uint64_t now_us) {
    if (!gatt_schema_migration_pending ||
        now_us < gatt_schema_next_persist_retry_us ||
        !launch_ble_current_database_subscribed(&ble))
        return;
    const ops_gatt_schema_migration_result_t result =
        ops_gatt_schema_persist(gatt_schema_stored_version,
                                gatt_schema_signal_succeeded, true, &ble,
                                persist_gatt_schema_version);
    if (result.kind == OPS_GATT_SCHEMA_SIGNALED_AND_PERSISTED) {
        gatt_schema_stored_version = result.current_version;
        gatt_schema_migration_pending = false;
        gatt_schema_signal_succeeded = false;
        launch_ble_disarm_gatt_schema_migration(&ble);
        gatt_schema_persist_failure_logged = false;
        ESP_LOGI(TAG, "gatt-schema result=%s stored=%u current=%u",
                 ops_gatt_schema_result_name(result.kind),
                 (unsigned)(result.stored_version),
                 (unsigned)result.current_version);
        return;
    }
    gatt_schema_next_persist_retry_us = now_us + 1000000u;
    if (!gatt_schema_persist_failure_logged) {
        gatt_schema_persist_failure_logged = true;
        ESP_LOGW(TAG,
                 "gatt-schema result=%s stored=%u current=%u "
                 "peer-proof=1 signal-succeeded=%u persist-attempted=%u "
                 "persist-succeeded=%u",
                 ops_gatt_schema_result_name(result.kind),
                 (unsigned)result.stored_version,
                 (unsigned)result.current_version,
                 gatt_schema_signal_succeeded ? 1u : 0u,
                 result.persist_attempted ? 1u : 0u,
                 result.persist_succeeded ? 1u : 0u);
    }
}

static void log_runtime_memory(const char *stage) {
    const uint32_t internal8_free = (uint32_t)heap_caps_get_free_size(
        MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    const uint32_t internal8_largest = (uint32_t)heap_caps_get_largest_free_block(
        MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    const UBaseType_t main_high_water_bytes = main_task_handle != NULL
        ? uxTaskGetStackHighWaterMark(main_task_handle) : 0u;
    const UBaseType_t uart_high_water_bytes = uart_drain_task_handle != NULL
        ? uxTaskGetStackHighWaterMark(uart_drain_task_handle) : 0u;
    ESP_LOGI(TAG,
             "mem[%s] internal8_free=%u largest=%u uart_rx_ring=%u "
             "stack_hw_bytes(main=%u uart=%u)",
             stage, (unsigned)internal8_free, (unsigned)internal8_largest,
             (unsigned)OPS_UART_RX_RING_SIZE,
             (unsigned)main_high_water_bytes, (unsigned)uart_high_water_bytes);
}

static uint64_t algorithm_trace_clock(void *context) {
    (void)context;
    return (uint64_t)esp_timer_get_time();
}

static void algorithm_cooperative_service(void *context) {
    (void)context;
    (void)launch_ble_indication_pump(&ble);
    vTaskDelay(1);
}

static void algorithm_trace_observer(
    void *context, const ops_algorithm_trace_event_t *event) {
    (void)context;
    if (event == NULL)
        return;
    /* Sample the owner task at each existing algorithm boundary. This is
       diagnostic-only telemetry: it does not alter scheduling, algorithms,
       or the configured task stack. */
    const UBaseType_t stack_hw_bytes = main_task_handle != NULL
        ? uxTaskGetStackHighWaterMark(main_task_handle) : 0u;
    if (event->type == OPS_ALGORITHM_TRACE_BEGIN &&
        strcmp(event->stage, "sz_total") == 0) {
        ESP_LOGI(TAG,
                 "processing[begin] capture=%u stage=%s sz_records=%u iq_samples=%u stack_hw_bytes=%u",
                 (unsigned)event->capture_id, event->stage,
                 (unsigned)event->count, (unsigned)OPS_IQ_SAMPLE_COUNT,
                 (unsigned)stack_hw_bytes);
    } else if (event->type == OPS_ALGORITHM_TRACE_BEGIN) {
        ESP_LOGI(TAG,
                 "processing[begin] capture=%u stage=%s count=%u stack_hw_bytes=%u",
                 (unsigned)event->capture_id, event->stage,
                 (unsigned)event->count, (unsigned)stack_hw_bytes);
    } else if (event->type == OPS_ALGORITHM_TRACE_STAGE) {
        ESP_LOGI(TAG,
                 "processing[stage] capture=%u stage=%s elapsed_us=%llu count=%u stack_hw_bytes=%u",
                 (unsigned)event->capture_id, event->stage,
                 (unsigned long long)event->elapsed_us, (unsigned)event->count,
                 (unsigned)stack_hw_bytes);
    } else if (event->type == OPS_ALGORITHM_TRACE_END) {
        ESP_LOGI(TAG,
                 "processing[stage-end] capture=%u stage=%s elapsed_us=%llu "
                 "count=%u status=%d stack_hw_bytes=%u",
                 (unsigned)event->capture_id, event->stage,
                 (unsigned long long)event->elapsed_us, (unsigned)event->count,
                 event->status, (unsigned)stack_hw_bytes);
    }
}

typedef struct {
    uint32_t magic;
    uint8_t state;
    uint8_t reason;
    uint16_t reserved;
    char url[OTA_POLICY_MAX_URL + 1u];
    char version[OTA_POLICY_MAX_VERSION];
    char hash[65];
} ota_persist_record_t;

#define OTA_PERSIST_MAGIC UINT32_C(0x4f50534f)
#define OTA_PERSIST_KEY "ota_status"
static ota_persist_record_t ota_persisted;
static bool ota_persisted_valid;

static bool persist_config(void *context, const launch_config_t *config) {
    (void)context;
    nvs_handle_t handle = config_nvs;
    uint8_t blob[LAUNCH_CONFIG_BLOB_MAX_SIZE];
    size_t blob_size = 0u;
    if (launch_config_encode(config, blob, sizeof(blob), &blob_size) != LAUNCH_CONFIG_OK)
        return false;
    return nvs_set_blob(handle, LAUNCH_CONFIG_BLOB_KEY, blob, blob_size) == ESP_OK &&
           nvs_commit(handle) == ESP_OK;
}

static bool persist_ota_record(ota_policy_state_t state,
                               ota_policy_reason_t reason) {
    ota_persist_record_t record = ota_persisted;
    record.magic = OTA_PERSIST_MAGIC;
    record.state = (uint8_t)state;
    record.reason = (uint8_t)reason;
    if (config_nvs == 0)
        return false;
    if (nvs_set_blob(config_nvs, OTA_PERSIST_KEY, &record, sizeof(record)) != ESP_OK ||
        nvs_commit(config_nvs) != ESP_OK)
        return false;
    ota_persisted = record;
    ota_persisted_valid = true;
    return true;
}

static bool persist_ota_terminal(void *context, ota_policy_state_t state,
                                 ota_policy_reason_t reason) {
    (void)context;
    return persist_ota_record(state, reason);
}

static void uart_drain_task(void *context);
static void startup_runtime_quarantine(void);
static void log_capture_processing_diagnostic(
    const radar_controller_processing_diagnostic_t *processing_diagnostic);
static bool run_ota_after_ack(void);

static bool persist_startup_diagnostic(ops_startup_diagnostic_reason_t reason) {
    ops_startup_diagnostic_identity_t identity = {0};
    uint32_t high_water = 0u;
    if (!ops_startup_diagnostic_generation_state_prepare(
            &startup_diagnostic_generation_state, reason, &identity,
            &high_water))
        return false;
    uint8_t record[OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE];
    size_t record_size = 0u;
    if (!ops_startup_diagnostic_encode_persisted(
            &identity, record, sizeof(record), &record_size) ||
        config_nvs == 0 ||
        nvs_set_u32(config_nvs, STARTUP_GENERATION_KEY, high_water) != ESP_OK ||
        nvs_set_blob(config_nvs, STARTUP_PERSIST_KEY, record, record_size) !=
            ESP_OK ||
        nvs_commit(config_nvs) != ESP_OK)
        return false;
    ops_startup_diagnostic_generation_state_commit(
        &startup_diagnostic_generation_state, high_water, true);
    startup_persisted = identity;
    (void)ops_startup_diagnostic_record(&startup_diagnostic, reason,
                                        identity.generation);
    (void)ops_app_runtime_note_startup_diagnostic(
        &app_runtime, reason, identity.generation);
    return true;
}

static bool load_startup_diagnostic(void) {
    uint32_t high_water = 0u;
    esp_err_t high_water_result = ESP_ERR_NVS_NOT_FOUND;
    if (config_nvs != 0)
        high_water_result = nvs_get_u32(config_nvs, STARTUP_GENERATION_KEY,
                                        &high_water);
    const bool high_water_readable =
        high_water_result == ESP_OK || high_water_result == ESP_ERR_NVS_NOT_FOUND;
    const bool high_water_present = high_water_result == ESP_OK;
    uint8_t record[OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE];
    size_t size = sizeof(record);
    if (config_nvs == 0 ||
        nvs_get_blob(config_nvs, STARTUP_PERSIST_KEY, record, &size) != ESP_OK) {
        memset(&startup_persisted, 0, sizeof(startup_persisted));
        (void)ops_startup_diagnostic_generation_state_load(
            &startup_diagnostic_generation_state, high_water_readable,
            high_water_present, high_water, NULL);
        ops_startup_diagnostic_init(&startup_diagnostic);
        return false;
    }
    bool migrated = false;
    ops_startup_diagnostic_identity_t identity = {0};
    if (ops_startup_diagnostic_decode_persisted(
            record, size, &identity, &migrated) ==
        OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID) {
        memset(&startup_persisted, 0, sizeof(startup_persisted));
        (void)ops_startup_diagnostic_generation_state_load(
            &startup_diagnostic_generation_state, high_water_readable,
            high_water_present, high_water, NULL);
        ops_startup_diagnostic_init(&startup_diagnostic);
        return false;
    }
    startup_persisted = identity;
    (void)migrated;
    (void)ops_startup_diagnostic_generation_state_load(
        &startup_diagnostic_generation_state, high_water_readable,
        high_water_present, high_water, &identity);
    return ops_startup_diagnostic_record(
        &startup_diagnostic, identity.reason, identity.generation);
}

static ops_startup_diagnostic_clear_result_t
app_runtime_compare_clear_startup_diagnostic(
    void *context, const ops_startup_diagnostic_identity_t *expected,
    ops_startup_diagnostic_identity_t *current) {
    (void)context;
    if (expected == NULL || config_nvs == 0 ||
        !startup_diagnostic_generation_state.readable)
        return OPS_STARTUP_DIAGNOSTIC_RETRY;
    uint8_t record[OPS_STARTUP_DIAGNOSTIC_RECORD_SIZE];
    size_t size = sizeof(record);
    if (nvs_get_blob(config_nvs, STARTUP_PERSIST_KEY, record, &size) != ESP_OK)
        return OPS_STARTUP_DIAGNOSTIC_RETRY;
    bool migrated = false;
    ops_startup_diagnostic_identity_t actual = {0};
    if (ops_startup_diagnostic_decode_persisted(
            record, size, &actual, &migrated) ==
        OPS_STARTUP_DIAGNOSTIC_RECORD_INVALID)
        return OPS_STARTUP_DIAGNOSTIC_RETRY;
    (void)migrated;
    if (current != NULL)
        *current = actual;
    ops_startup_diagnostic_generation_state_observe(
        &startup_diagnostic_generation_state, &actual);
    if (actual.reason != expected->reason ||
        (actual.reason == expected->reason &&
         actual.generation > expected->generation))
        return OPS_STARTUP_DIAGNOSTIC_SUPERSEDED;
    if (actual.generation < expected->generation)
        return OPS_STARTUP_DIAGNOSTIC_RETRY;
    uint32_t durable_high_water =
        startup_diagnostic_generation_state.high_water;
    if (!startup_diagnostic_generation_state.durable) {
        if (durable_high_water < actual.generation)
            durable_high_water = actual.generation;
        if (nvs_set_u32(config_nvs, STARTUP_GENERATION_KEY,
                        durable_high_water) != ESP_OK)
            return OPS_STARTUP_DIAGNOSTIC_RETRY;
    }
    if (nvs_erase_key(config_nvs, STARTUP_PERSIST_KEY) != ESP_OK ||
        nvs_commit(config_nvs) != ESP_OK)
        return OPS_STARTUP_DIAGNOSTIC_RETRY;
    ops_startup_diagnostic_generation_state_commit(
        &startup_diagnostic_generation_state, durable_high_water, true);
    memset(&startup_persisted, 0, sizeof(startup_persisted));
    return OPS_STARTUP_DIAGNOSTIC_CLEARED;
}

static radar_controller_failure_t startup_failure_for_reason(
    ops_startup_diagnostic_reason_t reason) {
    switch (reason) {
    case OPS_STARTUP_DIAGNOSTIC_CONTROLLER_ARENA:
        return RADAR_CONTROLLER_FAILURE_MEMORY;
    case OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME:
        return RADAR_CONTROLLER_FAILURE_SEQUENCE;
    case OPS_STARTUP_DIAGNOSTIC_CONTROLLER_TASK:
        return RADAR_CONTROLLER_FAILURE_SEQUENCE;
    case OPS_STARTUP_DIAGNOSTIC_BLE_START:
    default:
        return RADAR_CONTROLLER_FAILURE_SEQUENCE;
    }
}

static void load_ota_record(void) {
    size_t size = sizeof(ota_persisted);
    if (config_nvs == 0 ||
        nvs_get_blob(config_nvs, OTA_PERSIST_KEY, &ota_persisted, &size) != ESP_OK ||
        size != sizeof(ota_persisted) || ota_persisted.magic != OTA_PERSIST_MAGIC) {
        memset(&ota_persisted, 0, sizeof(ota_persisted));
        ota_persisted_valid = false;
        return;
    }
    ota_persisted_valid = true;
}

static bool controller_uart_parser(void *context, const uint8_t *data, size_t length) {
    radar_controller_t *owner = context;
    /* The drain task remains the sole parser owner.  Once a complete capture
       is handed off, claim and discard any already-queued bytes until the
       controller explicitly re-arms and releases ownership. */
    if (radar_controller_state(owner) == RADAR_CONTROLLER_RECEIVING) {
        uint32_t sequence = 0u;
        if (radar_controller_claim_first_rx_trace_for_chunk(owner, length, &sequence)) {
            size_t sample_length = length < 96u ? length : 96u;
            ESP_LOGW(TAG,
                     "capture[%u] first-rx bytes=%zu sample=%zu",
                     (unsigned)sequence, length, sample_length);
            if (sample_length != 0u)
                ESP_LOG_BUFFER_HEX_LEVEL(TAG, data, sample_length, ESP_LOG_WARN);
        }
        (void)radar_controller_feed_uart(owner, data, length,
                                         (uint64_t)esp_timer_get_time());
    }
    return true;
}

static bool controller_transport_recover(void *context) {
    launch_uart_t *transport = (launch_uart_t *)context;
    launch_uart_status_t status = launch_uart_recover(transport);
    const launch_uart_phase_result_t *esp_phase =
        &transport->phases[LAUNCH_UART_PHASE_ESP_RESYNC];
    const launch_uart_phase_result_t *gpio_phase =
        &transport->phases[LAUNCH_UART_PHASE_GPIO_RECOVERY];
    const launch_uart_phase_result_t *xmc_phase =
        &transport->phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE];
    ESP_LOGI(TAG,
             "uart-recovery result=%u baud=%u probes=%u "
             "response_bytes=%u timeouts=%u invalid=%u "
             "read_errors=%u probe_events=%u uart_errors=%u "
             "fifo=%u buffer=%u parity=%u frame=%u breaks=%u "
             "esp=%u/%u/%u gpio=%u/%u/%u xmc=%u/%u/%u",
             (unsigned)(status == LAUNCH_UART_READY),
             (unsigned)transport->current_baud,
             (unsigned)transport->recovery_probe_attempts,
             (unsigned)transport->recovery_response_bytes,
             (unsigned)transport->recovery_timeout_count,
             (unsigned)transport->recovery_invalid_response_count,
             (unsigned)transport->recovery_read_error_count,
             (unsigned)transport->recovery_probe_event_faults,
             (unsigned)transport->metrics.uart_errors,
             (unsigned)transport->metrics.fifo_overflows,
             (unsigned)transport->metrics.buffer_full_events,
             (unsigned)transport->metrics.parity_errors,
             (unsigned)transport->metrics.frame_errors,
             (unsigned)transport->metrics.breaks,
             (unsigned)esp_phase->attempted,
             (unsigned)esp_phase->succeeded,
             (unsigned)esp_phase->failure,
             (unsigned)gpio_phase->attempted,
             (unsigned)gpio_phase->succeeded,
             (unsigned)gpio_phase->failure,
             (unsigned)xmc_phase->attempted,
             (unsigned)xmc_phase->succeeded,
             (unsigned)xmc_phase->failure);
    return status == LAUNCH_UART_READY;
}

static bool controller_transport_write(void *context,
                                       const uint8_t *data,
                                       size_t length) {
    return launch_uart_write((launch_uart_t *)context, data, length) == LAUNCH_UART_OK;
}

static void controller_transport_trace_write(void *context,
                                             uint32_t capture_sequence,
                                             bool rearm,
                                             size_t write_index,
                                             const uint8_t *data,
                                             size_t length,
                                             bool write_succeeded) {
    (void)context;
    const size_t trace_length = length < 96u ? length : 96u;
    ESP_LOGI(TAG,
             "radar-write sequence=%u phase=%s index=%zu length=%zu "
             "transport=%s radar_ack=unavailable",
             (unsigned)capture_sequence,
             rearm ? "rearm" : "boot",
             write_index,
             length,
             write_succeeded ? "success" : "failure");
    if (trace_length != 0u)
        ESP_LOG_BUFFER_HEX_LEVEL(TAG, data, trace_length, ESP_LOG_INFO);
    if (trace_length != length)
        ESP_LOGW(TAG, "radar-write sequence=%u bytes_omitted=%zu",
                 (unsigned)capture_sequence, length - trace_length);
}

#if defined(CONFIG_OPS_BENCH_RADAR_READBACK) && CONFIG_OPS_BENCH_RADAR_READBACK
static const char *controller_bench_query_name(radar_bench_query_t query) {
    switch (query) {
    case RADAR_BENCH_QUERY_VERSION: return "?V";
    case RADAR_BENCH_QUERY_UNITS: return "U?";
    case RADAR_BENCH_QUERY_RANGE: return "R?";
    case RADAR_BENCH_QUERY_MODULE: return "??";
    case RADAR_BENCH_QUERY_POWER: return "P?";
    default: return "unknown";
    }
}

static radar_controller_bench_io_status_t controller_bench_io_status(
    launch_uart_query_status_t status) {
    switch (status) {
    case LAUNCH_UART_QUERY_STATUS_OK:
        return RADAR_CONTROLLER_BENCH_IO_OK;
    case LAUNCH_UART_QUERY_STATUS_CAPTURE:
        return RADAR_CONTROLLER_BENCH_IO_CAPTURE;
    case LAUNCH_UART_QUERY_STATUS_READ_ERROR:
        return RADAR_CONTROLLER_BENCH_IO_READ_ERROR;
    case LAUNCH_UART_QUERY_STATUS_LIMIT:
        return RADAR_CONTROLLER_BENCH_IO_LIMIT;
    case LAUNCH_UART_QUERY_STATUS_TIMEOUT:
        return RADAR_CONTROLLER_BENCH_IO_TIMEOUT;
    default:
        return RADAR_CONTROLLER_BENCH_IO_OTHER;
    }
}

static void controller_bench_log_response(const char *kind,
                                          radar_bench_query_t query,
                                          const launch_uart_query_result_t *result,
                                          const launch_uart_t *transport) {
    const char *query_name = strcmp(kind, "tail") == 0
                                 ? "tail"
                                 : controller_bench_query_name(query);
    size_t prefix_length = 0u;
    const uint8_t *prefix = launch_uart_query_prefix(transport, &prefix_length);
    ESP_LOGI(TAG,
             "radar-bench profile=guarded kind=%s query=%s status=%u "
             "semantic_status=%s bytes=%zu reads=%zu elapsed_ms=%u "
             "quiet=%u prefix=%zu omitted=%zu",
             kind,
             query_name,
             (unsigned)result->status,
             result->semantic_status != NULL ? result->semantic_status : "unknown",
             result->bytes_received,
             result->reads,
             (unsigned)result->elapsed_ms,
             result->quiet_complete ? 1u : 0u,
             prefix_length,
             result->omitted_bytes);
    if (prefix_length != 0u)
        ESP_LOG_BUFFER_HEX_LEVEL(TAG, prefix, prefix_length, ESP_LOG_INFO);
}

static radar_controller_bench_io_status_t controller_transport_bench_drain(
    void *context) {
    launch_uart_t *transport = context;
    launch_uart_query_result_t result = {0};
    launch_uart_query_status_t status = launch_uart_drain_tail(transport, &result);
    controller_bench_log_response("tail", RADAR_BENCH_QUERY_COUNT,
                                  &result, transport);
    return controller_bench_io_status(status);
}

static radar_controller_bench_io_status_t controller_transport_bench_query(
    void *context, radar_bench_query_t query) {
    launch_uart_t *transport = context;
    launch_uart_query_t launch_query;
    launch_uart_query_result_t result = {0};
    switch (query) {
    case RADAR_BENCH_QUERY_VERSION: launch_query = LAUNCH_UART_QUERY_VERSION; break;
    case RADAR_BENCH_QUERY_UNITS: launch_query = LAUNCH_UART_QUERY_UNITS; break;
    case RADAR_BENCH_QUERY_RANGE: launch_query = LAUNCH_UART_QUERY_RANGE; break;
    case RADAR_BENCH_QUERY_MODULE: launch_query = LAUNCH_UART_QUERY_MODULE; break;
    case RADAR_BENCH_QUERY_POWER: launch_query = LAUNCH_UART_QUERY_POWER; break;
    default:
        return RADAR_CONTROLLER_BENCH_IO_OTHER;
    }
    launch_uart_query_status_t status = launch_uart_query(transport, launch_query,
                                                           &result);
    controller_bench_log_response("query", query, &result, transport);
    return controller_bench_io_status(status);
}

static radar_controller_bench_io_status_t controller_transport_bench_poll(
    void *context) {
    launch_uart_query_status_t status =
        launch_uart_poll_bench_events((launch_uart_t *)context);
    return controller_bench_io_status(status);
}

static void controller_transport_bench_trace_write(void *context,
                                                    size_t write_index,
                                                    const uint8_t *data,
                                                    size_t length,
                                                    bool write_succeeded) {
    (void)context;
    size_t trace_length = length < 96u ? length : 96u;
    ESP_LOGI(TAG,
             "radar-write profile=bench index=%zu length=%zu transport=%s "
             "radar_ack=unavailable",
             write_index, length, write_succeeded ? "success" : "failure");
    if (trace_length != 0u)
        ESP_LOG_BUFFER_HEX_LEVEL(TAG, data, trace_length, ESP_LOG_INFO);
    if (trace_length != length)
        ESP_LOGW(TAG, "radar-write profile=bench index=%zu bytes_omitted=%zu",
                 write_index, length - trace_length);
}

static void controller_transport_bench_trace_config(
    void *context,
    uint32_t config_revision,
    uint8_t power_reduction,
    radar_bench_query_t query) {
    (void)context;
    ESP_LOGI(TAG,
             "radar-bench expected config revision=%u power_reduction=%u query=%s",
             (unsigned)config_revision,
             (unsigned)power_reduction,
             controller_bench_query_name(query));
}
#endif

static uint64_t controller_transport_now_us(void *context) {
    (void)context;
    return (uint64_t)esp_timer_get_time();
}

static bool controller_transport_flush_rx(void *context) {
    return launch_uart_flush_rx_begin((launch_uart_t *)context);
}

static void controller_transport_flush_rx_commit(void *context) {
    launch_uart_flush_rx_commit((launch_uart_t *)context);
}

static void controller_transport_flush_rx_abort(void *context) {
    launch_uart_flush_rx_abort((launch_uart_t *)context);
}

static bool controller_transport_wait(void *context, uint64_t deadline_us) {
    (void)context;
    for (;;) {
        uint64_t now_us = (uint64_t)esp_timer_get_time();
        if (now_us >= deadline_us)
            return true;
        uint64_t remaining_us = deadline_us - now_us;
        TickType_t ticks = pdMS_TO_TICKS((remaining_us + 999u) / 1000u);
        if (ticks == 0u)
            ticks = 1u;
        vTaskDelay(ticks);
    }
}

static radar_controller_transport_t controller_transport(void) {
    return (radar_controller_transport_t){
        .recover = controller_transport_recover,
        .write = controller_transport_write,
        .trace_write = controller_transport_trace_write,
        .wait_until = controller_transport_wait,
        .now_us = controller_transport_now_us,
        .flush_rx = controller_transport_flush_rx,
        .flush_rx_commit = controller_transport_flush_rx_commit,
        .flush_rx_abort = controller_transport_flush_rx_abort,
        .context = &uart,
    };
}

/* NimBLE callbacks only copy one bounded request and wake the controller.  A
   second request is rejected until the lower-priority owner consumes the
   first; configuration and result owners are never touched by the callback. */
static bool queue_ble_request(void *context,
                              uint8_t characteristic,
                              const uint8_t *data,
                              size_t length) {
    if (context != controller || data == NULL || length == 0u ||
        length > sizeof(ble_request_storage))
        return false;
    uint8_t identity[LAUNCH_BLE_IDENTITY_SIZE];
    uint32_t generation = 0u;
    if (!launch_ble_current_identity_with_generation(&ble, identity, &generation))
        return false;
    bool expected = false;
    if (!atomic_compare_exchange_strong_explicit(&ble_request_busy, &expected, true,
                                                 memory_order_acquire,
                                                 memory_order_relaxed))
        return false;
    memcpy(ble_request_storage, data, length);
    ble_request_length = (uint16_t)length;
    ble_request_characteristic = characteristic;
    memcpy(ble_request_identity, identity, sizeof(ble_request_identity));
    ble_request_generation = generation;
    ble_request_identity_valid = true;
    atomic_store_explicit(&ble_request_pending, true, memory_order_release);
    if (main_task_handle != NULL)
        (void)xTaskNotifyGive(main_task_handle);
    return true;
}

static void put_u32(uint8_t *out, uint32_t value) {
    out[0] = (uint8_t)value;
    out[1] = (uint8_t)(value >> 8u);
    out[2] = (uint8_t)(value >> 16u);
    out[3] = (uint8_t)(value >> 24u);
}

/* ConfigAck encoding and ownership are implemented by ops_app_runtime. */

static bool publish_ota_status(uint32_t sequence) {
    return ops_app_runtime_publish_ota_status(&app_runtime, sequence,
                                              &app_runtime_hooks, NULL);
}

static bool initialize_device_info_identity(void) {
    uint8_t factory_id[OPS_DEVICE_INFO_STABLE_ID_SIZE];
    const esp_err_t status = esp_efuse_mac_get_default(factory_id);
    if (status != ESP_OK) {
        ESP_LOGE(TAG, "DeviceInfo factory identity unavailable: %s",
                 esp_err_to_name(status));
        return false;
    }
    if (!ops_device_info_stable_id_is_valid(factory_id)) {
        ESP_LOGE(TAG, "DeviceInfo factory identity failed validation");
        return false;
    }
    memcpy(device_info_stable_id, factory_id, sizeof(device_info_stable_id));
    device_info_stable_id_ready = true;
    ESP_LOGI(TAG, "DeviceInfo identity source=factory-efuse ready=1 firmware=%s",
             OPS_FIRMWARE_VERSION);
    return true;
}

static void set_default_device_name(void) {
    int written = snprintf((char *)device_name_storage,
                           sizeof(device_name_storage), "OPSLaunch %02X%02X%02X",
                           device_info_stable_id[3], device_info_stable_id[4],
                           device_info_stable_id[5]);
    device_name_length = written > 0 && (size_t)written <= OPS_DEVICE_NAME_MAX_BYTES
                             ? (size_t)written : 0u;
    device_name_custom = false;
}

static void load_device_name(void) {
    set_default_device_name();
    if (config_nvs == 0u)
        return;
    uint8_t stored[OPS_DEVICE_NAME_MAX_BYTES + 1u];
    size_t length = sizeof(stored);
    if (nvs_get_blob(config_nvs, DEVICE_NAME_PERSIST_KEY, stored, &length) != ESP_OK ||
        !ops_device_name_is_valid(stored, length))
        return;
    memcpy(device_name_storage, stored, length);
    device_name_storage[length] = '\0';
    device_name_length = length;
    /* Presence of a valid persisted key means the owner explicitly named the
       sensor.  Keep that bit even when the chosen text happens to look like
       the generated factory default; only a missing/invalid key is unnamed. */
    device_name_custom = true;
}

static bool app_runtime_set_device_name(void *context, const uint8_t *name,
                                        size_t length) {
    (void)context;
    /* RECEIVING is also the armed/waiting state.  Reject only after UART has
       published a real non-empty RX boundary; this is the final firmware-side
       guard for a save racing the start of acquisition. */
    if (controller != NULL &&
        radar_controller_is_receiving_capture_data(controller))
        return false;
    if (!ops_device_name_is_valid(name, length) || config_nvs == 0u)
        return false;
    if (nvs_set_blob(config_nvs, DEVICE_NAME_PERSIST_KEY, name, length) != ESP_OK ||
        nvs_commit(config_nvs) != ESP_OK) {
        ESP_LOGW(TAG, "device-name persist failed; retaining previous name");
        return false;
    }
    memcpy(device_name_storage, name, length);
    device_name_storage[length] = '\0';
    device_name_length = length;
    device_name_custom = true;
    if (!launch_ble_set_device_name(&ble, device_name_storage, device_name_length))
        ESP_LOGW(TAG, "device-name advertising update deferred");
    publish_device_info();
    return true;
}

static void publish_device_info(void) {
    if (!device_info_stable_id_ready) {
        ESP_LOGW(TAG, "DeviceInfo skipped: factory identity is unavailable");
        return;
    }
    char xmc_firmware[LAUNCH_UART_XMC_VERSION_MAX_LENGTH + 1u];
    const char *xmc = launch_uart_copy_xmc_version(
        &uart, xmc_firmware, sizeof(xmc_firmware)) ? xmc_firmware : NULL;
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    const ops_ble_status_t encode_status = ops_device_info_encode_named(
        device_info_stable_id, xmc, device_name_storage, device_name_length,
        device_name_custom, packet, sizeof(packet), &packet_size);
    if (encode_status != OPS_BLE_OK) {
        ESP_LOGE(TAG, "DeviceInfo encode failed: status=%d",
                 (int)encode_status);
        return;
    }
    if (!launch_ble_publish(&ble, 0u, packet, packet_size)) {
        ESP_LOGW(TAG, "DeviceInfo publication failed");
        return;
    }
    if (xmc != NULL)
        ESP_LOGI(TAG, "DeviceInfo republished with XMC firmware=%s", xmc);
}

static bool encode_status_values(
    uint32_t sequence, radar_controller_state_t snapshot_state,
    uint32_t config_revision, uint32_t pending_config_revision,
    const uint8_t *failure_record, uint64_t now_us,
    const radar_controller_speed_preview_t *preview,
    uint8_t *packet, size_t capacity, size_t *packet_size) {
    if (packet == NULL || packet_size == NULL)
        return false;
    uint8_t state[] = {(uint8_t)(preboot_status_pending
                                     ? RADAR_CONTROLLER_PREPARING
                                     : snapshot_state)};
    uint8_t applied[4];
    uint8_t pending[4];
    uint8_t uptime[8];
    put_u32(applied, config_revision);
    put_u32(pending, pending_config_revision);
    for (unsigned index = 0u; index < 8u; ++index)
        uptime[index] = (uint8_t)(now_us >> (8u * index));
    const ops_ble_field_t base_fields[] = {
        {1u, OPS_BLE_WIRE_U8, sizeof(state), state},
        {2u, OPS_BLE_WIRE_U32, sizeof(applied), applied},
        {3u, OPS_BLE_WIRE_U32, sizeof(pending), pending},
        {4u, OPS_BLE_WIRE_U64, sizeof(uptime), uptime},
    };
    static uint8_t preview_wire[OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE];
    ops_ble_field_t fields[6];
    memcpy(fields, base_fields, sizeof(base_fields));
    size_t field_count = sizeof(base_fields) / sizeof(base_fields[0]);
    if (failure_record != NULL) {
        fields[field_count++] = (ops_ble_field_t){
            5u, OPS_BLE_WIRE_BYTES, OPS_CONTROLLER_FAILURE_RECORD_SIZE,
            failure_record};
    }
    if (preview != NULL &&
        launch_status_speed_preview_encode(preview, preview_wire)) {
        fields[field_count++] = (ops_ble_field_t){
            OPS_STATUS_SPEED_PREVIEW_TAG, OPS_BLE_WIRE_BYTES,
            OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE, preview_wire};
    }
    if (ops_ble_encode(OPS_BLE_MSG_STATUS, 0u, sequence,
                       fields, field_count,
                       packet, capacity, packet_size) != OPS_BLE_OK)
        return false;
    return true;
}

static bool encode_status(const radar_controller_snapshot_t *snapshot,
                          const uint8_t *failure_record, uint64_t now_us,
                          const radar_controller_speed_preview_t *preview,
                          uint8_t *packet,
                          size_t capacity, size_t *packet_size) {
    if (snapshot == NULL)
        return false;
    return encode_status_values(snapshot->sequence, snapshot->state,
                                snapshot->config_revision,
                                snapshot->pending_config_revision,
                                failure_record, now_us, preview, packet,
                                capacity, packet_size);
}

static uint16_t failure_progress_validity_mask(
    const ops_parser_progress_t *progress) {
    uint16_t mask = 0u;
    if (progress->sample_time_valid) mask |= 1u << 0u;
    if (progress->trigger_time_valid) mask |= 1u << 1u;
    if (progress->i_valid) mask |= 1u << 2u;
    if (progress->q_valid) mask |= 1u << 3u;
    if (progress->sz_present) mask |= 1u << 4u;
    if (progress->trigger_velocity_detected_valid) mask |= 1u << 5u;
    if (progress->capture_valid) mask |= 1u << 6u;
    if (progress->received_byte) mask |= 1u << 7u;
    return mask;
}

static bool build_failure_record(const radar_controller_snapshot_t *snapshot,
                                 uint8_t out[OPS_CONTROLLER_FAILURE_RECORD_SIZE]) {
    if (snapshot == NULL || out == NULL ||
        snapshot->state != RADAR_CONTROLLER_FAILED || snapshot->failure ==
            RADAR_CONTROLLER_FAILURE_NONE)
        return false;
    ops_parser_progress_t progress = {0};
    bool progress_available = controller != NULL &&
        radar_controller_capture_failure_progress_read(controller, &progress);
    return ops_controller_failure_record_encode(
        (uint8_t)snapshot->failure, (uint8_t)snapshot->parser_reason,
        progress_available, snapshot->sequence, snapshot->generation,
        progress_available ? progress.bytes_received : snapshot->parser_bytes_received,
        progress_available ? failure_progress_validity_mask(&progress) : 0u,
        progress_available ? progress.i_count : 0u,
        progress_available ? progress.q_count : 0u,
        progress_available ? progress.sz_count : 0u, out);
}

static bool read_status_snapshot(radar_controller_snapshot_t *snapshot) {
    if (snapshot == NULL)
        return false;
    if (controller != NULL)
        return radar_controller_snapshot_read(controller, snapshot);
    if (startup_failure_snapshot_valid) {
        *snapshot = startup_failure_snapshot;
        return true;
    }
    return false;
}

static bool publish_status(uint64_t now_us) {
    radar_controller_snapshot_t snapshot;
    uint8_t failure_record[OPS_CONTROLLER_FAILURE_RECORD_SIZE];
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    if (!read_status_snapshot(&snapshot) ||
        snapshot.generation == last_status_generation ||
        !encode_status(&snapshot,
                       build_failure_record(&snapshot, failure_record)
                           ? failure_record : NULL,
                       now_us, NULL, packet, sizeof(packet), &packet_size))
        return false;
    if (launch_ble_publish(&ble, 1u, packet, packet_size))
    {
        last_status_generation = snapshot.generation;
        return true;
    }
    return false;
}

/* The controller invokes this only on the main owner task. Reuse the existing
   owner-only raw reply buffer: launch_ble_publish copies bytes before return,
   and no raw request can be re-entered during DSP processing. */
static void publish_speed_preview_observer(
    void *context, const radar_controller_speed_preview_t *preview) {
    (void)context;
    static radar_controller_config_snapshot_t config;
    size_t packet_size = 0u;
    if (preview == NULL || controller == NULL ||
        !radar_controller_config_snapshot_read(controller, &config))
        return;
    if (!encode_status_values(preview->sequence, config.state,
                              config.config_revision,
                              config.pending_config_revision, NULL,
                              (uint64_t)esp_timer_get_time(), preview,
                              raw_reply_wire, sizeof(raw_reply_wire),
                              &packet_size))
        return;
    const uint64_t sent_at_us = (uint64_t)esp_timer_get_time();
    bool published = launch_ble_publish(&ble, 1u, raw_reply_wire, packet_size);
    /* Pump once at the handoff boundary; algorithm_cooperative_service keeps
       pumping during the subsequent spin pass without a second BLE owner. */
    (void)launch_ble_indication_pump(&ble);
    ESP_LOGI(TAG,
             "shot_speed_preview capture=%u flags=%u source=%u uptime_us=%llu "
             "ball_mph=%.6f club_mph=%.6f smash=%.6f publish=%u receipt_uptime_us=%llu",
             (unsigned)preview->sequence, (unsigned)preview->present_flags,
             (unsigned)preview->source,
             (unsigned long long)preview->capture_uptime_us,
             preview->ball_speed_mph, preview->club_speed_mph,
             preview->smash_factor, published ? 1u : 0u,
             (unsigned long long)sent_at_us);
}

static bool service_processing_status(uint64_t now_us) {
    radar_controller_snapshot_t snapshot;
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    if (!read_status_snapshot(&snapshot) ||
        snapshot.state != RADAR_CONTROLLER_PROCESSING)
        return true;
    if (!ops_capture_lifecycle_pending(&processing_status_lifecycle)) {
        if (!encode_status(&snapshot, NULL, now_us, NULL, packet, sizeof(packet),
                           &packet_size))
            return true;
        if (!ops_capture_lifecycle_begin(&processing_status_lifecycle, &ble,
                                         packet, packet_size, now_us))
            return false;
        if (processing_status_lifecycle.delivery.state != LAUNCH_BLE_DELIVERY_ERROR)
            last_status_generation = snapshot.generation;
    }
    launch_ble_delivery_state_t state = ops_capture_lifecycle_poll(
        &processing_status_lifecycle, &ble, now_us);
    if (state == LAUNCH_BLE_DELIVERY_PENDING)
        return false;
    ESP_LOGI(TAG, "capture[%u] status_tx=%s",
             (unsigned)snapshot.sequence,
             launch_ble_delivery_state_name(state));
    return true;
}

static void publish_shot_result(void) {
    radar_controller_result_projection_t projection;
    if (!radar_controller_result_projection_read(controller, &projection) ||
        !projection.valid || projection.sequence == 0u)
        return;
    uint8_t packet[OPS_BLE_MAX_MESSAGE];
    size_t packet_size = 0u;
    ops_ble_status_t encode_status = launch_shot_result_encode_projection(
        &projection, packet, sizeof(packet), &packet_size);
    bool publish_return = false;
    if (encode_status == OPS_BLE_OK)
        publish_return = launch_ble_publish(&ble, 4u, packet, packet_size);
    const char *transport_state = "encode_failed";
    if (encode_status == OPS_BLE_OK) {
        bool connected = atomic_load_explicit(&ble.connection_handle,
                                              memory_order_acquire) !=
                         LAUNCH_BLE_NO_CONNECTION;
        if (!connected)
            transport_state = "stored_offline";
        else if (ble.tx_queue_count[4u] != 0u)
            transport_state = "queued";
        else if (ble.tx_active[4u])
            transport_state = "pending";
        else if (!publish_return)
            transport_state = "failed";
        else
            transport_state = "inactive_unconfirmed";
    }
    ESP_LOGI(TAG,
             "shot_result_publish channel=4 encode_status=%d packet_length=%u publish_return=%d transport_state=%s transport_receipt=unknown client_receipt=unknown",
             encode_status, (unsigned)packet_size, publish_return,
             transport_state);
}

static bool stop_radar_runtime(void) {
    atomic_store_explicit(&radar_runtime_active, false, memory_order_release);
    atomic_store_explicit(&uart_stop_requested, true, memory_order_release);
    ops_uart_owner_pause_cancel(&uart_owner_pause);
    if (uart_drain_task_handle == xTaskGetCurrentTaskHandle())
        return false;
    TickType_t deadline = xTaskGetTickCount() + pdMS_TO_TICKS(5000);
    while (!atomic_load_explicit(&uart_task_exited, memory_order_acquire)) {
        if ((int32_t)(xTaskGetTickCount() - deadline) >= 0)
            return false;
        vTaskDelay(pdMS_TO_TICKS(10));
    }
    uart_drain_task_handle = NULL;
    return true;
}

static ops_startup_ownership_state_t start_radar_runtime(void) {
    ops_uart_owner_pause_init(&uart_owner_pause);
    atomic_store_explicit(&uart_stop_requested, false, memory_order_release);
    atomic_store_explicit(&controller_quiesce_request_pending, false,
                          memory_order_release);
    atomic_store_explicit(&radar_runtime_active, true, memory_order_release);
    atomic_store_explicit(&uart_task_exited, false, memory_order_release);
    atomic_store_explicit(&uart_boot_complete, false, memory_order_release);
    atomic_store_explicit(&uart_boot_success, false, memory_order_release);
    if (xTaskCreate(uart_drain_task, "ops_uart_drain",
                   OPS_UART_DRAIN_TASK_STACK_BYTES, controller, 12u,
                   &uart_drain_task_handle) != pdPASS) {
        atomic_store_explicit(&radar_runtime_active, false, memory_order_release);
        atomic_store_explicit(&uart_stop_requested, true, memory_order_release);
        atomic_store_explicit(&uart_task_exited, true, memory_order_release);
        uart_drain_task_handle = NULL;
        return ops_startup_ownership_state(false, true);
    }
    TickType_t deadline = xTaskGetTickCount() +
#if defined(CONFIG_OPS_BENCH_RADAR_READBACK) && CONFIG_OPS_BENCH_RADAR_READBACK
                          pdMS_TO_TICKS(LAUNCH_UART_BENCH_STARTUP_SUPERVISION_BOUND_MS);
#else
                          pdMS_TO_TICKS(LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS);
#endif
    while (!atomic_load_explicit(&uart_boot_complete, memory_order_acquire)) {
        if ((int32_t)(xTaskGetTickCount() - deadline) >= 0)
        {
            atomic_store_explicit(&radar_runtime_active, false, memory_order_release);
            atomic_store_explicit(&uart_stop_requested, true, memory_order_release);
            (void)stop_radar_runtime();
            return ops_startup_ownership_state(
                false,
                atomic_load_explicit(&uart_task_exited, memory_order_acquire));
        }
        vTaskDelay(pdMS_TO_TICKS(10));
    }
    bool success = atomic_load_explicit(&uart_boot_success, memory_order_acquire);
    if (!success) {
        atomic_store_explicit(&radar_runtime_active, false, memory_order_release);
        atomic_store_explicit(&uart_stop_requested, true, memory_order_release);
        (void)stop_radar_runtime();
    }
    return ops_startup_ownership_state(
        success,
        atomic_load_explicit(&uart_task_exited, memory_order_acquire));
}

static void ota_health_gate(ota_policy_health_gate_t gate, bool healthy,
                            uint64_t now_us) {
    if (!ota_boot_health_pending)
        return;
    if (ota_adapter_health_supervision_complete(&ota)) {
        /* The adapter has already persisted VALIDATED/SUCCESS.  Do not
           overwrite that terminal record with the now-idle policy state. */
        ota_boot_health_pending = false;
        return;
    }
    if (!ota_adapter_set_health(&ota, gate, healthy, now_us)) {
        const ota_policy_t *policy = ota_adapter_policy(&ota);
        if (policy != NULL)
            (void)persist_ota_record(policy->state, policy->reason);
        ota_boot_health_pending = false;
        return;
    }
    const ota_policy_t *policy = ota_adapter_policy(&ota);
    if (ota_adapter_health_supervision_complete(&ota)) {
        ota_boot_health_pending = false;
    } else if (policy != NULL && policy->state == OTA_POLICY_VALIDATED) {
        (void)persist_ota_record(policy->state, policy->reason);
        ota_boot_health_pending = false;
    }
}

static void feed_runtime_failure_gates(uint8_t failed_gates) {
    uint64_t now_us = (uint64_t)esp_timer_get_time();
    if ((failed_gates & OPS_RUNTIME_GATE_BLE) != 0u)
        ota_health_gate(OTA_POLICY_HEALTH_BLE_HEALTHY, false, now_us);
    if ((failed_gates & OPS_RUNTIME_GATE_CONTROLLER) != 0u)
        ota_health_gate(OTA_POLICY_HEALTH_CONTROLLER_INIT, false, now_us);
    if ((failed_gates & OPS_RUNTIME_GATE_UART) != 0u)
        ota_health_gate(OTA_POLICY_HEALTH_UART_RECOVERED, false, now_us);
    if ((failed_gates & OPS_RUNTIME_GATE_RADAR) != 0u)
        ota_health_gate(OTA_POLICY_HEALTH_RADAR_READY, false, now_us);
}

static bool persist_diagnostic(void *context, uint8_t reason) {
    (void)context;
    if (reason == OPS_STARTUP_DIAGNOSTIC_NONE)
        return false;
    return persist_startup_diagnostic(
        (ops_startup_diagnostic_reason_t)reason);
}

static ops_app_runtime_delivery_t app_runtime_publish(void *context,
                                                       uint8_t characteristic,
                                                       const uint8_t *message,
                                                       size_t length) {
    (void)context;
    bool is_config_ack = false;
    uint32_t config_sequence = 0u;
    if (characteristic == 2u && message != NULL) {
        ops_ble_message_view_t decoded;
        if (ops_ble_decode(message, length, &decoded) == OPS_BLE_OK &&
            decoded.message_type == OPS_BLE_MSG_CONFIG_ACK) {
            is_config_ack = true;
            config_sequence = decoded.sequence;
        }
    }
    ops_app_runtime_delivery_t delivery;
    if (ble.indication_reservation_active &&
        ble.indication_reservation_characteristic == characteristic) {
        delivery = launch_ble_publish_reserved(&ble, characteristic, message, length)
                       ? OPS_APP_RUNTIME_DELIVERY_ACCEPTED
                       : (launch_ble_indication_owns(&ble, characteristic, message, length)
                              ? OPS_APP_RUNTIME_DELIVERY_OWNED
                              : OPS_APP_RUNTIME_DELIVERY_REJECTED);
    } else if (launch_ble_publish(&ble, characteristic, message, length)) {
        delivery = OPS_APP_RUNTIME_DELIVERY_ACCEPTED;
    } else {
        delivery = launch_ble_indication_owns(&ble, characteristic, message, length)
                       ? OPS_APP_RUNTIME_DELIVERY_OWNED
                       : OPS_APP_RUNTIME_DELIVERY_REJECTED;
    }
    if (is_config_ack)
        ESP_LOGI(TAG, "config[ack] sequence=%u delivery=%u",
                 (unsigned)config_sequence, (unsigned)delivery);
    return delivery;
}

static bool app_runtime_reserve_indication(void *context, uint8_t characteristic) {
    (void)context;
    return launch_ble_indication_reserve(&ble, characteristic);
}

static bool app_runtime_cancel_indication(void *context, uint8_t characteristic) {
    (void)context;
    return launch_ble_indication_cancel(&ble, characteristic);
}

static bool app_runtime_is_maintenance(void *context) {
    (void)context;
    const ota_policy_t *policy = ota_adapter_policy(&ota);
    return policy != NULL && policy->mode == OTA_POLICY_MAINTENANCE;
}

static bool app_runtime_is_processing(void *context) {
    (void)context;
    return controller != NULL &&
           radar_controller_state(controller) == RADAR_CONTROLLER_PROCESSING;
}

static bool app_runtime_is_receiving(void *context) {
    (void)context;
    return radar_controller_is_receiving_capture_data(controller);
}

static bool app_runtime_is_raw_hold(void *context) {
    (void)context;
    return raw_service.hold.active || raw_service.hold.enabled;
}

static bool app_runtime_is_failed(void *context) {
    (void)context;
    return controller != NULL &&
           radar_controller_state(controller) == RADAR_CONTROLLER_FAILED;
}

static bool app_runtime_request_quiesce(void *context) {
    (void)context;
    if (controller == NULL)
        return false;
    atomic_store_explicit(&controller_quiesce_request_pending, true,
                          memory_order_release);
    return true;
}

static bool app_runtime_is_quiesced(void *context) {
    (void)context;
    return controller != NULL && radar_controller_is_quiesced(controller);
}

static bool app_runtime_stop_uart_join(void *context) {
    (void)context;
    return stop_radar_runtime();
}

static bool app_runtime_restore_config_runtime(void *context) {
    (void)context;
    if (controller == NULL ||
        radar_controller_state(controller) == RADAR_CONTROLLER_FAILED ||
        radar_controller_state(controller) == RADAR_CONTROLLER_PROCESSING)
        return false;
    if (!radar_controller_is_quiesced(controller) &&
        !radar_controller_quiesce(controller,
                                  (uint64_t)esp_timer_get_time()))
        return false;
    ops_startup_ownership_state_t startup = start_radar_runtime();
    bool restored = startup == OPS_STARTUP_OWNERSHIP_READY;
    ESP_LOGI(TAG, "config[restore] result=%u state=%u",
             (unsigned)restored, (unsigned)radar_controller_state(controller));
    return restored;
}

static bool app_runtime_uart_exited(void *context) {
    (void)context;
    return atomic_load_explicit(&uart_task_exited, memory_order_acquire);
}

static bool app_runtime_config_safe_boundary(void *context) {
    (void)context;
    if (controller == NULL)
        return false;
    radar_controller_state_t state = radar_controller_state(controller);
    /* Receiving is safe only because apply_config below establishes the
       controlled quiesce/resume boundary before it commits the draft. */
    return state != RADAR_CONTROLLER_PROCESSING &&
           state != RADAR_CONTROLLER_FAILED;
}

static bool app_runtime_stage_config(void *context,
                                     const launch_config_patch_t *patch,
                                     uint32_t expected_revision) {
    (void)context;
    if (controller == NULL)
        return false;
    launch_config_status_t status = radar_controller_stage_config(
        controller, patch, expected_revision);
    ESP_LOGI(TAG, "config[stage] expected_revision=%u result=%u pending_revision=%u",
             (unsigned)expected_revision, (unsigned)status,
             (unsigned)controller->config_owner.pending.revision);
    return status == LAUNCH_CONFIG_OK;
}

static bool app_runtime_apply_config(void *context, launch_config_t *committed) {
    (void)context;
    if (controller == NULL || committed == NULL)
        return false;
    radar_controller_config_snapshot_t before;
    if (!radar_controller_config_snapshot_read(controller, &before))
        return false;
    ESP_LOGI(TAG, "config[apply] start state=%u pending_revision=%u",
             (unsigned)before.state, (unsigned)before.pending_config_revision);
    /* The UART drain task is the sole transport owner. Stop it before the
       controller quiesce, then let its normal startup path call
       radar_controller_resume; that sequence writes pending values and
       commits only after transport success. */
    if (!stop_radar_runtime()) {
        ESP_LOGW(TAG, "config[apply] result=uart_join_failure");
        return false;
    }
    uint64_t now_us = (uint64_t)esp_timer_get_time();
    if (!radar_controller_is_quiesced(controller) &&
        !radar_controller_quiesce(controller, now_us)) {
        ESP_LOGW(TAG, "config[apply] result=quiesce_failure");
        return false;
    }
    ops_startup_ownership_state_t startup = start_radar_runtime();
    bool started = startup == OPS_STARTUP_OWNERSHIP_READY;
    radar_controller_config_snapshot_t snapshot;
    if (!radar_controller_config_snapshot_read(controller, &snapshot)) {
        ESP_LOGW(TAG, "config[apply] result=snapshot_failure");
        return false;
    }
    ESP_LOGI(TAG, "config[apply] result=%u applied_revision=%u pending_revision=%u state=%u",
             (unsigned)started, (unsigned)snapshot.config_revision,
             (unsigned)snapshot.pending_config_revision, (unsigned)snapshot.state);
    if (!started || snapshot.pending_config_revision != 0u)
        return false;
    *committed = snapshot.config;
    return true;
}

static bool app_runtime_discard_config(void *context) {
    (void)context;
    if (controller == NULL)
        return false;
    /* Terminal rejection also covers a request that never staged a draft. */
    return !controller->config_owner.pending_valid ||
           radar_controller_discard_staged_config(controller);
}

static bool app_runtime_read_config(void *context, launch_config_t *applied,
                                    launch_config_t *pending, bool *pending_valid) {
    (void)context;
    radar_controller_config_snapshot_t snapshot;
    if (controller == NULL || applied == NULL || pending == NULL || pending_valid == NULL ||
        !radar_controller_config_snapshot_read(controller, &snapshot))
        return false;
    *applied = snapshot.config;
    *pending = snapshot.config;
    *pending_valid = snapshot.pending_config_revision != 0u;
    if (*pending_valid)
        pending->revision = snapshot.pending_config_revision;
    return true;
}

static bool app_runtime_prepare_ota(
    void *context, const ops_app_runtime_ota_request_t *request) {
    (void)context;
    if (request == NULL)
        return false;
    ota_adapter_credentials_t credentials = {0};
    (void)snprintf(credentials.ssid, sizeof(credentials.ssid), "%s", request->ssid);
    (void)snprintf(credentials.passphrase, sizeof(credentials.passphrase), "%s",
                   request->passphrase);
    if (!ota_adapter_prepare_maintenance(&ota, &credentials))
        return false;
    (void)snprintf(ota_url, sizeof(ota_url), "%s", request->url);
    (void)snprintf(ota_version, sizeof(ota_version), "%s", request->version);
    (void)snprintf(ota_hash, sizeof(ota_hash), "%s", request->hash);
    return true;
}

static bool app_runtime_read_ota_status(void *context,
                                        ops_app_runtime_ota_status_t *status) {
    (void)context;
    const ota_policy_t *policy = ota_adapter_policy(&ota);
    if (policy == NULL || status == NULL)
        return false;
    status->state = (uint8_t)(ota_persisted_valid && policy->state == OTA_POLICY_IDLE
                                  ? ota_persisted.state
                                  : policy->state);
    status->reason = (uint8_t)(ota_persisted_valid && policy->state == OTA_POLICY_IDLE
                                   ? ota_persisted.reason
                                   : policy->reason);
    return true;
}

static bool app_runtime_run_ota(void *context) {
    (void)context;
    return run_ota_after_ack();
}

static bool app_runtime_publish_latest_shot(void *context) {
    (void)context;
    (void)publish_status((uint64_t)esp_timer_get_time());
    publish_shot_result();
    return true;
}

static void log_capture_snapshot(const char *event,
                                 const radar_controller_t *owner);

static bool app_runtime_rearm(void *context) {
    (void)context;
    if (controller == NULL || radar_controller_state(controller) != RADAR_CONTROLLER_READY)
        return false;
    if (!request_uart_owner_pause())
        return fail_uart_pause_handoff("request timed out");
    radar_controller_transport_t transport = controller_transport();
    uint64_t now_us = (uint64_t)esp_timer_get_time();
    log_capture_snapshot("rearm-start", controller);
    radar_controller_transport_status_t rearm_status =
        radar_controller_rearm(controller, &transport, now_us);
    bool released = release_uart_owner_pause();
    log_capture_snapshot(rearm_status == RADAR_CONTROLLER_TRANSPORT_OK
                             ? "rearm-success"
                             : "rearm-failed",
                         controller);
    if (!released)
        return fail_uart_pause_handoff("release timed out");
    return rearm_status == RADAR_CONTROLLER_TRANSPORT_OK;
}

static __attribute__((noinline)) void log_capture_snapshot(
    const char *event, const radar_controller_t *owner) {
    radar_controller_capture_diagnostic_t diagnostic;
    if (event == NULL || owner == NULL ||
        !radar_controller_capture_diagnostic_read(owner, &diagnostic))
        return;
    ESP_LOGI(TAG,
             "capture[%s] state=%u failure=%u sequence=%u generation=%u "
             "parser_hw=%u uart_hw=%u parser_reason=%u parser_bytes=%u",
             event, (unsigned)diagnostic.state, (unsigned)diagnostic.failure,
             (unsigned)diagnostic.sequence, (unsigned)diagnostic.generation,
             (unsigned)diagnostic.parser_high_water,
             (unsigned)diagnostic.uart_high_water,
             (unsigned)diagnostic.parser_reason,
             (unsigned)diagnostic.parser_bytes_received);

    if (diagnostic.state == RADAR_CONTROLLER_FAILED &&
        diagnostic.failure == RADAR_CONTROLLER_FAILURE_PARSER) {
        ops_parser_progress_t progress;
        if (radar_controller_capture_failure_progress_read(owner, &progress)) {
            size_t buffered_bytes = 0u;
            bool buffered_valid = launch_uart_esp_buffered_data_len(
                &uart_backend, &buffered_bytes);
            ESP_LOGI(TAG,
                     "capture[failure-progress] sequence=%u parser_reason=%u "
                     "required=sample_time:%u trigger_time:%u i:%u q:%u sz:%u "
                     "trigger_velocity:%u "
                     "counts=i:%u q:%u sz:%u active_array=%u active_count=%u "
                     "parser=depth:%u token:%u field:%u frame:%u token_len:%u "
                     "line_bytes=%u pending_cr=%u root_done=%u line_nonspace=%u "
                     "received=%u timestamps=last_rx_us:%" PRIu64
                     " last_poll_us:%" PRIu64 " quiet_us:%" PRIu64
                     " lines=%u ignored_metadata=%u uart_buffered_bytes=%u "
                     "uart_buffered_valid=%u",
                     (unsigned)diagnostic.sequence,
                     (unsigned)diagnostic.parser_reason,
                     progress.sample_time_valid ? 1u : 0u,
                     progress.trigger_time_valid ? 1u : 0u,
                     progress.i_valid ? 1u : 0u,
                     progress.q_valid ? 1u : 0u,
                     progress.sz_present ? 1u : 0u,
                     progress.trigger_velocity_detected_valid ? 1u : 0u,
                     (unsigned)progress.i_count,
                     (unsigned)progress.q_count,
                     (unsigned)progress.sz_count,
                     (unsigned)progress.active_array_kind,
                     (unsigned)progress.active_array_count,
                     (unsigned)progress.depth,
                     (unsigned)progress.token_kind,
                     (unsigned)progress.token_field,
                     (unsigned)progress.token_frame,
                     (unsigned)progress.token_length,
                     (unsigned)progress.line_bytes,
                     progress.pending_cr ? 1u : 0u,
                     progress.root_done ? 1u : 0u,
                     progress.line_nonspace ? 1u : 0u,
                     progress.received_byte ? 1u : 0u,
                     progress.last_activity_us,
                     progress.last_poll_us,
                     progress.quiet_elapsed_us,
                     (unsigned)progress.lines_completed,
                     (unsigned)progress.ignored_metadata,
                     (unsigned)buffered_bytes,
                     buffered_valid ? 1u : 0u);
        }
    }
}

static bool app_runtime_enter_maintenance(void *context) {
    (void)context;
    return true;
}

static bool app_runtime_exit_maintenance(void *context) {
    (void)context;
    return ota_adapter_exit_maintenance(&ota);
}

static bool app_runtime_prepare_reinitialize(void *context) {
    (void)context;
    if (controller == NULL ||
        radar_controller_state(controller) == RADAR_CONTROLLER_PROCESSING)
        return false;
    if (radar_controller_state(controller) == RADAR_CONTROLLER_FAILED) {
        /* Preserve the terminal parser boundary in the log before the reset
           can clear its progress. A failed draft is operational state and is
           always discarded; the applied config owner is untouched. */
        log_capture_snapshot("reinitialize-failure", controller);
        (void)radar_controller_discard_staged_config(controller);
    }
    return radar_controller_prepare_reinitialize(
        controller, (uint64_t)esp_timer_get_time());
}

static bool app_runtime_restart_runtime(void *context) {
    (void)context;
    ops_startup_ownership_state_t state = start_radar_runtime();
    if (state == OPS_STARTUP_OWNERSHIP_READY)
        publish_device_info();
    if (state == OPS_STARTUP_OWNERSHIP_FAILED_PENDING)
        startup_runtime_quarantine();
    return state == OPS_STARTUP_OWNERSHIP_READY;
}

static bool app_runtime_restart_device(void *context) {
    (void)context;
    if (!launch_ble_wait_tx_drain(&ble, 5000u))
        return false;
    esp_restart();
    abort();
}

static bool app_runtime_idempotency_find(
    void *context, const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
    uint32_t sequence, uint8_t opcode, uint8_t *result) {
    (void)context;
    return launch_ble_idempotency_find(&ble, identity, sequence, opcode, result);
}

static void app_runtime_idempotency_remember(
    void *context, const uint8_t identity[OPS_APP_RUNTIME_IDENTITY_SIZE],
    uint32_t sequence, uint8_t opcode, uint8_t result) {
    (void)context;
    launch_ble_idempotency_remember(&ble, identity, sequence, opcode, result);
}

static const ops_app_runtime_hooks_t app_runtime_hooks = {
    .publish = app_runtime_publish,
    .reserve_indication = app_runtime_reserve_indication,
    .cancel_indication = app_runtime_cancel_indication,
    .is_maintenance = app_runtime_is_maintenance,
    .is_processing = app_runtime_is_processing,
    .is_receiving = app_runtime_is_receiving,
    .is_raw_hold = app_runtime_is_raw_hold,
    .is_failed = app_runtime_is_failed,
    .request_quiesce = app_runtime_request_quiesce,
    .is_quiesced = app_runtime_is_quiesced,
    .stop_uart_join = app_runtime_stop_uart_join,
    .restore_config_runtime = app_runtime_restore_config_runtime,
    .uart_exited = app_runtime_uart_exited,
    .config_safe_boundary = app_runtime_config_safe_boundary,
    .stage_config = app_runtime_stage_config,
    .apply_config = app_runtime_apply_config,
    .discard_config = app_runtime_discard_config,
    .read_config = app_runtime_read_config,
    .prepare_ota = app_runtime_prepare_ota,
    .read_ota_status = app_runtime_read_ota_status,
    .run_ota = app_runtime_run_ota,
    .publish_latest_shot = app_runtime_publish_latest_shot,
    .rearm = app_runtime_rearm,
    .enter_maintenance = app_runtime_enter_maintenance,
    .exit_maintenance = app_runtime_exit_maintenance,
    .prepare_reinitialize = app_runtime_prepare_reinitialize,
    .restart_runtime = app_runtime_restart_runtime,
    .restart_device = app_runtime_restart_device,
    .set_device_name = app_runtime_set_device_name,
    .compare_clear_startup_diagnostic = app_runtime_compare_clear_startup_diagnostic,
    .idempotency_find = app_runtime_idempotency_find,
    .idempotency_remember = app_runtime_idempotency_remember,
};

static bool app_supervisor_persist(void *context,
                                   ops_startup_diagnostic_reason_t reason) {
    (void)context;
    return persist_diagnostic(NULL, (uint8_t)reason);
}

static bool app_supervisor_snapshot(void *context,
                                    radar_controller_failure_t failure) {
    (void)context;
    uint64_t now_us = (uint64_t)esp_timer_get_time();
    if (controller != NULL) {
        radar_controller_record_failure(controller, failure, now_us);
        radar_controller_snapshot_t snapshot;
        if (!radar_controller_snapshot_read(controller, &snapshot))
            return false;
        return snapshot.state == RADAR_CONTROLLER_FAILED && snapshot.failure == failure;
    }
    memset(&startup_failure_snapshot, 0, sizeof(startup_failure_snapshot));
    startup_failure_snapshot.state = RADAR_CONTROLLER_FAILED;
    startup_failure_snapshot.failure = failure;
    startup_failure_snapshot.generation = last_status_generation == UINT32_MAX
                                              ? 0u
                                              : last_status_generation + 1u;
    startup_failure_snapshot_valid = true;
    return true;
}

static bool app_supervisor_publish(void *context,
                                   const ops_app_runtime_fatal_event_t *event) {
    (void)context;
    (void)event;
    if (!ops_app_runtime_publish_startup_diagnostic(
            &app_runtime, last_status_generation == UINT32_MAX
                              ? 0u : last_status_generation + 1u,
            &app_runtime_hooks, NULL))
        return false;
    return publish_status((uint64_t)esp_timer_get_time());
}

static bool app_supervisor_join(void *context) {
    (void)context;
    return stop_radar_runtime();
}

static void app_supervisor_health(void *context, uint8_t failed_gates) {
    (void)context;
    feed_runtime_failure_gates(failed_gates);
}

static const ops_app_runtime_supervisor_hooks_t app_supervisor_hooks = {
    .persist_diagnostic = app_supervisor_persist,
    .record_snapshot = app_supervisor_snapshot,
    .publish_failed_status = app_supervisor_publish,
    .stop_uart_join = app_supervisor_join,
    .feed_health = app_supervisor_health,
};

static void report_runtime_fatal(ops_startup_diagnostic_reason_t reason,
                                 radar_controller_failure_t failure,
                                 uint8_t failed_gates, bool status_applicable,
                                 bool uart_applicable) {
    const ops_app_runtime_fatal_event_t event = {
        .diagnostic_reason = reason,
        .controller_failure = failure,
        .failed_gates = failed_gates,
        .status_applicable = status_applicable,
        .uart_applicable = uart_applicable,
    };
    (void)ops_app_runtime_supervisor_report_fatal(&app_supervisor, &event);
}

enum {
    UART_OWNER_PAUSE_TIMEOUT_MS = 1000u,
};

static bool wait_for_uart_pause_ack(bool expected) {
    TickType_t deadline = xTaskGetTickCount() +
                          pdMS_TO_TICKS(UART_OWNER_PAUSE_TIMEOUT_MS);
    for (;;) {
        if (ops_uart_owner_pause_is_acknowledged(&uart_owner_pause) == expected)
            return true;
        if (atomic_load_explicit(&uart_task_exited, memory_order_acquire))
            return !expected;
        if ((int32_t)(xTaskGetTickCount() - deadline) >= 0)
            return false;
        vTaskDelay(1u);
    }
}

static bool request_uart_owner_pause(void) {
    if (atomic_load_explicit(&uart_task_exited, memory_order_acquire) ||
        uart_drain_task_handle == NULL)
        return false;
    ops_uart_owner_pause_request(&uart_owner_pause);
    if (wait_for_uart_pause_ack(true))
        return true;

    /* A timeout must withdraw the request and wait for any late owner
       acknowledgement to clear before the caller can attempt another path. */
    ops_uart_owner_pause_cancel(&uart_owner_pause);
    (void)wait_for_uart_pause_ack(false);
    return false;
}

static bool release_uart_owner_pause(void) {
    ops_uart_owner_pause_cancel(&uart_owner_pause);
    return wait_for_uart_pause_ack(false);
}

static bool fail_uart_pause_handoff(const char *phase) {
    ESP_LOGE(TAG, "UART owner pause %s; stopping runtime", phase);
    atomic_store_explicit(&radar_runtime_active, false, memory_order_release);
    atomic_store_explicit(&uart_stop_requested, true, memory_order_release);
    ops_uart_owner_pause_cancel(&uart_owner_pause);
    report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
                         RADAR_CONTROLLER_FAILURE_SEQUENCE,
                         OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                             OPS_RUNTIME_GATE_RADAR,
                         true, true);
    return false;
}

static bool run_ota_after_ack(void) {
    /* BLE is stopped before the controller and arena owners are released.
       Wi-Fi is not initialized until both owners are gone, keeping the two
       peak memory modes mutually exclusive on the ESP32 without PSRAM. */
    if (controller == NULL || !radar_controller_is_quiesced(controller) ||
        !atomic_load_explicit(&uart_task_exited, memory_order_acquire)) {
        (void)persist_ota_record(OTA_POLICY_FAILED, OTA_POLICY_REASON_HEALTH_GATE);
        return false;
    }
    if (!launch_ble_wait_tx_drain(&ble, 5000u) || !launch_ble_stop(&ble)) {
        (void)persist_ota_record(OTA_POLICY_FAILED, OTA_POLICY_REASON_DOWNLOAD_FAILURE);
        esp_restart();
        return false;
    }
    if (controller_block != NULL) {
        heap_caps_free(controller_block);
        controller_block = NULL;
        controller_block_size = 0u;
    }
    if (controller_arena != NULL) {
        heap_caps_free(controller_arena);
        controller_arena = NULL;
        controller_arena_size = 0u;
    }
    controller = NULL;
    bool wifi_ready = ota_adapter_start_maintenance(&ota);
    bool ok = wifi_ready && ota_adapter_start(&ota, ota_url, OPS_FIRMWARE_VERSION,
                                              ota_version, ota_hash);
    const ota_policy_t *policy = ota_adapter_policy(&ota);
    if (policy != NULL)
        (void)persist_ota_record(policy->state, policy->reason);
    /* A failed download/verification must reboot into the still-selected
       image so normal boot restores radar + BLE and publishes the terminal
       diagnostic.  A verified image is selected only after its hash check. */
    esp_restart();
    return ok;
}


static bool raw_peer_current(void) {
    return raw_peer_valid && launch_ble_identity_is_current(&ble, raw_peer_identity, raw_peer_generation);
}

/* The held controller capture is released on the same main owner that will
   rearm. Never expose it to a callback or carry its pointer across release. */
static bool raw_pause_owner(void *context) { (void)context; return request_uart_owner_pause(); }
typedef struct { radar_controller_t *owner; uint64_t now_us; } raw_process_context_t;
static bool raw_process_capture_owned(void *context) {
    raw_process_context_t *value = context;
    return radar_controller_process_capture(value->owner, value->now_us);
}
static bool raw_release_capture(void *context) {
    radar_controller_t *owner = context;
    if (!radar_controller_release_raw_capture(owner)) return false;
    raw_rearm_pending = false;
    return true;
}
static bool raw_rearm_owner(void *context) {
    radar_controller_t *owner = context;
    radar_controller_transport_t transport = controller_transport();
    return radar_controller_rearm(owner, &transport, (uint64_t)esp_timer_get_time()) == RADAR_CONTROLLER_TRANSPORT_OK;
}
static bool raw_resume_owner(void *context) { (void)context; return release_uart_owner_pause(); }

static bool raw_finish_if_released(void) {
    if (!raw_rearm_pending || raw_service.hold.active || controller == NULL) return !raw_rearm_pending;
    radar_controller_set_raw_retention(controller, raw_service.hold.enabled);
    bool quiesce = radar_controller_quiesce_requested(controller) ||
        atomic_load_explicit(&controller_quiesce_request_pending, memory_order_acquire);
    if (quiesce) {
        if (!stop_radar_runtime()) return false;
        if (!raw_release_capture(controller)) return false;
        atomic_store_explicit(&controller_quiesce_request_pending, false, memory_order_release);
        if (radar_controller_state(controller) != RADAR_CONTROLLER_FAILED)
            return radar_controller_quiesce(controller, (uint64_t)esp_timer_get_time());
        return true;
    }
    if (!atomic_load_explicit(&radar_runtime_active, memory_order_acquire)) {
        if (!atomic_load_explicit(&uart_task_exited, memory_order_acquire)) return false;
        return raw_release_capture(controller);
    }
    const ops_raw_release_hooks_t hooks = {
        raw_pause_owner, raw_release_capture, raw_rearm_owner, raw_resume_owner
    };
    bool rearm = radar_controller_state(controller) == RADAR_CONTROLLER_READY;
    ops_raw_release_result_t result = ops_raw_release_safely(&hooks, controller, rearm);
    if (result == OPS_RAW_RELEASE_PAUSE_FAILED || result == OPS_RAW_RELEASE_RESUME_FAILED) {
        (void)fail_uart_pause_handoff("raw release UART pause handoff failed"); return false;
    }
    return result == OPS_RAW_RELEASE_COMPLETE;
}

static bool raw_abort_for_external_change(void) {
    (void)ops_raw_hold_set_enabled(&raw_service.hold, false);
    if (controller != NULL) radar_controller_set_raw_retention(controller, false);
    return raw_finish_if_released();
}

/* One mailbox request is outstanding. The indication reservation transfers
   an immutable packet into the existing connection FIFO before committing any
   release, so rearm cannot invalidate bytes still being encoded. */
static bool consume_raw_request(const ops_ble_message_view_t *message, uint64_t now_us) {
    ops_raw_request_t request;
    if (!ops_raw_service_parse_request(message, &request)) return true;
    /* A pending request remains in the mailbox during the result's bounded
       priority window; accepted indication bytes remain owned throughout. */
    if (launch_ble_result_priority_active(&ble)) return false;
    if (request.op == OPS_RAW_SET_MODE && request.enabled &&
        (!raw_peer_valid || raw_peer_generation != ble_request_generation ||
         memcmp(raw_peer_identity, ble_request_identity, sizeof(raw_peer_identity)) != 0)) {
        if (!raw_abort_for_external_change()) return false;
        uint64_t nonce = 0u; esp_fill_random(&nonce, sizeof(nonce));
        if (nonce == 0u) return false;
        ops_raw_service_init(&raw_service, nonce);
        memcpy(raw_peer_identity, ble_request_identity, sizeof(raw_peer_identity));
        raw_peer_generation = ble_request_generation; raw_peer_valid = true;
    }
    if (!launch_ble_indication_reserve(&ble, 3u)) return false;
    if (!ops_raw_service_prepare(&raw_service, &request, now_us, &raw_reply)) {
        (void)launch_ble_indication_cancel(&ble, 3u); return true;
    }
    size_t length = 0u;
    if (!ops_raw_service_encode_reply(&raw_reply, message->sequence, raw_reply_wire,
                                      sizeof(raw_reply_wire), &length)) {
        (void)launch_ble_indication_cancel(&ble, 3u); return true;
    }
    if (!launch_ble_publish_reserved(&ble, 3u, raw_reply_wire, length)) return false;
    if (raw_reply.status == OPS_RAW_OK) {
        const bool committed = ops_raw_service_commit(&raw_service, &request,
                                                       now_us);
        if (committed && request.op == OPS_RAW_SET_MODE && request.enabled)
            (void)launch_ble_request_raw_link_update(&ble,
                                                     ble_request_generation);
        if (request.op == OPS_RAW_SET_MODE || request.op == OPS_RAW_RELEASE)
            ESP_LOGI(TAG, "raw mode op=%u enabled=%u active=%u reply_accepted=1",
                     request.op, raw_service.hold.enabled, raw_service.hold.active);
        if (request.op == OPS_RAW_READ &&
            (request.offset % 4096u == 0u ||
             request.offset + raw_reply.chunk_length == raw_reply.total))
            ESP_LOGI(TAG, "raw transfer reply_accepted offset=%lu chunk=%u total=%lu client_receipt=unknown",
                     (unsigned long)request.offset, raw_reply.chunk_length,
                     (unsigned long)raw_reply.total);
        if (controller != NULL && request.op == OPS_RAW_SET_MODE)
            radar_controller_set_raw_retention(controller, request.enabled);
    }
    (void)raw_finish_if_released();
    return true;
}

static void consume_ble_request(void) {
    if (!atomic_load_explicit(&ble_request_pending, memory_order_acquire))
        return;
    if (!ble_request_identity_valid ||
        !launch_ble_identity_is_current(&ble, ble_request_identity,
                                        ble_request_generation)) {
        /* A request copied by a previous connection must never be interpreted
           after disconnect/reconnect, even if the mailbox notification raced
           with the identity clear. */
        ops_ble_mailbox_release(&ble_request_pending, &ble_request_busy,
                                ble_request_identity,
                                sizeof(ble_request_identity),
                                &ble_request_generation,
                                &ble_request_identity_valid);
        return;
    }
    ops_ble_message_view_t raw_message;
    if (ops_ble_decode(ble_request_storage, ble_request_length, &raw_message) == OPS_BLE_OK &&
        ops_ble_validate_schema(&raw_message) == OPS_BLE_OK) {
        if (raw_message.message_type == OPS_BLE_MSG_RAW_CAPTURE_REQUEST && ble_request_characteristic == 3u) {
            if (!consume_raw_request(&raw_message, (uint64_t)esp_timer_get_time())) return;
            ops_ble_mailbox_release(&ble_request_pending, &ble_request_busy, ble_request_identity,
                                    sizeof(ble_request_identity), &ble_request_generation, &ble_request_identity_valid);
            return;
        }
        if (raw_service.hold.active && raw_message.message_type != OPS_BLE_MSG_CONFIG_GET &&
            !raw_abort_for_external_change()) return;
        if (raw_rearm_pending && !raw_service.hold.active && !raw_finish_if_released()) return;
    }
    if (!ops_app_runtime_handle_message(
            &app_runtime, ble_request_storage, ble_request_length,
            ble_request_characteristic,
            ble_request_identity_valid ? ble_request_identity : NULL,
            (uint64_t)esp_timer_get_time(), &app_runtime_hooks, NULL))
        return;
    ops_ble_mailbox_release(&ble_request_pending, &ble_request_busy,
                            ble_request_identity,
                            sizeof(ble_request_identity),
                            &ble_request_generation,
                            &ble_request_identity_valid);
}

static void uart_drain_task(void *context) {
    radar_controller_t *owner = context;
    bool capture_transition_logged = false;
    uart_drain_task_handle = xTaskGetCurrentTaskHandle();
    if (launch_uart_esp_configure(&uart_backend,
                                  OPS_UART_PORT_NUMBER,
                                  GPIO_NUM_NC,
                                  OPS_UART_WAKE_GPIO,
                                  &uart_events) != ESP_OK) {
        log_runtime_memory("uart-task-setup-fail");
        ESP_LOGE(TAG, "UART setup failed");
        report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
                             RADAR_CONTROLLER_FAILURE_SEQUENCE,
                             OPS_RUNTIME_GATE_UART | OPS_RUNTIME_GATE_RADAR,
                             true, true);
        launch_uart_esp_stop(&uart, &uart_backend);
        atomic_store_explicit(&uart_boot_complete, true, memory_order_release);
        atomic_store_explicit(&uart_task_exited, true, memory_order_release);
        vTaskDelete(NULL);
        return;
    }
    log_runtime_memory("uart-task-ready");
    radar_controller_transport_t transport = {
        .recover = controller_transport_recover,
        .write = controller_transport_write,
        .trace_write = controller_transport_trace_write,
        .wait_until = controller_transport_wait,
        .now_us = controller_transport_now_us,
        .flush_rx = controller_transport_flush_rx,
        .flush_rx_commit = controller_transport_flush_rx_commit,
        .flush_rx_abort = controller_transport_flush_rx_abort,
#if defined(CONFIG_OPS_BENCH_RADAR_READBACK) && CONFIG_OPS_BENCH_RADAR_READBACK
        .bench_drain_tail = controller_transport_bench_drain,
        .bench_query = controller_transport_bench_query,
        .bench_poll_events = controller_transport_bench_poll,
        .bench_trace_write = controller_transport_bench_trace_write,
        .bench_trace_config = controller_transport_bench_trace_config,
#endif
        .context = &uart,
    };
    bool bind_ok = launch_uart_esp_bind(&uart, &uart_backend, LAUNCH_UART_BAUD_2M,
                                        controller_uart_parser, owner) == LAUNCH_UART_INIT_OK;
    radar_controller_transport_status_t startup_status = bind_ok
        ? (owner->capture_quiesced
               ? radar_controller_resume(owner, &transport,
                                         (uint64_t)esp_timer_get_time())
#if defined(CONFIG_OPS_BENCH_RADAR_READBACK) && CONFIG_OPS_BENCH_RADAR_READBACK
               : radar_controller_bench_boot(owner, &transport,
                                             (uint64_t)esp_timer_get_time())
#else
               : radar_controller_boot(owner, &transport,
                                       (uint64_t)esp_timer_get_time())
#endif
          )
        : RADAR_CONTROLLER_TRANSPORT_ARGUMENT;
    if (!bind_ok || startup_status != RADAR_CONTROLLER_TRANSPORT_OK) {
        ESP_LOGE(TAG, "XMC recovery/arm sequence failed");
        report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
                             RADAR_CONTROLLER_FAILURE_SEQUENCE,
                             OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                                 OPS_RUNTIME_GATE_RADAR,
                             true, true);
        launch_uart_esp_stop(&uart, &uart_backend);
        atomic_store_explicit(&uart_boot_complete, true, memory_order_release);
        atomic_store_explicit(&uart_task_exited, true, memory_order_release);
        vTaskDelete(NULL);
        return;
    }
    atomic_store_explicit(&uart_boot_success, true, memory_order_release);
    atomic_store_explicit(&uart_boot_complete, true, memory_order_release);
    uint64_t boot_now = (uint64_t)esp_timer_get_time();
    ota_health_gate(OTA_POLICY_HEALTH_CONFIG_MIGRATED, true, boot_now);
    ota_health_gate(OTA_POLICY_HEALTH_CONTROLLER_INIT, true, boot_now);
    ota_health_gate(OTA_POLICY_HEALTH_UART_RECOVERED, true, boot_now);
    ota_health_gate(OTA_POLICY_HEALTH_RADAR_READY, true, boot_now);
    for (;;) {
        if (!atomic_load_explicit(&radar_runtime_active, memory_order_acquire) ||
            atomic_load_explicit(&uart_stop_requested, memory_order_acquire))
            break;
        /* Main-task rearm/recovery owns the transport only after this
         * acknowledgement.  The owner has completed the preceding bounded
         * drain/controller turn, so no queue event, read, parser feed, or
         * controller poll can overlap the guarded writes. */
        if (ops_uart_owner_pause_checkpoint(
                &uart_owner_pause,
                atomic_load_explicit(&radar_runtime_active, memory_order_acquire),
                atomic_load_explicit(&uart_stop_requested, memory_order_acquire))) {
            while (ops_uart_owner_pause_is_requested(&uart_owner_pause) &&
                   atomic_load_explicit(&radar_runtime_active,
                                        memory_order_acquire) &&
                   !atomic_load_explicit(&uart_stop_requested,
                                         memory_order_acquire))
                vTaskDelay(1u);
            ops_uart_owner_pause_release_ack(&uart_owner_pause);
            if (!atomic_load_explicit(&radar_runtime_active,
                                      memory_order_acquire) ||
                atomic_load_explicit(&uart_stop_requested,
                                     memory_order_acquire))
                break;
            continue;
        }
        uart_event_t event;
        if (xQueueReceive(uart_events, &event, pdMS_TO_TICKS(10)) == pdTRUE)
            launch_uart_esp_handle_event(&uart, &event);
        /* The normal reader is the sole bounded drain for this task turn.
         * A DATA event is only a hint; the reader also catches bytes left in
         * the adapter ring after a diagnostic consumed that hint.  Once a
         * read/fault failure is latched, stop before another byte can reach
         * the parser or controller. */
        launch_uart_status_t drain_status = launch_uart_drain_available(&uart);
        if (uart.failure != LAUNCH_UART_FAILURE_NONE ||
            drain_status == LAUNCH_UART_FAILED) {
            ESP_LOGE(TAG,
                     "UART receive drain failed; stopping runtime before later bytes");
            atomic_store_explicit(&radar_runtime_active, false,
                                  memory_order_release);
            atomic_store_explicit(&uart_stop_requested, true,
                                  memory_order_release);
            report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
                                 RADAR_CONTROLLER_FAILURE_SEQUENCE,
                                 OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                                     OPS_RUNTIME_GATE_RADAR,
                                 true, true);
            break;
        }
        if (drain_status == LAUNCH_UART_BUSY)
            continue;
        (void)radar_controller_poll(owner, (uint64_t)esp_timer_get_time());
        if (radar_controller_state(owner) == RADAR_CONTROLLER_PROCESSING &&
            atomic_exchange_explicit(&controller_quiesce_request_pending, false,
                                     memory_order_acq_rel))
            (void)radar_controller_request_quiesce(owner);
        radar_controller_state_t state = radar_controller_state(owner);
        if (state == RADAR_CONTROLLER_RECEIVING) {
            capture_transition_logged = false;
        } else if (!capture_transition_logged) {
            const bool capture_failed = state != RADAR_CONTROLLER_PROCESSING;
            log_capture_snapshot(capture_failed ? "failed" : "complete", owner);
            if (state == RADAR_CONTROLLER_FAILED)
                log_runtime_memory("capture-failure");
            capture_transition_logged = true;
        }
    }
    ops_uart_owner_pause_release_ack(&uart_owner_pause);
    launch_uart_esp_stop(&uart, &uart_backend);
    atomic_store_explicit(&uart_task_exited, true, memory_order_release);
    uart_drain_task_handle = NULL;
    vTaskDelete(NULL);
}

static void startup_runtime_quarantine(void) {
    atomic_store_explicit(&radar_runtime_active, false, memory_order_release);
    atomic_store_explicit(&uart_stop_requested, true, memory_order_release);
    ESP_LOGE(TAG, "UART owner still pending; main runtime quarantined");
    for (;;) {
        (void)launch_ble_indication_pump(&ble);
        if (atomic_load_explicit(&uart_task_exited, memory_order_acquire)) {
            uart_drain_task_handle = NULL;
            return;
        }
        vTaskDelay(pdMS_TO_TICKS(10));
    }
}

static void main_runtime_loop(void) {
    radar_controller_t *owner = controller;
    uint64_t last_service_us = 0u;
    uint64_t max_service_gap_us = 0u;
    log_runtime_memory("main-runtime-start");
    for (;;) {
        (void)launch_ble_indication_pump(&ble);
        if (raw_peer_valid && !raw_peer_current()) {
            (void)raw_abort_for_external_change(); raw_peer_valid = false;
        }
        if (ops_raw_hold_expire(&raw_service.hold, (uint64_t)esp_timer_get_time())) {
            radar_controller_set_raw_retention(owner, false); (void)raw_finish_if_released();
        }
        if (raw_rearm_pending &&
            (radar_controller_state(owner) == RADAR_CONTROLLER_FAILED ||
             !atomic_load_explicit(&radar_runtime_active, memory_order_acquire))) {
            (void)raw_abort_for_external_change();
        }
        if (raw_rearm_pending && !raw_service.hold.active) (void)raw_finish_if_released();
        maybe_complete_gatt_schema_migration(
            (uint64_t)esp_timer_get_time());
        (void)ops_app_runtime_poll(&app_runtime, (uint64_t)esp_timer_get_time(),
                                   &app_runtime_hooks, NULL);
        consume_ble_request();
        uint64_t now_us = (uint64_t)esp_timer_get_time();
        uint64_t service_gap_us = last_service_us == 0u || now_us < last_service_us
                                      ? 0u : now_us - last_service_us;
        if (service_gap_us > max_service_gap_us)
            max_service_gap_us = service_gap_us;
        last_service_us = now_us;
        ota_health_gate(OTA_POLICY_HEALTH_WATCHDOG_HEALTHY, true, now_us);
        ota_health_gate(OTA_POLICY_HEALTH_NO_FATAL,
                        radar_controller_state(owner) != RADAR_CONTROLLER_FAILED,
                        now_us);
        if (ota_boot_health_pending) {
            if (!ota_adapter_tick(&ota, now_us)) {
                const ota_policy_t *policy = ota_adapter_policy(&ota);
                if (policy != NULL)
                    (void)persist_ota_record(policy->state, policy->reason);
                ota_boot_health_pending = false;
            }
            if (ota_adapter_health_supervision_complete(&ota))
                ota_boot_health_pending = false;
        }
        static radar_controller_transport_t transport;
        transport = controller_transport();
        if (radar_controller_state(owner) == RADAR_CONTROLLER_PROCESSING &&
            service_processing_status(now_us)) {
            ESP_LOGI(TAG, "runtime[service] gap_us=%llu max_gap_us=%llu",
                     (unsigned long long)service_gap_us,
                     (unsigned long long)max_service_gap_us);
            /* The UART task polls parser/controller state even after capture
               completion. Own it before processing can reset the parser. */
            static raw_process_context_t processing;
            processing.owner = owner; processing.now_us = now_us;
            ops_raw_process_result_t process_result = ops_raw_process_owned(raw_pause_owner, raw_process_capture_owned, &processing);
            if (process_result == OPS_RAW_PROCESS_PAUSE_FAILED) {
                (void)fail_uart_pause_handoff("processing request timed out");
                continue;
            }
            uint64_t processing_start_us = now_us;
            bool processed = process_result == OPS_RAW_PROCESS_COMPLETE;
            uint64_t processing_end_us = (uint64_t)esp_timer_get_time();
            /* The processing projection includes the fixed-memory capture
               summary.  Keep this caller-owned cache in static storage so
               the main task frame does not retain its 152-byte projection
               while the controller runs the heavy algorithms.  This loop is
               the sole consumer of the cache. */
            static radar_controller_processing_diagnostic_t processing_diagnostic;
            if (radar_controller_processing_diagnostic_read(owner,
                                                             &processing_diagnostic)) {
                ESP_LOGI(TAG,
                         "processing[end] capture=%u total_us=%llu candidates=%u "
                         "spin_window=%u spin_bins=%u spin_status=%u spin_reason=%u",
                         (unsigned)processing_diagnostic.sequence,
                         (unsigned long long)(processing_end_us >= processing_start_us
                                                  ? processing_end_us - processing_start_us
                                                  : 0u),
                         (unsigned)processing_diagnostic.candidate_count,
                         (unsigned)processing_diagnostic.spin_window_samples,
                         (unsigned)processing_diagnostic.spin_valid_bin_count,
                         (unsigned)processing_diagnostic.spin_status,
                         (unsigned)processing_diagnostic.spin_rejection_reason);
                ESP_LOGI(TAG,
                         "processing[trigger] capture=%u velocity_detected_valid=%u "
                         "velocity_detected=%.3f offset_us=%u",
                         (unsigned)processing_diagnostic.sequence,
                         (unsigned)processing_diagnostic.trigger_velocity_detected_valid,
                         processing_diagnostic.trigger_velocity_detected_valid
                             ? processing_diagnostic.trigger_velocity_detected : 0.0,
                         (unsigned)processing_diagnostic.trigger_offset_us);
                log_capture_processing_diagnostic(&processing_diagnostic);
            }
                log_runtime_memory("processing-end");
            if (processed) {
                uint64_t result_now_us = (uint64_t)esp_timer_get_time();
                publish_shot_result();
                bool quiesce_requested =
                    radar_controller_quiesce_requested(owner) ||
                    atomic_load_explicit(&controller_quiesce_request_pending,
                                         memory_order_acquire);
                if (owner->raw_capture_retained) {
                    raw_rearm_pending = true;
                    if (!quiesce_requested && raw_service.hold.enabled && raw_peer_current()) {
                        /* Sole main-loop owner; keep the compact metadata out
                           of the constrained main task stack frame. */
                        static ops_raw_capture_metadata_t metadata;
                        if (!radar_controller_raw_metadata_read(owner, &metadata) ||
                            !ops_raw_service_begin(&raw_service, &owner->capture, &metadata, result_now_us)) {
                            (void)ops_raw_hold_set_enabled(&raw_service.hold, false);
                            radar_controller_set_raw_retention(owner, false);
                        }
                    } else {
                        (void)ops_raw_hold_set_enabled(&raw_service.hold, false);
                        radar_controller_set_raw_retention(owner, false);
                    }
                }
                if (quiesce_requested) {
                    (void)ops_raw_hold_set_enabled(&raw_service.hold, false);
                    radar_controller_set_raw_retention(owner, false);
                    bool stopped = stop_radar_runtime();
                    bool released = !raw_rearm_pending || (stopped && raw_release_capture(owner));
                    atomic_store_explicit(&controller_quiesce_request_pending, false, memory_order_release);
                    bool quiesced = stopped && released && radar_controller_quiesce(owner, result_now_us);
                    log_capture_snapshot(quiesced ? "config-quiesce" : "config-quiesce-failed", owner);
                } else {
                    bool released = true;
                    if (raw_rearm_pending && !raw_service.hold.active)
                        released = raw_release_capture(owner);
                    if (released && !raw_rearm_pending) {
                        log_capture_snapshot("rearm-start", owner);
                        radar_controller_transport_status_t rearm_status =
                            radar_controller_rearm(owner, &transport, result_now_us);
                        log_capture_snapshot(
                            rearm_status == RADAR_CONTROLLER_TRANSPORT_OK
                                ? "rearm-success"
                                : "rearm-failed",
                            owner);
                    }
                    if (!released || !release_uart_owner_pause())
                        (void)fail_uart_pause_handoff("processing release failed");
                }
            } else {
                if (raw_service.hold.enabled) {
                    (void)ops_raw_hold_set_enabled(&raw_service.hold, false);
                    raw_service.hold.state = OPS_RAW_HOLD_ABORTED; /* terminal processing: no raw capture retained */
                    radar_controller_set_raw_retention(owner, false);
                }
                if (!release_uart_owner_pause()) (void)fail_uart_pause_handoff("processing failure release timed out");
            }
        }
        /* Every failure boundary is published from the owner loop.  A
           Processing transfer is the sole state that is gated above. */
        if (radar_controller_state(owner) != RADAR_CONTROLLER_PROCESSING && !raw_rearm_pending &&
            !ops_capture_lifecycle_pending(&processing_status_lifecycle))
            (void)publish_status((uint64_t)esp_timer_get_time());
        (void)ops_app_runtime_supervisor_pump(
            &app_supervisor, &app_supervisor_hooks, NULL);
        vTaskDelay(pdMS_TO_TICKS(10));
    }
}

static __attribute__((noinline)) void log_capture_processing_diagnostic(
    const radar_controller_processing_diagnostic_t *processing_diagnostic) {
    const ops_capture_diagnostic_t *capture_diagnostic =
        &processing_diagnostic->capture_diagnostic;
    ESP_LOGI(TAG,
             "processing[iq-observed] capture=%u overall=%u "
             "i_validity=%u i_count=%u min=%u max=%u zero=%u "
             "rail4095=%u outside12=%u "
             "i_band0_8=%u/%u i_band0_16=%u/%u "
             "i_band4087_4095=%u/%u i_band4079_4095=%u/%u "
             "i_min_pop=%u/%u i_max_pop=%u/%u "
             "q_validity=%u q_count=%u min=%u max=%u zero=%u "
             "rail4095=%u outside12=%u "
             "q_band0_8=%u/%u q_band0_16=%u/%u "
             "q_band4087_4095=%u/%u q_band4079_4095=%u/%u "
             "q_min_pop=%u/%u q_max_pop=%u/%u",
             (unsigned)processing_diagnostic->sequence,
             (unsigned)capture_diagnostic->validity,
             (unsigned)capture_diagnostic->i.validity,
             (unsigned)capture_diagnostic->i.observed_count,
             (unsigned)capture_diagnostic->i.minimum,
             (unsigned)capture_diagnostic->i.maximum,
             (unsigned)capture_diagnostic->i.exact_zero_count,
             (unsigned)capture_diagnostic->i.exact_4095_count,
             (unsigned)capture_diagnostic->i.outside_nominal_12bit_count,
             (unsigned)capture_diagnostic->i.low_band_0_8_count,
             (unsigned)capture_diagnostic->i.longest_low_band_0_8_run,
             (unsigned)capture_diagnostic->i.low_band_0_16_count,
             (unsigned)capture_diagnostic->i.longest_low_band_0_16_run,
             (unsigned)capture_diagnostic->i.high_band_4087_4095_count,
             (unsigned)capture_diagnostic->i.longest_high_band_4087_4095_run,
             (unsigned)capture_diagnostic->i.high_band_4079_4095_count,
             (unsigned)capture_diagnostic->i.longest_high_band_4079_4095_run,
             (unsigned)capture_diagnostic->i.minimum_observation_count,
             (unsigned)capture_diagnostic->i.longest_minimum_run,
             (unsigned)capture_diagnostic->i.maximum_observation_count,
             (unsigned)capture_diagnostic->i.longest_maximum_run,
             (unsigned)capture_diagnostic->q.validity,
             (unsigned)capture_diagnostic->q.observed_count,
             (unsigned)capture_diagnostic->q.minimum,
             (unsigned)capture_diagnostic->q.maximum,
             (unsigned)capture_diagnostic->q.exact_zero_count,
             (unsigned)capture_diagnostic->q.exact_4095_count,
             (unsigned)capture_diagnostic->q.outside_nominal_12bit_count,
             (unsigned)capture_diagnostic->q.low_band_0_8_count,
             (unsigned)capture_diagnostic->q.longest_low_band_0_8_run,
             (unsigned)capture_diagnostic->q.low_band_0_16_count,
             (unsigned)capture_diagnostic->q.longest_low_band_0_16_run,
             (unsigned)capture_diagnostic->q.high_band_4087_4095_count,
             (unsigned)capture_diagnostic->q.longest_high_band_4087_4095_run,
             (unsigned)capture_diagnostic->q.high_band_4079_4095_count,
             (unsigned)capture_diagnostic->q.longest_high_band_4079_4095_run,
             (unsigned)capture_diagnostic->q.minimum_observation_count,
             (unsigned)capture_diagnostic->q.longest_minimum_run,
             (unsigned)capture_diagnostic->q.maximum_observation_count,
             (unsigned)capture_diagnostic->q.longest_maximum_run);
    ESP_LOGI(TAG,
             "processing[sz-observed] capture=%u validity=%u records=%u "
             "positive=%u negative=%u zero=%u "
             "strongest_positive_valid=%u speed=%.3f magnitude=%.3f "
             "strongest_negative_valid=%u speed=%.3f magnitude=%.3f",
             (unsigned)processing_diagnostic->sequence,
             (unsigned)capture_diagnostic->sz.validity,
             (unsigned)capture_diagnostic->sz.record_count,
             (unsigned)capture_diagnostic->sz.positive_speed_count,
             (unsigned)capture_diagnostic->sz.negative_speed_count,
             (unsigned)capture_diagnostic->sz.zero_speed_count,
             (unsigned)capture_diagnostic->sz.strongest_positive_valid,
             (double)capture_diagnostic->sz.strongest_positive_speed,
             (double)capture_diagnostic->sz.strongest_positive_magnitude,
             (unsigned)capture_diagnostic->sz.strongest_negative_valid,
             (double)capture_diagnostic->sz.strongest_negative_speed,
             (double)capture_diagnostic->sz.strongest_negative_magnitude);
    ESP_LOGI(TAG,
             "processing[near-trigger] capture=%u valid=%u records=%u "
             "scanned=%u omitted=%u first_offset_us=%u last_offset_us=%u "
             "positive=%u negative=%u zero=%u "
             "strongest_positive_valid=%u speed=%.3f magnitude=%.3f "
             "strongest_negative_valid=%u speed=%.3f magnitude=%.3f",
             (unsigned)processing_diagnostic->sequence,
             (unsigned)capture_diagnostic->timing.near_trigger_valid,
             (unsigned)capture_diagnostic->timing.near_trigger_record_count,
             (unsigned)capture_diagnostic->timing.near_trigger_records_scanned,
             (unsigned)capture_diagnostic->timing.near_trigger_records_omitted,
             (unsigned)capture_diagnostic->timing.near_trigger_first_offset_us,
             (unsigned)capture_diagnostic->timing.near_trigger_last_offset_us,
             (unsigned)capture_diagnostic->timing.near_trigger_positive_speed_count,
             (unsigned)capture_diagnostic->timing.near_trigger_negative_speed_count,
             (unsigned)capture_diagnostic->timing.near_trigger_zero_speed_count,
             (unsigned)capture_diagnostic->timing.near_trigger_strongest_positive_valid,
             (double)capture_diagnostic->timing.near_trigger_strongest_positive_speed,
             (double)capture_diagnostic->timing.near_trigger_strongest_positive_magnitude,
             (unsigned)capture_diagnostic->timing.near_trigger_strongest_negative_valid,
             (double)capture_diagnostic->timing.near_trigger_strongest_negative_speed,
             (double)capture_diagnostic->timing.near_trigger_strongest_negative_magnitude);
    const ops_algorithm_timing_t *timing =
        &processing_diagnostic->algorithm_timing;
    /* The validity mask is authoritative: fields without a bit are unknown,
       not measured zero.  This line mirrors the compact ShotResult extension
       and keeps stage visibility available when serial trace output is lost. */
    ESP_LOGI(TAG,
             "processing[timing] capture=%u version=%u mask=0x%02x "
             "iq_coeff_us=%u iq_fft_us=%u iq_peakscan_us=%u iq_total_us=%u "
             "sz_total_us=%u spin_total_us=%u overall_us=%u acquisition_us=%u",
             (unsigned)timing->capture_id,
             (unsigned)timing->version,
             (unsigned)timing->valid_mask,
             (unsigned)timing->iq_coefficients_us,
             (unsigned)timing->iq_fft_us,
             (unsigned)timing->iq_peakscan_us,
             (unsigned)timing->iq_total_us,
             (unsigned)timing->sz_total_us,
             (unsigned)timing->spin_total_us,
             (unsigned)timing->overall_us,
             (unsigned)timing->acquisition_us);
}

static void app_main_supervisor_loop(void) {
    for (;;) {
        (void)ops_app_runtime_supervisor_pump(
            &app_supervisor, &app_supervisor_hooks, NULL);
        vTaskDelay(pdMS_TO_TICKS(10));
    }
}

static esp_err_t app_open_config_nvs(esp_err_t nvs_status) {
    esp_err_t nvs_open_status = nvs_status;
    if (nvs_status == ESP_OK)
        nvs_open_status = nvs_open(LAUNCH_CONFIG_NAMESPACE, NVS_READWRITE,
                                   &config_nvs);
    ESP_LOGI(TAG, "nvs-config open=%s handle=%u",
             esp_err_to_name(nvs_open_status), (unsigned)config_nvs);
    if (nvs_open_status == ESP_OK)
        (void)nvs_get_u32(config_nvs, GATT_SCHEMA_PERSIST_KEY,
                          &gatt_schema_stored_version);
    return nvs_open_status;
}

static void app_initialize_controller_from_nvs(
    radar_controller_t *owner, radar_controller_arena_t *arena,
    esp_err_t nvs_open_status) {
    uint8_t config_blob[LAUNCH_CONFIG_BLOB_MAX_SIZE];
    size_t config_blob_size = sizeof(config_blob);
    bool have_config_blob = false;
    bool have_legacy_baud = false;
    uint32_t legacy_baud = 0u;
    if (nvs_open_status == ESP_OK) {
        have_config_blob = nvs_get_blob(config_nvs, LAUNCH_CONFIG_BLOB_KEY,
                                        config_blob, &config_blob_size) == ESP_OK;
        have_legacy_baud = nvs_get_u32(config_nvs, LAUNCH_CONFIG_LEGACY_BAUD_KEY,
                                       &legacy_baud) == ESP_OK;
    }
    radar_controller_init_with_arena(
        owner, have_config_blob ? config_blob : NULL,
        have_config_blob ? config_blob_size : 0u,
        have_legacy_baud, legacy_baud, arena);
}

void app_main(void) {
    main_task_handle = xTaskGetCurrentTaskHandle();
    ESP_LOGI(TAG, "processor=%s", OPS_ACTIVE_PROCESSOR_PROVENANCE);
    const ops_nvs_bootstrap_result_t nvs_bootstrap = ops_nvs_bootstrap(
        nvs_flash_init, nvs_flash_erase, ESP_OK,
        ESP_ERR_NVS_NO_FREE_PAGES, ESP_ERR_NVS_NEW_VERSION_FOUND);
    const esp_err_t nvs_status = (esp_err_t)nvs_bootstrap.final_status;
    ESP_LOGI(TAG,
             "nvs-bootstrap initial=%s recovery=%u erase=%s final=%s",
             esp_err_to_name((esp_err_t)nvs_bootstrap.initial_status),
             nvs_bootstrap.recovery_attempted ? 1u : 0u,
             esp_err_to_name((esp_err_t)nvs_bootstrap.erase_status),
             esp_err_to_name(nvs_status));
    if (nvs_status != ESP_OK)
        ESP_LOGW(TAG, "NVS unavailable (%s); using validated defaults", esp_err_to_name(nvs_status));
    const esp_err_t nvs_open_status = app_open_config_nvs(nvs_status);
    load_ota_record();
    (void)load_startup_diagnostic();
    /* Establish the pending-image health supervisor before allocating or
       scheduling any runtime it is responsible for. */
    ota_adapter_ops_t ota_ops = ota_adapter_esp_ops();
    ota_ops.persist_terminal = persist_ota_terminal;
    ota_adapter_init(&ota, &ota_ops);
    ota_boot_health_pending = ota_adapter_begin_boot_health(
        &ota, ota_adapter_esp_pending_verify(), (uint64_t)esp_timer_get_time());
    ops_app_runtime_init(&app_runtime);
    ops_app_runtime_supervisor_init(&app_supervisor, ota_boot_health_pending);
    bool startup_failure_pending = ops_startup_diagnostic_pending(&startup_diagnostic);
    if (startup_failure_pending)
        (void)ops_app_runtime_note_startup_diagnostic(
            &app_runtime, startup_diagnostic.reason,
            startup_diagnostic.generation);
    /* The ESP32's largest initial internal heap is 0x1bcb0 bytes.  The
       binary64 arena is intentionally allocated first so that it occupies
       that region; the smaller controller then fits the remaining heap. */
    log_runtime_memory("main-pre-owners");
    controller_arena_size = sizeof(radar_controller_arena_t);
    controller_arena = heap_caps_malloc(controller_arena_size,
                                         MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    if (controller_arena == NULL) {
        log_runtime_memory("main-arena-alloc-fail");
        controller_arena_size = 0u;
        report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_CONTROLLER_ARENA,
                             RADAR_CONTROLLER_FAILURE_MEMORY,
                             OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                                 OPS_RUNTIME_GATE_RADAR,
                             false, false);
        ESP_LOGE(TAG, "controller startup failure: %u (internal arena allocation)",
                 (unsigned)RADAR_CONTROLLER_FAILURE_MEMORY);
        app_main_supervisor_loop();
        return;
    }
    controller_block_size = sizeof(radar_controller_t);
    controller_block = heap_caps_malloc(controller_block_size,
                                        MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    if (controller_block == NULL) {
        log_runtime_memory("main-controller-alloc-fail");
        controller_block_size = 0u;
        heap_caps_free(controller_arena);
        controller_arena = NULL;
        controller_arena_size = 0u;
        report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_CONTROLLER_ARENA,
                             RADAR_CONTROLLER_FAILURE_MEMORY,
                             OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                                 OPS_RUNTIME_GATE_RADAR,
                             false, false);
        ESP_LOGE(TAG, "controller startup failure: %u (internal controller allocation)",
                 (unsigned)RADAR_CONTROLLER_FAILURE_MEMORY);
        app_main_supervisor_loop();
        return;
    }
    controller = (radar_controller_t *)controller_block;
    app_initialize_controller_from_nvs(controller, controller_arena,
                                        nvs_open_status);
    radar_controller_set_algorithm_trace(
        controller,
        &(const ops_algorithm_trace_t){
            .clock = algorithm_trace_clock,
            .observe = algorithm_trace_observer,
            .service = algorithm_cooperative_service,
            .context = NULL,
            .capture_id = 0u,
        });
    radar_controller_set_speed_preview_observer(
        controller, publish_speed_preview_observer, NULL);
    if (startup_failure_pending)
        radar_controller_record_failure(
            controller, startup_failure_for_reason(startup_diagnostic.reason),
            (uint64_t)esp_timer_get_time());
    if (config_nvs != 0)
        radar_controller_set_config_persist(controller, persist_config,
                                            (void *)config_nvs);
    log_runtime_memory("main-controller-ready");
    if (initialize_device_info_identity())
        load_device_name();
    launch_ble_init(&ble, queue_ble_request, controller);
    if (device_name_length != 0u)
        (void)launch_ble_set_device_name(&ble, device_name_storage, device_name_length);
    ops_capture_lifecycle_init(&processing_status_lifecycle);
    /* Seed the protected status cache before NimBLE starts advertising.  The
       explicit Preparing wire state prevents a first read from being
       mistaken for an armable READY radar while the UART owner boots. */
    preboot_status_pending = true;
    if (!publish_status((uint64_t)esp_timer_get_time()))
        ESP_LOGW(TAG, "status preadvertising seed unavailable");
    bool ble_started = launch_ble_start(&ble);
    if (!ble_started)
        ESP_LOGE(TAG, "BLE service setup failed");
    if (!ble_started) {
        log_runtime_memory("main-ble-start-fail");
        report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_BLE_START,
                             RADAR_CONTROLLER_FAILURE_SEQUENCE,
                             OPS_RUNTIME_GATE_BLE, false, false);
        heap_caps_free(controller_block);
        controller_block = NULL;
        controller_block_size = 0u;
        heap_caps_free(controller_arena);
        controller_arena = NULL;
        controller_arena_size = 0u;
        controller = NULL;
        ESP_LOGE(TAG, "BLE unavailable; persisted not-ready startup diagnostic");
        app_main_supervisor_loop();
        return;
    }
    if (ble_started) {
        migrate_gatt_schema();
        publish_device_info();
        /* Make a persisted OTA terminal result visible immediately after
           normal boot; the app can still issue a later GetLatest/read. */
        publish_ota_status(0u);
        ota_health_gate(OTA_POLICY_HEALTH_BLE_HEALTHY, true,
                        (uint64_t)esp_timer_get_time());
        if (startup_failure_pending)
            report_runtime_fatal(
                startup_diagnostic.reason,
                startup_failure_for_reason(startup_diagnostic.reason),
                OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                    OPS_RUNTIME_GATE_RADAR,
                true, true);
        log_runtime_memory("main-ble-ready");
    }
    vTaskPrioritySet(main_task_handle, 10u);
    ops_startup_ownership_state_t startup_state = startup_failure_pending
        ? OPS_STARTUP_OWNERSHIP_FAILED_RELEASED
        : start_radar_runtime();
    preboot_status_pending = false;
    /* The preboot override used the same controller generation; force the
       first post-boot packet so clients cannot retain Preparing forever. */
    last_status_generation = UINT32_MAX;
    bool radar_started = startup_state == OPS_STARTUP_OWNERSHIP_READY;
    if (!radar_started) {
        if (!startup_failure_pending) {
            report_runtime_fatal(OPS_STARTUP_DIAGNOSTIC_UART_RUNTIME,
                                 RADAR_CONTROLLER_FAILURE_SEQUENCE,
                                 OPS_RUNTIME_GATE_CONTROLLER | OPS_RUNTIME_GATE_UART |
                                     OPS_RUNTIME_GATE_RADAR,
                                 true, true);
        }
        ESP_LOGE(TAG, "OPSLaunch controller startup failed; readiness gates remain false");
    } else {
        ESP_LOGI(TAG, "OPSLaunch standalone controller ready: 230400 baud, local runtime only");
        publish_device_info();
    }
    if (startup_state == OPS_STARTUP_OWNERSHIP_FAILED_PENDING)
        startup_runtime_quarantine();
    if (ble_started) {
        publish_status((uint64_t)esp_timer_get_time());
        log_runtime_memory("main-post-status");
    }
    main_runtime_loop();
}
