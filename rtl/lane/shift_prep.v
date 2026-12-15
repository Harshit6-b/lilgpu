// shift_prep: stage X0. Turns every ARM operand-2 form into ONE recipe for X1:
//
//     op2   = (ROR(d, amt) & keep) | fill
//     carry = c_in | 0 | rot[31] | rot[0]      (chosen by csel)
//
// so X1 is only a rotator and one AND/OR. All the "special amount" logic
// (0, 32, more than 32, RRX, LSR #32 ...) is worked out here, a cycle earlier.
//
// Why each case works (rotate right by k puts d[(i+k) mod 32] in bit i):
//   LSR/ASR/ROR #n : amt = n,      carry = rot[31] = rm[n-1]
//   LSL #n         : amt = 32-n,   carry = rot[0]  = rm[32-n]
//   amt = 0 cases  : rot = rm,     so rot[31] = rm[31] and rot[0] = rm[0]
//   RRX            : amt = 1,      bit 31 replaced by c_in, carry = rot[31] = rm[0]
module shift_prep (
    input      [31:0] rm,
    input      [7:0]  rs,
    input      [4:0]  imm5,
    input      [1:0]  shift_type,
    input             by_reg,
    input             is_imm,
    input             is_imm12,
    input      [11:0] imm12,
    input             c_in,
    input      [7:0]  imm8,
    input      [3:0]  rot4,
    output reg [31:0] d,          // value to rotate
    output reg [4:0]  amt,        // rotate-right amount
    output reg [31:0] keep,       // bits of the rotated value to keep
    output reg [31:0] fill,       // bits to force to 1 (sign fill, RRX carry)
    output reg [1:0]  csel        // carry source, see C_* below
);

    localparam LSL = 2'b00, LSR = 2'b01, ASR = 2'b10;
    localparam C_IN = 2'd0, C_ZERO = 2'd1, C_TOP = 2'd2, C_BOT = 2'd3;

    wire [4:0]  n5     = by_reg ? rs[4:0] : imm5;
    wire [31:0] mask_r = 32'hFFFF_FFFF >> n5;            // keeps the bottom 32-n bits
    wire [31:0] mask_l = 32'hFFFF_FFFF << n5;            // keeps the top 32-n bits
    wire        sign   = rm[31];

    wire imm5_zero = !by_reg && (imm5 == 5'd0);          // means #0, #32, #32, RRX
    wire rs_zero   =  by_reg && (rs == 8'd0);
    wire rs_eq32   =  by_reg && (rs == 8'd32);
    wire rs_ge32   =  by_reg && (rs >= 8'd32);

    always @(*) begin
        // default: rm unchanged, carry unchanged
        d = rm;  amt = 5'd0;  keep = 32'hFFFF_FFFF;  fill = 32'b0;  csel = C_IN;

        if (is_imm12) begin                                 // plain load/store offset
            d    = {20'b0, imm12};
            csel = C_IN;
        end
        else if (is_imm) begin                              // imm8 ROR 2*rot4
            d    = {24'b0, imm8};
            amt  = {rot4, 1'b0};
            csel = (rot4 == 4'd0) ? C_IN : C_TOP;
        end
        else if (rs_zero) begin
            // shift by register 0: defaults
        end
        else begin
            case (shift_type)
                LSL: begin
                    if (imm5_zero) begin
                        // LSL #0: defaults
                    end else if (rs_ge32) begin              // by 32: 0, C = rm[0]; more: 0, C = 0
                        keep = 32'b0;
                        csel = rs_eq32 ? C_BOT : C_ZERO;
                    end else begin
                        amt  = 5'd0 - n5;                    // 32 - n
                        keep = mask_l;
                        csel = C_BOT;
                    end
                end
                LSR: begin
                    if (imm5_zero || rs_ge32) begin          // #32 / by 32: 0, C = rm[31]; more: 0, C = 0
                        keep = 32'b0;
                        csel = (imm5_zero || rs_eq32) ? C_TOP : C_ZERO;
                    end else begin
                        amt  = n5;
                        keep = mask_r;
                        csel = C_TOP;
                    end
                end
                ASR: begin
                    if (imm5_zero || rs_ge32) begin          // all sign bits, C = rm[31]
                        keep = 32'b0;
                        fill = {32{sign}};
                        csel = C_TOP;
                    end else begin
                        amt  = n5;
                        keep = mask_r;
                        fill = ~mask_r & {32{sign}};
                        csel = C_TOP;
                    end
                end
                default: begin                               // ROR
                    if (imm5_zero) begin                     // RRX
                        amt  = 5'd1;
                        keep = 32'h7FFF_FFFF;
                        fill = {c_in, 31'b0};
                        csel = C_TOP;
                    end else begin                           // n5 = 0 (rs = 32, 64 ...) gives rm, C = rm[31]
                        amt  = n5;
                        csel = C_TOP;
                    end
                end
            endcase
        end
    end

endmodule
