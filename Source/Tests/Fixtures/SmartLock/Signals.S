// Synthetic Renode-only F401 probe. No GPIO alternate functions or external links.
.syntax unified
.cpu cortex-m4
.thumb
.section .text
.global reset
.word 0x20018000
.word reset

.macro configure base, mode, enable, compare, width
    ldr r0, =\base
    movs r1, #83
    str r1, [r0, #0x28]
    movw r1, #999
    str r1, [r0, #0x2c]
    movw r1, #\mode
    str r1, [r0, #0x18]
    movw r1, #\width
    str r1, [r0, #\compare]
    movs r1, #1
    str r1, [r0, #0x14]
    movs r1, #\enable
    str r1, [r0, #0x20]
    movs r1, #1
    str r1, [r0]
.endm

.thumb_func
reset:
    ldr r0, =0x40023840
    ldr r1, =0x20003
    str r1, [r0]
    ldr r0, =0x40004400
    movw r1, #365
    str r1, [r0, #8]
    movw r1, #0x2008
    str r1, [r0, #12]
    .irp byte, 76,65,66,10
    movs r1, #\byte
    str r1, [r0, #4]
    .endr
    configure 0x40000400, 0x60, 1, 0x34, 250
    configure 0x40000000, 0x6000, 0x10, 0x38, 750
#ifdef STOP_EARLY
    // Let the first PWM cycle finish, then disable both channels and clear
    // the compare values. The final register snapshot alone hides activity.
    ldr r0, =0x40000400
    movs r1, #0
    str r1, [r0, #0x10]
2:  ldr r2, [r0, #0x10]
    tst r2, #1
    beq 2b
    str r1, [r0, #0x20]
    str r1, [r0]
    str r1, [r0, #0x34]
    ldr r0, =0x40000000
    str r1, [r0, #0x20]
    str r1, [r0]
    str r1, [r0, #0x38]
#endif
1:  wfi
    b 1b
