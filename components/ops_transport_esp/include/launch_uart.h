/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef LAUNCH_UART_H
#define LAUNCH_UART_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdatomic.h>

#ifdef ESP_PLATFORM
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#else
#include <pthread.h>
#endif

#include "ops_transport.h"

#define LAUNCH_UART_RX_RING_SIZE OPS_UART_RX_RING_SIZE
#define LAUNCH_UART_EVENT_QUEUE_LENGTH OPS_UART_EVENT_QUEUE_LENGTH
#define LAUNCH_UART_DRAIN_TASK_PRIORITY OPS_UART_DRAIN_TASK_PRIORITY
#define LAUNCH_UART_ATTEMPT_TIMEOUT_MS OPS_UART_ATTEMPT_TIMEOUT_MS
#define LAUNCH_UART_SETTLE_MS OPS_UART_2M_SETTLE_MS
#define LAUNCH_UART_RESET_LOW_MS OPS_UART_RESET_LOW_MS
#define LAUNCH_UART_GENTLE_RESET_WAIT_MS OPS_UART_GENTLE_RESET_WAIT_MS

#define LAUNCH_UART_BAUD_2M OPS_UART_BAUD_2M
#define LAUNCH_UART_BAUD_230400 OPS_UART_BAUD_230400
#define LAUNCH_UART_BAUD_19200 OPS_UART_BAUD_19200
#define LAUNCH_UART_BAUD_115200 OPS_UART_BAUD_115200
#define LAUNCH_UART_BAUD_57600 OPS_UART_BAUD_57600
#define LAUNCH_UART_BAUD_9600 OPS_UART_BAUD_9600
#define LAUNCH_UART_BAUD_460800 OPS_UART_BAUD_460800
#define LAUNCH_UART_BAUD_4800 OPS_UART_BAUD_4800
#define LAUNCH_UART_RUNTIME_BAUD LAUNCH_UART_BAUD_230400

#define LAUNCH_UART_MAX_BAUD_CANDIDATES 8u
#define LAUNCH_UART_MAX_TOTAL_PROBES 16u
#define LAUNCH_UART_PROBE_BUFFER_SIZE 256u
#define LAUNCH_UART_MAX_PROBE_READS 64u
#define LAUNCH_UART_PROBE_MAX_EVENT_POLLS 16u
/* XMC replies are retained only after a fully validated ?V record. */
#define LAUNCH_UART_XMC_VERSION_MAX_LENGTH 32u

/* The bench query profile is deliberately small and read-only.  It is
   bounded independently from normal recovery probing so a diagnostic query
   cannot consume an unbounded response or delay the startup owner. */
#define LAUNCH_UART_QUERY_FIRST_BYTE_WAIT_MS 200u
#define LAUNCH_UART_QUERY_QUIET_WAIT_MS 100u
#define LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS 1000u
#define LAUNCH_UART_QUERY_MAX_READS 8u
#define LAUNCH_UART_QUERY_MAX_EVENT_POLLS 64u
#define LAUNCH_UART_QUERY_READ_CHUNK 128u
#define LAUNCH_UART_QUERY_MAX_RESPONSE 1024u
#define LAUNCH_UART_QUERY_PREFIX_MAX LAUNCH_UART_PROBE_BUFFER_SIZE
#define LAUNCH_UART_TAIL_DRAIN_MAX_READS 128u
#define LAUNCH_UART_TAIL_DRAIN_MAX_RESPONSE LAUNCH_UART_RX_RING_SIZE
#define LAUNCH_UART_NORMAL_DRAIN_MAX_READS 64u
#define LAUNCH_UART_NORMAL_DRAIN_MAX_RESPONSE LAUNCH_UART_RX_RING_SIZE
#define LAUNCH_UART_NORMAL_DRAIN_READ_CHUNK 128u
#define LAUNCH_UART_NORMAL_DRAIN_MAX_EVENT_POLLS 64u
#define LAUNCH_UART_QUERY_SEMANTIC_STATUS_UNVERIFIED "unverified"

_Static_assert(LAUNCH_UART_QUERY_READ_CHUNK <= LAUNCH_UART_QUERY_MAX_RESPONSE,
               "query read chunk must fit within the response bound");
_Static_assert(LAUNCH_UART_QUERY_PREFIX_MAX <= LAUNCH_UART_QUERY_MAX_RESPONSE,
               "query prefix must fit within the response bound");
_Static_assert(LAUNCH_UART_TAIL_DRAIN_MAX_RESPONSE <= LAUNCH_UART_RX_RING_SIZE,
               "tail drain response must fit within the RX ring bound");

/* Startup supervision covers the complete bounded recovery/arm path.  The
   configured 2-Mbaud candidate may transition once to the 230,400-baud
   runtime target; the settle allowance remains bounded for this recovery
   policy.  Any future probe/settle/TX/callback growth must update this
   contract. */
/* Five waits belong to the command reset cycle; two more cover the optional
 * configured/runtime GS exits before that cycle. */
#define LAUNCH_UART_STARTUP_GENTLE_RESET_WAIT_COUNT 7u
#define LAUNCH_UART_STARTUP_SETTLE_CANDIDATE_COUNT \
    LAUNCH_UART_MAX_BAUD_CANDIDATES
/* One bounded TX wait belongs to each capped probe, plus at most one
 * non-runtime DII5 transition per post-reset candidate, two GS exits, and
 * the two command-reset writes.  Probe read deadlines start after their TX
 * wait, so these allowances are explicit. */
#define LAUNCH_UART_STARTUP_TRANSITION_TX_WAIT_COUNT \
    LAUNCH_UART_MAX_BAUD_CANDIDATES
#define LAUNCH_UART_STARTUP_TX_WAIT_COUNT \
    (LAUNCH_UART_MAX_TOTAL_PROBES + \
     LAUNCH_UART_STARTUP_TRANSITION_TX_WAIT_COUNT + 2u + 2u)
#define LAUNCH_UART_STARTUP_CALLBACK_TIMEOUT_COUNT 3u
#define LAUNCH_UART_STARTUP_ARM_READY_DELAY_MS 300u
#define LAUNCH_UART_STARTUP_MARGIN_MS 1800u
#define LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS \
    (LAUNCH_UART_MAX_TOTAL_PROBES * LAUNCH_UART_ATTEMPT_TIMEOUT_MS + \
     LAUNCH_UART_STARTUP_TX_WAIT_COUNT * LAUNCH_UART_ATTEMPT_TIMEOUT_MS + \
     LAUNCH_UART_STARTUP_CALLBACK_TIMEOUT_COUNT * LAUNCH_UART_ATTEMPT_TIMEOUT_MS + \
     LAUNCH_UART_STARTUP_GENTLE_RESET_WAIT_COUNT * LAUNCH_UART_GENTLE_RESET_WAIT_MS + \
     LAUNCH_UART_STARTUP_SETTLE_CANDIDATE_COUNT * LAUNCH_UART_SETTLE_MS + \
     LAUNCH_UART_STARTUP_ARM_READY_DELAY_MS + LAUNCH_UART_STARTUP_MARGIN_MS)
_Static_assert(LAUNCH_UART_STARTUP_TX_WAIT_COUNT == 28u,
               "startup TX wait count must cover all bounded writes");
_Static_assert(LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS == 51400u,
               "startup supervision bound must be 51,400 ms for frozen constants");

typedef enum {
    LAUNCH_UART_INIT_OK = 0,
    LAUNCH_UART_INIT_BAD_ADAPTER,
} launch_uart_init_status_t;

typedef enum {
    LAUNCH_UART_OK = 0,
    LAUNCH_UART_READY,
    LAUNCH_UART_FAILED,
    /* The RX boundary or recovery owner is active.  This is an expected
       handoff state for the normal task, not an adapter failure. */
    LAUNCH_UART_BUSY,
} launch_uart_status_t;

typedef enum {
    LAUNCH_UART_FAILURE_NONE = 0,
    LAUNCH_UART_FAILURE_BAD_ADAPTER,
    LAUNCH_UART_FAILURE_WRITE,
    LAUNCH_UART_FAILURE_TX_TIMEOUT,
    LAUNCH_UART_FAILURE_BAUD_SET,
    LAUNCH_UART_FAILURE_PROBE_TIMEOUT,
    LAUNCH_UART_FAILURE_PROBE_READ,
    LAUNCH_UART_FAILURE_INVALID_VERSION,
    LAUNCH_UART_FAILURE_WAKE_UNSUPPORTED,
    LAUNCH_UART_FAILURE_GPIO_UNAVAILABLE,
    LAUNCH_UART_FAILURE_GPIO_RESET,
    LAUNCH_UART_FAILURE_XMC_RESET,
    LAUNCH_UART_FAILURE_TRANSITION_WRITE,
    LAUNCH_UART_FAILURE_TRANSITION_FLUSH,
    LAUNCH_UART_FAILURE_TRANSITION_BAUD_SET,
    LAUNCH_UART_FAILURE_TRANSITION_VERIFY,
    LAUNCH_UART_FAILURE_NO_VALID_VERSION,
} launch_uart_failure_t;

typedef enum {
    LAUNCH_UART_PHASE_ESP_RESYNC = 0,
    LAUNCH_UART_PHASE_GPIO_RECOVERY,
    LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
    LAUNCH_UART_PHASE_COUNT,
} launch_uart_phase_t;

typedef enum {
    LAUNCH_UART_QUERY_VERSION = 0,
    LAUNCH_UART_QUERY_UNITS,
    LAUNCH_UART_QUERY_RANGE,
    LAUNCH_UART_QUERY_MODULE,
    LAUNCH_UART_QUERY_POWER,
    LAUNCH_UART_QUERY_COUNT,
} launch_uart_query_t;

/* Bench startup retains the production recovery/arm allowance and adds one
   bounded tail drain, one bound for each documented query, and a one-second
   guard allowance for the extra guarded writes. */
#define LAUNCH_UART_BENCH_GUARD_ALLOWANCE_MS 1000u
#define LAUNCH_UART_BENCH_STARTUP_SUPERVISION_BOUND_MS \
    (LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS + \
     LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS + \
     (LAUNCH_UART_QUERY_COUNT * LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS) + \
     LAUNCH_UART_BENCH_GUARD_ALLOWANCE_MS)
_Static_assert(LAUNCH_UART_BENCH_STARTUP_SUPERVISION_BOUND_MS == 58400u,
               "bench startup bound must include bounded drain and queries");

typedef enum {
    LAUNCH_UART_QUERY_STATUS_OK = 0,
    LAUNCH_UART_QUERY_STATUS_UNSUPPORTED,
    LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER,
    LAUNCH_UART_QUERY_STATUS_NO_BOUNDARY,
    LAUNCH_UART_QUERY_STATUS_WRONG_OWNER,
    LAUNCH_UART_QUERY_STATUS_RECOVERY_ACTIVE,
    LAUNCH_UART_QUERY_STATUS_WRITE_ERROR,
    LAUNCH_UART_QUERY_STATUS_FLUSH_ERROR,
    LAUNCH_UART_QUERY_STATUS_READ_ERROR,
    LAUNCH_UART_QUERY_STATUS_TIMEOUT,
    LAUNCH_UART_QUERY_STATUS_LIMIT,
    LAUNCH_UART_QUERY_STATUS_CAPTURE,
} launch_uart_query_status_t;

typedef struct {
    launch_uart_query_t query;
    launch_uart_query_status_t status;
    const char *semantic_status;
    size_t bytes_received;
    size_t prefix_length;
    size_t omitted_bytes;
    size_t reads;
    size_t write_bytes;
    uint32_t elapsed_ms;
    bool quiet_complete;
    bool capture_detected;
} launch_uart_query_result_t;

typedef bool (*launch_uart_parser_t)(void *context, const uint8_t *data, size_t length);
typedef launch_uart_parser_t launch_uart_fallback_t;
typedef void (*launch_uart_input_reset_t)(void *context);

/* The parser, fallback, and input-reset callbacks execute while the RX mutex
 * is held.  They must not re-enter this transport or call the RX-boundary
 * begin/commit/abort APIs. */

typedef struct {
    uint64_t bytes;
    size_t max_ring_occupancy;
    uint32_t uart_errors;
    uint32_t fifo_overflows;
    uint32_t buffer_full_events;
    uint32_t parity_errors;
    uint32_t frame_errors;
    uint32_t breaks;
    uint32_t resets;
    uint32_t transition_attempts;
    uint32_t probe_attempts;
    uint32_t probe_read_errors;
    uint32_t probe_event_faults;
    uint32_t recovery_outcomes;
} launch_uart_metrics_t;

typedef struct {
    launch_uart_failure_t failure;
    bool attempted;
    bool succeeded;
} launch_uart_phase_result_t;

typedef struct {
    launch_uart_hal_t hal;
    uint32_t configured_baud;
    uint32_t current_baud;
    launch_uart_parser_t parser;
    void *parser_context;
    launch_uart_fallback_t fallback;
    void *fallback_context;
    launch_uart_input_reset_t input_reset;
    void *input_reset_context;
    launch_uart_metrics_t metrics;
    launch_uart_failure_t failure;
    launch_uart_failure_t best_failure;
    launch_uart_phase_result_t phases[LAUNCH_UART_PHASE_COUNT];
    volatile bool recovery_active;
#ifdef ESP_PLATFORM
    SemaphoreHandle_t rx_mutex;
    StaticSemaphore_t rx_mutex_storage;
#else
    pthread_mutex_t *rx_mutex;
#endif
    _Atomic bool rx_boundary_active;
    _Atomic uintptr_t rx_boundary_owner;
    uint32_t recovery_probe_attempts;
    uint32_t recovery_response_bytes;
    uint32_t recovery_timeout_count;
    uint32_t recovery_read_error_count;
    uint32_t recovery_invalid_response_count;
    uint32_t recovery_probe_event_faults;
    size_t ring_occupancy;
    uint8_t probe_buffer[LAUNCH_UART_PROBE_BUFFER_SIZE];
    size_t query_prefix_length;
    char xmc_version[LAUNCH_UART_XMC_VERSION_MAX_LENGTH + 1u];
    bool xmc_version_valid;
} launch_uart_t;

_Static_assert(LAUNCH_UART_RX_RING_SIZE == 8192u,
               "the IDF RX ring size is fixed at 8 KiB");
_Static_assert(sizeof(launch_uart_t) < LAUNCH_UART_RX_RING_SIZE,
               "launch transport must not embed a second RX ring");

launch_uart_init_status_t launch_uart_init(launch_uart_t *transport,
                                           const launch_uart_hal_t *hal,
                                           uint32_t configured_baud,
                                           launch_uart_parser_t parser,
                                           void *parser_context);
/* Release the transport-owned RX mutex.  The event producer must already be
   stopped, and the boundary owner must commit or abort first. */
bool launch_uart_deinit(launch_uart_t *transport);
void launch_uart_set_fallback(launch_uart_t *transport,
                              launch_uart_fallback_t fallback,
                              void *fallback_context);
void launch_uart_set_input_reset(launch_uart_t *transport,
                                 launch_uart_input_reset_t input_reset,
                                 void *input_reset_context);
void launch_uart_reset_input(launch_uart_t *transport);
/* Begin holds RX ownership across the caller's state transition.  Exactly one
   commit or abort must follow a successful begin. */
bool launch_uart_flush_rx_begin(launch_uart_t *transport);
void launch_uart_flush_rx_commit(launch_uart_t *transport);
void launch_uart_flush_rx_abort(launch_uart_t *transport);
bool launch_uart_flush_rx(launch_uart_t *transport);

/* Execute one documented two-byte query while the caller owns an active RX
   boundary.  Query replies are diagnostic evidence only; they never enter
   the normal parser or control path. */
launch_uart_query_status_t launch_uart_query(launch_uart_t *transport,
                                             launch_uart_query_t query,
                                             launch_uart_query_result_t *result);
/* Drain a bounded configuration-response tail without transmitting.  An
 * empty tail is a successful quiet drain; capture/error/limit outcomes abort
 * the caller's guarded startup transaction. */
launch_uart_query_status_t launch_uart_drain_tail(
    launch_uart_t *transport, launch_uart_query_result_t *result);
size_t launch_uart_query_copy_prefix(const launch_uart_t *transport,
                                     uint8_t *out,
                                     size_t capacity);
/* Return the transport-owned retained prefix while the caller holds the RX
 * boundary.  The pointer is invalid for concurrent use after commit/abort. */
const uint8_t *launch_uart_query_prefix(const launch_uart_t *transport,
                                        size_t *length);
/* Poll a bounded number of adapter events without invoking the normal parser.
 * DATA events are consumed as diagnostic-owned input; adapter faults and a
 * saturated bounded poll return a typed failure. */
launch_uart_query_status_t launch_uart_poll_bench_events(
    launch_uart_t *transport);

/* Drain bytes currently available from the shared RX adapter without relying
 * on a UART_DATA event's reported size.  This is the normal single-reader
 * catch-up path after a bounded diagnostic has consumed DATA notifications.
 * LAUNCH_UART_BUSY means the guarded RX boundary/recovery owner currently
 * holds the adapter; callers must skip parser/controller work for that turn. */
launch_uart_status_t launch_uart_drain_available(launch_uart_t *transport);

launch_uart_status_t launch_uart_write(launch_uart_t *transport,
                                       const uint8_t *data,
                                       size_t length);

const uint32_t *launch_uart_supported_bauds(size_t *count);
size_t launch_uart_build_probe_order(uint32_t configured_baud,
                                     uint32_t *order,
                                     size_t capacity);

bool launch_uart_version_is_valid(const uint8_t *data, size_t length);
/* Copy the retained validated XMC firmware version into caller storage. */
bool launch_uart_copy_xmc_version(const launch_uart_t *transport,
                                  char *out, size_t capacity);
launch_uart_status_t launch_uart_handle_event(launch_uart_t *transport,
                                              const ops_uart_event_t *event,
                                              const uint8_t *data,
                                              size_t length);
/* Handle a fault delivered directly by the adapter event source.  This keeps
 * the typed error metrics and input reset behavior of launch_uart_handle_event
 * while latching a terminal adapter failure so the owner cannot read or
 * deliver later bytes after the fault. */
launch_uart_status_t launch_uart_handle_direct_fault(
    launch_uart_t *transport, const ops_uart_event_t *event);
launch_uart_status_t launch_uart_recover(launch_uart_t *transport);

#ifdef ESP_PLATFORM
#include <freertos/queue.h>
#include <driver/gpio.h>
#include <driver/uart.h>
#include <esp_err.h>

typedef struct {
    uart_port_t port;
    gpio_num_t reset_gpio;
    gpio_num_t wake_gpio;
    QueueHandle_t event_queue;
} launch_uart_esp_backend_t;

esp_err_t launch_uart_esp_configure(launch_uart_esp_backend_t *backend,
                                    uart_port_t port,
                                    gpio_num_t reset_gpio,
                                    gpio_num_t wake_gpio,
                                    QueueHandle_t *event_queue);
launch_uart_init_status_t launch_uart_esp_bind(launch_uart_t *transport,
                                               launch_uart_esp_backend_t *backend,
                                               uint32_t configured_baud,
                                               launch_uart_parser_t parser,
                                               void *parser_context);
void launch_uart_esp_handle_event(launch_uart_t *transport,
                                  const uart_event_t *event);
bool launch_uart_esp_buffered_data_len(
    const launch_uart_esp_backend_t *backend, size_t *length);
void launch_uart_esp_stop(launch_uart_t *transport,
                          launch_uart_esp_backend_t *backend);
#endif

#endif /* LAUNCH_UART_H */
