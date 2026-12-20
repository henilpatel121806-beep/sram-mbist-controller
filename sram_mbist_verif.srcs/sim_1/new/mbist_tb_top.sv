`timescale 1ns / 1ps

import mbist_verif_pkg::*;

module mbist_tb_top;

    localparam int ADDR_WIDTH = 8;
    localparam int DATA_WIDTH = 32;

    // 200 MHz System Clock (5.0 ns period)
    logic clk = 1'b0;
    always #2.5 clk = ~clk;

    mbist_if #(ADDR_WIDTH, DATA_WIDTH) vif (clk);

    // DUT: Parameterized March C- SRAM BIST Controller
    sram_mbist_ctrl #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .clk           (clk),
        .rst_n         (vif.rst_n),
        .bist_start    (vif.bist_start),
        .pattern_sel   (vif.pattern_sel),
        .stop_on_fail  (vif.stop_on_fail),
        .sram_cs       (vif.sram_cs),
        .sram_we       (vif.sram_we),
        .sram_addr     (vif.sram_addr),
        .sram_wdata    (vif.sram_wdata),
        .sram_rdata    (vif.sram_rdata),
        .bist_busy     (vif.bist_busy),
        .bist_done     (vif.bist_done),
        .bist_pass     (vif.bist_pass),
        .fail_flag     (vif.fail_flag),
        .fail_addr     (vif.fail_addr),
        .fail_bit_mask (vif.fail_bit_mask),
        .fail_element  (vif.fail_element),
        .fail_count    (vif.fail_count)
    );

    // Fault-Injectable 256x32 Synchronous SRAM Model
    sram_256x32_model #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_sram (
        .clk            (clk),
        .cs             (vif.sram_cs),
        .we             (vif.sram_we),
        .addr           (vif.sram_addr),
        .wdata          (vif.sram_wdata),
        .rdata          (vif.sram_rdata),
        .fault_type     (vif.fault_type),
        .fault_addr     (vif.fault_addr),
        .aggressor_addr (vif.aggressor_addr),
        .fault_bit      (vif.fault_bit)
    );

    // Bind SVA Protocol & Diagnostic Assertions
    mbist_sva #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_sva (
        .clk           (clk),
        .rst_n         (vif.rst_n),
        .bist_start    (vif.bist_start),
        .pattern_sel   (vif.pattern_sel),
        .stop_on_fail  (vif.stop_on_fail),
        .sram_cs       (vif.sram_cs),
        .sram_we       (vif.sram_we),
        .sram_addr     (vif.sram_addr),
        .sram_wdata    (vif.sram_wdata),
        .sram_rdata    (vif.sram_rdata),
        .bist_busy     (vif.bist_busy),
        .bist_done     (vif.bist_done),
        .bist_pass     (vif.bist_pass),
        .fail_flag     (vif.fail_flag),
        .fail_addr     (vif.fail_addr),
        .fail_bit_mask (vif.fail_bit_mask),
        .fail_element  (vif.fail_element),
        .fail_count    (vif.fail_count)
    );

    mailbox #(mbist_txn) gen2drv = new();
    mailbox #(mbist_txn) gen2sb  = new();
    mailbox #(mbist_txn) mon2sb  = new();
    event                drv_done;

    mbist_cov cov;
    mbist_gen gen;
    mbist_drv drv;
    mbist_mon mon;
    mbist_sb  sb;

    initial begin
        // Initialize all testbench-driven signals to prevent 'X' propagation during reset
        vif.rst_n          = 1'b0;
        vif.bist_start     = 1'b0;
        vif.pattern_sel    = '0;
        vif.stop_on_fail   = 1'b0;
        vif.fault_type     = '0;
        vif.fault_addr     = '0;
        vif.aggressor_addr = '0;
        vif.fault_bit      = '0;

        // Hold reset for 30 clock cycles (147.5 ns > 100 ns glbl.GSR window)
        repeat (30) @(posedge clk);
        vif.rst_n = 1'b1;
        @(posedge clk);

        cov = new();
        gen = new(gen2drv, gen2sb, drv_done, 16); // 8 directed + 16 random = 24 BIST runs
        drv = new(vif, gen2drv, drv_done);
        mon = new(vif, mon2sb);
        sb  = new(gen2sb, mon2sb, cov);

        fork
            drv.run();
            mon.run();
            sb.run();
        join_none

        gen.run();
        repeat (10) @(posedge clk);
        sb.report();
        $finish;
    end

endmodule