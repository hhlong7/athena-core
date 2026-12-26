# Slow devices (run with +IO_WAIT=n). The testbench has eight device words at
# DEV that answer after a random wait.
#
# Each pass takes a branch that is hard to predict and resolves a few cycles late
# (after two multiplies), so device loads often start on the wrong path and are
# squashed while the device is still busy ("TB IO squashed_read_hold_cycles"). The right path then stores to the device and to
# memory at once: those stores must not disturb the read in progress, and every
# load must see the stores before it.
.eqv SSEG 0x11000040
.eqv DEV  0x11000200

.text
.globl main

main:
    li s0, SSEG
    li s2, DEV
    li s7, 0x4000                 # memory word
    li s3, 0x1D872B41             # pseudo-random state
    li s5, 3
    li s8, 1664525
    li s4, 80                     # passes
    li t0, 1000
    sw t0, 0(s2)
    li t0, 234
    sw t0, 4(s2)
    sw x0, 16(s2)
    li s9, 0                      # expected atomic word
    li s6, 0                      # sum of device loads
    li s10, 0                     # how many passes loaded

loop:
    mul s3, s3, s8
    addi s3, s3, 1013
    mul t1, s3, s5
    srli t1, t1, 13
    andi t1, t1, 1
    beq t1, x0, store_path

    lw t2, 0(s2)
    lw t3, 4(s2)
    add s6, s6, t2
    add s6, s6, t3
    addi s10, s10, 1
    j join

store_path:
    sw s3, 8(s2)
    sw s3, 0(s7)
    sw s4, 4(s7)
    lw t2, 8(s2)
    bne t2, s3, fail_801
    lw t3, 0(s7)
    bne t3, s3, fail_802
    lw t3, 4(s7)
    bne t3, s4, fail_802

join:
    sw s4, 12(s2)
    lw t2, 12(s2)
    bne t2, s4, fail_803
    addi t5, s2, 16
    amoadd.w t4, s4, (t5)         # a read and a write, each waits
    bne t4, s9, fail_804
    add s9, s9, s4
    lw t4, 16(s2)
    bne t4, s9, fail_804
    addi s4, s4, -1
    bne s4, x0, loop

    li t0, 1234
    mul t0, t0, s10
    bne s6, t0, fail_805
    fence                         # waits for the last device store
    lw t0, 0(s2)
    li t1, 1000
    bne t0, t1, fail_805

pass:
    li t0, 127
    sw t0, 0(s0)
pass_loop:
    j pass_loop

fail_801:
    li t0, 801                    # device load missed the store before it
    j report
fail_802:
    li t0, 802                    # memory word wrong
    j report
fail_803:
    li t0, 803                    # device store then load
    j report
fail_804:
    li t0, 804                    # device atomic
    j report
fail_805:
    li t0, 805                    # device read data
report:
    sw t0, 0(s0)
    li t0, -1
    sw t0, 0(s0)
fail_loop:
    j fail_loop
