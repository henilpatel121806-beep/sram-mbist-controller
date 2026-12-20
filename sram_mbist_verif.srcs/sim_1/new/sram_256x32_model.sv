`timescale 1ns / 1ps

module sram_256x32_model #(
    parameter int ADDR_WIDTH = 8,
    parameter int DATA_WIDTH = 32
)(
    input  logic                  clk,
    input  logic                  cs,
    input  logic                  we,
    input  logic [ADDR_WIDTH-1:0] addr,
    input  logic [DATA_WIDTH-1:0] wdata,
    output logic [DATA_WIDTH-1:0] rdata,

    // DFT Fault-Injection Control Knobs (Driven by Verification Environment)
    input  logic [2:0]            fault_type,     // 0:None, 1:SAF0, 2:SAF1, 3:TF_0to1, 4:TF_1to0, 5:CF_INV, 6:ADDR_ALIAS
    input  logic [ADDR_WIDTH-1:0] fault_addr,     // Victim cell address
    input  logic [ADDR_WIDTH-1:0] aggressor_addr, // Aggressor/aliased address (for CF & AF)
    input  logic [$clog2(DATA_WIDTH)-1:0] fault_bit
);

    localparam int DEPTH = 1 << ADDR_WIDTH;

    localparam logic [2:0] FAULT_NONE       = 3'd0;
    localparam logic [2:0] FAULT_SAF0       = 3'd1;
    localparam logic [2:0] FAULT_SAF1       = 3'd2;
    localparam logic [2:0] FAULT_TF_RISE    = 3'd3;
    localparam logic [2:0] FAULT_TF_FALL    = 3'd4;
    localparam logic [2:0] FAULT_CF_INV     = 3'd5;
    localparam logic [2:0] FAULT_ADDR_ALIAS = 3'd6;

    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];
    logic [ADDR_WIDTH-1:0] eff_addr;
    logic [DATA_WIDTH-1:0] mod_wdata;
    logic [DATA_WIDTH-1:0] raw_rdata;

    // Effective address (models Address Decoder Fault when fault_type == FAULT_ADDR_ALIAS)
    always_comb begin
        eff_addr = addr;
        if (fault_type == FAULT_ADDR_ALIAS && addr == fault_addr) begin
            eff_addr = aggressor_addr;
        end
    end

    // Synchronous Write & Read with Physical Defect Modeling
    always_ff @(posedge clk) begin
        if (cs) begin
            if (we) begin
                mod_wdata = wdata;

                // Apply Cell Write Defects on Victim Address
                if (eff_addr == fault_addr) begin
                    case (fault_type)
                        FAULT_SAF0:    mod_wdata[fault_bit] = 1'b0;
                        FAULT_SAF1:    mod_wdata[fault_bit] = 1'b1;
                        FAULT_TF_RISE: if (mem[eff_addr][fault_bit] == 1'b0 && wdata[fault_bit] == 1'b1)
                                           mod_wdata[fault_bit] = 1'b0;
                        FAULT_TF_FALL: if (mem[eff_addr][fault_bit] == 1'b1 && wdata[fault_bit] == 1'b0)
                                           mod_wdata[fault_bit] = 1'b1;
                        default: ;
                    endcase
                end

                mem[eff_addr] <= mod_wdata;

                // Apply Coupling Fault (writing to aggressor flips victim bit)
                if (fault_type == FAULT_CF_INV && eff_addr == aggressor_addr && aggressor_addr != fault_addr) begin
                    mem[fault_addr][fault_bit] <= ~mem[fault_addr][fault_bit];
                end
            end else begin
                raw_rdata = mem[eff_addr];

                // Enforce Stuck-At state on readback as well
                if (eff_addr == fault_addr) begin
                    if (fault_type == FAULT_SAF0) raw_rdata[fault_bit] = 1'b0;
                    if (fault_type == FAULT_SAF1) raw_rdata[fault_bit] = 1'b1;
                end

                rdata <= raw_rdata;
            end
        end
    end

endmodule