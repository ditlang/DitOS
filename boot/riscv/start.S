/* DitOS / boot/riscv/start.S
 * Minimal RISC-V (RV32IMC / RV64) freestanding boot stub for IoT / MCU targets.
 * Calls pure-Dit freestanding entrypoint dit_f0(profile) and parks the hart.
 */
.section .text.boot
.global _start

_start:
    /* Set up stack pointer from linker symbol */
    la sp, _stack_top

    /* Call DitOS boot kernel: profile 0 (IoT headless default) */
    li a0, 0
    call dit_f0

    /* Park hart (result remains in a0 for debugger/QEMU inspection) */
1:
    wfi
    j 1b
