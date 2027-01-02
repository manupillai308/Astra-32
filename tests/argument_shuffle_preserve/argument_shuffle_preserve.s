.section .text
.globl _start
_start:
    lui     x30, 0x10000

    # Distinct domain-pointer, virtual-IRQ, and hardware-IRQ values.
    lui     x10, 0x81234
    addi    x10, x10, 0x560
    addi    x11, x0, 5
    addi    x12, x0, 1

    # Exact argument shuffle from irq_domain_associate_locked:
    # s1=a0; a0=a1; s4=a1; s2=a2.
    addi    x9,  x10, 0
    addi    x10, x11, 0
    addi    x20, x11, 0
    addi    x18, x12, 0
    jal     x1, helper

    # x31 identifies which value was corrupted.
    addi    x31, x0, 1
    lui     x5, 0x81234
    addi    x5, x5, 0x560
    bne     x9, x5, fail

    addi    x31, x0, 2
    addi    x5, x0, 1
    bne     x18, x5, fail

    addi    x31, x0, 3
    addi    x5, x0, 5
    bne     x20, x5, fail

    addi    x31, x0, 4
    bne     x10, x0, fail

    addi    x31, x0, 5
    bne     x6, x5, fail
    jal     x0, pass

helper:
    # Verify the shuffled argument, then overwrite caller-saved registers.
    addi    x6, x10, 0
    addi    x11, x0, 64
    addi    x12, x0, 92
    addi    x10, x0, 0
    jalr    x0, 0(x1)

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
