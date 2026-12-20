.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 39
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + isr_tim1_up - vectors      @ vector 41 = IRQ 25 (TIM1_UP_TIM10)
    .rept 24
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + isr_tim5 - vectors         @ vector 66 = IRQ 50 (TIM5)
    .rept 3
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + isr_tim6 - vectors         @ vector 70 = IRQ 54 (TIM6_DAC)
    .rept 27
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

@ SRAM 观测布局 (0x2000_0000):
@ +0x00: tim6_isr_count (目标: 4 次后关闭 UIE，不再递增)
@ +0x04: tim5_isr_count (32-bit ARR=79999 @ 16MHz = 5ms 溢出计数)
@ +0x08: tim5_arr_readback (核对 32 位高 16 位不截断 = 0x0001387F)
@ +0x0C: tim1_isr_count (中心对齐 CMS=3 + RCR=1, 完整周期 400us)
@ +0x10: tim6_uif_seen_when_uie_off (关闭 UIE 后轮询到 SR.UIF=1 则置 1 并停表)
@ +0x14: tim6_stopped_cnt (停表瞬间的 CNT)

reset:
    store 0x20000000, 0
    store 0x20000004, 0
    store 0x20000008, 0
    store 0x2000000C, 0
    store 0x20000010, 0
    store 0x20000014, 0

    @ 使能 NVIC: IRQ25 (ISER0 bit25 = 0x02000000), IRQ50 (ISER1 bit18 = 0x00040000), IRQ54 (ISER1 bit22 = 0x00400000)
    store 0xE000E100, 0x02000000
    store 0xE000E104, 0x00440000

    @ --- 1. TIM6 (基本 16 位, 0x40001000): PSC=15 (1MHz), ARR=499 (500us), ARPE=1, URS=1 ---
    store 0x40001028, 15
    store 0x4000102C, 499
    store 0x40001000, 0x0084
    store 0x40001014, 1
    store 0x40001010, 0
    store 0x4000100C, 1
    store 0x40001000, 0x0085

    @ --- 2. TIM5 (通用 32 位, 0x40000C00): PSC=0 (16MHz), ARR=0x0001387F (79999 -> 5000us), ARPE=1, URS=1 ---
    store 0x40000C28, 0
    store 0x40000C2C, 0x0001387F
    store 0x40000C00, 0x0084
    store 0x40000C14, 1
    store 0x40000C10, 0
    store 0x40000C0C, 1
    store 0x40000C00, 0x0085

    @ --- 3. TIM1 (高级 16 位, 0x40010000): PSC=15 (1MHz), ARR=200, RCR=1, CMS=3 (0x60) + ARPE(0x80) + URS(0x04) = 0xE4 ---
    store 0x40010028, 15
    store 0x4001002C, 200
    store 0x40010030, 1
    store 0x40010000, 0x00E4
    store 0x40010014, 1
    store 0x40010010, 0
    store 0x4001000C, 1
    store 0x40010000, 0x00E5

poll_loop:
    @ 若 TIM6 已关闭 UIE 且已检测到 UIF 置位，则记录标志并停止 TIM6
    ldr r0, =0x20000010
    ldr r1, [r0]
    cmp r1, #0
    bne poll_loop
    ldr r2, =0x4000100C
    ldr r3, [r2]
    cmp r3, #0
    bne poll_loop
    ldr r2, =0x40001010
    ldr r3, [r2]
    tst r3, #1
    beq poll_loop
    @ 停止 TIM6 (CEN=0, 保留 ARPE/URS)，保存停表 CNT 与观测标记
    store 0x40001000, 0x0084
    ldr r2, =0x40001024
    ldr r3, [r2]
    ldr r0, =0x20000014
    str r3, [r0]
    store 0x20000010, 1
    b poll_loop

isr_tim6:
    store 0x40001010, 0
    ldr r0, =0x20000000
    ldr r1, [r0]
    adds r1, r1, #1
    str r1, [r0]
    cmp r1, #2
    bne tim6_check_gate
    @ 第 2 次溢出时改写预装载 ARR=999 (1000us)
    store 0x4000102C, 999
    bx lr
tim6_check_gate:
    cmp r1, #4
    bne tim6_done
    @ 第 4 次溢出后关闭更新中断 UIE=0，但保持 CEN=1 继续计数
    store 0x4000100C, 0
tim6_done:
    bx lr

isr_tim5:
    store 0x40000C10, 0
    ldr r0, =0x20000004
    ldr r1, [r0]
    adds r1, r1, #1
    str r1, [r0]
    ldr r2, =0x40000C2C
    ldr r3, [r2]
    ldr r0, =0x20000008
    str r3, [r0]
    bx lr

isr_tim1_up:
    store 0x40010010, 0
    ldr r0, =0x2000000C
    ldr r1, [r0]
    adds r1, r1, #1
    str r1, [r0]
    bx lr

fault:
    b fault
.ltorg
