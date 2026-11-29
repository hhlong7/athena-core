# Floating point for the pipeline animation (tools/pipeline_viz.py). The FP
# instructions share the out-of-order machinery with the integer ones but have
# their own stations and units: a 3-stage adder (fadd/fsub), a 3-stage
# multiplier (fmul) and an iterative divider (fdiv, one quotient bit a cycle).
#   1. an FP divide, with everything that does not need it running past it
#   2. a dot product: four multiplies go down the multiplier back to back
#      (its 2-entry station fills, so decode waits), then a tree of adds
#   3. integer work mixed in: it uses the integer units, not the FP ones

    .section .text.startup
    .globl _start
_start:
    li      t0, 0x2000
    csrs    mstatus, t0         # mstatus.FS: turn the FPU on
    la      a0, vec
    flw     f1, 0(a0)           # x: first data access, D-cache miss
    flw     f2, 4(a0)
    flw     f3, 8(a0)
    flw     f4, 12(a0)
    flw     f5, 16(a0)          # y
    flw     f6, 20(a0)
    flw     f7, 24(a0)
    flw     f8, 28(a0)

    # 1. A long divide
    fdiv.s  f10, f1, f5         # 1.5 / 0.5, about 30 cycles
    fadd.s  f11, f10, f1        # waits for the divide
    addi    s0, zero, 10        # integer: runs right away on the ALUs
    slli    s1, s0, 2

    # 2. Dot product x . y
    fmul.s  f12, f1, f5
    fmul.s  f13, f2, f6
    fmul.s  f14, f3, f7
    fmul.s  f15, f4, f8
    fadd.s  f16, f12, f13       # two independent adds...
    fadd.s  f17, f14, f15
    fadd.s  f18, f16, f17       # ...then one that needs both

    # 3. Combine and store
    fsub.s  f19, f18, f11       # needs the dot product and the divide
    fsw     f19, 32(a0)
    add     s2, s1, s0

    li      t0, 0x11000040      # seven-segment register
    li      t1, 77
    sw      t1, 0(t0)
1:  j       1b

    .data
    .balign 32
vec:
    .float  1.5, 2.0, -0.75, 4.0    # x
    .float  0.5, 3.0, 8.0, 0.25     # y
    .word   0
