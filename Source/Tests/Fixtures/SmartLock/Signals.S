// Synthetic Renode-only F401 probe. No external links. Optional GPIOB mux settings only.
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
#if defined(MUX_MATCHED) || defined(MUX_GPIO) || defined(MUX_MISMATCH) || defined(MUX_AFTER_PC4) || defined(MUX_SWITCH)
    // Configure only PB3 and PB4. Leave the two internal PWM streams unchanged.
    ldr r0, =0x40023830
    ldr r1, [r0]
    orr r1, r1, #2
#ifdef MUX_AFTER_PC4
    // Regression only: wait for manual PC4 after the first paused sample.
    orr r1, r1, #4
#endif
    str r1, [r0]
#ifdef MUX_AFTER_PC4
    ldr r0, =0x40020810
3:  movw r2, #20000
4:  subs r2, #1
    bne 4b
    ldr r1, [r0]
    tst r1, #16
    beq 3b
#endif
    ldr r0, =0x40020400
    ldr r1, [r0, #0x20]
    bic r1, r1, #0xff000
#ifdef MUX_MISMATCH
    ldr r2, =0x51000  // PB4 AF5, PB3 AF1
#else
    ldr r2, =0x21000  // PB4 AF2, PB3 AF1
#endif
    orrs r1, r2
    str r1, [r0, #0x20]
    ldr r1, [r0]
    bic r1, r1, #0x3c0
#ifdef MUX_GPIO
    orr r1, r1, #0x140  // Output mode: the AFRL fields must be ignored.
#elif defined(MUX_AFTER_PC4)
    orr r1, r1, #0x240  // PB4 AF2, PB3 ordinary output.
#else
    orr r1, r1, #0x280
#endif
    str r1, [r0]
#endif
#ifdef MUX_SWITCH
    // The final configuration matches the static probe. Only the history
    // reveals PB4 off target for two periods and PB3 for one.
    ldr r3, =0x40000400
    .macro next_update
    movs r2, #0
    str r2, [r3, #0x10]
5:  ldr r2, [r3, #0x10]
    tst r2, #1
    beq 5b
    .endm
    next_update
    ldr r2, =0x51000
    str r2, [r0, #0x20]
    next_update
    movw r2, #0x240
    str r2, [r0]
    next_update
    str r1, [r0]
    ldr r2, =0x21000
    str r2, [r0, #0x20]
#ifdef MUX_BURST
    // Regression only. Evict the first five events without advancing time.
    ldr r1, =0x51000
    .rept 16
    str r1, [r0, #0x20]
    str r2, [r0, #0x20]
    .endr
#endif
#endif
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
