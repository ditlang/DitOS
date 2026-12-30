/* DitOS / boot/arm64/start.S
 * Minimal AArch64 freestanding boot stub (QEMU virt / ARM64 SBC / Mobile bring-up).
 * Calls pure-Dit freestanding entrypoint dit_f0(profile) and parks the core.
 */
.section .text.boot
.global _start

_start:
    /* Set up stack pointer from linker symbol */
    ldr x0, =_stack_top
    mov sp, x0

    /* Clear .bss */
    ldr x1, =_bss_start
    ldr x2, =_bss_end
1:
    cmp x1, x2
    b.ge 2f
    str xzr, [x1], #8
    b 1b
2:
    /* Call DitOS boot kernel: profile 1 (Mobile/ARM64 default) */
    mov w0, #1
    bl dit_f0

    /* Park core (result remains in w0 for debugger/QEMU inspection) */
3:
    wfe
    b 3b
