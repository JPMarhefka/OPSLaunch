/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "radar_commands.h"

static const uint8_t arm_pi[] = {'P', 'I'};
static const uint8_t arm_st_50_cr[] = {'S', 'T', '-', '5', '0', 0x0d};
static const uint8_t arm_gc[] = {'G', 'C'};
static const uint8_t arm_s_eq_30[] = {'S', '=', '3', '0'};
static const uint8_t arm_cr[] = {0x0d};
static const uint8_t arm_us[] = {'U', 'S'};
static const uint8_t arm_p0[] = {'P', '0'};
static const uint8_t arm_s_open[] = {'S', '('};
static const uint8_t arm_x_eq_2[] = {'X', '=', '2'};
static const uint8_t arm_r_minus[] = {'R', '-'};
static const uint8_t arm_r_gt_50[] = {'R', '>', '5', '0'};
static const uint8_t arm_oj[] = {'O', 'J'};
static const uint8_t arm_om[] = {'O', 'M'};
static const uint8_t arm_w0[] = {'W', '0'};
static const uint8_t arm_s_hash_1[] = {'S', '#', '1'};
static const uint8_t arm_sm_100_cr[] = {'S', 'M', '1', '0', '0', 0x0d};
static const uint8_t arm_sz[] = {'S', 'Z'};

static const radar_sequence_write_t arm_table[RADAR_SEQUENCE_ARM_WRITE_COUNT] = {
    {arm_pi, sizeof(arm_pi)},
    {arm_st_50_cr, sizeof(arm_st_50_cr)},
    {arm_gc, sizeof(arm_gc)},
    {arm_s_eq_30, sizeof(arm_s_eq_30)},
    {arm_cr, sizeof(arm_cr)},
    {arm_us, sizeof(arm_us)},
    {arm_p0, sizeof(arm_p0)},
    {arm_s_open, sizeof(arm_s_open)},
    {arm_x_eq_2, sizeof(arm_x_eq_2)},
    {arm_cr, sizeof(arm_cr)},
    {arm_r_minus, sizeof(arm_r_minus)},
    {arm_r_gt_50, sizeof(arm_r_gt_50)},
    {arm_cr, sizeof(arm_cr)},
    {arm_oj, sizeof(arm_oj)},
    {arm_om, sizeof(arm_om)},
    {arm_w0, sizeof(arm_w0)},
    {arm_s_hash_1, sizeof(arm_s_hash_1)},
    {arm_cr, sizeof(arm_cr)},
    {arm_st_50_cr, sizeof(arm_st_50_cr)},
    {arm_sm_100_cr, sizeof(arm_sm_100_cr)},
    {arm_sz, sizeof(arm_sz)},
};

static const radar_sequence_write_t rearm_table[RADAR_SEQUENCE_REARM_WRITE_COUNT] = {
    {arm_gc, sizeof(arm_gc)},
    {arm_s_eq_30, sizeof(arm_s_eq_30)},
    {arm_cr, sizeof(arm_cr)},
    {arm_us, sizeof(arm_us)},
    {arm_p0, sizeof(arm_p0)},
    {arm_s_open, sizeof(arm_s_open)},
    {arm_x_eq_2, sizeof(arm_x_eq_2)},
    {arm_cr, sizeof(arm_cr)},
    {arm_r_minus, sizeof(arm_r_minus)},
    {arm_r_gt_50, sizeof(arm_r_gt_50)},
    {arm_cr, sizeof(arm_cr)},
    {arm_oj, sizeof(arm_oj)},
    {arm_om, sizeof(arm_om)},
    {arm_w0, sizeof(arm_w0)},
    {arm_s_hash_1, sizeof(arm_s_hash_1)},
    {arm_cr, sizeof(arm_cr)},
    {arm_st_50_cr, sizeof(arm_st_50_cr)},
    {arm_sm_100_cr, sizeof(arm_sm_100_cr)},
    {arm_sz, sizeof(arm_sz)},
};

const radar_sequence_write_t *radar_sequence_arm_writes(size_t *count) {
    if (count != NULL)
        *count = RADAR_SEQUENCE_ARM_WRITE_COUNT;
    return arm_table;
}

const radar_sequence_write_t *radar_sequence_rearm_writes(size_t *count) {
    if (count != NULL)
        *count = RADAR_SEQUENCE_REARM_WRITE_COUNT;
    return rearm_table;
}

static const uint8_t bench_pi[] = {'P', 'I'};
static const uint8_t bench_st_90_cr[] = {'S', 'T', '-', '9', '0', 0x0d};
static const uint8_t bench_gc[] = {'G', 'C'};
static const uint8_t bench_s_eq_30[] = {'S', '=', '3', '0'};
static const uint8_t bench_cr[] = {0x0d};
static const uint8_t bench_us[] = {'U', 'S'};
static const uint8_t bench_st_200_cr[] = {'S', 'T', '-', '2', '0', '0', 0x0d};
static const uint8_t bench_s_open[] = {'S', '('};
static const uint8_t bench_x_eq_2[] = {'X', '=', '2'};
static const uint8_t bench_r_minus[] = {'R', '-'};
static const uint8_t bench_oj[] = {'O', 'J'};
static const uint8_t bench_om[] = {'O', 'M'};
static const uint8_t bench_w0[] = {'W', '0'};
static const uint8_t bench_s_hash_1[] = {'S', '#', '1'};
static const uint8_t bench_sz[] = {'S', 'Z'};

static const radar_bench_write_t bench_guard_table[RADAR_BENCH_GUARD_WRITE_COUNT] = {
    {RADAR_BENCH_WRITE_FIXED, bench_pi, sizeof(bench_pi)},
    {RADAR_BENCH_WRITE_FIXED, bench_st_90_cr, sizeof(bench_st_90_cr)},
    {RADAR_BENCH_WRITE_FIXED, bench_gc, sizeof(bench_gc)},
    {RADAR_BENCH_WRITE_FIXED, bench_st_90_cr, sizeof(bench_st_90_cr)},
    {RADAR_BENCH_WRITE_FIXED, bench_s_eq_30, sizeof(bench_s_eq_30)},
    {RADAR_BENCH_WRITE_FIXED, bench_cr, sizeof(bench_cr)},
    {RADAR_BENCH_WRITE_FIXED, bench_us, sizeof(bench_us)},
    {RADAR_BENCH_WRITE_FIXED, bench_st_200_cr, sizeof(bench_st_200_cr)},
    {RADAR_BENCH_WRITE_DYNAMIC_P_USER, NULL, 0u},
    {RADAR_BENCH_WRITE_FIXED, bench_s_open, sizeof(bench_s_open)},
    {RADAR_BENCH_WRITE_FIXED, bench_x_eq_2, sizeof(bench_x_eq_2)},
    {RADAR_BENCH_WRITE_FIXED, bench_cr, sizeof(bench_cr)},
    {RADAR_BENCH_WRITE_FIXED, bench_r_minus, sizeof(bench_r_minus)},
    {RADAR_BENCH_WRITE_DYNAMIC_R_GT_USER, NULL, 0u},
    {RADAR_BENCH_WRITE_FIXED, bench_cr, sizeof(bench_cr)},
    {RADAR_BENCH_WRITE_FIXED, bench_oj, sizeof(bench_oj)},
    {RADAR_BENCH_WRITE_FIXED, bench_om, sizeof(bench_om)},
    {RADAR_BENCH_WRITE_FIXED, bench_w0, sizeof(bench_w0)},
    {RADAR_BENCH_WRITE_FIXED, bench_s_hash_1, sizeof(bench_s_hash_1)},
    {RADAR_BENCH_WRITE_FIXED, bench_cr, sizeof(bench_cr)},
    {RADAR_BENCH_WRITE_FIXED, bench_sz, sizeof(bench_sz)},
};

static const radar_bench_write_t bench_final_table[RADAR_BENCH_FINAL_WRITE_COUNT] = {
    {RADAR_BENCH_WRITE_DYNAMIC_SM_USER, NULL, 0u},
    {RADAR_BENCH_WRITE_DYNAMIC_ST_USER, NULL, 0u},
};

static const radar_bench_query_command_t bench_query_table[RADAR_BENCH_QUERY_COUNT] = {
    {RADAR_BENCH_QUERY_VERSION, '?', 'V'},
    {RADAR_BENCH_QUERY_UNITS, 'U', '?'},
    {RADAR_BENCH_QUERY_RANGE, 'R', '?'},
    {RADAR_BENCH_QUERY_MODULE, '?', '?'},
    {RADAR_BENCH_QUERY_POWER, 'P', '?'},
};

const radar_bench_write_t *radar_bench_guard_writes(size_t *count) {
    if (count != NULL)
        *count = RADAR_BENCH_GUARD_WRITE_COUNT;
    return bench_guard_table;
}

const radar_bench_write_t *radar_bench_final_writes(size_t *count) {
    if (count != NULL)
        *count = RADAR_BENCH_FINAL_WRITE_COUNT;
    return bench_final_table;
}

const radar_bench_query_command_t *radar_bench_queries(size_t *count) {
    if (count != NULL)
        *count = RADAR_BENCH_QUERY_COUNT;
    return bench_query_table;
}
