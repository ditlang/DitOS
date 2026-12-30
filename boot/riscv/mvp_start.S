/* DitOS / boot/riscv/mvp_start.S
 * Bare-metal RISC-V (RV32) bootloader & hardware trap/UART/VirtIO-blk stub for DitOS v0.3.0-mvp.
 * Zero Linux, zero libc, zero external OS.
 *
 * Features:
 *   - Real CLINT machine-mode timer interrupt (mtimecmp @ 0x02004000, mtime @ 0x0200BFF8)
 *   - Full register trap frame save/restore (context switch ready) calling pure-Dit dit_f6
 *   - VirtIO-MMIO block device probe (0x10001000..0x10008000, magic=0x74726976, devID=2)
 *   - NS16550 UART MMIO interactive shell calling pure-Dit dit_f0..dit_f9
 */
.section .text.boot
.global _start

.equ UART_BASE,    0x10000000
.equ UART_LSR,     0x10000005
.equ CLINT_MTIME,  0x0200BFF8
.equ CLINT_CMP,    0x02004000
.equ TIMER_DELTA,  1000000
.equ VIRTIO_BASE,  0x10001000
.equ VIRTIO_MAGIC, 0x74726976

_start:
    la sp, _stack_top

    /* Clear .bss */
    la t0, _bss_start
    la t1, _bss_end
1:
    bge t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    /* Initialize pure-Dit MVP kernel (profile 0 = IoT bare-metal) */
    li a0, 0
    call dit_f0

    /* Probe QEMU VirtIO-MMIO slots for block storage (ID=2) & network (ID=1) */
    call virtio_blk_probe
    call dit_f9
    beqz a0, 3f
    call virtio_blk_init
    call virtio_blk_read_sb
3:
    call virtio_net_probe
    call dit_f10

    /* Install machine-mode trap vector & enable CLINT timer interrupt */
    la t0, trap_entry
    csrw mtvec, t0
    call timer_rearm
    li t0, 0x80             /* MIE.MTIE (bit 7) */
    csrs mie, t0
    li t0, 0x8              /* mstatus.MIE (bit 3) */
    csrs mstatus, t0

    la a0, msg_banner
    call uart_puts

shell_loop:
    li a0, 1
    call dit_f1             /* advance pure-Dit monotonic tick */

    la a0, msg_prompt
    call uart_puts

    li s0, 0
clear_buf:
    li t0, 16
    bge s0, t0, read_start
    mv a0, s0
    li a1, 0
    call dit_f5
    addi s0, s0, 1
    j clear_buf

read_start:
    li s0, 0
read_char:
    call uart_getc
    li t0, 13
    beq a0, t0, line_done
    li t0, 10
    beq a0, t0, line_done
    li t0, 8
    beq a0, t0, do_bs
    li t0, 127
    beq a0, t0, do_bs
    li t0, 32
    blt a0, t0, read_char
    li t0, 63
    bge s0, t0, read_char
    mv s1, a0
    call uart_putc
    mv a0, s0
    mv a1, s1
    call dit_f5
    addi s0, s0, 1
    j read_char

do_bs:
    beqz s0, read_char
    addi s0, s0, -1
    mv a0, s0
    li a1, 0
    call dit_f5
    j read_char

line_done:
    la a0, msg_nl
    call uart_puts
    beqz s0, shell_loop

    call dit_f2             /* a0 = cmd_id */
    mv s2, a0
    call dit_f3             /* a0 = result_code */
    mv s3, a0

    li t0, 1
    beq s2, t0, do_help
    li t0, 2
    beq s2, t0, do_status
    li t0, 3
    beq s2, t0, do_mem
    li t0, 4
    beq s2, t0, do_tasks
    li t0, 5
    beq s2, t0, do_ls
    li t0, 6
    beq s2, t0, do_touch
    li t0, 7
    beq s2, t0, do_agent_status
    li t0, 8
    beq s2, t0, do_agent_res
    li t0, 9
    beq s2, t0, do_agent_res
    li t0, 10
    beq s2, t0, do_agent_res
    li t0, 11
    beq s2, t0, do_halt
    li t0, 12
    beq s2, t0, do_infer
    li t0, 13
    beq s2, t0, do_sync
    li t0, 14
    beq s2, t0, do_ui
    li t0, 15
    beq s2, t0, do_health

    la a0, msg_unknown
    call uart_puts
    j shell_loop

do_help:
    la a0, msg_help
    call uart_puts
    j shell_loop

do_status:
    la a0, msg_status_1
    call uart_puts
    li a0, 0
    call dit_f4
    call uart_put_dec
    la a0, msg_status_2
    call uart_puts
    li a0, 13
    call dit_f4
    call uart_put_dec
    la a0, msg_status_3
    call uart_puts
    li a0, 12
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_mem:
    la a0, msg_mem_1
    call uart_puts
    li a0, 1
    call dit_f4
    call uart_put_dec
    la a0, msg_slash
    call uart_puts
    li a0, 2
    call dit_f4
    call uart_put_dec
    la a0, msg_kb_nl
    call uart_puts
    j shell_loop

do_tasks:
    la a0, msg_tasks_1
    call uart_puts
    li a0, 3
    call dit_f4
    call uart_put_dec
    la a0, msg_tasks_2
    call uart_puts
    li a0, 4
    call dit_f4
    call uart_put_dec
    la a0, msg_tasks_3
    call uart_puts
    li a0, 5
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_ls:
    la a0, msg_ls_1
    call uart_puts
    li a0, 6
    call dit_f4
    call uart_put_dec
    la a0, msg_ls_2
    call uart_puts
    li a0, 7
    call dit_f4
    call uart_put_dec
    la a0, msg_bytes_nl
    call uart_puts
    j shell_loop

do_touch:
    beqz s3, touch_ok
    la a0, msg_vfs_full
    call uart_puts
    j shell_loop
touch_ok:
    la a0, msg_touch_ok
    call uart_puts
    li a0, 6
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_sync:
    la a0, msg_sync_1
    call uart_puts
    li a0, 17
    call dit_f4
    beqz a0, sync_flash
    call virtio_blk_write_sb
    la a0, msg_virtio
    j sync_cont
sync_flash:
    la a0, msg_flash
sync_cont:
    call uart_puts
    la a0, msg_sync_2
    call uart_puts
    li a0, 14
    call dit_f4
    call uart_put_dec
    la a0, msg_sync_3
    call uart_puts
    li a0, 15
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_infer:
    la a0, msg_infer_1
    call uart_puts
    li t0, 100
    divu a0, s3, t0
    call uart_put_dec
    la a0, msg_infer_2
    call uart_puts
    li t0, 100
    remu a0, s3, t0
    call uart_put_dec
    la a0, msg_pct_nl
    call uart_puts
    j shell_loop

do_ui:
    la a0, msg_ui_1
    call uart_puts
    li a0, 16
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_health:
    la a0, msg_health_1
    call uart_puts
    li a0, 18
    call dit_f4
    beqz a0, health_net_off
    la a0, msg_vnet
    j health_net_ok
health_net_off:
    la a0, msg_offline
health_net_ok:
    call uart_puts
    la a0, msg_health_2
    call uart_puts
    li a0, 17
    call dit_f4
    beqz a0, health_blk_off
    la a0, msg_virtio
    j health_blk_ok
health_blk_off:
    la a0, msg_flash
health_blk_ok:
    call uart_puts
    la a0, msg_status_2
    call uart_puts
    li a0, 13
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_agent_status:
    la a0, msg_ag_1
    call uart_puts
    li a0, 9
    call dit_f4
    call uart_put_dec
    la a0, msg_ag_2
    call uart_puts
    li a0, 10
    call dit_f4
    call uart_put_dec
    la a0, msg_ag_3
    call uart_puts
    li a0, 11
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_agent_res:
    beqz s3, ag_ok
    li t0, 2
    beq s3, t0, ag_budget
    la a0, msg_ag_denied
    call uart_puts
    j shell_loop
ag_budget:
    la a0, msg_ag_budget
    call uart_puts
    j shell_loop
ag_ok:
    la a0, msg_ag_ok
    call uart_puts
    li a0, 9
    call dit_f4
    call uart_put_dec
    la a0, msg_nl
    call uart_puts
    j shell_loop

do_halt:
    la a0, msg_halt
    call uart_puts
    li t0, 0x100000
    li t1, 0x5555
    sw t1, 0(t0)
halt_loop:
    wfi
    j halt_loop

/* ---- CLINT Timer Interrupt & Context Switch Trap Frame ---- */
.balign 4
trap_entry:
    addi sp, sp, -128
    sw ra,   0(sp)
    sw t0,   4(sp)
    sw t1,   8(sp)
    sw t2,  12(sp)
    sw a0,  16(sp)
    sw a1,  20(sp)
    sw a2,  24(sp)
    sw a3,  28(sp)
    sw a4,  32(sp)
    sw a5,  36(sp)
    sw a6,  40(sp)
    sw a7,  44(sp)
    sw s0,  48(sp)
    sw s1,  52(sp)
    sw s2,  56(sp)
    sw s3,  60(sp)
    sw t3,  64(sp)
    sw t4,  68(sp)
    sw t5,  72(sp)
    sw t6,  76(sp)

    /* Check if interrupt is Machine Timer Interrupt (mcause = 0x80000007) */
    csrr t0, mcause
    li t1, 0x80000007
    bne t0, t1, trap_done

    /* Call pure-Dit IRQ tick & round-robin task rotation */
    li a0, 1
    call dit_f6
    call timer_rearm

trap_done:
    lw ra,   0(sp)
    lw t0,   4(sp)
    lw t1,   8(sp)
    lw t2,  12(sp)
    lw a0,  16(sp)
    lw a1,  20(sp)
    lw a2,  24(sp)
    lw a3,  28(sp)
    lw a4,  32(sp)
    lw a5,  36(sp)
    lw a6,  40(sp)
    lw a7,  44(sp)
    lw s0,  48(sp)
    lw s1,  52(sp)
    lw s2,  56(sp)
    lw s3,  60(sp)
    lw t3,  64(sp)
    lw t4,  68(sp)
    lw t5,  72(sp)
    lw t6,  76(sp)
    addi sp, sp, 128
    mret

timer_rearm:
    li t0, CLINT_MTIME
    lw t1, 0(t0)            /* mtime low */
    lw t2, 4(t0)            /* mtime high */
    li t3, TIMER_DELTA
    add t4, t1, t3
    sltu t5, t4, t1         /* carry into high word */
    add t2, t2, t5
    li t0, CLINT_CMP
    li t5, -1
    sw t5, 4(t0)            /* avoid spurious compare */
    sw t4, 0(t0)
    sw t2, 4(t0)
    ret

/* Probe QEMU virtio-mmio slots (0x10001000..0x10008000) for block device ID=2 */
virtio_blk_probe:
    li t0, VIRTIO_BASE
    li t1, 8
    li t2, VIRTIO_MAGIC
1:
    beqz t1, 2f
    lw t3, 0(t0)            /* MagicValue */
    bne t3, t2, 3f
    lw t4, 8(t0)            /* DeviceID (2 = virtio-blk) */
    li t5, 2
    beq t4, t5, 4f
3:
    li t5, 0x1000
    add t0, t0, t5
    addi t1, t1, -1
    j 1b
2:
    li a0, 0
    ret
4:
    la t5, virtio_blk_base
    sw t0, 0(t5)
    li a0, 1
    ret

/* Initialize VirtIO-blk v2 modern split virtqueue 0 */
virtio_blk_init:
    la t0, virtio_blk_base
    lw t0, 0(t0)
    beqz t0, vbi_ret
    /* Reset device */
    sw zero, 0x70(t0)
    /* ACK (1) | DRIVER (2) */
    li t1, 3
    sw t1, 0x70(t0)
    /* FEATURES_OK (8) -> total 11 */
    li t1, 11
    sw t1, 0x70(t0)
    /* Select queue 0, set size 8 */
    sw zero, 0x30(t0)
    li t1, 8
    sw t1, 0x38(t0)
    /* Program desc, avail, used ring addresses */
    la t1, vq_desc
    sw t1, 0x80(t0)
    sw zero, 0x84(t0)
    la t1, vq_avail
    sw t1, 0x90(t0)
    sw zero, 0x94(t0)
    la t1, vq_used
    sw t1, 0xA0(t0)
    sw zero, 0xA4(t0)
    /* QueueReady = 1 */
    li t1, 1
    sw t1, 0x44(t0)
    /* DRIVER_OK (4) -> total 15 */
    li t1, 15
    sw t1, 0x70(t0)
    fence iorw, iorw
vbi_ret:
    ret

/* Read sector 0 from VirtIO-blk and restore VFS state via pure-Dit dit_f11 */
virtio_blk_read_sb:
    addi sp, sp, -16
    sw ra, 12(sp)
    li a0, 0                /* 0 = VIRTIO_BLK_T_IN (READ) */
    call virtio_blk_rw
    bnez a0, vbr_done
    la t0, blk_sector_buf
    lw a0, 0(t0)            /* magic */
    lw a1, 4(t0)            /* file_count */
    lw a2, 8(t0)            /* used_bytes */
    lw a3, 12(t0)           /* seq */
    call dit_f11
vbr_done:
    lw ra, 12(sp)
    addi sp, sp, 16
    ret

/* Pack current VFS superblock from pure-Dit state and write to sector 0 */
virtio_blk_write_sb:
    addi sp, sp, -16
    sw ra, 12(sp)
    sw s0, 8(sp)
    la s0, blk_sector_buf
    li t0, 0x44495442       /* "DITB" magic */
    sw t0, 0(s0)
    li a0, 6                /* file_count */
    call dit_f4
    sw a0, 4(s0)
    li a0, 7                /* used_bytes */
    call dit_f4
    sw a0, 8(s0)
    li a0, 15               /* seq */
    call dit_f4
    sw a0, 12(s0)
    li a0, 14               /* checksum */
    call dit_f4
    sw a0, 16(s0)
    li a0, 1                /* 1 = VIRTIO_BLK_T_OUT (WRITE) */
    call virtio_blk_rw
    lw s0, 8(sp)
    lw ra, 12(sp)
    addi sp, sp, 16
    ret

/* Execute synchronous 512-byte VirtIO-blk sector 0 request. a0: 0=READ, 1=WRITE -> 0=OK */
virtio_blk_rw:
    la t0, virtio_blk_base
    lw t0, 0(t0)
    beqz t0, vbrw_err

    /* Build request header */
    la t1, blk_req_hdr
    sw a0, 0(t1)            /* type */
    sw zero, 4(t1)          /* reserved */
    sw zero, 8(t1)          /* sector low */
    sw zero, 12(t1)         /* sector high */

    /* Clear status byte to sentinel 0xFF */
    la t2, blk_status
    li t3, 0xFF
    sb t3, 0(t2)

    /* Desc 0: header (16B, NEXT=1) */
    la t4, vq_desc
    sw t1, 0(t4)
    sw zero, 4(t4)
    li t3, 16
    sw t3, 8(t4)
    li t3, 1                /* NEXT */
    sh t3, 12(t4)
    li t3, 1
    sh t3, 14(t4)

    /* Desc 1: data buffer (512B, NEXT=1 | WRITE=2 if READ) */
    la t1, blk_sector_buf
    sw t1, 16(t4)
    sw zero, 20(t4)
    li t3, 512
    sw t3, 24(t4)
    li t3, 1                /* NEXT */
    bnez a0, 1f
    ori t3, t3, 2           /* device-writable for READ */
1:
    sh t3, 28(t4)
    li t3, 2
    sh t3, 30(t4)

    /* Desc 2: status byte (1B, WRITE=2) */
    sw t2, 32(t4)
    sw zero, 36(t4)
    li t3, 1
    sw t3, 40(t4)
    li t3, 2                /* WRITE */
    sh t3, 44(t4)
    sh zero, 46(t4)

    /* Push desc head 0 into avail ring */
    la t1, vq_avail
    lhu t3, 2(t1)           /* avail.idx */
    andi t5, t3, 7          /* ring slot = idx % 8 */
    slli t5, t5, 1
    add t5, t1, t5
    sh zero, 4(t5)          /* ring[slot] = 0 */
    fence iorw, iorw
    addi t3, t3, 1
    sh t3, 2(t1)            /* avail.idx++ */

    /* Snapshot used.idx before notifying */
    la t1, vq_used
    lhu t6, 2(t1)
    fence iorw, iorw

    /* Notify queue 0 */
    sw zero, 0x50(t0)

    /* Poll until device advances used.idx */
    li t3, 1000000
2:
    fence iorw, iorw
    lhu t4, 2(t1)
    bne t4, t6, 3f
    addi t3, t3, -1
    bnez t3, 2b
vbrw_err:
    li a0, -1
    ret
3:
    la t2, blk_status
    lbu a0, 0(t2)           /* 0 = VIRTIO_BLK_S_OK */
    ret

/* Probe QEMU virtio-mmio slots (0x10001000..0x10008000) for net device ID=1 */
virtio_net_probe:
    li t0, VIRTIO_BASE
    li t1, 8
    li t2, VIRTIO_MAGIC
1:
    beqz t1, 2f
    lw t3, 0(t0)            /* MagicValue */
    bne t3, t2, 3f
    lw t4, 8(t0)            /* DeviceID (1 = virtio-net) */
    li t5, 1
    beq t4, t5, 4f
3:
    li t5, 0x1000
    add t0, t0, t5
    addi t1, t1, -1
    j 1b
2:
    li a0, 0
    ret
4:
    li a0, 1
    ret

/* ---- Minimal NS16550 UART MMIO routines ---- */
uart_putc:
    li t0, UART_BASE
    li t1, UART_LSR
1:
    lbu t2, 0(t1)
    andi t2, t2, 0x20
    beqz t2, 1b
    sb a0, 0(t0)
    ret

uart_getc:
    li t0, UART_BASE
    li t1, UART_LSR
1:
    lbu t2, 0(t1)
    andi t2, t2, 0x01
    beqz t2, 1b
    lbu a0, 0(t0)
    ret

uart_puts:
    addi sp, sp, -16
    sw ra, 12(sp)
    sw s0, 8(sp)
    mv s0, a0
1:
    lbu a0, 0(s0)
    beqz a0, 2f
    call uart_putc
    addi s0, s0, 1
    j 1b
2:
    lw s0, 8(sp)
    lw ra, 12(sp)
    addi sp, sp, 16
    ret

uart_put_dec:
    addi sp, sp, -32
    sw ra, 28(sp)
    sw s0, 24(sp)
    sw s1, 20(sp)
    mv s0, a0
    li s1, 0
    bnez s0, 1f
    li a0, '0'
    call uart_putc
    j 4f
1:
    li t0, 10
    remu t1, s0, t0
    divu s0, s0, t0
    addi t1, t1, '0'
    addi t2, sp, 0
    add t2, t2, s1
    sb t1, 0(t2)
    addi s1, s1, 1
    bnez s0, 1b
2:
    addi s1, s1, -1
    addi t2, sp, 0
    add t2, t2, s1
    lbu a0, 0(t2)
    call uart_putc
    bnez s1, 2b
4:
    lw s1, 20(sp)
    lw s0, 24(sp)
    lw ra, 28(sp)
    addi sp, sp, 32
    ret

.section .rodata
msg_banner:    .asciz "\r\nDitOS v0.3.0-mvp (bare-metal RISC-V, zero Linux, zero OS)\r\nCore: pure Dit (no_std) | CLINT IRQ + Context Switch + VirtIO/Flash + AI Infer\r\n"
msg_prompt:    .asciz "ditos> "
msg_nl:        .asciz "\r\n"
msg_slash:     .asciz "/"
msg_kb_nl:     .asciz " KB\r\n"
msg_bytes_nl:  .asciz " bytes\r\n"
msg_pct_nl:    .asciz "%\r\n"
msg_help:      .asciz "Commands: help, health, status, mem, tasks, ls, touch, sync, ui, infer <cmd>, agent status|read|write|sys, halt\r\n"
msg_status_1:  .asciz "DitOS READY | tick="
msg_status_2:  .asciz " irq="
msg_status_3:  .asciz " profile="
msg_health_1:  .asciz "HTTP/1.1 200 OK | net="
msg_health_2:  .asciz " blk="
msg_vnet:      .asciz "virtio-net"
msg_offline:   .asciz "offline"
msg_mem_1:     .asciz "MEM used="
msg_tasks_1:   .asciz "TASKS active="
msg_tasks_2:   .asciz " pid="
msg_tasks_3:   .asciz " preempt="
msg_ls_1:      .asciz "VFS files="
msg_ls_2:      .asciz " used="
msg_touch_ok:  .asciz "VFS created file #"
msg_vfs_full:  .asciz "VFS ERROR: file table full\r\n"
msg_sync_1:    .asciz "STORAGE "
msg_virtio:    .asciz "virtio-blk"
msg_flash:     .asciz "flash-fallback"
msg_sync_2:    .asciz " checksum="
msg_sync_3:    .asciz " seq="
msg_infer_1:   .asciz "INFER tool_id="
msg_infer_2:   .asciz " confidence="
msg_ui_1:      .asciz "UI bridge hud_open="
msg_ag_1:      .asciz "AGENT mode=assist budget_left="
msg_ag_2:      .asciz " approved="
msg_ag_3:      .asciz " blocked="
msg_ag_ok:     .asciz "AGENT ALLOW | budget_left="
msg_ag_denied: .asciz "AGENT DENY: blocked by risk policy\r\n"
msg_ag_budget: .asciz "AGENT DENY: token budget exceeded\r\n"
msg_unknown:   .asciz "Unknown command. Type 'help'.\r\n"
msg_halt:      .asciz "DitOS halted.\r\n"

.section .bss
.balign 16
virtio_blk_base: .word 0
blk_req_hdr:     .space 16
blk_status:      .space 4
.balign 16
vq_desc:         .space 128
.balign 16
vq_avail:        .space 64
.balign 16
vq_used:         .space 128
.balign 16
blk_sector_buf:  .space 512
