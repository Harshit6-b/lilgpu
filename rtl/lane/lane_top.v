// Step 2: one A32 integer lane, eight fixed warp turns.
// Program words are loaded by lane_mem from program.hex at simulation start.
module lane_top #(
    parameter MEM_INIT = "program.hex"
) (
    input wire clk,
    input wire rst,
    input wire [7:0] active,
    input wire host_mem_en,
    input wire host_mem_we,
    input wire [13:0] host_mem_addr,
    input wire [31:0] host_mem_wdata,
    output wire [31:0] host_mem_rdata,
    output reg [7:0] halted,
    output reg trap,
    output reg [31:0] trap_pc,
    output reg [31:0] trap_ins,
    output wire retire_valid,
    output wire [2:0] retire_warp,
    output wire [31:0] retire_pc,
    output wire retire_reg_we,
    output wire [3:0] retire_wa,
    output wire [31:0] retire_wdata
);
`include "lane_defs.vh"
    // Feedback signals are declared before first use for Vivado synthesis.
    wire b_unsupported;
    reg x4_valid;
    wire [2:0] x4_warp;
    wire [31:0] x4_pc, x4_ins;
    wire [2:0] mw_warp, mw_kind;
    wire [3:0] mw_wa;
    wire mw_pass, mw_mul_hi;
    reg dd_valid;
    reg [2:0] dd_warp;
    reg [31:0] dd_pc;
    (* DONT_TOUCH = "true" *) reg [31:0] dd_ins;
    // F: the BRAM output and the metadata captured at the same edge form fd_*.
    wire [2:0] f_warp;
    wire f_valid;
    wire [31:0] f_pc, f_ins, mem_rdata;
    wire [7:0] pc_ready;
    reg fd_valid;
    reg [2:0] fd_warp;
    reg [31:0] fd_pc;
    wire [31:0] fd_ins = f_ins;

    warp_sched u_sched (
        .clk(clk), .rst(rst), .active(active & ~halted),
        .pc_ready(pc_ready), .warp(f_warp), .valid(f_valid)
    );
    wire d_pc_we, d_hold, d_hold_pc, b_taken, b_release, w_pc_we, w_release;
    wire [31:0] d_pc4, b_target, w_pc;
    wire [2:0] b_warp, w_warp;
    reg pd_we, pd_hold;
    reg [2:0] pd_warp;
    reg [31:0] pd_pc4;
    pc_table u_pcs (
        .clk(clk), .rst(rst), .rwarp(f_warp), .pc(f_pc),
        .d_we(pd_we), .d_warp(pd_warp), .d_pc4(pd_pc4),
        .b_we(b_taken), .b_warp(b_warp), .b_target(b_target),
        .b_release(b_release),
        .w_we(w_pc_we), .w_warp(w_warp), .w_pc(w_pc),
        .hold_set(pd_hold), .hold_warp(pd_warp),
        .w_release(w_release), .pc_ready(pc_ready)
    );
    wire [31:0] mem_addr;
    wire [3:0] mem_we;
    wire [31:0] mem_wdata;
    lane_mem #(.INIT_FILE(MEM_INIT)) u_mem (
        .clk(clk), .a_addr(f_pc), .a_rdata(f_ins),
        .host_en(host_mem_en), .host_we(host_mem_we),
        .host_addr(host_mem_addr), .host_wdata(host_mem_wdata),
        .host_rdata(host_mem_rdata),
        .b_addr(mem_addr), .b_rdata(mem_rdata),
        .b_we(mem_we), .b_wdata(mem_wdata)
    );
    always @(posedge clk) begin
        fd_valid <= !rst && f_valid;
        fd_warp <= f_warp;
        fd_pc <= f_pc;
    end

    // D1: isolate the BRAM output from the full instruction decoder.
    always @(posedge clk) begin
        dd_valid <= !rst && fd_valid;
        dd_warp <= fd_warp;
        dd_pc <= fd_pc;
        dd_ins <= fd_ins;
    end

    // D2: decoder state advances only for a real instruction slot.
    wire d_valid, d_halt, d_fp_accept;
    wire [2:0] d_kind, d_op_type, d_mul_op;
    wire [3:0] d_cond, d_ra_a, d_ra_b, d_ra_c, d_wa, d_opcode, d_rot4;
    wire d_we, d_writes_pc, d_set_flags, d_is_imm, d_by_reg, d_is_imm12;
    wire [7:0] d_imm8;
    wire [4:0] d_imm5, d_lsb, d_widthm1;
    wire [1:0] d_shift_type, d_mem_size;
    wire [11:0] d_imm12;
    wire [15:0] d_imm16;
    wire d_mem_signed, d_mul_hi, d_is_b, d_is_bl, d_is_bx;
    wire [23:0] d_imm24;
    wire d_last_uop;
    vfp_decode u_vfp_d (.ins(dd_ins), .accept(d_fp_accept));
    wire d_issue_valid = d_valid || (dd_valid && d_fp_accept);
    decoder u_decoder (
        .clk(clk), .rst(rst), .valid(dd_valid && !d_fp_accept), .ins(dd_ins),
        .pc(dd_pc), .warp(dd_warp), .out_valid(d_valid), .halt(d_halt),
        .kind(d_kind), .cond(d_cond),
        .ra_a(d_ra_a), .ra_b(d_ra_b), .ra_c(d_ra_c),
        .wa(d_wa), .we(d_we), .writes_pc(d_writes_pc),
        .op_type(d_op_type), .opcode(d_opcode), .set_flags(d_set_flags),
        .is_imm(d_is_imm), .imm8(d_imm8), .rot4(d_rot4),
        .by_reg(d_by_reg), .imm5(d_imm5), .shift_type(d_shift_type),
        .is_imm12(d_is_imm12), .imm12(d_imm12),
        .imm16(d_imm16), .lsb(d_lsb), .widthm1(d_widthm1),
        .mem_size(d_mem_size), .mem_signed(d_mem_signed),
        .mul_op(d_mul_op), .mul_hi(d_mul_hi),
        .is_b(d_is_b), .is_bl(d_is_bl), .is_bx(d_is_bx),
        .imm24(d_imm24), .last_uop(d_last_uop),
        .d_we(d_pc_we), .d_pc4(d_pc4), .hold_set(d_hold_pc)
    );
    // Branch targets arrive on the next warp turn; hold that turn until X3
    // writes the target (or releases an untaken conditional branch).
    assign d_hold = d_hold_pc || (d_valid && d_kind == K_BR);
    always @(posedge clk) begin
        pd_we <= !rst && (d_pc_we || (dd_valid && d_fp_accept));
        pd_hold <= !rst && d_hold;
        pd_warp <= dd_warp;
        pd_pc4 <= d_pc4;
    end
    always @(posedge clk) begin
        if (rst) begin
            halted <= 8'b0;
            trap <= 1'b0;
            trap_pc <= 32'b0;
            trap_ins <= 32'b0;
        end else begin
            if (d_halt) halted[dd_warp] <= 1'b1;
            if (b_unsupported && x4_valid) begin
                halted[x4_warp] <= 1'b1;
                trap <= 1'b1;
                trap_pc <= x4_pc;
                trap_ins <= x4_ins;
            end
        end
    end

    // These two bundles are the instruction fields crossing D and R.
    localparam integer EX_W = 72;
    localparam integer CT_W = 55;
    wire [EX_W-1:0] d_exec = {d_cond,d_op_type,d_opcode,d_set_flags,
        d_is_imm,d_imm8,d_rot4,d_by_reg,d_imm5,d_shift_type,
        d_is_imm12,d_imm12,d_imm16,d_lsb,d_widthm1};
    wire [CT_W-1:0] d_ctrl = {d_fp_accept ? K_FP : d_kind,d_wa,d_we,d_writes_pc,
        d_mem_size,d_mem_signed,d_mul_op,d_mul_hi,d_is_b,d_is_bl,d_is_bx,
        d_imm24,d_ra_a,d_ra_b,d_ra_c};
    reg [EX_W-1:0] dr_exec, rx_exec;
    reg [CT_W-1:0] dr_ctrl, rx_ctrl;
    reg dr_valid, rx_valid;
    reg [2:0] dr_warp, rx_warp;
    reg [31:0] dr_pc, dr_ins, rx_pc, rx_ins;
    always @(posedge clk) begin
        dr_valid <= !rst && d_issue_valid;
        dr_exec <= d_exec;
        dr_ctrl <= d_ctrl;
        dr_warp <= dd_warp;
        dr_pc <= dd_pc;
        dr_ins <= dd_ins;
    end

    // R: the integer file has three reads and one W-stage write.
    wire [2:0] dr_kind, dr_mul_op;
    wire [3:0] dr_wa, dr_ra_a, dr_ra_b, dr_ra_c;
    wire dr_we, dr_writes_pc, dr_mem_signed, dr_mul_hi;
    wire [1:0] dr_mem_size;
    wire dr_is_b, dr_is_bl, dr_is_bx;
    wire [23:0] dr_imm24;
    assign {dr_kind,dr_wa,dr_we,dr_writes_pc,dr_mem_size,dr_mem_signed,
        dr_mul_op,dr_mul_hi,dr_is_b,dr_is_bl,dr_is_bx,dr_imm24,
        dr_ra_a,dr_ra_b,dr_ra_c} = dr_ctrl;
    wire [31:0] rd_a, rd_b, rd_c, val_a, val_b, val_c;
    wire [3:0] rd_nzcv;
    wire wb_reg_we, wb_flag_we, fp_int_we, fp_reg_we;
    wire [31:0] wb_data;
    wire [31:0] fp_int_wd, fp_reg_wd;
    wire [3:0] fp_int_wa;
    wire [4:0] fp_reg_wa;
    wire [3:0] wb_flags;
    wire [3:0] int_ra_a = dr_kind == K_FP ? dr_ins[19:16] : dr_ra_a;
    regfile u_regs (
        .clk(clk), .rwarp(dr_warp),
        .ra_a(int_ra_a), .ra_b(dr_ra_b), .ra_c(dr_ra_c),
        .rd_a(rd_a), .rd_b(rd_b), .rd_c(rd_c), .nzcv(rd_nzcv),
        .we(wb_reg_we || fp_int_we), .wwarp(w_warp),
        .wa(fp_int_we ? fp_int_wa : mw_wa),
        .wd(fp_int_we ? fp_int_wd : wb_data),
        .fwe(wb_flag_we), .fwarp(w_warp), .fnzcv(wb_flags)
    );
    wire [31:0] fp_rd_a, fp_rd_b, fp_rd_c;
    fp_regfile u_fp_regs (
        .clk(clk), .rwarp(dr_warp),
        .ra_a({dr_ins[19:16], dr_ins[7]}),
        .ra_b({dr_ins[3:0], dr_ins[5]}),
        .ra_c({dr_ins[15:12], dr_ins[22]}),
        .rd_a(fp_rd_a), .rd_b(fp_rd_b), .rd_c(fp_rd_c),
        .we(fp_reg_we), .wwarp(w_warp), .wa(fp_reg_wa), .wd(fp_reg_wd)
    );
    wire [31:0] dr_pc8 = dr_pc + 32'd8;
    pc_mux u_pc_a (.ra(int_ra_a), .rd(rd_a), .pc8(dr_pc8), .val(val_a));
    pc_mux u_pc_b (.ra(dr_ra_b), .rd(rd_b), .pc8(dr_pc8), .val(val_b));
    pc_mux u_pc_c (.ra(dr_ra_c), .rd(rd_c), .pc8(dr_pc8), .val(val_c));
    wire [3:0] dr_cond;
    assign dr_cond = dr_exec[EX_W-1:EX_W-4];
    wire dr_pass;
    cond_check u_r_cond (.cond(dr_cond), .nzcv(rd_nzcv), .pass(dr_pass));
    reg [31:0] rx_a, rx_b, rx_c, rx_fp_a, rx_fp_b, rx_fp_c;
    reg [3:0] rx_nzcv;
    reg rx_pass;
    always @(posedge clk) begin
        rx_valid <= !rst && dr_valid;
        rx_exec <= dr_exec;
        rx_ctrl <= dr_ctrl;
        rx_warp <= dr_warp;
        rx_pc <= dr_pc;
        rx_ins <= dr_ins;
        rx_a <= val_a;
        rx_b <= val_b;
        rx_c <= val_c;
        rx_fp_a <= fp_rd_a;
        rx_fp_b <= fp_rd_b;
        rx_fp_c <= fp_rd_c;
        rx_nzcv <= rd_nzcv;
        rx_pass <= dr_pass;
    end

    // X0-X3: three parallel units. All results have the same four-cycle latency.
    wire [3:0] rx_cond, rx_opcode, rx_rot4;
    wire [2:0] rx_op_type, rx_kind, rx_mul_op;
    wire rx_set_flags, rx_is_imm, rx_by_reg, rx_is_imm12;
    wire [7:0] rx_imm8;
    wire [4:0] rx_imm5, rx_lsb, rx_widthm1;
    wire [1:0] rx_shift_type, rx_mem_size;
    wire [11:0] rx_imm12;
    wire [15:0] rx_imm16;
    wire [3:0] rx_wa, rx_ra_a, rx_ra_b, rx_ra_c;
    wire rx_we, rx_writes_pc, rx_mem_signed, rx_mul_hi;
    wire rx_is_b, rx_is_bl, rx_is_bx;
    wire [23:0] rx_imm24;
    assign {rx_cond,rx_op_type,rx_opcode,rx_set_flags,rx_is_imm,rx_imm8,
        rx_rot4,rx_by_reg,rx_imm5,rx_shift_type,rx_is_imm12,rx_imm12,
        rx_imm16,rx_lsb,rx_widthm1} = rx_exec;
    assign {rx_kind,rx_wa,rx_we,rx_writes_pc,rx_mem_size,rx_mem_signed,
        rx_mul_op,rx_mul_hi,rx_is_b,rx_is_bl,rx_is_bx,rx_imm24,
        rx_ra_a,rx_ra_b,rx_ra_c} = rx_ctrl;
    wire [31:0] exec_result, mul_result, branch_link;
    wire [3:0] exec_nzcv;
    wire exec_we, exec_fwe, mul_carry_out, mul_valid, branch_link_we;
    lane_execute u_execute (
        .clk(clk), .rst(rst), .cond(rx_cond), .set_flags(rx_set_flags),
        .nzcv_in(rx_nzcv), .op_type(rx_op_type), .opcode(rx_opcode),
        .rn(rx_a), .rm(rx_b), .rs(rx_c[7:0]), .rd_old(rx_c),
        .is_imm(rx_is_imm), .imm8(rx_imm8), .rot4(rx_rot4),
        .by_reg(rx_by_reg), .imm5(rx_imm5), .shift_type(rx_shift_type),
        .is_imm12(rx_is_imm12), .imm12(rx_imm12),
        .imm16(rx_imm16), .lsb(rx_lsb), .widthm1(rx_widthm1),
        .out_result(exec_result), .out_nzcv(exec_nzcv),
        .out_write_rd(exec_we), .out_write_flags(exec_fwe)
    );
    reg [7:0] mul_carry;
    mul_unit u_mul (
        .clk(clk), .rst(rst), .valid(rx_valid && rx_kind == K_MUL && rx_pass),
        .warp(rx_warp), .a(rx_b), .b(rx_c), .acc(rx_a),
        .op(rx_mul_op), .uop(rx_mul_hi), .carry_in(mul_carry[rx_warp]),
        .result(mul_result), .carry_out(mul_carry_out), .out_valid(mul_valid)
    );
    branch_unit u_branch (
        .clk(clk), .rst(rst), .valid(rx_valid && rx_kind == K_BR),
        .is_b(rx_is_b), .is_bl(rx_is_bl), .is_bx(rx_is_bx),
        .cond(rx_cond), .nzcv(rx_nzcv), .pc(rx_pc), .imm24(rx_imm24),
        .rm(rx_b), .taken(b_taken), .target(b_target),
        .link(branch_link), .link_we(branch_link_we),
        .unsupported(b_unsupported)
    );

    // The VFP arithmetic path uses the same four X stages as the integer ALU.
    wire rx_fp_fma = rx_kind == K_FP && rx_ins[27:24] == 4'he;
    wire [31:0] fp_fma_result;
    wire fp_fma_result_valid;
    fp_fma4_wrap u_fp_fma (
        .clk(clk), .valid(rx_valid && rx_fp_fma && rx_pass),
        .a(rx_fp_a), .b(rx_fp_b), .c(rx_fp_c),
        .out_valid(fp_fma_result_valid), .result(fp_fma_result)
    );
    wire [31:0] rx_fp_offset;
    vfp_decode u_vfp_x (.ins(rx_ins), .mem_offset(rx_fp_offset));
    wire [31:0] rx_fp_addr = rx_a + rx_fp_offset;
    wire [31:0] rx_fp_base_next = rx_a + 32'd4;
    reg [31:0] x1_fp_addr, x2_fp_addr, x3_fp_addr, x4_fp_addr;
    reg [31:0] x1_fp_base_next, x2_fp_base_next, x3_fp_base_next, x4_fp_base_next;
    reg [31:0] x1_fp_store, x2_fp_store, x3_fp_store, x4_fp_store;
    always @(posedge clk) begin
        x1_fp_addr <= rx_fp_addr;
        x2_fp_addr <= x1_fp_addr;
        x3_fp_addr <= x2_fp_addr;
        x4_fp_addr <= x3_fp_addr;
        x1_fp_base_next <= rx_fp_base_next;
        x2_fp_base_next <= x1_fp_base_next;
        x3_fp_base_next <= x2_fp_base_next;
        x4_fp_base_next <= x3_fp_base_next;
        x1_fp_store <= rx_fp_c;
        x2_fp_store <= x1_fp_store;
        x3_fp_store <= x2_fp_store;
        x4_fp_store <= x3_fp_store;
    end

    // Metadata follows the execute stages; only valid bits are reset.
    localparam integer META_W = 113;
    wire [META_W-1:0] rx_meta = {rx_warp,rx_pc,rx_ins,rx_kind,rx_wa,
        rx_we,rx_writes_pc,rx_pass,rx_mem_size,rx_mem_signed,rx_c,rx_mul_hi};
    reg [META_W-1:0] x1_meta, x2_meta, x3_meta, x4_meta, mw_meta;
    reg x1_valid, x2_valid, x3_valid, mw_valid;
    always @(posedge clk) begin
        x1_meta <= rx_meta;
        x2_meta <= x1_meta;
        x3_meta <= x2_meta;
        x4_meta <= x3_meta;
        mw_meta <= x4_meta;
        x1_valid <= !rst && rx_valid;
        x2_valid <= !rst && x1_valid;
        x3_valid <= !rst && x2_valid;
        x4_valid <= !rst && x3_valid;
        mw_valid <= !rst && x4_valid;
    end
    wire [2:0] x4_kind;
    wire [31:0] x4_store;
    wire [3:0] x4_wa;
    wire x4_we, x4_writes_pc, x4_pass, x4_mem_signed, x4_mul_hi;
    wire [1:0] x4_mem_size;
    assign {x4_warp,x4_pc,x4_ins,x4_kind,x4_wa,x4_we,x4_writes_pc,
        x4_pass,x4_mem_size,x4_mem_signed,x4_store,x4_mul_hi} = x4_meta;
    assign b_warp = x4_warp;
    assign b_release = x4_valid && x4_kind == K_BR;

    // M: a single byte-enable writer, plus a synchronous read for loads.
    assign mem_addr = x4_kind == K_FP ? x4_fp_addr : exec_result;
    wire store_enable = x4_valid && x4_kind == K_ST && x4_pass;
    wire fp_store_enable = x4_valid && x4_kind == K_FP && !x4_ins[20] &&
                           x4_ins[27:24] != 4'he && x4_pass;
    assign mem_we = fp_store_enable ? 4'b1111
        : !store_enable ? 4'b0
        : x4_mem_size == SZ_BYTE ? (4'b0001 << exec_result[1:0])
        : x4_mem_size == SZ_HALF ? (exec_result[1] ? 4'b1100 : 4'b0011)
        : 4'b1111;
    assign mem_wdata = fp_store_enable ? x4_fp_store
        : x4_mem_size == SZ_BYTE ? {4{x4_store[7:0]}}
        : x4_mem_size == SZ_HALF ? {2{x4_store[15:0]}} : x4_store;
    reg [1:0] mw_addr_lo;
    reg [31:0] mw_alu, mw_mul, mw_link, mw_fp_result, mw_fp_base_next;
    reg [3:0] mw_nzcv;
    reg mw_alu_we, mw_alu_fwe, mw_link_we, mw_mul_carry;
    always @(posedge clk) begin
        mw_addr_lo <= exec_result[1:0];
        mw_alu <= exec_result;
        mw_mul <= mul_result;
        mw_link <= branch_link;
        mw_fp_result <= fp_fma_result;
        mw_fp_base_next <= x4_fp_base_next;
        mw_nzcv <= exec_nzcv;
        mw_alu_we <= exec_we;
        mw_alu_fwe <= exec_fwe;
        mw_link_we <= branch_link_we;
        mw_mul_carry <= mul_carry_out;
        if (rst) mul_carry <= 8'b0;
        else if (mw_valid && mw_kind == K_MUL && !mw_mul_hi && mw_pass)
            mul_carry[mw_warp] <= mw_mul_carry;
    end

    // W: the memory word is now available. r15 goes to pc_table, not regfile.
    wire [31:0] mw_pc, mw_ins, mw_store;
    wire mw_we, mw_writes_pc, mw_mem_signed;
    wire [1:0] mw_mem_size;
    assign {mw_warp,mw_pc,mw_ins,mw_kind,mw_wa,mw_we,mw_writes_pc,
        mw_pass,mw_mem_size,mw_mem_signed,mw_store,mw_mul_hi} = mw_meta;
    assign fp_reg_wa = {mw_ins[15:12], mw_ins[22]};
    assign fp_reg_we = mw_valid && mw_kind == K_FP && mw_pass &&
                       (mw_ins[27:24] == 4'he || mw_ins[20]);
    assign fp_reg_wd = mw_ins[27:24] == 4'he ? mw_fp_result : mem_rdata;
    assign fp_int_we = mw_valid && mw_kind == K_FP && mw_pass &&
                       mw_ins[27:24] == 4'hc;
    assign fp_int_wa = mw_ins[19:16];
    assign fp_int_wd = mw_fp_base_next;
    wire [31:0] load_value;
    load_align u_align (
        .rdata(mem_rdata), .addr_lo(mw_addr_lo),
        .size(mw_mem_size), .signed_ld(mw_mem_signed), .value(load_value)
    );
    writeback u_wb (
        .valid(mw_valid), .kind(mw_kind), .wa(mw_wa), .we(mw_we),
        .writes_pc(mw_writes_pc), .pass(mw_pass),
        .alu_result(mw_alu), .alu_we(mw_alu_we),
        .alu_fwe(mw_alu_fwe), .alu_nzcv(mw_nzcv),
        .load_value(load_value), .mul_result(mw_mul),
        .branch_link(mw_link), .branch_link_we(mw_link_we),
        .wd(wb_data), .reg_we(wb_reg_we), .flag_we(wb_flag_we),
        .flag_value(wb_flags), .pc_we(w_pc_we),
        .pc_value(w_pc), .pc_release(w_release)
    );
    assign w_warp = mw_warp;
    assign retire_valid = mw_valid;
    assign retire_warp = mw_warp;
    assign retire_pc = mw_pc;
    assign retire_reg_we = wb_reg_we || fp_int_we;
    assign retire_wa = fp_int_we ? fp_int_wa : mw_wa;
    assign retire_wdata = fp_int_we ? fp_int_wd : wb_data;
endmodule
