module pc_mux (
    input  [3:0]  ra,
    input  [31:0] rd,
    input  [31:0] pc8,
    output [31:0] val
);
    assign val = (ra == 4'd15) ? pc8 : rd;
endmodule