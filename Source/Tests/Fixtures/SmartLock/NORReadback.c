// Simulation only. Reuse the existing SPI1 driver. No program or erase commands.
#define reset original_probe
#include "../../../Firmware/smartlock-nor.c"
#undef reset

void reset(void) {
    REG(0x40023830) |= 1;
    REG(0x40023844) |= (1u << 12) | (1u << 4);
    A(0) = (A(0) & ~0xff00u) | 0xa900;
    A(0x20) = (A(0x20) & 0xffff) | 0x55500000;
    end();
    SPI(0) = 0x354;
    begin(0x9f);
    unsigned id = 0;
    for(int n = 0; n < 3; n++) id = (id << 8) | xfer(0xff);
    end();
    if(id < 0xef4015 || id > 0xef4018 || status() != 0) done(0xe7);
    unsigned last = (1u << (id & 255)) - 1;
    if(read_byte(0) != 0x5a || read_byte(4095) != 0xff ||
       read_byte(4096) != 0x69 || read_byte(last) != 0xc3) done(0xe8);
    REG(0x40011008) = 729;
    REG(0x4001100c) = 0x2008;
    while(!(REG(0x40011000) & 0x80)) {}
    REG(0x40011004) = id & 255;
    done(0x2502);
}
