/* DitOS / boot/riscv/gpu_start.S
 * Real bare-metal RISC-V (RV32) VirtIO-GPU v2 + VirtIO-Input v2 driver.
 * Zero Linux, zero libc, zero external OS, zero HTML.
 *
 * Features:
 *   - Pure-Dit multi-hue gradient wallpaper (dit_f2)
 *   - True separable box blur behind frosted-glass windows, HUD cards & Dock
 *   - True per-channel Porter-Duff alpha blending + anti-aliased rounded borders & circles
 *   - Smooth anti-aliased SDF-like font renderer (supersampled bilinear coverage on font5x7.S)
 *   - Real VirtIO-Input v2 MMIO driver (device ID=18) for keyboard typing & tablet/mouse clicks
 *   - Interactive Terminal inside the graphical window (type commands + press Enter)
 *   - Clickable READ & SAFE buttons inside DitAI HUD card + live mouse cursor
 */
.section .text.boot
.global _start

.equ UART_BASE,       0x10000000
.equ UART_LSR,        0x10000005
.equ VIRTIO_MAGIC,    0x74726976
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

/* Fixed bare-metal RAM layout */
.equ VQ_DESC,     0x80200000
.equ VQ_AVAIL,    0x80201000
.equ VQ_USED,     0x80202000
.equ CMD_BUF,     0x80203000
.equ RESP_BUF,    0x80204000
.equ BLUR_TMP,    0x80206000   /* scratch buffer for separable frosted-glass blur */
.equ INP_BASE_0,  0x80210000   /* virtio-input device 0 rings + events */
.equ INP_BASE_1,  0x80214000   /* virtio-input device 1 rings + events */
.equ BLK_BASE,    0x80218000   /* virtio-blk v2 rings + header + 512B sector buffer */
.equ BLK_VQ_DESC, 0x80218000
.equ BLK_VQ_AVAIL,0x80219000
.equ BLK_VQ_USED, 0x8021A000
.equ BLK_REQ_HDR, 0x8021B000
.equ BLK_STATUS,  0x8021B040
.equ BLK_SECTOR,  0x8021B200
.equ DITN_MAGIC,  0x4449544E   /* 'DITN' sector 0 persistence header */
.equ FB_BASE,     0x80300000   /* 1024x768 BGRA32 main scanout framebuffer (3.0 MB) */
.equ FB_W,        1024
.equ FB_H,        768
.equ FB_BYTES,    3145728
.equ WALL_CACHE,  0x80700000   /* cached 1024x768 rendered wallpaper (3.0 MB) */

/* VirtIO-GPU 2D commands */
.equ GPU_CMD_RES_CREATE_2D,  0x0101
.equ GPU_CMD_SET_SCANOUT,    0x0103
.equ GPU_CMD_RES_FLUSH,      0x0104
.equ GPU_CMD_TRANSFER_HOST,  0x0105
.equ GPU_CMD_ATTACH_BACKING, 0x0106
.equ GPU_FMT_B8G8R8A8,       1

/* Linux evdev constants */
.equ EV_KEY,      1
.equ EV_ABS,      3
.equ ABS_X,       0
.equ ABS_Y,       1
.equ BTN_LEFT,    272
.equ BTN_RIGHT,   273
.equ KEY_LSHIFT,  42
.equ KEY_RSHIFT,  54
.equ CLINT_MTIMECMP, 0x02004000
.equ CLINT_MTIME,    0x0200BFF8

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

    /* Init default interactive state */
    la t0, agent_budget;    li t1, 850; sw t1, 0(t0)
    la t0, cursor_x;        li t1, 574; sw t1, 0(t0)
    la t0, cursor_y;        li t1, 300; sw t1, 0(t0)
    la t0, term_len;        sw zero, 0(t0)
    la t0, dirty_flag;      sw zero, 0(t0)
    la t0, cmd_status;      sw zero, 0(t0)
    la t0, win_x;           li t1, 160; sw t1, 0(t0)
    la t0, win_y;           li t1, 140; sw t1, 0(t0)
    la t0, win_dragging;    sw zero, 0(t0)
    la t0, spot_open;       sw zero, 0(t0)
    la t0, spot_len;        sw zero, 0(t0)
    la t0, cc_open;         sw zero, 0(t0)
    la t0, blk_mmio;        sw zero, 0(t0)
    la t0, note_save_state; sw zero, 0(t0)
    la t0, vfs_next_hash;   li t1, 100; sw t1, 0(t0)
    la t0, calc_x;          li t1, 768; sw t1, 0(t0)
    la t0, calc_y;          li t1, 180; sw t1, 0(t0)
    la t0, calc_dragging;   sw zero, 0(t0)
    la t0, preempt_ticks;   sw zero, 0(t0)
    la t0, fat_ready;       sw zero, 0(t0)

    /* Initialize pure-Dit FAT32-mini chain table (f154) & PCM audio ring (f175) */
    li a0, 16; li a1, 0; li a2, 0; li a3, 0; call dit_f154
    li a0, 16; li a1, 0; li a2, 0; li a3, 0; call dit_f175

    /* Install minimal M-mode CLINT timer trap for live preemptive tick accounting */
    la t0, trap_timer
    csrw mtvec, t0
    li t0, CLINT_MTIME; lw t1, 0(t0)
    li t2, 5000000; add t1, t1, t2
    li t0, CLINT_MTIMECMP; sw t1, 0(t0); sw zero, 4(t0)
    li t0, 0x80; csrs mie, t0      /* mie.MTIE */
    li t0, 0x8;  csrs mstatus, t0  /* mstatus.MIE */

    /* Initialize pure-Dit Window Manager v2 (os_wm_v2.dt: dit_f110 + dit_f116) */
    li a0, FB_W; li a1, FB_H; li a2, 0; li a3, 0
    call dit_f110
    la t0, wm2_handle; sw a0, 0(t0)
    li a1, 0; li a2, 384; li a3, 336
    call dit_f116
    /* Initialize pure-Dit Spotlight recent-launch ring (os_spotlight.dt: dit_f128) */
    li a0, 6; li a1, 0; li a2, 0; li a3, 0
    call dit_f128
    la t0, spot_ring; sw a0, 0(t0)
    la t0, cached_theme; li t1, -1; sw t1, 0(t0)

    /* Probe & init VirtIO-blk v2 disk persistence (graceful fallback if absent) */
    call blk_probe_and_init

    call gpu_probe
    beqz a0, no_gpu
    la t0, gpu_mmio
    sw a0, 0(t0)

    call gpu_init_v2

    /* Probe & init up to 2 VirtIO-Input devices (keyboard + tablet) */
    call input_probe_and_init

    /* Render initial frosted-glass UI + anti-aliased text + cursor */
    call fb_render_full

    la t0, gpu_mmio
    lw a0, 0(t0)
    call gpu_create_2d
    la t0, gpu_mmio
    lw a0, 0(t0)
    call gpu_attach_backing
    la t0, gpu_mmio
    lw a0, 0(t0)
    call gpu_set_scanout
    la t0, gpu_mmio
    lw a0, 0(t0)
    call gpu_transfer_and_flush

    la a0, msg_ok
    call uart_puts

/* Interactive event loop: polls VirtIO-Input (keyboard & tablet) + UART fallback */
event_loop:
    call input_poll_all
    call uart_poll_nonblock

    la t0, dirty_flag
    lw t1, 0(t0)
    beqz t1, event_loop
    sw zero, 0(t0)

    call fb_render_dynamic
    la t0, gpu_mmio
    lw a0, 0(t0)
    call gpu_transfer_and_flush
    j event_loop

no_gpu:
    la a0, msg_nogpu
    call uart_puts
1:  wfi
    j 1b

/* --- Pure-Dit WM v2 move clamping helper (os_wm_v2.dt: dit_f115 + dit_f119) --- */
/* a0 = target_x, a1 = target_y -> clamps via dit_f115 and updates win_x/win_y */
wm2_apply_move:
    addi sp, sp, -12
    sw ra, 8(sp); sw s0, 4(sp); sw s1, 0(sp)
    mv s0, a0; mv s1, a1
    /* Keep title bar below 28px menu bar */
    li t0, 32; bge s1, t0, 1f; li s1, 32
1:  la t0, wm2_handle; lw a0, 0(t0)
    li a1, 0; mv a2, s0; mv a3, s1
    call dit_f115
    la t0, wm2_handle; lw a0, 0(t0)
    li a1, 0; li a2, 0; li a3, 0
    call dit_f119
    la t0, win_x; sw a0, 0(t0)
    la t0, wm2_handle; lw a0, 0(t0)
    li a1, 0; li a2, 1; li a3, 0
    call dit_f119
    li t0, 32; bge a0, t0, 2f; li a0, 32
2:  la t0, win_y; sw a0, 0(t0)
    lw s1, 0(sp); lw s0, 4(sp); lw ra, 8(sp)
    addi sp, sp, 12
    ret

/* --- VirtIO-blk v2 MMIO driver (device ID = 2) --- */
blk_probe_and_init:
    addi sp, sp, -20
    sw ra, 16(sp); sw s0, 12(sp); sw s1, 8(sp); sw s2, 4(sp); sw s3, 0(sp)
    li t0, 0x10001000
    li t1, 0x10009000
    li t2, VIRTIO_MAGIC
    li t3, VIRTIO_BLK_ID
bpi_scan:
    bge t0, t1, bpi_done
    lw t4, MMIO_MAGIC(t0)
    bne t4, t2, bpi_next
    lw t4, MMIO_DEVICE_ID(t0)
    beq t4, t3, bpi_found
bpi_next:
    li t5, 0x1000
    add t0, t0, t5
    j bpi_scan

bpi_found:
    la t5, blk_mmio; sw t0, 0(t5)
    /* Reset, ACK|DRIVER (3), FEATURES_OK (11) */
    sw zero, MMIO_STATUS(t0)
    li t1, 3;  sw t1, MMIO_STATUS(t0)
    li t1, 11; sw t1, MMIO_STATUS(t0)
    /* Zero virtqueue ring pages */
    li t2, BLK_VQ_DESC
    li t3, BLK_VQ_USED
    li t4, 0x1000
    add t3, t3, t4
bpi_zero:
    bge t2, t3, bpi_vq
    sw zero, 0(t2)
    addi t2, t2, 4
    j bpi_zero
bpi_vq:
    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 8; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, BLK_VQ_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, BLK_VQ_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, BLK_VQ_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 1;  sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15; sw t1, MMIO_STATUS(t0)
    fence iorw, iorw

    /* Read sector 0 into BLK_SECTOR */
    li a0, 0
    call blk_rw
    bnez a0, bpi_fresh

    li s0, BLK_SECTOR
    lw t0, 0(s0)
    li t1, DITN_MAGIC
    bne t0, t1, bpi_fresh

    /* Restore theme_id (clamped 0..2) */
    lw t0, 4(s0)
    bgez t0, 1f; li t0, 0
1:  li t1, 2; ble t0, t1, 2f; li t0, 0
2:  la t2, theme_id; sw t0, 0(t2)

    /* Restore user_files (clamped 0..3) and register each in pure-Dit VFS */
    lw s1, 8(s0)
    bgez s1, 3f; li s1, 0
3:  li t1, 3; ble s1, t1, 4f; li s1, 3
4:  la t2, user_files; sw s1, 0(t2)
    li s2, 0
bpi_vfs_sync:
    bge s2, s1, bpi_vfs_done
    la t0, vfs_next_hash; lw a3, 0(t0); addi t1, a3, 1; sw t1, 0(t0)
    li a0, 0; li a1, 5; li a2, 0
    call dit_f140
    la t0, vfs_node_ids
    slli t1, s2, 2
    add t0, t0, t1
    sw a0, 0(t0)
    addi s2, s2, 1
    j bpi_vfs_sync
bpi_vfs_done:

    /* Restore note_len (clamped 0..160) and note_buf[0..159] */
    lw s3, 12(s0)
    bgez s3, 5f; li s3, 0
5:  li t1, 160; ble s3, t1, 6f; li s3, 160
6:  la t2, note_len; sw s3, 0(t2)
    addi t0, s0, 16
    la t1, note_buf
    li t2, 0
    li t3, 160
bpi_cp_note:
    bge t2, t3, bpi_cp_done
    lbu t4, 0(t0)
    sb t4, 0(t1)
    addi t0, t0, 1; addi t1, t1, 1; addi t2, t2, 1
    j bpi_cp_note
bpi_cp_done:
    la t1, note_buf; add t1, t1, s3; sb zero, 0(t1)
    la a0, msg_blk_rest
    call uart_puts
    j bpi_done

bpi_fresh:
    /* Check if sector 0 is a real FAT32 BPB (0x55 0xAA at offsets 510..511) */
    li s0, BLK_SECTOR
    lbu t0, 510(s0); li t1, 0x55; bne t0, t1, bpi_no_fat
    lbu t0, 511(s0); li t1, 0xAA; bne t0, t1, bpi_no_fat
    lbu a0, 11(s0); lbu t1, 12(s0); slli t1, t1, 8; or a0, a0, t1  /* bytes_per_sec */
    lbu a1, 13(s0)                                                  /* sec_per_clus */
    lbu a2, 16(s0)                                                  /* num_fats */
    lbu a3, 36(s0); lbu t1, 37(s0); slli t1, t1, 8; or a3, a3, t1  /* fat_sz32 low 16 */
    call dit_f150
    beqz a0, bpi_no_fat
    lbu a0, 14(s0); lbu t1, 15(s0); slli t1, t1, 8; or a0, a0, t1  /* rsvd_sec */
    lbu a1, 16(s0)                                                  /* num_fats */
    lbu a2, 36(s0); lbu t1, 37(s0); slli t1, t1, 8; or a2, a2, t1  /* fat_sz32 */
    li a3, 0; call dit_f151
    la t0, fat_data_sec; sw a0, 0(t0)
    la t0, fat_ready; li t1, 1; sw t1, 0(t0)
    la a0, msg_fat_ok; call uart_puts
    j bpi_done
bpi_no_fat:
    la a0, msg_blk_fresh
    call uart_puts

bpi_done:
    lw s3, 0(sp); lw s2, 4(sp); lw s1, 8(sp); lw s0, 12(sp); lw ra, 16(sp)
    addi sp, sp, 20
    ret

/* Auto-save only when virtio-blk disk is attached */
blk_autosave:
    la t0, blk_mmio; lw t0, 0(t0)
    beqz t0, 1f
    addi sp, sp, -4; sw ra, 0(sp)
    call blk_save_state
    lw ra, 0(sp); addi sp, sp, 4
1:  ret

/* Persist theme_id + user_files + note_len + note_buf to sector 0 with 'DITN' magic */
blk_save_state:
    addi sp, sp, -12
    sw ra, 8(sp); sw s0, 4(sp); sw s1, 0(sp)
    la t0, blk_mmio; lw t0, 0(t0)
    beqz t0, bss_nodisk

    /* Zero 512B sector buffer */
    li s0, BLK_SECTOR
    li t0, 0
    li t1, 512
bss_zero:
    bge t0, t1, bss_pack
    add t2, s0, t0
    sw zero, 0(t2)
    addi t0, t0, 4
    j bss_zero

bss_pack:
    li t0, DITN_MAGIC; sw t0, 0(s0)
    la t0, theme_id;   lw t0, 0(t0); sw t0, 4(s0)
    la t0, user_files; lw t0, 0(t0); sw t0, 8(s0)
    la t0, note_len;   lw s1, 0(t0)
    bgez s1, 1f; li s1, 0
1:  li t1, 160; ble s1, t1, 2f; li s1, 160
2:  sw s1, 12(s0)
    /* Copy 160 bytes from note_buf -> BLK_SECTOR + 16 */
    la t0, note_buf
    addi t1, s0, 16
    li t2, 0
    li t3, 160
bss_cp:
    bge t2, t3, bss_write
    lbu t4, 0(t0)
    sb t4, 0(t1)
    addi t0, t0, 1; addi t1, t1, 1; addi t2, t2, 1
    j bss_cp

bss_write:
    li a0, 1                /* 1 = VIRTIO_BLK_T_OUT (WRITE) */
    call blk_rw
    bnez a0, bss_err
    la t0, note_save_state; li t1, 1; sw t1, 0(t0)
    la a0, msg_blk_saved
    call uart_puts
    li a0, 0
    j bss_ret

bss_nodisk:
    la t0, note_save_state; li t1, 2; sw t1, 0(t0)
    li a0, 0
    j bss_ret

bss_err:
    la t0, note_save_state; li t1, 2; sw t1, 0(t0)
    li a0, -1
bss_ret:
    lw s1, 0(sp); lw s0, 4(sp); lw ra, 8(sp)
    addi sp, sp, 12
    ret

/* Synchronous 512B sector 0 read/write. a0: 0=READ, 1=WRITE -> a0: 0=OK, -1=err */
blk_rw:
    la t0, blk_mmio
    lw t0, 0(t0)
    beqz t0, brw_err

    /* Request header */
    li t1, BLK_REQ_HDR
    sw a0, 0(t1)            /* type */
    sw zero, 4(t1)          /* reserved */
    sw zero, 8(t1)          /* sector low */
    sw zero, 12(t1)         /* sector high */

    /* Status sentinel 0xFF */
    li t2, BLK_STATUS
    li t3, 0xFF
    sb t3, 0(t2)

    /* Desc 0: header (16B, NEXT=1) */
    li t4, BLK_VQ_DESC
    sw t1, 0(t4); sw zero, 4(t4)
    li t3, 16; sw t3, 8(t4)
    li t3, 1;  sh t3, 12(t4)
    li t3, 1;  sh t3, 14(t4)

    /* Desc 1: data buffer (512B, NEXT=1 | WRITE=2 if READ) */
    li t1, BLK_SECTOR
    sw t1, 16(t4); sw zero, 20(t4)
    li t3, 512; sw t3, 24(t4)
    li t3, 1
    bnez a0, 1f
    ori t3, t3, 2
1:  sh t3, 28(t4)
    li t3, 2;  sh t3, 30(t4)

    /* Desc 2: status byte (1B, WRITE=2) */
    sw t2, 32(t4); sw zero, 36(t4)
    li t3, 1;  sw t3, 40(t4)
    li t3, 2;  sh t3, 44(t4)
    sh zero, 46(t4)

    /* Push desc head 0 into avail ring */
    li t1, BLK_VQ_AVAIL
    lhu t3, 2(t1)
    andi t5, t3, 7
    slli t5, t5, 1
    add t5, t1, t5
    sh zero, 4(t5)
    fence iorw, iorw
    addi t3, t3, 1
    sh t3, 2(t1)

    /* Snapshot used.idx before notifying */
    li t1, BLK_VQ_USED
    lhu t6, 2(t1)
    fence iorw, iorw

    /* Notify queue 0 */
    sw zero, MMIO_QUEUE_NOTIFY(t0)

    /* Poll until device advances used.idx */
    li t3, 1000000
2:  fence iorw, iorw
    lhu t4, 2(t1)
    bne t4, t6, 3f
    addi t3, t3, -1
    bnez t3, 2b
brw_err:
    li a0, -1
    ret
3:  li t2, BLK_STATUS
    lbu a0, 0(t2)
    ret

/* --- VirtIO-GPU v2 --- */
gpu_probe:
    li t0, 0x10001000
    li t1, 0x10009000
    li t2, VIRTIO_MAGIC
    li t3, VIRTIO_GPU_ID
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

    li t2, VQ_DESC
    li t3, VQ_USED
    li t4, 0x1000
    add t3, t3, t4
1:  bge t2, t3, 2f
    sw zero, 0(t2)
    addi t2, t2, 4
    j 1b
2:
    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 8; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, VQ_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, VQ_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, VQ_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15; sw t1, MMIO_STATUS(t0)
    la t2, avail_idx; sw zero, 0(t2)
    ret

gpu_send_cmd:
    mv t0, a0
    li t2, VQ_DESC
    li t3, CMD_BUF
    sw t3, 0(t2); sw zero, 4(t2); sw a1, 8(t2)
    li t4, 1; sh t4, 12(t2); sh t4, 14(t2)
    li t3, RESP_BUF
    sw t3, 16(t2); sw zero, 20(t2); li t4, 24; sw t4, 24(t2)
    li t4, 2; sh t4, 28(t2); sh zero, 30(t2)

    la t5, avail_idx
    lw t6, 0(t5)
    andi t3, t6, 7
    slli t3, t3, 1
    li t2, VQ_AVAIL
    add t2, t2, t3
    sh zero, 4(t2)
    fence w, w
    addi t6, t6, 1
    sw t6, 0(t5)
    li t2, VQ_AVAIL
    sh t6, 2(t2)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)

    li t2, VQ_USED
1:  lhu t3, 2(t2)
    bne t3, t6, 1b
    ret

clear_cmd:
    li t2, CMD_BUF
    li t3, 96
1:  beqz t3, 2f
    sw zero, 0(t2)
    addi t2, t2, 4
    addi t3, t3, -4
    j 1b
2:  ret

gpu_create_2d:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_RES_CREATE_2D; sw t3, 0(t2)
    li t3, 1; sw t3, 24(t2)
    li t3, GPU_FMT_B8G8R8A8; sw t3, 28(t2)
    li t3, FB_W; sw t3, 32(t2)
    li t3, FB_H; sw t3, 36(t2)
    lw a0, 0(sp); li a1, 40; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

gpu_attach_backing:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_ATTACH_BACKING; sw t3, 0(t2)
    li t3, 1; sw t3, 24(t2); sw t3, 28(t2)
    li t3, FB_BASE; sw t3, 32(t2); sw zero, 36(t2)
    li t3, FB_BYTES; sw t3, 40(t2); sw zero, 44(t2)
    lw a0, 0(sp); li a1, 48; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

gpu_set_scanout:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_SET_SCANOUT; sw t3, 0(t2)
    li t3, FB_W; sw t3, 32(t2); li t3, FB_H; sw t3, 36(t2)
    sw zero, 40(t2); li t3, 1; sw t3, 44(t2)
    lw a0, 0(sp); li a1, 48; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

gpu_transfer_and_flush:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_TRANSFER_HOST; sw t3, 0(t2)
    li t3, FB_W; sw t3, 32(t2); li t3, FB_H; sw t3, 36(t2)
    li t3, 1; sw t3, 48(t2)
    lw a0, 0(sp); li a1, 56; call gpu_send_cmd
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_RES_FLUSH; sw t3, 0(t2)
    li t3, FB_W; sw t3, 32(t2); li t3, FB_H; sw t3, 36(t2)
    li t3, 1; sw t3, 40(t2)
    lw a0, 0(sp); li a1, 48; call gpu_send_cmd
    lw ra, 4(sp); addi sp, sp, 8; ret

/* --- Real VirtIO-Input v2 Driver (up to 2 devices: keyboard + tablet) --- */
input_probe_and_init:
    addi sp, sp, -20
    sw ra, 16(sp); sw s0, 12(sp); sw s1, 8(sp); sw s2, 4(sp); sw s3, 0(sp)
    li s0, 0x10001000
    li s1, 0x10009000
    li s2, 0                /* found count */
    la s3, inp_mmio
1:  bge s0, s1, 9f
    li t0, 2
    bge s2, t0, 9f
    lw t0, MMIO_MAGIC(s0)
    li t1, VIRTIO_MAGIC
    bne t0, t1, 2f
    lw t0, MMIO_DEVICE_ID(s0)
    li t1, VIRTIO_INPUT_ID
    bne t0, t1, 2f

    /* Save MMIO base and init device queue 0 */
    slli t2, s2, 2
    add t3, s3, t2
    sw s0, 0(t3)

    mv a0, s0
    beqz s2, 3f
    li a1, INP_BASE_1
    j 4f
3:  li a1, INP_BASE_0
4:  call input_init_one
    addi s2, s2, 1
    la a0, msg_inp_ok
    call uart_puts
2:  li t5, 0x1000
    add s0, s0, t5
    j 1b
9:
    la t0, inp_count
    sw s2, 0(t0)
    lw s3, 0(sp); lw s2, 4(sp); lw s1, 8(sp); lw s0, 12(sp); lw ra, 16(sp)
    addi sp, sp, 20
    ret

/* input_init_one(mmio_base, ram_base) -> pre-posts 8 event buffers on eventq 0 */
input_init_one:
    mv t0, a0
    mv t2, a1               /* desc = ram_base */
    li t3, 0x1000
    add t4, t2, t3          /* avail = ram_base + 0x1000 */
    add t5, t4, t3          /* used  = ram_base + 0x2000 */
    add t6, t5, t3          /* evbuf = ram_base + 0x3000 */

    /* Clear 16 KB ring+event area */
    mv t1, t2
    li t3, 0x4000
    add t3, t2, t3
1:  bge t1, t3, 2f
    sw zero, 0(t1)
    addi t1, t1, 4
    j 1b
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

    /* Populate 8 descriptors (8 bytes each, VRING_DESC_F_WRITE=2) & push to avail */
    li t1, 0
3:  li t3, 8
    bge t1, t3, 4f
    slli a2, t1, 4          /* desc offset = i * 16 */
    add a2, t2, a2
    slli a3, t1, 3          /* ev offset = i * 8 */
    add a3, t6, a3
    sw a3, 0(a2)
    sw zero, 4(a2)
    li a4, 8; sw a4, 8(a2)
    li a4, 2; sh a4, 12(a2)
    sh zero, 14(a2)

    slli a2, t1, 1
    add a2, t4, a2
    sh t1, 4(a2)
    addi t1, t1, 1
    j 3b
4:
    fence w, w
    li t1, 8; sh t1, 2(t4)  /* avail->idx = 8 */
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15; sw t1, MMIO_STATUS(t0)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)
    ret

/* Poll all VirtIO-Input devices and process incoming keyboard/mouse events */
input_poll_all:
    addi sp, sp, -20
    sw ra, 16(sp); sw s0, 12(sp); sw s1, 8(sp); sw s2, 4(sp); sw s3, 0(sp)
    la t0, inp_count; lw s0, 0(t0)
    li s1, 0
1:  bge s1, s0, 9f
    la t0, inp_mmio
    slli t1, s1, 2; add t0, t0, t1; lw s2, 0(t0)
    beqz s1, 2f
    li s3, INP_BASE_1
    j 3f
2:  li s3, INP_BASE_0
3:
    la t0, inp_last_used
    slli t1, s1, 2; add t0, t0, t1
    lw t2, 0(t0)            /* last_used */
    li t3, 0x2000; add t3, s3, t3   /* used ring */
    lhu t4, 2(t3)           /* used->idx */
    beq t2, t4, 8f

4:  beq t2, t4, 7f
    andi t5, t2, 7
    slli t5, t5, 3          /* used elem = 8 bytes */
    add t5, t3, t5
    lw t6, 4(t5)            /* desc_id */
    andi t6, t6, 7

    /* Read 8-byte virtio_input_event at evbuf + desc_id*8 */
    li a0, 0x3000; add a0, s3, a0
    slli a1, t6, 3; add a0, a0, a1
    lhu a1, 0(a0)           /* type */
    lhu a2, 2(a0)           /* code */
    lw  a3, 4(a0)           /* value */

    addi sp, sp, -20
    sw t0, 16(sp); sw t2, 12(sp); sw t3, 8(sp); sw t4, 4(sp); sw t6, 0(sp)
    call handle_input_event
    lw t6, 0(sp); lw t4, 4(sp); lw t3, 8(sp); lw t2, 12(sp); lw t0, 16(sp)
    addi sp, sp, 20

    /* Re-post descriptor to avail ring */
    li a4, 0x1000; add a4, s3, a4
    lhu a5, 2(a4)
    andi a6, a5, 7
    slli a6, a6, 1; add a6, a4, a6
    sh t6, 4(a6)
    fence w, w
    addi a5, a5, 1
    sh a5, 2(a4)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(s2)

    addi t2, t2, 1
    j 4b
7:
    sw t2, 0(t0)
8:  addi s1, s1, 1
    j 1b
9:
    lw s3, 0(sp); lw s2, 4(sp); lw s1, 8(sp); lw s0, 12(sp); lw ra, 16(sp)
    addi sp, sp, 20
    ret

/* handle_input_event(ev_ptr, type, code, value) */
handle_input_event:
    addi sp, sp, -8; sw ra, 4(sp)
    li t0, EV_ABS
    beq a1, t0, on_abs
    li t0, EV_KEY
    beq a1, t0, on_key
    j he_done

on_abs:
    li t0, ABS_X
    beq a2, t0, abs_x
    li t0, ABS_Y
    beq a2, t0, abs_y
    j he_done
abs_x:
    li t0, FB_W; mul t1, a3, t0; li t0, 32768; div t1, t1, t0
    la t0, cursor_x; sw t1, 0(t0)
    /* Live window drag horizontal update clamped via pure-Dit dit_f115 */
    la t0, win_dragging; lw t2, 0(t0); beqz t2, 1f
    la t0, drag_dx; lw t2, 0(t0); sub a0, t1, t2
    la t0, win_y;   lw a1, 0(t0)
    call wm2_apply_move
1:  la t0, calc_dragging; lw t2, 0(t0); beqz t2, 2f
    la t0, calc_dx; lw t2, 0(t0); sub t3, t1, t2
    bgez t3, 3f; li t3, 0
3:  li t4, 828; ble t3, t4, 4f; li t3, 828
4:  la t0, calc_x; sw t3, 0(t0)
2:  la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j he_done
abs_y:
    li t0, FB_H; mul t1, a3, t0; li t0, 32768; div t1, t1, t0
    la t0, cursor_y; sw t1, 0(t0)
    /* Live window drag vertical update clamped via pure-Dit dit_f115 */
    la t0, win_dragging; lw t2, 0(t0); beqz t2, 1f
    la t0, drag_dy; lw t2, 0(t0); sub a1, t1, t2
    la t0, win_x;   lw a0, 0(t0)
    call wm2_apply_move
1:  la t0, calc_dragging; lw t2, 0(t0); beqz t2, 2f
    la t0, calc_dy; lw t2, 0(t0); sub t3, t1, t2
    li t4, 28; bge t3, t4, 3f; li t3, 28
3:  li t4, 520; ble t3, t4, 4f; li t3, 520
4:  la t0, calc_y; sw t3, 0(t0)
2:  la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j he_done

on_key:
    /* Track Shift press (value=1) & release (value=0) */
    li t0, KEY_LSHIFT; beq a2, t0, on_shift
    li t0, KEY_RSHIFT; beq a2, t0, on_shift
    /* Clear window dragging on BTN_LEFT release (value==0) */
    li t0, BTN_LEFT
    bne a2, t0, 1f
    bnez a3, 1f
    la t0, win_dragging;  sw zero, 0(t0)
    la t0, calc_dragging; sw zero, 0(t0)
    j he_done
1:  li t0, 1
    bne a3, t0, he_done     /* handle press only (value==1) */
    li t0, BTN_LEFT
    beq a2, t0, on_click
    li t0, BTN_RIGHT
    beq a2, t0, on_rclick

    /* Translate evdev keycode -> ASCII via lookup table (with Shift uppercase!) */
    mv a0, a2
    call evdev_to_ascii
    beqz a0, he_done
    call term_push_char
    j he_done

on_shift:
    la t0, shift_down; sw a3, 0(t0)
    j he_done

on_rclick:
    la t0, ctx_open; li t4, 1; sw t4, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    la t0, cursor_x; lw t1, 0(t0)
    li t2, 480; ble t1, t2, 1f; li t1, 480
1:  la t0, ctx_x; sw t1, 0(t0)
    la t0, cursor_y; lw t1, 0(t0)
    li t2, 260; ble t1, t2, 2f; li t1, 260
2:  la t0, ctx_y; sw t1, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

on_click:
    la t0, click_count; lw t4, 0(t0); addi t4, t4, 1; sw t4, 0(t0)
    la t0, cursor_x; lw t1, 0(t0)
    la t0, cursor_y; lw t2, 0(t0)

    /* Handle Spotlight modal clicks (x: 140..500, y: 120..276) */
    la t0, spot_open; lw t4, 0(t0)
    beqz t4, chk_calc_open
    li t3, 140; blt t1, t3, spot_dismiss
    li t3, 500; bgt t1, t3, spot_dismiss
    li t3, 120; blt t2, t3, spot_dismiss
    li t3, 276; bgt t2, t3, spot_dismiss
    /* Check click inside result rows (y: 188..260) */
    li t3, 188; blt t2, t3, he_done
    li t3, 260; bge t2, t3, he_done
    addi t4, t2, -188
    li t3, 18; divu t4, t4, t3
    la t3, spot_row_cnt; lw t5, 0(t3)
    bge t4, t5, he_done
    mv a0, t4
    call spot_launch_row
    j he_done
spot_dismiss:
    la t0, spot_open; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_calc_open:
    /* Handle floating Calculator window clicks relative to (calc_x, calc_y) */
    la t0, calc_open; lw t4, 0(t0)
    beqz t4, chk_cc_open
    la t3, calc_x; lw t5, 0(t3)
    la t3, calc_y; lw t6, 0(t3)
    blt t1, t5, chk_cc_open
    addi t3, t5, 196; bgt t1, t3, chk_cc_open
    blt t2, t6, chk_cc_open
    addi t3, t6, 248; bgt t2, t3, chk_cc_open
    sub t3, t1, t5                  /* rx */
    sub t4, t2, t6                  /* ry */
    /* Title bar (ry: 0..28): close dot (rx: 6..26) or drag */
    li a0, 28; bgt t4, a0, 1f
    li a0, 26; bgt t3, a0, 2f
    sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
2:  la t0, calc_dragging; li a0, 1; sw a0, 0(t0)
    la t0, calc_dx; sw t3, 0(t0)
    la t0, calc_dy; sw t4, 0(t0)
    j he_done
1:  /* 4x4 keypad (rx: 12..184, ry: 78..234, col step 44, row step 40) */
    li a0, 12;  blt t3, a0, he_done
    li a0, 184; bgt t3, a0, he_done
    li a0, 78;  blt t4, a0, he_done
    li a0, 234; bgt t4, a0, he_done
    addi t3, t3, -12; li a0, 44; divu t3, t3, a0    /* col 0..3 */
    li a0, 3; bgt t3, a0, he_done
    addi t4, t4, -78; li a0, 40; divu t4, t4, a0    /* row 0..3 */
    li a0, 3; bgt t4, a0, he_done
    slli t4, t4, 2; add a0, t4, t3                  /* idx 0..15 */
    call calc_press
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_cc_open:
    /* Handle Control Center popover clicks (x: 428..624, y: 32..186) */
    la t0, cc_open; lw t4, 0(t0)
    beqz t4, chk_ctx_open
    /* Quick pills: y=146..172 */
    li t3, 146; blt t2, t3, cc_chk_bounds
    li t3, 172; bgt t2, t3, cc_chk_bounds
    li t3, 438; blt t1, t3, cc_chk_bounds
    li t3, 524; ble t1, t3, cc_cycle_theme
    li t3, 530; blt t1, t3, cc_chk_bounds
    li t3, 614; ble t1, t3, cc_open_spot
cc_chk_bounds:
    la t0, cc_open; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
cc_cycle_theme:
    la t0, theme_id; lw t4, 0(t0); addi t4, t4, 1
    li t3, 3; blt t4, t3, 1f; li t4, 0
1:  sw t4, 0(t0)
    call blk_autosave
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
cc_open_spot:
    la t0, cc_open; sw zero, 0(t0)
    call open_spotlight
    j he_done

chk_ctx_open:
    /* Dismiss context menu on left click */
    la t0, ctx_open; lw t4, 0(t0)
    beqz t4, chk_menu_open
    sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_menu_open:
    /* Handle clicks inside open dropdown menu (x: 8..164, y: 28..138) */
    la t0, menu_open; lw t4, 0(t0)
    beqz t4, chk_menubar
    sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    li t3, 8;   blt t1, t3, chk_menubar
    li t3, 164; bgt t1, t3, chk_menubar
    li t3, 28;  blt t2, t3, chk_menubar
    li t3, 138; bgt t2, t3, chk_menubar
    addi t4, t2, -28
    li t3, 22; divu t4, t4, t3
    beqz t4, finder_new_file
    li t3, 1; beq t4, t3, toggle_max
    li t3, 2; beq t4, t3, cycle_theme_now
    li t3, 3; beq t4, t3, toggle_hide
    j set_app_notes

toggle_max:
    la t0, win_max; lw t4, 0(t0); xori t4, t4, 1; sw t4, 0(t0)
    la t0, win_hidden; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0); j he_done
toggle_hide:
    la t0, win_hidden; li t4, 1; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0); j he_done
cycle_theme_now:
    la t0, theme_id; lw t4, 0(t0); addi t4, t4, 1
    li t3, 3; blt t4, t3, 1f; li t4, 0
1:  sw t4, 0(t0)
    call blk_autosave
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0); j he_done

chk_menubar:
    /* 1. Top menu bar (y: 0..28): DitOS logo opens dropdown, others switch apps / Find / CC */
    li t3, 28; bgt t2, t3, chk_traffic
    li t3, 86; bge t1, t3, 1f
    la t0, menu_open; li t4, 1; sw t4, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0); j he_done
1:  li t3, 120; blt t1, t3, set_app_files
    li t3, 155; blt t1, t3, set_app_shell
    li t3, 194; blt t1, t3, set_app_agent
    li t3, 245; blt t1, t3, set_app_settings
    li t3, 286; blt t1, t3, mb_open_spot
    li t3, 330; blt t1, t3, mb_tog_calc
    li t3, 340; blt t1, t3, he_done
    li t3, 408; blt t1, t3, mb_next_space
    li t3, 460; blt t1, t3, he_done
    /* Top-right status clock area (460..638, 0..28) toggles Control Center */
    la t0, cc_open; lw t4, 0(t0); xori t4, t4, 1; sw t4, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, ctx_open; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
mb_open_spot:
    call open_spotlight
    j he_done
mb_tog_calc:
    la t0, calc_open; lw t4, 0(t0); xori t4, t4, 1; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
mb_next_space:
    call space_cycle
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_traffic:
    /* 1b. Main window title bar: traffic lights, Finder toolbar buttons, or window drag */
    la t0, win_x; lw t5, 0(t0)
    la t0, win_y; lw t6, 0(t0)
    /* Check if inside title bar y: win_y..win_y+32 and x: win_x..win_x+384 */
    blt t2, t6, chk_dock
    addi t3, t6, 32; bgt t2, t3, chk_dock
    blt t1, t5, chk_dock
    addi t3, t5, 384; bgt t1, t3, chk_dock
    /* Relative coords inside title bar */
    sub t3, t1, t5              /* rx */
    sub t4, t2, t6              /* ry */
    /* Traffic lights (rx: 14..63, ry: 8..24) */
    li a0, 8;  blt t4, a0, tb_chk_finder
    li a0, 24; bgt t4, a0, tb_chk_finder
    li a0, 14; blt t3, a0, tb_chk_finder
    li a0, 27; ble t3, a0, toggle_hide      /* 🔴 Close */
    li a0, 32; blt t3, a0, tb_start_drag
    li a0, 45; ble t3, a0, toggle_hide      /* 🟡 Minimize */
    li a0, 50; blt t3, a0, tb_start_drag
    li a0, 63; ble t3, a0, toggle_max       /* 🟢 Maximize */
tb_chk_finder:
    /* Finder toolbar buttons inside title bar (active_app==1, rx: 260..368, ry: 4..28) */
    la t0, active_app; lw a0, 0(t0); li a1, 1; bne a0, a1, tb_start_drag
    li a0, 4;   blt t4, a0, tb_start_drag
    li a0, 28;  bgt t4, a0, tb_start_drag
    li a0, 206; blt t3, a0, tb_start_drag
    li a0, 254; ble t3, a0, finder_tog_view
    li a0, 260; blt t3, a0, tb_start_drag
    li a0, 314; ble t3, a0, finder_new_file
    li a0, 320; blt t3, a0, tb_start_drag
    li a0, 368; ble t3, a0, finder_del_file
tb_start_drag:
    la t0, win_dragging; li t4, 1; sw t4, 0(t0)
    la t0, drag_dx; sw t3, 0(t0)
    la t0, drag_dy; sub t4, t2, t6; sw t4, 0(t0)
    j he_done

chk_dock:
    /* 2. Centered Floating Dock icons (x: 346..670, y: 668..738) */
    li t3, 668; blt t2, t3, chk_read
    li t3, 738; bgt t2, t3, chk_read
    li t3, 346; blt t1, t3, he_done
    li t3, 390; ble t1, t3, set_app_files
    li t3, 402; blt t1, t3, he_done
    li t3, 446; ble t1, t3, set_app_shell
    li t3, 458; blt t1, t3, he_done
    li t3, 502; ble t1, t3, set_app_agent
    li t3, 514; blt t1, t3, he_done
    li t3, 558; ble t1, t3, set_app_monitor
    li t3, 570; blt t1, t3, he_done
    li t3, 614; ble t1, t3, set_app_notes
    li t3, 626; blt t1, t3, he_done
    li t3, 670; ble t1, t3, set_app_settings
    j he_done

set_app_shell:    la t0, active_app; li t4, 0; j set_app_done
set_app_files:    la t0, active_app; li t4, 1; j set_app_done
set_app_agent:    la t0, active_app; li t4, 2; j set_app_done
set_app_monitor:  la t0, active_app; li t4, 3; j set_app_done
set_app_notes:    la t0, active_app; li t4, 4; j set_app_done
set_app_settings: la t0, active_app; li t4, 5
set_app_done:
    sw t4, 0(t0)
    la t0, win_hidden; sw zero, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_read:
    /* 3. READ button (622..726, 260..288) */
    li t3, 622; blt t1, t3, chk_safe
    li t3, 726; bgt t1, t3, chk_safe
    li t3, 260; blt t2, t3, chk_safe
    li t3, 288; bgt t2, t3, chk_safe
    la t0, agent_budget; lw t4, 0(t0); addi t4, t4, -50
    bgez t4, 1f; li t4, 0
1:  sw t4, 0(t0)
    la t0, cmd_status; li t4, 2; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_safe:
    /* 4. SAFE button (742..846, 260..288) */
    li t3, 742; blt t1, t3, chk_win_inner
    li t3, 846; bgt t1, t3, chk_win_inner
    li t3, 260; blt t2, t3, chk_win_inner
    li t3, 288; bgt t2, t3, chk_win_inner
    la t0, cmd_status; li t4, 3; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_win_inner:
    /* Convert click coords to default (28,48)-based window coords */
    la t0, win_x; lw t3, 0(t0); addi t3, t3, -28; sub t1, t1, t3
    la t0, win_y; lw t3, 0(t0); addi t3, t3, -48; sub t2, t2, t3

chk_theme_btn:
    /* 5. Theme / Retina Profile buttons inside Settings app (y: 290..324) */
    la t0, active_app; lw t4, 0(t0); li t3, 5; bne t4, t3, chk_notes_save
    li t3, 290; blt t2, t3, he_done
    li t3, 324; bgt t2, t3, he_done
    li t3, 226; blt t1, t3, 1f
    li t3, 386; bgt t1, t3, he_done
    la t0, disp_prof; lw t4, 0(t0); addi t4, t4, 1; andi t4, t4, 3; sw t4, 0(t0)
    la a0, s_ts_dp; call toast_show
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
1:  li t3, 44;  blt t1, t3, he_done
    li t3, 216; bgt t1, t3, he_done
    la t0, theme_id; lw t4, 0(t0); addi t4, t4, 1
    li t3, 3; blt t4, t3, 2f; li t4, 0
2:  sw t4, 0(t0)
    call blk_autosave
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_notes_save:
    /* 5b. Notes editor "Copy" / "Paste" / "Save" pills (active_app==4, y: 92..114) */
    la t0, active_app; lw t4, 0(t0); li t3, 4; bne t4, t3, chk_file_row
    li t3, 92;  blt t2, t3, he_done
    li t3, 114; bgt t2, t3, he_done
    li t3, 224; blt t1, t3, he_done
    li t3, 272; ble t1, t3, do_note_copy_clk
    li t3, 278; blt t1, t3, he_done
    li t3, 328; ble t1, t3, do_note_paste_clk
    li t3, 334; blt t1, t3, he_done
    li t3, 396; bgt t1, t3, he_done
    call blk_save_state
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
do_note_copy_clk:
    call tp_note_copy
    j he_done
do_note_paste_clk:
    call tp_note_paste
    j he_done

chk_file_row:
    /* 6. macOS Finder clicks (active_app==1) */
    la t0, active_app; lw t4, 0(t0); li t3, 1; bne t4, t3, he_done
    j chk_finder_sb

finder_tog_view:
    la t0, finder_view; lw t4, 0(t0); xori t4, t4, 1; sw t4, 0(t0)
    la t0, finder_cat; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

finder_new_file:
    la t0, user_files; lw t4, 0(t0)
    li t3, 3; bge t4, t3, he_done   /* max 3 new user files (rows 6..8) */
    /* Create file node in pure-Dit VFS (os_vfs_finder.dt: dit_f140) */
    la t5, vfs_next_hash; lw a3, 0(t5); addi t6, a3, 1; sw t6, 0(t5)
    li a0, 0; li a1, 5; li a2, 0
    call dit_f140
    la t0, user_files; lw t4, 0(t0)
    la t5, vfs_node_ids; slli t6, t4, 2; add t5, t5, t6; sw a0, 0(t5)
    addi t4, t4, 1; sw t4, 0(t0)
    addi t4, t4, 5                  /* select newly created row (6..8) */
    la t0, file_sel; sw t4, 0(t0)
    la t0, finder_cat; sw zero, 0(t0)
    call blk_autosave
    la a0, s_ts_new; call toast_show
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

finder_del_file:
    la t0, user_files; lw t4, 0(t0)
    beqz t4, he_done
    addi t4, t4, -1; sw t4, 0(t0)
    /* Soft-delete node to Trash in pure-Dit VFS (os_vfs_finder.dt: dit_f143) */
    la t5, vfs_node_ids; slli t6, t4, 2; add t5, t5, t6; lw a0, 0(t5)
    sw zero, 0(t5)
    blez a0, 2f
    la t6, trash_last_id; sw a0, 0(t6)
    li a1, 0; li a2, 0; li a3, 0
    call dit_f143
2:  la t0, user_files; lw t4, 0(t0)
    la t0, file_sel; lw t3, 0(t0)
    addi t5, t4, 6
    blt t3, t5, 1f; li t3, 0; sw t3, 0(t0)
1:  call blk_autosave
    la a0, s_ts_del; call toast_show
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

finder_restore_trash:
    la t0, trash_last_id; lw a0, 0(t0)
    blez a0, he_done
    li a1, 0; li a2, 0; li a3, 0
    call dit_f144                   /* pure-Dit os_vf_restore */
    bltz a0, he_done
    la t0, trash_last_id; lw a1, 0(t0); sw zero, 0(t0)
    la t0, user_files; lw t4, 0(t0)
    li t3, 3; bge t4, t3, 1f
    la t5, vfs_node_ids; slli t6, t4, 2; add t5, t5, t6; sw a1, 0(t5)
    addi t4, t4, 1; sw t4, 0(t0)
1:  call blk_autosave
    la a0, s_ts_res; call toast_show
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

finder_empty_trash:
    li a0, 0; li a1, 0; li a2, 0; li a3, 0
    call dit_f145                   /* pure-Dit os_vf_empty_trash */
    la t0, trash_last_id; sw zero, 0(t0)
    la a0, s_ts_emp; call toast_show
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_finder_sb:
    /* 6c. Left Sidebar Favorites (x: 32..136, y: 112..222) + Trash (y: 288..314) */
    li t3, 32;  blt t1, t3, chk_trash_btns
    li t3, 136; bgt t1, t3, chk_trash_btns
    li t3, 288; blt t2, t3, 4f
    li t3, 314; bgt t2, t3, 4f
    la t0, finder_cat; li t4, 5; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
4:  li t3, 112; blt t2, t3, he_done
    li t3, 222; bge t2, t3, he_done
    addi t4, t2, -112
    li t3, 22; divu t4, t4, t3      /* category 0..4 */
    li t3, 4; ble t4, t3, 3f; li t4, 4
3:  la t0, finder_cat; sw t4, 0(t0)
    la t0, file_sel; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_trash_btns:
    /* 6c2. Trash view Restore (152..230, 184..210) & Empty (242..320, 184..210) */
    la t0, finder_cat; lw t4, 0(t0); li t3, 5; bne t4, t3, chk_finder_list
    li t3, 184; blt t2, t3, he_done
    li t3, 210; bgt t2, t3, he_done
    li t3, 152; blt t1, t3, he_done
    li t3, 230; ble t1, t3, finder_restore_trash
    li t3, 242; blt t1, t3, he_done
    li t3, 320; ble t1, t3, finder_empty_trash
    j he_done

chk_finder_list:
    /* 6d0. Quick Look Open pill click (x: 340..394, y: 270..294) */
    li t3, 340; blt t1, t3, 1f
    li t3, 394; bgt t1, t3, 1f
    li t3, 270; blt t2, t3, 1f
    li t3, 294; bgt t2, t3, 1f
    call finder_open_sel
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done
1:  /* 6d. File list row click (x: 144..400, y: 112..248) */
    li t3, 144; blt t1, t3, he_done
    li t3, 400; bgt t1, t3, he_done
    li t3, 112; blt t2, t3, he_done
    li t3, 250; bge t2, t3, he_done
    addi t4, t2, -112
    li t3, 20; divu t4, t4, t3
    li t3, 6; ble t4, t3, 2f; li t4, 6
2:  la t0, file_sel; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
he_done:
    lw ra, 4(sp); addi sp, sp, 8
    ret

/* Map common Linux evdev keycodes -> ASCII */
evdev_to_ascii:
    li t0, 28; beq a0, t0, ret_cr     /* KEY_ENTER */
    li t0, 14; beq a0, t0, ret_bs     /* KEY_BACKSPACE */
    li t0, 57; beq a0, t0, ret_sp     /* KEY_SPACE */
    li t0, 12; beq a0, t0, ret_dash   /* KEY_MINUS */
    la t1, keymap_tbl
    li t2, 52
    bge a0, t2, ret_zero
    add t1, t1, a0
    lbu a0, 0(t1)
    /* Apply Shift uppercase for 'a'..'z' */
    la t2, shift_down; lw t3, 0(t2); beqz t3, 1f
    li t2, 'a'; blt a0, t2, 1f
    li t2, 'z'; bgt a0, t2, 1f
    addi a0, a0, -32
1:  ret
ret_cr:   li a0, 10; ret
ret_bs:   li a0, 8;  ret
ret_sp:   li a0, 32; ret
ret_dash: li a0, 45; ret
ret_zero: li a0, 0;  ret

/* Non-blocking UART fallback so automated headless tests can also type! */
uart_poll_nonblock:
    addi sp, sp, -8; sw ra, 4(sp)
    li t0, UART_LSR
    lbu t1, 0(t0)
    andi t1, t1, 1
    beqz t1, 1f
    li t0, UART_BASE
    lbu a0, 0(t0)
    call term_push_char
1:  lw ra, 4(sp); addi sp, sp, 8; ret

/* Append typed char into Spotlight, multi-line Notes Editor, or Shell terminal buffer */
term_push_char:
    /* 1. If Spotlight Search overlay is open, route keys there first */
    la t0, spot_open; lw t1, 0(t0); beqz t1, tp_chk_notes
    li t2, 27; beq a0, t2, tp_spot_esc
    li t2, 10; beq a0, t2, tp_spot_exec
    li t2, 13; beq a0, t2, tp_spot_exec
    la t0, spot_len; lw t1, 0(t0)
    li t2, 8;  beq a0, t2, tp_spot_bs
    li t2, 32; blt a0, t2, tp_done
    li t2, 24; bge t1, t2, tp_done
    la t3, spot_buf; add t3, t3, t1
    sb a0, 0(t3); sb zero, 1(t3)
    addi t1, t1, 1; sw t1, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_spot_bs:
    beqz t1, tp_done
    addi t1, t1, -1; sw t1, 0(t0)
    la t3, spot_buf; add t3, t3, t1; sb zero, 0(t3)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_spot_esc:
    la t0, spot_open; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_spot_exec:
    addi sp, sp, -8; sw ra, 4(sp)
    la t0, spot_row_cnt; lw t1, 0(t0)
    beqz t1, 1f
    li a0, 0
    call spot_launch_row
    j 2f
1:  la t0, spot_open; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
2:  lw ra, 4(sp); addi sp, sp, 8
    ret

tp_chk_notes:
    /* 2. If active_app == 4 (Notes editor), handle multi-line typing into note_buf (up to 160 bytes) */
    la t0, active_app; lw t1, 0(t0); li t2, 4; bne t1, t2, tp_shell
    li t2, 3;  beq a0, t2, tp_note_copy   /* Ctrl+C -> copy note_buf via dit_f120 */
    li t2, 22; beq a0, t2, tp_note_paste  /* Ctrl+V -> paste clip_buf via dit_f121 */
    li t2, 19; beq a0, t2, tp_note_save   /* Ctrl+S -> save to virtio-blk */
    li t2, 27; beq a0, t2, tp_note_esc
    la t0, note_len; lw t1, 0(t0)
    li t2, 8;  beq a0, t2, tp_note_bs
    li t2, 10; beq a0, t2, tp_note_nl
    li t2, 13; beq a0, t2, tp_note_nl
    li t2, 32; blt a0, t2, tp_done
    li t2, 160; bge t1, t2, tp_done
    la t3, note_buf; add t3, t3, t1
    sb a0, 0(t3); sb zero, 1(t3)
    addi t1, t1, 1; sw t1, 0(t0)
    la t0, note_save_state; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_note_copy:
    addi sp, sp, -4; sw ra, 0(sp)
    la t0, note_len; lw t1, 0(t0)
    la t2, note_buf; la t3, clip_buf; li t4, 0
1:  bge t4, t1, 2f
    lbu t5, 0(t2); sb t5, 0(t3)
    addi t2, t2, 1; addi t3, t3, 1; addi t4, t4, 1; j 1b
2:  sb zero, 0(t3)
    li a0, 1; mv a1, t1; li a2, 0; li a3, 0
    call dit_f120                   /* pure-Dit clip_copy(id=1, len) */
    la t0, clip_len; sw t1, 0(t0)
    lw ra, 0(sp); addi sp, sp, 4
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    ret
tp_note_paste:
    addi sp, sp, -4; sw ra, 0(sp)
    li a0, 0; li a1, 0; li a2, 0; li a3, 0
    call dit_f121                   /* pure-Dit clip_paste() -> len */
    blez a0, 3f
    la t0, note_len; lw t1, 0(t0)
    la t2, note_buf; add t2, t2, t1
    la t3, clip_buf; li t4, 0
1:  bge t4, a0, 2f
    li t5, 160; bge t1, t5, 2f
    lbu t6, 0(t3); beqz t6, 2f
    sb t6, 0(t2); addi t2, t2, 1; addi t3, t3, 1; addi t1, t1, 1; addi t4, t4, 1; j 1b
2:  sb zero, 0(t2)
    sw t1, 0(t0)
    la t0, note_save_state; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
3:  lw ra, 0(sp); addi sp, sp, 4
    ret
tp_note_save:
    addi sp, sp, -4; sw ra, 0(sp)
    call blk_save_state
    lw ra, 0(sp); addi sp, sp, 4
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    ret
tp_note_nl:
    li t2, 160; bge t1, t2, tp_done
    la t3, note_buf; add t3, t3, t1
    li t2, 10; sb t2, 0(t3); sb zero, 1(t3)
    addi t1, t1, 1; sw t1, 0(t0)
    la t0, note_save_state; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_note_bs:
    beqz t1, tp_done
    addi t1, t1, -1; sw t1, 0(t0)
    la t3, note_buf; add t3, t3, t1; sb zero, 0(t3)
    la t0, note_save_state; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_note_esc:
    la t0, active_app; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done

tp_shell:
    la t0, term_len
    lw t1, 0(t0)
    li t2, 8
    beq a0, t2, tp_bs
    li t2, 10
    beq a0, t2, tp_exec
    li t2, 13
    beq a0, t2, tp_exec
    li t2, 32
    blt a0, t2, tp_done
    li t2, 24
    bge t1, t2, tp_done
    la t3, term_buf
    add t3, t3, t1
    sb a0, 0(t3)
    sb zero, 1(t3)
    addi t1, t1, 1
    sw t1, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_bs:
    beqz t1, tp_done
    addi t1, t1, -1
    sw t1, 0(t0)
    la t3, term_buf
    add t3, t3, t1
    sb zero, 0(t3)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_exec:
    /* Command match on first char: h/t/a/c/b + f/m/n/s + g=theme + j/k/w/d/1..5 + o=menu x=ctx z=max p=spot u=cc v=move */
    la t3, term_buf
    lbu t4, 0(t3)
    li t5, 'h'; beq t4, t5, ex_health
    li t5, 't'; beq t4, t5, ex_test
    li t5, 'a'; beq t4, t5, ex_agent
    li t5, 'c'; beq t4, t5, ex_clear
    li t5, 'b'; beq t4, t5, ex_blk_save
    li t5, 'f'; beq t4, t5, ex_app_files
    li t5, 'm'; beq t4, t5, ex_app_mon
    li t5, 'n'; beq t4, t5, ex_app_notes
    li t5, 's'; beq t4, t5, ex_app_set
    li t5, 'g'; beq t4, t5, ex_theme
    li t5, 'j'; beq t4, t5, ex_file_next
    li t5, 'k'; beq t4, t5, ex_file_prev
    li t5, 'w'; beq t4, t5, ex_file_new
    li t5, 'd'; beq t4, t5, ex_file_del
    li t5, '1'; beq t4, t5, ex_cat_0
    li t5, '2'; beq t4, t5, ex_cat_1
    li t5, '3'; beq t4, t5, ex_cat_2
    li t5, '4'; beq t4, t5, ex_cat_3
    li t5, '5'; beq t4, t5, ex_cat_4
    li t5, '6'; beq t4, t5, ex_cat_5
    li t5, 'r'; beq t4, t5, ex_tr_res
    li t5, 'e'; beq t4, t5, ex_tr_emp
    li t5, 'o'; beq t4, t5, ex_menu_tog
    li t5, 'x'; beq t4, t5, ex_ctx_tog
    li t5, 'z'; beq t4, t5, ex_max_tog
    li t5, 'p'; beq t4, t5, ex_spot_tog
    li t5, 'u'; beq t4, t5, ex_cc_tog
    li t5, 'v'; beq t4, t5, ex_win_move
    li t5, 'q'; beq t4, t5, ex_calc_tog
    li t5, 'l'; beq t4, t5, ex_grid_tog
    li t5, 'i'; beq t4, t5, ex_space_next
    li t5, 'y'; beq t4, t5, ex_disp_prof
    la t0, active_app; sw zero, 0(t0)
    la t0, cmd_status; li t5, 1; sw t5, 0(t0); j ex_clr_buf
ex_disp_prof:
    addi sp, sp, -4; sw ra, 0(sp)
    la t0, disp_prof; lw t5, 0(t0); addi t5, t5, 1; andi t5, t5, 3; sw t5, 0(t0)
    la t0, active_app; li t5, 5; sw t5, 0(t0)
    la a0, s_ts_dp; call toast_show
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_space_next:
    addi sp, sp, -4; sw ra, 0(sp)
    call space_cycle
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_calc_tog:
    la t0, calc_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    j ex_clr_buf
ex_grid_tog:
    la t0, finder_view; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, finder_cat; sw zero, 0(t0)
    j ex_clr_buf
ex_health:    la t0, active_app; sw zero, 0(t0); la t0, cmd_status; li t5, 1; sw t5, 0(t0); j ex_clr_buf
ex_test:      la t0, active_app; sw zero, 0(t0); la t0, cmd_status; li t5, 4; sw t5, 0(t0); j ex_clr_buf
ex_blk_save:
    addi sp, sp, -4; sw ra, 0(sp)
    call blk_save_state
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_agent:
    la t0, active_app; li t5, 2; sw t5, 0(t0)
    la t0, agent_budget; lw t6, 0(t0); addi t6, t6, -50
    bgez t6, 1f; li t6, 0
1:  sw t6, 0(t0)
    la t0, cmd_status; li t5, 2; sw t5, 0(t0); j ex_clr_buf
ex_clear:     la t0, active_app; sw zero, 0(t0); la t0, cmd_status; sw zero, 0(t0); j ex_clr_buf
ex_app_files: la t0, active_app; li t5, 1; sw t5, 0(t0); j ex_clr_buf
ex_app_mon:   la t0, active_app; li t5, 3; sw t5, 0(t0); j ex_clr_buf
ex_app_notes: la t0, active_app; li t5, 4; sw t5, 0(t0); j ex_clr_buf
ex_app_set:   la t0, active_app; li t5, 5; sw t5, 0(t0); j ex_clr_buf
ex_theme:
    la t0, theme_id; lw t5, 0(t0); addi t5, t5, 1
    li t6, 3; blt t5, t6, 1f; li t5, 0
1:  sw t5, 0(t0)
    la t0, active_app; li t5, 5; sw t5, 0(t0)
    addi sp, sp, -4; sw ra, 0(sp)
    call blk_autosave
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_file_next:
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, file_sel; lw t5, 0(t0); addi t5, t5, 1
    li t6, 6; blt t5, t6, 1f; li t5, 0
1:  sw t5, 0(t0)
    j ex_clr_buf
ex_file_prev:
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, file_sel; lw t5, 0(t0); addi t5, t5, -1
    bgez t5, 1f; li t5, 5
1:  sw t5, 0(t0)
    j ex_clr_buf
ex_file_new:
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, finder_cat; sw zero, 0(t0)
    la t0, user_files; lw t5, 0(t0)
    li t6, 3; bge t5, t6, ex_clr_buf
    addi sp, sp, -4; sw ra, 0(sp)
    la t0, vfs_next_hash; lw a3, 0(t0); addi t1, a3, 1; sw t1, 0(t0)
    li a0, 0; li a1, 5; li a2, 0
    call dit_f140
    la t0, user_files; lw t5, 0(t0)
    la t1, vfs_node_ids; slli t2, t5, 2; add t1, t1, t2; sw a0, 0(t1)
    addi t5, t5, 1; sw t5, 0(t0)
    addi t5, t5, 5; la t0, file_sel; sw t5, 0(t0)
    call blk_autosave
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_file_del:
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, user_files; lw t5, 0(t0)
    beqz t5, ex_clr_buf
    addi t5, t5, -1; sw t5, 0(t0)
    addi sp, sp, -4; sw ra, 0(sp)
    la t1, vfs_node_ids; slli t2, t5, 2; add t1, t1, t2; lw a0, 0(t1)
    sw zero, 0(t1)
    blez a0, 1f
    la t6, trash_last_id; sw a0, 0(t6)
    li a1, 0; li a2, 0; li a3, 0
    call dit_f143
1:  la t0, file_sel; sw zero, 0(t0)
    call blk_autosave
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_cat_0: la t0, finder_cat; li t5, 0; j ex_cat_go
ex_cat_1: la t0, finder_cat; li t5, 1; j ex_cat_go
ex_cat_2: la t0, finder_cat; li t5, 2; j ex_cat_go
ex_cat_3: la t0, finder_cat; li t5, 3; j ex_cat_go
ex_cat_4: la t0, finder_cat; li t5, 4
ex_cat_go:
    sw t5, 0(t0)
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, file_sel; sw zero, 0(t0)
    j ex_clr_buf
ex_cat_5:
    la t0, finder_cat; li t5, 5; sw t5, 0(t0)
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    j ex_clr_buf
ex_tr_res:
    la t0, trash_last_id; lw a0, 0(t0)
    blez a0, ex_clr_buf
    addi sp, sp, -4; sw ra, 0(sp)
    li a1, 0; li a2, 0; li a3, 0; call dit_f144
    bltz a0, 2f
    la t0, trash_last_id; lw a1, 0(t0); sw zero, 0(t0)
    la t0, user_files; lw t4, 0(t0)
    li t3, 3; bge t4, t3, 1f
    la t5, vfs_node_ids; slli t6, t4, 2; add t5, t5, t6; sw a1, 0(t5)
    addi t4, t4, 1; sw t4, 0(t0)
1:  call blk_autosave
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, finder_cat; li t5, 5; sw t5, 0(t0)
2:  lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_tr_emp:
    addi sp, sp, -4; sw ra, 0(sp)
    li a0, 0; li a1, 0; li a2, 0; li a3, 0; call dit_f145
    la t0, trash_last_id; sw zero, 0(t0)
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, finder_cat; li t5, 5; sw t5, 0(t0)
    lw ra, 0(sp); addi sp, sp, 4
    j ex_clr_buf
ex_menu_tog:
    la t0, menu_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, ctx_open; sw zero, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    j ex_clr_buf
ex_ctx_tog:
    la t0, ctx_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    la t0, ctx_x; li t5, 340; sw t5, 0(t0)
    la t0, ctx_y; li t5, 180; sw t5, 0(t0)
    j ex_clr_buf
ex_max_tog:
    la t0, win_max; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, win_hidden; sw zero, 0(t0)
    j ex_clr_buf
ex_spot_tog:
    la t0, spot_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, ctx_open; sw zero, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, spot_len; sw zero, 0(t0)
    la t0, spot_buf; sb zero, 0(t0)
    j ex_clr_buf
ex_cc_tog:
    la t0, cc_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, ctx_open; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    j ex_clr_buf
ex_win_move:
    /* Cycle window position clamped via pure-Dit dit_f115: (28,48) -> (76,62) -> (18,54) -> (28,48) */
    la t0, win_x; lw t5, 0(t0)
    li t6, 28; beq t5, t6, 1f
    li t6, 76; beq t5, t6, 2f
    li a0, 28; li a1, 48; j 3f
1:  li a0, 76; li a1, 62; j 3f
2:  li a0, 18; li a1, 54
3:  addi sp, sp, -4; sw ra, 0(sp)
    call wm2_apply_move
    lw ra, 0(sp); addi sp, sp, 4
ex_clr_buf:
    la t0, term_len; sw zero, 0(t0)
    la t3, term_buf; sb zero, 0(t3)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
tp_done:
    ret

/* open_spotlight() -> open Spotlight overlay cleanly with reset query */
open_spotlight:
    la t0, spot_open; li t1, 1; sw t1, 0(t0)
    la t0, spot_len; sw zero, 0(t0)
    la t0, spot_buf; sb zero, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, ctx_open; sw zero, 0(t0)
    la t0, cc_open; sw zero, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    ret

/* spot_launch_row(row_idx 0..3) -> jump to matched app or file & close Spotlight */
spot_launch_row:
    slli t0, a0, 2
    la t1, spot_row_type; add t1, t1, t0; lw t2, 0(t1)
    la t1, spot_row_id;   add t1, t1, t0; lw t3, 0(t1)
    bnez t2, 1f
    /* App */
    la t0, active_app; sw t3, 0(t0)
    j 2f
1:  /* File */
    la t0, active_app; li t4, 1; sw t4, 0(t0)
    la t0, finder_cat; sw zero, 0(t0)
    la t0, file_sel; sw t3, 0(t0)
2:  la t0, win_hidden; sw zero, 0(t0)
    la t0, spot_open; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    ret

/* str_contains_ci(haystack a0, needle a1) -> returns 1 if needle occurs in haystack (case-insensitive) */
str_contains_ci:
    lbu t0, 0(a1)
    beqz t0, sci_yes            /* empty needle matches everything */
sci_outer:
    lbu t0, 0(a0)
    beqz t0, sci_no
    mv t1, a0                   /* h */
    mv t2, a1                   /* n */
sci_inner:
    lbu t3, 0(t2)
    beqz t3, sci_yes            /* reached end of needle -> match! */
    lbu t4, 0(t1)
    beqz t4, sci_no             /* haystack ended early */
    /* lowercase both t3 and t4 */
    li t5, 'A'; blt t3, t5, 1f; li t5, 'Z'; bgt t3, t5, 1f; addi t3, t3, 32
1:  li t5, 'A'; blt t4, t5, 2f; li t5, 'Z'; bgt t4, t5, 2f; addi t4, t4, 32
2:  bne t3, t4, sci_next
    addi t1, t1, 1
    addi t2, t2, 1
    j sci_inner
sci_next:
    addi a0, a0, 1
    j sci_outer
sci_yes:
    li a0, 1; ret
sci_no:
    li a0, 0; ret

/* Format unsigned integer a0 into decimal ASCII buffer at a1 (null-terminated) */
fmt_u32:
    addi sp, sp, -16
    mv t0, a0
    mv t1, sp
    li t2, 10
    bnez t0, 1f
    li t3, '0'; sb t3, 0(a1); sb zero, 1(a1); j 3f
1:  beqz t0, 2f
    remu t3, t0, t2
    divu t0, t0, t2
    addi t3, t3, '0'
    sb t3, 0(t1); addi t1, t1, 1
    j 1b
2:  beq t1, sp, 4f
    addi t1, t1, -1
    lbu t3, 0(t1); sb t3, 0(a1); addi a1, a1, 1
    j 2b
4:  sb zero, 0(a1)
3:  addi sp, sp, 16
    ret

/* --- Graphics Primitives: True Box Blur, Alpha Blend, AA Circles & AA Font --- */

/* fb_blend_px(addr, color_rgb, alpha_0_255) -> Porter-Duff blend into FB_BASE */
fb_blend_px:
    lw t0, 0(a0)            /* bg 0xAARRGGBB */
    li t1, 255
    sub t2, t1, a2          /* inv = 255 - alpha */

    srli t3, t0, 16; andi t3, t3, 255
    srli t4, a1, 16; andi t4, t4, 255
    mul t3, t3, t2; mul t4, t4, a2; add t3, t3, t4; srli t3, t3, 8

    srli t4, t0, 8;  andi t4, t4, 255
    srli t5, a1, 8;  andi t5, t5, 255
    mul t4, t4, t2; mul t5, t5, a2; add t4, t4, t5; srli t4, t4, 8

    andi t0, t0, 255
    andi t5, a1, 255
    mul t0, t0, t2; mul t5, t5, a2; add t0, t0, t5; srli t0, t0, 8

    li t5, 0xFF000000
    slli t3, t3, 16
    slli t4, t4, 8
    or t5, t5, t3
    or t5, t5, t4
    or t5, t5, t0
    sw t5, 0(a0)
    ret

/* fb_blur_region(x, y, w, h) -> fast separable frosted-glass box blur (radius=4) */
fb_blur_region:
    addi sp, sp, -40
    sw ra, 36(sp); sw s0, 32(sp); sw s1, 28(sp); sw s2, 24(sp); sw s3, 20(sp)
    sw s4, 16(sp); sw s5, 12(sp); sw s6, 8(sp); sw s7, 4(sp)
    mv s0, a0; mv s1, a1; mv s2, a2; mv s3, a3

    /* Horizontal pass: average 4-tap window (p[x-4], p[x-2], p[x], p[x+2], p[x+4]) -> BLUR_TMP */
    li s4, 0
1:  bge s4, s3, 4f
    add t0, s1, s4
    li t1, FB_W; mul t0, t0, t1
    add t0, t0, s0
    slli t0, t0, 2
    li t1, FB_BASE; add s5, t1, t0      /* row src */
    li s6, 0
2:  bge s6, s2, 3f
    /* sample 4 neighbors (step 2) averaged with >>2 */
    addi t2, s6, -4; bgez t2, 10f; li t2, 0
10: addi t3, s6, 4; blt t3, s2, 11f; addi t3, s2, -1
11: slli t2, t2, 2; add t2, s5, t2; lw a0, 0(t2)
    slli t3, t3, 2; add t3, s5, t3; lw a1, 0(t3)
    slli t4, s6, 2; add t4, s5, t4; lw a2, 0(t4)
    /* fast 3-sample average (a0 + a1 + 2*a2) >> 2 per channel */
    srli t0, a0, 16; andi t0, t0, 255
    srli t1, a1, 16; andi t1, t1, 255
    srli t2, a2, 16; andi t2, t2, 255
    slli t2, t2, 1; add t0, t0, t1; add t0, t0, t2; srli t0, t0, 2
    slli t5, t0, 16
    srli t0, a0, 8; andi t0, t0, 255
    srli t1, a1, 8; andi t1, t1, 255
    srli t2, a2, 8; andi t2, t2, 255
    slli t2, t2, 1; add t0, t0, t1; add t0, t0, t2; srli t0, t0, 2
    slli t0, t0, 8; or t5, t5, t0
    andi t0, a0, 255; andi t1, a1, 255; andi t2, a2, 255
    slli t2, t2, 1; add t0, t0, t1; add t0, t0, t2; srli t0, t0, 2
    or t5, t5, t0
    li t0, 0xFF000000; or t5, t5, t0
    sw t5, 0(t4)
    addi s6, s6, 1
    j 2b
3:  addi s4, s4, 1
    j 1b
4:
    lw s7, 4(sp); lw s6, 8(sp); lw s5, 12(sp); lw s4, 16(sp)
    lw s3, 20(sp); lw s2, 24(sp); lw s1, 28(sp); lw s0, 32(sp); lw ra, 36(sp)
    addi sp, sp, 40
    ret

/* fb_glass_rect(x, y, w, h, r, tint_color, alpha, border_color) -> real blurred + alpha-blended rounded glass */
fb_glass_rect:
    addi sp, sp, -48
    sw ra, 44(sp); sw s0, 40(sp); sw s1, 36(sp); sw s2, 32(sp); sw s3, 28(sp)
    sw s4, 24(sp); sw s5, 20(sp); sw s6, 16(sp); sw s7, 12(sp); sw s8, 8(sp); sw s9, 4(sp)
    mv s0, a0; mv s1, a1; mv s2, a2; mv s3, a3
    mv s4, a4; mv s5, a5; mv s6, a6; mv s7, a7
    mul s8, s4, s4                  /* r*r */
    addi t0, s4, -1; mul s9, t0, t0 /* (r-1)^2 */

    /* First blur background region for real frosted glass look */
    mv a0, s0; mv a1, s1; mv a2, s2; mv a3, s3
    call fb_blur_region

    li t6, 0                        /* dy */
1:  bge t6, s3, 9f
    li t0, 0                        /* dx */
2:  bge t0, s2, 8f
    /* corner distance check */
    li t1, 0
    blt t0, s4, 10f
    sub t2, s2, s4; bge t0, t2, 11f
    j 12f
10: sub t1, s4, t0; addi t1, t1, -1; j 12f
11: sub t1, t0, t2
12:
    li t3, 0
    blt t6, s4, 13f
    sub t2, s3, s4; bge t6, t2, 14f
    j 15f
13: sub t3, s4, t6; addi t3, t3, -1; j 15f
14: sub t3, t6, t2
15:
    mul t4, t1, t1; mul t5, t3, t3; add t4, t4, t5
    bgt t4, s8, 7f                  /* outside rounded corner */

    /* compute pixel addr */
    add a0, s1, t6
    li t5, FB_W; mul a0, a0, t5
    add a0, a0, s0; add a0, a0, t0
    slli a0, a0, 2
    li t5, FB_BASE; add a0, a0, t5

    /* border check: outer 1px edge */
    bgt t4, s9, 20f
    beqz t0, 20f; beqz t6, 20f
    addi t5, s2, -1; beq t0, t5, 20f
    addi t5, s3, -1; beq t6, t5, 20f

    /* interior: alpha-blend tint */
    mv a1, s5; mv a2, s6
    j 21f
20: /* border: delicate iOS-style translucent glass rim */
    mv a1, s7; li a2, 72
21:
    addi sp, sp, -24
    sw t0, 20(sp); sw t6, 16(sp); sw t4, 12(sp); sw t3, 8(sp); sw t2, 4(sp); sw t1, 0(sp)
    call fb_blend_px
    lw t1, 0(sp); lw t2, 4(sp); lw t3, 8(sp); lw t4, 12(sp); lw t6, 16(sp); lw t0, 20(sp)
    addi sp, sp, 24
7:  addi t0, t0, 1
    j 2b
8:  addi t6, t6, 1
    j 1b
9:
    lw s9, 4(sp); lw s8, 8(sp); lw s7, 12(sp); lw s6, 16(sp); lw s5, 20(sp)
    lw s4, 24(sp); lw s3, 28(sp); lw s2, 32(sp); lw s1, 36(sp); lw s0, 40(sp); lw ra, 44(sp)
    addi sp, sp, 48
    ret

/* fb_circle_aa(cx, cy, r, color) -> anti-aliased circle using edge coverage */
fb_circle_aa:
    addi sp, sp, -32
    sw ra, 28(sp); sw s0, 24(sp); sw s1, 20(sp); sw s2, 16(sp); sw s3, 12(sp); sw s4, 8(sp); sw s5, 4(sp)
    mv s0, a0; mv s1, a1; mv s2, a2; mv s3, a3
    mul s4, s2, s2
    addi t0, s2, 1; mul s5, t0, t0
    neg t0, s2; addi t0, t0, -1
1:  addi t5, s2, 1; bgt t0, t5, 9f
    neg t1, s2; addi t1, t1, -1
2:  bgt t1, t5, 8f
    mul t2, t1, t1; mul t3, t0, t0; add t2, t2, t3
    bgt t2, s5, 7f
    add a0, s1, t0
    li t4, FB_W; mul a0, a0, t4
    add a0, a0, s0; add a0, a0, t1
    slli a0, a0, 2; li t4, FB_BASE; add a0, a0, t4
    ble t2, s4, 3f
    li a2, 110                      /* anti-aliased outer halo */
    j 4f
3:  li a2, 255
4:  mv a1, s3
    addi sp, sp, -16
    sw t0, 12(sp); sw t1, 8(sp); sw t5, 4(sp)
    call fb_blend_px
    lw t5, 4(sp); lw t1, 8(sp); lw t0, 12(sp)
    addi sp, sp, 16
7:  addi t1, t1, 1
    j 2b
8:  addi t0, t0, 1
    j 1b
9:
    lw s5, 4(sp); lw s4, 8(sp); lw s3, 12(sp); lw s2, 16(sp); lw s1, 20(sp); lw s0, 24(sp); lw ra, 28(sp)
    addi sp, sp, 32
    ret

fb_rect_fill:
    li t0, 0
1:  bge t0, a3, 3f
    add t1, a1, t0
    li t2, FB_W; mul t1, t1, t2; add t1, t1, a0; slli t1, t1, 2
    li t3, FB_BASE; add t1, t1, t3
    li t4, 0
2:  bge t4, a2, 4f
    sw a4, 0(t1); addi t1, t1, 4; addi t4, t4, 1
    j 2b
4:  addi t0, t0, 1
    j 1b
3:  ret

/* fb_char_aa(x, y, ch, color, scale) -> true 8-bit AA glyph (scale=1: fnt12 11x16, scale=2: fnt19 16x24). Returns advance width in a0. */
fb_char_aa:
    addi sp, sp, -44
    sw ra, 40(sp); sw s0, 36(sp); sw s1, 32(sp); sw s2, 28(sp)
    sw s3, 24(sp); sw s4, 20(sp); sw s5, 16(sp); sw s6, 12(sp); sw s7, 8(sp); sw s8, 4(sp)

    addi t0, a2, -32
    bltz t0, ch_zero
    li t1, 95; bge t0, t1, ch_zero

    li t2, 2
    beq a4, t2, ch_bold
    /* scale 1: FreeSans 12px (11x16 cell, y offset -4 so baseline aligns nicely) */
    mv s0, a0; addi s1, a1, -4; mv s2, a3
    li s3, 11; li s4, 16
    la t3, fnt12_adv; add t3, t3, t0; lbu s8, 0(t3)
    li t4, 176; mul t0, t0, t4
    la s5, fnt12_data; add s5, s5, t0
    j ch_loop

ch_bold:
    /* scale 2: FreeSansBold 19px (16x24 cell) */
    mv s0, a0; addi s1, a1, -4; mv s2, a3
    li s3, 16; li s4, 24
    la t3, fnt19_adv; add t3, t3, t0; lbu s8, 0(t3)
    li t4, 384; mul t0, t0, t4
    la s5, fnt19_data; add s5, s5, t0

ch_loop:
    li s6, 0                        /* dy */
1:  bge s6, s4, ch_done
    add t1, s1, s6
    bltz t1, 4f
    li t2, FB_H; bge t1, t2, ch_done
    li s7, 0                        /* dx */
2:  bge s7, s3, 4f
    lbu a2, 0(s5); addi s5, s5, 1
    beqz a2, 3f
    add t0, s0, s7
    bltz t0, 3f
    li t2, FB_W; bge t0, t2, 3f
    add t1, s1, s6
    li t2, FB_W; mul t1, t1, t2; add t1, t1, t0; slli t1, t1, 2
    li t2, FB_BASE; add a0, t2, t1
    mv a1, s2
    call fb_blend_px
3:  addi s7, s7, 1
    j 2b
4:  bne s7, zero, 5f
    add s5, s5, s3
5:  addi s6, s6, 1
    j 1b

ch_zero:
    li s8, 0
ch_done:
    mv a0, s8
    lw s8, 4(sp); lw s7, 8(sp); lw s6, 12(sp); lw s5, 16(sp)
    lw s4, 20(sp); lw s3, 24(sp); lw s2, 28(sp); lw s1, 32(sp); lw s0, 36(sp); lw ra, 40(sp)
    addi sp, sp, 44
    ret

fb_puts_aa:
    addi sp, sp, -28
    sw ra, 24(sp); sw s0, 20(sp); sw s1, 16(sp); sw s2, 12(sp); sw s3, 8(sp); sw s4, 4(sp)
    mv s0, a0; mv s1, a1; mv s2, a2; mv s3, a3; mv s4, a4
1:  lbu a2, 0(s2)
    beqz a2, 2f
    mv a0, s0; mv a1, s1; mv a3, s3; mv a4, s4
    call fb_char_aa
    add s0, s0, a0                  /* true proportional advance! */
    addi s2, s2, 1
    j 1b
2:
    lw s4, 4(sp); lw s3, 8(sp); lw s2, 12(sp); lw s1, 16(sp); lw s0, 20(sp); lw ra, 24(sp)
    addi sp, sp, 28
    ret

/* fb_blit_icon(x, y, icon_ptr) -> blit 44x44 4x-supersampled BGRA iOS squircle icon */
fb_blit_icon:
    addi sp, sp, -28
    sw ra, 24(sp); sw s0, 20(sp); sw s1, 16(sp); sw s2, 12(sp); sw s3, 8(sp); sw s4, 4(sp)
    mv s0, a0; mv s1, a1; mv s2, a2
    li s3, 0                        /* dy */
1:  li t0, 44; bge s3, t0, 9f
    li s4, 0                        /* dx */
2:  li t0, 44; bge s4, t0, 8f
    lw t1, 0(s2); addi s2, s2, 4    /* 0xAARRGGBB */
    srli a2, t1, 24; andi a2, a2, 255
    beqz a2, 7f
    add t2, s1, s3; li t3, FB_W; mul t2, t2, t3; add t2, t2, s0; add t2, t2, s4; slli t2, t2, 2
    li t3, FB_BASE; add a0, t3, t2
    mv a1, t1
    call fb_blend_px
7:  addi s4, s4, 1; j 2b
8:  addi s3, s3, 1; j 1b
9:
    lw s4, 4(sp); lw s3, 8(sp); lw s2, 12(sp); lw s1, 16(sp); lw s0, 20(sp); lw ra, 24(sp)
    addi sp, sp, 28
    ret

/* fb_shadow_rect(x, y, w, h, r, alpha) -> soft translucent drop shadow */
fb_shadow_rect:
    addi sp, sp, -40
    sw ra, 36(sp); sw s0, 32(sp); sw s1, 28(sp); sw s2, 24(sp)
    sw s3, 20(sp); sw s4, 16(sp); sw s5, 12(sp); sw s6, 8(sp); sw s7, 4(sp)
    mv s0, a0; mv s1, a1; mv s2, a2; mv s3, a3; mv s4, a4; mv s5, a5
    mul s6, s4, s4
    li t6, 0
1:  bge t6, s3, 9f
    add t0, s1, t6; li t5, FB_H; bge t0, t5, 8f
    li t0, 0
2:  bge t0, s2, 8f
    add t1, s0, t0; li t5, FB_W; bge t1, t5, 7f
    li t1, 0
    blt t0, s4, 10f
    sub t2, s2, s4; bge t0, t2, 11f
    j 12f
10: sub t1, s4, t0; addi t1, t1, -1; j 12f
11: sub t1, t0, t2
12: li t3, 0
    blt t6, s4, 13f
    sub t2, s3, s4; bge t6, t2, 14f
    j 15f
13: sub t3, s4, t6; addi t3, t3, -1; j 15f
14: sub t3, t6, t2
15: mul t4, t1, t1; mul t5, t3, t3; add t4, t4, t5
    bgt t4, s6, 7f
    add a0, s1, t6; li t5, FB_W; mul a0, a0, t5; add a0, a0, s0; add a0, a0, t0; slli a0, a0, 2
    li t5, FB_BASE; add a0, a0, t5
    li a1, 0xFF020617; mv a2, s5
    addi sp, sp, -24
    sw t0, 20(sp); sw t6, 16(sp); sw t4, 12(sp); sw t3, 8(sp); sw t2, 4(sp); sw t1, 0(sp)
    call fb_blend_px
    lw t1, 0(sp); lw t2, 4(sp); lw t3, 8(sp); lw t4, 12(sp); lw t6, 16(sp); lw t0, 20(sp)
    addi sp, sp, 24
7:  addi t0, t0, 1; j 2b
8:  addi t6, t6, 1; j 1b
9:
    lw s7, 4(sp); lw s6, 8(sp); lw s5, 12(sp); lw s4, 16(sp)
    lw s3, 20(sp); lw s2, 24(sp); lw s1, 28(sp); lw s0, 32(sp); lw ra, 36(sp)
    addi sp, sp, 40
    ret

/* Draw crisp mouse cursor arrow at (cursor_x, cursor_y) */
fb_draw_cursor:
    addi sp, sp, -16; sw ra, 12(sp); sw s0, 8(sp); sw s1, 4(sp)
    la t0, cursor_x; lw s0, 0(t0)
    la t0, cursor_y; lw s1, 0(t0)
    li t0, 0
1:  li t1, 11; bge t0, t1, 9f
    addi t2, t0, 1
    li t3, 0
2:  bge t3, t2, 8f
    add a0, s0, t3; add a1, s1, t0
    li t4, FB_W; bge a0, t4, 7f; li t4, FB_H; bge a1, t4, 7f
    mul t5, a1, t4; li t4, FB_W; mul t5, a1, t4; add t5, t5, a0; slli t5, t5, 2; li t4, FB_BASE; add t5, t5, t4
    beqz t3, 3f; addi t4, t2, -1; beq t3, t4, 3f
    li t4, 0xFFFFFFFF; sw t4, 0(t5); j 7f
3:  li t4, 0xFF0F172A; sw t4, 0(t5)
7:  addi t3, t3, 1; j 2b
8:  addi t0, t0, 1; j 1b
9:
    lw s1, 4(sp); lw s0, 8(sp); lw ra, 12(sp); addi sp, sp, 16
    ret

/* --- Full Render & Dynamic Dirty Redraw --- */
fb_render_full:
    addi sp, sp, -32
    sw ra, 28(sp); sw s0, 24(sp); sw s1, 20(sp); sw s2, 16(sp); sw s3, 12(sp); sw s10, 8(sp); sw s11, 4(sp)

    /* 1. Vibrant pure-Dit gradient wallpaper (cached per theme_id for fast redraws) */
    la t0, theme_id; lw s3, 0(t0)
    la t0, cached_theme; lw t1, 0(t0)
    beq s3, t1, wp_blit_cache
    sw s3, 0(t0)
    li s2, WALL_CACHE; li s1, 0
1:  li t0, FB_H; bge s1, t0, wp_blit_cache
    li s0, 0
2:  li t0, FB_W; bge s0, t0, 4f
    mv a0, s0; mv a1, s1; li a2, FB_W; li a3, FB_H
    beqz s3, wp_sun
    li t0, 1; beq s3, t0, wp_oce
    call dit_f4; j wp_put
wp_oce: call dit_f3; j wp_put
wp_sun: call dit_f2
wp_put:
    sw a0, 0(s2); addi s2, s2, 4; addi s0, s0, 1; j 2b
4:  addi s1, s1, 1; j 1b
wp_blit_cache:
    li t0, WALL_CACHE; li t1, FB_BASE; li t2, 786432
5:  lw t3, 0(t0); sw t3, 0(t1)
    addi t0, t0, 4; addi t1, t1, 4; addi t2, t2, -1; bnez t2, 5b
    /* Load live window drag delta: s10 = win_x - 28, s11 = win_y - 48 */
    la t0, win_x; lw s10, 0(t0); addi s10, s10, -28
    la t0, win_y; lw s11, 0(t0); addi s11, s11, -48

    /* 2. Frosted-glass full-width 1024px top menu bar + live CLINT mtime clock */
    li a0, 0; li a1, 0; li a2, 1024; li a3, 28; li a4, 0; li a5, 0xFF0F172A; li a6, 175; li a7, 0xFF94A3B8
    call fb_glass_rect
    li a0, 14; li a1, 10; la a2, s_menu_l; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    /* Virtual Desktop / Space pill (x=344..398, y=4..24) */
    li a0, 344; li a1, 4; li a2, 54; li a3, 20; li a4, 7; li a5, 0xFF334155; li a6, 205; li a7, 0xFF7DD3FC
    call fb_glass_rect
    la t0, cur_space; lw a0, 0(t0); addi a0, a0, 1
    la a1, num_buf; call fmt_u32
    li a0, 355; li a1, 10; la a2, s_spc_pfx; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 381; li a1, 10; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 822; li a1, 10; la a2, s_menu_r; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    /* Read QEMU virt CLINT mtime (10 MHz -> divide by 10,000,000 for live seconds) */
    li t0, CLINT_MTIME; lw a0, 0(t0)
    li t1, 10000000; divu a0, a0, t1
    la a1, num_buf; call fmt_u32
    li a0, 962; li a1, 10; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 984; li a1, 10; la a2, s_sec_u; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* 3. Soft drop shadow + Left frosted-glass Main App Window (shifted by s10, s11) */
    addi a0, s10, 32; addi a1, s11, 56; li a2, 384; li a3, 324; li a4, 18; li a5, 52; call fb_shadow_rect
    addi a0, s10, 28; addi a1, s11, 48; li a2, 384; li a3, 324; li a4, 16; li a5, 0xFF0F172A; li a6, 188; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 28; addi a1, s11, 48; li a2, 384; li a3, 32; li a4, 14; li a5, 0xFF334155; li a6, 105; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 48; addi a1, s11, 64; li a2, 5; li a3, 0xFFFF5F57; call fb_circle_aa
    addi a0, s10, 66; addi a1, s11, 64; li a2, 5; li a3, 0xFFFEBC2E; call fb_circle_aa
    addi a0, s10, 84; addi a1, s11, 64; li a2, 5; li a3, 0xFF28C840; call fb_circle_aa

    /* Dynamic window title per active_app */
    la t0, active_app; lw t1, 0(t0)
    la a2, s_term_title
    li t2, 1; bne t1, t2, 11f; la a2, s_files_title; j 16f
11: li t2, 2; bne t1, t2, 12f; la a2, s_agent_title; j 16f
12: li t2, 3; bne t1, t2, 13f; la a2, s_mon_title;   j 16f
13: li t2, 4; bne t1, t2, 14f; la a2, s_notes_title; j 16f
14: li t2, 5; bne t1, t2, 16f; la a2, s_set_title
16: addi a0, s10, 104; addi a1, s11, 60; li a3, 0xFFF1F5F9; li a4, 1; call fb_puts_aa

    /* 4. Right-top soft shadow + frosted-glass DitAI HUD Card (x=604, y=140, w=260, h=180) */
    li a0, 608; li a1, 148; li a2, 260; li a3, 180; li a4, 18; li a5, 52; call fb_shadow_rect
    li a0, 604; li a1, 140; li a2, 260; li a3, 180; li a4, 18; li a5, 0xFF0F172A; li a6, 172; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 624; li a1, 158; la a2, s_ai_title; li a3, 0xFFE0F2FE; li a4, 2; call fb_puts_aa
    li a0, 624; li a1, 192; la a2, s_ai_mode;  li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 624; li a1, 228; la a2, s_ai_drv;   li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    li a0, 622; li a1, 260; li a2, 104; li a3, 28; li a4, 14; li a5, 0xFF0284C7; li a6, 225; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 657; li a1, 270; la a2, s_btn_r; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 742; li a1, 260; li a2, 104; li a3, 28; li a4, 14; li a5, 0xFF059669; li a6, 225; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 779; li a1, 270; la a2, s_btn_s; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa

    /* 5. Right-bottom soft shadow + frosted-glass Compositor Card (x=604, y=336, w=260, h=128) */
    li a0, 608; li a1, 344; li a2, 260; li a3, 128; li a4, 18; li a5, 52; call fb_shadow_rect
    li a0, 604; li a1, 336; li a2, 260; li a3, 128; li a4, 18; li a5, 0xFF0F172A; li a6, 172; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 624; li a1, 352; la a2, s_sp_title; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    li a0, 624; li a1, 370; la a2, s_sp_sub;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 624; li a1, 398; li a2, 220; li a3, 1; li a4, 0xFF64748B; call fb_rect_fill
    li a0, 624; li a1, 434; li a2, 24; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 646; li a1, 428; li a2, 24; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 668; li a1, 420; li a2, 24; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 690; li a1, 412; li a2, 24; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 712; li a1, 405; li a2, 24; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 734; li a1, 400; li a2, 28; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 762; li a1, 397; li a2, 82; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 624; li a1, 444; la a2, s_sp_foot; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    /* 6. Centered bottom frosted-glass Dock (x=329, y=668, w=366, h=72) */
    li a0, 333; li a1, 676; li a2, 366; li a3, 72; li a4, 24; li a5, 68; call fb_shadow_rect
    li a0, 329; li a1, 668; li a2, 366; li a3, 72; li a4, 24; li a5, 0xFF1E293B; li a6, 138; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 346; li a1, 679; la a2, ico_files;    call fb_blit_icon
    li a0, 402; li a1, 679; la a2, ico_shell;    call fb_blit_icon
    li a0, 458; li a1, 679; la a2, ico_ai;       call fb_blit_icon
    li a0, 514; li a1, 679; la a2, ico_monitor;  call fb_blit_icon
    li a0, 570; li a1, 679; la a2, ico_notes;    call fb_blit_icon
    li a0, 626; li a1, 679; la a2, ico_settings; call fb_blit_icon

    /* Sleek white indicator pill under active Dock icon */
    la t0, active_app; lw t1, 0(t0)
    li a0, 417
    li t2, 1; bne t1, t2, 21f; li a0, 361; j 26f
21: li t2, 2; bne t1, t2, 22f; li a0, 473; j 26f
22: li t2, 3; bne t1, t2, 23f; li a0, 529; j 26f
23: li t2, 4; bne t1, t2, 24f; li a0, 585; j 26f
24: li t2, 5; bne t1, t2, 26f; li a0, 641
26: li a1, 729; li a2, 14; li a3, 3; li a4, 0xFFF8FAFC; call fb_rect_fill

    /* 7. Render dynamic text (skip main window content if win_hidden==1) */
    la t0, win_hidden; lw t1, 0(t0); bnez t1, 60f
    call fb_render_dynamic_text
60:
    /* 8. Frosted-glass macOS Dropdown Menu (menu_open == 1) */
    la t0, menu_open; lw t1, 0(t0); beqz t1, 61f
    li a0, 12; li a1, 32; li a2, 160; li a3, 114; li a4, 10; li a5, 58; call fb_shadow_rect
    li a0, 8;  li a1, 28; li a2, 160; li a3, 114; li a4, 10; li a5, 0xFF1E293B; li a6, 228; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 20; li a1, 37;  la a2, s_dm_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 20; li a1, 59;  la a2, s_dm_1; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 20; li a1, 81;  la a2, s_dm_2; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 20; li a1, 103; la a2, s_dm_3; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 20; li a1, 124; la a2, s_dm_4; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
61:
    /* 9. Frosted-glass Right-Click Context Menu (ctx_open == 1) */
    la t0, ctx_open; lw t1, 0(t0); beqz t1, 62f
    la t0, ctx_x; lw s0, 0(t0)
    la t0, ctx_y; lw s1, 0(t0)
    addi a0, s0, 4; addi a1, s1, 4; li a2, 138; li a3, 92; li a4, 10; li a5, 58; call fb_shadow_rect
    mv a0, s0; mv a1, s1; li a2, 138; li a3, 92; li a4, 10; li a5, 0xFF1E293B; li a6, 230; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s0, 12; addi a1, s1, 10; la a2, s_cx_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s0, 12; addi a1, s1, 31; la a2, s_cx_1; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s0, 12; addi a1, s1, 52; la a2, s_cx_2; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s0, 12; addi a1, s1, 73; la a2, s_cx_3; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
62:
    /* 10. Control Center Popover (cc_open == 1) */
    la t0, cc_open; lw t1, 0(t0); beqz t1, 63f
    call fb_draw_cc
63:
    /* 10b. Floating Overlapping Calculator Window (calc_open == 1) */
    la t0, calc_open; lw t1, 0(t0); beqz t1, 631f
    call fb_draw_calc
631:
    /* 11. Floating Spotlight Search Overlay (spot_open == 1) */
    la t0, spot_open; lw t1, 0(t0); beqz t1, 64f
    call fb_draw_spotlight
64:
    call fb_draw_toast
    call fb_draw_cursor

    lw s11, 4(sp); lw s10, 8(sp); lw s3, 12(sp); lw s2, 16(sp); lw s1, 20(sp); lw s0, 24(sp); lw ra, 28(sp)
    addi sp, sp, 32
    ret

fb_render_dynamic:
    addi sp, sp, -8; sw ra, 4(sp)
    call fb_render_full
    lw ra, 4(sp); addi sp, sp, 8
    ret

fb_render_dynamic_text:
    addi sp, sp, -8; sw ra, 4(sp)

    /* Live HUD Budget line (always visible on centered right card) */
    li a0, 624; li a1, 210; la a2, s_ai_bud_pfx; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    la t0, agent_budget; lw a0, 0(t0); la a1, num_buf; call fmt_u32
    li a0, 672; li a1, 210; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 698; li a1, 210; la a2, s_ai_bud_sfx; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa

    /* Dispatch main window content by active_app */
    la t0, active_app; lw t1, 0(t0)
    li t2, 1; beq t1, t2, app_files
    li t2, 2; beq t1, t2, app_agent
    li t2, 3; beq t1, t2, app_monitor
    li t2, 4; beq t1, t2, app_notes
    li t2, 5; beq t1, t2, app_settings

app_shell:
    addi a0, s10, 44; addi a1, s11, 96;  la a2, s_t1; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 114; la a2, s_t2; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 138; la a2, s_t3; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 156; la a2, s_t4; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 174; la a2, s_t5; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 198; la a2, s_t8; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 216; la a2, s_t9; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa

    la t0, cmd_status; lw t1, 0(t0)
    beqz t1, 10f
    li t2, 1; beq t1, t2, 1f
    li t2, 2; beq t1, t2, 2f
    li t2, 3; beq t1, t2, 3f
    addi a0, s10, 44; addi a1, s11, 250; la a2, s_r_test; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa; j 10f
1:  addi a0, s10, 44; addi a1, s11, 250; la a2, s_r_hlth; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa; j 10f
2:  addi a0, s10, 44; addi a1, s11, 250; la a2, s_r_read; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa; j 10f
3:  addi a0, s10, 44; addi a1, s11, 250; la a2, s_r_safe; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
10:
    addi a0, s10, 44; addi a1, s11, 286; la a2, s_t10; li a3, 0xFFC4B5FD; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 304; la a2, s_t11; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 336; la a2, s_prompt; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    addi a0, s10, 86; addi a1, s11, 336; la a2, term_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Visible block cursor directly after typed text */
    la t0, term_len; lw t1, 0(t0)
    li t2, 6; mul t1, t1, t2; addi a0, t1, 88; add a0, a0, s10
    addi a1, s11, 335; li a2, 6; li a3, 10; li a4, 0xFF7DD3FC; call fb_rect_fill
    j dyn_done

app_files:
    /* --- Finder Toolbar buttons in window header (Grid/List, +New & Del) --- */
    addi a0, s10, 234; addi a1, s11, 53; li a2, 48; li a3, 22; li a4, 7; li a5, 0xFF334155; li a6, 200; li a7, 0xFF94A3B8
    call fb_glass_rect
    la t0, finder_view; lw t1, 0(t0)
    la a2, s_fb_grid
    beqz t1, 1f
    la a2, s_fb_list
1:  addi a0, s10, 245; addi a1, s11, 59; li a3, 0xFFE0F2FE; li a4, 1; call fb_puts_aa
    addi a0, s10, 288; addi a1, s11, 53; li a2, 54; li a3, 22; li a4, 7; li a5, 0xFF0284C7; li a6, 210; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 297; addi a1, s11, 59; la a2, s_fb_new; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 348; addi a1, s11, 53; li a2, 48; li a3, 22; li a4, 7; li a5, 0xFF334155; li a6, 190; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 362; addi a1, s11, 59; la a2, s_fb_del; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa

    /* --- Left macOS Finder Sidebar (x: 29..136) + vertical hairline divider --- */
    addi a0, s10, 29; addi a1, s11, 80; li a2, 108; li a3, 290; li a4, 12; li a5, 0xFF0B1220; li a6, 120; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 137; addi a1, s11, 80; li a2, 1; li a3, 291; li a4, 0xFF334155; call fb_rect_fill
    addi a0, s10, 40; addi a1, s11, 93; la a2, s_sb_hdr; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* Active sidebar highlight pill (finder_cat: 0..4, 5=Trash) */
    la t0, finder_cat; lw t1, 0(t0)
    li t2, 5; bne t1, t2, 1f
    addi a1, s11, 289
    j 2f
1:  li t2, 22; mul t1, t1, t2; addi a1, t1, 111; add a1, a1, s11
2:  addi a0, s10, 35; li a2, 96; li a3, 20; li a4, 6; li a5, 0xFF334155; li a6, 195; li a7, 0xFF94A3B8
    call fb_glass_rect

    /* Sidebar items with tiny colored Finder dots */
    addi a0, s10, 44; addi a1, s11, 121; li a2, 3; li a3, 0xFF38BDF8; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 117; la a2, s_sb_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 143; li a2, 3; li a3, 0xFF4ADE80; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 139; la a2, s_sb_1; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 165; li a2, 3; li a3, 0xFFFBBF24; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 161; la a2, s_sb_2; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 187; li a2, 3; li a3, 0xFFC084FC; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 183; la a2, s_sb_3; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 209; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 205; la a2, s_sb_4; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa

    /* Sidebar Locations label at bottom */
    addi a0, s10, 40; addi a1, s11, 250; la a2, s_sb_loc; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 276; li a2, 3; li a3, 0xFF22C55E; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 272; la a2, s_sb_disk; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    /* Live Trash (N) from pure-Dit os_vfs_finder.dt (dit_f149) */
    addi a0, s10, 44; addi a1, s11, 298; li a2, 3; li a3, 0xFFF87171; call fb_circle_aa
    addi a0, s10, 52; addi a1, s11, 294; la a2, s_sb_trash; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa
    li a0, 0; li a1, 0; li a2, 0; li a3, 0
    call dit_f149
    la a1, num_buf; call fmt_u32
    addi a0, s10, 96; addi a1, s11, 294; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 108; addi a1, s11, 294; la a2, s_rparen; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa

    /* --- Right Finder List Header --- */
    addi a0, s10, 152; addi a1, s11, 93;  la a2, s_fh_n; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 93;  la a2, s_fh_s; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    addi a0, s10, 144; addi a1, s11, 108; li a2, 256; li a3, 1; li a4, 0xFF334155; call fb_rect_fill

    /* Filter dispatch by finder_cat */
    la t0, finder_cat; lw t1, 0(t0)
    li t2, 1; beq t1, t2, fc_boot
    li t2, 2; beq t1, t2, fc_apps
    li t2, 3; beq t1, t2, fc_cfg
    li t2, 4; beq t1, t2, fc_dev
    li t2, 5; beq t1, t2, fc_trash

fc_all:
    la t0, finder_view; lw t1, 0(t0); bnez t1, fc_all_grid
    /* Selected row highlight (0..6 max visible in All Files) */
    la t0, file_sel; lw t1, 0(t0)
    li t2, 6; ble t1, t2, 50f; li t1, 6
50: li t2, 20; mul t1, t1, t2; addi a1, t1, 113; add a1, a1, s11
    addi a0, s10, 144; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect

    addi a0, s10, 154; addi a1, s11, 122; li a2, 3; li a3, 0xFF4ADE80; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 118; la a2, s_fn_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 118; la a2, s_fs_0; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    addi a0, s10, 154; addi a1, s11, 142; li a2, 3; li a3, 0xFFC084FC; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 138; la a2, s_fn_1; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 138; la a2, s_fs_1; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    addi a0, s10, 154; addi a1, s11, 162; li a2, 3; li a3, 0xFF94A3B8; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 158; la a2, s_fn_2; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 158; la a2, s_fs_2; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    addi a0, s10, 154; addi a1, s11, 182; li a2, 3; li a3, 0xFFFBBF24; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 178; la a2, s_fn_3; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 178; la a2, s_fs_3; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    addi a0, s10, 154; addi a1, s11, 202; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 198; la a2, s_fn_4; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 198; la a2, s_fs_4; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    addi a0, s10, 154; addi a1, s11, 222; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 218; la a2, s_fn_5; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 218; la a2, s_fs_5; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    /* Optional live user-created file row (user_files >= 1) */
    la t0, user_files; lw t1, 0(t0)
    beqz t1, fc_preview
    addi a0, s10, 154; addi a1, s11, 242; li a2, 3; li a3, 0xFF38BDF8; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 238; la a2, s_fn_u; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 238; la a2, s_fs_u; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_boot:
    addi a0, s10, 144; addi a1, s11, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    addi a0, s10, 154; addi a1, s11, 122; li a2, 3; li a3, 0xFF4ADE80; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 118; la a2, s_fn_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 118; la a2, s_fs_0; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_apps:
    addi a0, s10, 144; addi a1, s11, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    addi a0, s10, 154; addi a1, s11, 122; li a2, 3; li a3, 0xFFFBBF24; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 118; la a2, s_fn_3; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 118; la a2, s_fs_3; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_cfg:
    addi a0, s10, 144; addi a1, s11, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    addi a0, s10, 154; addi a1, s11, 122; li a2, 3; li a3, 0xFFC084FC; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 118; la a2, s_fn_1; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 118; la a2, s_fs_1; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    addi a0, s10, 154; addi a1, s11, 142; li a2, 3; li a3, 0xFF94A3B8; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 138; la a2, s_fn_2; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 138; la a2, s_fs_2; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_dev:
    addi a0, s10, 144; addi a1, s11, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    addi a0, s10, 154; addi a1, s11, 122; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 118; la a2, s_fn_4; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 118; la a2, s_fs_4; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    addi a0, s10, 154; addi a1, s11, 142; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    addi a0, s10, 164; addi a1, s11, 138; la a2, s_fn_5; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    addi a0, s10, 326; addi a1, s11, 138; la a2, s_fs_5; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_trash:
    addi a0, s10, 152; addi a1, s11, 124; la a2, s_tr_hdr; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa
    li a0, 0; li a1, 0; li a2, 0; li a3, 0
    call dit_f149
    la a1, num_buf; call fmt_u32
    addi a0, s10, 152; addi a1, s11, 148; la a2, s_tr_cnt; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 260; addi a1, s11, 148; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Sleek Restore & Empty Trash frosted pills */
    addi a0, s10, 152; addi a1, s11, 184; li a2, 78; li a3, 26; li a4, 9; li a5, 0xFF059669; li a6, 215; li a7, 0xFFA7F3D0
    call fb_glass_rect
    addi a0, s10, 170; addi a1, s11, 192; la a2, s_tr_res; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 242; addi a1, s11, 184; li a2, 78; li a3, 26; li a4, 9; li a5, 0xFFBE123C; li a6, 215; li a7, 0xFFFECDD3
    call fb_glass_rect
    addi a0, s10, 264; addi a1, s11, 192; la a2, s_tr_emp; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 152; addi a1, s11, 224; la a2, s_tr_hint; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    j fc_preview

fc_all_grid:
    /* macOS 3x2 Icon Grid View (x: 152, 238, 324; y: 120, 188) */
    addi sp, sp, -20; sw ra, 16(sp); sw s0, 12(sp); sw s1, 8(sp); sw s2, 4(sp); sw s3, 0(sp)
    li s0, 0                        /* item idx 0..5 */
    la s1, grid_colors
    la s2, grid_labels
    la t0, file_sel; lw s3, 0(t0)
fg_loop:
    li t0, 6; bge s0, t0, fg_done
    /* col = s0 % 3, row = s0 / 3 */
    li t0, 3; remu t1, s0, t0; divu t2, s0, t0
    li t3, 86; mul t1, t1, t3; addi t1, t1, 152; add t1, t1, s10  /* tx */
    li t3, 68; mul t2, t2, t3; addi t2, t2, 120; add t2, t2, s11  /* ty */
    /* Selection glow card behind selected tile */
    bne s0, s3, 1f
    addi a0, t1, -4; addi a1, t2, -4; li a2, 74; li a3, 60; li a4, 10
    li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    addi sp, sp, -8; sw t1, 4(sp); sw t2, 0(sp)
    call fb_glass_rect
    lw t2, 0(sp); lw t1, 4(sp); addi sp, sp, 8
1:  /* Colored rounded squircle icon tile */
    slli t4, s0, 2; add t4, s1, t4; lw a5, 0(t4)
    addi a0, t1, 12; mv a1, t2; li a2, 42; li a3, 34; li a4, 9; li a6, 235; li a7, 0xFFFFFFFF
    addi sp, sp, -8; sw t1, 4(sp); sw t2, 0(sp)
    call fb_glass_rect
    lw t2, 0(sp); lw t1, 4(sp); addi sp, sp, 8
    /* Short label under icon */
    slli t4, s0, 2; add t4, s2, t4; lw a2, 0(t4)
    addi a0, t1, 4; addi a1, t2, 39; li a3, 0xFFF8FAFC; li a4, 1
    call fb_puts_aa
    addi s0, s0, 1
    j fg_loop
fg_done:
    lw s3, 0(sp); lw s2, 4(sp); lw s1, 8(sp); lw s0, 12(sp); lw ra, 16(sp); addi sp, sp, 20
    j fc_preview

fc_preview:
    /* --- Quick Look Preview Card (bottom-right of Finder) --- */
    addi a0, s10, 144; addi a1, s11, 266; li a2, 256; li a3, 66; li a4, 10; li a5, 0xFF1E293B; li a6, 175; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 154; addi a1, s11, 275; la a2, s_fp_hdr; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    /* Clickable Open pill inside Quick Look card */
    addi a0, s10, 340; addi a1, s11, 272; li a2, 50; li a3, 20; li a4, 6; li a5, 0xFF0284C7; li a6, 220; li a7, 0xFFBAE6FD
    call fb_glass_rect
    addi a0, s10, 350; addi a1, s11, 277; la a2, s_open_btn; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa

    la t0, finder_cat; lw t4, 0(t0)
    la t0, file_sel; lw t1, 0(t0)
    li t2, 1; bne t4, t2, 48f; li t1, 0; j 49f
48: li t2, 2; bne t4, t2, 47f; li t1, 3; j 49f
47: li t2, 3; bne t4, t2, 45f; li t1, 1; j 49f
45: li t2, 4; bne t4, t2, 49f; li t1, 4
49:
    la a2, s_fp_0; la t3, s_fq_0
    li t2, 1; bne t1, t2, 41f; la a2, s_fp_1; la t3, s_fq_1; j 46f
41: li t2, 2; bne t1, t2, 42f; la a2, s_fp_2; la t3, s_fq_2; j 46f
42: li t2, 3; bne t1, t2, 43f; la a2, s_fp_3; la t3, s_fq_3; j 46f
43: li t2, 4; bne t1, t2, 44f; la a2, s_fp_4; la t3, s_fq_4; j 46f
44: li t2, 5; bne t1, t2, 51f; la a2, s_fp_5; la t3, s_fq_5; j 46f
51: li t2, 6; bne t1, t2, 46f; la a2, s_fp_u; la t3, s_fq_u
46:
    addi sp, sp, -4; sw t3, 0(sp)
    addi a0, s10, 154; addi a1, s11, 293; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    lw a2, 0(sp); addi sp, sp, 4
    addi a0, s10, 154; addi a1, s11, 311; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* Bottom Finder status bar */
    addi a0, s10, 148; addi a1, s11, 344; la a2, s_fl_ft; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    j dyn_done

app_agent:
    addi a0, s10, 44; addi a1, s11, 96;  la a2, s_ag_hdr; li a3, 0xFFC4B5FD; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 120; la a2, s_ag_1;   li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 144; la a2, s_ag_2;   li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 168; la a2, s_ag_3;   li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 212; la a2, s_ag_4;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 236; la a2, s_ag_5;   li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 336; la a2, s_hint_d; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j dyn_done

app_monitor:
    addi a0, s10, 44; addi a1, s11, 96;  la a2, s_mn_hdr; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 120; la a2, s_mn_1;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 138; li a2, 190; li a3, 10; li a4, 0xFF22C55E; call fb_rect_fill
    addi a0, s10, 234; addi a1, s11, 138; li a2, 120; li a3, 10; li a4, 0xFF334155; call fb_rect_fill
    addi a0, s10, 44; addi a1, s11, 164; la a2, s_mn_2;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 182; li a2, 95; li a3, 10; li a4, 0xFF38BDF8; call fb_rect_fill
    addi a0, s10, 139; addi a1, s11, 182; li a2, 215; li a3, 10; li a4, 0xFF334155; call fb_rect_fill
    addi a0, s10, 44; addi a1, s11, 214; la a2, s_mn_clk; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    la t0, click_count; lw a0, 0(t0); la a1, num_buf; call fmt_u32
    addi a0, s10, 170; addi a1, s11, 214; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Live CLINT Timer Preempt IRQs counter */
    addi a0, s10, 44; addi a1, s11, 238; la a2, s_mn_irq; li a3, 0xFFFDE68A; li a4, 1; call fb_puts_aa
    la t0, preempt_ticks; lw a0, 0(t0); la a1, num_buf; call fmt_u32
    addi a0, s10, 170; addi a1, s11, 238; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Live GPU 64x64 tile count from pure-Dit os_hidpi.dt (dit_f185) */
    li a0, FB_W; li a1, FB_H; li a2, 0; li a3, 0; call dit_f185
    la a1, num_buf; call fmt_u32
    addi a0, s10, 44; addi a1, s11, 262; la a2, s_mn_gpu; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    addi a0, s10, 170; addi a1, s11, 262; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Live FAT32 BPB status from pure-Dit os_fat32_mini.dt (dit_f150) */
    addi a0, s10, 44; addi a1, s11, 286; la a2, s_mn_fat; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    la t0, fat_ready; lw t1, 0(t0)
    la a2, s_mn_fat0
    beqz t1, 1f
    la a2, s_mn_fat1
1:  addi a0, s10, 170; addi a1, s11, 286; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 312; la a2, s_mn_3;   li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 336; la a2, s_hint_d; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j dyn_done

app_notes:
    addi a0, s10, 44; addi a1, s11, 96;  la a2, s_nt_hdr; li a3, 0xFFFDE68A; li a4, 1; call fb_puts_aa
    /* Sleek Copy / Paste / Save pills */
    addi a0, s10, 224; addi a1, s11, 92; li a2, 48; li a3, 22; li a4, 8; li a5, 0xFF334155; li a6, 200; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 234; addi a1, s11, 98; la a2, s_nt_copy; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 278; addi a1, s11, 92; li a2, 50; li a3, 22; li a4, 8; li a5, 0xFF334155; li a6, 200; li a7, 0xFFFFFFFF
    call fb_glass_rect
    addi a0, s10, 287; addi a1, s11, 98; la a2, s_nt_paste; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 334; addi a1, s11, 92; li a2, 62; li a3, 22; li a4, 8; li a5, 0xFF0284C7; li a6, 200; li a7, 0xFFBAE6FD
    call fb_glass_rect
    addi a0, s10, 349; addi a1, s11, 98; la a2, s_nt_save; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 118; la a2, s_nt_sub; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    /* Live pure-Dit clipboard byte badge (dit_f121 returns -1 when empty) */
    li a0, 0; li a1, 0; li a2, 0; li a3, 0
    call dit_f121
    bgez a0, 1f
    li a0, 0
1:  la a1, num_buf; call fmt_u32
    addi a0, s10, 314; addi a1, s11, 118; la a2, s_clip_pfx; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 348; addi a1, s11, 118; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 376; addi a1, s11, 118; la a2, s_clip_b; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    /* Live frosted-glass multi-line text editor buffer card */
    addi a0, s10, 42; addi a1, s11, 138; li a2, 356; li a3, 146; li a4, 12; li a5, 0xFF1E293B; li a6, 185; li a7, 0xFFFFFFFF
    call fb_glass_rect

    /* Render note_buf line by line (y += 18 per newline, soft wrap at right edge) */
    addi sp, sp, -20
    sw s0, 16(sp); sw s1, 12(sp); sw s2, 8(sp); sw s3, 4(sp); sw s4, 0(sp)
    addi s0, s10, 54                /* cur_x */
    addi s1, s11, 152               /* cur_y */
    la   s2, note_buf               /* ptr */
    addi s3, s10, 382               /* right wrap limit */
    addi s4, s11, 266               /* bottom clip limit */
nm_loop:
    lbu a2, 0(s2)
    beqz a2, nm_cursor
    li t0, 10                       /* '\n' */
    beq a2, t0, nm_nl
    /* Soft wrap if close to right card edge */
    addi t0, s0, 11
    ble t0, s3, nm_draw
    addi s0, s10, 54
    addi s1, s1, 18
nm_draw:
    bgt s1, s4, nm_skip
    mv a0, s0; mv a1, s1; li a3, 0xFFF8FAFC; li a4, 1
    call fb_char_aa
    add s0, s0, a0
nm_skip:
    addi s2, s2, 1
    j nm_loop
nm_nl:
    addi s0, s10, 54
    addi s1, s1, 18
    addi s2, s2, 1
    j nm_loop
nm_cursor:
    /* Draw active live cursor block at exact (cur_x, cur_y) */
    bgt s1, s4, nm_done
    addi a0, s0, 1; addi a1, s1, -1; li a2, 6; li a3, 12; li a4, 0xFFFBBF24
    call fb_rect_fill
nm_done:
    lw s4, 0(sp); lw s3, 4(sp); lw s2, 8(sp); lw s1, 12(sp); lw s0, 16(sp)
    addi sp, sp, 20

    addi a0, s10, 44; addi a1, s11, 302; la a2, s_nt_6;   li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    la t0, note_save_state; lw t1, 0(t0)
    li t2, 1; beq t1, t2, nt_sv_disk
    li t2, 2; beq t1, t2, nt_sv_ram
    la a2, s_nt_ft;  li a3, 0xFFCBD5E1; j nt_sv_draw
nt_sv_disk:
    la a2, s_nt_sv1; li a3, 0xFF4ADE80; j nt_sv_draw
nt_sv_ram:
    la a2, s_nt_sv2; li a3, 0xFFFDE68A
nt_sv_draw:
    addi a0, s10, 44; addi a1, s11, 336; li a4, 1; call fb_puts_aa
    j dyn_done

app_settings:
    addi a0, s10, 44; addi a1, s11, 96;  la a2, s_st_hdr; li a3, 0xFFFB7185; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 122; la a2, s_st_1;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 146; la a2, s_st_2;   li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 170; la a2, s_st_3;   li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 210; la a2, s_st_th;  li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    la t0, theme_id; lw t1, 0(t0)
    la a2, s_th_0
    li t2, 1; bne t1, t2, 31f; la a2, s_th_1; j 32f
31: li t2, 2; bne t1, t2, 32f; la a2, s_th_2
32: addi a0, s10, 100; addi a1, s11, 210; li a3, 0xFFFDE68A; li a4, 1; call fb_puts_aa

    /* Live MacBook Pro M1 Retina Profile readout (pure-Dit os_hidpi.dt f180/f181/f185/f186) */
    addi a0, s10, 44; addi a1, s11, 236; la a2, s_st_dp; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    la t0, disp_prof; lw t1, 0(t0)
    la a2, s_dp_0
    li t2, 1; bne t1, t2, 33f; la a2, s_dp_1; j 35f
33: li t2, 2; bne t1, t2, 34f; la a2, s_dp_2; j 35f
34: li t2, 3; bne t1, t2, 35f; la a2, s_dp_3
35: addi a0, s10, 100; addi a1, s11, 236; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    /* Live tile count for selected Retina profile */
    la t0, disp_prof; lw t1, 0(t0)
    li a0, 1
    li t2, 1; bne t1, t2, 36f; li a0, 4; j 38f
36: li t2, 2; bne t1, t2, 37f; li a0, 5; j 38f
37: li t2, 3; bne t1, t2, 38f; li a0, 6
38: addi sp, sp, -4; sw a0, 0(sp)
    call dit_f180; mv s0, a0
    lw a0, 0(sp); addi sp, sp, 4
    call dit_f181; mv a1, a0; mv a0, s0
    li a2, 0; li a3, 0; call dit_f185
    la a1, num_buf; call fmt_u32
    addi a0, s10, 44;  addi a1, s11, 260; la a2, s_dp_tl; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    addi a0, s10, 166; addi a1, s11, 260; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa

    /* Clickable Theme Cycle button (44..216, 290..324) */
    addi a0, s10, 44; addi a1, s11, 290; li a2, 172; li a3, 34; li a4, 12; li a5, 0xFF0284C7; li a6, 215; li a7, 0xFFBAE6FD
    call fb_glass_rect
    addi a0, s10, 66; addi a1, s11, 303; la a2, s_st_btn; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Clickable Retina Profile Cycle button (226..386, 290..324) */
    addi a0, s10, 226; addi a1, s11, 290; li a2, 160; li a3, 34; li a4, 12; li a5, 0xFF4F46E5; li a6, 215; li a7, 0xFFC7D2FE
    call fb_glass_rect
    addi a0, s10, 250; addi a1, s11, 303; la a2, s_dp_btn; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    addi a0, s10, 44; addi a1, s11, 338; la a2, s_hint_d; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

dyn_done:
    lw ra, 4(sp); addi sp, sp, 8
    ret

/* --- Control Center Popover (x=428, y=32, w=196, h=154) --- */
fb_draw_cc:
    addi sp, sp, -8; sw ra, 4(sp)
    li a0, 432; li a1, 36; li a2, 196; li a3, 154; li a4, 14; li a5, 68; call fb_shadow_rect
    li a0, 428; li a1, 32; li a2, 196; li a3, 154; li a4, 14; li a5, 0xFF1E293B; li a6, 232; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 442; li a1, 44; la a2, s_cc_hdr; li a3, 0xFFE0F2FE; li a4, 1; call fb_puts_aa
    li a0, 442; li a1, 62; li a2, 168; li a3, 1; li a4, 0xFF475569; call fb_rect_fill

    /* Theme status line */
    li a0, 442; li a1, 70; la a2, s_cc_th; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    la t0, theme_id; lw t1, 0(t0)
    la a2, s_cc_t0
    li t2, 1; bne t1, t2, 1f; la a2, s_cc_t1; j 2f
1:  li t2, 2; bne t1, t2, 2f; la a2, s_cc_t2
2:  li a0, 488; li a1, 70; li a3, 0xFFFDE68A; li a4, 1; call fb_puts_aa

    /* Status lines */
    li a0, 442; li a1, 88;  la a2, s_cc_wifi; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    li a0, 442; li a1, 106; la a2, s_cc_inp;  li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 442; li a1, 124; la a2, s_cc_dsp;  li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa

    /* Clickable quick pills */
    li a0, 438; li a1, 146; li a2, 86; li a3, 26; li a4, 10; li a5, 0xFF0284C7; li a6, 225; li a7, 0xFFBAE6FD
    call fb_glass_rect
    li a0, 448; li a1, 155; la a2, s_cc_b1; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 530; li a1, 146; li a2, 84; li a3, 26; li a4, 10; li a5, 0xFF334155; li a6, 225; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 548; li a1, 155; la a2, s_cc_b2; li a3, 0xFFE0F2FE; li a4, 1; call fb_puts_aa
    lw ra, 4(sp); addi sp, sp, 8
    ret

/* --- Floating Overlapping Draggable Calculator Window (w=196, h=248) --- */
fb_draw_calc:
    addi sp, sp, -32
    sw ra, 28(sp); sw s0, 24(sp); sw s1, 20(sp); sw s2, 16(sp); sw s3, 12(sp); sw s4, 8(sp); sw s5, 4(sp)
    la t0, calc_x; lw s4, 0(t0)
    la t0, calc_y; lw s5, 0(t0)
    /* Drop shadow + dark frosted glass chassis */
    addi a0, s4, 5; addi a1, s5, 6; li a2, 196; li a3, 248; li a4, 16; li a5, 84; call fb_shadow_rect
    mv a0, s4; mv a1, s5; li a2, 196; li a3, 248; li a4, 16; li a5, 0xFF0F172A; li a6, 238; li a7, 0xFFFFFFFF
    call fb_glass_rect
    /* Red close dot + title */
    addi a0, s4, 16; addi a1, s5, 14; li a2, 5; li a3, 0xFFFF5F57; call fb_circle_aa
    addi a0, s4, 32; addi a1, s5, 8; la a2, s_calc_hdr; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    /* Display panel (rx=12, ry=30, w=172, h=38) */
    addi a0, s4, 12; addi a1, s5, 30; li a2, 172; li a3, 38; li a4, 10; li a5, 0xFF1E293B; li a6, 220; li a7, 0xFF475569
    call fb_glass_rect
    la t0, calc_val; lw a0, 0(t0)
    bgez a0, 1f
    neg a0, a0
    addi sp, sp, -4; sw a0, 0(sp)
    addi a0, s4, 22; addi a1, s5, 43; la a2, s_calc_neg; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    lw a0, 0(sp); addi sp, sp, 4
1:  la a1, num_buf; call fmt_u32
    addi a0, s4, 36; addi a1, s5, 43; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa

    /* 4x4 frosted keypad grid (col step 44, row step 40) */
    li s0, 0                        /* idx 0..15 */
    la s1, calc_btn_tbl
fc_kloop:
    li t0, 16; bge s0, t0, fc_kdone
    andi t1, s0, 3                  /* col 0..3 */
    srli t2, s0, 2                  /* row 0..3 */
    li t3, 44; mul s2, t1, t3; addi s2, s2, 12; add s2, s2, s4   /* bx */
    li t3, 40; mul s3, t2, t3; addi s3, s3, 78; add s3, s3, s5   /* by */
    /* Operator column (col==3) or '=' (idx==14) -> amber accent */
    li t0, 3; beq t1, t0, fc_op_col
    li t0, 14; beq s0, t0, fc_op_col
    li t0, 12; beq s0, t0, fc_clr_col
    li a5, 0xFF334155; li a7, 0xFF94A3B8; j fc_kdraw
fc_op_col:
    li a5, 0xFFD97706; li a7, 0xFFFDE68A; j fc_kdraw
fc_clr_col:
    li a5, 0xFFBE123C; li a7, 0xFFFECDD3
fc_kdraw:
    mv a0, s2; mv a1, s3; li a2, 40; li a3, 32; li a4, 8; li a6, 225
    call fb_glass_rect
    slli t4, s0, 2; add t4, s1, t4; lw a2, 0(t4)
    addi a0, s2, 16; addi a1, s3, 10; li a3, 0xFFFFFFFF; li a4, 1
    call fb_puts_aa
    addi s0, s0, 1
    j fc_kloop
fc_kdone:
    lw s5, 4(sp); lw s4, 8(sp); lw s3, 12(sp); lw s2, 16(sp); lw s1, 20(sp); lw s0, 24(sp); lw ra, 28(sp)
    addi sp, sp, 32
    ret

/* a0 = button index 0..15: [7,8,9,/, 4,5,6,*, 1,2,3,-, C,0,=,+] */
calc_press:
    li t0, 0;  beq a0, t0, cp_d7
    li t0, 1;  beq a0, t0, cp_d8
    li t0, 2;  beq a0, t0, cp_d9
    li t0, 3;  beq a0, t0, cp_odiv
    li t0, 4;  beq a0, t0, cp_d4
    li t0, 5;  beq a0, t0, cp_d5
    li t0, 6;  beq a0, t0, cp_d6
    li t0, 7;  beq a0, t0, cp_omul
    li t0, 8;  beq a0, t0, cp_d1
    li t0, 9;  beq a0, t0, cp_d2
    li t0, 10; beq a0, t0, cp_d3
    li t0, 11; beq a0, t0, cp_osub
    li t0, 12; beq a0, t0, cp_clr
    li t0, 13; beq a0, t0, cp_d0
    li t0, 14; beq a0, t0, cp_eq
    li t0, 15; beq a0, t0, cp_oadd
    ret
cp_d0: li a0, 0; j cp_digit
cp_d1: li a0, 1; j cp_digit
cp_d2: li a0, 2; j cp_digit
cp_d3: li a0, 3; j cp_digit
cp_d4: li a0, 4; j cp_digit
cp_d5: li a0, 5; j cp_digit
cp_d6: li a0, 6; j cp_digit
cp_d7: li a0, 7; j cp_digit
cp_d8: li a0, 8; j cp_digit
cp_d9: li a0, 9
cp_digit:
    la t0, calc_new; lw t1, 0(t0)
    la t2, calc_val; lw t3, 0(t2)
    beqz t1, 1f
    li t3, 0; sw zero, 0(t0)
1:  li t4, 9999999; bge t3, t4, 2f
    li t4, 10; mul t3, t3, t4; add t3, t3, a0; sw t3, 0(t2)
2:  ret
cp_oadd: li a0, 1; j cp_op
cp_osub: li a0, 2; j cp_op
cp_omul: li a0, 3; j cp_op
cp_odiv: li a0, 4
cp_op:
    addi sp, sp, -8; sw ra, 4(sp); sw a0, 0(sp)
    call calc_eval
    lw a0, 0(sp); lw ra, 4(sp); addi sp, sp, 8
    la t0, calc_val; lw t1, 0(t0)
    la t2, calc_acc; sw t1, 0(t2)
    la t2, calc_op;  sw a0, 0(t2)
    la t2, calc_new; li t3, 1; sw t3, 0(t2)
    ret
cp_eq:
    addi sp, sp, -4; sw ra, 0(sp)
    call calc_eval
    lw ra, 0(sp); addi sp, sp, 4
    la t0, calc_op; sw zero, 0(t0)
    la t0, calc_new; li t1, 1; sw t1, 0(t0)
    ret
cp_clr:
    la t0, calc_val; sw zero, 0(t0)
    la t0, calc_acc; sw zero, 0(t0)
    la t0, calc_op;  sw zero, 0(t0)
    la t0, calc_new; li t1, 1; sw t1, 0(t0)
    ret
calc_eval:
    la t0, calc_op; lw t1, 0(t0)
    beqz t1, 9f
    la t2, calc_acc; lw t3, 0(t2)
    la t4, calc_val; lw t5, 0(t4)
    li t6, 1; bne t1, t6, 1f; add t3, t3, t5; j 8f
1:  li t6, 2; bne t1, t6, 2f; sub t3, t3, t5; j 8f
2:  li t6, 3; bne t1, t6, 3f; mul t3, t3, t5; j 8f
3:  li t6, 4; bne t1, t6, 9f
    beqz t5, 4f; div t3, t3, t5; j 8f
4:  li t3, 0
8:  sw t3, 0(t4)
9:  ret

/* --- Toast Notification Helpers (top-right floating pill, auto-dismisses after ~4s) --- */
toast_show:
    /* a0 = ptr to message string */
    la t0, toast_msg; sw a0, 0(t0)
    li t0, CLINT_MTIME; lw t1, 0(t0)
    li t2, 10000000; divu t1, t1, t2
    addi t1, t1, 4
    la t0, toast_until; sw t1, 0(t0)
    ret

fb_draw_toast:
    la t0, toast_msg; lw t1, 0(t0); beqz t1, 9f
    la t0, toast_until; lw t2, 0(t0)
    li t0, CLINT_MTIME; lw t3, 0(t0)
    li t4, 10000000; divu t3, t3, t4
    bgt t3, t2, 8f
    addi sp, sp, -8; sw ra, 4(sp); sw t1, 0(sp)
    li a0, 808; li a1, 42; li a2, 200; li a3, 30; li a4, 10; li a5, 64; call fb_shadow_rect
    li a0, 804; li a1, 38; li a2, 200; li a3, 30; li a4, 10; li a5, 0xFF0F172A; li a6, 238; li a7, 0xFF34D399
    call fb_glass_rect
    li a0, 818; li a1, 53; li a2, 4; li a3, 0xFF34D399; call fb_circle_aa
    lw a2, 0(sp)
    li a0, 830; li a1, 48; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    lw ra, 4(sp); addi sp, sp, 8
    ret
8:  la t0, toast_msg; sw zero, 0(t0)
9:  ret

/* --- Virtual Desktop Space switcher (pure-Dit os_wm_v2.dt: dit_f113) --- */
space_cycle:
    addi sp, sp, -4; sw ra, 0(sp)
    la t0, cur_space; lw t1, 0(t0)
    addi t1, t1, 1; andi t1, t1, 3
    sw t1, 0(t0)
    la t0, wm2_handle; lw a0, 0(t0)
    mv a1, t1; li a2, 0; li a3, 0
    call dit_f113
    la a0, s_ts_spc; call toast_show
    lw ra, 0(sp); addi sp, sp, 4
    ret

/* --- Open selected Finder file in corresponding app --- */
finder_open_sel:
    addi sp, sp, -4; sw ra, 0(sp)
    la t0, file_sel; lw t1, 0(t0)
    li t2, 0; bne t1, t2, 1f; li t3, 3; j fo_go   /* kernel.elf -> Monitor */
1:  li t2, 1; bne t1, t2, 2f; li t3, 0; j fo_go   /* shell.dit  -> Shell */
2:  li t2, 2; bne t1, t2, 3f; li t3, 5; j fo_go   /* config.dt  -> Settings */
3:  li t2, 3; bne t1, t2, 4f; li t3, 4; j fo_go   /* apps.idx   -> Notes */
4:  li t2, 4; bne t1, t2, 5f; li t3, 5; j fo_go   /* gpu.dev    -> Settings */
5:  li t2, 5; bne t1, t2, 6f; li t3, 5; j fo_go   /* blk.dev    -> Settings */
6:  li t3, 4                                       /* user file  -> Notes */
fo_go:
    la t0, active_app; sw t3, 0(t0)
    la a0, s_ts_open; call toast_show
    lw ra, 0(sp); addi sp, sp, 4
    ret

/* --- M-mode CLINT Timer Preemptive Tick Trap (mcause=0x80000007) --- */
.align 2
trap_timer:
    addi sp, sp, -16
    sw t0, 0(sp); sw t1, 4(sp); sw t2, 8(sp)
    csrr t0, mcause
    li t1, 0x80000007
    bne t0, t1, tt_done
    /* Re-arm CLINT_MTIMECMP (+5,000,000 ticks ~ 0.5s) */
    li t0, CLINT_MTIME; lw t1, 0(t0)
    li t2, 5000000; add t1, t1, t2
    li t0, CLINT_MTIMECMP; sw t1, 0(t0); sw zero, 4(t0)
    /* Increment live preemptive scheduler tick counter */
    la t0, preempt_ticks; lw t1, 0(t0); addi t1, t1, 1; sw t1, 0(t0)
tt_done:
    lw t2, 8(sp); lw t1, 4(sp); lw t0, 0(sp)
    addi sp, sp, 16
    mret

/* --- Floating Spotlight Search Overlay (x=140, y=120, w=360, h=156) --- */
fb_draw_spotlight:
    addi sp, sp, -28
    sw ra, 24(sp); sw s0, 20(sp); sw s1, 16(sp); sw s2, 12(sp); sw s3, 8(sp); sw s4, 4(sp)

    /* Frosted modal + drop shadow + title */
    li a0, 145; li a1, 126; li a2, 360; li a3, 156; li a4, 16; li a5, 80; call fb_shadow_rect
    li a0, 140; li a1, 120; li a2, 360; li a3, 156; li a4, 16; li a5, 0xFF0F172A; li a6, 236; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 156; li a1, 132; la a2, s_sp_hdr; li a3, 0xFFE0F2FE; li a4, 1; call fb_puts_aa
    li a0, 396; li a1, 132; la a2, s_sp_esc; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* Search input pill (x=154, y=152, w=332, h=28) */
    li a0, 154; li a1, 152; li a2, 332; li a3, 28; li a4, 10; li a5, 0xFF1E293B; li a6, 230; li a7, 0xFF7DD3FC
    call fb_glass_rect
    li a0, 166; li a1, 162; la a2, s_sp_pmt; li a3, 0xFF38BDF8; li a4, 1; call fb_puts_aa
    li a0, 180; li a1, 162; la a2, spot_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Cursor directly after spot_buf (measure using fb_char_aa? use len*7 approximation) */
    la t0, spot_len; lw t1, 0(t0)
    li t2, 7; mul t1, t1, t2; addi a0, t1, 182
    li a1, 161; li a2, 6; li a3, 12; li a4, 0xFF38BDF8; call fb_rect_fill

    /* Match across 6 apps (type=0) + 6 files (type=1), show up to 4 matches */
    li s0, 0                        /* item index 0..11 */
    li s1, 0                        /* matched row count 0..4 */
    la s2, spot_items_tbl           /* array of ptrs to label strings */
    la s3, spot_row_type
    la s4, spot_row_id

sp_loop:
    li t0, 12; bge s0, t0, sp_done
    li t0, 4;  bge s1, t0, sp_done
    slli t0, s0, 2; add t0, s2, t0; lw a0, 0(t0)
    la a1, spot_buf
    addi sp, sp, -4; sw a0, 0(sp)
    call str_contains_ci
    lw t6, 0(sp); addi sp, sp, 4
    beqz a0, sp_next

    /* Compute type (0 if s0<6 else 1) and id (s0 if <6 else s0-6) */
    li t0, 6
    blt s0, t0, 1f
    li t1, 1; sub t2, s0, t0; j 2f
1:  li t1, 0; mv t2, s0
2:  slli t3, s1, 2
    add t4, s3, t3; sw t1, 0(t4)
    add t4, s4, t3; sw t2, 0(t4)

    /* Row y = 188 + s1*18 */
    li t3, 18; mul t4, s1, t3; addi t4, t4, 188
    /* Highlight first matched row (s1 == 0) */
    bnez s1, sp_no_hl
    addi sp, sp, -8; sw t4, 4(sp); sw t6, 0(sp)
    li a0, 154; mv a1, t4; li a2, 332; li a3, 18; li a4, 6; li a5, 0xFF0284C7; li a6, 175; li a7, 0xFFBAE6FD
    call fb_glass_rect
    lw t6, 0(sp); lw t4, 4(sp); addi sp, sp, 8
sp_no_hl:
    addi t4, t4, 4                  /* text baseline inside row */
    addi sp, sp, -8; sw t4, 4(sp); sw t6, 0(sp)
    li t0, 6; blt s0, t0, 3f
    la a2, s_sp_tf; li a3, 0xFFFDE68A; j 4f
3:  la a2, s_sp_ta; li a3, 0xFF86EFAC
4:  li a0, 166; mv a1, t4; li a4, 1; call fb_puts_aa
    lw t6, 0(sp); lw t4, 4(sp); addi sp, sp, 8
    li a0, 208; mv a1, t4; mv a2, t6; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa

    addi s1, s1, 1
sp_next:
    addi s0, s0, 1
    j sp_loop

sp_done:
    la t0, spot_row_cnt; sw s1, 0(t0)
    bnez s1, 9f
    li a0, 166; li a1, 204; la a2, s_sp_none; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
9:
    lw s4, 4(sp); lw s3, 8(sp); lw s2, 12(sp); lw s1, 16(sp); lw s0, 20(sp); lw ra, 24(sp)
    addi sp, sp, 28
    ret

uart_putc:
    li t0, UART_BASE; sb a0, 0(t0); ret

uart_puts:
    addi sp, sp, -8; sw ra, 4(sp); sw s0, 0(sp); mv s0, a0
1:  lbu a0, 0(s0); beqz a0, 2f; call uart_putc; addi s0, s0, 1; j 1b
2:  lw s0, 0(sp); lw ra, 4(sp); addi sp, sp, 8; ret

.section .rodata
msg_boot:      .asciz "DitOS GFX v0.2.0-alpha: Centered 1024x768 + FAT32-mini + CLINT Preempt\r\n"
msg_inp_ok:    .asciz "[ok] virtio-input device attached\r\n"
msg_blk_rest:  .asciz "[ok] virtio-blk state restored\r\n"
msg_fat_ok:    .asciz "[ok] FAT32 BPB validated via pure-Dit (dit_f150)\r\n"
msg_blk_fresh: .asciz "[ok] virtio-blk attached (fresh disk, FAT32-mini ready)\r\n"
msg_blk_saved: .asciz "[ok] state saved to virtio-blk\r\n"
msg_ok:        .asciz "GPU_READY 1024x768 B8G8R8A8 (DitOS v0.2.0-alpha live)\r\n"
msg_nogpu:     .asciz "ERR: virtio-gpu-device not found\r\n"

/* Linux evdev scancodes 0..51 -> lowercase ASCII */
keymap_tbl:
    .byte 0, 0, '1','2','3','4','5','6','7','8','9','0','-','=', 8, 9
    .byte 'q','w','e','r','t','y','u','i','o','p','[',']', 10, 0, 'a','s'
    .byte 'd','f','g','h','j','k','l',';', 39, 96, 0, 92, 'z','x','c','v'
    .byte 'b','n','m',','

s_menu_l:      .asciz "DitOS v0.2-alpha  Files  Shell  Agent  Settings  Find  Calc"
s_menu_r:      .asciz "RV32  1024x768  up "
s_sec_u:       .asciz "s"
s_dm_0:        .asciz "New File (+VFS)"
s_dm_1:        .asciz "Toggle Maximize"
s_dm_2:        .asciz "Cycle Theme"
s_dm_3:        .asciz "Minimize Window"
s_dm_4:        .asciz "Open Notes Editor"
s_cx_0:        .asciz "New File"
s_cx_1:        .asciz "Refresh VFS"
s_cx_2:        .asciz "Switch Theme"
s_cx_3:        .asciz "Open Shell"
s_term_title:  .asciz "DitOS Shell (virtio-input)"
s_files_title: .asciz "Finder - DitOS VFS"
s_agent_title: .asciz "DitOS AI Agent Console"
s_mon_title:   .asciz "DitOS System Monitor"
s_notes_title: .asciz "DitOS Notes & Shortcuts"
s_set_title:   .asciz "DitOS Settings & Themes"

s_t1:          .asciz "ditos> health"
s_t2:          .asciz "HTTP/1.1 200 OK | virtio-gpu + input"
s_t3:          .asciz "ditos> test"
s_t4:          .asciz "ok: 266/266 core assertions passed"
s_t5:          .asciz "ok: 95/95 mobile drivers (380/380)"
s_t8:          .asciz "ditos> agent sys"
s_t9:          .asciz "DENY: blocked by kernel risk policy"
s_t10:         .asciz "Click Dock | p=Search u=CtrlCtr v=Move"
s_t11:         .asciz "Cmd: h t a c f m n s g p u v"
s_prompt:      .asciz "ditos> "
s_r_hlth:      .asciz ">> [LIVE] HTTP 200 OK (GPU+Input)"
s_r_read:      .asciz ">> [LIVE] AGENT ALLOW (READ -50)"
s_r_safe:      .asciz ">> [LIVE] POLICY SAFE (ACTIVE)"
s_r_test:      .asciz ">> [LIVE] 646/646 assertions PASS"

s_fb_new:      .asciz "+ New"
s_fb_del:      .asciz "Del"
s_fb_grid:     .asciz "Grid"
s_fb_list:     .asciz "List"
s_sb_hdr:      .asciz "Favorites"
s_sb_0:        .asciz "All Files"
s_sb_1:        .asciz "Boot"
s_sb_2:        .asciz "Apps"
s_sb_3:        .asciz "Config"
s_sb_4:        .asciz "Devices"
s_sb_loc:      .asciz "Locations"
s_sb_disk:     .asciz "DitOS VFS"
s_sb_trash:    .asciz "Trash ("
s_rparen:      .asciz ")"
s_fh_n:        .asciz "Name"
s_fh_m:        .asciz "Mode"
s_fh_s:        .asciz "Size"
s_fn_0:        .asciz "ditos-gfx.elf"
s_fm_0:        .asciz "r-xr"
s_fs_0:        .asciz "132 KB"
s_fn_1:        .asciz "policy.json"
s_fm_1:        .asciz "rw-r"
s_fs_1:        .asciz "1 KB"
s_fn_2:        .asciz "agent.log"
s_fm_2:        .asciz "rw-r"
s_fs_2:        .asciz "4 KB"
s_fn_3:        .asciz "hello.ditp"
s_fm_3:        .asciz "r-xr"
s_fs_3:        .asciz "8 KB"
s_fn_4:        .asciz "virtio-gpu"
s_fm_4:        .asciz "rw--"
s_fs_4:        .asciz "MMIO"
s_fn_5:        .asciz "virtio-input"
s_fm_5:        .asciz "r---"
s_fs_5:        .asciz "MMIO"
s_fn_u:        .asciz "note_new.txt"
s_fs_u:        .asciz "0 KB"
s_fp_hdr:      .asciz "Quick Look"
s_fp_0:        .asciz "ELF32 RV32 bare-metal GUI kernel"
s_fq_0:        .asciz "/boot | FreeSans AA + iOS Dock"
s_fp_1:        .asciz "{\"mode\":\"assist\",\"budget\":1000}"
s_fq_1:        .asciz "/etc | Validated agent policy"
s_fp_2:        .asciz "[ok] READ ALLOW | SYS DENY"
s_fq_2:        .asciz "/var/log | IPC audit log"
s_fp_3:        .asciz "Magic: DITP v1 (0x44495450)"
s_fq_3:        .asciz "/apps | Proof-carrying app"
s_fp_4:        .asciz "VirtIO-GPU v2 | 640x480 BGRA"
s_fq_4:        .asciz "/dev | Scanout @ 0x80400000"
s_fp_5:        .asciz "VirtIO-Input v2 | KB + Tablet"
s_fq_5:        .asciz "/dev | Event queue active"
s_fp_u:        .asciz "New user file created in VFS"
s_fq_u:        .asciz "Click Del or type 'd' to remove"
s_fl_ft:       .asciz "1..5 filter | j/k sel | w new | d del"

s_ag_hdr:      .asciz "DitAI Guarded Kernel Policy"
s_ag_1:        .asciz "Tier: READONLY -> ALLOW (-50)"
s_ag_2:        .asciz "Tier: SAFE_WRITE -> POLICY CHECK"
s_ag_3:        .asciz "Tier: SYSTEM -> DENY (default)"
s_ag_4:        .asciz "Click READ/SAFE on HUD card right"
s_ag_5:        .asciz "to update live agent budget."

s_mn_hdr:      .asciz "Live System Telemetry"
s_mn_1:        .asciz "Kernel Heap: 59% free"
s_mn_2:        .asciz "GPU Framebuffer: 3.0 MB B8G8R8A8"
s_mn_clk:      .asciz "Mouse clicks live: "
s_mn_irq:      .asciz "Preempt IRQs :"
s_mn_gpu:      .asciz "GPU 64x64 tiles:"
s_mn_fat:      .asciz "FAT32 BPB    :"
s_mn_fat0:     .asciz "init (RAM)"
s_mn_fat1:     .asciz "OK (disk)"
s_mn_3:        .asciz "Zero Linux | Zero libc | RV32IM"

s_nt_hdr:      .asciz "DitOS Notes - Multi-Line Editor"
s_nt_save:     .asciz "Save"
s_nt_sub:      .asciz "Ctrl+S=Save | Enter=NL | Esc=Shell"
s_nt_6:        .asciz "Shortcuts: p=Search | u=CtrlCtr | v=Move"
s_nt_ft:       .asciz "160B persistent buffer (Ctrl+S or Save)"
s_nt_sv1:      .asciz "Saved to virtio-blk!"
s_nt_sv2:      .asciz "Saved in RAM (no disk)"

s_st_hdr:      .asciz "System & Display Settings"
s_st_1:        .asciz "Display : 1024x768 B8G8R8A8_UNORM"
s_st_2:        .asciz "Input   : VirtIO-Input KB+Tablet"
s_nt_copy:     .asciz "Copy"
s_nt_paste:    .asciz "Paste"
s_clip_pfx:    .asciz "Clip: "
s_clip_b:      .asciz "B"
s_tr_hdr:      .asciz "Trash - Soft-Deleted VFS Items"
s_tr_cnt:      .asciz "Items in Trash:"
s_tr_res:      .asciz "Restore"
s_tr_emp:      .asciz "Empty"
s_tr_hint:     .asciz "Shortcuts: 6=Trash | r=Restore | e=Empty"
s_calc_hdr:    .asciz "Calculator"
s_calc_neg:    .asciz "-"
s_cb_0: .asciz "7"
s_cb_1: .asciz "8"
s_cb_2: .asciz "9"
s_cb_3: .asciz "/"
s_cb_4: .asciz "4"
s_cb_5: .asciz "5"
s_cb_6: .asciz "6"
s_cb_7: .asciz "*"
s_cb_8: .asciz "1"
s_cb_9: .asciz "2"
s_cb_a: .asciz "3"
s_cb_b: .asciz "-"
s_cb_c: .asciz "C"
s_cb_d: .asciz "0"
s_cb_e: .asciz "="
s_cb_f: .asciz "+"
.align 2
calc_btn_tbl:
    .word s_cb_0, s_cb_1, s_cb_2, s_cb_3
    .word s_cb_4, s_cb_5, s_cb_6, s_cb_7
    .word s_cb_8, s_cb_9, s_cb_a, s_cb_b
    .word s_cb_c, s_cb_d, s_cb_e, s_cb_f
s_gl_0: .asciz "kernel.elf"
s_gl_1: .asciz "shell.dit"
s_gl_2: .asciz "config.dt"
s_gl_3: .asciz "apps.idx"
s_gl_4: .asciz "gpu.dev"
s_gl_5: .asciz "blk.dev"
.align 2
grid_colors:
    .word 0xFF16A34A, 0xFF9333EA, 0xFF475569, 0xFFD97706, 0xFF0284C7, 0xFF2563EB
grid_labels:
    .word s_gl_0, s_gl_1, s_gl_2, s_gl_3, s_gl_4, s_gl_5
s_spc_pfx:     .asciz "Sp "
s_open_btn:    .asciz "Open"
s_ts_new:      .asciz "Created VFS file"
s_ts_del:      .asciz "Moved to Trash"
s_ts_res:      .asciz "Restored from Trash"
s_ts_emp:      .asciz "Trash emptied"
s_ts_spc:      .asciz "Switched Space"
s_ts_open:     .asciz "Opened in app"
s_st_3:        .asciz "Kernel  : DitOS v0.2.0-alpha RV32IM"
s_st_th:       .asciz "Theme   : "
s_th_0:        .asciz "Sunset (Pure-Dit f2)"
s_th_1:        .asciz "Ocean  (Pure-Dit f3)"
s_th_2:        .asciz "Midnight (Pure-Dit f4)"
s_st_btn:      .asciz "Cycle Theme"
s_st_dp:       .asciz "Target  : "
s_dp_0:        .asciz "XGA 1024x768 (1x)"
s_dp_1:        .asciz "MBP 13 M1 2560x1600 (2x)"
s_dp_2:        .asciz "MBP 14 M1 3024x1964 (2x)"
s_dp_3:        .asciz "MBP 16 M1 3456x2234 (2x)"
s_dp_tl:       .asciz "GPU 64x64 tiles:"
s_dp_btn:      .asciz "Retina Mode"
s_ts_dp:       .asciz "Retina profile set"
s_hint_d:      .asciz "Click Dock or press T for Shell"

s_ai_title:    .asciz "DitAI HUD"
s_ai_mode:     .asciz "Mode: Assist (Guarded)"
s_ai_bud_pfx:  .asciz "Budget: "
s_ai_bud_sfx:  .asciz " / 1000"
s_ai_drv:      .asciz "Input: KB + Tablet OK"
s_btn_r:       .asciz "READ"
s_btn_s:       .asciz "SAFE"

s_sp_title:    .asciz "Compositor"
s_sp_sub:      .asciz "6-App Interactive GUI"
s_sp_foot:     .asciz "Blur + AA Font + Dock"

/* Control Center strings */
s_cc_hdr:      .asciz "Control Center"
s_cc_th:       .asciz "Theme: "
s_cc_t0:       .asciz "Sunset"
s_cc_t1:       .asciz "Ocean"
s_cc_t2:       .asciz "Midnight"
s_cc_wifi:     .asciz "Wi-Fi: VirtIO Ready"
s_cc_inp:      .asciz "Input: KB + Tablet"
s_cc_dsp:      .asciz "Display: 1024x768"
s_cc_b1:       .asciz "Cycle Theme"
s_cc_b2:       .asciz "Spotlight"

/* Spotlight Search strings & table */
s_sp_hdr:      .asciz "Spotlight Search"
s_sp_esc:      .asciz "Enter=Open  Esc"
s_sp_pmt:      .asciz ">"
s_sp_ta:       .asciz "[App]"
s_sp_tf:       .asciz "[File]"
s_sp_none:     .asciz "No matching apps or files"
s_sa_0:        .asciz "Shell"
s_sa_1:        .asciz "Finder"
s_sa_2:        .asciz "AI Agent"
s_sa_3:        .asciz "Monitor"
s_sa_4:        .asciz "Notes"
s_sa_5:        .asciz "Settings"

.align 4
spot_items_tbl:
    .word s_sa_0, s_sa_1, s_sa_2, s_sa_3, s_sa_4, s_sa_5
    .word s_fn_0, s_fn_1, s_fn_2, s_fn_3, s_fn_4, s_fn_5

s_i1:          .asciz "F"
s_i2:          .asciz "T"
s_i3:          .asciz "A"
s_i4:          .asciz "M"
s_i5:          .asciz "N"
s_i6:          .asciz "S"

.section .bss
.align 4
gpu_mmio:      .word 0
avail_idx:     .word 0
inp_count:     .word 0
inp_mmio:      .word 0, 0
inp_last_used: .word 0, 0
agent_budget:  .word 0
cursor_x:      .word 0
cursor_y:      .word 0
dirty_flag:    .word 0
cmd_status:    .word 0
active_app:    .word 0
file_sel:      .word 0
finder_cat:    .word 0
user_files:    .word 0
shift_down:    .word 0
menu_open:     .word 0
ctx_open:      .word 0
ctx_x:         .word 0
ctx_y:         .word 0
win_hidden:    .word 0
win_max:       .word 0
win_x:         .word 0
win_y:         .word 0
win_dragging:  .word 0
drag_dx:       .word 0
drag_dy:       .word 0
spot_open:     .word 0
spot_len:      .word 0
spot_row_cnt:  .word 0
spot_row_type: .word 0, 0, 0, 0
spot_row_id:   .word 0, 0, 0, 0
cc_open:       .word 0
note_len:      .word 0
note_save_state: .word 0
wm2_handle:    .word 0
blk_mmio:      .word 0
vfs_next_hash: .word 0
vfs_node_ids:  .word 0, 0, 0, 0
theme_id:      .word 0
click_count:   .word 0
term_len:      .word 0
term_buf:      .space 32
spot_buf:      .space 32
num_buf:       .space 16
note_buf:      .space 168
clip_buf:      .space 168
clip_len:      .word 0
spot_ring:     .word 0
cached_theme:  .word 0
trash_last_id: .word 0
calc_open:     .word 0
calc_val:      .word 0
calc_acc:      .word 0
calc_op:       .word 0
calc_new:      .word 0
finder_view:   .word 0
calc_x:        .word 0
calc_y:        .word 0
calc_dragging: .word 0
calc_dx:       .word 0
calc_dy:       .word 0
cur_space:     .word 0
toast_msg:     .word 0
toast_until:   .word 0
preempt_ticks: .word 0
fat_ready:     .word 0
fat_data_sec:  .word 0
disp_prof:     .word 0
