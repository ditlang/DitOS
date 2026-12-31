/* DitOS / boot/linker/riscv64.ld — Minimal RV64GC QEMU virt linker script @ 0x80200000 */
ENTRY(_start)

SECTIONS
{
    . = 0x80000000;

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
