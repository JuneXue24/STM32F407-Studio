/*
 * STM32F407VET6 真实固件闭环 PID 电机控制验收固件 (v0.33.1)
 *
 * 硬件外设链路（全部由 MCU 固件直接驱动，面板控制器关闭）：
 *   - TIM4_CH1 (PD12, AF2) : 21 kHz PWM (PSC=3, ARR=999, CCR1=0..1000) -> TB6612FNG PWMA
 *   - GPIO PD3 / PD6 / PA8 : TB6612FNG AIN1 / AIN2 / STBY
 *   - TIM3_CH1/CH2 (PB4/PB5, AF2) : 硬件正交编码器模式 3 (SMCR.SMS=3, 4x 计数, 1320 counts/rev)
 *   - TIM6 (PSC=8399, ARR=99, 84 MHz -> 10 ms / 100 Hz) : 周期性 PID 计算与限幅中断 (NVIC IRQ 54)
 *
 * SRAM 控制与遥测区 (0x20000000):
 *   +0x00 ctrl_enable        (R/W, 0=停用固件控制, 1=启用固件 PID 闭环)
 *   +0x04 target_deci_rpm    (R/W, int32 目标转速, 单位 0.1 RPM, 如 1500 = 150.0 RPM)
 *   +0x08 cmd_reset_pid      (R/W, 写 1 清零积分/追踪缓冲后由固件自动清零)
 *   +0x0C ready              (R,   外设初始化完成标志 = 1)
 *   +0x10 tick_count         (R,   10 ms 定时中断计数)
 *   +0x14 measured_deci_rpm  (R,   int32 编码器实测转速, 单位 0.1 RPM)
 *   +0x18 duty_permille      (R,   int32 有符号占空比, -1000..+1000 ‰)
 *   +0x1C integral           (R,   int32 积分项状态, 限幅 ±60000)
 *   +0x20 prev_err           (R,   int32 上拍误差, 单位 0.1 RPM)
 *   +0x24 prev_enc_cnt       (R,   uint32 上拍 TIM3_CNT)
 *   +0x28 total_enc_counts   (R,   int32 累计编码器计数)
 *   +0x2C trace_count        (R,   uint32 追踪样本总数)
 *   +0x30 trace_wr_idx       (R,   uint32 环形缓冲区写指针 0..255)
 *   +0x34 was_enabled        (R,   uint32 上拍使能状态)
 *   +0x38 last_delta_cnt     (R,   int32 本拍编码器增量计数)
 *   +0x3C dir_code           (R,   uint32 0=制动/停止, 1=CW, 2=CCW)
 *
 * 追踪环形缓冲 (0x20000100, 256 项 × 16 字节):
 *   [+0x00 tick, +0x04 target_deci_rpm, +0x08 measured_deci_rpm, +0x0C duty_permille]
 */
    .syntax unified
    .cpu cortex-m4
    .thumb

    .equ SRAM_BASE,       0x20000000
    .equ TRACE_BASE,      0x20000100

    .equ RCC_AHB1ENR,     0x40023830
    .equ RCC_APB1ENR,     0x40023840

    .equ GPIOA_MODER,     0x40020000
    .equ GPIOA_ODR,       0x40020014
    .equ GPIOB_MODER,     0x40020400
    .equ GPIOB_AFRL,      0x40020420
    .equ GPIOD_MODER,     0x40020C00
    .equ GPIOD_ODR,       0x40020C14
    .equ GPIOD_AFRH,      0x40020C24

    .equ TIM3_BASE,       0x40000400
    .equ TIM4_BASE,       0x40000800
    .equ TIM6_BASE,       0x40001000
    .equ NVIC_ISER1,      0xE000E104

    .text
    .balign 4
    .global vectors
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 14
    .word 0x08000001 + fault - vectors
    .endr
    /* External IRQ 0..53 */
    .rept 54
    .word 0x08000001 + fault - vectors
    .endr
    /* External IRQ 54: TIM6_DAC */
    .word 0x08000001 + tim6_isr - vectors

    .thumb_func
fault:
    b fault

    .thumb_func
reset:
    /* 清零控制与遥测区 (0x20000000..0x200000FF) */
    ldr r4, =SRAM_BASE
    movs r0, #0
    movs r1, #64
zero_ctrl:
    str r0, [r4], #4
    subs r1, r1, #1
    bne zero_ctrl

    /* 使能 GPIOA(0), GPIOB(1), GPIOD(3) 时钟 */
    ldr r0, =RCC_AHB1ENR
    movs r1, #0x0B
    str r1, [r0]

    /* 使能 TIM3(1), TIM4(2), TIM6(4) 时钟 */
    ldr r0, =RCC_APB1ENR
    movs r1, #0x16
    str r1, [r0]

    /* PA8 (STBY) 配置为推挽输出，初始低电平 (待机) */
    ldr r0, =GPIOA_MODER
    ldr r1, =0x00010000
    str r1, [r0]
    ldr r0, =GPIOA_ODR
    movs r1, #0
    str r1, [r0]

    /* PB4 (TIM3_CH1), PB5 (TIM3_CH2) 配置为 AF2 */
    ldr r0, =GPIOB_MODER
    movw r1, #0x0A00
    str r1, [r0]
    ldr r0, =GPIOB_AFRL
    ldr r1, =0x00220000
    str r1, [r0]

    /* PD3 (AIN1), PD6 (AIN2) 输出，PD12 (TIM4_CH1) AF2 */
    ldr r0, =GPIOD_MODER
    ldr r1, =0x02001040
    str r1, [r0]
    ldr r0, =GPIOD_AFRH
    ldr r1, =0x00020000
    str r1, [r0]
    ldr r0, =GPIOD_ODR
    movs r1, #0
    str r1, [r0]

    /* 配置 TIM4 CH1 PWM: 84 MHz / (3+1) / (999+1) = 21 kHz, 占空比 0..1000 */
    ldr r4, =TIM4_BASE
    movs r1, #3
    str r1, [r4, #0x28]          /* PSC = 3 */
    movw r1, #999
    str r1, [r4, #0x2C]          /* ARR = 999 */
    movs r1, #0
    str r1, [r4, #0x34]          /* CCR1 = 0 */
    movs r1, #0x68               /* OC1M = 6 (PWM1), OC1PE = 1 */
    str r1, [r4, #0x18]          /* CCMR1 */
    movs r1, #1                  /* CC1E = 1 */
    str r1, [r4, #0x20]          /* CCER */
    movs r1, #1                  /* UG = 1 */
    str r1, [r4, #0x14]          /* EGR */
    movs r1, #0x81               /* ARPE = 1, CEN = 1 */
    str r1, [r4, #0x00]          /* CR1 */

    /* 配置 TIM3 硬件正交编码器模式 3 (TI1 & TI2 双边沿 4x 计数) */
    ldr r4, =TIM3_BASE
    movs r1, #0
    str r1, [r4, #0x28]          /* PSC = 0 */
    movw r1, #0xFFFF
    str r1, [r4, #0x2C]          /* ARR = 65535 */
    movw r1, #0x0101             /* CC1S = 01 (TI1), CC2S = 01 (TI2) */
    str r1, [r4, #0x18]          /* CCMR1 */
    movs r1, #0
    str r1, [r4, #0x20]          /* CCER = 0 */
    movs r1, #3                  /* SMS = 3 (Encoder mode 3) */
    str r1, [r4, #0x08]          /* SMCR */
    movs r1, #0
    str r1, [r4, #0x24]          /* CNT = 0 */
    movs r1, #1                  /* CEN = 1 */
    str r1, [r4, #0x00]          /* CR1 */

    /* 配置 TIM6 10 ms 周期控制中断: 84 MHz / (8399+1) / (99+1) = 100 Hz */
    ldr r4, =TIM6_BASE
    movw r1, #8399
    str r1, [r4, #0x28]          /* PSC = 8399 */
    movs r1, #99
    str r1, [r4, #0x2C]          /* ARR = 99 */
    movs r1, #1
    str r1, [r4, #0x14]          /* EGR = UG */
    movs r1, #0
    str r1, [r4, #0x10]          /* SR = 0 */
    movs r1, #1
    str r1, [r4, #0x0C]          /* DIER = UIE */

    /* 使能 NVIC IRQ 54 (ISER1 bit 22 = 0x00400000) */
    ldr r0, =NVIC_ISER1
    ldr r1, =0x00400000
    str r1, [r0]

    /* 启动 TIM6 */
    movs r1, #1
    str r1, [r4, #0x00]          /* CR1 = CEN */

    /* 置位 ready = 1 */
    ldr r5, =SRAM_BASE
    movs r0, #1
    str r0, [r5, #0x0C]

idle_loop:
    wfi
    b idle_loop

/* ==========================================================================
 * TIM6 10 ms 周期性 PID 控制中断服务程序 (IRQ 54)
 * ========================================================================== */
    .thumb_func
tim6_isr:
    push {r4-r11, lr}

    /* 清除 TIM6 UIF */
    ldr r4, =TIM6_BASE
    movs r0, #0
    str r0, [r4, #0x10]

    ldr r5, =SRAM_BASE

    /* tick_count++ */
    ldr r6, [r5, #0x10]
    adds r6, r6, #1
    str r6, [r5, #0x10]

    /* 读取 TIM3_CNT 并计算 16 位有符号增量 delta */
    ldr r4, =TIM3_BASE
    ldr r0, [r4, #0x24]          /* cur_cnt */
    ldr r1, [r5, #0x24]          /* prev_enc_cnt */
    str r0, [r5, #0x24]
    subs r2, r0, r1
    sxth r2, r2                  /* int16_t delta */
    str r2, [r5, #0x38]          /* last_delta_cnt */

    /* total_enc_counts += delta */
    ldr r3, [r5, #0x28]
    adds r3, r3, r2
    str r3, [r5, #0x28]

    /* measured_deci_rpm = (delta * 500) / 11  (1320 counts/rev, dt = 10 ms) */
    movw r3, #500
    mul r7, r2, r3
    movs r3, #11
    sdiv r7, r7, r3              /* r7 = measured_deci_rpm */
    str r7, [r5, #0x14]

    /* 检查复位 PID/追踪缓冲命令 */
    ldr r0, [r5, #0x08]
    cmp r0, #0
    beq check_enable
    movs r0, #0
    str r0, [r5, #0x08]
    str r0, [r5, #0x1C]          /* integral = 0 */
    str r0, [r5, #0x20]          /* prev_err = 0 */
    str r0, [r5, #0x18]          /* duty_permille = 0 */
    str r0, [r5, #0x2C]          /* trace_count = 0 */
    str r0, [r5, #0x30]          /* trace_wr_idx = 0 */

check_enable:
    ldr r8, [r5, #0x04]          /* r8 = target_deci_rpm */
    ldr r0, [r5, #0x00]          /* ctrl_enable */
    cmp r0, #0
    bne pid_active

    /* 停用固件控制：归零积分、占空比并关闭 TB6612FNG 输出与 STBY */
    movs r9, #0                  /* r9 = duty = 0 */
    str r9, [r5, #0x18]
    str r9, [r5, #0x1C]
    str r9, [r5, #0x20]
    str r9, [r5, #0x34]          /* was_enabled = 0 */
    str r9, [r5, #0x3C]          /* dir_code = 0 */

    ldr r4, =TIM4_BASE
    str r9, [r4, #0x34]          /* TIM4_CCR1 = 0 */
    ldr r4, =GPIOD_ODR
    str r9, [r4]                 /* AIN1=0, AIN2=0 */
    ldr r4, =GPIOA_ODR
    str r9, [r4]                 /* STBY=0 */
    b record_trace

pid_active:
    /* err = target_deci_rpm - measured_deci_rpm */
    subs r0, r8, r7              /* r0 = err */

    /* 检测首次使能，避免微分冲击 */
    ldr r1, [r5, #0x34]
    cmp r1, #0
    bne have_prev_err
    movs r1, #1
    str r1, [r5, #0x34]
    str r0, [r5, #0x20]          /* prev_err = err */

have_prev_err:
    /* integral = clamp(integral + err, -60000, +60000) */
    ldr r1, [r5, #0x1C]
    adds r1, r1, r0
    ldr r2, =60000
    cmp r1, r2
    ble int_chk_lo
    mov r1, r2
    b int_done
int_chk_lo:
    ldr r2, =-60000
    cmp r1, r2
    bge int_done
    mov r1, r2
int_done:
    str r1, [r5, #0x1C]          /* r1 = integral */

    /* deriv = err - prev_err; prev_err = err */
    ldr r2, [r5, #0x20]
    subs r2, r0, r2              /* r2 = deriv */
    str r0, [r5, #0x20]

    /* u_q10 = (err << 8) + (integral << 5) + (deriv << 4)  (kp=0.25, ki=0.03125, kd=0.015625) */
    lsls r3, r0, #8
    add r3, r3, r1, lsl #5
    add r3, r3, r2, lsl #4
    asrs r3, r3, #10             /* r3 = u_req */

    /* 限幅 u_req 到 [-1000, +1000] */
    movw r2, #1000
    cmp r3, r2
    ble ureq_chk_lo
    mov r3, r2
    b ureq_clamped
ureq_chk_lo:
    ldr r2, =-1000
    cmp r3, r2
    bge ureq_clamped
    mov r3, r2
ureq_clamped:

    /* 占空比斜率限幅: |duty - prev_duty| <= 50 ‰ / 10 ms (避免启动过流触发保护) */
    ldr r9, [r5, #0x18]          /* r9 = prev_duty */
    subs r10, r3, r9             /* diff = u_req - prev_duty */
    cmp r10, #50
    ble slew_chk_lo
    movs r10, #50
    b slew_apply
slew_chk_lo:
    cmn r10, #50
    bge slew_apply
    ldr r10, =-50
slew_apply:
    adds r9, r9, r10             /* r9 = next_duty */

    /* 二次限幅 [-1000, +1000] */
    movw r2, #1000
    cmp r9, r2
    ble duty_chk_lo
    mov r9, r2
    b duty_store
duty_chk_lo:
    ldr r2, =-1000
    cmp r9, r2
    bge duty_store
    mov r9, r2
duty_store:
    str r9, [r5, #0x18]

    /* 驱动 STBY = 1 (PA8) */
    ldr r4, =GPIOA_ODR
    movw r0, #0x0100
    str r0, [r4]

    /* 按占空比符号设置 AIN1(PD3)/AIN2(PD6) 与 TIM4_CCR1 */
    ldr r4, =TIM4_BASE
    ldr r11, =GPIOD_ODR
    cmp r9, #0
    bgt drive_cw
    blt drive_ccw

    /* duty == 0 -> 短接制动 (AIN1=1, AIN2=1, CCR1=0) */
    movs r0, #0
    str r0, [r4, #0x34]
    movs r0, #0x48               /* PD3 | PD6 */
    str r0, [r11]
    movs r0, #0
    str r0, [r5, #0x3C]
    b record_trace

drive_cw:
    str r9, [r4, #0x34]          /* TIM4_CCR1 = duty */
    movs r0, #0x08               /* PD3=1 (AIN1), PD6=0 (AIN2) */
    str r0, [r11]
    movs r0, #1
    str r0, [r5, #0x3C]
    b record_trace

drive_ccw:
    rsbs r0, r9, #0              /* |duty| */
    str r0, [r4, #0x34]          /* TIM4_CCR1 = |duty| */
    movs r0, #0x40               /* PD3=0 (AIN1), PD6=1 (AIN2) */
    str r0, [r11]
    movs r0, #2
    str r0, [r5, #0x3C]

record_trace:
    ldr r0, [r5, #0x30]          /* trace_wr_idx */
    and r1, r0, #0xFF
    lsls r1, r1, #4              /* * 16 bytes */
    ldr r2, =TRACE_BASE
    adds r2, r2, r1
    str r6, [r2, #0x00]          /* tick */
    str r8, [r2, #0x04]          /* target_deci_rpm */
    str r7, [r2, #0x08]          /* measured_deci_rpm */
    str r9, [r2, #0x0C]          /* duty_permille */

    adds r0, r0, #1
    and r0, r0, #0xFF
    str r0, [r5, #0x30]

    ldr r1, [r5, #0x2C]
    adds r1, r1, #1
    str r1, [r5, #0x2C]

    pop {r4-r11, pc}

    .ltorg
