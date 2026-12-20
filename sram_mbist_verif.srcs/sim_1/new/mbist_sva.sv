`timescale 1ns / 1ps

module mbist_sva #(
    parameter int ADDR_WIDTH = 8,
    parameter int DATA_WIDTH = 32
)(
    input logic                  clk,
    input logic                  rst_n,
    input logic                  bist_start,
    input logic                  pattern_sel,
    input logic                  stop_on_fail,
    input logic                  sram_cs,
    input logic                  sram_we,
    input logic [ADDR_WIDTH-1:0] sram_addr,
    input logic [DATA_WIDTH-1:0] sram_wdata,
    input logic [DATA_WIDTH-1:0] sram_rdata,
    input logic                  bist_busy,
    input logic                  bist_done,
    input logic                  bist_pass,
    input logic                  fail_flag,
    input logic [ADDR_WIDTH-1:0] fail_addr,
    input logic [DATA_WIDTH-1:0] fail_bit_mask,
    input logic [2:0]            fail_element,
    input logic [15:0]           fail_count
);

    localparam logic [ADDR_WIDTH-1:0] MAX_ADDR = {ADDR_WIDTH{1'b1}};
    localparam logic [ADDR_WIDTH-1:0] MIN_ADDR = {ADDR_WIDTH{1'b0}};

    // 1. Write enable must never assert when chip select is deasserted
    property p_we_requires_cs;
        @(posedge clk) disable iff (!rst_n)
        sram_we |-> sram_cs;
    endproperty
    assert_we_requires_cs: assert property (p_we_requires_cs)
        else $error("[SVA FAIL] sram_we asserted while sram_cs is low at %0t", $time);

    // 2. BIST cannot assert both bist_busy and bist_done simultaneously
    property p_busy_done_mutex;
        @(posedge clk) disable iff (!rst_n)
        !(bist_busy && bist_done);
    endproperty
    assert_busy_done_mutex: assert property (p_busy_done_mutex)
        else $error("[SVA FAIL] bist_busy and bist_done asserted simultaneously at %0t", $time);

    // 3. When idle (not busy), SRAM chip select must stay low (no spurious memory access)
    property p_no_access_when_idle;
        @(posedge clk) disable iff (!rst_n)
        (!bist_busy) |-> (!sram_cs);
    endproperty
    assert_no_access_when_idle: assert property (p_no_access_when_idle)
        else $error("[SVA FAIL] sram_cs active while bist_busy is low at %0t", $time);

    // 4. bist_pass can only be high when bist_done is high and fail_flag is low
    property p_pass_requires_done_no_fail;
        @(posedge clk) disable iff (!rst_n)
        bist_pass |-> (bist_done && !fail_flag);
    endproperty
    assert_pass_requires_done_no_fail: assert property (p_pass_requires_done_no_fail)
        else $error("[SVA FAIL] bist_pass asserted without bist_done or with fail_flag=1 at %0t", $time);

    // 5. Once fail_flag latches high during a BIST run, it remains sticky until next bist_start
    property p_fail_flag_sticky;
        @(posedge clk) disable iff (!rst_n)
        (fail_flag && !$rose(bist_start)) |=> fail_flag;
    endproperty
    assert_fail_flag_sticky: assert property (p_fail_flag_sticky)
        else $error("[SVA FAIL] fail_flag dropped mid-run at %0t", $time);

    // 6. Diagnostic fail_bit_mask must be non-zero whenever fail_flag is asserted
    property p_fail_mask_nonzero;
        @(posedge clk) disable iff (!rst_n)
        fail_flag |-> (|fail_bit_mask);
    endproperty
    assert_fail_mask_nonzero: assert property (p_fail_mask_nonzero)
        else $error("[SVA FAIL] fail_flag asserted with zero fail_bit_mask at %0t", $time);

    // 7. fail_element must always identify a valid read-check March phase (M1..M5 -> 2..6)
    property p_fail_element_valid;
        @(posedge clk) disable iff (!rst_n)
        fail_flag |-> (fail_element inside {[3'd2:3'd6]});
    endproperty
    assert_fail_element_valid: assert property (p_fail_element_valid)
        else $error("[SVA FAIL] invalid fail_element (%0d) logged at %0t", fail_element, $time);

    // 8. In stop_on_fail mode, BIST must assert bist_done on the very next cycle after fail_flag
    property p_stop_on_fail_halt;
        @(posedge clk) disable iff (!rst_n)
        ($rose(fail_flag) && stop_on_fail) |-> bist_done;
    endproperty
    assert_stop_on_fail_halt: assert property (p_stop_on_fail_halt)
        else $error("[SVA FAIL] stop_on_fail=1 failed to assert bist_done immediately on defect at %0t", $time);

    // 9. Cover properties for key March C- milestones
    cover_clean_pass:      cover property (@(posedge clk) disable iff (!rst_n) $rose(bist_done) && bist_pass);
    cover_defect_detected: cover property (@(posedge clk) disable iff (!rst_n) $rose(fail_flag));
    cover_stop_on_fail:    cover property (@(posedge clk) disable iff (!rst_n) $rose(bist_done) && fail_flag && stop_on_fail);

endmodule