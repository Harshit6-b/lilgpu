// One 24 KiB scratchpad bank, split into three 8 KiB chunks so Vivado can
// map the depth to six RAMB36 rather than rounding 6144 words up to 8192.
// The controller must reject row >= 6144 and same-word port collisions.
module scratchpad_bank (
    input wire clk,
    input wire [12:0] a_row,
    input wire [3:0] a_we,
    input wire [31:0] a_wdata,
    output reg [31:0] a_rdata,
    input wire [12:0] b_row,
    input wire [3:0] b_we,
    input wire [31:0] b_wdata,
    output reg [31:0] b_rdata
);
    wire [2:0] a_sel = (a_row < 13'd2048) ? 3'b001 :
                       (a_row < 13'd4096) ? 3'b010 : 3'b100;
    wire [2:0] b_sel = (b_row < 13'd2048) ? 3'b001 :
                       (b_row < 13'd4096) ? 3'b010 : 3'b100;
    reg [1:0] a_sel_q, b_sel_q;
    wire [95:0] a_chunk_data, b_chunk_data;
    always @(posedge clk) begin
        a_sel_q <= a_sel[1:0];
        b_sel_q <= b_sel[1:0];
    end
    genvar chunk;
    generate for (chunk = 0; chunk < 3; chunk = chunk + 1) begin : g_chunk
        (* ram_style = "block" *) reg [31:0] mem [0:2047];
        reg [31:0] a_q, b_q;
        assign a_chunk_data[chunk*32 +: 32] = a_q;
        assign b_chunk_data[chunk*32 +: 32] = b_q;
        always @(posedge clk) begin
            if (a_sel[chunk] && a_we[0]) mem[a_row[10:0]][ 7: 0] <= a_wdata[ 7: 0];
            if (a_sel[chunk] && a_we[1]) mem[a_row[10:0]][15: 8] <= a_wdata[15: 8];
            if (a_sel[chunk] && a_we[2]) mem[a_row[10:0]][23:16] <= a_wdata[23:16];
            if (a_sel[chunk] && a_we[3]) mem[a_row[10:0]][31:24] <= a_wdata[31:24];
            a_q <= mem[a_row[10:0]];
        end
        always @(posedge clk) begin
            if (b_sel[chunk] && b_we[0]) mem[b_row[10:0]][ 7: 0] <= b_wdata[ 7: 0];
            if (b_sel[chunk] && b_we[1]) mem[b_row[10:0]][15: 8] <= b_wdata[15: 8];
            if (b_sel[chunk] && b_we[2]) mem[b_row[10:0]][23:16] <= b_wdata[23:16];
            if (b_sel[chunk] && b_we[3]) mem[b_row[10:0]][31:24] <= b_wdata[31:24];
            b_q <= mem[b_row[10:0]];
        end
    end endgenerate
    always @(*) begin
        a_rdata = a_sel_q[0] ? a_chunk_data[ 0 +: 32] :
                  a_sel_q[1] ? a_chunk_data[32 +: 32] : a_chunk_data[64 +: 32];
        b_rdata = b_sel_q[0] ? b_chunk_data[ 0 +: 32] :
                  b_sel_q[1] ? b_chunk_data[32 +: 32] : b_chunk_data[64 +: 32];
    end
endmodule
