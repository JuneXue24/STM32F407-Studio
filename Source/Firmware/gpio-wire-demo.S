.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 80
    .word 0x08000001 + fault - vectors
    .endr

.macro write32 address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

// v0.23.1 GPIO 复用、上下拉与开漏探针固件：
// - LED1 (PC4, 低有效): 推挽输出，Phase 0 拉低点亮 (ODR4=0)，Phase 1 熄灭 (ODR4=1)
// - KEY1 (PA0, 高有效下拉输入) / KEY2 (PE2, 低有效上拉输入) / KEY3 (PE3) / KEY4 (PE4)
// - PB6 (SCL) / PB7 (SDA):
//   Phase 0 (KEY3=1, KEY4=1): PB6/PB7 开漏输出且两端释放 (ODR=0xC0)
//   Phase 1 (KEY3=0, KEY4=1): PB7 开漏单端拉低 (ODR=0x40), LED1 熄灭
//   Phase 2 (KEY4=0):         PB6 配置非法复用 AF5, PB7 配置推挽输出高 (用于推挽冲突检测)
// SRAM 记录区 (0x20000000):
//   +0x00: 0x4750494F ("GPIO")
//   +0x04: 主循环心跳计数
//   +0x08: 当前相位 (0/1/2)
//   +0x10: GPIOA_IDR   +0x14: GPIOB_IDR   +0x18: GPIOC_IDR   +0x1C: GPIOE_IDR
//   +0x20: GPIOB_ODR   +0x24: GPIOB_OTYPER +0x28: GPIOB_PUPDR +0x2C: GPIOB_AFRL
reset:
    // 使能 GPIOA/B/C/D/E 时钟
    write32 0x40023830, 0x0000001F

    // PA0 下拉输入 (KEY1 高有效)
    write32 0x40020000, 0x00000000
    write32 0x4002000C, 0x00000002

    // PE2/PE3/PE4 上拉输入 (KEY2/KEY3/KEY4 低有效)
    write32 0x40021000, 0x00000000
    write32 0x4002100C, 0x00000150

    // PC4 推挽输出 (LED1 低有效)，初始拉低点亮
    write32 0x40020800, 0x00000100
    write32 0x40020804, 0x00000000
    write32 0x40020814, 0x00000000

    // 写入就绪魔数 "GPIO"
    ldr r4, =0x20000000
    ldr r0, =0x4750494F
    str r0, [r4, #0]
    movs r5, #0
    str r5, [r4, #4]

main_loop:
    // 读取 GPIOE_IDR 判断 KEY3 (bit3) 与 KEY4 (bit4)
    ldr r6, =0x40021000
    ldr r0, [r6, #16]
    tst r0, #(1 << 4)
    beq phase_2_af_and_pushpull
    tst r0, #(1 << 3)
    beq phase_1_single_low

phase_0_od_release:
    // PB6/PB7 开漏输出、无内部上下拉、释放为高阻 (ODR=0xC0)
    write32 0x40020420, 0x00000000
    write32 0x4002040C, 0x00000000
    write32 0x40020404, 0x000000C0
    write32 0x40020400, 0x00005000
    write32 0x40020414, 0x000000C0
    // LED1 (PC4) 点亮 (低有效 -> ODR4=0)
    write32 0x40020814, 0x00000000
    movs r0, #0
    str r0, [r4, #8]
    b capture_regs

phase_1_single_low:
    // PB6 保持释放，PB7 开漏单端拉低 (ODR=0x40)
    write32 0x40020420, 0x00000000
    write32 0x4002040C, 0x00000000
    write32 0x40020404, 0x000000C0
    write32 0x40020400, 0x00005000
    write32 0x40020414, 0x00000040
    // LED1 (PC4) 熄灭 (ODR4=1)
    write32 0x40020814, 0x00000010
    movs r0, #1
    str r0, [r4, #8]
    b capture_regs

phase_2_af_and_pushpull:
    // PB6 设为复用模式 AF5（对 PB6 非法）；PB7 设为推挽输出高（配合外部拉低触发推挽冲突）
    write32 0x40020420, 0x05000000
    write32 0x4002040C, 0x00000000
    write32 0x40020404, 0x00000000
    write32 0x40020400, 0x00006000
    write32 0x40020414, 0x00000080
    movs r0, #2
    str r0, [r4, #8]

capture_regs:
    // 采样各端口 IDR 与 GPIOB 控制寄存器写入 SRAM
    ldr r1, =0x40020000
    ldr r0, [r1, #16]
    str r0, [r4, #16]

    ldr r1, =0x40020400
    ldr r0, [r1, #16]
    str r0, [r4, #20]
    ldr r0, [r1, #20]
    str r0, [r4, #32]
    ldr r0, [r1, #4]
    str r0, [r4, #36]
    ldr r0, [r1, #12]
    str r0, [r4, #40]
    ldr r0, [r1, #32]
    str r0, [r4, #44]

    ldr r1, =0x40020800
    ldr r0, [r1, #16]
    str r0, [r4, #24]

    ldr r1, =0x40021000
    ldr r0, [r1, #16]
    str r0, [r4, #28]

    adds r5, r5, #1
    str r5, [r4, #4]

    movs r2, #200
delay:
    subs r2, #1
    bne delay
    b main_loop

fault:
    b fault
.ltorg
