/* DitOS / boot/x86_64/mvp_start.S
 * Bare-metal x86_64 MVP boot stub calling pure-Dit kernel/ditos_mvp.dt.
 * Zero Linux, zero libc, zero external OS.
 * Outputs boot banner to COM1 serial port (I/O port 0x3F8).
 */
.section .text.boot
.global _start

_start:
    cli
    lea _stack_top(%rip), %rsp
    and $-16, %rsp

    /* Clear .bss */
    lea _bss_start(%rip), %rdi
    lea _bss_end(%rip), %rcx
    sub %rdi, %rcx
    xor %al, %al
    rep stosb

    /* Init pure-Dit MVP kernel (profile 3 = Desktop/x86_64) */
    movl $3, %edi
    call dit_f0

    /* Initial timer IRQ & persistent storage sync checksum */
    movl $1, %edi
    call dit_f6
    call dit_f7

    /* Emit boot banner over COM1 (0x3F8) */
    lea msg_banner(%rip), %rsi
    mov $0x3F8, %dx
1:
    lodsb
    test %al, %al
    jz 2f
    out %al, %dx
    jmp 1b
2:
    hlt
    jmp 2b

.section .rodata
msg_banner: .asciz "DitOS v0.3.0-mvp (bare-metal x86_64, zero Linux, zero OS)\r\n"
