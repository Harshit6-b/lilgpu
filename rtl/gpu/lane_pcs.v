// Step 3 front-end PC state. One PC per lane, per warp; lowest live PC issues.
// The shared decoder will broadcast the selected instruction to active lanes.
//
// The kernel lives in the 16 KB instruction memory, so a PC is a 12-bit word
// address as specified by the Step 3 front-end plan. The 32-bit input and
// output ports carry byte addresses; only bits [13:2] are stored, and the
// emitted pc has its low two bits zero.
//
// Pipeline contract: rwarp and the PC table are sampled at stage A. At the
// next edge stage B registers the minimum, then stage C registers the active
// mask. Outputs describe the warp sampled three edges earlier. The scheduler
// must present a warp three cycles before its fetch consumes these outputs.
module lane_pcs #(
    parameter LANES = 8,
    parameter [31:0] RESET_PC = 32'd0
) (
    input  wire clk,
    input  wire rst,
    input  wire start,
    input  wire [31:0] start_pc,
    input  wire [3:0] nwarps,
    input  wire [2:0] rwarp,
    output wire [31:0] pc,
    output wire [LANES-1:0] active,
    output wire [2:0] pc_warp,
    output wire [31:0] debug_lane0_pc,
    output wire [7:0] warp_live,
    output wire [8*LANES-1:0] live_mask,
    output reg  [7:0] pc_ready,
    input  wire d_we,
    input  wire [2:0] d_warp,
    input  wire [LANES-1:0] d_mask,
    input  wire [31:0] d_pc4,
    input  wire b_we,
    input  wire [2:0] b_warp,
    input  wire [LANES-1:0] b_mask,
    input  wire [LANES*32-1:0] b_target,
    input  wire w_we,
    input  wire [2:0] w_warp,
    input  wire [LANES-1:0] w_mask,
    input  wire [LANES*32-1:0] w_pc,
    input  wire [2:0] exit_warp,
    input  wire [LANES-1:0] exit_mask,
    input  wire hold_set,
    input  wire [2:0] hold_warp,
    input  wire release_hold,
    input  wire [2:0] release_warp
);
    localparam integer AW = 12;
    localparam integer LEVELS = (LANES > 1) ? $clog2(LANES) : 1;
    localparam [AW-1:0] DEAD_PC = {AW{1'b1}};
    reg [AW-1:0] pcs [0:8*LANES-1];
    assign debug_lane0_pc = {18'd0, pcs[0], 2'b00};
    reg [LANES-1:0] done [0:7];
    // Pipeline stages address different warps in a cycle. Select one writer
    // per warp before the per-lane registers to avoid three muxes per PC.
    reg [LANES-1:0] pc_wr_mask [0:7];
    reg [LANES*32-1:0] pc_wr_data [0:7];
    integer i, j;
    integer h, m;

    always @(*) begin
        for (h = 0; h < 8; h = h + 1) begin
            pc_wr_mask[h] = {LANES{1'b0}};
            pc_wr_data[h] = {LANES*32{1'b0}};
            if (w_we && w_warp == h[2:0]) begin
                pc_wr_mask[h] = w_mask;
                pc_wr_data[h] = w_pc;
            end else if (b_we && b_warp == h[2:0]) begin
                pc_wr_mask[h] = b_mask;
                pc_wr_data[h] = b_target;
            end else if (d_we && d_warp == h[2:0]) begin
                pc_wr_mask[h] = d_mask;
                for (m = 0; m < LANES; m = m + 1)
                    pc_wr_data[h][m*32 +: 32] = d_pc4;
            end
        end
    end

    genvar q;
    generate
        for (q = 0; q < 8; q = q + 1) begin : g_live
            assign warp_live[q] = ~&done[q];
            assign live_mask[q*LANES +: LANES] = ~done[q];
        end
    endgenerate

    // Stage A: snapshot the selected warp's word addresses and liveness. Dead
    // lanes carry the largest value so the reduction can ignore them.
    reg [LANES*AW-1:0] sel_pc;
    reg [LANES-1:0] sel_live;
    reg [2:0] sel_warp;
    integer kk;
    always @(posedge clk) begin
        if (rst) begin
            sel_live <= {LANES{1'b0}};
            sel_warp <= 3'd0;
            for (kk = 0; kk < LANES; kk = kk + 1)
                sel_pc[kk*AW +: AW] <= RESET_PC[AW+1:2];
        end else if (start) begin
            sel_live <= (nwarps != 0) ? {LANES{1'b1}} : {LANES{1'b0}};
            sel_warp <= 3'd0;
            for (kk = 0; kk < LANES; kk = kk + 1)
                sel_pc[kk*AW +: AW] <= start_pc[AW+1:2];
        end else begin
            sel_live <= ~done[rwarp];
            sel_warp <= rwarp;
            for (kk = 0; kk < LANES; kk = kk + 1)
                sel_pc[kk*AW +: AW] <= done[rwarp][kk] ? DEAD_PC
                                                       : pcs[rwarp*LANES+kk];
        end
    end

    // Stage B: balanced reduction of the captured word addresses.
    wire [(LEVELS+1)*LANES*AW-1:0] lvl;
    assign lvl[0 +: LANES*AW] = sel_pc;
    genvar l, n;
    generate
        for (l = 0; l < LEVELS; l = l + 1) begin : g_tree
            localparam integer N = LANES >> (l + 1);
            for (n = 0; n < N; n = n + 1) begin : g_node
                assign lvl[((l+1)*LANES+n)*AW +: AW] =
                    (lvl[(l*LANES+2*n)*AW +: AW] <= lvl[(l*LANES+2*n+1)*AW +: AW])
                        ? lvl[(l*LANES+2*n)*AW +: AW] : lvl[(l*LANES+2*n+1)*AW +: AW];
            end
        end
    endgenerate

    wire [AW-1:0] min_word = lvl[(LEVELS*LANES)*AW +: AW];
    reg [AW-1:0] min_reg;
    reg [LANES*AW-1:0] compare_pc;
    reg [LANES-1:0] compare_live;
    reg [2:0] compare_warp;
    always @(posedge clk) begin
        if (rst) begin
            min_reg <= {AW{1'b1}};
            compare_pc <= {LANES*AW{1'b0}};
            compare_live <= {LANES{1'b0}};
            compare_warp <= 3'd0;
        end else begin
            min_reg <= min_word;
            compare_pc <= sel_pc;
            compare_live <= sel_live;
            compare_warp <= sel_warp;
        end
    end
    reg [31:0] out_pc;
    reg [LANES-1:0] out_active;
    reg [2:0] out_warp;
    assign pc_warp = out_warp;
    assign pc = out_pc;
    assign active = out_active;
    genvar a;
    generate
        for (a = 0; a < LANES; a = a + 1) begin : g_active
            wire active_next = compare_live[a] && (compare_pc[a*AW +: AW] == min_reg);
            always @(posedge clk) begin
                if (rst) out_active[a] <= 1'b0;
                else out_active[a] <= active_next;
            end
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) begin
            out_pc <= 32'd0;
            out_warp <= 3'd0;
        end else begin
            out_pc <= (|compare_live) ? {18'd0, min_reg, 2'b00} : 32'd0;
            out_warp <= compare_warp;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            pc_ready <= 8'hff;
            for (i = 0; i < 8; i = i + 1) begin
                done[i] <= {LANES{1'b1}};
                for (j = 0; j < LANES; j = j + 1)
                    pcs[i*LANES+j] <= RESET_PC[AW+1:2];
            end
        end else if (start) begin
            pc_ready <= 8'hff;
            for (i = 0; i < 8; i = i + 1) begin
                done[i] <= (i < nwarps) ? {LANES{1'b0}} : {LANES{1'b1}};
                for (j = 0; j < LANES; j = j + 1)
                    pcs[i*LANES+j] <= start_pc[AW+1:2];
            end
        end else begin
            if (release_hold) pc_ready[release_warp] <= 1'b1;
            if (hold_set) pc_ready[hold_warp] <= 1'b0;
            for (i = 0; i < 8; i = i + 1) begin
                for (j = 0; j < LANES; j = j + 1) begin
                    if (exit_warp == i[2:0] && exit_mask[j]) done[i][j] <= 1'b1;
                    if (pc_wr_mask[i][j])
                        pcs[i*LANES+j] <= pc_wr_data[i][j*32 + 2 +: AW];
                end
            end
        end
    end
endmodule
