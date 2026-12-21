    .syntax unified
    .cpu cortex-m4
    .thumb

    .equ SRAM_BASE,      0x20000000
    .equ RCC_AHB1ENR,    0x40023830
    .equ RCC_APB1ENR,    0x40023840
    .equ RCC_APB2ENR,    0x40023844

    .equ GPIOA_MODER,    0x40020000
    .equ GPIOB_MODER,    0x40020400
    .equ GPIOB_OTYPER,   0x40020404
    .equ GPIOB_IDR,      0x40020410
    .equ GPIOB_AFRH,     0x40020424
    .equ GPIOE_MODER,    0x40021000
    .equ GPIOE_IDR,      0x40021010

    .equ I2C2_BASE,      0x40005800
    .equ ADC_CCR,        0x40012304
    .equ ADC1_SR,        0x40012000
    .equ ADC1_CR1,       0x40012004
    .equ ADC1_CR2,       0x40012008
    .equ ADC1_SMPR2,     0x40012010
    .equ ADC1_SQR1,      0x4001202C
    .equ ADC1_SQR3,      0x40012034
    .equ ADC1_DR,        0x4001204C

    .equ SCRATCH_BUF,    0x20000180

    .text
    .balign 4
    .global vectors
vectors:
    .word 0x20020000
    .word 0x08000001 + reset - vectors
    .rept 14
    .word 0x08000001 + fault - vectors
    .endr

    .thumb_func
fault:
    b fault

    .thumb_func
reset:
    ldr r5, =SRAM_BASE
    movs r0, #0
    movs r1, #64
zero_sram:
    str r0, [r5], #4
    subs r1, r1, #1
    bne zero_sram
    ldr r5, =SRAM_BASE

    /* Enable GPIOA (bit0), GPIOB (bit1), GPIOE (bit4) clocks */
    ldr r0, =RCC_AHB1ENR
    movs r1, #0x13
    str r1, [r0]
    /* Enable I2C2 clock (APB1 bit22 = 0x00400000) */
    ldr r0, =RCC_APB1ENR
    ldr r1, =0x00400000
    str r1, [r0]
    /* Enable ADC1 clock (APB2 bit8 = 0x100) */
    ldr r0, =RCC_APB2ENR
    movw r1, #0x0100
    str r1, [r0]

    /* PA1 (VDIV IN1) & PA4 (INA180 IN4) analog mode */
    ldr r0, =GPIOA_MODER
    movw r1, #0x030C
    str r1, [r0]

    /* PB10/PB11 AF4 open-drain for I2C2; PB4 (MPU INT) & PB5 (ADXL INT1) input (00) */
    ldr r0, =GPIOB_MODER
    ldr r1, =0x00A00000
    str r1, [r0]
    ldr r0, =GPIOB_OTYPER
    movw r1, #0x0C00
    str r1, [r0]
    ldr r0, =GPIOB_AFRH
    movw r1, #0x4400
    str r1, [r0]

    /* PE1 (TMP102 Alert) input */
    ldr r0, =GPIOE_MODER
    movs r1, #0
    str r1, [r0]

    /* Configure I2C2: 16 MHz APB1, 100 kHz standard mode */
    ldr r4, =I2C2_BASE
    movs r1, #16
    str r1, [r4, #4]             /* CR2 */
    movs r1, #80
    str r1, [r4, #28]            /* CCR */
    movs r1, #17
    str r1, [r4, #32]            /* TRISE */
    movs r1, #1
    str r1, [r4, #0]             /* CR1 = PE */

    /* Configure ADC1: independent 12-bit, single conversion, software trigger */
    ldr r0, =ADC_CCR
    ldr r1, =0x00010000
    str r1, [r0]
    ldr r0, =ADC1_SMPR2
    ldr r1, =0x00003018          /* IN1 & IN4 sample time code 3 */
    str r1, [r0]
    ldr r0, =ADC1_SQR1
    movs r1, #0                  /* L = 0 -> 1 conversion */
    str r1, [r0]
    ldr r0, =ADC1_CR1
    movs r1, #0
    str r1, [r0]
    ldr r0, =ADC1_CR2
    movw r1, #0x0401             /* EOCS | ADON */
    str r1, [r0]

    movs r0, #1
    str r0, [r5, #0x0C]          /* ready = 1 */

main_loop:
    ldr r0, [r5, #0x00]
    cmp r0, #0
    beq main_loop

    cmp r0, #1
    beq do_cmd1
    cmp r0, #2
    beq do_cmd2
    cmp r0, #3
    beq do_cmd3
    cmp r0, #4
    beq do_cmd4
    cmp r0, #5
    beq do_cmd5
    cmp r0, #6
    beq do_cmd6
    cmp r0, #7
    beq do_cmd7
    cmp r0, #8
    beq do_cmd8
    cmp r0, #9
    beq do_cmd9
    cmp r0, #10
    beq do_cmd10
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 1: Wrong I2C2 address (0x76 -> 0xEC) NACK/AF check + bus recovery
 * -------------------------------------------------------------------------- */
do_cmd1:
    movw r1, #0x0101             /* START | PE */
    str r1, [r4, #0]
    movs r1, #0xEC               /* 0x76 << 1 (unmapped slave) */
    str r1, [r4, #16]
    ldr r2, [r4, #20]            /* I2C2_SR1 */
    str r2, [r5, #0x20]
    movs r1, #0
    str r1, [r4, #20]            /* Clear AF in SR1 */
    movw r1, #0x0201             /* STOP | PE */
    str r1, [r4, #0]

    /* Recovery check: read MPU6050 WHO_AM_I (0x75) & ADXL345 DEVID (0x00) */
    movs r0, #0xD0
    movs r1, #0x75
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    str r0, [r5, #0x24]

    movs r0, #0xA6
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0x28]
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 2: TMP102 init, config readback, negative temp (-25.5 C), 1B vs 2B read
 * -------------------------------------------------------------------------- */
do_cmd2:
    movs r0, #0x90
    movs r1, #0x01
    movw r2, #0x60A0             /* 12-bit normal, comparator, active-low */
    bl i2c_write_reg16

    movs r0, #0x90
    movs r1, #0x01
    bl i2c_set_reg
    movs r0, #0x91
    bl i2c_read16_be
    str r0, [r5, #0x2C]          /* cfg readback = 0x60A0 */

    movs r0, #0x90
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0x91
    bl i2c_read16_be
    str r0, [r5, #0x30]          /* raw12 = 0xE680 */

    /* Convert 12-bit signed temp to deciC: ((sxth(raw) >> 4) * 625) / 1000 */
    sxth r1, r0
    asrs r1, r1, #4
    movw r2, #625
    muls r1, r1, r2
    movw r2, #1000
    sdiv r1, r1, r2
    str r1, [r5, #0x34]          /* -255 deciC */

    /* 1-byte high-only read followed by full 2-byte recovery read */
    movs r0, #0x91
    bl i2c_read1
    str r0, [r5, #0x38]          /* 0xE6 */
    movs r0, #0x91
    bl i2c_read16_be
    str r0, [r5, #0x3C]          /* 0xE680 */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 3: TMP102 range edge (+150.0 C): 12-bit saturation vs 13-bit extended + Alert
 * -------------------------------------------------------------------------- */
do_cmd3:
    movs r0, #0x90
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0x91
    bl i2c_read16_be
    str r0, [r5, #0x40]          /* 12-bit saturated = 0x7FF0 */
    sxth r1, r0
    asrs r1, r1, #4
    movw r2, #625
    muls r1, r1, r2
    movw r2, #1000
    sdiv r1, r1, r2
    str r1, [r5, #0x44]          /* +1279 deciC */

    /* Switch to 13-bit Extended + Interrupt Mode + Active-High Alert (0x66B0) */
    movs r0, #0x90
    movs r1, #0x01
    movw r2, #0x66B0
    bl i2c_write_reg16

    /* Sample PE1 (TMP102 Alert pin, active-high) BEFORE any read clears it */
    ldr r0, =GPIOE_IDR
    ldr r1, [r0]
    ubfx r1, r1, #1, #1
    str r1, [r5, #0x4C]          /* expect 1 */

    movs r0, #0x90
    movs r1, #0x01
    bl i2c_set_reg
    movs r0, #0x91
    bl i2c_read16_be
    str r0, [r5, #0x48]          /* cfg readback = 0x66B0 */

    movs r0, #0x90
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0x91
    bl i2c_read16_be
    str r0, [r5, #0x50]          /* 13-bit exact = 0x4B01 */

    /* Convert 13-bit signed temp to deciC: ((sxth(raw) >> 3) * 625) / 1000 */
    sxth r1, r0
    asrs r1, r1, #3
    movw r2, #625
    muls r1, r1, r2
    movw r2, #1000
    sdiv r1, r1, r2
    str r1, [r5, #0x54]          /* +1500 deciC */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 4: TMP102 Interrupt Mode latch & read-clear check (after temp drops)
 * -------------------------------------------------------------------------- */
do_cmd4:
    ldr r0, =GPIOE_IDR
    ldr r1, [r0]
    ubfx r1, r1, #1, #1
    str r1, [r5, #0x58]          /* PE1 before read: expect 1 (latched) */

    movs r0, #0x90
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0x91
    bl i2c_read16_be             /* read clears latched interrupt */

    ldr r0, =GPIOE_IDR
    ldr r1, [r0]
    ubfx r1, r1, #1, #1
    str r1, [r5, #0x5C]          /* PE1 after read: expect 0 (cleared) */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 5: INA219 soft-reset, reconfigure, negative current & range edge, 1B/2B read
 * -------------------------------------------------------------------------- */
do_cmd5:
    /* Software reset: Config = 0x8000 -> resets Config=0x399F, Cal=0x0000 */
    movs r0, #0x80
    movs r1, #0x00
    movw r2, #0x8000
    bl i2c_write_reg16

    movs r0, #0x80
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    str r0, [r5, #0x60]          /* 0x399F */

    movs r0, #0x80
    movs r1, #0x05
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    str r0, [r5, #0x64]          /* 0x0000 */

    /* Reconfigure to BRNG=0 (16V), PG=0 (±40mV) => 0x019F; Cal = 4096 (0x1000) */
    movs r0, #0x80
    movs r1, #0x00
    movw r2, #0x019F
    bl i2c_write_reg16
    movs r0, #0x80
    movs r1, #0x05
    movw r2, #0x1000
    bl i2c_write_reg16

    movs r0, #0x80
    movs r1, #0x00
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    str r0, [r5, #0x68]          /* 0x019F */

    movs r0, #0x80
    movs r1, #0x05
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    str r0, [r5, #0x6C]          /* 0x1000 */

    /* Read saturated Shunt (-40mV => -4000) and saturated Bus (16V => 16000 mV) */
    movs r0, #0x80
    movs r1, #0x01
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    sxth r0, r0
    str r0, [r5, #0x70]          /* -4000 */

    movs r0, #0x80
    movs r1, #0x02
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    lsrs r0, r0, #3
    lsls r0, r0, #2              /* * 4 mV/LSB */
    str r0, [r5, #0x74]          /* 16000 mV */

    /* Reconfigure to BRNG=1 (32V), PG=3 (±320mV) => 0x399F */
    movs r0, #0x80
    movs r1, #0x00
    movw r2, #0x399F
    bl i2c_write_reg16

    /* 1-byte high-only read of Bus reg 0x02, then full 2-byte read */
    movs r0, #0x80
    movs r1, #0x02
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read1
    str r0, [r5, #0x78]          /* 0xBB */

    movs r0, #0x81
    bl i2c_read16_be
    lsrs r0, r0, #3
    lsls r0, r0, #2
    str r0, [r5, #0x7C]          /* 24000 mV */

    movs r0, #0x80
    movs r1, #0x04               /* Current reg (0.1 mA/LSB at Cal=4096) */
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    sxth r0, r0
    str r0, [r5, #0x80]          /* -8000 (deci-mA = -800.0 mA) */

    movs r0, #0x80
    movs r1, #0x03               /* Power reg (2 mW/LSB at Cal=4096) */
    bl i2c_set_reg
    movs r0, #0x81
    bl i2c_read16_be
    lsls r0, r0, #1
    str r0, [r5, #0x84]          /* 19200 mW */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 6: ADXL345 init, config readback, FIFO empty check
 * -------------------------------------------------------------------------- */
do_cmd6:
    movs r0, #0xA6
    movs r1, #0x2D               /* POWER_CTL = 0 (Standby) */
    movs r2, #0x00
    bl i2c_write_reg8

    movs r0, #0xA6
    movs r1, #0x38               /* FIFO_CTL = 0 (Bypass -> clear FIFO) */
    movs r2, #0x00
    bl i2c_write_reg8

    movs r0, #0xA6
    movs r1, #0x31               /* DATA_FORMAT = 0x08 (FULL_RES, ±2g) */
    movs r2, #0x08
    bl i2c_write_reg8

    movs r0, #0xA6
    movs r1, #0x38               /* FIFO_CTL = 0x44 (FIFO mode=1, watermark=4) */
    movs r2, #0x44
    bl i2c_write_reg8

    movs r0, #0xA6
    movs r1, #0x2E               /* INT_ENABLE = 0x83 (DATA_READY|Watermark|Overrun) */
    movs r2, #0x83
    bl i2c_write_reg8

    /* Readback DATA_FORMAT, FIFO_CTL, FIFO_STATUS (empty=0) */
    movs r0, #0xA6
    movs r1, #0x31
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0x88]          /* 0x08 */

    movs r0, #0xA6
    movs r1, #0x38
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0x8C]          /* 0x44 */

    movs r0, #0xA6
    movs r1, #0x39
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0x90]          /* 0x00 (empty) */

    /* Enable Measure mode */
    movs r0, #0xA6
    movs r1, #0x2D
    movs r2, #0x08
    bl i2c_write_reg8
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 7: ADXL345 FIFO full (32), Overrun, INT1 ready IRQ, ±2g saturation, 6B & 2B read
 * -------------------------------------------------------------------------- */
do_cmd7:
    movs r0, #0xA6
    movs r1, #0x39
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0x94]          /* 32 (FIFO full) */

    ldr r0, =GPIOB_IDR
    ldr r1, [r0]
    ubfx r1, r1, #5, #1          /* PB5 = ADXL345 INT1 */
    str r1, [r5, #0x98]          /* expect 1 */

    movs r0, #0xA6
    movs r1, #0x30               /* INT_SOURCE */
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0x9C]          /* 0x83 (DATA_READY|Watermark|Overrun) */

    movs r0, #0xA6
    movs r1, #0x30
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0xA0]          /* 0x82 (Overrun cleared) */

    /* 6-byte little-endian burst (0x32..0x37) */
    movs r0, #0xA6
    movs r1, #0x32
    bl i2c_set_reg
    movs r0, #0xA7
    ldr r1, =SCRATCH_BUF
    movs r2, #6
    bl i2c_burst

    ldr r6, =SCRATCH_BUF
    ldrsh r0, [r6, #0]           /* X raw (little-endian signed 16-bit) */
    movw r1, #1000
    muls r0, r0, r1
    movw r1, #256
    sdiv r0, r0, r1
    str r0, [r5, #0xA4]          /* ax_mg (~1996) */

    ldrsh r0, [r6, #2]           /* Y raw */
    movw r1, #1000
    muls r0, r0, r1
    movw r1, #256
    sdiv r0, r0, r1
    str r0, [r5, #0xA8]          /* ay_mg (-2000) */

    ldrsh r0, [r6, #4]           /* Z raw */
    movw r1, #1000
    muls r0, r0, r1
    movw r1, #256
    sdiv r0, r0, r1
    str r0, [r5, #0xAC]          /* az_mg (1000) */

    /* 2-byte partial read (X only, pops 1 more FIFO entry) */
    movs r0, #0xA6
    movs r1, #0x32
    bl i2c_set_reg
    movs r0, #0xA7
    ldr r1, =SCRATCH_BUF
    movs r2, #2
    bl i2c_burst
    ldr r6, =SCRATCH_BUF
    ldrsh r0, [r6, #0]
    str r0, [r5, #0xB4]          /* partial_x_raw = 511 */

    movs r0, #0xA6
    movs r1, #0x39
    bl i2c_set_reg
    movs r0, #0xA7
    bl i2c_read1
    str r0, [r5, #0xB0]          /* fifo_entries = 30 */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 8: MPU6050 soft-reset (PWR_MGMT_1=0x80), SLEEP readback, wake & reconfigure
 * -------------------------------------------------------------------------- */
do_cmd8:
    movs r0, #0xD0
    movs r1, #0x6B               /* PWR_MGMT_1 = 0x80 (DEVICE_RESET) */
    movs r2, #0x80
    bl i2c_write_reg8

    movs r0, #0xD0
    movs r1, #0x6B
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    str r0, [r5, #0xB8]          /* 0x40 (SLEEP) */

    movs r0, #0xD0
    movs r1, #0x1C
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    str r0, [r5, #0xBC]          /* 0x00 */

    movs r0, #0xD0
    movs r1, #0x38
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    str r0, [r5, #0xC0]          /* 0x00 */

    ldr r0, =GPIOB_IDR
    ldr r1, [r0]
    ubfx r1, r1, #4, #1          /* PB4 = MPU6050 INT */
    str r1, [r5, #0xC4]          /* 0 */

    /* Wake & reconfigure: PWR=0x00, ACCEL=±4g (0x08), GYRO=±500dps (0x08), INT_EN=0x41 */
    movs r0, #0xD0
    movs r1, #0x6B
    movs r2, #0x00
    bl i2c_write_reg8
    movs r0, #0xD0
    movs r1, #0x1C
    movs r2, #0x08
    bl i2c_write_reg8
    movs r0, #0xD0
    movs r1, #0x1B
    movs r2, #0x08
    bl i2c_write_reg8
    movs r0, #0xD0
    movs r1, #0x38
    movs r2, #0x41
    bl i2c_write_reg8

    /* Pack readbacks into [0xC8]: (pwr<<24)|(accel<<16)|(gyro<<8)|ie */
    movs r0, #0xD0
    movs r1, #0x6B
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    lsls r6, r0, #24

    movs r0, #0xD0
    movs r1, #0x1C
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    orr r6, r6, r0, lsl #16

    movs r0, #0xD0
    movs r1, #0x1B
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    orr r6, r6, r0, lsl #8

    movs r0, #0xD0
    movs r1, #0x38
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    orr r6, r6, r0
    str r6, [r5, #0xC8]          /* 0x00080841 */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 9: MPU6050 ready interrupt, INT_STATUS read-clear, 14B burst + 6B partial burst
 * -------------------------------------------------------------------------- */
do_cmd9:
    ldr r0, =GPIOB_IDR
    ldr r1, [r0]
    ubfx r1, r1, #4, #1
    str r1, [r5, #0xCC]          /* PB4 before clear: expect 1 */

    movs r0, #0xD0
    movs r1, #0x3A               /* INT_STATUS */
    bl i2c_set_reg
    movs r0, #0xD1
    bl i2c_read1
    str r0, [r5, #0xD0]          /* bit0 DATA_RDY_INT set */

    ldr r0, =GPIOB_IDR
    ldr r1, [r0]
    ubfx r1, r1, #4, #1
    str r1, [r5, #0xD4]          /* PB4 after clear: expect 0 */

    /* 14-byte big-endian burst (0x3B..0x48) */
    movs r0, #0xD0
    movs r1, #0x3B
    bl i2c_set_reg
    movs r0, #0xD1
    ldr r1, =SCRATCH_BUF
    movs r2, #14
    bl i2c_burst

    ldr r6, =SCRATCH_BUF
    /* AX (offset 0,1) big-endian -> mg at ±4g (8192 LSB/g) */
    ldrb r0, [r6, #0]
    ldrb r1, [r6, #1]
    orr r0, r1, r0, lsl #8
    sxth r0, r0
    movw r1, #1000
    muls r0, r0, r1
    movw r1, #8192
    sdiv r0, r0, r1
    str r0, [r5, #0xD8]          /* mpu_ax_mg */

    /* AZ (offset 4,5) big-endian -> mg */
    ldrb r0, [r6, #4]
    ldrb r1, [r6, #5]
    orr r0, r1, r0, lsl #8
    sxth r0, r0
    movw r1, #1000
    muls r0, r0, r1
    movw r1, #8192
    sdiv r0, r0, r1
    str r0, [r5, #0xDC]          /* mpu_az_mg */

    /* TEMP (offset 6,7) big-endian -> deciC = (raw * 10) / 340 + 365 */
    ldrb r0, [r6, #6]
    ldrb r1, [r6, #7]
    orr r0, r1, r0, lsl #8
    sxth r0, r0
    movs r1, #10
    muls r0, r0, r1
    movw r1, #340
    sdiv r0, r0, r1
    movw r1, #365
    adds r0, r0, r1
    str r0, [r5, #0xE0]          /* mpu_temp_deciC */

    /* GX (offset 8,9) big-endian -> deciDPS at ±500dps (65.5 LSB/dps => *100/655) */
    ldrb r0, [r6, #8]
    ldrb r1, [r6, #9]
    orr r0, r1, r0, lsl #8
    sxth r0, r0
    movs r1, #100
    muls r0, r0, r1
    movw r1, #655
    sdiv r0, r0, r1
    str r0, [r5, #0xE4]          /* mpu_gx_deciDPS */

    /* GY (offset 10,11) big-endian -> deciDPS */
    ldrb r0, [r6, #10]
    ldrb r1, [r6, #11]
    orr r0, r1, r0, lsl #8
    sxth r0, r0
    movs r1, #100
    muls r0, r0, r1
    movw r1, #655
    sdiv r0, r0, r1
    str r0, [r5, #0xE8]          /* mpu_gy_deciDPS */

    /* 6-byte accel-only partial burst (0x3B..0x40) */
    movs r0, #0xD0
    movs r1, #0x3B
    bl i2c_set_reg
    movs r0, #0xD1
    ldr r1, =SCRATCH_BUF
    movs r2, #6
    bl i2c_burst
    ldr r6, =SCRATCH_BUF
    ldrb r0, [r6, #4]
    ldrb r1, [r6, #5]
    orr r0, r1, r0, lsl #8
    sxth r0, r0
    movw r1, #1000
    muls r0, r0, r1
    movw r1, #8192
    sdiv r0, r0, r1
    str r0, [r5, #0xEC]          /* mpu_partial_az_mg */
    b cmd_ack

/* --------------------------------------------------------------------------
 * Cmd 10: ADC1 single conversions for INA180 (PA4/IN4) & VoltageDivider (PA1/IN1)
 * -------------------------------------------------------------------------- */
do_cmd10:
    movs r0, #4                  /* ADC1_IN4 = PA4 (INA180) */
    bl adc1_read
    str r0, [r5, #0xF0]          /* ina180_raw */
    /* current_mA = (raw * 1650 + 2047) / 4095 for Gain=20, Rshunt=100 mOhm, Vref=3300 mV */
    movw r1, #1650
    muls r0, r0, r1
    movw r1, #2047
    adds r0, r0, r1
    movw r1, #4095
    udiv r0, r0, r1
    str r0, [r5, #0xF4]          /* ina180_current_mA */

    movs r0, #1                  /* ADC1_IN1 = PA1 (VoltageDivider) */
    bl adc1_read
    str r0, [r5, #0xF8]          /* vdiv_raw */
    /* input_mV = (raw * 16500 + 2047) / 4095 for R1=30k, R2=7.5k, Vref=3300 mV */
    movw r1, #16500
    muls r0, r0, r1
    movw r1, #2047
    adds r0, r0, r1
    movw r1, #4095
    udiv r0, r0, r1
    str r0, [r5, #0xFC]          /* vdiv_input_mV */

cmd_ack:
    movs r0, #0
    str r0, [r5, #0x00]
    ldr r1, [r5, #0x08]
    adds r1, r1, #1
    str r1, [r5, #0x08]
    b main_loop

/* ==========================================================================
 * Helper routines (r4 = I2C2_BASE)
 * ========================================================================== */
i2c_set_reg:
    movw r3, #0x0101
    str r3, [r4, #0]
    str r0, [r4, #16]
    ldr r3, [r4, #20]
    ldr r3, [r4, #24]
    str r1, [r4, #16]
    movw r3, #0x0201
    str r3, [r4, #0]
    bx lr

i2c_write_reg8:
    movw r3, #0x0101
    str r3, [r4, #0]
    str r0, [r4, #16]
    ldr r3, [r4, #20]
    ldr r3, [r4, #24]
    str r1, [r4, #16]
    str r2, [r4, #16]
    movw r3, #0x0201
    str r3, [r4, #0]
    bx lr

i2c_write_reg16:
    movw r3, #0x0101
    str r3, [r4, #0]
    str r0, [r4, #16]
    ldr r3, [r4, #20]
    ldr r3, [r4, #24]
    str r1, [r4, #16]
    lsrs r3, r2, #8
    str r3, [r4, #16]
    and r3, r2, #0xFF
    str r3, [r4, #16]
    movw r3, #0x0201
    str r3, [r4, #0]
    bx lr

i2c_read1:
    movw r3, #0x0501
    str r3, [r4, #0]
    str r0, [r4, #16]
    ldr r3, [r4, #20]
    ldr r3, [r4, #24]
    ldr r0, [r4, #16]
    and r0, r0, #0xFF
    movw r3, #0x0201
    str r3, [r4, #0]
    bx lr

i2c_read16_be:
    movw r3, #0x0501
    str r3, [r4, #0]
    str r0, [r4, #16]
    ldr r3, [r4, #20]
    ldr r3, [r4, #24]
    ldr r1, [r4, #16]
    ldr r2, [r4, #16]
    movw r3, #0x0201
    str r3, [r4, #0]
    and r1, r1, #0xFF
    and r2, r2, #0xFF
    orr r0, r2, r1, lsl #8
    bx lr

/* r0 = addr_r, r1 = dst, r2 = length */
i2c_burst:
    movw r3, #0x0501
    str r3, [r4, #0]
    str r0, [r4, #16]
    ldr r3, [r4, #20]
    ldr r3, [r4, #24]
burst_next:
    ldr r3, [r4, #16]
    strb r3, [r1], #1
    subs r2, r2, #1
    bne burst_next
    movw r3, #0x0201
    str r3, [r4, #0]
    bx lr

/* r0 = ADC1 channel -> returns 12-bit result in r0 */
adc1_read:
    /* 切换采样通道后做一次预转换，丢弃上一通道留在流水线中的数据。 */
    push {r0, lr}
    bl adc1_convert
    pop {r0, lr}
adc1_convert:
    ldr r1, =ADC1_SQR3
    str r0, [r1]
    ldr r1, =ADC1_CR2
    ldr r2, =0x40000401          /* SWSTART | EOCS | ADON */
    str r2, [r1]
    ldr r1, =ADC1_SR
adc_wait:
    ldr r2, [r1]
    tst r2, #2                   /* EOC */
    beq adc_wait
    ldr r1, =ADC1_DR
    ldr r0, [r1]
    bx lr

    .ltorg
