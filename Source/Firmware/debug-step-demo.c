// v0.27.1 C 调试验收固件：覆盖循环条件断点、函数进入/跨过/跳出、递归与软中断插入。
static unsigned helper_add(unsigned a, unsigned b) __attribute__((noinline));
static unsigned factorial(unsigned n) __attribute__((noinline));
static void trigger_irq0(void) __attribute__((noinline));

void irq0_handler(void) {
    volatile unsigned *ram = (volatile unsigned *)0x20000000u;
    ram[3] = ram[3] + 1u;
}

void reset(void) {
    volatile unsigned *ram = (volatile unsigned *)0x20000000u;
    ram[0] = 0u; // loop_counter
    ram[1] = 0u; // accum_sum
    ram[2] = 0u; // fact_result
    ram[3] = 0u; // irq_count

    // 使能 NVIC IRQ0 (WWDG_IRQn = 0)
    *(volatile unsigned *)0xE000E100u = 1u;

    for (unsigned i = 1u; i <= 8u; ++i) {
        ram[0] = i;
        ram[1] = helper_add(ram[1], i);
    }

    ram[2] = factorial(3u);
    trigger_irq0();

    for (;;) {
        ram[1] = ram[1] + 1u;
    }
}

static unsigned helper_add(unsigned a, unsigned b) {
    return a + b;
}

static unsigned factorial(unsigned n) {
    if (n <= 1u) {
        return 1u;
    }
    return n * factorial(n - 1u);
}

static void trigger_irq0(void) {
    // 写 NVIC_STIR = 0 触发 IRQ0 软中断
    *(volatile unsigned *)0xE000EF00u = 0u;
    __asm__ volatile("dsb\nisb\nnop\n");
}
