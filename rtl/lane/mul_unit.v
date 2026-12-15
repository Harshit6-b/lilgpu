// Four-cycle path. One unsigned product serves signed and unsigned operations.
// Long multiply's high product is saved by warp before RdLo can overwrite a source.
module mul_unit (
    input wire clk,
    input wire rst,
    input wire valid,
    input wire [2:0] warp,
    input wire [31:0] a,
    input wire [31:0] b,
    input wire [31:0] acc,
    input wire [2:0] op,
    input wire uop,
    input wire carry_in,
    output reg [31:0] result,
    output reg carry_out,
    output reg out_valid
);
`include "lane_defs.vh"
    wire half_mode = op == M_SMLALBB;
    wire [31:0] mul_a = half_mode ? {{16{a[15]}}, a[15:0]} : a;
    wire [31:0] mul_b = half_mode ? {{16{b[15]}}, b[15:0]} : b;
    wire [63:0] raw_product = mul_a * mul_b;

    // X0: multiply, then register the raw product and its controls.
    reg [63:0] product1;
    reg [31:0] a1, b1, acc1;
    reg [2:0] op1, warp1;
    reg uop1, cin1, valid1;
    always @(posedge clk) begin
        product1 <= raw_product;
        a1 <= mul_a;
        b1 <= mul_b;
        acc1 <= acc;
        op1 <= op;
        warp1 <= warp;
        uop1 <= uop;
        cin1 <= carry_in;
        valid1 <= !rst && valid;
    end

    // X1: signed high = unsigned high - (a<0 ? b : 0) - (b<0 ? a : 0).
    wire signed_mode1 = op1 == M_SMULL || op1 == M_SMLAL || op1 == M_SMLALBB;
    wire [31:0] corrected_hi = product1[63:32]
        - ((signed_mode1 && a1[31]) ? b1 : 32'b0)
        - ((signed_mode1 && b1[31]) ? a1 : 32'b0);
    wire [32:0] low_sum = {1'b0, product1[31:0]} + {1'b0, acc1};
    reg [31:0] saved_hi [0:7];
    reg [31:0] high2, low2, acc2;
    reg low_carry2, cin2, uop2, valid2;
    reg [2:0] op2;
    always @(posedge clk) begin
        if (valid1 && !uop1 && op1 != M_MUL && op1 != M_MLA)
            saved_hi[warp1] <= corrected_hi;
        high2 <= uop1 ? saved_hi[warp1] : corrected_hi;
        low2 <= (op1 == M_MLA || op1 == M_UMLAL ||
                 op1 == M_SMLAL || op1 == M_SMLALBB) ? low_sum[31:0]
                 : product1[31:0];
        low_carry2 <= low_sum[32];
        acc2 <= acc1;
        op2 <= op1;
        uop2 <= uop1;
        cin2 <= cin1;
        valid2 <= !rst && valid1;
    end

    // X2: high accumulation, or pass the low result.
    wire high_accumulate2 = op2 == M_UMLAL || op2 == M_SMLAL || op2 == M_SMLALBB;
    wire [32:0] high_sum = {1'b0, high2} + {1'b0, acc2} + {32'b0, cin2};
    reg [31:0] result3;
    reg carry3, valid3;
    always @(posedge clk) begin
        result3 <= uop2 ? (high_accumulate2 ? high_sum[31:0] : high2) : low2;
        carry3 <= !uop2 && high_accumulate2 && low_carry2;
        valid3 <= !rst && valid2;
    end

    // X3: align with lane_execute's result register.
    always @(posedge clk) begin
        result <= result3;
        carry_out <= carry3;
        out_valid <= !rst && valid3;
    end
endmodule
