// Sixteen-lane port-A scratchpad crossbar. One bank serves its lowest lane.
// All other requests to that bank replay on the next warp turn.
module sp_xbar (
    input wire clk,
    input wire [15:0] req,
    input wire [63:0] we,
    input wire [303:0] addr,
    input wire [511:0] wdata,
    output wire [15:0] served,
    output wire [207:0] bank_row,
    output wire [63:0] bank_we,
    output wire [511:0] bank_wdata,
    input wire [511:0] bank_rdata,
    output wire [511:0] rdata
);
    wire [15:0] bank_served [0:15];
    genvar bank, lane, other;
    generate for (bank = 0; bank < 16; bank = bank + 1) begin : g_bank
        wire [15:0] hit, first;
        wire [16:0] chosen_word;
        wire [3:0] chosen_we;
        reg [16:0] word_or;
        reg [3:0] we_or;
        reg [31:0] data_or;
        integer k;
        for (lane = 0; lane < 16; lane = lane + 1) begin : g_lane
            assign hit[lane] = req[lane] && addr[lane*19+2 +: 4] == bank[3:0];
            if (lane == 0) begin : g_first
                assign first[lane] = hit[lane];
            end else begin : g_later
                assign first[lane] = hit[lane] && !(|hit[lane-1:0]);
            end
            assign bank_served[bank][lane] = first[lane];
        end
        always @(*) begin
            word_or = 17'b0;
            we_or = 4'b0;
            data_or = 32'b0;
            for (k = 0; k < 16; k = k + 1) begin
                word_or = word_or | (addr[k*19+2 +: 17] & {17{first[k]}});
                we_or = we_or | (we[k*4 +: 4] & {4{first[k]}});
                data_or = data_or | (wdata[k*32 +: 32] & {32{first[k]}});
            end
        end
        assign chosen_word = word_or;
        assign chosen_we = we_or;
        assign bank_row[bank*13 +: 13] = chosen_word[16:4];
        assign bank_we[bank*4 +: 4] = chosen_we;
        assign bank_wdata[bank*32 +: 32] = data_or;
    end
    for (lane = 0; lane < 16; lane = lane + 1) begin : g_return
        wire [15:0] served_by_bank;
        for (other = 0; other < 16; other = other + 1) begin : g_terms
            assign served_by_bank[other] = bank_served[other][lane];
        end
        assign served[lane] = |served_by_bank;
        reg [3:0] return_bank_q, return_bank;
        reg return_valid_q, return_valid;
        always @(posedge clk) begin
            return_bank_q <= addr[lane*19+2 +: 4];
            return_valid_q <= served[lane];
            // Bank address is registered in scratchpad at this edge, then
            // the synchronous RAM returns data at the following edge.
            return_bank <= return_bank_q;
            return_valid <= return_valid_q;
        end
        assign rdata[lane*32 +: 32] = return_valid ?
            bank_rdata[return_bank*32 +: 32] : 32'b0;
    end endgenerate
endmodule
