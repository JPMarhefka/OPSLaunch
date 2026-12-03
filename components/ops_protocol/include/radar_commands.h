/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef RADAR_COMMANDS_H
#define RADAR_COMMANDS_H

#include <stddef.h>
#include <stdint.h>

#include "radar_sequence.h"

/* The guarded bench profile is a startup-only experiment.  Its immutable
 * command representation is separate from the production arm/rearm tables so
 * the normal control path cannot accidentally inherit the guard values. */
#define RADAR_BENCH_GUARD_WRITE_COUNT 21u
#define RADAR_BENCH_FINAL_WRITE_COUNT 2u
#define RADAR_BENCH_QUERY_COUNT 5u
#define RADAR_BENCH_TAIL_DRAIN_LIMIT_MS 1000u
#define RADAR_BENCH_READY_DELAY_US RADAR_SEQUENCE_ARM_READY_DELAY_US

_Static_assert(RADAR_BENCH_READY_DELAY_US == 300000u,
               "bench profile must retain the production arm ready delay");

typedef enum {
    RADAR_BENCH_WRITE_FIXED = 0,
    /* The caller supplies the current user R> threshold. */
    RADAR_BENCH_WRITE_DYNAMIC_R_GT_USER,
    /* The caller supplies the current user SM magnitude and CR framing. */
    RADAR_BENCH_WRITE_DYNAMIC_SM_USER,
    /* The caller supplies the current live ST threshold and CR framing. */
    RADAR_BENCH_WRITE_DYNAMIC_ST_USER,
    /* The caller supplies the current user P reduction without CR framing. */
    RADAR_BENCH_WRITE_DYNAMIC_P_USER,
} radar_bench_write_kind_t;

typedef struct {
    radar_bench_write_kind_t kind;
    const uint8_t *data;
    size_t length;
} radar_bench_write_t;

typedef enum {
    RADAR_BENCH_QUERY_VERSION = 0,
    RADAR_BENCH_QUERY_UNITS,
    RADAR_BENCH_QUERY_RANGE,
    RADAR_BENCH_QUERY_MODULE,
    RADAR_BENCH_QUERY_POWER,
} radar_bench_query_t;

typedef struct {
    radar_bench_query_t query;
    uint8_t first;
    uint8_t second;
} radar_bench_query_command_t;

/* Guard writes run before the bounded tail drain and five fixed queries. */
const radar_bench_write_t *radar_bench_guard_writes(size_t *count);

/* Final live writes run after all queries and before the normal fill wait. */
const radar_bench_write_t *radar_bench_final_writes(size_t *count);

const radar_bench_query_command_t *radar_bench_queries(size_t *count);

#endif /* RADAR_COMMANDS_H */
