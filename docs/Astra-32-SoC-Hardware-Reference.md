# Astra-32 SoC Hardware Reference

**Document status:** Development specification  
**Target implementation:** Astra-32 FPGA SoC  
**Processor architecture:** RV32IMA_Zicsr_Zifencei  
**Default SoC clock:** 100 MHz

This document is the programmer-facing specification for the Astra-32 SoC.
It describes the behavior implemented by the RTL in `src/`. Software should
use this document, rather than internal module interfaces, as the hardware
contract.

The implementation is still under development. Features explicitly marked as
unimplemented or reserved must not be assumed to work.

## 1. Conventions

- All addresses are byte addresses.
- The processor and memories are little-endian.
- Register diagrams use bit 31 as the most significant bit.
- Reserved register bits read as zero unless stated otherwise and should be
  written as zero.
- MMIO software should use aligned 32-bit loads and stores.
- `RO`, `WO`, and `RW` mean read-only, write-only, and read/write.
- The reset value shown for a register is its value after SoC reset is
  released.

## 2. System Overview

Astra-32 contains a single 32-bit RISC-V hart, boot ROM, DDR3 system memory,
Sv32 virtual memory, interrupt controllers, and memory-mapped peripherals.
The FPGA implementation runs the hart and peripheral bus at 100 MHz. The DDR3
controller runs in its own MIG-generated UI clock domain.

The hart has separate instruction and data request channels. Both channels can
access boot ROM and DDR. Shared targets use round-robin arbitration, and only
one transaction per target is outstanding at a time. The design currently has
no instruction cache or data cache.

### 2.1 Implemented architectural features

- RV32I base integer ISA
- RV32M multiplication and division
- RV32A word-sized atomics
- Zicsr CSR instructions
- Zifencei instruction-fetch synchronization
- Machine, supervisor, and user privilege modes
- Precise synchronous exceptions and interrupts
- Sv32 address translation with instruction and data TLBs
- `MRET`, `SRET`, `WFI`, `SFENCE.VMA`, `FENCE`, and `FENCE.I`

### 2.2 Important current limitations

- No caches or branch predictor
- No compressed, floating-point, or vector extensions
- No PMP entries or PMP CSRs
- No debug module
- No DMA master or cache-coherency protocol
- No physical memory access-fault response from the system bus; unmapped data
  reads return zero and unmapped writes have no effect
- SPI flash-control registers exist for layout compatibility but XIP is not
  implemented

## 3. Clock and Reset

| Item | Value |
| --- | --- |
| External FPGA clock | 12 MHz |
| Hart and SoC clock | 100 MHz |
| UART baud rate | 115200 baud |
| DDR MIG system clock | 100 MHz |
| DDR MIG reference clock | 200 MHz |
| Reset PC | `0x0000_0000` |

The FPGA top level holds the SoC in reset until the DDR3 MIG reports successful
calibration and its UI reset is deasserted. Software therefore starts only
after DDR is available. Reset enters machine mode, disables interrupts and
address translation, clears writable CSRs, and begins execution from boot ROM.

## 4. Physical Address Map

| Start | End | Size | Region |
| ---: | ---: | ---: | --- |
| `0x0000_0000` | `0x0000_0fff` | 4 KiB | Boot ROM |
| `0x0200_0000` | `0x0200_ffff` | 64 KiB | CLINT window |
| `0x0c00_0000` | `0x0c3f_ffff` | 4 MiB | PLIC window |
| `0x1000_0000` | `0x1000_0003` | 4 bytes | LED output register; access at aligned base address |
| `0x1000_0010` | `0x1000_001f` | 16 bytes | UART |
| `0x1000_1000` | `0x1000_107f` | 128 bytes | SPI controller |
| `0x8000_0000` | `0x8fff_ffff` | 256 MiB | DDR3 RAM |

Instruction fetches are valid from boot ROM and DDR3 RAM. Data loads can read
both regions. Stores to boot ROM are accepted without modifying ROM contents.
Data accesses outside a decoded region return zero for reads and discard
writes.

### 4.1 Boot ROM

The boot ROM is a 4 KiB, 32-bit-wide synchronous block ROM. Its synthesis
image is `machine_code.mem`, with one little-endian instruction word per line
in hexadecimal. Simulation can override the image with the `+PROGRAM=<path>`
plusarg.

The ROM supports byte, half-word, and word data loads. Instruction fetches are
word aligned. The intended production boot flow is:

1. Reset into machine mode at `0x0000_0000`.
2. Initialize the platform and external storage.
3. Copy the next-stage image from SD card into DDR3.
4. Provide the next stage's ABI arguments and jump into DDR3, normally at or
   above `0x8000_0000`.

### 4.2 DDR3 RAM

DDR3 occupies a contiguous 256 MiB physical range. The memory adapter converts
CPU byte addresses into MIG burst addresses and crosses between the 100 MHz
SoC clock and MIG UI clock using request and response toggles.

The MIG transfers 16-byte bursts internally. The adapter selects or updates
the requested byte, half-word, or word within that burst. This is transparent
to software. Accesses must obey the alignment rules in Section 5.4.

## 5. Processor Core

### 5.1 Execution model

The core is a single-issue, in-order, five-stage pipeline with forwarding,
load-use hazard detection, and precise retirement. Multi-cycle execution,
memory, and instruction-fetch operations stall the pipeline as required.

There are 32 integer registers (`x0` through `x31`). `x0` always reads zero.
The core follows the standard RISC-V integer calling convention; in
particular, `a0` and `a1` are GPR aliases for `x10` and `x11`, not CSRs.

### 5.2 Supported instructions

The following instruction families are implemented:

- RV32I integer ALU, shifts, branches, jumps, loads, and stores
- `MUL`, `MULH`, `MULHSU`, `MULHU`, `DIV`, `DIVU`, `REM`, and `REMU`
- `LR.W`, `SC.W`, and all RV32A word AMOs
- `CSRRW[I]`, `CSRRS[I]`, and `CSRRC[I]`
- `ECALL`, `EBREAK`, `MRET`, `SRET`, and `WFI`
- `FENCE`, `FENCE.I`, and `SFENCE.VMA`

Multiply and divide operations use iterative multi-cycle units. Division by
zero and signed overflow follow the RISC-V architectural results.

### 5.3 Fences and WFI

`FENCE` requires no additional hardware action because memory operations are
blocking and ordered. `FENCE.I` flushes younger prefetched instructions and
refetches from the following PC. `SFENCE.VMA` currently performs a global
flush of both TLBs, regardless of its operands.

`WFI` retires through the pipeline serialization mechanism and waits for an
individually enabled interrupt. An interrupt can wake the hart even if the
current privilege's global interrupt-enable bit prevents immediate trap entry;
the pending interrupt is re-evaluated after wakeup. Astra-32 does not gate the
hart clock while waiting.

User-mode `WFI` is illegal. Supervisor-mode `WFI` is illegal when `mstatus.TW`
is set.

### 5.4 Alignment

| Operation | Required alignment | Failure |
| --- | --- | --- |
| Instruction target | 4 bytes | Instruction-address-misaligned exception |
| Byte load/store | 1 byte | None |
| Half-word load/store | 2 bytes | Load/store-address-misaligned exception |
| Word load/store | 4 bytes | Load/store-address-misaligned exception |
| LR/SC/AMO word | 4 bytes | Load/store-address-misaligned exception |

Misaligned accesses are trapped and are not split into multiple bus accesses.

### 5.5 Atomic operations

Only word-sized RV32A operations are implemented. `LR.W` records one reserved
word address per hart. `SC.W` returns zero after a successful store and one if
the reservation does not match. A local write to the reserved word, trap
flush, or observed external write to the word clears the reservation.

AMOs lock the internal memory arbiter across their read-modify-write sequence.
The current SoC has no external DMA master; a future DMA master must provide
reservation invalidation for overlapping writes.

## 6. Privilege, Traps, and Interrupts

### 6.1 Privilege modes

Astra-32 implements U, S, and M modes. Reset enters M mode. `MRET` returns to
the mode in `mstatus.MPP`; `SRET` returns according to `mstatus.SPP`.

Synchronous exceptions are detected at the relevant pipeline stage and become
precise at retirement. Older instructions complete and younger instructions
are squashed. Interrupts are taken at a precise instruction boundary.

### 6.2 Exception causes

| Cause | Name |
| ---: | --- |
| 0 | Instruction address misaligned |
| 2 | Illegal instruction |
| 3 | Breakpoint |
| 4 | Load address misaligned |
| 6 | Store/AMO address misaligned |
| 8 | Environment call from U mode |
| 9 | Environment call from S mode |
| 11 | Environment call from M mode |
| 12 | Instruction page fault |
| 13 | Load page fault |
| 15 | Store/AMO page fault |

`mtval` or `stval` receives the faulting instruction, virtual address, or
misaligned target as appropriate.

### 6.3 Interrupt causes and priority

| Cause | Name | Current source |
| ---: | --- | --- |
| 1 | Supervisor software interrupt | Writable supervisor pending bit |
| 3 | Machine software interrupt | CLINT `MSIP` |
| 5 | Supervisor timer interrupt | Supervisor pending/delegation path |
| 7 | Machine timer interrupt | CLINT `mtime >= mtimecmp` |
| 9 | Supervisor external interrupt | PLIC S context |
| 11 | Machine external interrupt | PLIC M context |

When multiple eligible interrupts are pending, Astra-32 uses the standard
priority order implemented by the core:

`MEI > MSI > MTI > SEI > SSI > STI`

Machine interrupts can preempt S or U mode regardless of `mstatus.MIE`.
Delegated supervisor interrupts require `sstatus.SIE` while executing in S
mode and are enabled automatically while executing in U mode.

### 6.4 Trap vectors

`mtvec` and `stvec` support direct mode (`MODE=0`) and vectored interrupt mode
(`MODE=1`). Synchronous exceptions always enter at `BASE`. In vectored mode,
interrupts enter at `BASE + 4 * cause`. Other mode values should not be used.

## 7. Control and Status Registers

The standard CSR address privilege and read-only encodings are enforced.
Unimplemented CSR accesses trap as illegal instructions. Counter access from S
and U mode is controlled by `mcounteren` and `scounteren`.

### 7.1 Machine CSRs

| Address | CSR | Access | Implemented behavior |
| ---: | --- | --- | --- |
| `0x300` | `mstatus` | RW | SIE, MIE, SPIE, MPIE, SPP, MPP, MPRV, SUM, MXR, TVM, TW, TSR |
| `0x301` | `misa` | RO | RV32 with I, M, A, S, and U bits |
| `0x302` | `medeleg` | RW | Implemented synchronous exception causes only |
| `0x303` | `mideleg` | RW | SSI, STI, and SEI only |
| `0x304` | `mie` | RW | SSI, MSI, STI, MTI, SEI, and MEI |
| `0x305` | `mtvec` | RW | Direct or vectored trap base |
| `0x306` | `mcounteren` | RW | CY, TM, and IR bits |
| `0x310` | `mstatush` | RO | Reads zero |
| `0x340` | `mscratch` | RW | Software scratch register |
| `0x341` | `mepc` | RW | Machine exception PC |
| `0x342` | `mcause` | RW | Machine trap cause |
| `0x343` | `mtval` | RW | Machine trap value |
| `0x344` | `mip` | RW subset | Hardware pending bits plus writable supervisor pending bits |
| `0xb00` | `mcycle` | RW | Cycle counter low word |
| `0xb02` | `minstret` | RW | Retired instruction counter low word |
| `0xb80` | `mcycleh` | RW | Cycle counter high word |
| `0xb82` | `minstreth` | RW | Retired instruction counter high word |
| `0xf11` | `mvendorid` | RO | Zero |
| `0xf12` | `marchid` | RO | Zero |
| `0xf13` | `mimpid` | RO | Zero |
| `0xf14` | `mhartid` | RO | Zero, identifying hart 0 |
| `0xf15` | `mconfigptr` | RO | Zero |

Unsupported `mstatus.MPP=2` writes are coerced to M mode. `MRET` clears MPRV
when returning below M mode.

### 7.2 Supervisor CSRs

| Address | CSR | Access | Implemented behavior |
| ---: | --- | --- | --- |
| `0x100` | `sstatus` | RW view | SIE, SPIE, SPP, SUM, and MXR view of `mstatus` |
| `0x104` | `sie` | RW view | Delegated supervisor interrupt enables |
| `0x105` | `stvec` | RW | Direct or vectored trap base |
| `0x106` | `scounteren` | RW | U-mode CY, TM, and IR access |
| `0x140` | `sscratch` | RW | Software scratch register |
| `0x141` | `sepc` | RW | Supervisor exception PC |
| `0x142` | `scause` | RW | Supervisor trap cause |
| `0x143` | `stval` | RW | Supervisor trap value |
| `0x144` | `sip` | RW subset | Delegated pending view; SSIP is software-writable |
| `0x180` | `satp` | RW | Sv32 mode, ASID, and root PPN |

S-mode `satp` access and `SFENCE.VMA` are illegal when `mstatus.TVM=1`.
S-mode `SRET` is illegal when `mstatus.TSR=1`.

### 7.3 Unprivileged counters

| Address | CSR | Value |
| ---: | --- | --- |
| `0xc00` / `0xc80` | `cycle` / `cycleh` | `mcycle` low/high |
| `0xc01` / `0xc81` | `time` / `timeh` | CLINT `mtime` low/high |
| `0xc02` / `0xc82` | `instret` / `instreth` | `minstret` low/high |

On RV32, software should use the standard high-low-high retry sequence when a
stable 64-bit counter snapshot is required.

## 8. Sv32 Virtual Memory

### 8.1 SATP format

| Bits | Field | Description |
| ---: | --- | --- |
| 31 | MODE | `0`: bare, `1`: Sv32 |
| 30:22 | ASID | 9-bit address-space identifier |
| 21:0 | PPN | Root page-table physical page number |

Instruction translation is active when `satp.MODE=1` outside M mode. Data
translation uses the effective privilege. In M mode with `mstatus.MPRV=1`, the
effective data privilege is `mstatus.MPP`; instruction fetch is unaffected by
MPRV.

### 8.2 Translation structures

- Two-level Sv32 page-table walk
- 4 KiB leaf pages at level 0
- 4 MiB superpages at level 1
- Separate, fully associative 16-entry instruction and data TLBs
- ASID-tagged TLB entries
- Round-robin TLB replacement
- One shared page-table walker with fair instruction/data arbitration

The walker supports R, W, X, U, A, and D PTE semantics, `mstatus.SUM`, and
`mstatus.MXR`. It sets A automatically and sets D for stores by performing a
locked PTE read-modify-write. Invalid encodings, misaligned superpages,
permission failures, or physical PPNs above the implemented 32-bit physical
address width produce page faults.

All `SFENCE.VMA` variants currently invalidate every entry in both TLBs. The G
bit is not used to preserve entries across this global flush.

## 9. CLINT

**Base address:** `0x0200_0000`

The CLINT provides one software interrupt bit and one 64-bit timer for hart 0.
`mtime` increments once per 100 MHz SoC clock, so one tick is 10 ns.

| Address | Register | Access | Reset | Description |
| ---: | --- | --- | ---: | --- |
| `0x0200_0000` | `MSIP` | RW | `0` | Bit 0 drives machine software interrupt |
| `0x0200_4000` | `MTIMECMP_LO` | RW | `0xffff_ffff` | Compare low word |
| `0x0200_4004` | `MTIMECMP_HI` | RW | `0xffff_ffff` | Compare high word |
| `0x0200_bff8` | `MTIME_LO` | RW | `0` | Time low word |
| `0x0200_bffc` | `MTIME_HI` | RW | `0` | Time high word |

The machine timer interrupt becomes pending when `mtime >= mtimecmp`. The wide
comparison is registered, so the output reflects the comparison on the next
SoC clock.

To update `mtimecmp` safely on RV32 without creating a transient timer
interrupt, write:

```text
MTIMECMP_LO = 0xffff_ffff
MTIMECMP_HI = new_value[63:32]
MTIMECMP_LO = new_value[31:0]
```

## 10. PLIC

**Base address:** `0x0c00_0000`  
**Interrupt sources:** 8  
**Priority width:** 3 bits (`0` through `7`)

### 10.1 Source IDs

| ID | Source |
| ---: | --- |
| 0 | Reserved; means no interrupt |
| 1 | UART RX interrupt |
| 2 | SPI watermark interrupt |
| 3-8 | Unconnected |

### 10.2 Register map

| Address | Register | Access | Description |
| ---: | --- | --- | --- |
| `BASE + 4*N` | `PRIORITY[N]` | RW | Priority for source IDs 1 through 8 |
| `0x0c00_1000` | `PENDING` | RO | Pending bits indexed by source ID |
| `0x0c00_2000` | `M_ENABLE` | RW | Machine-context enable bits |
| `0x0c00_2080` | `S_ENABLE` | RW | Supervisor-context enable bits |
| `0x0c20_0000` | `M_THRESHOLD` | RW | Machine priority threshold |
| `0x0c20_0004` | `M_CLAIM_COMPLETE` | RW | Claim on read, complete on write |
| `0x0c20_1000` | `S_THRESHOLD` | RW | Supervisor priority threshold |
| `0x0c20_1004` | `S_CLAIM_COMPLETE` | RW | Claim on read, complete on write |

A source is eligible when it is pending, enabled for the context, and its
priority is strictly greater than the context threshold. Priority zero never
wins against the reset threshold of zero. The highest-priority source is
claimed; the lowest source ID wins a priority tie.

Reading a claim register returns the selected source ID, clears its pending
bit, and marks it claimed. The handler must write that same ID to the same
context's claim/complete register after servicing the device. If the source
remains asserted after completion, the gateway makes it pending again.

Software should enable a source in only one PLIC context at a time.

## 11. LED Output

**Address:** `0x1000_0000`

| Bits | Access | Reset | Description |
| ---: | --- | ---: | --- |
| 2:0 | RW | `0` | Drives FPGA LEDs `LED[3:1]` |
| 31:3 | RO | `0` | Reserved |

FPGA `LED[0]` is not software-controlled. It is driven by a free-running
heartbeat counter. Writing `1` and `2` to the LED MMIO register is also used by
the verification environment as its pass and fail convention.

## 12. UART

**Base address:** `0x1000_0010`  
**Format:** 115200 baud, 8 data bits, no parity, 1 stop bit, LSB first  
**RX FIFO depth:** 16 bytes

### 12.1 Register map

| Offset | Register | Access | Description |
| ---: | --- | --- | --- |
| `0x00` | `TXDATA` | WO | Write bits 7:0 to start one transmission |
| `0x04` | `RXDATA` | RO | Read and remove the oldest RX byte; returns zero if empty |
| `0x08` | `STATUS` | RW1C subset | Status and sticky error flags |
| `0x0c` | `CONTROL` | RW | RX interrupt control |

### 12.2 STATUS

| Bit | Name | Access | Description |
| ---: | --- | --- | --- |
| 0 | `TX_READY` | RO | One when `TXDATA` can accept a byte |
| 1 | `RX_AVAILABLE` | RO | One when the RX FIFO is not empty |
| 2 | `RX_FULL` | RO | One when the RX FIFO is full |
| 3 | `RX_OVERRUN` | RW1C | A valid byte arrived while the FIFO was full |
| 4 | `FRAMING_ERROR` | RW1C | The sampled stop bit was low |

Write a one to bit 3 or 4 to clear that sticky flag. Writing zero leaves it
unchanged.

### 12.3 CONTROL

| Bit | Name | Access | Reset | Description |
| ---: | --- | --- | ---: | --- |
| 0 | `RX_IRQ_ENABLE` | RW | `0` | Enable IRQ while RX FIFO is nonempty |

The UART PLIC source remains asserted while RX data is available and the
control bit is enabled. The interrupt handler should drain `RXDATA`, then
complete PLIC source ID 1.

`TXDATA` has no FIFO. Software must wait for `STATUS.TX_READY=1` before every
write. A write while busy is ignored.

## 13. SPI Controller

**Base address:** `0x1000_1000`  
**Chip selects:** 2  
**TX/RX FIFO depth:** 8 bytes each

The register layout follows the SiFive SPI organization where practical. This
is not yet a complete SiFive-compatible implementation: transfers are fixed at
8 bits, programmable delay registers are not applied, and flash/XIP mode is
not implemented.

### 13.1 Register map

| Offset | Register | Access | Reset | Description |
| ---: | --- | --- | ---: | --- |
| `0x00` | `SCKDIV` | RW | `3` | 12-bit serial-clock divider |
| `0x04` | `SCKMODE` | RW | `0` | Bit 0 CPHA, bit 1 CPOL |
| `0x10` | `CSID` | RW | `0` | Selected chip-select ID; WARL to implemented width |
| `0x14` | `CSDEF` | RW | `0x3` | Inactive output level for each CS pin |
| `0x18` | `CSMODE` | RW | `0` | `0` AUTO, `2` HOLD, `3` OFF |
| `0x28` | `DELAY0` | RW | `0x0001_0001` | Stored with mask `0x00ff_00ff`; not applied |
| `0x2c` | `DELAY1` | RW | `0x0000_0001` | Stored with mask `0x00ff_00ff`; not applied |
| `0x40` | `FMT` | RW | `0x0008_0000` | Format controls described below |
| `0x48` | `TXDATA` | RW | - | FIFO write; read bit 31 reports full |
| `0x4c` | `RXDATA` | RO pop | - | FIFO read; bit 31 reports empty |
| `0x50` | `TXMARK` | RW | `0` | 3-bit TX watermark |
| `0x54` | `RXMARK` | RW | `0` | 3-bit RX watermark |
| `0x60` | `FCTRL` | RW | `0` | Stored only; flash mode not implemented |
| `0x64` | `FFMT` | RW | `0` | Stored only; flash format not implemented |
| `0x70` | `IE` | RW | `0` | Watermark interrupt enables |
| `0x74` | `IP` | RO | - | Watermark pending bits |

The serial clock frequency is:

```text
SCK = 100 MHz / (2 * (SCKDIV + 1))
```

### 13.2 SCKMODE and FMT

`SCKMODE[1:0]` selects standard SPI modes using `{CPOL, CPHA}`. In `FMT`, bit 2
selects LSB-first operation and bit 3 selects transmit-only operation. Other
FMT fields are retained on reads but do not alter the fixed 8-bit transfer
engine.

Every full-duplex transmitted byte produces one RX byte. Software must drain
the RX FIFO even if it does not need the returned data. In transmit-only mode,
received bytes are discarded.

### 13.3 Chip-select modes

- `AUTO (0)`: assert the selected CS for a byte and deassert after it.
- `HOLD (2)`: keep CS asserted across queued bytes and idle gaps.
- `OFF (3)`: do not assert CS.

`CSDEF` defines the inactive level. When active, the selected CS output is the
inverse of its `CSDEF` bit. Writing `CSID` or `CSDEF` releases any active CS.
Leaving HOLD mode also releases CS.

### 13.4 FIFO and interrupt behavior

`TXDATA[31]` reads one when the TX FIFO is full. Writes made while full are
ignored. `RXDATA[31]` reads one when the RX FIFO is empty; otherwise bits 7:0
contain the oldest byte and the read pops it.

| Bit | IE/IP meaning |
| ---: | --- |
| 0 | TX watermark: active when total queued plus active frames is less than `TXMARK` |
| 1 | RX watermark: active when RX FIFO occupancy is greater than `RXMARK` |

The SPI PLIC source is the OR of enabled pending bits and uses source ID 2.

For the SD-card command protocol and a complete initialization/read/write
sequence, see [SD Card SPI Test](../programs/sd_card_test/README.md).

## 14. Software Bring-up Notes

### 14.1 Basic UART output

```c
#define UART_BASE    0x10000010u
#define UART_TXDATA  (*(volatile unsigned *)(UART_BASE + 0x00))
#define UART_STATUS  (*(volatile unsigned *)(UART_BASE + 0x08))

static void putc(char value) {
    while ((UART_STATUS & 1u) == 0) {}
    UART_TXDATA = (unsigned char)value;
}
```

### 14.2 Basic timer setup

At 100 MHz, a 500 ms interval is 50,000,000 `mtime` ticks. Program
`mtimecmp`, enable `mie.MTIE`, and finally enable `mstatus.MIE`. A timer handler
must advance `mtimecmp`; otherwise MTIP remains pending.

### 14.3 External interrupt setup

For UART RX in machine mode:

1. Set PLIC source 1 priority to a nonzero value.
2. Set bit 1 in `M_ENABLE`.
3. Set `M_THRESHOLD` below the source priority.
4. Set UART `CONTROL.RX_IRQ_ENABLE`.
5. Enable `mie.MEIE` and `mstatus.MIE`.
6. On interrupt, read `M_CLAIM_COMPLETE`, service that source, then write the
   claimed ID back to `M_CLAIM_COMPLETE`.

### 14.4 OpenSBI handoff convention

The intended boot ROM handoff to OpenSBI follows the standard RISC-V firmware
convention: `a0` contains the hart ID (zero), `a1` contains the physical
address of the flattened device tree, and the PC is transferred to the loaded
firmware entry in DDR. The device tree must describe the memory map and
interrupt topology in this document.

## 15. Implementation Identification

The identity CSRs currently return zero. Software should therefore identify
the platform using its device tree compatible string rather than
`mvendorid`/`marchid`. A stable compatible string must be assigned before an
upstream Linux or OpenSBI platform description is finalized.

## 16. Revision Checklist

When RTL changes alter a software-visible behavior, update this document in
the same change. In particular, review the specification whenever changing:

- Address decode or memory sizes
- CSR masks, privilege checks, or trap causes
- Interrupt source IDs or PLIC context layout
- MMIO register fields or reset values
- Clock frequencies or UART baud rate
- TLB count, translation behavior, or page-table updates
- Boot ROM capacity or boot handoff ABI
