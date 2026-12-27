// Independent synthetic deck exercise. The host changes slots only between scans.
#define reset original_probe
#include "../../../Firmware/smartlock-rc522.c"
#undef reset
#define STEP REG(0x20000020)
#define ACK REG(0x20000024)

static void scan(void) {
    UID = POLLS = 0;
    uint8_t b[9] = {0x26};
    unsigned n = exchange(b,1,7);
    if(!n) { RESULT = 1; return; }
    if(n != 2 || b[0] != 4 || b[1]) done(0xd5);
    b[0] = 0x93; b[1] = 0x20;
    if(exchange(b,2,0) != 5) done(0xd6);
    if((b[0]^b[1]^b[2]^b[3]) != b[4]) done(2);
    UID = ((uint32_t)b[0]<<24) | (b[1]<<16) | (b[2]<<8) | b[3];
    for(int i=4; i>=0; i--) b[i+2] = b[i];
    b[0] = 0x93; b[1] = 0x70;
    switch(UID) {
        case 0x12345678: crc(b,7,0xa23c); break;
        case 0x20261228: crc(b,7,0x5bf5); break;
        case 0x40711889: crc(b,7,0xe3c9); break;
        default: done(0xdb);
    }
    if(exchange(b,9,0) != 3 || b[0] != 8 || b[1] != 0xb6 || b[2] != 0xdd) done(0xd7);
    b[0] = 0x50; b[1] = 0;
    crc(b,2,0xcd57);
    if(exchange(b,4,0)) done(0xd8);
    RESULT = 0x522;
}

void reset(void) {
    RCC(0x30) |= 13;
    RCC(0x40) |= 1u<<15;
    A(0) = (A(0)&0x3fffffff) | (1u<<30);
    D(0) = 1u<<4;
    C(0) = 0x02a00000;
    C(0x24) = 0x00066600;
    A(0x18) = 1u<<15;
    SPI(0) = 0x357;
    D(0x18) = 4;
    wr(0x11,0x3d);
    wr(0x2a,0x8d);
    wr(0x14,3);
    ACK = 0;
    for(;;) {
        unsigned step = STEP;
        if(step == ACK) continue;
        scan();
        ACK = step;
    }
}
