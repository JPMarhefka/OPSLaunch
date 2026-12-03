/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_OPS_GATT_SCHEMA_MIGRATION_H
#define OPSLAUNCH_OPS_GATT_SCHEMA_MIGRATION_H

#include <stdbool.h>
#include <stdint.h>

#define OPS_GATT_SCHEMA_CURRENT_VERSION 2u

typedef enum {
    OPS_GATT_SCHEMA_NOT_NEEDED = 0,
    OPS_GATT_SCHEMA_SIGNALED_AND_PERSISTED,
    OPS_GATT_SCHEMA_RETRY_PENDING,
} ops_gatt_schema_result_kind_t;

typedef bool (*ops_gatt_schema_signal_fn)(void *context);
typedef bool (*ops_gatt_schema_persist_fn)(void *context, uint32_t version);

typedef struct {
    ops_gatt_schema_result_kind_t kind;
    uint32_t stored_version;
    uint32_t current_version;
    bool signal_attempted;
    bool signal_succeeded;
    bool persist_attempted;
    bool persist_succeeded;
} ops_gatt_schema_migration_result_t;

ops_gatt_schema_migration_result_t ops_gatt_schema_arm(
    uint32_t stored_version, void *context, ops_gatt_schema_signal_fn signal);
ops_gatt_schema_migration_result_t ops_gatt_schema_persist(
    uint32_t stored_version, bool signal_succeeded, bool peer_proof,
    void *context, ops_gatt_schema_persist_fn persist);
const char *ops_gatt_schema_result_name(ops_gatt_schema_result_kind_t kind);

#endif /* OPSLAUNCH_OPS_GATT_SCHEMA_MIGRATION_H */
