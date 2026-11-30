`timescale 1ns/1ps

module mmio_spi_tb;

localparam logic [31:0] SCKDIV = 32'h00;
localparam logic [31:0] SCKMODE = 32'h04;
localparam logic [31:0] CSID = 32'h10;
localparam logic [31:0] CSDEF = 32'h14;
localparam logic [31:0] CSMODE = 32'h18;
localparam logic [31:0] FMT = 32'h40;
localparam logic [31:0] TXDATA = 32'h48;
localparam logic [31:0] RXDATA = 32'h4c;
localparam logic [31:0] TXMARK = 32'h50;
localparam logic [31:0] RXMARK = 32'h54;
localparam logic [31:0] IE = 32'h70;
localparam logic [31:0] IP = 32'h74;

logic clk;
logic reset_n;
logic req;
logic wr_en;
logic [31:0] addr;
logic [31:0] wr_data;
logic [31:0] rd_data;
logic busy;
logic irq;
logic spi_miso;
logic spi_sck;
logic spi_mosi;
logic [1:0] spi_cs;

assign spi_miso = spi_mosi;

always #5 clk = ~clk;

mmio_spi #(
  .FIFO_DEPTH(8),
  .CHIP_SELECT_COUNT(2)
) dut (
  .clk(clk),
  .reset_n(reset_n),
  .req(req),
  .wr_en(wr_en),
  .addr(addr),
  .wr_data(wr_data),
  .rd_data(rd_data),
  .busy(busy),
  .irq(irq),
  .spi_miso(spi_miso),
  .spi_sck(spi_sck),
  .spi_mosi(spi_mosi),
  .spi_cs(spi_cs)
);

task automatic mmio_write(
  input logic [31:0] write_addr,
  input logic [31:0] write_data
);
  begin
    @(negedge clk);
    req = 1'b1;
    wr_en = 1'b1;
    addr = write_addr;
    wr_data = write_data;
    @(negedge clk);
    req = 1'b0;
    wr_en = 1'b0;
  end
endtask

task automatic mmio_read(
  input logic [31:0] read_addr,
  output logic [31:0] read_data
);
  begin
    @(negedge clk);
    req = 1'b1;
    wr_en = 1'b0;
    addr = read_addr;
    @(posedge clk);
    #1 read_data = rd_data;
    @(negedge clk);
    req = 1'b0;
  end
endtask

task automatic wait_for_rx;
  logic [31:0] value;
  integer attempt;
  begin : wait_loop
    for (attempt = 0; attempt < 1000; attempt = attempt + 1) begin
      mmio_read(IP, value);
      if (value[1]) disable wait_loop;
    end
    $fatal(1, "timeout waiting for SPI receive watermark");
  end
endtask

task automatic transfer_loopback(
  input logic [1:0] mode,
  input logic lsb_first,
  input logic [7:0] tx_byte
);
  logic [31:0] value;
  begin
    mmio_write(SCKMODE, mode);
    mmio_write(FMT, 32'h0008_0000 |
                    (lsb_first ? 32'h0000_0004 : 32'h0));
    mmio_write(CSMODE, 32'd2);
    mmio_write(TXDATA, {24'h0, tx_byte});
    wait_for_rx();
    mmio_read(RXDATA, value);
    if (value[31] || (value[7:0] != tx_byte)) begin
      $fatal(1, "mode %0d lsb=%0d loopback mismatch: expected %02h got %08h",
             mode, lsb_first, tx_byte, value);
    end
    mmio_write(CSMODE, 32'd0);
  end
endtask

logic [31:0] value;
integer index;

initial begin
  #200000;
  $fatal(1, "SPI standalone test timed out");
end

initial begin
  clk = 1'b0;
  reset_n = 1'b0;
  req = 1'b0;
  wr_en = 1'b0;
  addr = 32'h0;
  wr_data = 32'h0;

  repeat (4) @(negedge clk);
  reset_n = 1'b1;

  mmio_read(SCKDIV, value);
  if (value != 32'd3) $fatal(1, "incorrect SCKDIV reset value");
  mmio_read(CSDEF, value);
  if (value != 32'd3) $fatal(1, "incorrect CSDEF reset value");

  // The Linux driver probes writable CSDEF bits to discover the CS count.
  mmio_write(CSDEF, 32'hffff_ffff);
  mmio_read(CSDEF, value);
  if (value != 32'd3) $fatal(1, "CSDEF did not expose two chip selects");

  mmio_write(CSID, 32'd1);
  mmio_write(CSMODE, 32'd2);
  if (spi_cs != 2'b11) $fatal(1, "HOLD asserted CS before a frame");

  mmio_write(SCKDIV, 32'd1);
  mmio_write(TXMARK, 32'd1);
  mmio_write(RXMARK, 32'd0);

  transfer_loopback(2'b00, 1'b0, 8'ha5);
  transfer_loopback(2'b01, 1'b0, 8'h3c);
  transfer_loopback(2'b10, 1'b0, 8'h96);
  transfer_loopback(2'b11, 1'b0, 8'h69);
  transfer_loopback(2'b00, 1'b1, 8'h53);

  mmio_read(RXDATA, value);
  if (!value[31]) $fatal(1, "RXDATA empty flag was not set");

  // A receive watermark condition must drive the external IRQ when enabled.
  mmio_write(IE, 32'b10);
  mmio_write(FMT, 32'h0008_0000);
  mmio_write(TXDATA, 32'h0000_00c7);
  wait (irq);
  mmio_read(RXDATA, value);
  if (value[7:0] != 8'hc7) $fatal(1, "IRQ transfer data mismatch");
  @(posedge clk);
  if (irq) $fatal(1, "RX watermark IRQ did not clear after dequeue");
  mmio_write(IE, 32'h0);

  // TX-only frames must not create receive FIFO entries.
  mmio_write(FMT, 32'h0008_0008);
  mmio_write(TXDATA, 32'h0000_005a);
  begin : wait_tx_empty
    for (index = 0; index < 1000; index = index + 1) begin
      mmio_read(IP, value);
      if (value[0]) disable wait_tx_empty;
    end
    $fatal(1, "timeout waiting for transmit watermark");
  end
  mmio_read(RXDATA, value);
  if (!value[31]) $fatal(1, "TX-only frame entered RX FIFO");

  $display("[PASS] SiFive-compatible SPI standalone tests passed");
  $finish;
end

endmodule
