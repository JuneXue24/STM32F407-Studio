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
.macro write_status first,second
    enable_write
    select_nor
    send_spi 1
    send_spi \first
    send_spi \second
    release_nor
    poll_ready
.endm
reset:
    write32 0x40023830,0x1f
    write32 0x40023840,0x00604000
    write32 0x40023844,0x00001800
    write32 0x40020400,0x51000000
    write32 0x40020418,0xd000
    // EEPROM: start at 07, second byte wraps to 00 within the 8-byte page.
    ldr r4,=0x40005400
    movw r1,#0x101
    str r1,[r4]
    movs r1,#0xa0
    str r1,[r4,#16]
    ldr r1,[r4,#20]
    ldr r1,[r4,#24]
    movs r1,#7
    str r1,[r4,#16]
    movs r1,#0x5a
    str r1,[r4,#16]
    movs r1,#0xc3
    str r1,[r4,#16]
    movw r1,#0x201
    str r1,[r4]
    ldr r5,=0x20000000
    ldr r4,=0x40013000
    movw r1,#0x344
    str r1,[r4]
    // QE overrides /WP for the first transition even when /WP is held low.
    write_status 0x80,2
    status 0x35,0
    write_status 0x80,0
    status 0x35,4
    // Only an unlocked device can now clear SRP and enable SRL.
    write_status 0,1
    status 5,8
    status 0x35,12
    enable_write
    select_nor
    send_spi 0x31
    send_spi 0x40
    release_nor
    poll_ready
    status 0x35,16
    // Both locks protect status only. All BP bits remain zero.
    enable_write
    program 0xa5
    poll_ready
    movw r1,#0x407e
    str r1,[r5,#20]
idle:
    b idle
