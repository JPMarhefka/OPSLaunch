/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_status_preview.h"

#include <math.h>
#include <string.h>

static void put_u32(uint8_t *out, uint32_t value) {
    out[0] = (uint8_t)value;
    out[1] = (uint8_t)(value >> 8u);
    out[2] = (uint8_t)(value >> 16u);
    out[3] = (uint8_t)(value >> 24u);
}

static uint32_t get_u32(const uint8_t *in) {
    return (uint32_t)in[0] | ((uint32_t)in[1] << 8u) |
           ((uint32_t)in[2] << 16u) | ((uint32_t)in[3] << 24u);
}

static void put_u64(uint8_t *out, uint64_t value) {
    for (unsigned index = 0u; index < 8u; ++index)
        out[index] = (uint8_t)(value >> (index * 8u));
}

static uint64_t get_u64(const uint8_t *in) {
    uint64_t value = 0u;
    for (unsigned index = 0u; index < 8u; ++index)
        value |= (uint64_t)in[index] << (index * 8u);
    return value;
}

static void put_f64(uint8_t *out, double value) {
    uint64_t bits = 0u;
    memcpy(&bits, &value, sizeof(bits));
    put_u64(out, bits);
}

static double get_f64(const uint8_t *in) {
    uint64_t bits = get_u64(in);
    double value = 0.0;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static bool speed_valid(double value) {
    return isfinite(value) && value > 0.0 && value <= 300.0;
}

static bool preview_valid(const radar_controller_speed_preview_t *preview) {
    if (preview == NULL || preview->sequence == 0u ||
        (preview->present_flags & (uint8_t)~0x07u) != 0u ||
        (preview->present_flags & OPS_STATUS_SPEED_PREVIEW_FLAG_BALL) == 0u ||
        preview->source <= OPS_SOURCE_NONE ||
        preview->source > OPS_SOURCE_OPS243_IQ ||
        !speed_valid(preview->ball_speed_mph))
        return false;
    if ((preview->present_flags & OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB) != 0u &&
        !speed_valid(preview->club_speed_mph))
        return false;
    if ((preview->present_flags & OPS_STATUS_SPEED_PREVIEW_FLAG_SMASH) != 0u &&
        (preview->present_flags & OPS_STATUS_SPEED_PREVIEW_FLAG_CLUB) == 0u)
        return false;
    if ((preview->present_flags & OPS_STATUS_SPEED_PREVIEW_FLAG_SMASH) != 0u &&
        (!isfinite(preview->smash_factor) || preview->smash_factor <= 0.0 ||
         preview->smash_factor > 5.0))
        return false;
    return true;
}

bool launch_status_speed_preview_encode(
    const radar_controller_speed_preview_t *preview,
    uint8_t out[OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE]) {
    if (out == NULL || !preview_valid(preview))
        return false;
    memset(out, 0, OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE);
    out[0] = OPS_STATUS_SPEED_PREVIEW_VERSION;
    out[1] = preview->present_flags;
    out[2] = (uint8_t)preview->source;
    put_u32(out + 4u, preview->sequence);
    put_u64(out + 8u, preview->capture_uptime_us);
    put_f64(out + 16u, preview->ball_speed_mph);
    put_f64(out + 24u, preview->club_speed_mph);
    put_f64(out + 32u, preview->smash_factor);
    return true;
}

bool launch_status_speed_preview_decode(
    const uint8_t *bytes, size_t length, uint32_t status_sequence,
    radar_controller_speed_preview_t *preview) {
    if (bytes == NULL || preview == NULL ||
        length != OPS_STATUS_SPEED_PREVIEW_WIRE_SIZE ||
        bytes[0] != OPS_STATUS_SPEED_PREVIEW_VERSION || bytes[3] != 0u ||
        get_u32(bytes + 4u) != status_sequence)
        return false;
    radar_controller_speed_preview_t decoded = {
        .sequence = status_sequence,
        .capture_uptime_us = get_u64(bytes + 8u),
        .present_flags = bytes[1],
        .source = (ops_metric_source_t)bytes[2],
        .ball_speed_mph = get_f64(bytes + 16u),
        .club_speed_mph = get_f64(bytes + 24u),
        .smash_factor = get_f64(bytes + 32u),
    };
    if (!preview_valid(&decoded))
        return false;
    *preview = decoded;
    return true;
}
