.syntax unified
.cpu cortex-m3
.thumb
.text
.balign 4
vectors:
    .word 0x20005000
    .word 0x08000001 + reset - vectors
reset:
    // HSI 8 MHz。开 GPIOA、GPIOC 与 USART2 时钟。
    ldr r0, =0x40021018
    movw r1, #0x14
    str r1,[r0]
    movw r1,#0x20000 >> 2
    lsls r1,r1,#2
    adds r0,#4
    str r1, [r0]
    ldr r0, =0x40011000
    ldr r1, =0x44244444
    str r1, [r0,#4]       // PC13 推挽输出，低电平点亮
    movs r1,#0
    str r1,[r0,#12]
    ldr r0, =0x40010800
    ldr r1, =0x44444b44
    str r1, [r0]          // PA2 复用推挽、PA3 浮空输入
    ldr r4, =0x40004400
    movs r1, #69
    str r1, [r4,#8]
    movw r1, #0x200c
    str r1, [r4,#12]
    ldr r5, =0x20000000
    ldr r1, =0xf103c8
    str r1, [r5]          // 该字只由 F103 写入
    ldr r1, =8000
delay:
    subs r1, #1
    bne delay
    movs r1, #0xa5
    str r1, [r4,#4]       // 发出请求
wait:
    ldr r1, [r4]
    tst r1, #32
    beq wait
    ldr r1, [r4,#4]
    str r1, [r5,#4]       // 回应写在第二个 SRAM 字
idle:
    wfi
    b idle
.ltorg
