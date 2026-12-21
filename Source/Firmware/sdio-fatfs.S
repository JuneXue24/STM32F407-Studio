@ STM32F407 SDIO + DMA2 + NVIC@49 IRQ + FAT16 Real Firmware Fixture (v0.34.0)
@ Exercises:
@   1. Real SDIO init (CMD0, CMD8, CMD55+ACMD41, CMD2, CMD3, CMD9, CMD7, CMD55+ACMD6 4-bit)
@   2. Real DMA2 Stream3 (P2M RX) & Stream6 (M2P TX) Channel 4 bursts + NVIC IRQ 49
@   3. Real FAT16 mount (BPB parse), create & write F511.BIN (511 B), F512.BIN (512 B),
@      F513.BIN (513 B, cross-block), MULTI.BIN (2560 B, 5 blocks / 2 clusters),
@      FAT1+FAT2 sync, root dir write, close, unmount/remount, reopen & byte-compare
@   4. Error paths: no-card (CTIMEOUT), read-only (WP_VIOLATION), out-of-capacity (DTIMEOUT),
@      and host-triggered injected transfer timeout (mailbox 0x20000040 -> DTIMEOUT)
@
@ SRAM status block (0x20000000):
@   +0x00 magic (0x53444653 "SDFS")
@   +0x04 done_flag (0xCAFE0001 ok, 0xDEAD0001 no-card, 0xDEAD0002 read-only, 0xDEAD00FF err)
@   +0x08 ccs_flag (0=SDSC, 1=SDHC)
@   +0x0C remount_verify_mask (bit0=F511, bit1=F512, bit2=F513, bit3=MULTI -> 0x0F)
@   +0x10 irq_dataend_count
@   +0x14 irq_dtimeout_count
@   +0x18 irq_ctimeout_count
@   +0x1C oob_err_ok
@   +0x20 readonly_err_ok
@   +0x24 nocard_err_ok
@   +0x28 total_sectors
@   +0x2C fat1_lba
@   +0x30 fat2_lba
@   +0x34 root_lba
@   +0x38 data_lba
@   +0x3C sec_per_clus
@   +0x40 mailbox_cmd (host writes 1 -> probe transfer timeout; fw writes 2 when done)
@   +0x44 timeout_err_ok
@   +0x48 last_error_code

.syntax unified
.cpu cortex-m4
.thumb

.equ SRAM_BASE,       0x20000000
.equ SECTOR_BUF,      0x20000400
.equ WRITE_BUF,       0x20001000
.equ READ_BUF,        0x20002000

.equ RCC_BASE,        0x40023800
.equ RCC_AHB1ENR,     0x30
.equ RCC_APB2ENR,     0x44

.equ NVIC_ISER1,      0xE000E104

.equ DMA2_BASE,       0x40026400
.equ DMA2_S3_BASE,    0x40026458
.equ DMA2_S6_BASE,    0x400264A0

.equ SDIO_BASE,       0x40012C00
.equ SDIO_ARG,        0x08
.equ SDIO_CMD,        0x0C
.equ SDIO_RESP1,      0x14
.equ SDIO_DLEN,       0x28
.equ SDIO_DCTRL,      0x2C
.equ SDIO_STA,        0x34
.equ SDIO_ICR,        0x38
.equ SDIO_MASK,       0x3C
.equ SDIO_FIFO_ADDR,  0x40012C80

.text
.balign 4
.global vectors
vectors:
.word 0x20020000                             @ 0: Initial SP
.word 0x08000001 + Reset_Handler - vectors   @ 1: Reset
.rept 14
.word 0x08000001 + Default_Handler - vectors @ 2..15: Core exceptions
.endr
.rept 49
.word 0x08000001 + Default_Handler - vectors @ IRQ 0..48
.endr
.word 0x08000001 + SDIO_IRQHandler - vectors @ IRQ 49: SDIO global interrupt (vector 65)
.thumb_func
Default_Handler:
    b Default_Handler

.thumb_func
SDIO_IRQHandler:
    push {r0-r3, lr}
    ldr r0, =SDIO_BASE
    ldr r1, [r0, #SDIO_STA]
    ldr r2, =SRAM_BASE

    @ DATAEND (bit 8)
    tst r1, #(1 << 8)
    beq 1f
    ldr r3, [r2, #0x10]
    adds r3, r3, #1
    str r3, [r2, #0x10]
1:
    @ DTIMEOUT (bit 3)
    tst r1, #(1 << 3)
    beq 2f
    ldr r3, [r2, #0x14]
    adds r3, r3, #1
    str r3, [r2, #0x14]
2:
    @ CTIMEOUT (bit 2)
    tst r1, #(1 << 2)
    beq 3f
    ldr r3, [r2, #0x18]
    adds r3, r3, #1
    str r3, [r2, #0x18]
3:
    @ Clear handled interrupt flags (DATAEND|DBCKEND|DTIMEOUT|CTIMEOUT = 0x050C)
    ldr r3, =0x050C
    str r3, [r0, #SDIO_ICR]
    pop {r0-r3, pc}

.thumb_func
Reset_Handler:
    @ Clear status block (0x20000000..0x2000004C)
    ldr r0, =SRAM_BASE
    movs r1, #0
    movs r2, #20
0:
    str r1, [r0], #4
    subs r2, r2, #1
    bne 0b

    ldr r4, =SRAM_BASE
    ldr r0, =0x53444653      @ "SDFS"
    str r0, [r4, #0x00]

    @ Enable DMA2 (RCC_AHB1ENR bit 22) and SDIO (RCC_APB2ENR bit 11)
    ldr r0, =RCC_BASE
    ldr r1, [r0, #RCC_AHB1ENR]
    orr r1, r1, #(1 << 22)
    str r1, [r0, #RCC_AHB1ENR]
    ldr r1, [r0, #RCC_APB2ENR]
    orr r1, r1, #(1 << 11)
    str r1, [r0, #RCC_APB2ENR]

    @ Enable NVIC IRQ 49 (ISER1 bit 17)
    ldr r0, =NVIC_ISER1
    ldr r1, =(1 << 17)
    str r1, [r0]
    cpsie i

    @ Enable SDIO interrupts: DATAEND (8) | DTIMEOUT (3) | CTIMEOUT (2) = 0x010C
    ldr r0, =SDIO_BASE
    ldr r1, =0x010C
    str r1, [r0, #SDIO_MASK]

    @ --- Step 1: SD Card Init ---
    bl sd_init
    cmp r0, #0
    beq sd_init_ok
    cmp r0, #1
    beq err_no_card
    b err_generic

sd_init_ok:
    @ --- Step 2: Mount FAT16 (Parse BPB at LBA 0) ---
    bl fat16_mount
    cmp r0, #0
    bne err_generic

    @ --- Step 3: Create & Write 4 files ---
    @ F511.BIN (511 bytes, seed 1, cluster 2, 1 block via CMD24)
    ldr r0, =WRITE_BUF
    ldr r1, =511
    movs r2, #1
    bl fill_pattern
    movs r0, #2              @ cluster 2
    bl cluster_to_lba
    movs r1, #1              @ 1 block
    ldr r2, =WRITE_BUF
    bl sd_write_blocks
    cmp r0, #2
    beq err_read_only
    cmp r0, #0
    bne err_generic

    @ F512.BIN (512 bytes, seed 2, cluster 3, 1 block via CMD24)
    ldr r0, =WRITE_BUF
    ldr r1, =512
    movs r2, #2
    bl fill_pattern
    movs r0, #3              @ cluster 3
    bl cluster_to_lba
    movs r1, #1
    ldr r2, =WRITE_BUF
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    @ F513.BIN (513 bytes, seed 3, cluster 4, 2 blocks via CMD25 -> crosses 512 B block)
    ldr r0, =WRITE_BUF
    ldr r1, =513
    movs r2, #3
    bl fill_pattern
    movs r0, #4              @ cluster 4
    bl cluster_to_lba
    movs r1, #2              @ 2 blocks (1024 B)
    ldr r2, =WRITE_BUF
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    @ MULTI.BIN (2560 bytes, seed 4, clusters 5 -> 6, 4 + 1 blocks via CMD25 -> crosses block & cluster)
    ldr r0, =WRITE_BUF
    ldr r1, =2560
    movs r2, #4
    bl fill_pattern
    movs r0, #5              @ cluster 5 (4 sectors = 2048 B)
    bl cluster_to_lba
    movs r1, #4
    ldr r2, =WRITE_BUF
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    movs r0, #6              @ cluster 6 (remaining 512 B)
    bl cluster_to_lba
    movs r1, #1
    ldr r2, =(WRITE_BUF + 2048)
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    @ --- Step 4: Sync FAT1, FAT2, and Root Directory ---
    @ Read FAT1 sector 0
    ldr r0, [r4, #0x2C]      @ fat1_lba
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_read_blocks
    cmp r0, #0
    bne err_generic

    @ Update FAT16 entries: [2]=FFFF, [3]=FFFF, [4]=FFFF, [5]=0006, [6]=FFFF
    ldr r0, =SECTOR_BUF
    ldr r1, =0xFFFF
    strh r1, [r0, #4]        @ cluster 2 EOC
    strh r1, [r0, #6]        @ cluster 3 EOC
    strh r1, [r0, #8]        @ cluster 4 EOC
    movs r2, #6
    strh r2, [r0, #10]       @ cluster 5 -> 6
    strh r1, [r0, #12]       @ cluster 6 EOC

    @ Write FAT1
    ldr r0, [r4, #0x2C]      @ fat1_lba
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    @ Write FAT2 (sync backup FAT)
    ldr r0, [r4, #0x30]      @ fat2_lba
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    @ Build Root Directory sector with 4 entries
    ldr r0, =SECTOR_BUF
    movs r1, #0
    movs r2, #128
1:
    str r1, [r0], #4
    subs r2, r2, #1
    bne 1b

    ldr r0, =SECTOR_BUF
    ldr r1, =(0x08000000 + name_f511 - vectors)
    movs r2, #2              @ first cluster
    ldr r3, =511             @ size
    bl write_dir_entry

    ldr r0, =(SECTOR_BUF + 32)
    ldr r1, =(0x08000000 + name_f512 - vectors)
    movs r2, #3
    ldr r3, =512
    bl write_dir_entry

    ldr r0, =(SECTOR_BUF + 64)
    ldr r1, =(0x08000000 + name_f513 - vectors)
    movs r2, #4
    ldr r3, =513
    bl write_dir_entry

    ldr r0, =(SECTOR_BUF + 96)
    ldr r1, =(0x08000000 + name_multi - vectors)
    movs r2, #5
    ldr r3, =2560
    bl write_dir_entry

    @ Write Root Directory sector (close & sync)
    ldr r0, [r4, #0x34]      @ root_lba
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_write_blocks
    cmp r0, #0
    bne err_generic

    @ --- Step 5: Unmount (wipe cached mount vars & buffers) & Remount ---
    movs r0, #0
    str r0, [r4, #0x28]      @ clear total_sectors
    str r0, [r4, #0x2C]      @ clear fat1_lba
    str r0, [r4, #0x30]      @ clear fat2_lba
    str r0, [r4, #0x34]      @ clear root_lba
    str r0, [r4, #0x38]      @ clear data_lba
    str r0, [r4, #0x3C]      @ clear sec_per_clus

    bl fat16_mount
    cmp r0, #0
    bne err_generic

    @ --- Step 6: Reopen & Verify All 4 Files After Remount ---
    movs r5, #0              @ verify mask

    @ Verify F511.BIN (entry 0, expected 511, seed 1)
    movs r0, #0
    ldr r1, =511
    movs r2, #1
    bl reopen_and_verify
    cmp r0, #0
    bne 2f
    orr r5, r5, #1
2:
    @ Verify F512.BIN (entry 1, expected 512, seed 2)
    movs r0, #1
    ldr r1, =512
    movs r2, #2
    bl reopen_and_verify
    cmp r0, #0
    bne 3f
    orr r5, r5, #2
3:
    @ Verify F513.BIN (entry 2, expected 513, seed 3)
    movs r0, #2
    ldr r1, =513
    movs r2, #3
    bl reopen_and_verify
    cmp r0, #0
    bne 4f
    orr r5, r5, #4
4:
    @ Verify MULTI.BIN (entry 3, expected 2560, seed 4)
    movs r0, #3
    ldr r1, =2560
    movs r2, #4
    bl reopen_and_verify
    cmp r0, #0
    bne 5f
    orr r5, r5, #8
5:
    str r5, [r4, #0x0C]      @ remount_verify_mask

    @ --- Step 7: Out-of-Capacity (Disk Full / Beyond End) Check ---
    ldr r0, [r4, #0x28]      @ LBA = total_sectors (65536 -> beyond 32 MiB)
    movs r1, #1
    ldr r2, =WRITE_BUF
    bl sd_write_blocks
    cmp r0, #1               @ expect DTIMEOUT
    bne 6f
    movs r0, #1
    str r0, [r4, #0x1C]      @ oob_err_ok = 1
6:
    @ Mark primary suite complete
    ldr r0, =0xCAFE0001
    str r0, [r4, #0x04]

    @ --- Step 8: Mailbox loop for host-triggered transfer timeout check ---
mailbox_loop:
    ldr r0, [r4, #0x40]
    cmp r0, #1
    bne mailbox_loop

    @ Probe read LBA 0 under injected transfer timeout
    movs r0, #0
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_read_blocks
    cmp r0, #1               @ expect DTIMEOUT
    bne 7f
    movs r1, #1
    str r1, [r4, #0x44]      @ timeout_err_ok = 1
7:
    movs r0, #2              @ mailbox done
    str r0, [r4, #0x40]
    b mailbox_loop

err_no_card:
    movs r0, #1
    str r0, [r4, #0x24]      @ nocard_err_ok = 1
    ldr r0, =0xDEAD0001
    str r0, [r4, #0x04]
    b halt_loop

err_read_only:
    movs r0, #1
    str r0, [r4, #0x20]      @ readonly_err_ok = 1
    ldr r0, =0xDEAD0002
    str r0, [r4, #0x04]
    b halt_loop

err_generic:
    str r0, [r4, #0x48]      @ last_error_code
    ldr r0, =0xDEAD00FF
    str r0, [r4, #0x04]
halt_loop:
    b halt_loop

@ ============================================================================
@ Helper: sd_send_cmd(r0=cmd_idx, r1=arg, r2=waitresp_bits)
@ waitresp_bits: 0=none, 0x40=short, 0xC0=long
@ Returns r0 = 0 ok, 1 CTIMEOUT; r1 = RESP1
@ ============================================================================
.thumb_func
sd_send_cmd:
    push {r3, r4, lr}
    ldr r3, =SDIO_BASE
    ldr r4, =0x7FF
    str r4, [r3, #SDIO_ICR]
    str r1, [r3, #SDIO_ARG]
    orr r0, r0, r2
    orr r0, r0, #0x400       @ CPSMEN
    str r0, [r3, #SDIO_CMD]

    @ Check CTIMEOUT (bit 2) via STA or IRQ counter
    ldr r4, [r3, #SDIO_STA]
    tst r4, #(1 << 2)
    bne 1f
    ldr r1, [r3, #SDIO_RESP1]
    movs r0, #0
    pop {r3, r4, pc}
1:
    movs r0, #1
    movs r1, #0
    pop {r3, r4, pc}

@ ============================================================================
@ Helper: sd_init() -> r0 = 0 ok, 1 no-card (CTIMEOUT), 2 other error
@ ============================================================================
.thumb_func
sd_init:
    push {r4-r6, lr}
    ldr r4, =SRAM_BASE

    @ CMD0: GO_IDLE_STATE (no resp)
    movs r0, #0
    movs r1, #0
    movs r2, #0
    bl sd_send_cmd

    @ Snapshot irq_ctimeout_count before CMD8
    ldr r5, [r4, #0x18]

    @ CMD8: SEND_IF_COND (0x1AA, short resp)
    movs r0, #8
    ldr r1, =0x1AA
    movs r2, #0x40
    bl sd_send_cmd
    cmp r0, #0
    bne init_no_card
    ldr r6, [r4, #0x18]
    cmp r6, r5
    bne init_no_card
    and r1, r1, #0xFF
    cmp r1, #0xAA
    bne init_err

    @ CMD55 + ACMD41 (HCS=1, 3.2-3.3V)
    movs r0, #55
    movs r1, #0
    movs r2, #0x40
    bl sd_send_cmd
    cmp r0, #0
    bne init_err

    movs r0, #41
    ldr r1, =0x40FF8000
    movs r2, #0x40
    bl sd_send_cmd
    cmp r0, #0
    bne init_err
    @ Save CCS (bit 30) -> ccs_flag
    ubfx r1, r1, #30, #1
    str r1, [r4, #0x08]

    @ CMD2: ALL_SEND_CID (long resp)
    movs r0, #2
    movs r1, #0
    movs r2, #0xC0
    bl sd_send_cmd

    @ CMD3: SEND_RELATIVE_ADDR -> r5 = RCA << 16
    movs r0, #3
    movs r1, #0
    movs r2, #0x40
    bl sd_send_cmd
    lsrs r5, r1, #16
    lsls r5, r5, #16

    @ CMD9: SEND_CSD (long resp)
    movs r0, #9
    mov r1, r5
    movs r2, #0xC0
    bl sd_send_cmd

    @ CMD7: SELECT_CARD
    movs r0, #7
    mov r1, r5
    movs r2, #0x40
    bl sd_send_cmd

    @ CMD55 + ACMD6: 4-bit bus width (arg=2)
    movs r0, #55
    mov r1, r5
    movs r2, #0x40
    bl sd_send_cmd

    movs r0, #6
    movs r1, #2
    movs r2, #0x40
    bl sd_send_cmd

    movs r0, #0
    pop {r4-r6, pc}

init_no_card:
    movs r0, #1
    pop {r4-r6, pc}
init_err:
    movs r0, #2
    pop {r4-r6, pc}

@ ============================================================================
@ Helper: sd_read_blocks(r0=lba, r1=count, r2=buf) -> 0 ok, 1 DTIMEOUT
@ Uses DMA2 Stream 3 Channel 4 (P2M)
@ ============================================================================
.thumb_func
sd_read_blocks:
    push {r4-r7, lr}
    mov r4, r0               @ lba
    mov r5, r1               @ count
    mov r6, r2               @ buf
    ldr r7, =SRAM_BASE

    @ Snapshot irq_dtimeout_count before transfer
    ldr r3, [r7, #0x14]
    push {r3}

    @ Configure DMA2 Stream 3 (P2M, CH4, MSIZE=32b, MINC=1, EN=1)
    ldr r0, =DMA2_S3_BASE
    movs r1, #0
    str r1, [r0, #0x00]      @ CR = 0
    ldr r1, =SDIO_FIFO_ADDR
    str r1, [r0, #0x08]      @ PAR
    str r6, [r0, #0x0C]      @ M0AR
    lsls r1, r5, #7          @ NDTR = count * 128 words
    str r1, [r0, #0x04]
    ldr r1, =0x08004401      @ CHSEL=4 | MSIZE=2 | MINC=1 | DIR=0 | EN=1
    str r1, [r0, #0x00]

    @ Configure SDIO DLEN & DCTRL (512 B block, DMAEN, DTDIR=1, DTEN=1)
    ldr r0, =SDIO_BASE
    ldr r1, =0x7FF
    str r1, [r0, #SDIO_ICR]
    lsls r1, r5, #9          @ count * 512
    str r1, [r0, #SDIO_DLEN]
    movs r1, #0x9B
    str r1, [r0, #SDIO_DCTRL]

    @ Compute ARG (lba if SDHC, else lba*512)
    ldr r1, [r7, #0x08]
    cmp r1, #0
    bne 1f
    lsls r4, r4, #9
1:
    mov r1, r4
    cmp r5, #1
    ite eq
    moveq r0, #17            @ CMD17
    movne r0, #18            @ CMD18
    movs r2, #0x40
    bl sd_send_cmd

    @ If multi-block, send CMD12 STOP_TRANSMISSION
    cmp r5, #1
    ble 2f
    movs r0, #12
    movs r1, #0
    movs r2, #0x40
    bl sd_send_cmd
2:
    pop {r3}
    ldr r1, [r7, #0x14]      @ compare irq_dtimeout_count
    cmp r1, r3
    bne 3f
    movs r0, #0
    pop {r4-r7, pc}
3:
    movs r0, #1
    pop {r4-r7, pc}

@ ============================================================================
@ Helper: sd_write_blocks(r0=lba, r1=count, r2=buf) -> 0 ok, 1 DTIMEOUT, 2 WP_VIOLATION
@ Uses DMA2 Stream 6 Channel 4 (M2P)
@ ============================================================================
.thumb_func
sd_write_blocks:
    push {r4-r7, lr}
    mov r4, r0               @ lba
    mov r5, r1               @ count
    mov r6, r2               @ buf
    ldr r7, =SRAM_BASE

    @ Snapshot irq_dtimeout_count before transfer
    ldr r3, [r7, #0x14]
    push {r3}

    @ Configure DMA2 Stream 6 (M2P, CH4, MSIZE=32b, MINC=1, DIR=1, EN=1)
    ldr r0, =DMA2_S6_BASE
    movs r1, #0
    str r1, [r0, #0x00]      @ CR = 0
    ldr r1, =SDIO_FIFO_ADDR
    str r1, [r0, #0x08]      @ PAR
    str r6, [r0, #0x0C]      @ M0AR
    lsls r1, r5, #7          @ NDTR = count * 128 words
    str r1, [r0, #0x04]
    ldr r1, =0x08004441      @ CHSEL=4 | MSIZE=2 | MINC=1 | DIR=1 | EN=1
    str r1, [r0, #0x00]

    @ Configure SDIO DLEN & DCTRL (512 B block, DMAEN, DTDIR=0, DTEN=1)
    ldr r0, =SDIO_BASE
    ldr r1, =0x7FF
    str r1, [r0, #SDIO_ICR]
    lsls r1, r5, #9          @ count * 512
    str r1, [r0, #SDIO_DLEN]
    movs r1, #0x99
    str r1, [r0, #SDIO_DCTRL]

    @ Compute ARG (lba if SDHC, else lba*512)
    ldr r1, [r7, #0x08]
    cmp r1, #0
    bne 1f
    lsls r4, r4, #9
1:
    mov r1, r4
    cmp r5, #1
    ite eq
    moveq r0, #24            @ CMD24
    movne r0, #25            @ CMD25
    movs r2, #0x40
    bl sd_send_cmd

    @ Check R1 WP_VIOLATION (bit 26)
    tst r1, #(1 << 26)
    bne 4f

    @ If multi-block, send CMD12 STOP_TRANSMISSION + flush
    cmp r5, #1
    ble 2f
    movs r0, #12
    movs r1, #0
    movs r2, #0x40
    bl sd_send_cmd
2:
    pop {r3}
    ldr r1, [r7, #0x14]      @ compare irq_dtimeout_count
    cmp r1, r3
    bne 3f
    movs r0, #0
    pop {r4-r7, pc}
3:
    movs r0, #1
    pop {r4-r7, pc}
4:
    pop {r3}
    movs r0, #2
    pop {r4-r7, pc}

@ ============================================================================
@ Helper: fat16_mount() -> r0 = 0 ok, nonzero err
@ Reads LBA 0 BPB and populates SRAM_BASE+0x28..0x3C
@ ============================================================================
.thumb_func
fat16_mount:
    push {r4-r7, lr}
    ldr r4, =SRAM_BASE
    movs r0, #0
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_read_blocks
    cmp r0, #0
    bne mount_fail

    ldr r5, =SECTOR_BUF
    @ Check 0x55AA signature at 510..511
    ldrb r0, [r5, #510]
    cmp r0, #0x55
    bne mount_fail
    ldrb r0, [r5, #511]
    cmp r0, #0xAA
    bne mount_fail

    @ SecPerClus @ 13
    ldrb r0, [r5, #13]
    str r0, [r4, #0x3C]      @ sec_per_clus

    @ RsvdSecCnt @ 14 (16-bit LE) -> fat1_lba
    ldrh r1, [r5, #14]
    str r1, [r4, #0x2C]      @ fat1_lba

    @ NumFATs @ 16, FATSz16 @ 22
    ldrb r2, [r5, #16]
    ldrh r3, [r5, #22]
    adds r6, r1, r3          @ fat2_lba = rsvd + fatSz16
    str r6, [r4, #0x30]

    @ root_lba = rsvd + numFATs * fatSz16
    mla r6, r2, r3, r1
    str r6, [r4, #0x34]

    @ RootEntCnt @ 17 (unaligned 16-bit LE) -> root_sectors = (cnt * 32) >> 9
    ldrb r0, [r5, #17]
    ldrb r1, [r5, #18]
    orr r0, r0, r1, lsl #8
    lsls r0, r0, #5
    lsrs r0, r0, #9
    adds r6, r6, r0          @ data_lba = root_lba + root_sectors
    str r6, [r4, #0x38]

    @ TotSec32 @ 32 (32-bit LE)
    ldr r0, [r5, #32]
    str r0, [r4, #0x28]      @ total_sectors

    movs r0, #0
    pop {r4-r7, pc}
mount_fail:
    movs r0, #10
    pop {r4-r7, pc}

@ ============================================================================
@ Helper: cluster_to_lba(r0=cluster) -> r0 = lba
@ ============================================================================
.thumb_func
cluster_to_lba:
    push {r1-r3, lr}
    ldr r1, =SRAM_BASE
    ldr r2, [r1, #0x38]      @ data_lba
    ldr r3, [r1, #0x3C]      @ sec_per_clus
    subs r0, r0, #2
    mla r0, r0, r3, r2
    pop {r1-r3, pc}

@ ============================================================================
@ Helper: fill_pattern(r0=buf, r1=len, r2=seed)
@ Byte[i] = (seed * 29 + i * 7 + (i >> 8)) & 0xFF
@ Zero-pads tail to 512-byte boundary for clean DMA write
@ ============================================================================
.thumb_func
fill_pattern:
    push {r4-r6, lr}
    movs r4, #29
    mul r4, r2, r4           @ base = seed * 29
    movs r5, #0              @ i = 0
1:
    cmp r5, r1
    bge 2f
    movs r6, #7
    mul r6, r5, r6
    adds r6, r6, r4
    adds r6, r6, r5, lsr #8
    strb r6, [r0, r5]
    adds r5, r5, #1
    b 1b
2:
    @ Zero-pad up to next 512-byte multiple
    ldr r4, =511
    add r6, r1, r4
    lsrs r6, r6, #9
    lsls r6, r6, #9
    movs r4, #0
3:
    cmp r5, r6
    bge 4f
    strb r4, [r0, r5]
    adds r5, r5, #1
    b 3b
4:
    pop {r4-r6, pc}

@ ============================================================================
@ Helper: write_dir_entry(r0=dest, r1=name11_ptr, r2=first_clus, r3=size)
@ ============================================================================
.thumb_func
write_dir_entry:
    push {r4-r5, lr}
    movs r4, #0
1:
    ldrb r5, [r1, r4]
    strb r5, [r0, r4]
    adds r4, r4, #1
    cmp r4, #11
    blt 1b
    movs r4, #0x20           @ ATTR_ARCHIVE
    strb r4, [r0, #11]
    strh r2, [r0, #26]       @ first cluster low
    str r3, [r0, #28]        @ file size
    pop {r4-r5, pc}

@ ============================================================================
@ Helper: reopen_and_verify(r0=dir_index, r1=expected_len, r2=seed) -> r0 = 0 ok
@ Reads root dir + FAT1 fresh from card, follows cluster chain, verifies length & every byte
@ ============================================================================
.thumb_func
reopen_and_verify:
    push {r4-r10, lr}
    mov r4, r0               @ dir_index
    mov r5, r1               @ expected_len
    mov r6, r2               @ seed
    ldr r7, =SRAM_BASE

    @ Read root dir sector
    ldr r0, [r7, #0x34]
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_read_blocks
    cmp r0, #0
    bne rv_fail

    @ Inspect entry at dir_index * 32
    ldr r0, =SECTOR_BUF
    add r0, r0, r4, lsl #5
    ldr r1, [r0, #28]        @ actual file size
    cmp r1, r5
    bne rv_fail
    ldrh r8, [r0, #26]       @ current cluster

    @ Read FAT1 sector 0 into SECTOR_BUF
    ldr r0, [r7, #0x2C]
    movs r1, #1
    ldr r2, =SECTOR_BUF
    bl sd_read_blocks
    cmp r0, #0
    bne rv_fail

    @ Follow cluster chain into READ_BUF
    ldr r9, =READ_BUF
    movs r10, #0             @ bytes loaded so far
rv_cluster_loop:
    cmp r10, r5
    bge rv_compare
    cmp r8, #2
    blt rv_fail
    ldr r0, =0xFFF8
    cmp r8, r0
    bge rv_fail

    @ Read one full cluster (sec_per_clus blocks) via DMA
    mov r0, r8
    bl cluster_to_lba
    ldr r1, [r7, #0x3C]      @ sec_per_clus (4)
    add r2, r9, r10
    bl sd_read_blocks
    cmp r0, #0
    bne rv_fail

    @ Advance bytes loaded by sec_per_clus * 512
    ldr r0, [r7, #0x3C]
    add r10, r10, r0, lsl #9

    @ Next cluster = FAT1[current]
    ldr r0, =SECTOR_BUF
    ldrh r8, [r0, r8, lsl #1]
    b rv_cluster_loop

rv_compare:
    @ Generate expected pattern into WRITE_BUF and compare byte-for-byte
    ldr r0, =WRITE_BUF
    mov r1, r5
    mov r2, r6
    bl fill_pattern

    ldr r0, =WRITE_BUF
    ldr r1, =READ_BUF
    movs r2, #0
rv_cmp_loop:
    cmp r2, r5
    bge rv_ok
    ldrb r3, [r0, r2]
    ldrb r4, [r1, r2]
    cmp r3, r4
    bne rv_fail
    adds r2, r2, #1
    b rv_cmp_loop

rv_ok:
    movs r0, #0
    pop {r4-r10, pc}
rv_fail:
    movs r0, #1
    pop {r4-r10, pc}

.align 2
name_f511:  .ascii "F511    BIN"
name_f512:  .ascii "F512    BIN"
name_f513:  .ascii "F513    BIN"
name_multi: .ascii "MULTI   BIN"
