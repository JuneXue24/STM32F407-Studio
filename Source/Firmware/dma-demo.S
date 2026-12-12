.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
#ifdef STREAM4
#define STREAM_BASE 0x40026470
#define CLEAR_FLAGS 0x4002640c
#define IRQ_MASK 0x10000000
#define BEFORE 74
#define AFTER 21
#else
#define STREAM_BASE 0x40026410
#define CLEAR_FLAGS 0x40026408
#define IRQ_MASK 0x1000000
#define BEFORE 70
#define AFTER 25
#endif
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept BEFORE
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma_irq - vectors
    .rept AFTER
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
    store STREAM_BASE+8, 0x4001204c
    store STREAM_BASE+12, 0x20000000
    store STREAM_BASE+4, 2
    store STREAM_BASE, 0x5411
    store 0xE000E104, IRQ_MASK
    store 0x40012008, 0x40000301
idle:
    b idle

dma_irq:
    @ Renode's STM32DMA does not auto-reload CIRC. Re-arm in software.
    store STREAM_BASE, 0
    store CLEAR_FLAGS, 0x3d
    ldr r0, =0x20000008
    ldr r1, [r0]
    adds r1, #1
    str r1, [r0]
    store STREAM_BASE+4, 2
    store STREAM_BASE, 0x5411
    store 0x40012008, 0x40000301
    bx lr
fault:
    b fault
.ltorg
