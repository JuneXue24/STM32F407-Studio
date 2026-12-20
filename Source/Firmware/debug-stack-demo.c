// v0.27.3 调用栈与反汇编验收固件：覆盖三级函数调用、递归、普通中断、PSP 任务切换 (PendSV) 与无源码混合宽度 Thumb-2 区域。
typedef int int32_t;
typedef unsigned int uint32_t;

#define NVIC_ISER0 (*(volatile uint32_t *)0xE000E100u)
#define NVIC_STIR  (*(volatile uint32_t *)0xE000EF00u)
#define SCB_ICSR   (*(volatile uint32_t *)0xE000ED04u)

extern uint32_t mixed_nosource_entry(uint32_t x);

static int32_t level1_top(int32_t x) __attribute__((noinline));
static int32_t level2_mid(int32_t x) __attribute__((noinline));
static int32_t level3_leaf(int32_t x) __attribute__((noinline));
static int32_t recurse_sum(int32_t n) __attribute__((noinline));
static void irq_worker(void) __attribute__((noinline));
static void task_entry(void) __attribute__((noinline));
static void task_worker(void) __attribute__((noinline));
void irq0_handler(void) __attribute__((noinline));
void pendsv_handler(void) __attribute__((noinline));

volatile int32_t g_chain_result;
volatile int32_t g_recurse_result;
volatile uint32_t g_irq_hits;
volatile uint32_t g_pendsv_hits;
volatile uint32_t g_nosource_result;
volatile uint32_t g_data_decoy[8];
uint32_t g_task_stack[64] __attribute__((aligned(8)));

void reset(void) {
    // 填充数据区诱饵值（含类代码奇数地址与数据区地址），验收时确保不会被当成调用链
    g_data_decoy[0] = 0x20000101u;
    g_data_decoy[1] = 0x20000201u;
    g_data_decoy[2] = 0x08000005u;
    g_data_decoy[3] = 0xDEADBEEFu;

    // 1. 三级函数调用：reset -> level1_top -> level2_mid -> level3_leaf
    g_chain_result = level1_top(10);

    // 2. 递归调用：recurse_sum(3) -> recurse_sum(2) -> recurse_sum(1)
    g_recurse_result = recurse_sum(3);

    // 3. 普通中断：软件触发 IRQ0 -> irq0_handler -> irq_worker
    NVIC_ISER0 = 1u;
    NVIC_STIR = 0u;

    // 4. 混合宽度指令与无源码区域调用
    g_nosource_result = mixed_nosource_entry(7u);

    // 5. 切换至 PSP 进程栈并运行任务入口，再触发 PendSV 进入任务切换现场
    uint32_t psp_top = (uint32_t)&g_task_stack[64];
    __asm__ volatile(
        "msr psp, %0\n"
        "movs r1, #2\n"
        "msr control, r1\n"
        "isb\n"
        :
        : "r"(psp_top)
        : "r1", "memory"
    );
    task_entry();

    for (;;) {
        g_chain_result = g_chain_result + 1;
    }
}

static int32_t level1_top(int32_t x) {
    int32_t v = level2_mid(x + 5);
    return v + 1;
}

static int32_t level2_mid(int32_t x) {
    int32_t v = level3_leaf(x + 10);
    return v + 2;
}

static int32_t level3_leaf(int32_t x) {
    int32_t out = x * 2;
    return out;
}

static int32_t recurse_sum(int32_t n) {
    if (n <= 1) {
        return 1;
    }
    return n + recurse_sum(n - 1);
}

static void irq_worker(void) {
    g_irq_hits = g_irq_hits + 1u;
}

void irq0_handler(void) {
    irq_worker();
}

static void task_worker(void) {
    // 触发 PendSV (bit 28)，在 Handler(MSP) 中通过 EXC_RETURN=0xFFFFFFFD 指向 PSP 任务栈帧
    SCB_ICSR = (1u << 28);
}

static void task_entry(void) {
    task_worker();
}

void pendsv_handler(void) {
    g_pendsv_hits = g_pendsv_hits + 1u;
}
