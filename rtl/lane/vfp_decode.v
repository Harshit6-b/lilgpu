// First compiler-observed A32 VFPv4 single-precision subset.
// Unsupported VFP encodings remain undefined in the integer decoder.
module vfp_decode (
    input  wire [31:0] ins,
    output wire        accept,
    output wire        is_fma,
    output wire        is_load,
    output wire        is_store,
    output wire [3:0]  rn,
    output wire [4:0]  sd,
    output wire [4:0]  sn,
    output wire [4:0]  sm,
    output wire [31:0] mem_offset,
    output wire        base_writeback
);
    wire conditional = ins[31:28] != 4'b1111;
    wire single = ins[11:8] == 4'b1010;
    wire fma_shape = ins[27:23] == 5'b11101 && ins[21:20] == 2'b10 &&
                     !ins[6] && !ins[4] && single;
    wire imm_memory = ins[27:24] == 4'b1101 && !ins[21] && single;
    wire one_reg_multi = ins[27:24] == 4'b1100 && ins[23] && ins[21] &&
                         single && ins[7:0] == 8'd1;
    assign is_fma = conditional && fma_shape;
    assign is_load = conditional && (imm_memory || one_reg_multi) && ins[20];
    assign is_store = conditional && (imm_memory || one_reg_multi) && !ins[20];
    assign accept = is_fma || is_load || is_store;

    assign rn = ins[19:16];
    assign sd = {ins[15:12], ins[22]};
    assign sn = {ins[19:16], ins[7]};
    assign sm = {ins[3:0], ins[5]};
    wire [31:0] off = {22'b0, ins[7:0], 2'b00};
    assign mem_offset = !imm_memory ? 32'd0 : ins[23] ? off : -off;
    assign base_writeback = conditional && one_reg_multi;
endmodule
