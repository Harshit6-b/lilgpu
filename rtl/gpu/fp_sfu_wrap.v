// One outstanding FP32 special function. op: 0 exp, 1 reciprocal,
// 2 rsqrt, 3 ReLU.
module fp_sfu_wrap (
    input wire clk,
    input wire rst,
    input wire start,
    input wire [1:0] op,
    input wire [31:0] x,
    output reg busy,
    output reg done,
    output reg fault,
    output reg [31:0] result
);
    wire issue = start && !busy && op != 2'd3;
    reg [1:0] op_q;
    wire exp_valid, recip_valid, rsqrt_valid;
    wire [31:0] exp_result, recip_result, rsqrt_result;
`ifdef VERILATOR
    wire sim_valid;
    wire [31:0] sim_result;
    fp_sfu_sim u_sim (
        .clk(clk), .valid(issue), .op(op), .x(x),
        .out_valid(sim_valid), .result(sim_result)
    );
    assign exp_valid = sim_valid && op_q == 2'd0;
    assign recip_valid = sim_valid && op_q == 2'd1;
    assign rsqrt_valid = sim_valid && op_q == 2'd2;
    assign exp_result = sim_result;
    assign recip_result = sim_result;
    assign rsqrt_result = sim_result;
`else
    fp32_exp u_exp (
        .aclk(clk), .s_axis_a_tvalid(issue && op == 2'd0),
        .s_axis_a_tdata(x), .m_axis_result_tvalid(exp_valid),
        .m_axis_result_tdata(exp_result)
    );
    fp32_recip u_recip (
        .aclk(clk), .s_axis_a_tvalid(issue && op == 2'd1),
        .s_axis_a_tdata(x), .m_axis_result_tvalid(recip_valid),
        .m_axis_result_tdata(recip_result)
    );
    fp32_rsqrt u_rsqrt (
        .aclk(clk), .s_axis_a_tvalid(issue && op == 2'd2),
        .s_axis_a_tdata(x), .m_axis_result_tvalid(rsqrt_valid),
        .m_axis_result_tdata(rsqrt_result)
    );
`endif
    wire selected_valid = op_q == 2'd0 ? exp_valid :
                          op_q == 2'd1 ? recip_valid : rsqrt_valid;
    wire [31:0] selected_result = op_q == 2'd0 ? exp_result :
                                  op_q == 2'd1 ? recip_result : rsqrt_result;
    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0;
            done <= 1'b0;
            fault <= 1'b0;
            result <= 32'd0;
            op_q <= 2'd0;
        end else begin
            done <= 1'b0;
            fault <= 1'b0;
            if (start && !busy) begin
                if (op == 2'd3) begin
                    result <= x[31] ? 32'd0 : x;
                    done <= 1'b1;
                end else begin
                    busy <= 1'b1;
                    op_q <= op;
                end
            end
            if (busy && selected_valid) begin
                result <= selected_result;
                done <= 1'b1;
                busy <= 1'b0;
            end
        end
    end
endmodule
