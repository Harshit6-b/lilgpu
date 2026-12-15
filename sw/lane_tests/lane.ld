ENTRY(_start)
SECTIONS {
  . = 0;
  .text : { *(.text.startup*) *(.text*) *(.rodata*) }
  . = ALIGN(4);
  .data : { *(.data*) }
  .bss : { *(.bss*) *(COMMON) }
  ASSERT(. < 0x3000, "program overlaps result area")
}
