module mem_top(
    input clk,
    input [31:0] a_addr, output [31:0] a_rdata,
    input [31:0] b_addr, input [3:0] b_we,
    input [31:0] b_wdata, output [31:0] b_rdata,
    input [1:0] size, input signed_ld, output [31:0] value
);
    lane_mem mem(.clk(clk),.a_addr(a_addr),.a_rdata(a_rdata),
        .b_addr(b_addr),.b_we(b_we),.b_wdata(b_wdata),.b_rdata(b_rdata));
    load_align aligner(.rdata(b_rdata),.addr_lo(b_addr[1:0]),
        .size(size),.signed_ld(signed_ld),.value(value));
endmodule
