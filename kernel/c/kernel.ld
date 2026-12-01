OUTPUT_FORMAT(elf64-x86-64)
ENTRY(kernel_c_probe)

SECTIONS
{
    /* pm.asm embeds this binary at the start of the high image. */
    . = 0x100000;
    .kernel_c : { *(.text .text.*) *(.rodata .rodata.*) }
    /DISCARD/ : { *(.comment .note.GNU-stack .eh_frame) }
    .writable : { *(.data .data.* .bss .bss.* .sdata .sdata.* .sbss .sbss.* COMMON) }
    .runtime : { *(.got .got.* .plt .plt.* .init_array .init_array.* .fini_array .fini_array.* .tdata .tdata.* .tbss .tbss.*) }

    ASSERT(kernel_c_probe == 0x100000, "C probe must start the high image")
    ASSERT(SIZEOF(.writable) == 0, "C bootstrap does not allocate writable storage")
    ASSERT(SIZEOF(.runtime) == 0, "C bootstrap does not provide runtime initialization")
}
