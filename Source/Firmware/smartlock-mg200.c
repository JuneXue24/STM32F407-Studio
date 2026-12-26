// Freestanding F401 test for the virtual course module. No physical sensor or lock.
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define GPIOC(n) REG(0x40020800u + (n))
#define RCC(n) REG(0x40023800u + (n))
#define USART6(n) REG(0x40011400u + (n))
#define result REG(0x20000000)
#define total REG(0x20000004)
#define ticks REG(0x20000008)
#define count REG(0x2000000c)
#define frame ((volatile uint8_t *)0x20000010)
#define idles REG(0x20000018)

__asm__(".section .vectors,\"a\"\n"
        ".word 0x20018000, reset\n"
        ".rept 13\n.word trap\n.endr\n.word tick\n"
        ".rept 71\n.word trap\n.endr\n.word usart6_irq\n.previous\n");

__attribute__((noreturn)) static void done(uint32_t code) {
    result = code;
    REG(0xe000e010) = 0;
    for(;;) __asm__ volatile("wfi");
}

void trap(void) { done(0xdead); }
void tick(void) { ticks++; }

void usart6_irq(void) {
    uint32_t status = USART6(0);
    if(status & (1u << 5)) {
        uint8_t b = USART6(4);
        if(count < 8) frame[count++] = b;
        total++;
    }
    if(status & (1u << 4)) {
        if(!(status & (1u << 5))) (void)USART6(4);
        idles++;
    }
}

static int wait_touch(unsigned level) {
    unsigned start = ticks;
    while((GPIOC(0x10) & 1u) != level)
        if(ticks - start >= 10) return 0;
    return 1;
}

static void exchange(uint8_t cmd, uint8_t param, uint8_t status, uint8_t value) {
    uint8_t request[] = {0x6c,0x63,0x62,cmd,param,0,(uint8_t)(0xc5+cmd+param)};
    count = 0;
    for(unsigned i=0;i<sizeof(request);i++) {
        while(!(USART6(0) & 0x80)) {}
        USART6(4) = request[i];
    }
    // Bound waits independently of IDLE behavior. Inspect bytes received by the real ISR.
    unsigned start = ticks;
    while(count < 8) if(ticks - start >= 12) done(6);
    if(frame[0] != 0x6c || frame[1] != 0x62 || frame[2] != 0x63) done(3);
    if(frame[3] != cmd) done(4);
    if(frame[7] != (uint8_t)(0xc5+cmd+frame[4]+frame[5])) done(5);
    if(frame[4] != status || frame[5] != value || frame[6] != 0) done(0x10000u | cmd);
}

void reset(void) {
    result = total = ticks = count = idles = 0;
    RCC(0) |= 1u << 16;
    while(!(RCC(0) & (1u << 17))) {}
    REG(0x40023c00) = 2;
    RCC(4) = 0x07415419;
    RCC(0) |= 1u << 24;
    while(!(RCC(0) & (1u << 25))) {}
    RCC(8) = 0x1002;
    while((RCC(8) & 12) != 8) {}
    RCC(0x30) |= 4;
    RCC(0x44) |= 1u << 5;
    GPIOC(0x20) = 0x88000000; // PC6/7 AF8
    GPIOC(0) = 0xa004;        // PC1 output, PC0 input
    GPIOC(0x0c) = 2;
    USART6(8) = 729;          // 84 MHz / 115200
    REG(0xe000e108) = 1u << 7;
    USART6(12) = 0x203c;      // UE, RXNEIE, IDLEIE, TE, RE
    REG(0xe000e014) = 83999;
    REG(0xe000e018) = 0;
    REG(0xe000e010) = 7;
    GPIOC(0x18) = 2;
    if(!wait_touch(1)) {
        exchange(0x51,0,0xb2,0);
        done(0xb2);
    }
    for(unsigned i=0;i<3;i++) {
        if(!wait_touch(1)) done(0x301);
        exchange(0x51,i,0,0);
        if(!wait_touch(0)) done(0x302);
    }
    exchange(0x7f,7,0,0);
    GPIOC(0x18) = 2u << 16;
    if(!wait_touch(0)) done(0x303);
    GPIOC(0x18) = 2;
    if(!wait_touch(1)) done(0x304);
    exchange(0x71,0,0,7);
    exchange(0x7f,7,0x93,0);
    exchange(0x73,7,0,0);
    exchange(0x71,0,0x92,0);
    exchange(0x73,7,0x90,0);
    exchange(0x7f,8,0x94,0);
    exchange(0x54,0,0x90,0);
    for(unsigned i=0;i<3;i++) {
        if(!wait_touch(1)) done(0x305);
        exchange(0x51,i,0,0);
        if(!wait_touch(0)) done(0x306);
    }
    exchange(0x7f,8,0,0);
    exchange(0x54,0,0,0);
    if(!wait_touch(1)) done(0x307);
    exchange(0x71,0,0x92,0);
    done(0x200);
}
