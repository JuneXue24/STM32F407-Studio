.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 32
    .word 0x08000001 + fault - vectors
    .endr
    .word 0x08000001 + adc_irq - vectors
    .rept 47
    .word 0x08000001 + fault - vectors
    .endr

.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm
reset:
    @ PC0/PC1 analog mode. PE1 is the optional MQ-2 DO input.
    store 0x40023830, 0x14
    store 0x40023844, 0x110
    store 0x40020800, 0x0f
    store 0x40021000, 0
    @ Independent ADC1, two regular channels, software trigger and an EOC per rank.
    store 0x40012304, 0x10000
    store 0x4001200c, 0x3f
    store 0x4001202c, 0x100000
    store 0x40012034, 0x16a
    store 0x40012004, 0x120
    store 0x40012008, 0x401
    store 0xE000E100, 0x40000
    @ USART1 reports only when ADC samples or DO change.
    store 0x40011008, 729
    store 0x4001100c, 0x2008
    movw r6, #65535
    mov r8, r6
    mov r9, r6

    ldr r4, =0x20000000
    ldr r5, =0x40021010
cycle:
    store 0x40012008, 0x40000401
wait_both:
    ldr r0, [r4, #8]
    cmp r0, #2
    blo wait_both
    ldr r0, [r5]
    ubfx r0, r0, #1, #1
    str r0, [r4, #12]
    ldr r0, [r4, #16]
    adds r0, #1
    str r0, [r4, #16]
    movs r0, #0
    str r0, [r4, #8]
    ldr r0, [r4]
    ldr r1, [r4, #4]
    ldr r2, [r4, #12]
    cmp r0, r6
    bne report
    cmp r1, r8
    bne report
    cmp r2, r9
    beq cycle
report:
    mov r6, r0
    mov r8, r1
    mov r9, r2
    adr r0, light_label
    bl write_string
    mov r0, r6
    bl write_decimal
    adr r0, gas_label
    bl write_string
    mov r0, r8
    bl write_decimal
    adr r0, do_label
    bl write_string
    add r0, r9, #48
    bl write_byte
    adr r0, newline
    bl write_string
    b cycle

write_byte:
    ldr r1, =0x40011000
tx_ready:
    ldr r2, [r1]
    tst r2, #128
    beq tx_ready
    str r0, [r1, #4]
    bx lr

write_string:
    push {r3, lr}
    mov r3, r0
string_next:
    ldrb r0, [r3], #1
    cbz r0, string_done
    bl write_byte
    b string_next
string_done:
    pop {r3, pc}

write_decimal:
    push {r10, r11, r12, lr}
    movw r10, #1000
    movs r3, #10
    mov r11, r0
digit_next:
    udiv r12, r11, r10
    mls r11, r12, r10, r11
    add r0, r12, #48
    bl write_byte
    udiv r10, r10, r3
    cmp r10, #0
    bne digit_next
    pop {r10, r11, r12, pc}

adc_irq:
    ldr r0, =0x4001204c
    ldr r1, [r0]
    ldr r0, =0x20000000
    ldr r2, [r0, #8]
    cmp r2, #2
    bhs irq_return
    str r1, [r0, r2, lsl #2]
    adds r2, #1
    str r2, [r0, #8]
irq_return:
    bx lr
fault:
    b fault
.balign 4
light_label: .asciz "LDR="
gas_label: .asciz " MQ2="
do_label: .asciz " DO="
newline: .asciz "\r\n"
.balign 4
