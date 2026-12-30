/* DitOS / boot/riscv/mvp_start.S
 * Bare-metal RISC-V (RV32) bootloader & NS16550 UART shell harness for DitOS MVP.
 * Zero Linux, zero libc, zero external OS.
 * All OS state, command parsing, VFS, scheduler, memory, and AI Agent policy
 * execute inside pure-Dit functions (dit_f0..dit_f5 from kernel/ditos_mvp.dt).
 *
 * QEMU virt NS16550 UART0 registers:
 *   THR/RBR = 0x10000000 (data)
 *   LSR     = 0x10000005 (bit 0 = data ready, bit 5 = TX empty)
 */
.section .text.boot
.global _start

.equ UART_BASE, 0x10000000
.equ UART_LSR,  0x10000005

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

    la a0, msg_banner
    call uart_puts

shell_loop:
    /* Advance pure-Dit monotonic tick & scheduler on each prompt */
    li a0, 1
    call dit_f1

    la a0, msg_prompt
    call uart_puts

    /* Clear first 16 bytes of pure-Dit input buffer dit_mem[100..115] */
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
    li s0, 0            /* buffer index */
read_char:
    call uart_getc
    /* Handle CR (13) or LF (10) */
    li t0, 13
    beq a0, t0, line_done
    li t0, 10
    beq a0, t0, line_done
    /* Handle backspace (8 or 127) */
    li t0, 8
    beq a0, t0, do_bs
    li t0, 127
    beq a0, t0, do_bs
    /* Ignore non-printable */
    li t0, 32
    blt a0, t0, read_char
    /* Store byte if idx < 63 */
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

    /* Parse & execute command purely in Dit */
    call dit_f2         /* a0 = cmd_id */
    mv s2, a0
    call dit_f3         /* a0 = result_code */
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
    /* QEMU virt SiFive test finisher @ 0x100000: write 0x5555 to exit cleanly */
    li t0, 0x100000
    li t1, 0x5555
    sw t1, 0(t0)
halt_loop:
    wfi
    j halt_loop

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

/* Print unsigned decimal i32 in a0 */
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
msg_banner:    .asciz "\r\nDitOS v0.2.0-mvp (bare-metal RISC-V, zero Linux, zero OS)\r\nCore: pure Dit (no_std) | Type 'help' for commands.\r\n"
msg_prompt:    .asciz "ditos> "
msg_nl:        .asciz "\r\n"
msg_slash:     .asciz "/"
msg_kb_nl:     .asciz " KB\r\n"
msg_bytes_nl:  .asciz " bytes\r\n"
msg_help:      .asciz "Commands: help, status, mem, tasks, ls, touch, agent status|read|write|sys, halt\r\n"
msg_status_1:  .asciz "DitOS READY | tick="
msg_status_2:  .asciz " profile="
msg_mem_1:     .asciz "MEM used="
msg_tasks_1:   .asciz "TASKS active="
msg_tasks_2:   .asciz " pid="
msg_tasks_3:   .asciz " preempt="
msg_ls_1:      .asciz "VFS files="
msg_ls_2:      .asciz " used="
msg_touch_ok:  .asciz "VFS created file #"
msg_vfs_full:  .asciz "VFS ERROR: file table full\r\n"
msg_ag_1:      .asciz "AGENT mode=assist budget_left="
msg_ag_2:      .asciz " approved="
msg_ag_3:      .asciz " blocked="
msg_ag_ok:     .asciz "AGENT ALLOW | budget_left="
msg_ag_denied: .asciz "AGENT DENY: blocked by risk policy\r\n"
msg_ag_budget: .asciz "AGENT DENY: token budget exceeded\r\n"
msg_unknown:   .asciz "Unknown command. Type 'help'.\r\n"
msg_halt:      .asciz "DitOS halted.\r\n"
