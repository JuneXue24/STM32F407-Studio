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

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm

reset:
    @ 专用测试区，DMA2 Stream1 从固定地址重复读取 68 个字节。
    @ 第 68 字节仍在预留 SRAM 内，但已超出 LabCheck 指定的 67 字节逻辑区。
    store 0x40023830, 0x00400000
    store 0x20000100, 0x5a
    store 0x20000300, 0
    store 0x40026430, 0x20000100
    store 0x40026434, 0x20000200
    store 0x4002642c, 68
    store 0x40026428, 0x481
idle:
    b idle
fault:
    b fault
.ltorg
