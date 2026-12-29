// Only the bundled lesson consumes a category byte. No user data or credentials.
#define reset original_probe
#include "../../../Firmware/smartlock-eeprom.c"
#undef reset

void reset(void) {
    RESULT = PAGE = BOUNDARY = 0;
    REG(0x40023830) |= 5;
    REG(0x40020000) = (REG(0x40020000) & ~(3u << 16)) | (1u << 16);
    REG(0x40020804) |= 1u << 9;
    REG(0x40020800) = (REG(0x40020800) & ~(3u << 18)) | (1u << 18);
    sda(1); scl(1);
    if(!probe(0xa0)) done(0xaf);
    unsigned address = probe(0xa2) ? 0x140 : 0x40;
    unsigned code = REG(0x20000020);
    if(code > 7) done(0xe4);
    if(code) {
        if(read_pair(address) != 0xffff) done(0xe5);
        seek(address);
        if(!send(0xd1) || !send(code)) done(0xe6);
        stop();
        if(probe(0xa0)) done(0xe7);
        wait_ready();
    }
    unsigned value = read_pair(address);
    if(value < 0xd101 || value > 0xd107) done(0xe8);
    PAGE = value;
    BOUNDARY = address;
    done(code ? 0x5101 : 0x5102);
}
