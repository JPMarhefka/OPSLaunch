/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ota_policy.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>

static void set_reason(ota_policy_t *policy, ota_policy_reason_t reason,
                       const char *text, ota_policy_state_t state) {
    policy->reason = reason;
    policy->state = state;
    (void)snprintf(policy->reason_text, sizeof(policy->reason_text), "%s", text);
}

static bool parse_version(const char *version, unsigned *major, unsigned *minor,
                          unsigned *patch) {
    if (version == NULL || major == NULL || minor == NULL || patch == NULL ||
        version[0] == '\0')
        return false;
    unsigned parsed_major = 0u;
    unsigned parsed_minor = 0u;
    unsigned parsed_patch = 0u;
    int consumed = 0;
    if (sscanf(version, "%u.%u.%u%n", &parsed_major, &parsed_minor,
               &parsed_patch, &consumed) != 3 || version[consumed] != '\0')
        return false;
    *major = parsed_major;
    *minor = parsed_minor;
    *patch = parsed_patch;
    return true;
}

static int compare_version(const char *left, const char *right) {
    unsigned left_major, left_minor, left_patch;
    unsigned right_major, right_minor, right_patch;
    if (!parse_version(left, &left_major, &left_minor, &left_patch) ||
        !parse_version(right, &right_major, &right_minor, &right_patch))
        return 0;
    if (left_major != right_major)
        return left_major < right_major ? -1 : 1;
    if (left_minor != right_minor)
        return left_minor < right_minor ? -1 : 1;
    if (left_patch != right_patch)
        return left_patch < right_patch ? -1 : 1;
    return 0;
}

void ota_policy_init(ota_policy_t *policy) {
    if (policy == NULL)
        return;
    memset(policy, 0, sizeof(*policy));
    policy->mode = OTA_POLICY_NORMAL;
    policy->state = OTA_POLICY_IDLE;
}

bool ota_policy_validate_url(const char *url) {
    if (url == NULL || strlen(url) == 0u || strlen(url) > OTA_POLICY_MAX_URL)
        return false;
    if (strncmp(url, "https://", 8u) != 0)
        return false;
    for (const char *character = url; *character != '\0'; ++character) {
        if (isspace((unsigned char)*character))
            return false;
    }
    const char *host = url + 8u;
    const char *cursor = host;
    if (*host == '\0' || *host == '/' || *host == '?' || *host == '#')
        return false;
    while (*cursor != '\0' && *cursor != '/' && *cursor != '?' && *cursor != '#') {
        if (*cursor == '@' || isspace((unsigned char)*cursor))
            return false;
        ++cursor;
    }
    if (cursor == host)
        return false;
    return true;
}

bool ota_policy_validate_sha256(const char *sha256) {
    if (sha256 == NULL || strlen(sha256) != 64u)
        return false;
    for (size_t i = 0u; i < 64u; ++i) {
        if (!isxdigit((unsigned char)sha256[i]))
            return false;
    }
    return true;
}

bool ota_policy_validate_upgrade(const char *current_version,
                                 const char *target_version) {
    if (!parse_version(current_version, &(unsigned){0u}, &(unsigned){0u},
                       &(unsigned){0u}) ||
        !parse_version(target_version, &(unsigned){0u}, &(unsigned){0u},
                       &(unsigned){0u}))
        return false;
    return compare_version(target_version, current_version) > 0;
}

static bool version_valid(const char *version) {
    unsigned major, minor, patch;
    return parse_version(version, &major, &minor, &patch);
}

bool ota_policy_enter(ota_policy_t *policy) {
    if (policy == NULL || policy->mode != OTA_POLICY_NORMAL)
        return false;
    policy->mode = OTA_POLICY_MAINTENANCE;
    policy->state = OTA_POLICY_IDLE;
    policy->reason = OTA_POLICY_REASON_NONE;
    policy->reason_text[0] = '\0';
    return true;
}

bool ota_policy_exit(ota_policy_t *policy) {
    if (policy == NULL || policy->mode != OTA_POLICY_MAINTENANCE)
        return false;
    policy->mode = OTA_POLICY_NORMAL;
    if (policy->state == OTA_POLICY_DOWNLOADING ||
        policy->state == OTA_POLICY_VERIFYING ||
        policy->state == OTA_POLICY_PENDING_HEALTH ||
        policy->state == OTA_POLICY_ROLLBACK_REQUESTED)
        set_reason(policy, OTA_POLICY_REASON_EXIT_MAINTENANCE,
                   "maintenance_exit", OTA_POLICY_ROLLBACK_REQUESTED);
    else {
        policy->state = OTA_POLICY_IDLE;
        return true;
    }
    return false;
}

bool ota_policy_request(ota_policy_t *policy, const char *url,
                        const char *current_version,
                        const char *target_version,
                        const char *expected_sha256) {
    if (policy == NULL || policy->mode != OTA_POLICY_MAINTENANCE) {
        if (policy != NULL)
            set_reason(policy, OTA_POLICY_REASON_INVALID_MODE, "maintenance_required",
                       OTA_POLICY_FAILED);
        return false;
    }
    if (!ota_policy_validate_url(url)) {
        set_reason(policy, OTA_POLICY_REASON_INVALID_URL, "invalid_https_url",
                   OTA_POLICY_FAILED);
        return false;
    }
    if (!ota_policy_validate_sha256(expected_sha256)) {
        set_reason(policy, OTA_POLICY_REASON_INVALID_HASH, "invalid_sha256",
                   OTA_POLICY_FAILED);
        return false;
    }
    if (!version_valid(current_version) || !version_valid(target_version)) {
        set_reason(policy, OTA_POLICY_REASON_INVALID_VERSION, "invalid_version",
                   OTA_POLICY_FAILED);
        return false;
    }
    if (!ota_policy_validate_upgrade(current_version, target_version)) {
        set_reason(policy, OTA_POLICY_REASON_DOWNGRADE, "downgrade_rejected",
                   OTA_POLICY_FAILED);
        return false;
    }
    (void)snprintf(policy->target_version, sizeof(policy->target_version), "%s",
                   target_version);
    (void)snprintf(policy->url, sizeof(policy->url), "%s", url);
    (void)snprintf(policy->expected_sha256, sizeof(policy->expected_sha256), "%s",
                   expected_sha256);
    policy->health_gates = 0u;
    policy->health_started_us = 0u;
    policy->health_boot_started_us = 0u;
    policy->reason = OTA_POLICY_REASON_NONE;
    policy->reason_text[0] = '\0';
    policy->state = OTA_POLICY_REQUESTED;
    return true;
}

bool ota_policy_begin_download(ota_policy_t *policy) {
    if (policy == NULL || policy->mode != OTA_POLICY_MAINTENANCE ||
        policy->state != OTA_POLICY_REQUESTED)
        return false;
    policy->state = OTA_POLICY_DOWNLOADING;
    return true;
}

bool ota_policy_verify_hash(ota_policy_t *policy, const char *actual_sha256) {
    if (policy == NULL || policy->state != OTA_POLICY_DOWNLOADING ||
        !ota_policy_validate_sha256(actual_sha256)) {
        if (policy != NULL)
            set_reason(policy, OTA_POLICY_REASON_HASH_MISMATCH, "hash_mismatch",
                       OTA_POLICY_FAILED);
        return false;
    }
    for (size_t i = 0u; i < 64u; ++i) {
        if (tolower((unsigned char)policy->expected_sha256[i]) !=
            tolower((unsigned char)actual_sha256[i])) {
            set_reason(policy, OTA_POLICY_REASON_HASH_MISMATCH, "hash_mismatch",
                       OTA_POLICY_FAILED);
            return false;
        }
    }
    policy->state = OTA_POLICY_VERIFYING;
    policy->health_gates = 0u;
    policy->health_boot_started_us = 0u;
    return true;
}

bool ota_policy_set_health_gate(ota_policy_t *policy,
                                ota_policy_health_gate_t gate,
                                bool healthy,
                                uint64_t now_us) {
    if (policy == NULL || (policy->state != OTA_POLICY_VERIFYING &&
                           policy->state != OTA_POLICY_PENDING_HEALTH) ||
        gate == 0u || (gate & (ota_policy_health_gate_t)~OTA_POLICY_HEALTH_ALL) != 0u)
        return false;
    if (healthy)
        policy->health_gates |= (uint8_t)gate;
    else {
        policy->health_gates &= (uint8_t)~gate;
        policy->health_started_us = 0u;
        set_reason(policy, OTA_POLICY_REASON_HEALTH_GATE, "health_gate_false",
                   OTA_POLICY_ROLLBACK_REQUESTED);
        return true;
    }
    if (policy->health_boot_started_us == 0u)
        policy->health_boot_started_us = now_us;
    if ((policy->health_gates & OTA_POLICY_HEALTH_PRE_SOAK) ==
            OTA_POLICY_HEALTH_PRE_SOAK &&
        policy->health_started_us == 0u)
        policy->health_started_us = now_us;
    policy->state = OTA_POLICY_PENDING_HEALTH;
    return true;
}

void ota_policy_record_fatal(ota_policy_t *policy, const char *reason) {
    if (policy == NULL)
        return;
    set_reason(policy, OTA_POLICY_REASON_FATAL_DIAGNOSTIC,
               reason == NULL ? "fatal_diagnostic" : reason,
               OTA_POLICY_ROLLBACK_REQUESTED);
}

void ota_policy_record_failure(ota_policy_t *policy,
                               ota_policy_reason_t reason,
                               const char *reason_text) {
    if (policy == NULL)
        return;
    set_reason(policy, reason, reason_text == NULL ? "ota_failure" : reason_text,
               OTA_POLICY_FAILED);
}

bool ota_policy_tick(ota_policy_t *policy, uint64_t now_us) {
    if (policy == NULL || (policy->state != OTA_POLICY_VERIFYING &&
                           policy->state != OTA_POLICY_PENDING_HEALTH))
        return false;
    if (policy->health_boot_started_us != 0u &&
        now_us >= policy->health_boot_started_us &&
        now_us - policy->health_boot_started_us >= OTA_POLICY_HEALTH_TIMEOUT_US) {
        set_reason(policy, OTA_POLICY_REASON_HEALTH_TIMEOUT, "health_timeout",
                   OTA_POLICY_ROLLBACK_REQUESTED);
        return true;
    }
    if (policy->state != OTA_POLICY_PENDING_HEALTH ||
        (policy->health_gates & OTA_POLICY_HEALTH_PRE_SOAK) !=
            OTA_POLICY_HEALTH_PRE_SOAK || policy->health_started_us == 0u ||
        now_us < policy->health_started_us ||
        now_us - policy->health_started_us < OTA_POLICY_SOAK_US)
        return false;
    policy->health_gates |= OTA_POLICY_HEALTH_SOAK_COMPLETE;
    policy->state = OTA_POLICY_VALIDATED;
    return true;
}

bool ota_policy_wifi_allowed(const ota_policy_t *policy) {
    return policy != NULL && policy->mode == OTA_POLICY_MAINTENANCE;
}

const char *ota_policy_reason_text(const ota_policy_t *policy) {
    return policy == NULL ? "invalid_policy" : policy->reason_text;
}
