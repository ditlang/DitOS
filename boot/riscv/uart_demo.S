/* DitOS / boot/riscv/uart_demo.S
 * QEMU riscv virt NS16550 UART boot stub calling pure-Dit boot/uart_demo.dt.
 * NS16550 UART0 THR register on QEMU virt: 0x10000000
 */
.section .text.boot
.global _start

_start:
    la sp, _stack_top

    /* Emit "DitOS booted\r\n" from pure-Dit dit_f1(idx) */
    li s0, 0
    li s1, 0x10000000
1:
    mv a0, s0
    call dit_f1
    beqz a0, 2f
    sb a0, 0(s1)
    addi s0, s0, 1
    j 1b
2:
    /* Run pure-Dit boot check (profile 0 = IoT/RISC-V) */
    li a0, 0
    call dit_f0
3:
    wfi
    j 3b
