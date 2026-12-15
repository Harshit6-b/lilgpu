// AXI Lite control and direct host windows for the multi-lane GPU.
// Code and scratchpad are host-owned while the kernel is stopped or complete.
module gpu_axi (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 s_axi_aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI, ASSOCIATED_RESET s_axi_aresetn" *)
    input wire s_axi_aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 s_axi_aresetn RST" *)
    input wire s_axi_aresetn,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *) input wire [19:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *) input wire s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *) output wire s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *) input wire [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *) input wire [3:0] s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *) input wire s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *) output wire s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *) output reg [1:0] s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *) output reg s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *) input wire s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *) input wire [19:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *) input wire s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *) output wire s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *) output reg [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *) output reg [1:0] s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *) output reg s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *) input wire s_axi_rready,
    output wire irq
);
    localparam [31:0] ID = 32'h4c47_5055;
    reg run, start_pulse, started, done_q, irq_pending;
    reg matrix_start_pulse, matrix_done_pending, matrix_fault_pending;
    reg [12:0] matrix_a_base, matrix_b_base;
    reg [16:0] matrix_c_base;
    reg [4:0] matrix_m, matrix_n;
    reg [7:0] matrix_k_blocks;
    reg matrix_fp_mode;
    wire matrix_busy, matrix_done, matrix_fault;
    reg sfu_start_pulse, sfu_done_pending, sfu_fault_pending;
    reg [1:0] sfu_op;
    reg [31:0] sfu_x;
    wire sfu_busy, sfu_done, sfu_fault;
    wire [31:0] sfu_result;
    reg [3:0] nwarps;
    wire all_done;
    wire [7:0] halted;
    wire [31:0] debug_mem_counts, debug_mem_state;
    wire [31:0] debug_front_counts, debug_front_state, debug_lane0_pc;
    wire done = run && started && all_done;
    wire host_available = (!run || done) && !matrix_busy && !matrix_start_pulse;
    assign irq = irq_pending || matrix_done_pending || matrix_fault_pending ||
                 sfu_done_pending || sfu_fault_pending;
    fp_sfu_wrap u_sfu (
        .clk(s_axi_aclk), .rst(!s_axi_aresetn),
        .start(sfu_start_pulse), .op(sfu_op), .x(sfu_x),
        .busy(sfu_busy), .done(sfu_done), .fault(sfu_fault),
        .result(sfu_result)
    );

    reg aw_hold, w_hold;
    reg [19:0] aw_addr;
    reg [31:0] w_data;
    reg [3:0] w_strb;
    reg read_pending;
    reg read_sp;
    reg [19:0] read_addr;
    wire write_fire = aw_hold && w_hold && !s_axi_bvalid && !read_pending;
    wire write_ok = aw_addr[1:0] == 0 && w_strb == 4'hf;
    wire aw_code = aw_addr >= 20'h10000 && aw_addr < 20'h14000;
    wire aw_sp = aw_addr >= 20'h20000 && aw_addr < 20'h80000;
    wire ar_code = s_axi_araddr >= 20'h10000 && s_axi_araddr < 20'h14000;
    wire ar_sp = s_axi_araddr >= 20'h20000 && s_axi_araddr < 20'h80000;
    wire [19:0] host_addr = read_pending ? read_addr :
                            write_fire ? aw_addr : s_axi_araddr;
    wire [31:0] code_rdata, sp_rdata;
    wire code_we = write_fire && write_ok && aw_code && host_available;
    wire sp_we = write_fire && write_ok && aw_sp && host_available;
    wire retire_valid;
    wire [2:0] retire_warp;
    wire [3:0] retire_reg;
    wire [31:0] retire_pc;
    wire [7:0] retire_mask;
    wire [255:0] retire_data;
    reg [31:0] selected_data;
    integer lane;
    always @(*) begin
        selected_data = 32'd0;
        for (lane = 7; lane >= 0; lane = lane - 1)
            if (retire_mask[lane]) selected_data = retire_data[lane*32 +: 32];
    end
    gpu_core_alu u_core (
        .clk(s_axi_aclk), .rst(!s_axi_aresetn || !run),
        .start(start_pulse), .nwarps(nwarps),
        .code_we(code_we), .code_addr(host_addr[13:0]),
        .code_wdata(w_data), .code_rdata(code_rdata),
        .host_sp_we(sp_we), .host_sp_addr(host_addr[18:0] - 19'h20000),
        .host_sp_wdata(w_data), .host_sp_rdata(sp_rdata),
        .matrix_rst(!s_axi_aresetn), .matrix_start(matrix_start_pulse),
        .matrix_a_base(matrix_a_base), .matrix_b_base(matrix_b_base),
        .matrix_c_base(matrix_c_base), .matrix_m(matrix_m),
        .matrix_n(matrix_n), .matrix_k_blocks(matrix_k_blocks),
        .matrix_fp_mode(matrix_fp_mode),
        .matrix_busy(matrix_busy), .matrix_done(matrix_done),
        .matrix_fault(matrix_fault),
        .rf_we(1'b0), .rf_lane(3'd0), .rf_warp(3'd0),
        .rf_reg(4'd0), .rf_wdata(32'd0),
        .retire_valid(retire_valid), .retire_warp(retire_warp),
        .retire_reg(retire_reg), .retire_pc(retire_pc),
        .retire_mask(retire_mask), .retire_data(retire_data),
        .halted(halted), .all_done(all_done),
        .debug_mem_counts(debug_mem_counts), .debug_mem_state(debug_mem_state),
        .debug_front_counts(debug_front_counts), .debug_front_state(debug_front_state),
        .debug_lane0_pc(debug_lane0_pc)
    );

    assign s_axi_awready = !aw_hold && !s_axi_bvalid && !read_pending && !s_axi_rvalid;
    assign s_axi_wready = !w_hold && !s_axi_bvalid && !read_pending && !s_axi_rvalid;
    assign s_axi_arready = !aw_hold && !w_hold && !s_axi_bvalid &&
        !read_pending && !s_axi_rvalid && !s_axi_awvalid && !s_axi_wvalid;
    wire ar_fire = s_axi_arvalid && s_axi_arready;
    reg [31:0] last_pc, last_data;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            run <= 1'b0;
            start_pulse <= 1'b0;
            started <= 1'b0;
            done_q <= 1'b0;
            irq_pending <= 1'b0;
            matrix_start_pulse <= 1'b0;
            matrix_done_pending <= 1'b0;
            matrix_fault_pending <= 1'b0;
            matrix_a_base <= 13'd0;
            matrix_b_base <= 13'd0;
            matrix_c_base <= 17'd0;
            matrix_m <= 5'd0;
            matrix_n <= 5'd0;
            matrix_k_blocks <= 8'd0;
            matrix_fp_mode <= 1'b0;
            sfu_start_pulse <= 1'b0;
            sfu_done_pending <= 1'b0;
            sfu_fault_pending <= 1'b0;
            sfu_op <= 2'd0;
            sfu_x <= 32'd0;
            nwarps <= 4'd1;
            aw_hold <= 1'b0;
            w_hold <= 1'b0;
            s_axi_bvalid <= 1'b0;
            s_axi_bresp <= 2'b00;
            s_axi_rvalid <= 1'b0;
            s_axi_rresp <= 2'b00;
            s_axi_rdata <= 32'd0;
            read_pending <= 1'b0;
            last_pc <= 32'd0;
            last_data <= 32'd0;
        end else begin
            start_pulse <= 1'b0;
            matrix_start_pulse <= 1'b0;
            sfu_start_pulse <= 1'b0;
            if (matrix_done) matrix_done_pending <= 1'b1;
            if (matrix_fault) matrix_fault_pending <= 1'b1;
            if (sfu_done) sfu_done_pending <= 1'b1;
            if (sfu_fault) sfu_fault_pending <= 1'b1;
            if (start_pulse) started <= 1'b1;
            done_q <= done;
            if (done && !done_q) irq_pending <= 1'b1;
            if (retire_valid && (|retire_mask)) begin
                last_pc <= retire_pc;
                last_data <= selected_data;
            end
            if (s_axi_awvalid && s_axi_awready) begin
                aw_addr <= s_axi_awaddr;
                aw_hold <= 1'b1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                w_data <= s_axi_wdata;
                w_strb <= s_axi_wstrb;
                w_hold <= 1'b1;
            end
            if (write_fire) begin
                aw_hold <= 1'b0;
                w_hold <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp <= 2'b10;
                if (write_ok && host_available && (aw_code || aw_sp))
                    s_axi_bresp <= 2'b00;
                if (write_ok && aw_addr == 20'h00000) begin
                    if (w_data[1]) begin
                        run <= 1'b0;
                        started <= 1'b0;
                        irq_pending <= 1'b0;
                    end else if (w_data[0] && !run) begin
                        run <= 1'b1;
                        started <= 1'b0;
                        start_pulse <= 1'b1;
                        irq_pending <= 1'b0;
                    end
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00018 &&
                    w_data >= 1 && w_data <= 8 && !run) begin
                    nwarps <= w_data[3:0];
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00020) begin
                    if (w_data[0]) irq_pending <= 1'b0;
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00030 && !run && host_available &&
                    matrix_m != 0 && matrix_n != 0 && matrix_k_blocks != 0) begin
                    if (w_data[0]) begin
                        matrix_start_pulse <= 1'b1;
                        matrix_done_pending <= 1'b0;
                        matrix_fault_pending <= 1'b0;
                    end
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00034) begin
                    if (w_data[1]) matrix_done_pending <= 1'b0;
                    if (w_data[2]) matrix_fault_pending <= 1'b0;
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00038 && host_available &&
                    w_data < 32'd6144) begin
                    matrix_a_base <= w_data[12:0];
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h0003c && host_available &&
                    w_data < 32'd6144) begin
                    matrix_b_base <= w_data[12:0];
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00040 && host_available &&
                    w_data < 32'd98304) begin
                    matrix_c_base <= w_data[16:0];
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00044 && host_available &&
                    w_data[31:24] == 0 && w_data[15:13] == 0 &&
                    w_data[7:5] == 0 &&
                    w_data[7:0] >= 1 && w_data[7:0] <= 16 &&
                    w_data[15:8] >= 1 && w_data[15:8] <= 16 &&
                    w_data[23:16] >= 1) begin
                    matrix_m <= w_data[4:0];
                    matrix_n <= w_data[12:8];
                    matrix_k_blocks <= w_data[23:16];
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00048 && host_available &&
                    w_data[31:1] == 0) begin
                    matrix_fp_mode <= w_data[0];
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00050 && !sfu_busy &&
                    !sfu_start_pulse) begin
                    if (w_data[0]) begin
                        sfu_start_pulse <= 1'b1;
                        sfu_done_pending <= 1'b0;
                        sfu_fault_pending <= 1'b0;
                    end
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00054) begin
                    if (w_data[1]) sfu_done_pending <= 1'b0;
                    if (w_data[2]) sfu_fault_pending <= 1'b0;
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h00058 && !sfu_busy) begin
                    sfu_x <= w_data;
                    s_axi_bresp <= 2'b00;
                end
                if (write_ok && aw_addr == 20'h0005c && !sfu_busy &&
                    w_data[31:2] == 0) begin
                    sfu_op <= w_data[1:0];
                    s_axi_bresp <= 2'b00;
                end
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            if (ar_fire) begin
                if (host_available && s_axi_araddr[1:0] == 0 &&
                    (ar_code || ar_sp)) begin
                    read_pending <= 1'b1;
                    read_sp <= ar_sp;
                    read_addr <= s_axi_araddr;
                end else begin
                    s_axi_rvalid <= 1'b1;
                    s_axi_rresp <= 2'b00;
                    case (s_axi_araddr)
                        20'h00000: s_axi_rdata <= ID;
                        20'h00004: s_axi_rdata <= {29'd0, irq_pending, done, run && !done};
                        20'h00008: s_axi_rdata <= {24'd0, halted};
                        20'h00010: s_axi_rdata <= last_pc;
                        20'h00014: s_axi_rdata <= last_data;
                        20'h00018: s_axi_rdata <= {28'd0, nwarps};
                        20'h00020: s_axi_rdata <= {31'd0, irq_pending};
                        20'h00028: s_axi_rdata <= debug_mem_counts;
                        20'h0002c: s_axi_rdata <= debug_mem_state;
                        20'h00030: s_axi_rdata <= 32'd0;
                        20'h00034: s_axi_rdata <= {29'd0, matrix_fault_pending,
                                                   matrix_done_pending, matrix_busy};
                        20'h00038: s_axi_rdata <= {19'd0, matrix_a_base};
                        20'h0003c: s_axi_rdata <= {19'd0, matrix_b_base};
                        20'h00040: s_axi_rdata <= {15'd0, matrix_c_base};
                        20'h00044: s_axi_rdata <= {8'd0, matrix_k_blocks,
                                                   3'd0, matrix_n, 3'd0, matrix_m};
                        20'h00048: s_axi_rdata <= {31'd0, matrix_fp_mode};
                        20'h00050: s_axi_rdata <= 32'd0;
                        20'h00054: s_axi_rdata <= {29'd0, sfu_fault_pending,
                                                   sfu_done_pending, sfu_busy};
                        20'h00058: s_axi_rdata <= sfu_x;
                        20'h0005c: s_axi_rdata <= {30'd0, sfu_op};
                        20'h00060: s_axi_rdata <= sfu_result;
                        20'h00064: s_axi_rdata <= debug_front_counts;
                        20'h00068: s_axi_rdata <= debug_front_state;
                        20'h0006c: s_axi_rdata <= debug_lane0_pc;
                        default: begin
                            s_axi_rdata <= 32'd0;
                            s_axi_rresp <= 2'b10;
                        end
                    endcase
                end
            end
            if (read_pending) begin
                s_axi_rdata <= read_sp ? sp_rdata : code_rdata;
                s_axi_rresp <= 2'b00;
                s_axi_rvalid <= 1'b1;
                read_pending <= 1'b0;
            end
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
        end
    end
endmodule
