// Simulation companion for fp_fma4_wrap. See fp_fma4_model.cpp.
module fp_fma4_sim (
    input wire clk,
    input wire valid,
    input wire [31:0] a, b, c,
    output wire out_valid,
    output wire [31:0] result
);
    import "DPI-C" function int fp32_fma_bits(input int a, input int b, input int c);
    reg [3:0] v;
    reg [31:0] d0, d1, d2, d3;
    always @(posedge clk) begin
        v <= {v[2:0], valid};
        d0 <= fp32_fma_bits(a, b, c);
        d1 <= d0;
        d2 <= d1;
        d3 <= d2;
    end
    assign out_valid = v[3];
    assign result = d3;
endmodule
