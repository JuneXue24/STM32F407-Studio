// Two fixed teaching profiles. No identity matching, device actuation or external inputs.
#define reset original_probe
#include "../../../Firmware/smartlock-eeprom.c"
#undef reset

#if !defined(LESSON) || LESSON < 0 || LESSON > 2
#error Choose 0 (inspect only), 1 (initialize blank copies) or 2 (repair one copy).
#endif

typedef uint8_t Record[8];
// Tag, two example keypad bytes, MG200 lesson number and four virtual deck bytes.
static const Record examples[] = {
    {0xd1, 0x25, 0x80, 7, 0x12, 0x34, 0x56, 0x78},
    {0xd1, 0x25, 0x80, 8, 0x20, 0x26, 0x12, 0x28}
};

__attribute__((noreturn)) static void outcome(uint8_t code) {
    REG(0x40023844) |= 1u << 4;
    REG(0x40011008) = 729;
    REG(0x4001100c) = 0x2008;
    while(!(REG(0x40011000) & 0x80)) {}
    REG(0x40011004) = code;
    done(code);
}

static void load(unsigned address, Record bytes) {
    for(unsigned i = 0; i < 8; i += 2) {
        unsigned pair = read_pair(address + i);
        bytes[i] = pair >> 8;
        bytes[i+1] = pair;
    }
}

static int same(const Record a, const Record b) {
    for(unsigned i = 0; i < 8; i++) if(a[i] != b[i]) return 0;
    return 1;
}

static int known(const Record bytes) {
    return same(bytes, examples[0]) || same(bytes, examples[1]);
}

static int empty(const Record bytes) {
    for(unsigned i = 0; i < 8; i++) if(bytes[i] != 0xff) return 0;
    return 1;
}

static void save(unsigned address, const Record bytes) {
    seek(address);
    for(unsigned i = 0; i < 8; i++) if(!send(bytes[i])) done(0xe6);
    stop();
    if(probe(0xa0)) outcome(0x39);
    wait_ready();
    Record check;
    load(address, check);
    if(!same(bytes, check)) done(0xe8);
}

void reset(void) {
    REG(0x40023830) |= 5;
    REG(0x40020000) = (REG(0x40020000) & ~(3u << 16)) | (1u << 16);
    REG(0x40020804) |= 1u << 9;
    REG(0x40020800) = (REG(0x40020800) & ~(3u << 18)) | (1u << 18);
    sda(1); scl(1);
    if(!probe(0xa0)) done(0xaf);
    int large = probe(0xa2);
    unsigned primary = large ? 0x140 : 0x40;
    unsigned backup = primary + (large ? 16 : 8);
    Record a, b;
    load(primary, a);
    load(backup, b);
    if(empty(a) && empty(b)) {
        if(LESSON != 1) outcome(0x30);
        save(primary, examples[0]);
        save(backup, examples[0]);
        outcome(0x31);
    }
    int left = known(a), right = known(b);
    if(left && right) outcome(same(a, b) ? 0x32 : 0x38);
    if(!left && !right) outcome(0x37);
    if(LESSON != 2) outcome(left ? 0x33 : 0x34);
    if(left) save(backup, a);
    else save(primary, b);
    outcome(left ? 0x35 : 0x36);
}
