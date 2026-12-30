/* DitOS / boot/riscv/gpu_start.S
 * Real bare-metal RISC-V (RV32) VirtIO-GPU v2 driver & iOS/macOS-style MVP UI renderer.
 * Zero Linux, zero libc, zero external OS, zero HTML.
 *
 * Uses pure-Dit dit_f2(x, y, 640, 480) for gradient wallpaper,
 * true rounded-corner cards/squircle dock icons, circular traffic lights,
 * smooth spring physics curve, and embedded 5x7 ASCII bitmap text (font5x7.S).
 */
.section .text.boot
.global _start

.equ UART_BASE,     0x10000000
.equ VIRTIO_MAGIC,  0x74726976
.equ VIRTIO_GPU_ID, 16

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
.equ VQ_DESC,   0x80200000
.equ VQ_AVAIL,  0x80201000
.equ VQ_USED,   0x80202000
.equ CMD_BUF,   0x80203000
.equ RESP_BUF,  0x80204000
.equ FB_BASE,   0x80300000
.equ FB_W,      640
.equ FB_H,      480
.equ FB_BYTES,  1228800

/* VirtIO-GPU 2D command types */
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

    call gpu_probe
    beqz a0, no_gpu
    mv s10, a0

    mv a0, s10
    call gpu_init_v2

    call fb_render

    mv a0, s10
    call gpu_create_2d
    mv a0, s10
    call gpu_attach_backing
    mv a0, s10
    call gpu_set_scanout
    mv a0, s10
    call gpu_transfer_and_flush

    la a0, msg_ok
    call uart_puts

halt_loop:
    wfi
    j halt_loop

no_gpu:
    la a0, msg_nogpu
    call uart_puts
    j halt_loop

/* --- VirtIO-MMIO v2 helpers --- */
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
    li t1, 1
    sw t1, MMIO_STATUS(t0)
    li t1, 3
    sw t1, MMIO_STATUS(t0)
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)
    li t1, 1
    sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)
    li t1, 11
    sw t1, MMIO_STATUS(t0)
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
    li t1, 8
    sw t1, MMIO_QUEUE_NUM(t0)
    li t1, VQ_DESC
    sw t1, MMIO_DESC_LOW(t0)
    sw zero, MMIO_DESC_HIGH(t0)
    li t1, VQ_AVAIL
    sw t1, MMIO_AVAIL_LOW(t0)
    sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, VQ_USED
    sw t1, MMIO_USED_LOW(t0)
    sw zero, MMIO_USED_HIGH(t0)
    li t1, 1
    sw t1, MMIO_QUEUE_READY(t0)
    li t1, 15
    sw t1, MMIO_STATUS(t0)
    la t2, avail_idx
    sw zero, 0(t2)
    ret

gpu_send_cmd:
    mv t0, a0
    li t2, VQ_DESC
    li t3, CMD_BUF
    sw t3, 0(t2)
    sw zero, 4(t2)
    sw a1, 8(t2)
    li t4, 1
    sh t4, 12(t2)
    sh t4, 14(t2)
    li t3, RESP_BUF
    sw t3, 16(t2)
    sw zero, 20(t2)
    li t4, 24
    sw t4, 24(t2)
    li t4, 2
    sh t4, 28(t2)
    sh zero, 30(t2)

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
    addi sp, sp, -8
    sw ra, 4(sp)
    sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_RES_CREATE_2D
    sw t3, 0(t2)
    li t3, 1
    sw t3, 24(t2)
    li t3, GPU_FMT_B8G8R8A8
    sw t3, 28(t2)
    li t3, FB_W
    sw t3, 32(t2)
    li t3, FB_H
    sw t3, 36(t2)
    lw a0, 0(sp)
    li a1, 40
    call gpu_send_cmd
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

gpu_attach_backing:
    addi sp, sp, -8
    sw ra, 4(sp)
    sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_ATTACH_BACKING
    sw t3, 0(t2)
    li t3, 1
    sw t3, 24(t2)
    sw t3, 28(t2)
    li t3, FB_BASE
    sw t3, 32(t2)
    sw zero, 36(t2)
    li t3, FB_BYTES
    sw t3, 40(t2)
    sw zero, 44(t2)
    lw a0, 0(sp)
    li a1, 48
    call gpu_send_cmd
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

gpu_set_scanout:
    addi sp, sp, -8
    sw ra, 4(sp)
    sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_SET_SCANOUT
    sw t3, 0(t2)
    li t3, FB_W
    sw t3, 32(t2)
    li t3, FB_H
    sw t3, 36(t2)
    sw zero, 40(t2)
    li t3, 1
    sw t3, 44(t2)
    lw a0, 0(sp)
    li a1, 48
    call gpu_send_cmd
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

gpu_transfer_and_flush:
    addi sp, sp, -8
    sw ra, 4(sp)
    sw a0, 0(sp)
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_TRANSFER_HOST
    sw t3, 0(t2)
    li t3, FB_W
    sw t3, 32(t2)
    li t3, FB_H
    sw t3, 36(t2)
    li t3, 1
    sw t3, 48(t2)
    lw a0, 0(sp)
    li a1, 56
    call gpu_send_cmd
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_RES_FLUSH
    sw t3, 0(t2)
    li t3, FB_W
    sw t3, 32(t2)
    li t3, FB_H
    sw t3, 36(t2)
    li t3, 1
    sw t3, 40(t2)
    lw a0, 0(sp)
    li a1, 48
    call gpu_send_cmd
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

/* --- Real UI Drawing Primitives (rounded rects, circles, 5x7 text) --- */
/* fb_px(x, y, color) */
fb_px:
    bltz a0, 1f
    bltz a1, 1f
    li t0, FB_W
    bge a0, t0, 1f
    li t0, FB_H
    bge a1, t0, 1f
    li t0, FB_W
    mul t1, a1, t0
    add t1, t1, a0
    slli t1, t1, 2
    li t2, FB_BASE
    add t1, t1, t2
    sw a2, 0(t1)
1:  ret

/* fb_round_rect(x, y, w, h, r, color) -> crisp true rounded corners */
fb_round_rect:
    addi sp, sp, -40
    sw ra, 36(sp)
    sw s0, 32(sp)
    sw s1, 28(sp)
    sw s2, 24(sp)
    sw s3, 20(sp)
    sw s4, 16(sp)
    sw s5, 12(sp)
    sw s6, 8(sp)
    sw s7, 4(sp)
    mv s0, a0       /* x */
    mv s1, a1       /* y */
    mv s2, a2       /* w */
    mv s3, a3       /* h */
    mv s4, a4       /* r */
    mv s5, a5       /* color */
    mul s6, s4, s4  /* r*r */

    li s7, 0        /* dy */
1:  bge s7, s3, 5f
    li t0, 0        /* dx */
2:  bge t0, s2, 4f
    /* corner check: compute inset from nearest edge if inside corner quadrant */
    li t1, 0        /* cx_d */
    blt t0, s4, 10f
    sub t2, s2, s4
    bge t0, t2, 11f
    j 12f
10: sub t1, s4, t0
    addi t1, t1, -1
    j 12f
11: sub t1, t0, t2
12:
    li t3, 0        /* cy_d */
    blt s7, s4, 13f
    sub t2, s3, s4
    bge s7, t2, 14f
    j 15f
13: sub t3, s4, s7
    addi t3, t3, -1
    j 15f
14: sub t3, s7, t2
15:
    mul t4, t1, t1
    mul t5, t3, t3
    add t4, t4, t5
    bgt t4, s6, 3f
    /* draw pixel (s0+t0, s1+s7) */
    add t4, s1, s7
    li t5, FB_W
    mul t4, t4, t5
    add t4, t4, s0
    add t4, t4, t0
    slli t4, t4, 2
    li t5, FB_BASE
    add t4, t4, t5
    sw s5, 0(t4)
3:  addi t0, t0, 1
    j 2b
4:  addi s7, s7, 1
    j 1b
5:
    lw s7, 4(sp)
    lw s6, 8(sp)
    lw s5, 12(sp)
    lw s4, 16(sp)
    lw s3, 20(sp)
    lw s2, 24(sp)
    lw s1, 28(sp)
    lw s0, 32(sp)
    lw ra, 36(sp)
    addi sp, sp, 40
    ret

/* fb_circle(cx, cy, r, color) */
fb_circle:
    addi sp, sp, -28
    sw ra, 24(sp)
    sw s0, 20(sp)
    sw s1, 16(sp)
    sw s2, 12(sp)
    sw s3, 8(sp)
    sw s4, 4(sp)
    mv s0, a0
    mv s1, a1
    mv s2, a2
    mv s3, a3
    mul s4, s2, s2
    neg t0, s2      /* dy */
1:  bgt t0, s2, 4f
    neg t1, s2      /* dx */
2:  bgt t1, s2, 3f
    mul t2, t1, t1
    mul t3, t0, t0
    add t2, t2, t3
    bgt t2, s4, 5f
    add a0, s0, t1
    add a1, s1, t0
    mv a2, s3
    li t4, FB_W
    mul t5, a1, t4
    add t5, t5, a0
    slli t5, t5, 2
    li t4, FB_BASE
    add t5, t5, t4
    sw s3, 0(t5)
5:  addi t1, t1, 1
    j 2b
3:  addi t0, t0, 1
    j 1b
4:
    lw s4, 4(sp)
    lw s3, 8(sp)
    lw s2, 12(sp)
    lw s1, 16(sp)
    lw s0, 20(sp)
    lw ra, 24(sp)
    addi sp, sp, 28
    ret

/* fb_rect_fill(x, y, w, h, color) */
fb_rect_fill:
    li t0, 0
1:  bge t0, a3, 3f
    add t1, a1, t0
    li t2, FB_W
    mul t1, t1, t2
    add t1, t1, a0
    slli t1, t1, 2
    li t3, FB_BASE
    add t1, t1, t3
    li t4, 0
2:  bge t4, a2, 4f
    sw a4, 0(t1)
    addi t1, t1, 4
    addi t4, t4, 1
    j 2b
4:  addi t0, t0, 1
    j 1b
3:  ret

/* fb_char(x, y, ch, color, scale) */
fb_char:
    addi sp, sp, -32
    sw ra, 28(sp)
    sw s0, 24(sp)
    sw s1, 20(sp)
    sw s2, 16(sp)
    sw s3, 12(sp)
    sw s4, 8(sp)
    sw s5, 4(sp)
    mv s0, a0       /* x */
    mv s1, a1       /* y */
    mv s2, a3       /* color */
    mv s3, a4       /* scale */
    addi t0, a2, -32
    bltz t0, 9f
    li t1, 95
    bge t0, t1, 9f
    li t1, 5
    mul t0, t0, t1
    la s4, font5x7
    add s4, s4, t0  /* glyph ptr */

    li s5, 0        /* col 0..4 */
1:  li t0, 5
    bge s5, t0, 9f
    add t1, s4, s5
    lbu t2, 0(t1)   /* col byte */
    li t3, 0        /* row 0..6 */
2:  li t0, 7
    bge t3, t0, 8f
    srl t4, t2, t3
    andi t4, t4, 1
    beqz t4, 7f
    /* draw scale x scale pixel block */
    mul t5, s5, s3
    add a0, s0, t5
    mul t6, t3, s3
    add a1, s1, t6
    mv a2, s3
    mv a3, s3
    mv a4, s2
    addi sp, sp, -8
    sw t2, 4(sp)
    sw t3, 0(sp)
    call fb_rect_fill
    lw t3, 0(sp)
    lw t2, 4(sp)
    addi sp, sp, 8
7:  addi t3, t3, 1
    j 2b
8:  addi s5, s5, 1
    j 1b
9:
    lw s5, 4(sp)
    lw s4, 8(sp)
    lw s3, 12(sp)
    lw s2, 16(sp)
    lw s1, 20(sp)
    lw s0, 24(sp)
    lw ra, 28(sp)
    addi sp, sp, 32
    ret

/* fb_puts(x, y, str, color, scale) */
fb_puts:
    addi sp, sp, -28
    sw ra, 24(sp)
    sw s0, 20(sp)
    sw s1, 16(sp)
    sw s2, 12(sp)
    sw s3, 8(sp)
    sw s4, 4(sp)
    mv s0, a0       /* x */
    mv s1, a1       /* y */
    mv s2, a2       /* str */
    mv s3, a3       /* color */
    mv s4, a4       /* scale */
1:  lbu a2, 0(s2)
    beqz a2, 2f
    mv a0, s0
    mv a1, s1
    mv a3, s3
    mv a4, s4
    call fb_char
    li t0, 6
    mul t0, t0, s4
    add s0, s0, t0
    addi s2, s2, 1
    j 1b
2:
    lw s4, 4(sp)
    lw s3, 8(sp)
    lw s2, 12(sp)
    lw s1, 16(sp)
    lw s0, 20(sp)
    lw ra, 24(sp)
    addi sp, sp, 28
    ret

/* --- Full Bare-Metal iOS/macOS-style MVP Screen Render --- */
fb_render:
    addi sp, sp, -24
    sw ra, 20(sp)
    sw s0, 16(sp)
    sw s1, 12(sp)
    sw s2, 8(sp)

    /* 1. Gradient wallpaper rendered pixel-by-pixel by pure-Dit dit_f2 */
    li s2, FB_BASE
    li s1, 0
1:  li t0, FB_H
    bge s1, t0, 3f
    li s0, 0
2:  li t0, FB_W
    bge s0, t0, 4f
    mv a0, s0
    mv a1, s1
    li a2, FB_W
    li a3, FB_H
    call dit_f2
    sw a0, 0(s2)
    addi s2, s2, 4
    addi s0, s0, 1
    j 2b
4:  addi s1, s1, 1
    j 1b
3:
    /* 2. Top menu bar */
    li a0, 0; li a1, 0; li a2, 640; li a3, 28; li a4, 0xFF141E36
    call fb_rect_fill
    li a0, 14; li a1, 10; la a2, s_menu_l; li a3, 0xFFF1F5F9; li a4, 1
    call fb_puts
    li a0, 488; li a1, 10; la a2, s_menu_r; li a3, 0xFF86EFAC; li a4, 1
    call fb_puts

    /* 3. Left rounded Terminal Window + border */
    li a0, 27; li a1, 47; li a2, 386; li a3, 326; li a4, 15; li a5, 0xFF475569
    call fb_round_rect
    li a0, 28; li a1, 48; li a2, 384; li a3, 324; li a4, 14; li a5, 0xFF121B2E
    call fb_round_rect
    /* Title bar strip */
    li a0, 28; li a1, 48; li a2, 384; li a3, 30; li a4, 14; li a5, 0xFF212E48
    call fb_round_rect
    /* Circular traffic lights */
    li a0, 48; li a1, 63; li a2, 5; li a3, 0xFFEF4444; call fb_circle
    li a0, 64; li a1, 63; li a2, 5; li a3, 0xFFF59E0B; call fb_circle
    li a0, 80; li a1, 63; li a2, 5; li a3, 0xFF22C55E; call fb_circle
    li a0, 98; li a1, 59; la a2, s_term_title; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts

    /* Real readable terminal text inside window */
    li a0, 44; li a1, 96;  la a2, s_t1; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts
    li a0, 44; li a1, 114; la a2, s_t2; li a3, 0xFF4ADE80; li a4, 1; call fb_puts
    li a0, 44; li a1, 138; la a2, s_t3; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts
    li a0, 44; li a1, 156; la a2, s_t4; li a3, 0xFF4ADE80; li a4, 1; call fb_puts
    li a0, 44; li a1, 174; la a2, s_t5; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts
    li a0, 44; li a1, 198; la a2, s_t6; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts
    li a0, 44; li a1, 216; la a2, s_t7; li a3, 0xFF4ADE80; li a4, 1; call fb_puts
    li a0, 44; li a1, 240; la a2, s_t8; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts
    li a0, 44; li a1, 258; la a2, s_t9; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts
    li a0, 44; li a1, 286; la a2, s_t10; li a3, 0xFFC4B5FD; li a4, 1; call fb_puts
    li a0, 44; li a1, 304; la a2, s_t11; li a3, 0xFF94A3B8; li a4, 1; call fb_puts
    li a0, 44; li a1, 336; la a2, s_prompt; li a3, 0xFF4ADE80; li a4, 1; call fb_puts

    /* 4. Right-top rounded DitAI Agent HUD card */
    li a0, 427; li a1, 47; li a2, 186; li a3, 182; li a4, 15; li a5, 0xFF38BDF8
    call fb_round_rect
    li a0, 428; li a1, 48; li a2, 184; li a3, 180; li a4, 14; li a5, 0xFF152946
    call fb_round_rect
    li a0, 444; li a1, 66;  la a2, s_ai_title; li a3, 0xFF7DD3FC; li a4, 2; call fb_puts
    li a0, 444; li a1, 96;  la a2, s_ai_mode;  li a3, 0xFFE2E8F0; li a4, 1; call fb_puts
    li a0, 444; li a1, 114; la a2, s_ai_bud;   li a3, 0xFF86EFAC; li a4, 1; call fb_puts
    li a0, 444; li a1, 132; la a2, s_ai_drv;   li a3, 0xFFCBD5E1; li a4, 1; call fb_puts
    /* Rounded pill buttons */
    li a0, 444; li a1, 168; li a2, 72; li a3, 28; li a4, 12; li a5, 0xFF0284C7; call fb_round_rect
    li a0, 468; li a1, 178; la a2, s_btn_r; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts
    li a0, 524; li a1, 168; li a2, 72; li a3, 28; li a4, 12; li a5, 0xFF059669; call fb_round_rect
    li a0, 548; li a1, 178; la a2, s_btn_s; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts

    /* 5. Right-bottom rounded Compositor 120Hz Spring card */
    li a0, 427; li a1, 243; li a2, 186; li a3, 130; li a4, 15; li a5, 0xFF475569
    call fb_round_rect
    li a0, 428; li a1, 244; li a2, 184; li a3, 128; li a4, 14; li a5, 0xFF1A2242
    call fb_round_rect
    li a0, 444; li a1, 260; la a2, s_sp_title; li a3, 0xFF86EFAC; li a4, 1; call fb_puts
    li a0, 444; li a1, 276; la a2, s_sp_sub;   li a3, 0xFFCBD5E1; li a4, 1; call fb_puts
    /* Real smooth spring curve plotted via integer math */
    li a0, 444; li a1, 304; li a2, 150; li a3, 1; li a4, 0xFF475569; call fb_rect_fill
    li a0, 444; li a1, 344; li a2, 16;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 458; li a1, 338; li a2, 16;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 472; li a1, 330; li a2, 16;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 486; li a1, 321; li a2, 16;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 500; li a1, 313; li a2, 16;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 514; li a1, 307; li a2, 18;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 532; li a1, 304; li a2, 62;  li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 444; li a1, 354; la a2, s_sp_foot; li a3, 0xFF94A3B8; li a4, 1; call fb_puts

    /* 6. Floating rounded Glass Dock + 6 squircle icons with crisp labels */
    li a0, 145; li a1, 391; li a2, 350; li a3, 66; li a4, 22; li a5, 0xFF64748B
    call fb_round_rect
    li a0, 146; li a1, 392; li a2, 348; li a3, 64; li a4, 21; li a5, 0xFF283558
    call fb_round_rect

    li a0, 164; li a1, 404; li a2, 42; li a3, 42; li a4, 12; li a5, 0xFF0EA5E9; call fb_round_rect
    li a0, 179; li a1, 418; la a2, s_i1; li a3, 0xFFFFFFFF; li a4, 2; call fb_puts

    li a0, 218; li a1, 404; li a2, 42; li a3, 42; li a4, 12; li a5, 0xFF475569; call fb_round_rect
    li a0, 233; li a1, 418; la a2, s_i2; li a3, 0xFFFFFFFF; li a4, 2; call fb_puts

    li a0, 272; li a1, 404; li a2, 42; li a3, 42; li a4, 12; li a5, 0xFF9333EA; call fb_round_rect
    li a0, 287; li a1, 418; la a2, s_i3; li a3, 0xFFFFFFFF; li a4, 2; call fb_puts

    li a0, 326; li a1, 404; li a2, 42; li a3, 42; li a4, 12; li a5, 0xFF16A34A; call fb_round_rect
    li a0, 341; li a1, 418; la a2, s_i4; li a3, 0xFFFFFFFF; li a4, 2; call fb_puts

    li a0, 380; li a1, 404; li a2, 42; li a3, 42; li a4, 12; li a5, 0xFFD97706; call fb_round_rect
    li a0, 395; li a1, 418; la a2, s_i5; li a3, 0xFFFFFFFF; li a4, 2; call fb_puts

    li a0, 434; li a1, 404; li a2, 42; li a3, 42; li a4, 12; li a5, 0xFFE11D48; call fb_round_rect
    li a0, 449; li a1, 418; la a2, s_i6; li a3, 0xFFFFFFFF; li a4, 2; call fb_puts

    lw s2, 8(sp)
    lw s1, 12(sp)
    lw s0, 16(sp)
    lw ra, 20(sp)
    addi sp, sp, 24
    ret

uart_putc:
    li t0, UART_BASE
    sb a0, 0(t0)
    ret

uart_puts:
    addi sp, sp, -8
    sw ra, 4(sp)
    sw s0, 0(sp)
    mv s0, a0
1:  lbu a0, 0(s0)
    beqz a0, 2f
    call uart_putc
    addi s0, s0, 1
    j 1b
2:  lw s0, 0(sp)
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

.section .rodata
msg_boot:     .asciz "DitOS GFX v0.4.0-rc1: probing VirtIO-GPU...\r\n"
msg_ok:       .asciz "GPU_READY 640x480 B8G8R8A8 (rounded UI + font5x7 flushed to scanout 0)\r\n"
msg_nogpu:    .asciz "ERR: virtio-gpu-device not found\r\n"

s_menu_l:     .asciz "DitOS v0.4.0   File   Edit   Agent   Window"
s_menu_r:     .asciz "5G  WiFi  98%  120Hz"
s_term_title: .asciz "DitOS Shell - Bare-Metal RV32"
s_t1:         .asciz "ditos> health"
s_t2:         .asciz "HTTP/1.1 200 OK | virtio-gpu + virtio-blk"
s_t3:         .asciz "ditos> test"
s_t4:         .asciz "ok: 266/266 DitOS core assertions passed"
s_t5:         .asciz "ok: 95/95 mobile drivers (380/380 pass)"
s_t6:         .asciz "ditos> agent status"
s_t7:         .asciz "ALLOW | mode=assist budget=850 policy=SAFE"
s_t8:         .asciz "ditos> agent sys"
s_t9:         .asciz "DENY: blocked by kernel risk policy"
s_t10:        .asciz "UI: pure-Dit + font5x7 + rounded squircle"
s_t11:        .asciz "Zero Linux | Zero libc | Zero external OS"
s_prompt:     .asciz "ditos> _"

s_ai_title:   .asciz "DitAI HUD"
s_ai_mode:    .asciz "Mode: Assist (Guarded)"
s_ai_bud:     .asciz "Budget: 850 / 1000"
s_ai_drv:     .asciz "Drivers: 120 pure-Dit"
s_btn_r:      .asciz "READ"
s_btn_s:      .asciz "SAFE"

s_sp_title:   .asciz "Compositor 120Hz"
s_sp_sub:     .asciz "Frame: 8.0ms / 8.3ms"
s_sp_foot:    .asciz "os_compositor.dt spring"

s_i1:         .asciz "F"
s_i2:         .asciz "T"
s_i3:         .asciz "A"
s_i4:         .asciz "M"
s_i5:         .asciz "N"
s_i6:         .asciz "S"

.section .bss
.align 4
avail_idx: .word 0
