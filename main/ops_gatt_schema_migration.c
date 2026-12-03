/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_gatt_schema_migration.h"

#include <stddef.h>

static ops_gatt_schema_migration_result_t result_for(uint32_t stored_version) {
    ops_gatt_schema_migration_result_t result = {
        .kind = OPS_GATT_SCHEMA_NOT_NEEDED,
        .stored_version = stored_version,
        .current_version = OPS_GATT_SCHEMA_CURRENT_VERSION,
    };
    return result;
}

ops_gatt_schema_migration_result_t ops_gatt_schema_arm(
    uint32_t stored_version, void *context, ops_gatt_schema_signal_fn signal) {
    ops_gatt_schema_migration_result_t result = result_for(stored_version);
    if (stored_version >= result.current_version)
        return result;

    result.signal_attempted = true;
    if (signal == NULL || !signal(context)) {
        result.kind = OPS_GATT_SCHEMA_RETRY_PENDING;
        return result;
    }
    result.signal_succeeded = true;
    result.kind = OPS_GATT_SCHEMA_RETRY_PENDING;
    return result;
}

ops_gatt_schema_migration_result_t ops_gatt_schema_persist(
    uint32_t stored_version, bool signal_succeeded, bool peer_proof,
    void *context, ops_gatt_schema_persist_fn persist) {
    ops_gatt_schema_migration_result_t result = result_for(stored_version);
    if (stored_version >= result.current_version)
        return result;
    if (!signal_succeeded || !peer_proof) {
        result.kind = OPS_GATT_SCHEMA_RETRY_PENDING;
        return result;
    }
    result.persist_attempted = true;
    if (persist == NULL || !persist(context, result.current_version)) {
        result.kind = OPS_GATT_SCHEMA_RETRY_PENDING;
        return result;
    }
    result.persist_succeeded = true;
    result.kind = OPS_GATT_SCHEMA_SIGNALED_AND_PERSISTED;
    return result;
}

const char *ops_gatt_schema_result_name(ops_gatt_schema_result_kind_t kind) {
    switch (kind) {
    case OPS_GATT_SCHEMA_NOT_NEEDED:
        return "not-needed";
    case OPS_GATT_SCHEMA_SIGNALED_AND_PERSISTED:
        return "signaled-and-persisted";
    case OPS_GATT_SCHEMA_RETRY_PENDING:
        return "retry-pending";
    default:
        return "retry-pending";
    }
}
