.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4

@ v0.26.1 公开 CI 等价探针：Keil 课堂工程回归（DMA 7 字节含 NUL 输出 + 双串口 ABC/XYZ 隔离 + 去符号黑盒回显）
@ 1. SPL 写寄存器顺序配置 DMA2 Stream7 -> USART1 发送 7 字节 "Hello!\0" (48 65 6C 6C 6F 21 00)
@    CR=0x08020440 (CH4, PL=2, MINC=1, M2P) -> PAR -> M0AR -> NDTR=7 -> RMW EN=1 -> USART1_CR3=DMAT
@ 2. 开启 USART1 (IRQ 37, vector 53) 与 USART2 (IRQ 38, vector 54) RXNE 中断：
@    - 分别写入独立 SRAM 缓冲 usart1_info @ 0x20000300 与 usart2_info @ 0x20000320
@    - 同时原样回显到本串口 DR，确保去符号黑盒检查仍可验证两路独立隔离

vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 51
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + usart1_irq - vectors   @ vector 53 = IRQ 37 (USART1)
    .word 0x08000001 + usart2_irq - vectors   @ vector 54 = IRQ 38 (USART2)
    .rept 43
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

reset:
    @ 1. 开启 GPIOA (bit 0) + DMA2 (bit 22) 时钟；APB1 USART2 (bit 17)；APB2 USART1 (bit 4)
    store 0x40023830, 0x00400001
    store 0x40023840, 0x00020000
    store 0x40023844, 0x00000010

    @ 2. PA2/PA3 (USART2) 与 PA9/PA10 (USART1) 复用 AF7
    store 0x40020000, 0x002800A0
    store 0x40020020, 0x00007700
    store 0x40020024, 0x00000770

    @ 3. 清零两路接收结构缓冲 usart1_info (0x20000300) 与 usart2_info (0x20000320)
    ldr r0, =0x20000300
    movs r1, #0
    movs r2, #16
clear_loop:
    str r1, [r0], #4
    subs r2, #1
    bne clear_loop

    @ 4. 在 SRAM 0x20000200 写入 7 字节 "Hello!\0" (48 65 6C 6C 6F 21 00)
    store 0x20000200, 0x6C6C6548   @ "Hell"
    store 0x20000204, 0x0000216F   @ "o!\0\0"

    @ 5. 初始化 USART1 与 USART2 (BRR=115200, UE|TE|RE|RXNEIE = 0x202C)
    store 0x40011008, 729
    store 0x4001100C, 0x202C
    store 0x40004408, 364
    store 0x4000440C, 0x202C

    @ 6. 使能 NVIC IRQ 37 (USART1, ISER1 bit 5) 与 IRQ 38 (USART2, ISER1 bit 6)
    store 0xE000E104, 0x00000060

    @ 7. SPL 风格配置 DMA2 Stream7 (USART1 TX, CH4, PL=2, MINC=1, M2P)
    store 0x4002640C, 0x0F400000   @ HIFCR 清 Stream7 标志
    store 0x400264B8, 0x08020440   @ 先写 CR（不含 EN）
    store 0x400264C0, 0x40011004   @ 再写 PAR = USART1_DR
    store 0x400264C4, 0x20000200   @ M0AR = "Hello!\0"
    store 0x400264BC, 7            @ NDTR = 7 (含 NUL 终止符)

    @ 读改写 CR |= EN (0x08020441)，保留 CH4/PL/MINC
    ldr r0, =0x400264B8
    ldr r1, [r0]
    orrs r1, r1, #1
    str r1, [r0]

    @ 半字写入 USART1_CR3.DMAT (0x80)，放行 7 字节发送
    ldr r0, =0x40011014
    movs r1, #0x80
    strh r1, [r0]

idle:
    wfi
    b idle

usart1_irq:
    ldr r0, =0x40011000            @ USART1_SR
    ldr r1, [r0]
    tst r1, #0x20                  @ RXNE
    beq usart1_done
    ldr r2, [r0, #4]               @ 读 USART1_DR
    uxtb r2, r2
    ldr r3, =0x20000300            @ usart1_info.buf
    ldr r1, [r3, #16]              @ usart1_info.count
    cmp r1, #16
    bhs usart1_echo
    strb r2, [r3, r1]
    adds r1, #1
    str r1, [r3, #16]
usart1_echo:
    str r2, [r0, #4]               @ 黑盒回显至 USART1_DR
usart1_done:
    bx lr

usart2_irq:
    ldr r0, =0x40004400            @ USART2_SR
    ldr r1, [r0]
    tst r1, #0x20                  @ RXNE
    beq usart2_done
    ldr r2, [r0, #4]               @ 读 USART2_DR
    uxtb r2, r2
    ldr r3, =0x20000320            @ usart2_info.buf
    ldr r1, [r3, #16]              @ usart2_info.count
    cmp r1, #16
    bhs usart2_echo
    strb r2, [r3, r1]
    adds r1, #1
    str r1, [r3, #16]
usart2_echo:
    str r2, [r0, #4]               @ 黑盒回显至 USART2_DR
usart2_done:
    bx lr

fault:
    b fault

.ltorg
