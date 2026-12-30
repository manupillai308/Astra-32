# SD Card SPI Test

This program will verify the physical SPI connection and basic SD card block
access. It will initialize an SDHC card, write three reserved 512-byte sectors,
read them back, and compare their contents.

Use a disposable card. The write test intentionally overwrites sectors.

## Astra-32 SPI Setup

The SPI controller is mapped at `0x1000_1000`. The SD card uses `CSID=0`.

| Register | Offset | Test value |
| --- | ---: | ---: |
| `SCKDIV` | `0x00` | `124` for 400 kHz at a 100 MHz SoC clock |
| `SCKMODE` | `0x04` | `0` for SPI mode 0 |
| `CSID` | `0x10` | `0` for the SD card |
| `CSDEF` | `0x14` | `3`, both chip-select outputs inactive-high |
| `CSMODE` | `0x18` | `3` for OFF, `2` for HOLD, `0` for AUTO |
| `FMT` | `0x40` | 8-bit, MSB-first, full-duplex |
| `TXDATA` | `0x48` | Read bit 31: TX FIFO full. Write bits 7:0: enqueue a byte. |
| `RXDATA` | `0x4c` | Read bit 31: RX FIFO empty. If clear, bits 7:0 contain the dequeued byte. |

The SPI clock is:

```text
SCK = 100 MHz / (2 * (SCKDIV + 1))
```

## Reading and writing SPI bytes

The controller generates SCK when it transmits a queued byte. In full-duplex
mode, the same eight clocks send one byte on MOSI and receive one on MISO.
Reading `RXDATA` alone does not generate clocks.

### How a write works

1. The CPU reads `TXDATA` to check **bit 31 (full)**. A set bit means all eight
   FIFO slots are occupied. The controller ignores writes while full, so the
   CPU polls until the bit clears. A free slot does not mean the wire is idle.
2. The CPU writes the outgoing byte to bits 7:0 of `TXDATA`. The controller
   queues it. When it reaches the front, the controller shifts it out on MOSI
   and samples MISO on the same eight clocks.
3. The CPU polls `RXDATA` while **bit 31 (empty)** is set. The first read with
   bit 31 clear removes the oldest received byte and returns it in bits 7:0.
   During an SD command frame the test discards that byte. Leaving it queued
   would make the next read return old data and could eventually fill the RX FIFO.

### How a read works

1. The CPU waits for TX space just as it does for a write. If it only polled
   an empty RX FIFO, the card would never get the clocks needed to reply.
2. Instead of a command byte, the CPU queues `0xFF`. This keeps MOSI high
   while the controller clocks in eight bits from the card.
3. The CPU polls `RXDATA` and **keeps the low eight bits of the first read
   with bit 31 clear**. Reading again would pop another byte. A returned
   `0xFF` is valid SPI data, not an empty FIFO.

The test waits for one received byte before sending the next. Starting with
an empty RX FIFO, this means each received byte belongs to the transfer just
started. If several bytes are queued, the replies must be drained in order.

### From bytes to an SD transaction

The test holds CS low across the six command bytes and the response. While
waiting for the response, it sends dummy bytes repeatedly: a received `0xFF`
means the card has not answered yet. For a successful single-block read,
the test then waits for the `0xFE` data token, receives 512 data bytes and
two CRC bytes, releases CS, and sends eight more clocks with CS high.

## Command Frame

Each SD command is a six-byte, MSB-first packet:

```text
byte 0: 0x40 | command_number
byte 1: argument[31:24]
byte 2: argument[23:16]
byte 3: argument[15:8]
byte 4: argument[7:0]
byte 5: CRC7 followed by end bit 1
```

After sending a command, transmit `0xff` until the response byte has bit 7
clear. A response should arrive within eight bytes. CRC is mandatory for
`CMD0` and `CMD8`; `0x01` can be used for later command CRC bytes while card
CRC checking remains disabled.

## R1 Response

R1 is the first response byte returned for every command. A valid R1 response
always has bit 7 clear. While waiting for it, the card normally returns
`0xff`, which is not an R1 response.

| Bit | Mask | Meaning when set |
| ---: | ---: | --- |
| 7 | `0x80` | Not part of R1; continue waiting while this bit is set |
| 6 | `0x40` | Command argument is outside the permitted parameter range |
| 5 | `0x20` | Address is outside the card's valid range |
| 4 | `0x10` | Error in the erase command sequence |
| 3 | `0x08` | Command CRC check failed |
| 2 | `0x04` | Illegal or unsupported command |
| 1 | `0x02` | Erase sequence was reset |
| 0 | `0x01` | Card is still in the idle state |

Multiple error bits can be set at the same time. The most common values during
this test are:

| Value | Meaning |
| ---: | --- |
| `0xff` | No response yet; continue transmitting dummy bytes |
| `0x01` | Valid response, but the card is still initializing |
| `0x00` | Command accepted and the card is ready |
| `0x05` | Idle state plus illegal command |

The test requires exact expected R1 values during initialization and requires
`0x00` before starting a block read or write.

## Initialization Commands

1. Set `CSMODE=OFF` and transmit at least ten `0xff` bytes. This provides at
   least 80 clocks while CS is high.
2. Set `CSID=0` and `CSMODE=HOLD`.
3. Send the following commands.

| Command | Packet | Expected response |
| --- | --- | --- |
| `CMD0` | `40 00 00 00 00 95` | R1 `0x01` (idle) |
| `CMD8` | `48 00 00 01 aa 87` | R1 `0x01`, then `00 00 01 aa` |
| `CMD55` | `77 00 00 00 00 01` | R1 `0x01` while idle |
| `ACMD41` | `69 40 00 00 00 01` | Repeat `CMD55`/`ACMD41` until R1 is `0x00` |
| `CMD58` | `7a 00 00 00 00 01` | R1 `0x00`, then four OCR bytes |

For this first test, require OCR bit 30 (`CCS`) to be set. That identifies an
SDHC/SDXC card and lets `CMD17` and `CMD24` use sector numbers directly. An
SDSC card instead requires byte addresses and is not supported by this test.

After initialization, the clock can be increased. Start conservatively with
`SCKDIV=9`, which produces a 5 MHz SPI clock.

## Read Sector: CMD17

For an SDHC card, place the 32-bit sector number directly in the argument:

```text
51 <sector[31:24]> <sector[23:16]> <sector[15:8]> <sector[7:0]> 01
```

Expected sequence:

1. R1 response `0x00`.
2. Transmit `0xff` until data token `0xfe` arrives.
3. Read 512 data bytes by transmitting `0xff` for each byte.
4. Read and discard the two CRC bytes.

## Write Sector: CMD24

For an SDHC card, place the sector number directly in the argument:

```text
58 <sector[31:24]> <sector[23:16]> <sector[15:8]> <sector[7:0]> 01
```

Expected sequence:

1. R1 response `0x00`.
2. Transmit one gap byte `0xff`.
3. Transmit start token `0xfe`.
4. Transmit 512 data bytes.
5. Transmit two dummy CRC bytes, normally `0xff 0xff`.
6. Read the data-response token. `(response & 0x1f) == 0x05` means accepted.
7. Continue transmitting `0xff` while the card returns `0x00`. The write is
   complete when the card returns `0xff`.

## Planned Test Sectors

The program will use three fixed sectors so failures are reproducible:

| Sector | Pattern |
| ---: | --- |
| 16 | `0xa5` repeated 512 times |
| 17 | `0x3c` repeated 512 times |
| 18 | Incrementing bytes `0x00` through `0xff`, repeated twice |

For each sector, the program will issue `CMD24`, wait for completion, issue
`CMD17`, and compare all 512 bytes. It will report progress over UART and write
LED value `1` on success or `2` on failure.

At the end of each command or transaction, set `CSMODE=OFF` and transmit one
additional `0xff` byte with CS high before starting the next command.

## Build and Device Output

Build the ROM image from the development container:

```sh
make program PROGRAM=sd_card_test
```

The build produces `programs/sd_card_test/sd_card_test.mem`. Use it as
`machine_code.mem` when building or updating the FPGA bitstream.

The C implementation is freestanding and does not use libc. Its `_start`
routine places the stack in calibrated DDR before entering the C test logic.
After building, verify that the selected image remains within the 4 KiB boot
ROM capacity.

The UART output reports each completed stage:

```text
SD card test
SD initialized
Sector 16 passed
Sector 17 passed
Sector 18 passed
SD card test passed
```

The MMIO LED value is set to `1` after the complete test passes.

A failure prints `FAIL E` followed by a hexadecimal stage code and sets the
MMIO LED value to `2`:

| Code | Failure |
| ---: | --- |
| `01` | `CMD0` did not enter idle state |
| `02` | Invalid `CMD8` R1 response |
| `03` | Invalid `CMD8` R7 check pattern |
| `04` | `ACMD41` initialization failed or timed out |
| `05` | Invalid `CMD58` response |
| `06` | Card is not SDHC/SDXC |
| `07`, `09`, `0b` | Sector 16, 17, or 18 write failed |
| `08`, `0a`, `0c` | Sector 16, 17, or 18 readback comparison failed |
