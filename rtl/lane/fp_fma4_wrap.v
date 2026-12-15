// One result per cycle, four clock edges from input to output.
// FPGA builds use the measured Vivado FP32 IP; Verilator uses a C++ model.
module fp_fma4_wrap (
    input wire clk,
    input wire valid,
    input wire [31:0] a, b, c,
    output wire out_valid,
    output wire [31:0] result
);
`ifdef VERILATOR
    fp_fma4_sim u_model (
        .clk(clk), .valid(valid), .a(a), .b(b), .c(c),
        .out_valid(out_valid), .result(result)
    );
`else
    fp32_fma4 u_ip (
        .aclk(clk),
        .s_axis_a_tvalid(valid), .s_axis_a_tdata(a),
        .s_axis_b_tvalid(valid), .s_axis_b_tdata(b),
        .s_axis_c_tvalid(valid), .s_axis_c_tdata(c),
        .s_axis_operation_tvalid(valid), .s_axis_operation_tdata(8'd0),
        .m_axis_result_tvalid(out_valid), .m_axis_result_tdata(result)
    );
`endif
endmodule
