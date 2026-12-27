.section .text
.globl _start
_start:
    lui     x30, 0x10000

    lui     x1, %hi(trap_handler)
    addi    x1, x1, %lo(trap_handler)
    csrw    mtvec, x1

    addi    x31, x0, 1
    addi    x1, x0, 1

faulting_instruction:
    csrw    pmpcfg0, x1
    jal     x0, fail

trap_handler:
    addi    x31, x0, 2
    csrr    x2, mcause
    addi    x3, x0, 2
    bne     x2, x3, fail

    addi    x31, x0, 3
    csrr    x2, mepc
    lui     x3, %hi(faulting_instruction)
    addi    x3, x3, %lo(faulting_instruction)
    bne     x2, x3, fail

    addi    x31, x0, 0
    addi    x1, x0, 1
    sw      x1, 0(x30)
    jal     x0, hang

fail:
    addi    x1, x0, 2
    sw      x1, 0(x30)

hang:
    jal     x0, hang
