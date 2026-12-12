.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 20
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + outer - vectors
    .word 0x08000001 + inner - vectors
    .rept 74
    .word 0x08000001 + fault - vectors
    .endr
.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm
reset:
    store 0xe000e404, 0x20800000
    store 0xe000e100, 0xc0
again:
    store 0xe000e200, 0x40
    ldr r2, =500000
wait:
    subs r2, #1
    bne wait
    b again
outer:
    store 0xe000e200, 0x80
    dsb
    isb
    movs r2, #200
delay:
    subs r2, #1
    bne delay
    bx lr
inner:
    movs r2, #100
work:
    subs r2, #1
    bne work
    bx lr
fault:
    b fault
.ltorg
