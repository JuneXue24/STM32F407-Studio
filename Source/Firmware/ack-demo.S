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
// PB6 = SCL, PB7 = SDA; r4 = GPIOB, r5 = result buffer.
.macro pin mask
    mov r2,#\mask
    str r2,[r4,#24]
.endm
.macro start_i2c
    pin 0x80
    pin 0x40
    pin 0x800000
    pin 0x400000
.endm
.macro stop_i2c
    pin 0x800000
    pin 0x40
    pin 0x80
.endm
.macro send value
    movs r0,#\value
    bl tx_byte
.endm
.macro random_read addr
    start_i2c
    send 0xa0
    send \addr
    start_i2c
    send 0xa1
.endm
.macro reply mask
    pin \mask
    pin 0x40
    pin 0x400000
.endm
reset:
    write32 0x40023830,0x1f
    ldr r4,=0x40020400
    ldr r5,=0x20000000
    add r6,r5,#8  // Capture every ninth bit sampled by the master.
    write32 0x40020404,0xc0
    write32 0x40020400,0x5000
    pin 0xc0
    // Probe a different 7-bit device address.
    start_i2c
    send 0xa2
    stop_i2c
    // Write the last byte of page zero, then wrap within the same page.
    start_i2c
    send 0xa0
    send 7
    send 0x5a
    send 0xc3
    stop_i2c
    // The optional write delay is still active here.
    start_i2c
    send 0xa0
    stop_i2c
    ldr r3,=1000000
wait_ready:
    subs r3,#1
    bne wait_ready
    random_read 0
    bl rx_byte
    strb r1,[r5]
    reply 0x800000
    bl rx_byte
    strb r1,[r5,#1]
    reply 0x80
    stop_i2c
    random_read 7
    bl rx_byte
    strb r1,[r5,#2]
    reply 0x80
    stop_i2c
    movw r1,#0x407e
    str r1,[r5,#4]
idle:
    b idle

tx_byte:
    movs r3,#8
tx_loop:
    tst r0,#128
    ite ne
    movne r2,#128
    moveq r2,#0x800000
    str r2,[r4,#24]
    pin 0x40
    nop
    pin 0x400000
    lsls r0,r0,#1
    subs r3,#1
    bne tx_loop
    pin 0x80
    pin 0x40
    ldr r1,[r4,#16]
    ubfx r1,r1,#7,#1
    strb r1,[r6],#1
    pin 0x400000
    bx lr
rx_byte:
    pin 0x80
    movs r1,#0
    movs r3,#8
rx_loop:
    pin 0x40
    ldr r0,[r4,#16]
    ubfx r0,r0,#7,#1
    orr r1,r0,r1,lsl #1
    pin 0x400000
    subs r3,#1
    bne rx_loop
    bx lr
