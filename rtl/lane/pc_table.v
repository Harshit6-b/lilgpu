//holds 8PCs, one warp per lane
module pc_table(
    input clk,
    input rst,
    input [2:0] rwarp, //from warp_sched
    output [31:0] pc,
    input d_we,
    input [2:0] d_warp,
    input [31:0] d_pc4,
    input b_we,
    input [2:0] b_warp,
    input [31:0] b_target,
    input b_release,
    input w_we,
    input [2:0] w_warp,
    input [31:0] w_pc,
    input hold_set,
    input [2:0] hold_warp,
    input w_release,
    output reg [7:0] pc_ready
);

    parameter RESET_PC = 32'h0000_0000;

    reg [31:0] pcs [0:7];
    assign pc = pcs[rwarp];

    integer i;
    always @(posedge clk) begin
        for (i = 0; i < 8; i = i + 1) begin
            if (rst) begin
                pcs[i]      <= RESET_PC;
                pc_ready[i] <= 1'b1;
            end else begin
                if      (w_we && w_warp == i[2:0]) pcs[i] <= w_pc;
                else if (b_we && b_warp == i[2:0]) pcs[i] <= b_target;
                else if (d_we && d_warp == i[2:0]) pcs[i] <= d_pc4;

                if      (hold_set && hold_warp == i[2:0]) pc_ready[i] <= 1'b0;
                else if ((b_release && b_warp == i[2:0]) ||
                         (w_release && w_warp == i[2:0])) pc_ready[i] <= 1'b1;
            end
        end
    end

endmodule
