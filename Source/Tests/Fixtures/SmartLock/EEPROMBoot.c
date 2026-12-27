// Simulation only. Reuse the PA8/PC9 driver and reset vector from the bundled probe.
#define reset original_probe
#include "../../../Firmware/smartlock-eeprom.c"
#undef reset

// Report a single synthetic outcome byte; never transmit the contents.
static void outcome(unsigned code) {
    REG(0x40023844) |= 1u << 4;
    REG(0x40011008) = 729;
    REG(0x4001100c) = 0x2008;
    while(!(REG(0x40011000) & 0x80)) {}
    REG(0x40011004) = code;
    done(code);
}

// Synthetic two-byte marker, never a credential. Preserve unknown/corrupt contents.
void reset(void) {
    RESULT = PAGE = BOUNDARY = 0;
    REG(0x40023830) |= 5;
    REG(0x40020000) = (REG(0x40020000) & ~(3u << 16)) | (1u << 16);
    REG(0x40020804) |= 1u << 9;
    REG(0x40020800) = (REG(0x40020800) & ~(3u << 18)) | (1u << 18);
    sda(1); scl(1);
    if(!probe(0xa0)) done(0xaf);
    unsigned address = probe(0xa2) ? 0x120 : 0x20;
    PAGE = address;
    BOUNDARY = read_pair(address);
    if(BOUNDARY == 0xa55a) outcome(2);
    if(BOUNDARY != 0xffff) outcome(3);
    seek(address);
    if(!send(0xa5) || !send(0x5a)) done(0xe6);
#ifdef HOLD_BEFORE_STOP
    done(5);
#endif
    stop();
    if(probe(0xa0)) outcome(read_pair(address) == 0xffff ? 4 : 0xe7);
    wait_ready();
    outcome(read_pair(address) == 0xa55a ? 1 : 0xe8);
}
