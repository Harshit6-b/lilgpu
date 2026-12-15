// decoder.v: stage D of the lane.
// One A32 instruction word in, every wire the later stages need out.
//   step 1: find the instruction's class from a few bits
//   step 2: set the outputs from that class's table, using the warp's uop number
//   step 3: on the clock edge, move the warp's uop counter on
// Spec: build guide, "decoder.v · D".
module decoder (
    // ---- inputs ----
    input  wire        clk,
    input  wire        rst,
    input  wire        valid,
    input  wire [31:0] ins,
    input  wire [31:0] pc,
    input  wire [2:0]  warp,

    // ---- control ----
    output wire        out_valid,
    output wire        halt,
    output reg  [2:0]  kind,
    output wire [3:0]  cond,

    // ---- registers ----
    output reg  [3:0]  ra_a,
    output reg  [3:0]  ra_b,
    output reg  [3:0]  ra_c,
    output reg  [3:0]  wa,
    output reg         we,
    output reg         writes_pc,

    // ---- lane_execute fields (step 1 ports) ----
    output reg  [2:0]  op_type,
    output reg  [3:0]  opcode,
    output reg         set_flags,
    output reg         is_imm,
    output reg  [7:0]  imm8,
    output reg  [3:0]  rot4,
    output reg         by_reg,
    output reg  [4:0]  imm5,
    output reg  [1:0]  shift_type,
    output reg         is_imm12,
    output reg  [11:0] imm12,
    output reg  [15:0] imm16,
    output reg  [4:0]  lsb,
    output reg  [4:0]  widthm1,

    // ---- memory ----
    output reg  [1:0]  mem_size,
    output reg         mem_signed,

    // ---- multiply ----
    output reg  [2:0]  mul_op,
    output reg         mul_hi,

    // ---- branch ----
    output reg         is_b,
    output reg         is_bl,
    output reg         is_bx,
    output wire [23:0] imm24,

    // ---- PC and uops ----
    output reg         last_uop,
    output wire        d_we,
    output wire [31:0] d_pc4,
    output wire        hold_set
);
`include "lane_defs.vh"

    // ================================================================ fields
    wire [3:0]  f_rn  = ins[19:16];
    wire [3:0]  f_rd  = ins[15:12];          // Rd, or Rt for loads and stores
    wire [3:0]  f_rs  = ins[11:8];
    wire [3:0]  f_rm  = ins[3:0];
    wire        b_p   = ins[24];             // P: offset added before the transfer
    wire        b_u   = ins[23];             // U: 1 = add the offset, 0 = subtract
    wire        b_w   = ins[21];             // W: write the new address back to Rn
    wire        b_l   = ins[20];             // L: 1 = load
    wire [1:0]  f_sh  = ins[6:5];            // XLS: SH bits
    wire [15:0] rlist = ins[15:0];           // LDM/STM register list

    // ================================================================ state
    reg  [4:0]  uop [0:7];                   // each warp's turn inside its instruction
    reg  [15:0] rem [0:7];                   // LDM/STM: registers still to move
    wire [4:0]  cur_uop = uop[warp];
    reg         undef;
    integer     i, j, q;

    // ================================================================ step 1: class
    // Order matters: each class is checked before the class it looks like.
    reg [3:0] cls;
    always @(*) begin
        if      (ins[31:28] == 4'b1111)                                    cls = C_UNDEF;
        else if (ins[27:24] == 4'b0000 && ins[7:4] == 4'b1001)             cls = C_MUL;
        else if (ins[27:20] == 8'b0001_0100 && ins[7] && !ins[4])          cls = C_SMLALXY;
        else if (ins[27:25] == 3'b000 && ins[7] && ins[4] && ins[6:5] != 2'b00) cls = C_XLS;
        else if (ins[27:4]  == 24'h12FFF1)                                 cls = C_BX;
        else if (ins[27:16] == 12'h16F && ins[11:4] == 8'hF1)              cls = C_CLZ;
        else if (ins[27:20] == 8'h30)                                      cls = C_MOVW;
        else if (ins[27:20] == 8'h34)                                      cls = C_MOVT;
        else if (ins[27:26] == 2'b00)
            cls = ((ins[24:23] == 2'b10 && !ins[20])                       // misc: MRS, MSR, SWP ...
                   || (!ins[25] && ins[7] && ins[4])) ? C_UNDEF : C_DP;     // not a DP shape
        else if (ins[27:21] == 7'b011_1111 && ins[6:4] == 3'b101)          cls = C_UBFX;
        else if (ins[27:25] == 3'b011 && ins[4])                           cls = C_UNDEF;  // media, udf
        else if (ins[27:26] == 2'b01)                                      cls = C_LS;
        else if (ins[27:25] == 3'b100)                                     cls = C_LDM;
        else if (ins[27:25] == 3'b101)                                     cls = C_B;
        else                                                               cls = C_UNDEF;  // coprocessor
    end

    // ================================================================ helpers
    // A signed 13-bit byte offset s -> lane_execute's {opcode, imm12}:
    //   s >= 0 : ADD |s|      s < 0 : SUB |s|
    function [15:0] off_to_op;
        input [12:0] s;
        begin
            if (s[12]) off_to_op = {OP_SUB, ~s[11:0] + 12'd1};
            else       off_to_op = {OP_ADD,  s[11:0]};
        end
    endfunction

    // ---- single loads/stores (LS, XLS) ----
    wire        ls_wb      = !b_p || b_w;                         // needs a writeback uop 0
    wire        ls_reg_off = (cls == C_LS) ? ins[25] : !ins[22];  // 1 = register offset
    wire [11:0] ls_imm     = (cls == C_LS) ? ins[11:0] : {4'b0, ins[11:8], ins[3:0]};
    wire [4:0]  ls_imm5    = (cls == C_LS) ? ins[11:7] : 5'd0;
    wire [1:0]  ls_sht     = (cls == C_LS) ? ins[6:5]  : SH_LSL;
    wire        xls_dual   = !b_l && f_sh[1];                     // LDRD (SH=10), STRD (SH=11)
    wire        ls_load    = (cls == C_LS) ? b_l : (b_l || (xls_dual && !f_sh[0]));
    wire [1:0]  ls_size    = (cls == C_LS)   ? (ins[22] ? SZ_BYTE : SZ_WORD)
                           : xls_dual        ? SZ_WORD
                           : (f_sh == 2'b10) ? SZ_BYTE : SZ_HALF;
    wire        ls_signed  = (cls == C_XLS) && b_l && f_sh[1];    // LDRSB, LDRSH

    // ---- LDRD/STRD: transfer k at s = base + 4k, from Rn as it is now ----
    wire [4:0]  dual_k     = cur_uop - {4'b0, ls_wb};             // 0 or 1
    wire [12:0] off13      = {5'b0, ins[11:8], ins[3:0]};
    wire [12:0] plus       = b_u ? off13 : 13'd0 - off13;         // +off or -off
    wire [12:0] dual_base  = !b_p ? 13'd0 - plus                  // post: base is already Rn +- off
                           :  b_w ? 13'd0                         // pre with writeback
                           :        plus;                         // plain offset
    wire [12:0] dual_s     = dual_base + {6'b0, dual_k, 2'b00};

    // ---- LDM/STM ----
    reg  [4:0]  n;                                                // registers in the list
    always @(*) begin
        n = 5'd0;
        for (j = 0; j < 16; j = j + 1) n = n + {4'b0, rlist[j]};
    end
    wire [4:0]  ldm_k      = cur_uop - {4'b0, b_w};               // transfer number
    wire [15:0] rem_now    = (ldm_k == 5'd0) ? rlist : rem[warp];
    wire [15:0] low1       = rem_now & (~rem_now + 16'd1);        // only the lowest 1 kept
    wire [15:0] rem_next   = rem_now & ~low1;
    reg  [3:0]  ldm_reg;                                          // that 1's position
    always @(*) begin
        ldm_reg = 4'd0;
        for (q = 0; q < 16; q = q + 1) if (low1[q]) ldm_reg = q[3:0];
    end
    wire [12:0] n4 = {6'b0, n, 2'b00};
    reg  [12:0] ldm_base;                                         // base_off table, {W, P, U}
    always @(*) begin
        case ({b_w, b_p, b_u})
            3'b001:  ldm_base = 13'd0;            // IA
            3'b011:  ldm_base = 13'd4;            // IB
            3'b000:  ldm_base = 13'd4 - n4;       // DA
            3'b010:  ldm_base = 13'd0 - n4;       // DB
            3'b101:  ldm_base = 13'd0 - n4;       // IA!  (POP)
            3'b111:  ldm_base = 13'd4 - n4;       // IB!
            3'b100:  ldm_base = 13'd4;            // DA!
            default: ldm_base = 13'd0;            // DB!  (PUSH)
        endcase
    end
    wire [12:0] ldm_s = ldm_base + {6'b0, ldm_k, 2'b00};

    // ================================================================ step 2: outputs
    always @(*) begin
        // ---- safe defaults ----
        undef = 1'b0;
        kind = K_ALU;
        ra_a = 4'd0; ra_b = 4'd0; ra_c = 4'd0; wa = 4'd0; we = 1'b0;
        op_type = OT_DP; opcode = OP_MOV; set_flags = 1'b0;
        is_imm = 1'b0; imm8 = 8'd0; rot4 = 4'd0;
        by_reg = 1'b0; imm5 = 5'd0; shift_type = SH_LSL;
        is_imm12 = 1'b0; imm12 = 12'd0;
        imm16 = 16'd0; lsb = 5'd0; widthm1 = 5'd0;
        mem_size = SZ_WORD; mem_signed = 1'b0;
        mul_op = M_MUL; mul_hi = 1'b0;
        is_b = 1'b0; is_bl = 1'b0; is_bx = 1'b0;
        last_uop = 1'b1;

        case (cls)
            // ---------------------------------------------------- data processing
            C_DP: begin
                ra_a = f_rn; ra_b = f_rm; ra_c = f_rs; wa = f_rd;
                we        = (ins[24:23] != 2'b10);      // TST TEQ CMP CMN write no register
                opcode    = ins[24:21];
                set_flags = ins[20];
                is_imm    = ins[25]; imm8 = ins[7:0];   rot4 = ins[11:8];
                by_reg    = ins[4];  imm5 = ins[11:7];  shift_type = ins[6:5];
            end
            C_MOVW: begin
                op_type = OT_MOVW; imm16 = {ins[19:16], ins[11:0]};
                wa = f_rd; we = 1'b1;
            end
            C_MOVT: begin
                op_type = OT_MOVT; imm16 = {ins[19:16], ins[11:0]};
                ra_c = f_rd;                            // old Rd, for its low half
                wa = f_rd; we = 1'b1;
            end
            C_CLZ: begin
                op_type = OT_CLZ; ra_b = f_rm;          // defaults pass Rm through as LSL #0
                wa = f_rd; we = 1'b1;
            end
            C_UBFX: begin
                op_type = OT_UBFX; ra_a = ins[3:0];     // the source sits in [3:0] here
                lsb = ins[11:7]; widthm1 = ins[20:16];
                wa = f_rd; we = 1'b1;
                if ({1'b0, ins[11:7]} + {1'b0, ins[20:16]} > 6'd31) undef = 1'b1;
            end

            // ---------------------------------------------------- branches
            C_B: begin
                kind = K_BR; is_b = 1'b1; is_bl = ins[24];
                wa = R_LR; we = ins[24];                // BL writes the return address to LR
            end
            C_BX: begin
                kind = K_BR; is_bx = 1'b1; ra_b = f_rm;
            end

            // ---------------------------------------------------- multiplies
            C_MUL, C_SMLALXY: begin
                kind = K_MUL;
                ra_b = f_rm; ra_c = f_rs;               // the two numbers: [3:0] and [11:8]
                if (cls == C_SMLALXY) begin
                    mul_op = M_SMLALBB;
                    if (ins[6:5] != 2'b00) undef = 1'b1;     // only BB
                end else begin
                    if (ins[20]) undef = 1'b1;               // MULS, UMULLS ...
                    case (ins[23:21])
                        3'b000:  mul_op = M_MUL;
                        3'b001:  mul_op = M_MLA;
                        3'b100:  mul_op = M_UMULL;
                        3'b101:  mul_op = M_UMLAL;
                        3'b110:  mul_op = M_SMULL;
                        3'b111:  mul_op = M_SMLAL;
                        default: undef  = 1'b1;              // UMAAL, MLS
                    endcase
                end
                if (mul_op == M_MUL || mul_op == M_MLA) begin
                    ra_a = ins[15:12];                  // Ra (MLA's accumulator)
                    wa   = ins[19:16]; we = 1'b1;       // multiplies keep Rd in [19:16]
                end else begin                          // long: uop 0 = low half, uop 1 = high
                    mul_hi   = cur_uop[0];
                    last_uop = cur_uop[0];
                    ra_a     = cur_uop[0] ? ins[19:16] : ins[15:12];   // RdHi / RdLo
                    wa       = cur_uop[0] ? ins[19:16] : ins[15:12];
                    we       = 1'b1;
                end
            end

            // ---------------------------------------------------- single loads/stores
            C_LS, C_XLS: begin
                ra_a = f_rn;
                if (ls_reg_off) begin                   // operand 2 = the offset
                    ra_b = f_rm; imm5 = ls_imm5; shift_type = ls_sht;
                end else begin
                    is_imm12 = 1'b1; imm12 = ls_imm;
                end
                if (!b_p && b_w) undef = 1'b1;          // LDRT / STRT

                if (cls == C_XLS && xls_dual) begin     // ---- LDRD / STRD
                    if (ls_reg_off)               undef = 1'b1;
                    if (f_rd[0])                  undef = 1'b1;   // Rt must be even
                    if (ls_load && f_rd == f_rn)  undef = 1'b1;   // base lost before 2nd load
                    if (ls_wb && cur_uop == 5'd0) begin           // uop 0: base writeback
                        opcode = b_u ? OP_ADD : OP_SUB;
                        wa = f_rn; we = 1'b1; last_uop = 1'b0;
                    end else begin                                // transfers k = 0, 1
                        kind = ls_load ? K_LD : K_ST; mem_size = SZ_WORD;
                        ra_c = {f_rd[3:1], dual_k[0]};
                        wa   = {f_rd[3:1], dual_k[0]}; we = ls_load;
                        is_imm12 = 1'b1;
                        {opcode, imm12} = off_to_op(dual_s);
                        last_uop = dual_k[0];
                    end
                end else begin                          // ---- one register
                    if (ls_wb && cur_uop == 5'd0) begin           // uop 0: base writeback
                        opcode = b_u ? OP_ADD : OP_SUB;
                        wa = f_rn; we = 1'b1; last_uop = 1'b0;
                    end else begin                                // the transfer (last)
                        kind = ls_load ? K_LD : K_ST;
                        mem_size = ls_size; mem_signed = ls_signed;
                        ra_c = f_rd; wa = f_rd; we = ls_load;
                        if (!b_p)
                            opcode = b_u ? OP_SUB : OP_ADD;       // post: back to the old Rn
                        else if (b_w) begin                       // pre: Rn is already updated
                            opcode = OP_ADD; is_imm12 = 1'b1; imm12 = 12'd0;
                            ra_b = 4'd0; imm5 = 5'd0; shift_type = SH_LSL;
                        end else
                            opcode = b_u ? OP_ADD : OP_SUB;       // plain offset
                    end
                end
            end

            // ---------------------------------------------------- LDM / STM / PUSH / POP
            C_LDM: begin
                ra_a = f_rn;
                if (ins[22] || rlist == 16'd0) undef = 1'b1;
                if (b_l && !b_w && rlist[f_rn] && ((rlist >> f_rn) >> 1) != 16'd0)
                    undef = 1'b1;                       // base reloaded before the last transfer
                if (b_w && cur_uop == 5'd0) begin       // uop 0: base writeback, Rn +- 4n
                    opcode = b_u ? OP_ADD : OP_SUB;
                    is_imm12 = 1'b1; imm12 = {5'b0, n, 2'b00};
                    wa = f_rn; we = 1'b1; last_uop = 1'b0;
                end else begin                          // move the lowest register left
                    kind = b_l ? K_LD : K_ST; mem_size = SZ_WORD;
                    ra_c = ldm_reg; wa = ldm_reg; we = b_l;
                    is_imm12 = 1'b1;
                    {opcode, imm12} = off_to_op(ldm_s);
                    // Count controls PC advance; the remaining-bit encoder is
                    // only needed to choose the register moved this turn.
                    last_uop = (ldm_k + 5'd1 == n);
                end
            end

            default: undef = 1'b1;                      // C_UNDEF
        endcase

        // any uop that writes r15 (except a branch) changes the PC in W
        writes_pc = we && (wa == R_PC) && (kind != K_BR);
    end

    // ================================================================ simple outputs
    assign cond      = ins[31:28];
    assign imm24     = ins[23:0];
    assign out_valid = valid &  !undef;
    assign halt      = valid &   undef;
    assign d_we      = valid &  !undef & last_uop;
    assign d_pc4     = pc + 32'd4;
    assign hold_set  = valid &  !undef & writes_pc;

    // ================================================================ step 3: per-warp state
    always @(posedge clk) begin
        if (rst) begin
            for (i = 0; i < 8; i = i + 1) uop[i] <= 5'd0;
        end else if (valid && !undef) begin
            uop[warp] <= last_uop ? 5'd0 : cur_uop + 5'd1;
            if (cls == C_LDM && kind != K_ALU) rem[warp] <= rem_next;
        end
    end

endmodule
