/* DitOS / boot/arm64/mvp_start.S
 * Bare-metal AArch64 MVP boot stub calling pure-Dit kernel/ditos_mvp.dt.
 * Zero Linux, zero libc, zero external OS.
 * QEMU virt PL011 UART0 DR register: 0x09000000
 */
.section .text.boot
.global _start

_start:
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
    /* Init pure-Dit MVP kernel (profile 1 = Mobile/ARM64) */
    mov w0, #1
    bl dit_f0

    /* Simulate initial timer IRQ & persistent storage sync checksum */
    mov w0, #1
    bl dit_f6
    bl dit_f7

    /* Emit boot banner over PL011 UART */
    adr x19, msg_banner
    ldr x20, =0x09000000
3:
    ldrb w0, [x19], #1
    cbz w0, 4f
    strb w0, [x20]
    b 3b
4:
    wfe
    b 4b

.section .rodata
msg_banner: .asciz "DitOS v0.3.0-mvp (bare-metal ARM64, zero Linux, zero OS)\r\n"
