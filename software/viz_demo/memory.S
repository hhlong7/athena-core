# Loads and stores (tools/pipeline_viz.py, "Memory").
#   1. two loads to different 32-byte lines: both miss the D-cache
#   2. a store, then a load from the same address: the load gets the value
#      the store has not yet written to memory
#   3. loads to the lines refilled in 1: D-cache hits
# Ends by writing 77 to the seven-segment register (tb_core +PASS_SSEG=77).

    .section .text.startup
    .globl _start
_start:
    la      a0, buf
    li      t2, 42

    # 1. Two misses
    lw      t0, 0(a0)
    lw      t1, 32(a0)
    add     t3, t0, t1          # waits for both

    # 2. Store, then load the same word
    sw      t2, 8(a0)
    lw      t4, 8(a0)
    addi    t4, t4, 1

    # 3. Hits
    lw      t5, 4(a0)
    lw      t6, 36(a0)
    add     t5, t5, t6
    add     t3, t3, t4

    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b

    .data
    .balign 32
buf:
    .word   1, 2, 3, 4, 5, 6, 7, 8
    .word   9, 10, 11, 12, 13, 14, 15, 16
