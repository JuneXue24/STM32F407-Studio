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
    .rept 19
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + copy_irq - vectors
    .word 0x08000001 + receive_irq - vectors
    .rept 11
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + send_irq - vectors
    .rept 11
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

reset:
    store 0x40023830, 0x00600001
    store 0x40023840, 0x20000
    store 0x40023844, 0x10
    store 0x40020000, 0x002800a0
    store 0x40020020, 0x7700
    store 0x40020024, 0x770
    store 0x40011008, 729
    store 0x40011014, 0xc0
    store 0x4001100c, 0x201c
    store 0x40004408, 364
    store 0x40004414, 0x80
    store 0x4000440c, 0x200c
    store 0xe000e104, 0x06000020
    store 0xe000e108, 0x40
    store 0x20000100, 0x44434241
    store 0x20000104, 0x48474645
    store 0x20000108, 0x4c4b4a49
    store 0x2000010c, 0x504f4e4d
    store 0x20000210, 0x12345678
    store 0x20000308, 0x13579bdf
    store 0x20000408, 0x2468ace0

    @ DMA2 Stream2 USART1 RX. Each bank holds eight bytes.
    store 0x40026448, 0x40011004
    store 0x4002644c, 0x20000300
    store 0x40026450, 0x20000400
    store 0x40026444, 8
    store 0x40026440, 0x08040519

    @ DMA2 Stream1 SRAM copy, then transmit the copy on USART1.
    store 0x40026430, 0x20000100
    store 0x40026434, 0x20000200
    store 0x4002642c, 16
    store 0x4002643c, 4
    store 0x40026428, 0x699
    ldr r0, =0x20000004
copy_wait:
    ldr r1, [r0]
    cmp r1, #0
    beq copy_wait
ready:
    store 0x400264c0, 0x40011004
    store 0x400264c4, 0x20000200
    store 0x400264bc, 16
    store 0x400264b8, 0x08000459
    @ DMA1 Stream6 USART2 TX, no interrupts.
    store 0x400260a8, 0x40004404
    store 0x400260ac, 0x20000100
    store 0x400260a4, 4
    store 0x400260a0, 0x08000441
wait:
    b wait

.macro dma_irq status, ht, tc, counters
    ldr r0, =\status
    ldr r1, [r0]
    and r1, r1, #(\ht | \tc)
    str r1, [r0,#8]
    ldr r2, =\counters
    tst r1, #\ht
    beq 1f
    ldr r3, [r2]
    adds r3, #1
    str r3, [r2]
1:
    tst r1, #\tc
    beq 2f
    ldr r3, [r2,#4]
    adds r3, #1
    str r3, [r2,#4]
2:
    dsb
    bx lr
.endm

copy_irq:
    dma_irq 0x40026400, 0x400, 0x800, 0x20000000
receive_irq:
    dma_irq 0x40026400, 0x100000, 0x200000, 0x20000008
send_irq:
    dma_irq 0x40026404, 0x4000000, 0x8000000, 0x20000010
idle1:
    ldr r0, =0x40011000
    ldr r1, [r0]
    ldr r1, [r0,#4]
    dsb
    bx lr
fault:
    b fault
.ltorg
