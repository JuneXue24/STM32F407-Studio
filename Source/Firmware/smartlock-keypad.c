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
#define TICKS REG(0x20000008)
__asm__(".section .vectors,\"a\"\n.word 0x20018000,reset\n"
        ".rept 13\n.word trap\n.endr\n.word tick\n.previous\n");

__attribute__((noreturn)) static void done(uint32_t status) {
    RESULT = status;
    REG(0xe000e010) = 0;
    for(;;) __asm__ volatile("wfi");
}

void tick(void) { TICKS++; }
void trap(void) { done(0xdead); }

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
    TICKS = 0;
    REG(0xe000e010) = 7;
    uint16_t last = 0;
    unsigned end = 130, held = 0, length = 0, example = 0, confirmed = 0, combinations = 0;
    for(unsigned i=0; i<end; i++) {
        uint16_t current = scan();
        // An uninterrupted 2 across the original probe window identifies the lesson.
        if(current == 16 && held == i) held++;
        if(i == 129 && held == 130) end = 820;
        if(current != last) {
            if(current && !last) {
                if(current & (current-1)) combinations++;
                else if(current == 2) {
                    if(length) { length--; example >>= 4; }
                } else if(current == 1024) {
                    if(length == 4 && example == 0x2580) confirmed++;
                    example = length = 0;
                } else if(length < 4) {
                    static const uint8_t digits[12] = {7,0,4,1,2,5,0,8,3,6,0,9};
                    unsigned channel = __builtin_ctz((unsigned)current);
                    if(channel >= 12) done(0xe7);
                    example = (example << 4) | digits[channel];
                    length++;
                }
            }
            if(current) SEQUENCE = SEQUENCE * 31u + current;
            else RELEASES++;
            last = current;
        }
        // Sleep between scans instead of busy-reading COUNTFLAG across a long hold.
        __asm__ volatile("wfi");
        if(TICKS != i+1) done(0xeb);
    }
    if(last) done(0xe6);
    if(end == 820) {
        if(held < 519 || held > 521 || confirmed != 1 || combinations != 1 || length) done(0xe8);
        REG(0x40020018) = 2u << 16;
        if(address(0x6e)) done(0xe9);
        REG(0x40020018) = 2;
        if(scan() != 16) done(0xea);
        done(0x3117);
    }
    done(0x3116);
}
