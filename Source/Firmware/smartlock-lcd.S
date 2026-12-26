// Renode-only SPI2 probe. No real panel power sequencing or delay guarantees.
.syntax unified
.cpu cortex-m4
.thumb
.section .text
.global reset
.word 0x20018000
.word reset
.rept 14
.word trap
.endr
.thumb_func
trap: b trap

.macro cmd code
    mov r0,#0x40000000
    str r0,[r4,#24]
    movs r0,#\code
    bl tx
    mov r0,#0x4000
    str r0,[r4,#24]
.endm
.macro data byte
    movs r0,#\byte
    bl tx
.endm
.thumb_func
reset:
    ldr r0,=0x40023800
    movs r1,#2
    str r1,[r0,#0x30]
    mov r1,#0x4000
    str r1,[r0,#0x40]
    ldr r4,=0x40020400
    ldr r5,=0x40003800
    ldr r1,=0x50500000
    str r1,[r4,#0x24] // AF5 PB13, PB15
    ldr r1,=0x99100280
    str r1,[r4] // PB10,12,14 outputs, PB13,15 AF
    mov r1,#0x1000
    str r1,[r4,#24]
    mov r1,#0x400
    str r1,[r4,#24]
    movw r1,#0x344 // MSTR, SSM, SSI, SPE
    strh r1,[r5]
    // Deselect test: sleep-in while CS is high must be ignored.
    cmd 0x10
    mov r1,#0x10000000
    str r1,[r4,#24]
    cmd 0x11
    cmd 0x3a
    data 0x55
    cmd 0x36
    data 0
    cmd 0x2a
    data 0
    data 0
    data 0
    data 239
    cmd 0x2b
    data 0
    data 0
    data 0
    data 239
    cmd 0x2c
    ldr r6,=palette
    movs r7,#6
1:  ldrh r2,[r6],#2
    movw r3,#9600 // 40 rows
2:  lsrs r0,r2,#8
    bl tx
    uxtb r0,r2
    bl tx
    subs r3,#1
    bne 2b
    subs r7,#1
    bne 1b
    cmd 0x29
    mov r1,#0x1000
    str r1,[r4,#24]
    cmd 0x10
3:  wfi
    b 3b
.thumb_func
tx:
4:  ldrh r1,[r5,#8]
    tst r1,#2
    beq 4b
    strb r0,[r5,#12]
5:  ldrh r1,[r5,#8]
    tst r1,#1
    beq 5b
    ldrb r1,[r5,#12]
    bx lr
.balign 2
palette: .hword 0xf800,0x07e0,0x001f,0xffe0,0x07ff,0xf81f
.ltorg
