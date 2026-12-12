.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 70
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma_irq - vectors
    .rept 25
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

reset:
    store 0x40023830, 0x00400004
    store 0x40023844, 0x100
    store 0x40020800, 0x0f
    store 0x40012304, 0x10000
    store 0x4001200c, 0x3f
    store 0x4001202c, 0x100000
    store 0x40012034, 0x16a
    store 0x40012004, 0x100
    store 0x40012008, 0x301
    store 0x40026418, 0x4001204c
    store 0x4002641c, 0x20000000
    store 0x40026414, 2
    store 0x40026410, 0x5411
    store 0xE000E104, 0x1000000
    store 0x40012008, 0x40000301
idle:
    b idle

dma_irq:
    @ Renode's STM32DMA does not auto-reload CIRC. Re-arm in software.
    store 0x40026410, 0
    store 0x40026408, 0x3d
    ldr r0, =0x20000008
    ldr r1, [r0]
    adds r1, #1
    str r1, [r0]
    store 0x40026414, 2
    store 0x40026410, 0x5411
    store 0x40012008, 0x40000301
    bx lr
fault:
    b fault
.ltorg
