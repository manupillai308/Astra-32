.section .text
.globl _start
_start:
    lui     x30, 0x10000

    # Enable MTIP as a wake source, but leave global MIE clear. WFI must wake
    # without entering a trap handler and continue at the following instruction.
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

    wfi

    # MTIP must still be pending because no interrupt trap was taken.
    csrr    x2, mip
    andi    x2, x2, 0x80
    beq     x2, x0, fail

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
