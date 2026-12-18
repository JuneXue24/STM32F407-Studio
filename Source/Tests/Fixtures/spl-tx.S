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

@ SPL order. Both ports use halfword USART accesses and word DMA accesses.
.macro transmit stream, usart, priority, divider
    ldr r2, =\usart
    ldr r1, =\divider
    strh r1, [r2,#8]
    ldr r1, =0x200c
    strh r1, [r2,#12]

    ldr r0, =\stream
    ldr r1, =0x08000440 | (\priority << 16)
    str r1, [r0]
    movs r1, #7
    str r1, [r0,#4]
    adds r1, r2, #4
    str r1, [r0,#8]
    ldr r1, =0x20000748
    str r1, [r0,#12]
    ldrh r1, [r2,#20]
    orr r1, r1, #128
    strh r1, [r2,#20]
    ldrh r1, [r2,#20]
    tst r1, #128
    beq fault
    ldr r1, [r0]
    orr r1, r1, #1
    str r1, [r0]
.endm

reset:
    store 0x40023830, 0x00600001
    store 0x40023840, 0x20000
    store 0x40023844, 0x10
    store 0x20000748, 0x6c6c6548
    store 0x2000074c, 0x0000216f
    transmit 0x400264b8, 0x40011000, 2, 729
    transmit 0x400260a0, 0x40004400, 1, 364

    @ USART2 RX, DMA1 Stream5. Preserve DMAT while setting DMAR.
    store 0x40026088, 0x08030400
    store 0x4002608c, 8
    store 0x40026090, 0x40004404
    store 0x40026094, 0x20000800
    ldr r0, =0x40026088
    ldr r1, [r0]
    orr r1, r1, #1
    str r1, [r0]
    ldr r2, =0x40004400
    ldrh r1, [r2,#20]
    orr r1, r1, #64
    strh r1, [r2,#20]
poll:
    ldrh r1, [r2]
    tst r1, #16
    beq poll
    ldrh r1, [r2,#4]
    b poll
fault:
    b fault
.ltorg
