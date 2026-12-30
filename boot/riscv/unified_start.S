/* DitOS / boot/riscv/unified_start.S
 * Unified bare-metal RISC-V (RV32) kernel image.
 * Zero Linux, zero libc, zero external OS.
 *
 * Combines in a single RV32 ELF:
 *   1. Real Sv32 hardware MMU activation (satp.MODE=1, identity megapages, sfence.vma)
 *   2. Pure-Dit src/kernel/os_mmu_hw.dt checks (dit_f2 pte_valid, dit_f5 syscall_allowed)
 *      executed under active Sv32 paging
 *   3. VirtIO-MMIO v2 probe & init for all 4 devices:
 *      - virtio-blk-device   (ID=2)
 *      - virtio-net-device   (ID=1)
 *      - virtio-gpu-device   (ID=16)
 *      - virtio-input-device (ID=18)
 *   4. 640x480 BGRA32 status banner rectangle rendered & flushed to virtio-gpu scanout 0
 *      (CREATE_2D -> ATTACH_BACKING -> SET_SCANOUT -> TRANSFER_HOST -> RESOURCE_FLUSH)
 *   5. Clear [ok] UART lines for each subsystem + UNIFIED_READY
 */
.section .text.boot
.global _start

.equ UART_BASE,       0x10000000
.equ VIRTIO_MAGIC,    0x74726976
.equ VIRTIO_NET_ID,   1
.equ VIRTIO_BLK_ID,   2
.equ VIRTIO_GPU_ID,   16
.equ VIRTIO_INPUT_ID, 18

/* VirtIO-MMIO v2 register offsets */
.equ MMIO_MAGIC,         0x000
.equ MMIO_DEVICE_ID,     0x008
.equ MMIO_DEV_FEAT_SEL,  0x014
.equ MMIO_DRV_FEAT,      0x020
.equ MMIO_DRV_FEAT_SEL,  0x024
.equ MMIO_QUEUE_SEL,     0x030
.equ MMIO_QUEUE_NUM,     0x038
.equ MMIO_QUEUE_READY,   0x044
.equ MMIO_QUEUE_NOTIFY,  0x050
.equ MMIO_STATUS,        0x070
.equ MMIO_DESC_LOW,      0x080
.equ MMIO_DESC_HIGH,     0x084
.equ MMIO_AVAIL_LOW,     0x090
.equ MMIO_AVAIL_HIGH,    0x094
.equ MMIO_USED_LOW,      0x0a0
.equ MMIO_USED_HIGH,     0x0a4

/* Bare-metal RAM layout (all 4 KiB aligned, within 0x80000000..0x807FFFFF) */
.equ PT_ROOT,      0x80100000   /* Sv32 root page directory (4 KiB, 1024 entries) */

.equ NET_RX_DESC,  0x80110000
.equ NET_RX_AVAIL, 0x80111000
.equ NET_RX_USED,  0x80112000
.equ NET_RX_BUFS,  0x80113000   /* 4 * 2048 B = 8 KiB */
.equ NET_TX_DESC,  0x80120000
.equ NET_TX_AVAIL, 0x80121000
.equ NET_TX_USED,  0x80122000

.equ BLK_DESC,     0x80130000
.equ BLK_AVAIL,    0x80131000
.equ BLK_USED,     0x80132000

.equ GPU_DESC,     0x80200000
.equ GPU_AVAIL,    0x80201000
.equ GPU_USED,     0x80202000
.equ GPU_CMD_BUF,  0x80203000
.equ GPU_RESP_BUF, 0x80204000

.equ INP_BASE_0,   0x80210000   /* 16 KiB: desc, avail, used, evbuf */

.equ FB_BASE,      0x80300000   /* 640x480 BGRA32 scanout framebuffer (ends 0x8042C000) */
.equ FB_W,         640
.equ FB_H,         480
.equ FB_BYTES,     1228800

/* Sv32 leaf megapage flags: V=1, R=2, W=4, X=8, A=64, D=128 */
.equ PTE_RW,       0xC7         /* V|R|W|A|D (MMIO) */
.equ PTE_RWX,      0xCF         /* V|R|W|X|A|D (RAM) */

/* VirtIO-GPU 2D commands */
.equ GPU_CMD_RES_CREATE_2D,  0x0101
.equ GPU_CMD_SET_SCANOUT,    0x0103
.equ GPU_CMD_RES_FLUSH,      0x0104
.equ GPU_CMD_TRANSFER_HOST,  0x0105
.equ GPU_CMD_ATTACH_BACKING, 0x0106
.equ GPU_FMT_B8G8R8A8,       1

_start:
    la sp, _stack_top
    la t0, _bss_start
    la t1, _bss_end
1:  bge t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    la a0, msg_boot
    call uart_puts

    /* === 1. Enable Real Hardware Sv32 MMU === */
    call mmu_sv32_enable
    la a0, msg_mmu_on
    call uart_puts

    /* === 2. Verify pure-Dit os_mmu_hw.dt under active Sv32 paging === */
    li a0, 0x200000CF           /* leaf PTE with V=1 */
    call dit_f2                 /* pte_valid -> 1 */
    beqz a0, mmu_fail
    li a0, 120                  /* kernel-only syscall */
    li a1, 0                    /* user ring mode */
    call dit_f5                 /* syscall_allowed -> 0 (blocked) */
    bnez a0, mmu_fail
    la a0, msg_mmu_ok
    call uart_puts

    /* === 3. Probe & Init all 4 VirtIO-MMIO v2 devices === */
    /* 3a. virtio-blk-device (ID=2) */
    li a0, VIRTIO_BLK_ID
    call virtio_probe
    beqz a0, fail_blk
    call blk_init_v2
    la a0, msg_blk_ok
    call uart_puts

    /* 3b. virtio-net-device (ID=1) */
    li a0, VIRTIO_NET_ID
    call virtio_probe
    beqz a0, fail_net
    call net_init_v2
    la a0, msg_net_ok
    call uart_puts

    /* 3c. virtio-gpu-device (ID=16) */
    li a0, VIRTIO_GPU_ID
    call virtio_probe
    beqz a0, fail_gpu
    mv s10, a0                  /* s10 = virtio-gpu MMIO base */
    call gpu_init_v2
    la a0, msg_gpu_ok
    call uart_puts

    /* 3d. virtio-input-device (ID=18) */
    li a0, VIRTIO_INPUT_ID
    call virtio_probe
    beqz a0, fail_inp
    call input_init_v2
    la a0, msg_inp_ok
    call uart_puts

    /* === 4. Render & flush 640x480 status banner to virtio-gpu scanout 0 === */
    call fb_draw_banner
    mv a0, s10
    call gpu_create_2d
    mv a0, s10
    call gpu_attach_backing
    mv a0, s10
    call gpu_set_scanout
    mv a0, s10
    call gpu_transfer_and_flush
    la a0, msg_fb_ok
    call uart_puts

    /* === 5. Done === */
    la a0, msg_ready
    call uart_puts
    j halt

mmu_fail:
    la a0, msg_mmu_fail
    call uart_puts
    j halt
fail_blk:
    la a0, msg_blk_fail
    call uart_puts
    j halt
fail_net:
    la a0, msg_net_fail
    call uart_puts
    j halt
fail_gpu:
    la a0, msg_gpu_fail
    call uart_puts
    j halt
fail_inp:
    la a0, msg_inp_fail
    call uart_puts
    j halt

halt:
1:  wfi
    j 1b

/* --- Sv32 Hardware Megapage Table Setup (same layout as net_mmu_start.S) --- */
mmu_sv32_enable:
    li t0, PT_ROOT
    li t1, 4096
    add t1, t0, t1
1:  bge t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    li t0, PT_ROOT
    /* 0x02000000 (CLINT): vpn1 = 8 */
    li t1, 0x02000000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RW
    sw t4, 0(t3)

    /* 0x10000000 (UART + VirtIO-MMIO): vpn1 = 64 */
    li t1, 0x10000000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RW
    sw t4, 0(t3)

    /* 0x80000000 (kernel + rings + FB lower): vpn1 = 512 */
    li t1, 0x80000000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RWX
    sw t4, 0(t3)

    /* 0x80400000 (FB upper + extra RAM): vpn1 = 513 */
    li t1, 0x80400000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RWX
    sw t4, 0(t3)

    /* Activate Sv32: satp = (1 << 31) | (PT_ROOT >> 12) */
    sfence.vma zero, zero
    li t0, PT_ROOT
    srli t0, t0, 12
    li t1, 0x80000000
    or t0, t0, t1
    csrw satp, t0
    sfence.vma zero, zero
    ret

/* --- Generic VirtIO-MMIO slot probe: a0 = device_id -> a0 = mmio_base or 0 --- */
virtio_probe:
    li t0, 0x10001000
    li t1, 0x10009000
    li t2, VIRTIO_MAGIC
    mv t3, a0
1:  bge t0, t1, 2f
    lw t4, MMIO_MAGIC(t0)
    bne t4, t2, 3f
    lw t4, MMIO_DEVICE_ID(t0)
    beq t4, t3, 4f
3:  li t5, 0x1000
    add t0, t0, t5
    j 1b
2:  li a0, 0
    ret
4:  mv a0, t0
    ret

/* --- VirtIO-Blk v2 Init (queue 0, size 8) --- */
blk_init_v2:
    mv t0, a0
    sw zero, MMIO_STATUS(t0)
    li t1, 1; sw t1, MMIO_STATUS(t0)        /* ACKNOWLEDGE */
    li t1, 3; sw t1, MMIO_STATUS(t0)        /* DRIVER */
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)
    li t1, 1; sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)                /* VIRTIO_F_VERSION_1 */
    li t1, 11; sw t1, MMIO_STATUS(t0)       /* FEATURES_OK */

    li t2, BLK_DESC; li t3, BLK_USED; li t4, 0x1000; add t3, t3, t4
1:  bge t2, t3, 2f; sw zero, 0(t2); addi t2, t2, 4; j 1b
2:
    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 8; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, BLK_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, BLK_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, BLK_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15; sw t1, MMIO_STATUS(t0)       /* DRIVER_OK */
    fence iorw, iorw
    ret

/* --- VirtIO-Net v2 Init (RX q0 with 4x2048B buffers, TX q1) --- */
net_init_v2:
    mv t0, a0
    sw zero, MMIO_STATUS(t0)
    li t1, 1; sw t1, MMIO_STATUS(t0)
    li t1, 3; sw t1, MMIO_STATUS(t0)
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)
    li t1, 1; sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)
    li t1, 11; sw t1, MMIO_STATUS(t0)

    li t2, NET_RX_DESC; li t3, NET_RX_USED; li t4, 0x1000; add t3, t3, t4
1:  bge t2, t3, 2f; sw zero, 0(t2); addi t2, t2, 4; j 1b
2:  li t2, NET_TX_DESC; li t3, NET_TX_USED; li t4, 0x1000; add t3, t3, t4
3:  bge t2, t3, 4f; sw zero, 0(t2); addi t2, t2, 4; j 3b
4:
    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 4; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, NET_RX_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, NET_RX_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, NET_RX_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 0
5:  li t2, 4; bge t1, t2, 6f
    slli t3, t1, 4; li t4, NET_RX_DESC; add t4, t4, t3
    slli t5, t1, 11; li t6, NET_RX_BUFS; add t6, t6, t5
    sw t6, 0(t4); sw zero, 4(t4)
    li t5, 2048; sw t5, 8(t4)
    li t5, 2; sh t5, 12(t4)
    sh zero, 14(t4)
    slli t3, t1, 1; li t4, NET_RX_AVAIL; add t4, t4, t3
    sh t1, 4(t4)
    addi t1, t1, 1; j 5b
6:  fence w, w
    li t4, NET_RX_AVAIL; li t1, 4; sh t1, 2(t4)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)

    li t1, 1; sw t1, MMIO_QUEUE_SEL(t0)
    li t1, 4; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, NET_TX_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, NET_TX_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, NET_TX_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)

    li t1, 15; sw t1, MMIO_STATUS(t0)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)
    ret

/* --- VirtIO-GPU v2 Init (controlq 0, size 8) --- */
gpu_init_v2:
    mv t0, a0
    sw zero, MMIO_STATUS(t0)
    li t1, 1; sw t1, MMIO_STATUS(t0)
    li t1, 3; sw t1, MMIO_STATUS(t0)
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)
    li t1, 1; sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)
    li t1, 11; sw t1, MMIO_STATUS(t0)

    li t2, GPU_DESC; li t3, GPU_USED; li t4, 0x1000; add t3, t3, t4
1:  bge t2, t3, 2f; sw zero, 0(t2); addi t2, t2, 4; j 1b
2:
    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 8; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, GPU_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, GPU_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, GPU_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15; sw t1, MMIO_STATUS(t0)
    la t2, gpu_avail_idx; sw zero, 0(t2)
    ret

/* --- VirtIO-Input v2 Init (eventq 0, 8x8B event buffers) --- */
input_init_v2:
    mv t0, a0
    li t2, INP_BASE_0
    li t3, 0x1000
    add t4, t2, t3          /* avail */
    add t5, t4, t3          /* used */
    add t6, t5, t3          /* evbuf */

    mv t1, t2
    li t3, 0x4000
    add t3, t2, t3
1:  bge t1, t3, 2f; sw zero, 0(t1); addi t1, t1, 4; j 1b
2:
    sw zero, MMIO_STATUS(t0)
    li t1, 1; sw t1, MMIO_STATUS(t0)
    li t1, 3; sw t1, MMIO_STATUS(t0)
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)
    li t1, 1; sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)
    li t1, 11; sw t1, MMIO_STATUS(t0)

    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 8; sw t1, MMIO_QUEUE_NUM(t0)
    sw t2, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    sw t4, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    sw t5, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)

    li t1, 0
3:  li t3, 8; bge t1, t3, 4f
    slli a2, t1, 4; add a2, t2, a2
    slli a3, t1, 3; add a3, t6, a3
    sw a3, 0(a2); sw zero, 4(a2)
    li a4, 8; sw a4, 8(a2)
    li a4, 2; sh a4, 12(a2)
    sh zero, 14(a2)
    slli a2, t1, 1; add a2, t4, a2
    sh t1, 4(a2)
    addi t1, t1, 1; j 3b
4:
    fence w, w
    li t1, 8; sh t1, 2(t4)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15; sw t1, MMIO_STATUS(t0)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)
    ret

/* --- VirtIO-GPU 2D command helpers --- */
gpu_clear_cmd:
    li t2, GPU_CMD_BUF
    li t3, 96
1:  beqz t3, 2f; sw zero, 0(t2); addi t2, t2, 4; addi t3, t3, -4; j 1b
2:  ret

gpu_send_cmd:
    mv t0, a0
    li t2, GPU_DESC
    li t3, GPU_CMD_BUF
    sw t3, 0(t2); sw zero, 4(t2); sw a1, 8(t2)
    li t4, 1; sh t4, 12(t2); sh t4, 14(t2)
    li t3, GPU_RESP_BUF
    sw t3, 16(t2); sw zero, 20(t2); li t4, 24; sw t4, 24(t2)
    li t4, 2; sh t4, 28(t2); sh zero, 30(t2)

    la t5, gpu_avail_idx
    lw t6, 0(t5)
    andi t3, t6, 7
    slli t3, t3, 1
    li t2, GPU_AVAIL
    add t2, t2, t3
    sh zero, 4(t2)
    fence w, w
    addi t6, t6, 1
    sw t6, 0(t5)
    li t2, GPU_AVAIL
    sh t6, 2(t2)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)

    li t2, GPU_USED
1:  lhu t3, 2(t2)
    bne t3, t6, 1b
    ret

gpu_create_2d:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call gpu_clear_cmd
    li t2, GPU_CMD_BUF
    li t3, GPU_CMD_RES_CREATE_2D; sw t3, 0(t2)
    li t3, 1; sw t3, 24(t2)
    li t3, GPU_FMT_B8G8R8A8; sw t3, 28(t2)
    li t3, FB_W; sw t3, 32(t2)
    li t3, FB_H; sw t3, 36(t2)
    lw a0, 0(sp); li a1, 40; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

gpu_attach_backing:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call gpu_clear_cmd
    li t2, GPU_CMD_BUF
    li t3, GPU_CMD_ATTACH_BACKING; sw t3, 0(t2)
    li t3, 1; sw t3, 24(t2); sw t3, 28(t2)
    li t3, FB_BASE; sw t3, 32(t2); sw zero, 36(t2)
    li t3, FB_BYTES; sw t3, 40(t2); sw zero, 44(t2)
    lw a0, 0(sp); li a1, 48; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

gpu_set_scanout:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call gpu_clear_cmd
    li t2, GPU_CMD_BUF
    li t3, GPU_CMD_SET_SCANOUT; sw t3, 0(t2)
    li t3, FB_W; sw t3, 32(t2); li t3, FB_H; sw t3, 36(t2)
    sw zero, 40(t2); li t3, 1; sw t3, 44(t2)
    lw a0, 0(sp); li a1, 48; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

gpu_transfer_and_flush:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call gpu_clear_cmd
    li t2, GPU_CMD_BUF
    li t3, GPU_CMD_TRANSFER_HOST; sw t3, 0(t2)
    li t3, FB_W; sw t3, 32(t2); li t3, FB_H; sw t3, 36(t2)
    li t3, 1; sw t3, 48(t2)
    lw a0, 0(sp); li a1, 56; call gpu_send_cmd
    call gpu_clear_cmd
    li t2, GPU_CMD_BUF
    li t3, GPU_CMD_RES_FLUSH; sw t3, 0(t2)
    li t3, FB_W; sw t3, 32(t2); li t3, FB_H; sw t3, 36(t2)
    li t3, 1; sw t3, 40(t2)
    lw a0, 0(sp); li a1, 48; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

/* --- Render 640x480 BGRA32 status banner rectangle into FB_BASE --- */
fb_draw_banner:
    /* Fill background: dark slate (0xFF1E140F) */
    li t0, FB_BASE
    li t1, FB_BYTES
    add t1, t0, t1
    li t2, 0xFF1E140F
1:  bge t0, t1, 2f
    sw t2, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    /* Draw status banner rectangle: x=80..559, y=160..319 */
    li t0, 160              /* y */
    li t1, 320              /* y_end */
    li s0, 0xFF2B2014       /* inner panel color */
    li s1, 0xFF40D060       /* emerald border color */
    li s2, 0xFFFFA020       /* top accent bar (y=164..179) */
y_loop:
    bge t0, t1, draw_done
    li t2, FB_W
    mul t3, t0, t2          /* y * 640 */
    li t4, 80               /* x_start */
    li t5, 560              /* x_end */
x_loop:
    bge t4, t5, x_done
    add t6, t3, t4
    slli t6, t6, 2
    li a1, FB_BASE
    add a1, a1, t6

    /* Choose pixel color: 4px border, 16px accent bar, or inner panel */
    li a2, 164; blt t0, a2, use_border
    li a2, 316; bge t0, a2, use_border
    li a2, 84;  blt t4, a2, use_border
    li a2, 556; bge t4, a2, use_border
    li a2, 180; blt t0, a2, use_accent
    sw s0, 0(a1)
    j x_next
use_border:
    sw s1, 0(a1)
    j x_next
use_accent:
    sw s2, 0(a1)
x_next:
    addi t4, t4, 1
    j x_loop
x_done:
    addi t0, t0, 1
    j y_loop
draw_done:
    ret

/* --- NS16550 UART MMIO output --- */
uart_putc:
    li t0, UART_BASE; sb a0, 0(t0); ret

uart_puts:
    addi sp, sp, -8; sw ra, 4(sp); sw s0, 0(sp); mv s0, a0
1:  lbu a0, 0(s0); beqz a0, 2f; call uart_putc; addi s0, s0, 1; j 1b
2:  lw s0, 0(sp); lw ra, 4(sp); addi sp, sp, 8; ret

.section .bss
.align 4
gpu_avail_idx: .space 4

.section .rodata
msg_boot:     .asciz "DitOS Unified RV32 Kernel: booting bare-metal (zero Linux, zero libc)...\r\n"
msg_mmu_on:   .asciz "[ok] Sv32 MMU enabled (satp.MODE=1, identity megapages + sfence.vma)\r\n"
msg_mmu_ok:   .asciz "[ok] pure-Dit os_mmu_hw.dt verified under active Sv32 paging (dit_f2, dit_f5)\r\n"
msg_mmu_fail: .asciz "[FAIL] pure-Dit os_mmu_hw.dt check failed\r\n"
msg_blk_ok:   .asciz "[ok] virtio-blk-device (ID=2) probed & initialized\r\n"
msg_blk_fail: .asciz "[FAIL] virtio-blk-device (ID=2) not found\r\n"
msg_net_ok:   .asciz "[ok] virtio-net-device (ID=1) probed & initialized\r\n"
msg_net_fail: .asciz "[FAIL] virtio-net-device (ID=1) not found\r\n"
msg_gpu_ok:   .asciz "[ok] virtio-gpu-device (ID=16) probed & initialized\r\n"
msg_gpu_fail: .asciz "[FAIL] virtio-gpu-device (ID=16) not found\r\n"
msg_inp_ok:   .asciz "[ok] virtio-input-device (ID=18) probed & initialized\r\n"
msg_inp_fail: .asciz "[FAIL] virtio-input-device (ID=18) not found\r\n"
msg_fb_ok:    .asciz "[ok] virtio-gpu 640x480 status banner flushed to scanout 0\r\n"
msg_ready:    .asciz "UNIFIED_READY\r\n"
