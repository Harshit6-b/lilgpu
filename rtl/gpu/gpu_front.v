// Shared fetch path for LANES threads per warp. rwarp is presented three
// cycles ahead because lane_pcs has three stages. Branch/PC writers must
// hold a warp early enough that a stale prefetched PC cannot issue.
module gpu_front #(
    parameter LANES = 8
) (
    input wire clk,
    input wire rst,
    input wire start,
    input wire [31:0] start_pc,
    input wire [3:0] nwarps,
    input wire [7:0] warp_enabled,
    input wire host_we,
    input wire [13:0] host_addr,
    input wire [31:0] host_wdata,
    input wire [13:0] literal_addr,
    output wire [31:0] literal_data,
    input wire d_we,
    input wire [2:0] d_warp,
    input wire [LANES-1:0] d_mask,
    input wire [31:0] d_pc4,
    input wire b_we,
    input wire [2:0] b_warp,
    input wire [LANES-1:0] b_mask,
    input wire [LANES*32-1:0] b_target,
    input wire w_we,
    input wire [2:0] w_warp,
    input wire [LANES-1:0] w_mask,
    input wire [LANES*32-1:0] w_pc,
    input wire [2:0] exit_warp,
    input wire [LANES-1:0] exit_mask,
    input wire hold_set,
    input wire [2:0] hold_warp,
    input wire release_hold,
    input wire [2:0] release_warp,
    output reg fd_valid,
    output reg [2:0] fd_warp,
    output reg [31:0] fd_pc,
    output reg [LANES-1:0] fd_mask,
    output wire [31:0] fd_ins,
    output wire [7:0] warp_live_out,
    output wire [31:0] debug_lane0_pc,
    output wire debug_warp0_ready,
    output wire [8*LANES-1:0] live_mask_out
);
    wire [2:0] turn, selected_warp;
    wire sched_valid;
    wire [7:0] pc_ready, warp_live;
    assign debug_warp0_ready = pc_ready[0];
    assign warp_live_out = warp_live;
    wire [31:0] selected_pc;
    wire [LANES-1:0] selected_mask;
    wire [2:0] lookahead = turn + 3'd3;
    warp_sched u_sched (
        .clk(clk), .rst(rst || start), .active(warp_enabled & warp_live),
        .pc_ready(pc_ready), .warp(turn), .valid(sched_valid)
    );
    lane_pcs #(.LANES(LANES)) u_pcs (
        .clk(clk), .rst(rst), .start(start), .start_pc(start_pc),
        .nwarps(nwarps), .rwarp(lookahead),
        .pc(selected_pc), .active(selected_mask), .pc_warp(selected_warp),
        .debug_lane0_pc(debug_lane0_pc),
        .warp_live(warp_live), .live_mask(live_mask_out), .pc_ready(pc_ready),
        .d_we(d_we), .d_warp(d_warp), .d_mask(d_mask), .d_pc4(d_pc4),
        .b_we(b_we), .b_warp(b_warp), .b_mask(b_mask), .b_target(b_target),
        .w_we(w_we), .w_warp(w_warp), .w_mask(w_mask), .w_pc(w_pc),
        .exit_warp(exit_warp), .exit_mask(exit_mask),
        .hold_set(hold_set), .hold_warp(hold_warp),
        .release_hold(release_hold), .release_warp(release_warp)
    );
    wire fetch_valid = sched_valid && selected_warp == turn && (|selected_mask);
    wire [13:0] port_b_addr = host_we ? host_addr : literal_addr;
    kernel_mem u_code (
        .clk(clk), .fetch_addr(selected_pc[13:0]), .instruction(fd_ins),
        .b_addr(port_b_addr), .b_we(host_we), .b_wdata(host_wdata),
        .b_rdata(literal_data)
    );
    always @(posedge clk) begin
        fd_valid <= !rst && !start && fetch_valid;
        fd_warp <= selected_warp;
        fd_pc <= selected_pc;
        fd_mask <= selected_mask;
    end
endmodule
