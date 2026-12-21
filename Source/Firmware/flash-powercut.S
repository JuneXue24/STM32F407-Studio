// STM32F407 SPI1 NOR Flash (W25Qxx) Power-Cut & WAL Recovery Firmware Fixture (v0.34.1)
//
// SRAM Mailbox & Telemetry Layout (0x2000_0000):
//   +0x00 : magic (0x5057_5243 "PWRC")
//   +0x04 : stage_status (1=boot_scan_done, 2=committed_written, 3=cross_page_busy, 4=erase_busy)
//   +0x08 : cmd_mailbox (host writes: 1=commit rec1+rec2+seed_sec1, 2=cross_page rec3 in-flight, 3=sector1 erase in-flight)
//   +0x0C : boot_committed_count (records with valid WAL1 magic + commit marker 0xC001C0DE)
//   +0x10 : boot_incomplete_count (non-0xFF slots missing valid commit marker)
//   +0x14 : last_sr1 (NOR SR1 byte captured immediately after issuing busy op)
//   +0x18 : sector1_head_word (first 4 bytes read from 0x001000 on boot)
//   +0x1C : done_seq (monotonic counter incremented on each completed/issued command)
//   +0x40..+0x7F : 64-byte scratch read buffer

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

.macro select_nor
    write32 0x40020418, 0x40000000
.endm

.macro release_nor
    write32 0x40020418, 0x4000
.endm

.macro enable_write
    select_nor
    send_spi 6
    release_nor
.endm

.macro poll_ready
    select_nor
    send_spi 5
1:
    movw r3, #4000
2:
    subs r3, #1
    bne 2b
    send_spi 0
    tst r1, #1
    bne 1b
    release_nor
.endm

reset:
    // Enable GPIOA..E and SPI1 clocks, configure PB14 as output (CS), SPI1 Master
    write32 0x40023830, 0x1F
    write32 0x40023844, 0x1800
    write32 0x40020400, 0x51000000
    release_nor

    ldr r5, =0x20000000
    ldr r4, =0x40013000
    movw r1, #0x344
    str r1, [r4]

    // Initialize telemetry block
    ldr r0, =0x50575243
    str r0, [r5, #0]
    movs r0, #0
    str r0, [r5, #4]
    str r0, [r5, #8]
    str r0, [r5, #12]
    str r0, [r5, #16]
    str r0, [r5, #20]
    str r0, [r5, #24]
    str r0, [r5, #28]

    // Boot-time recovery scan across the 3 WAL slots:
    //   Slot 1: 0x000000 (32 B)
    //   Slot 2: 0x000100 (32 B)
    //   Slot 3: 0x0001F0 (48 B, cross-page: 16 B on page 1 + 32 B on page 2)
    movs r8, #0             // committed_count
    movs r9, #0             // incomplete_count

    movs r6, #0x000000
    movs r7, #32
    bl scan_wal_slot

    movw r6, #0x0100
    movs r7, #32
    bl scan_wal_slot

    movw r6, #0x01F0
    movs r7, #48
    bl scan_wal_slot

    str r8, [r5, #12]
    str r9, [r5, #16]

    // Read first 4 bytes of Sector 1 (0x001000) into telemetry +0x18
    movw r6, #0x1000
    movs r7, #4
    bl read_nor_to_scratch
    ldr r0, [r5, #0x40]
    str r0, [r5, #24]

    // Boot scan complete
    movs r0, #1
    str r0, [r5, #4]

mailbox_loop:
    ldr r0, [r5, #8]
    cmp r0, #0
    beq mailbox_loop

    // Clear mailbox before dispatch
    movs r1, #0
    str r1, [r5, #8]

    cmp r0, #1
    beq cmd_write_committed
    cmp r0, #2
    beq cmd_cross_page_inflight
    cmp r0, #3
    beq cmd_erase_inflight
    b mailbox_loop

// Command 1: Program committed WAL Record #1 (0x000000, 32 B), Record #2 (0x000100, 32 B),
// and seed Sector 1 (0x001000, 16 B) with non-0xFF pattern, polling READY after each.
cmd_write_committed:
    adr.w r10, wal_rec1
    movs r6, #0x000000
    movs r7, #32
    bl program_page_nowait
    poll_ready

    adr.w r10, wal_rec2
    movw r6, #0x0100
    movs r7, #32
    bl program_page_nowait
    poll_ready

    adr.w r10, sec1_seed
    movw r6, #0x1000
    movs r7, #16
    bl program_page_nowait
    poll_ready

    // Seed tail of sector 1 (0x001F00, 16 B) so partial erase (first 50% -> 0xFF) vs tail preserved is observable
    adr.w r10, sec1_seed
    movw r6, #0x1F00
    movs r7, #16
    bl program_page_nowait
    poll_ready

    movs r0, #2
    str r0, [r5, #4]
    ldr r0, [r5, #28]
    adds r0, #1
    str r0, [r5, #28]
    b mailbox_loop

// Command 2: Start cross-page WAL Record #3 at 0x0001F0 (16 B on page 1, 32 B on page 2).
// Wait for page 1 to commit, then issue page 2 program and LEAVE NOR BUSY (no poll_ready)
// so host power-cut controller can cut power mid-write on page 2.
cmd_cross_page_inflight:
    adr.w r10, wal_rec3
    movw r6, #0x01F0
    movs r7, #16
    bl program_page_nowait
    poll_ready

    adr.w r10, wal_rec3
    adds r10, #16
    movw r6, #0x0200
    movs r7, #32
    bl program_page_nowait

    // Read SR1 once to record WIP=1 in telemetry +0x14
    select_nor
    send_spi 5
    send_spi 0
    str r1, [r5, #20]
    release_nor

    movs r0, #3
    str r0, [r5, #4]
    ldr r0, [r5, #28]
    adds r0, #1
    str r0, [r5, #28]
    b mailbox_loop

// Command 3: Start 4 KiB Sector Erase (0x20) at 0x001000 and LEAVE NOR BUSY (no poll_ready)
// so host power-cut controller can cut power mid-erase.
cmd_erase_inflight:
    enable_write
    select_nor
    send_spi 0x20
    send_spi 0x00
    send_spi 0x10
    send_spi 0x00
    release_nor

    // Read SR1 once to record WIP=1 in telemetry +0x14
    select_nor
    send_spi 5
    send_spi 0
    str r1, [r5, #20]
    release_nor

    movs r0, #4
    str r0, [r5, #4]
    ldr r0, [r5, #28]
    adds r0, #1
    str r0, [r5, #28]
    b mailbox_loop

// Subroutine: read_nor_to_scratch(r6 = 24-bit addr, r7 = len <= 64) -> writes to [r5 + 0x40]
read_nor_to_scratch:
    push {r0, r1, r2, r3, lr}
    select_nor
    send_spi 3
    lsrs r1, r6, #16
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    ubfx r1, r6, #8, #8
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    uxtb r1, r6
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    add r2, r5, #0x40
    movs r3, #0
read_scratch_loop:
    send_spi 0
    strb r1, [r2, r3]
    adds r3, #1
    cmp r3, r7
    blt read_scratch_loop
    release_nor
    pop {r0, r1, r2, r3, pc}

// Subroutine: scan_wal_slot(r6 = addr, r7 = slotLen) -> updates r8 (committed) or r9 (incomplete)
scan_wal_slot:
    push {r0, r1, r2, r3, lr}
    bl read_nor_to_scratch
    add r2, r5, #0x40
    movs r3, #0
    movs r0, #0             // nonFF counter
scan_ff_loop:
    ldrb r1, [r2, r3]
    cmp r1, #0xFF
    it ne
    addne r0, #1
    adds r3, #1
    cmp r3, r7
    blt scan_ff_loop
    cmp r0, #0
    beq scan_done           // all 0xFF -> erased slot

    // Check magic at [0..3] == 0x57414C31 and commitMarker at [slotLen-4..slotLen-1] == 0xC001C0DE
    ldr r0, [r2, #0]
    ldr r1, =0x57414C31
    cmp r0, r1
    bne scan_incomplete
    subs r3, r7, #4
    ldr r0, [r2, r3]
    ldr r1, =0xC001C0DE
    cmp r0, r1
    bne scan_incomplete
    adds r8, #1
    b scan_done
scan_incomplete:
    adds r9, #1
scan_done:
    pop {r0, r1, r2, r3, pc}

// Subroutine: program_page_nowait(r10 = srcPtr, r6 = 24-bit addr, r7 = len <= 256)
program_page_nowait:
    push {r0, r1, r2, r3, lr}
    enable_write
    select_nor
    send_spi 2
    lsrs r1, r6, #16
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    ubfx r1, r6, #8, #8
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    uxtb r1, r6
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    movs r3, #0
prog_loop:
    ldrb r1, [r10, r3]
    str r1, [r4, #12]
    ldr r1, [r4, #12]
    adds r3, #1
    cmp r3, r7
    blt prog_loop
    release_nor
    pop {r0, r1, r2, r3, pc}

idle:
    b idle

.balign 4
.ltorg

.balign 4
wal_rec1:
    .byte 0x31, 0x4C, 0x41, 0x57, 0x01, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x00, 0x8C, 0xE8, 0x7E, 0x3B
    .byte 0x52, 0x45, 0x43, 0x31, 0x2D, 0x43, 0x4F, 0x4D, 0x4D, 0x49, 0x54, 0x21, 0xDE, 0xC0, 0x01, 0xC0

.balign 4
wal_rec2:
    .byte 0x31, 0x4C, 0x41, 0x57, 0x02, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x00, 0x83, 0x99, 0x5A, 0xAD
    .byte 0x52, 0x45, 0x43, 0x32, 0x2D, 0x43, 0x4F, 0x4D, 0x4D, 0x49, 0x54, 0x21, 0xDE, 0xC0, 0x01, 0xC0

.balign 4
wal_rec3:
    .byte 0x31, 0x4C, 0x41, 0x57, 0x03, 0x00, 0x00, 0x00, 0x1C, 0x00, 0x00, 0x00, 0xDF, 0x2D, 0x1E, 0x89
    .byte 0x52, 0x45, 0x43, 0x33, 0x2D, 0x43, 0x52, 0x4F, 0x53, 0x53, 0x50, 0x41, 0x47, 0x45, 0x2D, 0x55
    .byte 0x4E, 0x43, 0x4F, 0x4D, 0x4D, 0x49, 0x54, 0x54, 0x45, 0x44, 0x21, 0x21, 0xDE, 0xC0, 0x01, 0xC0

.balign 4
sec1_seed:
    .byte 0x44, 0x33, 0x22, 0x11, 0xAA, 0x55, 0xAA, 0x55, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0
