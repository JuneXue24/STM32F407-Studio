.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 64
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + isr_tim5 - vectors         @ vector 66 = IRQ 50 (TIM5)
    .rept 31
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

@ STM32F407 v0.24.1 PWM、输入捕获与编码器探针固件（HSI 16 MHz 动态时钟树）
@ SRAM 观测映射 (0x2000_0000):
@ +0x00: tim5_last_pulse_us     最近一次完整测得的脉宽 (µs，含跨回绕)
@ +0x04: tim5_pulse_count       完成测脉宽次数
@ +0x08: tim5_last_wraps        最近一次脉宽跨过的 ARR 回绕次数
@ +0x0C: tim5_capturing         内部状态 (0=等上升沿, 1=等下降沿)
@ +0x10: tim5_start_ccr         上升沿锁存的 CCR1
@ +0x14: tim5_cur_wraps         当前脉冲期间累计的 UEV 回绕次数
@ +0x18: tim3_cnt_mirror        主循环实时镜像的 TIM3_CNT
@ +0x1C: tim3_dir_mirror        主循环实时镜像的 TIM3_CR1.DIR (0=正转, 1=反转)

reset:
    store 0x20000000, 0
    store 0x20000004, 0
    store 0x20000008, 0
    store 0x2000000C, 0
    store 0x20000010, 0
    store 0x20000014, 0
    store 0x20000018, 0
    store 0x2000001C, 0

    @ 使能 APB1 定时器 TIM2/TIM3/TIM4/TIM5 时钟 (RCC_APB1ENR)
    ldr r0, =0x40023840
    ldr r1, [r0]
    orr r1, r1, #0x0F
    str r1, [r0]

    @ --- 1. TIM4 (0x40000800): RGB PWM 0% / 50% / 100% (1 kHz @ 16 MHz) ---
    store 0x40000828, 15
    store 0x4000082C, 999
    store 0x40000834, 0
    store 0x40000838, 500
    store 0x4000083C, 1000
    store 0x40000818, 0x6868
    store 0x4000081C, 0x0068
    store 0x40000820, 0x0111
    store 0x40000814, 1
    store 0x40000810, 0
    store 0x40000800, 0x0081

    @ --- 2. TIM2 (0x40000000): 舵机 TIM2_CH3 50 Hz / 20 ms, 1.5 ms (90°) ---
    store 0x40000028, 15
    store 0x4000002C, 19999
    store 0x4000003C, 1500
    store 0x4000001C, 0x0068
    store 0x40000020, 0x0100
    store 0x40000014, 1
    store 0x40000010, 0
    store 0x40000000, 0x0081

    @ --- 3. TIM5 (0x40000C00): PA0 输入捕获 (1 µs/tick, ARR=999 跨回绕) ---
    store 0x40000C28, 15
    store 0x40000C2C, 999
    store 0x40000C18, 0x0001
    store 0x40000C20, 0x0001
    store 0x40000C14, 1
    store 0x40000C10, 0
    store 0x40000C0C, 0x0003
    store 0x40000C00, 0x0001
    store 0xE000E104, 0x00040000

    @ --- 4. TIM3 (0x40000400): 正交编码器模式 SMS=3, ARR=15 ---
    store 0x4000042C, 15
    store 0x40000418, 0x0101
    store 0x40000408, 0x0003
    store 0x40000414, 1
    store 0x40000410, 0
    store 0x40000400, 0x0001

main_loop:
    ldr r0, =0x40000400
    ldr r2, =0x20000000
    ldr r1, [r0, #0x24]
    str r1, [r2, #0x18]
    ldr r1, [r0, #0x00]
    lsrs r1, r1, #4
    ands r1, r1, #1
    str r1, [r2, #0x1C]
    b main_loop

isr_tim5:
    push {r4-r6, lr}
    ldr r0, =0x40000C00
    ldr r2, =0x20000000
    ldr r1, [r0, #0x10]

    tst r1, #1
    beq check_cc1
    mvn r3, #1
    str r3, [r0, #0x10]
    ldr r3, [r2, #0x0C]
    cmp r3, #1
    bne check_cc1
    ldr r4, [r2, #0x14]
    adds r4, r4, #1
    str r4, [r2, #0x14]

check_cc1:
    tst r1, #2
    beq tim5_done
    ldr r4, [r0, #0x34]
    ldr r3, [r2, #0x0C]
    cmp r3, #0
    bne handle_falling

    str r4, [r2, #0x10]
    movs r5, #0
    str r5, [r2, #0x14]
    movs r5, #1
    str r5, [r2, #0x0C]
    movs r5, #0x03
    str r5, [r0, #0x20]
    b tim5_done

handle_falling:
    ldr r5, [r2, #0x14]
    str r5, [r2, #0x08]
    ldr r6, =1000
    mul r5, r5, r6
    adds r5, r5, r4
    ldr r6, [r2, #0x10]
    subs r5, r5, r6
    str r5, [r2, #0x00]

    ldr r5, [r2, #0x04]
    adds r5, r5, #1
    str r5, [r2, #0x04]

    movs r5, #0
    str r5, [r2, #0x0C]
    movs r5, #0x01
    str r5, [r0, #0x20]

tim5_done:
    pop {r4-r6, pc}

fault:
    b fault
.ltorg
