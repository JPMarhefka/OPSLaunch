/* SPDX-License-Identifier: AGPL-3.0-or-later */
#include "ops_raw_capture.h"
#include <string.h>

_Static_assert(sizeof(float) == 4 && sizeof(double) == 8, "canonical IEEE widths required");

static void put16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void put32(uint8_t *p, uint32_t v) { for (unsigned i = 0; i < 4; ++i) p[i] = (uint8_t)(v >> (8u * i)); }
static void put64(uint8_t *p, uint64_t v) { for (unsigned i = 0; i < 8; ++i) p[i] = (uint8_t)(v >> (8u * i)); }
static void putf32(uint8_t *p, float v) { uint32_t bits; memcpy(&bits, &v, sizeof(bits)); put32(p, bits); }
static void putf64(uint8_t *p, double v) { uint64_t bits; memcpy(&bits, &v, sizeof(bits)); put64(p, bits); }

bool ops_raw_capture_view_init(ops_raw_capture_view_t *view, const ops_capture_t *capture,
                               const ops_raw_capture_metadata_t *m) {
    if (view == NULL || capture == NULL || m == NULL || capture->i_count > OPS_IQ_SAMPLE_COUNT ||
        capture->q_count > OPS_IQ_SAMPLE_COUNT || capture->sz_count > OPS_SZ_MAX_RECORDS) return false;
    for (uint16_t i = 0; i < capture->sz_count; ++i) {
        const ops_sz_record_t *r = &capture->sz[i];
        if (r->speed_count > OPS_SZ_MAX_PEAKS || r->magnitude_count > OPS_SZ_MAX_PEAKS) return false;
    }
    if ((m->ball_present && (m->ball_record >= capture->sz_count || m->ball_peak >= capture->sz[m->ball_record].speed_count)) ||
        (m->club_present && (m->club_record >= capture->sz_count || m->club_peak >= capture->sz[m->club_record].speed_count))) return false;
    memset(view, 0, sizeof(*view)); view->capture = capture;
    view->length = OPS_RAW_CAPTURE_HEADER_BYTES + 2u * (uint32_t)capture->i_count +
                   2u * (uint32_t)capture->q_count + OPS_RAW_CAPTURE_RECORD_BYTES * (uint32_t)capture->sz_count;
    uint8_t *h = view->header; memcpy(h, "OPRC", 4); put16(h+4, 1); put16(h+6, 128);
    put32(h+8, view->length); put32(h+12, m->sequence); put64(h+16, m->completed_at_us);
    put32(h+24, m->config_revision); put32(h+28, m->sample_rate_hz ? m->sample_rate_hz : 30000u);
    put16(h+32, capture->i_count); put16(h+34, capture->q_count); put16(h+36, capture->sz_count);
    uint16_t flags = (uint16_t)((capture->sample_time_valid ? 1u : 0u) |
        (capture->trigger_time_valid ? 2u : 0u) | (capture->trigger_velocity_detected_valid ? 4u : 0u) |
        (capture->i_valid ? 8u : 0u) | (capture->q_valid ? 16u : 0u) | (capture->valid ? 32u : 0u) |
        (capture->clipping_known ? 64u : 0u) | (capture->clipping_known && capture->clipped ? 128u : 0u) |
        (m->ball_present ? 256u : 0u) | (m->club_present ? 512u : 0u) |
        (m->spin_present ? 1024u : 0u) | (m->impact_transition_present ? 2048u : 0u));
    put16(h+38, flags);
    if (capture->sample_time_valid) putf64(h+40, capture->sample_time_s);
    if (capture->trigger_time_valid) putf64(h+48, capture->trigger_time_s);
    if (capture->sz_count) putf64(h+56, capture->sz_base_time_s);
    if (capture->trigger_velocity_detected_valid) putf64(h+64, capture->trigger_velocity_detected);
    put32(h+72, m->trigger_offset_us); h[76] = (uint8_t)capture->reason;
    h[77] = m->launch_evidence_omission; h[78] = m->shot_rejection; h[79] = m->spin_rejection;
    if (m->ball_present) { put16(h+80, m->ball_record); h[82] = m->ball_peak; put16(h+86, m->ball_bucket_count); putf64(h+88, m->ball_speed_mph); }
    if (m->club_present) { h[83] = m->club_peak; put16(h+84, m->club_record); putf64(h+96, m->club_speed_mph); }
    if (m->spin_present) { putf64(h+104, m->spin_rpm); putf32(h+112, m->spin_confidence); }
    put16(h+116, m->spin_window_count); put16(h+118, m->candidate_count);
    put16(h+120, m->threshold_tenths_mph); put16(h+122, m->trigger_magnitude);
    h[124] = m->power_reduction; h[125] = 1u;
    return true;
}

static uint8_t sample_byte(uint16_t sample, uint32_t index) { return (uint8_t)(sample >> (8u * index)); }
static uint8_t record_byte(const ops_sz_record_t *r, uint32_t index) {
    if (index < 4u) return (uint8_t)(r->time_offset_us >> (index * 8u));
    if (index == 4u) return r->speed_count;
    if (index == 5u) return r->magnitude_count;
    if (index == 6u) return r->unit;
    if (index == 7u) return r->flags;
    uint32_t relative = index - 8u;
    bool speed = relative < 20u;
    if (!speed) relative -= 20u;
    uint32_t slot = relative / 4u;
    if (slot >= (speed ? r->speed_count : r->magnitude_count)) return 0u;
    uint32_t bits; float value = speed ? r->speed[slot] : r->magnitude[slot];
    memcpy(&bits, &value, sizeof(bits));
    return (uint8_t)(bits >> (8u * (relative % 4u)));
}

bool ops_raw_capture_read(const ops_raw_capture_view_t *view, uint32_t offset, uint8_t *out, size_t length) {
    if (view == NULL || view->capture == NULL || (length != 0 && out == NULL) || offset > view->length || length > view->length - offset) return false;
    const ops_capture_t *capture = view->capture;
    const uint32_t iend = OPS_RAW_CAPTURE_HEADER_BYTES + 2u * (uint32_t)capture->i_count;
    const uint32_t qend = iend + 2u * (uint32_t)capture->q_count;
    for (size_t i = 0; i < length; ++i) {
        uint32_t n = offset + (uint32_t)i;
        if (n < OPS_RAW_CAPTURE_HEADER_BYTES) out[i] = view->header[n];
        else if (n < iend) { n -= OPS_RAW_CAPTURE_HEADER_BYTES; out[i] = sample_byte(capture->i[n/2u], n%2u); }
        else if (n < qend) { n -= iend; out[i] = sample_byte(capture->q[n/2u], n%2u); }
        else { n -= qend; out[i] = record_byte(&capture->sz[n/OPS_RAW_CAPTURE_RECORD_BYTES], n%OPS_RAW_CAPTURE_RECORD_BYTES); }
    }
    return true;
}

static uint32_t crc_update(uint32_t crc, const uint8_t *bytes, size_t length) {
    for (size_t i = 0; i < length; ++i) { crc ^= bytes[i]; for (unsigned b = 0; b < 8; ++b) crc = (crc >> 1) ^ (UINT32_C(0xedb88320) & (uint32_t)-(int32_t)(crc & 1u)); }
    return crc;
}
uint32_t ops_raw_crc32(const uint8_t *bytes, size_t length) { return crc_update(UINT32_MAX, bytes, length) ^ UINT32_MAX; }
uint32_t ops_raw_capture_crc32(const ops_raw_capture_view_t *view) {
    if (view == NULL || view->capture == NULL) return 0u;
    uint8_t bytes[128]; uint32_t crc = UINT32_MAX;
    for (uint32_t offset = 0; offset < view->length;) {
        size_t n = view->length - offset < sizeof(bytes) ? view->length - offset : sizeof(bytes);
        if (!ops_raw_capture_read(view, offset, bytes, n)) return 0u;
        crc = crc_update(crc, bytes, n); offset += (uint32_t)n;
    }
    return crc ^ UINT32_MAX;
}

void ops_raw_hold_init(ops_raw_hold_t *hold) {
    if (hold != NULL) memset(hold, 0, sizeof(*hold));
}
bool ops_raw_hold_set_enabled(ops_raw_hold_t *hold, bool enabled) {
    if (hold == NULL) return false;
    if (!enabled && hold->active) {
        hold->active = false; hold->view.capture = NULL; hold->state = OPS_RAW_HOLD_ABORTED;
    }
    hold->enabled = enabled;
    return true;
}
bool ops_raw_hold_begin(ops_raw_hold_t *hold, const ops_capture_t *capture,
                        const ops_raw_capture_metadata_t *metadata, uint64_t token, uint64_t now_us) {
    if (hold == NULL || !hold->enabled || hold->active || token == 0u || token == hold->last_released_token ||
        !ops_raw_capture_view_init(&hold->view, capture, metadata)) return false;
    hold->token = token; hold->started_us = now_us; hold->last_progress_us = now_us;
    hold->crc32 = ops_raw_capture_crc32(&hold->view); hold->active = true; hold->state = OPS_RAW_HOLD_AVAILABLE;
    return true;
}
bool ops_raw_hold_expire(ops_raw_hold_t *hold, uint64_t now_us) {
    if (hold == NULL || !hold->active) return false;
    if ((now_us >= hold->last_progress_us && now_us - hold->last_progress_us >= OPS_RAW_HOLD_IDLE_US) ||
        (now_us >= hold->started_us && now_us - hold->started_us >= OPS_RAW_HOLD_ABSOLUTE_US)) {
        hold->active = false; hold->enabled = false; hold->view.capture = NULL; hold->state = OPS_RAW_HOLD_TIMED_OUT;
        return true;
    }
    return false;
}
bool ops_raw_hold_touch(ops_raw_hold_t *hold, uint64_t token, uint64_t now_us) {
    if (hold == NULL || ops_raw_hold_expire(hold, now_us) || !hold->active || token != hold->token) return false;
    hold->last_progress_us = now_us; return true;
}
bool ops_raw_hold_release(ops_raw_hold_t *hold, uint64_t token) {
    if (hold == NULL || token == 0u) return false;
    if (!hold->active) return token == hold->last_released_token;
    if (hold->token != token) return false;
    hold->active = false; hold->last_released_token = token; hold->view.capture = NULL; hold->state = OPS_RAW_HOLD_RELEASED;
    return true;
}
