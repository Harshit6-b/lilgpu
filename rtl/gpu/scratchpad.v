// 384 KiB scratchpad: 16 banks x 24 KiB, 16 lane requests on port A,
// one 512-bit row port B for a matrix/DMA arbiter. All addresses are bytes.
module scratchpad (
    input wire clk,
    input wire [15:0] req,
    input wire [511:0] addr,
    input wire [31:0] size,
    input wire [63:0] we,
    input wire [511:0] wdata,
    output reg [15:0] served,
    output reg [15:0] fault,
    output reg [511:0] rdata,
    input wire [12:0] b_row,
    input wire [63:0] b_we,
    input wire [511:0] b_wdata,
    output wire [511:0] b_rdata
);
    localparam [31:0] BASE = 32'h1000_0000;
    wire [15:0] legal;
    wire [15:0] fault_now;
    wire [303:0] offset;
    genvar lane;
    generate for (lane = 0; lane < 16; lane = lane + 1) begin : g_check
        wire [31:0] a = addr[lane*32 +: 32];
        wire [1:0] sz = size[lane*2 +: 2];
        wire in_range = a >= BASE && a < BASE + 32'h60000;
        wire aligned = sz == 2'd0 ||
                       (sz == 2'd1 && !a[0]) ||
                       (sz == 2'd2 && a[1:0] == 2'b00);
        assign legal[lane] = req[lane] && in_range && aligned;
        assign fault_now[lane] = req[lane] && !(in_range && aligned);
        assign offset[lane*19 +: 19] = a[18:0];
    end endgenerate
    reg [15:0] req_q;
    reg [303:0] offset_q;
    reg [63:0] we_q;
    reg [511:0] wdata_q;
    reg [15:0] fault_q, fault_qq, fault_qqq;
    always @(posedge clk) begin
        req_q <= legal;
        offset_q <= offset;
        we_q <= we;
        wdata_q <= wdata;
        fault_q <= fault_now;
        fault_qq <= fault_q;
        fault_qqq <= fault_qq;
        fault <= fault_qqq;
    end
    wire [15:0] served_now;
    reg [15:0] served_q, served_qq;
    wire [207:0] bank_row_now;
    wire [63:0] bank_we_now;
    wire [511:0] bank_wdata_now;
    reg [207:0] bank_row;
    reg [63:0] bank_we;
    reg [511:0] bank_wdata;
    always @(posedge clk) begin
        bank_row <= bank_row_now;
        bank_we <= bank_we_now;
        bank_wdata <= bank_wdata_now;
        served_q <= served_now;
        served_qq <= served_q;
        served <= served_qq;
    end
    wire [511:0] bank_a_rdata;
    wire [511:0] rdata_now;
    always @(posedge clk) rdata <= rdata_now;
    sp_xbar u_xbar (
        .clk(clk), .req(req_q), .we(we_q), .addr(offset_q), .wdata(wdata_q),
        .served(served_now), .bank_row(bank_row_now), .bank_we(bank_we_now),
        .bank_wdata(bank_wdata_now), .bank_rdata(bank_a_rdata), .rdata(rdata_now)
    );
    genvar bank;
    generate for (bank = 0; bank < 16; bank = bank + 1) begin : g_bank
        scratchpad_bank u_bank (
            .clk(clk),
            .a_row(bank_row[bank*13 +: 13]),
            .a_we(bank_we[bank*4 +: 4]),
            .a_wdata(bank_wdata[bank*32 +: 32]),
            .a_rdata(bank_a_rdata[bank*32 +: 32]),
            .b_row(b_row),
            .b_we(b_we[bank*4 +: 4]),
            .b_wdata(b_wdata[bank*32 +: 32]),
            .b_rdata(b_rdata[bank*32 +: 32])
        );
    end endgenerate
endmodule
