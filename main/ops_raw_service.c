/* SPDX-License-Identifier: AGPL-3.0-or-later */
#include "ops_raw_service.h"
#include <string.h>

static uint32_t get32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8u | (uint32_t)p[2] << 16u | (uint32_t)p[3] << 24u; }
static uint64_t get64(const uint8_t *p) { return (uint64_t)get32(p) | (uint64_t)get32(p+4) << 32u; }
void ops_raw_service_init(ops_raw_service_t *service, uint64_t nonce) {
    if (service == NULL) return;
    memset(service, 0, sizeof(*service)); service->nonce = nonce;
}
bool ops_raw_service_begin(ops_raw_service_t *service, const ops_capture_t *capture,
                           const ops_raw_capture_metadata_t *metadata, uint64_t now_us) {
    if (service == NULL || service->nonce == 0u || service->counter == UINT32_MAX) return false;
    uint64_t token = service->nonce + (uint64_t)++service->counter;
    if (token == 0u) {
        if (service->counter == UINT32_MAX) return false;
        token = service->nonce + (uint64_t)++service->counter;
    }
    if (!ops_raw_hold_begin(&service->hold, capture, metadata, token, now_us)) return false;
    service->next_offset = 0u; service->last_offset_valid = false;
    return true;
}
static void fill_current(const ops_raw_service_t *service, ops_raw_reply_t *reply) {
    const ops_raw_hold_t *h = &service->hold;
    reply->enabled = h->enabled; reply->state = (uint8_t)h->state; reply->version = 1u;
    if (!h->active) return;
    reply->token = h->token; reply->sequence = get32(h->view.header + 12u);
    reply->completed_at_us = get64(h->view.header + 16u); reply->total = h->view.length; reply->crc32 = h->crc32;
}
bool ops_raw_service_prepare(ops_raw_service_t *s, const ops_raw_request_t *r, uint64_t now_us, ops_raw_reply_t *out) {
    if (s == NULL || r == NULL || out == NULL || r->op > OPS_RAW_RELEASE) return false;
    (void)ops_raw_hold_expire(&s->hold, now_us);
    memset(out, 0, sizeof(*out)); out->op = r->op; out->status = OPS_RAW_OK; fill_current(s, out);
    switch (r->op) {
    case OPS_RAW_QUERY:
        if (!s->hold.enabled) out->status = s->hold.state == OPS_RAW_HOLD_TIMED_OUT ? OPS_RAW_TIMED_OUT :
            s->hold.state == OPS_RAW_HOLD_ABORTED ? OPS_RAW_ABORTED : OPS_RAW_DISABLED;
        break;
    case OPS_RAW_SET_MODE:
        out->enabled = r->enabled;
        if (!r->enabled) { out->token = 0u; out->state = s->hold.active ? OPS_RAW_HOLD_ABORTED : OPS_RAW_HOLD_IDLE; }
        break;
    case OPS_RAW_READ:
        if (!s->hold.active || r->token != s->hold.token) { out->status = OPS_RAW_STALE; break; }
        if (r->offset >= s->hold.view.length || (r->offset != s->next_offset &&
            (!s->last_offset_valid || r->offset != s->last_offset))) { out->status = OPS_RAW_INVALID; break; }
        out->offset = r->offset;
        out->chunk_length = (uint16_t)(s->hold.view.length - r->offset < OPS_RAW_CAPTURE_CHUNK_BYTES ?
                                       s->hold.view.length - r->offset : OPS_RAW_CAPTURE_CHUNK_BYTES);
        if (!ops_raw_capture_read(&s->hold.view, r->offset, out->chunk, out->chunk_length)) return false;
        out->state = OPS_RAW_HOLD_DOWNLOADING;
        break;
    case OPS_RAW_RELEASE:
        if ((s->hold.active && r->token == s->hold.token) ||
            (!s->hold.active && r->token != 0u && r->token == s->hold.last_released_token)) {
            out->state = OPS_RAW_HOLD_RELEASED; out->token = 0u;
        } else out->status = OPS_RAW_STALE;
        break;
    default: return false;
    }
    return true;
}
bool ops_raw_service_commit(ops_raw_service_t *s, const ops_raw_request_t *r, uint64_t now_us) {
    if (s == NULL || r == NULL) return false;
    switch (r->op) {
    case OPS_RAW_QUERY:
        return !s->hold.active || ops_raw_hold_touch(&s->hold, s->hold.token, now_us);
    case OPS_RAW_SET_MODE: return ops_raw_hold_set_enabled(&s->hold, r->enabled);
    case OPS_RAW_READ:
        if (!ops_raw_hold_touch(&s->hold, r->token, now_us)) return false;
        if (r->offset == s->next_offset && r->offset < s->hold.view.length) {
            uint32_t remaining = s->hold.view.length - r->offset;
            s->last_offset = r->offset; s->last_offset_valid = true;
            s->next_offset += remaining < OPS_RAW_CAPTURE_CHUNK_BYTES ? remaining : OPS_RAW_CAPTURE_CHUNK_BYTES;
        } else if (!s->last_offset_valid || r->offset != s->last_offset) return false;
        s->hold.state = OPS_RAW_HOLD_DOWNLOADING;
        return true;
    case OPS_RAW_RELEASE: return ops_raw_hold_release(&s->hold, r->token);
    default: return false;
    }
}

static void put16(uint8_t *p, uint16_t v) { p[0]=(uint8_t)v; p[1]=(uint8_t)(v>>8u); }
static void put32(uint8_t *p, uint32_t v) { for (unsigned i=0; i<4u; ++i) p[i]=(uint8_t)(v>>(8u*i)); }
static void put64(uint8_t *p, uint64_t v) { for (unsigned i=0; i<8u; ++i) p[i]=(uint8_t)(v>>(8u*i)); }
bool ops_raw_service_parse_request(const ops_ble_message_view_t *message, ops_raw_request_t *request) {
    if (message == NULL || request == NULL || message->message_type != OPS_BLE_MSG_RAW_CAPTURE_REQUEST ||
        ops_ble_validate_schema(message) != OPS_BLE_OK) return false;
    memset(request, 0, sizeof(*request)); ops_ble_tlv_view_t f;
    if (ops_ble_find_tlv(message, 1u, &f) != OPS_BLE_OK) return false;
    request->op = f.value[0];
    if (request->op == OPS_RAW_SET_MODE) {
        (void)ops_ble_find_tlv(message, 4u, &f); request->enabled = f.value[0] != 0u;
    } else if (request->op == OPS_RAW_READ || request->op == OPS_RAW_RELEASE) {
        (void)ops_ble_find_tlv(message, 2u, &f); request->token = get64(f.value);
        if (request->op == OPS_RAW_READ) { (void)ops_ble_find_tlv(message, 3u, &f); request->offset = get32(f.value); }
    }
    return true;
}
bool ops_raw_service_encode_reply(const ops_raw_reply_t *r, uint32_t sequence,
                                  uint8_t *output, size_t capacity, size_t *length) {
    if (r == NULL || output == NULL || length == NULL || r->chunk_length > OPS_RAW_CAPTURE_CHUNK_BYTES) return false;
    uint8_t enabled=(uint8_t)r->enabled, token[8], capture_sequence[4], timestamp[8], total[4], crc[4], offset[4], version[2];
    put64(token,r->token); put32(capture_sequence,r->sequence); put64(timestamp,r->completed_at_us);
    put32(total,r->total); put32(crc,r->crc32); put32(offset,r->offset); put16(version,r->version);
    const ops_ble_field_t fields[] = {
        {1u,OPS_BLE_WIRE_U8,1u,&r->op}, {2u,OPS_BLE_WIRE_U8,1u,&r->status},
        {3u,OPS_BLE_WIRE_BOOL,1u,&enabled}, {4u,OPS_BLE_WIRE_U64,8u,token},
        {5u,OPS_BLE_WIRE_U32,4u,capture_sequence}, {6u,OPS_BLE_WIRE_U64,8u,timestamp},
        {7u,OPS_BLE_WIRE_U32,4u,total}, {8u,OPS_BLE_WIRE_U32,4u,crc},
        {9u,OPS_BLE_WIRE_U32,4u,offset}, {10u,OPS_BLE_WIRE_BYTES,r->chunk_length,r->chunk},
        {11u,OPS_BLE_WIRE_U8,1u,&r->state}, {12u,OPS_BLE_WIRE_U16,2u,version}
    };
    return ops_ble_encode(OPS_BLE_MSG_RAW_CAPTURE_REPLY,0u,sequence,fields,12u,output,capacity,length) == OPS_BLE_OK;
}

ops_raw_release_result_t ops_raw_release_safely(const ops_raw_release_hooks_t *hooks,
                                               void *context, bool should_rearm) {
    if (hooks == NULL || hooks->pause == NULL || hooks->release_capture == NULL ||
        hooks->resume == NULL || (should_rearm && hooks->rearm == NULL)) return OPS_RAW_RELEASE_PAUSE_FAILED;
    if (!hooks->pause(context)) return OPS_RAW_RELEASE_PAUSE_FAILED;
    bool released = hooks->release_capture(context);
    bool rearmed = released && (!should_rearm || hooks->rearm(context));
    bool resumed = hooks->resume(context);
    if (!resumed) return OPS_RAW_RELEASE_RESUME_FAILED;
    if (!released) return OPS_RAW_RELEASE_CAPTURE_FAILED;
    return rearmed ? OPS_RAW_RELEASE_COMPLETE : OPS_RAW_RELEASE_REARM_FAILED;
}
