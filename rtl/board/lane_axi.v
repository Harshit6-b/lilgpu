// Step 2 board smoke interface. One 100 MHz clock for GP0 and the integer lane.
// The host borrows instruction-memory port A only while the lane is stopped.
module lane_axi (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 s_axi_aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI, ASSOCIATED_RESET s_axi_aresetn" *)
    input wire s_axi_aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 s_axi_aresetn RST" *)
    input wire s_axi_aresetn,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *) input wire [17:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *) input wire s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *) output wire s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *) input wire [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *) input wire [3:0] s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *) input wire s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *) output wire s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *) output reg [1:0] s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *) output reg s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *) input wire s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *) input wire [17:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *) input wire s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *) output wire s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *) output reg [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *) output reg [1:0] s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *) output reg s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *) input wire s_axi_rready
);
    localparam [31:0] ID = 32'h4c47_5055; // LGPU
    reg run;
    wire [7:0] halted;
    wire trap;
    wire [31:0] trap_pc, trap_ins;
    wire retire_valid, retire_reg_we;
    wire [2:0] retire_warp;
    wire [3:0] retire_wa;
    wire [31:0] retire_pc, retire_wdata;
    wire [31:0] host_mem_rdata;
    wire host_available = !run || halted[0];
    wire done = run && halted[0];

    reg aw_hold, w_hold;
    reg [17:0] aw_addr;
    reg [31:0] w_data;
    reg [3:0] w_strb;
    reg mem_read_pending;
    wire write_fire = aw_hold && w_hold && !s_axi_bvalid && !mem_read_pending;
    wire aw_mem = aw_addr[17:14] == 4'b0100;
    wire ar_mem = s_axi_araddr[17:14] == 4'b0100;
    wire write_ok = aw_addr[1:0] == 2'b00 && w_strb == 4'hf;

    assign s_axi_awready = !aw_hold && !s_axi_bvalid && !mem_read_pending && !s_axi_rvalid;
    assign s_axi_wready  = !w_hold && !s_axi_bvalid && !mem_read_pending && !s_axi_rvalid;
    // Reads wait for any write address/data already offered this cycle.
    assign s_axi_arready = !aw_hold && !w_hold && !s_axi_bvalid &&
                           !mem_read_pending && !s_axi_rvalid &&
                           !s_axi_awvalid && !s_axi_wvalid;
    wire ar_fire = s_axi_arvalid && s_axi_arready;
    wire host_mem_en = host_available &&
        ((write_fire && aw_mem && write_ok) || (ar_fire && ar_mem && s_axi_araddr[1:0] == 2'b00));
    wire host_mem_we = write_fire && aw_mem && write_ok && host_available;
    wire [13:0] host_mem_addr = write_fire ? aw_addr[13:0] : s_axi_araddr[13:0];

    lane_top #(.MEM_INIT("")) u_lane (
        .clk(s_axi_aclk), .rst(!s_axi_aresetn || !run),
        .active({7'b0, run}),
        .host_mem_en(host_mem_en), .host_mem_we(host_mem_we),
        .host_mem_addr(host_mem_addr), .host_mem_wdata(w_data),
        .host_mem_rdata(host_mem_rdata),
        .halted(halted), .trap(trap), .trap_pc(trap_pc), .trap_ins(trap_ins),
        .retire_valid(retire_valid), .retire_warp(retire_warp), .retire_pc(retire_pc),
        .retire_reg_we(retire_reg_we), .retire_wa(retire_wa), .retire_wdata(retire_wdata)
    );

    reg [31:0] last_pc, last_wdata;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            run <= 1'b0;
            aw_hold <= 1'b0;
            w_hold <= 1'b0;
            s_axi_bvalid <= 1'b0;
            s_axi_bresp <= 2'b00;
            s_axi_rvalid <= 1'b0;
            s_axi_rresp <= 2'b00;
            s_axi_rdata <= 32'b0;
            mem_read_pending <= 1'b0;
            last_pc <= 32'b0;
            last_wdata <= 32'b0;
        end else begin
            if (retire_valid) begin
                last_pc <= retire_pc;
                if (retire_reg_we) last_wdata <= retire_wdata;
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
                s_axi_bresp <= 2'b10; // SLVERR until a valid register or idle RAM write
                if (write_ok && aw_mem && host_available) s_axi_bresp <= 2'b00;
                if (write_ok && aw_addr == 18'h00000) begin
                    if (w_data[1]) run <= 1'b0;
                    else if (w_data[0] && !run) run <= 1'b1;
                    s_axi_bresp <= 2'b00;
                end
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            if (ar_fire) begin
                if (ar_mem && s_axi_araddr[1:0] == 2'b00 && host_available) begin
                    mem_read_pending <= 1'b1;
                end else begin
                    s_axi_rvalid <= 1'b1;
                    s_axi_rresp <= 2'b00;
                    case (s_axi_araddr)
                        18'h00000: s_axi_rdata <= ID;
                        18'h00004: s_axi_rdata <= {29'b0, trap, done, run && !done};
                        18'h00008: s_axi_rdata <= trap_pc;
                        18'h0000c: s_axi_rdata <= trap_ins;
                        18'h00010: s_axi_rdata <= last_pc;
                        18'h00014: s_axi_rdata <= last_wdata;
                        default: begin
                            s_axi_rdata <= 32'b0;
                            s_axi_rresp <= 2'b10;
                        end
                    endcase
                end
            end
            if (mem_read_pending) begin
                s_axi_rdata <= host_mem_rdata;
                s_axi_rresp <= 2'b00;
                s_axi_rvalid <= 1'b1;
                mem_read_pending <= 1'b0;
            end
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
        end
    end
endmodule
