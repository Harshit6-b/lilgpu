module lane_mem #(
    parameter INIT_FILE = "program.hex"
)(
    input clk,
    input [31:0] a_addr,
    output reg [31:0] a_rdata,
    // Port A can be borrowed by the host while the lane is stopped.
    input host_en,
    input host_we,
    input [13:0] host_addr,
    input [31:0] host_wdata,
    output [31:0] host_rdata,
    input [31:0] b_addr,
    output reg [31:0] b_rdata,
    input [3:0] b_we,
    input [31:0] b_wdata
);

    reg [31:0] mem [0:4095];
    generate if (INIT_FILE != "") begin : g_init
        initial $readmemh(INIT_FILE, mem);
    end endgenerate
    wire [13:0] a_selected_addr = host_en ? host_addr : a_addr[13:0];
    assign host_rdata = a_rdata;
    always @(posedge clk) begin
        if (host_en && host_we) mem[a_selected_addr[13:2]] <= host_wdata;
        a_rdata <= mem[a_selected_addr[13:2]];
    end
    always @(posedge clk) begin                             // port B: data
        if (b_we[0]) mem[b_addr[13:2]][ 7: 0] <= b_wdata[ 7: 0];
        if (b_we[1]) mem[b_addr[13:2]][15: 8] <= b_wdata[15: 8];
        if (b_we[2]) mem[b_addr[13:2]][23:16] <= b_wdata[23:16];
        if (b_we[3]) mem[b_addr[13:2]][31:24] <= b_wdata[31:24];
        b_rdata <= mem[b_addr[13:2]];
    end

endmodule
