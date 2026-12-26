// Standalone F401 polling probe. No startup library, initialized RAM or host input.
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define I2C(n) (*(volatile uint16_t *)(0x40005400u+(n)))
#define CR1 I2C(0)
#define DR (*(volatile uint8_t *)0x40005410u)
#define SR1 I2C(0x14)
#define SR2 I2C(0x18)
#define RESULT REG(0x20000000)
#define SEQUENCE REG(0x20000004)
#define RELEASES REG(0x20000018)
__asm__(".section .vectors,\"a\"\n.word 0x20018000,reset\n.previous\n");

__attribute__((noreturn)) static void done(uint32_t status) {
    RESULT = status;
    for(;;) __asm__ volatile("wfi");
}

static void wait_flag(uint16_t flag) {
    for(int i=0; i<500; i++) if(SR1 & flag) return;
    done(0xe000 | flag);
}

static int address(uint8_t addr) {
    CR1 |= 0x100;
    wait_flag(1);
    DR = addr;
    wait_flag(2 | 0x400);
    if(SR1 & 0x400) {
        CR1 |= 0x200;
        SR1 = (uint16_t)~0x400;
        return 0;
    }
    (void)SR2;
    return 1;
}

static uint16_t scan(void) {
    CR1 = 1 | 0x400;
    if(!address(0x6e)) done(0xaf);
    DR = 0xaa;
    wait_flag(4);
    CR1 |= 0x800; // POS
    if(!address(0x6f)) done(0xe2);
    CR1 &= ~0x400;
    wait_flag(4);
    CR1 |= 0x200;
    uint16_t lo = DR;
    wait_flag(64);
    uint16_t hi = DR;
    if((SR1 & 64) || (SR2 & 2)) done(0xe3);
    return lo | (hi << 8);
}

void reset(void) {
    RESULT = SEQUENCE = RELEASES = 0;
    REG(0x40023830) |= 3;
    REG(0x40023840) |= 1u << 21;
    REG(0x40020000) = (REG(0x40020000) & ~12u) | 4; // PA1 XRES
    REG(0x40020400) = (REG(0x40020400) & ~0xf000u) | 0xa000;
    // Renode GPIO OTYPER is unimplemented. Simulation only, no electrical bus.
    REG(0x40020420) = (REG(0x40020420) & 0xffffff) | 0x44000000;
    I2C(4) = 16; I2C(0x1c) = 80; I2C(0x20) = 17;
    CR1 = 1;
    REG(0x40020018) = 2;
    REG(0x40020018) = 2u << 16;
    if(address(0x6e)) done(0xe4); // held in reset
    REG(0x40020018) = 2;
    if(address(0x70)) done(0xe5); // wrong address

    REG(0xe000e014) = 83999;
    REG(0xe000e018) = 0;
    REG(0xe000e010) = 5;
    uint16_t last = 0;
    for(int i=0; i<130; i++) {
        uint16_t current = scan();
        if(current != last) {
            if(current) SEQUENCE = SEQUENCE * 31u + current;
            else RELEASES++;
            last = current;
        }
        while(!(REG(0xe000e010) & 0x10000)) {}
    }
    done(last ? 0xe6 : 0x3116);
}
