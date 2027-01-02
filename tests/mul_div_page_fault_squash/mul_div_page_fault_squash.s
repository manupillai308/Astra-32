.section .text
.globl _start
_start:
    lui     x30, 0x10000
    lui     x20, 0x80000

    # MPRV translates data as S-mode; instruction fetch stays in M-mode.
    # Only VPN1=0x100 is accessed, and its root PTE is explicitly invalid.
    sw      x0, 0x400(x20)
    lui     x1, %hi(machine_handler)
    addi    x1, x1, %lo(machine_handler)
    csrw    mtvec, x1
    csrw    medeleg, x0
    csrw    mie, x0
    lui     x1, 0x80080
    csrw    satp, x1

    addi    x8, x0, 1000
    addi    x9, x0, 7
    addi    x12, x0, 13
    addi    x13, x0, 17
    addi    x14, x0, 0x66
    addi    x15, x0, 0x55
    addi    x16, x0, 0
    addi    x17, x0, 0
    lui     x10, 0x40000
    lui     x1, 0x21
    addi    x1, x1, -2048       # MPRV=1, MPP=S
    csrw    mstatus, x1

faulting_load:
    lw      x14, 0(x10)
    # This may start while the older load is awaiting its page-fault response.
    divu    x15, x8, x9
    jal     x0, fail

machine_handler:
    # No setup instructions: expose a late response to a new operation ASAP.
    mul     x16, x12, x13
    divu    x17, x8, x9
    csrw    mstatus, x0

    addi    x31, x0, 1
    addi    x5, x0, 221        # 13 * 17, distinct from abandoned divide's 142
    bne     x16, x5, fail

    addi    x31, x0, 2
    addi    x5, x0, 142        # 1000 / 7
    bne     x17, x5, fail

    addi    x31, x0, 3
    addi    x5, x0, 0x55
    bne     x15, x5, fail
    addi    x5, x0, 0x66
    bne     x14, x5, fail

    addi    x31, x0, 4
    csrr    x6, mcause
    addi    x5, x0, 13
    bne     x6, x5, fail

    addi    x31, x0, 5
    csrr    x6, mtval
    bne     x6, x10, fail

    addi    x31, x0, 6
    csrr    x6, mepc
    lui     x5, %hi(faulting_load)
    addi    x5, x5, %lo(faulting_load)
    bne     x6, x5, fail

pass:
    addi    x31, x0, 0
    addi    x5, x0, 1
    sw      x5, 0(x30)
    jal     x0, hang

fail:
    addi    x5, x0, 2
    sw      x5, 0(x30)

hang:
    jal     x0, hang
