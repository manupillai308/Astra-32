.section .text
.globl _start

_start:
    # Copy this complete ROM image into DDR. The image is linked at zero, but
    # all control flow after ram_start is PC-relative and remains valid after
    # relocation to 0x8000_0000.
    addi    x17, x0, 0         # ROM source address
    lui     x18, 0x80000       # DDR destination address
    lui     x19, %hi(_image_end)
    addi    x19, x19, %lo(_image_end)

copy_to_ddr:
    beq     x17, x19, copy_complete
    lw      x1, 0(x17)
    sw      x1, 0(x18)
    addi    x17, x17, 4
    addi    x18, x18, 4
    jal     x0, copy_to_ddr

copy_complete:
    fence.i

    # Continue at the relocated ram_start address.
    lui     x18, 0x80000
    lui     x19, %hi(ram_start)
    addi    x19, x19, %lo(ram_start)
    add     x18, x18, x19
    jalr    x0, 0(x18)

ram_start:
    # Install the relocated direct-mode machine trap handler.
    lui     x1, 0x80000
    lui     x2, %hi(trap_handler)
    addi    x2, x2, %lo(trap_handler)
    add     x1, x1, x2
    csrw    mtvec, x1

    # PLIC source 1 is UART RX. Give it priority 1, enable it for the
    # machine context, and leave the machine threshold at zero.
    lui     x10, 0x0c000
    addi    x1, x0, 1
    sw      x1, 4(x10)

    lui     x10, 0x0c002
    addi    x1, x0, 2
    sw      x1, 0(x10)

    lui     x10, 0x0c200
    sw      x0, 0(x10)

    # Initialize MMIO LEDs. mmio_led[1] is the timer indicator and maps to
    # physical board LED2.
    lui     x20, 0x10000       # LED/UART MMIO base: 0x1000_0000.
    addi    x21, x0, 0
    sw      x21, 0(x20)

    # Send a startup message using polling before interrupts are enabled.
    addi    x6, x0, 0x72       # r
    jal     x7, uart_putc
    addi    x6, x0, 0x65       # e
    jal     x7, uart_putc
    addi    x6, x0, 0x61       # a
    jal     x7, uart_putc
    addi    x6, x0, 0x64       # d
    jal     x7, uart_putc
    addi    x6, x0, 0x79       # y
    jal     x7, uart_putc
    addi    x6, x0, 0x0d       # carriage return
    jal     x7, uart_putc
    addi    x6, x0, 0x0a       # newline
    jal     x7, uart_putc

    # Enable UART RX interrupts at the UART.
    addi    x1, x0, 1
    sw      x1, 0x1c(x20)      # UART_CONTROL

    # Schedule the first timer interrupt.
    jal     x5, schedule_timer

    # Enable machine timer and machine external interrupts.
    lui     x1, 0x1
    addi    x1, x1, -1920      # mie[11] | mie[7] = 0x880
    csrs    mie, x1

    # Enable machine interrupts globally.
    addi    x1, x0, 8
    csrs    mstatus, x1

idle:
    jal     x0, idle


trap_handler:
    csrr    x2, mcause
    lui     x3, 0x80000

    addi    x4, x3, 7
    beq     x2, x4, timer_interrupt

    addi    x4, x3, 11
    beq     x2, x4, uart_interrupt

unexpected_trap:
    jal     x0, unexpected_trap


timer_interrupt:
    jal     x5, schedule_timer
    xori    x21, x21, 2        # Toggle mmio_led[1].
    sw      x21, 0(x20)
    mret


uart_interrupt:
    # Claim the UART RX interrupt from the machine PLIC context.
    lui     x10, 0x0c200
    lw      x11, 4(x10)

    # Read one received byte. Reading RXDATA removes it from the RX FIFO.
    lw      x12, 0x14(x20)

    addi    x6, x0, 0x0d       # carriage return
    jal     x7, uart_putc
    addi    x6, x0, 0x0a       # newline
    jal     x7, uart_putc
    addi    x6, x0, 0x3e       # '>' prompt
    jal     x7, uart_putc
    addi    x6, x12, 0         # Echo the received byte.
    jal     x7, uart_putc
    addi    x6, x0, 0x0d       # carriage return
    jal     x7, uart_putc
    addi    x6, x0, 0x0a       # newline
    jal     x7, uart_putc

    # Complete the PLIC claim. If more bytes are queued, the UART level
    # interrupt remains asserted and source 1 will be presented again.
    sw      x11, 4(x10)
    mret


# Send the byte in x6 after the UART transmitter becomes available.
uart_putc:
    lw      x8, 0x18(x20)      # UART_STATUS
    andi    x8, x8, 1          # bit 0: TX ready
    beq     x8, x0, uart_putc
    sw      x6, 0x10(x20)      # UART_TXDATA
    jalr    x0, 0(x7)


# Schedule mtimecmp 50,000,000 ticks ahead, approximately 500 ms at 100 MHz.
schedule_timer:
    # Coherently read the 64-bit mtime value on RV32.
    lui     x10, 0x0200c
read_mtime:
    lw      x12, -4(x10)       # mtime high before low
    lw      x11, -8(x10)       # mtime low
    lw      x13, -4(x10)       # mtime high after low
    bne     x12, x13, read_mtime

    lui     x14, 0x02faf
    addi    x14, x14, 0x80     # 50,000,000 = 0x02faf080
    add     x15, x11, x14
    sltu    x16, x15, x11
    add     x16, x13, x16

    # Update mtimecmp using the RV32-safe low=-1, high, low sequence.
    lui     x10, 0x02004
    addi    x11, x0, -1
    sw      x11, 0(x10)
    sw      x16, 4(x10)
    sw      x15, 0(x10)

    jalr    x0, 0(x5)

.align 2
_image_end:
