.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4

.macro vector target
    .word 0x08000001 + \target - vectors
.endm

@ v0.23.0 HSI 16 MHz 探针固件：
@ 保持复位默认 HSI 16 MHz（不切 PLL），配置 TIM2 (1 kHz) 与 USART1 (115200 @ 16 MHz, BRR=139)，
@ 在 SRAM 0x20000000 记录 RCC 寄存器、状态标记 0x48534931 ("HSI1") 与 TIM2 更新次数。
vectors:
    .word 0x20020000
    vector reset
    .rept 42
    vector fault
    .endr
    vector tim2_irq

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

reset:
    @ 清零 SRAM 状态区 0x20000000..0x20000018
    ldr r5, =0x20000000
    movs r0, #0
    str r0, [r5, #0]
    str r0, [r5, #4]
    str r0, [r5, #8]
    str r0, [r5, #12]
    str r0, [r5, #16]

    @ 使能 GPIOA (AHB1ENR bit0)、TIM2 (APB1ENR bit0)、USART1 (APB2ENR bit4)
    store 0x40023830, 0x00000001
    store 0x40023840, 0x00000001
    store 0x40023844, 0x00000010

    @ 记录当前 RCC_CR / RCC_PLLCFGR / RCC_CFGR
    ldr r4, =0x40023800
    ldr r0, [r4, #0]
    str r0, [r5, #0]
    ldr r0, [r4, #4]
    str r0, [r5, #4]
    ldr r0, [r4, #8]
    str r0, [r5, #8]

    @ 配置 TIM2：PSC=15, ARR=999 -> 16 MHz / 16 / 1000 = 1000 Hz (1 ms 更新周期)
    ldr r6, =0x40000000
    movs r0, #15
    str r0, [r6, #40]
    movw r0, #999
    str r0, [r6, #44]
    movs r0, #1
    str r0, [r6, #20]       @ EGR.UG 装载影子寄存器
    movs r0, #0
    str r0, [r6, #16]       @ 清 UIF
    movs r0, #1
    str r0, [r6, #12]       @ DIER.UIE
    store 0xE000E100, 0x10000000  @ NVIC ISER0 bit 28 (TIM2_IRQn)
    movs r0, #1
    str r0, [r6, #0]        @ CR1.CEN

    @ 配置 USART1：16 MHz / 139 = 115,108 bps (10 bit ≈ 86.9 us)
    ldr r7, =0x40011000
    movw r0, #139
    str r0, [r7, #8]
    movw r0, #0x2008
    str r0, [r7, #12]

    @ 发送 "HSI\n"
    movs r0, #'H'
    bl uart1_send
    movs r0, #'S'
    bl uart1_send
    movs r0, #'I'
    bl uart1_send
    movs r0, #10
    bl uart1_send

    @ 写入完成标记 "HSI1" (0x48534931)
    ldr r0, =0x48534931
    str r0, [r5, #12]

idle:
    wfi
    b idle

uart1_send:
    ldr r1, [r7, #0]
    tst r1, #0x80
    beq uart1_send
    str r0, [r7, #4]
    bx lr

tim2_irq:
    ldr r0, =0x40000010
    movs r1, #0
    str r1, [r0]
    ldr r0, =0x20000010
    ldr r1, [r0]
    adds r1, #1
    str r1, [r0]
    dsb
    bx lr

fault:
    b fault
.ltorg
