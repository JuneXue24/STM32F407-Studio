// Standalone Renode SPI3 test. All results are produced by the Cortex-M4.
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define RCC(n) REG(0x40023800u+(n))
#define A(n) REG(0x40020000u+(n))
#define C(n) REG(0x40020800u+(n))
#define D(n) REG(0x40020c00u+(n))
#define SPI(n) REG(0x40003c00u+(n))
#define RESULT REG(0x20000000)
#define UID REG(0x20000004)
#define POLLS REG(0x20000018)
__asm__(".section .vectors,\"a\"\n.word 0x20018000,reset\n.previous\n");

__attribute__((noreturn)) static void done(uint32_t n) {
    RESULT=n;
    for(;;) __asm__ volatile("wfi");
}

static uint8_t transfer(uint8_t b) {
    for(int n=0; !(SPI(8)&2); n++) if(n==500) done(0xe1);
    SPI(12)=b;
    for(int n=0; !(SPI(8)&1); n++) if(n==500) done(0xe2);
    return SPI(12);
}

static uint8_t access_reg(uint8_t addr, uint8_t b) {
    A(0x18)=1u<<31;
    transfer(addr);
    uint8_t out=transfer(b);
    A(0x18)=1u<<15;
    return out;
}
static uint8_t rd(uint8_t reg) { return access_reg(0x80|(reg<<1),0); }
static void wr(uint8_t reg, uint8_t b) { access_reg(reg<<1,b); }

static void load(const uint8_t *data, unsigned n) {
    wr(1,0);
    wr(4,0x7f);
    wr(10,0x80);
    for(unsigned i=0;i<n;i++) wr(9,data[i]);
    if(rd(10)!=n) done(0xe3);
}

static void crc(uint8_t *data, unsigned n, uint16_t expected) {
    load(data,n);
    wr(5,4);
    wr(1,3);
    if(!(rd(5)&4)) done(0xe4);
    data[n]=rd(0x22);
    data[n+1]=rd(0x21);
    if((data[n]|(data[n+1]<<8))!=expected) done(0xe5);
}

static unsigned exchange(uint8_t *data, unsigned n, unsigned bits) {
    load(data,n);
    wr(13,bits);
    wr(1,0x0c);
    if(rd(4)&0x31) done(0xe6);
    wr(13,0x80|bits);
    for(unsigned i=0;i<600;i++) {
        uint8_t irq=rd(4);
        POLLS++;
        if(irq&1) return 0;
        if(irq&0x30) {
            unsigned len=rd(10);
            if(rd(6) || len>9 || (rd(12)&7)) done(0xe7);
            for(unsigned j=0;j<len;j++) data[j]=rd(9);
            if(rd(10)) done(0xe8);
            return len;
        }
    }
    done(0x60);
}

void reset(void) {
    RESULT=UID=POLLS=0;
    RCC(0x30)|=13;
    RCC(0x40)|=1u<<15;
    A(0)=(A(0)&0x3fffffff)|(1u<<30);
    D(0)=1u<<4;
    C(0)=0x02a00000;
    C(0x24)=0x00066600;
    A(0x18)=1u<<15;
    SPI(0)=0x357; // master, mode 3, /8, software NSS
    D(0x18)=4;
    wr(0x11,0x3d);
    transfer(0x22); transfer(0);
    if(rd(0x11)!=0x3d) done(0xd1);
    D(0x18)=4u<<16;
    wr(0x11,0x3d);
    D(0x18)=4;
    if(rd(0x11)!=0x3f || rd(0x37)!=0x92) done(0xd2);
    wr(1,15);
    for(int i=0;i<65;i++) wr(9,0);
    if(rd(10)!=64 || !(rd(6)&16)) done(0xd3);
    wr(10,128);
    if(rd(10) || rd(6)) done(0xd4);
    wr(0x11,0x3d);
    wr(0x2a,0x8d);
    wr(0x2b,0x3e);
    wr(0x2d,30);
    wr(0x14,3);
    uint8_t b[9]={0x52};
    unsigned n=exchange(b,1,7);
    if(!n) done(1);
    if(n!=2 || b[0]!=4 || b[1]!=0) done(0xd5);
    b[0]=0x93; b[1]=0x20;
    if(exchange(b,2,0)!=5) done(0xd6);
    if((b[0]^b[1]^b[2]^b[3])!=b[4]) done(2);
    UID=((uint32_t)b[0]<<24)|(b[1]<<16)|(b[2]<<8)|b[3];
    for(int i=4;i>=0;i--) b[i+2]=b[i];
    b[0]=0x93; b[1]=0x70;
    crc(b,7,0xa23c);
    if(exchange(b,9,0)!=3 || b[0]!=8 || b[1]!=0xb6 || b[2]!=0xdd) done(0xd7);
    b[0]=0x50; b[1]=0;
    crc(b,2,0xcd57);
    if(exchange(b,4,0)!=0) done(0xd8);
    b[0]=0x26;
    if(exchange(b,1,7)!=0) done(0xd9);
    b[0]=0x52;
    if(exchange(b,1,7)!=2 || b[0]!=4 || b[1]!=0) done(0xda);
    done(0x522);
}
