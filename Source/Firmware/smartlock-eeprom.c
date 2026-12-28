// Simulation-only Cortex-M4 probe. All EEPROM access goes through PA8 and PC9.
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define RESULT REG(0x20000000)
#define PAGE REG(0x20000004)
#define BOUNDARY REG(0x20000018)
__asm__(".section .vectors,\"a\"\n.word 0x20018000,reset\n.previous\n");

__attribute__((noreturn)) static void done(uint32_t status) {
    RESULT = status;
    for(;;) __asm__ volatile("wfi");
}

static void scl(int high) { REG(0x40020018) = high ? 1u << 8 : 1u << 24; }
static void sda(int high) { REG(0x40020818) = high ? 1u << 9 : 1u << 25; }
static int sample(void) { return (REG(0x40020810) >> 9) & 1; }
static void start(void) { scl(0); sda(1); scl(1); sda(0); scl(0); }
static void stop(void) { scl(0); sda(0); scl(1); sda(1); }

static int send(uint8_t byte) {
    for(unsigned mask = 128; mask; mask >>= 1) {
        sda(byte & mask); scl(1); scl(0);
    }
    sda(1); scl(1);
    int ack = !sample();
    scl(0);
    return ack;
}

static uint8_t receive(int last) {
    uint8_t byte = 0;
    sda(1);
    for(int i = 0; i < 8; i++) {
        scl(1); byte = (byte << 1) | sample(); scl(0);
    }
    sda(last); scl(1); scl(0);
    return byte;
}

static int probe(uint8_t address) {
    start();
    int present = send(address);
    stop();
    return present;
}

static void seek(unsigned address) {
    start();
    if(!send(0xa0 | ((address >> 7) & 2)) || !send((uint8_t)address)) done(0xe1);
}

static unsigned read_pair(unsigned address) {
    seek(address);
    start();
    if(!send(0xa1 | ((address >> 7) & 2))) done(0xe2);
    unsigned first = receive(0);
    unsigned second = receive(1);
    stop();
    return (first << 8) | second;
}

static void wait_ready(void) {
    // The isolated F401 platform provides a fixed 84 MHz SysTick.
    REG(0xe000e014) = 83999;
    REG(0xe000e018) = 0;
    REG(0xe000e010) = 5;
    for(int ms = 1; ms <= 6; ms++) {
        while(!(REG(0xe000e010) & 0x10000)) {}
        if(probe(0xa0)) {
            if(ms < 5) done(0xec);
            return;
        }
    }
    done(0xe3);
}

void reset(void) {
    RESULT = PAGE = BOUNDARY = 0;
    REG(0x40023830) |= 5;
    REG(0x40020000) = (REG(0x40020000) & ~(3u << 16)) | (1u << 16);
    REG(0x40020804) |= 1u << 9;
    REG(0x40020800) = (REG(0x40020800) & ~(3u << 18)) | (1u << 18);
    sda(1); scl(1);
    if(probe(0xa4)) done(0xe4);
    if(!probe(0xa0)) done(0xaf);
    int large = probe(0xa2);
    if(read_pair(15) != 0xffff) done(0xe5);
    seek(15);
    if(!send(0x5a) || !send(0xc3)) done(0xe6);
    stop();
    if(probe(0xa0)) {
        // Both the addressed byte and the wrapped byte must remain erased.
        if(read_pair(15) != 0xffff || read_pair(large ? 0 : 8) != 0xffff) done(0xe7);
        done(large ? 0x57 : 0x52);
    }
    wait_ready();
    PAGE = read_pair(large ? 0 : 8);
    if(PAGE != 0xc3ff || read_pair(15) != 0x5aff) done(0xe8);
    // A sequential read beyond 0xff must pick the upper bank or wrap to zero.
    seek(large ? 256 : 0);
    if(!send(0x96)) done(0xe9);
    stop();
    if(probe(0xa0)) done(0xea);
    wait_ready();
    BOUNDARY = read_pair(255);
    if(BOUNDARY != 0xff96 || (large && read_pair(0) != 0xc3ff)) done(0xeb);
    done(large ? 0x2404 : 0x2402);
}
