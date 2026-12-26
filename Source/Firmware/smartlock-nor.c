// Renode only. This probe programs and erases the simulated SPI1 flash.
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define A(n) REG(0x40020000u+(n))
#define SPI(n) REG(0x40013000u+(n))
#define RESULT REG(0x20000000)
#define JEDEC REG(0x20000004)
#define SIGNATURE REG(0x20000018)
__asm__(".section .vectors,\"a\"\n.word 0x20018000,reset\n.previous\n");

__attribute__((noreturn)) static void done(uint32_t result) {
    RESULT = result;
    for(;;) __asm__ volatile("wfi");
}

static uint8_t xfer(uint8_t b) {
    for(unsigned i=0; !(SPI(8)&2); i++) if(i==500) done(0xe1);
    SPI(12) = b;
    for(unsigned i=0; !(SPI(8)&1); i++) if(i==500) done(0xe2);
    return SPI(12);
}

static void begin(uint8_t op) { A(0x18) = 1u << 20; xfer(op); }
static void end(void) { A(0x18) = 1u << 4; }
static void command(uint8_t op) { begin(op); end(); }

static void address(uint8_t op, unsigned addr) {
    begin(op);
    xfer(addr>>16); xfer(addr>>8); xfer(addr);
}

static unsigned status(void) {
    begin(5);
    unsigned sr = xfer(0xff);
    end();
    return sr;
}

static void enable(void) {
    command(6);
    if((status() & 3) != 2) done(0xe3);
}

static void wait_ready(void) {
    if(!(status() & 1)) done(0xe4);
    command(6); // must be rejected while BUSY
    REG(0xe000e014) = 83999;
    REG(0xe000e018) = 0;
    REG(0xe000e010) = 5;
    for(int ms=0; ms<30; ms++) {
        while(!(REG(0xe000e010) & 0x10000)) {}
        unsigned sr = status();
        if(!(sr & 1)) {
            if(sr & 2) done(0xe5);
            return;
        }
    }
    done(0xe6);
}

static unsigned read_byte(unsigned addr) {
    address(3, addr);
    unsigned value = xfer(0xff);
    end();
    return value;
}

void reset(void) {
    RESULT = JEDEC = SIGNATURE = 0;
    REG(0x40023830) |= 1;
    REG(0x40023844) |= 1u << 12;
    A(0) = (A(0) & ~0xff00u) | 0xa900;  // PA4 CS, PA5..7 AF5
    A(0x20) = (A(0x20) & 0xffff) | 0x55500000;
    end();
    SPI(0) = 0x354; // master, software NSS, /8, mode 0
    xfer(6); // ignored while deselected
    begin(0x9f);
    unsigned id = 0;
    for(int n=0; n<3; n++) id = (id << 8) | xfer(0xff);
    end();
    JEDEC = id;
    if(id == 0xffffff && status() == 0xff) done(0xaf);
    if(id < 0xef4015 || id > 0xef4018 || status() != 0) done(0xe7);
    unsigned last = (1u << (id & 255)) - 1;
    address(2, 0); xfer(0); end();
    if(status() != 0 || read_byte(0) != 0xff) done(0xe8);
    enable(); address(2, 0); xfer(0x5a); end(); wait_ready();
    enable(); address(2, last); xfer(0xc3); xfer(0x69); end(); wait_ready();

    // Page program wraps within the last page, streaming fast read wraps at capacity.
    address(0x0b, last); xfer(0);
    unsigned pair = xfer(0xff);
    pair = (pair << 8) | xfer(0xff);
    end();
    unsigned first = read_byte(last & ~255u);
    if(pair != 0xc35a || first != 0x69) done(0xe9);
    enable(); address(2, last); xfer(0x3c); end(); wait_ready();
    SIGNATURE = (pair << 16) | (first << 8) | read_byte(last);
    if(SIGNATURE != 0xc35a6900) done(0xea);
    enable(); address(0x20, last); end(); wait_ready();
    if(read_byte(last) != 0xff || read_byte(last & ~255u) != 0xff || read_byte(0) != 0x5a) done(0xeb);
    done(0x2501);
}
