// Shared front end plus per-lane integer registers and ALUs. Memory requests
// are queued by warp and serialized through the banked scratchpad.
module gpu_core_alu #(
    parameter LANES = 8
) (
    input wire clk,
    input wire rst,
    input wire start,
    input wire [3:0] nwarps,
    input wire code_we,
    input wire [13:0] code_addr,
    input wire [31:0] code_wdata,
    output wire [31:0] code_rdata,
    input wire host_sp_we,
    input wire [18:0] host_sp_addr,
    input wire [31:0] host_sp_wdata,
    output wire [31:0] host_sp_rdata,
    input wire matrix_rst,
    input wire matrix_start,
    input wire [12:0] matrix_a_base,
    input wire [12:0] matrix_b_base,
    input wire [16:0] matrix_c_base,
    input wire [4:0] matrix_m,
    input wire [4:0] matrix_n,
    input wire [7:0] matrix_k_blocks,
    input wire matrix_fp_mode,
    output wire matrix_busy,
    output wire matrix_done,
    output wire matrix_fault,
    input wire rf_we,
    input wire [2:0] rf_lane,
    input wire [2:0] rf_warp,
    input wire [3:0] rf_reg,
    input wire [31:0] rf_wdata,
    output wire retire_valid,
    output wire [2:0] retire_warp,
    output wire [3:0] retire_reg,
    output wire [31:0] retire_pc,
    output wire [LANES-1:0] retire_mask,
    output wire [LANES*32-1:0] retire_data,
    output wire [7:0] halted,
    output wire all_done,
    output wire [31:0] debug_mem_counts,
    output wire [31:0] debug_mem_state,
    output wire [31:0] debug_front_counts,
    output wire [31:0] debug_front_state,
    output wire [31:0] debug_lane0_pc
);
    wire fd_valid;
    wire [2:0] fd_warp;
    wire [31:0] fd_pc, fd_ins;
    wire [LANES-1:0] fd_mask;
    reg dd_valid;
    reg [2:0] dd_warp;
    reg [31:0] dd_pc, dd_ins;
    reg [LANES-1:0] dd_mask;
    always @(posedge clk) begin
        dd_valid <= !rst && fd_valid;
        dd_warp <= fd_warp;
        dd_pc <= fd_pc;
        dd_ins <= fd_ins;
        dd_mask <= fd_mask;
    end
    wire [3:0] ra_a, ra_b, ra_c;
    wire d_pc_we, d_halt;
    wire d_branch, d_mem, d_exit, d_barrier, d_writes_pc;
    wire branch_release, exit_valid, barrier_valid;
    wire [LANES-1:0] exit_mask;
    wire [2:0] exit_warp;
    wire [LANES-1:0] barrier_mask;
    wire [2:0] barrier_warp;
    wire [31:0] barrier_pc;
    wire [7:0] front_warp_live;
    wire debug_warp0_ready;
    reg [7:0] fetch_count, decode_count, pc_write_count, alu_retire_count;
    always @(posedge clk) begin
        if (rst || start) begin
            fetch_count <= 8'd0;
            decode_count <= 8'd0;
            pc_write_count <= 8'd0;
            alu_retire_count <= 8'd0;
        end else begin
            if (fd_valid) fetch_count <= fetch_count + 8'd1;
            if (dd_valid) decode_count <= decode_count + 8'd1;
            if (d_pc_we && dd_valid) pc_write_count <= pc_write_count + 8'd1;
            if (alu_retire_valid) alu_retire_count <= alu_retire_count + 8'd1;
        end
    end
    assign debug_front_counts = {alu_retire_count, pc_write_count,
                                 decode_count, fetch_count};
    assign debug_front_state = {25'd0, debug_warp0_ready, fd_valid,
                                dd_valid, d_pc_we, d_mem, d_halt, all_done};
    reg [7:0] halted_q;
    reg mem_done_fp;
    reg [4:0] mem_done_fp_reg;
    wire [8*LANES-1:0] front_live_masks;
    wire [7:0] runnable_warps;
    genvar wi;
    generate for (wi = 0; wi < 8; wi = wi + 1) begin : g_done
        assign runnable_warps[wi] = wi < nwarps && front_warp_live[wi] && !halted_q[wi];
    end endgenerate
    assign all_done = !(|runnable_warps);
    wire [LANES-1:0] branch_mask;
    wire [LANES*32-1:0] branch_target;
    wire [LANES-1:0] branch_link_mask;
    wire [LANES*32-1:0] branch_link_data;
    wire [LANES-1:0] cp0_write_mask;
    wire [LANES*32-1:0] cp0_data;
    wire [LANES*32-1:0] alu_result;
    wire alu_retire_valid;
    wire mem_valid, mem_load, mem_signed;
    wire [1:0] mem_size;
    wire [2:0] mem_warp;
    wire [3:0] mem_reg;
    wire [31:0] mem_pc;
    wire [LANES-1:0] mem_mask;
    wire [LANES*32-1:0] mem_addr, mem_wdata;
    wire [2:0] retire_warp_alu;
    wire [3:0] retire_reg_alu;
    wire mem_commit;
    wire w_pc_we;
    wire [2:0] w_pc_warp;
    wire [LANES-1:0] w_pc_mask;
    wire [LANES*32-1:0] w_pc_data;
    reg mem_done_pending, mem_done_load;
    reg [2:0] mem_done_warp;
    reg [3:0] mem_done_reg;
    reg [31:0] mem_done_pc;
    reg [LANES-1:0] mem_served_q, mem_fault_q;
    reg [LANES*32-1:0] mem_result_q;
    reg [7:0] release_pending;
    reg [2:0] release_warp;
    reg release_valid;
    integer release_index;
    always @(*) begin
        release_warp = 3'd0;
        release_valid = 1'b0;
        for (release_index = 7; release_index >= 0; release_index = release_index - 1)
            if (release_pending[release_index]) begin
                release_warp = release_index[2:0];
                release_valid = 1'b1;
            end
    end
    reg [7:0] barrier_wait;
    reg [31:0] barrier_ref_pc;
    wire barrier_skip = barrier_valid && !(|barrier_mask);
    wire barrier_fault = barrier_valid && (|barrier_mask) &&
        (barrier_mask != front_live_masks[barrier_warp*LANES +: LANES] ||
         ((|barrier_wait) && barrier_pc != barrier_ref_pc));
    wire barrier_good = barrier_valid && !barrier_skip && !barrier_fault;
    wire barrier_complete = (|barrier_wait) &&
                            ((barrier_wait & runnable_warps) == runnable_warps);
    wire [7:0] release_add =
        (branch_release ? (8'b1 << retire_warp_alu) : 8'd0) |
        (exit_valid ? (8'b1 << exit_warp) : 8'd0) |
        (mem_commit ? (8'b1 << mem_done_warp) : 8'd0) |
        ((alu_retire_valid && retire_reg_alu == 4'd15) ?
            (8'b1 << retire_warp_alu) : 8'd0) |
        (barrier_skip ? (8'b1 << barrier_warp) : 8'd0) |
        (barrier_complete ? barrier_wait : 8'd0);
    always @(posedge clk) begin
        if (rst || start) begin
            release_pending <= 8'd0;
            barrier_wait <= 8'd0;
        end else begin
            release_pending <= (release_pending &
                ~(release_valid ? (8'b1 << release_warp) : 8'd0)) | release_add;
            if (barrier_fault || barrier_complete) barrier_wait <= 8'd0;
            else if (barrier_good) barrier_wait[barrier_warp] <= 1'b1;
            if (barrier_good && !(|barrier_wait)) barrier_ref_pc <= barrier_pc;
        end
    end
    wire [31:0] d_pc4;
    assign halted = halted_q;
    always @(posedge clk) begin
        if (rst || start) halted_q <= 8'b0;
        else halted_q <= halted_q |
            ((d_halt && dd_valid) ? (8'b1 << dd_warp) : 8'd0) |
            ((mem_commit && |mem_fault_q) ? (8'b1 << mem_done_warp) : 8'd0) |
            (barrier_fault ? (barrier_wait | (8'b1 << barrier_warp)) : 8'd0);
    end
    gpu_front #(.LANES(LANES)) u_front (
        .clk(clk), .rst(rst), .start(start), .start_pc(32'd0),
        .nwarps(nwarps), .warp_enabled(8'hff & ~halted_q),
        .host_we(code_we), .host_addr(code_addr), .host_wdata(code_wdata),
        .literal_addr(code_addr), .literal_data(code_rdata),
        .d_we(d_pc_we && dd_valid && !d_halt), .d_warp(dd_warp),
        .d_mask(dd_mask), .d_pc4(d_pc4),
        .b_we(|branch_mask), .b_warp(retire_warp_alu), .b_mask(branch_mask),
        .b_target(branch_target),
        .w_we(w_pc_we), .w_warp(w_pc_warp), .w_mask(w_pc_mask),
        .w_pc(w_pc_data),
        .exit_warp(exit_warp), .exit_mask(exit_mask),
        .hold_set(d_branch || d_mem || d_exit || d_barrier || d_writes_pc),
        .hold_warp(dd_warp),
        .release_hold(release_valid), .release_warp(release_warp),
        .fd_valid(fd_valid), .fd_warp(fd_warp), .fd_pc(fd_pc),
        .fd_mask(fd_mask), .fd_ins(fd_ins), .warp_live_out(front_warp_live),
        .live_mask_out(front_live_masks), .debug_lane0_pc(debug_lane0_pc),
        .debug_warp0_ready(debug_warp0_ready)
    );
    wire [LANES*32-1:0] rn, rm, rd_old;
    wire [LANES*32-1:0] fp_sn_data, fp_sm_data, fp_sd_data;
    wire [LANES*32-1:0] fp_result;
    wire [LANES-1:0] fp_write_mask;
    wire fp_retire_valid;
    wire [4:0] fp_wa, mem_fp_reg;
    wire [2:0] fp_warp;
    wire mem_fp;
    wire [LANES*8-1:0] rs;
    wire [LANES*4-1:0] nzcv, new_nzcv;
    wire [LANES-1:0] we_mask, fwe_mask, active_out;
    wire [31:0] pc_out;
    gpu_execute_group #(.LANES(LANES)) u_exec (
        .clk(clk), .rst(rst), .valid(dd_valid), .ins(dd_ins),
        .pc(dd_pc), .warp(dd_warp), .nwarps(nwarps), .active(dd_mask),
        .rn(rn), .rm(rm), .rs(rs), .rd_old(rd_old),
        .fp_sn(fp_sn_data), .fp_sm(fp_sm_data), .fp_sd(fp_sd_data),
        .nzcv(nzcv),
        .result(alu_result), .new_nzcv(new_nzcv),
        .write_rd(we_mask), .write_flags(fwe_mask),
        .ra_a(ra_a), .ra_b(ra_b), .ra_c(ra_c),
        .d_pc_we(d_pc_we), .d_pc4(d_pc4), .d_branch(d_branch),
        .d_mem(d_mem), .d_exit(d_exit), .d_barrier(d_barrier),
        .d_writes_pc(d_writes_pc),
        .branch_mask(branch_mask), .branch_target(branch_target),
        .branch_link_mask(branch_link_mask), .branch_link_data(branch_link_data),
        .cp0_write_mask(cp0_write_mask), .cp0_data(cp0_data),
        .branch_release(branch_release), .exit_valid(exit_valid),
        .exit_mask(exit_mask), .exit_warp(exit_warp),
        .barrier_valid(barrier_valid), .barrier_mask(barrier_mask),
        .barrier_warp(barrier_warp), .barrier_pc(barrier_pc),
        .mem_valid(mem_valid), .mem_load(mem_load),
        .mem_size(mem_size), .mem_signed(mem_signed),
        .mem_warp(mem_warp), .mem_reg(mem_reg), .mem_pc(mem_pc),
        .mem_mask(mem_mask), .mem_addr(mem_addr), .mem_wdata(mem_wdata),
        .mem_fp(mem_fp), .mem_fp_reg(mem_fp_reg),
        .fp_retire_valid(fp_retire_valid), .fp_write_mask(fp_write_mask),
        .fp_result(fp_result), .fp_wa(fp_wa), .fp_warp(fp_warp),
        .wa_out(retire_reg_alu), .warp_out(retire_warp_alu), .pc_out(pc_out),
        .active_out(active_out), .valid_out(alu_retire_valid), .halt(d_halt)
    );
    assign retire_valid = alu_retire_valid || (|branch_link_mask) ||
                          (|cp0_write_mask) ||
                          (mem_commit && mem_done_load && !mem_done_fp);
    assign retire_pc = mem_commit && mem_done_load ? mem_done_pc : pc_out;
    assign retire_warp = mem_commit && mem_done_load ? mem_done_warp : retire_warp_alu;
    assign retire_reg = mem_commit && mem_done_load ? mem_done_reg : retire_reg_alu;
    wire mem_pc_we = mem_commit && mem_done_load && !mem_done_fp &&
                     mem_done_reg == 4'd15 && (|mem_served_q);
    wire alu_pc_we = alu_retire_valid && retire_reg_alu == 4'd15 &&
                     (|we_mask);
    assign w_pc_we = mem_pc_we || alu_pc_we;
    assign w_pc_warp = mem_pc_we ? mem_done_warp : retire_warp_alu;
    assign w_pc_mask = mem_pc_we ? mem_served_q : we_mask;
    assign w_pc_data = mem_pc_we ? mem_result_q : alu_result;

    // The front end holds each issuing warp at decode. One queued request per
    // warp can therefore wait while another warp uses the scratchpad.
    reg [7:0] slot_valid;
    reg [LANES-1:0] slot_mask [0:7];
    reg [LANES*32-1:0] slot_addr [0:7], slot_data [0:7];
    reg [1:0] slot_size [0:7];
    reg slot_signed [0:7], slot_load [0:7];
    reg [3:0] slot_reg [0:7];
    reg slot_fp [0:7];
    reg [4:0] slot_fp_reg [0:7];
    reg [31:0] slot_pc [0:7];
    reg [2:0] selected_warp;
    reg selected_valid;
    integer k;
    always @(*) begin
        selected_warp = 3'd0;
        selected_valid = 1'b0;
        for (k = 7; k >= 0; k = k - 1)
            if (slot_valid[k]) begin
                selected_warp = k[2:0];
                selected_valid = 1'b1;
            end
    end
    wire unit_busy, unit_done;
    wire [15:0] unit_served, unit_fault;
    wire [511:0] unit_rdata;
    wire [511:0] host_b_rdata;
    wire [63:0] host_b_we;
    wire [12:0] matrix_b_row;
    wire [63:0] matrix_b_we;
    wire [511:0] matrix_b_wdata;
    genvar bank;
    generate for (bank = 0; bank < 16; bank = bank + 1) begin : g_host_bank
        assign host_b_we[bank*4 +: 4] =
            host_sp_we && host_sp_addr[5:2] == bank[3:0] ? 4'hf : 4'd0;
    end endgenerate
    assign host_sp_rdata = host_b_rdata[host_sp_addr[5:2]*32 +: 32];
    matrix_tile u_matrix (
        .clk(clk), .rst(matrix_rst), .start(matrix_start),
        .a_base(matrix_a_base), .b_base(matrix_b_base),
        .c_base(matrix_c_base), .m_count(matrix_m),
        .n_count(matrix_n), .k_blocks(matrix_k_blocks),
        .fp_mode(matrix_fp_mode),
        .busy(matrix_busy), .done(matrix_done), .fault(matrix_fault),
        .b_row(matrix_b_row), .b_we(matrix_b_we),
        .b_wdata(matrix_b_wdata), .b_rdata(host_b_rdata)
    );
    wire unit_start = selected_valid && !unit_busy && !unit_done &&
                      !mem_done_pending && !rst && !start;
    reg [7:0] mem_issued_count, mem_started_count;
    reg [7:0] mem_finished_count, mem_committed_count;
    always @(posedge clk) begin
        if (rst || start) begin
            mem_issued_count <= 8'd0;
            mem_started_count <= 8'd0;
            mem_finished_count <= 8'd0;
            mem_committed_count <= 8'd0;
        end else begin
            if (mem_valid) mem_issued_count <= mem_issued_count + 8'd1;
            if (unit_start) mem_started_count <= mem_started_count + 8'd1;
            if (unit_done) mem_finished_count <= mem_finished_count + 8'd1;
            if (mem_commit) mem_committed_count <= mem_committed_count + 8'd1;
        end
    end
    assign debug_mem_counts = {mem_committed_count, mem_finished_count,
                               mem_started_count, mem_issued_count};
    assign debug_mem_state = {16'd0, slot_valid, release_pending[0],
                              mem_done_pending, unit_done, unit_busy,
                              selected_valid, unit_start, mem_valid, d_mem};
    reg [2:0] active_mem_warp;
    reg [3:0] active_mem_reg;
    reg active_mem_fp;
    reg [4:0] active_mem_fp_reg;
    reg [31:0] active_mem_pc;
    reg active_mem_load;
    always @(posedge clk) begin
        if (rst || start) begin
            slot_valid <= 8'd0;
            mem_done_pending <= 1'b0;
        end else begin
            if (mem_valid) begin
                slot_valid[mem_warp] <= 1'b1;
                slot_mask[mem_warp] <= mem_mask;
                slot_addr[mem_warp] <= mem_addr;
                slot_data[mem_warp] <= mem_wdata;
                slot_size[mem_warp] <= mem_size;
                slot_signed[mem_warp] <= mem_signed;
                slot_load[mem_warp] <= mem_load;
                slot_reg[mem_warp] <= mem_reg;
                slot_fp[mem_warp] <= mem_fp;
                slot_fp_reg[mem_warp] <= mem_fp_reg;
                slot_pc[mem_warp] <= mem_pc;
            end
            if (unit_start) begin
                slot_valid[selected_warp] <= 1'b0;
                active_mem_warp <= selected_warp;
                active_mem_reg <= slot_reg[selected_warp];
                active_mem_fp <= slot_fp[selected_warp];
                active_mem_fp_reg <= slot_fp_reg[selected_warp];
                active_mem_pc <= slot_pc[selected_warp];
                active_mem_load <= slot_load[selected_warp];
            end
            if (unit_done) begin
                mem_done_pending <= 1'b1;
                mem_done_warp <= active_mem_warp;
                mem_done_reg <= active_mem_reg;
                mem_done_fp <= active_mem_fp;
                mem_done_fp_reg <= active_mem_fp_reg;
                mem_done_pc <= active_mem_pc;
                mem_done_load <= active_mem_load;
                mem_served_q <= unit_served[LANES-1:0];
                mem_fault_q <= unit_fault[LANES-1:0];
                mem_result_q <= unit_rdata[LANES*32-1:0];
            end
            if (mem_commit) mem_done_pending <= 1'b0;
        end
    end
    assign mem_commit = mem_done_pending && !alu_retire_valid &&
                        !fp_retire_valid &&
                        !(|branch_link_mask) && !(|cp0_write_mask) &&
                        !rf_we;
    gpu_mem_replay u_mem (
        .clk(clk), .rst(rst || start), .start(unit_start),
        .lane_mask({{(16-LANES){1'b0}}, slot_mask[selected_warp]}),
        .addr({{(16-LANES)*32{1'b0}}, slot_addr[selected_warp]}),
        .size({{(16-LANES)*2{1'b0}}, {LANES{slot_size[selected_warp]}}}),
        .signed_load({{(16-LANES){1'b0}}, {LANES{slot_signed[selected_warp]}}}),
        .store({{(16-LANES){1'b0}}, {LANES{!slot_load[selected_warp]}}}),
        .wdata({{(16-LANES)*32{1'b0}}, slot_data[selected_warp]}),
        .busy(unit_busy), .done(unit_done), .served_mask(unit_served),
        .fault_mask(unit_fault), .rdata(unit_rdata),
        .b_row(matrix_busy ? matrix_b_row : host_sp_addr[18:6]),
        .b_we(matrix_busy ? matrix_b_we : host_b_we),
        .b_wdata(matrix_busy ? matrix_b_wdata : {16{host_sp_wdata}}),
        .b_rdata(host_b_rdata)
    );
    genvar lane;
    generate for (lane = 0; lane < LANES; lane = lane + 1) begin : g_lane
        wire [31:0] rd_a, rd_b, rd_c;
        wire [31:0] fp_a, fp_b, fp_c;
        wire host_write = rf_we && rf_lane == lane[2:0];
        regfile u_rf (
            .clk(clk), .rwarp(dd_warp), .ra_a(ra_a), .ra_b(ra_b),
            .ra_c(ra_c), .rd_a(rd_a), .rd_b(rd_b), .rd_c(rd_c),
            .nzcv(nzcv[lane*4 +: 4]),
            .we(host_write || ((retire_reg_alu != 4'd15) && we_mask[lane]) ||
                branch_link_mask[lane] ||
                cp0_write_mask[lane] ||
                (mem_commit && mem_done_load && !mem_done_fp &&
                 mem_done_reg != 4'd15 && mem_served_q[lane])),
            .wwarp(host_write ? rf_warp : retire_warp),
            .wa(host_write ? rf_reg : retire_reg),
            .wd(host_write ? rf_wdata : retire_data[lane*32 +: 32]),
            .fwe(fwe_mask[lane]), .fwarp(retire_warp_alu),
            .fnzcv(new_nzcv[lane*4 +: 4])
        );
        assign rn[lane*32 +: 32] = rd_a;
        assign rm[lane*32 +: 32] = rd_b;
        assign rd_old[lane*32 +: 32] = rd_c;
        assign rs[lane*8 +: 8] = rd_c[7:0];
        fp_regfile u_fp_rf (
            .clk(clk), .rwarp(dd_warp),
            .ra_a({dd_ins[19:16], dd_ins[7]}),
            .ra_b({dd_ins[3:0], dd_ins[5]}),
            .ra_c({dd_ins[15:12], dd_ins[22]}),
            .rd_a(fp_a), .rd_b(fp_b), .rd_c(fp_c),
            .we(fp_write_mask[lane] ||
                (mem_commit && mem_done_load && mem_done_fp && mem_served_q[lane])),
            .wwarp(mem_commit && mem_done_load && mem_done_fp ? mem_done_warp : fp_warp),
            .wa(mem_commit && mem_done_load && mem_done_fp ? mem_done_fp_reg : fp_wa),
            .wd(mem_commit && mem_done_load && mem_done_fp ?
                mem_result_q[lane*32 +: 32] : fp_result[lane*32 +: 32])
        );
        assign fp_sn_data[lane*32 +: 32] = fp_a;
        assign fp_sm_data[lane*32 +: 32] = fp_b;
        assign fp_sd_data[lane*32 +: 32] = fp_c;
        assign retire_data[lane*32 +: 32] = mem_commit && mem_done_load ?
            mem_result_q[lane*32 +: 32] : cp0_write_mask[lane] ?
            cp0_data[lane*32 +: 32] : branch_link_mask[lane] ?
            branch_link_data[lane*32 +: 32] : alu_result[lane*32 +: 32];
        assign retire_mask[lane] = mem_commit && mem_done_load && !mem_done_fp ?
            mem_served_q[lane] :
            we_mask[lane] || branch_link_mask[lane] || cp0_write_mask[lane];
    end endgenerate
endmodule
