// alu: stage X2. Computes, but does not choose:
//   * ONE 33-bit adder for all 8 arithmetic ops (controls decoded in X0)
//   * the logic unit (AND/EOR/ORR/BIC/MOV/MVN)
//   * the extra instructions (MOVW/MOVT/CLZ/UBFX)
// Stage X3 (alu_result.v) picks between them and makes the flags.
module alu (
    input      [2:0]  op_type,     // 0 DP, 1 MOVW, 2 MOVT, 3 CLZ, 4 UBFX
    input      [3:0]  opcode,      // for the logic unit
    input      [31:0] rn,
    input      [31:0] op2,
    input             swap,        // adder controls from alu_decode
    input             inv_b,
    input             cin,
    input      [15:0] rd_old_lo,   // old Rd[15:0], for MOVT
    input      [15:0] imm16,
    input      [4:0]  lsb,
    input      [4:0]  widthm1,
    output     [32:0] sum,         // bit 32 = carry out
    output            a_sign,      // A[31] and B[31]: X3 computes V from these
    output            b_sign,
    output reg [31:0] logic_r,
    output reg [31:0] extra_r      // MOVW/MOVT/CLZ/UBFX result
);

    localparam MOVW = 3'd1, MOVT = 3'd2, CLZ = 3'd3, UBFX = 3'd4;

    // ---- the one adder ----
    wire [31:0] A = swap ? op2 : rn;
    wire [31:0] B = (swap ? rn : op2) ^ {32{inv_b}};
    assign sum    = {1'b0, A} + {1'b0, B} + {32'b0, cin};
    assign a_sign = A[31];
    assign b_sign = B[31];

    // ---- logic unit ----
    always @(*) begin
        case (opcode)
            4'b0000, 4'b1000: logic_r = rn & op2;    // AND, TST
            4'b0001, 4'b1001: logic_r = rn ^ op2;    // EOR, TEQ
            4'b1100:          logic_r = rn | op2;    // ORR
            4'b1110:          logic_r = rn & ~op2;   // BIC
            4'b1111:          logic_r = ~op2;        // MVN
            default:          logic_r = op2;         // MOV
        endcase
    end

    // ---- extra instructions ----
    reg [5:0] clz;
    integer i;
    always @(*) begin                                // highest set bit wins
        clz = 6'd32;
        for (i = 0; i < 32; i = i + 1)
            if (op2[i]) clz = 6'd31 - i[5:0];
    end
    wire [31:0] ubfx_r = (rn >> lsb) & (32'hFFFF_FFFF >> (5'd31 - widthm1));

    always @(*) begin
        case (op_type)
            MOVW:    extra_r = {16'b0, imm16};
            MOVT:    extra_r = {imm16, rd_old_lo};
            CLZ:     extra_r = {26'b0, clz};
            UBFX:    extra_r = ubfx_r;
            default: extra_r = 32'b0;
        endcase
    end

endmodule
