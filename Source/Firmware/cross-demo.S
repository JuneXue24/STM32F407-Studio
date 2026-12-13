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

    // split = min(256 - (address & 255), remaining), counters wider than u8
    movs r6,#0xfe
    movw r7,#300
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
    uxtb r1,r2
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

    // One CS-low interval reads back the entire 300-byte buffer.
    select_nor
    send_spi 3
    send_spi 0
    send_spi 0
    send_spi 0xfe
    movs r2,#0
    movw r7,#300
    movs r6,#0
read_loop:
    send_spi 0
    strb r1,[r5,r2]
    uxtb r3,r2
    cmp r1,r3
    it ne
    addne r6,#1
    adds r2,#1
    cmp r2,r7
    bne read_loop
    release_nor
    str r6,[r5,#300]
    movw r1,#0x407e
    str r1,[r5,#304]
idle:
    b idle
