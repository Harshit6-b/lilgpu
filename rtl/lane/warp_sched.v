module warp_sched(
    input clk,
    input rst,
    input [7:0] active,   //warp is running (cleared when it halts)
    input [7:0] pc_ready, //0 while a load into pc is still on its way
    output reg [2:0] warp,  // the warp whose turn it is
    output valid
);

    always @(posedge clk) warp <= rst ? 3'd0 : warp + 3'd1;   // 3 bits wrap 7 -> 0
    assign valid = active[warp] & pc_ready[warp];

endmodule
