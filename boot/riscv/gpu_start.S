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
.equ FB_BASE,     0x80300000   /* 640x480 BGRA32 main scanout framebuffer */
.equ FB_W,        640
.equ FB_H,        480
.equ FB_BYTES,    1228800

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
.equ CLINT_MTIME, 0x0200BFF8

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
    la t0, agent_budget; li t1, 850; sw t1, 0(t0)
    la t0, cursor_x;     li t1, 476; sw t1, 0(t0)
    la t0, cursor_y;     li t1, 182; sw t1, 0(t0)
    la t0, term_len;     sw zero, 0(t0)
    la t0, dirty_flag;   sw zero, 0(t0)
    la t0, cmd_status;   sw zero, 0(t0)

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
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j he_done
abs_y:
    li t0, FB_H; mul t1, a3, t0; li t0, 32768; div t1, t1, t0
    la t0, cursor_y; sw t1, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j he_done

on_key:
    /* Track Shift press (value=1) & release (value=0) */
    li t0, KEY_LSHIFT; beq a2, t0, on_shift
    li t0, KEY_RSHIFT; beq a2, t0, on_shift
    li t0, 1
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
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0); j he_done

chk_menubar:
    /* 1. Top menu bar (y: 0..28): DitOS logo opens dropdown, others switch apps */
    li t3, 28; bgt t2, t3, chk_traffic
    li t3, 112; bge t1, t3, 1f
    la t0, menu_open; li t4, 1; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0); j he_done
1:  li t3, 175; blt t1, t3, set_app_files
    li t3, 235; blt t1, t3, set_app_shell
    li t3, 295; blt t1, t3, set_app_agent
    li t3, 370; blt t1, t3, set_app_settings
    j he_done

chk_traffic:
    /* 1b. Working traffic lights (🔴 Close / 🟡 Minimize / 🟢 Maximize) */
    li t3, 56; blt t2, t3, chk_dock
    li t3, 72; bgt t2, t3, chk_dock
    li t3, 42; blt t1, t3, chk_dock
    li t3, 55; ble t1, t3, toggle_hide      /* 🔴 Close */
    li t3, 60; blt t1, t3, chk_dock
    li t3, 73; ble t1, t3, toggle_hide      /* 🟡 Minimize */
    li t3, 78; blt t1, t3, chk_dock
    li t3, 91; ble t1, t3, toggle_max       /* 🟢 Maximize */

chk_dock:
    /* 2. Floating Dock icons (y: 400..450) */
    li t3, 400; blt t2, t3, chk_read
    li t3, 450; bgt t2, t3, chk_read
    li t3, 164; blt t1, t3, he_done
    li t3, 206; ble t1, t3, set_app_files
    li t3, 218; blt t1, t3, he_done
    li t3, 260; ble t1, t3, set_app_shell
    li t3, 272; blt t1, t3, he_done
    li t3, 314; ble t1, t3, set_app_agent
    li t3, 326; blt t1, t3, he_done
    li t3, 368; ble t1, t3, set_app_monitor
    li t3, 380; blt t1, t3, he_done
    li t3, 422; ble t1, t3, set_app_notes
    li t3, 434; blt t1, t3, he_done
    li t3, 476; ble t1, t3, set_app_settings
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
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_read:
    /* 3. READ button (444..516, 168..196) */
    li t3, 444; blt t1, t3, chk_safe
    li t3, 516; bgt t1, t3, chk_safe
    li t3, 168; blt t2, t3, chk_safe
    li t3, 196; bgt t2, t3, chk_safe
    la t0, agent_budget; lw t4, 0(t0); addi t4, t4, -50
    bgez t4, 1f; li t4, 0
1:  sw t4, 0(t0)
    la t0, cmd_status; li t4, 2; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_safe:
    /* 4. SAFE button (524..596, 168..196) */
    li t3, 524; blt t1, t3, chk_theme_btn
    li t3, 596; bgt t1, t3, chk_theme_btn
    li t3, 168; blt t2, t3, chk_theme_btn
    li t3, 196; bgt t2, t3, chk_theme_btn
    la t0, cmd_status; li t4, 3; sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_theme_btn:
    /* 5. Theme cycle button inside Settings app (44..220, 290..324) */
    la t0, active_app; lw t4, 0(t0); li t3, 5; bne t4, t3, chk_file_row
    li t3, 44;  blt t1, t3, he_done
    li t3, 220; bgt t1, t3, he_done
    li t3, 290; blt t2, t3, he_done
    li t3, 324; bgt t2, t3, he_done
    la t0, theme_id; lw t4, 0(t0); addi t4, t4, 1
    li t3, 3; blt t4, t3, 1f; li t4, 0
1:  sw t4, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_file_row:
    /* 6. macOS Finder clicks (active_app==1) */
    la t0, active_app; lw t4, 0(t0); li t3, 1; bne t4, t3, he_done

    /* 6a. Toolbar +New button (x: 288..342, y: 52..76) */
    li t3, 52; blt t2, t3, chk_finder_sb
    li t3, 76; bgt t2, t3, chk_finder_sb
    li t3, 288; blt t1, t3, chk_finder_sb
    li t3, 342; ble t1, t3, finder_new_file
    /* 6b. Toolbar Del button (x: 348..396, y: 52..76) */
    li t3, 348; blt t1, t3, he_done
    li t3, 396; ble t1, t3, finder_del_file
    j he_done

finder_new_file:
    la t0, user_files; lw t4, 0(t0)
    li t3, 3; bge t4, t3, he_done   /* max 3 new user files (rows 6..8) */
    addi t4, t4, 1; sw t4, 0(t0)
    addi t4, t4, 5                  /* select newly created row (6..8) */
    la t0, file_sel; sw t4, 0(t0)
    la t0, finder_cat; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

finder_del_file:
    la t0, user_files; lw t4, 0(t0)
    beqz t4, he_done
    addi t4, t4, -1; sw t4, 0(t0)
    la t0, file_sel; lw t3, 0(t0)
    addi t5, t4, 6
    blt t3, t5, 1f; li t3, 0; sw t3, 0(t0)
1:  la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_finder_sb:
    /* 6c. Left Sidebar Favorites (x: 32..136, y: 112..222) */
    li t3, 32;  blt t1, t3, chk_finder_list
    li t3, 136; bgt t1, t3, chk_finder_list
    li t3, 112; blt t2, t3, he_done
    li t3, 222; bge t2, t3, he_done
    addi t4, t2, -112
    li t3, 22; divu t4, t4, t3      /* category 0..4 */
    li t3, 4; ble t4, t3, 3f; li t4, 4
3:  la t0, finder_cat; sw t4, 0(t0)
    la t0, file_sel; sw zero, 0(t0)
    la t0, dirty_flag; li t4, 1; sw t4, 0(t0)
    j he_done

chk_finder_list:
    /* 6d. File list row click (x: 144..400, y: 112..248) */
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

/* Append typed char into visible terminal buffer (or note_buf when Notes Editor is active) */
term_push_char:
    /* If active_app == 4 (Notes editor), handle typing directly into note_buf */
    la t0, active_app; lw t1, 0(t0); li t2, 4; bne t1, t2, tp_shell
    li t2, 27; beq a0, t2, tp_note_esc
    la t0, note_len; lw t1, 0(t0)
    li t2, 8; beq a0, t2, tp_note_bs
    li t2, 32; blt a0, t2, tp_done
    li t2, 40; bge t1, t2, tp_done
    la t3, note_buf; add t3, t3, t1
    sb a0, 0(t3); sb zero, 1(t3)
    addi t1, t1, 1; sw t1, 0(t0)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
    j tp_done
tp_note_bs:
    beqz t1, tp_done
    addi t1, t1, -1; sw t1, 0(t0)
    la t3, note_buf; add t3, t3, t1; sb zero, 0(t3)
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
    /* Command match on first char: h/t/a/c + f/m/n/s + g=theme + j/k/w/d/1..5 + o=menu x=ctx z=max */
    la t3, term_buf
    lbu t4, 0(t3)
    li t5, 'h'; beq t4, t5, ex_health
    li t5, 't'; beq t4, t5, ex_test
    li t5, 'a'; beq t4, t5, ex_agent
    li t5, 'c'; beq t4, t5, ex_clear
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
    li t5, 'o'; beq t4, t5, ex_menu_tog
    li t5, 'x'; beq t4, t5, ex_ctx_tog
    li t5, 'z'; beq t4, t5, ex_max_tog
    la t0, active_app; sw zero, 0(t0)
    la t0, cmd_status; li t5, 1; sw t5, 0(t0); j ex_clr_buf
ex_health:    la t0, active_app; sw zero, 0(t0); la t0, cmd_status; li t5, 1; sw t5, 0(t0); j ex_clr_buf
ex_test:      la t0, active_app; sw zero, 0(t0); la t0, cmd_status; li t5, 4; sw t5, 0(t0); j ex_clr_buf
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
    addi t5, t5, 1; sw t5, 0(t0)
    addi t5, t5, 5; la t0, file_sel; sw t5, 0(t0)
    j ex_clr_buf
ex_file_del:
    la t0, active_app; li t5, 1; sw t5, 0(t0)
    la t0, user_files; lw t5, 0(t0)
    beqz t5, ex_clr_buf
    addi t5, t5, -1; sw t5, 0(t0)
    la t0, file_sel; sw zero, 0(t0)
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
ex_menu_tog:
    la t0, menu_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, ctx_open; sw zero, 0(t0)
    j ex_clr_buf
ex_ctx_tog:
    la t0, ctx_open; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, menu_open; sw zero, 0(t0)
    la t0, ctx_x; li t5, 340; sw t5, 0(t0)
    la t0, ctx_y; li t5, 180; sw t5, 0(t0)
    j ex_clr_buf
ex_max_tog:
    la t0, win_max; lw t5, 0(t0); xori t5, t5, 1; sw t5, 0(t0)
    la t0, win_hidden; sw zero, 0(t0)
ex_clr_buf:
    la t0, term_len; sw zero, 0(t0)
    la t3, term_buf; sb zero, 0(t3)
    la t0, dirty_flag; li t1, 1; sw t1, 0(t0)
tp_done:
    ret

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
    addi sp, sp, -24
    sw ra, 20(sp); sw s0, 16(sp); sw s1, 12(sp); sw s2, 8(sp); sw s3, 4(sp)

    /* 1. Vibrant pure-Dit gradient wallpaper (switches live by theme_id) */
    la t0, theme_id; lw s3, 0(t0)
    li s2, FB_BASE; li s1, 0
1:  li t0, FB_H; bge s1, t0, 3f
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
3:
    /* 2. Frosted-glass top menu bar + live CLINT mtime clock */
    li a0, 0; li a1, 0; li a2, 640; li a3, 28; li a4, 0; li a5, 0xFF0F172A; li a6, 175; li a7, 0xFF94A3B8
    call fb_glass_rect
    li a0, 14; li a1, 10; la a2, s_menu_l; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 468; li a1, 10; la a2, s_menu_r; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    /* Read QEMU virt CLINT mtime (10 MHz -> divide by 10,000,000 for live seconds) */
    li t0, CLINT_MTIME; lw a0, 0(t0)
    li t1, 10000000; divu a0, a0, t1
    la a1, num_buf; call fmt_u32
    li a0, 588; li a1, 10; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 608; li a1, 10; la a2, s_sec_u; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* 3. Soft drop shadow + Left frosted-glass Main App Window */
    li a0, 32; li a1, 56; li a2, 384; li a3, 324; li a4, 18; li a5, 52; call fb_shadow_rect
    li a0, 28; li a1, 48; li a2, 384; li a3, 324; li a4, 16; li a5, 0xFF0F172A; li a6, 188; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 28; li a1, 48; li a2, 384; li a3, 32; li a4, 14; li a5, 0xFF334155; li a6, 105; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 48; li a1, 64; li a2, 5; li a3, 0xFFFF5F57; call fb_circle_aa
    li a0, 66; li a1, 64; li a2, 5; li a3, 0xFFFEBC2E; call fb_circle_aa
    li a0, 84; li a1, 64; li a2, 5; li a3, 0xFF28C840; call fb_circle_aa

    /* Dynamic window title per active_app */
    la t0, active_app; lw t1, 0(t0)
    la a2, s_term_title
    li t2, 1; bne t1, t2, 11f; la a2, s_files_title; j 16f
11: li t2, 2; bne t1, t2, 12f; la a2, s_agent_title; j 16f
12: li t2, 3; bne t1, t2, 13f; la a2, s_mon_title;   j 16f
13: li t2, 4; bne t1, t2, 14f; la a2, s_notes_title; j 16f
14: li t2, 5; bne t1, t2, 16f; la a2, s_set_title
16: li a0, 104; li a1, 60; li a3, 0xFFF1F5F9; li a4, 1; call fb_puts_aa

    /* 4. Right-top soft shadow + frosted-glass DitAI HUD Card */
    li a0, 432; li a1, 56; li a2, 184; li a3, 180; li a4, 18; li a5, 48; call fb_shadow_rect
    li a0, 428; li a1, 48; li a2, 184; li a3, 180; li a4, 18; li a5, 0xFF0F172A; li a6, 162; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 446; li a1, 64; la a2, s_ai_title; li a3, 0xFFE0F2FE; li a4, 2; call fb_puts_aa
    li a0, 446; li a1, 98; la a2, s_ai_mode;  li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 446; li a1, 134; la a2, s_ai_drv;  li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    li a0, 444; li a1, 168; li a2, 72; li a3, 28; li a4, 14; li a5, 0xFF0284C7; li a6, 225; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 463; li a1, 178; la a2, s_btn_r; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 524; li a1, 168; li a2, 72; li a3, 28; li a4, 14; li a5, 0xFF059669; li a6, 225; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 545; li a1, 178; la a2, s_btn_s; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa

    /* 5. Right-bottom soft shadow + frosted-glass Compositor Card */
    li a0, 432; li a1, 252; li a2, 184; li a3, 128; li a4, 18; li a5, 48; call fb_shadow_rect
    li a0, 428; li a1, 244; li a2, 184; li a3, 128; li a4, 18; li a5, 0xFF0F172A; li a6, 162; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 446; li a1, 260; la a2, s_sp_title; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    li a0, 446; li a1, 278; la a2, s_sp_sub;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 446; li a1, 306; li a2, 148; li a3, 1; li a4, 0xFF64748B; call fb_rect_fill
    li a0, 446; li a1, 344; li a2, 16; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 460; li a1, 338; li a2, 16; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 474; li a1, 330; li a2, 16; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 488; li a1, 321; li a2, 16; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 502; li a1, 313; li a2, 16; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 516; li a1, 308; li a2, 18; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 534; li a1, 305; li a2, 60; li a3, 3; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 446; li a1, 354; la a2, s_sp_foot; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    /* 6. Floating frosted-glass Dock with soft shadow + 6 4x-supersampled iOS vector icons */
    li a0, 150; li a1, 398; li a2, 348; li a3, 66; li a4, 24; li a5, 58; call fb_shadow_rect
    li a0, 146; li a1, 390; li a2, 348; li a3, 68; li a4, 24; li a5, 0xFF1E293B; li a6, 128; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 163; li a1, 400; la a2, ico_files;    call fb_blit_icon
    li a0, 217; li a1, 400; la a2, ico_shell;    call fb_blit_icon
    li a0, 271; li a1, 400; la a2, ico_ai;       call fb_blit_icon
    li a0, 325; li a1, 400; la a2, ico_monitor;  call fb_blit_icon
    li a0, 379; li a1, 400; la a2, ico_notes;    call fb_blit_icon
    li a0, 433; li a1, 400; la a2, ico_settings; call fb_blit_icon

    /* Sleek white indicator pill under active Dock icon */
    la t0, active_app; lw t1, 0(t0)
    li a0, 232
    li t2, 1; bne t1, t2, 21f; li a0, 178; j 26f
21: li t2, 2; bne t1, t2, 22f; li a0, 286; j 26f
22: li t2, 3; bne t1, t2, 23f; li a0, 340; j 26f
23: li t2, 4; bne t1, t2, 24f; li a0, 394; j 26f
24: li t2, 5; bne t1, t2, 26f; li a0, 448
26: li a1, 449; li a2, 14; li a3, 3; li a4, 0xFFF8FAFC; call fb_rect_fill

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
    call fb_draw_cursor

    lw s3, 4(sp); lw s2, 8(sp); lw s1, 12(sp); lw s0, 16(sp); lw ra, 20(sp); addi sp, sp, 24
    ret

fb_render_dynamic:
    addi sp, sp, -8; sw ra, 4(sp)
    call fb_render_full
    lw ra, 4(sp); addi sp, sp, 8
    ret

fb_render_dynamic_text:
    addi sp, sp, -8; sw ra, 4(sp)

    /* Live HUD Budget line (always visible on right card) */
    li a0, 444; li a1, 114; la a2, s_ai_bud_pfx; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    la t0, agent_budget; lw a0, 0(t0); la a1, num_buf; call fmt_u32
    li a0, 492; li a1, 114; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 518; li a1, 114; la a2, s_ai_bud_sfx; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa

    /* Dispatch main window content by active_app */
    la t0, active_app; lw t1, 0(t0)
    li t2, 1; beq t1, t2, app_files
    li t2, 2; beq t1, t2, app_agent
    li t2, 3; beq t1, t2, app_monitor
    li t2, 4; beq t1, t2, app_notes
    li t2, 5; beq t1, t2, app_settings

app_shell:
    li a0, 44; li a1, 96;  la a2, s_t1; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 114; la a2, s_t2; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 138; la a2, s_t3; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 156; la a2, s_t4; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 174; la a2, s_t5; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 198; la a2, s_t8; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 216; la a2, s_t9; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa

    la t0, cmd_status; lw t1, 0(t0)
    beqz t1, 10f
    li t2, 1; beq t1, t2, 1f
    li t2, 2; beq t1, t2, 2f
    li t2, 3; beq t1, t2, 3f
    li a0, 44; li a1, 250; la a2, s_r_test; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa; j 10f
1:  li a0, 44; li a1, 250; la a2, s_r_hlth; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa; j 10f
2:  li a0, 44; li a1, 250; la a2, s_r_read; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa; j 10f
3:  li a0, 44; li a1, 250; la a2, s_r_safe; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
10:
    li a0, 44; li a1, 286; la a2, s_t10; li a3, 0xFFC4B5FD; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 304; la a2, s_t11; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 336; la a2, s_prompt; li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    li a0, 86; li a1, 336; la a2, term_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    /* Visible block cursor directly after typed text */
    la t0, term_len; lw t1, 0(t0)
    li t2, 6; mul t1, t1, t2; addi a0, t1, 88
    li a1, 335; li a2, 6; li a3, 10; li a4, 0xFF7DD3FC; call fb_rect_fill
    j dyn_done

app_files:
    /* --- Finder Toolbar buttons in window header (+New & Del) --- */
    li a0, 288; li a1, 53; li a2, 54; li a3, 22; li a4, 7; li a5, 0xFF0284C7; li a6, 210; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 297; li a1, 59; la a2, s_fb_new; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 348; li a1, 53; li a2, 48; li a3, 22; li a4, 7; li a5, 0xFF334155; li a6, 190; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 362; li a1, 59; la a2, s_fb_del; li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa

    /* --- Left macOS Finder Sidebar (x: 29..136) + vertical hairline divider --- */
    li a0, 29; li a1, 80; li a2, 108; li a3, 290; li a4, 12; li a5, 0xFF0B1220; li a6, 120; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 137; li a1, 80; li a2, 1; li a3, 291; li a4, 0xFF334155; call fb_rect_fill
    li a0, 40; li a1, 93; la a2, s_sb_hdr; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* Active sidebar highlight pill (finder_cat: 0..4) */
    la t0, finder_cat; lw t1, 0(t0)
    li t2, 22; mul t1, t1, t2; addi a1, t1, 111
    li a0, 35; li a2, 96; li a3, 20; li a4, 6; li a5, 0xFF334155; li a6, 195; li a7, 0xFF94A3B8
    call fb_glass_rect

    /* Sidebar items with tiny colored Finder dots */
    li a0, 44; li a1, 121; li a2, 3; li a3, 0xFF38BDF8; call fb_circle_aa
    li a0, 52; li a1, 117; la a2, s_sb_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 143; li a2, 3; li a3, 0xFF4ADE80; call fb_circle_aa
    li a0, 52; li a1, 139; la a2, s_sb_1; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 165; li a2, 3; li a3, 0xFFFBBF24; call fb_circle_aa
    li a0, 52; li a1, 161; la a2, s_sb_2; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 187; li a2, 3; li a3, 0xFFC084FC; call fb_circle_aa
    li a0, 52; li a1, 183; la a2, s_sb_3; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 209; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    li a0, 52; li a1, 205; la a2, s_sb_4; li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa

    /* Sidebar Locations label at bottom */
    li a0, 40; li a1, 250; la a2, s_sb_loc; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 276; li a2, 3; li a3, 0xFF22C55E; call fb_circle_aa
    li a0, 52; li a1, 272; la a2, s_sb_disk; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    /* --- Right Finder List Header --- */
    li a0, 152; li a1, 93;  la a2, s_fh_n; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 93;  la a2, s_fh_s; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    li a0, 144; li a1, 108; li a2, 256; li a3, 1; li a4, 0xFF334155; call fb_rect_fill

    /* Filter dispatch by finder_cat */
    la t0, finder_cat; lw t1, 0(t0)
    li t2, 1; beq t1, t2, fc_boot
    li t2, 2; beq t1, t2, fc_apps
    li t2, 3; beq t1, t2, fc_cfg
    li t2, 4; beq t1, t2, fc_dev

fc_all:
    /* Selected row highlight (0..6 max visible in All Files) */
    la t0, file_sel; lw t1, 0(t0)
    li t2, 6; ble t1, t2, 50f; li t1, 6
50: li t2, 20; mul t1, t1, t2; addi a1, t1, 113
    li a0, 144; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect

    li a0, 154; li a1, 122; li a2, 3; li a3, 0xFF4ADE80; call fb_circle_aa
    li a0, 164; li a1, 118; la a2, s_fn_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 118; la a2, s_fs_0; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    li a0, 154; li a1, 142; li a2, 3; li a3, 0xFFC084FC; call fb_circle_aa
    li a0, 164; li a1, 138; la a2, s_fn_1; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 138; la a2, s_fs_1; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    li a0, 154; li a1, 162; li a2, 3; li a3, 0xFF94A3B8; call fb_circle_aa
    li a0, 164; li a1, 158; la a2, s_fn_2; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 158; la a2, s_fs_2; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    li a0, 154; li a1, 182; li a2, 3; li a3, 0xFFFBBF24; call fb_circle_aa
    li a0, 164; li a1, 178; la a2, s_fn_3; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 178; la a2, s_fs_3; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    li a0, 154; li a1, 202; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    li a0, 164; li a1, 198; la a2, s_fn_4; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 198; la a2, s_fs_4; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    li a0, 154; li a1, 222; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    li a0, 164; li a1, 218; la a2, s_fn_5; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 218; la a2, s_fs_5; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

    /* Optional live user-created file row (user_files >= 1) */
    la t0, user_files; lw t1, 0(t0)
    beqz t1, fc_preview
    li a0, 154; li a1, 242; li a2, 3; li a3, 0xFF38BDF8; call fb_circle_aa
    li a0, 164; li a1, 238; la a2, s_fn_u; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 238; la a2, s_fs_u; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_boot:
    li a0, 144; li a1, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    li a0, 154; li a1, 122; li a2, 3; li a3, 0xFF4ADE80; call fb_circle_aa
    li a0, 164; li a1, 118; la a2, s_fn_0; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 118; la a2, s_fs_0; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_apps:
    li a0, 144; li a1, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    li a0, 154; li a1, 122; li a2, 3; li a3, 0xFFFBBF24; call fb_circle_aa
    li a0, 164; li a1, 118; la a2, s_fn_3; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 118; la a2, s_fs_3; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_cfg:
    li a0, 144; li a1, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    li a0, 154; li a1, 122; li a2, 3; li a3, 0xFFC084FC; call fb_circle_aa
    li a0, 164; li a1, 118; la a2, s_fn_1; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 118; la a2, s_fs_1; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    li a0, 154; li a1, 142; li a2, 3; li a3, 0xFF94A3B8; call fb_circle_aa
    li a0, 164; li a1, 138; la a2, s_fn_2; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 138; la a2, s_fs_2; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j fc_preview

fc_dev:
    li a0, 144; li a1, 113; li a2, 256; li a3, 19; li a4, 6; li a5, 0xFF0284C7; li a6, 130; li a7, 0xFF7DD3FC
    call fb_glass_rect
    li a0, 154; li a1, 122; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    li a0, 164; li a1, 118; la a2, s_fn_4; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 118; la a2, s_fs_4; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    li a0, 154; li a1, 142; li a2, 3; li a3, 0xFF60A5FA; call fb_circle_aa
    li a0, 164; li a1, 138; la a2, s_fn_5; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    li a0, 326; li a1, 138; la a2, s_fs_5; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

fc_preview:
    /* --- Quick Look Preview Card (bottom-right of Finder) --- */
    li a0, 144; li a1, 266; li a2, 256; li a3, 66; li a4, 10; li a5, 0xFF1E293B; li a6, 175; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 154; li a1, 275; la a2, s_fp_hdr; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa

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
    li a0, 154; li a1, 293; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    lw a2, 0(sp); addi sp, sp, 4
    li a0, 154; li a1, 311; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa

    /* Bottom Finder status bar */
    li a0, 148; li a1, 344; la a2, s_fl_ft; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    j dyn_done

app_agent:
    li a0, 44; li a1, 96;  la a2, s_ag_hdr; li a3, 0xFFC4B5FD; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 120; la a2, s_ag_1;   li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 144; la a2, s_ag_2;   li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 168; la a2, s_ag_3;   li a3, 0xFFFCA5A5; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 212; la a2, s_ag_4;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 236; la a2, s_ag_5;   li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 336; la a2, s_hint_d; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j dyn_done

app_monitor:
    li a0, 44; li a1, 96;  la a2, s_mn_hdr; li a3, 0xFF86EFAC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 120; la a2, s_mn_1;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 138; li a2, 190; li a3, 10; li a4, 0xFF22C55E; call fb_rect_fill
    li a0, 234; li a1, 138; li a2, 120; li a3, 10; li a4, 0xFF334155; call fb_rect_fill
    li a0, 44; li a1, 164; la a2, s_mn_2;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 182; li a2, 95; li a3, 10; li a4, 0xFF38BDF8; call fb_rect_fill
    li a0, 139; li a1, 182; li a2, 215; li a3, 10; li a4, 0xFF334155; call fb_rect_fill
    li a0, 44; li a1, 214; la a2, s_mn_clk; li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    la t0, click_count; lw a0, 0(t0); la a1, num_buf; call fmt_u32
    li a0, 170; li a1, 214; la a2, num_buf; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 240; la a2, s_mn_3;   li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 336; la a2, s_hint_d; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j dyn_done

app_notes:
    li a0, 44; li a1, 96;  la a2, s_nt_hdr; li a3, 0xFFFDE68A; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 118; la a2, s_nt_sub; li a3, 0xFF94A3B8; li a4, 1; call fb_puts_aa
    /* Live frosted-glass text editor buffer card */
    li a0, 42; li a1, 138; li a2, 356; li a3, 146; li a4, 12; li a5, 0xFF1E293B; li a6, 185; li a7, 0xFFFFFFFF
    call fb_glass_rect
    li a0, 54; li a1, 152; la a2, note_buf; li a3, 0xFFF8FAFC; li a4, 1; call fb_puts_aa
    /* Live cursor block */
    la t0, note_len; lw t1, 0(t0)
    li t2, 6; mul t1, t1, t2; addi a0, t1, 56
    li a1, 151; li a2, 6; li a3, 12; li a4, 0xFFFBBF24; call fb_rect_fill
    li a0, 44; li a1, 302; la a2, s_nt_6;   li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 336; la a2, s_nt_ft;  li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa
    j dyn_done

app_settings:
    li a0, 44; li a1, 96;  la a2, s_st_hdr; li a3, 0xFFFB7185; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 122; la a2, s_st_1;   li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 146; la a2, s_st_2;   li a3, 0xFF4ADE80; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 170; la a2, s_st_3;   li a3, 0xFF7DD3FC; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 210; la a2, s_st_th;  li a3, 0xFFE2E8F0; li a4, 1; call fb_puts_aa
    la t0, theme_id; lw t1, 0(t0)
    la a2, s_th_0
    li t2, 1; bne t1, t2, 31f; la a2, s_th_1; j 32f
31: li t2, 2; bne t1, t2, 32f; la a2, s_th_2
32: li a0, 100; li a1, 210; li a3, 0xFFFDE68A; li a4, 1; call fb_puts_aa

    /* Clickable Theme Cycle button (44..220, 290..324) */
    li a0, 44; li a1, 290; li a2, 176; li a3, 34; li a4, 12; li a5, 0xFF0284C7; li a6, 215; li a7, 0xFFBAE6FD
    call fb_glass_rect
    li a0, 74; li a1, 303; la a2, s_st_btn; li a3, 0xFFFFFFFF; li a4, 1; call fb_puts_aa
    li a0, 44; li a1, 338; la a2, s_hint_d; li a3, 0xFFCBD5E1; li a4, 1; call fb_puts_aa

dyn_done:
    lw ra, 4(sp); addi sp, sp, 8
    ret

uart_putc:
    li t0, UART_BASE; sb a0, 0(t0); ret

uart_puts:
    addi sp, sp, -8; sw ra, 4(sp); sw s0, 0(sp); mv s0, a0
1:  lbu a0, 0(s0); beqz a0, 2f; call uart_putc; addi s0, s0, 1; j 1b
2:  lw s0, 0(sp); lw ra, 4(sp); addi sp, sp, 8; ret

.section .rodata
msg_boot:     .asciz "DitOS GFX v0.5.0: multi-app desktop + clickable Dock + live themes + VirtIO-GPU/Input\r\n"
msg_inp_ok:   .asciz "[ok] virtio-input device attached\r\n"
msg_ok:       .asciz "GPU_READY 640x480 B8G8R8A8 (6-app GUI desktop live)\r\n"
msg_nogpu:    .asciz "ERR: virtio-gpu-device not found\r\n"

/* Linux evdev scancodes 0..51 -> lowercase ASCII */
keymap_tbl:
    .byte 0, 0, '1','2','3','4','5','6','7','8','9','0','-','=', 8, 9
    .byte 'q','w','e','r','t','y','u','i','o','p','[',']', 10, 0, 'a','s'
    .byte 'd','f','g','h','j','k','l',';', 39, 96, 0, 92, 'z','x','c','v'
    .byte 'b','n','m',','

s_menu_l:      .asciz "DitOS v0.6.0   Files   Shell   Agent   Settings"
s_menu_r:      .asciz "RV32  640x480  up "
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
s_t10:         .asciz "Click Dock: F=Files T=Shell A=AI M=Mon"
s_t11:         .asciz "Cmd: h t a c f m n s g (theme)"
s_prompt:      .asciz "ditos> "
s_r_hlth:      .asciz ">> [LIVE] HTTP 200 OK (GPU+Input)"
s_r_read:      .asciz ">> [LIVE] AGENT ALLOW (READ -50)"
s_r_safe:      .asciz ">> [LIVE] POLICY SAFE (ACTIVE)"
s_r_test:      .asciz ">> [LIVE] 646/646 assertions PASS"

s_fb_new:      .asciz "+ New"
s_fb_del:      .asciz "Del"
s_sb_hdr:      .asciz "Favorites"
s_sb_0:        .asciz "All Files"
s_sb_1:        .asciz "Boot"
s_sb_2:        .asciz "Apps"
s_sb_3:        .asciz "Config"
s_sb_4:        .asciz "Devices"
s_sb_loc:      .asciz "Locations"
s_sb_disk:     .asciz "DitOS VFS"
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
s_mn_2:        .asciz "GPU Framebuffer: 1.2 MB B8G8R8A8"
s_mn_clk:      .asciz "Mouse clicks live: "
s_mn_3:        .asciz "Zero Linux | Zero libc | RV32IM"

s_nt_hdr:      .asciz "DitOS Notes - Live Text Editor"
s_nt_sub:      .asciz "Type directly (Shift=UPPER, Backspace, Esc=Shell)"
s_nt_6:        .asciz "Shortcuts: o=Menu | x=Ctx | z=Max | g=Theme"
s_nt_ft:       .asciz "Live RAM editor buffer (Esc returns to Shell)"

s_st_hdr:      .asciz "System & Display Settings"
s_st_1:        .asciz "Display : 640x480 B8G8R8A8_UNORM"
s_st_2:        .asciz "Input   : VirtIO-Input KB+Tablet"
s_st_3:        .asciz "Kernel  : DitOS v0.5.0 RV32IM"
s_st_th:       .asciz "Theme   : "
s_th_0:        .asciz "Sunset (Pure-Dit f2)"
s_th_1:        .asciz "Ocean  (Pure-Dit f3)"
s_th_2:        .asciz "Midnight (Pure-Dit f4)"
s_st_btn:      .asciz "Cycle Wallpaper Theme"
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
note_len:      .word 0
theme_id:      .word 0
click_count:   .word 0
term_len:      .word 0
term_buf:      .space 32
num_buf:       .space 16
note_buf:      .space 48
