.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4

@ Build 142 (v0.32.2) 双控制器 CAN 仲裁、无 ACK 错误状态与独立 Bus-Off 恢复验收固件。
@ 所有寄存器快照与阶段握手均由固件写入 SRAM (0x20000000)，供宿主与总线/USB-CAN 日志交叉核对。
@ 0x2000008C 由宿主在启动前写入：0 = CAN2 先提交请求，1 = CAN1 先提交请求（验证与顺序无关）。
.macro vector target
    .word 0x08000001 + \target - vectors
.endm
vectors:
    .word 0x20020000
    vector reset
    .rept 66
    vector unexpected
    .endr

.macro sample base, offset, slot
    ldr r0, [\base, #\offset]
    str r0, [r6, #\slot]
.endm

.macro release_fifo0 base
    movs r0, #0x20
    str r0, [\base, #0x0c]
.endm

.macro clear_rqcp0 base
    movs r0, #1
    str r0, [\base, #0x08]
.endm

reset:
    cpsid i
    ldr r4, =0x40006400        @ CAN1
    ldr r5, =0x40006800        @ CAN2
    ldr r6, =0x20000000        @ SRAM 记录基址

    @ 清零 0x20000000..0x20000088（保留 0x2000008C 作为宿主顺序切换参数）
    movs r0, #0
    movs r1, #140
zero_sram:
    subs r1, #4
    str r0, [r6, r1]
    bne zero_sram

    @ 使能 CAN1/CAN2 时钟 (RCC_APB1ENR bits 25, 26)
    ldr r0, =0x40023840
    ldr r1, [r0]
    orr r1, r1, #0x06000000
    str r1, [r0]

    @ 进入初始化模式并配置 500 kbps (42 MHz / 6 / 14 = 500 kbps -> BTR = 0x000b0005)
    movs r0, #1
    str r0, [r4]
    str r0, [r5]
    ldr r0, =0x000b0005
    str r0, [r4, #0x1c]
    str r0, [r5, #0x1c]

    @ 配置全局接收过滤器：CAN2SB=14，Bank 0 给 CAN1 FIFO0，Bank 14 给 CAN2 FIFO0（32 位全掩码 0）
    ldr r0, =0x0e01            @ CAN2SB=14, FINIT=1
    str r0, [r4, #0x200]
    movs r0, #0
    str r0, [r4, #0x204]       @ FM1R: 掩码模式
    ldr r0, =0x00004001        @ FS1R: Bank 0 & Bank 14 为 32 位宽
    str r0, [r4, #0x20c]
    movs r0, #0
    str r0, [r4, #0x214]       @ FFA1R: 全部路由到 FIFO0
    str r0, [r4, #0x240]       @ Bank 0 FR1 = 0
    str r0, [r4, #0x244]       @ Bank 0 FR2 = 0 (全接收)
    str r0, [r4, #0x2b0]       @ Bank 14 FR1 = 0
    str r0, [r4, #0x2b4]       @ Bank 14 FR2 = 0 (全接收)
    ldr r0, =0x00004001        @ FA1R: 激活 Bank 0 & Bank 14
    str r0, [r4, #0x21c]
    ldr r0, =0x0e00            @ 退出 FINIT
    str r0, [r4, #0x200]

    @ CAN1、CAN2 进入正常模式 (NART=0, ABOM=0)
    movs r0, #0
    str r0, [r4]
    str r0, [r5]

    @ 默认 DLC = 4
    movs r0, #4
    str r0, [r4, #0x184]
    str r0, [r5, #0x184]

    @ =========================================================================
    @ 阶段 1A：空闲总线同时竞争 — 标准 ID 0x123 (CAN1) vs 0x321 (CAN2), NART=0
    @ =========================================================================
    ldr r0, =0x24600001        @ CAN1: STD 0x123 Data, TXRQ=1
    ldr r1, =0x000000a1
    ldr r2, =0x64200001        @ CAN2: STD 0x321 Data, TXRQ=1
    ldr r3, =0x000000a2
    bl submit_both
    bl wait_both_rqcp0
    sample r4, 0x08, 0x00      @ [0x00] CAN1 TSR
    sample r5, 0x08, 0x04      @ [0x04] CAN2 TSR
    sample r5, 0x18, 0x08      @ [0x08] CAN2 ESR (仲裁失败不得增加 TEC)
    sample r4, 0x1b0, 0x0c     @ [0x0C] CAN1 RX0 RIR (应为 0x321)
    sample r5, 0x1b0, 0x10     @ [0x10] CAN2 RX0 RIR (应为 0x123)
    release_fifo0 r4
    release_fifo0 r5
    clear_rqcp0 r4
    clear_rqcp0 r5

    @ =========================================================================
    @ 阶段 1B：同标准 ID 0x123 — 数据帧 (CAN1) vs 远程帧 (CAN2), NART=0
    @ =========================================================================
    ldr r0, =0x24600001        @ CAN1: STD 0x123 Data (RTR=0)
    ldr r1, =0x000000b1
    ldr r2, =0x24600003        @ CAN2: STD 0x123 Remote (RTR=1)
    ldr r3, =0x000000b2
    bl submit_both
    bl wait_both_rqcp0
    sample r5, 0x18, 0x14      @ [0x14] CAN2 ESR (应为 0)
    sample r4, 0x1b0, 0x18     @ [0x18] CAN1 RX0 RIR (应为 0x123 Remote)
    sample r5, 0x1b0, 0x1c     @ [0x1C] CAN2 RX0 RIR (应为 0x123 Data)
    release_fifo0 r4
    release_fifo0 r5
    clear_rqcp0 r4
    clear_rqcp0 r5

    @ =========================================================================
    @ 阶段 1C：同 11 位基础 ID 0x123 — 标准帧 (CAN1) vs 扩展帧 (CAN2), NART=0
    @ 扩展 ID = (0x123 << 18) | 0x15 = 0x048C0015 -> TIR = (ID << 3) | IDE(4) | TXRQ(1) = 0x246000AD
    @ =========================================================================
    ldr r0, =0x24600001        @ CAN1: STD 0x123 (IDE=0)
    ldr r1, =0x000000c1
    ldr r2, =0x246000ad        @ CAN2: EXT (0x123<<18)|0x15 (IDE=1)
    ldr r3, =0x000000c2
    bl submit_both
    bl wait_both_rqcp0
    sample r5, 0x18, 0x20      @ [0x20] CAN2 ESR (应为 0)
    sample r4, 0x1b0, 0x24     @ [0x24] CAN1 RX0 RIR (应为 EXT 0x048C0015)
    sample r5, 0x1b0, 0x28     @ [0x28] CAN2 RX0 RIR (应为 STD 0x123)
    release_fifo0 r4
    release_fifo0 r5
    clear_rqcp0 r4
    clear_rqcp0 r5

    @ =========================================================================
    @ 阶段 2：关闭自动重传 (CAN2 NART=1) 下的仲裁失败 — ALST0=1, TXOK0=0, TEC=0
    @ =========================================================================
    movs r0, #0x10             @ MCR.NART = 1
    str r0, [r5]
    ldr r0, =0x24600001        @ CAN1: STD 0x123
    ldr r1, =0x000000d1
    ldr r2, =0x64200001        @ CAN2: STD 0x321 (NART=1，失利后不重传)
    ldr r3, =0x000000d2
    bl submit_both
    bl wait_both_rqcp0
    sample r4, 0x08, 0x2c      @ [0x2C] CAN1 TSR (TXOK0=1)
    sample r5, 0x08, 0x30      @ [0x30] CAN2 TSR (RQCP0=1, ALST0=1, TXOK0=0, TERR0=0)
    sample r5, 0x18, 0x34      @ [0x34] CAN2 ESR (TEC=0, REC=0)
    sample r4, 0x0c, 0x38      @ [0x38] CAN1 RF0R (FMP0=0，CAN2 未发送 0x321)
    sample r5, 0x1b0, 0x3c     @ [0x3C] CAN2 RX0 RIR (收到 CAN1 0x123)
    release_fifo0 r5
    clear_rqcp0 r4
    clear_rqcp0 r5
    movs r0, #0                @ 恢复 CAN2 NART=0
    str r0, [r5]

    @ =========================================================================
    @ 阶段 3：无 ACK 场景（CAN2 进入 INIT 离线，总线仅有只听 USB-CAN）
    @ 3A: NART=1 单次失败 -> TERR0=1, TEC=8, LEC=3
    @ 3B: NART=0 自动重传 -> TEC 停在 128 (Error Passive, BOFF=0)，绝不进入 Bus-Off
    @ 3C: CAN2 重新接入 (MCR=0) -> 挂起帧自动重传成功，TEC=127，CAN2 收到 0x202
    @ =========================================================================
    movs r0, #1                @ CAN2 进入 INIT 模式（离线，不提供 ACK）
    str r0, [r5]

    @ 3A: CAN1 NART=1 发送 0x201
    movs r0, #0x10
    str r0, [r4]
    movs r0, #2
    str r0, [r4, #0x184]
    ldr r0, =0x00003a01
    str r0, [r4, #0x188]
    ldr r0, =0x40200001        @ STD 0x201 Data, TXRQ=1
    str r0, [r4, #0x180]
    bl wait_can1_rqcp0
    sample r4, 0x08, 0x40      @ [0x40] CAN1 TSR (RQCP0=1, TERR0=1, TXOK0=0)
    sample r4, 0x18, 0x44      @ [0x44] CAN1 ESR (TEC=8, LEC=3, EPVF=0, BOFF=0)
    clear_rqcp0 r4

    @ 3B: CAN1 NART=0 发送 0x202（无 ACK 持续重传）
    movs r0, #0
    str r0, [r4]
    ldr r0, =0x00003b02
    str r0, [r4, #0x188]
    ldr r0, =0x40400001        @ STD 0x202 Data, TXRQ=1
    str r0, [r4, #0x180]
wait_epvf:
    ldr r0, [r4, #0x18]
    tst r0, #2                 @ 等待 ESR.EPVF (bit 1) 置位 (TEC=128)
    beq wait_epvf
    @ 继续空等约数毫秒，让 CAN1 在无 ACK 下继续重传多轮，验证 TEC 不超过 128 且不进入 Bus-Off
    ldr r0, =120000
wait_extra_no_ack:
    subs r0, #1
    bne wait_extra_no_ack
    sample r4, 0x18, 0x48      @ [0x48] CAN1 ESR (TEC=128, EPVF=1, BOFF=0, LEC=3)
    sample r4, 0x08, 0x4c      @ [0x4C] CAN1 TSR (仍在重传：RQCP0=0, TXOK0=0, TME0=0)

    @ 3C: 重新接入接收节点 CAN2（退出 INIT）
    movs r0, #0
    str r0, [r5]
    bl wait_can1_rqcp0
    bl wait_can2_fmp0
    sample r4, 0x08, 0x50      @ [0x50] CAN1 TSR (重传成功：RQCP0=1, TXOK0=1)
    sample r4, 0x18, 0x54      @ [0x54] CAN1 ESR (TEC=127, EPVF=0, BOFF=0, LEC=0)
    sample r5, 0x1b0, 0x58     @ [0x58] CAN2 RX0 RIR (收到 0x202)
    release_fifo0 r5
    clear_rqcp0 r4

    @ =========================================================================
    @ 阶段 4：独立非 ACK 错误序列进入 Bus-Off 及恢复验证（宿主通过 SRAM 0x70/0x74 同步）
    @ =========================================================================
    movs r0, #1
    str r0, [r6, #0x70]        @ 通知宿主：准备注入非 ACK 错误 (bitDominant)
wait_host_fault:
    ldr r0, [r6, #0x74]
    cmp r0, #1
    bne wait_host_fault

    @ 在连续非 ACK 位错误下发送 0x205 (NART=0)，直至 CAN1 进入 Bus-Off (ESR.BOFF=1)
    movs r0, #4
    str r0, [r4, #0x184]
    ldr r0, =0x00004005
    str r0, [r4, #0x188]
    ldr r0, =0x40a00001        @ STD 0x205 Data, TXRQ=1
    str r0, [r4, #0x180]
wait_boff:
    ldr r0, [r4, #0x18]
    tst r0, #4                 @ 等待 ESR.BOFF (bit 2) 置位
    beq wait_boff
    sample r4, 0x18, 0x5c      @ [0x5C] CAN1 ESR (BOFF=1, EPVF=1, EWGF=1, TEC=255, LEC=5)
    sample r5, 0x18, 0x60      @ [0x60] CAN2 ESR (REC > 0, LEC=5)
    sample r4, 0x08, 0x64      @ [0x64] CAN1 TSR (RQCP0=1, TERR0=1, TXOK0=0)
    clear_rqcp0 r4

    @ 验证 Bus-Off 期间无法发送（TXOK0=0, TME0=0），随后通过 ABRQ0 中止挂起邮箱
    ldr r0, =0x40a00001
    str r0, [r4, #0x180]
    movw r0, #2000
wait_boff_tx:
    subs r0, #1
    bne wait_boff_tx
    sample r4, 0x08, 0x68      @ [0x68] CAN1 TSR during Bus-Off (TXOK0=0, TME0=0)
    movs r0, #0x80             @ ABRQ0 = 1
    str r0, [r4, #0x08]
    clear_rqcp0 r4

    @ 通知宿主清除总线故障，等待宿主确认后执行 INRQ 1->0 恢复流程
    movs r0, #2
    str r0, [r6, #0x70]
wait_host_clear:
    ldr r0, [r6, #0x74]
    cmp r0, #2
    bne wait_host_clear

    @ 手动 Bus-Off 恢复 (ABOM=0)：INRQ 1 -> 0，等待 128×11 隐性位时间后 BOFF 清零
    movs r0, #1
    str r0, [r4]
wait_inak_set:
    ldr r0, [r4, #0x04]
    tst r0, #1
    beq wait_inak_set
    movs r0, #0
    str r0, [r4]
wait_boff_clear:
    ldr r0, [r4, #0x18]
    tst r0, #4
    bne wait_boff_clear
    sample r4, 0x18, 0x6c      @ [0x6C] CAN1 ESR 恢复后 (BOFF=0, TEC=0, REC=0, LEC=0)

    @ 恢复后发送验证帧 0x206，确认通信恢复正常
    ldr r0, =0x0142cafe
    str r0, [r4, #0x188]
    ldr r0, =0x40c00001        @ STD 0x206 Data, TXRQ=1
    str r0, [r4, #0x180]
    bl wait_can1_rqcp0
    bl wait_can2_fmp0
    sample r4, 0x08, 0x78      @ [0x78] CAN1 TSR 恢复后发送成功 (RQCP0=1, TXOK0=1)
    sample r5, 0x1b0, 0x7c     @ [0x7C] CAN2 RX0 RIR (收到 0x206)
    sample r5, 0x1b8, 0x80     @ [0x80] CAN2 RX0 RDLR (0x0142CAFE)
    release_fifo0 r5
    clear_rqcp0 r4

    movs r0, #142
    str r0, [r6, #0x84]        @ [0x84] Build 142 完成魔数
    movs r0, #3
    str r0, [r6, #0x70]        @ 通知宿主全部阶段完成
stop:
    b stop

@ 同时向 CAN1 (r0=TIR, r1=DATA) 与 CAN2 (r2=TIR, r3=DATA) 提交发送请求。
@ 根据 [0x2000008C] 切换先写 CAN2 还是先写 CAN1，两者在 20 us 收集窗口内同轮参与仲裁。
submit_both:
    str r1, [r4, #0x188]
    str r3, [r5, #0x188]
    ldr r7, [r6, #0x8c]
    cbnz r7, submit_can1_first
    str r2, [r5, #0x180]       @ CAN2 先请求
    str r0, [r4, #0x180]       @ CAN1 后请求
    bx lr
submit_can1_first:
    str r0, [r4, #0x180]       @ CAN1 先请求
    str r2, [r5, #0x180]       @ CAN2 后请求
    bx lr

wait_both_rqcp0:
    ldr r0, [r4, #0x08]
    tst r0, #1
    beq wait_both_rqcp0
    ldr r0, [r5, #0x08]
    tst r0, #1
    beq wait_both_rqcp0
    bx lr

wait_can1_rqcp0:
    ldr r0, [r4, #0x08]
    tst r0, #1
    beq wait_can1_rqcp0
    bx lr

wait_can2_fmp0:
    ldr r0, [r5, #0x0c]
    tst r0, #3
    beq wait_can2_fmp0
    bx lr

unexpected:
    b unexpected
.ltorg
