module regfile (
    input clk,
    input [2:0] rwarp,
    input [3:0] ra_a,
    input [3:0] ra_b,
    input [3:0] ra_c,
    output [31:0] rd_a,
    output [31:0] rd_b,
    output [31:0] rd_c,
    output [3:0] nzcv,
    input  we,
    input [2:0] wwarp,
    input [3:0] wa,
    input [31:0] wd,
    input fwe,
    input [2:0] fwarp,
    input [3:0] fnzcv
);

    (* ram_style = "distributed" *) reg [31:0] mem [0:127]; // 8 warps x 16 registers
    reg [3:0]  flags [0:7];
    always @(posedge clk) begin
        if (we)  mem[{wwarp, wa}] <= wd;        // no reset on the array: that keeps it LUTRAM
        if (fwe) flags[fwarp]     <= fnzcv;
    end
    assign rd_a = mem[{rwarp, ra_a}];
    assign rd_b = mem[{rwarp, ra_b}];
    assign rd_c = mem[{rwarp, ra_c}];
    assign nzcv = flags[rwarp];

endmodule
