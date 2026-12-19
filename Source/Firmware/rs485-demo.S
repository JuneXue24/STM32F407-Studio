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
    @ Enable GPIOA (bit 0) and GPIOB (bit 1) clocks
    ldr r0, =0x40023830
    movs r1, #0x03
    str r1, [r0]

    @ Enable USART2 clock (RCC_APB1ENR bit 17)
    ldr r0, =0x40023840
    movs r1, #0
    movt r1, #2
    str r1, [r0]

    @ Configure PA4 as general-purpose output (DE or DE+/RE), initially LOW (receive)
    ldr r4, =0x40020000
    movs r0, #0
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

    @ Phase 1: Attempt TX while DE=0 (expected to be dropped by RS485 transceiver)
    movs r0, #0xee
    str r0, [r5, #4]
    bl delay_short

    @ Phase 2: Assert DE=1, transmit "RS485", wait for shift-out, then return DE=0
    movs r0, #16
    str r0, [r4, #20]
    movs r0, #'R'
    str r0, [r5, #4]
    movs r0, #'S'
    str r0, [r5, #4]
    movs r0, #'4'
    str r0, [r5, #4]
    movs r0, #'8'
    str r0, [r5, #4]
    movs r0, #'5'
    str r0, [r5, #4]
    bl delay_frame
    movs r0, #0
    str r0, [r4, #20]

    @ Phase 3: Half-duplex echo loop (RX with DE=0, then DE=1 -> TX -> wait -> DE=0)
main_loop:
    ldr r0, [r5]
    tst r0, #32
    beq main_loop
    ldr r1, [r5, #4]
    movs r0, #16
    str r0, [r4, #20]
    str r1, [r5, #4]
    bl delay_frame
    movs r0, #0
    str r0, [r4, #20]
    b main_loop

delay_short:
    movw r2, #4000
1:
    subs r2, r2, #1
    bne 1b
    bx lr

delay_frame:
    movw r2, #40000
2:
    subs r2, r2, #1
    bne 2b
    bx lr

fault:
    b fault
.ltorg
