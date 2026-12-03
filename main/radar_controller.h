/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_RADAR_CONTROLLER_H
#define OPSLAUNCH_RADAR_CONTROLLER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdatomic.h>

#include "launch_config.h"
#include "ops_algorithms.h"
#include "ops_launch_evidence.h"
#include "ops_capture_diagnostics.h"
#include "ops_raw_capture.h"
#include "ops_portable_sync.h"
#include "ops_stream_parser.h"
#include "launch_status_preview.h"
#include "radar_commands.h"
#include "radar_sequence.h"

typedef enum {
    RADAR_CONTROLLER_READY = 0,
    RADAR_CONTROLLER_RECEIVING,
    RADAR_CONTROLLER_PROCESSING,
    RADAR_CONTROLLER_FAILED,
    /* Used only by the app-level preboot status override while the UART
       owner establishes the XMC link. Normal controller state 0 remains
       READY once startup succeeds. */
    RADAR_CONTROLLER_PREPARING,
} radar_controller_state_t;

typedef enum {
    RADAR_CONTROLLER_FAILURE_NONE = 0,
    RADAR_CONTROLLER_FAILURE_PARSER,
    RADAR_CONTROLLER_FAILURE_PROCESSING,
    RADAR_CONTROLLER_FAILURE_CONFIG_APPLY,
    RADAR_CONTROLLER_FAILURE_SEQUENCE,
    RADAR_CONTROLLER_FAILURE_MEMORY,
} radar_controller_failure_t;

/* The transport executor is deliberately callback based.  The ESP production
   adapter supplies launch_uart_recover/launch_uart_write; host tests supply a
   byte-exact recorder.  This keeps the sequence owner independent of RTOS
   timing while ensuring that all radar writes still pass through launch_uart. */
typedef bool (*radar_controller_transport_recover_fn)(void *context);
typedef bool (*radar_controller_transport_write_fn)(void *context,
                                                    const uint8_t *data,
                                                    size_t length);
typedef void (*radar_controller_transport_write_trace_fn)(
    void *context,
    uint32_t capture_sequence,
    bool rearm,
    size_t write_index,
    const uint8_t *data,
    size_t length,
    bool write_succeeded);
typedef bool (*radar_controller_transport_wait_fn)(void *context,
                                                   uint64_t deadline_us);
typedef uint64_t (*radar_controller_transport_now_fn)(void *context);
typedef bool (*radar_controller_transport_flush_rx_fn)(void *context);
typedef void (*radar_controller_transport_flush_rx_finalize_fn)(void *context);
typedef enum {
    RADAR_CONTROLLER_BENCH_IO_OK = 0,
    RADAR_CONTROLLER_BENCH_IO_CAPTURE,
    RADAR_CONTROLLER_BENCH_IO_READ_ERROR,
    RADAR_CONTROLLER_BENCH_IO_LIMIT,
    RADAR_CONTROLLER_BENCH_IO_TIMEOUT,
    RADAR_CONTROLLER_BENCH_IO_OTHER,
} radar_controller_bench_io_status_t;
typedef radar_controller_bench_io_status_t
(*radar_controller_transport_bench_drain_fn)(void *context);
typedef radar_controller_bench_io_status_t
(*radar_controller_transport_bench_query_fn)(void *context,
                                             radar_bench_query_t query);
typedef radar_controller_bench_io_status_t
(*radar_controller_transport_bench_poll_fn)(void *context);
typedef void (*radar_controller_transport_bench_trace_fn)(
    void *context,
    size_t write_index,
    const uint8_t *data,
    size_t length,
    bool write_succeeded);
typedef void (*radar_controller_transport_bench_config_trace_fn)(
    void *context,
    uint32_t config_revision,
    uint8_t power_reduction,
    radar_bench_query_t query);

typedef struct {
    bool present;
    ops_metric_unit_t unit;
    ops_metric_source_t source;
    ops_metric_kind_t kind;
    ops_metric_validity_t validity;
    ops_spin_reject_reason_t rejection_reason;
    double spin_rpm;
    double confidence;
} radar_controller_spin_projection_t;

typedef struct {
    radar_controller_transport_recover_fn recover;
    radar_controller_transport_write_fn write;
    radar_controller_transport_write_trace_fn trace_write;
    radar_controller_transport_wait_fn wait_until;
    radar_controller_transport_now_fn now_us;
    radar_controller_transport_flush_rx_fn flush_rx;
    radar_controller_transport_flush_rx_finalize_fn flush_rx_commit;
    radar_controller_transport_flush_rx_finalize_fn flush_rx_abort;
    radar_controller_transport_bench_drain_fn bench_drain_tail;
    radar_controller_transport_bench_query_fn bench_query;
    radar_controller_transport_bench_poll_fn bench_poll_events;
    radar_controller_transport_bench_trace_fn bench_trace_write;
    radar_controller_transport_bench_config_trace_fn bench_trace_config;
    void *context;
} radar_controller_transport_t;

typedef enum {
    RADAR_CONTROLLER_TRANSPORT_OK = 0,
    RADAR_CONTROLLER_TRANSPORT_ARGUMENT,
    RADAR_CONTROLLER_TRANSPORT_RECOVERY,
    RADAR_CONTROLLER_TRANSPORT_WRITE,
    RADAR_CONTROLLER_TRANSPORT_WAIT,
    RADAR_CONTROLLER_TRANSPORT_FLUSH_RX,
    RADAR_CONTROLLER_TRANSPORT_SEQUENCE,
    RADAR_CONTROLLER_TRANSPORT_CONFIG,
    RADAR_CONTROLLER_TRANSPORT_BENCH,
} radar_controller_transport_status_t;

typedef bool (*radar_controller_persist_config_fn)(void *context,
                                                   const launch_config_t *config);
typedef void (*radar_controller_speed_preview_fn)(
    void *context, const radar_controller_speed_preview_t *preview);

typedef struct {
    uint32_t sequence;
    uint64_t completed_at_us;
    /* Current lifecycle identity used by Status.  Accepted result identity
       is kept separately so a later capture cannot relabel ShotResult. */
    uint32_t accepted_sequence;
    uint64_t accepted_completed_at_us;
    uint32_t accepted_config_revision;
    bool accepted_result_valid;
    uint32_t config_revision;
    uint32_t pending_config_revision;
    radar_controller_state_t state;
    radar_controller_failure_t failure;
    ops_shot_result_t shot;
    ops_shot_diagnostics_t shot_diagnostics;
    ops_spin_result_t spin;
    ops_spin_diagnostics_t spin_diagnostics;
    ops_launch_evidence_t launch_evidence;
    uint32_t parser_high_water;
    uint32_t uart_high_water;
    ops_parser_reason_t parser_reason;
    uint32_t parser_bytes_received;
    uint32_t minimum_free_heap;
    uint32_t largest_free_block;
    ops_algorithm_timing_t algorithm_timing;
    launch_config_t config;
    uint32_t generation;
} radar_controller_snapshot_t;

/* Accepted-result view used by BLE publishing. It deliberately omits the
   capture, parser, scratch and diagnostic snapshots so a main-task callback
   never copies the full controller snapshot onto its stack. */
typedef struct {
    bool valid;
    uint32_t sequence;
    uint64_t completed_at_us;
    uint32_t config_revision;
    ops_shot_result_t shot;
    radar_controller_spin_projection_t spin;
    ops_launch_evidence_t launch_evidence;
    ops_algorithm_timing_t algorithm_timing;
} radar_controller_result_projection_t;

_Static_assert(sizeof(radar_controller_result_projection_t) <= 512u,
               "accepted result projection must remain compact");

typedef struct {
    uint32_t sequence;
    uint32_t generation;
    radar_controller_state_t state;
    radar_controller_failure_t failure;
    uint32_t parser_high_water;
    uint32_t uart_high_water;
    ops_parser_reason_t parser_reason;
    uint32_t parser_bytes_received;
} radar_controller_capture_diagnostic_t;

/* Compact seqlock view for configuration callbacks.  The retained snapshot
   also contains shot and spin results, so copying it on the main task stack
   would consume more than two kilobytes per local. */
typedef struct {
    radar_controller_state_t state;
    uint32_t config_revision;
    uint32_t pending_config_revision;
    launch_config_t config;
    uint32_t generation;
} radar_controller_config_snapshot_t;

_Static_assert(sizeof(radar_controller_config_snapshot_t) <= 32u,
               "config snapshot must remain compact for the main task stack");

/* Bounded telemetry for the current processing attempt. This remains
   separate from the retained accepted result used by Status resync. */
typedef struct {
    uint32_t sequence;
    ops_process_status_t shot_status;
    ops_spin_status_t spin_status;
    uint16_t candidate_count;
    uint16_t spin_window_samples;
    uint16_t spin_valid_bin_count;
    ops_spin_reject_reason_t spin_rejection_reason;
    uint32_t trigger_offset_us;
    double trigger_velocity_detected;
    bool trigger_velocity_detected_valid;
    ops_algorithm_timing_t algorithm_timing;
    ops_capture_diagnostic_t capture_diagnostic;
} radar_controller_processing_diagnostic_t;

/* Only one algorithm runs at a time. Reusing this storage is what keeps the
   fixed capture working set within ESP32 DRAM without PSRAM. */
#ifdef ESP_PLATFORM
typedef struct {
    ops_shot_scratch_t shot;
    ops_spin_scratch_t *spin;
} radar_algorithm_scratch_t;
/* One internal-memory arena owns the ESP-only spin arrays. The optional I/Q
   build selects the explicitly typed float member while the spin pass uses
   the binary64 member later in the same shot. The union keeps the existing
   peak arena bound and never aliases the members through a pointer cast. */
typedef union {
    struct {
        ops_iq_float_sample_t filtered_i[OPS_IQ_SAMPLE_COUNT];
        ops_iq_float_sample_t filtered_q[OPS_IQ_SAMPLE_COUNT];
        ops_iq_float_sample_t work[OPS_IQ_SAMPLE_COUNT + 54u];
#ifdef OPS_DEVICE_IQ_PROCESSOR
        /* These arrays fit inside the existing binary64 union member's
           bound; they replace repeated per-window target libm calls. */
        double iq_hann[OPS_IQ_STANDARD_WINDOW_SAMPLES];
        double iq_fft_step_real[12u];
        double iq_fft_step_imag[12u];
        /* IQ diagnostics are consumed before spin reuses this arena. Keeping
           them in the typed IQ view removes target stack cost without
           changing the arena's existing union bound. */
        ops_iq_diagnostics_t iq_diagnostics;
#endif
    } iq_float;
    struct {
        ops_spin_sample_t filtered_i[OPS_IQ_SAMPLE_COUNT];
        ops_spin_sample_t filtered_q[OPS_IQ_SAMPLE_COUNT];
        ops_spin_sample_t work[OPS_IQ_SAMPLE_COUNT + 54u];
    } spin_double;
} radar_iq_spin_workspace_t;
typedef struct {
    radar_iq_spin_workspace_t workspace;
    ops_spin_scratch_t spin;
    radar_controller_snapshot_t processing_result;
} radar_controller_arena_t;
#else
typedef union {
    ops_shot_scratch_t shot;
    ops_spin_scratch_t spin;
} radar_algorithm_scratch_t;
#endif

typedef struct {
    launch_config_owner_t config_owner;
    radar_sequence_t sequence;
    ops_capture_t capture;
    ops_parser_t parser;
    radar_algorithm_scratch_t algorithm_scratch;
    radar_controller_snapshot_t snapshot;
    ops_portable_sync_t publication_sync;
    _Atomic uint32_t snapshot_generation;
    _Atomic uint8_t state_atomic;
    _Atomic uint8_t failure_atomic;
    _Atomic bool processing_diagnostic_ready;
    radar_controller_state_t state;
    radar_controller_failure_t failure;
    uint32_t capture_sequence;
    /* First non-empty UART chunk timestamp for the active capture.  It is
       supplied by the same monotonic transport clock as process completion;
       invalid ordering leaves acquisition timing absent. */
    uint64_t capture_first_rx_us;
    /* UART publishes the first non-empty RX boundary while the controller
       owner may concurrently answer metadata commands.  Keep this single
       bit atomic so the app-level naming gate never reads a UART-owned
       scalar concurrently. */
    _Atomic bool capture_first_rx_seen;
    bool capture_first_rx_valid;
    uint64_t capture_started_at_us;
    uint64_t capture_completed_at_us;
    bool capture_completed_at_valid;
    bool deferred_config_apply;
    bool capture_quiesced;
    /* Main owner establishes retention before processing; UART already handed
       off capture ownership, and no reset may occur until explicit release. */
    bool raw_retention_requested;
    bool raw_capture_retained;
    _Atomic bool quiesce_requested;
    uint32_t parser_high_water;
    uint32_t uart_high_water;
    radar_controller_persist_config_fn persist_config;
    void *persist_config_context;
    ops_algorithm_trace_t algorithm_trace;
    /* Reusable owner-task trace context; keeping it in the controller avoids
       growing process_capture's bounded task frame for a copied trace. */
    ops_algorithm_trace_t processing_trace;
    radar_controller_speed_preview_fn speed_preview_observer;
    void *speed_preview_observer_context;
    radar_controller_speed_preview_t speed_preview;
    radar_controller_processing_diagnostic_t processing_diagnostic;
    /* UART is the sole parser/capture owner while receiving.  Completion
       atomically hands the immutable capture to the controller owner. */
    _Atomic uint8_t capture_owner;
    _Atomic bool first_rx_trace_pending;
    _Atomic ops_parser_reason_t parser_reason_cached;
    _Atomic uint32_t parser_bytes_received_cached;
#ifdef ESP_PLATFORM
    radar_controller_arena_t *arena;
#endif
} radar_controller_t;

_Static_assert(sizeof(radar_controller_t) < 300u * 1024u,
               "controller working set must remain bounded");

void radar_controller_init(radar_controller_t *controller,
                           const uint8_t *config_blob,
                           size_t config_blob_size,
                           bool legacy_baud_present,
                           uint32_t legacy_baud);
#ifdef ESP_PLATFORM
void radar_controller_init_with_arena(radar_controller_t *controller,
                                       const uint8_t *config_blob,
                                       size_t config_blob_size,
                                       bool legacy_baud_present,
                                       uint32_t legacy_baud,
                                       radar_controller_arena_t *arena);
#endif
void radar_controller_begin_capture(radar_controller_t *controller);
void radar_controller_begin_capture_at(radar_controller_t *controller,
                                        uint64_t now_us);
bool radar_controller_claim_first_rx_trace(radar_controller_t *controller,
                                           uint32_t *sequence);
bool radar_controller_claim_first_rx_trace_for_chunk(radar_controller_t *controller,
                                                      size_t length,
                                                      uint32_t *sequence);
/* True only after a non-empty UART chunk has arrived for the active capture.
   RECEIVING is also used for armed/waiting, so state alone is not a busy
   predicate for metadata operations. */
bool radar_controller_is_receiving_capture_data(
    const radar_controller_t *controller);
radar_controller_transport_status_t radar_controller_boot(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us);
/* Startup-only guarded bench profile. Production boot/rearm/resume paths do
   not call this entry point and retain their existing sequence/timing. */
radar_controller_transport_status_t radar_controller_bench_boot(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us);
void radar_controller_set_config_persist(radar_controller_t *controller,
                                         radar_controller_persist_config_fn persist,
                                         void *context);
void radar_controller_set_algorithm_trace(radar_controller_t *controller,
                                           const ops_algorithm_trace_t *trace);
void radar_controller_set_speed_preview_observer(
    radar_controller_t *controller,
    radar_controller_speed_preview_fn observer,
    void *context);
ops_parser_status_t radar_controller_feed_uart(radar_controller_t *controller,
                                                const uint8_t *bytes,
                                                size_t length,
                                                uint64_t now_us);
ops_parser_status_t radar_controller_poll(radar_controller_t *controller,
                                           uint64_t now_us);
/* Lower-priority controller task call: process one completed capture and
   publish it atomically before the next re-arm. */
bool radar_controller_process_capture(radar_controller_t *controller, uint64_t now_us);
void radar_controller_set_raw_retention(radar_controller_t *controller, bool enabled);
bool radar_controller_release_raw_capture(radar_controller_t *controller);
bool radar_controller_raw_metadata_read(const radar_controller_t *controller,
                                        ops_raw_capture_metadata_t *metadata);
radar_controller_transport_status_t radar_controller_rearm(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us);
/* Stop intake and discard only the in-progress capture.  No arm/re-arm is
   performed until the caller explicitly resumes the exact boot sequence. */
bool radar_controller_quiesce(radar_controller_t *controller, uint64_t now_us);
/* Prepare a terminal Failed controller for an explicit Reinitialize.  This
   is called only after the UART task has stopped and joined.  It resets the
   parser/sequence boundary while retaining accepted result and applied
   configuration state; active processing or scratch ownership is refused. */
bool radar_controller_prepare_reinitialize(radar_controller_t *controller,
                                            uint64_t now_us);
/* Queue quiescence while PROCESSING; the controller task services it after
   publishing the completed result and before any automatic re-arm. */
bool radar_controller_request_quiesce(radar_controller_t *controller);
bool radar_controller_quiesce_requested(const radar_controller_t *controller);
radar_controller_transport_status_t radar_controller_resume(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us);
/* Apply a staged configuration through the controller's existing transport
   boundary. Receiving captures are quiesced, then the normal resume sequence
   sends the pending values and commits only after all writes succeed. */
radar_controller_transport_status_t radar_controller_apply_staged_config_transaction(
    radar_controller_t *controller,
    const radar_controller_transport_t *transport,
    uint64_t now_us);
bool radar_controller_is_quiesced(const radar_controller_t *controller);
/* Publish a typed startup failure before any controller task is scheduled. */
void radar_controller_record_failure(radar_controller_t *controller,
                                     radar_controller_failure_t failure,
                                     uint64_t now_us);

launch_config_status_t radar_controller_stage_config(radar_controller_t *controller,
                                                      const launch_config_patch_t *patch,
                                                      uint32_t expected_revision);
launch_config_status_t radar_controller_apply_staged_config(radar_controller_t *controller,
                                                             bool runtime_applied);
/* Drop a staged configuration after a typed runtime-apply failure without
   advancing the committed revision or exposing a stale pending readback. */
bool radar_controller_discard_staged_config(radar_controller_t *controller);
bool radar_controller_snapshot_read(const radar_controller_t *controller,
                                    radar_controller_snapshot_t *snapshot);
bool radar_controller_result_projection_read(
    const radar_controller_t *controller,
    radar_controller_result_projection_t *projection);
bool radar_controller_capture_diagnostic_read(
    const radar_controller_t *controller,
    radar_controller_capture_diagnostic_t *diagnostic);
/* Read parser-owned scalar progress only after a terminal parser failure.
   The terminal state makes this safe without copying capture arrays or
   introducing a second parser reader. */
bool radar_controller_capture_failure_progress_read(
    const radar_controller_t *controller,
    ops_parser_progress_t *progress);
bool radar_controller_config_snapshot_read(
    const radar_controller_t *controller,
    radar_controller_config_snapshot_t *snapshot);
bool radar_controller_processing_diagnostic_read(
    const radar_controller_t *controller,
    radar_controller_processing_diagnostic_t *diagnostic);
radar_controller_state_t radar_controller_state(const radar_controller_t *controller);
radar_controller_failure_t radar_controller_failure(const radar_controller_t *controller);
const radar_sequence_t *radar_controller_sequence(const radar_controller_t *controller);

#endif /* OPSLAUNCH_RADAR_CONTROLLER_H */
