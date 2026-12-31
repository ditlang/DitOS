/* DitOS / boot/linker/i386.ld — Minimal 32-bit x86 (i386/i686) Multiboot1 linker script @ 1 MiB */
ENTRY(_start)

SECTIONS
{
    . = 0x00100000;

    .multiboot : ALIGN(4) {
        *(.multiboot)
    }

    .text : ALIGN(16) {
        *(.text.boot)
        *(.text*)
    }

    .rodata : ALIGN(16) {
        *(.rodata*)
    }

    .data : ALIGN(16) {
        *(.data*)
    }

    .bss : ALIGN(16) {
        _bss_start = .;
        *(.bss*)
        *(COMMON)
        _bss_end = .;
    }

    . = ALIGN(16);
    . += 0x10000; /* 64 KiB boot stack */
    _stack_top = .;
}
