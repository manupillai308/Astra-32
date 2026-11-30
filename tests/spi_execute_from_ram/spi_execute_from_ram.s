.section .text
.globl _start
_start:
    lui  x8, 0x10001
    lui  x9, 0x80000
    addi x18, x9, 0
    addi x19, x0, 8            # addi x10,x0,42; jalr x0,0(x1)
    addi x5, x0, 2
    sw   x5, 0x18(x8)          # Hold CS0 throughout the copy
    addi x5, x0, 255
copy:
    sw   x5, 0x48(x8)          # Dummy byte clocks one response byte
poll:
    lw   x6, 0x4c(x8)
    blt  x6, x0, poll
    sb   x6, 0(x18)
    addi x18, x18, 1
    addi x19, x19, -1
    bne  x19, x0, copy
    sw   x0, 0x18(x8)
    fence.i
    addi x10, x0, -1
    jalr x1, 0(x9)
    addi x5, x0, 42
    addi x31, x0, 1
    bne  x10, x5, fail
    addi x5, x0, 1
    jal  x0, done
fail:
    addi x5, x0, 2
done:
    lui  x6, 0x10000
    sw   x5, 0(x6)
hang:
    jal  x0, hang
