// alu_result: stage X3 of the lane. Picks the answer and makes the flags.
//   result    : adder, logic unit, or extra instruction
//   nzcv_out  : N, Z from the result; C, V from the adder (arith) or shifter/old V (logic)
//   writes_rd : 0 for TST/TEQ/CMP/CMN
module alu_result (
    input      [2:0]  op_type,
    input      [3:0]  opcode,
    input             is_arith,
    input      [32:0] sum,
    input             a_sign,      // adder input A[31]
    input             b_sign,      // adder input B[31]
    input      [31:0] logic_r,
    input      [31:0] extra_r,
    input             shift_c,
    input      [3:0]  nzcv_in,
    output     [31:0] result,
    output     [3:0]  nzcv_out,
    output            writes_rd
);

    wire        is_dp = (op_type == 3'd0);
    wire        v_add = (a_sign == b_sign) && (sum[31] != a_sign);   // signed overflow
    wire [31:0] dp_r  = is_arith ? sum[31:0] : logic_r;

    assign result    = is_dp ? dp_r : extra_r;
    assign writes_rd = !(is_dp && opcode[3:2] == 2'b10);
    assign nzcv_out  = is_dp ? { dp_r[31],
                                 (dp_r == 32'b0),
                                 is_arith ? sum[32] : shift_c,
                                 is_arith ? v_add   : nzcv_in[0] }
                             : nzcv_in;                 // extras never change flags

endmodule
