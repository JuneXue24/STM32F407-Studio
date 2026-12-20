    .syntax unified
    .cpu cortex-m4
    .thumb

    /* v0.26.0 兼容矩阵：寄存器直驱版 (REG) 最小探针工程
     * 初始化顺序 (initOrderTag=0x01020304):
     *   Startup -> RCC(HSE+PLL 168MHz) -> 统一时钟门控 -> GPIO(LED/ADC)
     *   -> TIM4(PWM 1kHz 50%) -> USART1(115200) -> DMA2+ADC1 -> NVIC -> 业务输出
     */
    .equ PROBE_BASE,     0x20000400
    .equ PROBE_MAGIC,    0x4D415458     /* "MATX" */
    .equ FLAVOR_REG,     1
    .equ INIT_ORDER_REG, 0x01020304
    .equ ADC_BUF_BASE,   0x20000420

    .equ RCC_CR,         0x40023800
    .equ RCC_PLLCFGR,    0x40023804
    .equ RCC_CFGR,       0x40023808
    .equ RCC_AHB1ENR,    0x40023830
    .equ RCC_APB1ENR,    0x40023840
    .equ RCC_APB2ENR,    0x40023844

    .equ GPIOC_MODER,    0x40020800
    .equ GPIOC_ODR,      0x40020814

    .equ USART1_SR,      0x40011000
    .equ USART1_DR,      0x40011004
    .equ USART1_BRR,     0x40011008
    .equ USART1_CR1,     0x4001100C

    .equ TIM4_CR1,       0x40000800
    .equ TIM4_SR,        0x40000810
    .equ TIM4_EGR,       0x40000814
    .equ TIM4_CCMR1,     0x40000818
    .equ TIM4_CCER,      0x40000820
    .equ TIM4_PSC,       0x40000828
    .equ TIM4_ARR,       0x4000082C
    .equ TIM4_CCR1,      0x40000834

    .equ ADC_CCR,        0x40012304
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
    .equ IRQ_MASK_BOTH,  0x01000020     /* IRQ37(USART1) | IRQ56(DMA2_S0) */

    .text
    .balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 51
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + usart1_irq - vectors
    .rept 18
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
    /* === 阶段 0: Startup === */
    ldr r4, =PROBE_BASE
    ldr r0, =PROBE_MAGIC
    str r0, [r4, #0x00]
    movs r0, #FLAVOR_REG
    str r0, [r4, #0x04]
    movs r0, #0x01                      /* stage: startup */
    str r0, [r4, #0x08]
    ldr r0, =INIT_ORDER_REG
    str r0, [r4, #0x0C]
    movs r0, #0
    str r0, [r4, #0x10]                 /* irqCount */
    str r0, [r4, #0x18]                 /* waitFlagCode */
    str r0, [r4, #0x1C]                 /* selfReport */

    /* 清空 ADC DMA 缓冲 (16 半字 = 8 字) */
    ldr r1, =ADC_BUF_BASE
    movs r2, #8
reg_zero_buf:
    str r0, [r1], #4
    subs r2, r2, #1
    bne reg_zero_buf

    /* === 阶段 1: Clock Switch (HSE 25MHz -> PLL 168MHz, APB1=42MHz, APB2=84MHz) === */
    ldr r5, =RCC_CR
    ldr r0, [r5]
    orr r0, r0, #0x00010000             /* HSEON */
    str r0, [r5]
    movs r0, #1                         /* wait: HSERDY */
    str r0, [r4, #0x18]
reg_wait_hse:
    ldr r0, [r5]
    tst r0, #0x00020000
    beq reg_wait_hse

    ldr r1, =0x07405419                 /* M=25, N=336, P=2, Q=7, PLLSRC=HSE */
    str r1, [r5, #0x04]
    ldr r0, [r5]
    orr r0, r0, #0x01000000             /* PLLON */
    str r0, [r5]
    movs r0, #2                         /* wait: PLLRDY */
    str r0, [r4, #0x18]
reg_wait_pll:
    ldr r0, [r5]
    tst r0, #0x02000000
    beq reg_wait_pll

    ldr r1, =0x00009402                 /* PPRE1=/4, PPRE2=/2, SW=PLL */
    str r1, [r5, #0x08]
    movs r0, #3                         /* wait: SWS==PLL */
    str r0, [r4, #0x18]
reg_wait_sws:
    ldr r0, [r5, #0x08]
    and r0, r0, #0x0C
    cmp r0, #0x08
    bne reg_wait_sws
    movs r0, #0
    str r0, [r4, #0x18]

    ldr r0, [r4, #0x08]
    orr r0, r0, #0x02                   /* stage: clockSwitch */
    str r0, [r4, #0x08]

    /* === 阶段 2: Peripheral Init (REG 直写顺序: 时钟 -> GPIO -> TIM4 -> USART1 -> DMA2/ADC1) === */
    ldr r0, =RCC_AHB1ENR
    ldr r1, =0x0040000D                 /* GPIOA|GPIOC|GPIOD|DMA2 */
    str r1, [r0]
    ldr r0, =RCC_APB1ENR
    movs r1, #0x00000004                /* TIM4 */
    str r1, [r0]
    ldr r0, =RCC_APB2ENR
    ldr r1, =0x00000110                 /* USART1 | ADC1 */
    str r1, [r0]

    /* GPIO: PC0/PC1 模拟, PC4-PC7 推挽输出 */
    ldr r0, =GPIOC_MODER
    ldr r1, =0x0000550F
    str r1, [r0]

    /* TIM4 CH1 PWM: PSC=83, ARR=999 (1000us/1kHz @ 84MHz), CCR1=500 (50%) */
    ldr r6, =TIM4_CR1
    movs r1, #83
    str r1, [r6, #0x28]
    movw r1, #999
    str r1, [r6, #0x2C]
    movw r1, #500
    str r1, [r6, #0x34]
    movs r1, #0x68
    str r1, [r6, #0x18]
    movs r1, #0x01
    str r1, [r6, #0x20]
    movs r1, #0x01
    str r1, [r6, #0x14]
    movs r1, #0x00
    str r1, [r6, #0x10]
    movs r1, #0x81
    str r1, [r6, #0x00]

    /* USART1: BRR=729 (84MHz/115200), UE|RXNEIE|TE|RE */
    ldr r7, =USART1_SR
    movw r1, #729
    str r1, [r7, #0x08]
    movw r1, #0x202C
    str r1, [r7, #0x0C]

    /* DMA2 Stream0 + ADC1 2通道循环采集 */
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
    ldr r1, =ADC_BUF_BASE
    str r1, [r0]
    ldr r0, =DMA2_S0NDTR
    movs r1, #16
    str r1, [r0]
    ldr r0, =DMA2_S0CR
    ldr r1, =0x00002D19
    str r1, [r0]

    ldr r0, =ADC_CCR
    ldr r1, =0x00010000
    str r1, [r0]
    ldr r0, =ADC1_SMPR1
    movs r1, #0x23
    str r1, [r0]
    ldr r0, =ADC1_SQR1
    ldr r1, =0x00100000
    str r1, [r0]
    ldr r0, =ADC1_SQR3
    ldr r1, =0x0000016A
    str r1, [r0]
    ldr r0, =ADC1_CR1
    ldr r1, =0x00000100
    str r1, [r0]
    ldr r0, =ADC1_CR2
    ldr r1, =0x00000303
    str r1, [r0]

    ldr r0, [r4, #0x08]
    orr r0, r0, #0x04                   /* stage: peripheralInit */
    str r0, [r4, #0x08]

    /* === 阶段 3: Interrupt Enable === */
    ldr r0, =NVIC_ISER1
    ldr r1, =IRQ_MASK_BOTH
    str r1, [r0]
    ldr r0, [r4, #0x08]
    orr r0, r0, #0x08                   /* stage: interrupt */
    str r0, [r4, #0x08]

    /* 受控卡死注入钩子：若外部在启动前将 faultInjectCmd 置 1，则模拟等待 PLLI2SRDY 卡住 */
    ldr r0, [r4, #0x14]
    cmp r0, #1
    beq reg_forced_stall

    /* === 阶段 4: Business Output (LED + USART1 + ADC SWSTART) === */
    ldr r0, =GPIOC_ODR
    movs r1, #0xA0                      /* PC4=0(亮), PC5=1(灭), PC6=0(亮), PC7=1(灭) */
    str r1, [r0]

    bl send_sync_ok

    ldr r0, =ADC1_CR2
    ldr r1, =0x40000303                 /* SWSTART */
    str r1, [r0]

    ldr r0, [r4, #0x08]
    orr r0, r0, #0x10                   /* stage: businessOutput */
    str r0, [r4, #0x08]
    movs r0, #1
    str r0, [r4, #0x1C]                 /* selfReport = 1 */

reg_idle:
    ldr r0, [r4, #0x14]
    cmp r0, #1
    beq reg_forced_stall
    b reg_idle

reg_forced_stall:
    movs r0, #9                         /* waitFlagCode = 9 (RCC_CR.PLLI2SRDY) */
    str r0, [r4, #0x18]
    ldr r5, =RCC_CR
reg_stall_loop:
    ldr r0, [r5]
    tst r0, #0x08000000                 /* PLLI2SRDY bit27 (未开启 PLLI2S，永不置位) */
    beq reg_stall_loop
    b reg_idle

    .thumb_func
send_sync_ok:
    push {lr}
    movs r0, #'S'
    bl uart1_putc
    movs r0, #'Y'
    bl uart1_putc
    movs r0, #'N'
    bl uart1_putc
    movs r0, #'C'
    bl uart1_putc
    movs r0, #'-'
    bl uart1_putc
    movs r0, #'O'
    bl uart1_putc
    movs r0, #'K'
    bl uart1_putc
    movs r0, #10
    bl uart1_putc
    pop {pc}

    .thumb_func
uart1_putc:
    ldr r2, =USART1_SR
uart1_wait_txe:
    ldr r1, [r2, #0x00]
    tst r1, #0x80
    beq uart1_wait_txe
    str r0, [r2, #0x04]
    bx lr

    .thumb_func
usart1_irq:
    push {r4-r5, lr}
    ldr r5, =USART1_SR
    ldr r0, [r5, #0x00]
    tst r0, #0x20                       /* RXNE */
    beq u1_done
    ldr r1, [r5, #0x04]
u1_echo_wait:
    ldr r0, [r5, #0x00]
    tst r0, #0x80
    beq u1_echo_wait
    str r1, [r5, #0x04]
    ldr r4, =PROBE_BASE
    ldr r0, [r4, #0x10]
    adds r0, r0, #1
    str r0, [r4, #0x10]
u1_done:
    pop {r4-r5, pc}

    .thumb_func
dma2_s0_irq:
    push {r4-r5, lr}
    ldr r5, =DMA2_LISR
    ldr r0, [r5]
    tst r0, #0x30                       /* HTIF0 | TCIF0 */
    beq d2_done
    and r1, r0, #0x30
    ldr r2, =DMA2_LIFCR
    str r1, [r2]
    ldr r4, =PROBE_BASE
    ldr r0, [r4, #0x10]
    adds r0, r0, #1
    str r0, [r4, #0x10]
d2_done:
    pop {r4-r5, pc}

    .ltorg
