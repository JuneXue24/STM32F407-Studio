.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 51
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + idle1 - vectors
    .word 0x08000001 + idle2 - vectors
    .rept 48
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

.macro receive stream, usart, buffer, length, divider
    store \stream+8, \usart+4
    store \stream+12, \buffer
    store \stream+4, \length
    store \stream, 0x08000501
    store \usart+8, \divider
    store \usart+20, 0x40
    store \usart+12, 0x2014
.endm

reset:
    store 0x40023830, 0x00600001
    store 0x40023840, 0x20000
    store 0x40023844, 0x10
    store 0x40020000, 0x00200080
    store 0x40020020, 0x7000
    store 0x40020024, 0x700
    store 0x20000110, 0x12345678
    store 0x20000208, 0xa5a5a5a5
#ifdef MIXED_BAUD
    receive 0x40026440, 0x40011000, 0x20000100, 16, 8750
#else
    receive 0x40026440, 0x40011000, 0x20000100, 16, 729
#endif
    receive 0x40026088, 0x40004400, 0x20000200, 8, 364
    store 0xe000e104, 0x60
wait:
    b wait

.macro handler usart, counter, ndtr
    ldr r0, =\usart
    ldr r1, [r0]
    tst r1, #16
    beq fault
    ldr r1, [r0,#4]
    ldr r0, =\counter
    ldr r1, [r0]
    adds r1,#1
    str r1, [r0]
    ldr r2, =\ndtr
    ldr r3, [r2]
    str r3,[r0,#8]
    dsb
    bx lr
.endm

idle1:
    handler 0x40011000, 0x20000000, 0x40026444
idle2:
    handler 0x40004400, 0x20000004, 0x4002608c
fault:
    b fault
.ltorg
