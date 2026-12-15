module fp_sfu_sim (
    input wire clk,
    input wire valid,
    input wire [1:0] op,
    input wire [31:0] x,
    output wire out_valid,
    output wire [31:0] result
);
    import "DPI-C" function int fp32_sfu_bits(input int op, input int x);
    reg [3:0] v;
    reg [31:0] d0, d1, d2, d3;
    always @(posedge clk) begin
        v <= {v[2:0], valid};
        d0 <= fp32_sfu_bits({30'd0, op}, x);
        d1 <= d0;
        d2 <= d1;
        d3 <= d2;
    end
    assign out_valid = v[3];
    assign result = d3;
endmodule
