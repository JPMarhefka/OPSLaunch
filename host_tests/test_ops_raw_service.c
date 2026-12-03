/* SPDX-License-Identifier: AGPL-3.0-or-later */
#include "ops_raw_service.h"
#include "ops_ble_codec.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static ops_capture_t capture;
static ops_raw_service_t service;
static ops_raw_reply_t reply;
static char order[8]; static unsigned order_count; static bool permit_pause;
static bool pause_owner(void *context) { (void)context; order[order_count++] = 'P'; return permit_pause; }
static bool reset_capture(void *context) { (void)context; order[order_count++] = 'R'; return true; }
static bool rearm_owner(void *context) { (void)context; order[order_count++] = 'A'; return true; }
static bool resume_owner(void *context) { (void)context; order[order_count++] = 'U'; return true; }
int main(void) {
    ops_raw_service_init(&service, UINT64_C(0x4711223344556677));
    ops_raw_request_t req = {.op = OPS_RAW_QUERY};
    assert(ops_raw_service_prepare(&service, &req, 10u, &reply));
    assert(reply.status == OPS_RAW_DISABLED && !reply.enabled);
    req.op = OPS_RAW_SET_MODE; req.enabled = true;
    assert(ops_raw_service_prepare(&service, &req, 20u, &reply));
    assert(!service.hold.enabled); /* no mutation until reply owns bytes */
    assert(ops_raw_service_commit(&service, &req, 20u));
    assert(service.hold.enabled);
    capture.i_count = 4096u; capture.q_count = 4096u; capture.sz_count = 320u;
    ops_raw_capture_metadata_t meta = {.sequence = 3u, .completed_at_us = 100u};
    assert(ops_raw_service_begin(&service, &capture, &meta, 1000u));
    uint64_t token = service.hold.token;
    req = (ops_raw_request_t){.op = OPS_RAW_READ, .token = token + 1u, .offset = 0u};
    assert(ops_raw_service_prepare(&service, &req, 2000u, &reply));
    assert(reply.status == OPS_RAW_STALE && service.hold.active);
    req.token = token; req.offset = 512u;
    assert(ops_raw_service_prepare(&service, &req, 2000u, &reply));
    assert(reply.status == OPS_RAW_INVALID && service.hold.active);
    req.offset = 0u;
    assert(ops_raw_service_prepare(&service, &req, 2000u, &reply));
    assert(reply.status == OPS_RAW_OK && reply.chunk_length == 512u);
    uint8_t wire[768]; size_t wire_length = 0;
    assert(ops_raw_service_encode_reply(&reply, 44u, wire, sizeof(wire), &wire_length));
    assert(ops_ble_validate_schema_data(wire, wire_length) == OPS_BLE_OK);
    const char *fixture_path = getenv("OPS_RAW_REPLY_OUTPUT");
    if (fixture_path != NULL) {
        FILE *f = fopen(fixture_path, "wb"); assert(f != NULL);
        assert(fwrite(wire, 1u, wire_length, f) == wire_length); assert(fclose(f) == 0);
    }
    static ops_ble_reassembler_t reassembler;
    uint8_t frame[20], rebuilt[768]; size_t frame_length, rebuilt_length = 0; bool complete = false;
    ops_ble_reassembler_init(&reassembler);
    for (size_t offset = 0u; offset < wire_length;) {
        size_t chunk = wire_length - offset < 12u ? wire_length - offset : 12u;
        uint8_t flags = (offset == 0u ? 1u : 0u) | (offset + chunk == wire_length ? 2u : 0u);
        assert(ops_ble_fragment_encode(flags, 7u, (uint16_t)wire_length, (uint16_t)offset,
                                       wire + offset, chunk, frame, sizeof(frame), &frame_length) == OPS_BLE_OK);
        assert(ops_ble_reassembler_feed(&reassembler, frame, frame_length, offset,
                                         rebuilt, sizeof(rebuilt), &rebuilt_length, &complete) == OPS_BLE_OK);
        offset += chunk;
    }
    assert(complete && rebuilt_length == wire_length && memcmp(rebuilt, wire, wire_length) == 0);
    assert(service.next_offset == 0u);
    assert(ops_raw_service_commit(&service, &req, 2000u));
    assert(service.next_offset == 512u);
    assert(ops_raw_service_prepare(&service, &req, 3000u, &reply));
    assert(reply.status == OPS_RAW_OK); /* exact repeat is idempotent */
    assert(ops_raw_service_commit(&service, &req, 3000u));
    assert(service.next_offset == 512u);
    req = (ops_raw_request_t){.op = OPS_RAW_RELEASE, .token = token};
    assert(ops_raw_service_prepare(&service, &req, 4000u, &reply));
    assert(reply.state == OPS_RAW_HOLD_RELEASED && service.hold.active);
    assert(ops_raw_service_commit(&service, &req, 4000u));
    assert(!service.hold.active && service.hold.enabled);
    assert(ops_raw_service_prepare(&service, &req, 5000u, &reply) && reply.status == OPS_RAW_OK);
    assert(ops_raw_service_commit(&service, &req, 5000u));
    assert(ops_raw_service_begin(&service, &capture, &meta, 6000u));
    assert(service.hold.token != token);
    req.token = token;
    assert(ops_raw_service_prepare(&service, &req, 7000u, &reply));
    assert(reply.status == OPS_RAW_STALE && service.hold.active);
    ops_raw_release_hooks_t hooks = {pause_owner, reset_capture, rearm_owner, resume_owner};
    permit_pause = false; order_count = 0;
    assert(ops_raw_release_safely(&hooks, NULL, true) == OPS_RAW_RELEASE_PAUSE_FAILED);
    assert(order_count == 1u && order[0] == 'P');
    permit_pause = true; order_count = 0;
    assert(ops_raw_release_safely(&hooks, NULL, true) == OPS_RAW_RELEASE_COMPLETE);
    assert(order_count == 4u && memcmp(order, "PRAU", 4u) == 0);
    order_count = 0;
    assert(ops_raw_release_safely(&hooks, NULL, false) == OPS_RAW_RELEASE_COMPLETE);
    assert(order_count == 3u && memcmp(order, "PRU", 3u) == 0);
    puts("raw service transaction passed"); return 0;
}
