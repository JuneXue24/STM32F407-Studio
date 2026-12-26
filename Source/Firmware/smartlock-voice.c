// Isolated F401 teaching probe. Task markers are synthetic, with no RTOS.
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define GPIOC(n) REG(0x40020800u + (n))
#define UART(n) REG(0x40011000u + (n))
#define RESULT REG(0x20000000)
#define LEVELS REG(0x20000004)
#define TASKS REG(0x20000018)
__asm__(".section .vectors,\"a\"\n.word 0x20018000,reset\n.rept 13\n.word 0\n.endr\n.word tick\n.previous\n");

// The fixed 84 MHz SysTick wakes the probe once per pulse.
void tick(void) { REG(0xe000e010) = 0; }

static void delay(unsigned us) {
    REG(0xe000e014) = 84 * us - 1;
    REG(0xe000e018) = 0;
    REG(0xe000e010) = 7;
    __asm__ volatile("wfi");
}

static void log_line(const char *message) {
    while(*message) {
        while(!(UART(0) & 0x80)) {}
        UART(4) = *message++;
    }
}

__attribute__((noreturn)) static void done(unsigned result) {
    RESULT = result;
    for(;;) __asm__ volatile("wfi");
}

static unsigned pc4(void) { return (GPIOC(0x10) >> 4) & 1; }
static void pc5(unsigned high) { GPIOC(0x18) = 1u << (high ? 5 : 21); }

static void send(unsigned command) {
    pc5(0); delay(15000);
    for(int i=0; i<8; i++, command >>= 1) {
        pc5(1); delay(command & 1 ? 1200 : 400);
        pc5(0); delay(command & 1 ? 400 : 1200);
    }
    pc5(1);
}

void reset(void) {
    RESULT = LEVELS = TASKS = 0;
    REG(0x40023830) |= 4;
    REG(0x40023844) |= 1u << 4;
    GPIOC(0) = 1u << 10;
    UART(8) = 729;
    UART(12) = 0x2008;
    pc5(1);
    log_line("Start\n");
    delay(1000);
    unsigned idle = pc4();
    LEVELS = idle;
    send(0x12);
    for(unsigned i=0; pc4() == idle; i++) {
        if(i == 10) { log_line("NoBusy\n"); done(0xe1); }
        delay(1000);
    }
    LEVELS |= pc4() << 1;
    delay(1000);
    send(0x80); // must not replace or extend the playing command
    for(unsigned i=0; pc4() != idle; i++) {
        if(i == 80) { log_line("Timeout\n"); done(0xe2); }
        delay(1000);
    }
    LEVELS |= pc4() << 2;
    log_line("Task1\n");
    TASKS = 1;
    send(0x34);
    if(pc4() == idle) done(0xe3);
    for(unsigned i=0; pc4() != idle; i++) {
        if(i == 100) done(0xe4);
        delay(1000);
    }
    log_line("Task2\n");
    TASKS = 2;
    done(0x400f);
}
