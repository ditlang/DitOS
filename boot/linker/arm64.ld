/* DitOS / boot/linker/arm64.ld — Minimal AArch64 linker script (QEMU virt @ 0x40080000) */
ENTRY(_start)

SECTIONS
{
    . = 0x40080000;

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
