#include <stdint.h>

/*
 * v0.29.0 HardFault 现场分析受控演示固件
 * 支持 3 个受控场景（通过 SRAM 变量 g_fault_scenario 选择，默认 1）：
 *   1 = 未定义指令 (UDF #0 -> UsageFault 升级为 HardFault)
 *   2 = 受支持的非法地址访问 (读取保留系统区 0xE00FFFFC)
 *   3 = 损坏任务栈指针 (PSP 指向越界地址后触发异常)
 *
 * HardFault_Handler 入口立即保存 EXC_RETURN、MSP/PSP、SCB 故障寄存器及合法范围内的 8 字异常栈帧到 g_fault_record。
 */

#define FAULT_RECORD_MAGIC 0x48465243u /* "HFRC" */

typedef struct {
    uint32_t magic;
    uint32_t scenario;
    uint32_t exc_return;
    uint32_t fault_sp;
    uint32_t msp_at_entry;
    uint32_t psp_at_entry;
    uint32_t cfsr;
    uint32_t hfsr;
    uint32_t mmfar;
    uint32_t bfar;
    uint32_t shcsr;
    uint32_t icsr;
    uint32_t frame_valid;
    uint32_t stacked_r0;
    uint32_t stacked_r1;
    uint32_t stacked_r2;
    uint32_t stacked_r3;
    uint32_t stacked_r12;
    uint32_t stacked_lr;
    uint32_t stacked_pc;
    uint32_t stacked_xpsr;
    uint32_t handler_hits;
} FaultRecord;

volatile uint32_t g_fault_scenario;
volatile uint32_t g_fault_marker;
volatile FaultRecord g_fault_record;
volatile uint32_t g_task_stack[32];

__attribute__((noinline))
void hardfault_park(void) {
    g_fault_marker = 0xFA017001u;
    for (;;) {
        __asm volatile("nop");
    }
}

__attribute__((noinline))
void record_hardfault_c(uint32_t exc_return, uint32_t msp_val, uint32_t psp_val) {
    uint32_t use_psp = (exc_return & 0x4u) != 0u;
    uint32_t sp = use_psp ? psp_val : msp_val;

    g_fault_record.magic = FAULT_RECORD_MAGIC;
    g_fault_record.scenario = g_fault_scenario;
    g_fault_record.exc_return = exc_return;
    g_fault_record.fault_sp = sp;
    g_fault_record.msp_at_entry = msp_val;
    g_fault_record.psp_at_entry = psp_val;
    g_fault_record.icsr  = *(volatile uint32_t *)0xE000ED04u;
    g_fault_record.shcsr = *(volatile uint32_t *)0xE000ED24u;
    g_fault_record.cfsr  = *(volatile uint32_t *)0xE000ED28u;
    g_fault_record.hfsr  = *(volatile uint32_t *)0xE000ED2Cu;
    g_fault_record.mmfar = *(volatile uint32_t *)0xE000ED34u;
    g_fault_record.bfar  = *(volatile uint32_t *)0xE000ED38u;
    g_fault_record.handler_hits = g_fault_record.handler_hits + 1u;

    /* 仅当异常栈指针 4 字节对齐且整段 32 字节位于 STM32F407 SRAM 内才读取压栈帧 */
    if ((sp & 3u) == 0u && sp >= 0x20000000u && sp <= (0x20020000u - 32u)) {
        volatile uint32_t *frame = (volatile uint32_t *)sp;
        g_fault_record.frame_valid  = 1u;
        g_fault_record.stacked_r0   = frame[0];
        g_fault_record.stacked_r1   = frame[1];
        g_fault_record.stacked_r2   = frame[2];
        g_fault_record.stacked_r3   = frame[3];
        g_fault_record.stacked_r12  = frame[4];
        g_fault_record.stacked_lr   = frame[5];
        g_fault_record.stacked_pc   = frame[6];
        g_fault_record.stacked_xpsr = frame[7];
    } else {
        g_fault_record.frame_valid  = 0u;
        g_fault_record.stacked_r0   = 0u;
        g_fault_record.stacked_r1   = 0u;
        g_fault_record.stacked_r2   = 0u;
        g_fault_record.stacked_r3   = 0u;
        g_fault_record.stacked_r12  = 0u;
        g_fault_record.stacked_lr   = 0u;
        g_fault_record.stacked_pc   = 0u;
        g_fault_record.stacked_xpsr = 0u;
    }

    hardfault_park();
}

__attribute__((naked))
void hardfault_handler(void) {
    __asm volatile(
        "mov r0, lr\n"
        "mrs r1, msp\n"
        "mrs r2, psp\n"
        "bl record_hardfault_c\n"
        "b .\n"
    );
}

__attribute__((noinline))
void trigger_undef_instr(void) {
    g_fault_marker = 0x11110001u;
    __asm volatile(".hword 0xDE00\n"); /* Thumb UDF #0: 未定义指令 */
}

__attribute__((noinline))
void trigger_access_fault(void) {
    g_fault_marker = 0x22220002u;
    volatile uint32_t *bad_addr = (volatile uint32_t *)0xE00FFFFCu;
    uint32_t v = *bad_addr;
    g_fault_marker = v;
}

__attribute__((noinline))
void trigger_corrupted_stack(void) {
    g_fault_marker = 0x33330003u;
    /* 将 PSP 指向非法越界且未对齐地址后切换至 PSP 并触发未定义指令 */
    uint32_t bad_psp = 0x20020004u;
    __asm volatile(
        "msr psp, %0\n"
        "movs r1, #2\n"
        "msr control, r1\n"
        "isb\n"
        ".hword 0xDE00\n"
        :
        : "r"(bad_psp)
        : "r1", "memory"
    );
}

__attribute__((noinline))
void dispatch_fault_scenario(uint32_t scenario) {
    if (scenario == 2u) {
        trigger_access_fault();
    } else if (scenario == 3u) {
        trigger_corrupted_stack();
    } else {
        trigger_undef_instr();
    }
}

void reset(void) {
    /* 若外部测试未预设 g_fault_scenario，默认执行场景 1（未定义指令） */
    if (g_fault_scenario == 0u) {
        g_fault_scenario = 1u;
    }
    g_fault_marker = 0x00000001u;
    dispatch_fault_scenario(g_fault_scenario);
    for (;;) {
        __asm volatile("nop");
    }
}
