/* xbeam Bare-Metal ARM64 Unikernel Linker Script (QEMU virt @ 0x40200000) */
ENTRY(_start)

SECTIONS
{
    /* QEMU virt loads DTB at 0x40000000 (up to 1MB); kernel loads at 0x40200000 */
    . = 0x40200000;
    __kernel_start = .;

    .text : ALIGN(4096) {
        KEEP(*(.text.boot))
        *(.text .text.*)
    }

    .rodata : ALIGN(4096) {
        *(.rodata .rodata.*)
    }

    .data : ALIGN(4096) {
        *(.data .data.*)
    }

    .bss (NOLOAD) : ALIGN(4096) {
        __bss_start = .;
        *(.bss.boot_pt)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    }

    /* 128 KB boot stack for CPU 0 */
    . = ALIGN(16);
    __boot_stack_bottom = .;
    . += 0x20000;
    __boot_stack_top = .;

    . = ALIGN(4096);
    __kernel_end = .;

    /DISCARD/ : {
        *(.comment)
        *(.eh_frame*)
        *(.note.GNU-stack)
    }
}
