// Shared decode with independent integer execute data for each lane.
module gpu_execute_group #(
    parameter LANES = 8
) (
    input wire clk,
    input wire rst,
    input wire valid,
    input wire [31:0] ins,
    input wire [31:0] pc,
    input wire [2:0] warp,
    input wire [3:0] nwarps,
    input wire [LANES-1:0] active,
    input wire [LANES*32-1:0] rn,
    input wire [LANES*32-1:0] rm,
    input wire [LANES*8-1:0] rs,
    input wire [LANES*32-1:0] rd_old,
    input wire [LANES*32-1:0] fp_sn,
    input wire [LANES*32-1:0] fp_sm,
    input wire [LANES*32-1:0] fp_sd,
    input wire [LANES*4-1:0] nzcv,
    output wire [LANES*32-1:0] result,
    output wire [LANES*4-1:0] new_nzcv,
    output wire [LANES-1:0] write_rd,
    output wire [LANES-1:0] write_flags,
    output wire [3:0] ra_a,
    output wire [3:0] ra_b,
    output wire [3:0] ra_c,
    output wire d_pc_we,
    output wire [31:0] d_pc4,
    output wire d_branch,
    output wire d_mem,
    output wire d_exit,
    output wire d_barrier,
    output wire d_writes_pc,
    output wire [LANES-1:0] branch_mask,
    output wire [LANES*32-1:0] branch_target,
    output wire [LANES-1:0] branch_link_mask,
    output wire [LANES*32-1:0] branch_link_data,
    output wire [LANES-1:0] cp0_write_mask,
    output wire [LANES*32-1:0] cp0_data,
    output wire branch_release,
    output wire exit_valid,
    output wire [LANES-1:0] exit_mask,
    output wire [2:0] exit_warp,
    output wire barrier_valid,
    output wire [LANES-1:0] barrier_mask,
    output wire [2:0] barrier_warp,
    output wire [31:0] barrier_pc,
    output wire mem_valid,
    output wire mem_load,
    output wire [1:0] mem_size,
    output wire mem_signed,
    output wire [2:0] mem_warp,
    output wire [3:0] mem_reg,
    output wire [31:0] mem_pc,
    output wire [LANES-1:0] mem_mask,
    output wire [LANES*32-1:0] mem_addr,
    output wire [LANES*32-1:0] mem_wdata,
    output wire mem_fp,
    output wire [4:0] mem_fp_reg,
    output wire fp_retire_valid,
    output wire [LANES-1:0] fp_write_mask,
    output wire [LANES*32-1:0] fp_result,
    output wire [4:0] fp_wa,
    output wire [2:0] fp_warp,
    output wire [3:0] wa_out,
    output wire [2:0] warp_out,
    output wire [31:0] pc_out,
    output wire [LANES-1:0] active_out,
    output wire valid_out,
    output wire halt
);
    wire d_valid;
    wire [2:0] kind, op_type;
    wire [3:0] cond, opcode, wa, rot4;
    wire set_flags, is_imm, by_reg, is_imm12;
    wire [7:0] imm8;
    wire [11:0] imm12;
    wire [4:0] imm5, lsb, widthm1;
    wire [1:0] shift_type;
    wire [15:0] imm16;
    wire cp0_mrc = ins[27:24] == 4'he && ins[11:8] == 4'd0 &&
                   ins[4] && ins[20] && ins[23:21] == 3'd0 &&
                   ins[7:5] == 3'd0 && ins[19:16] <= 4'd7 &&
                   (ins[19:16] >= 4'd4 || ins[3:0] == 4'd0);
    wire cp0_reduce = cp0_mrc && ins[19:16] >= 4'd4;
    // MCR p0, #0, r0, c1, c0, #0 is the per-lane EXIT instruction.
    wire cp0_exit = ins[27:0] == 28'hE010010;
    wire cp0_barrier = ins[27:0] == 28'hE020010;
    wire decoder_pc_we;
    wire decoder_hold_pc;
    wire is_b, is_bl, is_bx;
    wire [23:0] imm24;
    wire [1:0] d_mem_size;
    wire d_mem_signed;
    wire vfp_accept, vfp_decode_accept, vfp_base_wb;
    wire vfp_fma, vfp_load, vfp_store;
    wire [3:0] vfp_rn;
    wire [4:0] vfp_sd_reg;
    wire [31:0] vfp_offset;
    wire [3:0] dec_ra_a, dec_ra_b, dec_ra_c;
    assign vfp_accept = vfp_decode_accept && !vfp_base_wb;
    vfp_decode u_vfp (
        .ins(ins), .accept(vfp_decode_accept), .is_fma(vfp_fma),
        .is_load(vfp_load), .is_store(vfp_store),
        .rn(vfp_rn), .sd(vfp_sd_reg), .sn(), .sm(),
        .mem_offset(vfp_offset), .base_writeback(vfp_base_wb)
    );
    assign ra_a = vfp_accept ? vfp_rn : cp0_reduce ? ins[3:0] : dec_ra_a;
    assign ra_b = dec_ra_b;
    assign ra_c = dec_ra_c;
    wire [2:0] d_mul_op;
    wire d_mul_hi;
    reg r_valid;
    reg [LANES-1:0] r_active;
    reg [3:0] r_wa;
    reg [2:0] r_warp, r_op_type;
    reg [31:0] r_pc;
    reg [3:0] r_cond, r_opcode, r_rot4;
    reg r_set_flags, r_is_imm, r_by_reg, r_is_imm12;
    reg [7:0] r_imm8;
    reg [11:0] r_imm12;
    reg [4:0] r_imm5, r_lsb, r_widthm1;
    reg [1:0] r_shift_type;
    reg [15:0] r_imm16;
    reg [LANES*32-1:0] r_rn, r_rm, r_rd_old;
    reg [LANES*8-1:0] r_rs;
    reg [LANES*4-1:0] r_nzcv;
    reg r_branch_valid, r_is_b, r_is_bl, r_is_bx;
    reg [23:0] r_imm24;
    reg [3:0] r_ra_a, r_ra_b, r_ra_c;
    reg [31:0] r_pc8;
    reg r_cp0_valid;
    reg r_exit_valid;
    reg r_barrier_valid;
    reg [3:0] r_cp0_sel;
    reg r_mem_valid, r_mem_load, r_mem_signed;
    reg r_mem_fp, r_fp_valid;
    reg [4:0] r_fp_dest;
    reg [31:0] r_fp_offset;
    reg [LANES*32-1:0] r_fp_sn, r_fp_sm, r_fp_sd;
    reg [1:0] r_mem_size;
    reg r_mul_valid, r_mul_hi;
    reg [2:0] r_mul_op;
    decoder u_decode (
        .clk(clk), .rst(rst),
        .valid(valid && !cp0_mrc && !cp0_exit && !cp0_barrier && !vfp_accept),
        .ins(ins), .pc(pc), .warp(warp),
        .out_valid(d_valid), .halt(halt), .kind(kind), .cond(cond),
        .ra_a(dec_ra_a), .ra_b(dec_ra_b), .ra_c(dec_ra_c),
        .wa(wa), .we(), .writes_pc(),
        .op_type(op_type), .opcode(opcode), .set_flags(set_flags),
        .is_imm(is_imm), .imm8(imm8), .rot4(rot4),
        .by_reg(by_reg), .imm5(imm5), .shift_type(shift_type),
        .is_imm12(is_imm12), .imm12(imm12),
        .imm16(imm16), .lsb(lsb), .widthm1(widthm1),
        .mem_size(d_mem_size), .mem_signed(d_mem_signed),
        .mul_op(d_mul_op), .mul_hi(d_mul_hi),
        .is_b(is_b), .is_bl(is_bl), .is_bx(is_bx), .imm24(imm24),
        .last_uop(), .d_we(decoder_pc_we), .d_pc4(d_pc4),
        .hold_set(decoder_hold_pc)
    );
    assign d_pc_we = decoder_pc_we ||
                     (valid && (cp0_mrc || cp0_exit || cp0_barrier || vfp_accept));
    assign d_branch = valid && d_valid && kind == 3'd4;
    assign d_mem = valid && ((d_valid && (kind == 3'd2 || kind == 3'd3)) ||
                                  (vfp_accept && (vfp_load || vfp_store)));
    assign d_exit = valid && cp0_exit;
    assign d_barrier = valid && cp0_barrier;
    assign d_writes_pc = decoder_hold_pc;
    always @(posedge clk) begin
        r_valid <= !rst && d_valid && kind == 3'd0;
        r_mul_valid <= !rst && d_valid && kind == 3'd1;
        r_fp_valid <= !rst && valid && vfp_fma;
        r_mem_fp <= vfp_accept;
        r_fp_dest <= vfp_sd_reg;
        r_fp_offset <= vfp_offset;
        r_fp_sn <= fp_sn;
        r_fp_sm <= fp_sm;
        r_fp_sd <= fp_sd;
        r_mul_op <= d_mul_op;
        r_mul_hi <= d_mul_hi;
        r_active <= active;
        r_wa <= cp0_mrc ? ins[15:12] : wa;
        r_warp <= warp;
        r_pc <= pc;
        r_cond <= cond;
        r_op_type <= op_type;
        r_opcode <= opcode;
        r_set_flags <= set_flags;
        r_is_imm <= is_imm;
        r_imm8 <= imm8;
        r_rot4 <= rot4;
        r_by_reg <= by_reg;
        r_imm5 <= imm5;
        r_shift_type <= shift_type;
        r_is_imm12 <= is_imm12;
        r_imm12 <= imm12;
        r_imm16 <= imm16;
        r_lsb <= lsb;
        r_widthm1 <= widthm1;
        r_rn <= rn;
        r_rm <= rm;
        r_rs <= rs;
        r_rd_old <= rd_old;
        r_nzcv <= nzcv;
        r_ra_a <= ra_a;
        r_ra_b <= ra_b;
        r_ra_c <= ra_c;
        r_pc8 <= pc + 32'd8;
        r_branch_valid <= !rst && d_branch;
        r_is_b <= is_b;
        r_is_bl <= is_bl;
        r_is_bx <= is_bx;
        r_imm24 <= imm24;
        r_cp0_valid <= !rst && valid && cp0_mrc;
        r_exit_valid <= !rst && valid && cp0_exit;
        r_barrier_valid <= !rst && valid && cp0_barrier;
        r_cp0_sel <= ins[19:16];
        r_mem_valid <= !rst && d_mem;
        r_mem_load <= vfp_accept ? vfp_load : kind == 3'd2;
        r_mem_size <= vfp_accept ? 2'd2 : d_mem_size;
        r_mem_signed <= !vfp_accept && d_mem_signed;
    end
    reg [3:0] valid_pipe;
    reg [3:0] mul_pipe, mul_hi_pipe;
    reg [3:0] fp_pipe, mem_fp_pipe;
    reg [4:0] fp_dest_pipe [0:3];
    reg [LANES*32-1:0] fp_base_pipe [0:3];
    reg [31:0] fp_offset_pipe [0:3];
    reg [3:0] branch_pipe;
    reg [3:0] cp0_pipe;
    reg [3:0] exit_pipe;
    reg [3:0] barrier_pipe;
    reg [3:0] mem_pipe, mem_load_pipe, mem_signed_pipe;
    reg [1:0] mem_size_pipe [0:3];
    reg [LANES*32-1:0] store_pipe [0:3];
    reg [3:0] cp0_sel_pipe [0:3];
    wire [LANES-1:0] reduce_mask;
    // Use the existing four execute stages for a balanced reduction tree.
    // A serial eight-lane chain cannot meet the board clock.
    reg [31:0] reduce_sum0 [0:LANES-1];
    reg [31:0] reduce_min0 [0:LANES-1];
    reg [31:0] reduce_max0 [0:LANES-1];
    reg [31:0] reduce_sum1 [0:LANES/2-1];
    reg [31:0] reduce_min1 [0:LANES/2-1];
    reg [31:0] reduce_max1 [0:LANES/2-1];
    reg [31:0] reduce_sum2 [0:LANES/4-1];
    reg [31:0] reduce_min2 [0:LANES/4-1];
    reg [31:0] reduce_max2 [0:LANES/4-1];
    reg [LANES-1:0] reduce_ballot0, reduce_ballot1, reduce_ballot2;
    reg [31:0] reduce_result_q;
    genvar red_lane;
    generate for (red_lane = 0; red_lane < LANES; red_lane = red_lane + 1) begin : g_reduce_leaf
        always @(posedge clk) begin
            reduce_sum0[red_lane] <= reduce_mask[red_lane] ?
                r_rn[red_lane*32 +: 32] : 32'd0;
            reduce_min0[red_lane] <= reduce_mask[red_lane] ?
                r_rn[red_lane*32 +: 32] : 32'h7fff_ffff;
            reduce_max0[red_lane] <= reduce_mask[red_lane] ?
                r_rn[red_lane*32 +: 32] : 32'h8000_0000;
        end
    end
    for (red_lane = 0; red_lane < LANES/2; red_lane = red_lane + 1) begin : g_reduce_pair
        always @(posedge clk) begin
            reduce_sum1[red_lane] <= reduce_sum0[red_lane*2] + reduce_sum0[red_lane*2+1];
            reduce_min1[red_lane] <= $signed(reduce_min0[red_lane*2]) <
                $signed(reduce_min0[red_lane*2+1]) ? reduce_min0[red_lane*2] : reduce_min0[red_lane*2+1];
            reduce_max1[red_lane] <= $signed(reduce_max0[red_lane*2]) >
                $signed(reduce_max0[red_lane*2+1]) ? reduce_max0[red_lane*2] : reduce_max0[red_lane*2+1];
        end
    end
    for (red_lane = 0; red_lane < LANES/4; red_lane = red_lane + 1) begin : g_reduce_quad
        always @(posedge clk) begin
            reduce_sum2[red_lane] <= reduce_sum1[red_lane*2] + reduce_sum1[red_lane*2+1];
            reduce_min2[red_lane] <= $signed(reduce_min1[red_lane*2]) <
                $signed(reduce_min1[red_lane*2+1]) ? reduce_min1[red_lane*2] : reduce_min1[red_lane*2+1];
            reduce_max2[red_lane] <= $signed(reduce_max1[red_lane*2]) >
                $signed(reduce_max1[red_lane*2+1]) ? reduce_max1[red_lane*2] : reduce_max1[red_lane*2+1];
        end
    end endgenerate
    always @(posedge clk) begin
        reduce_ballot0 <= reduce_mask;
        reduce_ballot1 <= reduce_ballot0;
        reduce_ballot2 <= reduce_ballot1;
        case (cp0_sel_pipe[2])
            4'd4: reduce_result_q <= reduce_sum2[0] + reduce_sum2[1];
            4'd5: reduce_result_q <= $signed(reduce_min2[0]) < $signed(reduce_min2[1]) ?
                reduce_min2[0] : reduce_min2[1];
            4'd6: reduce_result_q <= $signed(reduce_max2[0]) > $signed(reduce_max2[1]) ?
                reduce_max2[0] : reduce_max2[1];
            4'd7: reduce_result_q <= {{(32-LANES){1'b0}}, reduce_ballot2};
            default: reduce_result_q <= 32'd0;
        endcase
    end
    reg [LANES-1:0] active_pipe [0:3];
    reg [3:0] wa_pipe [0:3];
    reg [2:0] warp_pipe [0:3];
    reg [31:0] pc_pipe [0:3];
    integer i;
    always @(posedge clk) begin
        valid_pipe[0] <= !rst && r_valid;
        mul_pipe[0] <= !rst && r_mul_valid;
        mul_hi_pipe[0] <= r_mul_hi;
        fp_pipe[0] <= !rst && r_fp_valid;
        mem_fp_pipe[0] <= r_mem_fp;
        fp_dest_pipe[0] <= r_fp_dest;
        fp_base_pipe[0] <= r_rn;
        fp_offset_pipe[0] <= r_fp_offset;
        branch_pipe[0] <= !rst && r_branch_valid;
        cp0_pipe[0] <= !rst && r_cp0_valid;
        exit_pipe[0] <= !rst && r_exit_valid;
        barrier_pipe[0] <= !rst && r_barrier_valid;
        mem_pipe[0] <= !rst && r_mem_valid;
        mem_load_pipe[0] <= r_mem_load;
        mem_signed_pipe[0] <= r_mem_signed;
        mem_size_pipe[0] <= r_mem_size;
        store_pipe[0] <= r_mem_fp ? r_fp_sd : r_rd_old;
        cp0_sel_pipe[0] <= r_cp0_sel;
        active_pipe[0] <= r_active;
        wa_pipe[0] <= r_wa;
        warp_pipe[0] <= r_warp;
        pc_pipe[0] <= r_pc;
        for (i = 1; i < 4; i = i + 1) begin
            valid_pipe[i] <= valid_pipe[i-1];
            mul_pipe[i] <= mul_pipe[i-1];
            mul_hi_pipe[i] <= mul_hi_pipe[i-1];
            fp_pipe[i] <= fp_pipe[i-1];
            mem_fp_pipe[i] <= mem_fp_pipe[i-1];
            fp_dest_pipe[i] <= fp_dest_pipe[i-1];
            fp_base_pipe[i] <= fp_base_pipe[i-1];
            fp_offset_pipe[i] <= fp_offset_pipe[i-1];
            branch_pipe[i] <= branch_pipe[i-1];
            cp0_pipe[i] <= cp0_pipe[i-1];
            exit_pipe[i] <= exit_pipe[i-1];
            barrier_pipe[i] <= barrier_pipe[i-1];
            mem_pipe[i] <= mem_pipe[i-1];
            mem_load_pipe[i] <= mem_load_pipe[i-1];
            mem_signed_pipe[i] <= mem_signed_pipe[i-1];
            mem_size_pipe[i] <= mem_size_pipe[i-1];
            store_pipe[i] <= store_pipe[i-1];
            cp0_sel_pipe[i] <= cp0_sel_pipe[i-1];
            active_pipe[i] <= active_pipe[i-1];
            wa_pipe[i] <= wa_pipe[i-1];
            warp_pipe[i] <= warp_pipe[i-1];
            pc_pipe[i] <= pc_pipe[i-1];
        end
    end
    assign valid_out = valid_pipe[3] || mul_pipe[3];
    assign branch_release = branch_pipe[3];
    assign active_out = active_pipe[3];
    assign wa_out = wa_pipe[3];
    assign warp_out = warp_pipe[3];
    assign pc_out = pc_pipe[3];
    assign mem_valid = mem_pipe[3];
    assign mem_load = mem_load_pipe[3];
    assign mem_signed = mem_signed_pipe[3];
    assign mem_size = mem_size_pipe[3];
    assign mem_wdata = store_pipe[3];
    assign mem_fp = mem_fp_pipe[3];
    assign mem_fp_reg = fp_dest_pipe[3];
    assign fp_retire_valid = fp_pipe[3];
    assign fp_wa = fp_dest_pipe[3];
    assign fp_warp = warp_out;
    assign mem_warp = warp_out;
    assign mem_reg = wa_out;
    assign mem_pc = pc_out;
    assign exit_warp = warp_out;
    assign exit_valid = exit_pipe[3];
    assign barrier_valid = barrier_pipe[3];
    assign barrier_warp = warp_out;
    assign barrier_pc = pc_out;
    genvar lane;
    generate for (lane = 0; lane < LANES; lane = lane + 1) begin : g_lane
        wire lane_we, lane_fwe;
        reg [7:0] mul_carry;
        wire [31:0] mul_result;
        wire mul_carry_out, mul_valid;
        wire [31:0] alu_result_lane;
        wire reduce_pass;
        cond_check u_reduce_cond (
            .cond(r_cond), .nzcv(r_nzcv[lane*4 +: 4]),
            .pass(reduce_pass)
        );
        assign reduce_mask[lane] = r_active[lane] && reduce_pass;
        wire [31:0] fma_result_lane;
        wire fma_valid_lane;
        wire [31:0] lane_rn = r_ra_a == 4'd15 ? r_pc8 : r_rn[lane*32 +: 32];
        wire [31:0] lane_rm = r_ra_b == 4'd15 ? r_pc8 : r_rm[lane*32 +: 32];
        wire [31:0] lane_c = r_ra_c == 4'd15 ? r_pc8 : r_rd_old[lane*32 +: 32];
        wire [7:0] lane_rs = r_ra_c == 4'd15 ? r_pc8[7:0] : r_rs[lane*8 +: 8];
        wire taken, link_we;
        branch_unit u_branch (
            .clk(clk), .rst(rst), .valid(r_branch_valid && r_active[lane]),
            .is_b(r_is_b), .is_bl(r_is_bl), .is_bx(r_is_bx),
            .cond(r_cond), .nzcv(r_nzcv[lane*4 +: 4]),
            .pc(r_pc), .imm24(r_imm24), .rm(lane_rm),
            .taken(taken), .target(branch_target[lane*32 +: 32]),
            .link(branch_link_data[lane*32 +: 32]),
            .link_we(link_we), .unsupported()
        );
        assign branch_mask[lane] = branch_release && active_out[lane] && taken;
        assign branch_link_mask[lane] = branch_release && active_out[lane] && link_we;
        assign cp0_write_mask[lane] = cp0_pipe[3] && active_out[lane] && lane_we;
        assign cp0_data[lane*32 +: 32] =
            cp0_sel_pipe[3] == 4'd0 ? (warp_out * LANES + lane) :
            cp0_sel_pipe[3] == 4'd1 ? lane :
            cp0_sel_pipe[3] == 4'd2 ? warp_out :
            cp0_sel_pipe[3] == 4'd3 ? nwarps * LANES : reduce_result_q;
        lane_execute u_exec (
            .clk(clk), .rst(rst), .cond(r_cond), .set_flags(r_set_flags),
            .nzcv_in(r_nzcv[lane*4 +: 4]), .op_type(r_op_type), .opcode(r_opcode),
            .rn(lane_rn), .rm(lane_rm),
            .rs(lane_rs), .rd_old(lane_c),
            .is_imm(r_is_imm), .is_imm12(r_is_imm12), .imm12(r_imm12),
            .imm8(r_imm8), .rot4(r_rot4), .by_reg(r_by_reg), .imm5(r_imm5),
            .shift_type(r_shift_type), .imm16(r_imm16), .lsb(r_lsb),
            .widthm1(r_widthm1), .out_result(alu_result_lane),
            .out_nzcv(new_nzcv[lane*4 +: 4]),
            .out_write_rd(lane_we), .out_write_flags(lane_fwe)
        );
        mul_unit u_mul (
            .clk(clk), .rst(rst),
            .valid(r_mul_valid && r_active[lane]), .warp(r_warp),
            .a(lane_rm), .b(lane_c), .acc(lane_rn),
            .op(r_mul_op), .uop(r_mul_hi), .carry_in(mul_carry[r_warp]),
            .result(mul_result), .carry_out(mul_carry_out),
            .out_valid(mul_valid)
        );
        fp_fma4_wrap u_fma (
            .clk(clk), .valid(r_fp_valid && r_active[lane]),
            .a(r_fp_sn[lane*32 +: 32]),
            .b(r_fp_sm[lane*32 +: 32]),
            .c(r_fp_sd[lane*32 +: 32]),
            .out_valid(fma_valid_lane), .result(fma_result_lane)
        );
        always @(posedge clk) begin
            if (rst) mul_carry <= 8'd0;
            else if (mul_pipe[3] && !mul_hi_pipe[3] &&
                     active_pipe[3][lane] && lane_we && mul_valid)
                mul_carry[warp_pipe[3]] <= mul_carry_out;
        end
        assign result[lane*32 +: 32] = mul_pipe[3] ? mul_result : alu_result_lane;
        assign fp_result[lane*32 +: 32] = fma_result_lane;
        assign fp_write_mask[lane] = fp_pipe[3] && active_out[lane] &&
                                     lane_we && fma_valid_lane;
        assign write_rd[lane] = valid_out && active_out[lane] && lane_we;
        assign write_flags[lane] = valid_out && active_out[lane] && lane_fwe;
        assign mem_mask[lane] = mem_valid && active_out[lane] && lane_we;
        assign exit_mask[lane] = exit_pipe[3] && active_out[lane] && lane_we;
        assign barrier_mask[lane] = barrier_valid && active_out[lane] && lane_we;
        assign mem_addr[lane*32 +: 32] = mem_fp ?
            (fp_base_pipe[3][lane*32 +: 32] + fp_offset_pipe[3]) :
            result[lane*32 +: 32];
    end endgenerate
endmodule
