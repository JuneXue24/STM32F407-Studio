// Isolated storage lesson. This two-byte synthetic record is never used to unlock anything.
#define reset original_probe
#include "../../../Firmware/smartlock-eeprom.c"
#undef reset

#if !defined(LESSON) || LESSON < 0 || LESSON > 2
#error Choose 0 (boot), 1 (store example) or 2 (clear example).
#endif

static void outcome(unsigned code) {
    REG(0x40023844) |= 1u << 4;
    REG(0x40011008) = 729;
    REG(0x4001100c) = 0x2008;
    while(!(REG(0x40011000) & 0x80)) {}
    REG(0x40011004) = code;
    done(code);
}

static void write_checked(unsigned address, unsigned pair) {
    seek(address);
    if(!send(pair >> 8) || !send(pair & 255)) done(0xe6);
    stop();
    if(probe(0xa0)) outcome(0x14);
    wait_ready();
    if(read_pair(address) != pair) done(0xe8);
}

void reset(void) {
    REG(0x40023830) |= 5;
    REG(0x40020000) = (REG(0x40020000) & ~(3u << 16)) | (1u << 16);
    REG(0x40020804) |= 1u << 9;
    REG(0x40020800) = (REG(0x40020800) & ~(3u << 18)) | (1u << 18);
    sda(1); scl(1);
    if(!probe(0xa0)) done(0xaf);
    int large = probe(0xa2);
    unsigned header = large ? 0x120 : 0x20;
    unsigned slot = header + (large ? 16 : 8);
    unsigned flag = read_pair(header);
    unsigned record = read_pair(slot);
    if(LESSON == 2) {
        // Clear the example first. A cut cannot expose an erased header over a stale slot.
        if(record != 0xffff) write_checked(slot, 0xffff);
        if(flag != 0xffff) write_checked(header, 0xffff);
        outcome(0x13);
    }
    if(flag == 0xffff && record == 0xffff && LESSON == 0) {
        write_checked(header, 0xa55a);
        outcome(0x10);
    }
    if(flag != 0xa55a || (record != 0xffff && record != 0x42bd)) outcome(0x15);
    if(LESSON == 1 && record == 0xffff) {
        write_checked(slot, 0x42bd);
        outcome(0x11);
    }
    outcome(record == 0xffff ? 0x16 : 0x12);
}
