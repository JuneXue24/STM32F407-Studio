.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 96
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

@ Run on the Studio STM32F407 model. The model flags an unsupported TX
@ channel as TEIF. A physical part can instead keep waiting for requests.
reset:
    store 0x40023830, 0x00600001
    store 0x40023840, 0x20000
    store 0x40023844, 0x10
    store 0x40020000, 0x00080020
    store 0x40020020, 0x700
    store 0x40020024, 0x70
    store 0x40011008, 729
    store 0x4001100c, 0x2008
    store 0x40004408, 364
    store 0x40004414, 0x80
    store 0x4000440c, 0x2008
    store 0x20000100, 0x54414d44   @ DMAT
    store 0x20000104, 0x0a0d4b4f   @ OK CR LF
    store 0x20000108, 0x00000042   @ B
    store 0x400264c0, 0x40011004
    store 0x400260a8, 0x40004404
    store 0x400260ac, 0x20000108
    store 0x400260a4, 4
    store 0x400260a0, 0x08000041   @ USART2: MINC=0, emits BBBB once

arm:
    store 0x40011014, 0            @ USART1: wait for DMAT
    store 0x4002640c, 0x0f400000   @ clear Stream7 flags
    store 0x400264c4, 0x20000100
    store 0x400264bc, 4
    store 0x400264b8, 0x08000441
    store 0x20000000, 1
    bl key_cycle
    store 0x40011014, 0x80
    bl wait_tc
    store 0x20000000, 2
    bl key_cycle

    store 0x4002640c, 0x0f400000
    store 0x400264c4, 0x20000104
    store 0x400264bc, 4
    store 0x400264b8, 0x06000441   @ CH3: modeled routing error
    store 0x20000000, 3
    bl key_cycle

    store 0x4002640c, 0x0f400000
    store 0x400264bc, 4
    store 0x400264b8, 0x08000441   @ CH4
    bl wait_tc
    store 0x20000000, 4
    bl key_cycle
    b arm

wait_tc:
    ldr r0, =0x40026404
1:
    ldr r1, [r0]
    tst r1, #0x08000000
    beq 1b
    bx lr

@ K1 is active high on PA0. One complete press and release per transition.
key_cycle:
    ldr r0, =0x40020010
1:
    ldr r1, [r0]
    tst r1, #1
    beq 1b
2:
    ldr r1, [r0]
    tst r1, #1
    bne 2b
    bx lr
fault:
    b fault
.ltorg
