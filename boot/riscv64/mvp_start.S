/* DitOS / boot/riscv64/mvp_start.S
 * Bare-metal 64-bit RISC-V (RV64GC) boot stub calling pure-Dit kernel/ditos_mvp.dt.
 * Zero Linux, zero libc, zero external OS.
 * Runs live on QEMU virt (qemu-system-riscv64 -bios none) & 64-bit RISC-V boards.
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
1:  bgeu t0, t1, 2f
    sb zero, 0(t0)
    addi t0, t0, 1
    j 1b
2:
    /* Init pure-Dit MVP kernel (profile 4 = MiniPC/RV64GC) */
    li a0, 4
    call dit_f0

    /* Initial timer IRQ & storage sync checksum */
    li a0, 1
    call dit_f6
    call dit_f7

    /* Emit boot banner over NS16550A UART (0x10000000) */
    la s0, msg_banner
3:  lbu a0, 0(s0)
    beqz a0, 4f
    call uart_putc
    addi s0, s0, 1
    j 3b
4:  wfi
    j 4b

uart_putc:
    li t0, UART_LSR
5:  lbu t1, 0(t0)
    andi t1, t1, 0x20
    beqz t1, 5b
    li t0, UART_BASE
    sb a0, 0(t0)
    ret

.section .rodata
msg_banner: .asciz "DitOS v0.2.0-alpha (bare-metal RV64GC, zero Linux, zero OS)\r\n"
