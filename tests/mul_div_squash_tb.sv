`timescale 1ns/1ps
import risc_pkg::*;

module mul_div_squash_tb;
  logic clk = 0;
  logic reset_n = 0;
  logic squash = 0;
  id_ex_t injected = '0;
  bit accepted;
  bit completed;

  always #5 clk = ~clk;
  cpu dut (
    .clk(clk), .reset_n(reset_n),
    .irq_pending(32'h0), .time_value(64'h0),
    .imem_req(), .imem_addr(), .imem_data(32'h0),
    .imem_ready(1'b0), .imem_rd_data_valid(1'b0),
    .dmem_req(), .dmem_wr_en(), .dmem_data_size(), .dmem_addr(),
    .dmem_wr_data(), .dmem_zero_extend(), .dmem_rd_data(32'h0),
    .dmem_ready(1'b0), .dmem_rd_data_valid(1'b0)
  );

  initial begin
    // Isolate CPU multiply/divide ownership from fetch and memory timing.
    // This injects a squash; it does not establish natural pipeline reachability.
    force dut.id_ex = injected;
    force dut.ex_mem = '0;
    force dut.fetch_enable = 1'b0;
    force dut.fetch_stall = 1'b0;
    force dut.memory_stall = 1'b0;
    force dut.redirect_fire = 1'b0;
    force dut.retire_squash = squash;

    repeat (3) @(negedge clk);
    reset_n = 1;
    injected.valid = 1;
    injected.mul_div_req = 1;
    injected.mul_div_op = MULDIV_DIVU;
    injected.rs1_data = 1000;
    injected.rs2_data = 7;
    injected.fwd_a_sel = FWD_RF;
    injected.fwd_b_sel = FWD_RF;
    @(posedge clk);
    if (!dut.mul_div_fire) $fatal(1, "Setup failed: divide was not accepted");
    repeat (5) @(negedge clk);
    if (dut.mul_div_unit_ready || !dut.mul_div_inflight_q)
      $fatal(1, "Setup failed: divide is not active at squash");

    squash = 1;
    injected = '0;
    @(posedge clk);
    #1;
    $display("[INFO] Squashed an active divide");
    @(negedge clk);
    squash = 0;
    release dut.ex_mem;
    injected.valid = 1;
    injected.pc = 32'h100;
    injected.rd_addr = 5'd16;
    injected.rf_wr_en = 1;
    injected.rf_wr_data_sel = WB_SRC_ALU;
    injected.retire_action = RETIRE_NORMAL;
    injected.mul_div_req = 1;
    injected.mul_div_op = MULDIV_MUL;
    injected.rs1_data = 13;
    injected.rs2_data = 17;
    injected.fwd_a_sel = FWD_RF;
    injected.fwd_b_sel = FWD_RF;

    accepted = 0;
    completed = 0;
    for (int i = 0; i < 80; ++i) begin
      @(posedge clk);
      if (dut.mul_div_fire) accepted = 1;
      if (dut.wb_commit && dut.mem_wb.rd_addr == 5'd16) begin
        $display("[INFO] Multiply WB: data=%0d, request accepted=%b",
                 dut.mem_wb.wb_data, accepted);
        // Wait for the actual register-file write, not just the WB bus.
        #1;
        $display("[INFO] Stored x16=%0d; multiply expects 221, abandoned divide yields 142",
                 dut.u_register_file.regs[16]);
        if (dut.u_register_file.regs[16] !== 32'd221)
          $fatal(1, "Replacement multiply wrote the wrong register value");
        if (!accepted) $fatal(1, "Multiply retired without request acceptance");
        completed = 1;
        break;
      end
      #1;
      if (injected.valid && dut.execute_complete && !accepted)
        $display("[INFO] Completion before multiply acceptance; allowing pipeline to advance");
      if (dut.ex_mem.valid && dut.ex_mem.pc == 32'h100) begin
        $display("[INFO] Multiply advanced to EX/MEM with result=%0d",
                 dut.ex_mem.forward_data);
        @(negedge clk);
        injected = '0;
      end
    end
    if (!completed) $fatal(1, "Replacement multiply did not complete");
    @(negedge clk);
    injected = '0;
    repeat (40) begin
      @(posedge clk);
      #1;
      if (dut.execute_complete)
        $fatal(1, "Unexpected response after replacement completed");
    end
    $display("[PASS] Squashed divide cannot complete a replacement multiply");
    $finish;
  end

  initial begin
    #10000;
    $fatal(1, "Multiply/divide squash test timeout");
  end
endmodule
