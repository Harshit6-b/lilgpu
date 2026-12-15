// Shared 16 KiB A32 instruction memory. Port B supports host loading while
// idle or literal-pool reads while running; the controller arbitrates them.
module kernel_mem (
    input wire clk,
    input wire [13:0] fetch_addr,
    output reg [31:0] instruction,
    input wire [13:0] b_addr,
    input wire b_we,
    input wire [31:0] b_wdata,
    output reg [31:0] b_rdata
);
    (* ram_style = "block" *) reg [31:0] mem [0:4095];
    always @(posedge clk) instruction <= mem[fetch_addr[13:2]];
    always @(posedge clk) begin
        if (b_we) mem[b_addr[13:2]] <= b_wdata;
        b_rdata <= mem[b_addr[13:2]];
    end
endmodule
