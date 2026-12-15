// Four-cycle branch path, aligned with lane_execute's X0..X3 result.
module branch_unit (
    input wire clk,
    input wire rst,
    input wire valid,
    input wire is_b,
    input wire is_bl,
    input wire is_bx,
    input wire [3:0] cond,
    input wire [3:0] nzcv,
    input wire [31:0] pc,
    input wire [23:0] imm24,
    input wire [31:0] rm,
    output reg taken,
    output reg [31:0] target,
    output reg [31:0] link,
    output reg link_we,
    output reg unsupported
);
    wire pass;
    cond_check u_cond (.cond(cond), .nzcv(nzcv), .pass(pass));
    wire branch_op = is_b | is_bx;
    wire bad_thumb = is_bx & rm[0];
    wire [31:0] offset = {{6{imm24[23]}}, imm24, 2'b00};
    wire [31:0] next_target = is_bx ? {rm[31:1], 1'b0} : pc + 32'd8 + offset;

    reg [3:0] take_pipe, link_pipe, bad_pipe;
    reg [31:0] target1, target2, target3;
    reg [31:0] link1, link2, link3;
    always @(posedge clk) begin
        take_pipe <= rst ? 4'b0 : {take_pipe[2:0], valid & pass & branch_op & !bad_thumb};
        link_pipe <= rst ? 4'b0 : {link_pipe[2:0], valid & pass & is_bl};
        bad_pipe  <= rst ? 4'b0 : {bad_pipe[2:0], valid & pass & bad_thumb};
        target1 <= next_target;
        target2 <= target1;
        target3 <= target2;
        target  <= target3;
        link1 <= pc + 32'd4;
        link2 <= link1;
        link3 <= link2;
        link  <= link3;
        taken <= rst ? 1'b0 : take_pipe[2];
        link_we <= rst ? 1'b0 : link_pipe[2];
        unsupported <= rst ? 1'b0 : bad_pipe[2];
    end
endmodule
