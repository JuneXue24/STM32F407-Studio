    .syntax unified
    .cpu cortex-m4
    .thumb

    // STM32F407VET6 Native Ethernet MAC + PHY (MDIO) + DMA Descriptor Ring + NVIC IRQ 61
    // v0.35.0 Real Firmware Fixture (Zero Relocations, Standalone ELF)
    //
    // SRAM Telemetry & Mailbox (base = 0x20000000):
    //   +0x00 magic              = 0x45544835 ("ETH5")
    //   +0x04 stage              = 1..7
    //   +0x08 cmd_mailbox        = host writes 1..6; firmware clears to 0 when done
    //   +0x0C done_seq           = monotonic completion counter
    //   +0x10 phy_id1            = MDIO(0, 2) = 0x0007 (LAN8720A)
    //   +0x14 phy_id2            = MDIO(0, 3) = 0xC0F1
    //   +0x18 phy_bmsr_boot      = MDIO(0, 1)
    //   +0x1C phy_scsr_boot      = MDIO(0, 0x1F)
    //   +0x20 phy_miss_id        = MDIO(5, 2) = 0xFFFF
    //   +0x24 irq_total          = ETH_IRQHandler entries (IRQ 61)
    //   +0x28 irq_tx_count       = DMASR.TS events observed in ISR
    //   +0x2C irq_rx_count       = DMASR.RS events observed in ISR
    //   +0x30 irq_rbu_count      = DMASR.RBUS events observed in ISR
    //   +0x34 tx_sent_count      = total TX descriptors submitted
    //   +0x38 rx_consumed_count  = total RX descriptors consumed by firmware
    //   +0x3C rx_arp_replies     = verified ARP Reply frames (oper=2, SPA=192.168.1.20)
    //   +0x40 rx_icmp_replies    = verified ICMP Echo Reply frames (type=0)
    //   +0x44 last_rx_len        = RDES0.FL of most recent consumed RX frame
    //   +0x48 last_rx_ethertype  = EtherType of most recent consumed RX frame
    //   +0x4C last_rx_icmp_seq   = ICMP sequence of most recent Echo Reply
    //   +0x50 link_down_bmsr     = BMSR read during cmd 5 (link down)
    //   +0x54 link_down_tdes0    = TDES0 status word after TX during link down (ES|NC)
    //   +0x58 reconn_bmsr_1      = 1st BMSR read after link up (latched-low -> bit2=0)
    //   +0x5C reconn_bmsr_2      = 2nd BMSR read after link up (live -> bit2=1)
    //   +0x60 reconn_tdes0       = TDES0 status word after TX when reconnected (ES=0, NC=0)
    //   +0x64 tx_idx             = software TX ring cursor (0..3)
    //   +0x68 rx_idx             = software RX ring cursor (0..3)
    //   +0x6C rx_exhaust_held    = 1 while all 4 RX descriptors held with OWN=0
    //
    // Descriptor Rings & Buffers:
    //   TX Ring (4 x 16 B): 0x20000400..0x2000043F (slot 3 sets TER bit 21)
    //   RX Ring (4 x 16 B): 0x20000440..0x2000047F (slot 3 sets RER bit 15)
    //   TX Buffers (4 x 128 B): 0x20000800..0x200009FF
    //   RX Buffers (4 x 128 B): 0x20000A00..0x20000BFF

    .equ SRAM_BASE,    0x20000000
    .equ TX_RING,      0x20000400
    .equ RX_RING,      0x20000440
    .equ TX_BUFS,      0x20000800
    .equ RX_BUFS,      0x20000A00

    .equ ETH_BASE,     0x40028000
    .equ ETH_DMA_BASE, 0x40029000
    .equ ETH_MACCR,    0x0000
    .equ ETH_MACMIIAR, 0x0010
    .equ ETH_MACMIIDR, 0x0014
    .equ ETH_DMABMR,   0x0000
    .equ ETH_DMATPDR,  0x0004
    .equ ETH_DMARPDR,  0x0008
    .equ ETH_DMARDLAR, 0x000C
    .equ ETH_DMATDLAR, 0x0010
    .equ ETH_DMASR,    0x0014
    .equ ETH_DMAOMR,   0x0018
    .equ ETH_DMAIER,   0x001C
    .equ NVIC_ISER1,   0xE000E104

    .text
    .balign 4
    .global vectors
vectors:
    .word 0x20020000                                  // 0: Initial MSP
    .word 0x08000001 + Reset_Handler - vectors        // 1: Reset
    .rept 14
    .word 0x08000001 + Default_Handler - vectors      // 2..15: System exceptions
    .endr
    .rept 61
    .word 0x08000001 + Default_Handler - vectors      // 16..76: IRQ 0..60
    .endr
    .word 0x08000001 + ETH_IRQHandler - vectors       // 77: IRQ 61 (STM32F407 ETH global interrupt)
    .rept 20
    .word 0x08000001 + Default_Handler - vectors      // 78..97: IRQ 62..81
    .endr

    .thumb_func
Default_Handler:
    b Default_Handler

    .thumb_func
ETH_IRQHandler:
    push {r0-r4, lr}
    ldr r0, =ETH_DMA_BASE
    ldr r1, =SRAM_BASE
    ldr r2, [r0, #ETH_DMASR]
    // Increment irq_total (+0x24)
    ldr r3, [r1, #0x24]
    adds r3, r3, #1
    str r3, [r1, #0x24]
    // TS (bit 0) -> irq_tx_count (+0x28)
    tst r2, #0x01
    beq 1f
    ldr r3, [r1, #0x28]
    adds r3, r3, #1
    str r3, [r1, #0x28]
1:
    // RS (bit 6) -> irq_rx_count (+0x2C)
    tst r2, #0x40
    beq 2f
    ldr r3, [r1, #0x2C]
    adds r3, r3, #1
    str r3, [r1, #0x2C]
2:
    // RBUS (bit 7) -> irq_rbu_count (+0x30)
    tst r2, #0x80
    beq 3f
    ldr r3, [r1, #0x30]
    adds r3, r3, #1
    str r3, [r1, #0x30]
3:
    // Clear active status bits (W1C bits 0..16)
    ldr r4, =0x0001FFFF
    ands r2, r2, r4
    str r2, [r0, #ETH_DMASR]
    pop {r0-r4, pc}

    .thumb_func
Reset_Handler:
    // Clear SRAM telemetry block (0x20000000..0x2000007F)
    ldr r0, =SRAM_BASE
    movs r1, #0
    movs r2, #32
clear_loop:
    str r1, [r0], #4
    subs r2, r2, #1
    bne clear_loop

    ldr r4, =SRAM_BASE
    ldr r5, =ETH_BASE
    ldr r7, =ETH_DMA_BASE

    // 1. Software reset ETH DMA
    movs r0, #1
    str r0, [r7, #ETH_DMABMR]
wait_swr:
    ldr r0, [r7, #ETH_DMABMR]
    tst r0, #1
    bne wait_swr

    // 2. Read PHY registers via MDIO (LAN8720A at PA=0 + missing PA=5)
    movs r0, #0
    movs r1, #2
    bl mdio_read
    str r0, [r4, #0x10]             // phy_id1 = 0x0007

    movs r0, #0
    movs r1, #3
    bl mdio_read
    str r0, [r4, #0x14]             // phy_id2 = 0xC0F1

    movs r0, #0
    movs r1, #1
    bl mdio_read
    str r0, [r4, #0x18]             // phy_bmsr_boot

    movs r0, #0
    movs r1, #0x1F
    bl mdio_read
    str r0, [r4, #0x1C]             // phy_scsr_boot

    movs r0, #5
    movs r1, #2
    bl mdio_read
    str r0, [r4, #0x20]             // phy_miss_id = 0xFFFF

    // 3. Initialize 4-slot TX descriptor ring (0x20000400)
    ldr r0, =TX_RING
    ldr r1, =TX_BUFS
    movs r2, #0
init_tx_ring:
    movs r3, #0
    cmp r2, #3
    bne 1f
    ldr r3, =0x00200000             // TER (bit 21) on last slot
1:
    str r3, [r0, #0]                // TDES0 (OWN=0 initially)
    movs r3, #0
    str r3, [r0, #4]                // TDES1
    str r1, [r0, #8]                // TDES2 = buffer addr
    str r3, [r0, #12]               // TDES3 = 0
    adds r0, r0, #16
    adds r1, r1, #128
    adds r2, r2, #1
    cmp r2, #4
    blt init_tx_ring

    // 4. Initialize 4-slot RX descriptor ring (0x20000440) with OWN=1
    bl rearm_all_rx_descriptors

    // 5. Configure ETH DMA descriptor base registers, MACCR, DMAIER, DMAOMR
    ldr r0, =TX_RING
    str r0, [r7, #ETH_DMATDLAR]
    ldr r0, =RX_RING
    str r0, [r7, #ETH_DMARDLAR]

    // MACCR: FES (14) | DM (11) | TE (3) | RE (2) = 0x0000480C
    ldr r0, =0x0000480C
    str r0, [r5, #ETH_MACCR]

    // DMAIER: NISE(16) | AISE(15) | RBUIE(7) | RIE(6) | TIE(0) = 0x000180C1
    ldr r0, =0x000180C1
    str r0, [r7, #ETH_DMAIER]

    // Enable NVIC IRQ 61 (NVIC_ISER1 bit 29 = 0x20000000)
    ldr r0, =NVIC_ISER1
    ldr r1, =0x20000000
    str r1, [r0]

    // Start DMA TX (ST=bit 13) & RX (SR=bit 1) = 0x00002002
    ldr r0, =0x00002002
    str r0, [r7, #ETH_DMAOMR]

    // Publish boot magic & stage 1
    ldr r0, =0x45544835
    str r0, [r4, #0x00]
    movs r0, #1
    str r0, [r4, #0x04]

main_loop:
    // If not holding RX descriptors, poll & consume any completed RX descriptors
    ldr r0, [r4, #0x6C]
    cmp r0, #0
    bne check_cmd
    bl poll_rx_ring

check_cmd:
    ldr r0, [r4, #0x08]             // cmd_mailbox
    cmp r0, #0
    beq main_loop

    cmp r0, #1
    beq do_cmd_1_single_arp
    cmp r0, #2
    beq do_cmd_2_ring_wrap
    cmp r0, #3
    beq do_cmd_3_exhaust_rx
    cmp r0, #4
    beq do_cmd_4_recover_rx
    cmp r0, #5
    beq do_cmd_5_link_down_tx
    cmp r0, #6
    beq do_cmd_6_reconnect_tx

    // Unknown command: clear mailbox
    movs r0, #0
    str r0, [r4, #0x08]
    b main_loop

// CMD 1: Single ARP Request TX -> receive ARP Reply via VirtualSwitch + IRQ 61
do_cmd_1_single_arp:
    bl tx_arp_request
    bl poll_rx_ring
    movs r0, #2
    str r0, [r4, #0x04]
    b finish_cmd

// CMD 2: 6-frame ICMP Echo Request burst (seq=1..6) -> wraps 4-slot TX & RX rings
do_cmd_2_ring_wrap:
    movs r6, #1
burst_loop:
    mov r0, r6
    bl tx_icmp_ping
    bl poll_rx_ring
    adds r6, r6, #1
    cmp r6, #7
    blt burst_loop
    movs r0, #3
    str r0, [r4, #0x04]
    b finish_cmd

// CMD 3: Hold all 4 RX descriptors CPU-owned (OWN=0) to test RBUS exhaustion
do_cmd_3_exhaust_rx:
    movs r0, #1
    str r0, [r4, #0x6C]
    ldr r0, =RX_RING
    movs r1, #0
    movs r2, #0
clear_rx_own:
    str r1, [r0, #0]                // RDES0 = 0 (OWN=0)
    adds r0, r0, #16
    adds r2, r2, #1
    cmp r2, #4
    blt clear_rx_own
    movs r0, #4
    str r0, [r4, #0x04]
    b finish_cmd

// CMD 4: Re-arm all 4 RX descriptors (OWN=1) and kick DMARPDR to drain queued frames
do_cmd_4_recover_rx:
    bl rearm_all_rx_descriptors
    movs r0, #0
    str r0, [r4, #0x6C]
    movs r0, #1
    str r0, [r7, #ETH_DMARPDR]
    bl poll_rx_ring
    movs r0, #5
    str r0, [r4, #0x04]
    b finish_cmd

// CMD 5: Read BMSR while link down + attempt 1 TX frame (expect TDES0 ES|NC)
do_cmd_5_link_down_tx:
    movs r0, #0
    movs r1, #1
    bl mdio_read
    str r0, [r4, #0x50]             // link_down_bmsr
    movs r0, #88
    bl tx_icmp_ping
    // r0 returned from tx_icmp_ping = completed TDES0 status word
    str r0, [r4, #0x54]             // link_down_tdes0
    movs r0, #6
    str r0, [r4, #0x04]
    b finish_cmd

// CMD 6: Read BMSR twice after link up (latched-low -> live) + send ICMP Ping seq=99
do_cmd_6_reconnect_tx:
    movs r0, #0
    movs r1, #1
    bl mdio_read
    str r0, [r4, #0x58]             // reconn_bmsr_1 (latched-low -> bit2=0)
    movs r0, #0
    movs r1, #1
    bl mdio_read
    str r0, [r4, #0x5C]             // reconn_bmsr_2 (live -> bit2=1)
    movs r0, #99
    bl tx_icmp_ping
    str r0, [r4, #0x60]             // reconn_tdes0 (ES=0, NC=0)
    bl poll_rx_ring
    movs r0, #7
    str r0, [r4, #0x04]
    b finish_cmd

finish_cmd:
    movs r0, #0
    str r0, [r4, #0x08]
    ldr r0, [r4, #0x0C]
    adds r0, r0, #1
    str r0, [r4, #0x0C]
    b main_loop

// --------------------------------------------------------------------------
// mdio_read(r0=phyAddr, r1=reg) -> r0=16-bit register value
// --------------------------------------------------------------------------
    .thumb_func
mdio_read:
    lsls r0, r0, #11
    lsls r1, r1, #6
    orrs r0, r0, r1
    orrs r0, r0, #1                 // MB = 1, MW = 0 (read)
    str r0, [r5, #ETH_MACMIIAR]
1:
    ldr r2, [r5, #ETH_MACMIIAR]
    tst r2, #1
    bne 1b
    ldr r0, [r5, #ETH_MACMIIDR]
    uxth r0, r0
    bx lr

// --------------------------------------------------------------------------
// rearm_all_rx_descriptors(): sets all 4 RX descriptors OWN=1, RDES1=128 (RER on slot 3)
// --------------------------------------------------------------------------
    .thumb_func
rearm_all_rx_descriptors:
    push {r0-r3, lr}
    ldr r0, =RX_RING
    ldr r1, =RX_BUFS
    movs r2, #0
1:
    ldr r3, =0x80000000             // OWN = 1
    str r3, [r0, #0]
    movs r3, #128                   // RDES1 buffer capacity = 128 B
    cmp r2, #3
    bne 2f
    orr r3, r3, #0x8000             // RER (bit 15) on slot 3
2:
    str r3, [r0, #4]
    str r1, [r0, #8]                // RDES2 = rx buffer
    movs r3, #0
    str r3, [r0, #12]               // RDES3 = 0
    adds r0, r0, #16
    adds r1, r1, #128
    adds r2, r2, #1
    cmp r2, #4
    blt 1b
    pop {r0-r3, pc}

// --------------------------------------------------------------------------
// tx_arp_request() -> r0 = completed TDES0
// Sends 42-byte ARP Request from 192.168.1.101 (02:00:40:7E:01:01) to 192.168.1.20
// --------------------------------------------------------------------------
    .thumb_func
tx_arp_request:
    push {r1-r3, lr}
    ldr r1, [r4, #0x64]             // tx_idx
    ldr r2, =TX_BUFS
    lsls r3, r1, #7                 // * 128
    adds r2, r2, r3                 // r2 = tx buf ptr

    // Zero 44 bytes
    movs r0, #0
    movs r3, #0
1:
    str r0, [r2, r3]
    adds r3, r3, #4
    cmp r3, #44
    blt 1b

    // Dst MAC: FF:FF:FF:FF:FF:FF
    movs r0, #0xFF
    strb r0, [r2, #0]
    strb r0, [r2, #1]
    strb r0, [r2, #2]
    strb r0, [r2, #3]
    strb r0, [r2, #4]
    strb r0, [r2, #5]

    // Src MAC: 02:00:40:7E:01:01
    movs r0, #0x02; strb r0, [r2, #6]
    movs r0, #0x00; strb r0, [r2, #7]
    movs r0, #0x40; strb r0, [r2, #8]
    movs r0, #0x7E; strb r0, [r2, #9]
    movs r0, #0x01; strb r0, [r2, #10]
    movs r0, #0x01; strb r0, [r2, #11]

    // EtherType 0x0806 (ARP)
    movs r0, #0x08; strb r0, [r2, #12]
    movs r0, #0x06; strb r0, [r2, #13]

    // HTYPE=1, PTYPE=0x0800, HLEN=6, PLEN=4, OPER=1
    movs r0, #0x01; strb r0, [r2, #15]
    movs r0, #0x08; strb r0, [r2, #16]
    movs r0, #6;    strb r0, [r2, #18]
    movs r0, #4;    strb r0, [r2, #19]
    movs r0, #1;    strb r0, [r2, #21]

    // SHA: 02:00:40:7E:01:01
    movs r0, #0x02; strb r0, [r2, #22]
    movs r0, #0x00; strb r0, [r2, #23]
    movs r0, #0x40; strb r0, [r2, #24]
    movs r0, #0x7E; strb r0, [r2, #25]
    movs r0, #0x01; strb r0, [r2, #26]
    movs r0, #0x01; strb r0, [r2, #27]

    // SPA: 192.168.1.101
    movs r0, #192;  strb r0, [r2, #28]
    movs r0, #168;  strb r0, [r2, #29]
    movs r0, #1;    strb r0, [r2, #30]
    movs r0, #101;  strb r0, [r2, #31]

    // TPA: 192.168.1.20 (PLC-Node Port 2)
    movs r0, #192;  strb r0, [r2, #38]
    movs r0, #168;  strb r0, [r2, #39]
    movs r0, #1;    strb r0, [r2, #40]
    movs r0, #20;   strb r0, [r2, #41]

    movs r0, #42
    bl submit_tx_slot
    pop {r1-r3, pc}

// --------------------------------------------------------------------------
// tx_icmp_ping(r0=seq) -> r0 = completed TDES0
// Sends 42-byte IPv4/ICMP Echo Request to 192.168.1.20 (02:00:5E:00:00:20)
// --------------------------------------------------------------------------
    .thumb_func
tx_icmp_ping:
    push {r1-r3, r6, lr}
    mov r6, r0                      // save seq
    ldr r1, [r4, #0x64]             // tx_idx
    ldr r2, =TX_BUFS
    lsls r3, r1, #7
    adds r2, r2, r3

    // Zero 44 bytes
    movs r0, #0
    movs r3, #0
1:
    str r0, [r2, r3]
    adds r3, r3, #4
    cmp r3, #44
    blt 1b

    // Dst MAC: 02:00:5E:00:00:20 (PLC-Node)
    movs r0, #0x02; strb r0, [r2, #0]
    movs r0, #0x00; strb r0, [r2, #1]
    movs r0, #0x5E; strb r0, [r2, #2]
    movs r0, #0x00; strb r0, [r2, #3]
    movs r0, #0x00; strb r0, [r2, #4]
    movs r0, #0x20; strb r0, [r2, #5]

    // Src MAC: 02:00:40:7E:01:01
    movs r0, #0x02; strb r0, [r2, #6]
    movs r0, #0x00; strb r0, [r2, #7]
    movs r0, #0x40; strb r0, [r2, #8]
    movs r0, #0x7E; strb r0, [r2, #9]
    movs r0, #0x01; strb r0, [r2, #10]
    movs r0, #0x01; strb r0, [r2, #11]

    // EtherType 0x0800 (IPv4)
    movs r0, #0x08; strb r0, [r2, #12]
    movs r0, #0x00; strb r0, [r2, #13]

    // IPv4 Header (20 B at offset 14): totalLen=28, id=0x1234, flags=0x4000, TTL=64, proto=1
    movs r0, #0x45; strb r0, [r2, #14]
    movs r0, #28;   strb r0, [r2, #17]
    movs r0, #0x12; strb r0, [r2, #18]
    movs r0, #0x34; strb r0, [r2, #19]
    movs r0, #0x40; strb r0, [r2, #20]
    movs r0, #64;   strb r0, [r2, #22]
    movs r0, #1;    strb r0, [r2, #23]
    // IPv4 Header Checksum = 0xA4E3
    movs r0, #0xA4; strb r0, [r2, #24]
    movs r0, #0xE3; strb r0, [r2, #25]
    // Src IP: 192.168.1.101
    movs r0, #192;  strb r0, [r2, #26]
    movs r0, #168;  strb r0, [r2, #27]
    movs r0, #1;    strb r0, [r2, #28]
    movs r0, #101;  strb r0, [r2, #29]
    // Dst IP: 192.168.1.20
    movs r0, #192;  strb r0, [r2, #30]
    movs r0, #168;  strb r0, [r2, #31]
    movs r0, #1;    strb r0, [r2, #32]
    movs r0, #20;   strb r0, [r2, #33]

    // ICMP Echo Request (8 B at offset 34): type=8, code=0, id=0x4007, seq=r6
    movs r0, #8;    strb r0, [r2, #34]
    movs r0, #0x40; strb r0, [r2, #38]
    movs r0, #0x07; strb r0, [r2, #39]
    lsrs r0, r6, #8
    strb r0, [r2, #40]
    strb r6, [r2, #41]

    // ICMP checksum = ~(0x0800 + 0x4007 + seq)
    ldr r0, =0x4807
    adds r0, r0, r6
    lsrs r1, r0, #16
    uxth r0, r0
    adds r0, r0, r1
    mvns r0, r0
    uxth r0, r0
    lsrs r1, r0, #8
    strb r1, [r2, #36]
    strb r0, [r2, #37]

    movs r0, #42
    bl submit_tx_slot
    pop {r1-r3, r6, pc}

// --------------------------------------------------------------------------
// submit_tx_slot(r0=frameLen) -> r0 = completed TDES0
// Arms TX descriptor at tx_idx, kicks DMATPDR, advances tx_idx (mod 4)
// --------------------------------------------------------------------------
    .thumb_func
submit_tx_slot:
    push {r1-r3, lr}
    ldr r1, [r4, #0x64]             // tx_idx (0..3)
    ldr r2, =TX_RING
    lsls r3, r1, #4                 // * 16
    adds r2, r2, r3                 // r2 = desc addr

    str r0, [r2, #4]                // TDES1 = frameLen
    // TDES0 = OWN(31) | IC(30) | LS(29) | FS(28) = 0xF0000000
    ldr r3, =0xF0000000
    cmp r1, #3
    bne 1f
    orr r3, r3, #0x00200000         // TER (bit 21) on slot 3
1:
    str r3, [r2, #0]                // Hand descriptor to DMA

    // Kick ETH_DMATPDR
    movs r0, #1
    str r0, [r7, #ETH_DMATPDR]

    // Read completed TDES0
    ldr r0, [r2, #0]

    // Advance tx_idx = (tx_idx + 1) & 3
    adds r1, r1, #1
    ands r1, r1, #3
    str r1, [r4, #0x64]

    // Increment tx_sent_count (+0x34)
    ldr r3, [r4, #0x34]
    adds r3, r3, #1
    str r3, [r4, #0x34]

    pop {r1-r3, pc}

// --------------------------------------------------------------------------
// poll_rx_ring(): consumes all completed RX descriptors (OWN=0) starting at rx_idx,
// verifies ARP Reply / ICMP Echo Reply, updates telemetry, and recycles OWN=1
// --------------------------------------------------------------------------
    .thumb_func
poll_rx_ring:
    push {r0-r3, r6, r7, lr}
    movs r7, #0                     // guard max 8 iterations
rx_next:
    cmp r7, #8
    bge rx_done
    ldr r1, [r4, #0x68]             // rx_idx (0..3)
    ldr r2, =RX_RING
    lsls r3, r1, #4
    adds r2, r2, r3                 // r2 = rx desc addr
    ldr r0, [r2, #0]                // RDES0
    tst r0, #0x80000000             // still owned by DMA?
    bne rx_done

    // Extract FL (bits 29:16)
    lsrs r3, r0, #16
    ldr r6, =0x3FFF
    ands r3, r3, r6
    cmp r3, #14
    blt rx_recycle
    str r3, [r4, #0x44]             // last_rx_len

    // Inspect frame in RX buffer (RDES2)
    ldr r6, [r2, #8]
    ldrb r0, [r6, #12]
    lsls r0, r0, #8
    ldrb r3, [r6, #13]
    orrs r0, r0, r3                 // r0 = EtherType
    str r0, [r4, #0x48]             // last_rx_ethertype

    // Check ARP Reply (EtherType == 0x0806, oper == 2, SPA == 192.168.1.20)
    ldr r3, =0x0806
    cmp r0, r3
    bne check_ipv4_icmp
    ldrb r0, [r6, #21]
    cmp r0, #2
    bne rx_counted
    ldrb r0, [r6, #31]
    cmp r0, #20
    bne rx_counted
    ldr r0, [r4, #0x3C]
    adds r0, r0, #1
    str r0, [r4, #0x3C]             // rx_arp_replies++
    b rx_counted

check_ipv4_icmp:
    ldr r3, =0x0800
    cmp r0, r3
    bne rx_counted
    ldrb r0, [r6, #23]              // IP proto == 1 (ICMP)
    cmp r0, #1
    bne rx_counted
    ldrb r0, [r6, #34]              // ICMP type == 0 (Echo Reply)
    cmp r0, #0
    bne rx_counted
    ldr r0, [r4, #0x40]
    adds r0, r0, #1
    str r0, [r4, #0x40]             // rx_icmp_replies++
    ldrb r0, [r6, #40]
    lsls r0, r0, #8
    ldrb r3, [r6, #41]
    orrs r0, r0, r3
    str r0, [r4, #0x4C]             // last_rx_icmp_seq

rx_counted:
    ldr r0, [r4, #0x38]
    adds r0, r0, #1
    str r0, [r4, #0x38]             // rx_consumed_count++

rx_recycle:
    // Give RX descriptor back to DMA (OWN=1)
    ldr r0, =0x80000000
    str r0, [r2, #0]
    // Advance rx_idx = (rx_idx + 1) & 3
    adds r1, r1, #1
    ands r1, r1, #3
    str r1, [r4, #0x68]
    adds r7, r7, #1
    b rx_next

rx_done:
    pop {r0-r3, r6, r7, pc}

    .ltorg
