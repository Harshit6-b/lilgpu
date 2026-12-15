// alu_decode: stage X0. Decodes the opcode into the adder's controls early,
// so in X2 the adder inputs are one LUT away from the carry chain:
//     A = swap ? op2 : rn
//     B = (swap ? rn : op2) ^ {32{inv_b}}
//     sum = A + B + cin
module alu_decode (
    input      [3:0] opcode,
    input            c_flag,     // current C flag
    output reg       swap,       // RSB/RSC: op2 - rn
    output reg       inv_b,      // subtracts: add the inverted operand
    output reg       cin,
    output           is_arith    // opcodes that use the adder
);

    assign is_arith = (opcode[3:1] == 3'b001) || (opcode[3:2] == 2'b01) || (opcode[3:1] == 3'b101);

    always @(*) begin
        case (opcode)
            4'b0010, 4'b1010: begin swap = 1'b0; inv_b = 1'b1; cin = 1'b1;   end // SUB, CMP
            4'b0011:          begin swap = 1'b1; inv_b = 1'b1; cin = 1'b1;   end // RSB
            4'b0101:          begin swap = 1'b0; inv_b = 1'b0; cin = c_flag; end // ADC
            4'b0110:          begin swap = 1'b0; inv_b = 1'b1; cin = c_flag; end // SBC
            4'b0111:          begin swap = 1'b1; inv_b = 1'b1; cin = c_flag; end // RSC
            default:          begin swap = 1'b0; inv_b = 1'b0; cin = 1'b0;   end // ADD, CMN
        endcase
    end

endmodule
