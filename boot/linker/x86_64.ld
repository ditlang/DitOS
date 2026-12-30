/* DitOS / boot/linker/x86_64.ld — Minimal x86_64 linker script (Desktop / Mini PC @ 1 MiB) */
ENTRY(_start)

SECTIONS
{
    . = 0x00100000;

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
