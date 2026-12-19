.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
reset:
    ldr r0, =0x40023800
    movs r1,#5
    str r1,[r0,#0x30]
    movs r1,#16
    str r1,[r0,#0x44]
    // 信盈达 LED1 PC4，初始高电平熄灭。
    ldr r6, =0x40020800
    str r1,[r6,#20]
    movw r1,#0x100
    str r1,[r6]
    // PA9/PA10 AF7，USART1 使用 HSI 16 MHz，约 115200 波特。
    ldr r0, =0x40020000
    ldr r1, =0x00280000
    str r1, [r0]
    movw r1,#0x770
    str r1, [r0,#36]
    ldr r4, =0x40011000
    movs r1,#139
    str r1,[r4,#8]
    movw r1,#0x200c
    str r1,[r4,#12]
    ldr r5, =0x20000000
    ldr r1, =0xf40701
    str r1,[r5]
wait:
    ldr r1,[r4]
    tst r1,#32
    beq wait
    ldr r1,[r4,#4]
    str r1,[r5,#4]
    eor r1,r1,#0xff
    str r1,[r4,#4]      // 0xA5 取反后回应 0x5A
    movs r1,#0
    str r1,[r6,#20]
idle:
    wfi
    b idle
.ltorg
