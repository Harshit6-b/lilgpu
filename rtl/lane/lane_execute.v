// lane_execute: the execute stages of one lane, X0 -> X1 -> X2 -> X3.
//
//   X0: shift_prep (shift recipe), cond_check (pass), alu_decode (adder controls)
//   X1: shift_rotate (operand 2 + carry)
//   X2: alu        (one adder, logic unit, MOVW/MOVT/CLZ/UBFX)
//   X3: alu_result (pick the result, N Z C V, gate with pass and S)
//
// Latency: 4 clock cycles. Inputs presented before clock edge k appear on
// out_* after edge k+3. A new instruction can enter every cycle.
// 4 stages so each fits in 4 ns (250 MHz); with 8 warps taking turns, a warp's
// next instruction reads registers 8 cycles later, after this result is ready.
module lane_execute (
    input             clk,
    input             rst,          // synchronous, active high

    // condition and S bit
    input      [3:0]  cond,         // instruction bits 31:28
    input             set_flags,    // S bit, instruction bit 20
    input      [3:0]  nzcv_in,      // this lane's current flags

    // what the instruction is
    input      [2:0]  op_type,      // 0 DP, 1 MOVW, 2 MOVT, 3 CLZ, 4 UBFX
    input      [3:0]  opcode,       // AND..MVN (DP only)

    // register values (from the R stage)
    input      [31:0] rn,
    input      [31:0] rm,
    input      [7:0]  rs,           // Rs[7:0], shift amount by register
    input      [31:0] rd_old,       // old Rd, for MOVT

    // operand 2 controls
    input             is_imm,
    input             is_imm12,
    input      [11:0] imm12,
    input      [7:0]  imm8,
    input      [3:0]  rot4,
    input             by_reg,
    input      [4:0]  imm5,
    input      [1:0]  shift_type,

    // extra-instruction fields
    input      [15:0] imm16,        // MOVW / MOVT
    input      [4:0]  lsb,          // UBFX
    input      [4:0]  widthm1,      // UBFX

    // X3 -> M pipeline register outputs
    output reg [31:0] out_result,
    output reg [3:0]  out_nzcv,
    output reg        out_write_rd,
    output reg        out_write_flags
);

    // ================================================================ X0
    wire [31:0] p_d, p_keep, p_fill;
    wire [4:0]  p_amt;
    wire [1:0]  p_csel;
    wire        pass, swap, inv_b, cin, is_arith;

    shift_prep u_prep (
        .rm(rm), .rs(rs), .imm5(imm5), .shift_type(shift_type),
        .by_reg(by_reg), .is_imm(is_imm), .is_imm12(is_imm12),
        .imm12(imm12), .c_in(nzcv_in[1]),
        .imm8(imm8), .rot4(rot4),
        .d(p_d), .amt(p_amt), .keep(p_keep), .fill(p_fill), .csel(p_csel)
    );

    cond_check u_cond (.cond(cond), .nzcv(nzcv_in), .pass(pass));

    alu_decode u_dec (
        .opcode(opcode), .c_flag(nzcv_in[1]),
        .swap(swap), .inv_b(inv_b), .cin(cin), .is_arith(is_arith)
    );

    // X0 -> X1 register
    reg [31:0] x1_d, x1_keep, x1_fill, x1_rn;
    reg [4:0]  x1_amt, x1_lsb, x1_widthm1;
    reg [1:0]  x1_csel;
    reg        x1_pass, x1_swap, x1_inv_b, x1_cin, x1_is_arith, x1_set_flags;
    reg [3:0]  x1_nzcv, x1_opcode;
    reg [2:0]  x1_op_type;
    reg [15:0] x1_rd_old_lo, x1_imm16;

    always @(posedge clk) begin
        x1_pass      <= rst ? 1'b0 : pass;      // pass = 0 means nothing is written
        x1_d         <= p_d;
        x1_amt       <= p_amt;
        x1_keep      <= p_keep;
        x1_fill      <= p_fill;
        x1_csel      <= p_csel;
        x1_swap      <= swap;
        x1_inv_b     <= inv_b;
        x1_cin       <= cin;
        x1_is_arith  <= is_arith;
        x1_rn        <= rn;
        x1_set_flags <= set_flags;
        x1_nzcv      <= nzcv_in;
        x1_opcode    <= opcode;
        x1_op_type   <= op_type;
        x1_rd_old_lo <= rd_old[15:0];
        x1_imm16     <= imm16;
        x1_lsb       <= lsb;
        x1_widthm1   <= widthm1;
    end

    // ================================================================ X1
    wire [31:0] op2;
    wire        shift_c;

    shift_rotate u_rot (
        .d(x1_d), .amt(x1_amt), .keep(x1_keep), .fill(x1_fill),
        .csel(x1_csel), .c_in(x1_nzcv[1]),
        .op2(op2), .shift_c(shift_c)
    );

    // X1 -> X2 register
    reg [31:0] x2_op2, x2_rn;
    reg        x2_shift_c, x2_pass, x2_swap, x2_inv_b, x2_cin, x2_is_arith, x2_set_flags;
    reg [3:0]  x2_nzcv, x2_opcode;
    reg [2:0]  x2_op_type;
    reg [15:0] x2_rd_old_lo, x2_imm16;
    reg [4:0]  x2_lsb, x2_widthm1;

    always @(posedge clk) begin
        x2_pass      <= rst ? 1'b0 : x1_pass;
        x2_op2       <= op2;
        x2_shift_c   <= shift_c;
        x2_swap      <= x1_swap;
        x2_inv_b     <= x1_inv_b;
        x2_cin       <= x1_cin;
        x2_is_arith  <= x1_is_arith;
        x2_rn        <= x1_rn;
        x2_set_flags <= x1_set_flags;
        x2_nzcv      <= x1_nzcv;
        x2_opcode    <= x1_opcode;
        x2_op_type   <= x1_op_type;
        x2_rd_old_lo <= x1_rd_old_lo;
        x2_imm16     <= x1_imm16;
        x2_lsb       <= x1_lsb;
        x2_widthm1   <= x1_widthm1;
    end

    // ================================================================ X2
    wire [32:0] sum;
    wire        a_sign, b_sign;
    wire [31:0] logic_r, extra_r;

    alu u_alu (
        .op_type  (x2_op_type),
        .opcode   (x2_opcode),
        .rn       (x2_rn),
        .op2      (x2_op2),
        .swap     (x2_swap),
        .inv_b    (x2_inv_b),
        .cin      (x2_cin),
        .rd_old_lo(x2_rd_old_lo),
        .imm16    (x2_imm16),
        .lsb      (x2_lsb),
        .widthm1  (x2_widthm1),
        .sum      (sum),
        .a_sign   (a_sign),
        .b_sign   (b_sign),
        .logic_r  (logic_r),
        .extra_r  (extra_r)
    );

    // X2 -> X3 register
    reg [32:0] x3_sum;
    reg        x3_a_sign, x3_b_sign, x3_is_arith, x3_shift_c, x3_pass, x3_set_flags;
    reg [31:0] x3_logic_r, x3_extra_r;
    reg [3:0]  x3_nzcv, x3_opcode;
    reg [2:0]  x3_op_type;

    always @(posedge clk) begin
        x3_pass      <= rst ? 1'b0 : x2_pass;
        x3_sum       <= sum;
        x3_a_sign    <= a_sign;
        x3_b_sign    <= b_sign;
        x3_is_arith  <= x2_is_arith;
        x3_logic_r   <= logic_r;
        x3_extra_r   <= extra_r;
        x3_shift_c   <= x2_shift_c;
        x3_set_flags <= x2_set_flags;
        x3_nzcv      <= x2_nzcv;
        x3_opcode    <= x2_opcode;
        x3_op_type   <= x2_op_type;
    end

    // ================================================================ X3
    wire [31:0] result;
    wire [3:0]  nzcv_out;
    wire        writes_rd;

    alu_result u_result (
        .op_type  (x3_op_type),
        .opcode   (x3_opcode),
        .is_arith (x3_is_arith),
        .sum      (x3_sum),
        .a_sign   (x3_a_sign),
        .b_sign   (x3_b_sign),
        .logic_r  (x3_logic_r),
        .extra_r  (x3_extra_r),
        .shift_c  (x3_shift_c),
        .nzcv_in  (x3_nzcv),
        .result   (result),
        .nzcv_out (nzcv_out),
        .writes_rd(writes_rd)
    );

    // gating: nothing is kept unless the condition passed
    wire write_rd    = x3_pass & writes_rd;
    wire write_flags = x3_pass & x3_set_flags & (x3_op_type == 3'd0);

    // X3 -> M pipeline register
    always @(posedge clk) begin
        if (rst) begin
            out_write_rd    <= 1'b0;   // after reset, M must not write anything
            out_write_flags <= 1'b0;
        end else begin
            out_write_rd    <= write_rd;
            out_write_flags <= write_flags;
        end
        out_result <= result;          // data needs no reset: unused while writes are 0
        out_nzcv   <= nzcv_out;
    end

endmodule
