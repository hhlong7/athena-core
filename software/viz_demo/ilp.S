# Instruction-level parallelism (tools/pipeline_viz.py, "Parallel vs chained").
#   1. ten independent instructions: two issue and finish every cycle
#   2. a chain where each add needs the one before: one per cycle at best
#   3. two chains interleaved: back to two per cycle, because the scheduler
#      picks whichever instructions are ready, not the next in program order
# Ends by writing 77 to the seven-segment register (tb_core +PASS_SSEG=77).

    .section .text.startup
    .globl _start
_start:
    # 1. Independent
    addi    t0, zero, 1
    addi    t1, zero, 2
    addi    t2, zero, 3
    addi    t3, zero, 4
    addi    t4, zero, 5
    addi    t5, zero, 6
    addi    t6, zero, 7
    addi    a1, zero, 8
    addi    a2, zero, 9
    addi    a3, zero, 10

    # 2. One chain
    add     s0, t0, t1
    add     s0, s0, t2
    add     s0, s0, t3
    add     s0, s0, t4
    add     s0, s0, t5
    add     s0, s0, t6
    add     s0, s0, a1
    add     s0, s0, a2

    # 3. Two chains, interleaved
    add     s1, t0, t1
    add     s2, t2, t3
    add     s1, s1, t4
    add     s2, s2, t5
    add     s1, s1, t6
    add     s2, s2, a1
    add     s1, s1, a2
    add     s2, s2, a3

    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b
