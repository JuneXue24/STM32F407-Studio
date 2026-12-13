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
.macro program byte
    select_nor
    send_spi 2
    send_spi 0
    send_spi 0
    send_spi 0x30
    send_spi \byte
    release_nor
.endm
.macro status opcode, slot
    select_nor
    send_spi \opcode
    send_spi 0
    str r1,[r5,#\slot]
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
    // Missing WEL, then protect the bottom 128 KiB.
    program 0
    enable_write
    status 5,0
    select_nor
    send_spi 1
    send_spi 0x24
    send_spi 0
    release_nor
    poll_ready
    status 5,4
    enable_write
    program 0
    // Complement the protected range. Only the bottom 128 KiB is now writable.
    enable_write
    select_nor
    send_spi 0x31
    send_spi 0x40
    release_nor
    poll_ready
    status 0x35,8
    enable_write
    program 0xa5
    status 5,12
    program 0
    poll_ready
    status 5,16
    select_nor
    send_spi 3
    send_spi 0
    send_spi 0
    send_spi 0x30
    send_spi 0
    str r1,[r5,#20]
    release_nor
    movw r1,#0x407e
    str r1,[r5,#24]
idle:
    b idle
