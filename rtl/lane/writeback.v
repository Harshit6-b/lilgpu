// One W-stage choice, with r15 redirected to the PC table.
module writeback (
    input wire valid,
    input wire [2:0] kind,
    input wire [3:0] wa,
    input wire we,
    input wire writes_pc,
    input wire pass,
    input wire [31:0] alu_result,
    input wire alu_we,
    input wire alu_fwe,
    input wire [3:0] alu_nzcv,
    input wire [31:0] load_value,
    input wire [31:0] mul_result,
    input wire [31:0] branch_link,
    input wire branch_link_we,
    output reg [31:0] wd,
    output wire reg_we,
    output wire flag_we,
    output wire [3:0] flag_value,
    output wire pc_we,
    output wire [31:0] pc_value,
    output wire pc_release
);
`include "lane_defs.vh"
    reg write_value;
    always @(*) begin
        wd = 32'b0;
        write_value = 1'b0;
        case (kind)
            K_ALU: begin wd = alu_result; write_value = we & alu_we; end
            K_LD:  begin wd = load_value; write_value = we & pass; end
            K_MUL: begin wd = mul_result; write_value = we & pass; end
            K_BR:  begin wd = branch_link; write_value = we & branch_link_we; end
            default: begin end
        endcase
    end
    assign reg_we = valid & write_value & (wa != R_PC);
    assign pc_we = valid & write_value & writes_pc & (wa == R_PC);
    assign pc_value = wd;
    assign pc_release = valid & writes_pc;
    assign flag_we = valid & (kind == K_ALU) & alu_fwe;
    assign flag_value = alu_nzcv;
endmodule
