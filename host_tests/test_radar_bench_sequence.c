/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "radar_commands.h"

static void assert_fixed(const radar_bench_write_t *write,
                         const char *bytes) {
    size_t length = strlen(bytes);
    assert(write->kind == RADAR_BENCH_WRITE_FIXED);
    assert(write->data != NULL);
    assert(write->length == length);
    assert(memcmp(write->data, bytes, length) == 0);
}

static void test_bench_guard_order_and_slots(void) {
    size_t count = 0u;
    const radar_bench_write_t *writes = radar_bench_guard_writes(&count);
    assert(writes != NULL);
    assert(count == RADAR_BENCH_GUARD_WRITE_COUNT);

    assert_fixed(&writes[0], "PI");
    assert_fixed(&writes[1], "ST-90\r");
    assert_fixed(&writes[2], "GC");
    assert_fixed(&writes[3], "ST-90\r");
    assert_fixed(&writes[4], "S=30");
    assert_fixed(&writes[5], "\r");
    assert_fixed(&writes[6], "US");
    assert_fixed(&writes[7], "ST-200\r");
    assert(writes[8].kind == RADAR_BENCH_WRITE_DYNAMIC_P_USER);
    assert(writes[8].data == NULL);
    assert(writes[8].length == 0u);
    assert_fixed(&writes[9], "S(");
    assert_fixed(&writes[10], "X=2");
    assert_fixed(&writes[11], "\r");
    assert_fixed(&writes[12], "R-");
    assert(writes[13].kind == RADAR_BENCH_WRITE_DYNAMIC_R_GT_USER);
    assert(writes[13].data == NULL);
    assert(writes[13].length == 0u);
    assert_fixed(&writes[14], "\r");
    assert_fixed(&writes[15], "OJ");
    assert_fixed(&writes[16], "OM");
    assert_fixed(&writes[17], "W0");
    assert_fixed(&writes[18], "S#1");
    assert_fixed(&writes[19], "\r");
    assert_fixed(&writes[20], "SZ");

    assert(writes[1].data != writes[7].data);
    assert(writes[8].kind == RADAR_BENCH_WRITE_DYNAMIC_P_USER);
}

static void test_bench_queries_and_final_slots(void) {
    size_t count = 0u;
    const radar_bench_query_command_t *queries = radar_bench_queries(&count);
    assert(queries != NULL);
    assert(count == RADAR_BENCH_QUERY_COUNT);
    static const uint8_t expected[][2] = {
        {'?', 'V'}, {'U', '?'}, {'R', '?'}, {'?', '?'}, {'P', '?'},
    };
    for (size_t index = 0u; index < count; ++index) {
        assert(queries[index].query == (radar_bench_query_t)index);
        assert(queries[index].first == expected[index][0]);
        assert(queries[index].second == expected[index][1]);
        assert(queries[index].second != '\r');
    }

    const radar_bench_write_t *final = radar_bench_final_writes(&count);
    assert(final != NULL);
    assert(count == RADAR_BENCH_FINAL_WRITE_COUNT);
    assert(final[0].kind == RADAR_BENCH_WRITE_DYNAMIC_SM_USER);
    assert(final[1].kind == RADAR_BENCH_WRITE_DYNAMIC_ST_USER);
    assert(final[0].data == NULL && final[0].length == 0u);
    assert(final[1].data == NULL && final[1].length == 0u);
    assert(RADAR_BENCH_READY_DELAY_US == RADAR_SEQUENCE_ARM_READY_DELAY_US);
    assert(RADAR_BENCH_TAIL_DRAIN_LIMIT_MS == 1000u);
}

static void test_production_tables_remain_unchanged(void) {
    size_t arm_count = 0u;
    size_t rearm_count = 0u;
    const radar_sequence_write_t *arm = radar_sequence_arm_writes(&arm_count);
    const radar_sequence_write_t *rearm = radar_sequence_rearm_writes(&rearm_count);
    assert(arm_count == RADAR_SEQUENCE_ARM_WRITE_COUNT);
    assert(rearm_count == RADAR_SEQUENCE_REARM_WRITE_COUNT);
    assert(arm[1].length == 6u && memcmp(arm[1].data, "ST-50\r", 6u) == 0);
    assert(arm[6].length == 2u && memcmp(arm[6].data, "P0", 2u) == 0);
    assert(arm[11].length == 4u && memcmp(arm[11].data, "R>50", 4u) == 0);
    assert(arm[19].length == 6u && memcmp(arm[19].data, "SM100\r", 6u) == 0);
    assert(rearm[9].length == 4u && memcmp(rearm[9].data, "R>50", 4u) == 0);
    assert(rearm[17].length == 6u && memcmp(rearm[17].data, "SM100\r", 6u) == 0);
}

int main(void) {
    test_bench_guard_order_and_slots();
    test_bench_queries_and_final_slots();
    test_production_tables_remain_unchanged();
    puts("test_radar_bench_sequence: PASS");
    return 0;
}
