.syntax unified
.cpu cortex-m4
.thumb

// STM32F407 bxCAN CAN1 -> CAN2 virtual bus demo firmware (zero relocations).
// 1. Initializes CAN1 (0x40006400) and CAN2 (0x40006800) into normal mode (500 kbps @ 42 MHz).
// 2. Configures CAN1 filter bank 0 (CAN1 FIFO0 accept all) and bank 14 (CAN2 FIFO0 accept all).
// 3. Transmits standard frame ID=0x123, DLC=4, Data=DE AD BE EF from CAN1 Mailbox 0.
// 4. Waits for CAN2 RX FIFO0 to receive the frame, stores RIR/RDTR/RDLR/count at SRAM 0x20000000..0x2000000C,
//    releases CAN2 FIFO0, then idles cleanly.

.section .text
.align 2
vectors:
.word 0x20020000                                   // MSP
.word (0x08000000 + (reset_handler - vectors)) | 1 // Reset_Handler (Thumb, zero relocation)

.thumb_func
reset_handler:
    ldr r4, =0x40006400    // CAN1 base
    ldr r5, =0x40006800    // CAN2 base
    ldr r6, =0x20000000    // SRAM result buffer

    // Enter INIT mode on CAN1 and CAN2 (MCR = INRQ=1, SLEEP=0)
    movs r0, #1
    str r0, [r4, #0x00]
    str r0, [r5, #0x00]

    // Configure BTR for 500 kbps (BRP=5 -> /6, TS1=11 -> 12 tq, TS2=0 -> 1 tq => 42M / (6 * 14) = 500k)
    ldr r0, =0x000B0005
    str r0, [r4, #0x1C]
    str r0, [r5, #0x1C]

    // Configure shared filter banks on CAN1:
    // FMR: CAN2SB = 14 (0x0E << 8), FINIT = 1
    ldr r0, =0x00000E01
    str r0, [r4, #0x200]
    // FS1R: bank 0 & bank 14 in 32-bit scale
    ldr r0, =0x00004001
    str r0, [r4, #0x20C]
    // FM1R = 0 (mask mode), FFA1R = 0 (FIFO 0)
    movs r0, #0
    str r0, [r4, #0x204]
    str r0, [r4, #0x214]
    // Bank 0 (0x240/0x244) & Bank 14 (0x2B0/0x2B4): ID=0, Mask=0 (accept all)
    str r0, [r4, #0x240]
    str r0, [r4, #0x244]
    str r0, [r4, #0x2B0]
    str r0, [r4, #0x2B4]
    // FA1R: activate bank 0 and bank 14
    ldr r0, =0x00004001
    str r0, [r4, #0x21C]
    // Leave filter init (FINIT = 0, CAN2SB = 14)
    ldr r0, =0x00000E00
    str r0, [r4, #0x200]

    // Leave INIT mode on CAN1 and CAN2 (MCR = 0 -> NORMAL mode)
    movs r0, #0
    str r0, [r4, #0x00]
    str r0, [r5, #0x00]

    // Transmit from CAN1 Mailbox 0: STD ID = 0x123 (0x123 << 21 = 0x24600000), DLC = 4, Data = DE AD BE EF
    movs r0, #4
    str r0, [r4, #0x184]       // TDTR0
    ldr r0, =0xEFBEADDE
    str r0, [r4, #0x188]       // TDLR0 (little-endian: DE AD BE EF)
    movs r0, #0
    str r0, [r4, #0x18C]       // TDHR0
    ldr r0, =0x24600001        // STID=0x123 | TXRQ=1
    str r0, [r4, #0x180]       // TIR0

wait_can2_rx:
    ldr r0, [r5, #0x0C]        // CAN2 RF0R
    ands r0, r0, #3
    beq wait_can2_rx

    // Read CAN2 RX FIFO0 into SRAM 0x20000000..0x2000000C
    ldr r1, [r5, #0x1B0]       // RIR0
    ldr r2, [r5, #0x1B4]       // RDTR0
    ldr r3, [r5, #0x1B8]       // RDLR0
    str r1, [r6, #0x00]
    str r2, [r6, #0x04]
    str r3, [r6, #0x08]
    str r0, [r6, #0x0C]        // FMP0 count

    // Release CAN2 RX FIFO0 (RFOM0 = bit 5)
    movs r0, #0x20
    str r0, [r5, #0x0C]

idle:
    wfi
    b idle

.ltorg
