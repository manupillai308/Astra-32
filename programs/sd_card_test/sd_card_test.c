typedef unsigned char uint8_t;
typedef unsigned int uint32_t;

#define LED_BASE       0x10000000u
#define UART_TXDATA    0x10000010u
#define UART_STATUS    0x10000018u

#define SPI_BASE       0x10001000u
#define SPI_SCKDIV     (SPI_BASE + 0x00u)
#define SPI_SCKMODE    (SPI_BASE + 0x04u)
#define SPI_CSID       (SPI_BASE + 0x10u)
#define SPI_CSDEF      (SPI_BASE + 0x14u)
#define SPI_CSMODE     (SPI_BASE + 0x18u)
#define SPI_FMT        (SPI_BASE + 0x40u)
#define SPI_TXDATA     (SPI_BASE + 0x48u)
#define SPI_RXDATA     (SPI_BASE + 0x4cu)

#define SPI_CSMODE_AUTO 0u
#define SPI_CSMODE_HOLD 2u
#define SPI_CSMODE_OFF  3u

#define SD_BLOCK_SIZE       512u
#define SD_RESPONSE_RETRIES 16u
#define SD_INIT_RETRIES     8192u
#define SD_TOKEN_RETRIES    65536u
#define SD_BUSY_RETRIES     1048576u

static inline uint32_t mmio_read(uint32_t address)
{
    return *(volatile uint32_t *)address;
}

static inline void mmio_write(uint32_t address, uint32_t value)
{
    *(volatile uint32_t *)address = value;
}

static void uart_putc(uint8_t value)
{
    while ((mmio_read(UART_STATUS) & 1u) == 0u) {
    }
    mmio_write(UART_TXDATA, value);
}

static void uart_puts(const char *message)
{
    while (*message != '\0') {
        uart_putc((uint8_t)*message);
        ++message;
    }
}

static void uart_newline(void)
{
    uart_putc('\r');
    uart_putc('\n');
}

static void uart_put_hex_nibble(uint8_t value)
{
    value &= 0x0fu;
    uart_putc(value < 10u ? (uint8_t)('0' + value)
                          : (uint8_t)('A' + value - 10u));
}

static void uart_put_hex_byte(uint8_t value)
{
    uart_put_hex_nibble((uint8_t)(value >> 4));
    uart_put_hex_nibble(value);
}

static uint8_t spi_xfer(uint8_t tx_data)
{
    uint32_t rx_data;

    while ((mmio_read(SPI_TXDATA) & 0x80000000u) != 0u) {
    }
    mmio_write(SPI_TXDATA, tx_data);

    do {
        rx_data = mmio_read(SPI_RXDATA);
    } while ((rx_data & 0x80000000u) != 0u);

    return (uint8_t)rx_data;
}

static void sd_deselect(void)
{
    mmio_write(SPI_CSMODE, SPI_CSMODE_OFF);
    (void)spi_xfer(0xffu);
}

static uint8_t sd_command(uint8_t command, uint32_t argument, uint8_t crc)
{
    uint8_t response = 0xffu;
    uint32_t retry;

    mmio_write(SPI_CSMODE, SPI_CSMODE_HOLD);
    (void)spi_xfer(0xffu);

    (void)spi_xfer(command);
    (void)spi_xfer((uint8_t)(argument >> 24));
    (void)spi_xfer((uint8_t)(argument >> 16));
    (void)spi_xfer((uint8_t)(argument >> 8));
    (void)spi_xfer((uint8_t)argument);
    (void)spi_xfer(crc);

    for (retry = 0; retry < SD_RESPONSE_RETRIES; ++retry) {
        response = spi_xfer(0xffu);
        if ((response & 0x80u) == 0u) {
            break;
        }
    }

    return response;
}

static uint8_t sd_init(void)
{
    uint8_t response;
    uint8_t ocr_high;
    uint32_t retry;

    mmio_write(SPI_SCKDIV, 124u);       /* 400 kHz at 100 MHz. */
    mmio_write(SPI_SCKMODE, 0u);        /* SPI mode 0. */
    mmio_write(SPI_CSID, 0u);           /* SD card is CS0. */
    mmio_write(SPI_CSDEF, 3u);          /* Both CS outputs inactive-high. */
    mmio_write(SPI_CSMODE, SPI_CSMODE_OFF);
    mmio_write(SPI_FMT, 0x00080000u);   /* 8-bit, MSB-first, full-duplex. */

    for (retry = 0; retry < 10u; ++retry) {
        (void)spi_xfer(0xffu);
    }

    response = sd_command(0x40u, 0u, 0x95u);       /* CMD0 */
    sd_deselect();
    if (response != 0x01u) {
        return 1u;
    }

    response = sd_command(0x48u, 0x000001aau, 0x87u); /* CMD8 */
    if (response != 0x01u) {
        sd_deselect();
        return 2u;
    }
    if (spi_xfer(0xffu) != 0x00u ||
        spi_xfer(0xffu) != 0x00u ||
        spi_xfer(0xffu) != 0x01u ||
        spi_xfer(0xffu) != 0xaau) {
        sd_deselect();
        return 3u;
    }
    sd_deselect();

    for (retry = 0; retry < SD_INIT_RETRIES; ++retry) {
        response = sd_command(0x77u, 0u, 0x01u);   /* CMD55 */
        sd_deselect();
        if (response > 0x01u) {
            return 4u;
        }

        response = sd_command(0x69u, 0x40000000u, 0x01u); /* ACMD41(HCS) */
        sd_deselect();
        if (response == 0x00u) {
            break;
        }
        if (response != 0x01u) {
            return 4u;
        }
    }
    if (response != 0x00u) {
        return 4u;
    }

    response = sd_command(0x7au, 0u, 0x01u);       /* CMD58 */
    if (response != 0x00u) {
        sd_deselect();
        return 5u;
    }
    ocr_high = spi_xfer(0xffu);
    (void)spi_xfer(0xffu);
    (void)spi_xfer(0xffu);
    (void)spi_xfer(0xffu);
    sd_deselect();

    if ((ocr_high & 0x40u) == 0u) {
        return 6u;
    }

    mmio_write(SPI_SCKDIV, 9u);         /* 5 MHz after initialization. */
    return 0u;
}

static uint8_t pattern_byte(uint32_t pattern, uint32_t index)
{
    if (pattern == 0u) {
        return 0xa5u;
    }
    if (pattern == 1u) {
        return 0x3cu;
    }
    return (uint8_t)index;
}

static int sd_write_sector(uint32_t lba, uint32_t pattern)
{
    uint8_t response;
    uint32_t index;
    uint32_t retry;

    response = sd_command(0x58u, lba, 0x01u);      /* CMD24 */
    if (response != 0x00u) {
        sd_deselect();
        return -1;
    }

    (void)spi_xfer(0xffu);
    (void)spi_xfer(0xfeu);
    for (index = 0; index < SD_BLOCK_SIZE; ++index) {
        (void)spi_xfer(pattern_byte(pattern, index));
    }
    (void)spi_xfer(0xffu);
    (void)spi_xfer(0xffu);

    for (retry = 0; retry < SD_RESPONSE_RETRIES; ++retry) {
        response = spi_xfer(0xffu);
        if ((response & 0x1fu) == 0x05u) {
            break;
        }
    }
    if ((response & 0x1fu) != 0x05u) {
        sd_deselect();
        return -1;
    }

    for (retry = 0; retry < SD_BUSY_RETRIES; ++retry) {
        if (spi_xfer(0xffu) == 0xffu) {
            sd_deselect();
            return 0;
        }
    }

    sd_deselect();
    return -1;
}

static int sd_read_verify(uint32_t lba, uint32_t pattern)
{
    uint8_t response;
    uint32_t index;
    uint32_t retry;

    response = sd_command(0x51u, lba, 0x01u);      /* CMD17 */
    if (response != 0x00u) {
        sd_deselect();
        return -1;
    }

    for (retry = 0; retry < SD_TOKEN_RETRIES; ++retry) {
        if (spi_xfer(0xffu) == 0xfeu) {
            break;
        }
    }
    if (retry == SD_TOKEN_RETRIES) {
        sd_deselect();
        return -1;
    }

    for (index = 0; index < SD_BLOCK_SIZE; ++index) {
        if (spi_xfer(0xffu) != pattern_byte(pattern, index)) {
            sd_deselect();
            return -1;
        }
    }

    (void)spi_xfer(0xffu);               /* Discard block CRC. */
    (void)spi_xfer(0xffu);
    sd_deselect();
    return 0;
}

static void fail(uint8_t code)
{
    uart_puts("FAIL E");
    uart_put_hex_byte(code);
    uart_newline();
    mmio_write(LED_BASE, 2u);
    for (;;) {
    }
}

__attribute__((used, noreturn, noinline))
static void sd_test_main(void)
{
    uint8_t error;

    mmio_write(LED_BASE, 0u);
    uart_puts("SD card test\r\n");

    error = sd_init();
    if (error != 0u) {
        fail(error);
    }
    uart_puts("SD initialized\r\n");

    if (sd_write_sector(16u, 0u) != 0) {
        fail(7u);
    }
    if (sd_read_verify(16u, 0u) != 0) {
        fail(8u);
    }
    uart_puts("Sector 16 passed\r\n");

    if (sd_write_sector(17u, 1u) != 0) {
        fail(9u);
    }
    if (sd_read_verify(17u, 1u) != 0) {
        fail(10u);
    }
    uart_puts("Sector 17 passed\r\n");

    if (sd_write_sector(18u, 2u) != 0) {
        fail(11u);
    }
    if (sd_read_verify(18u, 2u) != 0) {
        fail(12u);
    }
    uart_puts("Sector 18 passed\r\n");
    uart_puts("SD card test passed\r\n");
    mmio_write(LED_BASE, 1u);
    for (;;) {
    }
}

__attribute__((naked, noreturn, section(".text.start")))
void _start(void)
{
    __asm__ volatile (
        "lui sp, 0x80010\n"
        "jal x0, sd_test_main\n"
    );
}
