#ifdef BULK_READBACK
#define TRANSFER_LENGTH 30000
#else
#define TRANSFER_LENGTH 300
#endif
.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 80
    .word 0x08000001 + idle - vectors
    .endr

.macro write32 address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm
.macro send_spi byte
    movs r1, #\byte
    str r1, [r4, #12]
    ldr r1, [r4, #12]
.endm
.macro select_nor
    write32 0x40020418,0x40000000
.endm
.macro release_nor
    write32 0x40020418,0x4000
.endm
.macro enable_write
    select_nor
    send_spi 6
    release_nor
.endm
.macro poll_ready
    select_nor
    send_spi 5
1:
    movw r3,#5000
2:
    subs r3,#1
    bne 2b
    send_spi 0
    tst r1,#1
    bne 1b
    release_nor
.endm
reset:
    write32 0x40023830,0x1f
    write32 0x40023844,0x1800
    write32 0x40020400,0x51000000
    release_nor
    ldr r5,=0x20000000
    ldr r4,=0x40013000
    movw r1,#0x344
    str r1,[r4]
#ifndef BULK_READBACK
    // Two harmless errors: missing WREN, then a read missing address byte 3.
    select_nor
    send_spi 2
    send_spi 0
    send_spi 0
    send_spi 0
    send_spi 0
    release_nor
    select_nor
    send_spi 3
    send_spi 0
    send_spi 0
    release_nor

#endif
    // split = min(256 - (address & 255), remaining), counters wider than u8
    movs r6,#0xfe
    movw r7,#TRANSFER_LENGTH
    movs r2,#0
next_chunk:
    uxtb r8,r6
    rsb r8,r8,#256
    cmp r8,r7
    it hi
    movhi r8,r7
    enable_write
    select_nor
    send_spi 2
    lsrs r1,r6,#16
    str r1,[r4,#12]
    ldr r1,[r4,#12]
    ubfx r1,r6,#8,#8
    str r1,[r4,#12]
    ldr r1,[r4,#12]
    uxtb r1,r6
    str r1,[r4,#12]
    ldr r1,[r4,#12]
send_chunk:
#ifdef BULK_READBACK
    eor r1,r2,r2,lsr #8
    uxtb r1,r1
#else
    uxtb r1,r2
#endif
    str r1,[r4,#12]
    ldr r1,[r4,#12]
    adds r2,#1
    adds r6,#1
    subs r7,#1
    subs r8,#1
    bne send_chunk
    release_nor
    poll_ready
    cmp r7,#0
    bne next_chunk

    // One CS-low interval reads back the entire buffer.
    select_nor
    send_spi 3
    send_spi 0
    send_spi 0
    send_spi 0xfe
    movs r2,#0
    movw r7,#TRANSFER_LENGTH
    movs r6,#0
read_loop:
    send_spi 0
    strb r1,[r5,r2]
#ifdef BULK_READBACK
    eor r3,r2,r2,lsr #8
    uxtb r3,r3
#else
    uxtb r3,r2
#endif
    cmp r1,r3
    it ne
    addne r6,#1
    adds r2,#1
    cmp r2,r7
    bne read_loop
    release_nor
#ifdef BULK_READBACK
    // Forward the actual RAM bytes, including 00 and FF, through USART1.
    write32 0x40023844,0x1810
    ldr r4,=0x40011000
    movw r0,#729
    str r0,[r4,#8]
    movw r0,#0x200c
    str r0,[r4,#12]
    movs r2,#0
uart_loop:
    ldr r0,[r4]
    tst r0,#128
    beq uart_loop
    ldrb r0,[r5,r2]
    str r0,[r4,#4]
    adds r2,#1
    cmp r2,r7
    bne uart_loop
#endif
    add r5,r5,r7
    str r6,[r5]
    movw r1,#0x407e
    str r1,[r5,#4]
idle:
    b idle
