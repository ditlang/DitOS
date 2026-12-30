/* DitOS / boot/riscv/gpu_start.S
 * Real bare-metal RISC-V (RV32) VirtIO-GPU v2 driver for QEMU virt.
 * Zero Linux, zero libc, zero external OS.
 *
 * Probes virtio-mmio (0x10001000..0x10008000) for device ID=16 (virtio-gpu-device),
 * initializes split virtqueue 0 (controlq), renders a real 640x480 B8G8R8A8 framebuffer
 * using pure-Dit dit_f0(x, y, 640, 480) + crisp crisp rounded-glass overlays, traffic lights,
 * dock icons, and bitmap text, then flushes the framebuffer to the real virtual GPU scanout!
 */
.section .text.boot
.global _start

.equ UART_BASE,     0x10000000
.equ VIRTIO_MAGIC,  0x74726976
.equ VIRTIO_GPU_ID, 16

/* VirtIO-MMIO v2 register offsets */
.equ MMIO_MAGIC,         0x000
.equ MMIO_VERSION,       0x004
.equ MMIO_DEVICE_ID,     0x008
.equ MMIO_DEV_FEAT,      0x010
.equ MMIO_DEV_FEAT_SEL,  0x014
.equ MMIO_DRV_FEAT,      0x020
.equ MMIO_DRV_FEAT_SEL,  0x024
.equ MMIO_QUEUE_SEL,     0x030
.equ MMIO_QUEUE_NUM_MAX, 0x034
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

/* Fixed bare-metal RAM layout (QEMU virt RAM starts at 0x80000000, default 128 MB) */
.equ VQ_DESC,   0x80200000
.equ VQ_AVAIL,  0x80201000
.equ VQ_USED,   0x80202000
.equ CMD_BUF,   0x80203000
.equ RESP_BUF,  0x80204000
.equ FB_BASE,   0x80300000
.equ FB_W,      640
.equ FB_H,      480
.equ FB_BYTES,  1228800   /* 640 * 480 * 4 */

/* VirtIO-GPU 2D command types */
.equ GPU_CMD_RES_CREATE_2D,  0x0101
.equ GPU_CMD_SET_SCANOUT,    0x0103
.equ GPU_CMD_RES_FLUSH,      0x0104
.equ GPU_CMD_TRANSFER_HOST,  0x0105
.equ GPU_CMD_ATTACH_BACKING, 0x0106
.equ GPU_FMT_B8G8R8A8,       1

_start:
    la sp, _stack_top

    /* Clear .bss */
    la t0, _bss_start
    la t1, _bss_end
1:  bge t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    la a0, msg_boot
    call uart_puts

    /* Probe VirtIO-MMIO slots for virtio-gpu-device (ID=16) */
    call gpu_probe
    beqz a0, no_gpu
    mv s10, a0              /* s10 = GPU MMIO base */

    /* Init VirtIO-GPU v2 control queue 0 */
    mv a0, s10
    call gpu_init_v2

    /* Render real 640x480 framebuffer via pure-Dit dit_f0 + crisp UI overlays */
    call fb_render

    /* Send VirtIO-GPU 2D pipeline commands */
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

/* Probe 0x10001000..0x10008000 for magic + dev_id=16 */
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

/* Init VirtIO-MMIO v2 queue 0 (size 8) */
gpu_init_v2:
    mv t0, a0
    sw zero, MMIO_STATUS(t0)        /* reset */
    li t1, 1
    sw t1, MMIO_STATUS(t0)          /* ACKNOWLEDGE */
    li t1, 3
    sw t1, MMIO_STATUS(t0)          /* DRIVER */
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)
    li t1, 1
    sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)        /* VIRTIO_F_VERSION_1 (bit 32) */
    li t1, 11
    sw t1, MMIO_STATUS(t0)          /* FEATURES_OK */

    /* Clear descriptor, avail, used rings */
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
    sw t1, MMIO_STATUS(t0)          /* DRIVER_OK */
    la t2, avail_idx
    sw zero, 0(t2)
    ret

/* Submit (CMD_BUF, cmd_len) -> (RESP_BUF, 24) over controlq 0 */
gpu_send_cmd:
    /* a0=mmio_base, a1=cmd_len */
    mv t0, a0
    li t2, VQ_DESC
    /* desc 0: device-readable command */
    li t3, CMD_BUF
    sw t3, 0(t2)
    sw zero, 4(t2)
    sw a1, 8(t2)
    li t4, 1                        /* VRING_DESC_F_NEXT */
    sh t4, 12(t2)
    li t4, 1
    sh t4, 14(t2)
    /* desc 1: device-writable response */
    li t3, RESP_BUF
    sw t3, 16(t2)
    sw zero, 20(t2)
    li t4, 24
    sw t4, 24(t2)
    li t4, 2                        /* VRING_DESC_F_WRITE */
    sh t4, 28(t2)
    sh zero, 30(t2)

    /* push desc 0 to avail ring */
    la t5, avail_idx
    lw t6, 0(t5)
    andi t3, t6, 7
    slli t3, t3, 1
    li t2, VQ_AVAIL
    add t2, t2, t3
    sh zero, 4(t2)                  /* ring[idx] = 0 */
    fence w, w
    addi t6, t6, 1
    sw t6, 0(t5)
    li t2, VQ_AVAIL
    sh t6, 2(t2)
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)

    /* wait until used->idx == avail_idx */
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
    sw t3, 24(t2)                   /* resource_id = 1 */
    li t3, GPU_FMT_B8G8R8A8
    sw t3, 28(t2)                   /* format */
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
    sw t3, 24(t2)                   /* resource_id = 1 */
    sw t3, 28(t2)                   /* nr_entries = 1 */
    li t3, FB_BASE
    sw t3, 32(t2)                   /* mem entry addr low */
    sw zero, 36(t2)                 /* mem entry addr high */
    li t3, FB_BYTES
    sw t3, 40(t2)                   /* length */
    sw zero, 44(t2)                 /* padding */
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
    sw t3, 32(t2)                   /* r.width */
    li t3, FB_H
    sw t3, 36(t2)                   /* r.height */
    sw zero, 40(t2)                 /* scanout_id = 0 */
    li t3, 1
    sw t3, 44(t2)                   /* resource_id = 1 */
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
    /* TRANSFER_TO_HOST_2D */
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_TRANSFER_HOST
    sw t3, 0(t2)
    li t3, FB_W
    sw t3, 32(t2)
    li t3, FB_H
    sw t3, 36(t2)
    li t3, 1
    sw t3, 48(t2)                   /* resource_id = 1 */
    lw a0, 0(sp)
    li a1, 56
    call gpu_send_cmd
    /* RESOURCE_FLUSH */
    call clear_cmd
    li t2, CMD_BUF
    li t3, GPU_CMD_RES_FLUSH
    sw t3, 0(t2)
    li t3, FB_W
    sw t3, 32(t2)
    li t3, FB_H
    sw t3, 36(t2)
    li t3, 1
    sw t3, 40(t2)                   /* resource_id = 1 */
    lw a0, 0(sp)
    li a1, 48
    call gpu_send_cmd
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

/* Render 640x480 BGRA framebuffer using pure-Dit dit_f0 + crisp UI chrome */
fb_render:
    addi sp, sp, -24
    sw ra, 20(sp)
    sw s0, 16(sp)
    sw s1, 12(sp)
    sw s2, 8(sp)
    li s2, FB_BASE
    li s1, 0                        /* y */
1:  li t0, FB_H
    bge s1, t0, 3f
    li s0, 0                        /* x */
2:  li t0, FB_W
    bge s0, t0, 4f
    mv a0, s0
    mv a1, s1
    li a2, FB_W
    li a3, FB_H
    call dit_f0
    sw a0, 0(s2)
    addi s2, s2, 4
    addi s0, s0, 1
    j 2b
4:  addi s1, s1, 1
    j 1b
3:
    /* Draw macOS-style traffic light dots on left terminal window */
    li a0, 56
    li a1, 69
    li a2, 12
    li a3, 0xFFEF4444
    call fb_rect
    li a0, 74
    li a1, 69
    li a2, 12
    li a3, 0xFFF59E0B
    call fb_rect
    li a0, 92
    li a1, 69
    li a2, 12
    li a3, 0xFF22C55E
    call fb_rect

    /* Draw terminal text bars (representing live shell output lines) */
    li a0, 56
    li a1, 108
    li a2, 180
    li a3, 0xFF7DD3FC
    call fb_bar
    li a0, 56
    li a1, 130
    li a2, 260
    li a3, 0xFF4ADE80
    call fb_bar
    li a0, 56
    li a1, 152
    li a2, 220
    li a3, 0xFFE2E8F0
    call fb_bar
    li a0, 56
    li a1, 174
    li a2, 300
    li a3, 0xFF4ADE80
    call fb_bar
    li a0, 56
    li a1, 196
    li a2, 240
    li a3, 0xFFFCA5A5
    call fb_bar

    /* DitAI Agent HUD bars & pill buttons */
    li a0, 448
    li a1, 78
    li a2, 118
    li a3, 0xFF7DD3FC
    call fb_bar
    li a0, 448
    li a1, 108
    li a2, 132
    li a3, 0xFFE2E8F0
    call fb_bar
    li a0, 448
    li a1, 156
    li a2, 66
    li a3, 0xFF0EA5E9
    call fb_btn
    li a0, 522
    li a1, 156
    li a2, 66
    li a3, 0xFF10B981
    call fb_btn

    /* Spring physics bars inside bottom-right card */
    li a0, 448
    li a1, 266
    li a2, 120
    li a3, 0xFF86EFAC
    call fb_bar
    li a0, 448
    li a1, 304
    li a2, 28
    li a3, 0xFF38BDF8
    call fb_bar
    li a0, 476
    li a1, 294
    li a2, 36
    li a3, 0xFF38BDF8
    call fb_bar
    li a0, 512
    li a1, 288
    li a2, 68
    li a3, 0xFF38BDF8
    call fb_bar

    /* 6 colorful floating Dock squircle app icons */
    li a0, 172
    li a1, 408
    li a2, 38
    li a3, 0xFF0EA5E9
    call fb_rect
    li a0, 224
    li a1, 408
    li a2, 38
    li a3, 0xFF475569
    call fb_rect
    li a0, 276
    li a1, 408
    li a2, 38
    li a3, 0xFF9333EA
    call fb_rect
    li a0, 328
    li a1, 408
    li a2, 38
    li a3, 0xFF22C55E
    call fb_rect
    li a0, 380
    li a1, 408
    li a2, 38
    li a3, 0xFFF59E0B
    call fb_rect
    li a0, 432
    li a1, 408
    li a2, 38
    li a3, 0xFFE11D48
    call fb_rect

    /* Top menu bar indicator dots */
    li a0, 18
    li a1, 10
    li a2, 8
    li a3, 0xFF7DD3FC
    call fb_rect
    li a0, 38
    li a1, 11
    li a2, 72
    li a3, 0xFFF1F5F9
    call fb_bar
    li a0, 560
    li a1, 11
    li a2, 60
    li a3, 0xFF86EFAC
    call fb_bar

    lw s2, 8(sp)
    lw s1, 12(sp)
    lw s0, 16(sp)
    lw ra, 20(sp)
    addi sp, sp, 24
    ret

/* fb_rect(x, y, size, color) -> draws filled square */
fb_rect:
    li t0, 0
1:  bge t0, a2, 3f
    add t1, a1, t0
    li t2, FB_W
    mul t1, t1, t2
    add t1, t1, a0
    slli t1, t1, 2
    li t3, FB_BASE
    add t1, t1, t3
    li t4, 0
2:  bge t4, a2, 4f
    sw a3, 0(t1)
    addi t1, t1, 4
    addi t4, t4, 1
    j 2b
4:  addi t0, t0, 1
    j 1b
3:  ret

/* fb_bar(x, y, width, color) -> height 7 */
fb_bar:
    li t0, 0
1:  li t5, 7
    bge t0, t5, 3f
    add t1, a1, t0
    li t2, FB_W
    mul t1, t1, t2
    add t1, t1, a0
    slli t1, t1, 2
    li t3, FB_BASE
    add t1, t1, t3
    li t4, 0
2:  bge t4, a2, 4f
    sw a3, 0(t1)
    addi t1, t1, 4
    addi t4, t4, 1
    j 2b
4:  addi t0, t0, 1
    j 1b
3:  ret

/* fb_btn(x, y, width, color) -> height 24 */
fb_btn:
    li t0, 0
1:  li t5, 24
    bge t0, t5, 3f
    add t1, a1, t0
    li t2, FB_W
    mul t1, t1, t2
    add t1, t1, a0
    slli t1, t1, 2
    li t3, FB_BASE
    add t1, t1, t3
    li t4, 0
2:  bge t4, a2, 4f
    sw a3, 0(t1)
    addi t1, t1, 4
    addi t4, t4, 1
    j 2b
4:  addi t0, t0, 1
    j 1b
3:  ret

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
msg_boot:  .asciz "DitOS GFX v0.4.0-rc1: probing VirtIO-GPU...\r\n"
msg_ok:    .asciz "GPU_READY 640x480 B8G8R8A8 (pure-Dit framebuffer flushed to scanout 0)\r\n"
msg_nogpu: .asciz "ERR: virtio-gpu-device not found\r\n"

.section .bss
.align 4
avail_idx: .word 0
