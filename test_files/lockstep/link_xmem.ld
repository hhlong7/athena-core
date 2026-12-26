/* Lockstep test layout with the data in external memory (lockstep.py --xmem).
 *
 * Spike maps its debug module and boot ROM over [0x0000, 0x2000), so lockstep
 * programs start at 0x2000. tools/lockstep.py patches a "j 0x2000" trampoline
 * into word 0 of the RTL memory image, and both traces ignore PCs below 0x2000.
 * Code stays inside the core's 64 KB RAM; data is at 0x8000_0000.
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
    . = 0x2000;
    .text : { *(.text.init) *(.text .text.*) }

    __text_end = .;
    . = 0x80000000;
    .data : { *(.data .data.* .rodata .rodata.* .tohost) }
    .bss  : { *(.bss .bss.*) }
    ASSERT(. <= 0x80010000, "lockstep data does not fit in the testbench's 64 KB")
    ASSERT(__text_end <= 0x10000, "lockstep program does not fit in the 64 KB RAM")
}
