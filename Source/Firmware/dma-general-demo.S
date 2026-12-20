    .syntax unified
    .cpu cortex-m4
    .thumb

    .equ SRAM_BASE,      0x20000000
    .equ DMA1_BASE,      0x40026000
    .equ DMA2_BASE,      0x40026400
    .equ USART1_DR,      0x40011004
    .equ CCM_BAD_ADDR,   0x10000000

    .equ DMA_LISR,       0x00
    .equ DMA_HISR,       0x04
    .equ DMA_LIFCR,      0x08
    .equ DMA_HIFCR,      0x0C

    /* Stream register offsets: base = 0x10 + 0x18 * stream */
    .equ S0_CR,          0x10
    .equ S0_NDTR,        0x14
    .equ S0_PAR,         0x18
    .equ S0_M0AR,        0x1C
    .equ S0_M1AR,        0x20

    .equ S1_CR,          0x28
    .equ S1_NDTR,        0x2C
    .equ S1_PAR,         0x30
    .equ S1_M0AR,        0x34

    .equ S2_CR,          0x40
    .equ S2_NDTR,        0x44
    .equ S2_PAR,         0x48
    .equ S2_M0AR,        0x4C
    .equ S2_M1AR,        0x50

    .equ S3_CR,          0x58
    .equ S3_NDTR,        0x5C
    .equ S3_PAR,         0x60
    .equ S3_M0AR,        0x64

    .equ S7_CR,          0xB8
    .equ S7_NDTR,        0xBC
    .equ S7_PAR,         0xC0
    .equ S7_M0AR,        0xC4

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
    str r0, [r4, #0x00]         /* cmd */
    str r0, [r4, #0x04]         /* arg */
    str r0, [r4, #0x08]         /* ack */
    str r0, [r4, #0x0C]         /* S0_CR readback after CH0/PL0 explicit overwrite */
    str r0, [r4, #0x10]         /* DMA2_LISR before LIFCR clear */
    str r0, [r4, #0x14]         /* DMA2_LISR after LIFCR clear */
    str r0, [r4, #0x18]         /* phase_done bitmask */

    /* ---- Initialize sentinel-guarded SRAM buffers ---- */
    /* SRC_BUF @ 0x20000104 (sentinels @ 0x100, 0x114) */
    ldr r1, =0x20000100
    ldr r0, =0xDEADBEEF
    str r0, [r1, #0x00]
    ldr r0, =0x11223344
    str r0, [r1, #0x04]
    ldr r0, =0x55667788
    str r0, [r1, #0x08]
    ldr r0, =0x99AABBCC
    str r0, [r1, #0x0C]
    ldr r0, =0xDDEEFF00
    str r0, [r1, #0x10]
    ldr r0, =0xCAFEBABE
    str r0, [r1, #0x14]

    /* DST0_BUF @ 0x20000204 (sentinels @ 0x200, 0x214) */
    ldr r1, =0x20000200
    ldr r0, =0xA5A5A5A5
    str r0, [r1, #0x00]
    movs r0, #0
    str r0, [r1, #0x04]
    str r0, [r1, #0x08]
    str r0, [r1, #0x0C]
    str r0, [r1, #0x10]
    ldr r0, =0x5A5A5A5A
    str r0, [r1, #0x14]

    /* CIRC_BUF @ 0x20000304 (sentinels @ 0x300, 0x30C) */
    ldr r1, =0x20000300
    ldr r0, =0x13579BDF
    str r0, [r1, #0x00]
    movs r0, #0
    str r0, [r1, #0x04]
    str r0, [r1, #0x08]
    ldr r0, =0x2468ACE0
    str r0, [r1, #0x0C]

    /* DBM0_BUF @ 0x20000404 (sentinels @ 0x400, 0x40C) */
    /* DBM1_BUF @ 0x20000424 (sentinels @ 0x420, 0x42C) */
    ldr r1, =0x20000400
    ldr r0, =0x11112222
    str r0, [r1, #0x00]
    movs r0, #0
    str r0, [r1, #0x04]
    str r0, [r1, #0x08]
    ldr r0, =0x33334444
    str r0, [r1, #0x0C]
    ldr r0, =0x55556666
    str r0, [r1, #0x20]
    movs r0, #0
    str r0, [r1, #0x24]
    str r0, [r1, #0x28]
    ldr r0, =0x77778888
    str r0, [r1, #0x2C]

    /* ---- Scenario 1: CR-first order + explicit CH0/PL0 overwrite + Normal 32-bit M2M ---- */
    ldr r5, =DMA2_BASE
    ldr r6, =DMA1_BASE

    /* Seed CH5 + PL3 first, then overwrite with CH0 + PL0 */
    ldr r0, =0x0A030080         /* CHSEL=5, PL=3, DIR=M2M */
    str r0, [r5, #S0_CR]

    /* Write CR BEFORE PAR/M0AR/NDTR (SPL DMA_Init order) with explicit CH0 & PL0 */
    ldr r0, =0x00005698         /* CH0, PL0, MSIZE=32b, PSIZE=32b, MINC, PINC, DIR=M2M, TCIE, HTIE */
    str r0, [r5, #S0_CR]
    ldr r1, [r5, #S0_CR]
    str r1, [r4, #0x0C]         /* save readback: must have CHSEL=0, PL=0 */

    ldr r0, =0x20000104
    str r0, [r5, #S0_PAR]
    ldr r0, =0x20000204
    str r0, [r5, #S0_M0AR]
    movs r0, #4
    str r0, [r5, #S0_NDTR]
    movs r0, #0x3D
    str r0, [r5, #DMA_LIFCR]

    /* Enable S0 via read-modify-write */
    ldr r0, [r5, #S0_CR]
    orrs r0, r0, #1
    str r0, [r5, #S0_CR]

wait_s0:
    ldr r0, [r5, #S0_CR]
    tst r0, #1
    bne wait_s0

    /* Record LISR before and after LIFCR clear */
    ldr r0, [r5, #DMA_LISR]
    str r0, [r4, #0x10]
    movs r0, #0x3D
    str r0, [r5, #DMA_LIFCR]
    ldr r0, [r5, #DMA_LISR]
    str r0, [r4, #0x14]

    movs r0, #1
    str r0, [r4, #0x18]

loop:
    ldr r0, [r4, #0x00]
    cmp r0, #0
    beq loop

    cmp r0, #1
    beq cmd_circular_start
    cmp r0, #2
    beq cmd_circular_abort
    cmp r0, #3
    beq cmd_dbm_start
    cmp r0, #4
    beq cmd_dbm_stop
    cmp r0, #5
    beq cmd_error_cases
    cmp r0, #6
    beq cmd_clear_errors
    b ack_cmd

    /* Cmd 1: Reverse register write order (PAR/M0AR/NDTR -> CR+EN) + Circular M2M on DMA2 S1 */
cmd_circular_start:
    ldr r0, =0x20000104
    str r0, [r5, #S1_PAR]
    ldr r0, =0x20000304
    str r0, [r5, #S1_M0AR]
    movs r0, #2
    str r0, [r5, #S1_NDTR]
    ldr r0, =0x00000F40         /* 0x3D << 6 */
    str r0, [r5, #DMA_LIFCR]
    ldr r0, =0x02025781         /* CH1, PL2, MSIZE=32b, PSIZE=32b, MINC, PINC, CIRC=1, DIR=M2M, EN=1 */
    str r0, [r5, #S1_CR]
    b ack_cmd

    /* Cmd 2: Mid-transfer disable on DMA2 S1 */
cmd_circular_abort:
    ldr r0, [r5, #S1_CR]
    bic r0, r0, #1
    str r0, [r5, #S1_CR]
    b ack_cmd

    /* Cmd 3: Double-buffer M2M (DBM=1, M0AR/M1AR) on DMA2 S2 */
cmd_dbm_start:
    ldr r0, =0x20000104
    str r0, [r5, #S2_PAR]
    ldr r0, =0x20000404
    str r0, [r5, #S2_M0AR]
    ldr r0, =0x20000424
    str r0, [r5, #S2_M1AR]
    movs r0, #2
    str r0, [r5, #S2_NDTR]
    ldr r0, =0x003D0000         /* 0x3D << 16 */
    str r0, [r5, #DMA_LIFCR]
    ldr r0, =0x00045681         /* CH0, PL0, DBM=1, MSIZE=32b, PSIZE=32b, MINC, PINC, DIR=M2M, EN=1 */
    str r0, [r5, #S2_CR]
    b ack_cmd

    /* Cmd 4: Stop double-buffer stream DMA2 S2 */
cmd_dbm_stop:
    ldr r0, [r5, #S2_CR]
    bic r0, r0, #1
    str r0, [r5, #S2_CR]
    b ack_cmd

    /* Cmd 5: Error cases — DMA1 M2M, CCM out-of-bounds, USART1 TX illegal CH3 */
cmd_error_cases:
    /* 5a: DMA1 S0 M2M (forbidden on DMA1 per RM0090) */
    ldr r0, =0x20000104
    str r0, [r6, #S0_PAR]
    ldr r0, =0x20000204
    str r0, [r6, #S0_M0AR]
    movs r0, #4
    str r0, [r6, #S0_NDTR]
    movs r0, #0x3D
    str r0, [r6, #DMA_LIFCR]
    ldr r0, =0x00005681         /* DIR=M2M, 32b, PINC, MINC, EN=1 */
    str r0, [r6, #S0_CR]

    /* 5b: DMA2 S3 M2M targeting CCM (0x10000000, out of DMA bounds) */
    ldr r0, =0x20000104
    str r0, [r5, #S3_PAR]
    ldr r0, =CCM_BAD_ADDR
    str r0, [r5, #S3_M0AR]
    movs r0, #4
    str r0, [r5, #S3_NDTR]
    ldr r0, =0x0F400000         /* 0x3D << 22 */
    str r0, [r5, #DMA_LIFCR]
    ldr r0, =0x00005681
    str r0, [r5, #S3_CR]

    /* 5c: DMA2 S7 USART1 TX with illegal CH3 (must be CH4; never silently fixed) */
    ldr r0, =USART1_DR
    str r0, [r5, #S7_PAR]
    ldr r0, =0x20000104
    str r0, [r5, #S7_M0AR]
    movs r0, #4
    str r0, [r5, #S7_NDTR]
    ldr r0, =0x0F400000         /* 0x3D << 22 */
    str r0, [r5, #DMA_HIFCR]
    ldr r0, =0x06000441         /* CH3 (illegal), 8b, MINC, DIR=M2P, EN=1 */
    str r0, [r5, #S7_CR]
    b ack_cmd

    /* Cmd 6: Clear all error flags via LIFCR/HIFCR */
cmd_clear_errors:
    movs r0, #0x3D
    str r0, [r6, #DMA_LIFCR]
    ldr r0, =0x0F400000
    str r0, [r5, #DMA_LIFCR]
    str r0, [r5, #DMA_HIFCR]

ack_cmd:
    movs r0, #0
    str r0, [r4, #0x00]
    ldr r1, [r4, #0x08]
    adds r1, r1, #1
    str r1, [r4, #0x08]
    b loop

    .ltorg
