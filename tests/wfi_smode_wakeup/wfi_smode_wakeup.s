.section .text
.globl _start
_start:
    lui     x30, 0x10000

    lui     x1, %hi(machine_handler)
    addi    x1, x1, %lo(machine_handler)
    csrw    mtvec, x1

    # Enable MTIP. Machine interrupts remain globally enabled while executing
    # below M-mode, regardless of mstatus.MIE.
    addi    x1, x0, 0x80
    csrs    mie, x1

    lui     x10, 0x0200c
    lw      x11, -8(x10)
    lw      x12, -4(x10)
    addi    x13, x11, 256
    sltu    x14, x13, x11
    add     x14, x12, x14

    lui     x10, 0x02004
    addi    x15, x0, -1
    sw      x15, 0(x10)
    sw      x14, 4(x10)
    sw      x13, 0(x10)

    lui     x1, %hi(supervisor_entry)
    addi    x1, x1, %lo(supervisor_entry)
    csrw    mepc, x1
    lui     x1, 0x1
    addi    x1, x1, -2048      # MPP=S, TW=0
    csrw    mstatus, x1
    mret

supervisor_entry:
    wfi
after_wfi:
    jal     x0, fail

machine_handler:
    csrr    x2, mcause
    lui     x3, 0x80000
    addi    x3, x3, 7
    bne     x2, x3, fail

    csrr    x2, mepc
    lui     x3, %hi(after_wfi)
    addi    x3, x3, %lo(after_wfi)
    bne     x2, x3, fail

    lui     x10, 0x02004
    addi    x15, x0, -1
    sw      x15, 0(x10)
    sw      x15, 4(x10)

    addi    x1, x0, 1
    sw      x1, 0(x30)
    jal     x0, hang

fail:
    addi    x1, x0, 2
    sw      x1, 0(x30)

hang:
    jal     x0, hang
