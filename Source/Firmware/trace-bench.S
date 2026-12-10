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

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

reset:
    store 0x40023830, 8
    store 0x40023840, 4
    @ PD12 delivers 50 kHz using the TIM4 reload limit of the 1.17.1 Renode model.
    store 0x40020c00, 0x02000000
    store 0x40020c24, 0x00020000
    store 0x40000828, 0
    store 0x4000082c, 200
    store 0x40000834, 100
    store 0x40000818, 0x68
    store 0x40000820, 1
    store 0x40000814, 1
    store 0x40000800, 1
idle:
    wfi
    b idle
    .ltorg
