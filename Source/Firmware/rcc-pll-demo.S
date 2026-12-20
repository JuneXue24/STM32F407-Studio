.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4

.macro vector target
    .word 0x08000001 + \target - vectors
.endm

@ v0.23.0 HSE 25 MHz + PLL 168 MHz 探针固件：
@ 1) 复位启动于 HSI 16 MHz，使能 TIM2 (PSC=83, ARR=999 -> 84 MHz 下 1 ms 周期)；
@ 2) 开启 HSE 并带超时轮询 HSERDY；若超时进入回退分支（写入 0x48534554 "HSET"，串口发 "TOUT"）；
@ 3) 配置 PLL (M=25, N=336, P=2, Q=7, HSE -> 168 MHz)，等待 PLLRDY，设置 APB1=/4, APB2=/2，切换 SW=PLL 并等待 SWS=PLL；
@ 4) 切频前后采样 TIM2 中断计数（0x20000014 / 0x20000018），验证运行中切频不多发更新事件；
@ 5) 写入成功标记 0x504C4C31 ("PLL1")，USART1 按 84 MHz (BRR=729) 输出 "PLL\n"。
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
    ldr r5, =0x20000000
    movs r0, #0
    str r0, [r5, #0]
    str r0, [r5, #4]
    str r0, [r5, #8]
    str r0, [r5, #12]
    str r0, [r5, #16]
    str r0, [r5, #20]
    str r0, [r5, #24]

    @ 使能 GPIOA、TIM2、USART1 时钟
    store 0x40023830, 0x00000001
    store 0x40023840, 0x00000001
    store 0x40023844, 0x00000010

    @ 启动 TIM2：PSC=83, ARR=999（16 MHz 下周期 5.25 ms，切到 84 MHz APB1×2 后周期 1.00 ms）
    ldr r6, =0x40000000
    movs r0, #83
    str r0, [r6, #40]
    movw r0, #999
    str r0, [r6, #44]
    movs r0, #1
    str r0, [r6, #20]
    movs r0, #0
    str r0, [r6, #16]
    movs r0, #1
    str r0, [r6, #12]
    store 0xE000E100, 0x10000000
    movs r0, #1
    str r0, [r6, #0]

    @ 开启 HSE (RCC_CR bit 16) 并带上限轮询 HSERDY (bit 17)
    ldr r4, =0x40023800
    ldr r0, [r4, #0]
    orr r0, r0, #0x00010000
    str r0, [r4, #0]

    ldr r2, =0x00040000
wait_hse:
    ldr r0, [r4, #0]
    tst r0, #0x00020000
    bne hse_ready
    subs r2, #1
    bne wait_hse

    @ HSE 未就绪超时回退路径：关闭 HSEON，保留 HSI 16 MHz，写 "HSET" 并发 "TOUT"
    ldr r0, [r4, #0]
    bic r0, r0, #0x00010000
    str r0, [r4, #0]
    ldr r0, [r4, #0]
    str r0, [r5, #0]
    ldr r0, [r4, #4]
    str r0, [r5, #4]
    ldr r0, [r4, #8]
    str r0, [r5, #8]
    ldr r0, =0x48534554
    str r0, [r5, #12]

    ldr r7, =0x40011000
    movw r0, #139
    str r0, [r7, #8]
    movw r0, #0x2008
    str r0, [r7, #12]
    movs r0, #'T'
    bl uart1_send
    movs r0, #'O'
    bl uart1_send
    movs r0, #'U'
    bl uart1_send
    movs r0, #'T'
    bl uart1_send
    b idle

hse_ready:
    @ 配置 PLLCFGR: Q=7 (bit24..27), PLLSRC=HSE (bit22), P=2 (0<<16), N=336 (<<6), M=25
    @ (7<<24) | (1<<22) | (336<<6) | 25 = 0x07405419
    ldr r0, =0x07405419
    str r0, [r4, #4]

    @ 使能 PLL (bit 24) 并等待 PLLRDY (bit 25)
    ldr r0, [r4, #0]
    orr r0, r0, #0x01000000
    str r0, [r4, #0]

    ldr r2, =0x00040000
wait_pll:
    ldr r0, [r4, #0]
    tst r0, #0x02000000
    bne pll_ready
    subs r2, #1
    bne wait_pll
    b fault

pll_ready:
    @ 记录切频前 TIM2 更新计数
    ldr r0, [r5, #16]
    str r0, [r5, #20]

    @ 配置 CFGR: HPRE=/1 (0), PPRE1=/4 (5<<10 = 0x1400), PPRE2=/2 (4<<13 = 0x8000), SW=PLL (2)
    ldr r0, =0x00009402
    str r0, [r4, #8]

wait_sws:
    ldr r0, [r4, #8]
    and r0, r0, #0x0C
    cmp r0, #0x08
    bne wait_sws

    @ 记录切频后瞬时 TIM2 更新计数
    ldr r0, [r5, #16]
    str r0, [r5, #24]

    @ 写回生效的 RCC 寄存器与成功标记 "PLL1" (0x504C4C31)
    ldr r0, [r4, #0]
    str r0, [r5, #0]
    ldr r0, [r4, #4]
    str r0, [r5, #4]
    ldr r0, [r4, #8]
    str r0, [r5, #8]
    ldr r0, =0x504C4C31
    str r0, [r5, #12]

    @ USART1 按 APB2 84 MHz 配置 BRR=729 (115,226 bps) 并输出 "PLL\n"
    ldr r7, =0x40011000
    movw r0, #729
    str r0, [r7, #8]
    movw r0, #0x2008
    str r0, [r7, #12]
    movs r0, #'P'
    bl uart1_send
    movs r0, #'L'
    bl uart1_send
    movs r0, #'L'
    bl uart1_send
    movs r0, #10
    bl uart1_send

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
