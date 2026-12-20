    .syntax unified
    .cpu cortex-m4
    .thumb

    .equ SRAM_BASE,      0x20000000
    .equ RCC_AHB1ENR,    0x40023830
    .equ RCC_APB2ENR,    0x40023844
    .equ GPIOC_MODER,    0x40020800
    .equ ADC_CCR,        0x40012304
    .equ ADC1_SR,        0x40012000
    .equ ADC1_CR1,       0x40012004
    .equ ADC1_CR2,       0x40012008
    .equ ADC1_SMPR1,     0x4001200C
    .equ ADC1_SQR1,      0x4001202C
    .equ ADC1_SQR3,      0x40012034
    .equ ADC1_DR,        0x4001204C

    .equ DMA2_LISR,      0x40026400
    .equ DMA2_LIFCR,     0x40026408
    .equ DMA2_S0CR,      0x40026410
    .equ DMA2_S0NDTR,    0x40026414
    .equ DMA2_S0PAR,     0x40026418
    .equ DMA2_S0M0AR,    0x4002641C

    .equ NVIC_ISER1,     0xE000E104
    .equ NVIC_ICER1,     0xE000E184
    .equ IRQ56_MASK,     0x01000000

    /* Circular buffer: 16 halfwords (32 bytes) at 0x20000104..0x20000123 */
    .equ BUF_GUARD_L,    0x20000100
    .equ BUF_BASE,       0x20000104
    .equ BUF_HALF1,      0x20000114
    .equ BUF_GUARD_R,    0x20000124
    .equ ROUND1_SNAP,    0x20000200
    .equ ROUND2_SNAP,    0x20000220

    .text
    .balign 4
    .global vectors
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 70
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma2_s0_irq - vectors
    .rept 25
    .word 0x08000001 + fault - vectors
    .endr

    .thumb_func
fault:
    b fault

    .thumb_func
reset:
    /* Clear mailbox & counters at 0x20000000..0x20000024 */
    ldr r4, =SRAM_BASE
    movs r0, #0
    str r0, [r4, #0x00]         /* cmd */
    str r0, [r4, #0x04]         /* arg */
    str r0, [r4, #0x08]         /* ack */
    str r0, [r4, #0x0C]         /* ready flag */
    str r0, [r4, #0x10]         /* ht_isr_count */
    str r0, [r4, #0x14]         /* tc_isr_count */
    str r0, [r4, #0x18]         /* ndtr_at_first_ht */
    str r0, [r4, #0x1C]         /* ndtr_at_first_tc */
    str r0, [r4, #0x20]         /* slow_mode */

    /* Initialize circular buffer sentinels and zero payload */
    ldr r1, =BUF_GUARD_L
    ldr r0, =0xA5A55A5A
    str r0, [r1]
    ldr r1, =BUF_BASE
    movs r0, #0
    movs r2, #8
zero_buf:
    str r0, [r1], #4
    subs r2, r2, #1
    bne zero_buf
    ldr r1, =BUF_GUARD_R
    ldr r0, =0x5A5AA5A5
    str r0, [r1]

    /* Clear round1 & round2 snapshot areas (16 words) */
    ldr r1, =ROUND1_SNAP
    movs r0, #0
    movs r2, #16
zero_snaps:
    str r0, [r1], #4
    subs r2, r2, #1
    bne zero_snaps

    /* Enable GPIOC + DMA2 clocks (AHB1ENR) and ADC1 clock (APB2ENR) */
    ldr r0, =RCC_AHB1ENR
    ldr r1, =0x00400004
    str r1, [r0]
    ldr r0, =RCC_APB2ENR
    ldr r1, =0x00000100
    str r1, [r0]

    /* PC0 (IN10) & PC1 (IN11) analog mode */
    ldr r0, =GPIOC_MODER
    movs r1, #0x0F
    str r1, [r0]

    /* ADC common prescaler /4 */
    ldr r0, =ADC_CCR
    ldr r1, =0x00010000
    str r1, [r0]

    /* Sample times: IN10 = code 3 (56 cycles), IN11 = code 4 (84 cycles) in SMPR1 */
    ldr r0, =ADC1_SMPR1
    movs r1, #0x23              /* bits[2:0]=3 (IN10), bits[5:3]=4 (IN11) */
    str r1, [r0]

    /* Regular sequence: L=1 (2 conversions), SQ1=10 (IN10), SQ2=11 (IN11) */
    ldr r0, =ADC1_SQR1
    ldr r1, =0x00100000
    str r1, [r0]
    ldr r0, =ADC1_SQR3
    ldr r1, =0x0000016A         /* (11 << 5) | 10 */
    str r1, [r0]

    /* ADC1_CR1: 12-bit (RES=00), SCAN=1 (bit 8) */
    ldr r0, =ADC1_CR1
    ldr r1, =0x00000100
    str r1, [r0]

    /* ADC1_CR2: ADON=1, CONT=1, DMA=1, DDS=1 (not started yet until cmd=1) */
    ldr r0, =ADC1_CR2
    ldr r1, =0x00000303
    str r1, [r0]

    /* Configure DMA2 Stream0: CH0, P2M, 16-bit PSIZE/MSIZE, MINC=1, CIRC=1, TCIE=1, HTIE=1, EN=1 */
    ldr r0, =DMA2_S0CR
    movs r1, #0
    str r1, [r0]
    ldr r0, =DMA2_LIFCR
    movs r1, #0x3D
    str r1, [r0]
    ldr r0, =DMA2_S0PAR
    ldr r1, =ADC1_DR
    str r1, [r0]
    ldr r0, =DMA2_S0M0AR
    ldr r1, =BUF_BASE
    str r1, [r0]
    ldr r0, =DMA2_S0NDTR
    movs r1, #16
    str r1, [r0]
    ldr r0, =DMA2_S0CR
    ldr r1, =0x00002D19         /* MSIZE=16b(0x2000) PSIZE=16b(0x800) MINC(0x400) CIRC(0x100) TCIE(0x10) HTIE(0x8) EN(0x1) */
    str r1, [r0]

    /* Enable DMA2 Stream0 IRQ (IRQ 56) in NVIC */
    ldr r0, =NVIC_ISER1
    ldr r1, =IRQ56_MASK
    str r1, [r0]

    movs r0, #1
    str r0, [r4, #0x0C]         /* ready = 1 */

loop:
    ldr r0, [r4, #0x00]
    cmp r0, #0
    beq loop

    cmp r0, #1
    beq cmd_start_adc
    cmp r0, #2
    beq cmd_slow_consumer
    cmp r0, #3
    beq cmd_disable_dma_req
    cmp r0, #4
    beq cmd_resume_normal
    b ack_cmd

    /* Cmd 1: Start continuous ADC1 conversions (SWSTART) */
cmd_start_adc:
    ldr r0, =ADC1_CR2
    ldr r1, =0x40000303
    str r1, [r0]
    b ack_cmd

    /* Cmd 2: Enter slow-consumer mode (mask DMA2_S0 IRQ so HT/TC flags are not consumed) */
cmd_slow_consumer:
    movs r1, #1
    str r1, [r4, #0x20]
    ldr r0, =NVIC_ICER1
    ldr r1, =IRQ56_MASK
    str r1, [r0]
    b ack_cmd

    /* Cmd 3: Disable ADC1_CR2.DMA request bit while keeping ADC1 running -> SRAM must freeze */
cmd_disable_dma_req:
    ldr r0, =ADC1_CR2
    ldr r1, =0x40000203         /* DMA=0, DDS=1, CONT=1, ADON=1, SWSTART=1 */
    str r1, [r0]
    b ack_cmd

    /* Cmd 4: Re-enable ADC1_CR2.DMA & clear pending flags to resume normal circular capture */
cmd_resume_normal:
    movs r1, #0
    str r1, [r4, #0x20]
    ldr r0, =DMA2_LIFCR
    movs r1, #0x3D
    str r1, [r0]
    ldr r0, =NVIC_ISER1
    ldr r1, =IRQ56_MASK
    str r1, [r0]
    ldr r0, =ADC1_CR2
    ldr r1, =0x40000303
    str r1, [r0]

ack_cmd:
    movs r0, #0
    str r0, [r4, #0x00]
    ldr r1, [r4, #0x08]
    adds r1, r1, #1
    str r1, [r4, #0x08]
    b loop

    .thumb_func
dma2_s0_irq:
    push {r4-r7, lr}
    ldr r4, =SRAM_BASE
    ldr r5, =DMA2_LISR
    ldr r6, [r5]

    /* Check HTIF0 (bit 4 = 0x10) */
    tst r6, #0x10
    beq check_tc
    ldr r0, =DMA2_LIFCR
    movs r1, #0x10
    str r1, [r0]
    ldr r0, [r4, #0x10]
    adds r0, r0, #1
    str r0, [r4, #0x10]
    cmp r0, #1
    bne check_tc
    /* Save NDTR at first HT (expected 8) and copy half0 (4 words = 8 halfwords) */
    ldr r1, =DMA2_S0NDTR
    ldr r2, [r1]
    str r2, [r4, #0x18]
    ldr r1, =BUF_BASE
    ldr r2, =ROUND1_SNAP
    movs r3, #4
copy_r1_h0:
    ldr r7, [r1], #4
    str r7, [r2], #4
    subs r3, r3, #1
    bne copy_r1_h0

check_tc:
    /* Check TCIF0 (bit 5 = 0x20) */
    tst r6, #0x20
    beq irq_done
    ldr r0, =DMA2_LIFCR
    movs r1, #0x20
    str r1, [r0]
    ldr r0, [r4, #0x14]
    adds r0, r0, #1
    str r0, [r4, #0x14]
    cmp r0, #1
    bne check_tc_r2
    /* Save NDTR at first TC (reloaded to 16 or 0) and copy half1 (4 words = 8 halfwords) */
    ldr r1, =DMA2_S0NDTR
    ldr r2, [r1]
    str r2, [r4, #0x1C]
    ldr r1, =BUF_HALF1
    ldr r2, =ROUND1_SNAP + 16
    movs r3, #4
copy_r1_h1:
    ldr r7, [r1], #4
    str r7, [r2], #4
    subs r3, r3, #1
    bne copy_r1_h1
    b irq_done

check_tc_r2:
    cmp r0, #2
    bne irq_done
    /* Copy full 16-halfword buffer (8 words) for round-2 overwrite check */
    ldr r1, =BUF_BASE
    ldr r2, =ROUND2_SNAP
    movs r3, #8
copy_r2:
    ldr r7, [r1], #4
    str r7, [r2], #4
    subs r3, r3, #1
    bne copy_r2

irq_done:
    pop {r4-r7, pc}

    .ltorg
