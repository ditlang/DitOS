/* DitOS / boot/arm64/uart_demo.S
 * QEMU aarch64 virt PL011 UART boot stub calling pure-Dit boot/uart_demo.dt.
 * PL011 UART0 DR register on QEMU virt: 0x09000000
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
    /* Emit "DitOS booted\r\n" from pure-Dit dit_f1(idx) */
    mov w19, #0
    ldr x20, =0x09000000
3:
    mov w0, w19
    bl dit_f1
    cbz w0, 4f
    strb w0, [x20]
    add w19, w19, #1
    b 3b
4:
    /* Run pure-Dit boot check (profile 1 = Mobile/ARM64) */
    mov w0, #1
    bl dit_f0
5:
    wfe
    b 5b
