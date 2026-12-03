/* SPDX-License-Identifier: AGPL-3.0-or-later */
#include "ops_raw_capture.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

static ops_capture_t capture;
static uint8_t bytes[OPS_RAW_CAPTURE_MAX_BYTES];

static uint32_t le32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
int main(void) {
    capture.i_count = OPS_IQ_SAMPLE_COUNT; capture.q_count = OPS_IQ_SAMPLE_COUNT;
    capture.sz_count = OPS_SZ_MAX_RECORDS; capture.i_valid = true; capture.q_valid = true;
    capture.valid = true; capture.sample_time_valid = true; capture.sample_time_s = 1.25;
    for (size_t i = 0; i < OPS_IQ_SAMPLE_COUNT; ++i) { capture.i[i] = (uint16_t)i; capture.q[i] = (uint16_t)(65535u - i); }
    for (size_t i = 0; i < OPS_SZ_MAX_RECORDS; ++i) {
        capture.sz[i].time_offset_us = (uint32_t)(i * 13u);
        capture.sz[i].speed_count = 1; capture.sz[i].magnitude_count = 1;
        capture.sz[i].unit = OPS_UNIT_MPH; capture.sz[i].speed[0] = -123.5f;
        capture.sz[i].magnitude[0] = 9.25f; capture.sz[i].speed[4] = 456.0f;
    }
    ops_raw_capture_metadata_t meta = {0};
    meta.sequence = 42; meta.completed_at_us = UINT64_C(987654321);
    meta.config_revision = 11; meta.threshold_tenths_mph = 500; meta.trigger_magnitude = 100;
    ops_raw_capture_view_t view;
    assert(ops_raw_capture_view_init(&view, &capture, &meta));
    assert(view.length == OPS_RAW_CAPTURE_MAX_BYTES);
    for (uint32_t offset = 0; offset < view.length;) {
        size_t n = view.length - offset < 512u ? view.length - offset : 512u;
        assert(ops_raw_capture_read(&view, offset, bytes + offset, n)); offset += (uint32_t)n;
    }
    assert(memcmp(bytes, "OPRC", 4) == 0); assert(le32(bytes + 8) == OPS_RAW_CAPTURE_MAX_BYTES);
    assert(le32(bytes + 12) == 42); assert(le32(bytes + 28) == 30000);
    assert(bytes[128] == 0 && bytes[129] == 0 && bytes[130] == 1 && bytes[131] == 0);
    size_t record = 128u + 2u * OPS_IQ_SAMPLE_COUNT * 2u;
    assert(bytes[record + 4] == 1 && bytes[record + 5] == 1 && bytes[record + 6] == OPS_UNIT_MPH);
    assert(le32(bytes + record + 8) == UINT32_C(0xc2f70000));
    assert(le32(bytes + record + 24) == 0); /* unpopulated speed slot never leaks */
    assert(ops_raw_crc32((const uint8_t *)"123456789", 9u) == UINT32_C(0xcbf43926));
    assert(ops_raw_capture_crc32(&view) == ops_raw_crc32(bytes, sizeof(bytes)));
    const char *golden_path = getenv("OPS_RAW_GOLDEN_OUTPUT");
    if (golden_path != NULL) {
        FILE *golden = fopen(golden_path, "wb"); assert(golden != NULL);
        assert(fwrite(bytes, 1u, sizeof(bytes), golden) == sizeof(bytes)); assert(fclose(golden) == 0);
    }
    assert(!ops_raw_capture_read(&view, view.length, bytes, 1));
    capture.sz[0].speed_count = OPS_SZ_MAX_PEAKS + 1;
    assert(!ops_raw_capture_view_init(&view, &capture, &meta));
    capture.sz[0].speed_count = 1;
    ops_raw_hold_t hold;
    ops_raw_hold_init(&hold);
    assert(!hold.enabled && !hold.active);
    assert(!ops_raw_hold_begin(&hold, &capture, &meta, 123u, 100u));
    assert(ops_raw_hold_set_enabled(&hold, true));
    assert(ops_raw_hold_begin(&hold, &capture, &meta, 123u, 100u));
    assert(!ops_raw_hold_release(&hold, 124u));
    assert(hold.active && hold.view.capture == &capture);
    assert(ops_raw_hold_touch(&hold, 123u, 14000000u));
    assert(!ops_raw_hold_expire(&hold, 15000100u));
    assert(ops_raw_hold_expire(&hold, 29000000u));
    assert(!hold.active && !hold.enabled && hold.view.capture == NULL);
    assert(hold.state == OPS_RAW_HOLD_TIMED_OUT);
    assert(ops_raw_hold_set_enabled(&hold, true));
    assert(ops_raw_hold_begin(&hold, &capture, &meta, 456u, 30000000u));
    for (uint64_t t = 40000000u; t < 330000000u; t += 10000000u) assert(ops_raw_hold_touch(&hold, 456u, t));
    assert(ops_raw_hold_expire(&hold, 330000000u)); /* absolute limit */
    assert(!hold.enabled && !hold.active);
    assert(ops_raw_hold_set_enabled(&hold, true));
    assert(ops_raw_hold_begin(&hold, &capture, &meta, 789u, 400000000u));
    assert(ops_raw_hold_release(&hold, 789u));
    assert(ops_raw_hold_release(&hold, 789u)); /* idempotent */
    assert(!hold.active && hold.view.capture == NULL && hold.enabled);
    puts("raw capture canonical serialization and hold lifecycle passed"); return 0;
}
