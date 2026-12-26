.syntax unified
.cpu cortex-m4
.thumb
.section .text
.global reset
.word 0x20018000
.word reset
.rept 13
.word trap
.endr
.word tick
.rept 6
.word trap
.endr
.word wake
.thumb_func
trap: b trap
.thumb_func
reset:
    ldr r4, =0x40023800
    ldr r0, [r4]
    orr r0, #0x10000
    str r0, [r4]
1:  ldr r0, [r4]
    tst r0, #0x20000
    beq 1b
    ldr r0, =0x40023c00
    movs r1, #2
    str r1, [r0]
    // HSE 25 MHz / 25 * 336 / 4 = 84 MHz, APB1 / 2.
    ldr r0, =0x07415419
    str r0, [r4,#4]
    ldr r0, [r4]
    orr r0, #0x1000000
    str r0, [r4]
2:  ldr r0, [r4]
    tst r0, #0x2000000
    beq 2b
    ldr r0, =0x1002
    str r0, [r4,#8]
3:  ldr r0, [r4,#8]
    and r0, #12
    cmp r0, #8
    bne 3b
    movs r0, #3
    str r0, [r4,#0x30]
    ldr r0, =0x4010
    str r0, [r4,#0x44]
    ldr r0, =0x40020400
    ldr r1, =0x00050000
    str r1, [r0]
    mov r1, #0x200
    str r1, [r0,#0x14]
    ldr r0, =0x40013c00
    movs r1, #1
    str r1, [r0,#8]
    str r1, [r0]
    ldr r0, =0xe000e100
    movs r1, #64
    str r1, [r0]
    ldr r0, =0x20000000
    movs r1, #0
    str r1, [r0]
    str r1, [r0,#4]
    ldr r0, =0xe000e010
    ldr r1, =83999
    str r1, [r0,#4]
    movs r1, #0
    str r1, [r0,#8]
    movs r1, #7
    str r1, [r0]
4:  wfi
    b 4b
.thumb_func
tick:
    ldr r0, =0x20000000
    ldr r1, [r0]
    adds r1, #1
    str r1, [r0]
    bx lr
.thumb_func
wake:
    ldr r0, =0x40013c14
    movs r1, #1
    str r1, [r0]
    ldr r0, =0x20000004
    ldr r1, [r0]
    adds r1, #1
    str r1, [r0]
    ldr r0, =0x40020414
    mov r1, #0x100
    str r1, [r0]
    bx lr
.ltorg
