/* SPDX-License-Identifier: AGPL-3.0-or-later */
#ifndef OPS_RAW_SERVICE_H
#define OPS_RAW_SERVICE_H
#include "ops_raw_capture.h"
#include "ops_ble_codec.h"

typedef enum { OPS_RAW_QUERY=0, OPS_RAW_SET_MODE=1, OPS_RAW_READ=2, OPS_RAW_RELEASE=3 } ops_raw_operation_t;
typedef enum { OPS_RAW_OK=0, OPS_RAW_DISABLED=1, OPS_RAW_BUSY=2, OPS_RAW_STALE=3,
               OPS_RAW_INVALID=4, OPS_RAW_TIMED_OUT=5, OPS_RAW_ABORTED=6, OPS_RAW_UNSUPPORTED=7 } ops_raw_status_t;
typedef struct { uint8_t op; uint64_t token; uint32_t offset; bool enabled; } ops_raw_request_t;
typedef struct {
    uint8_t op, status; bool enabled; uint64_t token; uint32_t sequence; uint64_t completed_at_us;
    uint32_t total, crc32, offset; uint16_t chunk_length; uint8_t state; uint16_t version;
    uint8_t chunk[OPS_RAW_CAPTURE_CHUNK_BYTES];
} ops_raw_reply_t;
typedef struct {
    ops_raw_hold_t hold;
    uint64_t nonce;
    uint32_t counter, next_offset, last_offset;
    bool last_offset_valid;
} ops_raw_service_t;
void ops_raw_service_init(ops_raw_service_t *service, uint64_t nonce);
bool ops_raw_service_begin(ops_raw_service_t *service, const ops_capture_t *capture,
                           const ops_raw_capture_metadata_t *metadata, uint64_t now_us);
bool ops_raw_service_prepare(ops_raw_service_t *service, const ops_raw_request_t *request,
                             uint64_t now_us, ops_raw_reply_t *reply);
bool ops_raw_service_commit(ops_raw_service_t *service, const ops_raw_request_t *request, uint64_t now_us);
bool ops_raw_service_parse_request(const ops_ble_message_view_t *message, ops_raw_request_t *request);
bool ops_raw_service_encode_reply(const ops_raw_reply_t *reply, uint32_t sequence,
                                  uint8_t *output, size_t capacity, size_t *length);
typedef struct {
    bool (*pause)(void *context);
    bool (*release_capture)(void *context);
    bool (*rearm)(void *context);
    bool (*resume)(void *context);
} ops_raw_release_hooks_t;
typedef enum { OPS_RAW_RELEASE_COMPLETE, OPS_RAW_RELEASE_PAUSE_FAILED,
               OPS_RAW_RELEASE_CAPTURE_FAILED, OPS_RAW_RELEASE_REARM_FAILED,
               OPS_RAW_RELEASE_RESUME_FAILED } ops_raw_release_result_t;
ops_raw_release_result_t ops_raw_release_safely(const ops_raw_release_hooks_t *hooks,
                                               void *context, bool should_rearm);
/* On success the caller owns the paused UART until rearm/hold is stable. */
typedef enum { OPS_RAW_PROCESS_PAUSE_FAILED, OPS_RAW_PROCESS_FAILED, OPS_RAW_PROCESS_COMPLETE } ops_raw_process_result_t;
static inline ops_raw_process_result_t ops_raw_process_owned(bool (*pause)(void *), bool (*process)(void *), void *context) {
    if (!pause(context)) return OPS_RAW_PROCESS_PAUSE_FAILED;
    return process(context) ? OPS_RAW_PROCESS_COMPLETE : OPS_RAW_PROCESS_FAILED;
}
#endif
