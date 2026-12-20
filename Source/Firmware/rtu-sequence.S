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
    .rept 14
    vector fault
    .endr

reset:
    @ Enable GPIOA (bit 0) clock
    ldr r0, =0x40023830
    movs r1, #0x01
    str r1, [r0]

    @ Enable USART2 clock (RCC_APB1ENR bit 17)
    ldr r0, =0x40023840
    movs r1, #0
    movt r1, #2
    str r1, [r0]

    @ Clear SRAM response buffer 0x20000000..0x20000014
    ldr r6, =0x20000000
    movs r0, #0
    str r0, [r6]
    str r0, [r6, #4]
    str r0, [r6, #8]
    str r0, [r6, #12]
    str r0, [r6, #16]

    @ Configure PA4 as DE+/RE output push-pull, initially LOW (receive)
    ldr r4, =0x40020000
    str r0, [r4, #20]
    ldr r0, [r4]
    bic r0, r0, #(3 << 8)
    orr r0, r0, #(1 << 8)
    str r0, [r4]

    @ Configure USART2: 115200 baud (BRR = 364 @ 42 MHz), UE | TE | RE
    ldr r5, =0x40004400
    movw r0, #364
    str r0, [r5, #8]
    movw r0, #0x200c
    str r0, [r5, #12]

    @ 每轮独立保存前 16 字节，偏移 16 存实际接收长度。用 PA4 控制收发方向。
    adr r8, requests
    movs r7, #0
next_frame:
    movs r0, #0
    str r0, [r6, #16]
    movs r0, #16
    str r0, [r4, #20]
    movs r3, #8
send_byte:
    ldrb r0, [r8], #1
    str r0, [r5, #4]
    subs r3, r3, #1
    bne send_byte
    @ 第七轮刻意在最后一字节写入之后立即撤销 DE。
    cmp r7, #6
    beq release_bus
    movw r2, #50000
wait_tx:
    subs r2, r2, #1
    bne wait_tx
release_bus:
    movs r0, #0
    str r0, [r4, #20]
    movs r3, #0
    ldr r2, =120000
poll:
    ldr r0, [r5]
    tst r0, #32
    beq advance
    ldr r1, [r5, #4]
    cmp r3, #16
    bhs over
    strb r1, [r6, r3]
over:
    adds r3, r3, #1
advance:
    subs r2, r2, #1
    bne poll
    str r3, [r6, #16]
    adds r6, r6, #32
    adds r7, r7, #1
    cmp r7, #8
    bne next_frame
    str r7, [r6]
fault:
    b fault
.balign 4
requests:
    .byte 0x01, 0x06, 0x00, 0x06, 0x12, 0x34, 0x64, 0xbc @ 写寄存器 6
    .byte 0x01, 0x03, 0x00, 0x06, 0x00, 0x01, 0x64, 0x0b @ 读回 0x1234
    .byte 0x01, 0x03, 0x00, 0x10, 0x00, 0x01, 0x85, 0xcf @ 非法地址
    .byte 0x00, 0x06, 0x00, 0x06, 0x56, 0x78, 0x57, 0x98 @ 广播写 0x5678
    .byte 0x01, 0x06, 0x00, 0x06, 0xbe, 0xef, 0x59, 0xe6 @ 错误 CRC
    .byte 0x02, 0x03, 0x00, 0x06, 0x00, 0x01, 0x64, 0x38 @ 未接入的地址
    .byte 0x01, 0x06, 0x00, 0x06, 0xab, 0xcd, 0xd7, 0x6e @ 提前撤销 DE
    .byte 0x01, 0x03, 0x00, 0x06, 0x00, 0x01, 0x64, 0x0b @ 读回 0x5678
.ltorg
