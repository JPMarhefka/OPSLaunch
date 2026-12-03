/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_status_preview.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static void test_round_trip_preserves_exact_doubles(void) {
    const radar_controller_speed_preview_t expected = {
        .sequence = 17u,
        .capture_uptime_us = UINT64_C(123456789),
        .present_flags = OPS_STATUS_SPEED_PREVIEW_FLAG_BALL |
                         OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB |
                         OPS_STATUS_SPEED_PREVIEW_FLAG_SMASH,
        .source = OPS_SOURCE_OPS243_IQ,
        .ball_speed_mph = 143.12500000000003,
        .club_speed_mph = 98.75000000000001,
        .smash_factor = 1.449367088607595,
    };
    uint8_t wire[OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE];
    radar_controller_speed_preview_t actual;
    assert(launch_status_speed_preview_encode(&expected, wire));
    assert(wire[0] == OPS_STATUS_SPEED_PREVIEW_VERSION);
    assert(launch_status_speed_preview_decode(wire, sizeof(wire), expected.sequence,
                                              &actual));
    assert(actual.sequence == expected.sequence);
    assert(actual.capture_uptime_us == expected.capture_uptime_us);
    assert(actual.present_flags == expected.present_flags);
    assert(actual.source == expected.source);
    assert(memcmp(&actual.ball_speed_mph, &expected.ball_speed_mph,
                  sizeof(double)) == 0);
    assert(memcmp(&actual.club_speed_mph, &expected.club_speed_mph,
                  sizeof(double)) == 0);
    assert(memcmp(&actual.smash_factor, &expected.smash_factor,
                  sizeof(double)) == 0);
}

static void test_rejects_bad_identity_and_values(void) {
    radar_controller_speed_preview_t preview = {
        .sequence = 3u,
        .capture_uptime_us = 1u,
        .present_flags = OPS_STATUS_SPEED_PREVIEW_FLAG_BALL,
        .source = OPS_SOURCE_OPS243_SZ,
        .ball_speed_mph = 120.0,
    };
    uint8_t wire[OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE];
    assert(launch_status_speed_preview_encode(&preview, wire));
    assert(!launch_status_speed_preview_decode(wire, sizeof(wire), 4u, &preview));
    wire[3] = 1u;
    assert(!launch_status_speed_preview_decode(wire, sizeof(wire), 3u, &preview));
    wire[3] = 0u;
    wire[1] = OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB;
    assert(!launch_status_speed_preview_decode(wire, sizeof(wire), 3u, &preview));
    wire[1] = OPS_STATUS_SPEED_PREVIEW_FLAG_BALL;
    wire[2] = OPS_SOURCE_XMC_TRIGGER;
    assert(!launch_status_speed_preview_decode(wire, sizeof(wire), 3u, &preview));
}

int main(void) {
    test_round_trip_preserves_exact_doubles();
    test_rejects_bad_identity_and_values();
    puts("Status speed preview tests passed");
    return 0;
}
