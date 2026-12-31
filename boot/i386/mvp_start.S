/* DitOS / boot/i386/mvp_start.S
 * Bare-metal 32-bit x86 (i386/i686) Multiboot1 boot stub calling pure-Dit kernel/ditos_mvp.dt.
 * Zero Linux, zero libc, zero external OS.
 * Outputs boot banner to BOTH COM1 serial (0x3F8) and VGA text buffer (0xB8000).
 */
.section .multiboot
.align 4
    .long 0x1BADB002              /* Multiboot1 magic */
    .long 0x00000003              /* flags: align modules + memory info */
    .long -(0x1BADB002 + 0x00000003)

.section .text.boot
.global _start

_start:
    cli
    movl $_stack_top, %esp
    andl $-16, %esp

    /* Clear .bss */
    movl $_bss_start, %edi
    movl $_bss_end, %ecx
    subl %edi, %ecx
    xorl %eax, %eax
    rep stosb

    /* Init pure-Dit MVP kernel (profile 3 = Desktop/PC) */
    pushl $3
    call dit_f0
    addl $4, %esp

    /* Initial timer IRQ & persistent storage sync checksum */
    pushl $1
    call dit_f6
    addl $4, %esp
    call dit_f7

    /* Emit boot banner over COM1 serial (0x3F8) */
    movl $msg_banner, %esi
    movw $0x3F8, %dx
1:
    lodsb
    testb %al, %al
    jz 2f
    outb %al, %dx
    jmp 1b
2:
    /* Also emit banner to VGA text buffer (0xB8000, green on black) */
    movl $msg_banner, %esi
    movl $0xB8000, %edi
3:
    lodsb
    testb %al, %al
    jz 4f
    cmpb $13, %al
    je 3b
    cmpb $10, %al
    je 4f
    movb $0x0A, %ah
    movw %ax, (%edi)
    addl $2, %edi
    jmp 3b
4:
    hlt
    jmp 4b

.section .rodata
msg_banner: .asciz "DitOS v0.2.0-alpha (bare-metal i386/i686 Multiboot1, COM1+VGA, zero Linux)\r\n"
