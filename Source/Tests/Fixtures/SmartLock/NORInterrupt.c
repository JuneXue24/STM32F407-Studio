// Isolated F401 teaching fixture. Each boot runs one predetermined operation.
#define reset original_probe
#include "../../../Firmware/smartlock-nor.c"
#undef reset
#define STEP REG(0x20000020)

static void program(void) {
    enable();
    address(2, 0x2fe);
    for(unsigned i=0; i<8; ++i) xfer(0x20+i);
    end();
}

static void erase_sector(void) {
    enable();
    address(0x20, 0x1000);
    end();
}

static void check_partial(void) {
    // First four bytes wrap to the beginning of the page. Unwritten tail is intact.
    for(unsigned i=0; i<8; ++i) {
        unsigned offset = 0x200 | ((0xfe + i) & 255);
        unsigned expected = i<4 ? ((0x20+i) & 0xf7) : 0xf7;
        if(read_byte(offset) != expected) done(0xf1);
    }
    if(read_byte(0x17ff) != 0xff || read_byte(0x1800) != 0x5a) done(0xf2);
}

void reset(void) {
    RESULT = JEDEC = SIGNATURE = 0;
    REG(0x40023830) |= 1;
    REG(0x40023844) |= 1u << 12;
    A(0) = (A(0) & ~0xff00u) | 0xa900;
    A(0x20) = (A(0x20) & 0xffff) | 0x55500000;
    end();
    SPI(0) = 0x354;
    begin(0x9f);
    unsigned id = xfer(0xff);
    id = (id << 8) | xfer(0xff);
    JEDEC = (id << 8) | xfer(0xff);
    end();
    switch(STEP) {
        case 1: program(); break;
        case 2: erase_sector(); break;
        case 3:
        case 4:
            if(status()) done(0xf3);
            check_partial();
            enable();
            begin(1);
            xfer(0x1c); // Protect the entire simulated array.
            end();
            break;
        case 5:
            if(status() != 0x1c) done(0xf4);
            program();
            if(status() != 0x1c) done(0xf5);
            erase_sector();
            if(status() != 0x1c) done(0xf6);
            check_partial();
            break;
        default: done(0xf7);
    }
    SIGNATURE = status();
    done(0x2500 + STEP);
}
