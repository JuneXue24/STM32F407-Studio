.syntax unified
.cpu cortex-m4
.thumb
.text
.balign 4
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 80
    .word 0x08000001 + fault - vectors
    .endr
.macro store address, value
    ldr r0, =\address
    ldr r1, =\value
    str r1, [r0]
.endm
reset:
    store 0x40023830,0x1f
    store 0x40023840,0x15
    @ PB10 = TIM2_CH3 AF1; PD12/13/14 = TIM4_CH1/2/3 AF2; PD6 TRIG, PD3 ECHO.
    store 0x40020400,0x200000
    store 0x40020424,0x100
    store 0x40020c00,0x2a001000
    store 0x40020c24,0x02220000
    @ PE9/11/13 push-pull outputs, high/low/high on a common-anode lamp.
    store 0x40021000,0x04440000
    store 0x40021018,0x2200
    @ 84 MHz / 84 = 1 MHz. TIM2: 20 ms servo; TIM4: 1 kHz RGB.
    store 0x40000028,83
    store 0x4000002c,19999
    store 0x4000003c,1500
    store 0x4000001c,0x68
    store 0x40000020,0x100
    store 0x40000014,1
    store 0x40000000,1
    store 0x40000828,83
    store 0x4000082c,999
    store 0x40000834,100
    store 0x40000838,500
    store 0x4000083c,900
    store 0x40000818,0x6868
    store 0x4000081c,0x68
    store 0x40000820,0x111
    store 0x40000814,1
    store 0x40000800,1
    @ TIM6 counter supplies a microsecond clock. Results in SRAM are test observables.
    store 0x40001028,83
    store 0x4000102c,65535
    store 0x40001014,1
    store 0x40001000,1
    ldr r4,=0x40001024
    ldr r5,=0x40020c10
    ldr r6,=0x40020c18
    ldr r7,=0x20000000
cycle:
    ldr r0,=0x40020010
    ldr r0,[r0]
    tst r0,#1
    ite eq
    movweq r1,#1500
    movwne r1,#2500
    ldr r0,=0x4000003c
    str r1,[r0]
    movs r0,#64
    str r0,[r6]
    ldr r2,[r4]
trigger:
    ldr r1,[r4]
    subs r1,r1,r2
    uxth r1,r1
    cmp r1,#20
    blo trigger
    movs r0,#64
    lsls r0,#16
    str r0,[r6]
    ldr r2,[r4]
wait_echo:
    ldr r0,[r5]
    tst r0,#8
    bne echo_start
    ldr r1,[r4]
    subs r1,r1,r2
    uxth r1,r1
    movw r0,#30000
    cmp r1,r0
    blo wait_echo
    ldr r0,[r7,#8]
    adds r0,#1
    str r0,[r7,#8]
    b interval
echo_start:
    ldr r2,[r4]
echo_high:
    ldr r0,[r5]
    tst r0,#8
    bne echo_high
    ldr r1,[r4]
    subs r1,r1,r2
    uxth r1,r1
    str r1,[r7]
    ldr r0,[r7,#4]
    adds r0,#1
    str r0,[r7,#4]
interval:
    ldr r2,[r4]
rest:
    ldr r1,[r4]
    subs r1,r1,r2
    uxth r1,r1
    movw r0,#40000
    cmp r1,r0
    blo rest
    b cycle
fault:
    b fault
    .ltorg
