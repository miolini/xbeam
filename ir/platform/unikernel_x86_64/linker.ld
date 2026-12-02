/* xbeam Bare-Metal x86_64 Unikernel Linker Script (QEMU q35 PVH @ 0x00100000) */
ENTRY(_start32)

SECTIONS
{
    . = 0x00100000;
    __kernel_start = .;

    .note.Xen : ALIGN(4) {
        KEEP(*(.note.Xen))
    }

    .text : ALIGN(4096) {
        KEEP(*(.text.boot))
        *(.text .text.*)
    }

    .rodata : ALIGN(4096) {
        *(.rodata .rodata.*)
    }

    .data : ALIGN(4096) {
        *(.data .data.*)
        *(.got .got.*)
    }

    .bss (NOLOAD) : ALIGN(4096) {
        __bss_start = .;
        *(.bss.boot_pt)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    }

    /* 128 KB boot stack for BSP (CPU 0) */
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
