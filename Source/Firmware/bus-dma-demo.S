    .syntax unified
    .cpu cortex-m4
    .thumb

    .equ SRAM_BASE,      0x20000000
    .equ RCC_AHB1ENR,    0x40023830
    .equ RCC_APB1ENR,    0x40023840
    .equ RCC_APB2ENR,    0x40023844

    .equ GPIOB_MODER,    0x40020400
    .equ GPIOB_ODR,      0x40020414

    .equ USART1_SR,      0x40011000
    .equ USART1_DR,      0x40011004
    .equ USART1_BRR,     0x40011008
    .equ USART1_CR1,     0x4001100C
    .equ USART1_CR3,     0x40011014

    .equ USART2_SR,      0x40004400
    .equ USART2_DR,      0x40004404
    .equ USART2_BRR,     0x40004408
    .equ USART2_CR1,     0x4000440C
    .equ USART2_CR3,     0x40004414

    .equ SPI1_CR1,       0x40013000
    .equ SPI1_CR2,       0x40013004
    .equ SPI1_SR,        0x40013008
    .equ SPI1_DR,        0x4001300C

    .equ I2C1_CR1,       0x40005400
    .equ I2C1_CR2,       0x40005404
    .equ I2C1_DR,        0x40005410
    .equ I2C1_SR1,       0x40005414
    .equ I2C1_SR2,       0x40005418
    .equ I2C1_CCR,       0x4000541C
    .equ I2C1_TRISE,     0x40005420

    .equ I2C2_CR1,       0x40005800
    .equ I2C2_CR2,       0x40005804
    .equ I2C2_DR,        0x40005810
    .equ I2C2_SR1,       0x40005814
    .equ I2C2_SR2,       0x40005818
    .equ I2C2_CCR,       0x4000581C
    .equ I2C2_TRISE,     0x40005820

    .equ DMA1_LISR,      0x40026000
    .equ DMA1_HISR,      0x40026004
    .equ DMA1_LIFCR,     0x40026008
    .equ DMA1_HIFCR,     0x4002600C
    .equ DMA1_S0CR,      0x40026010
    .equ DMA1_S0NDTR,    0x40026014
    .equ DMA1_S0PAR,     0x40026018
    .equ DMA1_S0M0AR,    0x4002601C
    .equ DMA1_S2CR,      0x40026040
    .equ DMA1_S2NDTR,    0x40026044
    .equ DMA1_S2PAR,     0x40026048
    .equ DMA1_S2M0AR,    0x4002604C
    .equ DMA1_S5CR,      0x40026088
    .equ DMA1_S5NDTR,    0x4002608C
    .equ DMA1_S5PAR,     0x40026090
    .equ DMA1_S5M0AR,    0x40026094
    .equ DMA1_S6CR,      0x400260A0
    .equ DMA1_S6NDTR,    0x400260A4
    .equ DMA1_S6PAR,     0x400260A8
    .equ DMA1_S6M0AR,    0x400260AC
    .equ DMA1_S7CR,      0x400260B8
    .equ DMA1_S7NDTR,    0x400260BC
    .equ DMA1_S7PAR,     0x400260C0
    .equ DMA1_S7M0AR,    0x400260C4

    .equ DMA2_LISR,      0x40026400
    .equ DMA2_HISR,      0x40026404
    .equ DMA2_LIFCR,     0x40026408
    .equ DMA2_HIFCR,     0x4002640C
    .equ DMA2_S0CR,      0x40026410
    .equ DMA2_S0NDTR,    0x40026414
    .equ DMA2_S0PAR,     0x40026418
    .equ DMA2_S0M0AR,    0x4002641C
    .equ DMA2_S3CR,      0x40026458
    .equ DMA2_S3NDTR,    0x4002645C
    .equ DMA2_S3PAR,     0x40026460
    .equ DMA2_S3M0AR,    0x40026464
    .equ DMA2_S5CR,      0x40026488
    .equ DMA2_S5NDTR,    0x4002648C
    .equ DMA2_S5PAR,     0x40026490
    .equ DMA2_S5M0AR,    0x40026494
    .equ DMA2_S7CR,      0x400264B8
    .equ DMA2_S7NDTR,    0x400264BC
    .equ DMA2_S7PAR,     0x400264C0
    .equ DMA2_S7M0AR,    0x400264C4

    .equ NVIC_ISER0,     0xE000E100
    .equ NVIC_ISER1,     0xE000E104
    .equ NVIC_ISER2,     0xE000E108

    /* Buffers in SRAM */
    .equ U1_RX_BUF,      0x20000100     /* 64 bytes */
    .equ U2_RX_BUF,      0x20000180     /* 64 bytes */
    .equ U1_TX_BUF,      0x20000200     /* 32 bytes */
    .equ SPI_TX_BUF,     0x20000240     /* 32 bytes */
    .equ SPI_RX_BUF,     0x20000280     /* 32 bytes */
    .equ I2C_TX_BUF,     0x200002C0     /* 16 bytes */
    .equ I2C_RX_BUF,     0x200002E0     /* 16 bytes */

    .text
    .balign 4
    .global vectors
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 25                            /* vectors 2..26 (exc 2..15 + IRQ 0..10) */
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma1_s0_irq - vectors  /* IRQ 11 (vec 27): DMA1_Stream0 */
    .word 0x08000001 + fault - vectors        /* IRQ 12 (vec 28) */
    .word 0x08000001 + dma1_s2_irq - vectors  /* IRQ 13 (vec 29): DMA1_Stream2 */
    .rept 3                                   /* IRQ 14..16 (vec 30..32) */
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma1_s6_irq - vectors  /* IRQ 17 (vec 33): DMA1_Stream6 */
    .rept 19                                  /* IRQ 18..36 (vec 34..52) */
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + usart1_irq - vectors   /* IRQ 37 (vec 53): USART1 */
    .word 0x08000001 + usart2_irq - vectors   /* IRQ 38 (vec 54): USART2 */
    .rept 17                                  /* IRQ 39..55 (vec 55..71) */
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma2_s0_irq - vectors  /* IRQ 56 (vec 72): DMA2_Stream0 */
    .rept 2                                   /* IRQ 57..58 (vec 73..74) */
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma2_s3_irq - vectors  /* IRQ 59 (vec 75): DMA2_Stream3 */
    .rept 10                                  /* IRQ 60..69 (vec 76..85) */
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + dma2_s7_irq - vectors  /* IRQ 70 (vec 86): DMA2_Stream7 */
    .rept 11                                  /* IRQ 71..81 */
    .word 0x08000001 + fault - vectors
    .endr

    .thumb_func
fault:
    b fault

    .thumb_func
reset:
    /* Zero mailbox 0x20000000..0x20000060 */
    ldr r4, =SRAM_BASE
    movs r0, #0
    movs r1, #0
zero_mb:
    str r0, [r4, r1]
    adds r1, r1, #4
    cmp r1, #0x64
    blo zero_mb

    /* Enable peripheral clocks */
    ldr r0, =RCC_AHB1ENR
    ldr r1, =0x00600003         /* GPIOA | GPIOB | DMA1 | DMA2 */
    str r1, [r0]
    ldr r0, =RCC_APB1ENR
    ldr r1, =0x00620000         /* USART2 (17) | I2C1 (21) | I2C2 (22) */
    str r1, [r0]
    ldr r0, =RCC_APB2ENR
    ldr r1, =0x00001010         /* USART1 (4) | SPI1 (12) */
    str r1, [r0]

    /* PB14 output, CS high (inactive) */
    ldr r0, =GPIOB_MODER
    ldr r1, =0x10000000         /* PB14 = 01 (output) */
    str r1, [r0]
    ldr r0, =GPIOB_ODR
    ldr r1, =0x00004000         /* PB14 = 1 */
    str r1, [r0]

    /* Setup USART1: 115200, UE|RE|TE|IDLEIE, DMAR|DMAT */
    ldr r0, =USART1_BRR
    ldr r1, =0x000002D9
    str r1, [r0]
    ldr r0, =USART1_CR3
    movs r1, #0xC0              /* DMAT (0x80) | DMAR (0x40) */
    str r1, [r0]
    ldr r0, =USART1_CR1
    ldr r1, =0x0000201C         /* UE | IDLEIE | TE | RE */
    str r1, [r0]

    /* Arm USART1 RX on DMA2_S5: CH4, P2M, MINC, CIRC, EN */
    ldr r0, =DMA2_S5PAR
    ldr r1, =USART1_DR
    str r1, [r0]
    ldr r0, =DMA2_S5M0AR
    ldr r1, =U1_RX_BUF
    str r1, [r0]
    ldr r0, =DMA2_S5NDTR
    movs r1, #64
    str r1, [r0]
    ldr r0, =DMA2_S5CR
    ldr r1, =0x08000501         /* CH4 | MINC | CIRC | EN */
    str r1, [r0]

    /* Setup USART2: 115200, UE|RE|TE|IDLEIE, DMAR|DMAT */
    ldr r0, =USART2_BRR
    ldr r1, =0x0000016C
    str r1, [r0]
    ldr r0, =USART2_CR3
    movs r1, #0xC0
    str r1, [r0]
    ldr r0, =USART2_CR1
    ldr r1, =0x0000201C
    str r1, [r0]

    /* Arm USART2 RX on DMA1_S5: CH4, P2M, MINC, CIRC, EN */
    ldr r0, =DMA1_S5PAR
    ldr r1, =USART2_DR
    str r1, [r0]
    ldr r0, =DMA1_S5M0AR
    ldr r1, =U2_RX_BUF
    str r1, [r0]
    ldr r0, =DMA1_S5NDTR
    movs r1, #64
    str r1, [r0]
    ldr r0, =DMA1_S5CR
    ldr r1, =0x08000501         /* CH4 | MINC | CIRC | EN */
    str r1, [r0]

    /* Setup SPI1: Master, SPE, SSM, SSI, TXDMAEN|RXDMAEN */
    ldr r0, =SPI1_CR2
    movs r1, #0x03              /* TXDMAEN | RXDMAEN */
    str r1, [r0]
    ldr r0, =SPI1_CR1
    ldr r1, =0x00000344         /* SSM | SSI | SPE | MSTR */
    str r1, [r0]

    /* Setup I2C1 & I2C2 */
    ldr r0, =I2C1_CR2
    ldr r1, =0x0000082A         /* DMAEN (0x800) | FREQ=42 */
    str r1, [r0]
    ldr r0, =I2C1_CCR
    movs r1, #210
    str r1, [r0]
    ldr r0, =I2C1_TRISE
    movs r1, #43
    str r1, [r0]
    ldr r0, =I2C1_CR1
    ldr r1, =0x00000401         /* ACK | PE */
    str r1, [r0]

    ldr r0, =I2C2_CR2
    ldr r1, =0x0000082A         /* DMAEN | FREQ=42 */
    str r1, [r0]
    ldr r0, =I2C2_CCR
    movs r1, #210
    str r1, [r0]
    ldr r0, =I2C2_TRISE
    movs r1, #43
    str r1, [r0]
    ldr r0, =I2C2_CR1
    ldr r1, =0x00000401         /* ACK | PE */
    str r1, [r0]

    /* Enable NVIC IRQs */
    ldr r0, =NVIC_ISER0
    ldr r1, =0x00022800         /* IRQ 11 (DMA1_S0) | 13 (DMA1_S2) | 17 (DMA1_S6) */
    str r1, [r0]
    ldr r0, =NVIC_ISER1
    ldr r1, =0x09000060         /* IRQ 37 (U1) | 38 (U2) | 56 (DMA2_S0) | 59 (DMA2_S3) */
    str r1, [r0]
    ldr r0, =NVIC_ISER2
    ldr r1, =0x00000040         /* IRQ 70 (DMA2_S7) */
    str r1, [r0]

    movs r0, #1
    str r0, [r4, #0x0C]         /* ready = 1 */

main_loop:
    ldr r0, [r4, #0x00]
    cmp r0, #0
    beq main_loop
    cmp r0, #1
    beq do_cmd1_uart_tx
    cmp r0, #2
    beq do_cmd2_spi_w25q64
    cmp r0, #3
    beq do_cmd3_i2c1_eeprom
    cmp r0, #4
    beq do_cmd4_i2c2_tmp102
    cmp r0, #5
    beq do_cmd5_error_map
    cmp r0, #6
    beq do_cmd6_revoke
    b finish_cmd

/* Cmd 1: USART1 TX DMA 6 bytes "U1DMA!" (last byte = 0x21) */
do_cmd1_uart_tx:
    ldr r1, =U1_TX_BUF
    movs r0, #0x55
    strb r0, [r1, #0]
    movs r0, #0x31
    strb r0, [r1, #1]
    movs r0, #0x44
    strb r0, [r1, #2]
    movs r0, #0x4D
    strb r0, [r1, #3]
    movs r0, #0x41
    strb r0, [r1, #4]
    movs r0, #0x21
    strb r0, [r1, #5]

    ldr r0, =DMA2_HIFCR
    ldr r1, =0x0F400000         /* clear S7 flags */
    str r1, [r0]
    ldr r0, =DMA2_S7PAR
    ldr r1, =USART1_DR
    str r1, [r0]
    ldr r0, =DMA2_S7M0AR
    ldr r1, =U1_TX_BUF
    str r1, [r0]
    ldr r0, =DMA2_S7NDTR
    movs r1, #6
    str r1, [r0]
    ldr r0, =DMA2_S7CR
    ldr r1, =0x08000451         /* CH4 | MINC | M2P(0x40) | TCIE(0x10) | EN(1) */
    str r1, [r0]
wait_u1_tx:
    ldr r0, [r4, #0x28]
    cmp r0, #0
    beq wait_u1_tx
    b finish_cmd

/* Helper: SPI1 full-duplex DMA transfer of r2 bytes (SPI_TX_BUF -> SPI_RX_BUF) with CS low/high */
spi1_xfer:
    push {r4-r7, lr}
    ldr r4, =SRAM_BASE
    /* Assert CS low (PB14=0) */
    ldr r0, =GPIOB_ODR
    movs r1, #0
    str r1, [r0]

    /* Clear DMA2_S0 and DMA2_S3 flags */
    ldr r0, =DMA2_LIFCR
    ldr r1, =0x0F40003D
    str r1, [r0]

    /* Record baseline TC counts */
    ldr r5, [r4, #0x2C]         /* spi_rx_tc_irq */
    ldr r6, [r4, #0x30]         /* spi_tx_tc_irq */

    /* Arm RX first: DMA2_S0, CH3, P2M, MINC, TCIE, EN */
    ldr r0, =DMA2_S0PAR
    ldr r1, =SPI1_DR
    str r1, [r0]
    ldr r0, =DMA2_S0M0AR
    ldr r1, =SPI_RX_BUF
    str r1, [r0]
    ldr r0, =DMA2_S0NDTR
    str r2, [r0]
    ldr r0, =DMA2_S0CR
    ldr r1, =0x06000411         /* CH3 | MINC | P2M | TCIE | EN */
    str r1, [r0]

    /* Arm TX: DMA2_S3, CH3, M2P, MINC, TCIE, EN */
    ldr r0, =DMA2_S3PAR
    ldr r1, =SPI1_DR
    str r1, [r0]
    ldr r0, =DMA2_S3M0AR
    ldr r1, =SPI_TX_BUF
    str r1, [r0]
    ldr r0, =DMA2_S3NDTR
    str r2, [r0]
    ldr r0, =DMA2_S3CR
    ldr r1, =0x06000451         /* CH3 | MINC | M2P | TCIE | EN */
    str r1, [r0]

wait_spi_done:
    ldr r0, [r4, #0x2C]
    cmp r0, r5
    beq wait_spi_done
    ldr r0, [r4, #0x30]
    cmp r0, r6
    beq wait_spi_done

    /* Deassert CS high (PB14=1) */
    ldr r0, =GPIOB_ODR
    ldr r1, =0x00004000
    str r1, [r0]
    pop {r4-r7, pc}

/* Cmd 2: W25Q64 256-byte page boundary write (0x0000FC..0x0000FF + 0x000100..0x000103) & full-duplex read */
do_cmd2_spi_w25q64:
    /* WREN (0x06) */
    ldr r1, =SPI_TX_BUF
    movs r0, #0x06
    strb r0, [r1, #0]
    movs r2, #1
    bl spi1_xfer

    /* Page Program 1: 0x02 00 00 FC A1 A2 A3 A4 (8 bytes) */
    ldr r1, =SPI_TX_BUF
    movs r0, #0x02
    strb r0, [r1, #0]
    movs r0, #0x00
    strb r0, [r1, #1]
    strb r0, [r1, #2]
    movs r0, #0xFC
    strb r0, [r1, #3]
    movs r0, #0xA1
    strb r0, [r1, #4]
    movs r0, #0xA2
    strb r0, [r1, #5]
    movs r0, #0xA3
    strb r0, [r1, #6]
    movs r0, #0xA4
    strb r0, [r1, #7]
    movs r2, #8
    bl spi1_xfer

    /* WREN (0x06) */
    ldr r1, =SPI_TX_BUF
    movs r0, #0x06
    strb r0, [r1, #0]
    movs r2, #1
    bl spi1_xfer

    /* Page Program 2: 0x02 00 01 00 A5 A6 A7 A8 (8 bytes) */
    ldr r1, =SPI_TX_BUF
    movs r0, #0x02
    strb r0, [r1, #0]
    movs r0, #0x00
    strb r0, [r1, #1]
    movs r0, #0x01
    strb r0, [r1, #2]
    movs r0, #0x00
    strb r0, [r1, #3]
    movs r0, #0xA5
    strb r0, [r1, #4]
    movs r0, #0xA6
    strb r0, [r1, #5]
    movs r0, #0xA7
    strb r0, [r1, #6]
    movs r0, #0xA8
    strb r0, [r1, #7]
    movs r2, #8
    bl spi1_xfer

    /* Full-duplex Read across boundary: 0x03 00 00 FC + 8 dummy bytes (12 bytes total) */
    ldr r1, =SPI_TX_BUF
    movs r0, #0x03
    strb r0, [r1, #0]
    movs r0, #0x00
    strb r0, [r1, #1]
    strb r0, [r1, #2]
    movs r0, #0xFC
    strb r0, [r1, #3]
    movs r0, #0xFF
    strb r0, [r1, #4]
    strb r0, [r1, #5]
    strb r0, [r1, #6]
    strb r0, [r1, #7]
    strb r0, [r1, #8]
    strb r0, [r1, #9]
    strb r0, [r1, #10]
    strb r0, [r1, #11]
    movs r2, #12
    bl spi1_xfer

    /* Verify SPI_RX_BUF[4..11] == A1..A8 */
    ldr r1, =SPI_RX_BUF
    movs r2, #0
    movs r3, #0xA1
chk_spi_loop:
    adds r0, r2, #4
    ldrb r5, [r1, r0]
    cmp r5, r3
    bne spi_bad
    adds r3, r3, #1
    adds r2, r2, #1
    cmp r2, #8
    blo chk_spi_loop
    movs r0, #1
    str r0, [r4, #0x50]
    b finish_cmd
spi_bad:
    movs r0, #0
    str r0, [r4, #0x50]
    b finish_cmd

/* Helper: I2C1 DMA TX of r2 bytes from I2C_TX_BUF to address 0xA0 */
i2c1_dma_tx:
    push {r4-r7, lr}
    ldr r4, =SRAM_BASE
    ldr r5, [r4, #0x34]         /* i2c1_tx_tc_irq */
    /* START */
    ldr r0, =I2C1_CR1
    ldr r1, =0x00000501         /* ACK | START | PE */
    str r1, [r0]
wait_i2c1_sb_tx:
    ldr r0, =I2C1_SR1
    ldr r1, [r0]
    tst r1, #0x01
    beq wait_i2c1_sb_tx
    /* Send 0xA0 */
    ldr r0, =I2C1_DR
    movs r1, #0xA0
    str r1, [r0]
wait_i2c1_addr_tx:
    ldr r0, =I2C1_SR1
    ldr r1, [r0]
    tst r1, #0x02
    beq wait_i2c1_addr_tx
    ldr r0, =I2C1_SR2
    ldr r1, [r0]

    /* Clear DMA1_S6 flags & arm DMA1_S6 CH1 M2P */
    ldr r0, =DMA1_HIFCR
    ldr r1, =0x003D0000
    str r1, [r0]
    ldr r0, =DMA1_S6PAR
    ldr r1, =I2C1_DR
    str r1, [r0]
    ldr r0, =DMA1_S6M0AR
    ldr r1, =I2C_TX_BUF
    str r1, [r0]
    ldr r0, =DMA1_S6NDTR
    str r2, [r0]
    ldr r0, =DMA1_S6CR
    ldr r1, =0x02000451         /* CH1 | MINC | M2P | TCIE | EN */
    str r1, [r0]

wait_i2c1_tx_tc:
    ldr r0, [r4, #0x34]
    cmp r0, r5
    beq wait_i2c1_tx_tc

    /* STOP */
    ldr r0, =I2C1_CR1
    ldr r1, =0x00000601         /* STOP | ACK | PE */
    str r1, [r0]
    pop {r4-r7, pc}

/* Helper: AT24C02 busy wait (ACK polling) */
eeprom_busy_wait:
    push {r0-r3, lr}
    movs r3, #40
ee_delay:
    subs r3, r3, #1
    bne ee_delay
    pop {r0-r3, pc}

/* Cmd 3: AT24C02 8-byte page boundary write (0x04..0x07 + 0x08..0x0B) & Repeated START + LAST DMA read */
do_cmd3_i2c1_eeprom:
    /* Page 0 tail: reg=0x04, B1 B2 B3 B4 (5 bytes) */
    ldr r1, =I2C_TX_BUF
    movs r0, #0x04
    strb r0, [r1, #0]
    movs r0, #0xB1
    strb r0, [r1, #1]
    movs r0, #0xB2
    strb r0, [r1, #2]
    movs r0, #0xB3
    strb r0, [r1, #3]
    movs r0, #0xB4
    strb r0, [r1, #4]
    movs r2, #5
    bl i2c1_dma_tx
    bl eeprom_busy_wait

    /* Page 1 head: reg=0x08, B5 B6 B7 B8 (5 bytes) */
    ldr r1, =I2C_TX_BUF
    movs r0, #0x08
    strb r0, [r1, #0]
    movs r0, #0xB5
    strb r0, [r1, #1]
    movs r0, #0xB6
    strb r0, [r1, #2]
    movs r0, #0xB7
    strb r0, [r1, #3]
    movs r0, #0xB8
    strb r0, [r1, #4]
    movs r2, #5
    bl i2c1_dma_tx
    bl eeprom_busy_wait

    /* Write register pointer 0x04, then Repeated START + LAST DMA RX 8 bytes */
    ldr r0, =I2C1_CR1
    ldr r1, =0x00000501         /* ACK | START | PE */
    str r1, [r0]
wait_ee_sb1:
    ldr r0, =I2C1_SR1
    ldr r1, [r0]
    tst r1, #0x01
    beq wait_ee_sb1
    ldr r0, =I2C1_DR
    movs r1, #0xA0
    str r1, [r0]
wait_ee_addr1:
    ldr r0, =I2C1_SR1
    ldr r1, [r0]
    tst r1, #0x02
    beq wait_ee_addr1
    ldr r0, =I2C1_SR2
    ldr r1, [r0]
    ldr r0, =I2C1_DR
    movs r1, #0x04
    str r1, [r0]

    /* Repeated START with CR2.LAST | DMAEN */
    ldr r0, =I2C1_CR2
    ldr r1, =0x0000182A         /* LAST (0x1000) | DMAEN (0x800) | 42 */
    str r1, [r0]
    ldr r0, =I2C1_CR1
    ldr r1, =0x00000501         /* ACK | START | PE */
    str r1, [r0]
wait_ee_sb2:
    ldr r0, =I2C1_SR1
    ldr r1, [r0]
    tst r1, #0x01
    beq wait_ee_sb2
    ldr r0, =I2C1_DR
    movs r1, #0xA1
    str r1, [r0]
wait_ee_addr2:
    ldr r0, =I2C1_SR1
    ldr r1, [r0]
    tst r1, #0x02
    beq wait_ee_addr2
    ldr r0, =I2C1_SR2
    ldr r1, [r0]

    ldr r5, [r4, #0x38]         /* i2c1_rx_tc_irq */
    ldr r0, =DMA1_LIFCR
    movs r1, #0x3D
    str r1, [r0]
    ldr r0, =DMA1_S0PAR
    ldr r1, =I2C1_DR
    str r1, [r0]
    ldr r0, =DMA1_S0M0AR
    ldr r1, =I2C_RX_BUF
    str r1, [r0]
    ldr r0, =DMA1_S0NDTR
    movs r1, #8
    str r1, [r0]
    ldr r0, =DMA1_S0CR
    ldr r1, =0x02000411         /* CH1 | MINC | P2M | TCIE | EN */
    str r1, [r0]
wait_ee_rx:
    ldr r0, [r4, #0x38]
    cmp r0, r5
    beq wait_ee_rx
    ldr r0, =I2C1_CR1
    ldr r1, =0x00000201         /* STOP | PE */
    str r1, [r0]

    /* Verify I2C_RX_BUF[0..7] == B1..B8 */
    ldr r1, =I2C_RX_BUF
    movs r2, #0
    movs r3, #0xB1
chk_ee_loop:
    ldrb r5, [r1, r2]
    cmp r5, r3
    bne ee_bad
    adds r3, r3, #1
    adds r2, r2, #1
    cmp r2, #8
    blo chk_ee_loop
    movs r0, #1
    str r0, [r4, #0x54]
    b finish_cmd
ee_bad:
    movs r0, #0
    str r0, [r4, #0x54]
    b finish_cmd

/* Helper: I2C2 DMA RX of r2 bytes from TMP102 (0x48) reg 0x00 into I2C_RX_BUF */
i2c2_tmp102_read:
    push {r4-r7, lr}
    ldr r4, =SRAM_BASE
    /* Write pointer 0x00 */
    ldr r0, =I2C2_CR1
    ldr r1, =0x00000501
    str r1, [r0]
wait_t_sb1:
    ldr r0, =I2C2_SR1
    ldr r1, [r0]
    tst r1, #0x01
    beq wait_t_sb1
    ldr r0, =I2C2_DR
    movs r1, #0x90              /* TMP102 write addr */
    str r1, [r0]
wait_t_addr1:
    ldr r0, =I2C2_SR1
    ldr r1, [r0]
    tst r1, #0x02
    beq wait_t_addr1
    ldr r0, =I2C2_SR2
    ldr r1, [r0]
    ldr r0, =I2C2_DR
    movs r1, #0x00              /* temp register 0x00 */
    str r1, [r0]

    /* Repeated START with LAST | DMAEN */
    ldr r0, =I2C2_CR2
    ldr r1, =0x0000182A
    str r1, [r0]
    ldr r0, =I2C2_CR1
    ldr r1, =0x00000501
    str r1, [r0]
wait_t_sb2:
    ldr r0, =I2C2_SR1
    ldr r1, [r0]
    tst r1, #0x01
    beq wait_t_sb2
    ldr r0, =I2C2_DR
    movs r1, #0x91              /* TMP102 read addr */
    str r1, [r0]
wait_t_addr2:
    ldr r0, =I2C2_SR1
    ldr r1, [r0]
    tst r1, #0x02
    beq wait_t_addr2
    ldr r0, =I2C2_SR2
    ldr r1, [r0]

    ldr r5, [r4, #0x3C]         /* i2c2_rx_tc_irq */
    ldr r0, =DMA1_LIFCR
    ldr r1, =0x003D0000         /* clear S2 flags */
    str r1, [r0]
    ldr r0, =DMA1_S2PAR
    ldr r1, =I2C2_DR
    str r1, [r0]
    ldr r0, =DMA1_S2M0AR
    ldr r1, =I2C_RX_BUF
    str r1, [r0]
    ldr r0, =DMA1_S2NDTR
    str r2, [r0]
    ldr r0, =DMA1_S2CR
    ldr r1, =0x0E000411         /* CH7 | MINC | P2M | TCIE | EN */
    str r1, [r0]
wait_t_rx:
    ldr r0, [r4, #0x3C]
    cmp r0, r5
    beq wait_t_rx
    ldr r0, =I2C2_CR1
    ldr r1, =0x00000201         /* STOP | PE */
    str r1, [r0]
    pop {r4-r7, pc}

/* Cmd 4: TMP102 1-byte half-read + STOP, then 2-byte full re-read */
do_cmd4_i2c2_tmp102:
    movs r2, #1
    bl i2c2_tmp102_read
    ldr r1, =I2C_RX_BUF
    ldrb r0, [r1, #0]
    str r0, [r4, #0x58]         /* tmp102_half_byte */

    movs r2, #2
    bl i2c2_tmp102_read
    ldr r1, =I2C_RX_BUF
    ldrb r0, [r1, #0]
    ldrb r2, [r1, #1]
    lsls r0, r0, #8
    orrs r0, r0, r2
    str r0, [r4, #0x5C]         /* tmp102_full_word */
    b finish_cmd

/* Cmd 5: Error mapping (wrong channel on SPI1 TX and I2C1 TX -> TEIF + TEIE IRQ) */
do_cmd5_error_map:
    /* SPI1 TX on DMA2_S3 with invalid CH0 (expected CH3) */
    ldr r0, =DMA2_LIFCR
    ldr r1, =0x0F400000
    str r1, [r0]
    ldr r0, =DMA2_S3PAR
    ldr r1, =SPI1_DR
    str r1, [r0]
    ldr r0, =DMA2_S3M0AR
    ldr r1, =SPI_TX_BUF
    str r1, [r0]
    ldr r0, =DMA2_S3NDTR
    movs r1, #4
    str r1, [r0]
    ldr r0, =DMA2_S3CR
    ldr r1, =0x00000445         /* CH0 (wrong!) | MINC | M2P | TEIE(4) | EN(1) */
    str r1, [r0]

    /* I2C1 TX on DMA1_S6 with invalid CH4 (expected CH1) */
    ldr r0, =DMA1_HIFCR
    ldr r1, =0x003D0000
    str r1, [r0]
    ldr r0, =DMA1_S6PAR
    ldr r1, =I2C1_DR
    str r1, [r0]
    ldr r0, =DMA1_S6M0AR
    ldr r1, =I2C_TX_BUF
    str r1, [r0]
    ldr r0, =DMA1_S6NDTR
    movs r1, #4
    str r1, [r0]
    ldr r0, =DMA1_S6CR
    ldr r1, =0x08000445         /* CH4 (wrong!) | MINC | M2P | TEIE(4) | EN(1) */
    str r1, [r0]
    b finish_cmd

/* Cmd 6: Mid-transfer revoke on USART1 TX (DMA2_S7) — verify remaining > 0 and zero duplicate TC */
do_cmd6_revoke:
    ldr r0, [r4, #0x28]
    str r0, [r4, #0x48]         /* revoke_tc_before */

    ldr r0, =DMA2_HIFCR
    ldr r1, =0x0F400000
    str r1, [r0]
    ldr r0, =DMA2_S7PAR
    ldr r1, =USART1_DR
    str r1, [r0]
    ldr r0, =DMA2_S7M0AR
    ldr r1, =U1_TX_BUF
    str r1, [r0]
    ldr r0, =DMA2_S7NDTR
    movs r1, #32
    str r1, [r0]
    ldr r0, =DMA2_S7CR
    ldr r1, =0x08000451         /* CH4 | MINC | M2P | TCIE | EN */
    str r1, [r0]

    /* Short delay, then revoke EN=0 mid-transfer */
    movs r2, #80
rev_delay1:
    subs r2, r2, #1
    bne rev_delay1

    ldr r0, =DMA2_S7CR
    ldr r1, =0x08000450         /* EN=0 */
    str r1, [r0]

    ldr r0, =DMA2_S7NDTR
    ldr r1, [r0]
    str r1, [r4, #0x44]         /* revoke_rem */

    movs r2, #200
rev_delay2:
    subs r2, r2, #1
    bne rev_delay2

    ldr r0, [r4, #0x28]
    str r0, [r4, #0x4C]         /* revoke_tc_after */

finish_cmd:
    movs r0, #0
    str r0, [r4, #0x00]
    ldr r1, [r4, #0x08]
    adds r1, r1, #1
    str r1, [r4, #0x08]
    b main_loop

/* ISRs */
    .thumb_func
usart1_irq:
    push {r4-r6, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =USART1_SR
    ldr r1, [r0]
    tst r1, #0x10               /* IDLE */
    beq u1_done
    ldr r0, =USART1_DR
    ldr r1, [r0]                /* SR+DR clears IDLE */
    ldr r0, =DMA2_S5NDTR
    ldr r2, [r0]
    movs r3, #64
    subs r3, r3, r2             /* received len */
    str r3, [r4, #0x14]
    cmp r3, #0
    beq u1_cnt
    ldr r5, =U1_RX_BUF
    subs r6, r3, #1
    ldrb r6, [r5, r6]
    str r6, [r4, #0x18]
u1_cnt:
    ldr r0, [r4, #0x10]
    adds r0, r0, #1
    str r0, [r4, #0x10]
    /* Re-arm DMA2_S5 to 64 bytes */
    ldr r0, =DMA2_S5CR
    movs r1, #0
    str r1, [r0]
    ldr r0, =DMA2_S5NDTR
    movs r1, #64
    str r1, [r0]
    ldr r0, =DMA2_S5CR
    ldr r1, =0x08000501
    str r1, [r0]
u1_done:
    pop {r4-r6, pc}

    .thumb_func
usart2_irq:
    push {r4-r6, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =USART2_SR
    ldr r1, [r0]
    tst r1, #0x10               /* IDLE */
    beq u2_done
    ldr r0, =USART2_DR
    ldr r1, [r0]
    ldr r0, =DMA1_S5NDTR
    ldr r2, [r0]
    movs r3, #64
    subs r3, r3, r2
    str r3, [r4, #0x20]
    cmp r3, #0
    beq u2_cnt
    ldr r5, =U2_RX_BUF
    subs r6, r3, #1
    ldrb r6, [r5, r6]
    str r6, [r4, #0x24]
u2_cnt:
    ldr r0, [r4, #0x1C]
    adds r0, r0, #1
    str r0, [r4, #0x1C]
    ldr r0, =DMA1_S5CR
    movs r1, #0
    str r1, [r0]
    ldr r0, =DMA1_S5NDTR
    movs r1, #64
    str r1, [r0]
    ldr r0, =DMA1_S5CR
    ldr r1, =0x08000501
    str r1, [r0]
u2_done:
    pop {r4-r6, pc}

    .thumb_func
dma2_s7_irq:
    push {r4, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =DMA2_HISR
    ldr r1, [r0]
    ldr r0, =DMA2_HIFCR
    ldr r2, =0x0F400000
    str r2, [r0]
    tst r1, #0x08000000         /* TCIF7 (bit 27) */
    beq d2s7_done
    ldr r0, [r4, #0x28]
    adds r0, r0, #1
    str r0, [r4, #0x28]
d2s7_done:
    pop {r4, pc}

    .thumb_func
dma2_s0_irq:
    push {r4, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =DMA2_LISR
    ldr r1, [r0]
    ldr r0, =DMA2_LIFCR
    movs r2, #0x3D
    str r2, [r0]
    tst r1, #0x20               /* TCIF0 */
    beq d2s0_done
    ldr r0, [r4, #0x2C]
    adds r0, r0, #1
    str r0, [r4, #0x2C]
d2s0_done:
    pop {r4, pc}

    .thumb_func
dma2_s3_irq:
    push {r4, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =DMA2_LISR
    ldr r1, [r0]
    ldr r0, =DMA2_LIFCR
    ldr r2, =0x0F400000
    str r2, [r0]
    tst r1, #0x02000000         /* TEIF3 (bit 25) */
    beq d2s3_tc
    ldr r0, [r4, #0x40]
    adds r0, r0, #1
    str r0, [r4, #0x40]
d2s3_tc:
    tst r1, #0x08000000         /* TCIF3 (bit 27) */
    beq d2s3_done
    ldr r0, [r4, #0x30]
    adds r0, r0, #1
    str r0, [r4, #0x30]
d2s3_done:
    pop {r4, pc}

    .thumb_func
dma1_s0_irq:
    push {r4, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =DMA1_LISR
    ldr r1, [r0]
    ldr r0, =DMA1_LIFCR
    movs r2, #0x3D
    str r2, [r0]
    tst r1, #0x20               /* TCIF0 */
    beq d1s0_done
    ldr r0, [r4, #0x38]
    adds r0, r0, #1
    str r0, [r4, #0x38]
d1s0_done:
    pop {r4, pc}

    .thumb_func
dma1_s2_irq:
    push {r4, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =DMA1_LISR
    ldr r1, [r0]
    ldr r0, =DMA1_LIFCR
    ldr r2, =0x003D0000
    str r2, [r0]
    tst r1, #0x00200000         /* TCIF2 (bit 21) */
    beq d1s2_done
    ldr r0, [r4, #0x3C]
    adds r0, r0, #1
    str r0, [r4, #0x3C]
d1s2_done:
    pop {r4, pc}

    .thumb_func
dma1_s6_irq:
    push {r4, lr}
    ldr r4, =SRAM_BASE
    ldr r0, =DMA1_HISR
    ldr r1, [r0]
    ldr r0, =DMA1_HIFCR
    ldr r2, =0x003D0000
    str r2, [r0]
    tst r1, #0x00080000         /* TEIF6 (bit 19) */
    beq d1s6_tc
    ldr r0, [r4, #0x40]
    adds r0, r0, #1
    str r0, [r4, #0x40]
d1s6_tc:
    tst r1, #0x00200000         /* TCIF6 (bit 21) */
    beq d1s6_done
    ldr r0, [r4, #0x34]
    adds r0, r0, #1
    str r0, [r4, #0x34]
d1s6_done:
    pop {r4, pc}

    .ltorg
