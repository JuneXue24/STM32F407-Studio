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
.macro select_nor
    write32 0x40020418,0x40000000
.endm
.macro release_nor
    write32 0x40020418,0x4000
.endm
.macro send value
    movs r0,#\value
    bl transfer_byte
.endm
.macro enable_write
    select_nor
    send 6
    release_nor
.endm
.macro poll_ready
    select_nor
    send 5
1:
    movw r3,#5000
2:
    subs r3,#1
    bne 2b
    send 0
    tst r1,#1
    bne 1b
    release_nor
.endm
.macro program high, low, data
    enable_write
    select_nor
    send 2
    send 0
    send \high
    send \low
    send \data
    release_nor
    poll_ready
.endm
.macro read_cell high, low, slot
    select_nor
    send 3
    send 0
    send \high
    send \low
    send 0
    strb r1,[r5,#\slot]
    release_nor
.endm

reset:
    write32 0x40023830,0x1f
    write32 0x40020400,0x51000000
    release_nor
    // PA5 SCK, PA7 MOSI outputs, PA6 MISO input.
    write32 0x40020000,0x4400
    ldr r4,=0x40020000
    ldr r5,=0x20000000
    movs r6,#32
    mov r7,#0x200000
    mov r8,#0
    str r7,[r4,#24]
    // Mode 0 identification.
    select_nor
    send 0x9f
    send 0
    strb r1,[r5,#0]
    send 0
    strb r1,[r5,#1]
    send 0
    strb r1,[r5,#2]
    release_nor
    // Mode 3 write / erase / read.
    mov r8,#1
    str r6,[r4,#24]
    program 0x0f,0xff,0x5a
    program 0x20,0,0xa5
    program 0x10,0,0x12
    program 0x1f,0xff,0x34
    read_cell 0x10,0,4
    read_cell 0x1f,0xff,5
    enable_write
    select_nor
    send 0x20
    send 0
    send 0x12
    send 0x34
    release_nor
    // A WREN during erase must be ignored.
    enable_write
    select_nor
    send 5
    send 0
    strb r1,[r5,#6]
    release_nor
    poll_ready
    read_cell 0x0f,0xff,8
    read_cell 0x10,0,9
    read_cell 0x1f,0xff,10
    read_cell 0x20,0,11
    movw r1,#0x407e
    str r1,[r5,#12]
idle:
    b idle

// Shift out r0 and sample GPIOA IDR bit 6 into r1, MSB first.
transfer_byte:
    movs r1,#0
    movs r2,#8
bit_loop:
    cmp r8,#0
    beq set_data
    str r7,[r4,#24]
set_data:
    tst r0,#128
    ite ne
    movne r3,#128
    moveq r3,#0x800000
    str r3,[r4,#24]
    // Keep data setup and SCK in separate translated blocks for virtual-time capture.
    movs r3,#3
setup_delay:
    subs r3,#1
    bne setup_delay
    str r6,[r4,#24]
    ldr r3,[r4,#16]
    ubfx r3,r3,#6,#1
    orr r1,r3,r1,lsl #1
    cmp r8,#0
    bne next_bit
    str r7,[r4,#24]
next_bit:
    lsls r0,r0,#1
    subs r2,#1
    bne bit_loop
    bx lr
