.section .text
.globl _start
_start:
    lui  x8, 0x10001
    lui  x9, 0x10000           # Test result LED
    addi x5, x0, 2
    sw   x5, 0x18(x8)          # Hold CS0 across both frames
    addi x5, x0, 255
    sw   x5, 0x48(x8)
    sw   x5, 0x48(x8)
    addi x31, x0, 1
    jal  x1, read_byte
    addi x5, x0, 0xa5
    bne  x10, x5, fail
    addi x31, x0, 2
    jal  x1, read_byte
    addi x5, x0, 0x3c
    bne  x10, x5, fail
    addi x5, x0, 1
    jal  x0, done
read_byte:
    lw   x10, 0x4c(x8)
    blt  x10, x0, read_byte    # RXDATA[31] means empty
    jalr x0, 0(x1)
fail:
    addi x5, x0, 2
done:
    sw   x0, 0x18(x8)
    sw   x5, 0(x9)
hang:
    jal  x0, hang
