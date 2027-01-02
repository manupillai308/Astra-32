.section .text
.globl _start
_start:
    lui     x30, 0x10000
    lui     x9, 0x81234
    addi    x9, x9, 0x560
    addi    x18, x0, 5
    addi    x10, x0, 1
    addi    x11, x0, 5
    addi    x24, x0, 0
    addi    x25, x0, 0
    jal     x1, outer

    # A stale inner link can skip the outer remainder and epilogue.
    addi    x31, x0, 3
    addi    x6, x0, 1
    bne     x24, x6, fail
    bne     x25, x6, fail

    addi    x31, x0, 4
    lui     x6, 0x81234
    addi    x6, x6, 0x560
    bne     x9, x6, fail
    addi    x6, x0, 5
    bne     x18, x6, fail
    jal     x0, pass

outer:
    # Keep this test register-only: isolate redirect versus execute stall.
    addi    x5, x1, 0
    addi    x22, x9, 0
    addi    x23, x18, 0
    la      x6, inner_return
    addi    x31, x0, 1
    addi    x9, x11, 0
    addi    x18, x10, 0

    # Match Linux: the younger REMU must not discard JAL's link write.
    jal     x1, inner
inner_return:
    remu    x9, x9, x10

    addi    x31, x0, 2
    addi    x7, x0, 5
    bne     x9, x7, fail
    addi    x9, x22, 0
    addi    x18, x23, 0
    addi    x24, x0, 1
    jalr    x0, 0(x5)

inner:
    # x1 must be inner_return, not the older return to _start.
    bne     x1, x6, fail
    addi    x25, x0, 1
    addi    x10, x0, 64
    jalr    x0, 0(x1)

pass:
    addi    x31, x0, 0
    addi    x6, x0, 1
    sw      x6, 0(x30)
    jal     x0, hang

fail:
    addi    x6, x0, 2
    sw      x6, 0(x30)

hang:
    jal     x0, hang
