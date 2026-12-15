module fetch_top(
    input clk, rst,
    input [7:0] active,
    input d_we, input [2:0] d_warp, input [31:0] d_pc4,
    input b_we, input [2:0] b_warp, input [31:0] b_target,
    input b_release,
    input w_we, input [2:0] w_warp, input [31:0] w_pc,
    input hold_set, input [2:0] hold_warp, input w_release,
    output [2:0] warp, output valid, output [31:0] pc,
    output [7:0] pc_ready
);
    warp_sched sched(.clk(clk),.rst(rst),.active(active),.pc_ready(pc_ready),.warp(warp),.valid(valid));
    pc_table pcs(.clk(clk),.rst(rst),.rwarp(warp),.pc(pc),
        .d_we(d_we),.d_warp(d_warp),.d_pc4(d_pc4),
        .b_we(b_we),.b_warp(b_warp),.b_target(b_target),.b_release(b_release),
        .w_we(w_we),.w_warp(w_warp),.w_pc(w_pc),
        .hold_set(hold_set),.hold_warp(hold_warp),
        .w_release(w_release),.pc_ready(pc_ready));
endmodule
