.section .text
.globl _start
_start:
    lui     x30, 0x10000

    lui     x1, %hi(machine_handler)
    addi    x1, x1, %lo(machine_handler)
    csrw    mtvec, x1

    lui     x1, %hi(supervisor_entry)
    addi    x1, x1, %lo(supervisor_entry)
    csrw    mepc, x1

    # Enter S-mode with mstatus.TW set. Astra-32 traps WFI immediately.
    lui     x1, 0x201
    addi    x1, x1, -2048       # TW | MPP=S
    csrw    mstatus, x1
    mret

supervisor_entry:
wfi_instruction:
    wfi
    jal     x0, fail

machine_handler:
    csrr    x2, mcause
    addi    x3, x0, 2
    bne     x2, x3, fail

    csrr    x2, mepc
    lui     x3, %hi(wfi_instruction)
    addi    x3, x3, %lo(wfi_instruction)
    bne     x2, x3, fail

    csrr    x2, mtval
    lui     x3, 0x10500
    addi    x3, x3, 0x73
    bne     x2, x3, fail

    addi    x1, x0, 1
    sw      x1, 0(x30)
    jal     x0, hang

fail:
    addi    x1, x0, 2
    sw      x1, 0(x30)

hang:
    jal     x0, hang
