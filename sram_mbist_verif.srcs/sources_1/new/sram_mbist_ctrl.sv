`timescale 1ns / 1ps

module sram_mbist_ctrl #(
    parameter int ADDR_WIDTH = 8,
    parameter int DATA_WIDTH = 32
)(
    input  logic                  clk,
    input  logic                  rst_n,

    // BIST Control & Configuration
    input  logic                  bist_start,
    input  logic                  pattern_sel,   // 0: Solid (0x0/0xF), 1: Checkerboard (0xA/0x5)
    input  logic                  stop_on_fail,  // 1: Halt on first defect, 0: Run full March C-

    // Synchronous Single-Port SRAM Interface
    output logic                  sram_cs,
    output logic                  sram_we,
    output logic [ADDR_WIDTH-1:0] sram_addr,
    output logic [DATA_WIDTH-1:0] sram_wdata,
    input  logic [DATA_WIDTH-1:0] sram_rdata,

    // BIST Status & Yield Diagnostic Outputs
    output logic                  bist_busy,
    output logic                  bist_done,
    output logic                  bist_pass,
    output logic                  fail_flag,
    output logic [ADDR_WIDTH-1:0] fail_addr,
    output logic [DATA_WIDTH-1:0] fail_bit_mask,
    output logic [2:0]            fail_element,
    output logic [15:0]           fail_count
);

    localparam logic [ADDR_WIDTH-1:0] MAX_ADDR = {ADDR_WIDTH{1'b1}};
    localparam logic [ADDR_WIDTH-1:0] MIN_ADDR = {ADDR_WIDTH{1'b0}};

    // Data Background Patterns
    logic [DATA_WIDTH-1:0] bg_zero;
    logic [DATA_WIDTH-1:0] bg_one;

    assign bg_zero = pattern_sel ? {(DATA_WIDTH/2){2'b10}} : {DATA_WIDTH{1'b0}}; // 0xAAAA_AAAA or 0x0000_0000
    assign bg_one  = ~bg_zero;                                                    // 0x5555_5555 or 0xFFFF_FFFF

    // March C- Elements
    typedef enum logic [2:0] {
        ELEM_IDLE = 3'd0,
        ELEM_M0   = 3'd1, // Up:   w0
        ELEM_M1   = 3'd2, // Up:   r0, w1
        ELEM_M2   = 3'd3, // Up:   r1, w0
        ELEM_M3   = 3'd4, // Down: r0, w1
        ELEM_M4   = 3'd5, // Down: r1, w0
        ELEM_M5   = 3'd6, // Down: r0
        ELEM_DONE = 3'd7
    } march_elem_t;

    // Micro-operation sub-states per address
    typedef enum logic [1:0] {
        OP_WR_ONLY  = 2'd0, // M0 write cycle
        OP_RD_ISSUE = 2'd1, // Assert SRAM read
        OP_RD_WAIT  = 2'd2, // 1-cycle synchronous SRAM latency
        OP_CHK_WR   = 2'd3  // Compare sram_rdata & issue subsequent write (if M1-M4)
    } sub_op_t;

    march_elem_t elem_state;
    sub_op_t     sub_op;

    logic [ADDR_WIDTH-1:0] addr_cnt;
    logic                  bist_start_d;
    logic                  start_pulse;

    // Rising-edge detector for bist_start
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            bist_start_d <= 1'b0;
        else
            bist_start_d <= bist_start;
    end
    assign start_pulse = bist_start && !bist_start_d;

    // Expected Read Data & Write Data per March Element
    logic [DATA_WIDTH-1:0] exp_rdata;
    logic [DATA_WIDTH-1:0] next_wdata;
    logic                  has_write_after_read;
    logic                  dir_up;

    always_comb begin
        exp_rdata            = bg_zero;
        next_wdata           = bg_zero;
        has_write_after_read = 1'b0;
        dir_up               = 1'b1;

        case (elem_state)
            ELEM_M0: begin
                next_wdata = bg_zero;
                dir_up     = 1'b1;
            end
            ELEM_M1: begin
                exp_rdata            = bg_zero;
                next_wdata           = bg_one;
                has_write_after_read = 1'b1;
                dir_up               = 1'b1;
            end
            ELEM_M2: begin
                exp_rdata            = bg_one;
                next_wdata           = bg_zero;
                has_write_after_read = 1'b1;
                dir_up               = 1'b1;
            end
            ELEM_M3: begin
                exp_rdata            = bg_zero;
                next_wdata           = bg_one;
                has_write_after_read = 1'b1;
                dir_up               = 1'b0;
            end
            ELEM_M4: begin
                exp_rdata            = bg_one;
                next_wdata           = bg_zero;
                has_write_after_read = 1'b1;
                dir_up               = 1'b0;
            end
            ELEM_M5: begin
                exp_rdata            = bg_zero;
                has_write_after_read = 1'b0;
                dir_up               = 1'b0;
            end
            default: begin
                exp_rdata  = bg_zero;
                next_wdata = bg_zero;
            end
        endcase
    end

    // Comparator Logic
    logic [DATA_WIDTH-1:0] mismatch_bits;
    logic                  mismatch_detected;

    assign mismatch_bits     = sram_rdata ^ exp_rdata;
    assign mismatch_detected = (elem_state >= ELEM_M1 && elem_state <= ELEM_M5) &&
                               (sub_op == OP_CHK_WR) &&
                               (|mismatch_bits);

    // SRAM Command Outputs
    always_comb begin
        sram_cs    = 1'b0;
        sram_we    = 1'b0;
        sram_addr  = addr_cnt;
        sram_wdata = next_wdata;

        if (elem_state == ELEM_M0 && sub_op == OP_WR_ONLY) begin
            sram_cs = 1'b1;
            sram_we = 1'b1;
        end else if (elem_state >= ELEM_M1 && elem_state <= ELEM_M5) begin
            if (sub_op == OP_RD_ISSUE) begin
                sram_cs = 1'b1;
                sram_we = 1'b0;
            end else if (sub_op == OP_CHK_WR && has_write_after_read) begin
                sram_cs = 1'b1;
                sram_we = 1'b1;
            end
        end
    end

    // Main March C- Controller FSM
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            elem_state    <= ELEM_IDLE;
            sub_op        <= OP_WR_ONLY;
            addr_cnt      <= MIN_ADDR;
            bist_busy     <= 1'b0;
            bist_done     <= 1'b0;
            bist_pass     <= 1'b0;
            fail_flag     <= 1'b0;
            fail_addr     <= '0;
            fail_bit_mask <= '0;
            fail_element  <= 3'd0;
            fail_count    <= 16'd0;
        end else begin
            case (elem_state)
                ELEM_IDLE: begin
                    if (start_pulse) begin
                        elem_state    <= ELEM_M0;
                        sub_op        <= OP_WR_ONLY;
                        addr_cnt      <= MIN_ADDR;
                        bist_busy     <= 1'b1;
                        bist_done     <= 1'b0;
                        bist_pass     <= 1'b0;
                        fail_flag     <= 1'b0;
                        fail_addr     <= '0;
                        fail_bit_mask <= '0;
                        fail_element  <= 3'd0;
                        fail_count    <= 16'd0;
                    end
                end

                ELEM_M0: begin
                    // Ascending write 0 across all addresses
                    if (addr_cnt == MAX_ADDR) begin
                        elem_state <= ELEM_M1;
                        sub_op     <= OP_RD_ISSUE;
                        addr_cnt   <= MIN_ADDR;
                    end else begin
                        addr_cnt <= addr_cnt + 1'b1;
                    end
                end

                ELEM_M1, ELEM_M2, ELEM_M3, ELEM_M4, ELEM_M5: begin
                    case (sub_op)
                        OP_RD_ISSUE: begin
                            sub_op <= OP_RD_WAIT;
                        end

                        OP_RD_WAIT: begin
                            sub_op <= OP_CHK_WR;
                        end

                        OP_CHK_WR: begin
                            // Log defect on mismatch
                            if (mismatch_detected) begin
                                if (!fail_flag) begin
                                    fail_flag     <= 1'b1;
                                    fail_addr     <= addr_cnt;
                                    fail_bit_mask <= mismatch_bits;
                                    fail_element  <= elem_state;
                                end
                                fail_count <= fail_count + 16'd1;
                            end

                            // Halt immediately if stop_on_fail is enabled
                            if (mismatch_detected && stop_on_fail) begin
                                elem_state <= ELEM_DONE;
                                bist_busy  <= 1'b0;
                                bist_done  <= 1'b1;
                                bist_pass  <= 1'b0;
                            end else if ((dir_up && addr_cnt == MAX_ADDR) ||
                                         (!dir_up && addr_cnt == MIN_ADDR)) begin
                                // Advance to next March C- element
                                case (elem_state)
                                    ELEM_M1: begin
                                        elem_state <= ELEM_M2;
                                        sub_op     <= OP_RD_ISSUE;
                                        addr_cnt   <= MIN_ADDR;
                                    end
                                    ELEM_M2: begin
                                        elem_state <= ELEM_M3;
                                        sub_op     <= OP_RD_ISSUE;
                                        addr_cnt   <= MAX_ADDR; // Switch to descending
                                    end
                                    ELEM_M3: begin
                                        elem_state <= ELEM_M4;
                                        sub_op     <= OP_RD_ISSUE;
                                        addr_cnt   <= MAX_ADDR;
                                    end
                                    ELEM_M4: begin
                                        elem_state <= ELEM_M5;
                                        sub_op     <= OP_RD_ISSUE;
                                        addr_cnt   <= MAX_ADDR;
                                    end
                                    ELEM_M5: begin
                                        elem_state <= ELEM_DONE;
                                        bist_busy  <= 1'b0;
                                        bist_done  <= 1'b1;
                                        bist_pass  <= !(fail_flag || mismatch_detected);
                                    end
                                    default: elem_state <= ELEM_DONE;
                                endcase
                            end else begin
                                // Step address ascending or descending
                                addr_cnt <= dir_up ? (addr_cnt + 1'b1) : (addr_cnt - 1'b1);
                                sub_op   <= OP_RD_ISSUE;
                            end
                        end

                        default: sub_op <= OP_RD_ISSUE;
                    endcase
                end

                ELEM_DONE: begin
                    if (start_pulse) begin
                        elem_state    <= ELEM_M0;
                        sub_op        <= OP_WR_ONLY;
                        addr_cnt      <= MIN_ADDR;
                        bist_busy     <= 1'b1;
                        bist_done     <= 1'b0;
                        bist_pass     <= 1'b0;
                        fail_flag     <= 1'b0;
                        fail_addr     <= '0;
                        fail_bit_mask <= '0;
                        fail_element  <= 3'd0;
                        fail_count    <= 16'd0;
                    end
                end

                default: elem_state <= ELEM_IDLE;
            endcase
        end
    end

endmodule