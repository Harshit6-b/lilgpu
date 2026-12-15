`timescale 1ns/1ps
module tb_fma4;
    reg clk = 0;
    always #5 clk = ~clk;
    reg valid = 0;
    reg [31:0] a = 0, b = 0, c = 0;
    wire out_valid;
    wire [31:0] out_data;
    integer seen = 0;

    fp32_fma4 dut (
        .aclk(clk),
        .s_axis_a_tvalid(valid), .s_axis_a_tdata(a),
        .s_axis_b_tvalid(valid), .s_axis_b_tdata(b),
        .s_axis_c_tvalid(valid), .s_axis_c_tdata(c),
        .s_axis_operation_tvalid(valid), .s_axis_operation_tdata(8'd0),
        .m_axis_result_tvalid(out_valid), .m_axis_result_tdata(out_data)
    );

    initial begin
        @(negedge clk);
        a = 32'h3fc00000; b = 32'h40000000; c = 32'h3e800000; valid = 1;
        @(negedge clk);
        a = 32'hbfc00000; b = 32'h40000000; c = 32'h3e800000;
        @(negedge clk);
        a = 32'h00000000; b = 32'h40000000; c = 32'h3f800000;
        @(negedge clk);
        valid = 0;
        repeat (12) @(negedge clk);
        if (seen != 3) $fatal(1, "FMA produced %0d of 3 results", seen);
        $display("FMA4 PASS: 3 FP32 results");
        $finish;
    end

    always @(posedge clk) begin
        if (out_valid) begin
            case (seen)
                0: if (out_data !== 32'h40500000) $fatal(1, "FMA case 0: %h", out_data);
                1: if (out_data !== 32'hc0300000) $fatal(1, "FMA case 1: %h", out_data);
                2: if (out_data !== 32'h3f800000) $fatal(1, "FMA case 2: %h", out_data);
                default: $fatal(1, "FMA emitted extra result");
            endcase
            seen = seen + 1;
        end
    end
endmodule
