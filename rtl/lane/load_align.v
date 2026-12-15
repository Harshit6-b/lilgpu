module load_align(
    input [31:0] rdata,
    input [1:0] addr_lo,
    input [1:0] size,
    input signed_ld,
    output reg [31:0] value
);

    wire [31:0] sh = rdata >> {addr_lo, 3'b000};          // byte addr_lo moves down to bits 7:0
    wire [7:0]  b  = sh[7:0];
    wire [15:0] h  = addr_lo[1] ? rdata[31:16] : rdata[15:0];

    always @(*) begin
        case (size)                                         // step 3
            2'd0:    value = signed_ld ? {{24{b[7]}},  b} : {24'b0, b};   // byte
            2'd1:    value = signed_ld ? {{16{h[15]}}, h} : {16'b0, h};   // half
            default: value = rdata;                                       // word
        endcase
    end

endmodule
