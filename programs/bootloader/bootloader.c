typedef unsigned char uint8_t;
typedef unsigned int uint32_t;
typedef unsigned short uint16_t;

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

#define MBR_SIGNATURE 0xAA55

#define BOOT_MAGIC 0xA57A3200
#define RAM_START 0x80000000u
#define STACK_TOP 0x90000000u
#define STACK_RESERVED 0x10000u


// struct mbr_partition — 16 bytes

// | Field | C type | Offset |
// |---|---|---:|
// | status | uint8_t | 0 |
// | first_chs | uint8_t[3] | 1 |
// | type | uint8_t | 4 |
// | last_chs | uint8_t[3] | 5 |
// | start_lba | uint8_t[4] | 8 |
// | sector_count | uint8_t[4] | 12 |

// struct mbr — 512 bytes

// | Field | C type | Offset |
// |---|---|---:|
// | boot_code | uint8_t[446] | 0 |
// | partitions | struct mbr_partition[4] | 446 |
// | signature | uint8_t[2] | 510 |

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
    while ((mmio_read(SPI_TXDATA) & 0x80000000u) != 0u){

    }
    mmio_write(SPI_TXDATA, tx_data);

    do {
        rx_data = mmio_read(SPI_RXDATA);
    } while ((rx_data & 0x80000000u) != 0u);

    return (uint8_t)rx_data;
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

static void sd_deselect(void)
{
    mmio_write(SPI_CSMODE, SPI_CSMODE_OFF);
    (void)spi_xfer(0xffu);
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

static int sd_read_sector(uint32_t lba, uint8_t* rdata)
{
    uint8_t response;
    uint32_t index;
    uint32_t retry;

    response = sd_command(0x51u, lba, 0x01u);
    if (response != 0x00u){
        sd_deselect();
        return -1;
    }

    for (retry = 0; retry < SD_TOKEN_RETRIES; ++retry) {
        if (spi_xfer(0xffu) == 0xfeu){
            break;
        }
    }
    if (retry == SD_TOKEN_RETRIES){
        sd_deselect();
        return -1;
    }
    for (index = 0; index < SD_BLOCK_SIZE; ++index) {
        rdata[index] = spi_xfer(0xffu);
    }
    
    (void)spi_xfer(0xffu);               /* Discard block CRC. */
    (void)spi_xfer(0xffu);
    sd_deselect();
    return 0;
}

static void fail(uint8_t code)
{
    uart_puts("Boot failed: ");
    uart_put_hex_byte(code);
    uart_puts("\r\n");
    for (;;) {
    }
}

static uint32_t read_le32(const uint8_t *p)
{
    return ((uint32_t)p[0])       |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static uint16_t read_le16(const uint8_t *p)
{
    return p[0] | ((uint16_t)p[1] << 8);
}

void uint32_to_str(uint32_t value, char *str)
{
    char temp[10];
    int i = 0;
    int j = 0;

    do {
        temp[i++] = '0' + (value % 10);
        value /= 10;
    } while (value != 0);

    // Reverse the digits
    while (i > 0)
        str[j++] = temp[--i];

    str[j] = '\0';
}


__attribute__((used))
static void boot(void)
{
    int error;
    uint8_t payload[SD_BLOCK_SIZE];

    uart_puts("Booting Astra32\r\n");

    error = sd_init();
    if (error != 0u){
        fail((uint8_t)error);
    }
    uart_puts("SD initialized\r\n");

    // read MBR
    error = sd_read_sector(0, payload);
    if (error != 0){
        uart_puts("MBR reading failed\r\n");
        fail(1u);
    }  
    if (read_le16(payload+510) != MBR_SIGNATURE){
        uart_puts("MBR signature validation failed\r\n");
        fail(2u);
    }
    char buffer[11];
    uint32_t start_lba = read_le32(payload+446+8);
    uint32_t partition_sectors = read_le32(payload+446+12);
    if (!start_lba || partition_sectors < 2u ||
        start_lba > 0xffffffffu - (partition_sectors - 1u)) {
        fail(7u);
    }
    uint32_to_str(start_lba, buffer);

    uart_puts("loaded lba for header: ");
    uart_puts(buffer);
    uart_puts("\r\n");

    error = sd_read_sector(start_lba, payload);
    if (error != 0){
        uart_puts("header read failed\r\n");
        fail(3u);
    }

    uint32_t magic, size, crc;
    magic = read_le32(payload);
    size = read_le32(payload+4);
    crc = read_le32(payload+8);

    if (magic != BOOT_MAGIC){
        uart_puts("Invalid boot magic: 0x");
        for (int i = 3; i >= 0; --i)
            uart_put_hex_byte(payload[i]);
        uart_puts("\r\n");
        fail(8u);
    }
    if (!size || size > STACK_TOP - STACK_RESERVED - RAM_START) {
        fail(9u);
    }
    uint32_t sectors = (size + SD_BLOCK_SIZE - 1u) / SD_BLOCK_SIZE;
    if (sectors >= partition_sectors) {
        fail(10u);
    }

    uint32_to_str(size, buffer);
    uart_puts("parsed payload size ");
    uart_puts(buffer);
    uart_puts("\r\n starting copy..\r\n");
    
    uint8_t *image = (uint8_t *)RAM_START;
    uint32_t copied = 0;
    for (uint32_t i = 1; i <= sectors; ++i) {
        uint32_t count = size - copied;
        if (count > SD_BLOCK_SIZE)
            count = SD_BLOCK_SIZE;
        // Read full sectors directly into DDR, excluding final padding.
        error = sd_read_sector(start_lba + i,
                               count == SD_BLOCK_SIZE ? image + copied : payload);
        if (error != 0){
            uint32_to_str(start_lba + i, buffer);
            uart_puts("\r\n");
            uart_puts(buffer);
            uart_puts(" sector read failed\r\n");
            fail(1u);
        }  
        if (count < SD_BLOCK_SIZE) {
            for (uint32_t j = 0; j < count; ++j)
                image[copied + j] = payload[j];
        }
        copied += count;
        if (i % 256u == 0u || i == sectors) {
            uart_puts("\rBytes copied: ");
            uint32_to_str(copied, buffer);
            uart_puts(buffer);
        }
    }
    uart_puts("\r\nChecking CRC32...\r\n");
    uint32_t checksum = 0xffffffffu;
    for (uint32_t i = 0; i < size; ++i) {
        checksum ^= image[i];
        for (unsigned bit = 0; bit < 8; ++bit)
            checksum = (checksum >> 1) ^ ((checksum & 1u) ? 0xedb88320u : 0u);
    }
    if (~checksum != crc)
        fail(11u);
    uart_puts("CRC32 passed. Jumping to OpenSBI at 0x80000000\r\n");
}

__attribute__((naked, noreturn, section(".text.start")))
void _start(void)
{
    __asm__ volatile (
        "lui sp, 0x90000\n"
        "call boot\n"
        "csrci mstatus, 8\n"
        "csrw mie, zero\n"
        "csrr a0, mhartid\n"
        "li a1, 0\n" /* OpenSBI embeds the DTB. */
        "lui t0, 0x80000\n"
        "fence.i\n"
        "jr t0\n"
    );
}

