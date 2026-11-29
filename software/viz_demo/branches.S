# Branch prediction (tools/pipeline_viz.py, "Branches").
# A loop whose inner branch alternates taken / not taken, plus a function
# call each iteration. The predictor (gshare history, BTB for targets, return
# address stack for ret) guesses at fetch; a wrong guess is found when the
# branch executes, and everything fetched after it is squashed.
# Ends by writing 77 to the seven-segment register (tb_core +PASS_SSEG=77).

    .section .text.startup
    .globl _start
_start:
    li      s1, 6               # iterations
    li      s2, 0
loop:
    andi    t0, s1, 1
    beqz    t0, even            # alternates every iteration
    addi    s2, s2, 3
    j       next
even:
    addi    s2, s2, 1
next:
    jal     ra, twice           # return predicted by the return address stack
    addi    s1, s1, -1
    bnez    s1, loop            # taken 5 times, then falls through

    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b

twice:
    add     s3, s2, s2
    ret
