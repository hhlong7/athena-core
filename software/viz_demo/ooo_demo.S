# A short program for the pipeline animation (tools/pipeline_viz.py). Each
# block shows one out-of-order behavior:
#   1. a divide (about 35 cycles) and a load that misses the D-cache: the
#      instructions that do not depend on them execute first and wait in the
#      reorder buffer, and everything still commits in program order
#   2. dependency chains: a result broadcast on a common data bus wakes the
#      instructions waiting for it, in the integer and the floating-point units
#   3. a loop whose backward branch is predicted taken; the exit mispredicts,
#      so the instructions fetched past it are squashed and fetch restarts
# It ends by writing 77 to the seven-segment register, which stops the
# simulation (tb_core +PASS_SSEG=77).

    .section .text.startup
    .globl _start
_start:
    li      t0, 0x2000
    csrs    mstatus, t0         # mstatus.FS: turn the FPU on
    la      a0, values
    li      s1, 4               # loop count
    li      t2, 7
    li      t3, 1000

    # 1. Long-latency work and what runs past it
    div     s2, t3, t2          # 142, about 35 cycles
    addi    s3, s2, 1           # waits for the divide
    lw      t0, 0(a0)           # first data access: D-cache miss
    add     t1, t0, t2          # waits for the load
    mul     t4, t2, t2          # independent: runs while the divide runs
    xor     t5, t2, t3          # independent
    addi    t6, t4, 5           # 2. woken by the multiply's result
    slli    s4, t6, 2           #    ...and this one by addi's
    add     s5, s4, t5
    flw     ft0, 12(a0)         # same cache line as the first lw
    flw     ft1, 16(a0)
    fmul.s  ft2, ft0, ft1       # the FP multiplier...
    fadd.s  ft3, ft2, ft0       # ...wakes the FP adder

    # 3. A loop; the exit mispredicts
loop:
    lw      a1, 4(a0)           # D-cache hit after the first refill
    add     a2, a2, a1
    addi    s1, s1, -1
    bnez    s1, loop

    add     a3, s3, t1          # needs the divide and the load
    add     a3, a3, s5
    add     a3, a3, a2
    sw      a3, 8(a0)
    fsw     ft3, 20(a0)

    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b

    .data
    .balign 4
values:
    .word   5, 9, 0
    .float  1.5, 2.5            # 12(a0), 16(a0)
    .word   0                   # 20(a0): ft3
