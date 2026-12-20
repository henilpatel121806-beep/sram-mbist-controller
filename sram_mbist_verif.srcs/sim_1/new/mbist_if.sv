`timescale 1ns / 1ps

interface mbist_if #(
    parameter int ADDR_WIDTH = 8,
    parameter int DATA_WIDTH = 32
)(
    input logic clk
);
    logic                  rst_n;
    logic                  bist_start;
    logic                  pattern_sel;
    logic                  stop_on_fail;

    // SRAM Bus Observation
    logic                  sram_cs;
    logic                  sram_we;
    logic [ADDR_WIDTH-1:0] sram_addr;
    logic [DATA_WIDTH-1:0] sram_wdata;
    logic [DATA_WIDTH-1:0] sram_rdata;

    // BIST Status & Yield Diagnostics
    logic                  bist_busy;
    logic                  bist_done;
    logic                  bist_pass;
    logic                  fail_flag;
    logic [ADDR_WIDTH-1:0] fail_addr;
    logic [DATA_WIDTH-1:0] fail_bit_mask;
    logic [2:0]            fail_element;
    logic [15:0]           fail_count;

    // Fault-Injection Knobs
    logic [2:0]            fault_type;
    logic [ADDR_WIDTH-1:0] fault_addr;
    logic [ADDR_WIDTH-1:0] aggressor_addr;
    logic [$clog2(DATA_WIDTH)-1:0] fault_bit;

    clocking drv_cb @(posedge clk);
        default input #1step output #1ns;
        output rst_n, bist_start, pattern_sel, stop_on_fail;
        output fault_type, fault_addr, aggressor_addr, fault_bit;
        input  bist_busy, bist_done;
    endclocking

    clocking mon_cb @(posedge clk);
        default input #1step;
        input rst_n, bist_start, pattern_sel, stop_on_fail;
        input sram_cs, sram_we, sram_addr, sram_wdata, sram_rdata;
        input bist_busy, bist_done, bist_pass;
        input fail_flag, fail_addr, fail_bit_mask, fail_element, fail_count;
        input fault_type, fault_addr, aggressor_addr, fault_bit;
    endclocking

endinterface