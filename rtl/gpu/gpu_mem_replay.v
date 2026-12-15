// One outstanding warp memory instruction. A bank accepts one lane per turn;
// only lanes still pending are presented again after the response returns.
module gpu_mem_replay (
    input wire clk,
    input wire rst,
    input wire start,
    input wire [15:0] lane_mask,
    input wire [511:0] addr,
    input wire [31:0] size,
    input wire [15:0] signed_load,
    input wire [15:0] store,
    input wire [511:0] wdata,
    output wire busy,
    output reg done,
    output reg [15:0] served_mask,
    output reg [15:0] fault_mask,
    output reg [511:0] rdata,
    input wire [12:0] b_row,
    input wire [63:0] b_we,
    input wire [511:0] b_wdata,
    output wire [511:0] b_rdata
);
    localparam IDLE = 2'd0, ISSUE = 2'd1, WAIT = 2'd2;
    reg [1:0] state;
    reg [2:0] wait_cycles;
    reg [15:0] pending;
    reg [511:0] addr_q, wdata_q;
    reg [31:0] size_q;
    reg [15:0] signed_q, store_q;
    wire [15:0] sp_req = state == ISSUE ? pending : 16'd0;
    wire [15:0] sp_served, sp_fault;
    wire [511:0] sp_rdata;
    wire [63:0] sp_we;
    wire [511:0] sp_wdata;
    assign busy = state != IDLE;

    genvar lane;
    generate for (lane = 0; lane < 16; lane = lane + 1) begin : g_lane
        wire [1:0] offset = addr_q[lane*32 +: 2];
        wire [1:0] sz = size_q[lane*2 +: 2];
        wire [3:0] bytes = sz == 2'd0 ? 4'b0001 :
                           sz == 2'd1 ? 4'b0011 : 4'b1111;
        assign sp_we[lane*4 +: 4] = store_q[lane] ? bytes << offset : 4'd0;
        assign sp_wdata[lane*32 +: 32] = wdata_q[lane*32 +: 32] << (offset * 8);
        wire [31:0] shifted = sp_rdata[lane*32 +: 32] >> (offset * 8);
        wire [31:0] loaded = sz == 2'd0 ?
            {{24{signed_q[lane] && shifted[7]}}, shifted[7:0]} :
            sz == 2'd1 ?
            {{16{signed_q[lane] && shifted[15]}}, shifted[15:0]} : shifted;
        always @(posedge clk) begin
            if (rst) rdata[lane*32 +: 32] <= 32'd0;
            else if (state == WAIT && wait_cycles == 0 && sp_served[lane] && !store_q[lane])
                rdata[lane*32 +: 32] <= loaded;
        end
    end endgenerate

    scratchpad u_scratchpad (
        .clk(clk), .req(sp_req), .addr(addr_q), .size(size_q),
        .we(sp_we), .wdata(sp_wdata), .served(sp_served),
        .fault(sp_fault), .rdata(sp_rdata), .b_row(b_row),
        .b_we(b_we), .b_wdata(b_wdata), .b_rdata(b_rdata)
    );

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            wait_cycles <= 3'd0;
            pending <= 16'd0;
            served_mask <= 16'd0;
            fault_mask <= 16'd0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    addr_q <= addr;
                    size_q <= size;
                    signed_q <= signed_load;
                    store_q <= store;
                    wdata_q <= wdata;
                    pending <= lane_mask;
                    served_mask <= 16'd0;
                    fault_mask <= 16'd0;
                    if (lane_mask == 0) done <= 1'b1;
                    else state <= ISSUE;
                end
                ISSUE: begin
                    // The scratchpad samples pending requests at this edge.
                    wait_cycles <= 3'd3;
                    state <= WAIT;
                end
                WAIT: if (wait_cycles != 0) begin
                    wait_cycles <= wait_cycles - 3'd1;
                end else begin
                    served_mask <= served_mask | sp_served;
                    fault_mask <= fault_mask | sp_fault;
                    pending <= pending & ~(sp_served | sp_fault);
                    if ((pending & ~(sp_served | sp_fault)) == 0) begin
                        done <= 1'b1;
                        state <= IDLE;
                    end else state <= ISSUE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
