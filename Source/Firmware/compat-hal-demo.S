    .syntax unified
    .cpu cortex-m4
    .thumb

    /* v0.26.0 兼容矩阵：HAL 库风格 (HAL) 最小探针工程
     * 初始化顺序 (initOrderTag=0x03040102):
     *   Startup -> HAL_Init(NVIC分组) -> SystemClock_Config(HSE+PLL)
     *   -> HAL_MspInit(统一时钟与引脚) -> HAL_TIM_PWM_Init -> HAL_UART_Init -> HAL_ADC_Start_DMA -> 业务输出
     */
    .equ PROBE_BASE,     0x20000400
    .equ PROBE_MAGIC,    0x4D415458
    .equ FLAVOR_HAL,     3
    .equ INIT_ORDER_HAL, 0x03040102
    .equ ADC_BUF_BASE,   0x20000420

    .equ SCB_AIRCR,      0xE000ED0C
    .equ RCC_CR,         0x40023800
    .equ RCC_AHB1ENR,    0x40023830
    .equ RCC_APB1ENR,    0x40023840
    .equ RCC_APB2ENR,    0x40023844
    .equ GPIOC_MODER,    0x40020800
    .equ GPIOC_ODR,      0x40020814
    .equ USART1_SR,      0x40011000
    .equ TIM4_CR1,       0x40000800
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
    .equ IRQ_MASK_BOTH,  0x01000020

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
    /* === 阶段 0: Startup + HAL_Init (设置 NVIC 优先级分组 4) === */
    ldr r4, =PROBE_BASE
    ldr r0, =PROBE_MAGIC
    str r0, [r4, #0x00]
    movs r0, #FLAVOR_HAL
    str r0, [r4, #0x04]
    movs r0, #0x01
    str r0, [r4, #0x08]
    ldr r0, =INIT_ORDER_HAL
    str r0, [r4, #0x0C]
    movs r0, #0
    str r0, [r4, #0x10]
    str r0, [r4, #0x18]
    str r0, [r4, #0x1C]

    ldr r0, =SCB_AIRCR
    ldr r1, =0x05FA0300                 /* NVIC_PRIORITYGROUP_4 */
    str r1, [r0]

    ldr r1, =ADC_BUF_BASE
    movs r2, #8
hal_zero_buf:
    str r0, [r1], #4
    subs r2, r2, #1
    bne hal_zero_buf

    /* === 阶段 1: SystemClock_Config === */
    ldr r5, =RCC_CR
    ldr r0, [r5]
    orr r0, r0, #0x00010000
    str r0, [r5]
    movs r0, #1
    str r0, [r4, #0x18]
hal_wait_hse:
    ldr r0, [r5]
    tst r0, #0x00020000
    beq hal_wait_hse
    ldr r1, =0x07405419
    str r1, [r5, #0x04]
    ldr r0, [r5]
    orr r0, r0, #0x01000000
    str r0, [r5]
    movs r0, #2
    str r0, [r4, #0x18]
hal_wait_pll:
    ldr r0, [r5]
    tst r0, #0x02000000
    beq hal_wait_pll
    ldr r1, =0x00009402
    str r1, [r5, #0x08]
    movs r0, #3
    str r0, [r4, #0x18]
hal_wait_sws:
    ldr r0, [r5, #0x08]
    and r0, r0, #0x0C
    cmp r0, #0x08
    bne hal_wait_sws
    movs r0, #0
    str r0, [r4, #0x18]

    ldr r0, [r4, #0x08]
    orr r0, r0, #0x02
    str r0, [r4, #0x08]

    /* === 阶段 2: HAL_MspInit + Handle Init (TIM4 PWM -> UART -> ADC/DMA) === */
    ldr r0, =RCC_AHB1ENR
    ldr r1, =0x0040000D
    str r1, [r0]
    ldr r0, =RCC_APB1ENR
    movs r1, #0x00000004
    str r1, [r0]
    ldr r0, =RCC_APB2ENR
    ldr r1, =0x00000110
    str r1, [r0]
    ldr r0, =GPIOC_MODER
    ldr r1, =0x0000550F
    str r1, [r0]

    /* HAL_TIM_PWM_Init + HAL_TIM_PWM_ConfigChannel + Start */
    ldr r6, =TIM4_CR1
    movs r1, #83
    str r1, [r6, #0x28]
    movw r1, #999
    str r1, [r6, #0x2C]
    movs r1, #0x68
    str r1, [r6, #0x18]
    movw r1, #500
    str r1, [r6, #0x34]
    movs r1, #0x01
    str r1, [r6, #0x20]
    movs r1, #0x01
    str r1, [r6, #0x14]
    movs r1, #0x00
    str r1, [r6, #0x10]
    movs r1, #0x81
    str r1, [r6, #0x00]

    /* HAL_UART_Init */
    ldr r7, =USART1_SR
    movw r1, #729
    str r1, [r7, #0x08]
    movw r1, #0x202C
    str r1, [r7, #0x0C]

    /* HAL_ADC_Init + HAL_DMA_Init */
    ldr r0, =ADC_CCR
    ldr r1, =0x00010000
    str r1, [r0]
    ldr r0, =ADC1_CR1
    ldr r1, =0x00000100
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
    ldr r0, =ADC1_CR2
    ldr r1, =0x00000303
    str r1, [r0]

    ldr r0, [r4, #0x08]
    orr r0, r0, #0x04
    str r0, [r4, #0x08]

    /* === 阶段 3: HAL_NVIC_EnableIRQ === */
    ldr r0, =NVIC_ISER1
    ldr r1, =IRQ_MASK_BOTH
    str r1, [r0]
    ldr r0, [r4, #0x08]
    orr r0, r0, #0x08
    str r0, [r4, #0x08]

    ldr r0, [r4, #0x14]
    cmp r0, #1
    beq hal_forced_stall

    /* === 阶段 4: 业务输出 === */
    ldr r0, =GPIOC_ODR
    movs r1, #0xA0
    str r1, [r0]

    bl hal_send_sync_ok

    ldr r0, =ADC1_CR2
    ldr r1, =0x40000303
    str r1, [r0]

    ldr r0, [r4, #0x08]
    orr r0, r0, #0x10
    str r0, [r4, #0x08]
    movs r0, #1
    str r0, [r4, #0x1C]

hal_idle:
    ldr r0, [r4, #0x14]
    cmp r0, #1
    beq hal_forced_stall
    b hal_idle

hal_forced_stall:
    movs r0, #9
    str r0, [r4, #0x18]
    ldr r5, =RCC_CR
hal_stall_loop:
    ldr r0, [r5]
    tst r0, #0x08000000
    beq hal_stall_loop
    b hal_idle

    .thumb_func
hal_send_sync_ok:
    push {lr}
    movs r0, #'S'
    bl hal_putc
    movs r0, #'Y'
    bl hal_putc
    movs r0, #'N'
    bl hal_putc
    movs r0, #'C'
    bl hal_putc
    movs r0, #'-'
    bl hal_putc
    movs r0, #'O'
    bl hal_putc
    movs r0, #'K'
    bl hal_putc
    movs r0, #10
    bl hal_putc
    pop {pc}

    .thumb_func
hal_putc:
    ldr r2, =USART1_SR
hal_wait_txe:
    ldr r1, [r2, #0x00]
    tst r1, #0x80
    beq hal_wait_txe
    str r0, [r2, #0x04]
    bx lr

    .thumb_func
usart1_irq:
    push {r4-r5, lr}
    ldr r5, =USART1_SR
    ldr r0, [r5, #0x00]
    tst r0, #0x20
    beq hal_u1_done
    ldr r1, [r5, #0x04]
hal_echo_wait:
    ldr r0, [r5, #0x00]
    tst r0, #0x80
    beq hal_echo_wait
    str r1, [r5, #0x04]
    ldr r4, =PROBE_BASE
    ldr r0, [r4, #0x10]
    adds r0, r0, #1
    str r0, [r4, #0x10]
hal_u1_done:
    pop {r4-r5, pc}

    .thumb_func
dma2_s0_irq:
    push {r4-r5, lr}
    ldr r5, =DMA2_LISR
    ldr r0, [r5]
    tst r0, #0x30
    beq hal_d2_done
    and r1, r0, #0x30
    ldr r2, =DMA2_LIFCR
    str r1, [r2]
    ldr r4, =PROBE_BASE
    ldr r0, [r4, #0x10]
    adds r0, r0, #1
    str r0, [r4, #0x10]
hal_d2_done:
    pop {r4-r5, pc}

    .ltorg
