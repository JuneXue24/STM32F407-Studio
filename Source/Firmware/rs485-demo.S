.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 96
    .word 0x08000001 + fault - vectors
    .endr
fault:
    b fault
reset:
    // 信盈达 F407：USART2 用 PA2/PA3，PB8 同时控制 DE 和低有效 /RE。
    ldr r0, =0x40023800
    ldr r1, [r0, #0x30]
    orr r1, #3
    str r1, [r0, #0x30]
    ldr r1, [r0, #0x40]
    orr r1, #0x20000
    str r1, [r0, #0x40]
    ldr r0, =0x40020000
    ldr r1, [r0]
    bic r1, #0xf0
    orr r1, #0xa0
    str r1, [r0]
    ldr r1, [r0, #0x20]
    bic r1, #0xff00
    orr r1, #0x7700
    str r1, [r0, #0x20]
    ldr r4, =0x40020400
    mov r5, #0x100
    mov r6, #0x1000000
    str r6, [r4, #0x18]
    ldr r1, [r4]
    bic r1, #0x30000
    orr r1, #0x10000
    str r1, [r4]
    ldr r0, =0x40004400
    movw r1, #365
    strh r1, [r0, #8]
    movw r1, #0x200c
    strh r1, [r0, #12]
    // 故意在 DE=0 时发 FF，只有原始串口能看到它。
    movs r1, #255
    strh r1, [r0, #4]
wait_tc:
    ldrh r1, [r0]
    tst r1, #0x40
    beq wait_tc
    str r6, [r4, #0x18]
wait_rx:
    ldrh r1, [r0]
    tst r1, #0x20
    beq wait_rx
    ldrh r2, [r0, #4]
    // 每次收到一个字节，拉高 DE，发 A5 和原字节，等 TC 后释放。
    str r5, [r4, #0x18]
    movs r1, #0xa5
    strh r1, [r0, #4]
wait_txe:
    ldrh r1, [r0]
    tst r1, #0x80
    beq wait_txe
    strh r2, [r0, #4]
    b wait_tc
.ltorg
