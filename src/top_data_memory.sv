import risc_pkg::*;

module top_data_memory #(
  parameter RESET_PC = 32'h0000,
  parameter logic [31:0] RAM_BASE_ADDR = 32'h8000_0000,
  parameter RAM_ADDR_WIDTH = 10,
  parameter LED_WIDTH = 3,
  parameter CLINT_BASE_ADDR = 32'h0200_0000,
  parameter PLIC_BASE_ADDR = 32'h0c00_0000,
  parameter int PLIC_SOURCE_COUNT = 8,
  parameter int PLIC_PRIORITY_WIDTH = 3,
  parameter LED_BASE_ADDR = 32'h1000_0000,
  parameter UART_BASE_ADDR = 32'h1000_0010,
  parameter int CLK_HZ = 12_000_000,
  parameter int UART_BAUD = 115_200,
  parameter int RAM_STALL_CYCLES = 2,
  parameter int ITLB_ENTRY_COUNT = 16,
  parameter int DTLB_ENTRY_COUNT = 16
)(
  input  logic                 clk,
  input  logic                 reset_n,
  output logic [LED_WIDTH-1:0] mmio_led,
  input  logic                 uart_rx,
  output logic                 uart_tx,
  input  logic                 spi_miso,
  output logic                 spi_mosi,
  output logic                 spi_sck,
  output logic [1:0]           spi_cs
);

logic        cpu_imem_req;
logic [31:0] cpu_imem_addr;
logic [31:0] cpu_imem_data;
logic        cpu_imem_ready;
logic        cpu_imem_rd_data_valid;

logic        cpu_dmem_req;
logic        cpu_dmem_wr_en;
mem_size_t   cpu_dmem_data_size;
logic [31:0] cpu_dmem_addr;
logic [31:0] cpu_dmem_wr_data;
logic        cpu_dmem_zero_extend;
logic [31:0] cpu_dmem_rd_data;
logic        cpu_dmem_ready;
logic        cpu_dmem_rd_data_valid;
logic        clint_msip;
logic        clint_mtip;
logic [63:0] clint_mtime;
logic        plic_meip;
logic        plic_seip;
logic [31:0] irq_pending;

always_comb begin
  irq_pending = 32'h0;
  irq_pending[IRQ_CAUSE_MSI] = clint_msip;
  irq_pending[IRQ_CAUSE_MTI] = clint_mtip;
  irq_pending[IRQ_CAUSE_MEI] = plic_meip;
  irq_pending[IRQ_CAUSE_SEI] = plic_seip;
end

cpu #(
  .RESET_PC        (RESET_PC),
  .ITLB_ENTRY_COUNT(ITLB_ENTRY_COUNT),
  .DTLB_ENTRY_COUNT(DTLB_ENTRY_COUNT)
) u_cpu (
  .clk              (clk),
  .reset_n          (reset_n),
  .irq_pending      (irq_pending),
  .time_value       (clint_mtime),
  .imem_req         (cpu_imem_req),
  .imem_addr        (cpu_imem_addr),
  .imem_data        (cpu_imem_data),
  .imem_ready       (cpu_imem_ready),
  .imem_rd_data_valid(cpu_imem_rd_data_valid),
  .dmem_req         (cpu_dmem_req),
  .dmem_wr_en       (cpu_dmem_wr_en),
  .dmem_data_size   (cpu_dmem_data_size),
  .dmem_addr        (cpu_dmem_addr),
  .dmem_wr_data     (cpu_dmem_wr_data),
  .dmem_zero_extend (cpu_dmem_zero_extend),
  .dmem_rd_data     (cpu_dmem_rd_data),
  .dmem_ready       (cpu_dmem_ready),
  .dmem_rd_data_valid(cpu_dmem_rd_data_valid)
);

bus_data_memory #(
  .RAM_BASE_ADDR     (RAM_BASE_ADDR),
  .RAM_ADDR_WIDTH    (RAM_ADDR_WIDTH),
  .LED_WIDTH         (LED_WIDTH),
  .CLINT_BASE_ADDR   (CLINT_BASE_ADDR),
  .PLIC_BASE_ADDR    (PLIC_BASE_ADDR),
  .PLIC_SOURCE_COUNT (PLIC_SOURCE_COUNT),
  .PLIC_PRIORITY_WIDTH(PLIC_PRIORITY_WIDTH),
  .LED_BASE_ADDR     (LED_BASE_ADDR),
  .UART_BASE_ADDR    (UART_BASE_ADDR),
  .CLK_HZ            (CLK_HZ),
  .UART_BAUD         (UART_BAUD),
  .RAM_STALL_CYCLES  (RAM_STALL_CYCLES)
) u_bus (
  .clk                  (clk),
  .reset_n              (reset_n),
  .cpu_imem_req         (cpu_imem_req),
  .cpu_imem_addr        (cpu_imem_addr),
  .cpu_imem_data        (cpu_imem_data),
  .cpu_imem_ready       (cpu_imem_ready),
  .cpu_imem_rd_data_valid(cpu_imem_rd_data_valid),
  .cpu_dmem_req         (cpu_dmem_req),
  .cpu_dmem_wr_en       (cpu_dmem_wr_en),
  .cpu_dmem_data_size   (cpu_dmem_data_size),
  .cpu_dmem_addr        (cpu_dmem_addr),
  .cpu_dmem_wr_data     (cpu_dmem_wr_data),
  .cpu_dmem_zero_extend (cpu_dmem_zero_extend),
  .cpu_dmem_rd_data     (cpu_dmem_rd_data),
  .cpu_dmem_ready       (cpu_dmem_ready),
  .cpu_dmem_rd_data_valid(cpu_dmem_rd_data_valid),
  .mmio_led             (mmio_led),
  .clint_msip           (clint_msip),
  .clint_mtip           (clint_mtip),
  .clint_mtime          (clint_mtime),
  .plic_meip            (plic_meip),
  .plic_seip            (plic_seip),
  .uart_rx              (uart_rx),
  .uart_tx              (uart_tx),
  .spi_miso(spi_miso), .spi_mosi(spi_mosi), .spi_sck(spi_sck), .spi_cs(spi_cs)
);

endmodule
