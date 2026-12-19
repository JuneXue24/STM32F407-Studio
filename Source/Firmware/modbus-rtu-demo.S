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

    @ Assert DE=1 and transmit Modbus RTU FC03: 01 03 00 00 00 02 C4 0B
    movs r0, #16
    str r0, [r4, #20]
    adr r2, request_frame
    movs r3, #8
send_loop:
    ldrb r0, [r2], #1
    str r0, [r5, #4]
    subs r3, r3, #1
    bne send_loop

    @ Wait for bytes to shift out, then pull DE=0 to receive slave response
    movw r2, #50000
wait_tx:
    subs r2, r2, #1
    bne wait_tx
    movs r0, #0
    str r0, [r4, #20]

    @ Capture up to 16 response bytes into 0x20000000, count at 0x20000010
    movs r7, #0
recv_loop:
    ldr r0, [r5]
    tst r0, #32
    beq recv_loop
    ldr r1, [r5, #4]
    cmp r7, #16
    bhs recv_loop
    strb r1, [r6, r7]
    adds r7, r7, #1
    str r7, [r6, #16]
    b recv_loop

.balign 4
request_frame:
    .byte 0x01, 0x03, 0x00, 0x00, 0x00, 0x02, 0xC4, 0x0B

fault:
    b fault
.ltorg
