`timescale 1ps/1ps

module test_bench();

  // ----------------------------------------------------------------
  // Harness parameters
  //   Tests report completion through LED MMIO:
  //     1 = pass
  //     2 = fail
  //   MAX_CYCLES counts CPU clock cycles.
  // ----------------------------------------------------------------
  // parameter int MAX_CYCLES = 1_000_000;
  parameter int MAX_CYCLES = 50_000;
  localparam int LED_WIDTH = 3;
  localparam logic [LED_WIDTH-1:0] TEST_PASS_LED = 3'h1;
  localparam logic [LED_WIDTH-1:0] TEST_FAIL_LED = 3'h2;
  localparam logic [LED_WIDTH-1:0] TEST_UART_READY_LED = 3'h4;
  localparam int CLK_HZ = 100_000_000;
  localparam int UART_BAUD = 115_200;
  localparam int UART_CLKS_PER_BIT = CLK_HZ / UART_BAUD;
  localparam int UART_MAX_CAPTURED_BYTES = 256;

  logic clk_100mhz;
  logic clk_12mhz;
  logic reset_n;
  integer cycle_count = 0;
  logic uart_rx;
  logic uart_tx;
  wire spi_sck;
  wire [1:0] spi_cs;
  logic spi_reply_bit = 1'b1;
  wire spi_miso = spi_cs[0] ? 1'b1 : spi_reply_bit;
  logic [3:0] led;
  logic [LED_WIDTH-1:0] mmio_led;
  logic [7:0] uart_tx_bytes [0:UART_MAX_CAPTURED_BYTES-1];
  integer uart_tx_count = 0;
  integer uart_rx_stimulus;
  integer uart_rx_stimulus_valid;
  integer uart_rx_stimulus_file;

  // Mode 0, MSB first. The simulated device returns bytes from the stimulus
  // file while CS0 remains asserted by the test program.
  initial begin : spi_device
    string path;
    integer fd;
    integer stimulus_requested;
    logic [7:0] data;

    stimulus_requested = $value$plusargs("SPI_RX_FILE=%s", path);
    if (!stimulus_requested) path = "spi_rx_stimulus.hex";
    fd = $fopen(path, "r");

    if (fd) begin
      wait (soc_reset_n && spi_cs[0] === 1'b0);
      while ($fscanf(fd, "%h", data) == 1) begin
        for (int bit_idx = 7; bit_idx >= 0; bit_idx--) begin
          spi_reply_bit = data[bit_idx];
          @(posedge spi_sck);
          if (spi_cs[0] !== 1'b0) $fatal(1, "SPI response interrupted");
          @(negedge spi_sck);
        end
      end
      if (!$feof(fd)) $fatal(1, "Malformed SPI response file %s", path);
      $fclose(fd);
      spi_reply_bit = 1'b1;
    end else if (stimulus_requested) begin
      $fatal(1, "Cannot open SPI response file %s", path);
    end
  end

  wire [15:0] ddr3_dq;
  wire [1:0]  ddr3_dqs_n;
  wire [1:0]  ddr3_dqs_p;
  wire [13:0] ddr3_addr;
  wire [2:0]  ddr3_ba;
  wire        ddr3_ras_n;
  wire        ddr3_cas_n;
  wire        ddr3_we_n;
  wire        ddr3_reset_n;
  wire [0:0]  ddr3_ck_p;
  wire [0:0]  ddr3_ck_n;
  wire [0:0]  ddr3_cke;
  wire [0:0]  ddr3_cs_n;
  wire [1:0]  ddr3_dm;
  wire [0:0]  ddr3_odt;

  wire soc_clk = clk_100mhz;
  wire soc_reset_n = dut.soc_reset_n;

  typedef enum logic [1:0] {
    UART_MON_IDLE = 2'b00,
    UART_MON_DATA = 2'b01,
    UART_MON_STOP = 2'b10
  } uart_mon_state_t;

  uart_mon_state_t uart_mon_state;
  integer          uart_sample_count;
  logic [2:0]      uart_bit_index;
  logic [7:0]      uart_tx_byte;

  task automatic send_uart_rx_byte(input logic [7:0] data);
    integer bit_index;
    begin
      @(negedge soc_clk);
      uart_rx = 1'b0;
      repeat (UART_CLKS_PER_BIT) @(negedge soc_clk);

      for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
        uart_rx = data[bit_index];
        repeat (UART_CLKS_PER_BIT) @(negedge soc_clk);
      end

      uart_rx = 1'b1;
      repeat (UART_CLKS_PER_BIT) @(negedge soc_clk);
    end
  endtask

  assign mmio_led = led[3:1];

  // 100 MHz and 12 MHz board clocks, in ps.
  always #5000  clk_100mhz = ~clk_100mhz;
  always #41667 clk_12mhz = ~clk_12mhz;

  fpga_top #(
    .CLK_HZ(CLK_HZ),
    .UART_BAUD(UART_BAUD)
  ) dut (
    .clk_100mhz(clk_100mhz),
    .clk_12mhz(clk_12mhz),
    .reset_n(reset_n),
    .ddr3_dqs_n(ddr3_dqs_n),
    .ddr3_dq(ddr3_dq),
    .ddr3_dqs_p(ddr3_dqs_p),
    .ddr3_addr(ddr3_addr),
    .ddr3_ba(ddr3_ba),
    .ddr3_ras_n(ddr3_ras_n),
    .ddr3_cas_n(ddr3_cas_n),
    .ddr3_we_n(ddr3_we_n),
    .ddr3_reset_n(ddr3_reset_n),
    .ddr3_ck_p(ddr3_ck_p),
    .ddr3_ck_n(ddr3_ck_n),
    .ddr3_cke(ddr3_cke),
    .ddr3_cs_n(ddr3_cs_n),
    .ddr3_dm(ddr3_dm),
    .ddr3_odt(ddr3_odt),
    .uart_rx(uart_rx),
    .uart_tx(uart_tx),
    .spi_miso(spi_miso),
    .spi_mosi(),
    .spi_sck(spi_sck),
    .spi_cs(spi_cs),
    .led(led)
  );

  ddr3_model u_ddr3_model (
    .rst_n(ddr3_reset_n),
    .ck(ddr3_ck_p[0]),
    .ck_n(ddr3_ck_n[0]),
    .cke(ddr3_cke[0]),
    .cs_n(ddr3_cs_n[0]),
    .ras_n(ddr3_ras_n),
    .cas_n(ddr3_cas_n),
    .we_n(ddr3_we_n),
    .dm_tdqs(ddr3_dm),
    .ba(ddr3_ba),
    .addr(ddr3_addr),
    .dq(ddr3_dq),
    .dqs(ddr3_dqs_p),
    .dqs_n(ddr3_dqs_n),
    .tdqs_n(),
    .odt(ddr3_odt[0])
  );

  // ----------------------------------------------------------------
  // Halt detection + timeout
  // ----------------------------------------------------------------
  always @(posedge soc_reset_n) begin
    $display("[INFO] SoC reset released at %0t", $time);
  end

  always @(posedge soc_clk) begin
    cycle_count <= cycle_count + 1;

    if (soc_reset_n && mmio_led == TEST_PASS_LED) begin
      $display("[PASS] pass LED detected at cycle %0d", cycle_count);
      $finish;
    end

    if (soc_reset_n && mmio_led == TEST_FAIL_LED) begin
      $display("[FAIL] fail LED detected at cycle %0d", cycle_count);
      $finish;
    end

    if (cycle_count >= MAX_CYCLES) begin
      $display("[FAIL] timeout after %0d cycles", MAX_CYCLES);
      $finish;
    end
  end

  // ----------------------------------------------------------------
  // UART TX capture
  // ----------------------------------------------------------------
  always @(negedge soc_clk or negedge soc_reset_n) begin
    if (!soc_reset_n) begin
      uart_mon_state    <= UART_MON_IDLE;
      uart_sample_count <= 0;
      uart_bit_index    <= '0;
      uart_tx_byte      <= '0;
      uart_tx_count     <= 0;
    end else begin
      unique case (uart_mon_state)
        UART_MON_IDLE: begin
          if (uart_tx == 1'b0) begin
            uart_mon_state    <= UART_MON_DATA;
            uart_sample_count <= UART_CLKS_PER_BIT + (UART_CLKS_PER_BIT / 2) - 1;
            uart_bit_index    <= '0;
            uart_tx_byte      <= '0;
          end
        end

        UART_MON_DATA: begin
          if (uart_sample_count == 0) begin
            uart_tx_byte[uart_bit_index] <= uart_tx;
            if (uart_bit_index == 3'd7) begin
              uart_mon_state    <= UART_MON_STOP;
              uart_sample_count <= UART_CLKS_PER_BIT - 1;
            end else begin
              uart_bit_index    <= uart_bit_index + 1'b1;
              uart_sample_count <= UART_CLKS_PER_BIT - 1;
            end
          end else begin
            uart_sample_count <= uart_sample_count - 1;
          end
        end

        UART_MON_STOP: begin
          if (uart_sample_count == 0) begin
            if (uart_tx_count < UART_MAX_CAPTURED_BYTES) begin
              uart_tx_bytes[uart_tx_count] <= uart_tx_byte;
              uart_tx_count <= uart_tx_count + 1;
            end
            uart_mon_state <= UART_MON_IDLE;
          end else begin
            uart_sample_count <= uart_sample_count - 1;
          end
        end

        default: begin
          uart_mon_state <= UART_MON_IDLE;
        end
      endcase
    end
  end

  initial begin
    clk_100mhz = 0;
    clk_12mhz = 0;
    reset_n = 0;
    uart_rx = 1;
    #200000 reset_n = 1;

    uart_rx_stimulus_valid = $value$plusargs("UART_RX_BYTE=%h", uart_rx_stimulus);
    if (!uart_rx_stimulus_valid) begin
      uart_rx_stimulus_file = $fopen("uart_rx_stimulus.hex", "r");
      if (uart_rx_stimulus_file != 0) begin
        uart_rx_stimulus_valid = $fscanf(uart_rx_stimulus_file, "%h", uart_rx_stimulus);
        $fclose(uart_rx_stimulus_file);
      end
    end
    if (uart_rx_stimulus_valid) begin
      wait (soc_reset_n && (mmio_led == TEST_UART_READY_LED));
      $display("[INFO] UART RX sending 0x%02h at cycle %0d, time %0t",
               uart_rx_stimulus[7:0], cycle_count, $time);
      send_uart_rx_byte(uart_rx_stimulus[7:0]);
      $display("[INFO] UART RX sent 0x%02h at cycle %0d, time %0t",
               uart_rx_stimulus[7:0], cycle_count, $time);
    end
  end

endmodule
