// shift_rotate: stage X1. Carries out the recipe from shift_prep:
//     op2 = (ROR(d, amt) & keep) | fill,   carry picked by csel
// One 32-bit rotator (5 mux levels, about 3 LUT levels) and one AND/OR.
module shift_rotate (
    input      [31:0] d,
    input      [4:0]  amt,
    input      [31:0] keep,
    input      [31:0] fill,
    input      [1:0]  csel,       // 0 c_in, 1 zero, 2 rot[31], 3 rot[0]
    input             c_in,
    output     [31:0] op2,
    output reg        shift_c
);

    wire [63:0] dd  = {d, d} >> amt;
    wire [31:0] rot = dd[31:0];

    assign op2 = (rot & keep) | fill;

    always @(*) begin
        case (csel)
            2'd0:    shift_c = c_in;
            2'd1:    shift_c = 1'b0;
            2'd2:    shift_c = rot[31];
            default: shift_c = rot[0];
        endcase
    end

endmodule
