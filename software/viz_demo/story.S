# The program in the captioned video (tools/story_video.py). Twelve
# instructions that show, in one pass:
#   1. a slow divide, and one instruction that needs its result
#   2. a multiply whose result wakes a chain of two more
#   3. independent work that runs past the divide
#   4. a branch that is guessed wrong: two wrong-path instructions are squashed
#   5. results that wait in the reorder buffer and commit in program order
# The CSR read after the last one is serializing, so nothing else enters the
# core while the divide runs. Ends by writing 77 to the seven-segment register.

    .section .text.startup
    .globl _start
_start:
    li      t2, 7
    li      t3, 1000
    j       story
    .balign 32
story:
    div     s2, t3, t2          # 142, about 35 cycles
    addi    s3, s2, 1           # 143, needs the divide
    mul     t4, t2, t2          # 49
    addi    t5, t4, 5           # 54, needs the multiply
    slli    t6, t5, 1           # 108, needs the addi
    xor     s4, t2, t3          # 1007, independent
    add     s5, s4, t2          # 1014
    bnez    t4, right           # taken, but a new forward branch is guessed not taken
    addi    s6, s5, 1           # wrong path
    addi    s7, s5, 2           # wrong path
right:
    add     s8, t6, s5          # 1122
    add     s9, s8, s3          # 1265, needs the divide
    csrr    zero, mscratch      # serializing: holds back the instructions below
    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b
