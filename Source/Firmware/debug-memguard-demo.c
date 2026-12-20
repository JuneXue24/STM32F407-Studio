/* v0.29.1 内存越界与栈溢出可控演示固件（Cortex-M4, DWARF-4）
 * 提供三组受控场景（通过 g_memguard_scenario 选择）：
 *   1 = 写入已知缓冲区 g_guarded_buf 的最后一个合法字节（索引 15），前后预留哨兵保持完整
 *   2 = 从 g_guarded_buf 末尾跨边界写入 4 字节，侵入紧邻的预留尾部哨兵 g_sentinel_tail
 *   3 = 模拟任务栈 g_task_stack 压栈逼近上限（剩余 <= 15%），触及接近上限告警而不越过底限
 * 同时保留无对象边界元数据的 g_heap_pool 用于验证「未知堆对象边界 -> 无法判断」。
 */
#include <stdint.h>

#define MEMGUARD_MAGIC 0x4D475244u /* "MGRD" */

volatile uint32_t g_memguard_scenario;
volatile uint32_t g_memguard_record[16];

/* 明确预留的前后哨兵测试区 + 被保护的 16 字节缓冲区 */
volatile uint32_t g_sentinel_head[4];
volatile uint8_t  g_guarded_buf[16];
volatile uint32_t g_sentinel_tail[4];

/* 任务栈保护哨兵 + 256 字节模拟任务栈（向下生长） */
volatile uint32_t g_task_stack_guard[4];
volatile uint32_t g_task_stack[64];

/* 无对象边界元数据的动态堆模拟区 */
volatile uint32_t g_heap_pool[64];

__attribute__((noinline))
void init_memguard_zones(void) {
    for (uint32_t i = 0; i < 4u; i++) {
        g_sentinel_head[i] = 0xA5A55A5Au;
    }
    for (uint32_t i = 0; i < 16u; i++) {
        g_guarded_buf[i] = (uint8_t)(0x10u + i);
    }
    for (uint32_t i = 0; i < 4u; i++) {
        g_sentinel_tail[i] = 0xDEADBEEFu;
        g_task_stack_guard[i] = 0xCAFEBABEu;
    }
    for (uint32_t i = 0; i < 64u; i++) {
        g_task_stack[i] = 0xA5A5A5A5u;
        g_heap_pool[i] = 0u;
    }
    g_memguard_record[0] = MEMGUARD_MAGIC;
    g_memguard_record[1] = g_memguard_scenario;
    g_memguard_record[2] = (uint32_t)(uintptr_t)&g_guarded_buf[0];
    g_memguard_record[3] = (uint32_t)sizeof(g_guarded_buf);
    g_memguard_record[4] = (uint32_t)(uintptr_t)&g_sentinel_head[0];
    g_memguard_record[5] = (uint32_t)(uintptr_t)&g_sentinel_tail[0];
    g_memguard_record[6] = (uint32_t)(uintptr_t)&g_task_stack[0];
    g_memguard_record[7] = (uint32_t)sizeof(g_task_stack);
    g_memguard_record[8] = (uint32_t)(uintptr_t)&g_task_stack_guard[0];
    g_memguard_record[9] = (uint32_t)(uintptr_t)&g_heap_pool[0];
    g_memguard_record[10] = (uint32_t)sizeof(g_heap_pool);
    g_memguard_record[11] = 0u; /* last_write_addr */
    g_memguard_record[12] = 0u; /* last_write_len */
    g_memguard_record[13] = (uint32_t)(uintptr_t)&g_task_stack[63]; /* simulated_task_sp */
    g_memguard_record[14] = 0u; /* done_marker */
    g_memguard_record[15] = 0u;
}

__attribute__((noinline))
void run_last_legal_byte_write(void) {
    /* 写入最后一个合法字节 g_guarded_buf[15]，不得误报越界 */
    g_guarded_buf[15] = 0x5Au;
    g_memguard_record[11] = (uint32_t)(uintptr_t)&g_guarded_buf[15];
    g_memguard_record[12] = 1u;
    g_memguard_record[14] = 1u;
}

__attribute__((noinline))
void run_cross_boundary_write(void) {
    /* 从最后 2 个合法字节跨入预留尾哨兵 2 字节（总 4 字节跨边界写） */
    volatile uint8_t *tail = (volatile uint8_t *)&g_guarded_buf[14];
    /* 构建脚本校验相邻布局。单次非对齐 STR 只覆盖预留区的低两个字节。 */
    __asm__ volatile ("str %1, [%0]" :: "r"(tail), "r"(0xF00DB2B1u) : "memory");
    g_memguard_record[11] = (uint32_t)(uintptr_t)&g_guarded_buf[14];
    g_memguard_record[12] = 4u;
    g_memguard_record[14] = 2u;
}

__attribute__((noinline))
void run_task_stack_near_limit(void) {
    /* 模拟向下生长的 256 字节任务栈消耗 224 字节（87.5%），仅剩 32 字节（8 字） */
    for (uint32_t idx = 8u; idx < 64u; idx++) {
        g_task_stack[idx] = 0x20260000u + idx;
    }
    g_memguard_record[11] = (uint32_t)(uintptr_t)&g_task_stack[8];
    g_memguard_record[12] = 224u;
    g_memguard_record[13] = (uint32_t)(uintptr_t)&g_task_stack[8];
    g_memguard_record[14] = 3u;
}

__attribute__((noinline))
void memguard_park(void) {
    for (;;) {
        __asm__ volatile ("nop");
    }
}

__attribute__((noinline))
void reset(void) {
    if (g_memguard_scenario == 0u) {
        g_memguard_scenario = 1u;
    }
    init_memguard_zones();
    if (g_memguard_scenario == 1u) {
        run_last_legal_byte_write();
    } else if (g_memguard_scenario == 2u) {
        run_cross_boundary_write();
    } else {
        run_task_stack_near_limit();
    }
    memguard_park();
}
