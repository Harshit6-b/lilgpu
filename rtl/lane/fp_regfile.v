// Native single-precision register bank: 8 warps x 32 S registers.
// The register array has no hardware reset so Vivado can infer distributed RAM.
module fp_regfile (
    input  wire        clk,
    input  wire [2:0]  rwarp,
    input  wire [4:0]  ra_a,
    input  wire [4:0]  ra_b,
    input  wire [4:0]  ra_c,
    output wire [31:0] rd_a,
    output wire [31:0] rd_b,
    output wire [31:0] rd_c,
    input  wire        we,
    input  wire [2:0]  wwarp,
    input  wire [4:0]  wa,
    input  wire [31:0] wd
);
    (* ram_style = "distributed" *) reg [31:0] mem [0:255];

    always @(posedge clk)
        if (we) mem[{wwarp, wa}] <= wd;

    assign rd_a = mem[{rwarp, ra_a}];
    assign rd_b = mem[{rwarp, ra_b}];
    assign rd_c = mem[{rwarp, ra_c}];
endmodule
