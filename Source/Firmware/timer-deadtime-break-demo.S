    .syntax unified
    .cpu cortex-m4
    .thumb

    .equ SRAM_BASE,      0x20000000
    .equ TIM1_BASE,      0x40010000
    .equ TIM8_BASE,      0x40010400

    .equ TIM_CR1,        0x00
    .equ TIM_CR2,        0x04
    .equ TIM_DIER,       0x0C
    .equ TIM_SR,         0x10
    .equ TIM_EGR,        0x14
    .equ TIM_CCMR1,      0x18
    .equ TIM_CCER,       0x20
    .equ TIM_PSC,        0x28
    .equ TIM_ARR,        0x2C
    .equ TIM_CCR1,       0x34
    .equ TIM_BDTR,       0x44

    .text
    .global vectors
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 14
    .word 0x08000001 + default_handler - vectors
    .endr
    .rept 82
    .word 0x08000001 + default_handler - vectors
    .endr

    .thumb_func
default_handler:
    b default_handler

    .thumb_func
reset:
    ldr r4, =SRAM_BASE
    movs r0, #0
    str r0, [r4, #0x00]         /* cmd: 0=idle, 1=write TIM1_BDTR, 2=clear BIF + write BDTR, 3=write TIM1_CR1 */
    str r0, [r4, #0x04]         /* arg */
    str r0, [r4, #0x08]         /* ack count */
    str r0, [r4, #0x10]         /* mirror TIM1_BDTR */
    str r0, [r4, #0x14]         /* mirror TIM1_SR */

    /* ---- TIM1: 16 MHz, PSC=0, ARR=1599 (100 us / 10 kHz), CCR1=800 (50%) ---- */
    /* CH1 (PA8) + CH1N (PB13), 初始零死区 DTG=0x00, BKE=1, BKP=1, MOE=1 */
    ldr r5, =TIM1_BASE
    movs r0, #0
    str r0, [r5, #TIM_PSC]
    ldr r0, =1599
    str r0, [r5, #TIM_ARR]
    ldr r0, =800
    str r0, [r5, #TIM_CCR1]
    movs r0, #0x68              /* OC1M=PWM1 (6), OC1PE=1 */
    str r0, [r5, #TIM_CCMR1]
    movs r0, #0x05              /* CC1E=1, CC1P=0, CC1NE=1, CC1NP=0 */
    str r0, [r5, #TIM_CCER]
    ldr r0, =0xB000             /* MOE=1, BKP=1, BKE=1, DTG=0x00 */
    str r0, [r5, #TIM_BDTR]
    movs r0, #1                 /* UG */
    str r0, [r5, #TIM_EGR]
    movs r0, #0x81              /* ARPE=1, CEN=1, CKD=0 */
    str r0, [r5, #TIM_CR1]

    /* ---- TIM8: 16 MHz, PSC=0, ARR=1599 (100 us / 10 kHz), CCR1=800 (50%) ---- */
    /* CH1 (PC6, 高有效) + CH1N (PA7, CC1NP=1 低有效), DTG=0x40 (64 ticks = 4 us) */
    ldr r6, =TIM8_BASE
    movs r0, #0
    str r0, [r6, #TIM_PSC]
    ldr r0, =1599
    str r0, [r6, #TIM_ARR]
    ldr r0, =800
    str r0, [r6, #TIM_CCR1]
    movs r0, #0x68              /* OC1M=PWM1, OC1PE=1 */
    str r0, [r6, #TIM_CCMR1]
    movs r0, #0x0D              /* CC1E=1, CC1P=0, CC1NE=1, CC1NP=1 (互补低有效) */
    str r0, [r6, #TIM_CCER]
    ldr r0, =0x8040             /* MOE=1, DTG=0x40 (4000 ns @ 16 MHz) */
    str r0, [r6, #TIM_BDTR]
    movs r0, #1                 /* UG */
    str r0, [r6, #TIM_EGR]
    movs r0, #0x81              /* ARPE=1, CEN=1 */
    str r0, [r6, #TIM_CR1]

loop:
    ldr r1, [r5, #TIM_BDTR]
    str r1, [r4, #0x10]
    ldr r2, [r5, #TIM_SR]
    str r2, [r4, #0x14]

    ldr r0, [r4, #0x00]
    cmp r0, #0
    beq loop

    ldr r3, [r4, #0x04]
    cmp r0, #1
    beq do_bdtr
    cmp r0, #2
    beq do_recover
    cmp r0, #3
    beq do_cr1
    b ack_cmd

do_bdtr:
    str r3, [r5, #TIM_BDTR]
    b ack_cmd

do_recover:
    ldr r1, =0xFF7F             /* rc_w0 清除 BIF (bit 7) */
    str r1, [r5, #TIM_SR]
    str r3, [r5, #TIM_BDTR]
    b ack_cmd

do_cr1:
    str r3, [r5, #TIM_CR1]

ack_cmd:
    movs r0, #0
    str r0, [r4, #0x00]
    ldr r1, [r4, #0x08]
    adds r1, r1, #1
    str r1, [r4, #0x08]
    b loop

    .ltorg
