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
    // Page 0: exactly 256 bytes, followed by a full readback.
    enable_write
    select_nor
    send_spi 2
    send_spi 0
    send_spi 0
    send_spi 0
    movs r2,#0
write_loop:
    str r2,[r4,#12]
    ldr r1,[r4,#12]
    adds r2,#1
    cmp r2,#256
    bne write_loop
    release_nor
    poll_ready
    select_nor
    send_spi 3
    send_spi 0
    send_spi 0
    send_spi 0
    movs r2,#0
read_loop:
    send_spi 0
    strb r1,[r5,r2]
    adds r2,#1
    cmp r2,#256
    bne read_loop
    release_nor
    // Page 1: wrap the last two bytes to 0x100, never to 0x200.
    enable_write
    select_nor
    send_spi 2
    send_spi 0
    send_spi 1
    send_spi 0xfe
    send_spi 0xaa
    send_spi 0xbb
    send_spi 0xcc
    send_spi 0xdd
    release_nor
    poll_ready
    select_nor
    send_spi 0x0b
    send_spi 0
    send_spi 1
    send_spi 0
    send_spi 0
    send_spi 0
    str r1,[r5,#256]
    release_nor
idle:
    b idle
