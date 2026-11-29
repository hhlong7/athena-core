# A full reorder buffer (tools/pipeline_viz.py, "Reorder buffer full").
# A divide takes about 35 cycles. The 20 instructions after it do not need
# its result, so they execute right away, but they cannot commit before the
# divide (commit is in program order). The 16-entry reorder buffer fills and
# decode stops; when the divide finishes, the finished entries commit two
# per cycle.
# Ends by writing 77 to the seven-segment register (tb_core +PASS_SSEG=77).

    .section .text.startup
    .globl _start
_start:
    li      t2, 7
    li      t3, 1000
    div     s2, t3, t2
    addi    a1, t2, 1
    addi    a2, t2, 2
    addi    a3, t2, 3
    addi    a4, t2, 4
    addi    a5, t2, 5
    addi    s3, t2, 6
    addi    s4, t2, 7
    addi    s5, t2, 8
    addi    s6, t2, 9
    addi    s7, t2, 10
    addi    s8, t2, 11
    addi    s9, t2, 12
    addi    s10, t2, 13
    addi    s11, t2, 14
    addi    t4, t2, 15
    addi    t5, t2, 16
    addi    t6, t2, 17
    addi    a6, t2, 18
    addi    a7, t2, 19
    addi    s0, s2, 1           # needs the divide

    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b
