.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 20
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + isr_irq6 - vectors
    .word 0x08000001 + isr_irq7 - vectors
    .word 0x08000001 + isr_irq8 - vectors
    .word 0x08000001 + isr_irq9 - vectors
    .word 0x08000001 + isr_irq10 - vectors
    .rept 71
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

@ r0 = packed word1 (vector | kind<<9 | scenario<<12 | meta<<16 | prio<<24)
log_event:
    ldr r1, =0x20000000
    ldr r2, [r1, #8]
    adds r2, r2, #1
    str r2, [r1, #8]
    subs r3, r2, #1
    and r3, r3, #63
    lsls r3, r3, #3
    adds r3, r3, #16
    str r2, [r1, r3]
    adds r3, r3, #4
    str r0, [r1, r3]
    bx lr

@ r0 = loop count
busy_wait:
    subs r0, r0, #1
    bne busy_wait
    bx lr

reset:
    @ 初始化 SRAM 环形表头 (0x2000_0000)
    store 0x20000000, 0x4E564943
    store 0x20000004, 64
    store 0x20000008, 0
    store 0x2000000C, 0x00000500

    @ 设置 SCB_AIRCR PRIGROUP = 5 (Group 2: 2 位抢占优先级 / 2 位子优先级)
    store 0xE000ED0C, 0x05FA0500
    dsb
    isb

    @ 配置 IRQ6..10 优先级:
    @ IRQ6  (vec 22) = 0x80 (preempt=2, sub=0)
    @ IRQ7  (vec 23) = 0x40 (preempt=1, sub=0) -> 抢占 IRQ6
    @ IRQ8  (vec 24) = 0x90 (preempt=2, sub=1)
    @ IRQ9  (vec 25) = 0x80 (preempt=2, sub=0) -> 与 IRQ8 同抢占级，不得抢占
    @ IRQ10 (vec 26) = 0x40 (preempt=1, sub=0) -> 用于 PRIMASK 屏蔽与解除验证
    store 0xE000E404, 0x40800000
    store 0xE000E408, 0x00408090
    store 0xE000E100, 0x000007C0
    dsb
    isb

    @ --- 场景 1: 低优先级 IRQ6 中到达高优先级 IRQ7，验证嵌套顺序 ---
    store 0xE000E200, 0x00000040
    dsb
    isb
    ldr r0, =400
    bl busy_wait
    ldr r1, =0x2000000C
    ldr r2, [r1]
    orr r2, r2, #0x01
    str r2, [r1]

    @ --- 场景 2: 相同抢占级 IRQ8 执行中到达 IRQ9，验证同级不抢占 ---
    store 0xE000E200, 0x00000100
    dsb
    isb
    ldr r0, =400
    bl busy_wait
    ldr r1, =0x2000000C
    ldr r2, [r1]
    orr r2, r2, #0x02
    str r2, [r1]

    @ --- 场景 3: PRIMASK 屏蔽期挂起 IRQ10，解除屏蔽后处理挂起请求 ---
    cpsid i
    dsb
    isb
    store 0xE000E200, 0x00000400
    dsb
    isb
    ldr r0, =0x4001381A
    bl log_event
    ldr r4, =0x20000008
    ldr r5, [r4]
    ldr r0, =300
    bl busy_wait
    ldr r6, [r4]
    cmp r5, r6
    bne mask_done
    ldr r1, =0x2000000C
    ldr r2, [r1]
    orr r2, r2, #0x00010000
    str r2, [r1]
mask_done:
    cpsie i
    dsb
    isb
    ldr r0, =400
    bl busy_wait
    ldr r1, =0x2000000C
    ldr r2, [r1]
    orr r2, r2, #0x04
    str r2, [r1]

idle:
    wfi
    b idle

isr_irq6:
    push {lr}
    ldr r0, =0x80001216
    bl log_event
    store 0xE000E200, 0x00000080
    dsb
    isb
    ldr r0, =200
    bl busy_wait
    ldr r0, =0x80001416
    bl log_event
    pop {pc}

isr_irq7:
    push {lr}
    ldr r0, =0x40001217
    bl log_event
    ldr r0, =100
    bl busy_wait
    ldr r0, =0x40001417
    bl log_event
    pop {pc}

isr_irq8:
    push {lr}
    ldr r0, =0x90002218
    bl log_event
    store 0xE000E200, 0x00000200
    dsb
    isb
    ldr r0, =200
    bl busy_wait
    ldr r0, =0x90002418
    bl log_event
    pop {pc}

isr_irq9:
    push {lr}
    ldr r0, =0x80002219
    bl log_event
    ldr r0, =100
    bl busy_wait
    ldr r0, =0x80002419
    bl log_event
    pop {pc}

isr_irq10:
    push {lr}
    ldr r0, =0x4000321A
    bl log_event
    ldr r0, =100
    bl busy_wait
    ldr r0, =0x4000341A
    bl log_event
    pop {pc}

fault:
    b fault
.ltorg
