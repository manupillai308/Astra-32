module mmio_spi #(
  parameter int FIFO_DEPTH = 8,
  parameter int CHIP_SELECT_COUNT = 2
)(
  input  logic                         clk,
  input  logic                         reset_n,

  input  logic                         req,
  input  logic                         wr_en,
  input  logic [31:0]                  addr,
  input  logic [31:0]                  wr_data,
  output logic [31:0]                  rd_data,
  output logic                         busy,
  output logic                         irq,

  input  logic                         spi_miso,
  output logic                         spi_sck,
  output logic                         spi_mosi,
  output logic [CHIP_SELECT_COUNT-1:0] spi_cs
);

localparam logic [7:0] SCKDIV_OFFSET  = 8'h00;
localparam logic [7:0] SCKMODE_OFFSET = 8'h04;
localparam logic [7:0] CSID_OFFSET    = 8'h10;
localparam logic [7:0] CSDEF_OFFSET   = 8'h14;
localparam logic [7:0] CSMODE_OFFSET  = 8'h18;
localparam logic [7:0] DELAY0_OFFSET  = 8'h28;
localparam logic [7:0] DELAY1_OFFSET  = 8'h2c;
localparam logic [7:0] FMT_OFFSET     = 8'h40;
localparam logic [7:0] TXDATA_OFFSET  = 8'h48;
localparam logic [7:0] RXDATA_OFFSET  = 8'h4c;
localparam logic [7:0] TXMARK_OFFSET  = 8'h50;
localparam logic [7:0] RXMARK_OFFSET  = 8'h54;
localparam logic [7:0] FCTRL_OFFSET   = 8'h60;
localparam logic [7:0] FFMT_OFFSET    = 8'h64;
localparam logic [7:0] IE_OFFSET      = 8'h70;
localparam logic [7:0] IP_OFFSET      = 8'h74;

localparam logic [1:0] CSMODE_AUTO = 2'd0;
localparam logic [1:0] CSMODE_HOLD = 2'd2;

localparam int FIFO_PTR_WIDTH = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);
localparam int FIFO_COUNT_WIDTH = $clog2(FIFO_DEPTH + 1);
localparam int CSID_WIDTH = (CHIP_SELECT_COUNT <= 1) ? 1 :
                            $clog2(CHIP_SELECT_COUNT);

typedef enum logic {
  SPI_IDLE,
  SPI_TRANSFER
} spi_state_t;

logic [11:0] sckdiv_q;
logic [1:0] sckmode_q;
logic [CSID_WIDTH-1:0] csid_q;
logic [CHIP_SELECT_COUNT-1:0] csdef_q;
logic [1:0] csmode_q;
logic [31:0] delay0_q;
logic [31:0] delay1_q;
logic [19:0] fmt_q;
logic fctrl_q;
logic [31:0] ffmt_q;
logic [2:0] txmark_q;
logic [2:0] rxmark_q;
logic [1:0] ie_q;

logic [7:0] tx_fifo [0:FIFO_DEPTH-1];
logic [7:0] rx_fifo [0:FIFO_DEPTH-1];
logic [FIFO_PTR_WIDTH-1:0] tx_read_ptr_q;
logic [FIFO_PTR_WIDTH-1:0] tx_write_ptr_q;
logic [FIFO_PTR_WIDTH-1:0] rx_read_ptr_q;
logic [FIFO_PTR_WIDTH-1:0] rx_write_ptr_q;
logic [FIFO_COUNT_WIDTH-1:0] tx_count_q;
logic [FIFO_COUNT_WIDTH-1:0] rx_count_q;

spi_state_t spi_state_q;
logic [11:0] divider_count_q;
logic trailing_edge_q;
logic [2:0] bit_index_q;
logic [7:0] tx_shift_q;
logic [7:0] rx_shift_q;

logic tx_full;
logic rx_empty;
logic rx_full;
logic tx_push;
logic tx_pop;
logic rx_pop;
logic rx_push;
logic divider_done;
logic frame_done;
logic fmt_lsb_first;
logic fmt_tx_only;
logic [7:0] sampled_rx_data;
logic [FIFO_COUNT_WIDTH:0] tx_occupancy;
logic [1:0] ip;
logic cs_active_q;

assign tx_full = (tx_count_q == FIFO_DEPTH);
assign rx_empty = (rx_count_q == 0);
assign rx_full = (rx_count_q == FIFO_DEPTH);

assign tx_push = req && wr_en && (addr[7:0] == TXDATA_OFFSET) && !tx_full;
assign tx_pop = (spi_state_q == SPI_IDLE) && (tx_count_q != 0);
assign rx_pop = req && !wr_en && (addr[7:0] == RXDATA_OFFSET) && !rx_empty;

assign divider_done = (divider_count_q == sckdiv_q);
assign frame_done = (spi_state_q == SPI_TRANSFER) && divider_done &&
                    trailing_edge_q && (bit_index_q == 3'd7);
assign rx_push = frame_done && !fmt_tx_only && (!rx_full || rx_pop);

assign fmt_lsb_first = fmt_q[2];
assign fmt_tx_only = fmt_q[3];

always_comb begin
  sampled_rx_data = rx_shift_q;
  sampled_rx_data[fmt_lsb_first ? bit_index_q : (3'd7 - bit_index_q)] = spi_miso;
end

// Keep the active frame in the occupancy count so TXWM does not indicate
// completion before the final bit has left MOSI.
assign tx_occupancy = tx_count_q + ((spi_state_q == SPI_TRANSFER) ? 1'b1 : 1'b0);
assign ip[0] = (tx_occupancy < txmark_q);
assign ip[1] = (rx_count_q > rxmark_q);
assign irq = |(ie_q & ip);

// Reads complete one cycle after req, matching the other Astra-32 MMIO blocks.
assign busy = req && !wr_en;

always_comb begin
  spi_cs = csdef_q;

  if (cs_active_q) begin
    spi_cs[csid_q] = ~csdef_q[csid_q];
  end
end

always_ff @(posedge clk or negedge reset_n) begin
  if (!reset_n) begin
    rd_data <= 32'h0;
  end else if (req && !wr_en) begin
    unique case (addr[7:0])
      SCKDIV_OFFSET:  rd_data <= {20'h0, sckdiv_q};
      SCKMODE_OFFSET: rd_data <= {30'h0, sckmode_q};
      CSID_OFFSET:    rd_data <= {{(32-CSID_WIDTH){1'b0}}, csid_q};
      CSDEF_OFFSET:   rd_data <= {{(32-CHIP_SELECT_COUNT){1'b0}}, csdef_q};
      CSMODE_OFFSET:  rd_data <= {30'h0, csmode_q};
      DELAY0_OFFSET:  rd_data <= delay0_q;
      DELAY1_OFFSET:  rd_data <= delay1_q;
      FMT_OFFSET:     rd_data <= {12'h0, fmt_q};
      TXDATA_OFFSET:  rd_data <= {tx_full, 31'h0};
      RXDATA_OFFSET:  rd_data <= rx_empty ? 32'h8000_0000 :
                                      {24'h0, rx_fifo[rx_read_ptr_q]};
      TXMARK_OFFSET:  rd_data <= {29'h0, txmark_q};
      RXMARK_OFFSET:  rd_data <= {29'h0, rxmark_q};
      FCTRL_OFFSET:   rd_data <= {31'h0, fctrl_q};
      FFMT_OFFSET:    rd_data <= ffmt_q;
      IE_OFFSET:      rd_data <= {30'h0, ie_q};
      IP_OFFSET:      rd_data <= {30'h0, ip};
      default:        rd_data <= 32'h0;
    endcase
  end
end

always_ff @(posedge clk or negedge reset_n) begin
  if (!reset_n) begin
    sckdiv_q <= 12'h3;
    sckmode_q <= 2'b00;
    csid_q <= '0;
    csdef_q <= '1;
    csmode_q <= CSMODE_AUTO;
    delay0_q <= 32'h0001_0001;
    delay1_q <= 32'h0000_0001;
    fmt_q <= 20'h8_0000;
    fctrl_q <= 1'b0;
    ffmt_q <= 32'h0;
    txmark_q <= 3'd0;
    rxmark_q <= 3'd0;
    ie_q <= 2'b00;

    tx_read_ptr_q <= '0;
    tx_write_ptr_q <= '0;
    rx_read_ptr_q <= '0;
    rx_write_ptr_q <= '0;
    tx_count_q <= '0;
    rx_count_q <= '0;

    spi_state_q <= SPI_IDLE;
    divider_count_q <= '0;
    trailing_edge_q <= 1'b0;
    bit_index_q <= '0;
    tx_shift_q <= '0;
    rx_shift_q <= '0;
    spi_sck <= 1'b0;
    spi_mosi <= 1'b0;
    cs_active_q <= 1'b0;
  end else begin
    if (req && wr_en) begin
      unique case (addr[7:0])
        SCKDIV_OFFSET:  sckdiv_q <= wr_data[11:0];
        SCKMODE_OFFSET: sckmode_q <= wr_data[1:0];
        CSID_OFFSET: begin
          csid_q <= wr_data[CSID_WIDTH-1:0];
          cs_active_q <= 1'b0;
        end
        CSDEF_OFFSET: begin
          csdef_q <= wr_data[CHIP_SELECT_COUNT-1:0];
          cs_active_q <= 1'b0;
        end
        CSMODE_OFFSET: begin
          csmode_q <= wr_data[1:0];
          if (wr_data[1:0] != CSMODE_HOLD) cs_active_q <= 1'b0;
        end
        DELAY0_OFFSET: delay0_q <= wr_data & 32'h00ff_00ff;
        DELAY1_OFFSET: delay1_q <= wr_data & 32'h00ff_00ff;
        FMT_OFFSET:    fmt_q <= wr_data[19:0];
        TXMARK_OFFSET: txmark_q <= wr_data[2:0];
        RXMARK_OFFSET: rxmark_q <= wr_data[2:0];
        FCTRL_OFFSET:  fctrl_q <= wr_data[0];
        FFMT_OFFSET:   ffmt_q <= wr_data;
        IE_OFFSET:     ie_q <= wr_data[1:0];
        default: begin
        end
      endcase
    end

    if (tx_push) begin
      tx_fifo[tx_write_ptr_q] <= wr_data[7:0];
      tx_write_ptr_q <= (tx_write_ptr_q == FIFO_DEPTH - 1) ?
                        '0 : tx_write_ptr_q + 1'b1;
    end
    if (tx_pop) begin
      tx_read_ptr_q <= (tx_read_ptr_q == FIFO_DEPTH - 1) ?
                       '0 : tx_read_ptr_q + 1'b1;
    end

    unique case ({tx_push, tx_pop})
      2'b10: tx_count_q <= tx_count_q + 1'b1;
      2'b01: tx_count_q <= tx_count_q - 1'b1;
      default: begin
      end
    endcase

    if (rx_push) begin
      rx_fifo[rx_write_ptr_q] <= sckmode_q[0] ? sampled_rx_data : rx_shift_q;
      rx_write_ptr_q <= (rx_write_ptr_q == FIFO_DEPTH - 1) ?
                        '0 : rx_write_ptr_q + 1'b1;
    end
    if (rx_pop) begin
      rx_read_ptr_q <= (rx_read_ptr_q == FIFO_DEPTH - 1) ?
                       '0 : rx_read_ptr_q + 1'b1;
    end

    unique case ({rx_push, rx_pop})
      2'b10: rx_count_q <= rx_count_q + 1'b1;
      2'b01: rx_count_q <= rx_count_q - 1'b1;
      default: begin
      end
    endcase

    unique case (spi_state_q)
      SPI_IDLE: begin
        spi_sck <= sckmode_q[1];
        divider_count_q <= '0;
        trailing_edge_q <= 1'b0;
        bit_index_q <= '0;
        rx_shift_q <= '0;

        if (tx_count_q != 0) begin
          tx_shift_q <= tx_fifo[tx_read_ptr_q];
          if (csmode_q != 2'd3) cs_active_q <= 1'b1;
          if (!sckmode_q[0]) begin
            spi_mosi <= fmt_lsb_first ? tx_fifo[tx_read_ptr_q][0] :
                                         tx_fifo[tx_read_ptr_q][7];
          end
          spi_state_q <= SPI_TRANSFER;
        end
      end

      SPI_TRANSFER: begin
        if (divider_done) begin
          divider_count_q <= '0;

          if (!trailing_edge_q) begin
            spi_sck <= ~sckmode_q[1];
            trailing_edge_q <= 1'b1;

            if (sckmode_q[0]) begin
              spi_mosi <= fmt_lsb_first ? tx_shift_q[bit_index_q] :
                                           tx_shift_q[3'd7 - bit_index_q];
            end else begin
              rx_shift_q[fmt_lsb_first ? bit_index_q :
                         (3'd7 - bit_index_q)] <= spi_miso;
            end
          end else begin
            spi_sck <= sckmode_q[1];
            trailing_edge_q <= 1'b0;

            if (sckmode_q[0]) begin
              rx_shift_q[fmt_lsb_first ? bit_index_q :
                         (3'd7 - bit_index_q)] <= spi_miso;
            end

            if (bit_index_q == 3'd7) begin
              spi_state_q <= SPI_IDLE;
              if (csmode_q == CSMODE_AUTO) cs_active_q <= 1'b0;
            end else begin
              bit_index_q <= bit_index_q + 1'b1;
              if (!sckmode_q[0]) begin
                spi_mosi <= fmt_lsb_first ? tx_shift_q[bit_index_q + 1'b1] :
                                            tx_shift_q[3'd6 - bit_index_q];
              end
            end
          end
        end else begin
          divider_count_q <= divider_count_q + 1'b1;
        end
      end
    endcase
  end
end

endmodule
