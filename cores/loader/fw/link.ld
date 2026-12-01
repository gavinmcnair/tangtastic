/* 64 KB of block RAM at 0, filled from the bitstream */
ENTRY(_start)
MEMORY { RAM (rwx) : ORIGIN = 0, LENGTH = 64K }
SECTIONS {
    .text   : { *(.text.start) *(.text*) } > RAM
    .rodata : ALIGN(4) { *(.rodata*) *(.srodata*) } > RAM
    .data   : ALIGN(4) { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : ALIGN(4) {
        __bss_start = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > RAM
}
ASSERT(__bss_end <= 60K, "less than 4 KB left for the stack")
