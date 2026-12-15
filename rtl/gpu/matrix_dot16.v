// Sixteen signed int8 products per cycle with an int32 running sum.
module matrix_dot16 (
    input wire clk,
    input wire rst,
    input wire in_valid,
    input wire acc_clear,
    input wire [127:0] in_a,
    input wire [127:0] in_b,
    output reg out_valid,
    output reg [31:0] out_sum
);
    reg prod_valid, clear_q;
    reg signed [15:0] product [0:15];
    reg [31:0] acc;
    reg signed [31:0] dot;
    integer i;
    always @(*) begin
        dot = 32'sd0;
        for (i = 0; i < 16; i = i + 1)
            dot = dot + {{16{product[i][15]}}, product[i]};
    end
    genvar lane;
    generate for (lane = 0; lane < 16; lane = lane + 1) begin : g_mul
        always @(posedge clk)
            product[lane] <= $signed(in_a[lane*8 +: 8]) *
                             $signed(in_b[lane*8 +: 8]);
    end endgenerate
    always @(posedge clk) begin
        if (rst) begin
            prod_valid <= 1'b0;
            clear_q <= 1'b0;
            out_valid <= 1'b0;
            out_sum <= 32'd0;
            acc <= 32'd0;
        end else begin
            prod_valid <= in_valid;
            clear_q <= acc_clear;
            out_valid <= prod_valid;
            if (prod_valid) begin
                acc <= (clear_q ? 32'd0 : acc) + dot;
                out_sum <= (clear_q ? 32'd0 : acc) + dot;
            end
        end
    end
endmodule
