.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
.macro write32 address,value
    ldr r0, =\address
    ldr r1, =\value
    str r1,[r0]
.endm
.macro put offset,value
    movw r1,#\value
    str r1,[r4,#\offset]
.endm
// 先写入寄存器指针，再独立发起读事务。每次读取 DR 只取一个字节。
.macro tx addr,reg
    put 0,0x101
    put 16,\addr
    ldr r1,[r4,#20]
    ldr r1,[r4,#24]
    put 16,\reg
    put 0,0x201
.endm
.macro rx addr,offset
    put 0,0x501
    put 16,\addr
    ldr r1,[r4,#20]
    ldr r1,[r4,#24]
    ldr r2,[r4,#16]
    ldr r3,[r4,#16]
    put 0,0x201
    orr r2,r3,r2,lsl #8
    str r2,[r5,#\offset]
.endm
.macro burst addr,offset,length
    put 0,0x501
    put 16,\addr
    ldr r1,[r4,#20]
    ldr r1,[r4,#24]
    add r6,r5,#\offset
    movs r7,#\length
1:
    ldr r2,[r4,#16]
    strb r2,[r6],#1
    subs r7,#1
    bne 1b
    put 0,0x201
.endm
reset:
    // PB10、PB11 复用 AF4，配置 I²C2。仅验证寄存器数据通路，不测总线时序。
    write32 0x40023830,2
    write32 0x40023840,0x400000
    write32 0x40020400,0x00a00000
    write32 0x40020404,0xc00
    write32 0x40020424,0x4400
    ldr r4,=0x40005800
    ldr r5,=0x20000000
    put 4,16
    put 28,80
    put 32,17
    put 0,1
    tx 0x90,0
    rx 0x91,0
    tx 0x80,2
    rx 0x81,4
    tx 0x90,1
    rx 0x91,8
    // ADXL345 的三轴小端值，MPU6050 的加速度、温度和角速度为大端。
    tx 0xa6,0x32
    burst 0xa7,16,6
    tx 0xd0,0x3b
    burst 0xd1,24,14
    // 不重写指针，检查 STOP 后的新事务是否从高字节开始。
    rx 0x91,40
    // 仅取一个高字节便 STOP，下一次读仍要从头开始。
    burst 0x81,48,1
    rx 0x81,52
    // 经固件改写 TMP102 高温阈值到 35.5 °C，再从总线读回。
    put 0,0x101
    put 16,0x90
    ldr r1,[r4,#20]
    ldr r1,[r4,#24]
    put 16,3
    put 16,0x23
    put 16,0x80
    put 0,0x201
    tx 0x90,3
    rx 0x91,44
    movs r1,#1
    str r1,[r5,#12]
idle:
    wfi
    b idle
.ltorg
