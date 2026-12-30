/* DitOS / boot/x86_64/start.S
 * Minimal x86_64 freestanding boot stub (Desktop / Mini PC bring-up).
 * Calls pure-Dit freestanding entrypoint dit_f0(profile) and halts the CPU.
 */
.section .text.boot
.global _start

_start:
    cli
    /* Set up 16-byte aligned stack pointer from linker symbol */
    lea _stack_top(%rip), %rsp
    and $-16, %rsp

    /* Call DitOS boot kernel: profile 3 (Desktop default) */
    movl $3, %edi
    call dit_f0

    /* Halt CPU (result remains in %eax for debugger/QEMU inspection) */
1:
    hlt
    jmp 1b
