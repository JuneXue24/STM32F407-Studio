.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4

.macro vector target
    .word 0x08000001 + \target - vectors
.endm

vectors:
    .word 0x20020000
    vector reset
    .rept 20
    vector fault
    .endr
    vector key1_irq
    vector fault
    vector key2_irq
    vector key3_irq
    vector key4_irq
    .rept 29
    vector fault
    .endr
    vector encoder_irq

reset:
    ldr r0, =0x40023830
    movs r1, #0x1f
    str r1, [r0]
    ldr r0, =0x40023840
    movs r1, #0
    movt r1, #2
    str r1, [r0]
    ldr r0, =0x40023844
    movw r1, #0x4010
    str r1, [r0]

    ldr r6, =0x40020800
    movs r0, #0xf0
    str r0, [r6, #20]
    movw r0, #0x5500
    str r0, [r6]

    ldr r7, =0x40021000
    movs r0, #1
    str r0, [r7]
    movs r0, #0
    str r0, [r7, #20]
    ldr r0, =0x20000000
    movs r1, #0
    str r1, [r0]
    ldr r0, =0x40013800
    movw r1, #0x4400
    str r1, [r0, #8]
    movs r1, #4
    str r1, [r0, #12]
    movw r1, #0x0400
    str r1, [r0, #16]

    ldr r0, =0x40013c00
    movw r1, #0x41d
    str r1, [r0, #20]
    str r1, [r0]
    movw r1, #0x401
    str r1, [r0, #8]
    movw r1, #0x41c
    str r1, [r0, #12]
    ldr r0, =0xe000e100
    movw r1, #0x740
    str r1, [r0]
    movw r1, #0x100
    str r1, [r0, #4]

    ldr r4, =0x40011000
    ldr r5, =0x40004400
    movw r0, #729
    str r0, [r4, #8]
    movw r0, #364
    str r0, [r5, #8]
    movw r0, #0x200c
    str r0, [r4, #12]
    str r0, [r5, #12]
    movs r0, #49
    str r0, [r4, #4]
    movs r0, #50
    str r0, [r5, #4]

main_loop:
    ldr r0, [r4]
    tst r0, #32
    beq check_uart2
    ldr r0, [r4, #4]
    str r0, [r4, #4]
check_uart2:
    ldr r0, [r5]
    tst r0, #32
    beq check_sensor
    ldr r0, [r5, #4]
    str r0, [r5, #4]
check_sensor:
    ldr r0, =0x40020c10
    ldr r0, [r0]
    and r0, r0, #0x14
    cmp r0, #0x14
    ite eq
    moveq r1, #0
    movne r1, #1
    str r1, [r7, #20]
    b main_loop

.macro key_irq name, pending, led
\name:
    ldr r0, =0x40013c14
    movs r1, #\pending
    str r1, [r0]
    ldr r0, =0x40020814
    ldr r1, [r0]
    eor r1, r1, #\led
    str r1, [r0]
    dsb
    bx lr
.endm

key_irq key1_irq, 1, 16
key_irq key2_irq, 4, 32
key_irq key3_irq, 8, 64
key_irq key4_irq, 16, 128

encoder_irq:
    ldr r0, =0x40013c14
    movw r1, #0x400
    str r1, [r0]
    ldr r0, =0x40021010
    ldr r0, [r0]
    tst r0, #0x400
    beq encoder_exit
    ldr r1, =0x20000000
    ldr r2, [r1]
    tst r0, #0x800
    ite eq
    addeq r2, #1
    subne r2, #1
    str r2, [r1]
encoder_exit:
    dsb
    bx lr

fault:
    b fault
.ltorg
