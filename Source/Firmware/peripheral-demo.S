.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 80
    .word 0x08000001 + idle - vectors
    .endr

.macro write32 address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm
.macro send_spi byte
    movs r1, #\byte
    str r1, [r4, #12]
    ldr r1, [r4, #12]
.endm
.macro i2c_write base, slave, index, data
    ldr r4, =\base
    movw r1, #0x101
    str r1, [r4]
    movs r1, #\slave
    str r1, [r4,#16]
    ldr r1, [r4,#20]
    ldr r1, [r4,#24]
    movs r1, #\index
    str r1, [r4,#16]
    movs r1, #\data
    str r1, [r4,#16]
    movw r1, #0x201
    str r1, [r4]
.endm
reset:
    write32 0x40023830,0x1f
    write32 0x40023840,0x00604000
    write32 0x40023844,0x00001800
    write32 0x40023838,1
    write32 0x40020400,0x51000000
    write32 0x40020418,0xd000
    write32 0x40007000,0x100
    write32 0x40002850,0x40703200
    i2c_write 0x40005400,0xa0,0x10,0x5a
    i2c_write 0x40005800,0x90,0x20,0x3c
    ldr r5, =0x20000000
    ldr r4, =0x40013000
    movw r1,#0x344
    str r1,[r4]
    write32 0x40020418,0x40000000
    send_spi 0x9f
    send_spi 0
    strb r1,[r5]
    send_spi 0
    strb r1,[r5,#1]
    send_spi 0
    strb r1,[r5,#2]
    write32 0x40020418,0x4000
    write32 0x40020418,0x40000000
    send_spi 6
    write32 0x40020418,0x4000
    write32 0x40020418,0x40000000
    send_spi 2
    send_spi 0
    send_spi 0
    send_spi 0x30
    send_spi 0xa5
    write32 0x40020418,0x4000

    ldr r4, =0x40003800
    movw r1,#0x344
    str r1,[r4]
    write32 0x40020418,0x10000000
    send_spi 0x21
    send_spi 0x66
    write32 0x40020418,0x1000

    write32 0x40012c00,3
    write32 0x40012c08,0x1aa
    write32 0x40012c0c,0x448
    ldr r0, =0x40012c14
    ldr r1,[r0]
    str r1,[r5,#4]

    @ Select RCA 1 and read the FAT boot sector through the SDIO FIFO.
    write32 0x40012c08,0
    write32 0x40012c0c,0x477
    write32 0x40012c08,0x00ff8000
    write32 0x40012c0c,0x469
    write32 0x40012c0c,0x4c2
    write32 0x40012c0c,0x443
    write32 0x40012c08,0x10000
    write32 0x40012c0c,0x447
    write32 0x40012c28,512
    write32 0x40012c2c,0x93
    write32 0x40012c08,0
    write32 0x40012c0c,0x451
    ldr r0,=0x40012c80
    ldr r1,[r0]
    str r1,[r5,#12]
    movs r3,#127
read_sector:
    ldr r1,[r0]
    subs r3,#1
    bne read_sector
    ldr r4, =0x60000000
    ldr r6, =0x60020000
    movs r0,#0x11
    strh r0,[r4]
    movs r0,#0x29
    strh r0,[r4]
    movs r0,#0x2c
    strh r0,[r4]
    movw r7,#320
row:
    movw r2,#240
col:
    movw r1,#0x1473
    cmp r7,#217
    it hi
    movwhi r1,#0x076f
    cmp r7,#105
    it lo
    movwlo r1,#0xfbc7
    cmp r2,#18
    it lo
    movwlo r1,#0xffdd
    strh r1,[r6]
    subs r2,#1
    bne col
    subs r7,#1
    bne row
    ldr r0,=0x407e
    str r0,[r5,#8]
    @ Poll the OTG FS receive FIFO. EP0 serves the two standard descriptors.
    write32 0x50000804,0
    write32 0x50000b10,0x60080040
    write32 0x50000b00,0x84008000
    ldr r4,=0x50000000
    ldr r6,=0x50001000
usb_poll:
    ldr r0,[r4,#20]
    tst r0,#16
    beq usb_poll
    ldr r0,[r4,#32]
    ubfx r1,r0,#17,#4
    cmp r1,#6
    beq setup
    cmp r1,#2
    bne usb_poll
    ubfx r1,r0,#0,#4
    cmp r1,#1
    bne usb_poll
    ubfx r1,r0,#4,#11
    cmp r1,#64
    bhi usb_poll
    ldr r7,=0x20000040
    adds r2,r1,#3
    lsrs r2,r2,#2
    mov r3,r2
    cbz r2,echo_ready
echo_rx:
    ldr r0,[r6]
    str r0,[r7],#4
    subs r2,#1
    bne echo_rx
echo_ready:
    ldr r0,=0x80000
    orrs r0,r1
    str r0,[r4,#0x930]
    ldr r0,=0x84488040
    str r0,[r4,#0x920]
    ldr r7,=0x20000040
    ldr r2,=0x50002000
    cbz r3,echo_done
echo_tx:
    ldr r0,[r7],#4
    str r0,[r2]
    subs r3,#1
    bne echo_tx
echo_done:
    write32 0x50000b30,0x80040
    write32 0x50000b20,0x84088040
    b usb_poll
setup:
    ldr r0,[r6]
    ldr r1,[r6]
    str r0,[r5,#32]
    str r1,[r5,#36]
    ubfx r2,r0,#8,#8
    cmp r2,#6
    bne set_request
    lsrs r2,r0,#24
    cmp r2,#1
    beq desc_device
    cmp r2,#2
    bne rearm
    adr r7,config_descriptor
    movs r2,#32
    b respond
desc_device:
    adr r7,device_descriptor
    movs r2,#18
respond:
    lsrs r1,r1,#16
    cmp r2,r1
    it hi
    movhi r2,r1
    ldr r0,=0x80000
    orrs r0,r2
    str r0,[r4,#0x910]
    ldr r0,=0x84008000
    str r0,[r4,#0x900]
    adds r2,#3
    lsrs r2,#2
    cbz r2,rearm
write_ep0:
    ldr r0,[r7],#4
    str r0,[r6]
    subs r2,#1
    bne write_ep0
    b rearm
set_request:
    cmp r2,#5
    bne check_config
    ubfx r1,r0,#16,#7
    ldr r0,[r4,#0x800]
    bfi r0,r1,#4,#7
    str r0,[r4,#0x800]
    b control_ack
check_config:
    cmp r2,#9
    bne rearm
    write32 0x50000920,0x00488040
    write32 0x50000b30,0x80040
    write32 0x50000b20,0x84088040
control_ack:
    write32 0x50000910,0x80000
    write32 0x50000900,0x84008000
rearm:
    write32 0x50000b10,0x60080040
    write32 0x50000b00,0x84008000
    b usb_poll
idle:
    wfi
    b idle
    .balign 4
device_descriptor:
    .byte 18,1,0,2,0,0,0,64,0x34,0x12,0x78,0x56,0,1,0,0,0,1,0,0
config_descriptor:
    .byte 9,2,32,0,1,1,0,0x80,50,9,4,0,0,2,0xff,0,0,0
    .byte 7,5,1,2,64,0,0,7,5,0x81,2,64,0,0
    .ltorg

