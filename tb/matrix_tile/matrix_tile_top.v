module matrix_tile_top (
    input wire clk, rst, start,
    input wire [12:0] a_base, b_base,
    input wire [16:0] c_base,
    input wire [4:0] m_count, n_count,
    input wire [7:0] k_blocks,
    input wire fp_mode,
    output wire busy, done, fault,
    input wire host_we,
    input wire [16:0] host_word_addr,
    input wire [31:0] host_wdata,
    output wire [31:0] host_rdata
);
    wire [12:0] matrix_row;
    wire [63:0] matrix_we;
    wire [511:0] matrix_wdata;
    wire [511:0] b_rdata;
    wire [63:0] host_mask;
    genvar bank;
    generate for (bank = 0; bank < 16; bank = bank + 1) begin : g_host
        assign host_mask[bank*4 +: 4] =
            host_we && host_word_addr[3:0] == bank[3:0] ? 4'hf : 4'd0;
    end endgenerate
    assign host_rdata = b_rdata[host_word_addr[3:0]*32 +: 32];
    matrix_tile u_matrix (
        .clk(clk), .rst(rst), .start(start),
        .a_base(a_base), .b_base(b_base), .c_base(c_base),
        .m_count(m_count), .n_count(n_count), .k_blocks(k_blocks),
        .fp_mode(fp_mode),
        .busy(busy), .done(done), .fault(fault),
        .b_row(matrix_row), .b_we(matrix_we),
        .b_wdata(matrix_wdata), .b_rdata(b_rdata)
    );
    scratchpad u_sp (
        .clk(clk), .req(16'd0), .addr(512'd0), .size(32'd0),
        .we(64'd0), .wdata(512'd0), .served(), .fault(), .rdata(),
        .b_row(busy ? matrix_row : host_word_addr[16:4]),
        .b_we(busy ? matrix_we : host_mask),
        .b_wdata(busy ? matrix_wdata : {16{host_wdata}}),
        .b_rdata(b_rdata)
    );
endmodule
