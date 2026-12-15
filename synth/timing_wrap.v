// Timing harness only (not part of the GPU): registers every input of
// lane_execute, standing in for the R-stage pipeline register, so Vivado
// measures real register -> shifter -> ALU -> register paths.
module lane_execute_timing_wrap (
    input clk, input rst, input [190:0] in_bits,
    output [31:0] out_result, output [3:0] out_nzcv,
    output out_write_rd, output out_write_flags
);
    reg [190:0] r;
    always @(posedge clk) r <= in_bits;
    lane_execute u (
        .clk(clk), .rst(rst),
        .cond(r[3:0]), .set_flags(r[4]), .nzcv_in(r[8:5]),
        .op_type(r[11:9]), .opcode(r[15:12]),
        .rn(r[47:16]), .rm(r[79:48]), .rs(r[87:80]), .rd_old(r[119:88]),
        .is_imm(r[120]), .imm8(r[128:121]), .rot4(r[132:129]),
        .by_reg(r[133]), .imm5(r[138:134]), .shift_type(r[140:139]),
        .imm16(r[156:141]), .lsb(r[161:157]), .widthm1(r[166:162]),
        .out_result(out_result), .out_nzcv(out_nzcv),
        .out_write_rd(out_write_rd), .out_write_flags(out_write_flags));
endmodule
