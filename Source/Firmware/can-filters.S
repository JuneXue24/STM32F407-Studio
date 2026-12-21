.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4

@ 双控制器验收。所有寄存器快照都由固件写入 SRAM，不由宿主代读 FIFO。
.macro vector target
    .word 0x08000001 + \target - vectors
.endm
vectors:
    .word 0x20020000
    vector reset
    .rept 33
    vector unexpected
    .endr
    vector can_tx
    vector can_rx0
    vector can_rx1

.macro send tir, payload
    movs r0, #\payload
    str r0, [r5, #0x188]
    ldr r0, =\tir
    str r0, [r5, #0x180]
.endm
.macro sample base, offset, slot
    ldr r0, [\base, #\offset]
    str r0, [r6, #\slot]
.endm
.macro release offset
    movs r0, #0x20
    str r0, [r4, #\offset]
.endm

reset:
    cpsid i
    ldr r4, =0x40006400
    ldr r5, =0x40006800
    ldr r6, =0x20000000
    movs r0, #0
    movs r1, #128
zero:
    subs r1, #4
    str r0, [r6, r1]
    bne zero
    ldr r0, =0x40023840
    ldr r1, [r0]
    orr r1, r1, #0x06000000
    str r1, [r0]
    movs r0, #1
    str r0, [r4]
    str r0, [r5]
    sample r4, 4, 12
    ldr r0, =0x000b0005
    str r0, [r4, #0x1c]
    str r0, [r5, #0x1c]

    @ 组 0 为 16 位列表 FIFO1。标准 321 也会命中组 1，应由 32 位组优先。
    ldr r0, =0x0e01
    str r0, [r4, #0x200]
    movs r0, #5
    str r0, [r4, #0x204]
    str r0, [r4, #0x214]
    movs r0, #6
    str r0, [r4, #0x20c]
    ldr r0, =0x8acd6420
    str r0, [r4, #0x240]
    str r0, [r4, #0x244]
    @ 组 1 为 32 位掩码 FIFO0，只接受标准数据帧 0x321。
    ldr r0, =0x64200000
    str r0, [r4, #0x248]
    ldr r0, =0xffe00006
    str r0, [r4, #0x24c]
    @ 组 2 为 32 位列表 FIFO1，接受标准远程帧及完整扩展 ID。
    ldr r0, =0x64200002
    str r0, [r4, #0x250]
    ldr r0, =0x0d5e6f1c
    str r0, [r4, #0x254]
    movs r0, #7
    str r0, [r4, #0x21c]
    ldr r0, =0xe00
    str r0, [r4, #0x200]
    movs r0, #0
    str r0, [r4]
    str r0, [r5]

    @ CAN1 TX/RX0/RX1 各服务一次。接收中断只屏蔽本路，不读取或释放帧。
    ldr r0, =0xe000ed08
    ldr r1, =0x08000000
    str r1, [r0]
    ldr r0, =0xe000e100
    ldr r1, =0x00380000
    str r1, [r0]
    movs r0, #0x13
    str r0, [r4, #0x14]
    dsb
    isb
    cpsie i
    movs r0, #4
    str r0, [r5, #0x184]
    ldr r0, =0x24600001
    str r0, [r4, #0x180]
    send 0x64200001, 0xaa
    send 0x64400001, 0xbb
    send 0x64200003, 0xcc
    bl settle
    sample r4, 8, 16
    sample r4, 0x14, 20
    sample r4, 0x1b0, 24
    sample r4, 0x1c0, 28
    sample r4, 0x1c4, 32
    sample r4, 0x1c8, 36
    release 0x0c
    release 0x10
    send 0x0d5e6f1d, 0x11
    sample r4, 0x1c0, 40
    release 0x10
    send 0x8ad40a1d, 0x22
    send 0x8ad00a1d, 0x33
    sample r4, 0x1c0, 44
    sample r4, 0x10, 48
    release 0x10

    @ RFLM=0 时覆盖末槽。单独清 FULL，检查 FOVR 和 FMP 保持。
    send 0x64200001, 1
    send 0x64200001, 2
    send 0x64200001, 3
    send 0x64200001, 4
    sample r4, 0x0c, 52
    movs r0, #8
    str r0, [r4, #0x0c]
    sample r4, 0x0c, 56
    sample r4, 0x1b8, 60
    release 0x0c
    sample r4, 0x1b8, 64
    release 0x0c
    sample r4, 0x1b8, 68
    release 0x0c
    movs r0, #16
    str r0, [r4, #0x0c]
    sample r4, 0x0c, 72

    @ RFLM=1 时保留前三帧。验证 FIFO1 及轮询释放路径。
    movs r0, #8
    str r0, [r4]
    send 0x0d5e6f1d, 5
    send 0x0d5e6f1d, 6
    send 0x0d5e6f1d, 7
    send 0x0d5e6f1d, 8
    sample r4, 0x10, 76
    sample r4, 0x1c8, 80
    release 0x10
    sample r4, 0x1c8, 84
    release 0x10
    sample r4, 0x1c8, 88
    movs r0, #0x38
    str r0, [r4, #0x10]
    sample r4, 0x10, 92

    @ 发送邮箱 1、2 完成后仅清邮箱 1。
    ldr r0, =0x24600001
    str r0, [r4, #0x190]
    str r0, [r4, #0x1a0]
    sample r4, 8, 96
    movw r0, #0x100
    str r0, [r4, #8]
    sample r4, 8, 100
    sample r4, 0x1a0, 104
    movs r0, #141
    str r0, [r6, #108]
stop:
    b stop

settle:
    movw r0, #1000
1:  subs r0, #1
    bne 1b
    bx lr

can_tx:
    movs r0, #1
    str r0, [r4, #8]
    movs r1, #0
    b record_irq
can_rx0:
    movs r0, #2
    movs r1, #4
    b record_irq
can_rx1:
    movs r0, #16
    movs r1, #8
record_irq:
    ldr r2, [r4, #0x14]
    bics r2, r0
    str r2, [r4, #0x14]
    ldr r2, [r6, r1]
    adds r2, #1
    str r2, [r6, r1]
    dsb
    bx lr
unexpected:
    b unexpected
.ltorg
