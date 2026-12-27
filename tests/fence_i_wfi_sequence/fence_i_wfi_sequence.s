.section .text
.globl _start
_start:
    lui     x30, 0x10000

    lui     x1, %hi(trap_handler)
    addi    x1, x1, %lo(trap_handler)
    csrw    mtvec, x1

    addi    x27, x0, 0x5a
    addi    x28, x0, 0

    # Enable machine timer interrupts locally and globally.
    addi    x1, x0, 0x80
    csrs    mie, x1
    addi    x1, x0, 0x8
    csrs    mstatus, x1

    # Schedule MTIP far enough ahead that both retirement barriers are reached.
    lui     x10, 0x0200c
    lw      x11, -8(x10)
    lw      x12, -4(x10)
    lui     x16, 0x4
    add     x13, x11, x16
    sltu    x14, x13, x11
    add     x14, x12, x14

    lui     x10, 0x02004
    addi    x15, x0, -1
    sw      x15, 0(x10)
    sw      x14, 4(x10)
    sw      x13, 0(x10)

    # FENCE.I must retire and restart fetch at WFI. WFI must then establish a
    # second barrier and sleep until MTIP becomes pending.
    fence.i
wfi_instruction:
    wfi
after_wfi:
    addi    x1, x0, 1
    bne     x28, x1, fail
    addi    x2, x0, 0x5a
    bne     x27, x2, fail

    sw      x1, 0(x30)
    jal     x0, hang

trap_handler:
    csrr    x2, mcause
    lui     x3, 0x80000
    addi    x3, x3, 7
    bne     x2, x3, fail

    # WFI completes before the interrupt is taken.
    csrr    x2, mepc
    lui     x3, %hi(after_wfi)
    addi    x3, x3, %lo(after_wfi)
    bne     x2, x3, fail

    # State established before FENCE.I must survive both barriers.
    addi    x2, x0, 0x5a
    bne     x27, x2, fail

    lui     x10, 0x02004
    addi    x15, x0, -1
    sw      x15, 0(x10)
    sw      x15, 4(x10)
    addi    x28, x0, 1
    mret

fail:
    addi    x1, x0, 2
    sw      x1, 0(x30)

hang:
    jal     x0, hang
