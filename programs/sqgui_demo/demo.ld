OUTPUT_FORMAT(elf32-i386)
ENTRY(_start)
PHDRS { image PT_LOAD FLAGS(7); }
SECTIONS
{
    . = 0x30000;
    .text : { *(.text .text.*) } :image
    .rodata : { *(.rodata .rodata.*) } :image
    .data : { *(.data .data.*) } :image
    .bss : { *(.bss .bss.* COMMON) } :image
    ASSERT(. <= 0x40000, "sqgui demo exceeds the native program area")
    /DISCARD/ : { *(.comment .note.* .eh_frame*) }
}
